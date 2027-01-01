import TestSupport
import Testing

/// The bound under every probe, which a probe that hangs fails at rather than holds up the run, and the lines a probe
/// printed, which every probe's test reads.
struct CommandTests {
  @Test(.enabled(if: Machine.isLinux, "runs /bin/sh"))
  func aCommandAtItsBoundIsKilledWithWhatItStarted() async throws {
    let clock = ContinuousClock()
    let began = clock.now
    let error = await #expect(throws: CommandError.self) {
      try await Command("/bin/sh", ["-c", "sleep 20 & echo started; sleep 20"])
        .output(within: .milliseconds(300))
    }
    #expect(clock.now - began < .seconds(5))
    #expect(error?.description.contains("it printed:\nstarted") == true)
  }

  /// What a probe printed on Windows ends its lines with `\r\n`, and on Linux with `\n`: the report reads both, as
  /// `ProbeApp.run` hands either to a test.
  @Test(
    arguments: [
      "driver=win32\nscale=1.0\nstart_area=40.0,78.0,2.0,18.0\n",
      "driver=win32\r\nscale=1.0\r\nstart_area=40.0,78.0,2.0,18.0\r\n",
    ]
  )
  func aReportSplitsLfAndCrlfLinesCleanly(printed: String) throws {
    let report = ProbeReport(printed)
    #expect(try report.text("driver") == "win32")
    #expect(try report.number("scale") == 1.0)
    #expect(try report.text("start_area") == "40.0,78.0,2.0,18.0")
  }
}
