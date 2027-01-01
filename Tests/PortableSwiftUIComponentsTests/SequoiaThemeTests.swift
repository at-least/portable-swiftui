import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

@Suite struct SequoiaThemeTests {
  @Test func `light and dark themes provide distinct semantic surfaces, labels, and accents`() {
    let light = SequoiaTheme.light
    let dark = SequoiaTheme.dark

    #expect(light.colorScheme == .light)
    #expect(dark.colorScheme == .dark)

    // Light window surface is bright; dark window surface is dark.
    #expect(light.colors.windowBackground.red > 0.85)
    #expect(dark.colors.windowBackground.red == 0.196)
    // macOS 15.7.7 dark surface hierarchy: controlBackground < underPageBackground < windowBackground < surfaceElevated.
    #expect(dark.colors.controlBackground.red < dark.colors.underPageBackground.red)
    #expect(dark.colors.underPageBackground.red < dark.colors.windowBackground.red)
    #expect(dark.colors.windowBackground.red < dark.colors.surfaceElevated.red)
    #expect(dark.colors.controlFill.opacity == 0.247)

    // Primary labels invert polarity between light and dark.
    #expect(light.colors.labelPrimary.red == 0.0)
    #expect(dark.colors.labelPrimary.red == 1.0)

    // Default Sequoia blue accent shifts slightly brighter in dark mode.
    #expect(light.colors.accent != dark.colors.accent)
    #expect(dark.colors.accent.green > light.colors.accent.green)

    // Custom accent color propagates into theme tokens.
    let custom = AccentColor.custom(
      light: Color(red: 0.2, green: 0.4, blue: 0.6),
      dark: Color(red: 0.3, green: 0.6, blue: 0.9))
    let customLight = SequoiaTheme(colorScheme: .light, accentColor: custom)
    let customDark = SequoiaTheme(colorScheme: .dark, accentColor: custom)
    #expect(customLight.colors.accent == Color(red: 0.2, green: 0.4, blue: 0.6))
    #expect(customDark.colors.accent == Color(red: 0.3, green: 0.6, blue: 0.9))
  }

  @Test func `typography scale covers largeTitle through caption2 in non-increasing size order`() {
    let typography = SequoiaTheme.light.typography
    let roles = SequoiaTextRole.allCases
    #expect(roles.first == .largeTitle)
    #expect(roles.last == .caption2)
    #expect(roles.count == 11)

    var previousSize = Double.infinity
    for role in roles {
      let spec = typography.spec(for: role)
      #expect(spec.size <= previousSize)
      #expect(spec.lineHeight > spec.size)
      previousSize = spec.size
    }

    #expect(typography.spec(for: .largeTitle).size == 26)
    #expect(typography.spec(for: .headline).weight == .bold)
    #expect(typography.spec(for: .body).size == 13)
    #expect(typography.spec(for: .caption2).size == 10)
    #expect(typography.spec(for: .caption2).weight == .medium)
  }

  /// `Font`'s text styles are what a `Text` is drawn in where an app names them, so each takes the size and the weight
  /// of its role in the scale: caption2 is 10 pt medium, as macOS 15.7.7 draws it.
  @Test func `Font's text styles take the size and weight of the typography scale`() {
    let typography = SequoiaTheme.light.typography
    let styles: [SequoiaTextRole: Font] = [
      .largeTitle: .largeTitle, .title: .title, .title2: .title2, .title3: .title3,
      .headline: .headline, .body: .body, .callout: .callout, .subheadline: .subheadline,
      .footnote: .footnote, .caption: .caption, .caption2: .caption2,
    ]
    #expect(styles.count == SequoiaTextRole.allCases.count)
    for (role, style) in styles {
      let spec = typography.spec(for: role)
      #expect(style.size == spec.size, "\(role.rawValue)")
      #expect(style.weight == spec.weight, "\(role.rawValue)")
    }
    #expect(Font.caption2 == Font(size: 10, weight: .medium))
  }

