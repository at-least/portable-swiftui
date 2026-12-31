import TestSupport
import Testing

/// P0-1. Each probe is a process whose main thread is in OneUISDL's own loop.
@Suite(.serialized)
struct EventLoopTests {
  private let wakeBudget = 100.0

  @Test func aDetachedTaskReachesTheMainActorWhileTheLoopWaits() async throws {
    let report = try await ProbeApp.run(
      "latency", on: Machine.isLinux ? .dummy : .system)
    #expect(try report.number("changes") == 25)
    #expect(try report.number("hop-max-ms") < wakeBudget)
  }

  @Test func aLoopThatCannotServeTheMainActorSaysSo() async throws {
    let report = try await ProbeApp.run(
      "nested-run", on: Machine.isLinux ? .dummy : .system)
    #expect(try report.text("error").contains("Call it from synchronous code of main.swift"))
    // The loop that was refused has not taken SDL from the one it was called in.
    #expect(try report.text("driver-after") != "none")
  }
}

@Suite(
  .serialized,
  .enabled(
    if: Machine.isLinux, "the virtual display is an X11 server; a Mac shows these on its own"))
struct WindowLoopTests {
  private let wakeBudget = 100.0

  @Test func aChangeOnTheMainActorIsDrawnWhileTheLoopWaits() async throws {
    let report = try await ProbeApp.run("latency-with-window", on: .virtual)
    #expect(try report.number("changes") == 25)
    #expect(try report.number("hop-max-ms") < wakeBudget)
    #expect(try report.number("frame-max-ms") < wakeBudget)
  }

  @Test func aWakeAmongTheEventsTakenIsNotLost() async throws {
    let report = try await ProbeApp.run("wake-among-events", on: .virtual)
    #expect(try report.text("work") == "done")
  }

  /// A loop that polled at the slowest useful rate, 10 times a second, would be over the budget.
  @Test func anIdleWindowWakesNobody() async throws {
    let report = try await ProbeApp.run("idle", on: .virtual)
    #expect(try report.text("driver") == "x11")
    #expect(try report.number("wakes-in-a-second") < 8)
    #expect(try report.number("frames-in-a-second") == 0)
  }

  /// The ticks are 20 ms apart for 400 ms, and each asks for a frame.
  @Test(arguments: ["occluded", "hidden"])
  func timersGoOnWhileAnUnseenWindowTakesNoFrame(state: String) async throws {
    let report = try await ProbeApp.run("obscured", on: .virtual)
    #expect(try report.number("\(state)-ticks") >= 10)
    #expect(try report.number("\(state)-longest-gap-ms") < wakeBudget)
    #expect(try report.number("\(state)-frames") == 0)
    #expect(try report.number("seen-frames") > 0)
    #expect(try report.number("shown-again-frames") > 0)
  }

  @Test func theFirstFrameAfterAResizeHasTheNewSize() async throws {
    let report = try await ProbeApp.run("resize", on: .virtual)
    #expect(try report.number("sizes") == 32)
    #expect(try report.text("wrong") == "[]")
  }

  @Test func theGraphicsEndWithTheLoop() async throws {
    let report = try await ProbeApp.run("shutdown", on: .virtual)
    #expect(try report.number("graphics-threads") > 0)
    #expect(try report.text("graphics-threads-left") == "[]")
  }

  @Test func anInputMethodsTextAndCandidatePlaceGoThroughTheEditor() async throws {
    let report = try await ProbeApp.run("input-method", on: .virtual)
    let committed = "Greet 你好 👨‍👩‍👧‍👦"
    #expect(try report.text("composing-text") == committed)
    #expect(try report.text("composing-shown") == committed + "ㄋㄧˇ")
    // In scalars: 9 before the emoji, 7 of the emoji.
    #expect(try report.number("composing-caret") == 19)
    #expect(try report.number("converting-caret") == 17)
    #expect(try report.text("committed-text") == committed + "你好")
    // SDL takes whole units.
    for step in ["composing", "converting", "committed"] {
      #expect(try report.number("\(step)-area-off-by") < 1)
    }
    #expect(try report.number("converting-area-x") < report.number("composing-area-x"))
  }
}

@Suite(.enabled(if: Machine.isLinux, "only Linux draws through Vulkan"))
struct VulkanTests {
  /// Wayland's surfaces have no size of their own either.
  @Test func aSurfaceOfUndefinedExtentIsDrawnAtTheWindowsSize() async throws {
    let report = try await ProbeApp.run("undefined-extent", on: .dummy)
    #expect(try report.text("wanted-640x480") == "640x480")
    #expect(try report.text("wanted-801x333") == "801x333")
  }

  @Test func impellerEnablesTheSurfaceExtensionsOfX11AndWaylandByItself() async throws {
    let report = try await ProbeApp.run("undefined-extent", on: .dummy)
    let extensions = try report.text("extensions-of-impeller").split(separator: " ")
    for name in [
      "VK_KHR_surface", "VK_KHR_xlib_surface", "VK_KHR_xcb_surface", "VK_KHR_wayland_surface",
    ] {
      #expect(extensions.contains(Substring(name)))
    }
  }
}
