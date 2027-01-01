public import PortableSwiftUI

/// A window's logical size in points, physical backing pixels, and scale factor.
///
/// On modern Wayland (`wp_fractional_scale_v1` + `wp_viewport`), surface coordinates are in logical points,
/// `wp_viewport` maps the physical pixel buffer onto `size`, and `pixels` equals `round(size * pixelsPerPoint)`.
public struct WindowGeometry: Hashable, Sendable {
  /// Logical size in points (and `wp_viewport` destination size on Wayland).
  public var size: Size
  /// Physical backing pixel dimensions rendered by Impeller / Vulkan swapchain.
  public var pixels: PixelSize
  /// Physical pixels per logical point (e.g. `1.0`, `1.25`, `1.5`, `2.0`).
  public var pixelsPerPoint: Double

  public init(size: Size, pixelsPerPoint: Double) {
    self.size = size
    self.pixelsPerPoint = pixelsPerPoint
    self.pixels = WindowGeometry.pixelSize(for: size, scale: pixelsPerPoint)
  }

  public init(size: Size, pixels: PixelSize, pixelsPerPoint: Double) {
    self.size = size
    self.pixels = pixels
    self.pixelsPerPoint = pixelsPerPoint
  }

  /// Exact physical pixel size for a logical point size at `scale` (matches Wayland `wp_fractional_scale_v1` rounding).
  public static func pixelSize(for size: Size, scale: Double) -> PixelSize {
    PixelSize(
      width: max(0, Int((size.width * scale).rounded())),
      height: max(0, Int((size.height * scale).rounded())))
  }

  /// Converts a Wayland `wp_fractional_scale_v1` numerator (units of 1/120) to `pixelsPerPoint`.
  public static func scale(fromFractionalNumerator numerator: UInt32) -> Double {
    Double(numerator) / 120.0
  }

  /// Converts surface-local logical coordinates to a `PortableSwiftUI.Point`.
  public func point(surfaceX x: Double, surfaceY y: Double) -> Point {
    Point(x: x, y: y)
  }

  /// Integer surface-local rectangle in logical points (for `zwp_text_input_v3.set_cursor_rectangle` and window geometry).
  public func surfaceRect(_ rect: Rect) -> Rect {
    Rect(
      x: rect.x.rounded(.down),
      y: rect.y.rounded(.down),
      width: max(1, rect.width.rounded(.up)),
      height: max(1, rect.height.rounded(.up)))
  }
}
