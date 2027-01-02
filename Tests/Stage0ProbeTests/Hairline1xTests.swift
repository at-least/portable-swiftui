import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

@testable import PortableSwiftUIComponents

/// The hairline along the bottom of the `.toolbar` and `.searchable` strips, drawn with no window on `lavapipe`.
// Serialized as `PixelSnappingTests` is, for the memory of `windows-2022`.
@MainActor
@Suite(.serialized)
struct Hairline1xTests {
  private static let page = Size(width: 64, height: 48)

  /// One scale, and where the top of the strip lies: on a point, and between two.
  struct Place: Sendable, CustomTestStringConvertible {
    var scale: Double
    var top: Double
    static let all = [1.0, 1.25, 1.5, 2.0].flatMap { scale in
      [0.0, 0.25, 0.5, 0.75].map { Place(scale: scale, top: $0) }
    }
    var testDescription: String { "top \(top) pt at \(scale)x" }
  }

  /// Which pixels the strip's background draws beside its fill.
  private func separatorPixels(
    of background: some CustomPrimitiveView, in frame: Rect, scale: Double
  ) throws -> [[Int]] {
    let ops = background.draw(
      in: frame, environment: EnvironmentValues(), interaction: PrimitiveInteractionState())
    let fill = try #require(
      ops.first {
        if case .fillRect = $0 { return true }
        return false
      })
    let white = DrawOp.fill(Color(red: 1, green: 1, blue: 1))
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let filled = try renderer.image(of: [white, fill], size: Self.page, scale: scale)
    let drawn = try renderer.image(of: [white] + ops, size: Self.page, scale: scale)
    var pixels: [[Int]] = []
    for y in 0..<drawn.height {
      for x in 0..<drawn.width where drawn[x, y] != filled[x, y] {
        pixels.append([x, y])
      }
    }
    return pixels
  }

  /// One row, the last pixel row of the strip, from its leading edge to its trailing one.
  private func bottomRow(of frame: Rect, scale: Double) -> [[Int]] {
    let y = Int((frame.maxY * scale).rounded()) - 1
    let left = Int((frame.x * scale).rounded())
    let right = Int((frame.maxX * scale).rounded())
    return (left..<right).map { [$0, y] }
  }

  @Test(arguments: Place.all)
  func theToolbarSeparatorIsOneDevicePixel(place: Place) throws {
    let frame = Rect(x: 4, y: place.top, width: 40, height: 38)
    let pixels = try separatorPixels(of: ToolbarBackground(), in: frame, scale: place.scale)
    #expect(!pixels.isEmpty)
    #expect(pixels == bottomRow(of: frame, scale: place.scale))
  }

  @Test(arguments: Place.all)
  func theSearchStripSeparatorIsOneDevicePixel(place: Place) throws {
    let frame = Rect(x: 4, y: place.top, width: 40, height: 34)
    for placement in [SearchFieldPlacement.automatic, .toolbar] {
      let pixels = try separatorPixels(
        of: SearchStripBackground(placement: placement), in: frame, scale: place.scale)
      #expect(!pixels.isEmpty)
      #expect(pixels == bottomRow(of: frame, scale: place.scale))
    }
  }
}
