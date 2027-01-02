public struct Point: Hashable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

public struct Size: Hashable, Sendable {
  public var width: Double
  public var height: Double

  public init(width: Double, height: Double) {
    self.width = width
    self.height = height
  }
}

/// Whole pixels of the screen, of which a point has one or more.
public struct PixelSize: Hashable, Sendable {
  public var width: Int
  public var height: Int

  public init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }
}

extension Size {
  /// The size in whole pixels at `scale` pixels a point, each edge to the nearest pixel: the one rule of a window's
  /// backing image on Wayland (`wp_fractional_scale_v1`) and of a frame drawn with no window, so that both draw a
  /// logical size to as many pixels.
  public func pixels(_ scale: Double) -> PixelSize {
    PixelSize(
      width: max(0, Int((width * scale).rounded())),
      height: max(0, Int((height * scale).rounded())))
  }
}

/// In points, y growing downwards.
public struct Rect: Hashable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public var maxX: Double { x + width }
  public var maxY: Double { y + height }
  public var size: Size { Size(width: width, height: height) }

  public func contains(_ point: Point) -> Bool {
    point.x >= x && point.x < maxX && point.y >= y && point.y < maxY
  }

  public func offset(by point: Point) -> Rect {
    Rect(x: x + point.x, y: y + point.y, width: width, height: height)
  }

  /// The rectangle with each edge `dx` across and `dy` down from this one's: smaller where `dx` and `dy` are positive,
  /// and of no size where they take more than each side holds.
  func insetBy(dx: Double, dy: Double) -> Rect {
    Rect(
      x: x + dx, y: y + dy,
      width: max(0, width - 2 * dx), height: max(0, height - 2 * dy))
  }
}

/// An sRGB color, its red, green and blue not multiplied by its alpha; each part from 0 to 1.
public struct Color: Hashable, Sendable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public var opacity: Double {
    get { alpha }
    set { alpha = newValue }
  }

  public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = opacity
  }

  /// Returns a copy of this color with its opacity multiplied by `opacity`.
  public func opacity(_ opacity: Double) -> Color {
    Color(red: red, green: green, blue: blue, opacity: alpha * opacity)
  }

  public static let clear = Color(red: 0, green: 0, blue: 0, opacity: 0)
  public static let black = Color(red: 0, green: 0, blue: 0)
  public static let white = Color(red: 1, green: 1, blue: 1)
  /// macOS Sequoia default system red in sRGB.
  public static let red = Color(red: 1, green: 0.231, blue: 0.188)
  /// macOS Sequoia default system green in sRGB.
  public static let green = Color(red: 0.157, green: 0.804, blue: 0.255)
  /// macOS Sequoia default system blue in sRGB.
  public static let blue = Color(red: 0, green: 0.478, blue: 1)
  /// Default foreground color for primary content in light appearance.
  public static let primary = Color(red: 0, green: 0, blue: 0, opacity: 0.85)
  /// Default foreground color for secondary content in light appearance.
  public static let secondary = Color(red: 0, green: 0, blue: 0, opacity: 0.5)

  /// The color a control shows it is the one selected or pressed, as `tint(_:)` sets it where it is set; the accent
  /// blue by default.
  public static let accentColor = Color.blue
  /// Apple's system orange in sRGB.
  public static let orange = Color(red: 1, green: 0.584, blue: 0)
  /// Apple's system yellow in sRGB.
  public static let yellow = Color(red: 1, green: 0.8, blue: 0)
  /// Apple's system pink in sRGB.
  public static let pink = Color(red: 1, green: 0.176, blue: 0.333)
  /// Apple's system purple in sRGB.
  public static let purple = Color(red: 0.686, green: 0.322, blue: 0.871)
  /// Apple's system indigo in sRGB.
  public static let indigo = Color(red: 0.345, green: 0.337, blue: 0.839)
  /// Apple's system teal in sRGB.
  public static let teal = Color(red: 0.188, green: 0.69, blue: 0.78)
  /// Apple's system mint in sRGB.
  public static let mint = Color(red: 0, green: 0.78, blue: 0.745)
  /// Apple's system cyan in sRGB.
  public static let cyan = Color(red: 0.196, green: 0.678, blue: 0.902)
  /// Apple's system brown in sRGB.
  public static let brown = Color(red: 0.635, green: 0.518, blue: 0.369)
  /// Apple's system gray in sRGB.
  public static let gray = Color(red: 0.557, green: 0.557, blue: 0.576)
}
