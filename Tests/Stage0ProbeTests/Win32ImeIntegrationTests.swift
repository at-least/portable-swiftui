import TestSupport
import Testing

/// The IMM32 session of a real window on Windows, through its own `HWND` and window procedure: `Window` associates
/// the window with the default input context while a text input of normal purpose is focused and places the
/// composition and candidate windows at the caret, disassociates it for a password field and once no text input is
/// focused, and answers the IME messages the system sends as `Win32Platform` says. The messages go through
/// `SendMessageW`, which runs the window's procedure as the message loop would, with no loop running. The window is
/// made in Stage0ProbeApp's own process (the `win32-ime` probe), as `Application` takes the main thread's dispatch
/// handle, which the test runner's process does not give it.
@Suite(
  .serialized,
  .enabled(if: Machine.isWindows, "exercises real Win32 HWND and IMM32 APIs on Windows"))
struct Win32ImeIntegrationTests {
  @Test
  func `the input context follows the session and its windows stand at the caret`() async throws {
    let report = try await ProbeApp.run("win32-ime", on: .headless)
    #expect(try report.text("driver") == "win32")

    // The caret is held in the surface, under the 28 pt titlebar. The window has the default input context, its
    // composition window at the caret's corner (CFS_POINT) and its candidate window below the caret, kept out of the
    // caret's rectangle in client pixels (CFS_EXCLUDE): what Win32ImeMapping makes of the caret at the window's scale.
    #expect(try report.text("start_area") == "40.0,78.0,2.0,18.0")
    #expect(try report.text("start_has_context") == "true")
    #expect(try report.number("start_comp_style") == 0x0002)
    #expect(try report.number("start_cand_style") == 0x0080)
    #expect(try report.text("start_exclude_matches_mapping") == "true")
    #expect(try report.text("start_comp_at_left_top") == "true")
    #expect(try report.text("start_cand_at_left_bottom") == "true")

    // WM_IME_SETCONTEXT with every ISC_* flag is answered and keeps the context; WM_IME_CHAR for a composed character
    // commits nothing; WM_IME_COMPOSITION with no GCS_* flag ends the preedit.
    #expect(try report.text("set_context_keeps_context") == "true")
    #expect(try report.text("ime_char_commits_nothing") == "true")
    #expect(try report.text("cancel_emits_empty_preedit") == "true")

    // A password field leaves the window with no input context.
    #expect(try report.text("password_has_context") == "false")

    // A session at another caret brings the context back, and the windows moved with it, to the right and down.
    #expect(try report.text("moved_area") == "100.0,108.0,3.0,20.0")
    #expect(try report.text("moved_has_context") == "true")
    #expect(try report.number("moved_comp_style") == 0x0002)
    #expect(try report.number("moved_cand_style") == 0x0080)
    #expect(try report.text("moved_exclude_matches_mapping") == "true")
    #expect(try report.text("moved_comp_at_left_top") == "true")
    #expect(try report.text("moved_cand_at_left_bottom") == "true")
    #expect(try report.text("moved_right_and_down") == "true")

    // No text input focused: no input context.
    #expect(try report.text("stop_has_context") == "false")
  }
}
