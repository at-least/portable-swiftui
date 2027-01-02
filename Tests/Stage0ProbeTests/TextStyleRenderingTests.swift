import Impeller
import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIImpeller

private let black = PortableSwiftUI.Color(red: 0, green: 0, blue: 0)
private let words = "one two three four five six seven eight nine ten"
private let letters = "abcdefghijklmnopqrstuvwxyz"

/// What each field of a `TextStyle` beyond the font changes in what Impeller lays out and draws.
@MainActor
struct TextStyleRenderingTests {
  private func style(
    families: [String] = TestFonts.families, lineLimit: Int? = nil, reserves: Bool = false,
    lineSpacing: Double = 0, truncation: Text.TruncationMode = .tail,
    alignment: PortableSwiftUI.TextAlignment = .leading, design: Font.Design = .default,
    monospacedDigit: Bool = false
  ) -> TextStyle {
    TextStyle(
      families: families, size: 20, color: black, lineLimit: lineLimit,
      reservesLineLimitSpace: reserves, lineSpacing: lineSpacing, truncationMode: truncation,
      alignment: alignment, design: design, monospacedDigit: monospacedDigit)
  }

  private func layout(_ text: String, _ style: TextStyle, width: Double = 1_000) throws
    -> TextLayout
  {
    try TextLayout(text, style: style, width: width, fonts: try TestFonts.registry())
  }

  @Test func aLineLimitKeepsThatManyLinesAndEndsTheLastWithAnEllipsis() throws {
    let full = try layout(words, style(), width: 100)
    let cut = try layout(words, style(lineLimit: 2), width: 100)
    #expect(full.lineCount > 2)
    #expect(cut.lineCount == 2)
    #expect(cut.height < full.height)
    #expect(cut.width <= 100)
    #expect(cut.text.hasPrefix("one two \n"))
    #expect(cut.text.hasSuffix("…"))
  }

  @Test func aCutAtALineBreakShowsAnEllipsisToo() throws {
    #expect(try layout("one\ntwo\nthree", style(lineLimit: 2)).text == "one\ntwo…")
    #expect(try layout("one\ntwo", style(lineLimit: 1)).text == "one…")
  }

  @Test func aTextWithinItsLineLimitIsLeftAsItIs() throws {
    let plain = try layout("one two", style())
    let limited = try layout("one two", style(lineLimit: 3, truncation: .head))
    #expect(limited.text == "one two")
    #expect(limited.height == plain.height)
    #expect(limited.width == plain.width)
  }

  @Test func aLineLimitOfNoLinesTakesNoRoom() throws {
    let none = try layout(words, style(lineLimit: 0, reserves: true), width: 100)
    #expect(none.lineCount == 0)
    #expect(none.height == 0)
    #expect(none.width == 0)
  }

  @Test func headTruncationKeepsTheEndOfTheText() throws {
    let cut = try layout(letters, style(lineLimit: 1, truncation: .head), width: 100)
    #expect(cut.text.hasPrefix("…"))
    #expect(cut.text.hasSuffix("xyz"))
    #expect(cut.lineCount == 1)
    #expect(cut.width <= 100)
    // One more letter would not have fitted.
    let longer = "…" + letters.suffix(cut.text.count)
    #expect(try layout(longer, style()).width > 100)
  }

  @Test func middleTruncationKeepsBothEndsOfTheText() throws {
    let cut = try layout(letters, style(lineLimit: 1, truncation: .middle), width: 100)
    #expect(cut.text.hasPrefix("ab"))
    #expect(cut.text.hasSuffix("yz"))
    #expect(cut.text.contains("…"))
    #expect(cut.lineCount == 1)
    #expect(cut.width <= 100)
  }

  @Test func headTruncationOfSeveralLinesKeepsTheLinesAboveTheLast() throws {
    let full = try layout(words, style(), width: 100)
    let cut = try layout(words, style(lineLimit: 2, truncation: .head), width: 100)
    #expect(cut.lineCount == 2)
    #expect(cut.text.hasPrefix("one "))
    #expect(cut.text.contains("\n…"))
    #expect(cut.text.hasSuffix("ten"))
    #expect(cut.height < full.height)
  }

