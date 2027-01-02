public import PortableSwiftUI

/// Maps Win32 virtual key codes (`VK_*`) to `PortableSwiftUIPlatform.Key`.
public enum Win32KeyMapping: Sendable {
  public static let vkBack: UInt32 = 0x08
  public static let vkTab: UInt32 = 0x09
  public static let vkReturn: UInt32 = 0x0D
  public static let vkEscape: UInt32 = 0x1B
  public static let vkSpace: UInt32 = 0x20
  public static let vkPrior: UInt32 = 0x21
  public static let vkNext: UInt32 = 0x22
  public static let vkEnd: UInt32 = 0x23
  public static let vkHome: UInt32 = 0x24
  public static let vkLeft: UInt32 = 0x25
  public static let vkUp: UInt32 = 0x26
  public static let vkRight: UInt32 = 0x27
  public static let vkDown: UInt32 = 0x28
  public static let vkDelete: UInt32 = 0x2E
  /// `0` to `9` of the row above the letters, `VK_0` to `VK_9`; the number pad's have codes of their own.
  public static let vk0: UInt32 = 0x30
  public static let vk9: UInt32 = 0x39
  public static let vkA: UInt32 = 0x41
  public static let vkC: UInt32 = 0x43
  public static let vkV: UInt32 = 0x56
  public static let vkX: UInt32 = 0x58
  public static let vkZ: UInt32 = 0x5A

  public static func key(forVirtualKey virtualKey: UInt32) -> Key? {
    switch virtualKey {
    case vkLeft: .left
    case vkRight: .right
    case vkUp: .up
    case vkDown: .down
    case vkHome: .home
    case vkEnd: .end
    case vkPrior: .pageUp
    case vkNext: .pageDown
    case vkBack: .backspace
    case vkDelete: .delete
    case vkReturn: .enter
    case vkEscape: .escape
    case vkTab: .tab
    case vkSpace: .space
    case vk0...vk9: Key.digits[Int(virtualKey - vk0)]
    case vkA...vkZ: Key.letters[Int(virtualKey - vkA)]
    default: nil
    }
  }
}

/// Maps `WindowChromeLayout` hit-testing in logical points to Win32 `WM_NCHITTEST` codes.
public enum Win32HitTestMapping: Sendable {
  public static let htClient: Int32 = 1
  public static let htCaption: Int32 = 2
  public static let htLeft: Int32 = 10
  public static let htRight: Int32 = 11
  public static let htTop: Int32 = 12
  public static let htTopLeft: Int32 = 13
  public static let htTopRight: Int32 = 14
  public static let htBottom: Int32 = 15
  public static let htBottomLeft: Int32 = 16
  public static let htBottomRight: Int32 = 17

  public static func hitTestCode(at point: Point, in layout: WindowChromeLayout) -> Int32 {
    switch layout.hitTest(point) {
    case .resize(let edge):
      switch edge {
      case .left: htLeft
      case .right: htRight
      case .top: htTop
      case .topLeft: htTopLeft
      case .topRight: htTopRight
      case .bottom: htBottom
      case .bottomLeft: htBottomLeft
      case .bottomRight: htBottomRight
      }
    case .trafficLight:
      // Return HTCLIENT so close, minimize, and zoom clicks arrive as client mouse events.
      htClient
    case .titlebar:
      htCaption
    case .content:
      htClient
    }
  }

  public static func hitTestCode(at point: Point, windowSize: Size, state: WindowChromeState)
    -> Int32
  {
    hitTestCode(at: point, in: WindowChromeLayout(windowSize: windowSize, state: state))
  }
}

/// Stateful UTF-16 `WM_CHAR` code-unit assembler that combines surrogate pairs and discards orphaned surrogates.
public struct Win32SurrogateAssembler: Hashable, Sendable {
  private var pendingHighSurrogate: UInt16?

  public init() {}

  public var hasPendingHighSurrogate: Bool {
    pendingHighSurrogate != nil
  }

  /// Feeds one UTF-16 code unit from `WM_CHAR` and returns the decoded scalar string once complete.
  public mutating func feed(_ codeUnit: UInt16) -> String? {
    if (0xD800...0xDBFF).contains(codeUnit) {
      pendingHighSurrogate = codeUnit
      return nil
    }
    if (0xDC00...0xDFFF).contains(codeUnit) {
      guard let high = pendingHighSurrogate else {
        return nil
      }
      pendingHighSurrogate = nil
      let scalarValue = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(codeUnit) - 0xDC00)
      guard let scalar = UnicodeScalar(scalarValue) else {
        return nil
      }
      return String(scalar)
    }
    pendingHighSurrogate = nil
    guard let scalar = UnicodeScalar(codeUnit) else {
      return nil
    }
    return String(scalar)
  }

  public mutating func reset() {
    pendingHighSurrogate = nil
  }
}

