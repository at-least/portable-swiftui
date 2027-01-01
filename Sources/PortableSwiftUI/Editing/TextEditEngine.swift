/// Controls whether a `TextEditEngine` allows line breaks or normalizes them to spaces.
public enum TextEditMode: Hashable, Sendable {
  case singleLine
  case multiLine
}

/// Caret navigation commands supported by `TextEditEngine`.
public enum TextMovement: Hashable, Sendable {
  case left
  case right
  case wordLeft
  case wordRight
  case lineStart
  case lineEnd
  case up
  case down
  case documentStart
  case documentEnd
}

/// Deletion commands supported by `TextEditEngine`.
public enum TextDeletion: Hashable, Sendable {
  case backward
  case forward
  case wordBackward
  case wordForward
  case toLineStart
  case toLineEnd
}

/// Immutable editing state stored in `UndoHistory`.
public struct TextEditSnapshot: Hashable, Sendable, UndoSnapshotCost {
  public let text: String
  public let anchor: TextPosition
  public let caret: TextPosition

  public init(text: String, anchor: TextPosition, caret: TextPosition) {
    self.text = text
    self.anchor = anchor
    self.caret = caret
  }

  public var undoMemoryCost: Int { text.utf8.count }
}

/// Pure-Swift single-line and multi-line text editing state machine.
///
/// All positions and ranges cross the boundary as `TextPosition` and `TextRange` values rather than
/// raw integer offsets. Caret movement, word jumping, selection, deletion, clipboard operations,
/// bounded undo/redo, and IME preedit composition are handled without layout or window dependencies.
public struct TextEditEngine: Equatable, Sendable {
  /// Transient input-method composition text displayed in place of the current selection.
  public struct Preedit: Hashable, Sendable {
    public let text: String
    /// The caret or active conversion range inside `text`.
    public let selection: TextRange

    public init(text: String, selection: TextRange) {
      self.text = text
      self.selection = selection
    }
  }

  public let mode: TextEditMode

  /// Committed text.
  public private(set) var text: String
  /// Fixed end of the current selection; equals `caret` when the selection is empty.
  public private(set) var anchor: TextPosition
  /// Active end of the current selection.
  public private(set) var caret: TextPosition
  /// Active IME preedit, or `nil` when not composing. Never stored in `undoHistory`.
  public private(set) var preedit: Preedit?
  /// Bounded undo/redo stack for committed text edits.
  public private(set) var undoHistory: UndoHistory<TextEditSnapshot>

  /// Sticky target column (in grapheme clusters from line start) preserved across consecutive vertical moves.
  private var preferredColumn: Int?

  public init(
    text: String = "",
    mode: TextEditMode = .singleLine,
    maxUndoEntries: Int = UndoHistory<TextEditSnapshot>.defaultMaxEntryCount,
    maxUndoMemoryBytes: Int = UndoHistory<TextEditSnapshot>.defaultMaxMemoryBytes
  ) {
    self.mode = mode
    self.text = Self.normalize(text, for: mode)
    let end = TextPosition(endOf: self.text)
    self.anchor = end
    self.caret = end
    self.preedit = nil
    self.undoHistory = UndoHistory(
      maxEntryCount: maxUndoEntries,
      maxMemoryBytes: maxUndoMemoryBytes
    )
    self.preferredColumn = nil
  }

  public var selection: TextRange { TextRange(anchor, caret) }
  public var hasSelection: Bool { !selection.isEmpty }
  public var hasPreedit: Bool { preedit != nil }
  public var canUndo: Bool { undoHistory.canUndo }
  public var canRedo: Bool { undoHistory.canRedo }

  /// Selected substring within `text` (empty when `selection.isEmpty`).
  public var selectedText: Substring {
    let startIndex = stringIndex(of: selection.start, in: text)
    let endIndex = stringIndex(of: selection.end, in: text)
    return text[startIndex..<endIndex]
  }

