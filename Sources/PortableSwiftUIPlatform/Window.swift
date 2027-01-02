import Impeller
public import PortableSwiftUI
import PortableSwiftUIImpeller

#if os(Linux)
  import CVulkan
  import CWayland
  import CWaylandProtocols
#elseif os(Windows)
  import CVulkan
  import WinSDK
#endif

@MainActor
@safe
public final class Window {
  #if os(Linux)
    var wlSurface: OpaquePointer?
    private var wlDisplay: OpaquePointer?
    private var xdgSurface: OpaquePointer?
    private var xdgToplevel: OpaquePointer?
    private var toplevelDecoration: OpaquePointer?
    private var fractionalScale: OpaquePointer?
    private var viewport: OpaquePointer?
    private var frameCallback: OpaquePointer?
    private var frameCallbackPending = false
    private var isConfigured = false
    private var pendingConfigureWidth: Int32 = 0
    private var pendingConfigureHeight: Int32 = 0
    private var pendingConfigureStates: [UInt32] = []
    private var lastPointerPosition = PortableSwiftUI.Point(x: 0, y: 0)
    private var pendingTitlebarMoveSerial: UInt32?
    private var pendingTitlebarPressPoint: PortableSwiftUI.Point?
    private var isDraggingContent = false
    private var titlebarClickTracker = TitlebarClickTracker()
    private var textInputActive = false
    private var lastCaretInSurface = PortableSwiftUI.Rect(x: 0, y: 0, width: 1, height: 1)
    private var fullscreenReturnSize = FullscreenReturnSize()
    private unowned let application: Application
  #elseif os(Windows)
    var hwnd: HWND?
    private var hinstance: HINSTANCE?
    var lastPointerPosition = PortableSwiftUI.Point(x: 0, y: 0)
    var isDraggingContent = false
    var isTrackingMouseLeave = false
    private var textInputActive = false
    var lastCaretInSurface = PortableSwiftUI.Rect(x: 0, y: 0, width: 1, height: 1)
    /// What the window keeps of itself while it is fullscreen: its style and placement to put back.
    var fullscreen = Win32FullscreenState()
    /// Whether the window is being moved into or out of fullscreen: the `WM_SIZE` that moving sends leaves
    /// `.chromeChanged` to the move, which sends it once when done.
    var isMovingForFullscreen = false
    /// The show command `show()` passes `ShowWindow`: `SW_SHOWMAXIMIZED` once a maximized window left fullscreen hidden.
    var showCommandOnceShown = UInt32(SW_SHOW)
    unowned let application: Application
  #endif

  /// The shape the window last asked for, kept while the chrome or a hidden cursor shows something else.
  package private(set) var currentCursorShape: CursorShape = .default
  /// What the chrome shows where the pointer last moved; nil over the content.
  private var chromeCursorShape: CursorShape?
  var shownCursorShape: CursorShape { chromeCursorShape ?? currentCursorShape }
  /// Whether the pointer shows no cursor while it is over this window.
  public private(set) var isCursorHidden = false
  /// Whether `Application.makeWindow` was asked for a window that blends; it says what a surface without alpha shows.
  public let isTransparent: Bool

  private var context: Context?
  private var encoder: SceneEncoder?
  let wake: () -> Void
  private var visibility = WindowVisibility()
  var needsDisplay = true
  var swapchain: VulkanSwapchain?

  public private(set) var geometry: WindowGeometry
  public private(set) var chromeState: WindowChromeState
  /// Font families used to render the centered title in the CSD titlebar. Leave empty to draw chrome without title text.
  public var titleFontFamilies: [String] = []
  /// How many frames have been presented.
  public private(set) var frameCount = 0

  public var onEvent: (WindowEvent) throws -> Void = { _ in }
  /// Returns content `DrawOp`s in content coordinates `(0, 0) ..< chromeLayout.contentRect.size`.
  public var onDraw: () throws -> [DrawOp] = { [] }

  public var isVisible: Bool { visibility.isVisible }

  public var chromeLayout: WindowChromeLayout {
    WindowChromeLayout(windowSize: geometry.size, state: chromeState)
  }

  /// The swapchain's current backing image pixel size; matches `geometry.pixels` after the first frame of a resize.
  public var imageSize: PortableSwiftUI.PixelSize? {
    swapchain?.imageSize.map { PortableSwiftUI.PixelSize(width: $0.width, height: $0.height) }
  }

