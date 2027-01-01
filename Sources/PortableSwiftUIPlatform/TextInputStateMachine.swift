public import PortableSwiftUI

/// Double-buffered `zwp_text_input_v3` protocol state machine.
///
/// Buffers `preedit_string`, `commit_string`, and `delete_surrounding_text` events until `done(serial)` arrives, then
/// emits clean `WindowEvent`s in protocol order using `PortableSwiftUI.TextPosition` (converting UTF-8 byte offsets from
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
  /// The purpose and the surrounding text of the last committed state, kept so that `enter` can send them again.
  public private(set) var lastPurpose: TextInputPurpose = .normal
  public private(set) var lastSurroundingText: TextInputSurroundingText?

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

  /// Leaving focus clears any active preedit and resets pending state per `zwp_text_input_v3.leave`. The enabled state
  /// stays, so that the next `enter` sends it again.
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

  /// Records a `commit` request: the compositor answers with that count as the serial. `cursorRectangle`, `purpose` and
  /// `surroundingText` are the state sent with it; `purpose` and `surroundingText` are left as they were when `nil`,
  /// and `surroundingText` of `.some(nil)` is a state that sends none, as for a password.
  public mutating func recordCommitRequest(
    cursorRectangle: Rect?,
    purpose: TextInputPurpose? = nil,
    surroundingText: TextInputSurroundingText?? = nil
  ) {
    if let cursorRectangle {
      self.cursorRectangle = cursorRectangle
    }
    if let purpose {
      lastPurpose = purpose
    }
    if let surroundingText {
      lastSurroundingText = surroundingText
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

  /// Applies the double-buffered batch atomically on `zwp_text_input_v3.done(serial)` in the protocol's order:
  /// 1. Emit `delete_surrounding_text` before the commit, but only when `serial` is the count of commits sent: the
  ///    input method saw the text of that state and no later one, where a stale deletion could remove other text.
  /// 2. Replace existing preedit if cleared or before committing.
  /// 3. Emit `commit_string` if present.
  /// 4. Emit new `preedit_string` (or empty preedit if previously active and cleared).
  ///
  /// What the user typed, the commit and the preedit, is applied whatever the serial says.
  public mutating func done(serial: UInt32) -> [WindowEvent] {
    var events: [WindowEvent] = []

    if pendingDeleteBefore > 0 || pendingDeleteAfter > 0 {
      if serial == commitCount {
        events.append(
          .textDeleteSurrounding(
            beforeUTF8: Int(pendingDeleteBefore), afterUTF8: Int(pendingDeleteAfter)))
      } else {
        printNote(
          "ignoring stale delete_surrounding_text (serial \(serial) != commitCount \(commitCount))")
      }
    }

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
