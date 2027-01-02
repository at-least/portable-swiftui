import Foundation
import Impeller
public import PortableSwiftUI
public import PortableSwiftUIImpeller

#if os(Linux)
  import CWayland
  import CWaylandProtocols
  import Glibc
#elseif os(Windows)
  import WinSDK
#endif

/// Owns the Wayland connection, single-owner `poll()` main loop, graphics context, input devices, clipboard, and
/// windows. One instance is created per process.
@MainActor
@safe
public final class Application {
  #if os(Linux)
    var wlDisplay: OpaquePointer?
    private var wlRegistry: OpaquePointer?
    var wlCompositor: OpaquePointer?
    var xdgWmBase: OpaquePointer?
    var decorationManager: OpaquePointer?
    var fractionalScaleManager: OpaquePointer?
    var viewporter: OpaquePointer?
    private var cursorShapeManager: OpaquePointer?
    private var cursorShapeDevice: OpaquePointer?
    private var textInputManager: OpaquePointer?
    private var textInput: OpaquePointer?
    private var wlSeat: OpaquePointer?
    private var wlPointer: OpaquePointer?
    private var wlKeyboard: OpaquePointer?
    private var dataDeviceManager: OpaquePointer?
    var sessionLockManager: OpaquePointer?
    var layerShell: OpaquePointer?
    /// The layer surfaces not yet closed.
    var layerSurfaces: [ObjectIdentifier: LayerSurface] = [:]
    /// The `wl_output` proxies, by the name of their registry global.
    var outputs: [UInt32: OpaquePointer] = unsafe [:]
    /// Held until it is released, as the compositor's events point at it.
    var sessionLock: SessionLock?

    private let mainQueue: MainQueue
    private let keyboard: WaylandKeyboard
    private let clipboardDevice = WaylandClipboard()
    private var textInputState = TextInputStateMachine()

    private weak var pointerWindow: Window?
    private weak var keyboardWindow: Window?
    /// The window whose focused text input wants the input method, and what it wants of it: sent once the input method
    /// enters that window's surface, and sent again at each further `enter`.
    private weak var desiredTextInputWindow: Window?
    private var desiredTextInputCursorRect = PortableSwiftUI.Rect(x: 0, y: 0, width: 1, height: 1)
    private var desiredTextInputPurpose: TextInputPurpose = .normal
    private var desiredTextInputSurroundingText: TextInputSurroundingText?
    /// The window whose surface the input method has entered; the one `done` events are delivered to.
    private weak var enteredTextInputWindow: Window?
    private var lastPointerEnterSerial: UInt32 = 0
    private var lastInputSerial: UInt32 = 0
    private var pendingScrollX: Double = 0
    private var pendingScrollY: Double = 0
    private var hasPendingScroll = false
    /// What the pointer was last told to show since it entered a window; `nil` where it was told nothing yet.
    private var sentPointerCursor: PointerCursor?
    private var beforeNextDispatchHook: (@MainActor () -> Void)?
  #elseif os(Windows)
    private let win32MainQueue: Win32MainQueue
    let win32Keyboard = Win32Keyboard()
    private let win32Clipboard = Win32Clipboard()
  #endif

  let fonts: FontRegistry
  private var windows: [ObjectIdentifier: Window] = [:]
  private var viewWindowHosts: [ObjectIdentifier: ViewWindowHost] = [:]
  /// Ends `run()` with the close of the last window open, where `makeWindow(stopOnClose:)` ends it with that of one.
  package var stopsAfterLastWindowCloses = false
  private var isStopRequested = false
  /// Asked by `run()` alone: the last window may close before another has opened, while the app is launching.
  private var isStopped: Bool {
    isStopRequested || (stopsAfterLastWindowCloses && windows.isEmpty)
  }
  /// Deferred error thrown inside a C callback where Swift cannot throw directly.
  private var failure: (any Error)?
  /// Created lazily on the first window; a windowless loop requires no GPU device.
  private var madeContext: Context?