  @Test func reservedSpaceIsTheHeightOfTheWholeLineLimit() throws {
    let one = try layout("one", style())
    for text in ["one", ""] {
      let reserved = try layout(text, style(lineLimit: 3, reserves: true))
      #expect(reserved.height == one.height * 3)
    }
    let spaced = try layout("one", style(lineLimit: 3, reserves: true, lineSpacing: 5))
    #expect(spaced.height == one.height * 3 + 10)
    #expect(try layout("one", style(lineLimit: 3)).height == one.height)
  }

  @Test func lineSpacingSetsTheLinesApart() throws {
    let plain = try layout("AB\nCD\nEF", style())
    let spaced = try layout("AB\nCD\nEF", style(lineSpacing: 7))
    #expect(spaced.height == plain.height + 14)
    let end = TextPosition(endOf: plain.text)
    #expect(spaced.caretRect(at: end).y == plain.caretRect(at: end).y + 14)
    #expect(spaced.caretRect(at: .start) == plain.caretRect(at: .start))
    let onLast = spaced.caretRect(at: end)
    #expect(
      try spaced.position(nearest: PortableSwiftUI.Point(x: 500, y: onLast.y + onLast.height / 2))
        == end)
  }

  @Test func lineSpacingMovesTheDrawnLinesApart() throws {
    func rows(_ spacing: Double) throws -> [Int] {
      let op = DrawOp.text(
        "H\nH", style(lineSpacing: spacing), at: PortableSwiftUI.Point(x: 0, y: 0), width: 60)
      return try inkedRows([op], height: 96, scale: 1)
    }
    let plain = try rows(0)
    let spaced = try rows(20)
    let half = plain.count / 2
    #expect(spaced == plain.prefix(half) + plain.dropFirst(half).map { $0 + 20 })
  }

  @Test func alignmentPlacesEachLineAcrossTheWidth() throws {
    let text = "i\nmmmmmmmm"
    func firstX(_ alignment: PortableSwiftUI.TextAlignment) throws -> Double {
      try layout(text, style(alignment: alignment), width: 300).caretRect(at: .start).x
    }
    let short = try layout("i", style()).width
    #expect(try firstX(.leading) == 0)
    #expect(abs(try firstX(.center) - (300 - short) / 2) < 1)
    #expect(abs(try firstX(.trailing) - (300 - short)) < 1)
  }

  @Test func monospacedDigitsAreAllAsWide() throws {
    let fonts = try TestFonts.registryWithInter()
    func width(_ text: String, monospaced: Bool) throws -> Double {
      try TextLayout(
        text, style: style(families: TestFonts.interFamilies, monospacedDigit: monospaced),
        width: 1_000, fonts: fonts
      ).width
    }
    #expect(try width("1111111", monospaced: false) < width("0000000", monospaced: false))
    for digits in ["1111111", "4444444", "8888888"] {
      let difference = try width(digits, monospaced: true) - width("0000000", monospaced: true)
      #expect(abs(difference) < 0.01, "\(digits)")
    }
    // Only the digits change.
    #expect(try width("il", monospaced: true) == width("il", monospaced: false))
  }

  @Test func theMonospacedDesignDrawsTheSystemFontWithLettersAllAsWide() throws {
    let (fonts, families) = try FontRegistry.withSystemFallbacks()
    func width(_ text: String, design: Font.Design) throws -> Double {
      try TextLayout(
        text, style: style(families: families, design: design), width: 1_000, fonts: fonts
      ).width
    }
    #expect(try width("iiii", design: .default) < width("MMMM", design: .default))
    #expect(try width("iiii", design: .monospaced) == width("MMMM", design: .monospaced))
    #expect(try width("iiii", design: .serif) != width("iiii", design: .default))
    // The system has no rounded face, so that design draws as the plain one.
    #expect(try width("iiii", design: .rounded) == width("iiii", design: .default))
  }

  /// A layout looks no font up on the machine: what a design draws with was registered with the registry, or is refused.
  @Test func aDesignThatTheRegistryHasNoFamilyForIsRefused() throws {
    let fonts = try TestFonts.registryWithInter()
    for design in [Font.Design.monospaced, .serif] {
      #expect(throws: FontError.unregisteredDesign(design), "\(design)") {
        try TextLayout(
          "iiii", style: style(families: TestFonts.interFamilies, design: design), width: 1_000,
          fonts: fonts)
      }
    }
  }

  @Test func theMeasuredCapHeightIsThatOfTheFamilyTheDesignDraws() throws {
    let (fonts, families) = try FontRegistry.withSystemFallbacks()
    #if os(Windows)
      let (monospaced, serif) = ("Consolas", "Georgia")
    #else
      let (monospaced, serif) = ("Noto Sans Mono CJK TC", "Noto Serif CJK TC")
    #endif
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    for (design, family) in [(Font.Design.monospaced, monospaced), (.serif, serif)] {
      let metrics = measurer.measureMetrics(
        "Hx", style: style(families: families, design: design), proposedWidth: nil)
      try measurer.takeError()
      #expect(metrics.capHeight == fonts.capHeightRatio(of: family) * 20, "\(family)")
    }
  }

  @Test func aFamilyThatIsNotTheSystemFontKeepsItsOwnFaceInEveryDesign() throws {
    let plain = try layout("iiii MMMM", style())
    #expect(try layout("iiii MMMM", style(design: .monospaced)).width == plain.width)
  }

  /// The rows of an image that `ops` inked.
  private func inkedRows(_ ops: [DrawOp], height: Double, scale: Double) throws -> [Int] {
    let image = try SharedOffscreenRenderer.renderer(.noto).image(
      of: ops, size: PortableSwiftUI.Size(width: 64, height: height), scale: scale)
    return (0..<image.height).filter { y in
      (0..<image.width).contains { x in image[x, y].alpha > 0 }
    }
  }

  @Test func aTextLimitedToNoLinesHasNoTextAndDrawsNothing() throws {
    for limit in [0, -1] {
      let none = try layout(words, style(lineLimit: limit), width: 100)
      #expect(none.text == "", "\(limit)")
      #expect(none.lineCount == 0, "\(limit)")
      #expect(none.height == 0, "\(limit)")
      #expect(try none.position(nearest: PortableSwiftUI.Point(x: 50, y: 5)) == .start, "\(limit)")
      let op = DrawOp.text(
        words, style(lineLimit: limit), at: PortableSwiftUI.Point(x: 0, y: 0), width: 60)
      #expect(try inkedRows([op], height: 96, scale: 1) == [], "\(limit)")
    }
  }

  /// A character that no test font has is refused wherever it is shaped, which a text of no line is not.
  @Test func aTextLimitedToNoLinesIsNotShaped() throws {
    for limit in [0, -1] {
      #expect(try layout("馬", style(lineLimit: limit)).text == "", "\(limit)")
    }
  }

  @Test func negativeLineSpacingIsNone() throws {
    let plain = try layout("AB\nCD", style())
    let negative = try layout("AB\nCD", style(lineSpacing: -5))
    #expect(negative.height == plain.height)
    #expect(
      negative.caretRect(at: TextPosition(endOf: "AB\nCD"))
        == plain.caretRect(at: TextPosition(endOf: "AB\nCD")))
  }

  /// A last line whose top is beyond 100,000 points is drawn, as the last of 40 lines of 2,000-point type is.
  @Test func theLastOfSpacedLinesIsDrawnHoweverFarDownItIs() throws {
    let text = String(repeating: "H\n", count: 39) + "H"
    var large = style(lineSpacing: 1)
    large.size = 2_000
    let laid = try layout(text, large, width: 10_000)
    let caret = laid.caretRect(at: TextPosition(endOf: text))
    #expect(caret.y > 100_000)
    // The image lies on the stem of the last H.
    let op = DrawOp.text(
      text, large, at: PortableSwiftUI.Point(x: -230, y: 32 - caret.y - caret.height / 2),
      width: 10_000)
    #expect(try !inkedRows([op], height: 64, scale: 1).isEmpty)
  }

  /// Each line is cut out where Impeller draws it, which is not at the sum of the heights of the lines before it: with
  /// marks stacked high above the second line, every row of the unspaced text is found again, moved by the spacing of the
  /// lines above it.
  @Test func spacedLinesAreCutWhereTheUnspacedTextHasThem() throws {
    let text = "H\nH" + String(repeating: "\u{301}", count: 12) + "\nH"
    let (scale, spacing) = (8.0, 5.0)
    let plain = try layout(text, style())
    // The tops of the second and third line where they are drawn.
    let cuts = try [2, text.utf16.count - 1].map { offset in
      plain.caretRect(at: try TextPosition(UTF16Offset(offset), in: text)).y
    }
    func rows(_ spacing: Double) throws -> [Int] {
      let op = DrawOp.text(
        text, style(lineSpacing: spacing), at: PortableSwiftUI.Point(x: 0, y: 0), width: 60)
      return try inkedRows([op], height: 112, scale: scale)
    }
    // A row that a cut runs through is partly in both lines.
    func isOnCut(_ row: Int, moved: Double) -> Bool {
      cuts.enumerated().contains { index, cut in
        let at = (cut + Double(index) * moved) * scale
        return abs(Double(row) + 0.5 - at) < 1 || abs(Double(row) + 0.5 - at - moved * scale) < 1
      }
    }
    let expected = try rows(0).map { row in
      let above = cuts.count { (Double(row) + 0.5) / scale >= $0 }
      return row + Int(Double(above) * spacing * scale)
    }
    let spaced = try rows(spacing)
    #expect(
      spaced.filter { !isOnCut($0, moved: spacing) }
        == expected.filter { !isOnCut($0, moved: spacing) })
  }

  @Test func aSpacedMiddleLineIsDrawnSelectedAndHitWhereItWasMovedTo() throws {
    let text = "AB\nCD\nEF"
    let plain = try layout(text, style())
    let spaced = try layout(text, style(lineSpacing: 10))
    let all = TextRange(.start, TextPosition(endOf: text))
    let (before, after) = (plain.selectionRects(for: all), spaced.selectionRects(for: all))
    #expect(before.count == 3)
    #expect(after.map(\.y) == before.enumerated().map { $0.element.y + Double($0.offset) * 10 })
    #expect(after.map(\.height) == before.map(\.height))
    // In the gap below each of the first two lines, the line above answers.
    for (line, offset) in [(0, 2), (1, 5)] {
      let gap = after[line].y + after[line].height + 5
      let hit = try spaced.position(nearest: PortableSwiftUI.Point(x: 500, y: gap))
      #expect(hit.utf16.value == offset, "line \(line)")
    }
  }

  @Test func monospacedDigitsAmongLettersKeepTheLetters() throws {
    let fonts = try TestFonts.registryWithInter()
    func width(_ text: String, monospaced: Bool) throws -> Double {
      try TextLayout(
        text, style: style(families: TestFonts.interFamilies, monospacedDigit: monospaced),
        width: 1_000, fonts: fonts
      ).width
    }
    let around = try width("x", monospaced: false) + width("y", monospaced: false)
    let digit = try width("0", monospaced: true)
    for text in ["x1y", "xy1", "1xy"] {
      let difference = try width(text, monospaced: true) - around - digit
      #expect(abs(difference) < 0.5, "\(text)")
    }
  }

  /// Emoji of two and of eleven UTF-16 code units are cut between characters, whichever end is kept.
  @Test func truncationKeepsEmojiWhole() throws {
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
    let text = String(repeating: "\u{1F600}" + family + "中", count: 8)
    let whole: Set<Character> = ["\u{1F600}", Character(family), "中", "…", "\n"]
    for limit in [1, 2] {
      for mode in [Text.TruncationMode.head, .middle, .tail] {
        let cut = try layout(text, style(lineLimit: limit, truncation: mode), width: 100)
        #expect(cut.lineCount == limit, "\(mode) \(limit)")
        #expect(cut.text.contains("…"), "\(mode) \(limit)")
        #expect(cut.text.allSatisfy(whole.contains), "\(mode) \(limit): \(cut.text)")
      }
    }
  }
}
