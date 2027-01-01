import Impeller
import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

private let family = "👨‍👩‍👧‍👦"

/// P0-3, asked of Impeller's own functions: what they answer for the texts that an editor has to survive. The font size
/// is 20 throughout.
@MainActor
struct ParagraphTests {
  private func paragraph(_ runs: [(text: String, family: String)], width: Float = 1_000) throws
    -> Paragraph
  {
    let context = try TypographyContext()
    let files = [
      TestFonts.latin: "NotoSans-Regular.ttf", TestFonts.chinese: "NotoSansTC-Regular.otf",
      TestFonts.hebrew: "NotoSansHebrew-Regular.ttf", TestFonts.emoji: "NotoColorEmoji.ttf",
    ]
    for (family, file) in files {
      try context.register(try FontFile(path: TestFonts.path(file)), family: family)
    }
    let builder = try ParagraphBuilder(context)
    for run in runs {
      let style = try ParagraphStyle()
      style.setFontFamily(run.family)
      style.setFontSize(20)
      builder.pushStyle(style)
      builder.addText(run.text)
      builder.popStyle()
    }
    return try builder.build(width: width)
  }

  @Test func anEmptyTextHasAHeightAndNoLineAndNoGlyph() throws {
    let empty = try paragraph([("", TestFonts.latin)])
    print(
      "P0-3 empty: height \(empty.height), lines \(empty.lineCount), longest line \(empty.longestLineWidth)"
    )
    #expect(empty.height > 20)
    #expect(empty.lineCount == 0)
    #expect(try empty.lineMetrics() == [])
    #expect(empty.glyph(at: 0) == nil)
    #expect(empty.glyph(nearest: Impeller.Point(x: 0, y: 0)) == nil)
    // Not 0, so a width of an empty text is never taken from here.
    #expect(empty.longestLineWidth < 0)
  }

  @Test func aTrailingLineBreakHasALineOfItsOwnButNoGlyph() throws {
    let text = try paragraph([("Greet\n", TestFonts.latin)])
    let lines = try text.lineMetrics()
    print("P0-3 \"Greet\\n\": height \(text.height), lines \(lines)")
    #expect(lines.count == 2)
    #expect(lines.first?.isHardBreak == true)
    #expect(text.glyph(at: 6) == nil)
    #expect(lines.last?.width == 0)
    #expect((lines.last?.top ?? 0) > 20)
  }

  @Test func chineseIsWrappedBetweenItsCharacters() throws {
    let text = try paragraph([("哈囉世界\n第二行", TestFonts.chinese)], width: 50)
    let lines = try text.lineMetrics()
    print("P0-3 Chinese at 50: \(lines.map { "\($0.start)..<\($0.end) width \($0.width)" })")
    #expect(lines.count == 4)
    #expect(lines.map(\.isHardBreak) == [false, true, false, true])
    #expect(lines.allSatisfy { $0.width <= 50 })
  }

  @Test func anEmojiOfSevenScalarsIsOneCluster() throws {
    let text = try paragraph([
      ("A", TestFonts.latin), (family, TestFonts.emoji), ("B", TestFonts.latin),
    ])
    let clusters = (1..<12).map { text.glyph(at: $0)?.cluster }
    print("P0-3 family: \(String(describing: text.glyph(at: 5)))")
    #expect(clusters == Array(repeating: UTF16Range(start: 1, end: 12), count: 11))
    #expect((text.glyph(at: 1)?.bounds.width ?? 0) > 15)
    #expect((text.glyph(at: 1)?.bounds.width ?? 99) < 30)
    #expect(text.glyph(at: 12)?.cluster == UTF16Range(start: 12, end: 13))
  }