/// What `Window` and the Win32 message loop compute for IMM32 from values of `PortableSwiftUI`, in pure Swift, so that both
/// systems test them.
public enum Win32ImeMapping: Sendable {
  /// `ISC_SHOWUICOMPOSITIONWINDOW`: the `WM_IME_SETCONTEXT` flag that asks the system to draw its own composition
  /// window over the preedit the field draws itself.
  public static let iscShowUICompositionWindow: Int64 = 0x8000_0000

  /// `WM_IME_SETCONTEXT`'s `lParam` without the flag that shows the system's composition window; every other bit, the
  /// ones that say which parts of the UI the context shows, stays as it was.
  public static func strippedSetContextLParam(_ lParam: Int64) -> Int64 {
    lParam & ~iscShowUICompositionWindow
  }

  /// The caret rectangle in surface points, scaled to the window's pixels, as the `RECT` (left, top, right, bottom) that
  /// `CFS_EXCLUDE` keeps the candidate window out of. A caret of no width or height, or beyond a quarter of the pixels
  /// per point, still gives a rectangle of at least one pixel, so the candidate window has a place to stand.
  public static func candidateExcludeRect(
    caretInSurface: Rect, scale: Double
  ) -> (left: Int32, top: Int32, right: Int32, bottom: Int32) {
    let pixelsPerPoint = max(scale, 0.25)
    let left = Int32((caretInSurface.x * pixelsPerPoint).rounded())
    let top = Int32((caretInSurface.y * pixelsPerPoint).rounded())
    let width = max(1, Int32((caretInSurface.width * pixelsPerPoint).rounded()))
    let height = max(1, Int32((caretInSurface.height * pixelsPerPoint).rounded()))
    return (left: left, top: top, right: left + width, bottom: top + height)
  }

  /// `ATTR_TARGET_CONVERTED`: a character the input method is converting, as the one a candidate list picks for.
  static let attrTargetConverted: UInt8 = 0x01
  /// `ATTR_TARGET_NOTCONVERTED`: a character the input method is converting, before its reading is chosen.
  static let attrTargetNotConverted: UInt8 = 0x03

  /// The range of the composition `text` that the input method is converting: the first run of `attributes`, one byte
  /// per UTF-16 code unit of `text`, whose byte is `ATTR_TARGET_CONVERTED` or `ATTR_TARGET_NOTCONVERTED`. Its ends are
  /// clamped to `text` and rounded up to the end of the character they fall inside. With no such run, the collapsed
  /// caret at UTF-16 code unit `utf16Cursor`, when it is given and not negative; otherwise `nil`.
  public static func compositionSelection(
    attributes: [UInt8], utf16Cursor: Int32?, in text: String
  ) -> TextRange? {
    let unitCount = text.utf16.count
    var runStart: Int?
    var runEnd: Int?
    for (offset, attribute) in attributes.enumerated() where offset < unitCount {
      guard attribute == attrTargetConverted || attribute == attrTargetNotConverted else {
        if runStart != nil { break }
        continue
      }
      if runStart == nil { runStart = offset }
      runEnd = offset + 1
    }
    if let runStart, let runEnd,
      let start = position(utf16Offset: runStart, in: text),
      let end = position(utf16Offset: runEnd, in: text)
    {
      return TextRange(start, end)
    }
    guard let utf16Cursor, utf16Cursor >= 0,
      let caret = position(utf16Offset: Int(utf16Cursor), in: text)
    else {
      return nil
    }
    return TextRange(caret, caret)
  }

  /// The place in `text` at UTF-16 code unit `offset`, clamped to its end: the end of the character that the place
  /// falls inside, so that a surrogate pair or a combining sequence is never cut. `nil` when `offset` is negative.
  private static func position(utf16Offset offset: Int, in text: String) -> TextPosition? {
    guard offset >= 0 else { return nil }
    let unitCount = text.utf16.count
    let place = try? TextPosition(UTF16Offset(min(offset, unitCount)), in: text)
    let scalarAligned: TextPosition
    if let place {
      scalarAligned = place
    } else if offset < unitCount,
      let next = try? TextPosition(UTF16Offset(offset + 1), in: text)
    {
      // Inside a surrogate pair: its end.
      scalarAligned = next
    } else {
      scalarAligned = TextPosition(endOf: text)
    }
    return (try? scalarAligned.roundedUpToCaretStop(in: text)) ?? scalarAligned
  }
}
