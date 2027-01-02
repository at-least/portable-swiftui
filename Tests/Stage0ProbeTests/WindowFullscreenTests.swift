import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIPlatform

/// `Window.setFullscreen(_:)`: what Win32 keeps of a window while it is fullscreen, in pure Swift on both systems, and
/// under a real compositor on Linux, where the request is answered by a configure.
struct Win32FullscreenStateTests {
  @Test func enteringKeepsThePlacementToReturnToAndEnteringAgainKeepsIt() {
    var state = Win32FullscreenState()
    #expect(state.before == nil)
    // `WS_OVERLAPPEDWINDOW | WS_VISIBLE`, shown normal at (100, 50).
    let floating = Win32SavedPlacement(
      style: 0x10CF_0000, showCommand: 1, normalLeft: 100, normalTop: 50, normalRight: 420,
      normalBottom: 250)
    let entered = state.enter(from: floating)
    #expect(entered)
    #expect(state.before == floating)
    // The fullscreen window's own placement, read by a second request, is not kept in the first one's place.
    let covering = Win32SavedPlacement(
      style: Win32FullscreenState.windowStyle, showCommand: 1, normalLeft: 0, normalTop: 0,
      normalRight: 1920, normalBottom: 1080)
    let enteredAgain = state.enter(from: covering)
    #expect(!enteredAgain)
    #expect(state.before == floating)
    // Leaving puts the first one back, once.
    let putBack = state.leave()
    #expect(putBack == floating)
    #expect(state.before == nil)
    let leftAgain = state.leave()
    #expect(leftAgain == nil)
    // A window that was maximized before is put back maximized: the show command is kept as it was.
    let maximized = Win32SavedPlacement(
      style: 0x10CF_0000, showCommand: 3, normalLeft: 100, normalTop: 50, normalRight: 420,
      normalBottom: 250)
    let enteredMaximized = state.enter(from: maximized)
    let putBackMaximized = state.leave()
    #expect(enteredMaximized)
    #expect(putBackMaximized == maximized)
  }

  @Test func theFullscreenStyleIsAPopupThatIsShownAndNothingOfTheFrame() {
    // `WS_POPUP` (0x80000000) and `WS_VISIBLE` (0x10000000): no `WS_CAPTION`, `WS_THICKFRAME`, `WS_SYSMENU`,
    // `WS_MINIMIZEBOX` or `WS_MAXIMIZEBOX` of `WS_OVERLAPPEDWINDOW`, which `Window`'s own chrome stands in for.
    #expect(Win32FullscreenState.windowStyle == 0x8000_0000 | 0x1000_0000)
    #expect(Win32FullscreenState.windowStyle & 0x00CF_0000 == 0)
  }

  @Test func theChromeDrawsNoTitlebarAndNoResizeEdgesWhileFullscreen() {
    let fullscreen = WindowChromeState(title: "Full", isFocused: true, isFullscreen: true)
    let layout = WindowChromeLayout(windowSize: Size(width: 1920, height: 1080), state: fullscreen)
    #expect(!layout.state.isTitlebarVisible)
    #expect(layout.contentRect == Rect(x: 0, y: 0, width: 1920, height: 1080))
    #expect(!fullscreen.allowsInteractiveResize)
  }
}

/// `Window.setFullscreen(_:)` under `weston`: a request to go fullscreen is answered by a configure of the output's
/// size with the fullscreen state, which `isFullscreen`, the window's size and the chrome follow, and a request to
/// leave by one that leaves the size to the window, which takes back the one it had before.
@Suite(.serialized, .enabled(if: Machine.isLinux, "headless weston runs on Linux"))
struct WindowFullscreenTests {
  @Test
  func aRequestToGoFullscreenIsAnsweredByAConfigureOfTheOutputsSizeAndLeavingTakesTheSizeBack()
    async throws
  {
    let report = try await ProbeApp.run("fullscreen", on: .wayland)

    // A window of the probe's own size, with its titlebar.
    #expect(try report.text("before") == "false")
    #expect(try report.text("before-size") == "320x200")
    #expect(try report.text("before-pixels") == "320x200")
    #expect(try report.text("before-titlebar") == "true")

    // weston's headless output is 1280x800: the compositor's answer makes the window that size, drawn at that size,
    // with no titlebar, and tells the chrome once.
    #expect(try report.text("fullscreen") == "true")
    #expect(try report.text("fullscreen-size") == "1280x800")
    #expect(try report.text("fullscreen-pixels") == "1280x800")
    #expect(try report.text("fullscreen-titlebar") == "false")
    #expect(try report.number("fullscreen-changes") == 1)
    #expect(try report.number("restored-so-far") == 0)

    // Leaving: the compositor's configure names no size, so the window takes back the one it had before, drawn at that
    // size, with its titlebar, and the chrome is told once more.
    #expect(try report.text("after") == "false")
    #expect(try report.text("after-size") == "320x200")
    #expect(try report.text("after-pixels") == "320x200")
    #expect(try report.text("after-titlebar") == "true")
    #expect(try report.number("fullscreen-changes-after") == 1)
    #expect(try report.number("restored-changes") == 1)
  }
}