  /// Number of logical lines in `text` (always 1 in `.singleLine` mode; at least 1 in `.multiLine`).
  public var lineCount: Int {
    guard mode == .multiLine else { return 1 }
    var count = 1
    for character in text where character == "\n" {
      count += 1
    }
    return count
  }

  /// Text presented on screen: committed text with any active IME preedit spliced over the selection.
  public var displayedText: String {
    guard let preedit else { return text }
    let startIndex = stringIndex(of: selection.start, in: text)
    let endIndex = stringIndex(of: selection.end, in: text)
    return text[..<startIndex] + preedit.text + text[endIndex...]
  }

  /// Caret position within `displayedText`.
  public var displayedCaret: TextPosition {
    preedit.map { $0.selection.end.shifted(by: selection.start) } ?? caret
  }

  /// Active IME preedit range within `displayedText` for underline rendering, or `nil`.
  public var displayedPreedit: TextRange? {
    preedit.map { TextRange(.start, TextPosition(endOf: $0.text)).shifted(by: selection.start) }
  }

  /// Selection range within `displayedText`: either the user's selection or the preedit's conversion range.
  public var displayedSelection: TextRange {
    preedit.map { $0.selection.shifted(by: selection.start) } ?? selection
  }

  // MARK: - Movement and Selection

  /// Moves the caret according to `movement`, optionally extending the selection from `anchor`.
  public mutating func move(_ movement: TextMovement, extendingSelection: Bool = false) {
    preedit = nil
    undoHistory.breakCoalescing()

    let destination: TextPosition
    switch movement {
    case .up:
      moveVertically(direction: .up, extendingSelection: extendingSelection)
      return
    case .down:
      moveVertically(direction: .down, extendingSelection: extendingSelection)
      return
    case .left:
      preferredColumn = nil
      if !extendingSelection && hasSelection {
        destination = selection.start
      } else {
        destination = previousCaretStop(from: caret)
      }
    case .right:
      preferredColumn = nil
      if !extendingSelection && hasSelection {
        destination = selection.end
      } else {
        destination = nextCaretStop(from: caret)
      }
    case .wordLeft:
      preferredColumn = nil
      let origin = (!extendingSelection && hasSelection) ? selection.start : caret
      destination = previousWordBoundary(from: origin)
    case .wordRight:
      preferredColumn = nil
      let origin = (!extendingSelection && hasSelection) ? selection.end : caret
      destination = nextWordBoundary(from: origin)
    case .lineStart:
      preferredColumn = nil
      let origin = (!extendingSelection && hasSelection) ? selection.start : caret
      destination = lineStartPosition(for: origin)
    case .lineEnd:
      preferredColumn = nil
      let origin = (!extendingSelection && hasSelection) ? selection.end : caret
      destination = lineEndPosition(for: origin)
    case .documentStart:
      preferredColumn = nil
      destination = .start
    case .documentEnd:
      preferredColumn = nil
      destination = TextPosition(endOf: text)
    }

    applyCaret(destination, extendingSelection: extendingSelection)
  }

  /// Moves the caret to an external `TextPosition` within `text`, rounding up to a grapheme boundary.
  public mutating func moveCaret(
    to position: TextPosition,
    extendingSelection: Bool = false
  ) throws(TextPositionError) {
    let stop = try position.roundedUpToCaretStop(in: text)
    preedit = nil
    preferredColumn = nil
    undoHistory.breakCoalescing()
    applyCaret(stop, extendingSelection: extendingSelection)
  }

  /// Sets the selection to `range`, rounding both ends to grapheme boundaries within `text`.
  public mutating func select(range: TextRange) throws(TextPositionError) {
    let start = try range.start.roundedUpToCaretStop(in: text)
    let end = try range.end.roundedUpToCaretStop(in: text)
    preedit = nil
    preferredColumn = nil
    undoHistory.breakCoalescing()
    anchor = start
    caret = end
  }

  /// Selects the entire document.
  public mutating func selectAll() {
    preedit = nil
    preferredColumn = nil
    undoHistory.breakCoalescing()
    anchor = .start
    caret = TextPosition(endOf: text)
  }

