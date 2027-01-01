import Impeller
public import PortableSwiftUI

/// Draws frames with no window and reads them back.
@MainActor
public final class OffscreenRenderer {
  private let context: Context
  private let encoder: SceneEncoder

  public init(fonts: FontRegistry) throws {
    context = try .offscreen()
    encoder = SceneEncoder(fonts: fonts, context: context)
  }

  /// The Vulkan driver's name for what it draws with; lavapipe's begins with "llvmpipe".
  public func deviceName() throws -> String {
    try context.vulkanDeviceName()
  }

  /// The frame on a transparent page. `size` is in points, `scale` the number of pixels in one; the image measures
  /// `size.pixels(scale)`, as many pixels as a window of that size and scale draws to.
  public func image(of frame: [DrawOp], size: Size, scale: Double) throws -> PixelImage {
    let pixels = size.pixels(scale)
    let surface = try OffscreenSurface(
      context: context, size: Impeller.PixelSize(width: pixels.width, height: pixels.height))
    try surface.draw(try encoder.displayList(for: frame, scale: scale))
    return PixelImage(width: pixels.width, height: pixels.height, bytes: try surface.readPixels())
  }
}