  @Test func `control sizes increase strictly in height and corner radius from mini to large`() {
    let theme = SequoiaTheme.light
    let ordered: [ControlSize] = [.mini, .small, .regular, .large]
    for index in 0..<(ordered.count - 1) {
      let smaller = ordered[index]
      let larger = ordered[index + 1]
      #expect(theme.controlHeight(for: smaller) < theme.controlHeight(for: larger))
      #expect(theme.radii.control(for: smaller) < theme.radii.control(for: larger))
      #expect(theme.radii.checkbox(for: smaller) < theme.radii.checkbox(for: larger))
    }
    #expect(theme.controlHeight(for: .regular) == 22)
    #expect(theme.metrics(for: .regular).checkboxSize == 14)
    #expect(theme.metrics(for: .regular).switchWidth == 34)
    #expect(theme.metrics(for: .regular).switchHeight == 19)
    // A progress bar is 4, 5, 6 and 8 pt high from mini to large and a slider's track 3, 3.5, 4 and 5: a regular
    // one of each is 12 px and 8 px at 2x, as macOS 15.7.7 draws them.
    #expect(theme.metrics(for: .mini).progressTrackHeight == 4)
    #expect(theme.metrics(for: .small).progressTrackHeight == 5)
    #expect(theme.metrics(for: .regular).progressTrackHeight == 6)
    #expect(theme.metrics(for: .large).progressTrackHeight == 8)
    #expect(theme.metrics(for: .mini).sliderTrackHeight == 3)
    #expect(theme.metrics(for: .small).sliderTrackHeight == 3.5)
    #expect(theme.metrics(for: .regular).sliderTrackHeight == 4)
    #expect(theme.metrics(for: .large).sliderTrackHeight == 5)
    #expect(theme.radii.window == 10)
  }

  @Test func `traffic lights switch between active semantic colors and muted inactive fill`() {
    let lightLights = SequoiaTheme.light.trafficLights
    let darkLights = SequoiaTheme.dark.trafficLights

    // Active close/minimize/zoom have distinct red/yellow/green channels.
    #expect(lightLights.closeColor(windowAppearsActive: true).red > 0.9)
    #expect(lightLights.minimizeColor(windowAppearsActive: true).green > 0.7)
    #expect(lightLights.zoomColor(windowAppearsActive: true).green > 0.7)
    #expect(
      lightLights.closeColor(windowAppearsActive: true)
        != lightLights.minimizeColor(windowAppearsActive: true))

    // Inactive traffic lights all share the muted inactive fill.
    #expect(lightLights.closeColor(windowAppearsActive: false) == lightLights.inactiveFill)
    #expect(lightLights.minimizeColor(windowAppearsActive: false) == lightLights.inactiveFill)
    #expect(lightLights.zoomColor(windowAppearsActive: false) == lightLights.inactiveFill)
    #expect(lightLights.inactiveFill != darkLights.inactiveFill)
  }

  @MainActor
  @Test func `theme tokens expose valid opacities and propagate into blurShadow and squircle ops`()
  {
    let light = SequoiaTheme.light
    let dark = SequoiaTheme.dark

    #expect(light.colors.shadowColor.opacity > 0)
    #expect(dark.colors.shadowColor.opacity > light.colors.shadowColor.opacity)
    #expect(light.colors.focusRing.opacity == 0.5)
    #expect(dark.colors.focusRing.opacity == 0.5)

    let custom = AccentColor.custom(
      light: Color(red: 0.2, green: 0.4, blue: 0.6, opacity: 0.8),
      dark: Color(red: 0.3, green: 0.5, blue: 0.7, opacity: 0.9))
    #expect(custom.pressedColor(for: .light).opacity == 0.8)
    #expect(custom.pressedColor(for: .dark).opacity == 0.9)

    // A Dark prominent button casts the shadow measured of macOS 15.7.7, black at 0.42, which is darker than the
    // theme's shadowColor, as a Light one's 0.24 is lighter than its (SequoiaButtonVisualTests holds both).
    let buttonOps = SequoiaButtonRenderer().render(
      title: "OK", style: .borderedProminent, frame: Rect(x: 0, y: 0, width: 64, height: 22),
      theme: dark, textMeasurer: FixedWidthTextMeasurer()
    ).drawOps
    let darkProminentShadow = Color(red: 0, green: 0, blue: 0, opacity: 0.42)
    #expect(darkProminentShadow.opacity > dark.colors.shadowColor.opacity)
    let shadowMatchesDarkProminent = buttonOps.contains {
      if case .blurShadow(_, _, let continuous, _, _, _, let color) = $0 {
        return continuous && color == darkProminentShadow
      }
      return false
    }
    #expect(shadowMatchesDarkProminent)
  }
}
