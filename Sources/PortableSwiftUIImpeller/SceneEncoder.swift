public import Impeller
public import PortableSwiftUI

public enum SceneEncoderError: Error, Equatable, Sendable, CustomStringConvertible {
  case missingContextForImage
  case invalidGradientStops(count: Int)

  public var description: String {
    switch self {
    case .missingContextForImage:
      "SceneEncoder cannot encode DrawOp.image without an Impeller Context; pass context to SceneEncoder(fonts:context:)"
    case .invalidGradientStops(let count):
      "DrawOp.fillLinearGradient requires at least 2 GradientStop values, found \(count)"
    }
  }
}

/// Turns a frame's commands into what Impeller draws.
@MainActor
public final class SceneEncoder {
  private let fonts: FontRegistry
  private let context: Context?

  public init(fonts: FontRegistry, context: Context? = nil) {
    self.fonts = fonts
    self.context = context
  }

  /// `scale` is the number of pixels in a point.
  public func displayList(for frame: [DrawOp], scale: Double) throws -> DisplayList {
    let builder = try DisplayListBuilder()
    builder.scale(x: Float(scale), y: Float(scale))
    for command in frame { try encode(command, scale: scale, into: builder) }
    return try builder.build()
  }

  private func encode(_ command: DrawOp, scale: Double, into builder: DisplayListBuilder) throws {
    switch command {
    case .save:
      builder.save()
    case .restore:
      builder.restore()
    case .translate(let x, let y):
      builder.translate(x: Float(x), y: Float(y))
    case .scale(let x, let y):
      builder.scale(x: Float(x), y: Float(y))
    case .rotate(let degrees):
      builder.rotate(degrees: Float(degrees))
    case .clip(let rect):
      builder.clip(to: Impeller.Rect(rect))
    case .clipRoundedRect(let rect, let cornerRadius, let continuous):
      try clipRounded(rect, cornerRadius: cornerRadius, continuous: continuous, into: builder)
    case .saveLayer(let bounds, let opacity):
      let alpha = Float(min(max(0, opacity), 1))
      let paint = try Paint(Impeller.Color(red: 1, green: 1, blue: 1, alpha: alpha))
      builder.saveLayer(bounds: Impeller.Rect(bounds), paint: paint, backdrop: nil)
    case .backdropBlur(let rect, let cornerRadius, let sigma, let tint):
      builder.save()
      try clipRounded(rect, cornerRadius: cornerRadius, continuous: true, into: builder)
      let filter: ImageFilter? =
        sigma > 0
        ? try ImageFilter.blur(sigma: Float(sigma), tileMode: .clamp)
        : nil
      builder.saveLayer(bounds: Impeller.Rect(rect), paint: nil, backdrop: filter)
      if tint.alpha > 0 {
        builder.draw(Impeller.Rect(rect), with: try Paint(Impeller.Color(tint)))
      }
      builder.restore()
      builder.restore()
    case .fill(let color):
      builder.draw(try Paint(Impeller.Color(color)))
    case .fillRect(let rect, let color):
      builder.draw(Impeller.Rect(rect), with: try Paint(Impeller.Color(color)))
    case .fillRoundedRect(let rect, let radius, let color):
      builder.drawRoundedRect(
        Impeller.Rect(rect), cornerRadius: Float(radius), with: try Paint(Impeller.Color(color)))
    case .strokeRoundedRect(let rect, let radius, let lineWidth, let color):
      builder.drawRoundedRect(
        Impeller.Rect(rect), cornerRadius: Float(radius),
        with: try Paint(Impeller.Color(color), strokeWidth: Float(lineWidth)))
    case .fillSquircle(let rect, let radius, let color):
      let path = try SquirclePath.make(in: rect, cornerRadius: radius)
      builder.draw(path, with: try Paint(Impeller.Color(color)))
    case .strokeSquircle(let rect, let radius, let lineWidth, let color):
      let path = try SquirclePath.make(in: rect, cornerRadius: radius)
      builder.draw(path, with: try Paint(Impeller.Color(color), strokeWidth: Float(lineWidth)))
    case .fillLinearGradient(let rect, let radius, let continuous, let start, let end, let stops):
      guard stops.count >= 2 else {
        throw SceneEncoderError.invalidGradientStops(count: stops.count)
      }
      let source = try ColorSource.linearGradient(
        from: Impeller.Point(start),
        to: Impeller.Point(end),
        stops: stops.map(Impeller.GradientStop.init),
        tileMode: .clamp)
      let paint = try Paint()
      paint.setColorSource(source)
      try drawShape(rect, cornerRadius: radius, continuous: continuous, with: paint, into: builder)
    case .shadow(let rect, let radius, let elevation, let color):
      let path = try PathBuilder()
      path.addRoundedRect(Impeller.Rect(rect), cornerRadius: Float(radius))
      builder.drawShadow(
        of: try path.takePath(), color: Impeller.Color(color), elevation: Float(elevation),
        pixelRatio: Float(scale))
    case .blurShadow(
      let rect, let cornerRadius, let continuous, let offset, let blurRadius, let spread, let color):
      let shadowRect = PortableSwiftUI.Rect(
        x: rect.x + offset.x - spread,
        y: rect.y + offset.y - spread,
        width: max(0, rect.width + spread * 2),
        height: max(0, rect.height + spread * 2))
      guard shadowRect.width > 0, shadowRect.height > 0 else { return }
      let shadowRadius = max(0, cornerRadius + spread)
      let paint = try Paint(Impeller.Color(color))
      if blurRadius > 0 {
        paint.setMaskFilter(try MaskFilter.blur(style: .normal, sigma: Float(blurRadius)))
      }
      try drawShape(
        shadowRect, cornerRadius: shadowRadius, continuous: continuous, with: paint, into: builder)
    case .image(let buffer, let rect):
      guard let context else { throw SceneEncoderError.missingContextForImage }
      let texture = try Texture.makeRGBA8888(
        context: context,
        size: Impeller.PixelSize(width: buffer.width, height: buffer.height),
        bytes: buffer.rgbaBytes)
      let sourceRect = Impeller.Rect(
        x: 0, y: 0, width: Float(buffer.width), height: Float(buffer.height))
      builder.drawTexture(
        texture, source: sourceRect, destination: Impeller.Rect(rect), sampling: .linear)
    case .text(let text, let style, let point, let width):
      let layout = try TextLayout(text, style: style, width: width, fonts: fonts)
      builder.draw(layout.paragraph, at: Impeller.Point(point))
    }
  }

  private func clipRounded(
    _ rect: PortableSwiftUI.Rect, cornerRadius: Double, continuous: Bool,
    into builder: DisplayListBuilder
  ) throws {
    if cornerRadius <= 0 {
      builder.clip(to: Impeller.Rect(rect))
    } else if continuous {
      builder.clipPath(try SquirclePath.make(in: rect, cornerRadius: cornerRadius))
    } else {
      builder.clipRoundedRect(Impeller.Rect(rect), cornerRadius: Float(cornerRadius))
    }
  }

  private func drawShape(
    _ rect: PortableSwiftUI.Rect, cornerRadius: Double, continuous: Bool, with paint: Paint,
    into builder: DisplayListBuilder
  ) throws {
    if cornerRadius <= 0 {
      builder.draw(Impeller.Rect(rect), with: paint)
    } else if continuous {
      builder.draw(try SquirclePath.make(in: rect, cornerRadius: cornerRadius), with: paint)
    } else {
      builder.drawRoundedRect(Impeller.Rect(rect), cornerRadius: Float(cornerRadius), with: paint)
    }
  }
}
