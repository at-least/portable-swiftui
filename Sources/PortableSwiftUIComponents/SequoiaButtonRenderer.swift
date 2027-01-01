public import PortableSwiftUI

/// The looks of a macOS 15 Sequoia button: a bordered one on the control fill, a prominent one filled with the accent
/// blue gradient, and a plain one with no fill until it is hovered or pressed. What a destructive button looks like
/// is its `ButtonRole`, not a style: a prominent one is filled with the accent blue like any prominent one, and a
/// bordered or plain one writes its title in the destructive color.
public enum SequoiaButtonStyle: String, CaseIterable, Hashable, Sendable {
  case bordered
  case borderedProminent
  case plain
}

/// Pure-Swift renderer for macOS 15 Sequoia push buttons, emitting `[DrawOp]` and `AccessibilityInfo`.
///
/// The bezel, the fill with its inner border and its shadow, is painted half a point inside the top and the bottom of
/// a frame at least 20 pt tall, centered in it, and the focus ring goes around the bezel; the frame stays the
/// accessibility bounds and the title's capitals are centered in the bezel. The colors are the sRGB ones measured of
/// macOS 15.7.7, Light and Dark. In a window that is not active a prominent button is painted as a bordered one.
public struct SequoiaButtonRenderer: Sendable {
  public init() {}

  /// How far the bezel lies inside the top and the bottom of a frame tall enough for it.
  public static let bezelInset: Double = 0.5

  /// The shortest frame whose bezel is inset; a shorter one is its own bezel.
  public static let bezelInsetMinimumHeight: Double = 20

  /// The width of the inner border of every bezel that has one.
  public static let borderWidth: Double = 0.5

  /// The rect of the bezel: `frame`, inset by `bezelInset` at the top and the bottom where it is at least
  /// `bezelInsetMinimumHeight` tall, and `frame` itself where it is shorter.
  public static func bezelRect(for frame: Rect) -> Rect {
    guard frame.height >= bezelInsetMinimumHeight else { return frame }
    return Rect(
      x: frame.x,
      y: frame.y + bezelInset,
      width: frame.width,
      height: frame.height - bezelInset * 2)
  }

  /// Draws the button titled `title` in `frame`, the title's capital letters centered in the bezel by what
  /// `textMeasurer` measures of them. A `role` of `.destructive` recolors the title of a bordered or plain button,
  /// as `SequoiaButtonStyle` says; a prominent one looks the same whatever its role, and `.cancel` and `nil` look the
  /// same.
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
    let bezelRect = Self.bezelRect(for: frame)
    let look = Self.look(for: style, role: role, state: state, theme: theme)
    let bezel = look.bezel
    var ops: [DrawOp] = []

    if let shadow = bezel.shadow {
      ops.append(
        .blurShadow(
          bezelRect,
          cornerRadius: cornerRadius,
          continuous: true,
          offset: shadow.offset,
          blurSigma: shadow.blurSigma,
          spread: 0,
          shadow.color))
    }

    switch bezel.fill {
    case .solid(let color):
      ops.append(.fillSquircle(bezelRect, cornerRadius: cornerRadius, color))
    case .gradient(let stops):
      ops.append(
        .fillLinearGradient(
          bezelRect,
          cornerRadius: cornerRadius,
          continuous: true,
          start: Point(x: bezelRect.x, y: bezelRect.y),
          end: Point(x: bezelRect.x, y: bezelRect.maxY),
          stops: stops))
    case nil:
      break
    }

