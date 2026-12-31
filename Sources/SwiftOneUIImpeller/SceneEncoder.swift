public import Impeller
public import SwiftOneUI

/// Turns a frame's commands into what Impeller draws.
@MainActor
public final class SceneEncoder {
  private let fonts: FontRegistry

  public init(fonts: FontRegistry) { self.fonts = fonts }

  /// `scale` is the number of pixels in a point.
  public func displayList(for frame: [DrawOp], scale: Double) throws -> DisplayList {
    let builder = try DisplayListBuilder()
    builder.scale(x: Float(scale), y: Float(scale))
    for command in frame { try encode(command, scale: scale, into: builder) }
    return try builder.build()
  }

  private func encode(_ command: DrawOp, scale: Double, into builder: DisplayListBuilder) throws {
    switch command {
    case .save: builder.save()
    case .restore: builder.restore()
    case .translate(let x, let y): builder.translate(x: Float(x), y: Float(y))
    case .clip(let rect): builder.clip(to: Impeller.Rect(rect))
    case .fill(let color): builder.draw(try Paint(Impeller.Color(color)))
    case .fillRect(let rect, let color):
      builder.draw(Impeller.Rect(rect), with: try Paint(Impeller.Color(color)))
    case .fillRoundedRect(let rect, let radius, let color):
      builder.drawRoundedRect(
        Impeller.Rect(rect), cornerRadius: Float(radius), with: try Paint(Impeller.Color(color)))
    case .strokeRoundedRect(let rect, let radius, let lineWidth, let color):
      builder.drawRoundedRect(
        Impeller.Rect(rect), cornerRadius: Float(radius),
        with: try Paint(Impeller.Color(color), strokeWidth: Float(lineWidth)))
    case .shadow(let rect, let radius, let elevation, let color):
      let path = try PathBuilder()
      path.addRoundedRect(Impeller.Rect(rect), cornerRadius: Float(radius))
      builder.drawShadow(
        of: try path.takePath(), color: Impeller.Color(color), elevation: Float(elevation),
        pixelRatio: Float(scale))
    case .text(let text, let style, let point, let width):
      let layout = try TextLayout(text, style: style, width: width, fonts: fonts)
      builder.draw(layout.paragraph, at: Impeller.Point(point))
    }
  }
}
