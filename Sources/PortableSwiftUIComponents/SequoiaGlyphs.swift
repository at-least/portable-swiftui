import Foundation
package import PortableSwiftUI

/// The width of the hairline inside the edge of a Sequoia control, a track, a knob or a panel: half a point, which
/// `SceneEncoder` draws one whole device pixel wide at any scale.
package let sequoiaHairlineWidth: Double = 0.5

/// Where the top of a one-line title lies below the top of a control `height` points tall, so that the middle of its
/// capital letters is the middle of the control: `(height + capHeight) / 2 - firstBaseline`, by what the measurer
/// says of the title in its style.
package func sequoiaVerticallyCenteredTextY(in height: Double, metrics: TextMetrics) -> Double {
  (height + metrics.capHeight) / 2 - metrics.firstBaseline
}

/// The hairline inside a fill of an accent other than blue, white at 0.18 at the top to black at 0.12 at the bottom:
/// nothing is measured of any other accent, so a prominent button, a switch, a checkbox and a radio button are the
/// theme's accent, one color, within it, whatever the appearance.
internal let sequoiaAccentShading = VerticalGradient(
  top: Color.white.opacity(0.18), bottom: Color.black.opacity(0.12))

/// A fill of one color in the rounded rectangle `rect`: a gradient of that color from the top of `rect` to its
/// bottom, not `continuous`, so that `SceneEncoder` puts the edges of the fill on the same whole device pixels as the
/// `innerBorder` inside it, at any scale, where a `fillRoundedRect` is drawn at its points.
internal func sequoiaFlatFill(_ rect: Rect, cornerRadius: Double, _ color: Color) -> DrawOp {
  .fillLinearGradient(
    rect, cornerRadius: cornerRadius, continuous: false,
    start: Point(x: rect.x, y: rect.y), end: Point(x: rect.x, y: rect.maxY),
    stops: VerticalGradient(color).stops)
}

/// The way a chevron points.
package enum SequoiaChevronDirection: Hashable, Sendable {
  case right
  case down
  case left
}

/// The glyphs the Sequoia controls draw from `DrawOp` primitives alone: no font and no asset.
package enum SequoiaGlyphs {
  /// The checkmark of a checkbox's `box`: two bars `lineWidth` wide with rounded ends, from a vertex at (0.42, 0.67)
  /// of the box, the short one 0.28 of the box's width up to the left and the long one 0.50 of it up to the right.
  package static func checkmark(in box: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    let radius = lineWidth * 0.5
    let vertex = Point(x: box.x + box.width * 0.42, y: box.y + box.height * 0.67)
    let shortLength = box.width * 0.28
    let longLength = box.width * 0.50
    var ops: [DrawOp] = []
    // The short leg, angled downward-right to the checkmark vertex.
    ops.append(.save)
    ops.append(.translate(x: vertex.x, y: vertex.y))
    ops.append(.rotate(degrees: 45))
    ops.append(
      .fillRoundedRect(
        Rect(x: -shortLength + radius, y: -radius, width: shortLength, height: lineWidth),
        cornerRadius: radius,
        color))
    ops.append(.restore)
    // The long leg, angled upward-right from the checkmark vertex.
    ops.append(.save)
    ops.append(.translate(x: vertex.x, y: vertex.y))
    ops.append(.rotate(degrees: -45))
    ops.append(
      .fillRoundedRect(
        Rect(x: -radius, y: -radius, width: longLength, height: lineWidth),
        cornerRadius: radius,
        color))
    ops.append(.restore)
    return ops
  }

  /// A chevron in `box`, pointing `direction`: two legs `thickness` wide with rounded ends, each a rounded rectangle
  /// in a space of its own, turned about the vertex. The legs share one rounded cap centered on the vertex, which
  /// lies half of `thickness` inside the edge the chevron points to, across the middle of the box, so there is no
  /// cleft where they join; each leg ends in a cap centered half of `thickness` inside the two edges of the box it
  /// reaches, so that it meets both exactly. A `thickness` wider than the box is the box's shorter side.
  package static func chevron(
    in box: Rect, direction: SequoiaChevronDirection, color: Color, thickness: Double
  ) -> [DrawOp] {
    let thickness = min(thickness, min(box.width, box.height))
    let radius = thickness * 0.5
    // The middle of the box, and the center of a cap that touches each of its edges.
    let middleX = box.x + box.width / 2
    let middleY = box.y + box.height / 2
    let left = box.x + radius
    let right = box.maxX - radius
    let top = box.y + radius
    let bottom = box.maxY - radius
    let vertex: Point
    let farCaps: [Point]
    switch direction {
    case .right:
      vertex = Point(x: right, y: middleY)
      farCaps = [Point(x: left, y: top), Point(x: left, y: bottom)]
    case .down:
      vertex = Point(x: middleX, y: bottom)
      farCaps = [Point(x: left, y: top), Point(x: right, y: top)]
    case .left:
      vertex = Point(x: left, y: middleY)
      farCaps = [Point(x: right, y: top), Point(x: right, y: bottom)]
    }

    return legs(from: vertex, to: farCaps, radius: radius, color: color)
  }

  /// The chevron of `chevron(in:direction:color:thickness:)` pointing up, which `SequoiaChevronDirection` has no case
  /// for: the header of a column a table is sorted by, in forward order, shows it.
  package static func upwardChevron(in box: Rect, color: Color, thickness: Double) -> [DrawOp] {
    let radius = min(thickness, min(box.width, box.height)) * 0.5
    let bottom = box.maxY - radius
    return legs(
      from: Point(x: box.x + box.width / 2, y: box.y + radius),
      to: [Point(x: box.x + radius, y: bottom), Point(x: box.maxX - radius, y: bottom)],
      radius: radius, color: color)
  }

  /// The two legs of a chevron, each from the cap of `radius` on `vertex` to the cap on one of `farCaps`.
  private static func legs(
    from vertex: Point, to farCaps: [Point], radius: Double, color: Color
  ) -> [DrawOp] {
    let thickness = radius * 2
    var ops: [DrawOp] = []
    for farCap in farCaps {
      let dx = farCap.x - vertex.x
      let dy = farCap.y - vertex.y
      // The leg from the vertex's cap to the far cap: both caps included.
      let leg = (dx * dx + dy * dy).squareRoot()
      let degrees = atan2(dy, dx) * 180 / Double.pi
      ops.append(.save)
      ops.append(.translate(x: vertex.x, y: vertex.y))
      ops.append(.rotate(degrees: degrees))
      ops.append(
        .fillRoundedRect(
          Rect(x: -radius, y: -radius, width: leg + thickness, height: thickness),
          cornerRadius: radius,
          color))
      ops.append(.restore)
    }
    return ops
  }
}
