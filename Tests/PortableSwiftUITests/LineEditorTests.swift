import PortableSwiftUI
import Testing

@Suite struct LineEditorTests {
  private func position(_ scalars: Int, in text: String) throws -> TextPosition {
    try TextPosition(ScalarOffset(scalars), in: text)
  }

  @Test func `a preedit is shown at the caret and committed once`() throws {
    var editor = LineEditor(text: "Hi!")
    try editor.move(.left)
    try editor.setPreedit("ㄋㄧˇ", selection: nil)
    #expect(try editor.displayedText == "Hiㄋㄧˇ!")
    #expect(editor.text == "Hi!")
    #expect(editor.displayedCaret.scalar.value == 5)
    #expect(try editor.displayedPreedit?.text(in: "Hiㄋㄧˇ!") == "ㄋㄧˇ")
    try editor.setPreedit("你", selection: nil)
    #expect(try editor.displayedText == "Hi你!")
    try editor.setPreedit("", selection: nil)
    try editor.insert("你")
    #expect(editor.text == "Hi你!")
    #expect(editor.preedit == nil)
    #expect(editor.caret.scalar.value == 3)
  }

  @Test func `a preedit stands in the place of the selection and gives it back when cancelled`()
    throws
  {
    var editor = LineEditor(text: "abc")
    editor.selectAll()
    try editor.setPreedit("世", selection: nil)
    #expect(try editor.displayedText == "世")
    try editor.setPreedit("", selection: nil)
    #expect(try editor.displayedText == "abc")
    #expect(editor.selection == TextRange(.start, TextPosition(endOf: "abc")))
  }

  @Test func `the part being converted is the selection on the screen`() throws {
    var editor = LineEditor(text: "🙂")
    let preedit = "世界"
    try editor.setPreedit(
      preedit, selection: TextRange(position(1, in: preedit), position(2, in: preedit)))
    let shown = try editor.displayedText
    #expect(try editor.displayedSelection.text(in: shown) == "界")
    #expect(editor.displayedSelection.start.utf16.value == 3)
  }

  @Test func `a preedit that joins the character before it keeps its own positions`() throws {
    var editor = LineEditor(text: "e")
    try editor.setPreedit("\u{301}", selection: nil)
    let shown = try editor.displayedText
    #expect(shown.count == 1)
    #expect(editor.displayedCaret == TextPosition(endOf: shown))
    let preedit = try #require(editor.displayedPreedit)
    #expect(preedit.start.scalar.value == 1)
    #expect(try !preedit.start.isCaretStop(in: shown))
  }

  @Test func `a preedit selection outside the preedit is refused`() throws {
    var editor = LineEditor()
    let far = TextPosition(endOf: "four")
    #expect(throws: TextPositionError.self) {
      try editor.setPreedit("ab", selection: TextRange(.start, far))
    }
  }

  @Test func `inserted text that joins the next character puts the caret after both`() throws {
    var editor = LineEditor(text: "\u{301}x")
    try editor.move(.start)
    try editor.insert("e")
    #expect(editor.text == "e\u{301}x")
    #expect(editor.caret.scalar.value == 2)
  }

  @Test func `deleting takes a whole family emoji`() throws {
    var editor = LineEditor(text: "A👨‍👩‍👧‍👦B")
    try editor.move(.left)
    try editor.delete(.left)
    #expect(editor.text == "AB")
    try editor.delete(.right)
    #expect(editor.text == "A")
    try editor.delete(.right)
    #expect(editor.text == "A")
  }

  @Test func `moving extends the selection, and leaves it to its ends`() throws {
    var editor = LineEditor(text: "abcd")
    try editor.move(.left)
    try editor.move(.left, extendingSelection: true)
    try editor.move(.left, extendingSelection: true)
    #expect(try editor.selection.text(in: editor.text) == "bc")
    #expect(editor.caret < editor.anchor)
    try editor.move(.right)
    #expect(editor.caret.scalar.value == 3)
    #expect(editor.selection.isEmpty)
    try editor.move(.start, extendingSelection: true)
    try editor.insert("X")
    #expect(editor.text == "Xd")
  }

  @Test func `a line break that is pasted becomes a space`() throws {
    var editor = LineEditor(text: "a\r\nb")
    try editor.insert("\nc")
    #expect(editor.text == "a b c")
  }
}
