public import PortableSwiftUI

/// A key of `WindowEvent.keyDown` and `.keyUp`.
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
  case b
  case c
  case d
  case e
  case f
  case g
  case h
  case i
  case j
  case k
  case l
  case m
  case n
  case o
  case p
  case q
  case r
  case s
  case t
  case u
  case v
  case w
  case x
  case y
  case z
  case digit0
  case digit1
  case digit2
  case digit3
  case digit4
  case digit5
  case digit6
  case digit7
  case digit8
  case digit9

  /// The letters from `a` to `z`, in the order of their codes in ASCII, which Win32's virtual keys and X's keysyms share.
  static let letters: [Key] = [
    .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x,
    .y, .z,
  ]
  /// The digits from `0` to `9`, in that order.
  static let digits: [Key] = [
    .digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
  ]
}

public struct KeyModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  public static let shift = KeyModifiers(rawValue: 1 << 0)
  public static let control = KeyModifiers(rawValue: 1 << 1)
  public static let option = KeyModifiers(rawValue: 1 << 2)
  public static let command = KeyModifiers(rawValue: 1 << 3)
}

/// The modifier keys a window's keyboard has down, as they were last reported to the window, so that
/// `WindowEvent.modifiersChanged` goes out for a change alone: a key message repeated while a modifier is held down says
/// the same modifiers again and sends none.
public struct ModifierKeyTracker: Hashable, Sendable {
  /// What was last reported: `nil` at the start and after `forget()`, so that the next report is a change whatever it
  /// says.
  public private(set) var lastReported: KeyModifiers?

  public init() {}

  /// Reports `modifiers` as the keys down now, and returns them where they differ from the last report, else `nil`.
  public mutating func report(_ modifiers: KeyModifiers) -> KeyModifiers? {
    guard modifiers != lastReported else { return nil }
    lastReported = modifiers
    return modifiers
  }

  /// Forgets the last report, as when the keyboard leaves the window or the window is deactivated: which keys are down
  /// is unknown until the next report.
  public mutating func forget() {
    lastReported = nil
  }

  /// Forgets the last report, and returns the modifiers the window is to be told of as it loses the keyboard: none down
  /// where that report had some down, else `nil`.
  public mutating func release() -> KeyModifiers? {
    defer { forget() }
    guard let lastReported, !lastReported.isEmpty else { return nil }
    return []
  }
}

public enum PointerButton: Hashable, Sendable {
  case primary
  case secondary
  case middle
}

public enum CursorShape: Hashable, Sendable, CaseIterable {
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
  /// Over the divider of two columns.
  case columnResize
  /// Over the divider of two rows.
  case rowResize
  case crosshair

  /// The shape's value in `wp_cursor_shape_device_v1.shape`, which the protocol fixes. A plain number, so that both
  /// systems test it.
  var waylandShapeValue: UInt32 {
    switch self {
    case .default: 1
    case .pointer: 4
    case .crosshair: 8
    case .text: 9
    case .notAllowed: 15
    case .grab: 16
    case .grabbing: 17
    case .resizeE: 18
    case .resizeN: 19
    case .resizeNE: 20
    case .resizeNW: 21
    case .resizeS: 22
    case .resizeSE: 23
    case .resizeSW: 24
    case .resizeW: 25
    case .columnResize: 30
    case .rowResize: 31
    }
  }

  /// The identifier of the system cursor that `LoadCursorW` takes for the shape. Win32 has no open or closed hand, so
  /// `.grab` and `.grabbing` are the arrow.
  var win32ResourceID: UInt16 {
    switch self {
    case .default, .grab, .grabbing: 32512  // IDC_ARROW
    case .text: 32513  // IDC_IBEAM
    case .crosshair: 32515  // IDC_CROSS
    case .resizeNW, .resizeSE: 32642  // IDC_SIZENWSE
    case .resizeNE, .resizeSW: 32643  // IDC_SIZENESW
    case .resizeE, .resizeW, .columnResize: 32644  // IDC_SIZEWE
    case .resizeN, .resizeS, .rowResize: 32645  // IDC_SIZENS
    case .notAllowed: 32648  // IDC_NO
    case .pointer: 32649  // IDC_HAND
    }
  }
}

extension WindowChromeLayout {
  /// The shape the chrome shows at `point` in place of the one its window asked for; nil over the content.
  func chromeCursor(at point: PortableSwiftUI.Point) -> CursorShape? {
    if case .content = hitTest(point) { return nil }
    return cursor(at: point)
  }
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
  /// The modifier keys down changed: `modifiers` are the ones down now. It comes before the event of the key that
  /// changed them, once per change and not for a repeat of that key's message; and with none down when the keyboard
  /// leaves the window.
  case modifiersChanged(KeyModifiers)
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

/// The size a Wayland window takes back when a configure ends fullscreen without naming one: its size when a configure
/// made it fullscreen, whether the window or the compositor asked for that. A request keeps nothing, so one refused or
/// withdrawn before its configure leaves no size behind.
struct FullscreenReturnSize {
  private var kept: Size?

  /// The size of the window after a configure that finds it at `current` and names `named`, if it names a size.
  mutating func configure(
    current: Size, named: Size?, wasFullscreen: Bool, isFullscreen: Bool
  ) -> Size {
    if isFullscreen, !wasFullscreen { kept = current }
    let size = named ?? (wasFullscreen && !isFullscreen ? kept ?? current : current)
    if !isFullscreen { kept = nil }
    return size
  }
}
