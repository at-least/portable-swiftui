public import SwiftOneUI

public enum Key: Hashable, Sendable {
  case left
  case right
  case home
  case end
  case backspace
  case delete
  case enter
  case escape
  case a
  case c
  case v
  case x
}

public struct KeyModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  public static let shift = KeyModifiers(rawValue: 1)
  public static let control = KeyModifiers(rawValue: 2)
  public static let option = KeyModifiers(rawValue: 4)
  public static let command = KeyModifiers(rawValue: 8)
}

/// What happened to a window. Points are in the window, from its top left corner.
public enum WindowEvent: Hashable, Sendable {
  case keyDown(Key, KeyModifiers)
  /// Text that a key or an input method commits.
  case textCommitted(String)
  /// What an input method shows and has not committed; empty once it ends. `selection` is inside `text`, and nil where
  /// the input method gives none.
  case textComposing(String, selection: TextRange?)
  case pointerDown(Point)
  /// Moved with the button held down.
  case pointerDragged(Point)
  case pointerUp(Point)
  case focusChanged(Bool)
  /// The window's size or scale is another than before.
  case geometryChanged
  case closeRequested
}
