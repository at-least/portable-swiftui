public import OneUI

/// A window's size in the three units in use: OneUI's points, the pixels that Impeller draws, and the units that SDL
/// places windows and pointers in. SDL's units are points on macOS and Wayland and pixels on X11.
public struct WindowGeometry: Hashable, Sendable {
  public var pixels: PixelSize
  /// What SDL calls the display scale: the content scale of the desktop times the density.
  public var pixelsPerPoint: Double
  /// What SDL calls the pixel density.
  public var pixelsPerUnit: Double

  public init(pixels: PixelSize, pixelsPerPoint: Double, pixelsPerUnit: Double) {
    self.pixels = pixels
    self.pixelsPerPoint = pixelsPerPoint
    self.pixelsPerUnit = pixelsPerUnit
  }

  /// In points.
  public var size: Size {
    Size(
      width: Double(pixels.width) / pixelsPerPoint, height: Double(pixels.height) / pixelsPerPoint)
  }

  private var pointsPerUnit: Double { pixelsPerUnit / pixelsPerPoint }

  public func point(unitsX x: Double, unitsY y: Double) -> Point {
    Point(x: x * pointsPerUnit, y: y * pointsPerUnit)
  }

  /// A rectangle in SDL's units.
  public func units(_ rect: Rect) -> Rect {
    Rect(
      x: rect.x / pointsPerUnit, y: rect.y / pointsPerUnit, width: rect.width / pointsPerUnit,
      height: rect.height / pointsPerUnit)
  }
}