  /// Double-click selection: selects the word or contiguous character run at `position`.
  public mutating func selectWord(at position: TextPosition) throws(TextPositionError) {
    let stop = try position.roundedUpToCaretStop(in: text)
    preedit = nil
    preferredColumn = nil
    undoHistory.breakCoalescing()

    guard !text.isEmpty else {
      anchor = .start
      caret = .start
      return
    }

    let range = wordRange(around: stop)
    anchor = range.start
    caret = range.end
  }

  /// Triple-click selection: selects the logical line containing `position`.
  ///
  /// When `includingLineBreak` is `true` (default, matching macOS), a trailing `\n` on non-final lines
  /// is included in the selection so deleting or cutting removes the whole line cleanly.
  public mutating func selectLine(
    at position: TextPosition,
    includingLineBreak: Bool = true
  ) throws(TextPositionError) {
    let stop = try position.roundedUpToCaretStop(in: text)
    preedit = nil
    preferredColumn = nil
    undoHistory.breakCoalescing()

    let startIdx = lineStartIndex(for: stringIndex(of: stop, in: text))
    var endIdx = lineEndIndex(for: startIdx)
    if includingLineBreak && endIdx < text.endIndex && text[endIdx] == "\n" {
      endIdx = text.index(after: endIdx)
    }
    anchor = TextPosition(startIdx, in: text)
    caret = TextPosition(endIdx, in: text)
  }

  // MARK: - Editing and Deletion

  /// Inserts typed text at the caret or replaces the current selection.
  ///
  /// Single-grapheme non-newline insertions coalesce into a typing undo run; multi-grapheme insertions
  /// or newline insertions record an atomic undo entry.
  public mutating func insertText(_ inserted: String) {
    preedit = nil
    preferredColumn = nil

    let normalized = Self.normalize(inserted, for: mode)
    if normalized.isEmpty && !hasSelection {
      return
    }

    let isSingleTypingCharacter =
      normalized.count == 1 && !(normalized.first?.isNewline ?? false)
    if hasSelection {
      undoHistory.breakCoalescing()
    }
    let group: UndoCoalescingGroup? = isSingleTypingCharacter ? .typing : nil
    replaceSelection(withNormalized: normalized, coalescingGroup: group)
  }

  /// Inserts a newline in `.multiLine` mode (atomic undo entry); no-op in `.singleLine` mode.
  public mutating func insertNewline() {
    guard mode == .multiLine else { return }
    preedit = nil
    preferredColumn = nil
    replaceSelection(withNormalized: "\n", coalescingGroup: nil)
  }

  /// Deletes the selection if non-empty, or deletes from the caret to the target described by `deletion`.
  public mutating func delete(_ deletion: TextDeletion) {
    preedit = nil
    preferredColumn = nil

    if hasSelection {
      replaceSelection(withNormalized: "", coalescingGroup: nil)
      return
    }

    let target: TextPosition
    switch deletion {
    case .backward:
      target = previousCaretStop(from: caret)
    case .forward:
      target = nextCaretStop(from: caret)
    case .wordBackward:
      target = previousWordBoundary(from: caret)
    case .wordForward:
      target = nextWordBoundary(from: caret)
    case .toLineStart:
      target = lineStartPosition(for: caret)
    case .toLineEnd:
      target = lineEndPosition(for: caret)
    }

    guard target != caret else {
      undoHistory.breakCoalescing()
      return
    }

    let savedBefore = currentSnapshot()
    undoHistory.record(before: savedBefore, coalescingGroup: nil)

    let deleteRange = TextRange(caret, target)
    let startIdx = stringIndex(of: deleteRange.start, in: text)
    let endIdx = stringIndex(of: deleteRange.end, in: text)
    text.replaceSubrange(startIdx..<endIdx, with: "")

    let landed = roundedUpCaretStop(deleteRange.start)
    anchor = landed
    caret = landed
  }

