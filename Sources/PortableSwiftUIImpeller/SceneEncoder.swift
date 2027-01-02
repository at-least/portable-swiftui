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
      "DrawOp.fillLinearGradient and DrawOp.innerBorder require at least 2 GradientStop values, found \(count)"
    }
  }
}

/// The coordinate system that a frame's `save`, `restore`, `saveLayer`, `translate`, `scale` and `rotate` commands make
/// of the window's, in points; the display scale is not part of it. One transform is current and the saved ones wait under
/// it, as in the display list builder.
private struct TransformStack {
  private struct Transform {
    var translationX = 0.0
    var translationY = 0.0
    var scaleX = 1.0
    var scaleY = 1.0
    /// A `rotate` was made in this space or in one it was saved from: no edge of it is a device pixel's.
    var isRotated = false
  }

  private var saved: [Transform] = []
  private var current = Transform()

  var isRotated: Bool { current.isRotated }
  var scaleX: Double { current.scaleX }
  var scaleY: Double { current.scaleY }

  /// Whether an edge of the current space can be put on a device pixel: the space is turned by no rotation and has a
  /// scale that collapses no axis, and the display scale is a number of pixels.
  func canSnap(scale: Double) -> Bool {
    !isRotated && scale.isFinite && scale > 0 && scaleX.isFinite && scaleY.isFinite
      && abs(scaleX) > 1e-9 && abs(scaleY) > 1e-9
  }

  mutating func save() { saved.append(current) }

  mutating func restore() {
    if let last = saved.popLast() { current = last }
  }

  mutating func translate(x: Double, y: Double) {
    current.translationX += x * current.scaleX
    current.translationY += y * current.scaleY
  }

  mutating func scale(x: Double, y: Double) {
    current.scaleX *= x
    current.scaleY *= y
  }

  mutating func rotate() { current.isRotated = true }

  /// Where `x` of the current space lies in the window's points.
  func windowX(_ x: Double) -> Double { current.translationX + x * current.scaleX }
  func windowY(_ y: Double) -> Double { current.translationY + y * current.scaleY }

  /// The `x` of the current space that lies at `windowX` points of the window.
  func localX(atWindowX windowX: Double) -> Double {
    (windowX - current.translationX) / current.scaleX
  }
  func localY(atWindowY windowY: Double) -> Double {
    (windowY - current.translationY) / current.scaleY
  }
}

/// Puts an edge of points on the nearest whole device pixel, and keeps a length of points a whole number of device
/// pixels, of at least one. A scale of 1 snaps to whole points.
private enum PixelSnapping {
  static func snapEdge(_ v: Double, scale: Double) -> Double { (v * scale).rounded() / scale }

  static func snapWidth(_ w: Double, scale: Double) -> Double {
    max(1, (w * scale).rounded(.down)) / scale
  }
}

