public import PortableSwiftUI

/// Visual styles for macOS 15 Sequoia toggles.
public enum SequoiaToggleStyle: String, CaseIterable, Hashable, Sendable {
  case `switch`
  case checkbox
}

/// Pure-Swift renderer for macOS 15 Sequoia switches and checkboxes, supporting continuous
/// `thumbProgress` (`0...1`) for smooth transitions driven by `AnimationTicker`. A switch stands at
/// the right of its label and a checkbox at the left of its; the label's capital letters are
/// centered beside the indicator by what the `textMeasurer` given to `render` measures of them.
public struct SequoiaToggleRenderer: Sendable {
  /// The space between a checkbox and the label on its right.
  public static let labelGap: Double = 6

  /// The space between a switch's label on its left and the switch.
  public static let switchLabelGap: Double = 9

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
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary)
    var ops: [DrawOp] = []

    switch style {
    case .switch:
      let trackRect = drawSwitch(
        progress: progress, metrics: metrics, state: state, frame: frame, theme: theme, into: &ops)
      drawLabel(
        label, style: textStyle,
        in: Rect(
          x: frame.x, y: frame.y,
          width: max(0, trackRect.x - Self.switchLabelGap - frame.x), height: frame.height),
        measurer: textMeasurer, into: &ops)
    case .checkbox:
      let boxRect = drawCheckbox(
        progress: progress, size: size, metrics: metrics, state: state, frame: frame, theme: theme,
        into: &ops)
      drawLabel(
        label, style: textStyle,
        in: Rect(
          x: boxRect.maxX + Self.labelGap, y: frame.y,
          width: max(0, frame.maxX - boxRect.maxX - Self.labelGap), height: frame.height),
        measurer: textMeasurer, into: &ops)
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

  /// Writes `label` from the left of `rect`, its capitals centered on `rect`'s middle, where `rect`
  /// has a width.
  @MainActor
  private func drawLabel(
    _ label: String, style: TextStyle, in rect: Rect, measurer: any TextMeasurer,
    into ops: inout [DrawOp]
  ) {
    guard !label.isEmpty, rect.width > 0 else { return }
    let textMetrics = measurer.measureMetrics(label, style: style, proposedWidth: nil)
    let textY = rect.y + (rect.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
    ops.append(.text(label, style, at: Point(x: rect.x, y: textY), width: rect.width))
  }

  private func drawSwitch(
    progress: Double,
    metrics: SequoiaControlMetrics,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) -> Rect {
    let palette = TogglePalette.of(theme)
    let trackW = metrics.switchWidth
    let trackH = metrics.switchHeight
    let trackRect = Rect(
      x: frame.maxX - trackW,
      y: frame.y + (frame.height - trackH) * 0.5,
      width: trackW,
      height: trackH)
    let trackRadius = trackH * 0.5

    let offFill = VerticalGradient(
      state.isHovered && !state.isDisabled ? palette.switchOffFillHover : palette.switchOffFill)
    let onFill: VerticalGradient
    if !state.appearsActive {
      onFill = VerticalGradient(theme.colors.trackInactive)
    } else if state.isPressed {
      onFill = palette.switchOnFill.pressed(in: theme.colorScheme)
    } else {
      onFill = palette.switchOnFill
    }
    var fill = offFill.blended(with: onFill, t: progress)
    if state.isDisabled {
      fill = fill.scaledAlpha(by: 0.45)
    }
    let border =
      state.isDisabled
      ? VerticalGradient(theme.colors.controlBorderDisabled)
      : palette.switchOffBorder.blended(with: palette.switchOnBorder, t: progress)

    ops.append(
      .fillLinearGradient(
        trackRect, cornerRadius: trackRadius, continuous: false,
        start: Point(x: trackRect.x, y: trackRect.y),
        end: Point(x: trackRect.x, y: trackRect.maxY),
        stops: fill.stops))
    ops.append(
      .innerBorder(
        trackRect, cornerRadius: trackRadius, continuous: false, width: 0.5, stops: border.stops))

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
          offset: Point(x: 0, y: 0.5),
          blurSigma: 1.5,
          spread: 0,
          theme.colors.shadowColor))
    }
    let knobFill = state.isDisabled ? scaleAlpha(palette.knobFill, by: 0.6) : palette.knobFill
    ops.append(
      .fillLinearGradient(
        knobRect, cornerRadius: knobRadius, continuous: false,
        start: Point(x: knobRect.x, y: knobRect.y),
        end: Point(x: knobRect.x, y: knobRect.maxY),
        stops: VerticalGradient(knobFill).stops))
    ops.append(
      .innerBorder(
        knobRect, cornerRadius: knobRadius, continuous: false, width: 0.5,
        stops: palette.knobBorder.stops))
    return trackRect
  }

  private func drawCheckbox(
    progress: Double,
    size: ControlSize,
    metrics: SequoiaControlMetrics,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) -> Rect {
    let palette = TogglePalette.of(theme)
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
      offFill = palette.checkboxOffFill
    }

    let onFill: VerticalGradient
    if state.isDisabled {
      onFill = palette.checkboxOnFill.scaledAlpha(by: 0.4)
    } else if !state.appearsActive {
      onFill = VerticalGradient(theme.colors.trackInactive)
    } else if state.isPressed {
      onFill = palette.checkboxOnFill.pressed(in: theme.colorScheme)
    } else {
      onFill = palette.checkboxOnFill
    }

    let fill = VerticalGradient(offFill).blended(with: onFill, t: progress)
    let border =
      state.isDisabled
      ? VerticalGradient(theme.colors.controlBorderDisabled)
      : palette.checkboxOffBorder.blended(with: palette.checkboxOnBorder, t: progress)

    ops.append(
      .fillLinearGradient(
        boxRect, cornerRadius: boxRadius, continuous: true,
        start: Point(x: boxRect.x, y: boxRect.y),
        end: Point(x: boxRect.x, y: boxRect.maxY),
        stops: fill.stops))
    ops.append(
      .innerBorder(
        boxRect, cornerRadius: boxRadius, continuous: true, width: 0.5, stops: border.stops))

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

    return boxRect
  }
}

