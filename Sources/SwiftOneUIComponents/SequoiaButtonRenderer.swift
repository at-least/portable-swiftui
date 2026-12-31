public import SwiftOneUI

/// Visual roles for macOS 15 Sequoia buttons.
public enum SequoiaButtonStyle: String, CaseIterable, Hashable, Sendable {
  case `default`
  case bordered
  case borderedProminent
  case plain
  case destructive
}

/// Pure-Swift renderer for macOS 15 Sequoia push buttons, emitting `[DrawOp]` and `AccessibilityInfo`.
public struct SequoiaButtonRenderer: Sendable {
  public init() {}

  public func render(
    title: String,
    style: SequoiaButtonStyle = .bordered,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light
  ) -> RenderedControl {
    let metrics = theme.metrics(for: size)
    let cornerRadius = theme.radii.control(for: size)
    var ops: [DrawOp] = []

    let fillColor = resolveFillColor(style: style, state: state, theme: theme)
    let borderColor = resolveBorderColor(style: style, state: state, theme: theme)
    let textColor = resolveTextColor(style: style, state: state, theme: theme)

    if let fillColor {
      if style != .plain && !state.isDisabled && !state.isPressed {
        let isProminent = style == .default || style == .borderedProminent
        ops.append(
          .blurShadow(
            frame,
            cornerRadius: cornerRadius,
            continuous: true,
            offset: Point(x: 0, y: isProminent ? 1.0 : 0.5),
            blurRadius: isProminent ? 2.5 : 1.5,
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
      let weight: FontWeight =
        switch style {
        case .default: .semibold
        case .borderedProminent, .destructive: .medium
        case .bordered, .plain: .regular
        }
      let textStyle = TextStyle(
        families: theme.typography.families,
        size: metrics.fontSize,
        weight: weight,
        color: textColor)
      let textX = frame.x + metrics.horizontalPadding
      let textWidth = max(0, frame.width - metrics.horizontalPadding * 2)
      let lineHeight = sequoiaControlLineHeight(for: metrics.fontSize)
      let textY = frame.y + max(0, (frame.height - lineHeight) * 0.5)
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

  private func resolveFillColor(
    style: SequoiaButtonStyle,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color? {
    switch style {
    case .default, .borderedProminent:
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

    case .destructive:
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
    }
  }

  private func resolveBorderColor(
    style: SequoiaButtonStyle,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color? {
    switch style {
    case .default:
      if state.isDisabled { return theme.colors.controlBorderDisabled }
      if !state.appearsActive { return theme.colors.controlBorder }
      return scaleAlpha(theme.colors.labelOnAccent, by: 0.22)
    case .borderedProminent, .destructive:
      if state.isDisabled { return theme.colors.controlBorderDisabled }
      if !state.appearsActive { return theme.colors.controlBorder }
      return nil
    case .bordered:
      return state.isDisabled ? theme.colors.controlBorderDisabled : theme.colors.controlBorder
    case .plain:
      return nil
    }
  }

  private func resolveTextColor(
    style: SequoiaButtonStyle,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color {
    if state.isDisabled {
      return theme.colors.labelDisabled
    }
    switch style {
    case .default, .borderedProminent, .destructive:
      return state.appearsActive ? theme.colors.labelOnAccent : theme.colors.labelPrimary
    case .bordered, .plain:
      return theme.colors.labelPrimary
    }
  }
}
