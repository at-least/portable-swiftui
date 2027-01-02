/// A count of UTF-8 bytes from the start of a text.
public struct UTF8Offset: Hashable, Comparable, Sendable {
  public var value: Int
  public init(_ value: Int) { self.value = value }
  public static func < (a: UTF8Offset, b: UTF8Offset) -> Bool { a.value < b.value }
}

/// A count of UTF-16 code units from the start of a text: what Impeller's paragraphs count in.
public struct UTF16Offset: Hashable, Comparable, Sendable {
  public var value: Int
  public init(_ value: Int) { self.value = value }
  public static func < (a: UTF16Offset, b: UTF16Offset) -> Bool { a.value < b.value }
}

/// A count of Unicode scalars from the start of a text: what SDL counts an input method's selection in.
public struct ScalarOffset: Hashable, Comparable, Sendable {
  public var value: Int
  public init(_ value: Int) { self.value = value }
  public static func < (a: ScalarOffset, b: ScalarOffset) -> Bool { a.value < b.value }
}

public enum TextPositionError: Error, Equatable, Sendable, CustomStringConvertible {
  /// `unit` is "UTF-8 byte", "UTF-16 code unit" or "Unicode scalar"; `count` is how many of them the text has.
  case outsideText(offset: Int, unit: String, count: Int)
  case insideScalar(offset: Int, unit: String)

  public var description: String {
    switch self {
    case .outsideText(let offset, let unit, let count):
      "\(unit) offset \(offset) is outside the text, which has \(count); an offset is from 0 to \(count)"
    case .insideScalar(let offset, let unit):
      "\(unit) offset \(offset) is inside a character's encoding; an offset stands between two Unicode scalars"
    }
  }
}

/// A place between two Unicode scalars of one text, known in every unit that a neighbour of PortableSwiftUI counts in. An
/// offset of another module becomes a position where it comes in, together with its text, and only positions go on
/// from there.
///
/// It may be inside a grapheme cluster, as an input method's caret can be. A place where a user's caret may rest is given
/// by `isCaretStop(in:)`.
public struct TextPosition: Hashable, Comparable, Sendable {
  public let utf8: UTF8Offset
  public let utf16: UTF16Offset
  public let scalar: ScalarOffset

  public static let start = TextPosition(utf8: 0, utf16: 0, scalar: 0)

  private init(utf8: Int, utf16: Int, scalar: Int) {
    self.utf8 = UTF8Offset(utf8)
    self.utf16 = UTF16Offset(utf16)
    self.scalar = ScalarOffset(scalar)
  }

  /// The end of the text.
  public init(endOf text: some StringProtocol) {
    self.init(utf8: text.utf8.count, utf16: text.utf16.count, scalar: text.unicodeScalars.count)
  }

  public init(_ offset: UTF8Offset, in text: String) throws(TextPositionError) {
    let units = text.utf8
    try self.init(
      units.index(units.startIndex, offsetBy: max(0, offset.value), limitedBy: units.endIndex),
      in: text,
      offset: offset.value, unit: "UTF-8 byte", count: units.count)
  }

  public init(_ offset: UTF16Offset, in text: String) throws(TextPositionError) {
    let units = text.utf16
    try self.init(
      units.index(units.startIndex, offsetBy: max(0, offset.value), limitedBy: units.endIndex),
      in: text,
      offset: offset.value, unit: "UTF-16 code unit", count: units.count)
  }

  public init(_ offset: ScalarOffset, in text: String) throws(TextPositionError) {
    let units = text.unicodeScalars
    try self.init(
      units.index(units.startIndex, offsetBy: max(0, offset.value), limitedBy: units.endIndex),
      in: text,
      offset: offset.value, unit: "Unicode scalar", count: units.count)
  }

  /// `index` has to be an index of `text` itself.
  public init(_ index: String.Index, in text: String) {
    self.init(endOf: text[..<index])
  }

  private init(
    _ index: String.Index?, in text: String, offset: Int, unit: String, count: Int
  ) throws(TextPositionError) {
    guard offset >= 0, let index else {
      throw .outsideText(offset: offset, unit: unit, count: count)
    }
    guard let index = String.Index(index, within: text.unicodeScalars) else {
      throw .insideScalar(offset: offset, unit: unit)
    }
    self.init(index, in: text)
  }

  public static func < (a: TextPosition, b: TextPosition) -> Bool { a.utf8 < b.utf8 }

  /// The place in `text`, which has to be the text that the position was made for.
  public func index(in text: String) throws(TextPositionError) -> String.Index {
    let count = text.unicodeScalars.count
    guard
      let index = text.utf8.index(text.startIndex, offsetBy: utf8.value, limitedBy: text.endIndex)
    else { throw .outsideText(offset: scalar.value, unit: "Unicode scalar", count: count) }
    guard let aligned = String.Index(index, within: text.unicodeScalars) else {
      throw .insideScalar(offset: utf8.value, unit: "UTF-8 byte")
    }
    return aligned
  }

