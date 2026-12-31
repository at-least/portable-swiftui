/// The text, selection and input-method state of an editor of one line, with no layout and no window.
public struct LineEditor: Hashable, Sendable {
  /// What an input method shows and has not committed. It stands in the place of the selection.
  public struct Preedit: Hashable, Sendable {
    public let text: String
    /// The caret, or the part being converted, inside `text`.
    public let selection: TextRange
  }

  public enum Movement: Sendable {
    case left
    case right
    case start
    case end
  }

  /// What is committed.
  public private(set) var text: String
  /// Where a selection was begun; it stays as the selection grows.
  public private(set) var anchor: TextPosition
  public private(set) var caret: TextPosition
  public private(set) var preedit: Preedit?

  public init(text: String = "") {
    self.text = LineEditor.oneLine(text)
    caret = TextPosition(endOf: self.text)
    anchor = caret
  }

  public var selection: TextRange { TextRange(anchor, caret) }

  /// The text on the screen: the committed one with the preedit in the place of the selection.
  public var displayedText: String {
    get throws(TextPositionError) {
      guard let preedit else { return text }
      let (start, end) = (try selection.start.index(in: text), try selection.end.index(in: text))
      return text[..<start] + preedit.text + text[end...]
    }
  }

  /// The caret in `displayedText`.
  public var displayedCaret: TextPosition {
    preedit.map { $0.selection.end.shifted(by: selection.start) } ?? caret
  }

  /// The preedit in `displayedText`, for its underline.
  public var displayedPreedit: TextRange? {
    preedit.map { TextRange(.start, TextPosition(endOf: $0.text)).shifted(by: selection.start) }
  }

  /// The selection in `displayedText`: the user's, or inside a preedit the part being converted.
  public var displayedSelection: TextRange {
    preedit.map { $0.selection.shifted(by: selection.start) } ?? selection
  }

  /// Shows an input method's text in place of its last; an empty one ends it with nothing committed. `selection` is
  /// inside `preedit`; an input method that gives none has its caret at the end.
  public mutating func setPreedit(_ preedit: String, selection: TextRange?)
    throws(TextPositionError)
  {
    guard !preedit.isEmpty else {
      self.preedit = nil
      return
    }
    if let selection { _ = try selection.text(in: preedit) }
    let end = TextPosition(endOf: preedit)
    self.preedit = Preedit(text: preedit, selection: selection ?? TextRange(end, end))
  }

  /// Puts committed text in the place of the selection and ends a preedit.
  public mutating func insert(_ inserted: String) throws(TextPositionError) {
    let inserted = LineEditor.oneLine(inserted)
    preedit = nil
    let (start, end) = (try selection.start.index(in: text), try selection.end.index(in: text))
    let position = TextPosition(endOf: inserted).shifted(by: selection.start)
    text = text[..<start] + inserted + text[end...]
    // What was inserted may have joined with the character after it.
    try moveCaret(to: position.roundedUpToCaretStop(in: text), extendingSelection: false)
  }

  /// Deletes the selection, or with none what a move to that side passes over.
  public mutating func delete(_ movement: Movement) throws(TextPositionError) {
    if selection.isEmpty { caret = try target(of: movement) }
    try insert("")
  }

  /// With a selection that is not being extended, left and right go to its ends.
  public mutating func move(_ movement: Movement, extendingSelection: Bool = false)
    throws(TextPositionError)
  {
    let target: TextPosition
    switch movement {
    case .left where !extendingSelection && !selection.isEmpty: target = selection.start
    case .right where !extendingSelection && !selection.isEmpty: target = selection.end
    default: target = try self.target(of: movement)
    }
    try moveCaret(to: target, extendingSelection: extendingSelection)
  }

  /// `position` is one of `text`, as a click gives it.
  public mutating func moveCaret(
    to position: TextPosition, extendingSelection: Bool
  ) throws(TextPositionError) {
    caret = try position.roundedUpToCaretStop(in: text)
    if !extendingSelection { anchor = caret }
  }

  public mutating func selectAll() {
    anchor = .start
    caret = TextPosition(endOf: text)
  }

  private func target(of movement: Movement) throws(TextPositionError) -> TextPosition {
    switch movement {
    case .left: try caret.previousCaretStop(in: text)
    case .right: try caret.nextCaretStop(in: text)
    case .start: .start
    case .end: TextPosition(endOf: text)
    }
  }

  /// Pasted text can hold line breaks, which one line cannot show; each becomes a space.
  private static func oneLine(_ text: String) -> String {
    String(text.map { $0.isNewline ? " " : $0 })
  }
}
