import Foundation

/// A rectangle the compositor sent an input method in surface-local coordinates of the input method's popup surface.
public struct InputMethodV2Rectangle: Hashable, Sendable {
  public var x: Int32
  public var y: Int32
  public var width: Int32
  public var height: Int32

  public init(x: Int32, y: Int32, width: Int32, height: Int32) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }
}

/// What a compositor told an input method about the text input it serves, as of the last `done` event: what
/// `zwp_input_method_v2` double-buffers is applied there, as the protocol asks of the input method.
public struct InputMethodV2Snapshot: Equatable, Sendable {
  /// How many `activate` events came.
  public var activateCount = 0
  /// How many `deactivate` events came.
  public var deactivateCount = 0
  /// The input method is active: a text input is served.
  public var isActive = false
  /// How many `done` events came, which `commit` sends back as its serial.
  public var doneSerial: UInt32 = 0
  /// The surrounding text applied by the last `done`: `nil` when that batch sent none, as for a password field.
  public var surroundingText: String?
  public var surroundingCursor: UInt32 = 0
  public var surroundingAnchor: UInt32 = 0
  /// The `zwp_text_input_v3.content_hint` bits applied by the last `done`.
  public var contentHint: UInt32 = 0
  /// The `zwp_text_input_v3.content_purpose` applied by the last `done`.
  public var contentPurpose: UInt32 = 0
  /// The last `text_input_rectangle` of the popup surface, applied as it came.
  public var textInputRectangle: InputMethodV2Rectangle?

  public init() {}
}

/// A failure of the input method driver: a compositor that gave no protocol, a protocol error, or a closed display.
public struct InputMethodV2Error: Error, CustomStringConvertible, Sendable {
  public let description: String

  public init(_ description: String) {
    self.description = description
  }
}

