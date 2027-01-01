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

/// The colors at the top and the bottom of a fill that shades from one to the other down a shape.
private struct VerticalGradient: Hashable, Sendable {
  var top: Color
  var bottom: Color

  /// A fill of one color.
  init(_ color: Color) {
    self.top = color
    self.bottom = color
  }

  init(top: Color, bottom: Color) {
    self.top = top
    self.bottom = bottom
  }

  var stops: [GradientStop] {
    [GradientStop(color: top, location: 0), GradientStop(color: bottom, location: 1)]
  }

  /// Each color the blend of this one's and `other`'s beside it at `t`.
  func blended(with other: VerticalGradient, t: Double) -> VerticalGradient {
    VerticalGradient(
      top: blendColors(top, other.top, t: t),
      bottom: blendColors(bottom, other.bottom, t: t))
  }

  /// Each color with its opacity times `factor`.
  func scaledAlpha(by factor: Double) -> VerticalGradient {
    VerticalGradient(
      top: scaleAlpha(top, by: factor), bottom: scaleAlpha(bottom, by: factor))
  }

  /// Each color as the theme makes its pressed accent of its accent: 16 % of the way to black in
  /// Light and to white in Dark (`AccentColor.pressedColor(for:)`).
  func pressed(in scheme: ColorScheme) -> VerticalGradient {
    let toward = scheme == .light ? Color.black : Color.white
    return VerticalGradient(
      top: blendColors(top, toward, t: 0.16),
      bottom: blendColors(bottom, toward, t: 0.16))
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
    switchOffFill: sRGB(0xD6, 0xD6, 0xD6),
    switchOffFillHover: sRGB(0xCC, 0xCC, 0xCC),
    switchOffBorder: VerticalGradient(top: sRGB(0xBD, 0xBD, 0xBD), bottom: sRGB(0xCC, 0xCC, 0xCC)),
    switchOnFill: VerticalGradient(top: sRGB(0x00, 0x72, 0xEF), bottom: sRGB(0x26, 0x8B, 0xF6)),
    switchOnBorder: VerticalGradient(top: sRGB(0x00, 0x5D, 0xC2), bottom: sRGB(0x1D, 0x7B, 0xE0)),
    knobFill: sRGB(0xFF, 0xFF, 0xFF),
    knobBorder: VerticalGradient(top: sRGB(0xD5, 0xD5, 0xD5), bottom: sRGB(0xB0, 0xB0, 0xB0)),
    checkboxOffFill: sRGB(0xFF, 0xFF, 0xFF),
    checkboxOffBorder: VerticalGradient(
      top: sRGB(0xDC, 0xDC, 0xDC), bottom: sRGB(0xBB, 0xBB, 0xBB)),
    checkboxOnFill: VerticalGradient(top: sRGB(0x25, 0x8F, 0xFF), bottom: sRGB(0x00, 0x7A, 0xFF)),
    checkboxOnBorder: VerticalGradient(
      top: Color.white.opacity(0.18), bottom: Color.black.opacity(0.12)))

  static let dark = TogglePalette(
    switchOffFill: sRGB(0x47, 0x47, 0x47),
    switchOffFillHover: sRGB(0x52, 0x52, 0x52),
    switchOffBorder: VerticalGradient(top: sRGB(0x63, 0x63, 0x63), bottom: sRGB(0x40, 0x40, 0x40)),
    switchOnFill: VerticalGradient(top: sRGB(0x1E, 0x65, 0xD0), bottom: sRGB(0x21, 0x6F, 0xE6)),
    switchOnBorder: VerticalGradient(top: sRGB(0x33, 0x73, 0xD4), bottom: sRGB(0x35, 0x7C, 0xE9)),
    knobFill: sRGB(0xE8, 0xE8, 0xE8),
    knobBorder: VerticalGradient(top: Color.white.opacity(0.35), bottom: Color.black.opacity(0.25)),
    checkboxOffFill: sRGB(0x5F, 0x5F, 0x5F),
    checkboxOffBorder: VerticalGradient(
      top: sRGB(0x7F, 0x7F, 0x7F), bottom: sRGB(0x55, 0x55, 0x55)),
    checkboxOnFill: VerticalGradient(top: sRGB(0x17, 0x68, 0xE4), bottom: sRGB(0x14, 0x5C, 0xCC)),
    checkboxOnBorder: VerticalGradient(top: sRGB(0x4A, 0x8C, 0xEB), bottom: sRGB(0x10, 0x49, 0xA6)))

  static func of(_ theme: SequoiaTheme) -> TogglePalette {
    theme.colorScheme == .light ? .light : .dark
  }
}

/// The sRGB color of a display's three bytes, each as its share of 255.
private func sRGB(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Color {
  Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
}
