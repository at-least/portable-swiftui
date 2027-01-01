import PortableSwiftUI
import Testing

@Suite struct TextInputSurroundingTextTests {
  private func position(_ utf8: Int, in text: String) throws -> TextPosition {
    try TextPosition(UTF8Offset(utf8), in: text)
  }

  @Test func `text that fits goes whole with its caret and anchor`() throws {
    let text = "Greet 你好 👨‍👩‍👧‍👦"
    let anchor = try position(0, in: text)
    let caret = TextPosition(endOf: text)
    let surrounding = TextInputSurroundingText.extract(from: text, anchor: anchor, caret: caret)

    #expect(surrounding.text == text)
    #expect(surrounding.cursorUTF8 == text.utf8.count)
    #expect(surrounding.anchorUTF8 == 0)
  }

  @Test func `a text as long as the budget goes whole`() {
    let text = String(repeating: "a", count: 4000)
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: .start, caret: TextPosition(endOf: text))
    #expect(surrounding.text == text)
    #expect(surrounding.cursorUTF8 == 4000)
  }

  @Test func `text over the budget gives a window of whole characters around the caret`() throws {
    // 3000 CJK characters of 3 bytes: 9000 bytes.
    let text = String(repeating: "你", count: 3000)
    let caretByte = 4500
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: try position(caretByte, in: text),
      caret: try position(caretByte, in: text))

    // 1333 characters of 3 bytes fit in 4000; the caret has 666 of them before it and 667 after, as the window grows
    // to the right first.
    #expect(surrounding.text.utf8.count == 3999)
    #expect(surrounding.text.count == 1333)
    #expect(surrounding.cursorUTF8 == 666 * 3)
    #expect(surrounding.anchorUTF8 == 666 * 3)
    #expect(surrounding.text == String(repeating: "你", count: 1333))
  }

  @Test func `the window never cuts a multi-byte scalar at either end`() throws {
    // "𠮷" is 4 bytes, "z" is 1: a window of these rarely ends where its budget ends, so the rounding is exercised.
    let text = String(repeating: "𠮷z", count: 1200)  // 6000 bytes
    let caretByte = 3005
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: try position(caretByte, in: text),
      caret: try position(caretByte, in: text))
    #expect(surrounding.text.utf8.count <= 4000)
    #expect(surrounding.text.allSatisfy { $0 == "𠮷" || $0 == "z" })
    // Every window of whole characters of this text is a run of it.
    #expect(text.contains(surrounding.text))
    // The caret stands where the text before it in the window is the text before it in the whole.
    let windowStart = caretByte - surrounding.cursorUTF8
    let expected = String(
      decoding: text.utf8.dropFirst(windowStart).prefix(surrounding.text.utf8.count), as: UTF8.self)
    #expect(surrounding.text == expected)
    #expect((0..<surrounding.text.utf8.count).contains(surrounding.cursorUTF8))
  }

  @Test func `the window never splits a ZWJ emoji sequence`() throws {
    // "👨‍👩‍👧" is one grapheme cluster of 18 bytes: five scalars.
    let emoji = "👨‍👩‍👧"
    let text = "a" + String(repeating: emoji, count: 300) + "z"  // 5402 bytes
    let caretByte = 1 + 150 * 18
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: try position(caretByte, in: text),
      caret: try position(caretByte, in: text))
    #expect(surrounding.text.utf8.count <= 4000)
    #expect(surrounding.text.allSatisfy { String($0) == emoji })
    #expect(surrounding.text.count == 222)  // 222 * 18 = 3996; a 223rd would make 4014
    #expect(surrounding.cursorUTF8 == 111 * 18)
    // The window begins 111 emoji after the caret's 150th: at emoji 39, and ends at emoji 261.
    #expect(surrounding.text == String(repeating: emoji, count: 222))
    let windowStart = caretByte - surrounding.cursorUTF8
    #expect(windowStart == 1 + 39 * 18)

    // A caret between the scalars of an emoji, after its first face, keeps that place in the window.
    let inside = try position(caretByte + 4, in: text)
    let fromInside = TextInputSurroundingText.extract(from: text, anchor: inside, caret: inside)
    #expect(fromInside.text.count == 222)
    #expect(fromInside.text.utf8.count == 3996)
    #expect(fromInside.cursorUTF8 == 110 * 18 + 4)
    #expect(fromInside.anchorUTF8 == fromInside.cursorUTF8)
    #expect(fromInside.text.hasPrefix(emoji))
  }

  @Test func `a caret at the end takes the last characters and one at the start the first`() {
    let text = String(repeating: "ab", count: 3000)  // 6000 bytes
    let atEnd = TextInputSurroundingText.extract(
      from: text, anchor: TextPosition(endOf: text), caret: TextPosition(endOf: text))
    #expect(atEnd.text.utf8.count == 4000)
    #expect(atEnd.cursorUTF8 == 4000)
    #expect(atEnd.text == String(repeating: "ab", count: 2000))

    let atStart = TextInputSurroundingText.extract(
      from: text, anchor: .start, caret: .start)
    #expect(atStart.text.utf8.count == 4000)
    #expect(atStart.cursorUTF8 == 0)
  }

  @Test func `a caret inside a character stays inside it in the window`() throws {
    // The caret stands after the first face of the first "👨‍👩‍👧" of a long text: inside the character, between scalars.
    let emoji = "👨‍👩‍👧"
    let text = String(repeating: emoji, count: 400)  // 7200 bytes
    let inside = try position(4, in: text)
    let surrounding = TextInputSurroundingText.extract(from: text, anchor: inside, caret: inside)
    #expect(surrounding.text.utf8.count == 3996)
    #expect(surrounding.cursorUTF8 == 4)
    #expect(surrounding.anchorUTF8 == 4)
    #expect(surrounding.text.hasPrefix(emoji))
  }

  @Test func `an anchor beyond the window stops at its end and one inside keeps its place`() throws
  {
    let text = String(repeating: "x", count: 10_000)
    let caret = try position(5000, in: text)
    let anchorFarBehind = try position(0, in: text)
    let behind = TextInputSurroundingText.extract(from: text, anchor: anchorFarBehind, caret: caret)
    #expect(behind.text.utf8.count == 4000)
    #expect(behind.cursorUTF8 == 2000)
    #expect(behind.anchorUTF8 == 0)

    let anchorFarAhead = try position(9999, in: text)
    let ahead = TextInputSurroundingText.extract(from: text, anchor: anchorFarAhead, caret: caret)
    #expect(ahead.anchorUTF8 == 4000)

    let anchorNear = try position(4500, in: text)
    let near = TextInputSurroundingText.extract(from: text, anchor: anchorNear, caret: caret)
    #expect(near.anchorUTF8 == 1500)
  }

  @Test func `positions past the ends of the text are clamped to them`() {
    let text = "short"
    let beyond = TextPosition(endOf: "a longer text than this one")
    let surrounding = TextInputSurroundingText.extract(from: text, anchor: .start, caret: beyond)
    #expect(surrounding.text == "short")
    #expect(surrounding.cursorUTF8 == 5)
    #expect(surrounding.anchorUTF8 == 0)
  }

  @Test
  func `a budget of zero, a negative one, or one smaller than a character gives an empty text`() {
    let text = "你好"
    for budget in [0, -1, -4000] {
      let surrounding = TextInputSurroundingText.extract(
        from: text, anchor: .start, caret: TextPosition(endOf: text), maxUTF8Bytes: budget)
      #expect(surrounding.text == "")
      #expect(surrounding.cursorUTF8 == 0)
      #expect(surrounding.anchorUTF8 == 0)
    }
    // One "你" needs 3 bytes: a budget of 2 holds no character of this text.
    let tooSmall = TextInputSurroundingText.extract(
      from: text, anchor: .start, caret: TextPosition(endOf: text), maxUTF8Bytes: 2)
    #expect(tooSmall.text == "")

    // A budget of 4 holds one character, with the caret at the end: the last one.
    let one = TextInputSurroundingText.extract(
      from: text, anchor: .start, caret: TextPosition(endOf: text), maxUTF8Bytes: 4)
    #expect(one.text == "好")
    #expect(one.cursorUTF8 == 3)
    #expect(one.anchorUTF8 == 0)
  }

  @Test func `a single character wider than the budget gives an empty text`() throws {
    let emoji = "👨‍👩‍👧"  // 18 bytes
    let text = "a\(emoji)z"
    let inside = try position(5, in: text)
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: inside, caret: inside, maxUTF8Bytes: 10)
    #expect(surrounding.text == "")
    #expect(surrounding.cursorUTF8 == 0)
    // The caret on the boundary before it: the character beside it is taken instead.
    let before = try position(1, in: text)
    let beside = TextInputSurroundingText.extract(
      from: text, anchor: before, caret: before, maxUTF8Bytes: 10)
    #expect(beside.text == "a")
  }

  @Test
  func `the window stays within the budget for a text far larger than any memory it should take`()
    throws
  {
    // 10 MiB of mixed 1-, 3- and 4-byte characters.
    let unit = "a你𠮷"  // 8 bytes
    let text = String(repeating: unit, count: 10 * 1024 * 1024 / 8)
    #expect(text.utf8.count == 10 * 1024 * 1024)
    let caretByte = 7 * 1024 * 1024 + 1
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: try position(caretByte, in: text),
      caret: try position(caretByte, in: text))
    #expect(surrounding.text.utf8.count <= 4000)
    #expect(surrounding.text.utf8.count >= 3997)
    #expect((0...surrounding.text.utf8.count).contains(surrounding.cursorUTF8))
    #expect(surrounding.anchorUTF8 == surrounding.cursorUTF8)
    #expect(surrounding.text.allSatisfy { $0 == "a" || $0 == "你" || $0 == "𠮷" })
  }

  @Test func `a smaller budget is honoured the same way`() throws {
    let text = String(repeating: "你", count: 100)  // 300 bytes
    let caret = try position(150, in: text)
    let surrounding = TextInputSurroundingText.extract(
      from: text, anchor: caret, caret: caret, maxUTF8Bytes: 10)
    // Three characters of 3 bytes: one before the caret, two after it.
    #expect(surrounding.text == String(repeating: "你", count: 3))
    #expect(surrounding.text.utf8.count == 9)
    #expect(surrounding.cursorUTF8 == 3)
  }
}

@Suite struct TextInputSessionTests {
  @Test func `session carries the focus, caret, purpose, surrounding text and reset count`() {
    let surrounding = TextInputSurroundingText(text: "ab", cursorUTF8: 1, anchorUTF8: 0)
    let caret = Rect(x: 10, y: 20, width: 2, height: 16)
    let session = TextInputSession(
      focusID: InteractionID("primitive-7"), caretRect: caret, purpose: .search,
      surroundingText: surrounding, resetToken: 3)
    #expect(session.focusID == InteractionID("primitive-7"))
    #expect(session.caretRect == caret)
    #expect(session.purpose == .search)
    #expect(session.surroundingText == surrounding)
    #expect(session.resetToken == 3)

    let defaults = TextInputSession(focusID: InteractionID("f"), caretRect: caret)
    #expect(defaults.purpose == .normal)
    #expect(defaults.surroundingText == nil)
    #expect(defaults.resetToken == 0)
  }
}