  public init(fonts: FontRegistry) throws {
    self.fonts = fonts
    #if os(Linux)
      // Ignore SIGPIPE so a clipboard peer closing its pipe early yields EPIPE instead of killing the process.
      _ = signal(SIGPIPE, SIG_IGN)
      mainQueue = try MainQueue()
      keyboard = try WaylandKeyboard()
      guard let display = unsafe wl_display_connect(nil) else {
        let code = errno
        let reason =
          code != 0 ? unsafe String(cString: strerror(code)) : "wl_display_connect returned null"
        throw PlatformError.connectionFailed(display: nil, reason: reason)
      }
      unsafe wlDisplay = unsafe display
      do {
        guard let registry = unsafe wl_display_get_registry(display) else {
          throw PlatformError.compositorError(
            function: "wl_display_get_registry", code: 0, reason: "returned null")
        }
        unsafe wlRegistry = unsafe registry
        _ = unsafe wl_registry_add_listener(
          registry, &WaylandListeners.registry, Unmanaged.passUnretained(self).toOpaque())

        // First roundtrip binds globals; second roundtrip receives initial seat capabilities & keymap.
        if unsafe wl_display_roundtrip(display) < 0 {
          throw waylandDisplayError("wl_display_roundtrip")
        }
        if let manager = unsafe dataDeviceManager, let seat = unsafe wlSeat {
          unsafe clipboardDevice.attach(manager: manager, seat: seat)
        }
        if let manager = unsafe textInputManager, let seat = unsafe wlSeat,
          let ti = unsafe zwp_text_input_manager_v3_get_text_input(manager, seat)
        {
          unsafe textInput = unsafe ti
          _ = unsafe zwp_text_input_v3_add_listener(
            ti, &WaylandListeners.textInput, Unmanaged.passUnretained(self).toOpaque())
        }
        if unsafe wl_display_roundtrip(display) < 0 {
          throw waylandDisplayError("wl_display_roundtrip")
        }
      } catch {
        tearDownWayland()
        throw error
      }
    #elseif os(Windows)
      win32EnsureDpiAwareness()
      win32MainQueue = try Win32MainQueue()
    #else
      throw PlatformError.unsupportedPlatform
    #endif
  }

  /// Active windowing backend name ("wayland" on Linux, "none" if disconnected).
  public var videoDriver: String {
    #if os(Linux)
      return unsafe wlDisplay != nil ? "wayland" : "none"
    #elseif os(Windows)
      return "win32"
    #else
      return "none"
    #endif
  }

  /// Whether the compositor can lock the session (`ext_session_lock_manager_v1`), which `makeSessionLock()` needs.
  public var supportsSessionLock: Bool {
    #if os(Linux)
      return unsafe sessionLockManager != nil
    #else
      return false
    #endif
  }

  /// Whether the compositor has layer surfaces (`zwlr_layer_shell_v1`), which `makeLayerSurface(_:)` needs.
  public var supportsLayerShell: Bool {
    #if os(Linux)
      return unsafe layerShell != nil
    #else
      return false
    #endif
  }

  /// Creates a new top-level window sized in logical points. Where `isTransparent`, the swapchain asks the window
  /// system to blend what is behind the window into each pixel by the alpha drawn there; the titlebar is drawn as on any
  /// window. A window system that offers a surface no alpha shows the window opaque. Without it the swapchain keeps the
  /// composite alpha Impeller asks for, which on Wayland is premultiplied, so what is left undrawn shows through too.
  public func makeWindow(title: String, size: Size, isTransparent: Bool = false) throws -> Window {
    #if os(Linux)
      let ctx = try context()
      let window = try Window(
        application: self,
        title: title,
        size: size,
        isTransparent: isTransparent,
        context: ctx,
        encoder: SceneEncoder(fonts: fonts, context: ctx)
      ) { [mainQueue] in
        mainQueue.wake()
      }
      windows[ObjectIdentifier(window)] = window
      return window
    #elseif os(Windows)
      let ctx = try context()
      let window = try Window(
        application: self,
        title: title,
        size: size,
        isTransparent: isTransparent,
        context: ctx,
        encoder: SceneEncoder(fonts: fonts, context: ctx)
      ) { [win32MainQueue] in
        win32MainQueue.wake()
      }
      windows[ObjectIdentifier(window)] = window
      return window
    #else
      throw PlatformError.unsupportedPlatform
    #endif
  }

  public func close(_ window: Window) {
    viewWindowHosts[ObjectIdentifier(window)] = nil
    windows[ObjectIdentifier(window)] = nil
    window.close()
    wake()
  }

  func retainHost(_ host: ViewWindowHost, for window: Window) {
    viewWindowHosts[ObjectIdentifier(window)] = host
  }

  /// Ends `run()` after the current loop iteration completes.
  public func stop() {
    isStopRequested = true
    wake()
  }

  /// Has `run()` look again at what it waits for.
  func wake() {
    #if os(Linux)
      mainQueue.wake()
    #elseif os(Windows)
      win32MainQueue.wake()
    #endif
  }

