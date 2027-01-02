import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// The sRGB color that `#RRGGBB` names, each byte over 255.
private func srgb(_ rgb: UInt32, opacity: Double = 1) -> Color {
  Color(
    red: Double((rgb >> 16) & 0xFF) / 255.0,
    green: Double((rgb >> 8) & 0xFF) / 255.0,
    blue: Double(rgb & 0xFF) / 255.0,
    opacity: opacity)
}

/// The gradient from `top` at 0 to `bottom` at 1.
private func vertical(_ top: Color, _ bottom: Color) -> [GradientStop] {
  [GradientStop(color: top, location: 0), GradientStop(color: bottom, location: 1)]
}

private func isText(_ op: DrawOp) -> Bool {
  if case .text = op { return true }
  return false
}

private func isSquircleFill(_ op: DrawOp) -> Bool {
  if case .fillSquircle = op { return true }
  return false
}

private func isGradientFill(_ op: DrawOp) -> Bool {
  if case .fillLinearGradient = op { return true }
  return false
}

private func isInnerBorder(_ op: DrawOp) -> Bool {
  if case .innerBorder = op { return true }
  return false
}

private func isBlurShadow(_ op: DrawOp) -> Bool {
  if case .blurShadow = op { return true }
  return false
}

private func isStrokeSquircle(_ op: DrawOp) -> Bool {
  if case .strokeSquircle = op { return true }
  return false
}

/// The ops that paint a button's bezel: every op but its title.
private func chrome(_ ops: [DrawOp]) -> [DrawOp] {
  ops.filter { !isText($0) }
}

/// The style of the one `.text` op of `ops`, or `nil` where there is none.
private func titleStyle(_ ops: [DrawOp]) -> TextStyle? {
  for op in ops {
    if case .text(_, let style, _, _) = op { return style }
  }
  return nil
}

/// Where the one `.text` op of `ops` is placed, or `nil` where there is none.
private func titlePoint(_ ops: [DrawOp]) -> Point? {
  for op in ops {
    if case .text(_, _, let point, _) = op { return point }
  }
  return nil
}

/// The stops of the gradient `op` fills with, or `nil` where `op` is no gradient fill.
private func gradientStops(_ op: DrawOp) -> [GradientStop]? {
  if case .fillLinearGradient(_, _, _, _, _, let stops) = op { return stops }
  return nil
}

/// Whether `op` is the line a link draws under its title, a flat `fillRect` no bezel is.
private func isLinkUnderline(_ op: DrawOp) -> Bool {
  if case .fillRect = op { return true }
  return false
}

/// The rect that `op`, which paints a bezel or a focus ring, names.
private func rectOf(_ op: DrawOp) -> Rect? {
  switch op {
  case .blurShadow(let rect, _, _, _, _, _, _): rect
  case .fillSquircle(let rect, _, _): rect
  case .fillLinearGradient(let rect, _, _, _, _, _): rect
  case .innerBorder(let rect, _, _, _, _): rect
  case .strokeSquircle(let rect, _, _, _): rect
  default: nil
  }
}

/// The states a bezel is painted in.
private let bezelStates: [(name: String, state: ControlState)] = [
  ("normal", .normal),
  ("hovered", ControlState(isHovered: true)),
  ("pressed", ControlState(isPressed: true)),
  ("disabled", .disabled),
]

/// What the renderer of a `.regular` button paints: its frame is 20 pt tall and its bezel is the whole of it.
@Suite struct SequoiaButtonVisualTests {
  private let renderer = SequoiaButtonRenderer()
  private let frame = Rect(x: 10, y: 20, width: 96, height: 20)
  private let bezel = Rect(x: 10, y: 20, width: 96, height: 20)
  private let radius = SequoiaRadii().control(for: .regular)

  @MainActor
  private func render(
    _ style: SequoiaButtonStyle,
    role: ButtonRole? = nil,
    state: ControlState = .normal,
    theme: SequoiaTheme = .light,
    title text: String = "OK"
  ) -> RenderedControl {
    renderer.render(
      title: text, style: style, role: role, state: state, frame: frame, theme: theme,
      textMeasurer: FixedWidthTextMeasurer())
  }