  #if os(Linux)
    init(
      application: Application,
      title: String,
      size: PortableSwiftUI.Size,
      isTransparent: Bool,
      context: Context,
      encoder: SceneEncoder,
      wake: @escaping () -> Void
    ) throws {
      self.application = application
      self.isTransparent = isTransparent
      self.context = context
      self.encoder = encoder
      self.wake = wake
      self.geometry = WindowGeometry(size: size, pixelsPerPoint: 1.0)
      self.chromeState = WindowChromeState(title: title, isFocused: true)

      guard let display = unsafe application.wlDisplay else {
        throw PlatformError.connectionFailed(display: nil, reason: "Wayland display is closed")
      }
      guard let compositor = unsafe application.wlCompositor else {
        throw PlatformError.protocolMissing(name: "wl_compositor")
      }
      guard let xdgWmBase = unsafe application.xdgWmBase else {
        throw PlatformError.protocolMissing(name: "xdg_wm_base")
      }
      unsafe wlDisplay = unsafe display

      guard let surface = unsafe wl_compositor_create_surface(compositor) else {
        throw PlatformError.compositorError(
          function: "wl_compositor_create_surface", code: 0, reason: "returned null")
      }
      unsafe wlSurface = unsafe surface

      do {
        guard let xdgSurf = unsafe xdg_wm_base_get_xdg_surface(xdgWmBase, surface) else {
          throw PlatformError.compositorError(
            function: "xdg_wm_base_get_xdg_surface", code: 0, reason: "returned null")
        }
        unsafe xdgSurface = unsafe xdgSurf
        _ = unsafe xdg_surface_add_listener(
          xdgSurf, &WaylandListeners.xdgSurface, Unmanaged.passUnretained(self).toOpaque())

        guard let toplevel = unsafe xdg_surface_get_toplevel(xdgSurf) else {
          throw PlatformError.compositorError(
            function: "xdg_surface_get_toplevel", code: 0, reason: "returned null")
        }
        unsafe xdgToplevel = unsafe toplevel
        _ = unsafe xdg_toplevel_add_listener(
          toplevel, &WaylandListeners.xdgToplevel, Unmanaged.passUnretained(self).toOpaque())

        unsafe xdg_toplevel_set_title(toplevel, title)
        unsafe xdg_toplevel_set_app_id(toplevel, "dev.atleast.portable-swiftui")

        // Request client-side decorations explicitly when compositor advertises xdg-decoration-unstable-v1 so
        // KDE/Sway/Hyprland/Weston never draw a duplicate server titlebar.
        if let decorationManager = unsafe application.decorationManager,
          let decoration = unsafe zxdg_decoration_manager_v1_get_toplevel_decoration(
            decorationManager, toplevel)
        {
          unsafe toplevelDecoration = unsafe decoration
          _ = unsafe zxdg_toplevel_decoration_v1_add_listener(
            decoration, &WaylandListeners.decoration, Unmanaged.passUnretained(self).toOpaque())
          unsafe zxdg_toplevel_decoration_v1_set_mode(
            decoration, ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE.rawValue)
        }

        if let scaleManager = unsafe application.fractionalScaleManager,
          let frac = unsafe wp_fractional_scale_manager_v1_get_fractional_scale(
            scaleManager, surface)
        {
          unsafe fractionalScale = unsafe frac
          _ = unsafe wp_fractional_scale_v1_add_listener(
            frac, &WaylandListeners.fractionalScale, Unmanaged.passUnretained(self).toOpaque())
        }

        if let viewporter = unsafe application.viewporter,
          let vp = unsafe wp_viewporter_get_viewport(viewporter, surface)
        {
          unsafe viewport = unsafe vp
        }

        // Commit empty surface (no buffer attached) per xdg-shell spec to trigger initial configure.
        unsafe wl_surface_commit(surface)
        _ = unsafe wl_display_roundtrip(display)

        if isConfigured, swapchain == nil {
          try attachSwapchain()
        }
      } catch {
        close()
        throw error
      }
    }
  #elseif os(Windows)
    init(
      application: Application,
      title: String,
      size: PortableSwiftUI.Size,
      isTransparent: Bool,
      context: Context,
      encoder: SceneEncoder,
      wake: @escaping () -> Void
    ) throws {
      self.application = application
      self.isTransparent = isTransparent
      self.context = context
      self.encoder = encoder
      self.wake = wake
      self.geometry = WindowGeometry(size: size, pixelsPerPoint: 1.0)
      self.chromeState = WindowChromeState(title: title, isFocused: true)

      guard let module = unsafe GetModuleHandleW(nil) else {
        let code = GetLastError()
        throw PlatformError.systemCallFailed(
          function: "GetModuleHandleW", code: Int32(bitPattern: code),
          reason: win32ErrorMessage(code))
      }
      unsafe self.hinstance = unsafe module
      unsafe try win32RegisterWindowClass(hinstance: module)

      let classUTF16 = Array(win32WindowClassName.utf16) + [0]
      let titleUTF16 = Array(title.utf16) + [0]
      let widthPx = Int32(max(1, size.width.rounded()))
      let heightPx = Int32(max(1, size.height.rounded()))
      let rawSelf = unsafe Unmanaged.passUnretained(self).toOpaque()

      let created: HWND? = classUTF16.withUnsafeBufferPointer { classPtr in
        titleUTF16.withUnsafeBufferPointer { titlePtr in
          unsafe CreateWindowExW(
            0,
            classPtr.baseAddress,
            titlePtr.baseAddress,
            DWORD(WS_OVERLAPPEDWINDOW),
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            widthPx,
            heightPx,
            nil,
            nil,
            module,
            rawSelf)
        }
      }
      guard let created = unsafe created else {
        let code = GetLastError()
        throw PlatformError.systemCallFailed(
          function: "CreateWindowExW", code: Int32(bitPattern: code),
          reason: win32ErrorMessage(code))
      }
      unsafe self.hwnd = unsafe created

      do {
        let scale = unsafe win32DpiScale(for: created)
        var margins = MARGINS(cxLeftWidth: 0, cxRightWidth: 0, cyTopHeight: 1, cyBottomHeight: 0)
        _ = unsafe DwmExtendFrameIntoClientArea(created, &margins)
        let scaledWidth = max(1, Int32((size.width * scale).rounded()))
        let scaledHeight = max(1, Int32((size.height * scale).rounded()))
        _ = unsafe SetWindowPos(
          created, nil, 0, 0, scaledWidth, scaledHeight,
          UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))

        var client = RECT()
        if unsafe GetClientRect(created, &client) {
          let pixelWidth = max(1, Int(client.right - client.left))
          let pixelHeight = max(1, Int(client.bottom - client.top))
          let logical = PortableSwiftUI.Size(
            width: Double(pixelWidth) / scale,
            height: Double(pixelHeight) / scale)
          self.geometry = WindowGeometry(
            size: logical,
            pixels: PortableSwiftUI.PixelSize(width: pixelWidth, height: pixelHeight),
            pixelsPerPoint: scale)
        } else {
          self.geometry = WindowGeometry(size: size, pixelsPerPoint: scale)
        }

        let vkSurface = unsafe try win32CreateVulkanSurface(
          context: context, hinstance: module, hwnd: created)
        swapchain = unsafe try VulkanSwapchain(
          context: context, surface: vkSurface, size: Impeller.PixelSize(geometry.pixels),
          isTransparent: isTransparent)
        _ = unsafe ShowWindow(created, SW_SHOW)
      } catch {
        close()
        throw error
      }
    }
  #endif

  public func setNeedsDisplay() {
    needsDisplay = true
    wake()
  }

  public func setTitle(_ title: String) throws {
    chromeState.title = title
    #if os(Linux)
      if let toplevel = unsafe xdgToplevel {
        unsafe xdg_toplevel_set_title(toplevel, title)
      }
    #elseif os(Windows)
      if let hwnd = unsafe hwnd {
        let titleUTF16 = Array(title.utf16) + [0]
        _ = titleUTF16.withUnsafeBufferPointer { ptr in
          unsafe SetWindowTextW(hwnd, ptr.baseAddress)
        }
      }
    #endif
    needsDisplay = true
    wake()
  }

  /// Requests a new logical window size in points.
  public func requestSize(_ size: PortableSwiftUI.Size) throws {
    let updated = WindowGeometry(size: size, pixelsPerPoint: geometry.pixelsPerPoint)
    guard updated != geometry else { return }
    geometry = updated
    #if os(Linux)
      updateWaylandGeometry()
    #elseif os(Windows)
      if let hwnd = unsafe hwnd {
        let widthPx = max(1, Int32(updated.pixels.width))
        let heightPx = max(1, Int32(updated.pixels.height))
        _ = unsafe SetWindowPos(
          hwnd, nil, 0, 0, widthPx, heightPx, UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
        swapchain?.size = Impeller.PixelSize(updated.pixels)
      }
    #endif
    needsDisplay = true
    try onEvent(.geometryChanged)
    wake()
  }

  public func setMaximized(_ maximized: Bool) {
    #if os(Linux)
      guard let toplevel = unsafe xdgToplevel else { return }
      if maximized {
        unsafe xdg_toplevel_set_maximized(toplevel)
      } else {
        unsafe xdg_toplevel_unset_maximized(toplevel)
      }
      if let display = unsafe wlDisplay { _ = unsafe wl_display_flush(display) }
    #elseif os(Windows)
      guard let hwnd = unsafe hwnd else { return }
      _ = unsafe ShowWindow(hwnd, maximized ? SW_MAXIMIZE : SW_RESTORE)
    #endif
  }

  /// Whether the window is fullscreen: shown over its whole monitor, with no titlebar drawn. Wayland answers
  /// `setFullscreen(_:)` with a configure, so this follows the compositor's `XDG_TOPLEVEL_STATE_FULLSCREEN`; Win32 has
  /// no answer, so the window is fullscreen from the request that made it one until the request that ends it.
  public var isFullscreen: Bool { chromeState.isFullscreen }

  /// Asks to show the window over the whole of its monitor, with no titlebar drawn (`true`), or as it was shown before
  /// (`false`). Wayland: the compositor answers, and `isFullscreen` and the window's size follow; leaving gives the
  /// window the size it had before. Win32: the window becomes a borderless window over its monitor at once, and
  /// `false` puts back the style and placement it had.
  public func setFullscreen(_ fullscreen: Bool) {
    #if os(Linux)
      guard let toplevel = unsafe xdgToplevel else { return }
      if fullscreen {
        unsafe xdg_toplevel_set_fullscreen(toplevel, nil)
      } else {
        unsafe xdg_toplevel_unset_fullscreen(toplevel)
      }
      if let display = unsafe wlDisplay { _ = unsafe wl_display_flush(display) }
    #elseif os(Windows)
      guard let hwnd = unsafe hwnd else { return }
      if fullscreen {
        unsafe enterWin32Fullscreen(hwnd)
      } else {
        unsafe leaveWin32Fullscreen(hwnd)
      }
    #endif
  }

  public func minimize() {
    #if os(Linux)
      guard let toplevel = unsafe xdgToplevel else { return }
      unsafe xdg_toplevel_set_minimized(toplevel)
      if let display = unsafe wlDisplay { _ = unsafe wl_display_flush(display) }
    #elseif os(Windows)
      guard let hwnd = unsafe hwnd else { return }
      _ = unsafe ShowWindow(hwnd, SW_MINIMIZE)
    #endif
  }

  public func hide() throws {
    setObstacle(.hidden, true)
    #if os(Windows)
      if let hwnd = unsafe hwnd {
        _ = unsafe ShowWindow(hwnd, SW_HIDE)
      }
    #endif
  }

  public func show() throws {
    setObstacle(.hidden, false)
    #if os(Windows)
      if let hwnd = unsafe hwnd {
        _ = unsafe ShowWindow(hwnd, Int32(showCommandOnceShown))
        showCommandOnceShown = UInt32(SW_SHOW)
      }
    #endif
    wake()
  }

  /// Shows `shape` while the pointer is over this window's content; the titlebar and the resize edges show their own.
  public func setCursor(_ shape: CursorShape) {
    currentCursorShape = shape
    showCursor()
  }

  func pointerCursorMoved(to point: PortableSwiftUI.Point) {
    chromeCursorShape = chromeLayout.chromeCursor(at: point)
    showCursor()
  }

  private func showCursor() {
    #if os(Linux)
      application.updatePointerCursor(for: self)
    #elseif os(Windows)
      if let hwnd = unsafe hwnd {
        unsafe refreshWin32Cursor(hwnd: hwnd)
      }
    #endif
  }

  /// Hides the cursor while the pointer is over this window (`true`), or shows it again in the shape the window last
  /// asked for (`false`). Windows hides it over the client area alone: the titlebar and the resize edges keep theirs.
  ///
  /// On a Wayland compositor with no `wp_cursor_shape_v1`, this hides nothing: the cursor stays shown, though
  /// `isCursorHidden` still reads what was set. The window has no cursor image of its own to put back there, so a
  /// cursor it hid could stay invisible.
  public func setCursorHidden(_ hidden: Bool) {
    guard hidden != isCursorHidden else { return }
    isCursorHidden = hidden
    showCursor()
  }

  /// `VkSwapchainCreateInfoKHR.compositeAlpha` of the swapchain the window is shown from; nil before the first.
  package var swapchainCompositeAlpha: UInt32? { swapchain?.compositeAlpha }

  /// Enables text input for this window and positions the IME candidate window at `caret` (in content coordinates).
  /// The session is one of a single input of normal purpose that gives no surrounding text; a `ViewWindowHost` sends
  /// the session of the focused field instead, through `startTextInput(session:)`.
  public func startTextInput(caret: PortableSwiftUI.Rect) throws {
    try startTextInput(
      session: TextInputSession(focusID: Self.caretOnlyFocusID, caretRect: caret))
  }

  /// Updates the IME cursor rectangle (`caret` in content coordinates) of the session `startTextInput(caret:)` began.
  public func setTextInputCaret(_ caret: PortableSwiftUI.Rect) throws {
    try updateTextInput(
      session: TextInputSession(focusID: Self.caretOnlyFocusID, caretRect: caret))
  }

  /// The focus identifier of the session `startTextInput(caret:)` began, which asks nothing of the input method but
  /// where the caret is.
  private static let caretOnlyFocusID = InteractionID("caret")

  /// Starts the input method for `session`: a text input of this window was focused. Any composition the previous input
  /// left is cancelled.
  public func startTextInput(session: TextInputSession) throws {
    #if os(Linux)
      textInputActive = true
      let surfaceRect = surfaceRect(forContentRect: session.caretRect)
      lastCaretInSurface = surfaceRect
      application.enableTextInput(
        for: self, cursorRect: surfaceRect, purpose: session.purpose,
        surroundingText: session.surroundingText)
    #elseif os(Windows)
      textInputActive = true
      lastCaretInSurface = surfaceRect(forContentRect: session.caretRect)
      if let hwnd = unsafe hwnd {
        unsafe setWin32ImmEnabled(session.purpose != .password, cancelActive: true, hwnd: hwnd)
      }
    #endif
  }

  /// Sends the input method what changed in the session of the focused text input: its caret, or its surrounding text.
  public func updateTextInput(session: TextInputSession) throws {
    #if os(Linux)
      let surfaceRect = surfaceRect(forContentRect: session.caretRect)
      lastCaretInSurface = surfaceRect
      if textInputActive {
        application.updateTextInput(
          for: self, cursorRect: surfaceRect, purpose: session.purpose,
          surroundingText: session.surroundingText)
      }
    #elseif os(Windows)
      lastCaretInSurface = surfaceRect(forContentRect: session.caretRect)
      guard textInputActive, let hwnd = unsafe hwnd else { return }
      if session.purpose == .password {
        unsafe setWin32ImmEnabled(false, cancelActive: true, hwnd: hwnd)
      } else {
        unsafe updateWin32ImmPosition(hwnd: hwnd)
      }
    #endif
  }

  /// Tells the input method that `session` replaced the one it had, in this window: another field was focused, or the
  /// field ended the composition itself. What the input method held is dropped.
  public func resetTextInput(session: TextInputSession) throws {
    #if os(Linux)
      textInputActive = true
      let surfaceRect = surfaceRect(forContentRect: session.caretRect)
      lastCaretInSurface = surfaceRect
      application.resetTextInput(
        for: self, cursorRect: surfaceRect, purpose: session.purpose,
        surroundingText: session.surroundingText)
    #elseif os(Windows)
      textInputActive = true
      lastCaretInSurface = surfaceRect(forContentRect: session.caretRect)
      if let hwnd = unsafe hwnd {
        unsafe setWin32ImmEnabled(session.purpose != .password, cancelActive: true, hwnd: hwnd)
      }
    #endif
  }

  /// Ends the session: no text input of this window is focused, and any composition left is cancelled.
  public func stopTextInput() throws {
    #if os(Linux)
      textInputActive = false
      application.disableTextInput(for: self)
    #elseif os(Windows)
      textInputActive = false
      if let hwnd = unsafe hwnd {
        unsafe setWin32ImmEnabled(false, cancelActive: true, hwnd: hwnd)
      }
    #endif
  }

  /// The last cursor rectangle committed to the platform IME, in logical surface coordinates.
  public func textInputArea() -> PortableSwiftUI.Rect {
    #if os(Linux)
      return lastCaretInSurface
    #elseif os(Windows)
      return lastCaretInSurface
    #else
      return Rect(x: 0, y: 0, width: 1, height: 1)
    #endif
  }

  /// Converts a rectangle in content coordinates to logical surface coordinates (adding titlebar offset when visible).
  public func surfaceRect(forContentRect rect: PortableSwiftUI.Rect) -> PortableSwiftUI.Rect {
    let translated = rect.offset(by: PortableSwiftUI.Point(x: 0, y: chromeLayout.contentRect.y))
    return geometry.surfaceRect(translated)
  }

  var canDraw: Bool {
    #if os(Linux)
      return isConfigured && needsDisplay && !frameCallbackPending && visibility.isVisible
        && geometry.pixels.width > 0 && geometry.pixels.height > 0 && swapchain != nil
    #elseif os(Windows)
      return unsafe hwnd != nil && needsDisplay && visibility.isVisible
        && geometry.pixels.width > 0 && geometry.pixels.height > 0 && swapchain != nil
    #else
      return false
    #endif
  }

  func drawIfNeeded() throws {
    #if os(Linux)
      guard canDraw, let swapchain, let encoder else { return }
      needsDisplay = false

      let contentOps = try onDraw()
      let fullOps = chromeLayout.compose(content: contentOps, titleFontFamilies: titleFontFamilies)
      let frame = try encoder.displayList(for: fullOps, scale: geometry.pixelsPerPoint)

      updateWaylandGeometry()
      if let surface = unsafe wlSurface {
        if let existing = unsafe frameCallback {
          unsafe wl_callback_destroy(existing)
          unsafe frameCallback = nil
        }
        if let callback = unsafe wl_surface_frame(surface) {
          unsafe frameCallback = unsafe callback
          frameCallbackPending = true
          _ = unsafe wl_callback_add_listener(
            callback, &WaylandListeners.frameCallback, Unmanaged.passUnretained(self).toOpaque())
        }
      }

      swapchain.size = Impeller.PixelSize(geometry.pixels)
      let surface = try swapchain.nextSurface()
      try surface.draw(frame)
      try surface.present()
      frameCount += 1
    #elseif os(Windows)
      guard canDraw, let swapchain, let encoder else { return }
      needsDisplay = false

      let contentOps = try onDraw()
      let fullOps = chromeLayout.compose(content: contentOps, titleFontFamilies: titleFontFamilies)
      let frame = try encoder.displayList(for: fullOps, scale: geometry.pixelsPerPoint)

      swapchain.size = Impeller.PixelSize(geometry.pixels)
      let surface = try swapchain.nextSurface()
      try surface.draw(frame)
      try surface.present()
      frameCount += 1
    #endif
  }

  func setObstacle(_ obstacle: WindowVisibility.Obstacle, _ isThere: Bool) {
    visibility.set(obstacle, isThere)
    if obstacle == .suspended {
      chromeState.isSuspended = isThere
    }
    if visibility.isVisible {
      needsDisplay = true
    }
  }

  func close() {
    #if os(Linux)
      if textInputActive {
        textInputActive = false
        application.disableTextInput(for: self)
      }
      if let cb = unsafe frameCallback {
        unsafe wl_callback_destroy(cb)
        unsafe frameCallback = nil
      }
      frameCallbackPending = false
      // Destroy swapchain and Vulkan surface before Wayland surface.
      swapchain = nil
      if let frac = unsafe fractionalScale {
        unsafe wp_fractional_scale_v1_destroy(frac)
        unsafe fractionalScale = nil
      }
      if let vp = unsafe viewport {
        unsafe wp_viewport_destroy(vp)
        unsafe viewport = nil
      }
      if let deco = unsafe toplevelDecoration {
        unsafe zxdg_toplevel_decoration_v1_destroy(deco)
        unsafe toplevelDecoration = nil
      }
      if let toplevel = unsafe xdgToplevel {
        unsafe xdg_toplevel_destroy(toplevel)
        unsafe xdgToplevel = nil
      }
      if let xdg = unsafe xdgSurface {
        unsafe xdg_surface_destroy(xdg)
        unsafe xdgSurface = nil
      }
      if let surf = unsafe wlSurface {
        unsafe wl_surface_destroy(surf)
        unsafe wlSurface = nil
      }
      unsafe wlDisplay = nil
      isConfigured = false
    #elseif os(Windows)
      textInputActive = false
      // Destroy swapchain and Vulkan surface before destroying the HWND.
      swapchain = nil
      if let hwnd = unsafe hwnd {
        // The window no longer gets the `WM_ACTIVATE` that destroying it sends, and the next one shares its keyboard.
        if chromeState.isFocused { _ = application.win32Keyboard.deactivate() }
        _ = unsafe SetWindowLongPtrW(hwnd, Int32(GWLP_USERDATA), 0)
        _ = unsafe DestroyWindow(hwnd)
        unsafe self.hwnd = nil
      }
      unsafe hinstance = nil
    #else
      swapchain = nil
    #endif
    context = nil
    encoder = nil
    onEvent = { _ in }
    onDraw = { [] }
  }

  #if os(Linux) || os(Windows)
    func dispatchEvent(_ event: WindowEvent) {
      do {
        try onEvent(event)
      } catch {
        application.recordFailure(error)
      }
    }
  #endif

  #if os(Windows)
    func setWin32Geometry(_ updated: WindowGeometry) {
      geometry = updated
    }

    func setWin32ChromeState(_ updated: WindowChromeState) {
      chromeState = updated
    }
  #endif

  #if os(Linux)
    private func updateWaylandGeometry() {
      let width = max(1, Int32(geometry.size.width.rounded()))
      let height = max(1, Int32(geometry.size.height.rounded()))
      if let vp = unsafe viewport {
        unsafe wp_viewport_set_destination(vp, width, height)
      }
      if let xdg = unsafe xdgSurface {
        unsafe xdg_surface_set_window_geometry(xdg, 0, 0, width, height)
      }
    }

    private func attachSwapchain() throws {
      guard let context, let display = unsafe wlDisplay, let surface = unsafe wlSurface else {
        return
      }
      let vkSurface = unsafe try createVulkanWaylandSurface(
        context: context, display: display, surface: surface)
      swapchain = unsafe try VulkanSwapchain(
        context: context, surface: vkSurface, size: Impeller.PixelSize(geometry.pixels),
        isTransparent: isTransparent)
    }

    @unsafe
    private func createVulkanWaylandSurface(
      context: Context, display: OpaquePointer, surface: OpaquePointer
    ) throws -> OpaquePointer {
      let instance = unsafe try context.vulkanInstance()
      guard let proc = unsafe vkGetInstanceProcAddr(instance, "vkCreateWaylandSurfaceKHR") else {
        throw PlatformError.vulkanSurfaceFailed(
          reason: "vkGetInstanceProcAddr(\"vkCreateWaylandSurfaceKHR\") returned nil")
      }
      let create = unsafe unsafeBitCast(proc, to: PFN_vkCreateWaylandSurfaceKHR.self)
      var info = unsafe VkWaylandSurfaceCreateInfoKHR(
        sType: VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR,
        pNext: nil,
        flags: 0,
        display: display,
        surface: surface)
      var vkSurface: VkSurfaceKHR?
      let result = unsafe create(instance, &info, nil, &vkSurface)
      guard result == VK_SUCCESS, let vkSurface = unsafe vkSurface else {
        throw PlatformError.vulkanSurfaceFailed(
          reason: "vkCreateWaylandSurfaceKHR failed with VkResult \(result.rawValue)")
      }
      return unsafe vkSurface
    }

    // MARK: - Wayland callbacks

    func onXdgToplevelConfigure(width: Int32, height: Int32, states: [UInt32]) {
      pendingConfigureWidth = width
      pendingConfigureHeight = height
      pendingConfigureStates = states
    }

    func onXdgSurfaceConfigure(serial: UInt32) {
      if let xdg = unsafe xdgSurface {
        unsafe xdg_surface_ack_configure(xdg, serial)
      }

      let previousGeometry = geometry
      let previousChrome = chromeState
      let previousFocus = chromeState.isFocused
      let wasFullscreen = chromeState.isFullscreen

      let stateSet = Set(pendingConfigureStates)
      let isActivated = stateSet.contains(XDG_TOPLEVEL_STATE_ACTIVATED.rawValue)
      let isMaximized = stateSet.contains(XDG_TOPLEVEL_STATE_MAXIMIZED.rawValue)
      let isFullscreen = stateSet.contains(XDG_TOPLEVEL_STATE_FULLSCREEN.rawValue)
      let isResizing = stateSet.contains(XDG_TOPLEVEL_STATE_RESIZING.rawValue)
      let isSuspended = stateSet.contains(XDG_TOPLEVEL_STATE_SUSPENDED.rawValue)

      let namedSize =
        pendingConfigureWidth > 0 && pendingConfigureHeight > 0
        ? Size(width: Double(pendingConfigureWidth), height: Double(pendingConfigureHeight)) : nil
      let size = fullscreenReturnSize.configure(
        current: geometry.size, named: namedSize, wasFullscreen: wasFullscreen,
        isFullscreen: isFullscreen)
      geometry = WindowGeometry(size: size, pixelsPerPoint: geometry.pixelsPerPoint)

      // Keep focused true on initial headless configure if compositor sent empty states, otherwise mirror ACTIVATED.
      if isConfigured || !stateSet.isEmpty {
        chromeState.isFocused = isActivated
      }
      chromeState.isMaximized = isMaximized
      chromeState.isFullscreen = isFullscreen
      chromeState.isResizing = isResizing
      setObstacle(.suspended, isSuspended)

      isConfigured = true
      updateWaylandGeometry()

      if swapchain == nil {
        do {
          try attachSwapchain()
        } catch {
          application.recordFailure(error)
        }
      }

      needsDisplay = true

      if geometry != previousGeometry {
        dispatchEvent(.geometryChanged)
      }
      if chromeState.isFocused != previousFocus {
        dispatchEvent(.focusChanged(chromeState.isFocused))
      }
      if chromeState != previousChrome {
        dispatchEvent(.chromeChanged(chromeState))
      }
    }

    func onXdgToplevelClose() {
      dispatchEvent(.closeRequested)
    }

    func onDecorationConfigure(mode: UInt32) {
      if mode != ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE.rawValue,
        let deco = unsafe toplevelDecoration
      {
        unsafe zxdg_toplevel_decoration_v1_set_mode(
          deco, ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE.rawValue)
      }
    }

    func onFractionalScale(numerator: UInt32) {
      guard numerator > 0 else { return }
      let scale = WindowGeometry.scale(fromFractionalNumerator: numerator)
      let updated = WindowGeometry(size: geometry.size, pixelsPerPoint: scale)
      guard updated != geometry else { return }
      geometry = updated
      updateWaylandGeometry()
      needsDisplay = true
      dispatchEvent(.geometryChanged)
      wake()
    }

    func onFrameCallbackDone() {
      unsafe frameCallback = nil
      frameCallbackPending = false
      if needsDisplay {
        wake()
      }
    }

    // MARK: - Pointer & CSD interaction

    func handlePointerEnter(at point: PortableSwiftUI.Point) {
      lastPointerPosition = point
      updateChromeHover(at: point)
      pointerCursorMoved(to: point)
    }

    func handlePointerLeave() {
      pendingTitlebarMoveSerial = nil
      pendingTitlebarPressPoint = nil
      isDraggingContent = false
      if chromeState.isHoveringTrafficLights || chromeState.hoveredButton != nil
        || chromeState.pressedButton != nil
      {
        chromeState.isHoveringTrafficLights = false
        chromeState.hoveredButton = nil
        chromeState.pressedButton = nil
        needsDisplay = true
        dispatchEvent(.chromeChanged(chromeState))
      }
      dispatchEvent(.pointerExited)
    }

    @unsafe
    func handlePointerMotion(at point: PortableSwiftUI.Point, seat: OpaquePointer?) {
      lastPointerPosition = point
      updateChromeHover(at: point)
      pointerCursorMoved(to: point)

      if let moveSerial = pendingTitlebarMoveSerial, let origin = pendingTitlebarPressPoint,
        let toplevel = unsafe xdgToplevel, let seat = unsafe seat
      {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        if dx * dx + dy * dy >= 9 {
          pendingTitlebarMoveSerial = nil
          pendingTitlebarPressPoint = nil
          unsafe xdg_toplevel_move(toplevel, seat, moveSerial)
          return
        }
      }

      if isDraggingContent {
        dispatchEvent(.pointerDragged(contentPoint(fromSurfacePoint: point)))
      } else if case .content = chromeLayout.hitTest(point) {
        dispatchEvent(.pointerMoved(contentPoint(fromSurfacePoint: point)))
      }
    }

    @unsafe
    func handlePointerButton(
      button: PointerButton, pressed: Bool, serial: UInt32, time: UInt32, seat: OpaquePointer?
    ) {
      let point = lastPointerPosition
      let hit = chromeLayout.hitTest(point)

      if pressed {
        switch hit {
        case .resize(let edge) where button == .primary:
          if let toplevel = unsafe xdgToplevel, let seat = unsafe seat {
            unsafe xdg_toplevel_resize(toplevel, seat, serial, edge.waylandResizeEdge)
          }
        case .trafficLight(let tl) where button == .primary:
          chromeState.pressedButton = tl
          needsDisplay = true
          dispatchEvent(.chromeChanged(chromeState))
        case .titlebar where button == .primary:
          if titlebarClickTracker.registerClick(at: point, timeMilliseconds: time) {
            pendingTitlebarMoveSerial = nil
            pendingTitlebarPressPoint = nil
            setMaximized(!chromeState.isMaximized)
          } else {
            pendingTitlebarMoveSerial = serial
            pendingTitlebarPressPoint = point
          }
        case .titlebar where button == .secondary:
          if let toplevel = unsafe xdgToplevel, let seat = unsafe seat {
            unsafe xdg_toplevel_show_window_menu(
              toplevel, seat, serial, Int32(point.x.rounded()), Int32(point.y.rounded()))
          }
        case .content:
          if button == .primary { isDraggingContent = true }
          dispatchEvent(
            .pointerDown(contentPoint(fromSurfacePoint: point), button: button, clickCount: 1))
        case .resize, .trafficLight, .titlebar:
          break
        }
      } else {
        pendingTitlebarMoveSerial = nil
        pendingTitlebarPressPoint = nil

        if let pressedButton = chromeState.pressedButton, button == .primary {
          chromeState.pressedButton = nil
          needsDisplay = true
          dispatchEvent(.chromeChanged(chromeState))
          if hit == .trafficLight(pressedButton) {
            switch pressedButton {
            case .close: dispatchEvent(.closeRequested)
            case .minimize: minimize()
            case .zoom: setMaximized(!chromeState.isMaximized)
            }
          }
          return
        }

        let wasDragging = isDraggingContent
        if button == .primary { isDraggingContent = false }
        if wasDragging || hit == .content {
          dispatchEvent(.pointerUp(contentPoint(fromSurfacePoint: point), button: button))
        }
      }
    }

    func handlePointerScroll(deltaX: Double, deltaY: Double) {
      let point = lastPointerPosition
      guard case .content = chromeLayout.hitTest(point) else { return }
      dispatchEvent(
        .scroll(deltaX: deltaX, deltaY: deltaY, at: contentPoint(fromSurfacePoint: point)))
    }

    private func contentPoint(fromSurfacePoint point: PortableSwiftUI.Point)
      -> PortableSwiftUI.Point
    {
      PortableSwiftUI.Point(x: point.x, y: point.y - chromeLayout.contentRect.y)
    }

    private func updateChromeHover(at point: PortableSwiftUI.Point) {
      let layout = chromeLayout
      let hoveringCluster =
        layout.state.isTitlebarVisible
        && layout.trafficLightClusterRect.contains(point)
      let hovered: TrafficLightButton?
      if case .trafficLight(let tl) = layout.hitTest(point) {
        hovered = tl
      } else {
        hovered = nil
      }
      if chromeState.isHoveringTrafficLights != hoveringCluster
        || chromeState.hoveredButton != hovered
      {
        chromeState.isHoveringTrafficLights = hoveringCluster
        chromeState.hoveredButton = hovered
        needsDisplay = true
        dispatchEvent(.chromeChanged(chromeState))
      }
    }
  #endif
}

extension Impeller.PixelSize {
  fileprivate init(_ size: PortableSwiftUI.PixelSize) {
    self.init(width: size.width, height: size.height)
  }
}

#if os(Linux)
  extension WindowResizeEdge {
    fileprivate var waylandResizeEdge: UInt32 {
      switch self {
      case .top: XDG_TOPLEVEL_RESIZE_EDGE_TOP.rawValue
      case .bottom: XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM.rawValue
      case .left: XDG_TOPLEVEL_RESIZE_EDGE_LEFT.rawValue
      case .right: XDG_TOPLEVEL_RESIZE_EDGE_RIGHT.rawValue
      case .topLeft: XDG_TOPLEVEL_RESIZE_EDGE_TOP_LEFT.rawValue
      case .topRight: XDG_TOPLEVEL_RESIZE_EDGE_TOP_RIGHT.rawValue
      case .bottomLeft: XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_LEFT.rawValue
      case .bottomRight: XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_RIGHT.rawValue
      }
    }
  }
#endif