/// The fills and hairlines of a switch, its knob and a checkbox in Light and Dark, as macOS 15.7.7
/// draws them.
private struct TogglePalette: Hashable, Sendable {
  var switchOffFill: Color
  var switchOffFillHover: Color
  var switchOffBorder: VerticalGradient
  var switchOnFill: VerticalGradient
  var switchOnBorder: VerticalGradient
  var knobFill: Color
  var knobBorder: VerticalGradient
  var checkboxOffFill: Color
  var checkboxOffBorder: VerticalGradient
  var checkboxOnFill: VerticalGradient
  var checkboxOnBorder: VerticalGradient

  static let light = TogglePalette(
    switchOffFill: sequoiaSRGB(0xD6D6D6),
    switchOffFillHover: sequoiaSRGB(0xCCCCCC),
    switchOffBorder: VerticalGradient(top: sequoiaSRGB(0xBDBDBD), bottom: sequoiaSRGB(0xCCCCCC)),
    switchOnFill: VerticalGradient(top: sequoiaSRGB(0x0072EF), bottom: sequoiaSRGB(0x268BF6)),
    switchOnBorder: VerticalGradient(top: sequoiaSRGB(0x005DC2), bottom: sequoiaSRGB(0x1D7BE0)),
    knobFill: sequoiaSRGB(0xFFFFFF),
    knobBorder: VerticalGradient(top: sequoiaSRGB(0xD5D5D5), bottom: sequoiaSRGB(0xB0B0B0)),
    checkboxOffFill: sequoiaSRGB(0xFFFFFF),
    checkboxOffBorder: VerticalGradient(
      top: sequoiaSRGB(0xDCDCDC), bottom: sequoiaSRGB(0xBBBBBB)),
    checkboxOnFill: VerticalGradient(top: sequoiaSRGB(0x258FFF), bottom: sequoiaSRGB(0x007AFF)),
    checkboxOnBorder: VerticalGradient(
      top: Color.white.opacity(0.18), bottom: Color.black.opacity(0.12)))

  static let dark = TogglePalette(
    switchOffFill: sequoiaSRGB(0x474747),
    switchOffFillHover: sequoiaSRGB(0x525252),
    switchOffBorder: VerticalGradient(top: sequoiaSRGB(0x636363), bottom: sequoiaSRGB(0x404040)),
    switchOnFill: VerticalGradient(top: sequoiaSRGB(0x1E65D0), bottom: sequoiaSRGB(0x216FE6)),
    switchOnBorder: VerticalGradient(top: sequoiaSRGB(0x3373D4), bottom: sequoiaSRGB(0x357CE9)),
    knobFill: sequoiaSRGB(0xC9C9C9),
    knobBorder: VerticalGradient(top: Color.white.opacity(0.35), bottom: Color.black.opacity(0.25)),
    checkboxOffFill: sequoiaSRGB(0x5F5F5F),
    checkboxOffBorder: VerticalGradient(
      top: sequoiaSRGB(0x7F7F7F), bottom: sequoiaSRGB(0x555555)),
    checkboxOnFill: VerticalGradient(top: sequoiaSRGB(0x1768E4), bottom: sequoiaSRGB(0x145CCC)),
    checkboxOnBorder: VerticalGradient(top: sequoiaSRGB(0x4A8CEB), bottom: sequoiaSRGB(0x1049A6)))

  static func of(_ theme: SequoiaTheme) -> TogglePalette {
    theme.colorScheme == .light ? .light : .dark
  }
}
