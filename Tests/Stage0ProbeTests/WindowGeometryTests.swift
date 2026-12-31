import SwiftOneUI
import SwiftOneUISDL
import Testing

/// The two numbers are SDL's display scale and pixel density of the same screen.
struct WindowGeometryTests {
  /// Wayland at 150 %: SDL's unit is a point.
  @Test func aUnitOfWaylandIsAPoint() {
    let geometry = WindowGeometry(
      pixels: PixelSize(width: 660, height: 330), pixelsPerPoint: 1.5, pixelsPerUnit: 1.5)
    #expect(geometry.size == Size(width: 440, height: 220))
    #expect(geometry.point(unitsX: 44, unitsY: 92) == Point(x: 44, y: 92))
    #expect(
      geometry.units(Rect(x: 44, y: 92, width: 2, height: 28))
        == Rect(x: 44, y: 92, width: 2, height: 28))
  }

  /// X11 at 150 %: SDL's unit is a pixel, and a point has one and a half.
  @Test func aUnitOfX11IsAPixel() {
    let geometry = WindowGeometry(
      pixels: PixelSize(width: 660, height: 330), pixelsPerPoint: 1.5, pixelsPerUnit: 1)
    #expect(geometry.size == Size(width: 440, height: 220))
    #expect(geometry.point(unitsX: 66, unitsY: 138) == Point(x: 44, y: 92))
    #expect(
      geometry.units(Rect(x: 44, y: 92, width: 2, height: 28))
        == Rect(x: 66, y: 138, width: 3, height: 42))
  }
}
