#if os(Windows)
  import CVulkan
  import Foundation
  import Impeller
  import PortableSwiftUI
  import PortableSwiftUIImpeller
  import WinSDK

  let win32WindowClassName = "PortableSwiftUIWindow"
  let win32WmNcCalcSize: UINT = 0x0083
  let win32WmNcHitTest: UINT = 0x0084
  let win32WmDpiChanged: UINT = 0x02E0
  let win32WmMouseHWheel: UINT = 0x020E
  let win32WmImeStartComposition: UINT = 0x010D
  let win32WmImeEndComposition: UINT = 0x010E
  let win32WmImeComposition: UINT = 0x010F
  let win32WmImeSetContext: UINT = 0x0281
  let win32WmImeChar: UINT = 0x0286

  @MainActor private var win32DpiAwarenessConfigured = false
  @MainActor private var win32WindowClassRegistered = false

  func win32ErrorMessage(_ code: DWORD) -> String {
    guard code != 0 else { return "no error details" }
    var buffer: LPWSTR?
    let flags = DWORD(
      FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS)
    let length = withUnsafeMutablePointer(to: &buffer) { pointer -> DWORD in
      let out = unsafe UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: WCHAR.self)
      return unsafe FormatMessageW(flags, nil, code, 0, out, 0, nil)
    }
    guard length > 0, let raw = unsafe buffer else {
      return "Win32 error \(code)"
    }
    defer { _ = unsafe LocalFree(raw) }
    let text = unsafe String(
      decoding: unsafe UnsafeBufferPointer(start: raw, count: Int(length)), as: UTF16.self)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  @unsafe
  func win32MakeIntResource(_ id: WORD) -> LPCWSTR? {
    unsafe LPCWSTR(bitPattern: UInt(id))
  }

  func win32LowWord(_ value: LPARAM) -> WORD {
    WORD(truncatingIfNeeded: value)
  }

  func win32HighWord(_ value: LPARAM) -> WORD {
    WORD(truncatingIfNeeded: value >> 16)
  }

  func win32GetX(_ lParam: LPARAM) -> Int32 {
    Int32(Int16(bitPattern: win32LowWord(lParam)))
  }

  func win32GetY(_ lParam: LPARAM) -> Int32 {
    Int32(Int16(bitPattern: win32HighWord(lParam)))
  }

  func win32GetWheelDelta(_ wParam: WPARAM) -> Int16 {
    Int16(bitPattern: WORD(truncatingIfNeeded: wParam >> 16))
  }

  @unsafe
  func win32DpiScale(for hwnd: HWND?) -> Double {
    let dpi = unsafe GetDpiForWindow(hwnd)
    return dpi > 0 ? Double(dpi) / 96.0 : 1.0
  }

  @MainActor
  func win32EnsureDpiAwareness() {
    guard !win32DpiAwarenessConfigured else { return }
    win32DpiAwarenessConfigured = true
    let perMonitorAwareV2: DPI_AWARENESS_CONTEXT? = unsafe DPI_AWARENESS_CONTEXT(bitPattern: -4)
    _ = unsafe SetProcessDpiAwarenessContext(perMonitorAwareV2)
  }

  @MainActor
  @unsafe
  func win32RegisterWindowClass(hinstance: HINSTANCE) throws {
    guard !win32WindowClassRegistered else { return }
    let classUTF16 = Array(win32WindowClassName.utf16) + [0]
    let atom = classUTF16.withUnsafeBufferPointer { namePtr -> ATOM in
      var windowClass = unsafe WNDCLASSEXW()
      unsafe windowClass.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
      unsafe windowClass.style = UINT(CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS)
      unsafe windowClass.lpfnWndProc = win32WindowProc
      unsafe windowClass.hInstance = unsafe hinstance
      unsafe windowClass.hCursor = unsafe LoadCursorW(nil, win32MakeIntResource(32512))
      unsafe windowClass.lpszClassName = namePtr.baseAddress
      return unsafe RegisterClassExW(&windowClass)
    }
    guard atom != 0 else {
      let code = GetLastError()
      if code == DWORD(ERROR_CLASS_ALREADY_EXISTS) {
        win32WindowClassRegistered = true
        return
      }
      throw PlatformError.systemCallFailed(
        function: "RegisterClassExW", code: Int32(bitPattern: code),
        reason: win32ErrorMessage(code))
    }
    win32WindowClassRegistered = true
  }

  @unsafe
  func win32LoadCursor(for shape: CursorShape) -> HCURSOR? {
    unsafe LoadCursorW(nil, win32MakeIntResource(shape.win32ResourceID))
  }

  /// Matches the C layout of `VkWin32SurfaceCreateInfoKHR` so `CVulkan` never has to include `<windows.h>` inside a
  /// Clang module (which collides with `WinSDK` under Swift on Windows).
  @unsafe
  private struct Win32SurfaceCreateInfoKHR {
    var sType: VkStructureType
    var pNext: UnsafeRawPointer?
    var flags: UInt32
    var hinstance: HINSTANCE?
    var hwnd: HWND?
  }

  private typealias Win32CreateSurfaceProc =
    @convention(c) (
      VkInstance?, UnsafeRawPointer?, UnsafePointer<VkAllocationCallbacks>?,
      UnsafeMutablePointer<VkSurfaceKHR?>?
    ) -> VkResult

  @unsafe
  func win32CreateVulkanSurface(
    context: Context, hinstance: HINSTANCE, hwnd: HWND
  ) throws -> OpaquePointer {
    let instance = unsafe try context.vulkanInstance()
    guard let proc = unsafe vkGetInstanceProcAddr(instance, "vkCreateWin32SurfaceKHR") else {
      throw PlatformError.vulkanSurfaceFailed(
        reason: "vkGetInstanceProcAddr(\"vkCreateWin32SurfaceKHR\") returned nil")
    }
    let create = unsafe unsafeBitCast(proc, to: Win32CreateSurfaceProc.self)
    // VK_STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR == 1000009000.
    var info = unsafe Win32SurfaceCreateInfoKHR(
      sType: VkStructureType(rawValue: 1_000_009_000),
      pNext: nil,
      flags: 0,
      hinstance: hinstance,
      hwnd: hwnd)
    var vkSurface: VkSurfaceKHR?
    let result = withUnsafePointer(to: &info) { infoPtr in
      unsafe create(instance, UnsafeRawPointer(infoPtr), nil, &vkSurface)
    }
    guard result == VK_SUCCESS, let vkSurface = unsafe vkSurface else {
      throw PlatformError.vulkanSurfaceFailed(
        reason: "vkCreateWin32SurfaceKHR failed with VkResult \(result.rawValue)")
    }
    return unsafe vkSurface
  }

  private func win32WindowProc(
    _ hwnd: HWND?, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM
  ) -> LRESULT {
    guard let hwnd = unsafe hwnd else {
      return DefWindowProcW(nil, msg, wParam, lParam)
    }

    if msg == UINT(WM_NCCREATE) {
      if let createStruct = unsafe UnsafePointer<CREATESTRUCTW>(bitPattern: Int(lParam)),
        let rawSelf = unsafe createStruct.pointee.lpCreateParams
      {
        _ = unsafe SetWindowLongPtrW(
          hwnd, Int32(GWLP_USERDATA), LONG_PTR(Int(bitPattern: rawSelf)))
      }
      return unsafe DefWindowProcW(hwnd, msg, wParam, lParam)
    }

    let userData = unsafe GetWindowLongPtrW(hwnd, Int32(GWLP_USERDATA))
    guard userData != 0, let rawSelf = unsafe UnsafeMutableRawPointer(bitPattern: Int(userData))
    else {
      return unsafe DefWindowProcW(hwnd, msg, wParam, lParam)
    }

    let hwndBits = Int(bitPattern: hwnd)
    return MainActor.assumeIsolated {
      guard let isolatedHwnd = unsafe HWND(bitPattern: hwndBits) else { return 0 }
      let window = unsafe Unmanaged<Window>.fromOpaque(rawSelf).takeUnretainedValue()
      if let result = unsafe window.handleWin32Message(
        hwnd: isolatedHwnd, msg: msg, wParam: wParam, lParam: lParam)
      {
        return result
      }
      return unsafe DefWindowProcW(isolatedHwnd, msg, wParam, lParam)
    }
  }

  extension Window {
    @unsafe
    func handleWin32Message(
      hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM
    ) -> LRESULT? {
      switch msg {
      case win32WmNcCalcSize:
        guard wParam != 0 else { return 0 }
        if unsafe IsZoomed(hwnd),
          let params = unsafe UnsafeMutablePointer<NCCALCSIZE_PARAMS>(bitPattern: Int(lParam))
        {
          let dpi = unsafe GetDpiForWindow(hwnd)
          let padded = GetSystemMetricsForDpi(Int32(SM_CXPADDEDBORDER), dpi)
          let frameX = GetSystemMetricsForDpi(Int32(SM_CXSIZEFRAME), dpi) + padded
          let frameY = GetSystemMetricsForDpi(Int32(SM_CYSIZEFRAME), dpi) + padded
          unsafe params.pointee.rgrc.0.left += frameX
          unsafe params.pointee.rgrc.0.top += frameY
          unsafe params.pointee.rgrc.0.right -= frameX
          unsafe params.pointee.rgrc.0.bottom -= frameY
        }
        return 0

      case UINT(WM_NCACTIVATE):
        return unsafe IsIconic(hwnd) ? nil : 1

      case win32WmNcHitTest:
        var pt = POINT(x: win32GetX(lParam), y: win32GetY(lParam))
        _ = unsafe ScreenToClient(hwnd, &pt)
        let scale = max(geometry.pixelsPerPoint, 0.25)
        let logicalPoint = PortableSwiftUI.Point(x: Double(pt.x) / scale, y: Double(pt.y) / scale)
        return LRESULT(Win32HitTestMapping.hitTestCode(at: logicalPoint, in: chromeLayout))

      case win32WmDpiChanged:
        let newDpi = Double(WORD(truncatingIfNeeded: wParam))
        let newScale = newDpi > 0 ? newDpi / 96.0 : geometry.pixelsPerPoint
        if let rectPtr = unsafe UnsafePointer<RECT>(bitPattern: Int(lParam)) {
          let rect = unsafe rectPtr.pointee
          let widthPx = max(1, rect.right - rect.left)
          let heightPx = max(1, rect.bottom - rect.top)
          _ = unsafe SetWindowPos(
            hwnd, nil, rect.left, rect.top, widthPx, heightPx,
            UINT(SWP_NOZORDER | SWP_NOACTIVATE))
          let newSize = Size(width: Double(widthPx) / newScale, height: Double(heightPx) / newScale)
          setWin32Geometry(
            WindowGeometry(
              size: newSize,
              pixels: PixelSize(width: Int(widthPx), height: Int(heightPx)),
              pixelsPerPoint: newScale))
          swapchain?.size = Impeller.PixelSize(width: Int(widthPx), height: Int(heightPx))
          needsDisplay = true
          dispatchEvent(.geometryChanged)
          wake()
        }
        return 0

      case UINT(WM_SIZE):
        let widthPx = Int(win32LowWord(lParam))
        let heightPx = Int(win32HighWord(lParam))
        let scale = max(geometry.pixelsPerPoint, 0.25)
        let previousChrome = chromeState
        let previousGeometry = geometry

        if wParam == WPARAM(SIZE_MINIMIZED) {
          setObstacle(.minimized, true)
          return 0
        }

        setObstacle(.minimized, false)
        var updatedChrome = chromeState
        updatedChrome.isMaximized = (wParam == WPARAM(SIZE_MAXIMIZED))
        setWin32ChromeState(updatedChrome)
        if widthPx > 0 && heightPx > 0 {
          let logical = Size(width: Double(widthPx) / scale, height: Double(heightPx) / scale)
          setWin32Geometry(
            WindowGeometry(
              size: logical,
              pixels: PixelSize(width: widthPx, height: heightPx),
              pixelsPerPoint: scale))
          swapchain?.size = Impeller.PixelSize(width: widthPx, height: heightPx)
        }
        needsDisplay = true
        if geometry != previousGeometry {
          dispatchEvent(.geometryChanged)
        }
        if chromeState != previousChrome, !isMovingForFullscreen {
          dispatchEvent(.chromeChanged(chromeState))
        }
        wake()
        return 0

      case UINT(WM_ACTIVATE):
        let active = WORD(truncatingIfNeeded: wParam) != WORD(WA_INACTIVE)
        guard chromeState.isFocused != active else { return 0 }
        var updatedChrome = chromeState
        updatedChrome.isFocused = active
        var released: WindowEvent?
        if !active {
          released = application.win32Keyboard.deactivate()
          updatedChrome.isHoveringTrafficLights = false
          updatedChrome.hoveredButton = nil
          updatedChrome.pressedButton = nil
        }
        setWin32ChromeState(updatedChrome)
        needsDisplay = true
        // After the state is set, as a handler may change it.
        if let released { dispatchEvent(released) }
        dispatchEvent(.focusChanged(active))
        dispatchEvent(.chromeChanged(updatedChrome))
        return 0

      case UINT(WM_SETCURSOR):
        if win32LowWord(lParam) == WORD(Win32HitTestMapping.htClient) {
          _ = unsafe SetCursor(isCursorHidden ? nil : win32LoadCursor(for: shownCursorShape))
          return 1
        }
        return nil

      case UINT(WM_MOUSEMOVE):
        if !isTrackingMouseLeave {
          var eventTrack = unsafe TRACKMOUSEEVENT()
          unsafe eventTrack.cbSize = DWORD(MemoryLayout<TRACKMOUSEEVENT>.size)
          unsafe eventTrack.dwFlags = DWORD(TME_LEAVE)
          unsafe eventTrack.hwndTrack = unsafe hwnd
          if unsafe TrackMouseEvent(&eventTrack) {
            isTrackingMouseLeave = true
          }
        }
        let point = logicalPointFromClient(lParam: lParam)
        lastPointerPosition = point
        updateWin32ChromeHover(at: point)
        pointerCursorMoved(to: point)
        if isDraggingContent {
          dispatchEvent(.pointerDragged(win32ContentPoint(from: point)))
        } else if case .content = chromeLayout.hitTest(point) {
          dispatchEvent(.pointerMoved(win32ContentPoint(from: point)))
        }
        return 0

      case UINT(WM_MOUSELEAVE):
        isTrackingMouseLeave = false
        if chromeState.isHoveringTrafficLights || chromeState.hoveredButton != nil
          || chromeState.pressedButton != nil
        {
          var updatedChrome = chromeState
          updatedChrome.isHoveringTrafficLights = false
          updatedChrome.hoveredButton = nil
          updatedChrome.pressedButton = nil
          setWin32ChromeState(updatedChrome)
          needsDisplay = true
          dispatchEvent(.chromeChanged(updatedChrome))
        }
        dispatchEvent(.pointerExited)
        return 0

      case UINT(WM_LBUTTONDOWN):
        return unsafe handleWin32ButtonDown(
          hwnd: hwnd, button: .primary, clickCount: 1, lParam: lParam)
      case UINT(WM_LBUTTONDBLCLK):
        return unsafe handleWin32ButtonDown(
          hwnd: hwnd, button: .primary, clickCount: 2, lParam: lParam)
      case UINT(WM_RBUTTONDOWN):
        return unsafe handleWin32ButtonDown(
          hwnd: hwnd, button: .secondary, clickCount: 1, lParam: lParam)
      case UINT(WM_MBUTTONDOWN):
        return unsafe handleWin32ButtonDown(
          hwnd: hwnd, button: .middle, clickCount: 1, lParam: lParam)

      case UINT(WM_LBUTTONUP):
        return unsafe handleWin32ButtonUp(hwnd: hwnd, button: .primary, lParam: lParam)
      case UINT(WM_RBUTTONUP):
        return unsafe handleWin32ButtonUp(hwnd: hwnd, button: .secondary, lParam: lParam)
      case UINT(WM_MBUTTONUP):
        return unsafe handleWin32ButtonUp(hwnd: hwnd, button: .middle, lParam: lParam)

      case UINT(WM_MOUSEWHEEL):
        var pt = POINT(x: win32GetX(lParam), y: win32GetY(lParam))
        _ = unsafe ScreenToClient(hwnd, &pt)
        let scale = max(geometry.pixelsPerPoint, 0.25)
        let point = PortableSwiftUI.Point(x: Double(pt.x) / scale, y: Double(pt.y) / scale)
        guard case .content = chromeLayout.hitTest(point) else { return 0 }
        let deltaY = -Double(win32GetWheelDelta(wParam)) / Double(WHEEL_DELTA) * 15.0
        dispatchEvent(.scroll(deltaX: 0, deltaY: deltaY, at: win32ContentPoint(from: point)))
        return 0

      case win32WmMouseHWheel:
        var pt = POINT(x: win32GetX(lParam), y: win32GetY(lParam))
        _ = unsafe ScreenToClient(hwnd, &pt)
        let scale = max(geometry.pixelsPerPoint, 0.25)
        let point = PortableSwiftUI.Point(x: Double(pt.x) / scale, y: Double(pt.y) / scale)
        guard case .content = chromeLayout.hitTest(point) else { return 0 }
        let deltaX = Double(win32GetWheelDelta(wParam)) / Double(WHEEL_DELTA) * 15.0
        dispatchEvent(.scroll(deltaX: deltaX, deltaY: 0, at: win32ContentPoint(from: point)))
        return 0

      case UINT(WM_KEYDOWN):
        for event in application.win32Keyboard.handleKeyDown(wParam: wParam) {
          dispatchEvent(event)
        }
        return 0

      case UINT(WM_SYSKEYDOWN):
        for event in application.win32Keyboard.handleKeyDown(wParam: wParam) {
          dispatchEvent(event)
        }
        return nil

      case UINT(WM_KEYUP):
        for event in application.win32Keyboard.handleKeyUp(wParam: wParam) {
          dispatchEvent(event)
        }
        return 0

      case UINT(WM_SYSKEYUP):
        for event in application.win32Keyboard.handleKeyUp(wParam: wParam) {
          dispatchEvent(event)
        }
        return nil

      case UINT(WM_CHAR):
        for event in application.win32Keyboard.handleChar(wParam: wParam) {
          dispatchEvent(event)
        }
        return 0

      case win32WmImeSetContext:
        // The field draws the preedit itself: the system's composition window stays hidden, the rest of the context is
        // the default one's.
        let stripped = Win32ImeMapping.strippedSetContextLParam(Int64(lParam))
        return unsafe DefWindowProcW(hwnd, msg, wParam, LPARAM(stripped))

      case win32WmImeStartComposition:
        unsafe updateWin32ImmPosition(hwnd: hwnd)
        return 0

      case win32WmImeComposition:
        // No GCS_* flag: the input method ended its composition (Escape, or a cancel) without committing.
        if lParam == 0 {
          dispatchEvent(.textComposing("", selection: nil))
          return 0
        }
        guard let himc = unsafe ImmGetContext(hwnd) else { return nil }
        defer { _ = unsafe ImmReleaseContext(hwnd, himc) }
        let events = unsafe application.win32Keyboard.imeCompositionEvents(
          himc: himc, lParam: lParam)
        for event in events {
          dispatchEvent(event)
        }
        // The caret may have moved with the composition: the candidate window follows it.
        unsafe updateWin32ImmPosition(hwnd: hwnd)
        let handledMask = UInt32(GCS_RESULTSTR | GCS_COMPSTR)
        return (UInt32(truncatingIfNeeded: lParam) & handledMask) != 0 ? 0 : nil

      case win32WmImeEndComposition:
        dispatchEvent(.textComposing("", selection: nil))
        return 0

      case win32WmImeChar:
        // The result string was read from WM_IME_COMPOSITION; WM_CHAR for it would commit it a second time.
        return 0

      case UINT(WM_PAINT):
        var paint = unsafe PAINTSTRUCT()
        _ = unsafe BeginPaint(hwnd, &paint)
        _ = unsafe EndPaint(hwnd, &paint)
        needsDisplay = true
        return 0

      case UINT(WM_ERASEBKGND):
        return 1

      case UINT(WM_CLOSE):
        dispatchEvent(.closeRequested)
        return 0

      case UINT(WM_NCDESTROY):
        _ = unsafe SetWindowLongPtrW(hwnd, Int32(GWLP_USERDATA), 0)
        unsafe self.hwnd = nil
        return nil

      default:
        return nil
      }
    }

    /// Shows or hides the cursor at once where the pointer is over this window's client area, as `WM_SETCURSOR` comes
    /// with the next move of the pointer alone.
    @unsafe
    func refreshWin32Cursor(hwnd: HWND) {
      var point = POINT()
      // Fails while the desktop is locked or another one has the input, where no cursor of this window is to be seen:
      // the next `WM_SETCURSOR` sets it.
      guard unsafe GetCursorPos(&point) else { return }
      guard unsafe WindowFromPoint(point) == hwnd else { return }
      guard unsafe ScreenToClient(hwnd, &point) else {
        recordWin32Failure("ScreenToClient")
        return
      }
      let scale = max(geometry.pixelsPerPoint, 0.25)
      let logical = PortableSwiftUI.Point(x: Double(point.x) / scale, y: Double(point.y) / scale)
      guard
        Win32HitTestMapping.hitTestCode(at: logical, in: chromeLayout)
          == Win32HitTestMapping.htClient
      else { return }
      _ = unsafe SetCursor(isCursorHidden ? nil : win32LoadCursor(for: shownCursorShape))
    }

    @unsafe
    private func handleWin32ButtonDown(
      hwnd: HWND, button: PointerButton, clickCount: Int, lParam: LPARAM
    ) -> LRESULT {
      let point = logicalPointFromClient(lParam: lParam)
      lastPointerPosition = point
      switch chromeLayout.hitTest(point) {
      case .trafficLight(let tl) where button == .primary:
        var updatedChrome = chromeState
        updatedChrome.pressedButton = tl
        setWin32ChromeState(updatedChrome)
        _ = unsafe SetCapture(hwnd)
        needsDisplay = true
        dispatchEvent(.chromeChanged(updatedChrome))
      case .content:
        if button == .primary {
          isDraggingContent = true
          _ = unsafe SetCapture(hwnd)
        }
        dispatchEvent(
          .pointerDown(win32ContentPoint(from: point), button: button, clickCount: clickCount))
      case .resize, .titlebar, .trafficLight:
        break
      }
      return 0
    }

    @unsafe
    private func handleWin32ButtonUp(
      hwnd: HWND, button: PointerButton, lParam: LPARAM
    ) -> LRESULT {
      let point = logicalPointFromClient(lParam: lParam)
      lastPointerPosition = point
      let hit = chromeLayout.hitTest(point)

      if let pressedButton = chromeState.pressedButton, button == .primary {
        var updatedChrome = chromeState
        updatedChrome.pressedButton = nil
        setWin32ChromeState(updatedChrome)
        _ = ReleaseCapture()
        needsDisplay = true
        dispatchEvent(.chromeChanged(updatedChrome))
        if hit == .trafficLight(pressedButton) {
          switch pressedButton {
          case .close:
            dispatchEvent(.closeRequested)
          case .minimize:
            _ = unsafe ShowWindow(hwnd, SW_MINIMIZE)
          case .zoom:
            _ = unsafe ShowWindow(hwnd, chromeState.isMaximized ? SW_RESTORE : SW_MAXIMIZE)
          }
        }
        return 0
      }

      let wasDragging = isDraggingContent
      if button == .primary && isDraggingContent {
        isDraggingContent = false
        _ = ReleaseCapture()
      }
      if wasDragging || hit == .content {
        dispatchEvent(.pointerUp(win32ContentPoint(from: point), button: button))
      }
      return 0
    }

    /// Makes the window a borderless window over the monitor it is mostly on, keeping its style and placement for
    /// `leaveWin32Fullscreen(_:)`. The chrome is fullscreen before the window moves, so the `WM_SIZE` that moving sends
    /// finds it so; the monitor is the one the window is on before it moves, so it is read first.
    func enterWin32Fullscreen(_ hwnd: HWND) {
      var placement = WINDOWPLACEMENT()
      placement.length = UINT(MemoryLayout<WINDOWPLACEMENT>.size)
      guard unsafe GetWindowPlacement(hwnd, &placement) else {
        recordWin32Failure("GetWindowPlacement")
        return
      }
      guard let monitor = unsafe MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONEAREST)) else {
        recordWin32Failure("MonitorFromWindow")
        return
      }
      var info = MONITORINFO()
      info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
      guard unsafe GetMonitorInfoW(monitor, &info) else {
        recordWin32Failure("GetMonitorInfoW")
        return
      }
      let normal = placement.rcNormalPosition
      let before = Win32SavedPlacement(
        style: UInt32(truncatingIfNeeded: unsafe GetWindowLongPtrW(hwnd, Int32(GWL_STYLE))),
        showCommand: showCommandOnceShown == UInt32(SW_SHOWMAXIMIZED)
          ? showCommandOnceShown : placement.showCmd,
        normalLeft: normal.left,
        normalTop: normal.top,
        normalRight: normal.right,
        normalBottom: normal.bottom)
      guard fullscreen.enter(from: before) else { return }
      setWin32Fullscreen(true)
      isMovingForFullscreen = true
      defer { isMovingForFullscreen = false }
      _ = unsafe SetWindowLongPtrW(
        hwnd, Int32(GWL_STYLE), LONG_PTR(Win32FullscreenState.windowStyle(keeping: before.style)))
      let monitorRect = info.rcMonitor
      let moved = unsafe SetWindowPos(
        hwnd, nil, monitorRect.left, monitorRect.top, monitorRect.right - monitorRect.left,
        monitorRect.bottom - monitorRect.top,
        UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))
      guard moved else {
        recordWin32Failure("SetWindowPos")
        unsafe leaveWin32Fullscreen(hwnd)
        return
      }
      needsDisplay = true
      dispatchEvent(.chromeChanged(chromeState))
      wake()
    }

    /// Puts the window back as it was before `enterWin32Fullscreen(_:)`: its style, and by `SetWindowPlacement` its
    /// place and how it was shown, normal, maximized or minimized; a window hidden now stays hidden. The frame follows
    /// the style once the window is told that it changed.
    func leaveWin32Fullscreen(_ hwnd: HWND) {
      guard let before = fullscreen.leave() else { return }
      let restored = before.restored(
        over: UInt32(truncatingIfNeeded: unsafe GetWindowLongPtrW(hwnd, Int32(GWL_STYLE))))
      showCommandOnceShown =
        restored.showCommand == UInt32(SW_HIDE) ? before.showCommandOnceShown : UInt32(SW_SHOW)
      setWin32Fullscreen(false)
      isMovingForFullscreen = true
      defer { isMovingForFullscreen = false }
      _ = unsafe SetWindowLongPtrW(hwnd, Int32(GWL_STYLE), LONG_PTR(restored.style))
      var placement = WINDOWPLACEMENT()
      placement.length = UINT(MemoryLayout<WINDOWPLACEMENT>.size)
      placement.showCmd = restored.showCommand
      placement.rcNormalPosition = RECT(
        left: restored.normalLeft, top: restored.normalTop, right: restored.normalRight,
        bottom: restored.normalBottom)
      guard unsafe SetWindowPlacement(hwnd, &placement) else {
        recordWin32Failure("SetWindowPlacement")
        return
      }
      _ = unsafe SetWindowPos(
        hwnd, nil, 0, 0, 0, 0,
        UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))
      needsDisplay = true
      dispatchEvent(.chromeChanged(chromeState))
      wake()
    }

    private func setWin32Fullscreen(_ isFullscreen: Bool) {
      var updated = chromeState
      updated.isFullscreen = isFullscreen
      setWin32ChromeState(updated)
    }

    /// Records that Win32's `function` failed on this window, with the error the system left, for the event loop to
    /// throw.
    private func recordWin32Failure(_ function: String) {
      let code = GetLastError()
      application.recordFailure(
        PlatformError.systemCallFailed(
          function: function, code: Int32(bitPattern: code), reason: win32ErrorMessage(code)))
    }

    /// Puts IMM32's composition window at the caret and its candidate window below it, outside the caret's rectangle,
    /// in client pixels: `CFS_EXCLUDE` keeps a candidate window from covering the text being composed.
    @unsafe
    func updateWin32ImmPosition(hwnd: HWND) {
      guard let himc = unsafe ImmGetContext(hwnd) else { return }
      defer { _ = unsafe ImmReleaseContext(hwnd, himc) }
      let box = Win32ImeMapping.candidateExcludeRect(
        caretInSurface: lastCaretInSurface, scale: geometry.pixelsPerPoint)

      var comp = COMPOSITIONFORM(
        dwStyle: DWORD(CFS_POINT),
        ptCurrentPos: POINT(x: box.left, y: box.top),
        rcArea: RECT(left: 0, top: 0, right: 0, bottom: 0))
      _ = unsafe ImmSetCompositionWindow(himc, &comp)

      var candidate = CANDIDATEFORM(
        dwIndex: 0,
        dwStyle: DWORD(CFS_EXCLUDE),
        ptCurrentPos: POINT(x: box.left, y: box.bottom),
        rcArea: RECT(left: box.left, top: box.top, right: box.right, bottom: box.bottom))
      _ = unsafe ImmSetCandidateWindow(himc, &candidate)
    }

    /// Associates the window with the default input context (`enabled`) or disassociates it, so that the IME is off for
    /// a window with no text input focused or for a password field; `IACE_DEFAULT` is the flag that associates the
    /// default context. With `cancelActive`, a composition the context holds is cancelled first. When enabled, the
    /// composition and candidate windows are placed at the caret.
    @unsafe
    func setWin32ImmEnabled(_ enabled: Bool, cancelActive: Bool, hwnd: HWND) {
      if cancelActive, let himc = unsafe ImmGetContext(hwnd) {
        _ = unsafe ImmNotifyIME(himc, DWORD(NI_COMPOSITIONSTR), DWORD(CPS_CANCEL), 0)
        _ = unsafe ImmReleaseContext(hwnd, himc)
      }
      _ = unsafe ImmAssociateContextEx(hwnd, nil, enabled ? DWORD(IACE_DEFAULT) : 0)
      if enabled {
        unsafe updateWin32ImmPosition(hwnd: hwnd)
      }
    }

    private func logicalPointFromClient(lParam: LPARAM) -> PortableSwiftUI.Point {
      let scale = max(geometry.pixelsPerPoint, 0.25)
      return PortableSwiftUI.Point(
        x: Double(win32GetX(lParam)) / scale,
        y: Double(win32GetY(lParam)) / scale)
    }

    private func win32ContentPoint(from point: PortableSwiftUI.Point) -> PortableSwiftUI.Point {
      PortableSwiftUI.Point(x: point.x, y: point.y - chromeLayout.contentRect.y)
    }

    private func updateWin32ChromeHover(at point: PortableSwiftUI.Point) {
      let layout = chromeLayout
      let hoveringCluster =
        layout.state.isTitlebarVisible && layout.trafficLightClusterRect.contains(point)
      let hovered: TrafficLightButton?
      if case .trafficLight(let tl) = layout.hitTest(point) {
        hovered = tl
      } else {
        hovered = nil
      }
      if chromeState.isHoveringTrafficLights != hoveringCluster
        || chromeState.hoveredButton != hovered
      {
        var updatedChrome = chromeState
        updatedChrome.isHoveringTrafficLights = hoveringCluster
        updatedChrome.hoveredButton = hovered
        setWin32ChromeState(updatedChrome)
        needsDisplay = true
        dispatchEvent(.chromeChanged(updatedChrome))
      }
    }
  }
