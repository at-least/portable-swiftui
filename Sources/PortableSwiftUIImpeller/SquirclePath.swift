import Foundation
public import Impeller
public import PortableSwiftUI

/// Generates macOS-style G2-continuous rounded rectangle (squircle) paths using cubic Bézier transitions.
///
/// Each corner uses three symmetric cubic segments when the straight edge has room past the nominal radius:
/// an entry curvature ramp with zero normal curvature at the straight-edge join, a central circular apex arc,
/// and a mirrored exit ramp. As `cornerRadius` approaches half the shorter side, the smoothing tapers smoothly
/// to zero so capsules and circles remain exact without self-intersection.
public enum SquirclePath: Sendable {
  /// Default corner smoothing matching macOS continuous corners (60% extension along adjacent edges).
  public static let defaultSmoothing: Double = 0.6

  @MainActor
  public static func make(
    in rect: PortableSwiftUI.Rect,
    cornerRadius: Double,
    smoothing: Double = defaultSmoothing
  ) throws -> Impeller.Path {
    let builder = try PathBuilder()
    guard rect.width > 0, rect.height > 0 else {
      return try builder.takePath()
    }

    let x0 = rect.x
    let y0 = rect.y
    let x1 = rect.maxX
    let y1 = rect.maxY
    let maxRadius = min(rect.width, rect.height) * 0.5
    let radius = min(max(0, cornerRadius), maxRadius)

    guard radius > 0 else {
      builder.move(to: Impeller.Point(x: Float(x0), y: Float(y0)))
      builder.addLine(to: Impeller.Point(x: Float(x1), y: Float(y0)))
      builder.addLine(to: Impeller.Point(x: Float(x1), y: Float(y1)))
      builder.addLine(to: Impeller.Point(x: Float(x0), y: Float(y1)))
      builder.close()
      return try builder.takePath()
    }

    let clampedSmoothing = min(max(0, smoothing), 1)
    let edgeSpan = min(radius * (1 + clampedSmoothing), maxRadius)
    let effectiveSmoothing = max(0, (edgeSpan / radius) - 1)

    let alpha = (Double.pi * 0.25) * effectiveSmoothing
    let arcSweep = (Double.pi * 0.5) - 2 * alpha
    let arcHandle = (4.0 / 3.0) * radius * tan(arcSweep * 0.25)

    let sinAlpha = sin(alpha)
    let cosAlpha = cos(alpha)
    let tanHalfAlpha = tan(alpha * 0.5)

    // Local corner coordinates (u, v) measured inward along the incoming (u) and outgoing (v) edges from the vertex.
    let arcStartU = radius * (1 - sinAlpha)
    let arcStartV = radius * (1 - cosAlpha)
    let arcEndU = arcStartV
    let arcEndV = arcStartU

    let arcControl1U = arcStartU - arcHandle * cosAlpha
    let arcControl1V = arcStartV + arcHandle * sinAlpha
    let arcControl2U = arcEndU + arcHandle * sinAlpha
    let arcControl2V = arcEndV - arcHandle * cosAlpha

    let tangentU = radius * (1 - tanHalfAlpha)
    let entryRampLength =
      sinAlpha > 1e-6 ? (3.0 * radius * tanHalfAlpha * tanHalfAlpha) / (2.0 * sinAlpha) : 0
    let entryControl1U = tangentU + entryRampLength
    let hasTransition = effectiveSmoothing > 1e-4

    func mapPoint(
      origin: (Double, Double), axisU: (Double, Double), axisV: (Double, Double),
      u: Double, v: Double
    ) -> Impeller.Point {
      Impeller.Point(
        x: Float(origin.0 + axisU.0 * u + axisV.0 * v),
        y: Float(origin.1 + axisU.1 * u + axisV.1 * v))
    }

    func appendCorner(
      origin: (Double, Double), axisU: (Double, Double), axisV: (Double, Double), moveFirst: Bool
    ) {
      let startPoint = mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: edgeSpan, v: 0)
      if moveFirst {
        builder.move(to: startPoint)
      } else {
        builder.addLine(to: startPoint)
      }

      if hasTransition {
        builder.addCubicCurve(
          to: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: arcStartU, v: arcStartV),
          control1: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: entryControl1U, v: 0),
          control2: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: tangentU, v: 0))
      }

      builder.addCubicCurve(
        to: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: arcEndU, v: arcEndV),
        control1: mapPoint(
          origin: origin, axisU: axisU, axisV: axisV, u: arcControl1U, v: arcControl1V),
        control2: mapPoint(
          origin: origin, axisU: axisU, axisV: axisV, u: arcControl2U, v: arcControl2V))

      if hasTransition {
        builder.addCubicCurve(
          to: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: 0, v: edgeSpan),
          control1: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: 0, v: tangentU),
          control2: mapPoint(origin: origin, axisU: axisU, axisV: axisV, u: 0, v: entryControl1U))
      }
    }

    // Clockwise around the rectangle in screen space (y downwards).
    appendCorner(origin: (x1, y0), axisU: (-1, 0), axisV: (0, 1), moveFirst: true)
    appendCorner(origin: (x1, y1), axisU: (0, -1), axisV: (-1, 0), moveFirst: false)
    appendCorner(origin: (x0, y1), axisU: (1, 0), axisV: (0, -1), moveFirst: false)
    appendCorner(origin: (x0, y0), axisU: (0, 1), axisV: (1, 0), moveFirst: false)
    builder.close()
    return try builder.takePath()
  }
}
