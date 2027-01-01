/// What a text input is for. An input method reads it to choose its keyboard, its prediction and whether it may learn
/// what was typed: a password is never learned and never shown.
public enum TextInputPurpose: Hashable, Sendable {
  case normal
  case search
  case password
}

/// The text around the caret that an input method reads to predict and to replace: what Wayland's
/// `zwp_text_input_v3.set_surrounding_text` and Windows IMM32's surroundings take, counted in UTF-8 bytes.
public struct TextInputSurroundingText: Hashable, Sendable {
  /// The most UTF-8 bytes of surrounding text that `zwp_text_input_v3` lets a client send.
  public static let defaultMaxUTF8Bytes = 4000

  /// The text sent, at most `maxUTF8Bytes` long, cut at character boundaries.
  public var text: String
  /// Where the caret is in `text`, in UTF-8 bytes from its start. It may be inside a character, as an input method's
  /// caret can be.
  public var cursorUTF8: Int
  /// Where the selection's fixed end is in `text`, in UTF-8 bytes from its start.
  public var anchorUTF8: Int

  public init(text: String, cursorUTF8: Int, anchorUTF8: Int) {
    self.text = text
    self.cursorUTF8 = cursorUTF8
    self.anchorUTF8 = anchorUTF8
  }

  /// The surrounding text of `fullText` for a caret at `caret` and a selection anchored at `anchor`, both positions of
  /// `fullText`. The whole text goes when it fits in `maxUTF8Bytes`; otherwise a window of at most `maxUTF8Bytes` around
  /// the caret goes, grown a character at a time to each side in turn and never cutting a character. `cursorUTF8` and
  /// `anchorUTF8` then count from the window's start, and `anchorUTF8` stops at the window's end when the anchor lies
  /// beyond it. The result's `text` is never longer than `max(0, maxUTF8Bytes)`, and both offsets are from 0 to its
  /// length: a character wider than the budget, or none at all, gives an empty text.
  public static func extract(
    from fullText: String,
    anchor: TextPosition,
    caret: TextPosition,
    maxUTF8Bytes: Int = defaultMaxUTF8Bytes
  ) -> TextInputSurroundingText {
    let budget = max(0, maxUTF8Bytes)
    let total = fullText.utf8.count
    let caretByte = min(max(0, caret.utf8.value), total)
    let anchorByte = min(max(0, anchor.utf8.value), total)
    guard total > budget else {
      return TextInputSurroundingText(text: fullText, cursorUTF8: caretByte, anchorUTF8: anchorByte)
    }

    // The window begins as the character holding the caret, or as nothing when the caret stands on a boundary.
    var start: String.Index
    var end: String.Index
    if caretByte == total {
      start = fullText.caretStop(atOrBeforeUTF8: total - 1)
      end = fullText.endIndex
    } else {
      start = fullText.caretStop(atOrBeforeUTF8: caretByte)
      end = fullText.caretStop(atOrAfterUTF8: caretByte)
    }
    var startByte = fullText.utf8.distance(from: fullText.utf8.startIndex, to: start)
    var endByte = fullText.utf8.distance(from: fullText.utf8.startIndex, to: end)
    guard endByte - startByte <= budget else {
      return TextInputSurroundingText(text: "", cursorUTF8: 0, anchorUTF8: 0)
    }

    // A side that reached its end of the text, or whose next character would not fit, grows no more: the window only
    // grows, so that side fails again until the other stops too.
    while true {
      var grew = false
      if end < fullText.endIndex {
        let next = fullText.index(after: end)
        let nextByte = fullText.utf8.distance(from: fullText.utf8.startIndex, to: next)
        if nextByte - startByte <= budget {
          end = next
          endByte = nextByte
          grew = true
        }
      }
      if start > fullText.startIndex {
        let previous = fullText.index(before: start)
        let previousByte = fullText.utf8.distance(from: fullText.utf8.startIndex, to: previous)
        if endByte - previousByte <= budget {
          start = previous
          startByte = previousByte
          grew = true
        }
      }
      if !grew { break }
    }

    let windowBytes = endByte - startByte
    return TextInputSurroundingText(
      text: String(fullText[start..<end]),
      cursorUTF8: caretByte - startByte,
      anchorUTF8: min(max(anchorByte - startByte, 0), windowBytes))
  }
}

/// What one focused text input asks of the platform's input method, read by `ViewGraph.activeTextInputSession(for:)`
/// and handed to `Window` by `ViewWindowHost`.
public struct TextInputSession: Hashable, Sendable {
  /// The primitive the session is for, so that a session moved to another field is told apart from one whose caret
  /// moved.
  public var focusID: InteractionID
  /// Where the caret is, in surface content coordinates.
  public var caretRect: Rect
  public var purpose: TextInputPurpose
  /// `nil` when the field gives none, as a password field does.
  public var surroundingText: TextInputSurroundingText?
  /// Counts the times the field ended the input method's composition itself, by a key or a pointer press: a change
  /// tells the platform to reset the input method.
  public var resetToken: UInt64

  public init(
    focusID: InteractionID,
    caretRect: Rect,
    purpose: TextInputPurpose = .normal,
    surroundingText: TextInputSurroundingText? = nil,
    resetToken: UInt64 = 0
  ) {
    self.focusID = focusID
    self.caretRect = caretRect
    self.purpose = purpose
    self.surroundingText = surroundingText
    self.resetToken = resetToken
  }
}
