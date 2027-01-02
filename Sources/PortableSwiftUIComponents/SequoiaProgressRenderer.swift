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

/// Pure-Swift renderer for macOS 15 Sequoia determinate and indeterminate linear progress bars, and for the spinner
/// a `ProgressView` of the `.circular` style shows.
public struct SequoiaProgressRenderer: Sendable {
  public init() {}

  /// The side of the spinner of the `.circular` style at `size`: the design's values, not ones measured in the macOS
  /// 15 Tart VM.
  public static func spinnerDiameter(for size: ControlSize) -> Double {
    switch size {
    case .mini: 12
    case .small: 16
    case .regular: 20
    case .large: 24
    }
  }

  /// The ticks the spinner is made of, one every 45 degrees from its top, clockwise.
  private static let spinnerTickCount = 8

  /// The opacity of the tick the spinner's turn is led by, and of the one furthest behind it; those between step from
  /// one to the other.
  private static let spinnerLeadingTickOpacity = 1.0
  private static let spinnerTrailingTickOpacity = 0.2

  /// The part of the spinner's radius its ticks are long, and the room left between them and its edge.
  private static let spinnerTickLengthFraction = 0.5
  private static let spinnerEdgeInset = 1.0

  /// Draws the progress view labelled `label` as a spinner centered in `frame`, as large as the shorter side of it:
  /// `spinnerTickCount` radial ticks, rounded, one every 45 degrees from its top, clockwise, the spinner's own size at
  /// `size` being `spinnerDiameter(for:)` on a side. Indeterminate, the ticks' opacities step from the leading one
  /// back around the circle as `phase` turns, clockwise; determinate, the first ticks up to the fraction are in the
  /// filled color and the others in the unfilled track's, from the top clockwise. In a window that is not active the
  /// filled color is the inactive track's. The colors are `SequoiaTrackColors`', of the bar. `size` changes nothing
  /// here, as `frame`, which a `ProgressView` sizes by it, says how large the spinner is; an empty frame has no ticks.
  public func renderCircular(
    label: String,
    value: SequoiaProgressValue,
    size: ControlSize = .regular,
    appearsActive: Bool = true,
    frame: Rect,
    theme: SequoiaTheme = .light
  ) -> RenderedControl {
    let diameter = max(0, min(frame.width, frame.height))
    let radius = diameter / 2
    let center = Point(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
    let tickWidth = max(1.5, diameter * 0.1)
    let tickLength = radius * Self.spinnerTickLengthFraction
    let outer = radius - Self.spinnerEdgeInset
    let trackColors = SequoiaTrackColors.of(theme)
    let fillColor = appearsActive ? trackColors.filled : theme.colors.trackInactive
    // A frame with no room has no ticks: their least width would draw them as dots at its corner.
    let count = diameter > 0 ? Self.spinnerTickCount : 0

    let accessibilityValue: String
    var ops: [DrawOp] = []
    switch value {
    case .determinate(let fraction):
      let clamped = fraction.isFinite ? min(1, max(0, fraction)) : 0
      let filled = Int((clamped * Double(count)).rounded(.down))
      for tick in 0..<count {
        ops.append(
          contentsOf: Self.spinnerTick(
            tick, of: count, center: center, outer: outer, length: tickLength, width: tickWidth,
            color: tick < filled ? fillColor : trackColors.unfilled))
      }
      accessibilityValue = "\(Int((clamped * 100).rounded()))%"

    case .indeterminate(let phase):
      let wrappedPhase = wrapUnitPhase(phase)
      let leader = wrappedPhase * Double(count)
      let span = Double(count - 1)
      let low = Self.spinnerTrailingTickOpacity
      let high = Self.spinnerLeadingTickOpacity
      for tick in 0..<count {
        // How far behind the leading tick this one is, around the circle: 0 for the leading one, growing backwards.
        let behind = (leader - Double(tick)).truncatingRemainder(dividingBy: Double(count))
        let fade = max(0, 1 - (behind < 0 ? behind + Double(count) : behind) / span)
        let opacity = low + (high - low) * fade
        ops.append(
          contentsOf: Self.spinnerTick(
            tick, of: count, center: center, outer: outer, length: tickLength, width: tickWidth,
            color: scaleAlpha(fillColor, by: opacity)))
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

  /// The tick `tick` of `count` around `center`: a rounded bar `width` wide and `length` long, lying on the radius
  /// `outer` from the center at its outer end, turned `tick` steps of 360 / `count` degrees clockwise from the top.
  private static func spinnerTick(
    _ tick: Int,
    of count: Int,
    center: Point,
    outer: Double,
    length: Double,
    width: Double,
    color: Color
  ) -> [DrawOp] {
    [
      .save,
      .translate(x: center.x, y: center.y),
      .rotate(degrees: Double(tick) * 360 / Double(count)),
      .fillRoundedRect(
        Rect(x: -width / 2, y: -outer, width: width, height: length),
        cornerRadius: width / 2,
        color),
      .restore,
    ]
  }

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