  /// The chrome of a `.bordered` button of no role in `state`: what a disabled or inactive prominent button paints.
  @MainActor
  private func borderedChrome(state: ControlState, theme: SequoiaTheme) -> [DrawOp] {
    chrome(render(.bordered, state: state, theme: theme).drawOps)
  }

  @Test(arguments: [8.0, 13, 16, 19.5, 20, 22, 28])
  func `the bezel is the whole frame at every height`(height: Double) {
    let frame = Rect(x: 10, y: 20, width: 96, height: height)
    #expect(SequoiaButtonRenderer.bezelRect(for: frame) == frame)
    #expect(sequoiaHairlineWidth == 0.5)
  }

  /// Every op that paints a bezel paints it on the whole frame, and the focus ring goes around
  /// the bezel; the frame is what accessibility reports, in every style, state and appearance.
  @MainActor
  @Test
  func
    `every bezel is painted on the bezel rect, the focus ring around it, the frame the bounds`()
    throws
  {
    let ring = Rect(
      x: bezel.x - 2, y: bezel.y - 2, width: bezel.width + 4, height: bezel.height + 4)
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      for style in SequoiaButtonStyle.allCases {
        for (stateName, state) in bezelStates {
          let focused = ControlState(
            isHovered: state.isHovered, isPressed: state.isPressed, isFocused: true,
            isDisabled: state.isDisabled, appearsActive: state.appearsActive)
          let rendered = render(style, state: focused, theme: theme)
          let comment = "\(scheme) \(style) \(stateName)"
          #expect(rendered.accessibility.bounds == frame, Comment(rawValue: comment))
          // A link's underline is a line under its title, not a bezel: Wave5AComponentsTests holds where it lies.
          let ops = chrome(rendered.drawOps).filter { !isLinkUnderline($0) }
          for op in ops {
            if isStrokeSquircle(op) {
              #expect(rectOf(op) == ring, "\(comment): \(op)")
            } else {
              #expect(rectOf(op) == bezel, "\(comment): \(op)")
            }
          }
          // The focus ring is the one stroke, and only a focused, active, enabled button has one.
          #expect(
            ops.filter(isStrokeSquircle).count == (focused.showsFocusRing ? 1 : 0),
            Comment(rawValue: comment))
          #expect(
            chrome(render(style, state: state, theme: theme).drawOps).contains(
              where: isStrokeSquircle)
              == false, Comment(rawValue: comment))
        }
      }
    }
  }

  @MainActor
  @Test
  func
    `a Light bordered button is white under its hairline and shadow, darker hovered and pressed`()
  {
    let theme = SequoiaTheme.light
    let hairline = vertical(srgb(0xDC_DC_DC), srgb(0xBB_BB_BB))
    let shadow = DrawOp.blurShadow(
      bezel, cornerRadius: radius, continuous: true, offset: Point(x: 0, y: 0.5), blurSigma: 1,
      spread: 0, Color(red: 0, green: 0, blue: 0, opacity: 0.10))

    // Normal: the shadow, the white fill and the hairline on the bezel, then the title in the primary color.
    let normal = render(.bordered)
    #expect(
      chrome(normal.drawOps)
        == [
          shadow,
          .fillSquircle(bezel, cornerRadius: radius, srgb(0xFF_FF_FF)),
          .innerBorder(bezel, cornerRadius: radius, continuous: true, width: 0.5, stops: hairline),
        ])
    #expect(normal.drawOps.count == 4)
    #expect(titleStyle(normal.drawOps)?.color == theme.colors.labelPrimary)
    #expect(titleStyle(normal.drawOps)?.weight == .regular)
    #expect(normal.accessibility.actions == [.press, .focus])

    // Hover keeps the shadow and the hairline over the theme's hover shade, darker than white.
    let hovered = render(.bordered, state: ControlState(isHovered: true))
    #expect(
      chrome(hovered.drawOps)
        == [
          shadow,
          .fillSquircle(bezel, cornerRadius: radius, theme.colors.controlFillHover),
          .innerBorder(bezel, cornerRadius: radius, continuous: true, width: 0.5, stops: hairline),
        ])
    #expect(theme.colors.controlFillHover.red < 1)
    // Press drops the shadow and takes the theme's pressed shade, darker than the hover shade.
    let pressed = render(.bordered, state: ControlState(isPressed: true))
    #expect(
      chrome(pressed.drawOps)
        == [
          .fillSquircle(bezel, cornerRadius: radius, theme.colors.controlFillPressed),
          .innerBorder(bezel, cornerRadius: radius, continuous: true, width: 0.5, stops: hairline),
        ])
    #expect(theme.colors.controlFillPressed.red < theme.colors.controlFillHover.red)

    // Disabled: #F6F6F6 under the #E0E0E0 to #D0D0D0 hairline, no shadow, the title in the disabled label color,
    // and nothing to do.
    let disabled = render(.bordered, state: .disabled)
    #expect(
      chrome(disabled.drawOps)
        == [
          .fillSquircle(bezel, cornerRadius: radius, srgb(0xF6_F6_F6)),
          .innerBorder(
            bezel, cornerRadius: radius, continuous: true, width: 0.5,
            stops: vertical(srgb(0xE0_E0_E0), srgb(0xD0_D0_D0))),
        ])
    #expect(titleStyle(disabled.drawOps)?.color == theme.colors.labelDisabled)
    #expect(disabled.accessibility.actions.isEmpty)
  }

  @MainActor
  @Test
  func
    `a Dark bordered button is opaque gray, lighter hovered and pressed, under its hairline`()
  {
    let theme = SequoiaTheme.dark
    let hairline = vertical(srgb(0x7F_7F_7F), srgb(0x55_55_55))
    let shadow = DrawOp.blurShadow(
      bezel, cornerRadius: radius, continuous: true, offset: Point(x: 0, y: 0.5), blurSigma: 1,
      spread: 0, Color(red: 0, green: 0, blue: 0, opacity: 0.38))
    let hairlineOp = DrawOp.innerBorder(
      bezel, cornerRadius: radius, continuous: true, width: 0.5, stops: hairline)
    func fill(_ rgb: UInt32) -> DrawOp {
      .fillSquircle(bezel, cornerRadius: radius, srgb(rgb))
    }

    let normal = render(.bordered, theme: theme)
    #expect(chrome(normal.drawOps) == [shadow, fill(0x5F_5F_5F), hairlineOp])
    #expect(normal.drawOps.count == 4)
    #expect(titleStyle(normal.drawOps)?.color == theme.colors.labelPrimary)
    // Opaque, where the theme's own control fill is translucent.
    #expect(srgb(0x5F_5F_5F).opacity == 1)
    #expect(theme.colors.controlFill.opacity < 1)

    #expect(
      chrome(render(.bordered, state: ControlState(isHovered: true), theme: theme).drawOps)
        == [shadow, fill(0x6B_6B_6B), hairlineOp])
    #expect(
      chrome(render(.bordered, state: ControlState(isPressed: true), theme: theme).drawOps)
        == [fill(0x78_78_78), hairlineOp])
    let disabled = render(.bordered, state: .disabled, theme: theme)
    #expect(
      chrome(disabled.drawOps)
        == [
          fill(0x4C_4C_4C),
          .innerBorder(
            bezel, cornerRadius: radius, continuous: true, width: 0.5,
            stops: vertical(srgb(0x5B_5B_5B), srgb(0x44_44_44))),
        ])
    #expect(titleStyle(disabled.drawOps)?.color == theme.colors.labelDisabled)
    #expect(disabled.accessibility.actions.isEmpty)
  }

  @MainActor
  @Test
  func
    `a prominent button is the accent gradient under its hairline and shadow, Light and Dark`()
  {
    // Light: #287DFF to #0164FF, a hairline from white at 0.18 to black at 0.12, and the blue shadow.
    let light = render(.borderedProminent, theme: .light)
    #expect(
      chrome(light.drawOps)
        == [
          .blurShadow(
            bezel, cornerRadius: radius, continuous: true, offset: Point(x: 0, y: 0.5),
            blurSigma: 1.5,
            spread: 0, Color(red: 0, green: 0.306, blue: 0.769, opacity: 0.24)),
          .fillLinearGradient(
            bezel, cornerRadius: radius, continuous: true,
            start: Point(x: bezel.x, y: bezel.y), end: Point(x: bezel.x, y: bezel.maxY),
            stops: vertical(srgb(0x28_7D_FF), srgb(0x01_64_FF))),
          .innerBorder(
            bezel, cornerRadius: radius, continuous: true, width: 0.5,
            stops: vertical(
              Color(red: 1, green: 1, blue: 1, opacity: 0.18),
              Color(red: 0, green: 0, blue: 0, opacity: 0.12))),
        ])
    #expect(light.drawOps.count == 4)
    #expect(titleStyle(light.drawOps)?.weight == .regular)
    #expect(titleStyle(light.drawOps)?.color == SequoiaTheme.light.colors.labelOnAccent)

    // Dark: #1768E5 to #145CCC under a #5D96EE to #1049A6 hairline, and a black shadow at 0.42.
    let dark = render(.borderedProminent, theme: .dark)
    #expect(
      chrome(dark.drawOps)
        == [
          .blurShadow(
            bezel, cornerRadius: radius, continuous: true, offset: Point(x: 0, y: 0.5),
            blurSigma: 1.5,
            spread: 0, Color(red: 0, green: 0, blue: 0, opacity: 0.42)),
          .fillLinearGradient(
            bezel, cornerRadius: radius, continuous: true,
            start: Point(x: bezel.x, y: bezel.y), end: Point(x: bezel.x, y: bezel.maxY),
            stops: vertical(srgb(0x17_68_E5), srgb(0x14_5C_CC))),
          .innerBorder(
            bezel, cornerRadius: radius, continuous: true, width: 0.5,
            stops: vertical(srgb(0x5D_96_EE), srgb(0x10_49_A6))),
        ])
    #expect(titleStyle(dark.drawOps)?.weight == .regular)
    #expect(titleStyle(dark.drawOps)?.color == SequoiaTheme.dark.colors.labelOnAccent)
    #expect(light.drawOps.snapshot != dark.drawOps.snapshot)

    // The gradient runs from the bezel's top to its bottom, the same x.
    for op in [light, dark].flatMap({ $0.drawOps }) where isGradientFill(op) {
      guard case .fillLinearGradient(_, _, let continuous, let start, let end, _) = op else {
        Issue.record("expected a gradient fill, found: \(op)")
        continue
      }
      #expect(continuous)
      #expect(start == Point(x: bezel.x, y: bezel.y))
      #expect(end == Point(x: bezel.x, y: bezel.maxY))
    }
  }

  /// A prominent button of an accent other than blue is the theme's accent, one color from the bezel's top to its
  /// bottom, within the hairline that shades any accent, as `SequoiaRadioRenderer` draws a selected radio button:
  /// nothing is measured of any other accent. In Light its shadow is the accent's own color at the blue shadow's
  /// opacity; in Dark it stays black. Hover lightens and press darkens the accent as they do the blue, a bordered or
  /// plain button looks the same whatever the accent, and a theme of the blue accent draws as the static one.
  @MainActor
  @Test
  func `a prominent button of another accent than blue is filled with that accent`() {
    let shading = vertical(
      Color(red: 1, green: 1, blue: 1, opacity: 0.18),
      Color(red: 0, green: 0, blue: 0, opacity: 0.12))
    for base in [SequoiaTheme.light, .dark] {
      let scheme = "\(base.colorScheme)"
      let theme = SequoiaTheme(colorScheme: base.colorScheme, accentColor: .purple)
      let accent = AccentColor.purple.color(for: base.colorScheme)
      let purple = render(.borderedProminent, theme: theme)
      let shadowColor =
        base.colorScheme == .light
        ? Color(red: accent.red, green: accent.green, blue: accent.blue, opacity: 0.24)
        : Color(red: 0, green: 0, blue: 0, opacity: 0.42)
      #expect(
        chrome(purple.drawOps)
          == [
            .blurShadow(
              bezel, cornerRadius: radius, continuous: true, offset: Point(x: 0, y: 0.5),
              blurSigma: 1.5, spread: 0, shadowColor),
            .fillLinearGradient(
              bezel, cornerRadius: radius, continuous: true,
              start: Point(x: bezel.x, y: bezel.y), end: Point(x: bezel.x, y: bezel.maxY),
              stops: vertical(accent, accent)),
            .innerBorder(
              bezel, cornerRadius: radius, continuous: true, width: sequoiaHairlineWidth,
              stops: shading),
          ],
        Comment(rawValue: scheme))
      #expect(
        purple.drawOps != render(.borderedProminent, theme: base).drawOps, Comment(rawValue: scheme)
      )
      #expect(
        !purple.drawOps.contains { mentions($0, base.colors.accent) }, Comment(rawValue: scheme))
      #expect(
        titleStyle(purple.drawOps)?.color == base.colors.labelOnAccent, Comment(rawValue: scheme))
      #expect(
        render(
          .borderedProminent, theme: SequoiaTheme(colorScheme: base.colorScheme, accentColor: .blue)
        )
        .drawOps
          == render(.borderedProminent, theme: base).drawOps,
        Comment(rawValue: scheme))

      // Hover lightens every stop a tenth of the way to white, and press darkens it 12 % of the way to black.
      let lightened = blendColors(accent, .white, t: 0.10)
      let darkened = blendColors(accent, .black, t: 0.12)
      #expect(
        gradientStops(
          chrome(
            render(.borderedProminent, state: ControlState(isHovered: true), theme: theme).drawOps)[
              1]
        ) == vertical(lightened, lightened),
        Comment(rawValue: scheme))
      #expect(
        gradientStops(
          chrome(
            render(.borderedProminent, state: ControlState(isPressed: true), theme: theme).drawOps)[
              0]
        ) == vertical(darkened, darkened),
        Comment(rawValue: scheme))

      // A bordered or a plain button keeps its look whatever the accent.
      for style in [SequoiaButtonStyle.bordered, .plain] {
        #expect(
          render(style, theme: theme).drawOps == render(style, theme: base).drawOps,
          Comment(rawValue: "\(scheme) \(style)"))
      }
    }
  }

  @MainActor
  @Test
  func
    `a destructive prominent button is drawn like any prominent one, in every state`()
  {
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      for (stateName, state) in bezelStates + [("inactive", ControlState(appearsActive: false))] {
        let comment = "\(scheme) \(stateName)"
        let destructive = render(.borderedProminent, role: .destructive, state: state, theme: theme)
        // Accent blue, not red: the same ops as a prominent button of no role or of the cancel role.
        #expect(
          destructive.drawOps
            == render(.borderedProminent, role: nil, state: state, theme: theme).drawOps,
          Comment(rawValue: comment))
        #expect(
          destructive.drawOps
            == render(.borderedProminent, role: .cancel, state: state, theme: theme).drawOps,
          Comment(rawValue: comment))
        // No occurrence of the destructive color anywhere.
        #expect(
          !destructive.drawOps.contains { op in mentions(op, theme.colors.destructive) },
          Comment(rawValue: comment))
        #expect(titleStyle(destructive.drawOps)?.weight == .regular, Comment(rawValue: comment))
      }
      #expect(
        titleStyle(render(.borderedProminent, role: .destructive, theme: theme).drawOps)?.color
          == theme.colors.labelOnAccent, Comment(rawValue: scheme))
      #expect(renderer.titleWeight(for: .borderedProminent, role: .destructive) == .regular)
      #expect(renderer.titleWeight(for: .borderedProminent, role: nil) == .regular)
      #expect(renderer.titleWeight(for: .borderedProminent, role: .cancel) == .regular)
    }
  }

  @MainActor
  @Test
  func
    `a destructive bordered or plain button keeps its bezel and titles in the destructive color`()
  {
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      for style in [SequoiaButtonStyle.bordered, .plain] {
        for (stateName, state) in bezelStates {
          let comment = "\(scheme) \(style) \(stateName)"
          let destructive = render(style, role: .destructive, state: state, theme: theme)
          // The bezel is its style's; only the title's color tells the role, until it is disabled.
          #expect(
            chrome(destructive.drawOps)
              == chrome(render(style, state: state, theme: theme).drawOps),
            Comment(rawValue: comment))
          let expected = state.isDisabled ? theme.colors.labelDisabled : theme.colors.destructive
          #expect(titleStyle(destructive.drawOps)?.color == expected, Comment(rawValue: comment))
          #expect(titleStyle(destructive.drawOps)?.weight == .regular, Comment(rawValue: comment))
        }
      }
    }
  }

  @MainActor
  @Test
  func
    `a prominent button lightens hovered, darkens pressed, and is bordered disabled or inactive`()
  {
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      let normalChrome = chrome(render(.borderedProminent, theme: theme).drawOps)
      let normalStops = normalChrome.compactMap(gradientStops).first
      #expect(normalStops?.count == 2, Comment(rawValue: scheme))

      // Hover: every stop lighter than its normal one and no lighter than white, the same shadow and hairline.
      let hovered = chrome(
        render(.borderedProminent, state: ControlState(isHovered: true), theme: theme).drawOps)
      #expect(hovered.count == 3, Comment(rawValue: scheme))
      #expect(hovered.first == normalChrome.first, Comment(rawValue: scheme))
      #expect(hovered.last == normalChrome.last, Comment(rawValue: scheme))
      #expect(isInnerBorder(hovered[2]), Comment(rawValue: scheme))
      let hoverStops = gradientStops(hovered[1]) ?? []
      #expect(hoverStops.count == 2, Comment(rawValue: scheme))
      #expect(hoverStops != normalStops, Comment(rawValue: scheme))
      for (hover, normal) in zip(hoverStops, normalStops ?? []) {
        #expect(hover.location == normal.location, Comment(rawValue: scheme))
        #expect(hover.color.red >= normal.color.red, Comment(rawValue: scheme))
        #expect(hover.color.green >= normal.color.green, Comment(rawValue: scheme))
        #expect(hover.color.blue >= normal.color.blue, Comment(rawValue: scheme))
      }

      // Press: every stop darker than its normal one and no darker than black, no shadow, the same hairline.
      let pressed = chrome(
        render(.borderedProminent, state: ControlState(isPressed: true), theme: theme).drawOps)
      #expect(pressed.count == 2, Comment(rawValue: scheme))
      #expect(pressed.last == normalChrome.last, Comment(rawValue: scheme))
      #expect(isInnerBorder(pressed[1]), Comment(rawValue: scheme))
      let pressStops = gradientStops(pressed[0]) ?? []
      #expect(pressStops.count == 2, Comment(rawValue: scheme))
      #expect(pressStops != normalStops, Comment(rawValue: scheme))
      for (press, normal) in zip(pressStops, normalStops ?? []) {
        #expect(press.location == normal.location, Comment(rawValue: scheme))
        #expect(press.color.red <= normal.color.red, Comment(rawValue: scheme))
        #expect(press.color.green <= normal.color.green, Comment(rawValue: scheme))
        #expect(press.color.blue <= normal.color.blue, Comment(rawValue: scheme))
      }
      #expect(
        titleStyle(
          render(.borderedProminent, state: ControlState(isPressed: true), theme: theme).drawOps)?
          .color
          == theme.colors.labelOnAccent, Comment(rawValue: scheme))

      // Disabled: the disabled bordered bezel, no gradient, no shadow, the title in the disabled label color.
      let disabled = render(.borderedProminent, state: .disabled, theme: theme)
      #expect(
        chrome(disabled.drawOps) == borderedChrome(state: .disabled, theme: theme),
        Comment(rawValue: scheme))
      #expect(!disabled.drawOps.contains(where: isGradientFill), Comment(rawValue: scheme))
      #expect(
        titleStyle(disabled.drawOps)?.color == theme.colors.labelDisabled, Comment(rawValue: scheme)
      )
      #expect(disabled.accessibility.actions.isEmpty, Comment(rawValue: scheme))

      // In an inactive window: the bordered bezel of its state and the primary title color, whatever its role.
      for (stateName, state) in bezelStates {
        let inactive = ControlState(
          isHovered: state.isHovered, isPressed: state.isPressed, isDisabled: state.isDisabled,
          appearsActive: false)
        let comment = "\(scheme) inactive \(stateName)"
        for role in [ButtonRole?.none, .destructive, .cancel] {
          let rendered = render(.borderedProminent, role: role, state: inactive, theme: theme)
          #expect(
            chrome(rendered.drawOps) == borderedChrome(state: inactive, theme: theme),
            Comment(rawValue: comment))
          #expect(!rendered.drawOps.contains(where: isGradientFill), Comment(rawValue: comment))
          #expect(
            titleStyle(rendered.drawOps)?.color
              == (state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary),
            Comment(rawValue: comment))
        }
      }
    }
  }

  @MainActor
  @Test
  func
    `a plain button draws no bezel until hovered or pressed, and never a hairline or a shadow`()
  {
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      let normal = render(.plain, theme: theme)
      #expect(normal.drawOps.count == 1, Comment(rawValue: scheme))
      #expect(
        titleStyle(normal.drawOps)?.color == theme.colors.labelPrimary, Comment(rawValue: scheme))
      #expect(titleStyle(normal.drawOps)?.weight == .regular, Comment(rawValue: scheme))
      #expect(renderer.titleWeight(for: .plain) == .regular)
      #expect(renderer.titleWeight(for: .bordered) == .regular)
      #expect(renderer.titleWeight(for: .bordered, role: .destructive) == .regular)
      #expect(renderer.titleWeight(for: .plain, role: .destructive) == .regular)

      #expect(
        chrome(render(.plain, state: ControlState(isHovered: true), theme: theme).drawOps)
          == [.fillSquircle(bezel, cornerRadius: radius, theme.colors.segmentedBackground)],
        Comment(rawValue: scheme))
      #expect(
        chrome(render(.plain, state: ControlState(isPressed: true), theme: theme).drawOps)
          == [.fillSquircle(bezel, cornerRadius: radius, theme.colors.controlFillPressed)],
        Comment(rawValue: scheme))
      for state in bezelStates.map(\.state) {
        let ops = render(.plain, state: state, theme: theme).drawOps
        #expect(!ops.contains(where: isInnerBorder), Comment(rawValue: scheme))
        #expect(!ops.contains(where: isBlurShadow), Comment(rawValue: scheme))
      }
      #expect(
        render(.plain, state: .disabled, theme: theme).drawOps.count == 1, Comment(rawValue: scheme)
      )
    }
  }

  /// The title's capitals are centered in the bezel: its top is `(bezel.height + capHeight) / 2 - firstBaseline`
  /// below the bezel's top, at a button's horizontal padding from its left edge.
  @MainActor
  @Test
  func `the title's capitals are centered in the bezel, between a button's horizontal padding`()
    throws
  {
    for style in SequoiaButtonStyle.allCases {
      for theme in [SequoiaTheme.light, .dark] {
        let metrics = theme.metrics(for: .regular)
        let fontSize = metrics.fontSize
        let capHeight = fontSize * FixedWidthTextMeasurer.capHeightRatio
        let firstBaseline = (17 + capHeight) / 2
        let rendered = render(style, theme: theme, title: "Confirm")
        let point = try #require(titlePoint(rendered.drawOps))
        #expect(
          point
            == Point(
              x: frame.x + metrics.buttonHorizontalPadding,
              y: bezel.y + (bezel.height + capHeight) / 2 - firstBaseline),
          "\(style) \(theme.colorScheme)")
      }
    }
  }
}

/// Whether `op` paints `color` anywhere: as a fill, a stroke, a stop or a title.
private func mentions(_ op: DrawOp, _ color: Color) -> Bool {
  switch op {
  case .fillSquircle(_, _, let fill), .strokeSquircle(_, _, _, let fill): fill == color
  case .fillLinearGradient(_, _, _, _, _, let stops), .innerBorder(_, _, _, _, let stops):
    stops.contains { $0.color == color }
  case .blurShadow(_, _, _, _, _, _, let fill): fill == color
  case .text(_, let style, _, _): style.color == color
  default: false
  }
}
