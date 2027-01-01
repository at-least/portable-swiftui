public import PortableSwiftUI

/// Progress mode for `SequoiaProgressRenderer`.
public enum SequoiaProgressValue: Hashable, Sendable {
  /// Known completion fraction clamped to `0...1`.
  case determinate(Double)
  /// Ongoing indeterminate sweep driven by a caller-supplied animation `phase` (wrapped modulo `1.0`).
  case indeterminate(phase: Double)
}

/// The colors of a linear track, as a slider's and a determinate progress bar's are drawn in
/// macOS 15: the fill of the filled part of an active window, the fill of the unfilled track, and
/// the hairline inside the unfilled track, from its top to its bottom.
package struct SequoiaTrackColors: Hashable, Sendable {
  package var filled: Color
  package var unfilled: Color
  package var unfilledBorder: [GradientStop]

  package init(filled: Color, unfilled: Color, unfilledBorder: [GradientStop]) {
    self.filled = filled
    self.unfilled = unfilled
    self.unfilledBorder = unfilledBorder
  }

  package static func of(_ scheme: ColorScheme) -> SequoiaTrackColors {
    switch scheme {
    case .light:
      SequoiaTrackColors(
        filled: srgbColor(0x0A82FF),
        unfilled: srgbColor(0xE8E8E8),
        unfilledBorder: [
          GradientStop(color: srgbColor(0xDFDFDF), location: 0),
          GradientStop(color: srgbColor(0xE2E2E2), location: 1),
        ])
    case .dark:
      SequoiaTrackColors(
        filled: srgbColor(0x177BE5),
        unfilled: srgbColor(0x3F3F3F),
        unfilledBorder: [
          GradientStop(color: srgbColor(0x353535), location: 0),
          GradientStop(color: srgbColor(0x484848), location: 1),
        ])
    }
  }
}

/// The sRGB color of the hex triplet `0xRRGGBB`, each byte over 255.
package func srgbColor(_ hex: UInt32) -> Color {
  Color(
    red: Double((hex >> 16) & 0xFF) / 255.0,
    green: Double((hex >> 8) & 0xFF) / 255.0,
    blue: Double(hex & 0xFF) / 255.0)
}

/// The width of the hairline inside a track and a knob.
package let sequoiaHairlineWidth = 0.5

/// Pure-Swift renderer for macOS 15 Sequoia determinate and indeterminate linear progress bars.
public struct SequoiaProgressRenderer: Sendable {
  public init() {}

  public func render(
    label: String,
    value: SequoiaProgressValue,
    size: ControlSize = .regular,
    appearsActive: Bool = true,
    frame: Rect,
    theme: SequoiaTheme = .light
  ) -> RenderedControl {
    let trackH = theme.metrics(for: size).progressTrackHeight
    let trackRadius = trackH * 0.5
    let trackRect = Rect(
      x: frame.x,
      y: frame.y + (frame.height - trackH) * 0.5,
      width: frame.width,
      height: trackH)
    let trackColors = SequoiaTrackColors.of(theme.colorScheme)
    let fillColor = appearsActive ? trackColors.filled : theme.colors.trackInactive

    var ops: [DrawOp] = [
      .fillRoundedRect(trackRect, cornerRadius: trackRadius, trackColors.unfilled),
      .innerBorder(
        trackRect, cornerRadius: trackRadius, continuous: false, width: sequoiaHairlineWidth,
        stops: trackColors.unfilledBorder),
    ]

    let accessibilityValue: String
    switch value {
    case .determinate(let fraction):
      let clamped = fraction.isFinite ? min(1, max(0, fraction)) : 0
      if clamped > 0 && trackRect.width > 0 {
        let filledWidth = min(trackRect.width, max(trackH, trackRect.width * clamped))
        let fillRect = Rect(
          x: trackRect.x,
          y: trackRect.y,
          width: filledWidth,
          height: trackH)
        ops.append(.save)
        ops.append(.clipRoundedRect(trackRect, cornerRadius: trackRadius, continuous: false))
        ops.append(.fillRoundedRect(fillRect, cornerRadius: trackRadius, fillColor))
        ops.append(.restore)
      }
      accessibilityValue = "\(Int((clamped * 100).rounded()))%"

    case .indeterminate(let phase):
      let wrappedPhase = wrapUnitPhase(phase)
      if trackRect.width > 0 {
        let indicatorWidth = max(trackH * 2, trackRect.width * 0.35)
        let travel = trackRect.width + indicatorWidth
        let indicatorX = trackRect.x - indicatorWidth + travel * wrappedPhase
        let indicatorRect = Rect(
          x: indicatorX,
          y: trackRect.y,
          width: indicatorWidth,
          height: trackH)
        ops.append(.save)
        ops.append(.clipRoundedRect(trackRect, cornerRadius: trackRadius, continuous: false))
        ops.append(.fillRoundedRect(indicatorRect, cornerRadius: trackRadius, fillColor))
        ops.append(.restore)
      }
      accessibilityValue = "indeterminate"
    }

    let accessibility = AccessibilityInfo(
      role: .group,
      label: label,
      value: accessibilityValue,
      bounds: frame,
      actions: [])

    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  private func wrapUnitPhase(_ phase: Double) -> Double {
    guard phase.isFinite else { return 0 }
    let mod = phase.truncatingRemainder(dividingBy: 1.0)
    return mod < 0 ? mod + 1.0 : mod
  }
}