  /// Replaces the entire committed text with `newText`, optionally recording an atomic undo entry.
  public mutating func replaceAll(with newText: String, recordUndo: Bool = true) {
    preedit = nil
    preferredColumn = nil

    let normalized = Self.normalize(newText, for: mode)
    guard normalized != text else { return }

    if recordUndo {
      undoHistory.record(before: currentSnapshot(), coalescingGroup: nil)
    } else {
      undoHistory.clear()
    }

    text = normalized
    let end = TextPosition(endOf: text)
    anchor = end
    caret = end
  }

  // MARK: - Clipboard

  /// Returns the selected text, or `nil` when the selection is empty.
  public func copy() -> String? {
    guard hasSelection else { return nil }
    return String(selectedText)
  }

  /// Removes and returns the selected text as a single undoable edit, or returns `nil` if empty.
  public mutating func cut() -> String? {
    guard hasSelection else { return nil }
    let copied = String(selectedText)
    preedit = nil
    preferredColumn = nil
    replaceSelection(withNormalized: "", coalescingGroup: nil)
    return copied
  }

  /// Pastes text over the current selection as a single atomic undo entry.
  ///
  /// In `.singleLine` mode, line breaks are normalized to spaces. In `.multiLine` mode,
  /// `\r\n` and `\r` are normalized to `\n`.
  public mutating func paste(_ pastedText: String) {
    preedit = nil
    preferredColumn = nil

    let normalized = Self.normalize(pastedText, for: mode)
    if normalized.isEmpty && !hasSelection {
      undoHistory.breakCoalescing()
      return
    }
    replaceSelection(withNormalized: normalized, coalescingGroup: nil)
  }

  // MARK: - IME Composition

  /// Updates the active IME preedit with a caret at `cursorScalarOffset` inside `text`.
  ///
  /// Preedit updates never modify committed text or push entries to `undoHistory`.
  /// Passing an empty `text` with `cursorScalarOffset == 0` ends the preedit without committing.
  public mutating func setPreedit(
    _ text: String,
    cursorScalarOffset: Int
  ) throws(TextPositionError) {
    let cursor = try TextPosition(ScalarOffset(cursorScalarOffset), in: text)
    guard !text.isEmpty else {
      self.preedit = nil
      return
    }
    self.preedit = Preedit(text: text, selection: TextRange(cursor, cursor))
  }

  /// Updates the active IME preedit with an optional selection range inside `text`.
  ///
  /// Preedit updates never modify committed text or push entries to `undoHistory`.
  public mutating func setPreedit(
    _ text: String,
    selection: TextRange?
  ) throws(TextPositionError) {
    guard !text.isEmpty else {
      self.preedit = nil
      return
    }
    if let selection {
      _ = try selection.text(in: text)
    }
    let end = TextPosition(endOf: text)
    self.preedit = Preedit(text: text, selection: selection ?? TextRange(end, end))
  }

  /// Commits composed IME text as a single atomic undo entry and clears the active preedit.
  public mutating func commitText(_ text: String) {
    preedit = nil
    preferredColumn = nil

    let normalized = Self.normalize(text, for: mode)
    guard !normalized.isEmpty else { return }
    replaceSelection(withNormalized: normalized, coalescingGroup: nil)
  }

  /// Discards any active IME preedit without altering committed text, selection, or undo history.
  public mutating func cancelPreedit() {
    preedit = nil
  }

  // MARK: - Input Method Surrounding Text

  /// The text around the caret and selection that an input method reads, cut to `maxUTF8Bytes` at character boundaries.
  public func surroundingText(
    maxUTF8Bytes: Int = TextInputSurroundingText.defaultMaxUTF8Bytes
  ) -> TextInputSurroundingText {
    TextInputSurroundingText.extract(
      from: text, anchor: anchor, caret: caret, maxUTF8Bytes: maxUTF8Bytes)
  }

