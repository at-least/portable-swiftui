public import PortableSwiftUI

/// The looks of a macOS 15 Sequoia button: a bordered one on the control fill, a prominent one filled with the accent
/// blue gradient, a plain one with no fill until it is hovered or pressed, a borderless one that is its title alone
/// over a faint tint while hovered or pressed, and a link one whose title is in the accent color, underlined while it
/// is hovered or pressed. What a destructive button looks like is its `ButtonRole`, not a style: a prominent one is
/// filled with the accent blue like any prominent one, a link one is in the accent color like any link one, and a
/// bordered, plain or borderless one writes its title in the destructive color.
public enum SequoiaButtonStyle: String, CaseIterable, Hashable, Sendable {
  case bordered
  case borderedProminent
  case plain
  case borderless
  case link

  /// The style a `Button` takes where none is set, `.bordered`, as it is on the macOS 15 Sequoia desktop.
  public static var automatic: SequoiaButtonStyle { .bordered }
}

/// Pure-Swift renderer for macOS 15 Sequoia push buttons, emitting `[DrawOp]` and `AccessibilityInfo`.
///
/// The bezel, the fill with its inner border, fills the whole frame, with its shadow below it and the focus ring around
/// it; the title's capitals are centered in it. The colors are the sRGB ones measured of macOS 15.7.7, Light and Dark.
/// Of an accent other than blue nothing is measured: a prominent button is then filled with the theme's accent within
/// the hairline that shades any accent, as `SequoiaRadioRenderer` draws a selected radio button. In a window that is
/// not active a prominent button is painted as a bordered one.
public struct SequoiaButtonRenderer: Sendable {
  public init() {}

