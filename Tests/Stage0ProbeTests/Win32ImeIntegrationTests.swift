import SwiftOneUI
import SwiftOneUIPlatform
import TestSupport
import Testing

/// The IMM32 session of a real window on Windows, through its own `HWND` and window procedure: `Window` associates
/// the window with the default input context while a text input of normal purpose is focused and places the
/// composition and candidate windows at the caret, disassociates it for a password field and once no text input is
/// focused, and answers the IME messages the system sends as `Win32Platform` says. The messages go through
/// `SendMessageW`, which runs the window's procedure as the message loop would, with no loop running.
@MainActor
@Suite(
  .serialized,
  .enabled(if: Machine.isWindows, "exercises real Win32 HWND and IMM32 APIs on Windows"))
struct Win32ImeIntegrationTests {
  @Test func `the input context follows the session and its windows stand at the caret`() throws {
    let app = try Application(fonts: try TestFonts.registry())
    let window = try app.makeWindow(title: "IME Probe", size: Size(width: 400, height: 300))
    defer { app.close(window) }
    let focusID = InteractionID("f1")
    let scale = Win32ImmProbe.pixelsPerPoint(window)

    // A text input of normal purpose is focused: the window has the default input context, its composition window
    // stands at the caret's top-left corner (CFS_POINT) and its candidate window below the caret, kept out of the
    // caret's rectangle in client pixels (CFS_EXCLUDE). The caret is held in the surface, under the 28 pt titlebar.
    try window.startTextInput(
      session: TextInputSession(
        focusID: focusID, caretRect: Rect(x: 40, y: 50, width: 2, height: 18), purpose: .normal))
    #expect(window.textInputArea() == Rect(x: 40, y: 78, width: 2, height: 18))
    let started = Win32ImmProbe.inspect(window)
    #expect(started.hasContext)
    #expect(started.compositionStyle == 0x0002)
    #expect(started.candidateStyle == 0x0080)
    let caretBox = Win32ImeMapping.candidateExcludeRect(
      caretInSurface: window.textInputArea(), scale: scale)
    #expect(started.excludeLeft == caretBox.left)
    #expect(started.excludeTop == caretBox.top)
    #expect(started.excludeRight == caretBox.right)
    #expect(started.excludeBottom == caretBox.bottom)
    #expect(started.compositionX == caretBox.left)
    #expect(started.compositionY == caretBox.top)
    #expect(started.candidateX == caretBox.left)
    #expect(started.candidateY == caretBox.bottom)

    // The window is activated with every part of the context's UI asked for: the composition window, which the field
    // draws itself, is left out and the rest goes to the default procedure, which answers and keeps the context.
    _ = Win32ImmProbe.sendImeSetContext(window, lParam: 0xC000_000F)
    #expect(Win32ImmProbe.inspect(window).hasContext)

    var events: [WindowEvent] = []
    window.onEvent = { events.append($0) }

    // WM_IME_CHAR for a composed character commits nothing: the result string was read from WM_IME_COMPOSITION,
    // and a WM_CHAR for it would commit it a second time.
    _ = Win32ImmProbe.sendImeChar(window, codeUnit: 0x4E2D)
    #expect(events.isEmpty)

    // WM_IME_COMPOSITION with no GCS_* flag is the input method ending its composition without committing, as
    // Escape does: the preedit ends.
    _ = Win32ImmProbe.sendImeCompositionCancel(window)
    #expect(events == [.textComposing("", selection: nil)])

    // A password field: the input method is off for the window, which has no input context.
    try window.resetTextInput(
      session: TextInputSession(
        focusID: focusID, caretRect: Rect(x: 40, y: 50, width: 2, height: 18), purpose: .password))
    #expect(!Win32ImmProbe.inspect(window).hasContext)

    // A text input of normal purpose at another caret: the context is back and the windows moved with it.
    try window.resetTextInput(
      session: TextInputSession(
        focusID: focusID, caretRect: Rect(x: 100, y: 80, width: 3, height: 20), purpose: .normal))
    #expect(window.textInputArea() == Rect(x: 100, y: 108, width: 3, height: 20))
    let moved = Win32ImmProbe.inspect(window)
    let movedBox = Win32ImeMapping.candidateExcludeRect(
      caretInSurface: window.textInputArea(), scale: scale)
    #expect(moved.hasContext)
    #expect(moved.compositionStyle == 0x0002)
    #expect(moved.candidateStyle == 0x0080)
    #expect(moved.excludeLeft == movedBox.left)
    #expect(moved.excludeTop == movedBox.top)
    #expect(moved.excludeRight == movedBox.right)
    #expect(moved.excludeBottom == movedBox.bottom)
    #expect(moved.compositionX == movedBox.left)
    #expect(moved.candidateY == movedBox.bottom)
    #expect(moved.excludeLeft > caretBox.left)
    #expect(moved.excludeTop > caretBox.top)

    // No text input is focused: the window has no input context.
    try window.stopTextInput()
    #expect(!Win32ImmProbe.inspect(window).hasContext)
  }
}
