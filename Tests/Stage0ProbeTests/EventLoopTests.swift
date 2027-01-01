import Impeller
import TestSupport
import Testing

/// P0-1, P0-2, P0-4, and Stage 1W native Wayland probes. Each probe runs in its own process on a dedicated headless
/// `weston` instance with a unique per-test socket.
@Suite(.serialized, .enabled(if: Machine.isLinux, "headless weston runs on Linux"))
struct EventLoopTests {
  private let wakeBudget = 100.0

  @Test func aDetachedTaskReachesTheMainActorWhileTheLoopWaits() async throws {
    let report = try await ProbeApp.run("latency", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.number("changes") == 25)
    #expect(try report.number("hop-max-ms") < wakeBudget)
  }

  @Test func aLoopThatCannotServeTheMainActorSaysSo() async throws {
    let report = try await ProbeApp.run("nested-run", on: .wayland)
    #expect(try report.text("error").contains("Call it from synchronous code of main.swift"))
    // The loop that was refused has not closed Wayland for the outer loop.
    #expect(try report.text("driver-after") == "wayland")
  }
}

@Suite(.serialized, .enabled(if: Machine.isLinux, "headless weston runs on Linux"))
struct WindowLoopTests {
  private let wakeBudget = 100.0

  @Test func aChangeOnTheMainActorIsDrawnWhileTheLoopWaits() async throws {
    let report = try await ProbeApp.run("latency-with-window", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.number("changes") == 25)
    #expect(try report.number("hop-max-ms") < wakeBudget)
    #expect(try report.number("frame-max-ms") < wakeBudget)
  }

  @Test func aWakeAmongTheEventsTakenIsNotLost() async throws {
    let report = try await ProbeApp.run("wake-among-events", on: .wayland)
    #expect(try report.text("work") == "done")
  }

  /// A loop that polled at the slowest useful rate, 10 times a second, would be over the budget.
  @Test func anIdleWindowWakesNobody() async throws {
    let report = try await ProbeApp.run("idle", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.number("wakes-in-a-second") < 8)
    #expect(try report.number("frames-in-a-second") == 0)
  }

  /// The ticks are 20 ms apart for 400 ms, and each asks for a frame.
  @Test(arguments: ["suspended", "hidden"])
  func timersGoOnWhileAnUnseenWindowTakesNoFrame(state: String) async throws {
    let report = try await ProbeApp.run("obscured", on: .wayland)
    #expect(try report.number("\(state)-ticks") >= 10)
    #expect(try report.number("\(state)-longest-gap-ms") < wakeBudget)
    #expect(try report.number("\(state)-frames") == 0)
    #expect(try report.number("seen-frames") > 0)
    #expect(try report.number("shown-again-frames") > 0)
  }

  @Test func theFirstFrameAfterAResizeAndFractionalScaleHasTheNewSize() async throws {
    let report = try await ProbeApp.run("resize", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.number("sizes") == 32)
    #expect(try report.text("scale-125") == "800x600")
    #expect(try report.text("scale-150") == "960x720")
    #expect(try report.text("scale-200") == "1280x960")
    #expect(try report.text("wrong") == "[]")
  }

  @Test func theGraphicsEndWithTheLoop() async throws {
    let report = try await ProbeApp.run("shutdown", on: .wayland)
    #expect(try report.number("graphics-threads") > 0)
    #expect(try report.text("graphics-threads-left") == "[]")
  }

  @Test func anInputMethodsTextAndCandidatePlaceGoThroughTheEditor() async throws {
    let report = try await ProbeApp.run("input-method", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    let committed = "Greet 你好 👨‍👩‍👧‍👦"
    #expect(try report.text("composing-text") == committed)
    #expect(try report.text("composing-shown") == committed + "ㄋㄧˇ")
    // In scalars: 9 before the emoji, 7 of the emoji.
    #expect(try report.number("composing-caret") == 19)
    #expect(try report.number("converting-caret") == 17)
    #expect(try report.text("committed-text") == committed + "你好")
    for step in ["composing", "converting", "committed"] {
      #expect(try report.number("\(step)-area-off-by") < 1)
      // Cursor rectangle includes the 28 pt Sequoia CSD titlebar offset.
      #expect(try report.number("\(step)-area-y") >= 28)
    }
    #expect(try report.number("converting-area-x") < report.number("composing-area-x"))
  }

  @Test func clipboardSelfRoundtripDoesNotDeadlock() async throws {
    let report = try await ProbeApp.run("clipboard", on: .wayland)
    #expect(try report.text("clipboard-readback") == "Wayland CSD 剪貼簿 👨‍👩‍👧‍👦")
  }
}

@Suite(.enabled(if: Machine.isLinux, "it measures Impeller's Wayland surface extension"))
struct VulkanTests {
  /// Wayland's surfaces leave their extent undefined and rely on VulkanInterposer.
  @Test func aSurfaceOfUndefinedExtentIsDrawnAtTheWindowsSize() async throws {
    let report = try await ProbeApp.run("undefined-extent", on: .headless)
    #expect(try report.text("wanted-640x480") == "640x480")
    #expect(try report.text("wanted-801x333") == "801x333")
  }

  @Test func impellerEnablesTheWaylandSurfaceExtensionByItself() async throws {
    let report = try await ProbeApp.run("undefined-extent", on: .headless)
    let extensions = try report.text("extensions-of-impeller").split(separator: " ")
    for name in ["VK_KHR_surface", "VK_KHR_wayland_surface"] {
      #expect(extensions.contains(Substring(name)))
    }
  }

  /// A window asks its swapchain for its size before every frame: Impeller is told only when the size changed from the
  /// one last sent, or it would rebuild the swapchain every frame.
  @MainActor
  @Test func aSwapchainTellsImpellerOnlyTheSizesThatChanged() throws {
    let context = try Context.vulkan(instanceExtensions: ["VK_EXT_headless_surface"])
    let first = Impeller.PixelSize(width: 640, height: 480)
    let second = Impeller.PixelSize(width: 801, height: 333)
    let swapchain = try VulkanSwapchain.headless(context: context, size: first)
    #expect(swapchain.sizeSends == 1)
    swapchain.size = first
    #expect(swapchain.sizeSends == 1)
    #expect(swapchain.size == first)
    swapchain.size = second
    #expect(swapchain.sizeSends == 2)
    #expect(swapchain.size == second)
    // Back to a size sent before, which is a change from the last one sent.
    swapchain.size = first
    #expect(swapchain.sizeSends == 3)
  }
}
