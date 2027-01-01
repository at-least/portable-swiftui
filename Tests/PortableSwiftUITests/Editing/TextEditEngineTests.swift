import PortableSwiftUI
import Testing

@Suite struct TextEditEngineTests {
  private func scalarPos(_ offset: Int, in text: String) throws -> TextPosition {
    try TextPosition(ScalarOffset(offset), in: text)
  }

  // MARK: - Grapheme Cluster Caret Movement and Unicode Safety

  @Test
  func `caret movement steps by grapheme cluster across ASCII CJK combining marks and ZWJ emoji`() {
    let sample = "Ae\u{301}👨‍👩‍👧‍👦你𠮷🇹🇼Z"
    var engine = TextEditEngine(text: sample)
    #expect(engine.caret == TextPosition(endOf: sample))

    // Walk backward across every grapheme cluster: Z, 🇹🇼, 𠮷, 你, 👨‍👩‍👧‍👦, é, A (7 graphemes).
    var backwardStops: [TextPosition] = [engine.caret]
    for _ in 0..<sample.count {
      engine.move(.left)
      backwardStops.append(engine.caret)
    }
    #expect(engine.caret == .start)
    #expect(backwardStops.count == 8)

    // Extra left at start is a no-op.
    engine.move(.left)
    #expect(engine.caret == .start)

    // Walk forward and confirm identical grapheme stops.
    var forwardStops: [TextPosition] = [engine.caret]
    for _ in 0..<sample.count {
      engine.move(.right)
      forwardStops.append(engine.caret)
    }
    #expect(forwardStops == backwardStops.reversed())
    #expect(engine.caret == TextPosition(endOf: sample))
  }

  @Test func `inserting base letter before combining mark rounds caret past combined cluster`() {
    var engine = TextEditEngine(text: "\u{301}x")
    engine.move(.documentStart)
    engine.insertText("e")
    #expect(engine.text == "e\u{301}x")
    #expect(engine.caret.scalar.value == 2)
  }

  @Test func `deleting backward and forward removes whole ZWJ emoji and combining clusters`() {
    var engine = TextEditEngine(text: "Ae\u{301}👨‍👩‍👧‍👦B")
    engine.move(.left)  // before B
    engine.delete(.backward)  // deletes 👨‍👩‍👧‍👦
    #expect(engine.text == "Ae\u{301}B")

    engine.delete(.backward)  // deletes é
    #expect(engine.text == "AB")

    engine.delete(.forward)  // deletes B
    #expect(engine.text == "A")

    // Deleting forward at end does not record a redundant undo entry.
    let undoCountBefore = engine.undoHistory.undoCount
    engine.delete(.forward)
    #expect(engine.text == "A")
    #expect(engine.undoHistory.undoCount == undoCountBefore)
  }

  // MARK: - Word Boundary Jumping (ASCII + CJK + Punctuation + Emoji)

  @Test func `word jumping handles ASCII punctuation CJK Kana and emoji boundaries`() {
    let text = "Swift_2你好，世界！123 東京タワーです A👨‍👩‍👧‍👦!"
    var engine = TextEditEngine(text: text)
    engine.move(.documentStart)

    var forwardSegments: [String] = []
    var previous = engine.caret
    while engine.caret != TextPosition(endOf: text) {
      engine.move(.wordRight)
      let segment = (try? TextRange(previous, engine.caret).text(in: text)).map(String.init) ?? ""
      forwardSegments.append(segment)
      previous = engine.caret
    }

    #expect(
      forwardSegments == [
        "Swift_2",
        "你好",
        "，",
        "世界",
        "！",
        "123",
        " 東京",
        "タワー",
        "です",
        " A",
        "👨‍👩‍👧‍👦",
        "!",
      ]
    )