  /// The same place once `prefix` stands before the text. Joining two texts can join their characters, never their
  /// scalars, so the offsets add up.
  public func shifted(by prefix: TextPosition) -> TextPosition {
    TextPosition(
      utf8: utf8.value + prefix.utf8.value, utf16: utf16.value + prefix.utf16.value,
      scalar: scalar.value + prefix.scalar.value)
  }

  /// Whether a user's caret may rest here: between two grapheme clusters, or at an end.
  public func isCaretStop(in text: String) throws(TextPositionError) -> Bool {
    let index = try index(in: text)
    return String.Index(index, within: text) != nil
  }

  /// This place, or the end of the grapheme cluster that it is inside of.
  public func roundedUpToCaretStop(in text: String) throws(TextPositionError) -> TextPosition {
    let index = try index(in: text)
    guard String.Index(index, within: text) == nil else { return self }
    // `index(after:)` begins from the cluster that the index is inside of.
    return TextPosition(text.index(after: index), in: text)
  }

  /// The next caret stop, or the end.
  public func nextCaretStop(in text: String) throws(TextPositionError) -> TextPosition {
    let rounded = try roundedUpToCaretStop(in: text)
    guard rounded == self else { return rounded }
    let index = try index(in: text)
    return index == text.endIndex ? self : TextPosition(text.index(after: index), in: text)
  }

  /// The caret stop before this place, or the start.
  public func previousCaretStop(in text: String) throws(TextPositionError) -> TextPosition {
    let index = try roundedUpToCaretStop(in: text).index(in: text)
    return index == text.startIndex ? self : TextPosition(text.index(before: index), in: text)
  }
}

extension String {
  /// The caret stop at or before UTF-8 byte `byteOffset`, which is from 0 to `utf8.count`: the start of the character
  /// that holds the byte, or the boundary at it.
  func caretStop(atOrBeforeUTF8 byteOffset: Int) -> String.Index {
    guard byteOffset >= 0, byteOffset <= utf8.count else {
      fatalError(
        "PortableSwiftUI: UTF-8 byte offset \(byteOffset) is outside the text, which has \(utf8.count)"
      )
    }
    var index = scalarBoundary(atOrBeforeUTF8: byteOffset)
    while String.Index(index, within: self) == nil {
      index = unicodeScalars.index(before: index)
    }
    return index
  }

  /// The caret stop at or after UTF-8 byte `byteOffset`, which is from 0 to `utf8.count`: the end of the character that
  /// holds the byte, or the boundary at it.
  func caretStop(atOrAfterUTF8 byteOffset: Int) -> String.Index {
    guard byteOffset >= 0, byteOffset <= utf8.count else {
      fatalError(
        "PortableSwiftUI: UTF-8 byte offset \(byteOffset) is outside the text, which has \(utf8.count)"
      )
    }
    var index = scalarBoundary(atOrAfterUTF8: byteOffset)
    while String.Index(index, within: self) == nil {
      index = unicodeScalars.index(after: index)
    }
    return index
  }

  /// The boundary between two scalars at or before the byte: the first byte of the scalar that holds the byte, when the
  /// byte is inside its encoding. A `String.Index` of the UTF-8 view moves by bytes, so it is the one stepped backward.
  private func scalarBoundary(atOrBeforeUTF8 byteOffset: Int) -> String.Index {
    var index = utf8.index(utf8.startIndex, offsetBy: byteOffset)
    while String.Index(index, within: unicodeScalars) == nil {
      index = utf8.index(before: index)
    }
    return index
  }

  /// The boundary between two scalars at or after the byte: the first byte after the scalar that holds the byte, when
  /// the byte is inside its encoding.
  private func scalarBoundary(atOrAfterUTF8 byteOffset: Int) -> String.Index {
    var index = utf8.index(utf8.startIndex, offsetBy: byteOffset)
    while String.Index(index, within: unicodeScalars) == nil {
      index = utf8.index(after: index)
    }
    return index
  }
}

/// What stands between two positions of one text.
public struct TextRange: Hashable, Sendable {
  public let start: TextPosition
  public let end: TextPosition

  /// The two in either order.
  public init(_ one: TextPosition, _ other: TextPosition) {
    start = min(one, other)
    end = max(one, other)
  }

  public var isEmpty: Bool { start == end }

  public func text(in text: String) throws(TextPositionError) -> Substring {
    let (from, to) = (try start.index(in: text), try end.index(in: text))
    return text[from..<to]
  }

  public func shifted(by prefix: TextPosition) -> TextRange {
    TextRange(start.shifted(by: prefix), end.shifted(by: prefix))
  }
}
