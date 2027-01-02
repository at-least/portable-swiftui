import TestSupport
import Testing

struct SwiftUIAppProbeTests {
  @Test(
    .enabled(
      if: Machine.isLinux,
      "the probe's windows need the headless weston that a test starts on Linux alone"))
  func anAppSharesItsStateAmongItsWindowsAndEndsWithTheLastOfThem() async throws {
    let report = try await ProbeApp.run("swiftui-app", on: .wayland)
    #expect(try report.text("windows") == "2")
    #expect(try report.text("shared_state") == "[0, 42]")
    #expect(try report.text("running_after_first_close") == "true")
    #expect(try report.text("ended_after_last_close") == "true")
    #expect(try report.text("graphics_threads_left") == "[]")
  }
}
