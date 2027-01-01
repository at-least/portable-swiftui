import Impeller
import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIImpeller

private let black = PortableSwiftUI.Color(red: 0, green: 0, blue: 0)

/// P0-3, as an editor asks it: the caret and the selection of the same texts.
@MainActor
struct TextLayoutTests {
  private func layout(_ text: String, width: Double = 1_000) throws -> TextLayout {
    try TextLayout(
      text, style: TextStyle(families: TestFonts.families, size: 20, color: black), width: width,
      fonts: try TestFonts.registry())
  }

  private func carets(_ layout: TextLayout) throws -> [PortableSwiftUI.Rect] {
    var position = TextPosition.start
    var rects = [layout.caretRect(at: position)]
    while position < TextPosition(endOf: layout.text) {
      position = try position.nextCaretStop(in: layout.text)
      rects.append(layout.caretRect(at: position))
    }
    return rects
  }

  private func range(_ start: Int, _ end: Int, in text: String) throws -> TextRange {
    TextRange(
      try TextPosition(UTF16Offset(start), in: text), try TextPosition(UTF16Offset(end), in: text))
  }

  @Test func anEmptyTextHasACaretAsHighAsALine() throws {
    let empty = try layout("")
    #expect(
      empty.caretRect(at: .start) == Rect(x: 0, y: 0, width: 0, height: try layout("A").height))
    #expect(empty.width == 0)
    #expect(try empty.position(nearest: Point(x: 50, y: 5)) == .start)
  }

  @Test func theCaretAfterATrailingLineBreakIsOnTheNextLine() throws {
    let text = try layout("Greet\n")
    let caret = text.caretRect(at: TextPosition(endOf: text.text))
    #expect(caret.x == 0)
    // Impeller rounds a line's height and not its baseline.
    #expect(abs(caret.y - text.height / 2) < 1)
  }

  @Test(arguments: ["Greet", "哈囉世界", "fi fl ->", "A👨‍👩‍👧‍👦B"])
  func theCaretMovesRightWithEachCharacter(text: String) throws {
    let layout = try layout(text)
    let places = try carets(layout).map(\.x)
    print("P0-3 carets of \(text): \(places)")
    #expect(places.count == text.count + 1)
    #expect(zip(places, places.dropFirst()).allSatisfy { $0 < $1 })
    #expect(places.first == 0)
    #expect(abs((places.last ?? 0) - layout.width) < 0.01)
  }

  @Test func theCaretGoesDownWithTheWrappedLines() throws {
    let text = try layout("哈囉世界\n第二行", width: 50)
    let places = try carets(text)
    print("P0-3 carets of wrapped Chinese: \(places.map { ($0.x, $0.y) })")
    #expect(places.map { Int(($0.y / places[0].height).rounded()) } == [0, 0, 1, 1, 1, 2, 2, 3, 3])
    #expect([0, 2, 5, 7].allSatisfy { places[$0].x == 0 })
  }

  @Test func theCaretMovesLeftThroughHebrew() throws {
    let text = try layout("Greet שלום 123")
    let places = try carets(text).map(\.x)
    let hebrew = Array(places[6..<10])
    print("P0-3 carets of Hebrew inside Latin: \(places)")
    #expect(hebrew == hebrew.sorted(by: >))
    #expect(places[5] < hebrew[3])
  }

  @Test func aSelectionHasOneRectanglePerLine() throws {
    let text = try layout("哈囉世界\n第二行", width: 50)
    let rects = text.selectionRects(for: try range(1, 7, in: text.text))
    print("P0-3 selection 1..<7 of wrapped Chinese: \(rects)")
    #expect(rects.count == 3)
    #expect(rects.map { $0.x.rounded() } == [20, 0, 0])
    #expect(rects.map { $0.width.rounded() } == [20, 40, 40])
    #expect(zip(rects, rects.dropFirst()).allSatisfy { abs($0.maxY - $1.y) < 0.01 })
  }

  /// "lo" and the first two letters of the Hebrew word, which stand at its right end.
  @Test func aSelectionIntoTheOtherDirectionHasTwoRectanglesOnOneLine() throws {
    let text = try layout("Greet שלום 123")
    let rects = text.selectionRects(for: try range(3, 8, in: text.text))
    print("P0-3 selection 3..<8 of Hebrew inside Latin: \(rects)")
    #expect(rects.count == 2)
    #expect((rects.last?.x ?? 0) > (rects.first?.maxX ?? .infinity))
  }

  @Test func aSelectionInsideAnEmptyRangeOrALineBreakHasNoRectangle() throws {
    let text = try layout("Greet\n")
    #expect(text.selectionRects(for: try range(2, 2, in: text.text)) == [])
    #expect(text.selectionRects(for: try range(5, 6, in: text.text)) == [])
  }

  /// A caret and a selection stand around the baseline Impeller draws, a line's `ascent` rounded below the line's top,
  /// and not around the `baseline` of its line metrics, which lies 0.65 to 0.9 pt off for Inter at 11 and 17 pt.
  @Test(arguments: [11.0, 13, 17])
  func theCaretStandsAscentAboveTheDrawnBaseline(size: Double) throws {
    let layout = try TextLayout(
      "Hg\nHg\nHg", style: TextStyle(families: [TestFonts.inter], size: size, color: black),
      width: 1_000, fonts: try TestFonts.registryWithInter())
    let lines = try layout.paragraph.lineMetrics()
    #expect(lines.count == 3)
    #expect(layout.firstBaseline == lines[0].ascent.rounded())
    #expect(lines[0].baseline != lines[0].ascent.rounded())

    var top = 0.0
    for (index, line) in lines.enumerated() {
      // The caret's top is `ascent` above the drawn baseline, and it is the line's height tall.
      let expectedY = top + line.ascent.rounded() - line.ascent
      #expect(
        layout.caretRect(at: try TextPosition(UTF16Offset(3 * index), in: layout.text)).y
          == expectedY)
      #expect(
        layout.caretRect(at: try TextPosition(UTF16Offset(3 * index + 2), in: layout.text)).y
          == expectedY)
      let selection = layout.selectionRects(
        for: try range(3 * index, 3 * index + 2, in: layout.text))
      #expect(selection.count == 1)
      #expect(selection.first?.y == expectedY)
      #expect(selection.first?.height == line.height)
      top += line.height
    }
  }

  @Test(arguments: ["Greet", "哈囉世界", "fi fl ->", "A👨‍👩‍👧‍👦B", "שלום"])
  func aClickOnACaretFindsItAgain(text: String) throws {
    let layout = try layout(text)
    var position = TextPosition.start
    while true {
      let caret = layout.caretRect(at: position)
      #expect(try layout.position(nearest: Point(x: caret.x, y: caret.height / 2)) == position)
      guard position < TextPosition(endOf: text) else { break }
      position = try position.nextCaretStop(in: text)
    }
  }
}