/// Turns a frame's commands into what Impeller draws.
///
/// A `fillSquircle`, `fillLinearGradient`, `innerBorder`, `clipRoundedRect` or `backdropBlur` rect whose space is
/// turned by no rotation and that no `scale` has collapsed along an axis has each of its four edges put on the nearest
/// whole device pixel, wherever a `translate` or `scale` has moved it; there an `innerBorder` is a whole number of
/// device pixels wide, at least one, and its width stays in points in a space turned or collapsed. So a hairline of
/// half a point is one pixel wide at 1x and 2x, and the edge of a fill, of the clip drawn around it and of the border
/// drawn over it are the same pixel. An `innerBorder` of no width, of a negative one or of one that is not a finite
/// number draws nothing. Everything else is drawn at its points: the other commands, and these five in a space turned
/// or collapsed.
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
    var space = TransformStack()
    for command in frame {
      try encode(command, scale: scale, space: &space, into: builder)
    }
    return try builder.build()
  }

  /// The rect with each of its four edges on the nearest whole device pixel, at `scale` pixels a point, where the
  /// space is turned by no rotation and has a scale that collapses no axis; else the rect itself. A side shorter than
  /// half a pixel comes out empty.
  fileprivate static func snapped(
    _ rect: PortableSwiftUI.Rect, in space: TransformStack, scale: Double
  )
    -> PortableSwiftUI.Rect
  {
    guard space.canSnap(scale: scale) else { return rect }
    let left = PixelSnapping.snapEdge(space.windowX(rect.x), scale: scale)
    let top = PixelSnapping.snapEdge(space.windowY(rect.y), scale: scale)
    let right = PixelSnapping.snapEdge(space.windowX(rect.maxX), scale: scale)
    let bottom = PixelSnapping.snapEdge(space.windowY(rect.maxY), scale: scale)
    let (x0, x1) = (space.localX(atWindowX: left), space.localX(atWindowX: right))
    let (y0, y1) = (space.localY(atWindowY: top), space.localY(atWindowY: bottom))
    return PortableSwiftUI.Rect(
      x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
  }

  private func encode(
    _ command: DrawOp, scale: Double, space: inout TransformStack, into builder: DisplayListBuilder
  ) throws {
    switch command {
    case .save:
      space.save()
      builder.save()
    case .restore:
      space.restore()
      builder.restore()
    case .translate(let x, let y):
      space.translate(x: x, y: y)
      builder.translate(x: Float(x), y: Float(y))
    case .scale(let x, let y):
      space.scale(x: x, y: y)
      builder.scale(x: Float(x), y: Float(y))
    case .rotate(let degrees):
      // A turn by no degrees or by whole full circles turns nothing: the space keeps its device pixels.
      if degrees.truncatingRemainder(dividingBy: 360) != 0 { space.rotate() }
      builder.rotate(degrees: Float(degrees))
    case .clip(let rect):
      builder.clip(to: Impeller.Rect(rect))
    case .clipRoundedRect(let rect, let cornerRadius, let continuous):
      // Snapped like a fill, so that what is drawn inside the clip ends on the pixels the fill beside it ends on.
      let rect = Self.snapped(rect, in: space, scale: scale)
      try clipRounded(rect, cornerRadius: cornerRadius, continuous: continuous, into: builder)
    case .saveLayer(let bounds, let opacity):
      // A layer keeps the space as a `save` does, so the `restore` that ends it takes back the space it was opened
      // in, and the `save` around it keeps its own.
      space.save()
      let alpha = Float(min(max(0, opacity), 1))
      let paint = try Paint(Impeller.Color(red: 1, green: 1, blue: 1, alpha: alpha))
      builder.saveLayer(bounds: Impeller.Rect(bounds), paint: paint, backdrop: nil)
    case .backdropBlur(let rect, let cornerRadius, let sigma, let tint):
      // The clip, the layer's bounds and the tint are the one snapped rect, so that the material ends on the pixels of
      // the hairline drawn inside it.
      let rect = Self.snapped(rect, in: space, scale: scale)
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
      let rect = Self.snapped(rect, in: space, scale: scale)
      let path = try SquirclePath.make(in: rect, cornerRadius: radius)
      builder.draw(path, with: try Paint(Impeller.Color(color)))
    case .strokeSquircle(let rect, let radius, let lineWidth, let color):
      let path = try SquirclePath.make(in: rect, cornerRadius: radius)
      builder.draw(path, with: try Paint(Impeller.Color(color), strokeWidth: Float(lineWidth)))
    case .fillLinearGradient(let rect, let radius, let continuous, let start, let end, let stops):
      guard stops.count >= 2 else {
        throw SceneEncoderError.invalidGradientStops(count: stops.count)
      }
      let rect = Self.snapped(rect, in: space, scale: scale)
      let source = try ColorSource.linearGradient(
        from: Impeller.Point(start),
        to: Impeller.Point(end),
        stops: stops.map(Impeller.GradientStop.init),
        tileMode: .clamp)
      let paint = try Paint()
      paint.setColorSource(source)
      try drawShape(rect, cornerRadius: radius, continuous: continuous, with: paint, into: builder)
    case .innerBorder(let rect, let radius, let continuous, let width, let stops):
      guard stops.count >= 2 else {
        throw SceneEncoderError.invalidGradientStops(count: stops.count)
      }
      guard width.isFinite, width > 0 else { return }
      let rect = Self.snapped(rect, in: space, scale: scale)
      // The width in whole device pixels, at least one, by the scale of the space's shorter side, where the rect's
      // edges are on device pixels; else the width in points, as nothing is to be divided by a scale that collapses
      // the space.
      let width =
        space.canSnap(scale: scale)
        ? PixelSnapping.snapWidth(width, scale: min(abs(space.scaleX), abs(space.scaleY)) * scale)
        : width
      let inner = PortableSwiftUI.Rect(
        x: rect.x + width, y: rect.y + width,
        width: max(0, rect.width - width * 2), height: max(0, rect.height - width * 2))
      let innerRadius = max(0, radius - width)
      let source = try ColorSource.linearGradient(
        from: Impeller.Point(x: Float(rect.x), y: Float(rect.y)),
        to: Impeller.Point(x: Float(rect.x), y: Float(rect.maxY)),
        stops: stops.map(Impeller.GradientStop.init),
        tileMode: .clamp)
      let paint = try Paint()
      paint.setColorSource(source)
      // The outer shape, filled over the gradient, with the inner shape taken out of the clip: what stays is the
      // border, strictly inside the rect.
      builder.save()
      try clipShape(
        inner, cornerRadius: innerRadius, continuous: continuous, operation: .difference,
        into: builder)
      try drawShape(rect, cornerRadius: radius, continuous: continuous, with: paint, into: builder)
      builder.restore()
    case .shadow(let rect, let radius, let elevation, let color):
      let path = try PathBuilder()
      path.addRoundedRect(Impeller.Rect(rect), cornerRadius: Float(radius))
      builder.drawShadow(
        of: try path.takePath(), color: Impeller.Color(color), elevation: Float(elevation),
        pixelRatio: Float(scale))
    case .blurShadow(
      let rect, let cornerRadius, let continuous, let offset, let blurSigma, let spread, let color):
      let shadowRect = PortableSwiftUI.Rect(
        x: rect.x + offset.x - spread,
        y: rect.y + offset.y - spread,
        width: max(0, rect.width + spread * 2),
        height: max(0, rect.height + spread * 2))
      guard shadowRect.width > 0, shadowRect.height > 0 else { return }
      let shadowRadius = max(0, cornerRadius + spread)
      let paint = try Paint(Impeller.Color(color))
      if blurSigma > 0 {
        paint.setMaskFilter(try MaskFilter.blur(style: .normal, sigma: Float(blurSigma)))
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
    try clipShape(
      rect, cornerRadius: cornerRadius, continuous: continuous, operation: .intersect, into: builder
    )
  }

  private func clipShape(
    _ rect: PortableSwiftUI.Rect, cornerRadius: Double, continuous: Bool,
    operation: ClipOperation, into builder: DisplayListBuilder
  ) throws {
    if cornerRadius <= 0 {
      if operation == .intersect {
        builder.clip(to: Impeller.Rect(rect))
      } else {
        builder.clipRoundedRect(Impeller.Rect(rect), cornerRadius: 0, operation: operation)
      }
    } else if continuous {
      builder.clipPath(
        try SquirclePath.make(in: rect, cornerRadius: cornerRadius), operation: operation)
    } else {
      builder.clipRoundedRect(
        Impeller.Rect(rect), cornerRadius: Float(cornerRadius), operation: operation)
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
