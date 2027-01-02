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
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    func rows(_ spacing: Double) throws -> [Int] {
      let image = try renderer.image(
        of: [
          .text(
            "H\nH", style(lineSpacing: spacing), at: PortableSwiftUI.Point(x: 0, y: 0), width: 60)
        ],
        size: PortableSwiftUI.Size(width: 64, height: 96), scale: 1)
      return (0..<96).filter { y in (0..<64).contains { x in image[x, y].alpha > 0 } }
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
    // A registry of its own, as the design registers the machine's monospaced family in it.
    let fonts = try TestFonts.registryWithInter()
    func width(_ text: String, design: Font.Design) throws -> Double {
      try TextLayout(
        text, style: style(families: TestFonts.interFamilies, design: design), width: 1_000,
        fonts: fonts
      ).width
    }
    #expect(try width("iiii", design: .default) < width("MMMM", design: .default))
    #expect(try width("iiii", design: .monospaced) == width("MMMM", design: .monospaced))
    #expect(try width("iiii", design: .serif) != width("iiii", design: .default))
    // The system has no rounded face, so that design draws as the plain one.
    #expect(try width("iiii", design: .rounded) == width("iiii", design: .default))
  }

  @Test func aFamilyThatIsNotTheSystemFontKeepsItsOwnFaceInEveryDesign() throws {
    let plain = try layout("iiii MMMM", style())
    #expect(try layout("iiii MMMM", style(design: .monospaced)).width == plain.width)
  }
}
