import TestSupport
import Testing

/// P1-1. The budgets were set before the first measurement.
@Suite(.enabled(if: Machine.isLinux, "the probe reads /proc/self/statm"))
struct FontMemoryTests {
  private let mebibyte = 1_048_576.0

  @Test func chineseFontsStayInsideTheirMemoryBudget() async throws {
    let report = try await ProbeApp.run("font-memory", on: .headless)
    let start = try report.number("start-bytes")
    let registered = try report.number("registered-bytes")
    let oneCharacter = try report.number("one-character-bytes")
    let first = try report.number("first-pass-bytes")
    let thousandMore = try report.number("thousand-more-frames-bytes")
    #expect(try report.number("characters") == 1_200)
    #expect(registered - start < 10 * mebibyte)
    #expect(first - oneCharacter < 64 * mebibyte)
    // The same characters again, in 1,000 frames: what grows here grows for ever. 8 kB kept of each is over it.
    #expect(thousandMore - first < 8 * mebibyte)
  }

  /// A fault of this Impeller: on Vulkan it lets go of what a draw took only as a swapchain gives its next image, so an
  /// offscreen image leaves some memory behind, as a window's frame does not. The test fails with the first Impeller
  /// that has it mended; then this is to say "< 1_000", and OffscreenRenderer's comment goes.
  @Test func anOffscreenImageStillLeavesMemoryBehind() async throws {
    let kept = try await ProbeApp.run("offscreen-memory", on: .headless).number(
      "bytes-kept-of-an-image")
    #expect(kept > 1_000)
    #expect(kept < 100_000)
  }
}