  /// Serves Wayland events, `@MainActor` tasks, and keyboard repeat timers until `stop()` or an error.
  /// Must be called once, from synchronous code of the main thread: `main.swift` or an `App`'s `main()`.
  public func run() throws {
    #if os(Linux)
      // Check BEFORE installing cleanup defer so a refused nested run() never tears down the outer loop!
      try mainQueue.checkIsServed()
      guard let display = unsafe wlDisplay else {
        throw PlatformError.connectionFailed(display: nil, reason: "Wayland display is closed")
      }
      defer {
        for window in windows.values { window.close() }
        viewWindowHosts = [:]
        windows = [:]
        sessionLock?.abandon()
        sessionLock = nil
        for surface in layerSurfaces.values { surface.close() }
        // Release the Impeller context before process exit so its threads terminate cleanly before driver teardown.
        madeContext = nil
        tearDownWayland()
      }

      let wlFd = unsafe wl_display_get_fd(display)
      let dispatchFd = mainQueue.dispatchDescriptor
      let repeatFd = keyboard.repeatTimerFd
      let wakeFd = mainQueue.wakeDescriptor

      while true {
        if let hook = beforeNextDispatchHook {
          beforeNextDispatchHook = nil
          hook()
        }
        if unsafe wl_display_dispatch_pending(display) < 0 {
          throw waylandDisplayError("wl_display_dispatch_pending")
        }
        mainQueue.drainAndRun()
        try drawWaylandSurfaces()
        if let failure { throw failure }
        if isStopped { return }

        // Strict Wayland prepare_read -> flush -> poll -> read_events / cancel_read sequence.
        while unsafe wl_display_prepare_read(display) != 0 {
          if unsafe wl_display_dispatch_pending(display) < 0 {
            throw waylandDisplayError("wl_display_dispatch_pending")
          }
          mainQueue.drainAndRun()
          try drawWaylandSurfaces()
          if let failure { throw failure }
          if isStopped { return }
        }

        let needWrite = unsafe try flushDisplay(display)
        if isStopped || windows.values.contains(where: \.canDraw)
          || sessionLock?.surfaces.contains(where: \.canDraw) == true
          || layerSurfaces.values.contains(where: \.canDraw)
        {
          unsafe wl_display_cancel_read(display)
          continue
        }

        var fds: [pollfd] = [
          pollfd(fd: wlFd, events: Int16(POLLIN | (needWrite ? POLLOUT : 0)), revents: 0),
          pollfd(fd: dispatchFd, events: Int16(POLLIN), revents: 0),
          pollfd(fd: repeatFd, events: Int16(POLLIN), revents: 0),
          pollfd(fd: wakeFd, events: Int16(POLLIN), revents: 0),
        ]

        let ready = unsafe poll(&fds, nfds_t(fds.count), -1)
        if ready < 0 {
          let code = errno
          unsafe wl_display_cancel_read(display)
          if code == EINTR { continue }
          throw PlatformError.systemCallFailed(
            function: "poll", code: code, reason: unsafe String(cString: strerror(code)))
        }

        if (fds[0].revents & Int16(POLLIN)) != 0 {
          if unsafe wl_display_read_events(display) < 0 {
            throw waylandDisplayError("wl_display_read_events")
          }
        } else {
          unsafe wl_display_cancel_read(display)
        }

        if (fds[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
          let err = unsafe wl_display_get_error(display)
          if err != 0 {
            throw waylandDisplayError("wl_display")
          }
          return
        }

        if (fds[2].revents & Int16(POLLIN)) != 0 {
          let repeated = keyboard.handleRepeatTimer()
          if let target = keyboardWindow {
            for event in repeated { target.dispatchEvent(event) }
          }
        }

        if (fds[3].revents & Int16(POLLIN)) != 0 {
          mainQueue.drainWake()
        }
      }
    #elseif os(Windows)
      try win32MainQueue.checkIsServed()
      defer {
        for window in windows.values { window.close() }
        viewWindowHosts = [:]
        windows = [:]
        madeContext = nil
      }

      while true {
        var msg = unsafe MSG()
        while unsafe PeekMessageW(&msg, nil, 0, 0, UINT(PM_REMOVE)) {
          if unsafe msg.message == UINT(WM_QUIT) {
            return
          }
          _ = unsafe TranslateMessage(&msg)
          _ = unsafe DispatchMessageW(&msg)
        }

        win32MainQueue.drainAndRun()
        for window in windows.values {
          try window.drawIfNeeded()
        }
        if let failure { throw failure }
        if isStopped { return }
        if windows.values.contains(where: \.canDraw) { continue }

        let handles: [HANDLE?] = unsafe [win32MainQueue.dispatchHandle, win32MainQueue.wakeHandle]
        let waitResult = handles.withUnsafeBufferPointer { buffer in
          unsafe MsgWaitForMultipleObjectsEx(
            DWORD(buffer.count), buffer.baseAddress, INFINITE, DWORD(QS_ALLINPUT),
            DWORD(MWMO_INPUTAVAILABLE))
        }
        if waitResult == WAIT_OBJECT_0 + 1 {
          win32MainQueue.drainWake()
        } else if waitResult == WAIT_FAILED {
          let code = GetLastError()
          throw PlatformError.systemCallFailed(
            function: "MsgWaitForMultipleObjectsEx",
            code: Int32(bitPattern: code),
            reason: win32ErrorMessage(code))
        }
      }
    #else
      throw PlatformError.unsupportedPlatform
    #endif
  }

  public var clipboard: String {
    get {
      #if os(Linux)
        return unsafe clipboardDevice.getText(display: wlDisplay)
      #elseif os(Windows)
        return unsafe win32Clipboard.getText(hwnd: windows.values.first?.hwnd)
      #else
        return ""
      #endif
    }
    set {
      #if os(Linux)
        clipboardDevice.setText(newValue, serial: lastInputSerial)
        if let display = unsafe wlDisplay { _ = unsafe wl_display_flush(display) }
      #elseif os(Windows)
        unsafe win32Clipboard.setText(newValue, hwnd: windows.values.first?.hwnd)
      #endif
    }
  }

  // MARK: - Internal test hooks

  /// Injects a test event into the real Wayland window state machine and wakes the event loop.
  package func simulate(_ simulated: SimulatedEvent, in window: Window) throws {
    #if os(Linux)
      switch simulated {
      case .textInputBatch(let preedit, let commit):
        if !textInputState.isFocused {
          textInputState.enter()
          enteredTextInputWindow = window
        }
        if let preedit {
          textInputState.receivePreedit(
            text: preedit.text, cursorBegin: preedit.cursorBegin, cursorEnd: preedit.cursorEnd)
        }
        if let commit {
          textInputState.receiveCommit(text: commit)
        }
        let events = textInputState.done(serial: textInputState.commitCount)
        for event in events {
          try window.onEvent(event)
        }
        window.setNeedsDisplay()
      case .suspended(let isSuspended):
        window.setObstacle(.suspended, isSuspended)
        window.setNeedsDisplay()
      case .fractionalScale(let numerator):
        window.onFractionalScale(numerator: numerator)
      }
      mainQueue.wake()
    #endif
  }

  /// Runs `body` once on the main thread right before `wl_display_dispatch_pending` in the next loop iteration.
  package func beforeNextWaylandDispatch(_ body: @escaping @MainActor () -> Void) {
    #if os(Linux)
      beforeNextDispatchHook = body
      mainQueue.wake()
    #endif
  }

  // MARK: - Platform internals

  func recordFailure(_ error: any Error) {
    if failure == nil { failure = error }
  }

  #if os(Linux)
    func context() throws -> Context {
      if let madeContext { return madeContext }
      let context = try Context.vulkan(
        instanceExtensions: ["VK_KHR_surface", "VK_KHR_wayland_surface"])
      madeContext = context
      return context
    }

    private func drawWaylandSurfaces() throws {
      for window in windows.values {
        try window.drawIfNeeded()
      }
      for surface in sessionLock?.surfaces ?? [] {
        try surface.drawIfNeeded()
      }
      for surface in layerSurfaces.values {
        try surface.drawIfNeeded()
      }
    }

    /// Returns once the compositor has processed every request sent so far.
    func syncWithCompositor() throws {
      guard let display = unsafe wlDisplay else {
        throw PlatformError.connectionFailed(display: nil, reason: "Wayland display is closed")
      }
      if unsafe wl_display_roundtrip(display) < 0 {
        throw waylandDisplayError("wl_display_roundtrip")
      }
    }

    @unsafe
    private func flushDisplay(_ display: OpaquePointer) throws -> Bool {
      while true {
        let flushed = unsafe wl_display_flush(display)
        if flushed >= 0 { return false }
        let code = errno
        if code == EAGAIN { return true }
        if code == EINTR { continue }
        throw PlatformError.systemCallFailed(
          function: "wl_display_flush", code: code, reason: unsafe String(cString: strerror(code)))
      }
    }

    private func waylandDisplayError(_ function: String) -> PlatformError {
      let code: Int32 = unsafe wlDisplay.map { unsafe wl_display_get_error($0) } ?? errno
      let reason = code != 0 ? unsafe String(cString: strerror(code)) : "compositor disconnected"
      return .compositorError(function: function, code: code, reason: reason)
    }

    private func tearDownWayland() {
      clipboardDevice.destroy()
      for unsafe output in unsafe outputs.values { unsafe destroyOutput(output) }
      unsafe outputs = [:]
      if let mgr = unsafe sessionLockManager {
        unsafe ext_session_lock_manager_v1_destroy(mgr)
        unsafe sessionLockManager = nil
      }
      if let shell = unsafe layerShell {
        // The `destroy` request came with version 3; before it the proxy is freed on this side alone.
        if unsafe zwlr_layer_shell_v1_get_version(shell)
          >= UInt32(ZWLR_LAYER_SHELL_V1_DESTROY_SINCE_VERSION)
        {
          unsafe zwlr_layer_shell_v1_destroy(shell)
        } else {
          unsafe wl_proxy_destroy(shell)
        }
        unsafe layerShell = nil
      }
      if let ti = unsafe textInput {
        unsafe zwp_text_input_v3_destroy(ti)
        unsafe textInput = nil
      }
      if let device = unsafe cursorShapeDevice {
        unsafe wp_cursor_shape_device_v1_destroy(device)
        unsafe cursorShapeDevice = nil
      }
      if let ptr = unsafe wlPointer {
        unsafe wl_pointer_destroy(ptr)
        unsafe wlPointer = nil
      }
      if let kbd = unsafe wlKeyboard {
        unsafe wl_keyboard_destroy(kbd)
        unsafe wlKeyboard = nil
      }
      if let seat = unsafe wlSeat {
        unsafe wl_seat_destroy(seat)
        unsafe wlSeat = nil
      }
      if let mgr = unsafe dataDeviceManager {
        unsafe wl_data_device_manager_destroy(mgr)
        unsafe dataDeviceManager = nil
      }
      if let mgr = unsafe textInputManager {
        unsafe zwp_text_input_manager_v3_destroy(mgr)
        unsafe textInputManager = nil
      }
      if let mgr = unsafe cursorShapeManager {
        unsafe wp_cursor_shape_manager_v1_destroy(mgr)
        unsafe cursorShapeManager = nil
      }
      if let vp = unsafe viewporter {
        unsafe wp_viewporter_destroy(vp)
        unsafe viewporter = nil
      }
      if let fs = unsafe fractionalScaleManager {
        unsafe wp_fractional_scale_manager_v1_destroy(fs)
        unsafe fractionalScaleManager = nil
      }
      if let deco = unsafe decorationManager {
        unsafe zxdg_decoration_manager_v1_destroy(deco)
        unsafe decorationManager = nil
      }
      if let wm = unsafe xdgWmBase {
        unsafe xdg_wm_base_destroy(wm)
        unsafe xdgWmBase = nil
      }
      if let comp = unsafe wlCompositor {
        unsafe wl_compositor_destroy(comp)
        unsafe wlCompositor = nil
      }
      if let reg = unsafe wlRegistry {
        unsafe wl_registry_destroy(reg)
        unsafe wlRegistry = nil
      }
      if let disp = unsafe wlDisplay {
        unsafe wl_display_disconnect(disp)
        unsafe wlDisplay = nil
      }
    }

    @unsafe
    private func window(forSurface surface: OpaquePointer?) -> Window? {
      guard let surface = unsafe surface else { return nil }
      return windows.values.first { unsafe $0.wlSurface == surface }
    }

    // MARK: - Registry & Seat

    @unsafe
    func onRegistryGlobal(
      registry: OpaquePointer, name: UInt32, interface: String, version: UInt32
    ) {
      let selfPtr = unsafe Unmanaged.passUnretained(self).toOpaque()
      switch interface {
      case "wl_compositor":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wl_compositor_interface(), min(version, 6))
        unsafe wlCompositor = unsafe bound.map { OpaquePointer($0) }
      case "xdg_wm_base":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_xdg_wm_base_interface(), min(version, 6))
        if let wm = unsafe bound.map({ OpaquePointer($0) }) {
          unsafe xdgWmBase = unsafe wm
          _ = unsafe xdg_wm_base_add_listener(wm, &WaylandListeners.xdgWmBase, selfPtr)
        }
      case "wl_seat":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wl_seat_interface(), min(version, 9))
        if let seat = unsafe bound.map({ OpaquePointer($0) }) {
          unsafe wlSeat = unsafe seat
          _ = unsafe wl_seat_add_listener(seat, &WaylandListeners.seat, selfPtr)
        }
      case "zxdg_decoration_manager_v1":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_zxdg_decoration_manager_v1_interface(), min(version, 1))
        unsafe decorationManager = unsafe bound.map { OpaquePointer($0) }
      case "wp_fractional_scale_manager_v1":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wp_fractional_scale_manager_v1_interface(), min(version, 1))
        unsafe fractionalScaleManager = unsafe bound.map { OpaquePointer($0) }
      case "wp_viewporter":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wp_viewporter_interface(), min(version, 1))
        unsafe viewporter = unsafe bound.map { OpaquePointer($0) }
      case "wp_cursor_shape_manager_v1":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wp_cursor_shape_manager_v1_interface(), min(version, 1))
        unsafe cursorShapeManager = unsafe bound.map { OpaquePointer($0) }
      case "zwp_text_input_manager_v3":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_zwp_text_input_manager_v3_interface(), min(version, 1))
        unsafe textInputManager = unsafe bound.map { OpaquePointer($0) }
      case "wl_data_device_manager":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wl_data_device_manager_interface(), min(version, 3))
        unsafe dataDeviceManager = unsafe bound.map { OpaquePointer($0) }
      case "ext_session_lock_manager_v1":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_ext_session_lock_manager_v1_interface(), min(version, 1))
        unsafe sessionLockManager = unsafe bound.map { OpaquePointer($0) }
      case "zwlr_layer_shell_v1":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_zwlr_layer_shell_v1_interface(), min(version, 4))
        unsafe layerShell = unsafe bound.map { OpaquePointer($0) }
      case "wl_output":
        let bound = unsafe wl_registry_bind(
          registry, name, swift_wl_output_interface(), min(version, 4))
        if let output = unsafe bound.map({ OpaquePointer($0) }) {
          unsafe outputs[name] = unsafe output
          unsafe sessionLock?.addSurface(outputName: name, output: output)
        }
      default:
        break
      }
    }

    /// The global `name` is gone. Outputs alone are followed: every other global is kept for the life of the
    /// connection.
    func onRegistryGlobalRemove(name: UInt32) {
      guard let output = unsafe outputs.removeValue(forKey: name) else { return }
      sessionLock?.removeSurface(outputName: name)
      unsafe destroyOutput(output)
    }

    @unsafe
    private func destroyOutput(_ output: OpaquePointer) {
      if unsafe wl_output_get_version(output) >= UInt32(WL_OUTPUT_RELEASE_SINCE_VERSION) {
        unsafe wl_output_release(output)
      } else {
        unsafe wl_output_destroy(output)
      }
    }

    @unsafe
    func onSeatCapabilities(seat: OpaquePointer, capabilities: UInt32) {
      let selfPtr = unsafe Unmanaged.passUnretained(self).toOpaque()
      let hasPointer = (capabilities & WL_SEAT_CAPABILITY_POINTER.rawValue) != 0
      if hasPointer, unsafe wlPointer == nil {
        if let ptr = unsafe wl_seat_get_pointer(seat) {
          unsafe wlPointer = unsafe ptr
          _ = unsafe wl_pointer_add_listener(ptr, &WaylandListeners.pointer, selfPtr)
          if let mgr = unsafe cursorShapeManager {
            unsafe cursorShapeDevice = unsafe wp_cursor_shape_manager_v1_get_pointer(mgr, ptr)
          }
        }
      } else if !hasPointer, let ptr = unsafe wlPointer {
        if let dev = unsafe cursorShapeDevice {
          unsafe wp_cursor_shape_device_v1_destroy(dev)
          unsafe cursorShapeDevice = nil
        }
        unsafe wl_pointer_destroy(ptr)
        unsafe wlPointer = nil
        sentPointerCursor = nil
        lastPointerEnterSerial = 0
      }

      let hasKeyboard = (capabilities & WL_SEAT_CAPABILITY_KEYBOARD.rawValue) != 0
      if hasKeyboard, unsafe wlKeyboard == nil {
        if let kbd = unsafe wl_seat_get_keyboard(seat) {
          unsafe wlKeyboard = unsafe kbd
          _ = unsafe wl_keyboard_add_listener(kbd, &WaylandListeners.keyboard, selfPtr)
        }
      } else if !hasKeyboard, let kbd = unsafe wlKeyboard {
        releaseKeyboardWindow()
        unsafe wl_keyboard_destroy(kbd)
        unsafe wlKeyboard = nil
      }
    }

    // MARK: - Pointer

    /// Has the pointer show what `window` wants of it, where the pointer is in that window: nothing where its cursor is
    /// hidden, else its shape. A compositor with no `wp_cursor_shape_v1` is sent nothing at all: this client has no
    /// cursor image of its own, so a cursor it hid there could not be shown again.
    func updatePointerCursor(for window: Window) {
      guard pointerWindow === window, lastPointerEnterSerial != 0, let pointer = unsafe wlPointer,
        let device = unsafe cursorShapeDevice
      else { return }
      let wanted: PointerCursor =
        window.isCursorHidden ? .hidden : .shape(window.shownCursorShape)
      guard wanted != sentPointerCursor else { return }
      sentPointerCursor = wanted
      switch wanted {
      case .hidden:
        unsafe wl_pointer_set_cursor(pointer, lastPointerEnterSerial, nil, 0, 0)
      case .shape(let shape):
        unsafe wp_cursor_shape_device_v1_set_shape(
          device, lastPointerEnterSerial, shape.waylandShapeValue)
      }
    }

    @unsafe
    func onPointerEnter(surface: OpaquePointer, serial: UInt32, x: Double, y: Double) {
      lastPointerEnterSerial = serial
      lastInputSerial = serial
      // The compositor keeps nothing of what an earlier entry set.
      sentPointerCursor = nil
      guard let target = unsafe window(forSurface: surface) else { return }
      pointerWindow = target
      target.handlePointerEnter(at: target.geometry.point(surfaceX: x, surfaceY: y))
    }

    @unsafe
    func onPointerLeave(surface: OpaquePointer?, serial: UInt32) {
      _ = serial
      if let target = unsafe window(forSurface: surface) ?? pointerWindow {
        target.handlePointerLeave()
      }
      pointerWindow = nil
    }

    func onPointerMotion(time: UInt32, x: Double, y: Double) {
      _ = time
      guard let target = pointerWindow else { return }
      unsafe target.handlePointerMotion(
        at: target.geometry.point(surfaceX: x, surfaceY: y), seat: wlSeat)
    }

    func onPointerButton(serial: UInt32, time: UInt32, button: UInt32, state: UInt32) {
      lastInputSerial = serial
      guard let target = pointerWindow else { return }
      let mapped: PointerButton
      switch button {
      case 0x110: mapped = .primary  // BTN_LEFT
      case 0x111: mapped = .secondary  // BTN_RIGHT
      case 0x112: mapped = .middle  // BTN_MIDDLE
      default: return
      }
      let pressed = (state == WL_POINTER_BUTTON_STATE_PRESSED.rawValue)
      unsafe target.handlePointerButton(
        button: mapped, pressed: pressed, serial: serial, time: time, seat: wlSeat)
    }

    func onPointerAxis(time: UInt32, axis: UInt32, value: Double) {
      _ = time
      hasPendingScroll = true
      if axis == WL_POINTER_AXIS_HORIZONTAL_SCROLL.rawValue {
        pendingScrollX += value
      } else {
        pendingScrollY += value
      }
    }

    func onPointerAxisValue120(axis: UInt32, value120: Int32) {
      hasPendingScroll = true
      let delta = Double(value120) / 120.0 * 15.0
      if axis == WL_POINTER_AXIS_HORIZONTAL_SCROLL.rawValue {
        pendingScrollX = delta
      } else {
        pendingScrollY = delta
      }
    }

    func onPointerFrame() {
      guard hasPendingScroll else { return }
      let dx = pendingScrollX
      let dy = pendingScrollY
      pendingScrollX = 0
      pendingScrollY = 0
      hasPendingScroll = false
      pointerWindow?.handlePointerScroll(deltaX: dx, deltaY: dy)
    }

    // MARK: - Keyboard

    func onKeyboardKeymap(format: UInt32, fd: Int32, size: UInt32) {
      keyboard.applyKeymap(format: format, fd: fd, size: size)
    }

    @unsafe
    func onKeyboardEnter(surface: OpaquePointer?, serial: UInt32) {
      lastInputSerial = serial
      // A surface destroyed while it had the keyboard may get no `leave`.
      releaseKeyboardWindow()
      keyboardWindow = unsafe window(forSurface: surface)
    }

    /// The keyboard leaves the window it was in, if that window is still there.
    private func releaseKeyboardWindow() {
      for event in keyboard.release() { keyboardWindow?.dispatchEvent(event) }
      keyboardWindow = nil
    }

    @unsafe
    func onKeyboardLeave(surface: OpaquePointer?, serial: UInt32) {
      _ = serial
      _ = unsafe surface
      releaseKeyboardWindow()
    }

    func onKeyboardKey(serial: UInt32, time: UInt32, key: UInt32, state: UInt32) {
      _ = time
      lastInputSerial = serial
      let pressed = (state == WL_KEYBOARD_KEY_STATE_PRESSED.rawValue)
      let events = keyboard.handleKey(evdevKeycode: key, pressed: pressed)
      if let target = keyboardWindow {
        for event in events { target.dispatchEvent(event) }
      }
    }

    func onKeyboardModifiers(
      serial: UInt32, depressed: UInt32, latched: UInt32, locked: UInt32, group: UInt32
    ) {
      _ = serial
      let events = keyboard.applyModifiers(
        depressed: depressed, latched: latched, locked: locked, group: group)
      if let target = keyboardWindow {
        for event in events { target.dispatchEvent(event) }
      }
    }

    func onKeyboardRepeatInfo(rate: Int32, delay: Int32) {
      keyboard.setRepeatInfo(rate: rate, delay: delay)
    }

    // MARK: - Text Input v3 (CJK IME)

    /// The focused text input of `window` wants the input method at `cursorRect`, in logical surface coordinates. The
    /// wish is kept for the next `enter` when the input method is not in `window`'s surface now.
    func enableTextInput(
      for window: Window, cursorRect: PortableSwiftUI.Rect, purpose: TextInputPurpose,
      surroundingText: TextInputSurroundingText?
    ) {
      desiredTextInputWindow = window
      desiredTextInputCursorRect = cursorRect
      desiredTextInputPurpose = purpose
      desiredTextInputSurroundingText = surroundingText
      textInputState.setEnabled(true)
      guard let ti = unsafe textInput, enteredTextInputWindow === window else { return }
      unsafe commitWaylandTextInputState(
        ti: ti, enable: true, cursorRect: cursorRect, purpose: purpose,
        surroundingText: surroundingText)
    }

    /// The focused text input of `window` moved its caret or changed its surrounding text.
    func updateTextInput(
      for window: Window, cursorRect: PortableSwiftUI.Rect, purpose: TextInputPurpose,
      surroundingText: TextInputSurroundingText?
    ) {
      guard desiredTextInputWindow === window || desiredTextInputWindow == nil else { return }
      desiredTextInputCursorRect = cursorRect
      desiredTextInputPurpose = purpose
      desiredTextInputSurroundingText = surroundingText
      guard let ti = unsafe textInput, enteredTextInputWindow === window, textInputState.isEnabled
      else {
        return
      }
      unsafe commitWaylandTextInputState(
        ti: ti, enable: false, cursorRect: cursorRect, purpose: purpose,
        surroundingText: surroundingText)
    }

    /// Another text input of `window` took the session, or the input method is to drop what it holds: the state is
    /// disabled and committed, then enabled and committed again with the new state.
    func resetTextInput(
      for window: Window, cursorRect: PortableSwiftUI.Rect, purpose: TextInputPurpose,
      surroundingText: TextInputSurroundingText?
    ) {
      desiredTextInputWindow = window
      desiredTextInputCursorRect = cursorRect
      desiredTextInputPurpose = purpose
      desiredTextInputSurroundingText = surroundingText
      textInputState.setEnabled(true)
      guard let ti = unsafe textInput, enteredTextInputWindow === window else { return }
      unsafe zwp_text_input_v3_disable(ti)
      unsafe zwp_text_input_v3_commit(ti)
      textInputState.recordCommitRequest(cursorRectangle: nil)
      unsafe commitWaylandTextInputState(
        ti: ti, enable: true, cursorRect: cursorRect, purpose: purpose,
        surroundingText: surroundingText)
    }

    /// `window` has no focused text input any more.
    func disableTextInput(for window: Window) {
      guard desiredTextInputWindow === window else { return }
      desiredTextInputWindow = nil
      textInputState.setEnabled(false)
      guard let ti = unsafe textInput, enteredTextInputWindow === window else { return }
      unsafe zwp_text_input_v3_disable(ti)
      unsafe zwp_text_input_v3_commit(ti)
      textInputState.recordCommitRequest(cursorRectangle: nil)
    }

    /// Sends the state of a text input as one `zwp_text_input_v3` double-buffered commit: `enable` when asked, the
    /// content type by `purpose`, the surrounding text unless the purpose is `.password`, and the cursor rectangle.
    @unsafe
    private func commitWaylandTextInputState(
      ti: OpaquePointer,
      enable: Bool,
      cursorRect: PortableSwiftUI.Rect,
      purpose: TextInputPurpose,
      surroundingText: TextInputSurroundingText?
    ) {
      if enable {
        unsafe zwp_text_input_v3_enable(ti)
      }
      let hint: UInt32
      let purposeCode: UInt32
      switch purpose {
      case .normal, .search:
        hint = ZWP_TEXT_INPUT_V3_CONTENT_HINT_NONE.rawValue
        purposeCode = ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NORMAL.rawValue
      case .password:
        hint =
          ZWP_TEXT_INPUT_V3_CONTENT_HINT_SENSITIVE_DATA.rawValue
          | ZWP_TEXT_INPUT_V3_CONTENT_HINT_HIDDEN_TEXT.rawValue
        purposeCode = ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PASSWORD.rawValue
      }
      unsafe zwp_text_input_v3_set_content_type(ti, hint, purposeCode)
      if purpose != .password, let surrounding = surroundingText {
        surrounding.text.withCString { cStr in
          unsafe zwp_text_input_v3_set_surrounding_text(
            ti, cStr, Int32(surrounding.cursorUTF8), Int32(surrounding.anchorUTF8))
        }
        unsafe zwp_text_input_v3_set_text_change_cause(
          ti, ZWP_TEXT_INPUT_V3_CHANGE_CAUSE_OTHER.rawValue)
      }
      unsafe zwp_text_input_v3_set_cursor_rectangle(
        ti, Int32(cursorRect.x.rounded()), Int32(cursorRect.y.rounded()),
        max(1, Int32(cursorRect.width.rounded())), max(1, Int32(cursorRect.height.rounded())))
      unsafe zwp_text_input_v3_commit(ti)
      textInputState.recordCommitRequest(
        cursorRectangle: cursorRect,
        purpose: purpose,
        surroundingText: .some(purpose == .password ? nil : surroundingText))
    }

    /// The input method entered `surface`: the wish of that surface's window is sent now, when there is one.
    @unsafe
    func onTextInputEnter(surface: OpaquePointer?) {
      enteredTextInputWindow = unsafe window(forSurface: surface)
      textInputState.enter()
      guard let entered = enteredTextInputWindow, desiredTextInputWindow === entered,
        textInputState.isEnabled, let ti = unsafe textInput
      else {
        return
      }
      unsafe commitWaylandTextInputState(
        ti: ti,
        enable: true,
        cursorRect: desiredTextInputCursorRect,
        purpose: desiredTextInputPurpose,
        surroundingText: desiredTextInputSurroundingText)
    }

    /// The input method left `surface`. The window's wish stays, so that the next `enter` sends it again.
    @unsafe
    func onTextInputLeave(surface: OpaquePointer?) {
      _ = unsafe surface
      let events = textInputState.leave()
      if let target = enteredTextInputWindow {
        for event in events { target.dispatchEvent(event) }
      }
      enteredTextInputWindow = nil
    }

    func onTextInputPreedit(text: String?, cursorBegin: Int32, cursorEnd: Int32) {
      textInputState.receivePreedit(text: text, cursorBegin: cursorBegin, cursorEnd: cursorEnd)
    }

    func onTextInputCommit(text: String?) {
      textInputState.receiveCommit(text: text)
    }

    func onTextInputDeleteSurrounding(before: UInt32, after: UInt32) {
      textInputState.receiveDeleteSurroundingText(before: before, after: after)
    }

    func onTextInputDone(serial: UInt32) {
      let events = textInputState.done(serial: serial)
      if let target = enteredTextInputWindow {
        for event in events { target.dispatchEvent(event) }
      }
    }
  #elseif os(Windows)
    private func context() throws -> Context {
      if let madeContext { return madeContext }
      let context = try Context.vulkan(
        instanceExtensions: ["VK_KHR_surface", "VK_KHR_win32_surface"])
      madeContext = context
      return context
    }
  #endif
}

#if os(Linux)
  private enum PointerCursor: Equatable {
    case hidden
    case shape(CursorShape)
  }
#endif
