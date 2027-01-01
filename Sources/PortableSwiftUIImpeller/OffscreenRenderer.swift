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

  /// The frame on a transparent page. `size` is in points, `scale` the number of pixels in one.
  public func image(of frame: [DrawOp], size: Size, scale: Double = 1) throws -> PixelImage {
    let pixels = Impeller.PixelSize(
      width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up))
    )
    let surface = try OffscreenSurface(context: context, size: pixels)
    try surface.draw(try encoder.displayList(for: frame, scale: scale))
    return PixelImage(width: pixels.width, height: pixels.height, bytes: try surface.readPixels())
  }
}