#endif

/// A Win32 window's style and where it is shown from, in the values `GetWindowLongPtrW(hwnd, GWL_STYLE)` and
/// `WINDOWPLACEMENT` hold: what a window keeps of itself while it is fullscreen, to put back by `SetWindowPlacement`.
/// Plain numbers, so that both systems keep and test it.
public struct Win32SavedPlacement: Hashable, Sendable {
  /// The window style, `GWL_STYLE`.
  public var style: UInt32
  /// `WINDOWPLACEMENT.showCmd`: how the window is shown, one of `SW_SHOWNORMAL`, `SW_SHOWMAXIMIZED` and
  /// `SW_SHOWMINIMIZED`.
  public var showCommand: UInt32
  /// `WINDOWPLACEMENT.rcNormalPosition`, in the coordinates `GetWindowPlacement` gives and `SetWindowPlacement` takes.
  public var normalLeft: Int32
  public var normalTop: Int32
  public var normalRight: Int32
  public var normalBottom: Int32

  public init(
    style: UInt32, showCommand: UInt32, normalLeft: Int32, normalTop: Int32, normalRight: Int32,
    normalBottom: Int32
  ) {
    self.style = style
    self.showCommand = showCommand
    self.normalLeft = normalLeft
    self.normalTop = normalTop
    self.normalRight = normalRight
    self.normalBottom = normalBottom
  }

