/// Pure-Swift model for a masked password field (`SecureField`).
///
/// Wraps `TextEditEngine` in `.singleLine` mode, exposes one mask bullet (`•`) per grapheme cluster,
/// refuses `copy()` and `cut()` of secret content, and redacts raw secret text in both
/// `CustomStringConvertible` and `CustomDebugStringConvertible`.
public struct SecureFieldModel: Equatable, Sendable, CustomStringConvertible,
  CustomDebugStringConvertible
{
  public static let defaultMaskCharacter: Character = "•"

  public let maskCharacter: Character
  private var engine: TextEditEngine

  public init(
    text: String = "",
    maskCharacter: Character = Self.defaultMaskCharacter,
    maxUndoEntries: Int = UndoHistory<TextEditSnapshot>.defaultMaxEntryCount,
    maxUndoMemoryBytes: Int = UndoHistory<TextEditSnapshot>.defaultMaxMemoryBytes
  ) {
    self.maskCharacter = maskCharacter
    self.engine = TextEditEngine(
      text: text,
      mode: .singleLine,
      maxUndoEntries: maxUndoEntries,
      maxUndoMemoryBytes: maxUndoMemoryBytes
    )
  }

  /// Raw secret value for form submission; never display or log directly.
  public var secretText: String { engine.text }

  /// Committed text masked as one `maskCharacter` per grapheme cluster.
  public var maskedText: String {
    String(repeating: maskCharacter, count: engine.text.count)
  }

  /// Displayed text (including any active IME preedit) masked as one `maskCharacter` per grapheme cluster.
  public var maskedDisplayedText: String {
    String(repeating: maskCharacter, count: engine.displayedText.count)
  }

  /// Caret position mapped into `maskedDisplayedText`.
  public var maskedCaret: TextPosition {
    maskedPosition(
      for: engine.displayedCaret, in: engine.displayedText, masked: maskedDisplayedText)
  }

  /// Selection range mapped into `maskedDisplayedText`.
  public var maskedSelection: TextRange {
    let displayed = engine.displayedText
    let masked = maskedDisplayedText
    let selection = engine.displayedSelection
    return TextRange(
      maskedPosition(for: selection.start, in: displayed, masked: masked),
      maskedPosition(for: selection.end, in: displayed, masked: masked)
    )
  }

  public var isEmpty: Bool { engine.text.isEmpty }
  public var graphemeCount: Int { engine.text.count }
  public var hasSelection: Bool { engine.hasSelection }
  public var hasPreedit: Bool { engine.hasPreedit }
  public var canUndo: Bool { engine.canUndo }
  public var canRedo: Bool { engine.canRedo }

  /// Always redacted so raw secret characters never leak into logs or interpolated strings.
  public var description: String {
    "SecureFieldModel(redacted, count: \(engine.text.count))"
  }

  /// Always redacted so raw secret characters never leak into debug dumps.
  public var debugDescription: String {
    "SecureFieldModel(redacted, count: \(engine.text.count), hasSelection: \(engine.hasSelection))"
  }

  // MARK: - Editing Operations

  public mutating func insertText(_ text: String) {
    engine.insertText(text)
  }

  public mutating func delete(_ deletion: TextDeletion) {
    engine.delete(deletion)
  }

  public mutating func move(_ movement: TextMovement, extendingSelection: Bool = false) {
    engine.move(movement, extendingSelection: extendingSelection)
  }

  /// Moves the caret using a `TextPosition` measured in `maskedText`.
  public mutating func moveCaret(
    toMaskedPosition position: TextPosition,
    extendingSelection: Bool = false
  ) throws(TextPositionError) {
    let mapped = try rawPosition(fromMasked: position)
    try engine.moveCaret(to: mapped, extendingSelection: extendingSelection)
  }

  /// Selects a range measured in `maskedText`.
  public mutating func selectMasked(range: TextRange) throws(TextPositionError) {
    let start = try rawPosition(fromMasked: range.start)
    let end = try rawPosition(fromMasked: range.end)
    try engine.select(range: TextRange(start, end))
  }

  public mutating func selectAll() {
    engine.selectAll()
  }

  public mutating func replaceAll(with newText: String, recordUndo: Bool = true) {
    engine.replaceAll(with: newText, recordUndo: recordUndo)
  }

  /// Refuses copying secret content; always returns `nil`.
  public func copy() -> String? {
    nil
  }

  /// Refuses cutting secret content; leaves text untouched and always returns `nil`.
  public mutating func cut() -> String? {
    nil
  }

  /// Pastes text into the secure field (single-line newline normalization applies).
  public mutating func paste(_ text: String) {
    engine.paste(text)
  }

  public mutating func setPreedit(
    _ text: String,
    cursorScalarOffset: Int
  ) throws(TextPositionError) {
    try engine.setPreedit(text, cursorScalarOffset: cursorScalarOffset)
  }

  public mutating func setPreedit(
    _ text: String,
    selection: TextRange?
  ) throws(TextPositionError) {
    try engine.setPreedit(text, selection: selection)
  }

  public mutating func commitText(_ text: String) {
    engine.commitText(text)
  }

  public mutating func cancelPreedit() {
    engine.cancelPreedit()
  }

  @discardableResult
  public mutating func undo() -> Bool {
    engine.undo()
  }

  @discardableResult
  public mutating func redo() -> Bool {
    engine.redo()
  }

  public mutating func breakUndoCoalescing() {
    engine.breakUndoCoalescing()
  }

  // MARK: - Masked Position Mapping

  private func maskedPosition(
    for rawPosition: TextPosition,
    in rawText: String,
    masked: String
  ) -> TextPosition {
    let rounded: TextPosition
    let rawIndex: String.Index
    do {
      rounded = try rawPosition.roundedUpToCaretStop(in: rawText)
      rawIndex = try rounded.index(in: rawText)
    } catch {
      fatalError(
        "SecureFieldModel invariant violated: raw position \(rawPosition) invalid (\(error))")
    }
    let graphemeOffset = rawText.distance(from: rawText.startIndex, to: rawIndex)
    let maskedIndex = masked.index(masked.startIndex, offsetBy: graphemeOffset)
    return TextPosition(maskedIndex, in: masked)
  }

  private func rawPosition(fromMasked position: TextPosition) throws(TextPositionError)
    -> TextPosition
  {
    let masked = maskedText
    let stop = try position.roundedUpToCaretStop(in: masked)
    let maskedIndex = try stop.index(in: masked)
    let graphemeOffset = masked.distance(from: masked.startIndex, to: maskedIndex)
    let rawIndex = engine.text.index(engine.text.startIndex, offsetBy: graphemeOffset)
    return TextPosition(rawIndex, in: engine.text)
  }
}