  /// Deletes what an input method asks `zwp_text_input_v3.delete_surrounding_text` for: `beforeUTF8` bytes before the
  /// selection's start and `afterUTF8` bytes after its end, each cut outward to whole characters, as one atomic undo
  /// entry. An active preedit is discarded. The caret then stands where the deleted text began. Returns `false` when
  /// nothing was deleted: both counts are zero, or the text is empty.
  @discardableResult
  public mutating func deleteSurroundingText(beforeUTF8: Int, afterUTF8: Int) -> Bool {
    preedit = nil
    preferredColumn = nil
    let total = text.utf8.count
    let before = min(max(0, beforeUTF8), total)
    let after = min(max(0, afterUTF8), total)
    guard before != 0 || after != 0 else { return false }

    let rawStart = max(0, selection.start.utf8.value - before)
    let rawEnd = min(total, selection.end.utf8.value + after)
    let startIdx = text.caretStop(atOrBeforeUTF8: rawStart)
    let endIdx = text.caretStop(atOrAfterUTF8: rawEnd)
    guard startIdx < endIdx else { return false }

    let startByte = text.utf8.distance(from: text.utf8.startIndex, to: startIdx)
    undoHistory.record(before: currentSnapshot(), coalescingGroup: nil)
    text.replaceSubrange(startIdx..<endIdx, with: "")
    let landed = roundedUpCaretStop(position(atUTF8: startByte))
    anchor = landed
    caret = landed
    return true
  }

  // MARK: - Undo and Redo

  /// Reverts to the previous snapshot in `undoHistory`. Returns `true` if state changed.
  @discardableResult
  public mutating func undo() -> Bool {
    guard let previous = undoHistory.undo(current: currentSnapshot()) else {
      return false
    }
    restore(previous)
    return true
  }

  /// Re-applies the next snapshot in `undoHistory`. Returns `true` if state changed.
  @discardableResult
  public mutating func redo() -> Bool {
    guard let next = undoHistory.redo(current: currentSnapshot()) else {
      return false
    }
    restore(next)
    return true
  }

  /// Explicitly ends the active typing-run coalescing group.
  public mutating func breakUndoCoalescing() {
    undoHistory.breakCoalescing()
  }

  // MARK: - Private Editing Helpers

  private func currentSnapshot() -> TextEditSnapshot {
    TextEditSnapshot(text: text, anchor: anchor, caret: caret)
  }

  private mutating func restore(_ snapshot: TextEditSnapshot) {
    preedit = nil
    preferredColumn = nil
    text = snapshot.text
    anchor = snapshot.anchor
    caret = snapshot.caret
  }

  private mutating func replaceSelection(
    withNormalized inserted: String,
    coalescingGroup: UndoCoalescingGroup?
  ) {
    undoHistory.record(before: currentSnapshot(), coalescingGroup: coalescingGroup)

    let range = selection
    let startIdx = stringIndex(of: range.start, in: text)
    let endIdx = stringIndex(of: range.end, in: text)
    let rawDestination = TextPosition(endOf: inserted).shifted(by: range.start)
    text.replaceSubrange(startIdx..<endIdx, with: inserted)

    let landed = roundedUpCaretStop(rawDestination)
    anchor = landed
    caret = landed
  }

  private mutating func applyCaret(_ destination: TextPosition, extendingSelection: Bool) {
    caret = destination
    if !extendingSelection {
      anchor = destination
    }
  }

  private func stringIndex(of position: TextPosition, in source: String) -> String.Index {
    guard let resolved = try? position.index(in: source) else {
      fatalError("TextEditEngine invariant violated: position \(position) is not valid in text")
    }
    return resolved
  }

  private func roundedUpCaretStop(_ position: TextPosition) -> TextPosition {
    guard let stop = try? position.roundedUpToCaretStop(in: text) else {
      fatalError(
        "TextEditEngine invariant violated: position \(position) cannot round to caret stop")
    }
    return stop
  }

  /// The position at UTF-8 byte `byteOffset` of `text`, which a caller has made sure stands between two scalars.
  private func position(atUTF8 byteOffset: Int) -> TextPosition {
    guard let position = try? TextPosition(UTF8Offset(byteOffset), in: text) else {
      fatalError(
        "TextEditEngine invariant violated: UTF-8 byte \(byteOffset) does not stand between two scalars of the text"
      )
    }
    return position
  }