  /// The show command that shows a window put back hidden as it was to be shown: `SW_SHOWMAXIMIZED` where it was
  /// maximized, as `restored(over:)` keeps nothing of that, else `SW_SHOW`.
  public var showCommandOnceShown: UInt32 { showCommand == 3 ? 3 : 5 }

  /// What puts a window of `currentStyle` back to this placement. The style is without `WS_MAXIMIZE` and `WS_MINIMIZE`,
  /// which on a window still covering its monitor would have it keep that size: `SetWindowPlacement` maximizes and
  /// minimizes by `showCommand`. The window stays as visible as it is now, with `SW_HIDE` where it is hidden.
  public func restored(over currentStyle: UInt32) -> Win32SavedPlacement {
    let maximize: UInt32 = 0x0100_0000
    let minimize: UInt32 = 0x2000_0000
    let visible: UInt32 = 0x1000_0000
    var restored = self
    restored.style = (style & ~(maximize | minimize | visible)) | (currentStyle & visible)
    if currentStyle & visible == 0 { restored.showCommand = 0 }
    return restored
  }
}

/// What a Win32 window keeps while it is fullscreen, in pure Swift so that both systems test the states it goes
/// through: the placement it had before, which leaving puts back. A second request to enter changes nothing: the
/// placement kept is the one from the first, never the fullscreen window's own.
public struct Win32FullscreenState: Hashable, Sendable {
  /// The style of a fullscreen window that had `style`: `WS_POPUP`, one with no frame, which `Window`'s own chrome draws
  /// all of, and `WS_VISIBLE` only where `style` has it.
  public static func windowStyle(keeping style: UInt32) -> UInt32 {
    0x8000_0000 | (style & 0x1000_0000)
  }

  /// The style and placement the window returns to when it leaves fullscreen; `nil` while it is not fullscreen.
  public private(set) var before: Win32SavedPlacement?

  public init() {}

  /// The window becomes fullscreen from `placement`, which is kept to return to. Returns whether the window is to be
  /// made fullscreen now: `false` where it is fullscreen already, as `placement` is then its fullscreen one and the
  /// placement kept at the first entry stays.
  public mutating func enter(from placement: Win32SavedPlacement) -> Bool {
    guard before == nil else { return false }
    before = placement
    return true
  }

  /// The window leaves fullscreen: the placement to put back, or `nil` where the window is not fullscreen.
  public mutating func leave() -> Win32SavedPlacement? {
    defer { before = nil }
    return before
  }
}