    if let border = bezel.border {
      ops.append(
        .innerBorder(
          bezelRect, cornerRadius: cornerRadius, continuous: true, width: Self.borderWidth,
          stops: border))
    }

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: bezelRect.x - outset,
        y: bezelRect.y - outset,
        width: bezelRect.width + outset * 2,
        height: bezelRect.height + outset * 2)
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
        color: look.textColor)
      let textX = frame.x + metrics.horizontalPadding
      let textWidth = max(0, frame.width - metrics.horizontalPadding * 2)
      let textMetrics = textMeasurer.measureMetrics(title, style: textStyle, proposedWidth: nil)
      let textY =
        bezelRect.y + (bezelRect.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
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

  /// The weight of the title: semibold on a prominent button of either role, as its width is measured too, and
  /// regular on a bordered or plain one.
  public func titleWeight(for style: SequoiaButtonStyle, role: ButtonRole? = nil) -> FontWeight {
    style == .borderedProminent ? .semibold : .regular
  }

  // MARK: - What a button is painted with

  /// What a button paints: its bezel, and the color of its title.
  private struct Look {
    var bezel: Bezel
    var textColor: Color
  }

  /// What a bezel is painted with, in the order it is painted: the shadow, the fill and the inner border.
  private struct Bezel {
    var shadow: Shadow? = nil
    var fill: Fill? = nil
    var border: [GradientStop]? = nil
  }

  /// The shadow a bezel casts.
  private struct Shadow {
    var offset: Point
    var blurSigma: Double
    var color: Color

    /// The shadow a bezel casts half a point below itself.
    init(blurSigma: Double, color: Color) {
      self.offset = Point(x: 0, y: 0.5)
      self.blurSigma = blurSigma
      self.color = color
    }
  }

  private enum Fill {
    case solid(Color)
    /// A gradient from the top of the bezel to its bottom.
    case gradient([GradientStop])
  }

  /// The colors of one appearance, measured of macOS 15.7.7 in sRGB; the Light hover and pressed fills of a bordered
  /// button are the theme's own shades.
  private struct Palette {
    var borderedFill: Color
    var borderedFillHover: Color
    var borderedFillPressed: Color
    var borderedFillDisabled: Color
    var borderedBorder: [GradientStop]
    var borderedBorderDisabled: [GradientStop]
    var borderedShadow: Color
    var prominentStops: [GradientStop]
    var prominentBorder: [GradientStop]
    var prominentShadow: Color

    static func of(_ theme: SequoiaTheme) -> Palette {
      switch theme.colorScheme {
      case .light:
        Palette(
          borderedFill: srgb(0xFF_FF_FF),
          borderedFillHover: theme.colors.controlFillHover,
          borderedFillPressed: theme.colors.controlFillPressed,
          borderedFillDisabled: srgb(0xF6_F6_F6),
          borderedBorder: vertical(srgb(0xDC_DC_DC), srgb(0xBB_BB_BB)),
          borderedBorderDisabled: vertical(srgb(0xE0_E0_E0), srgb(0xD0_D0_D0)),
          borderedShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.10),
          prominentStops: vertical(srgb(0x28_7D_FF), srgb(0x01_64_FF)),
          prominentBorder: vertical(
            Color(red: 1, green: 1, blue: 1, opacity: 0.18),
            Color(red: 0, green: 0, blue: 0, opacity: 0.12)),
          prominentShadow: Color(red: 0, green: 0.306, blue: 0.769, opacity: 0.24))
      case .dark:
        Palette(
          borderedFill: srgb(0x5F_5F_5F),
          borderedFillHover: srgb(0x6B_6B_6B),
          borderedFillPressed: srgb(0x78_78_78),
          borderedFillDisabled: srgb(0x4C_4C_4C),
          borderedBorder: vertical(srgb(0x7F_7F_7F), srgb(0x55_55_55)),
          borderedBorderDisabled: vertical(srgb(0x5B_5B_5B), srgb(0x44_44_44)),
          borderedShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.38),
          prominentStops: vertical(srgb(0x17_68_E5), srgb(0x14_5C_CC)),
          prominentBorder: vertical(srgb(0x5D_96_EE), srgb(0x10_49_A6)),
          prominentShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.42))
      }
    }
  }

  /// How far a hovered prominent gradient is blended toward white, and a pressed one toward black. Not measured: a
  /// slight lightening and darkening, as macOS 15.7.7 shows.
  private static let prominentHoverLightening = 0.10
  private static let prominentPressDarkening = 0.12

  private static func look(
    for style: SequoiaButtonStyle,
    role: ButtonRole?,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Look {
    let palette = Palette.of(theme)
    let bezel: Bezel
    let textColor: Color
    switch style {
    case .borderedProminent where state.appearsActive:
      bezel = prominent(state: state, palette: palette)
      textColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelOnAccent
    case .borderedProminent:
      // In a window that is not active a prominent button is painted as a bordered one, its title in the primary
      // color whatever its role.
      bezel = bordered(state: state, palette: palette)
      textColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
    case .bordered:
      bezel = bordered(state: state, palette: palette)
      textColor = titleColor(role: role, state: state, theme: theme)
    case .plain:
      var plain = Bezel()
      if !state.isDisabled {
        if state.isPressed {
          plain.fill = .solid(theme.colors.controlFillPressed)
        } else if state.isHovered {
          plain.fill = .solid(theme.colors.segmentedBackground)
        }
      }
      bezel = plain
      textColor = titleColor(role: role, state: state, theme: theme)
    }
    return Look(bezel: bezel, textColor: textColor)
  }

  /// A bordered button's bezel: filled and hairlined in its state's colors, casting its shadow where it is neither
  /// pressed nor disabled.
  private static func bordered(state: ControlState, palette: Palette) -> Bezel {
    var bezel = Bezel()
    if state.isDisabled {
      bezel.fill = .solid(palette.borderedFillDisabled)
      bezel.border = palette.borderedBorderDisabled
      return bezel
    }
    if state.isPressed {
      bezel.fill = .solid(palette.borderedFillPressed)
    } else {
      bezel.fill = .solid(state.isHovered ? palette.borderedFillHover : palette.borderedFill)
      bezel.shadow = Shadow(blurSigma: 1.0, color: palette.borderedShadow)
    }
    bezel.border = palette.borderedBorder
    return bezel
  }

  /// A prominent button's bezel in an active window: the accent gradient under its hairline, casting its shadow
  /// where it is not pressed; disabled, it is the disabled bordered bezel.
  private static func prominent(state: ControlState, palette: Palette) -> Bezel {
    var bezel = Bezel()
    if state.isDisabled {
      bezel.fill = .solid(palette.borderedFillDisabled)
      bezel.border = palette.borderedBorderDisabled
      return bezel
    }
    if state.isPressed {
      bezel.fill = .gradient(
        palette.prominentStops.map { blended($0, toward: .black, by: prominentPressDarkening) })
    } else {
      if state.isHovered {
        bezel.fill = .gradient(
          palette.prominentStops.map { blended($0, toward: .white, by: prominentHoverLightening) })
      } else {
        bezel.fill = .gradient(palette.prominentStops)
      }
      bezel.shadow = Shadow(blurSigma: 1.5, color: palette.prominentShadow)
    }
    bezel.border = palette.prominentBorder
    return bezel
  }

  /// The title color of a bordered or plain button: the label's disabled color when it is disabled, the destructive
  /// color for a destructive one, and the primary label color otherwise.
  private static func titleColor(role: ButtonRole?, state: ControlState, theme: SequoiaTheme)
    -> Color
  {
    if state.isDisabled { return theme.colors.labelDisabled }
    return role == .destructive ? theme.colors.destructive : theme.colors.labelPrimary
  }

  private static func blended(_ stop: GradientStop, toward color: Color, by t: Double)
    -> GradientStop
  {
    GradientStop(color: blendColors(stop.color, color, t: t), location: stop.location)
  }

  /// The gradient from `top` at 0 to `bottom` at 1.
  private static func vertical(_ top: Color, _ bottom: Color) -> [GradientStop] {
    [GradientStop(color: top, location: 0), GradientStop(color: bottom, location: 1)]
  }

  /// The sRGB color that `#RRGGBB` names, each byte over 255.
  private static func srgb(_ rgb: UInt32, opacity: Double = 1) -> Color {
    Color(
      red: Double((rgb >> 16) & 0xFF) / 255.0,
      green: Double((rgb >> 8) & 0xFF) / 255.0,
      blue: Double(rgb & 0xFF) / 255.0,
      opacity: opacity)
  }
}
