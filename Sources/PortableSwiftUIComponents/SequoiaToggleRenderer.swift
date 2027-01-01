public import PortableSwiftUI

/// Visual styles for macOS 15 Sequoia toggles.
public enum SequoiaToggleStyle: String, CaseIterable, Hashable, Sendable {
  case `switch`
  case checkbox
}

/// Pure-Swift renderer for macOS 15 Sequoia switches and checkboxes, supporting continuous `thumbProgress` (`0...1`)
/// for smooth transitions driven by `AnimationTicker`. The label's capital letters are centered beside the indicator by
/// what the `textMeasurer` given to `render` measures of them.
public struct SequoiaToggleRenderer: Sendable {
  /// The space between the indicator and the label beside it.
  public static let labelGap: Double = 6

  public init() {}

  @MainActor
  public func render(
    label: String,
    isOn: Bool,
    style: SequoiaToggleStyle = .switch,
    thumbProgress: Double? = nil,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let progress = min(1, max(0, thumbProgress ?? (isOn ? 1 : 0)))
    let metrics = theme.metrics(for: size)
    var ops: [DrawOp] = []
    let indicatorMaxX: Double

    switch style {
    case .switch:
      indicatorMaxX = drawSwitch(
        progress: progress,
        metrics: metrics,
        state: state,
        frame: frame,
        theme: theme,
        into: &ops)
    case .checkbox:
      indicatorMaxX = drawCheckbox(
        progress: progress,
        size: size,
        metrics: metrics,
        state: state,
        frame: frame,
        theme: theme,
        into: &ops)
    }

    if !label.isEmpty {
      let textX = indicatorMaxX + Self.labelGap
      let textWidth = max(0, frame.maxX - textX)
      if textWidth > 0 {
        let textStyle = TextStyle(
          families: theme.typography.families,
          size: metrics.fontSize,
          weight: .regular,
          color: state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary)
        let textMetrics = textMeasurer.measureMetrics(label, style: textStyle, proposedWidth: nil)
        let textY = frame.y + (frame.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
        ops.append(.text(label, textStyle, at: Point(x: textX, y: textY), width: textWidth))
      }
    }

    let actions: Set<AccessibilityAction> = state.isDisabled ? [] : [.press, .focus]
    let accessibility = AccessibilityInfo(
      role: .button,
      label: label,
      value: isOn ? "on" : "off",
      bounds: frame,
      actions: actions)

    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  private func drawSwitch(
    progress: Double,
    metrics: SequoiaControlMetrics,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) -> Double {
    let trackW = metrics.switchWidth
    let trackH = metrics.switchHeight
    let trackRect = Rect(
      x: frame.x,
      y: frame.y + (frame.height - trackH) * 0.5,
      width: trackW,
      height: trackH)
    let trackRadius = trackH * 0.5

    let offColor =
      state.isHovered && !state.isDisabled ? theme.colors.trackOffHover : theme.colors.trackOff
    let onColor: Color
    if !state.appearsActive {
      onColor = theme.colors.trackInactive
    } else if state.isPressed {
      onColor = theme.colors.accentPressed
    } else {
      onColor = theme.colors.accent
    }

    var trackColor = blendColors(offColor, onColor, t: progress)
    if state.isDisabled {
      trackColor = scaleAlpha(trackColor, by: 0.45)
    }

    ops.append(.fillRoundedRect(trackRect, cornerRadius: trackRadius, trackColor))
    ops.append(
      .strokeRoundedRect(
        trackRect,
        cornerRadius: trackRadius,
        lineWidth: 0.5,
        state.isDisabled ? theme.colors.controlBorderDisabled : theme.colors.controlBorder))

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: trackRect.x - outset,
        y: trackRect.y - outset,
        width: trackRect.width + outset * 2,
        height: trackRect.height + outset * 2)
      ops.append(
        .strokeSquircle(
          ringRect,
          cornerRadius: trackRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    let knobSize = metrics.switchKnobDiameter
    let inset = (trackH - knobSize) * 0.5
    let travel = max(0, trackW - knobSize - inset * 2)
    let knobRect = Rect(
      x: trackRect.x + inset + travel * progress,
      y: trackRect.y + inset,
      width: knobSize,
      height: knobSize)
    let knobRadius = knobSize * 0.5

    if !state.isDisabled {
      ops.append(
        .blurShadow(
          knobRect,
          cornerRadius: knobRadius,
          continuous: false,
          offset: Point(x: 0, y: 1.0),
          blurRadius: 2.0,
          spread: 0,
          theme.colors.shadowColor))
    }
    let knobFill =
      state.isDisabled ? scaleAlpha(theme.colors.knobFill, by: 0.6) : theme.colors.knobFill
    ops.append(.fillRoundedRect(knobRect, cornerRadius: knobRadius, knobFill))
    ops.append(
      .strokeRoundedRect(
        knobRect,
        cornerRadius: knobRadius,
        lineWidth: 0.5,
        theme.colors.knobBorder))

    return trackRect.maxX
  }

  private func drawCheckbox(
    progress: Double,
    size: ControlSize,
    metrics: SequoiaControlMetrics,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) -> Double {
    let boxSize = metrics.checkboxSize
    let boxRect = Rect(
      x: frame.x,
      y: frame.y + (frame.height - boxSize) * 0.5,
      width: boxSize,
      height: boxSize)
    let boxRadius = theme.radii.checkbox(for: size)

    let offFill: Color
    if state.isDisabled {
      offFill = theme.colors.controlFillDisabled
    } else if state.isPressed {
      offFill = theme.colors.controlFillPressed
    } else if state.isHovered {
      offFill = theme.colors.controlFillHover
    } else {
      offFill = theme.colors.controlFill
    }

    let onFill: Color
    if state.isDisabled {
      onFill = scaleAlpha(theme.colors.accent, by: 0.4)
    } else if !state.appearsActive {
      onFill = theme.colors.trackInactive
    } else if state.isPressed {
      onFill = theme.colors.accentPressed
    } else {
      onFill = theme.colors.accent
    }

    let fillColor = blendColors(offFill, onFill, t: progress)
    ops.append(.fillSquircle(boxRect, cornerRadius: boxRadius, fillColor))

    if progress < 1.0 || state.isDisabled || !state.appearsActive {
      ops.append(
        .strokeSquircle(
          boxRect,
          cornerRadius: boxRadius,
          lineWidth: 1,
          state.isDisabled ? theme.colors.controlBorderDisabled : theme.colors.controlBorder))
    }

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: boxRect.x - outset,
        y: boxRect.y - outset,
        width: boxRect.width + outset * 2,
        height: boxRect.height + outset * 2)
      ops.append(
        .strokeSquircle(
          ringRect,
          cornerRadius: boxRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    if progress > 0.01 {
      let glyphBaseColor =
        state.appearsActive ? theme.colors.labelOnAccent : theme.colors.labelPrimary
      let glyphColor = scaleAlpha(
        glyphBaseColor,
        by: progress * (state.isDisabled ? 0.5 : 1.0))
      let stroke = max(1.3, boxSize * 0.13)
      let corner = stroke * 0.5
      let pivotX = boxRect.x + boxSize * 0.42
      let pivotY = boxRect.y + boxSize * 0.67
      let shortLength = boxSize * 0.28
      let longLength = boxSize * 0.50

      // Short left leg angled downward-right to the checkmark vertex.
      ops.append(.save)
      ops.append(.translate(x: pivotX, y: pivotY))
      ops.append(.rotate(degrees: 45))
      ops.append(
        .fillRoundedRect(
          Rect(x: -shortLength + corner, y: -corner, width: shortLength, height: stroke),
          cornerRadius: corner,
          glyphColor))
      ops.append(.restore)

      // Long right leg angled upward-right from the checkmark vertex.
      ops.append(.save)
      ops.append(.translate(x: pivotX, y: pivotY))
      ops.append(.rotate(degrees: -45))
      ops.append(
        .fillRoundedRect(
          Rect(x: -corner, y: -corner, width: longLength, height: stroke),
          cornerRadius: corner,
          glyphColor))
      ops.append(.restore)
    }

    return boxRect.maxX
  }
}
