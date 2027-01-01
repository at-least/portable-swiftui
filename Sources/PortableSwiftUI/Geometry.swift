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
}
