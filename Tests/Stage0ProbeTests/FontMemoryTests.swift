import Foundation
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

  /// Verifies the patched `at-least/impeller-natives` release frees offscreen Vulkan thread-local caches
  /// (`DisposeThreadLocalCachedResources`) instead of retaining per-image memory: unpatched Impeller kept 15-57 kB per
  /// image, patched keeps 0-0.2 kB.
  ///
  /// The probe reports the median of its samples, so that what is kept of an image, which is in every sample, is
  /// told from a transient mapping of the allocator or the driver, which is in some, and from a one-time allocation,
  /// which is in one. `OffscreenMemoryProbe` of Stage0ProbeApp says how many samples of how many draws, and why a
  /// sample is long: a transient mapping's bytes are the error of a sample however long it is, so of an image they are
  /// fewer the longer the sample. The budget is one 4 kB page kept of each image, where the least the unpatched
  /// release kept was 15 kB and the most a sample here is wrong is 1.4 kB on a GitHub runner, a third of it.
  @Test func anOffscreenImageReleasesItsMemory() async throws {
    // Not `ProbeApp.run`, whose bound of 25 s a loaded Linux worker has passed with the many draws of this probe's
    // samples (`OffscreenMemoryProbe`).
    let app = Bundle.module.bundleURL.deletingLastPathComponent().appending(path: "Stage0ProbeApp")
    let report = ProbeReport(
      try await Command(app.path, ["offscreen-memory"]).output(within: .seconds(60)))
    print("probe offscreen-memory:\n\(report)")
    let samples = try samples(of: report)
    let kept = try report.number("bytes-kept-of-an-image")
    // The median of seven samples, an odd number, is the fourth of them sorted: not a mean, which a one-time
    // allocation would raise, and not one sample.
    #expect(samples.count == 7)
    #expect(kept == Double(samples.sorted()[samples.count / 2]))
    #expect(kept < 4_096)
  }

  /// The samples the probe printed as `[1, 2, 3]`, in their order.
  private func samples(of report: ProbeReport) throws -> [Int] {
    let list = try report.text("bytes-kept-of-an-image-samples")
    try #require(list.first == "[", "the probe printed its samples as \(list)")
    try #require(list.last == "]", "the probe printed its samples as \(list)")
    return try list.dropFirst().dropLast().split(separator: ",").map {
      try #require(Int($0.trimmingCharacters(in: .whitespaces)))
    }
  }
}
