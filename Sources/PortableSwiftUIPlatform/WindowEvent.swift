public import PortableSwiftUI

public enum Key: Hashable, Sendable {
  case left
  case right
  case up
  case down
  case home
  case end
  case pageUp
  case pageDown
  case backspace
  case delete
  case enter
  case escape
  case tab
  case space
  case a
  case c
  case v
  case x
  case z
}

public struct KeyModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  public static let shift = KeyModifiers(rawValue: 1 << 0)
  public static let control = KeyModifiers(rawValue: 1 << 1)
  public static let option = KeyModifiers(rawValue: 1 << 2)
  public static let command = KeyModifiers(rawValue: 1 << 3)
}

public enum PointerButton: Hashable, Sendable {
  case primary
  case secondary
  case middle
}

public enum CursorShape: Hashable, Sendable {
  case `default`
  case text
  case pointer
  case grab
  case grabbing
  case resizeN
  case resizeS
  case resizeE
  case resizeW
  case resizeNE
  case resizeNW
  case resizeSE
  case resizeSW
  case notAllowed
}

public enum WindowResizeEdge: Hashable, Sendable, CaseIterable {
  case top
  case bottom
  case left
  case right
  case topLeft
  case topRight
  case bottomLeft
  case bottomRight

  public var cursorShape: CursorShape {
    switch self {
    case .top: .resizeN
    case .bottom: .resizeS
    case .left: .resizeW
    case .right: .resizeE
    case .topLeft: .resizeNW
    case .topRight: .resizeNE
    case .bottomLeft: .resizeSW
    case .bottomRight: .resizeSE
    }
  }
}

/// What happened to a window. Points are in logical points from the window's top-left corner.
public enum WindowEvent: Hashable, Sendable {
  case keyDown(Key, KeyModifiers)
  case keyUp(Key, KeyModifiers)
  /// Text that a key or an input method commits.
  case textCommitted(String)
  /// What an input method shows and has not committed; empty once it ends. `selection` is inside `text`, and nil where
  /// the input method gives none.
  case textComposing(String, selection: TextRange?)
  /// An input method asks to delete `beforeUTF8` bytes of committed text before the selection and `afterUTF8` after
  /// it, in place of what it is about to commit.
  case textDeleteSurrounding(beforeUTF8: Int, afterUTF8: Int)
  case pointerMoved(Point)
  case pointerDown(Point, button: PointerButton, clickCount: Int)
  /// Moved with the primary button held down.
  case pointerDragged(Point)
  case pointerUp(Point, button: PointerButton)
  case pointerExited
  case scroll(deltaX: Double, deltaY: Double, at: Point)
  case focusChanged(Bool)
  /// The window's size or scale changed.
  case geometryChanged
  /// Client-side decoration state changed (focus, maximized, fullscreen, resizing, suspended, hover).
  case chromeChanged(WindowChromeState)
  case closeRequested
}