/// Outcome produced by explicit `SearchFieldModel` commands.
public enum SearchFieldAction: Equatable, Sendable {
  case none
  case submitted(String)
  case cleared
  case cancelled
}

/// Pure-Swift model for a single-line search field with clear-button visibility, submit/cancel
/// semantics, and deterministic debounced query state.
///
/// Debouncing is driven by caller-supplied monotonic timestamps (`Double` seconds) rather than wall
/// clocks so tests stay deterministic and idle hosts schedule work only when `nextDebounceDeadline`
/// is non-nil.
public struct SearchFieldModel: Equatable, Sendable {
  public static let defaultDebounceInterval: Double = 0.25

  public private(set) var engine: TextEditEngine
  public let debounceInterval: Double
  public private(set) var debouncedQuery: String
  public private(set) var lastSubmittedQuery: String?
  /// Monotonic timestamp (in seconds) when `debouncedQuery` becomes due, or `nil` when idle.
  public private(set) var nextDebounceDeadline: Double?

  public init(
    text: String = "",
    debounceInterval: Double = Self.defaultDebounceInterval,
    maxUndoEntries: Int = UndoHistory<TextEditSnapshot>.defaultMaxEntryCount,
    maxUndoMemoryBytes: Int = UndoHistory<TextEditSnapshot>.defaultMaxMemoryBytes
  ) {
    let initialEngine = TextEditEngine(
      text: text,
      mode: .singleLine,
      maxUndoEntries: maxUndoEntries,
      maxUndoMemoryBytes: maxUndoMemoryBytes
    )
    self.engine = initialEngine
    self.debounceInterval = max(0, debounceInterval)
    self.debouncedQuery = initialEngine.text
    self.lastSubmittedQuery = nil
    self.nextDebounceDeadline = nil
  }

  /// Current committed search text.
  public var query: String { engine.text }

  /// Text presented on screen, including any active IME preedit.
  public var displayedText: String { engine.displayedText }

  /// Whether the clear ("x") button should be shown.
  public var showsClearButton: Bool { !engine.displayedText.isEmpty }

  /// Whether a query edit is waiting for its debounce deadline to fire.
  public var hasPendingDebounce: Bool { nextDebounceDeadline != nil }

  public var selection: TextRange { engine.selection }
  public var caret: TextPosition { engine.caret }
  public var canUndo: Bool { engine.canUndo }
  public var canRedo: Bool { engine.canRedo }

  // MARK: - Search Commands and Debounce

  /// Advances deterministic debounce timing. Returns the updated query when the deadline fires, or `nil`.
  @discardableResult
  public mutating func tick(now: Double) -> String? {
    guard let deadline = nextDebounceDeadline, now >= deadline else { return nil }
    nextDebounceDeadline = nil
    debouncedQuery = engine.text
    return debouncedQuery
  }

  /// Submits the current query immediately, flushing any pending debounce.
  @discardableResult
  public mutating func submit() -> SearchFieldAction {
    engine.cancelPreedit()
    nextDebounceDeadline = nil
    debouncedQuery = engine.text
    lastSubmittedQuery = engine.text
    return .submitted(engine.text)
  }