    // Walk back with wordLeft and confirm clean start boundaries.
    var backwardOffsets: [Int] = []
    while engine.caret != .start {
      engine.move(.wordLeft)
      backwardOffsets.append(engine.caret.scalar.value)
    }
    #expect(backwardOffsets.last == 0)
    #expect(backwardOffsets.count == 12)
  }

  @Test func `word jumping skips leading and trailing spaces cleanly`() {
    var engine = TextEditEngine(text: "   alpha, beta.   ")
    engine.move(.documentStart)

    engine.move(.wordRight)
    #expect(engine.caret.scalar.value == 8)  // after "alpha"
    engine.move(.wordRight)
    #expect(engine.caret.scalar.value == 9)  // after ","
    engine.move(.wordRight)
    #expect(engine.caret.scalar.value == 14)  // after "beta"
    engine.move(.wordRight)
    #expect(engine.caret.scalar.value == 15)  // after "."
    engine.move(.wordRight)
    #expect(engine.caret == TextPosition(endOf: engine.text))

    engine.move(.wordLeft)
    #expect(engine.caret.scalar.value == 14)  // before "."
    engine.move(.wordLeft)
    #expect(engine.caret.scalar.value == 10)  // before "beta"
    engine.move(.wordLeft)
    #expect(engine.caret.scalar.value == 8)  // before ","
    engine.move(.wordLeft)
    #expect(engine.caret.scalar.value == 3)  // before "alpha"
    engine.move(.wordLeft)
    #expect(engine.caret == .start)
  }

  // MARK: - Multi-line Navigation and Sticky Target Column

  @Test func `vertical navigation preserves sticky target column across shorter and empty lines`()
    throws
  {
    let doc = "A👨‍👩‍👧‍👦BCDE\n\n你好\ne\u{301}fghij"
    var engine = TextEditEngine(text: doc, mode: .multiLine)
    #expect(engine.lineCount == 4)

    // Place caret on line 0 after C (grapheme column 4: A, 👨‍👩‍👧‍👦, B, C).
    engine.move(.documentStart)
    for _ in 0..<4 { engine.move(.right) }
    #expect(try TextRange(.start, engine.caret).text(in: doc) == "A👨‍👩‍👧‍👦BC")

    // Down to line 1 (empty line) -> column 0, sticky column stays 4.
    engine.move(.down)
    let line1Start = try scalarPos(13, in: doc)
    #expect(engine.caret == line1Start)

    // Down to line 2 ("你好", length 2) -> clamped to end of "你好", sticky column stays 4.
    engine.move(.down)
    let line2End = try scalarPos(16, in: doc)
    #expect(engine.caret == line2End)

    // Down to line 3 ("éfghij", 6 graphemes) -> restored to grapheme column 4 (after "éfgh").
    engine.move(.down)
    let line3Start = try scalarPos(17, in: doc)
    #expect(try TextRange(line3Start, engine.caret).text(in: doc) == "e\u{301}fgh")

    // Walk back up and verify sticky column 4 returns to after C on line 0.
    engine.move(.up)
    #expect(engine.caret == line2End)
    engine.move(.up)
    #expect(engine.caret == line1Start)
    engine.move(.up)
    #expect(try TextRange(.start, engine.caret).text(in: doc) == "A👨‍👩‍👧‍👦BC")

    // Up on first line moves to document start; down on last line moves to document end.
    engine.move(.up)
    #expect(engine.caret == .start)
    engine.move(.documentEnd)
    engine.move(.left)
    engine.move(.down)
    #expect(engine.caret == TextPosition(endOf: doc))
  }

  @Test func `horizontal movement resets sticky column before next vertical move`() {
    var engine = TextEditEngine(text: "123456\nab\n123456", mode: .multiLine)
    engine.move(.documentStart)
    for _ in 0..<5 { engine.move(.right) }  // col 5 on line 0

    engine.move(.down)  // line 1 col 2 ("ab|"), sticky = 5
    engine.move(.left)  // line 1 col 1 ("a|b"), resets sticky!
    engine.move(.down)  // line 2 col 1 ("1|23456")

    engine.move(.lineStart, extendingSelection: true)
    #expect(engine.selectedText == "1")
  }

  @Test func `line start and line end stay within the active logical line`() {
    var engine = TextEditEngine(text: "first\nsecond\nthird", mode: .multiLine)
    engine.move(.documentStart)
    engine.move(.down)  // start of "second"
    engine.move(.right)
    engine.move(.right)  // "se|cond"

    engine.move(.lineEnd)
    engine.move(.lineStart, extendingSelection: true)
    #expect(engine.selectedText == "second")

    engine.move(.documentEnd)
    #expect(engine.caret == TextPosition(endOf: engine.text))
    engine.move(.documentStart)
    #expect(engine.caret == .start)
  }

  // MARK: - Selection, Double-Click Word, Triple-Click Line, and Deletion

  @Test func `shift selection selectAll double-click word and triple-click line work accurately`()
    throws
  {
    var engine = TextEditEngine(text: "alpha, 你好世界\nsecond line\nlast", mode: .multiLine)

    // Double-click inside CJK word selects "你好世界".
    let insideCJK = try scalarPos(8, in: engine.text)
    try engine.selectWord(at: insideCJK)
    #expect(engine.selectedText == "你好世界")

    // Double-click on comma selects ",".
    let atComma = try scalarPos(5, in: engine.text)
    try engine.selectWord(at: atComma)
    #expect(engine.selectedText == ",")

    // Triple-click on middle line includes trailing newline by default.
    let onSecondLine = try scalarPos(14, in: engine.text)
    try engine.selectLine(at: onSecondLine)
    #expect(engine.selectedText == "second line\n")

    // Triple-click without trailing line break selects content only.
    try engine.selectLine(at: onSecondLine, includingLineBreak: false)
    #expect(engine.selectedText == "second line")

    // Triple-click on final line selects up to document end.
    let onLastLine = try scalarPos(25, in: engine.text)
    try engine.selectLine(at: onLastLine)
    #expect(engine.selectedText == "last")

    // Select all + replace selection via insertText.
    engine.selectAll()
    #expect(engine.selectedText == engine.text)
    engine.insertText("replaced")
    #expect(engine.text == "replaced")
    #expect(!engine.hasSelection)
  }

  @Test func `external invalid positions are rejected with TextPositionError`() {
    var engine = TextEditEngine(text: "ab")
    let far = TextPosition(endOf: "longer")

    #expect(throws: TextPositionError.self) {
      try engine.moveCaret(to: far)
    }
    #expect(throws: TextPositionError.self) {
      try engine.select(range: TextRange(.start, far))
    }
    #expect(throws: TextPositionError.self) {
      try engine.selectWord(at: far)
    }
    #expect(throws: TextPositionError.self) {
      try engine.selectLine(at: far)
    }
    #expect(throws: TextPositionError.self) {
      try engine.setPreedit("ab", cursorScalarOffset: 3)
    }
    #expect(throws: TextPositionError.self) {
      try engine.setPreedit("ab", selection: TextRange(.start, far))
    }
  }

  @Test func `word and line deletions modify only expected ranges`() {
    var engine = TextEditEngine(text: "one two three\nfour five six", mode: .multiLine)

    // Delete word backward removes "six".
    engine.delete(.wordBackward)
    #expect(engine.text == "one two three\nfour five ")

    // Delete to line start leaves preceding line and newline intact.
    engine.delete(.toLineStart)
    #expect(engine.text == "one two three\n")

    // Move to line 0 after "one " and delete word forward ("two") then delete to line end.
    engine.move(.documentStart)
    engine.move(.wordRight)
    engine.move(.right)  // "one |two three"
    engine.delete(.wordForward)
    #expect(engine.text == "one  three\n")

    engine.delete(.toLineEnd)
    #expect(engine.text == "one \n")
  }

  // MARK: - Clipboard Commands

  @Test func `copy cut and paste handle empty selections and single vs multi-line normalization`() {
    var single = TextEditEngine(text: "alpha beta", mode: .singleLine)
    #expect(single.copy() == nil)
    #expect(single.cut() == nil)
    #expect(!single.canUndo)

    single.move(.wordLeft, extendingSelection: true)
    #expect(single.copy() == "beta")
    #expect(single.cut() == "beta")
    #expect(single.text == "alpha ")
    #expect(single.canUndo)

    single.paste("line1\r\nline2\nline3")
    #expect(single.text == "alpha line1 line2 line3")

    // Single-line mode ignores insertNewline.
    single.insertNewline()
    #expect(single.text == "alpha line1 line2 line3")

    var multi = TextEditEngine(text: "top", mode: .multiLine)
    multi.insertNewline()
    multi.paste("mid\r\nbot\rend\u{0085}nel\u{2028}ls\u{2029}ps")
    #expect(multi.text == "top\nmid\nbot\nend\nnel\nls\nps")
    #expect(multi.lineCount == 7)

    // Single-line mode normalizes Unicode line separators to spaces as well.
    var singleUnicode = TextEditEngine(text: "a\u{0085}b\u{2028}c\u{2029}d", mode: .singleLine)
    #expect(singleUnicode.text == "a b c d")
    singleUnicode.paste("\u{2028}e")
    #expect(singleUnicode.text == "a b c d e")
  }

  // MARK: - IME Preedit, Cancel, Commit Without Undo Pollution

  @Test func `IME preedit updates and cancellation never pollute undo history`() throws {
    var engine = TextEditEngine(text: "Greet !")
    engine.move(.left)  // before "!"

    try engine.setPreedit("ㄋ", cursorScalarOffset: 1)
    #expect(engine.displayedText == "Greet ㄋ!")
    #expect(engine.text == "Greet !")
    #expect(engine.displayedCaret.scalar.value == 7)
    #expect(!engine.canUndo)

    try engine.setPreedit("ㄋㄧˇ", cursorScalarOffset: 3)
    #expect(engine.displayedText == "Greet ㄋㄧˇ!")
    #expect(engine.displayedCaret.scalar.value == 9)
    #expect(try engine.displayedPreedit?.text(in: engine.displayedText) == "ㄋㄧˇ")
    #expect(!engine.canUndo)

    // Cancel preedit leaves text, caret, and undo history completely untouched.
    engine.cancelPreedit()
    #expect(!engine.hasPreedit)
    #expect(engine.displayedText == "Greet !")
    #expect(engine.caret.scalar.value == 6)
    #expect(!engine.canUndo)

    // Preedit over a selection shows over the selection, then commit creates ONE atomic undo entry.
    engine.selectAll()
    try engine.setPreedit("𠮷好", cursorScalarOffset: 1)
    #expect(engine.displayedText == "𠮷好")
    #expect(engine.displayedCaret.scalar.value == 1)
    #expect(!engine.canUndo)

    engine.commitText("你好")
    #expect(!engine.hasPreedit)
    #expect(engine.text == "你好")
    #expect(engine.undoHistory.undoCount == 1)

    // A single undo restores "Greet !" with full selection intact.
    #expect(engine.undo() == true)
    #expect(engine.text == "Greet !")
    #expect(engine.selectedText == "Greet !")
    #expect(!engine.canUndo)

    #expect(engine.redo() == true)
    #expect(engine.text == "你好")
  }

  @Test func `empty preedit clears composition and preedit selection range highlights conversion`()
    throws
  {
    var engine = TextEditEngine(text: "🙂")
    let preedit = "世界"
    let conversionRange = TextRange(try scalarPos(1, in: preedit), try scalarPos(2, in: preedit))
    try engine.setPreedit(preedit, selection: conversionRange)
    #expect(try engine.displayedSelection.text(in: engine.displayedText) == "界")
    #expect(engine.displayedSelection.start.utf16.value == 3)

    try engine.setPreedit("", cursorScalarOffset: 0)
    #expect(!engine.hasPreedit)
    #expect(engine.displayedText == "🙂")
  }

  // MARK: - Input Method Surrounding Text

  @Test
  func
    `deleteSurroundingText removes whole characters before and after the selection as one undo entry`()
    throws
  {
    // ASCII: 6 bytes before the caret at the end.
    var ascii = TextEditEngine(text: "greet world")
    #expect(ascii.deleteSurroundingText(beforeUTF8: 6, afterUTF8: 0) == true)
    #expect(ascii.text == "greet")
    #expect(ascii.caret == TextPosition(endOf: "greet"))
    #expect(ascii.undoHistory.undoCount == 1)
    #expect(ascii.undo() == true)
    #expect(ascii.text == "greet world")
    #expect(ascii.caret == TextPosition(endOf: "greet world"))

    // Both sides of a selection: the selection goes with them.
    var selection = TextEditEngine(text: "abc.def")
    selection.move(.documentStart)
    selection.move(.right)
    selection.move(.right)
    selection.move(.right, extendingSelection: true)  // "ab[c.]def"
    selection.move(.right, extendingSelection: true)
    #expect(selection.selectedText == "c.")
    #expect(selection.deleteSurroundingText(beforeUTF8: 1, afterUTF8: 1) == true)
    #expect(selection.text == "aef")
    #expect(selection.caret.utf8.value == 1)
    #expect(!selection.hasSelection)

    // The caret stands where the deleted text began, whichever end of the selection the caret was at.
    var reversed = TextEditEngine(text: "abc.def")
    reversed.move(.documentEnd)
    for _ in 0..<2 { reversed.move(.left, extendingSelection: true) }  // "abc.de[f]"
    #expect(reversed.selectedText == "ef")
    #expect(reversed.deleteSurroundingText(beforeUTF8: 3, afterUTF8: 2) == true)
    #expect(reversed.text == "ab")
    #expect(reversed.caret == TextPosition(endOf: "ab"))
  }

  @Test func `deleteSurroundingText rounds a byte count outward to whole characters`() {
    // CJK: each character is 3 bytes; 4 bytes before the end reach into "世", which goes whole.
    var cjk = TextEditEngine(text: "你好世界")
    #expect(cjk.deleteSurroundingText(beforeUTF8: 4, afterUTF8: 0) == true)
    #expect(cjk.text == "你好")
    #expect(cjk.caret.utf8.value == 6)
    cjk.undo()
    #expect(cjk.text == "你好世界")
    #expect(cjk.deleteSurroundingText(beforeUTF8: 3, afterUTF8: 0) == true)
    #expect(cjk.text == "你好世")

    // A 4-byte scalar: "𠮷" is 4 bytes, "好" 3; 2 bytes before the end of "𠮷好" reach into "好".
    var supplementary = TextEditEngine(text: "𠮷好")
    #expect(supplementary.deleteSurroundingText(beforeUTF8: 2, afterUTF8: 0) == true)
    #expect(supplementary.text == "𠮷")
    #expect(supplementary.caret == TextPosition(endOf: "𠮷"))

    // A ZWJ emoji is one character of 18 bytes: 5 bytes before the end of "a👨‍👩‍👧b" take the emoji too.
    var emoji = TextEditEngine(text: "a👨‍👩‍👧b")
    #expect(emoji.deleteSurroundingText(beforeUTF8: 5, afterUTF8: 0) == true)
    #expect(emoji.text == "a")

    // A combining sequence: "e\u{301}" is one character; deleting after the caret between its scalars takes "f".
    var combining = TextEditEngine(text: "e\u{301}f")
    combining.move(.documentStart)
    combining.move(.right)
    #expect(combining.caret.utf8.value == 3)
    #expect(combining.deleteSurroundingText(beforeUTF8: 0, afterUTF8: 1) == true)
    #expect(combining.text == "e\u{301}")

    // Counting from the caret forward rounds up to the end of the character the count reaches into.
    var forward = TextEditEngine(text: "你好世界")
    forward.move(.documentStart)
    #expect(forward.deleteSurroundingText(beforeUTF8: 0, afterUTF8: 4) == true)
    #expect(forward.text == "世界")
    #expect(forward.caret == .start)
  }

  @Test
  func
    `deleteSurroundingText clamps its counts, refuses what deletes nothing, and keeps undo clean`()
  {
    // Negative counts are zero; both zero deletes nothing and records no undo entry.
    var engine = TextEditEngine(text: "abc")
    #expect(engine.deleteSurroundingText(beforeUTF8: -5, afterUTF8: -1) == false)
    #expect(engine.text == "abc")
    #expect(!engine.canUndo)
    #expect(engine.caret == TextPosition(endOf: "abc"))

    // Counts past the ends of the text stop at them.
    #expect(engine.deleteSurroundingText(beforeUTF8: 1000, afterUTF8: 1000) == true)
    #expect(engine.text == "")
    #expect(engine.caret == .start)

    // Empty text deletes nothing.
    var empty = TextEditEngine()
    #expect(empty.deleteSurroundingText(beforeUTF8: 3, afterUTF8: 3) == false)
    #expect(!empty.canUndo)

    // Counting only up to the caret, with nothing after it, deletes up to the start.
    var head = TextEditEngine(text: "abc")
    head.move(.documentStart)
    #expect(head.deleteSurroundingText(beforeUTF8: 2, afterUTF8: 0) == false)
    #expect(head.text == "abc")

    // One deletion is one undo entry, separate from the typing run before it.
    var typed = TextEditEngine()
    for character in "greet world" { typed.insertText(String(character)) }
    #expect(typed.undoHistory.undoCount == 1)
    #expect(typed.deleteSurroundingText(beforeUTF8: 6, afterUTF8: 0) == true)
    #expect(typed.text == "greet")
    #expect(typed.undoHistory.undoCount == 2)
    #expect(typed.undo() == true)
    #expect(typed.text == "greet world")
    #expect(typed.redo() == true)
    #expect(typed.text == "greet")
  }

  @Test
  func
    `deleteSurroundingText discards an active preedit and surroundingText describes the committed text`()
    throws
  {
    var engine = TextEditEngine(text: "Greet !")
    engine.move(.left)  // before "!"
    try engine.setPreedit("ㄋㄧˇ", cursorScalarOffset: 3)
    #expect(engine.hasPreedit)

    // The surrounding text is the committed text, never the preedit.
    let surrounding = engine.surroundingText()
    #expect(surrounding.text == "Greet !")
    #expect(surrounding.cursorUTF8 == 6)
    #expect(surrounding.anchorUTF8 == 6)

    // A selection's anchor and caret are reported in UTF-8 bytes.
    engine.cancelPreedit()
    engine.selectAll()
    let all = engine.surroundingText()
    #expect(all.cursorUTF8 == 7)
    #expect(all.anchorUTF8 == 0)

    engine.move(.documentEnd)
    try engine.setPreedit("ㄋㄧˇ", cursorScalarOffset: 3)
    #expect(engine.deleteSurroundingText(beforeUTF8: 2, afterUTF8: 0) == true)
    #expect(!engine.hasPreedit)
    #expect(engine.text == "Greet")
    #expect(engine.caret == TextPosition(endOf: "Greet"))

    // The budget of the surrounding text is the caller's.
    let long = TextEditEngine(text: String(repeating: "你", count: 2000))
    let small = long.surroundingText(maxUTF8Bytes: 9)
    #expect(small.text == String(repeating: "你", count: 3))
    #expect(small.text.utf8.count == 9)
    #expect(small.cursorUTF8 == 9)
  }

  // MARK: - Engine-Level Undo Coalescing and 1,000-Edit Bounded Capacity

  @Test func `typing coalesces and breaks on movement deletion and paste`() {
    var engine = TextEditEngine()

    for ch in ["a", "b", "c"] {
      engine.insertText(ch)
    }
    #expect(engine.text == "abc")
    #expect(engine.undoHistory.undoCount == 1)

    // Movement breaks coalescing (caret moves from "abc|" to "ab|c").
    engine.move(.left)
    engine.insertText("X")
    engine.insertText("Y")
    #expect(engine.text == "abXYc")
    #expect(engine.undoHistory.undoCount == 2)

    // Deletion records an atomic entry and breaks coalescing.
    engine.delete(.backward)
    #expect(engine.text == "abXc")
    #expect(engine.undoHistory.undoCount == 3)

    // Paste records an atomic entry and breaks coalescing.
    engine.paste("123")
    #expect(engine.text == "abX123c")
    #expect(engine.undoHistory.undoCount == 4)

    #expect(engine.undo() == true)
    #expect(engine.text == "abXc")
    #expect(engine.undo() == true)
    #expect(engine.text == "abXYc")
    #expect(engine.undo() == true)
    #expect(engine.text == "abc")
    #expect(engine.undo() == true)
    #expect(engine.text == "")
    #expect(engine.undo() == false)
  }

  @Test
  func `shift vertical movement extends selection with sticky column and non-extending collapses`()
  {
    var engine = TextEditEngine(text: "123456\nab\n123456", mode: .multiLine)
    engine.move(.documentStart)
    for _ in 0..<4 { engine.move(.right) }  // "1234|56"

    engine.move(.down, extendingSelection: true)
    #expect(engine.selectedText == "56\nab")
    engine.move(.down, extendingSelection: true)
    #expect(engine.selectedText == "56\nab\n1234")

    // Non-extending left collapses to selection start ("1234|56").
    engine.move(.left)
    #expect(!engine.hasSelection)
    #expect(engine.caret.scalar.value == 4)

    // Non-extending right after selecting collapses to selection end.
    engine.move(.wordRight, extendingSelection: true)
    #expect(engine.selectedText == "56")
    engine.move(.right)
    #expect(!engine.hasSelection)
    #expect(engine.caret.scalar.value == 6)
  }

  @Test func `word jumping crosses newlines and double-click handles empty and end-of-line`() throws
  {
    var engine = TextEditEngine(text: "alpha\n\nbeta", mode: .multiLine)
    engine.move(.documentStart)
    engine.move(.wordRight)
    #expect(engine.caret.scalar.value == 5)  // after "alpha"
    engine.move(.wordRight)
    #expect(engine.caret == TextPosition(endOf: engine.text))  // after "beta"
    engine.move(.wordLeft)
    #expect(engine.caret.scalar.value == 7)  // before "beta"
    engine.move(.wordLeft)
    #expect(engine.caret == .start)

    // Double-click at end of line before newline selects preceding word "alpha".
    try engine.selectWord(at: try scalarPos(5, in: engine.text))
    #expect(engine.selectedText == "alpha")

    // Double-click on empty document stays at .start.
    var empty = TextEditEngine()
    try empty.selectWord(at: .start)
    #expect(empty.selection == TextRange(.start, .start))
  }

  @Test func `1000 non-coalescing edits keep engine undo history strictly within configured cap`() {
    let cap = 64
    let byteBudget = 8_192
    var engine = TextEditEngine(
      text: "",
      mode: .singleLine,
      maxUndoEntries: cap,
      maxUndoMemoryBytes: byteBudget
    )

    for step in 0..<1_000 {
      engine.replaceAll(with: "v\(step)", recordUndo: true)
      #expect(engine.undoHistory.undoCount <= cap)
      #expect(engine.undoHistory.memoryUsageBytes <= byteBudget)
    }

    #expect(engine.text == "v999")
    #expect(engine.undoHistory.undoCount == cap)

    var stepsUndone = 0
    while engine.undo() {
      stepsUndone += 1
      #expect(engine.undoHistory.redoCount <= cap)
      #expect(engine.undoHistory.memoryUsageBytes <= byteBudget)
    }
    #expect(stepsUndone == cap)
    #expect(engine.text == "v\(999 - cap)")
  }
}
