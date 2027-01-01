import PortableSwiftUI
import PortableSwiftUIPlatform
import Testing

/// Wayland fractional scaling (`wp_fractional_scale_v1` in 120ths) and logical-to-pixel geometry conversions.
struct WindowGeometryTests {
  @Test func fractionalScale125Percent() {
    let scale = WindowGeometry.scale(fromFractionalNumerator: 150)
    #expect(scale == 1.25)
    let geometry = WindowGeometry(size: Size(width: 440, height: 220), pixelsPerPoint: scale)
    #expect(geometry.size == Size(width: 440, height: 220))
    #expect(geometry.pixels == PixelSize(width: 550, height: 275))
    #expect(geometry.point(surfaceX: 44, surfaceY: 92) == Point(x: 44, y: 92))
  }

  @Test func fractionalScale150Percent() {
    let scale = WindowGeometry.scale(fromFractionalNumerator: 180)
    #expect(scale == 1.5)
    let geometry = WindowGeometry(size: Size(width: 440, height: 220), pixelsPerPoint: scale)
    #expect(geometry.size == Size(width: 440, height: 220))
    #expect(geometry.pixels == PixelSize(width: 660, height: 330))
    #expect(
      geometry.surfaceRect(Rect(x: 44.3, y: 92.8, width: 1.2, height: 15.1))
        == Rect(x: 44, y: 92, width: 2, height: 16))
  }

  @Test func fractionalScale200PercentAndOddLogicalSizeRounding() {
    let scale2x = WindowGeometry.scale(fromFractionalNumerator: 240)
    #expect(scale2x == 2.0)
    let geometry2x = WindowGeometry(size: Size(width: 640, height: 480), pixelsPerPoint: scale2x)
    #expect(geometry2x.pixels == PixelSize(width: 1280, height: 960))

    // Odd logical dimensions at 1.25x round to exact backing pixels while keeping logical size exact for wp_viewport.
    let odd = WindowGeometry(size: Size(width: 327, height: 203), pixelsPerPoint: 1.25)
    #expect(odd.size == Size(width: 327, height: 203))
    #expect(odd.pixels == PixelSize(width: 409, height: 254))
  }
}
