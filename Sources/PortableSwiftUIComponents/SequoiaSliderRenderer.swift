public import PortableSwiftUI

/// The colors of a slider's circular knob in one appearance: its fill and the hairline inside it,
/// from its top to its bottom.
private struct SliderKnobColors: Hashable, Sendable {
  var fill: Color
  var border: [GradientStop]

  static func of(_ scheme: ColorScheme) -> SliderKnobColors {
    switch scheme {
    case .light:
      SliderKnobColors(
        fill: sequoiaSRGB(0xFFFFFF),
        border: [
          GradientStop(color: sequoiaSRGB(0xE5E5E5), location: 0),
          GradientStop(color: sequoiaSRGB(0xBDBDBD), location: 1),
        ])
    case .dark:
      SliderKnobColors(
        fill: sequoiaSRGB(0xFFFFFF),
        border: [
          GradientStop(color: Color.white.opacity(0.35), location: 0),
          GradientStop(color: Color.black.opacity(0.20), location: 1),
        ])
    }
  }
}

/// Pure-Swift renderer and value-mapping calculator for macOS 15 Sequoia horizontal sliders.
public struct SequoiaSliderRenderer: Sendable {
  public init() {}

  /// Clamps `value` to `range` and optionally snaps it to multiples of `step` from `range.lowerBound`.
  public func clamp(
    _ value: Double,
    in range: ClosedRange<Double>,
    step: Double? = nil
  ) -> Double {
    guard value.isFinite else { return range.lowerBound }
    let clamped = min(range.upperBound, max(range.lowerBound, value))
    guard let step, step > 0, step.isFinite else { return clamped }
    let steps = ((clamped - range.lowerBound) / step).rounded()
    let snapped = range.lowerBound + steps * step
    return min(range.upperBound, max(range.lowerBound, snapped))
  }

  /// Normalizes `value` within `range` (after clamping and optional step snapping) to `0...1`.
  public func normalizedProgress(
    for value: Double,
    in range: ClosedRange<Double>,
    step: Double? = nil
  ) -> Double {
    let span = range.upperBound - range.lowerBound
    guard span > 0 && span.isFinite else { return 0 }
    let resolved = clamp(value, in: range, step: step)
    return min(1, max(0, (resolved - range.lowerBound) / span))
  }

  /// Maps a horizontal pointer coordinate `pointerX` within `frame` back to a clamped (and optionally step-snapped)
  /// slider value in `range`.
  public func value(
    forPointerX pointerX: Double,
    in frame: Rect,
    range: ClosedRange<Double>,
    step: Double? = nil,
    size: ControlSize = .regular,
    theme: SequoiaTheme = .light
  ) -> Double {
    guard pointerX.isFinite else { return range.lowerBound }
    let knobDiameter = theme.metrics(for: size).sliderKnobDiameter
    let halfKnob = knobDiameter * 0.5
    let usableMinX = frame.x + halfKnob
    let usableMaxX = frame.maxX - halfKnob
    let usableWidth = usableMaxX - usableMinX
    guard usableWidth > 0 else {
      return clamp(range.lowerBound, in: range, step: step)
    }
    let ratio = min(1, max(0, (pointerX - usableMinX) / usableWidth))
    let raw = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
    return clamp(raw, in: range, step: step)
  }

  /// Computes the circular knob's bounding rect in `frame` for `value`.
  public func knobRect(
    for value: Double,
    in frame: Rect,
    range: ClosedRange<Double>,
    step: Double? = nil,
    size: ControlSize = .regular,
    theme: SequoiaTheme = .light
  ) -> Rect {
    let knobDiameter = theme.metrics(for: size).sliderKnobDiameter
    let progress = normalizedProgress(for: value, in: range, step: step)
    let travel = max(0, frame.width - knobDiameter)
    return Rect(
      x: frame.x + travel * progress,
      y: frame.y + (frame.height - knobDiameter) * 0.5,
      width: knobDiameter,
      height: knobDiameter)
  }

  public func render(
    label: String,
    value: Double,
    in range: ClosedRange<Double> = 0...1,
    step: Double? = nil,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light
  ) -> RenderedControl {
    let metrics = theme.metrics(for: size)
    let resolvedValue = clamp(value, in: range, step: step)
    let progress = normalizedProgress(for: resolvedValue, in: range, step: step)
    let trackH = metrics.sliderTrackHeight
    let trackRadius = trackH * 0.5
    let trackRect = Rect(
      x: frame.x,
      y: frame.y + (frame.height - trackH) * 0.5,
      width: frame.width,
      height: trackH)
    let trackColors = SequoiaTrackColors.of(theme.colorScheme)
    let knobColors = SliderKnobColors.of(theme.colorScheme)

    var ops: [DrawOp] = []
    let unfilledTrack =
      state.isDisabled ? scaleAlpha(trackColors.unfilled, by: 0.5) : trackColors.unfilled
    ops.append(.fillRoundedRect(trackRect, cornerRadius: trackRadius, unfilledTrack))
    ops.append(
      .innerBorder(
        trackRect, cornerRadius: trackRadius, continuous: false, width: sequoiaHairlineWidth,
        stops: trackColors.unfilledBorder))

    let knob = knobRect(
      for: resolvedValue, in: frame, range: range, step: step, size: size, theme: theme)
    let filledWidth = max(0, min(frame.width, (knob.x + knob.width * 0.5) - frame.x))
    if progress > 0 && filledWidth > 0 {
      let activeFill: Color
      if state.isDisabled {
        activeFill = scaleAlpha(trackColors.filled, by: 0.35)
      } else if !state.appearsActive {
        activeFill = theme.colors.trackInactive
      } else {
        activeFill = trackColors.filled
      }
      let activeRect = Rect(
        x: trackRect.x,
        y: trackRect.y,
        width: filledWidth,
        height: trackH)
      ops.append(.fillRoundedRect(activeRect, cornerRadius: trackRadius, activeFill))
    }

    let knobRadius = knob.width * 0.5
    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: knob.x - outset,
        y: knob.y - outset,
        width: knob.width + outset * 2,
        height: knob.height + outset * 2)
      ops.append(
        .strokeRoundedRect(
          ringRect,
          cornerRadius: knobRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    if !state.isDisabled {
      ops.append(
        .blurShadow(
          knob,
          cornerRadius: knobRadius,
          continuous: false,
          offset: Point(x: 0, y: 1),
          blurSigma: 2.0,
          spread: 0,
          theme.colors.shadowColor))
    }
    let knobFill: Color
    if state.isDisabled {
      knobFill = scaleAlpha(knobColors.fill, by: 0.6)
    } else if state.isPressed {
      knobFill = blendColors(knobColors.fill, .black, t: 0.1)
    } else {
      knobFill = knobColors.fill
    }
    // A gradient of one color, as its rect is put on whole device pixels like the hairline's, at any value.
    ops.append(
      .fillLinearGradient(
        knob, cornerRadius: knobRadius, continuous: false,
        start: Point(x: knob.x, y: knob.y),
        end: Point(x: knob.x, y: knob.maxY),
        stops: VerticalGradient(knobFill).stops))
    ops.append(
      .innerBorder(
        knob, cornerRadius: knobRadius, continuous: false, width: sequoiaHairlineWidth,
        stops: knobColors.border))

    let actions: Set<AccessibilityAction> = state.isDisabled ? [] : [.setValue, .focus]
    let accessibility = AccessibilityInfo(
      role: .group,
      label: label,
      value: formatControlNumber(resolvedValue),
      bounds: frame,
      actions: actions)

    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }
}
