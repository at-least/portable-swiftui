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
/// the hairline inside the unfilled track, from its top to its bottom. Of an accent other than
/// blue nothing is measured: the filled part is then the theme's accent.
package struct SequoiaTrackColors: Hashable, Sendable {
  package var filled: Color
  package var unfilled: Color
  package var unfilledBorder: [GradientStop]

  package init(filled: Color, unfilled: Color, unfilledBorder: [GradientStop]) {
    self.filled = filled
    self.unfilled = unfilled
    self.unfilledBorder = unfilledBorder
  }

  package static func of(_ theme: SequoiaTheme) -> SequoiaTrackColors {
    let colors: SequoiaTrackColors
    switch theme.colorScheme {
    case .light:
      colors = SequoiaTrackColors(
        filled: sequoiaSRGB(0x0A82FF),
        unfilled: sequoiaSRGB(0xE8E8E8),
        unfilledBorder: [
          GradientStop(color: sequoiaSRGB(0xDFDFDF), location: 0),
          GradientStop(color: sequoiaSRGB(0xE2E2E2), location: 1),
        ])
    case .dark:
      colors = SequoiaTrackColors(
        filled: sequoiaSRGB(0x177BE5),
        unfilled: sequoiaSRGB(0x3F3F3F),
        unfilledBorder: [
          GradientStop(color: sequoiaSRGB(0x353535), location: 0),
          GradientStop(color: sequoiaSRGB(0x484848), location: 1),
        ])
    }
    return theme.accentColor == .blue
      ? colors
      : SequoiaTrackColors(
        filled: theme.colors.accent, unfilled: colors.unfilled,
        unfilledBorder: colors.unfilledBorder)
  }
}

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
    let trackColors = SequoiaTrackColors.of(theme)
    let fillColor = appearsActive ? trackColors.filled : theme.colors.trackInactive

    // Each fill of the track is a gradient of one color, so that its edges are put on the same whole device pixels as
    // the hairline inside it, at any scale.
    var ops: [DrawOp] = [
      sequoiaFlatFill(trackRect, cornerRadius: trackRadius, trackColors.unfilled),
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
        ops.append(sequoiaFlatFill(fillRect, cornerRadius: trackRadius, fillColor))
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
        ops.append(sequoiaFlatFill(indicatorRect, cornerRadius: trackRadius, fillColor))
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
