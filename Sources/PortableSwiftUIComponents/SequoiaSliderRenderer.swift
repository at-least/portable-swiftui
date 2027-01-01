public import PortableSwiftUI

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

    var ops: [DrawOp] = []
    let backgroundTrackColor =
      state.isDisabled ? scaleAlpha(theme.colors.trackOff, by: 0.5) : theme.colors.trackOff
    ops.append(.fillRoundedRect(trackRect, cornerRadius: trackRadius, backgroundTrackColor))

    let knob = knobRect(
      for: resolvedValue, in: frame, range: range, step: step, size: size, theme: theme)
    let filledWidth = max(0, min(frame.width, (knob.x + knob.width * 0.5) - frame.x))
    if progress > 0 && filledWidth > 0 {
      let activeFill: Color
      if state.isDisabled {
        activeFill = scaleAlpha(theme.colors.accent, by: 0.35)
      } else if !state.appearsActive {
        activeFill = theme.colors.trackInactive
      } else {
        activeFill = theme.colors.accent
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
          offset: Point(x: 0, y: 1.0),
          blurRadius: 2.5,
          spread: 0,
          theme.colors.shadowColor))
    }
    let knobColor: Color
    if state.isDisabled {
      knobColor = scaleAlpha(theme.colors.knobFill, by: 0.6)
    } else if state.isPressed {
      knobColor = blendColors(theme.colors.knobFill, theme.colors.controlFillPressed, t: 0.5)
    } else {
      knobColor = theme.colors.knobFill
    }
    ops.append(.fillRoundedRect(knob, cornerRadius: knobRadius, knobColor))
    ops.append(
      .strokeRoundedRect(knob, cornerRadius: knobRadius, lineWidth: 0.5, theme.colors.knobBorder))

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
