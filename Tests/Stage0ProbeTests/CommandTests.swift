import TestSupport
import Testing

/// The bound under every probe: a probe that hangs has to fail here and not to hold up the run.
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
}