  /// The rect of the bezel: the whole of `frame`, as macOS 15.7.7 paints a push button as tall as it lays it out.
  public static func bezelRect(for frame: Rect) -> Rect {
    frame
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
          bezelRect, cornerRadius: cornerRadius, continuous: true, width: sequoiaHairlineWidth,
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
      let textX = frame.x + metrics.buttonHorizontalPadding
      let textWidth = max(0, frame.width - metrics.buttonHorizontalPadding * 2)
      let textMetrics = textMeasurer.measureMetrics(title, style: textStyle, proposedWidth: nil)
      let textY =
        bezelRect.y + sequoiaVerticallyCenteredTextY(in: bezelRect.height, metrics: textMetrics)
      ops.append(.text(title, textStyle, at: Point(x: textX, y: textY), width: textWidth))
      if look.showsUnderline {
        // A link's underline: a 1 pt line in the title's own color, 1 pt under its baseline, as wide as the title is, no wider than
        // the room the button has for it.
        ops.append(
          .fillRect(
            Rect(
              x: textX,
              y: textY + textMetrics.firstBaseline + Self.linkUnderlineGap,
              width: min(textMetrics.size.width, textWidth),
              height: Self.linkUnderlineWidth),
            look.textColor))
      }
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

  /// The weight of the title, as its width is measured too: regular whatever the style and the role, as macOS 15.7.7
  /// writes a prominent button's title too.
  public func titleWeight(for style: SequoiaButtonStyle, role: ButtonRole? = nil) -> FontWeight {
    .regular
  }

  // MARK: - What a button is painted with

  /// What a button paints: its bezel, the color of its title, and whether a link's underline is under it.
  private struct Look {
    var bezel: Bezel
    var textColor: Color
    var showsUnderline: Bool = false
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
  /// button are the theme's own shades. Of an accent other than blue a prominent button is the theme's accent, one
  /// color, within the hairline that shades any accent, and in Light casts its shadow in the accent's own color at the
  /// blue one's opacity.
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

    /// The opacity of a Light prominent button's shadow, which one of another accent keeps in the accent's color.
    private static let lightProminentShadowOpacity = 0.24

    static func of(_ theme: SequoiaTheme) -> Palette {
      var palette = theme.colorScheme == .light ? light(theme) : dark
      if theme.accentColor != .blue {
        let accent = theme.colors.accent
        palette.prominentStops = vertical(accent, accent)
        palette.prominentBorder = sequoiaAccentShading.stops
        if theme.colorScheme == .light {
          palette.prominentShadow = scaleAlpha(accent, by: lightProminentShadowOpacity)
        }
      }
      return palette
    }

    /// Light, a bordered button's hover and pressed fills being the theme's own shades.
    private static func light(_ theme: SequoiaTheme) -> Palette {
      Palette(
        borderedFill: sequoiaSRGB(0xFFFFFF),
        borderedFillHover: theme.colors.controlFillHover,
        borderedFillPressed: theme.colors.controlFillPressed,
        borderedFillDisabled: sequoiaSRGB(0xF6F6F6),
        borderedBorder: vertical(sequoiaSRGB(0xDCDCDC), sequoiaSRGB(0xBBBBBB)),
        borderedBorderDisabled: vertical(sequoiaSRGB(0xE0E0E0), sequoiaSRGB(0xD0D0D0)),
        borderedShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.10),
        prominentStops: vertical(sequoiaSRGB(0x287DFF), sequoiaSRGB(0x0164FF)),
        prominentBorder: vertical(
          Color(red: 1, green: 1, blue: 1, opacity: 0.18),
          Color(red: 0, green: 0, blue: 0, opacity: 0.12)),
        prominentShadow: Color(
          red: 0, green: 0.306, blue: 0.769, opacity: lightProminentShadowOpacity))
    }

    private static let dark = Palette(
      borderedFill: sequoiaSRGB(0x5F5F5F),
      borderedFillHover: sequoiaSRGB(0x6B6B6B),
      borderedFillPressed: sequoiaSRGB(0x787878),
      borderedFillDisabled: sequoiaSRGB(0x4C4C4C),
      borderedBorder: vertical(sequoiaSRGB(0x7F7F7F), sequoiaSRGB(0x555555)),
      borderedBorderDisabled: vertical(sequoiaSRGB(0x5B5B5B), sequoiaSRGB(0x444444)),
      borderedShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.38),
      prominentStops: vertical(sequoiaSRGB(0x1768E5), sequoiaSRGB(0x145CCC)),
      prominentBorder: vertical(sequoiaSRGB(0x5D96EE), sequoiaSRGB(0x1049A6)),
      prominentShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.42))
  }

  /// How far a hovered prominent gradient is blended toward white, and a pressed one toward black. Not measured: a
  /// slight lightening and darkening, as macOS 15.7.7 shows.
  private static let prominentHoverLightening = 0.10
  private static let prominentPressDarkening = 0.12

  /// How much of the fill a plain button takes hovered or pressed a borderless one takes: half, a faint tint. Not
  /// measured: a design value.
  private static let borderlessTintFraction = 0.5

  /// The 1 pt line under a link's title, 1 pt under its baseline. Not measured: a design value.
  private static let linkUnderlineGap: Double = 1
  private static let linkUnderlineWidth: Double = 1

  /// The color a button of `style` and `role` titles itself in, in `state`.
  static func textColor(
    for style: SequoiaButtonStyle, role: ButtonRole?, state: ControlState, theme: SequoiaTheme
  ) -> Color {
    look(for: style, role: role, state: state, theme: theme).textColor
  }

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
    case .borderless:
      // Its title alone, over half of a plain button's fill while hovered or pressed: a faint tint.
      var borderless = Bezel()
      if !state.isDisabled {
        if state.isPressed {
          borderless.fill = .solid(
            scaleAlpha(theme.colors.controlFillPressed, by: borderlessTintFraction))
        } else if state.isHovered {
          borderless.fill = .solid(
            scaleAlpha(theme.colors.segmentedBackground, by: borderlessTintFraction))
        }
      }
      bezel = borderless
      textColor = titleColor(role: role, state: state, theme: theme)
    case .link:
      // A link is the accent color whatever its role, and in a window that is not active too; pressed it is the
      // pressed accent, and underlined while hovered or pressed.
      bezel = Bezel()
      if state.isDisabled {
        textColor = theme.colors.labelDisabled
      } else if state.isPressed {
        textColor = theme.colors.accentPressed
      } else {
        textColor = theme.colors.accent
      }
      return Look(
        bezel: bezel, textColor: textColor,
        showsUnderline: (state.isHovered || state.isPressed) && !state.isDisabled)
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
}
