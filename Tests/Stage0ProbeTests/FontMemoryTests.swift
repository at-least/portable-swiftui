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

  /// Verifies the patched `at-least/impeller-natives` release frees offscreen Vulkan thread-local
  /// caches (`DisposeThreadLocalCachedResources`) instead of retaining per-image memory (unpatched
  /// Impeller kept 15-57 kB per image; patched keeps ~0.5-1.3 kB per image from allocator variance).
  @Test func anOffscreenImageReleasesItsMemory() async throws {
    let kept = try await ProbeApp.run("offscreen-memory", on: .headless).number(
      "bytes-kept-of-an-image")
    #expect(kept < 4_096)
  }
}
