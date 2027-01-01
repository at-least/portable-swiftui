public import PortableSwiftUI

/// The looks of a macOS 15 Sequoia button: a bordered one on the control fill, a prominent one filled with the accent
/// color, and a plain one with no fill until it is hovered or pressed. What a destructive button looks like is its
/// `ButtonRole`, not a style: a prominent one is filled with the destructive color, and a bordered or plain one
/// writes its title in it.
public enum SequoiaButtonStyle: String, CaseIterable, Hashable, Sendable {
  case bordered
  case borderedProminent
  case plain
}

/// Pure-Swift renderer for macOS 15 Sequoia push buttons, emitting `[DrawOp]` and `AccessibilityInfo`.
public struct SequoiaButtonRenderer: Sendable {
  public init() {}

  /// Draws the button titled `title` in `frame`, the title's capital letters centered in it by what `textMeasurer`
  /// measures of them. A `role` of `.destructive` recolors the fill of a prominent button and the title of a bordered or
  /// plain one, as `SequoiaButtonStyle` says; `.cancel` and `nil` look the same.
  @MainActor
  public func render(
    title: String,
    style: SequoiaButtonStyle = .bordered,
    role: ButtonRole? = nil,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let metrics = theme.metrics(for: size)
    let cornerRadius = theme.radii.control(for: size)
    var ops: [DrawOp] = []

    let fillColor = resolveFillColor(style: style, role: role, state: state, theme: theme)
    let borderColor = resolveBorderColor(style: style, role: role, state: state, theme: theme)
    let textColor = resolveTextColor(style: style, role: role, state: state, theme: theme)

    if let fillColor {
      if style != .plain && !state.isDisabled && !state.isPressed {
        // An accent prominent button casts the deeper shadow of the two; a bordered button and a destructive prominent
        // one the shallower.
        let castsProminentShadow = style == .borderedProminent && role != .destructive
        ops.append(
          .blurShadow(
            frame,
            cornerRadius: cornerRadius,
            continuous: true,
            offset: Point(x: 0, y: castsProminentShadow ? 1.0 : 0.5),
            blurRadius: castsProminentShadow ? 2.5 : 1.5,
            spread: 0,
            theme.colors.shadowColor))
      }
      ops.append(.fillSquircle(frame, cornerRadius: cornerRadius, fillColor))
    }

    if let borderColor {
      ops.append(
        .strokeSquircle(frame, cornerRadius: cornerRadius, lineWidth: 1, borderColor))
    }

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: frame.x - outset,
        y: frame.y - outset,
        width: frame.width + outset * 2,
        height: frame.height + outset * 2)
      ops.append(
        .strokeSquircle(
          ringRect,
          cornerRadius: cornerRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    if !title.isEmpty {
      let textStyle = TextStyle(
        families: theme.typography.families,
        size: metrics.fontSize,
        weight: titleWeight(for: style, role: role),
        color: textColor)
      let textX = frame.x + metrics.horizontalPadding
      let textWidth = max(0, frame.width - metrics.horizontalPadding * 2)
      let textMetrics = textMeasurer.measureMetrics(title, style: textStyle, proposedWidth: nil)
      let textY = frame.y + (frame.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
      ops.append(.text(title, textStyle, at: Point(x: textX, y: textY), width: textWidth))
    }

    let actions: Set<AccessibilityAction> = state.isDisabled ? [] : [.press, .focus]
    let accessibility = AccessibilityInfo(
      role: .button,
      label: title,
      value: nil,
      bounds: frame,
      actions: actions)

    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  /// The weight of the title: semibold on an accent prominent button, medium on a destructive prominent one, and
  /// regular on a bordered or plain one.
  public func titleWeight(for style: SequoiaButtonStyle, role: ButtonRole? = nil) -> FontWeight {
    switch style {
    case .borderedProminent:
      role == .destructive ? .medium : .semibold
    case .bordered, .plain:
      .regular
    }
  }

  private func resolveFillColor(
    style: SequoiaButtonStyle,
    role: ButtonRole?,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color? {
    switch style {
    case .borderedProminent where role == .destructive:
      if state.isDisabled {
        return scaleAlpha(theme.colors.destructive, by: 0.35)
      }
      if !state.appearsActive {
        return theme.colors.controlFill
      }
      if state.isPressed {
        return theme.colors.destructivePressed
      }
      if state.isHovered {
        return blendColors(theme.colors.destructive, theme.colors.labelOnAccent, t: 0.08)
      }
      return theme.colors.destructive

    case .borderedProminent:
      if state.isDisabled {
        return theme.colors.controlFillDisabled
      }
      if !state.appearsActive {
        return theme.colors.controlFill
      }
      if state.isPressed {
        return theme.colors.accentPressed
      }
      if state.isHovered {
        return blendColors(theme.colors.accent, theme.colors.labelOnAccent, t: 0.08)
      }
      return theme.colors.accent

    case .bordered:
      if state.isDisabled {
        return theme.colors.controlFillDisabled
      }
      if state.isPressed {
        return theme.colors.controlFillPressed
      }
      if state.isHovered {
        return theme.colors.controlFillHover
      }
      return theme.colors.controlFill

    case .plain:
      if state.isDisabled {
        return nil
      }
      if state.isPressed {
        return theme.colors.controlFillPressed
      }
      if state.isHovered {
        return theme.colors.segmentedBackground
      }
      return nil
    }
  }

  private func resolveBorderColor(
    style: SequoiaButtonStyle,
    role: ButtonRole?,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color? {
    switch style {
    case .borderedProminent where role == .destructive:
      if state.isDisabled { return theme.colors.controlBorderDisabled }
      if !state.appearsActive { return theme.colors.controlBorder }
      return nil
    case .borderedProminent:
      if state.isDisabled { return theme.colors.controlBorderDisabled }
      if !state.appearsActive { return theme.colors.controlBorder }
      return scaleAlpha(theme.colors.labelOnAccent, by: 0.22)
    case .bordered:
      return state.isDisabled ? theme.colors.controlBorderDisabled : theme.colors.controlBorder
    case .plain:
      return nil
    }
  }

  private func resolveTextColor(
    style: SequoiaButtonStyle,
    role: ButtonRole?,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color {
    if state.isDisabled {
      return theme.colors.labelDisabled
    }
    switch style {
    case .borderedProminent:
      return state.appearsActive ? theme.colors.labelOnAccent : theme.colors.labelPrimary
    case .bordered, .plain:
      return role == .destructive ? theme.colors.destructive : theme.colors.labelPrimary
    }
  }
}
