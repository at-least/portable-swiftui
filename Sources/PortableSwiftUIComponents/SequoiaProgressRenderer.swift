public import PortableSwiftUI

/// Progress mode for `SequoiaProgressRenderer`.
public enum SequoiaProgressValue: Hashable, Sendable {
  /// Known completion fraction clamped to `0...1`.
  case determinate(Double)
  /// Ongoing indeterminate sweep driven by a caller-supplied animation `phase` (wrapped modulo `1.0`).
  case indeterminate(phase: Double)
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
    let fillColor = appearsActive ? theme.colors.accent : theme.colors.trackInactive

    var ops: [DrawOp] = [
      .fillRoundedRect(trackRect, cornerRadius: trackRadius, theme.colors.trackOff)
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
