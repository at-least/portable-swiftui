import Foundation
import TestSupport
import Testing

/// P0-3's gap: this Impeller has no letter spacing, so neither has SwiftOneUI. The test fails with the first Impeller
/// that has it, and then letter spacing is to be wrapped and this file deleted.
struct LetterSpacingTests {
  @Test(.enabled(if: Machine.isLinux, "reads impeller.h through /usr/bin/env pkg-config"))
  func impellerStillHasNoLetterSpacing() async throws {
    let folder = try await Command(
      "/usr/bin/env", ["pkg-config", "--variable=includedir", "impeller"]
    ).output(within: .seconds(20)).trimmingCharacters(in: .whitespacesAndNewlines)
    let header = try String(
      contentsOf: URL(filePath: folder).appending(path: "impeller.h"), encoding: .utf8)
    #expect(header.contains("ImpellerParagraphStyleSetFontSize"))
    #expect(!header.lowercased().contains(/letter_?spacing/))
  }
}