  /// The test font has the ligatures. Impeller answers for each letter with its share of the one glyph.
  @Test func aLigatureIsSplitEvenlyBetweenItsLetters() throws {
    let text = try paragraph([("fi fl ->", TestFonts.latin)])
    let glyphs = try (0..<8).map { try #require(text.glyph(at: $0)) }
    print(
      "P0-3 \"fi fl ->\": \(glyphs.map { "\($0.cluster.start) x \($0.bounds.x) w \($0.bounds.width)" })"
    )
    #expect(glyphs.map(\.cluster) == (0..<8).map { UTF16Range(start: $0, end: $0 + 1) })
    // An i of its own is narrower than an f.
    #expect(glyphs[0].bounds.width == glyphs[1].bounds.width)
    for (left, right) in zip(glyphs, glyphs.dropFirst()) {
      #expect(abs(left.bounds.x + left.bounds.width - right.bounds.x) < 0.01)
    }
    #expect(glyphs.allSatisfy { $0.bounds.width > 0 })
  }

  @Test func hebrewRunsFromRightToLeftInsideLatin() throws {
    let text = try paragraph([
      ("Greet ", TestFonts.latin), ("שלום", TestFonts.hebrew), (" 123", TestFonts.latin),
    ])
    let hebrew = try (6..<10).map { try #require(text.glyph(at: $0)) }
    print("P0-3 Hebrew: \(hebrew.map { "x \($0.bounds.x) w \($0.bounds.width)" })")
    #expect(hebrew.allSatisfy { $0.direction == .rightToLeft })
    #expect(hebrew.map(\.bounds.x) == hebrew.map(\.bounds.x).sorted(by: >))
    #expect(text.glyph(at: 11)?.direction == .leftToRight)
  }

  @Test func aPointFindsItsGlyph() throws {
    let text = try paragraph([("哈囉世界\n第二行", TestFonts.chinese)], width: 50)
    for offset in [0, 1, 2, 3, 5, 6, 7] {
      let glyph = try #require(text.glyph(at: offset))
      let center = Impeller.Point(
        x: glyph.bounds.x + glyph.bounds.width / 2, y: glyph.bounds.y + glyph.bounds.height / 2)
      #expect(text.glyph(nearest: center) == glyph)
    }
  }

  @Test func wordsAndIntrinsicWidthsAreKnown() throws {
    let text = try paragraph([("Greet 123", TestFonts.latin)])
    #expect(text.wordBoundary(at: 2) == UTF16Range(start: 0, end: 5))
    #expect(text.wordBoundary(at: 7) == UTF16Range(start: 6, end: 9))
    #expect(text.minIntrinsicWidth < text.maxIntrinsicWidth)
    #expect(abs(text.maxIntrinsicWidth - text.longestLineWidth) < 1)
    #expect(text.maxWidth == 1_000)
    #expect(text.alphabeticBaseline > 0)
    #expect(text.ideographicBaseline > text.alphabeticBaseline)
  }

  /// P0-5. Impeller's answer to a family it does not know is a font of the machine, and it tells nobody. This is why
  /// `FontRegistry` refuses such a family itself.
  @Test func anUnknownFamilyIsSilentlyDrawnWithAnotherFont() throws {
    let unknown = try paragraph([("Greet", "No Such Family")])
    print("P0-5 unknown family: \"Greet\" is \(unknown.longestLineWidth) wide")
    #expect(unknown.longestLineWidth > 0)
  }

  /// P0-5. On Linux every character that the family lacks has the width of the same box, however wide the machine's font
  /// has it. On Windows, Impeller's raw ParagraphBuilder invokes DirectWrite fallback unless `FontRegistry` gates runs.
  @Test(
    .enabled(
      if: Machine.isLinux,
      "Linux raw ParagraphBuilder draws a tofu box; Windows falls back via DirectWrite outside FontRegistry"
    ))
  func aMissingGlyphOfARegisteredFamilyIsABoxAndNotTheMachinesGlyph() throws {
    let box = try #require(try paragraph([("你", TestFonts.latin)]).glyph(at: 0)).bounds.width
    let other = try #require(try paragraph([("ש", TestFonts.latin)]).glyph(at: 0)).bounds.width
    let real = try #require(try paragraph([("你", TestFonts.chinese)]).glyph(at: 0)).bounds.width
    print("P0-5 missing glyph: box \(box) and \(other) wide, the real character \(real)")
    #expect(box == other)
    #expect(box != real)
  }
}
