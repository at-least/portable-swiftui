import PortableSwiftUI
import Testing

@Suite struct FieldModelsTests {
  // MARK: - SecureFieldModel

  @Test func `secure field masks one bullet per grapheme cluster and maps caret accurately`() throws
  {
    var field = SecureFieldModel(text: "Ae\u{301}👨‍👩‍👧‍👦你")
    #expect(field.graphemeCount == 4)
    #expect(field.maskedText == "••••")
    #expect(field.maskedDisplayedText == "••••")
    #expect(field.maskedCaret == TextPosition(endOf: "••••"))

    // Move left two graphemes (past 你 and 👨‍👩‍👧‍👦) and verify masked caret is after 2 bullets.
    field.move(.left)
    field.move(.left)
    #expect(field.maskedCaret == (try TextPosition(ScalarOffset(2), in: field.maskedText)))

    // Extending selection backward selects é -> 1 bullet selected in masked space.
    field.move(.left, extendingSelection: true)
    #expect(try field.maskedSelection.text(in: field.maskedDisplayedText) == "•")

    // Moving caret using a masked TextPosition lands on the corresponding raw grapheme stop.
    let afterFirstBullet = try TextPosition(ScalarOffset(1), in: field.maskedText)
    try field.moveCaret(toMaskedPosition: afterFirstBullet)
    field.insertText("!")
    #expect(field.secretText == "A!e\u{301}👨‍👩‍👧‍👦你")
    #expect(field.maskedText == "•••••")

    // Selecting a masked range replaces the corresponding raw graphemes cleanly.
    let startRange = try TextPosition(ScalarOffset(1), in: field.maskedText)
    let endRange = try TextPosition(ScalarOffset(4), in: field.maskedText)
    try field.selectMasked(range: TextRange(startRange, endRange))
    field.insertText("X")
    #expect(field.secretText == "AX你")
    #expect(field.maskedText == "•••")
  }

  @Test func `secure field refuses copy and cut and never leaks secret in descriptions`() {
    let secret = "S3cr3t-Passphrase-9876"
    var field = SecureFieldModel(text: secret)
    field.selectAll()

    // Copy and cut are strictly blocked and leave secret intact.
    #expect(field.copy() == nil)
    #expect(field.cut() == nil)
    #expect(field.secretText == secret)

    // Neither CustomStringConvertible nor CustomDebugStringConvertible exposes the raw secret.
    let plainDescription = String(describing: field)
    let debugOutput = String(reflecting: field)
    #expect(!plainDescription.contains(secret))
    #expect(!plainDescription.contains("S3cr3t"))
    #expect(!debugOutput.contains(secret))
    #expect(!debugOutput.contains("S3cr3t"))

    // Paste is allowed and normalizes line breaks to single-line spaces.
    field.paste("next\npass")
    #expect(field.secretText == "next pass")
    #expect(field.maskedText == String(repeating: "•", count: 9))

    // Undo restores previous secret cleanly.
    #expect(field.undo() == true)
    #expect(field.secretText == secret)
  }

  @Test func `secure field masks active IME preedit and supports cancel`() throws {
    var field = SecureFieldModel(text: "ab")
    try field.setPreedit("ㄋㄧˇ", cursorScalarOffset: 3)
    #expect(field.hasPreedit)
    #expect(field.maskedText == "••")
    #expect(field.maskedDisplayedText == "•••••")
    #expect(field.maskedCaret == TextPosition(endOf: "•••••"))

    field.cancelPreedit()
    #expect(!field.hasPreedit)
    #expect(field.maskedDisplayedText == "••")
  }

  // MARK: - SearchFieldModel

  @Test func `search field clear button visibility tracks text and active preedit`() throws {
    var search = SearchFieldModel()
    #expect(!search.showsClearButton)
    #expect(search.query == "")
    #expect(search.debouncedQuery == "")
    #expect(!search.hasPendingDebounce)

    try search.setPreedit("ㄋ", cursorScalarOffset: 1)
    #expect(search.showsClearButton)
    search.cancelPreedit()
    #expect(!search.showsClearButton)

    search.insertText("s", at: 1.0)
    #expect(search.showsClearButton)

    #expect(search.clear() == .cleared)
    #expect(!search.showsClearButton)
    #expect(search.query == "")
    #expect(search.debouncedQuery == "")
    #expect(!search.hasPendingDebounce)

    // Clearing an already-empty field is a no-op.
    #expect(search.clear() == .none)
  }

  @Test func `search field debounces deterministically and flushes on submit`() {
    var search = SearchFieldModel(debounceInterval: 0.25)

    search.insertText("s", at: 1.00)
    #expect(search.query == "s")
    #expect(search.debouncedQuery == "")
    #expect(search.nextDebounceDeadline == 1.25)

    // Typing again pushes the deadline forward.
    search.insertText("w", at: 1.15)
    #expect(search.query == "sw")
    #expect(search.nextDebounceDeadline == 1.40)

    // Tick before deadline does not emit.
    #expect(search.tick(now: 1.39) == nil)
    #expect(search.debouncedQuery == "")
    #expect(search.hasPendingDebounce)

    // Tick at deadline emits updated query and returns to idle (nil deadline).
    #expect(search.tick(now: 1.40) == "sw")
    #expect(search.debouncedQuery == "sw")
    #expect(search.nextDebounceDeadline == nil)
    #expect(!search.hasPendingDebounce)

    // Typing and deleting back to debouncedQuery cancels pending debounce.
    search.insertText("!", at: 2.00)
    #expect(search.hasPendingDebounce)
    search.delete(.backward, at: 2.05)
    #expect(search.query == "sw")
    #expect(!search.hasPendingDebounce)
    #expect(search.nextDebounceDeadline == nil)

    // Submit immediately flushes pending edits and records lastSubmittedQuery.
    search.paste("ift\nsearch", at: 3.00)
    #expect(search.query == "swift search")
    #expect(search.hasPendingDebounce)
    #expect(search.submit() == .submitted("swift search"))
    #expect(search.debouncedQuery == "swift search")
    #expect(search.lastSubmittedQuery == "swift search")
    #expect(!search.hasPendingDebounce)
  }

  @Test
  func `search field cancel dismisses IME preedit before clearing query and finally cancelling`()
    throws
  {
    var search = SearchFieldModel(text: "query", debounceInterval: 0.2)
    try search.setPreedit("ㄋㄧˇ", cursorScalarOffset: 3)

    // First cancel only cancels preedit.
    #expect(search.cancel() == .none)
    #expect(!search.engine.hasPreedit)
    #expect(search.query == "query")

    // Second cancel clears non-empty query (and is undoable).
    #expect(search.cancel() == .cleared)
    #expect(search.query == "")
    #expect(search.debouncedQuery == "")

    // Third cancel on empty field reports .cancelled.
    #expect(search.cancel() == .cancelled)

    // Undo restores the cleared query and schedules debounce.
    #expect(search.undo(at: 5.0) == true)
    #expect(search.query == "query")
    #expect(search.nextDebounceDeadline == 5.2)
    #expect(search.tick(now: 5.2) == "query")
  }

  @Test func `search field with zero debounce interval updates immediately`() {
    var search = SearchFieldModel(debounceInterval: 0)
    search.insertText("a", at: 10.0)
    #expect(search.debouncedQuery == "a")
    #expect(search.nextDebounceDeadline == nil)

    search.commitText("bc", at: 10.1)
    #expect(search.debouncedQuery == "abc")
    #expect(search.nextDebounceDeadline == nil)
  }
}
