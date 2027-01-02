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
      style: Win32FullscreenState.windowStyle(keeping: floating.style), showCommand: 1,
      normalLeft: 0, normalTop: 0,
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
    let style = Win32FullscreenState.windowStyle(keeping: 0x10CF_0000)
    // `WS_POPUP` (0x80000000) and `WS_VISIBLE` (0x10000000): no `WS_CAPTION`, `WS_THICKFRAME`, `WS_SYSMENU`,
    // `WS_MINIMIZEBOX` or `WS_MAXIMIZEBOX` of `WS_OVERLAPPEDWINDOW`, which `Window`'s own chrome stands in for.
    #expect(style == 0x8000_0000 | 0x1000_0000)
    #expect(style & 0x00CF_0000 == 0)
  }

  @Test func theFullscreenStyleOfAHiddenWindowDoesNotShowIt() {
    // `WS_OVERLAPPEDWINDOW`, without `WS_VISIBLE`.
    #expect(Win32FullscreenState.windowStyle(keeping: 0x00CF_0000) == 0x8000_0000)
  }

  @Test func aMaximizedWindowIsPutBackWithoutTheMaximizeStyleSoThatItsPlacementMaximizesIt() {
    // `WS_OVERLAPPEDWINDOW | WS_VISIBLE | WS_MAXIMIZE`, shown maximized.
    let before = Win32SavedPlacement(
      style: 0x11CF_0000, showCommand: 3, normalLeft: 100, normalTop: 50, normalRight: 420,
      normalBottom: 250)
    let restored = before.restored(over: Win32FullscreenState.windowStyle(keeping: before.style))
    #expect(restored.style == 0x10CF_0000)
    #expect(restored.showCommand == 3)
    #expect(restored.normalLeft == 100)
    #expect(restored.normalBottom == 250)
  }

  @Test func aMinimizedWindowIsPutBackWithoutTheMinimizeStyle() {
    // `WS_OVERLAPPEDWINDOW | WS_VISIBLE | WS_MINIMIZE`, shown minimized.
    let before = Win32SavedPlacement(
      style: 0x30CF_0000, showCommand: 2, normalLeft: 100, normalTop: 50, normalRight: 420,
      normalBottom: 250)
    let restored = before.restored(over: 0x9000_0000)
    #expect(restored.style == 0x10CF_0000)
    #expect(restored.showCommand == 2)
  }

  @Test func aMaximizedWindowPutBackHiddenIsMaximizedOnceShown() {
    var before = Win32SavedPlacement(
      style: 0x11CF_0000, showCommand: 3, normalLeft: 100, normalTop: 50, normalRight: 420,
      normalBottom: 250)
    #expect(before.showCommandOnceShown == 3)
    before.showCommand = 1
    #expect(before.showCommandOnceShown == 5)
  }

  @Test func leavingFullscreenKeepsAHiddenWindowHidden() {
    let before = Win32SavedPlacement(
      style: 0x10CF_0000, showCommand: 1, normalLeft: 100, normalTop: 50, normalRight: 420,
      normalBottom: 250)
    // Hidden while fullscreen: `SW_HIDE`, and no `WS_VISIBLE`.
    let hidden = before.restored(over: 0x8000_0000)
    #expect(hidden.style == 0x00CF_0000)
    #expect(hidden.showCommand == 0)
    // Shown while fullscreen, having entered hidden.
    var enteredHidden = before
    enteredHidden.style = 0x00CF_0000
    let shown = enteredHidden.restored(over: 0x9000_0000)
    #expect(shown.style == 0x10CF_0000)
    #expect(shown.showCommand == 1)
  }

  @Test func theChromeDrawsNoTitlebarAndNoResizeEdgesWhileFullscreen() {
    let fullscreen = WindowChromeState(title: "Full", isFocused: true, isFullscreen: true)
    let layout = WindowChromeLayout(windowSize: Size(width: 1920, height: 1080), state: fullscreen)
    #expect(!layout.state.isTitlebarVisible)
    #expect(layout.contentRect == Rect(x: 0, y: 0, width: 1920, height: 1080))
    #expect(!fullscreen.allowsInteractiveResize)
  }
}

/// The size a Wayland window takes back when a configure ends fullscreen without naming one.
struct FullscreenReturnSizeTests {
  private let small = Size(width: 320, height: 200)
  private let resized = Size(width: 500, height: 300)
  private let output = Size(width: 1280, height: 800)

  @Test func fullscreenTheCompositorBeganEndsAtTheSizeFromBeforeIt() {
    var size = FullscreenReturnSize()
    let entered = size.configure(
      current: small, named: output, wasFullscreen: false, isFullscreen: true)
    #expect(entered == output)
    // A further configure while fullscreen keeps the size from before it.
    let again = size.configure(
      current: output, named: output, wasFullscreen: true, isFullscreen: true)
    #expect(again == output)
    let left = size.configure(current: output, named: nil, wasFullscreen: true, isFullscreen: false)
    #expect(left == small)
  }

  @Test func theSizeKeptIsTheOneAtTheConfigureThatMadeTheWindowFullscreen() {
    var size = FullscreenReturnSize()
    // A request withdrawn before any configure made the window fullscreen; the window was then resized.
    _ = size.configure(current: small, named: resized, wasFullscreen: false, isFullscreen: false)
    _ = size.configure(current: resized, named: output, wasFullscreen: false, isFullscreen: true)
    let left = size.configure(current: output, named: nil, wasFullscreen: true, isFullscreen: false)
    #expect(left == resized)
  }

  @Test func aNamedSizeIsTakenAndAnUnnamedOneOutsideFullscreenChangesNothing() {
    var size = FullscreenReturnSize()
    let unnamed = size.configure(
      current: small, named: nil, wasFullscreen: false, isFullscreen: false)
    #expect(unnamed == small)
    _ = size.configure(current: small, named: output, wasFullscreen: false, isFullscreen: true)
    let left = size.configure(
      current: output, named: resized, wasFullscreen: true, isFullscreen: false)
    #expect(left == resized)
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