  private func previousCaretStop(from position: TextPosition) -> TextPosition {
    guard let stop = try? position.previousCaretStop(in: text) else {
      fatalError(
        "TextEditEngine invariant violated: position \(position) has no previous caret stop")
    }
    return stop
  }

  private func nextCaretStop(from position: TextPosition) -> TextPosition {
    guard let stop = try? position.nextCaretStop(in: text) else {
      fatalError("TextEditEngine invariant violated: position \(position) has no next caret stop")
    }
    return stop
  }

  // MARK: - Private Line and Vertical Navigation

  private enum VerticalDirection: Sendable {
    case up
    case down
  }

  private mutating func moveVertically(
    direction: VerticalDirection,
    extendingSelection: Bool
  ) {
    let origin: TextPosition
    if !extendingSelection && hasSelection {
      origin = (direction == .up) ? selection.start : selection.end
    } else {
      origin = caret
    }

    let originIdx = stringIndex(of: origin, in: text)
    let currentLineStart = lineStartIndex(for: originIdx)
    let currentLineEnd = lineEndIndex(for: currentLineStart)
    let targetColumn =
      preferredColumn ?? text.distance(from: currentLineStart, to: originIdx)

    switch direction {
    case .up:
      if currentLineStart == text.startIndex {
        preferredColumn = nil
        applyCaret(.start, extendingSelection: extendingSelection)
        return
      }
      preferredColumn = targetColumn
      let previousLineBreak = text.index(before: currentLineStart)
      let previousLineStart = lineStartIndex(for: previousLineBreak)
      let destinationIdx = indexOnLine(
        startingAt: previousLineStart,
        endingAt: previousLineBreak,
        column: targetColumn
      )
      applyCaret(TextPosition(destinationIdx, in: text), extendingSelection: extendingSelection)

    case .down:
      if currentLineEnd == text.endIndex {
        preferredColumn = nil
        applyCaret(TextPosition(endOf: text), extendingSelection: extendingSelection)
        return
      }
      preferredColumn = targetColumn
      let nextLineStart = text.index(after: currentLineEnd)
      let nextLineEnd = lineEndIndex(for: nextLineStart)
      let destinationIdx = indexOnLine(
        startingAt: nextLineStart,
        endingAt: nextLineEnd,
        column: targetColumn
      )
      applyCaret(TextPosition(destinationIdx, in: text), extendingSelection: extendingSelection)
    }
  }

  private func lineStartIndex(for index: String.Index) -> String.Index {
    var cursor = index
    while cursor > text.startIndex {
      let before = text.index(before: cursor)
      if text[before] == "\n" {
        return cursor
      }
      cursor = before
    }
    return text.startIndex
  }

  private func lineEndIndex(for index: String.Index) -> String.Index {
    var cursor = index
    while cursor < text.endIndex && text[cursor] != "\n" {
      cursor = text.index(after: cursor)
    }
    return cursor
  }

  private func lineStartPosition(for position: TextPosition) -> TextPosition {
    let idx = stringIndex(of: position, in: text)
    return TextPosition(lineStartIndex(for: idx), in: text)
  }

  private func lineEndPosition(for position: TextPosition) -> TextPosition {
    let idx = stringIndex(of: position, in: text)
    return TextPosition(lineEndIndex(for: idx), in: text)
  }

  private func indexOnLine(
    startingAt lineStart: String.Index,
    endingAt lineEnd: String.Index,
    column: Int
  ) -> String.Index {
    var cursor = lineStart
    var remaining = max(0, column)
    while remaining > 0 && cursor < lineEnd {
      cursor = text.index(after: cursor)
      remaining -= 1
    }
    return cursor
  }

  // MARK: - Private Word Segmentation