#if os(Linux)
  import CTestInputMethodV2
  import CWayland
  import Glibc

  /// A test's own input method on the Wayland display of the process's environment: a second connection to the
  /// compositor, beside the application's, through which `zwp_input_method_v2` drives the application's
  /// `zwp_text_input_v3` over the real socket. The compositor relays between the two.
  ///
  /// The driver owns its connection and reads it in `pump(timeoutMs:)` alone, which never waits longer than the
  /// milliseconds given: a probe on `@MainActor` calls it between its own waits, and the application's loop serves
  /// its events in between. No thread, lock or shared state is involved.
  @MainActor
  @safe
  public final class WaylandInputMethodV2Driver {
    private var display: OpaquePointer?
    private var registry: OpaquePointer?
    private var compositor: OpaquePointer?
    private var shm: OpaquePointer?
    private var seat: OpaquePointer?
    private var manager: OpaquePointer?
    private var inputMethod: OpaquePointer?
    private var surface: OpaquePointer?
    private var popup: OpaquePointer?
    private var popupBuffer: OpaquePointer?
    private var globals: [(name: UInt32, interface: String, version: UInt32)] = []
    /// The connection's socket, which `shutdown()` closes: `isOpen(_:)` tells whether it did.
    private var socket: Int32 = -1

    private var applied = InputMethodV2Snapshot()
    /// What came since the last `done`, which the next one applies.
    private var pendingActive: Bool?
    private var pendingSurrounding: (text: String, cursor: UInt32, anchor: UInt32)?
    private var pendingContentType: (hint: UInt32, purpose: UInt32)?
    /// The first failure of a request, which `pump` throws: the requests themselves cannot.
    private var failure: (any Error)?

    /// The side and the one pixel of the popup's buffer. A compositor sends `text_input_rectangle` to a popup of the
    /// input method once the popup has committed a buffer.
    private static let popupPixel: UInt32 = 0

    public init() {}

    /// Connects to `WAYLAND_DISPLAY` of the environment, binds the globals, makes the input method of the seat and its
    /// popup surface, and commits a buffer on the popup.
    public func start() throws {
      guard unsafe display == nil else {
        throw InputMethodV2Error(
          "WaylandInputMethodV2Driver.start() was called on a started driver")
      }
      // A compositor that closed the socket makes `wl_display_flush` fail with EPIPE, which ends the process by default.
      _ = signal(SIGPIPE, SIG_IGN)
      guard let connected = unsafe wl_display_connect(nil) else {
        let code = errno
        let reason = code != 0 ? unsafe String(cString: strerror(code)) : "no WAYLAND_DISPLAY"
        throw InputMethodV2Error("wl_display_connect failed: \(reason)")
      }
      unsafe display = unsafe connected
      socket = unsafe wl_display_get_fd(connected)
      do {
        try makeInputMethod()
      } catch {
        shutdown()
        throw error
      }
    }

    /// Binds the globals of the registry, makes the input method of the seat and its popup surface, and commits a
    /// buffer on the popup, in the connection `start()` made.
    private func makeInputMethod() throws {
      guard let connected = unsafe display else {
        throw InputMethodV2Error(
          "WaylandInputMethodV2Driver.makeInputMethod was called before start()")
      }
      guard let madeRegistry = unsafe wl_display_get_registry(connected) else {
        throw InputMethodV2Error("wl_display_get_registry returned null")
      }
      unsafe registry = unsafe madeRegistry
      _ = unsafe wl_registry_add_listener(
        madeRegistry, &Listeners.registry, unsafe Unmanaged.passUnretained(self).toOpaque())
      // The first roundtrip brings the globals, the second what binding them answers.
      if unsafe wl_display_roundtrip(connected) < 0 { throw displayError("wl_display_roundtrip") }
      try bindGlobals()
      if unsafe wl_display_roundtrip(connected) < 0 { throw displayError("wl_display_roundtrip") }
    }

    /// Reads what the compositor sent, waiting for it at most `timeoutMs` milliseconds, and applies it. A closed
    /// display or a protocol error is thrown here, with the message the compositor sent.
    public func pump(timeoutMs: Int32 = 0) throws {
      if let failure { throw failure }
      guard let display = unsafe display else {
        throw InputMethodV2Error("WaylandInputMethodV2Driver.pump was called before start()")
      }
      while unsafe wl_display_prepare_read(display) != 0 {
        if unsafe wl_display_dispatch_pending(display) < 0 {
          throw displayError("wl_display_dispatch_pending")
        }
      }
      let needWrite = try flush()
      if needWrite {
        unsafe wl_display_cancel_read(display)
        return
      }
      var fds = [pollfd(fd: unsafe wl_display_get_fd(display), events: Int16(POLLIN), revents: 0)]
      let ready = unsafe poll(&fds, nfds_t(1), timeoutMs)
      if ready < 0 {
        unsafe wl_display_cancel_read(display)
        if errno == EINTR { return }
        throw systemError("poll")
      }
      if (fds[0].revents & Int16(POLLIN)) != 0 {
        if unsafe wl_display_read_events(display) < 0 {
          throw displayError("wl_display_read_events")
        }
      } else {
        unsafe wl_display_cancel_read(display)
      }
      if (fds[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 { throw displayError("poll") }
      if unsafe wl_display_dispatch_pending(display) < 0 {
        throw displayError("wl_display_dispatch_pending")
      }
      if let failure { throw failure }
    }

    /// Replaces the pre-edit by `text`, with its cursor from `cursorBegin` to `cursorEnd` in UTF-8 bytes, and applies
    /// it: `zwp_input_method_v2.set_preedit_string` and `commit`.
    public func sendPreedit(_ text: String, cursorBegin: Int32, cursorEnd: Int32) {
      guard let inputMethod = unsafe inputMethod else {
        fatalError("WaylandInputMethodV2Driver.sendPreedit was called before start()")
      }
      text.withCString { pointer in
        unsafe zwp_input_method_v2_set_preedit_string(inputMethod, pointer, cursorBegin, cursorEnd)
      }
      unsafe zwp_input_method_v2_commit(inputMethod, applied.doneSerial)
      flushSent()
    }

    /// Inserts `text` at the caret and applies it: `zwp_input_method_v2.commit_string` and `commit`.
    public func sendCommit(_ text: String) {
      guard let inputMethod = unsafe inputMethod else {
        fatalError("WaylandInputMethodV2Driver.sendCommit was called before start()")
      }
      text.withCString { pointer in
        unsafe zwp_input_method_v2_commit_string(inputMethod, pointer)
      }
      unsafe zwp_input_method_v2_commit(inputMethod, applied.doneSerial)
      flushSent()
    }

    /// Deletes `before` bytes before the selection and `after` bytes after it, then inserts `text`, and applies both:
    /// `zwp_input_method_v2.delete_surrounding_text`, `commit_string` and `commit`.
    public func sendDeleteSurroundingAndCommit(before: UInt32, after: UInt32, commit: String) {
      guard let inputMethod = unsafe inputMethod else {
        fatalError(
          "WaylandInputMethodV2Driver.sendDeleteSurroundingAndCommit was called before start()")
      }
      unsafe zwp_input_method_v2_delete_surrounding_text(inputMethod, before, after)
      commit.withCString { pointer in
        unsafe zwp_input_method_v2_commit_string(inputMethod, pointer)
      }
      unsafe zwp_input_method_v2_commit(inputMethod, applied.doneSerial)
      flushSent()
    }

    /// What the compositor has applied so far.
    public func snapshot() -> InputMethodV2Snapshot {
      applied
    }

    /// The connection's socket while the driver is started, or -1: `shutdown()` closes it, as `isOpen(_:)` shows.
    public var socketDescriptor: Int32 { socket }

    /// Whether file descriptor `descriptor` is still open in this process.
    public static func isOpen(_ descriptor: Int32) -> Bool {
      descriptor >= 0 && fcntl(descriptor, F_GETFD) >= 0
    }

    /// Destroys the popup, its surface and buffer, the input method, its manager, the seat, the compositor and the
    /// registry, and closes the connection. A driver that was not started, or was shut down, is left as it is.
    public func shutdown() {
      // The popup's surface must outlive the popup object: the protocol makes its destruction before that an error.
      if let popup = unsafe popup { unsafe zwp_input_popup_surface_v2_destroy(popup) }
      if let buffer = unsafe popupBuffer { unsafe wl_buffer_destroy(buffer) }
      if let surface = unsafe surface { unsafe wl_surface_destroy(surface) }
      if let inputMethod = unsafe inputMethod { unsafe zwp_input_method_v2_destroy(inputMethod) }
      if let manager = unsafe manager { unsafe zwp_input_method_manager_v2_destroy(manager) }
      if let seat = unsafe seat { unsafe wl_seat_destroy(seat) }
      if let compositor = unsafe compositor { unsafe wl_compositor_destroy(compositor) }
      if let shm = unsafe shm { unsafe wl_shm_destroy(shm) }
      if let registry = unsafe registry { unsafe wl_registry_destroy(registry) }
      if let display = unsafe display { unsafe wl_display_disconnect(display) }
      unsafe popup = nil
      unsafe popupBuffer = nil
      unsafe surface = nil
      unsafe inputMethod = nil
      unsafe manager = nil
      unsafe seat = nil
      unsafe compositor = nil
      unsafe shm = nil
      unsafe registry = nil
      unsafe display = nil
      socket = -1
      applied = InputMethodV2Snapshot()
      globals = []
    }

    // MARK: - Connection

    private func bindGlobals() throws {
      func bind(_ interface: String, _ version: UInt32, _ reference: UnsafePointer<wl_interface>)
        -> OpaquePointer?
      {
        guard let global = globals.first(where: { $0.interface == interface }) else { return nil }
        return unsafe wl_registry_bind(
          unsafe registry, global.name, reference, min(global.version, version)
        ).map { OpaquePointer($0) }
      }
      guard let compositor = unsafe bind("wl_compositor", 1, swift_test_wl_compositor_interface()),
        let shm = unsafe bind("wl_shm", 1, swift_test_wl_shm_interface()),
        let seat = unsafe bind("wl_seat", 1, swift_test_wl_seat_interface()),
        let manager = unsafe bind(
          "zwp_input_method_manager_v2", 1, swift_test_zwp_input_method_manager_v2_interface())
      else {
        let names = globals.map(\.interface).sorted().joined(separator: ", ")
        throw InputMethodV2Error(
          "the compositor gives none of wl_compositor, wl_shm, wl_seat and zwp_input_method_manager_v2 together; it advertises: \(names)"
        )
      }
      unsafe self.compositor = unsafe compositor
      unsafe self.shm = unsafe shm
      unsafe self.seat = unsafe seat
      unsafe self.manager = unsafe manager
      let selfPointer = unsafe Unmanaged.passUnretained(self).toOpaque()
      // Neither the shared memory's formats nor the seat's capabilities are read; a listener keeps their events from
      // being sent to none.
      _ = unsafe wl_shm_add_listener(shm, &Listeners.shm, nil)
      _ = unsafe wl_seat_add_listener(seat, &Listeners.seat, nil)

      guard let inputMethod = unsafe zwp_input_method_manager_v2_get_input_method(manager, seat)
      else {
        throw InputMethodV2Error("zwp_input_method_manager_v2_get_input_method returned null")
      }
      unsafe self.inputMethod = unsafe inputMethod
      _ = unsafe zwp_input_method_v2_add_listener(inputMethod, &Listeners.inputMethod, selfPointer)

      guard let surface = unsafe wl_compositor_create_surface(compositor),
        let popup = unsafe zwp_input_method_v2_get_input_popup_surface(inputMethod, surface)
      else {
        throw InputMethodV2Error(
          "wl_compositor_create_surface or get_input_popup_surface returned null")
      }
      unsafe self.surface = unsafe surface
      unsafe self.popup = unsafe popup
      _ = unsafe zwp_input_popup_surface_v2_add_listener(popup, &Listeners.popup, selfPointer)
      try commitPopupBuffer()
    }

    /// Gives the popup a buffer of one transparent pixel and commits it, so the compositor maps the popup.
    private func commitPopupBuffer() throws {
      guard let shm = unsafe shm, let surface = unsafe surface else { return }
      let descriptor = unsafe swift_test_memfd_create("portable-swiftui-input-method-popup")
      guard descriptor >= 0 else { throw systemError("memfd_create") }
      defer { close(descriptor) }
      var pixel = Self.popupPixel
      guard ftruncate(descriptor, off_t(MemoryLayout<UInt32>.size)) == 0,
        unsafe write(descriptor, &pixel, MemoryLayout<UInt32>.size) == MemoryLayout<UInt32>.size
      else {
        throw systemError("ftruncate or write on the popup's memfd")
      }
      guard let pool = unsafe wl_shm_create_pool(shm, descriptor, Int32(MemoryLayout<UInt32>.size)),
        let buffer = unsafe wl_shm_pool_create_buffer(
          pool, 0, 1, 1, Int32(MemoryLayout<UInt32>.size), WL_SHM_FORMAT_ARGB8888.rawValue)
      else {
        throw InputMethodV2Error("wl_shm_create_pool or wl_shm_pool_create_buffer returned null")
      }
      unsafe wl_shm_pool_destroy(pool)
      unsafe popupBuffer = unsafe buffer
      unsafe wl_surface_attach(surface, buffer, 0, 0)
      unsafe wl_surface_damage(surface, 0, 0, 1, 1)
      unsafe wl_surface_commit(surface)
      _ = try flush()
    }

    /// Sends what the requests queued. Returns whether the socket took nothing more, which the next `pump` sends.
    private func flush() throws -> Bool {
      guard let display = unsafe display else { return false }
      while true {
        if unsafe wl_display_flush(display) >= 0 { return false }
        let code = errno
        if code == EAGAIN { return true }
        if code == EINTR { continue }
        throw systemError("wl_display_flush")
      }
    }

    /// Sends the requests a `send…` queued, keeping a failure for `pump` to throw.
    private func flushSent() {
      do {
        _ = try flush()
      } catch {
        if failure == nil { failure = error }
      }
    }

    private func displayError(_ function: String) -> InputMethodV2Error {
      guard let display = unsafe display else {
        return InputMethodV2Error("\(function): the display is not connected")
      }
      var interface: UnsafePointer<wl_interface>? = nil
      var id: UInt32 = 0
      let protocolError = unsafe wl_display_get_protocol_error(display, &interface, &id)
      if protocolError != 0 {
        var name = "unknown"
        if let interface = unsafe interface {
          name = unsafe String(cString: interface.pointee.name)
        }
        return InputMethodV2Error(
          "\(function): the compositor sent protocol error \(protocolError) on \(name)@\(id)")
      }
      let code = unsafe wl_display_get_error(display)
      let reason =
        code != 0 ? unsafe String(cString: strerror(code)) : "the compositor disconnected"
      return InputMethodV2Error("\(function): \(reason)")
    }

    private func systemError(_ function: String) -> InputMethodV2Error {
      let code = errno
      let reason = code != 0 ? unsafe String(cString: strerror(code)) : "unknown error"
      return InputMethodV2Error("\(function): \(reason)")
    }

    // MARK: - Events

    fileprivate func onRegistryGlobal(name: UInt32, interface: String, version: UInt32) {
      globals.append((name, interface, version))
    }

    /// Counts the event, and marks the input method active from the next `done`, as the event is double-buffered.
    fileprivate func onActivate() {
      applied.activateCount += 1
      pendingActive = true
    }

    /// Counts the event, and marks the input method inactive from the next `done`.
    fileprivate func onDeactivate() {
      applied.deactivateCount += 1
      pendingActive = false
    }

    fileprivate func onSurroundingText(_ text: String, cursor: UInt32, anchor: UInt32) {
      pendingSurrounding = (text, cursor, anchor)
    }

    fileprivate func onContentType(hint: UInt32, purpose: UInt32) {
      pendingContentType = (hint, purpose)
    }

    fileprivate func onTextInputRectangle(x: Int32, y: Int32, width: Int32, height: Int32) {
      applied.textInputRectangle = InputMethodV2Rectangle(x: x, y: y, width: width, height: height)
    }

    /// Applies what came since the last `done`, in its order: the surrounding text, or none when the batch sent none;
    /// the content type, when the batch sent one; and activation, which `activate` resets the content type before.
    fileprivate func onDone() {
      applied.doneSerial &+= 1
      if let active = pendingActive {
        if active {
          applied.contentHint = 0
          applied.contentPurpose = 0
        }
        applied.isActive = active
        pendingActive = nil
      }
      applied.surroundingText = pendingSurrounding?.text
      applied.surroundingCursor = pendingSurrounding?.cursor ?? 0
      applied.surroundingAnchor = pendingSurrounding?.anchor ?? 0
      pendingSurrounding = nil
      if let pendingContentType {
        applied.contentHint = pendingContentType.hint
        applied.contentPurpose = pendingContentType.purpose
        self.pendingContentType = nil
      }
    }

    fileprivate func onUnavailable() {
      if failure == nil {
        failure = InputMethodV2Error(
          "the compositor sent zwp_input_method_v2.unavailable: another input method holds the seat"
        )
      }
    }
  }

  /// Wayland keeps the address of a listener table for the life of the proxy, so the tables are static.
  @MainActor
  private enum Listeners {
    static var registry = unsafe wl_registry_listener(
      global: { data, _, name, interface, version in
        guard let data = unsafe data, let interface = unsafe interface else { return }
        let interfaceName = unsafe String(cString: interface)
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        // The driver reads its display in `pump` alone, on `@MainActor`, which is the thread this runs on.
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onRegistryGlobal(name: name, interface: interfaceName, version: version)
        }
      },
      global_remove: { _, _, _ in })

    static var shm = unsafe wl_shm_listener(format: { _, _, _ in })

    static var seat = unsafe wl_seat_listener(capabilities: { _, _, _ in }, name: { _, _, _ in })

    static var inputMethod = unsafe zwp_input_method_v2_listener(
      activate: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onActivate()
        }
      },
      deactivate: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onDeactivate()
        }
      },
      surrounding_text: { data, _, text, cursor, anchor in
        guard let data = unsafe data else { return }
        let text = unsafe text.map { unsafe String(cString: $0) } ?? ""
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onSurroundingText(text, cursor: cursor, anchor: anchor)
        }
      },
      text_change_cause: { _, _, _ in },
      content_type: { data, _, hint, purpose in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onContentType(hint: hint, purpose: purpose)
        }
      },
      done: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onDone()
        }
      },
      unavailable: { data, _ in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onUnavailable()
        }
      })

    static var popup = unsafe zwp_input_popup_surface_v2_listener(
      text_input_rectangle: { data, _, x, y, width, height in
        guard let data = unsafe data else { return }
        nonisolated(unsafe) let dataPtr: UnsafeMutableRawPointer = unsafe data
        MainActor.assumeIsolated {
          let driver = unsafe Unmanaged<WaylandInputMethodV2Driver>.fromOpaque(dataPtr)
            .takeUnretainedValue()
          driver.onTextInputRectangle(x: x, y: y, width: width, height: height)
        }
      })
  }
#else
  /// Linux alone has Wayland: on Windows every call says so, and a probe that needs the driver is run on Linux alone.
  @MainActor
  public final class WaylandInputMethodV2Driver {
    public init() {}

    public func start() throws {
      throw InputMethodV2Error("the Wayland input method driver exists on Linux alone")
    }

    public func pump(timeoutMs: Int32 = 0) throws {
      throw InputMethodV2Error("the Wayland input method driver exists on Linux alone")
    }

    public func sendPreedit(_ text: String, cursorBegin: Int32, cursorEnd: Int32) {}

    public func sendCommit(_ text: String) {}

    public func sendDeleteSurroundingAndCommit(before: UInt32, after: UInt32, commit: String) {}

    public func snapshot() -> InputMethodV2Snapshot {
      InputMethodV2Snapshot()
    }

    public var socketDescriptor: Int32 { -1 }

    public static func isOpen(_ descriptor: Int32) -> Bool { false }

    public func shutdown() {}
  }
#endif
