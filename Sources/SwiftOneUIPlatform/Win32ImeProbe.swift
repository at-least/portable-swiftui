#if os(Windows)
  import WinSDK
#endif

/// What IMM32 holds for a window at one moment: whether the window has an input context, and where that context's
/// composition window and first candidate window stand, in client pixels. `Window` sets them for the focused text
/// input's caret; a test reads them back to see that the system was told.
public struct Win32ImmInspection: Equatable, Sendable {
  /// `ImmGetContext` gave a context: the window is associated with the default one, as a text input of normal purpose
  /// asks, and not with one disassociated for a password field or for no focused text input.
  public var hasContext: Bool
  /// `COMPOSITIONFORM.dwStyle` of the composition window: `CFS_POINT` where `Window` places it at the caret.
  public var compositionStyle: UInt32
  public var compositionX: Int32
  public var compositionY: Int32
  /// `CANDIDATEFORM.dwStyle` of the candidate window of index 0: `CFS_EXCLUDE` where `Window` keeps it out of the
  /// caret's rectangle.
  public var candidateStyle: UInt32
  public var candidateX: Int32
  public var candidateY: Int32
  /// `CANDIDATEFORM.rcArea` of the candidate window of index 0: the rectangle, in client pixels, that the candidate
  /// window is kept out of, which is the caret's.
  public var excludeLeft: Int32
  public var excludeTop: Int32
  public var excludeRight: Int32
  public var excludeBottom: Int32

  public init(
    hasContext: Bool = false,
    compositionStyle: UInt32 = 0,
    compositionX: Int32 = 0,
    compositionY: Int32 = 0,
    candidateStyle: UInt32 = 0,
    candidateX: Int32 = 0,
    candidateY: Int32 = 0,
    excludeLeft: Int32 = 0,
    excludeTop: Int32 = 0,
    excludeRight: Int32 = 0,
    excludeBottom: Int32 = 0
  ) {
    self.hasContext = hasContext
    self.compositionStyle = compositionStyle
    self.compositionX = compositionX
    self.compositionY = compositionY
    self.candidateStyle = candidateStyle
    self.candidateX = candidateX
    self.candidateY = candidateY
    self.excludeLeft = excludeLeft
    self.excludeTop = excludeTop
    self.excludeRight = excludeRight
    self.excludeBottom = excludeBottom
  }
}

/// Reads the IMM32 state of a window's real `HWND` and sends it the IME messages the system sends, so that a test
/// sees what `Window` told the input method. The functions do nothing on a system without Win32, where the tests
/// that call them are disabled by `Machine.isWindows`. A Windows session where IMM32 is disabled (`isImmEnabled`) gives
/// the window no input context, so the messages are still answered there but `inspect` holds nothing: the tests of
/// the context are enabled by `isImmEnabled` alone.
@MainActor
public enum Win32ImmProbe {
  /// Whether IMM32 is enabled in this Windows session: `GetSystemMetrics(SM_IMMENABLED)`, which is 0 in a
  /// non-interactive session (Session 0, a service's). There `imm32.dll` gives `ImmGetContext` and
  /// `ImmAssociateContextEx` nothing to work with, whatever `Window` asks of them. Without Win32 it is `false`.
  nonisolated public static var isImmEnabled: Bool {
    #if os(Windows)
      return GetSystemMetrics(Int32(SM_IMMENABLED)) != 0
    #else
      return false
    #endif
  }

  /// The input context of `window` and where its composition and candidate windows stand, as IMM32 holds them.
  public static func inspect(_ window: Window) -> Win32ImmInspection {
    #if os(Windows)
      guard let hwnd = unsafe window.hwnd, let himc = unsafe ImmGetContext(hwnd) else {
        return Win32ImmInspection()
      }
      defer { _ = unsafe ImmReleaseContext(hwnd, himc) }
      var composition = COMPOSITIONFORM(
        dwStyle: 0, ptCurrentPos: POINT(x: 0, y: 0),
        rcArea: RECT(left: 0, top: 0, right: 0, bottom: 0))
      var candidate = CANDIDATEFORM(
        dwIndex: 0, dwStyle: 0, ptCurrentPos: POINT(x: 0, y: 0),
        rcArea: RECT(left: 0, top: 0, right: 0, bottom: 0))
      _ = unsafe ImmGetCompositionWindow(himc, &composition)
      _ = unsafe ImmGetCandidateWindow(himc, 0, &candidate)
      return Win32ImmInspection(
        hasContext: true,
        compositionStyle: composition.dwStyle,
        compositionX: composition.ptCurrentPos.x,
        compositionY: composition.ptCurrentPos.y,
        candidateStyle: candidate.dwStyle,
        candidateX: candidate.ptCurrentPos.x,
        candidateY: candidate.ptCurrentPos.y,
        excludeLeft: candidate.rcArea.left,
        excludeTop: candidate.rcArea.top,
        excludeRight: candidate.rcArea.right,
        excludeBottom: candidate.rcArea.bottom)
    #else
      return Win32ImmInspection()
    #endif
  }

  /// Sends `window` `WM_IME_SETCONTEXT` with `lParam` as the window is activated, and returns what its procedure
  /// answered.
  public static func sendImeSetContext(_ window: Window, lParam: Int64) -> Int64 {
    #if os(Windows)
      guard let hwnd = unsafe window.hwnd else { return 0 }
      let answer = unsafe SendMessageW(
        hwnd, win32WmImeSetContext, 1, LPARAM(truncatingIfNeeded: lParam))
      return Int64(answer)
    #else
      return 0
    #endif
  }

  /// Sends `window` `WM_IME_CHAR` for `codeUnit`, one UTF-16 code unit, and returns what its procedure answered.
  public static func sendImeChar(_ window: Window, codeUnit: UInt16) -> Int64 {
    #if os(Windows)
      guard let hwnd = unsafe window.hwnd else { return 0 }
      let answer = unsafe SendMessageW(hwnd, win32WmImeChar, WPARAM(codeUnit), 0)
      return Int64(answer)
    #else
      return 0
    #endif
  }

  /// Sends `window` `WM_IME_COMPOSITION` with no `GCS_*` flag, which is the input method ending its composition
  /// without committing, and returns what its procedure answered.
  public static func sendImeCompositionCancel(_ window: Window) -> Int64 {
    #if os(Windows)
      guard let hwnd = unsafe window.hwnd else { return 0 }
      let answer = unsafe SendMessageW(hwnd, win32WmImeComposition, 0, 0)
      return Int64(answer)
    #else
      return 0
    #endif
  }

  /// Sends `window` `WM_IME_ENDCOMPOSITION`, the input method ending its composition, and returns what its procedure
  /// answered.
  public static func sendImeEndComposition(_ window: Window) -> Int64 {
    #if os(Windows)
      guard let hwnd = unsafe window.hwnd else { return 0 }
      let answer = unsafe SendMessageW(hwnd, win32WmImeEndComposition, 0, 0)
      return Int64(answer)
    #else
      return 0
    #endif
  }

  /// The pixels of `window` per point, which `Window` scales the caret's rectangle by for IMM32.
  public static func pixelsPerPoint(_ window: Window) -> Double {
    window.geometry.pixelsPerPoint
  }
}