  private enum WordClass: Equatable, Sendable {
    case newline
    case whitespace
    case latinOrDigit
    case cjkIdeograph
    case hiragana
    case katakana
    case hangul
    case emoji
    case punctuation

    var isBlank: Bool {
      self == .whitespace || self == .newline
    }
  }

  private static func wordClass(of character: Character) -> WordClass {
    if character.isNewline { return .newline }
    if character.isWhitespace { return .whitespace }
    if character == "_" { return .latinOrDigit }
    if let firstScalar = character.unicodeScalars.first {
      let value = firstScalar.value
      if firstScalar.properties.isIdeographic { return .cjkIdeograph }
      if (0x3040...0x309F).contains(value) { return .hiragana }
      if (0x30A0...0x30FF).contains(value) || (0x31F0...0x31FF).contains(value)
        || (0xFF65...0xFF9F).contains(value)
      {
        return .katakana
      }
      if (0xAC00...0xD7AF).contains(value) || (0x1100...0x11FF).contains(value)
        || (0x3130...0x318F).contains(value)
      {
        return .hangul
      }
    }
    if character.isLetter || character.isNumber { return .latinOrDigit }
    let isEmojiCluster = character.unicodeScalars.contains { scalar in
      scalar.properties.isEmojiPresentation || (0x1F1E6...0x1F1FF).contains(scalar.value)
    }
    if isEmojiCluster { return .emoji }
    return .punctuation
  }

  private func previousWordBoundary(from position: TextPosition) -> TextPosition {
    var cursor = stringIndex(of: position, in: text)
    while cursor > text.startIndex {
      let before = text.index(before: cursor)
      guard Self.wordClass(of: text[before]).isBlank else {
        break
      }
      cursor = before
    }
    guard cursor > text.startIndex else { return .start }

    let targetClass = Self.wordClass(of: text[text.index(before: cursor)])
    while cursor > text.startIndex {
      let before = text.index(before: cursor)
      guard Self.wordClass(of: text[before]) == targetClass else {
        break
      }
      cursor = before
    }
    return TextPosition(cursor, in: text)
  }

  private func nextWordBoundary(from position: TextPosition) -> TextPosition {
    var cursor = stringIndex(of: position, in: text)
    while cursor < text.endIndex {
      guard Self.wordClass(of: text[cursor]).isBlank else {
        break
      }
      cursor = text.index(after: cursor)
    }
    guard cursor < text.endIndex else { return TextPosition(endOf: text) }

    let targetClass = Self.wordClass(of: text[cursor])
    while cursor < text.endIndex {
      guard Self.wordClass(of: text[cursor]) == targetClass else {
        break
      }
      cursor = text.index(after: cursor)
    }
    return TextPosition(cursor, in: text)
  }

  private func wordRange(around position: TextPosition) -> TextRange {
    let idx = stringIndex(of: position, in: text)
    let anchorIdx: String.Index
    if idx < text.endIndex && text[idx] != "\n" {
      anchorIdx = idx
    } else if idx > text.startIndex && text[text.index(before: idx)] != "\n" {
      anchorIdx = text.index(before: idx)
    } else {
      return TextRange(position, position)
    }

    let targetClass = Self.wordClass(of: text[anchorIdx])
    var startIdx = anchorIdx
    while startIdx > text.startIndex {
      let before = text.index(before: startIdx)
      guard Self.wordClass(of: text[before]) == targetClass else {
        break
      }
      startIdx = before
    }

    var endIdx = text.index(after: anchorIdx)
    while endIdx < text.endIndex {
      guard Self.wordClass(of: text[endIdx]) == targetClass else {
        break
      }
      endIdx = text.index(after: endIdx)
    }

    return TextRange(TextPosition(startIdx, in: text), TextPosition(endIdx, in: text))
  }

  private static func normalize(_ raw: String, for mode: TextEditMode) -> String {
    switch mode {
    case .singleLine:
      return String(raw.map { $0.isNewline ? " " : $0 })
    case .multiLine:
      return String(raw.map { $0.isNewline ? "\n" : $0 })
    }
  }
}
