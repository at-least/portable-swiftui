public import SwiftOneUI

/// Double-buffered `zwp_text_input_v3` protocol state machine.
///
/// Buffers `preedit_string`, `commit_string`, and `delete_surrounding_text` events until `done(serial)` arrives, then
/// emits clean `WindowEvent`s in protocol order using `SwiftOneUI.TextPosition` (converting UTF-8 byte offsets from
/// Wayland's protocol into `TextPosition` / `TextRange`).
public struct TextInputStateMachine: Hashable, Sendable {
  public struct PendingPreedit: Hashable, Sendable {
    public let text: String
    /// UTF-8 byte offsets inside `text` (`-1` when the input method hides the cursor).
    public let cursorBegin: Int32
    public let cursorEnd: Int32

    public init(text: String, cursorBegin: Int32, cursorEnd: Int32) {
      self.text = text
      self.cursorBegin = cursorBegin
      self.cursorEnd = cursorEnd
    }
  }

  public private(set) var isFocused = false
  public private(set) var isEnabled = false
  public private(set) var commitCount: UInt32 = 0
  public private(set) var hasActivePreedit = false
  public private(set) var cursorRectangle: Rect?

  private var pendingPreedit: PendingPreedit?
  private var hasPendingPreedit = false
  private var pendingCommit: String?
  private var pendingDeleteBefore: UInt32 = 0
  private var pendingDeleteAfter: UInt32 = 0

  public init() {}

  public mutating func enter() {
    isFocused = true
    clearPending()
  }

  /// Leaving focus clears any active preedit and resets pending state per `zwp_text_input_v3.leave`.
  public mutating func leave() -> [WindowEvent] {
    isFocused = false
    clearPending()
    if hasActivePreedit {
      hasActivePreedit = false
      return [.textComposing("", selection: nil)]
    }
    return []
  }

  public mutating func setEnabled(_ enabled: Bool) {
    isEnabled = enabled
    if !enabled {
      hasActivePreedit = false
      clearPending()
    }
  }

  public mutating func recordCommitRequest(cursorRectangle: Rect?) {
    if let cursorRectangle {
      self.cursorRectangle = cursorRectangle
    }
    commitCount &+= 1
  }

  public mutating func receivePreedit(text: String?, cursorBegin: Int32, cursorEnd: Int32) {
    hasPendingPreedit = true
    if let text, !text.isEmpty {
      pendingPreedit = PendingPreedit(text: text, cursorBegin: cursorBegin, cursorEnd: cursorEnd)
    } else {
      pendingPreedit = nil
    }
  }

  public mutating func receiveCommit(text: String?) {
    pendingCommit = text
  }

  public mutating func receiveDeleteSurroundingText(before: UInt32, after: UInt32) {
    pendingDeleteBefore = before
    pendingDeleteAfter = after
  }

  /// Applies the double-buffered batch atomically on `zwp_text_input_v3.done(serial)` in protocol order:
  /// 1. Replace existing preedit if cleared or before committing.
  /// 2. Emit `commit_string` if present.
  /// 3. Emit new `preedit_string` (or empty preedit if previously active and cleared).
  public mutating func done(serial: UInt32) -> [WindowEvent] {
    _ = serial
    var events: [WindowEvent] = []

    if let committed = pendingCommit, !committed.isEmpty {
      if hasActivePreedit {
        hasActivePreedit = false
      }
      events.append(.textCommitted(committed))
    }

    if let preedit = pendingPreedit {
      let selection = Self.selectionRange(
        cursorBegin: preedit.cursorBegin, cursorEnd: preedit.cursorEnd, in: preedit.text)
      hasActivePreedit = true
      events.append(.textComposing(preedit.text, selection: selection))
    } else if hasActivePreedit && (hasPendingPreedit || pendingCommit == nil) {
      // Per zwp_text_input_v3: absent preedit_string in a done batch resets active preedit to empty.
      hasActivePreedit = false
      events.append(.textComposing("", selection: nil))
    }

    clearPending()
    return events
  }

  private mutating func clearPending() {
    pendingPreedit = nil
    hasPendingPreedit = false
    pendingCommit = nil
    pendingDeleteBefore = 0
    pendingDeleteAfter = 0
  }

  /// Converts Wayland `zwp_text_input_v3` UTF-8 byte offsets into a `TextRange`.
  public static func selectionRange(cursorBegin: Int32, cursorEnd: Int32, in text: String)
    -> TextRange?
  {
    guard cursorBegin >= 0, cursorEnd >= 0 else { return nil }
    do {
      let start = try TextPosition(UTF8Offset(Int(cursorBegin)), in: text)
      let end = try TextPosition(UTF8Offset(Int(cursorEnd)), in: text)
      return TextRange(start, end)
    } catch {
      printNote("ignoring invalid text-input-v3 preedit cursor offsets: \(error)")
      return nil
    }
  }
}
