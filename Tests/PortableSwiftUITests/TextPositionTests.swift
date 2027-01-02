import PortableSwiftUI
import Testing

/// Every text here is walked at each of its offsets in each unit.
let texts = [
  "", "Greet", "Greet\n", "\n", "\r\n", "哈囉世界", "哈囉世界\n第二行", "A👨‍👩‍👧‍👦B", "e\u{301}a\u{308}\u{304}",
  "שלום 123", "🇹🇼🇯🇵",
]

@Suite struct TextPositionTests {
  @Test(arguments: texts) func `every scalar boundary has the same position from each unit`(
    text: String
  ) throws {
    var (utf8, utf16, scalar) = (0, 0, 0)
    var boundaries = [TextPosition.start]
    for character in text.unicodeScalars {
      utf8 += character.utf8.count
      utf16 += character.utf16.count
      scalar += 1
      boundaries.append(try TextPosition(ScalarOffset(scalar), in: text))
      let position = try TextPosition(UTF8Offset(utf8), in: text)
      #expect(position == boundaries.last)
      #expect(try TextPosition(UTF16Offset(utf16), in: text) == position)
      #expect(position.utf8.value == utf8)
      #expect(position.utf16.value == utf16)
      #expect(position.scalar.value == scalar)
      #expect(TextPosition(try position.index(in: text), in: text) == position)
    }
    #expect(boundaries.last == TextPosition(endOf: text))
    #expect(boundaries == boundaries.sorted())
  }

  @Test(arguments: texts)
  func `an offset inside a scalar's encoding is refused in UTF-8 and UTF-16`(text: String) {
    let utf8Boundaries = Set(
      text.unicodeScalars.indices.map { text.utf8.distance(from: text.startIndex, to: $0) })
    for offset in 0..<text.utf8.count where !utf8Boundaries.contains(offset) {
      #expect(throws: TextPositionError.insideScalar(offset: offset, unit: "UTF-8 byte")) {
        try TextPosition(UTF8Offset(offset), in: text)
      }
    }
    let utf16Boundaries = Set(
      text.unicodeScalars.indices.map { text.utf16.distance(from: text.startIndex, to: $0) })
    for offset in 0..<text.utf16.count where !utf16Boundaries.contains(offset) {
      #expect(throws: TextPositionError.insideScalar(offset: offset, unit: "UTF-16 code unit")) {
        try TextPosition(UTF16Offset(offset), in: text)
      }
    }
  }

  @Test(arguments: texts) func `an offset before the start or past the end is refused`(text: String)
  {
    let (utf8, utf16, scalars) = (text.utf8.count, text.utf16.count, text.unicodeScalars.count)
    #expect(
      throws: TextPositionError.outsideText(offset: utf8 + 1, unit: "UTF-8 byte", count: utf8)
    ) {
      try TextPosition(UTF8Offset(utf8 + 1), in: text)
    }
    #expect(
      throws: TextPositionError.outsideText(
        offset: utf16 + 1, unit: "UTF-16 code unit", count: utf16)
    ) {
      try TextPosition(UTF16Offset(utf16 + 1), in: text)
    }
    #expect(
      throws: TextPositionError.outsideText(offset: -1, unit: "Unicode scalar", count: scalars)
    ) {
      try TextPosition(ScalarOffset(-1), in: text)
    }
  }

  @Test(arguments: texts) func `caret stops are the grapheme boundaries, forwards and backwards`(
    text: String
  ) throws {
    var forwards = [TextPosition.start]
    while let last = forwards.last, last != TextPosition(endOf: text) {
      forwards.append(try last.nextCaretStop(in: text))
    }
    #expect(forwards.count == text.count + 1)
    var backwards = [TextPosition(endOf: text)]
    while let last = backwards.last, last != .start {
      backwards.append(try last.previousCaretStop(in: text))
    }
    #expect(backwards.reversed() == forwards)
    for position in forwards { #expect(try position.isCaretStop(in: text)) }
  }

  @Test func `a position inside a family emoji is no caret stop and rounds up to its end`() throws {
    let text = "A👨‍👩‍👧‍👦B"
    let inside = try TextPosition(ScalarOffset(3), in: text)
    #expect(try !inside.isCaretStop(in: text))
    let end = try inside.roundedUpToCaretStop(in: text)
    #expect(end.utf16.value == 12)
    #expect(end.utf8.value == 26)
    #expect(end.scalar.value == 8)
    #expect(try inside.nextCaretStop(in: text) == end)
    #expect(try inside.previousCaretStop(in: text).scalar.value == 1)
  }

  @Test func `a position of a longer text is refused by a shorter one`() {
    let position = TextPosition(endOf: "Greet")
    #expect(throws: TextPositionError.outsideText(offset: 5, unit: "UTF-8 byte", count: 2)) {
      try position.index(in: "He")
    }
  }

  @Test func `a position past the bytes of another text is refused in bytes alone`() {
    let position = TextPosition(endOf: "\u{e9}\u{e9}")
    #expect(throws: TextPositionError.outsideText(offset: 4, unit: "UTF-8 byte", count: 3)) {
      try position.index(in: "abc")
    }
  }

  @Test func `a range takes its ends in either order and gives its text`() throws {
    let text = "哈囉世界"
    let (two, three) = (
      try TextPosition(ScalarOffset(1), in: text), try TextPosition(ScalarOffset(3), in: text)
    )
    #expect(TextRange(three, two) == TextRange(two, three))
    #expect(try TextRange(three, two).text(in: text) == "囉世")
    #expect(TextRange(two, two).isEmpty)
  }

  @Test func `a position inside a scalar of another text is refused as inside it`() throws {
    let position = try TextPosition(UTF8Offset(1), in: "ab")
    #expect(throws: TextPositionError.insideScalar(offset: 1, unit: "UTF-8 byte")) {
      try position.index(in: "\u{e9}")
    }
  }
}