  /// Clears the search field (recording an undo entry) and flushes `debouncedQuery` immediately.
  @discardableResult
  public mutating func clear() -> SearchFieldAction {
    let hadVisibleContent = showsClearButton
    engine.cancelPreedit()
    guard hadVisibleContent else { return .none }
    if !engine.text.isEmpty {
      engine.replaceAll(with: "", recordUndo: true)
    }
    nextDebounceDeadline = nil
    debouncedQuery = ""
    return .cleared
  }

  /// Handles Escape/cancel: cancels an active IME preedit first, then clears a non-empty query,
  /// and finally reports `.cancelled` when the field is already empty.
  @discardableResult
  public mutating func cancel() -> SearchFieldAction {
    if engine.hasPreedit {
      engine.cancelPreedit()
      return .none
    }
    if !engine.text.isEmpty {
      return clear()
    }
    nextDebounceDeadline = nil
    return .cancelled
  }

  // MARK: - Editing Operations

  public mutating func insertText(_ text: String, at now: Double = 0) {
    let previous = engine.text
    engine.insertText(text)
    scheduleDebounceIfChanged(from: previous, at: now)
  }

  public mutating func delete(_ deletion: TextDeletion, at now: Double = 0) {
    let previous = engine.text
    engine.delete(deletion)
    scheduleDebounceIfChanged(from: previous, at: now)
  }

  public mutating func paste(_ text: String, at now: Double = 0) {
    let previous = engine.text
    engine.paste(text)
    scheduleDebounceIfChanged(from: previous, at: now)
  }

  public func copy() -> String? {
    engine.copy()
  }

  public mutating func cut(at now: Double = 0) -> String? {
    let previous = engine.text
    let removed = engine.cut()
    scheduleDebounceIfChanged(from: previous, at: now)
    return removed
  }

  public mutating func move(_ movement: TextMovement, extendingSelection: Bool = false) {
    engine.move(movement, extendingSelection: extendingSelection)
  }

  public mutating func moveCaret(
    to position: TextPosition,
    extendingSelection: Bool = false
  ) throws(TextPositionError) {
    try engine.moveCaret(to: position, extendingSelection: extendingSelection)
  }

  public mutating func selectAll() {
    engine.selectAll()
  }

  public mutating func selectWord(at position: TextPosition) throws(TextPositionError) {
    try engine.selectWord(at: position)
  }

  public mutating func selectLine(at position: TextPosition) throws(TextPositionError) {
    try engine.selectLine(at: position, includingLineBreak: false)
  }

  public mutating func setPreedit(
    _ text: String,
    cursorScalarOffset: Int
  ) throws(TextPositionError) {
    try engine.setPreedit(text, cursorScalarOffset: cursorScalarOffset)
  }

  public mutating func setPreedit(
    _ text: String,
    selection: TextRange?
  ) throws(TextPositionError) {
    try engine.setPreedit(text, selection: selection)
  }

  public mutating func commitText(_ text: String, at now: Double = 0) {
    let previous = engine.text
    engine.commitText(text)
    scheduleDebounceIfChanged(from: previous, at: now)
  }

  public mutating func cancelPreedit() {
    engine.cancelPreedit()
  }

  /// The text around the caret that an input method reads, cut to `maxUTF8Bytes` at character boundaries.
  public func surroundingText(
    maxUTF8Bytes: Int = TextInputSurroundingText.defaultMaxUTF8Bytes
  ) -> TextInputSurroundingText {
    engine.surroundingText(maxUTF8Bytes: maxUTF8Bytes)
  }

  /// Deletes what an input method asks for around the selection (`TextEditEngine.deleteSurroundingText`), scheduling
  /// the debounced query when the text changed. Returns `false` when nothing was deleted.
  @discardableResult
  public mutating func deleteSurroundingText(
    beforeUTF8: Int, afterUTF8: Int, at now: Double = 0
  ) -> Bool {
    let previous = engine.text
    let deleted = engine.deleteSurroundingText(beforeUTF8: beforeUTF8, afterUTF8: afterUTF8)
    if deleted {
      scheduleDebounceIfChanged(from: previous, at: now)
    }
    return deleted
  }

  @discardableResult
  public mutating func undo(at now: Double = 0) -> Bool {
    let previous = engine.text
    let changed = engine.undo()
    if changed {
      scheduleDebounceIfChanged(from: previous, at: now)
    }
    return changed
  }

  @discardableResult
  public mutating func redo(at now: Double = 0) -> Bool {
    let previous = engine.text
    let changed = engine.redo()
    if changed {
      scheduleDebounceIfChanged(from: previous, at: now)
    }
    return changed
  }

  public mutating func breakUndoCoalescing() {
    engine.breakUndoCoalescing()
  }

  private mutating func scheduleDebounceIfChanged(from previous: String, at now: Double) {
    guard engine.text != previous else { return }
    if debounceInterval == 0 {
      debouncedQuery = engine.text
      nextDebounceDeadline = nil
    } else if engine.text == debouncedQuery {
      nextDebounceDeadline = nil
    } else {
      nextDebounceDeadline = now + debounceInterval
    }
  }
}
