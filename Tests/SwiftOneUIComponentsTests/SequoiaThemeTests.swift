import SwiftOneUI
import SwiftOneUIComponents
import Testing

@Suite struct SequoiaThemeTests {
  @Test func `light and dark themes provide distinct semantic surfaces, labels, and accents`() {
    let light = SequoiaTheme.light
    let dark = SequoiaTheme.dark

    #expect(light.colorScheme == .light)
    #expect(dark.colorScheme == .dark)

    // Light window surface is bright; dark window surface is dark.
    #expect(light.colors.windowBackground.red > 0.85)
    #expect(dark.colors.windowBackground.red < 0.2)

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
}
