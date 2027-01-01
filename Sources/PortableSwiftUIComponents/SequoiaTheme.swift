public import PortableSwiftUI

/// The sRGB color of the hex triplet `0xRRGGBB`, each byte over 255: the one spelling of a measured color here.
internal func sequoiaSRGB(_ hex: UInt32, opacity: Double = 1) -> Color {
  Color(
    red: Double((hex >> 16) & 0xFF) / 255.0,
    green: Double((hex >> 8) & 0xFF) / 255.0,
    blue: Double(hex & 0xFF) / 255.0,
    opacity: opacity)
}

/// Semantic color palette for macOS 15 Sequoia.
public struct SequoiaColors: Hashable, Sendable {
  public var windowBackground: Color
  public var controlBackground: Color
  public var underPageBackground: Color
  public var surfaceElevated: Color

  public var labelPrimary: Color
  public var labelSecondary: Color
  public var labelTertiary: Color
  public var labelDisabled: Color
  public var labelOnAccent: Color

  public var separator: Color
  public var controlFill: Color
  public var controlFillHover: Color
  public var controlFillPressed: Color
  public var controlFillDisabled: Color
  public var controlBorder: Color
  public var controlBorderDisabled: Color

  public var trackOff: Color
  public var trackOffHover: Color
  public var trackInactive: Color
  public var segmentedBackground: Color
  public var segmentedSelectedFill: Color
  public var knobFill: Color
  public var knobBorder: Color
  public var shadowColor: Color

  public var accent: Color
  public var accentPressed: Color
  public var focusRing: Color
  public var destructive: Color
  public var destructivePressed: Color

  public init(
    windowBackground: Color,
    controlBackground: Color,
    underPageBackground: Color,
    surfaceElevated: Color,
    labelPrimary: Color,
    labelSecondary: Color,
    labelTertiary: Color,
    labelDisabled: Color,
    labelOnAccent: Color,
    separator: Color,
    controlFill: Color,
    controlFillHover: Color,
    controlFillPressed: Color,
    controlFillDisabled: Color,
    controlBorder: Color,
    controlBorderDisabled: Color,
    trackOff: Color,
    trackOffHover: Color,
    trackInactive: Color,
    segmentedBackground: Color,
    segmentedSelectedFill: Color,
    knobFill: Color,
    knobBorder: Color,
    shadowColor: Color,
    accent: Color,
    accentPressed: Color,
    focusRing: Color,
    destructive: Color,
    destructivePressed: Color
  ) {
    self.windowBackground = windowBackground
    self.controlBackground = controlBackground
    self.underPageBackground = underPageBackground
    self.surfaceElevated = surfaceElevated
    self.labelPrimary = labelPrimary
    self.labelSecondary = labelSecondary
    self.labelTertiary = labelTertiary
    self.labelDisabled = labelDisabled
    self.labelOnAccent = labelOnAccent
    self.separator = separator
    self.controlFill = controlFill
    self.controlFillHover = controlFillHover
    self.controlFillPressed = controlFillPressed
    self.controlFillDisabled = controlFillDisabled
    self.controlBorder = controlBorder
    self.controlBorderDisabled = controlBorderDisabled
    self.trackOff = trackOff
    self.trackOffHover = trackOffHover
    self.trackInactive = trackInactive
    self.segmentedBackground = segmentedBackground
    self.segmentedSelectedFill = segmentedSelectedFill
    self.knobFill = knobFill
    self.knobBorder = knobBorder
    self.shadowColor = shadowColor
    self.accent = accent
    self.accentPressed = accentPressed
    self.focusRing = focusRing
    self.destructive = destructive
    self.destructivePressed = destructivePressed
  }
}

/// Active and inactive colors for macOS 15 Sequoia window traffic-light buttons.
public struct SequoiaTrafficLights: Hashable, Sendable {
  public var closeActiveFill: Color
  public var closeActiveBorder: Color
  public var minimizeActiveFill: Color
  public var minimizeActiveBorder: Color
  public var zoomActiveFill: Color
  public var zoomActiveBorder: Color
  public var inactiveFill: Color
  public var inactiveBorder: Color
  public var diameter: Double
  public var spacing: Double

  public init(
    closeActiveFill: Color,
    closeActiveBorder: Color,
    minimizeActiveFill: Color,
    minimizeActiveBorder: Color,
    zoomActiveFill: Color,
    zoomActiveBorder: Color,
    inactiveFill: Color,
    inactiveBorder: Color,
    diameter: Double = 12,
    spacing: Double = 8
  ) {
    self.closeActiveFill = closeActiveFill
    self.closeActiveBorder = closeActiveBorder
    self.minimizeActiveFill = minimizeActiveFill
    self.minimizeActiveBorder = minimizeActiveBorder
    self.zoomActiveFill = zoomActiveFill
    self.zoomActiveBorder = zoomActiveBorder
    self.inactiveFill = inactiveFill
    self.inactiveBorder = inactiveBorder
    self.diameter = diameter
    self.spacing = spacing
  }

  public func closeColor(windowAppearsActive: Bool) -> Color {
    windowAppearsActive ? closeActiveFill : inactiveFill
  }

  public func minimizeColor(windowAppearsActive: Bool) -> Color {
    windowAppearsActive ? minimizeActiveFill : inactiveFill
  }

  public func zoomColor(windowAppearsActive: Bool) -> Color {
    windowAppearsActive ? zoomActiveFill : inactiveFill
  }
}

/// Standard macOS 15 Sequoia semantic typography roles (`largeTitle` through `caption2`).
public enum SequoiaTextRole: String, CaseIterable, Hashable, Sendable {
  case largeTitle
  case title
  case title2
  case title3
  case headline
  case body
  case callout
  case subheadline
  case footnote
  case caption
  case caption2
}

/// Typography specification for one `SequoiaTextRole`.
public struct SequoiaTextSpec: Hashable, Sendable {
  public var size: Double
  public var lineHeight: Double
  public var weight: FontWeight

  public init(size: Double, lineHeight: Double, weight: FontWeight) {
    self.size = size
    self.lineHeight = lineHeight
    self.weight = weight
  }
}

/// macOS 15 Sequoia standard typography scale.
public struct SequoiaTypography: Hashable, Sendable {
  public var families: [String]

  public init(families: [String] = ["Inter", "Noto Sans", "Noto Sans CJK TC"]) {
    self.families = families
  }

  public func spec(for role: SequoiaTextRole) -> SequoiaTextSpec {
    switch role {
    case .largeTitle: SequoiaTextSpec(size: 26, lineHeight: 32, weight: .regular)
    case .title: SequoiaTextSpec(size: 22, lineHeight: 26, weight: .regular)
    case .title2: SequoiaTextSpec(size: 17, lineHeight: 22, weight: .regular)
    case .title3: SequoiaTextSpec(size: 15, lineHeight: 20, weight: .regular)
    case .headline: SequoiaTextSpec(size: 13, lineHeight: 16, weight: .bold)
    case .body: SequoiaTextSpec(size: 13, lineHeight: 16, weight: .regular)
    case .callout: SequoiaTextSpec(size: 12, lineHeight: 15, weight: .regular)
    case .subheadline: SequoiaTextSpec(size: 11, lineHeight: 14, weight: .regular)
    case .footnote: SequoiaTextSpec(size: 10, lineHeight: 13, weight: .regular)
    case .caption: SequoiaTextSpec(size: 10, lineHeight: 13, weight: .regular)
    case .caption2: SequoiaTextSpec(size: 10, lineHeight: 13, weight: .medium)
    }
  }

  public func textStyle(for role: SequoiaTextRole, color: Color) -> TextStyle {
    let entry = spec(for: role)
    return TextStyle(families: families, size: entry.size, weight: entry.weight, color: color)
  }
}

/// Standard corner radii for macOS 15 Sequoia surfaces and controls.
public struct SequoiaRadii: Hashable, Sendable {
  public var window: Double
  public var panel: Double
  public var focusRingOutset: Double
  public var focusRingLineWidth: Double

  public init(
    window: Double = 10,
    panel: Double = 8,
    focusRingOutset: Double = 2,
    focusRingLineWidth: Double = 3
  ) {
    self.window = window
    self.panel = panel
    self.focusRingOutset = focusRingOutset
    self.focusRingLineWidth = focusRingLineWidth
  }

  public func control(for size: ControlSize) -> Double {
    switch size {
    case .mini: 3.5
    case .small: 4
    case .regular: 5
    case .large: 6
    }
  }

  public func checkbox(for size: ControlSize) -> Double {
    switch size {
    case .mini: 3
    case .small: 3.5
    case .regular: 4
    case .large: 4.5
    }
  }
}

/// Standard macOS 15 Sequoia dimensional metrics for one `ControlSize`.
///
/// Each height but that of a pop-up button and a menu row, which are not measured, is the one AppKit gives the control
/// in macOS 15.7.7 (`intrinsicContentSize`). It is what the control takes up in a layout, whatever it draws inside: a
/// progress bar's track is thinner than it, and the knob of a `.mini` or `.large` slider up to a point taller at each
/// edge.
public struct SequoiaControlMetrics: Hashable, Sendable {
  /// The height of a text field, a secure field, a search field, a segmented control, a pop-up button and a menu row.
  public var height: Double
  public var fontSize: Double
  /// The space on either side of the text of a text field, a pop-up button and a segment.
  public var horizontalPadding: Double
  /// The height of a push button, the one that opens a menu too.
  public var buttonHeight: Double
  /// The space on either side of a push button's title or label, by which a title in the bundled Inter makes a
  /// `.regular` button as wide as macOS 15.7.7 makes it in its own font.
  public var buttonHorizontalPadding: Double
  public var switchWidth: Double
  public var switchHeight: Double
  public var switchKnobDiameter: Double
  /// The side of a checkbox's box and the diameter of a radio button's circle.
  public var checkboxSize: Double
  /// The height of a checkbox with its title.
  public var checkboxHeight: Double
  /// The height of one option of a radio group.
  public var radioHeight: Double
  /// The height of a slider, in whose middle its track and its knob are drawn.
  public var sliderHeight: Double
  public var sliderTrackHeight: Double
  public var sliderKnobDiameter: Double
  /// The height of a progress bar, in whose middle its track is drawn.
  public var progressHeight: Double
  public var progressTrackHeight: Double

  public init(
    height: Double,
    fontSize: Double,
    horizontalPadding: Double,
    buttonHeight: Double,
    buttonHorizontalPadding: Double,
    switchWidth: Double,
    switchHeight: Double,
    switchKnobDiameter: Double,
    checkboxSize: Double,
    checkboxHeight: Double,
    radioHeight: Double,
    sliderHeight: Double,
    sliderTrackHeight: Double,
    sliderKnobDiameter: Double,
    progressHeight: Double,
    progressTrackHeight: Double
  ) {
    self.height = height
    self.fontSize = fontSize
    self.horizontalPadding = horizontalPadding
    self.buttonHeight = buttonHeight
    self.buttonHorizontalPadding = buttonHorizontalPadding
    self.switchWidth = switchWidth
    self.switchHeight = switchHeight
    self.switchKnobDiameter = switchKnobDiameter
    self.checkboxSize = checkboxSize
    self.checkboxHeight = checkboxHeight
    self.radioHeight = radioHeight
    self.sliderHeight = sliderHeight
    self.sliderTrackHeight = sliderTrackHeight
    self.sliderKnobDiameter = sliderKnobDiameter
    self.progressHeight = progressHeight
    self.progressTrackHeight = progressTrackHeight
  }
}

/// Complete macOS 15 Sequoia design system bundle (Light & Dark semantic tokens, typography, radii, metrics, and
/// traffic-light colors).
public struct SequoiaTheme: Hashable, Sendable {
  public var colorScheme: ColorScheme
  public var accentColor: AccentColor
  public var colors: SequoiaColors
  public var typography: SequoiaTypography
  public var radii: SequoiaRadii
  public var trafficLights: SequoiaTrafficLights

  public static let light = SequoiaTheme(colorScheme: .light, accentColor: .blue)
  public static let dark = SequoiaTheme(colorScheme: .dark, accentColor: .blue)

  public init(
    colorScheme: ColorScheme,
    accentColor: AccentColor = .blue,
    typography: SequoiaTypography = SequoiaTypography(),
    radii: SequoiaRadii = SequoiaRadii()
  ) {
    self.colorScheme = colorScheme
    self.accentColor = accentColor
    self.typography = typography
    self.radii = radii
    self.colors = Self.makeColors(scheme: colorScheme, accentColor: accentColor)
    self.trafficLights = Self.makeTrafficLights(scheme: colorScheme)
  }

  /// Standard control dimensions for `size`.
  public func metrics(for size: ControlSize) -> SequoiaControlMetrics {
    switch size {
    case .mini:
      SequoiaControlMetrics(
        height: 16,
        fontSize: 10,
        horizontalPadding: 6,
        buttonHeight: 13,
        buttonHorizontalPadding: 5,
        switchWidth: 26,
        switchHeight: 15,
        switchKnobDiameter: 13,
        checkboxSize: 10,
        checkboxHeight: 11,
        radioHeight: 11,
        sliderHeight: 13,
        sliderTrackHeight: 3,
        sliderKnobDiameter: 14,
        progressHeight: 12,
        progressTrackHeight: 4)
    case .small:
      SequoiaControlMetrics(
        height: 18,
        fontSize: 11,
        horizontalPadding: 8,
        buttonHeight: 16,
        buttonHorizontalPadding: 6.5,
        switchWidth: 32,
        switchHeight: 18,
        switchKnobDiameter: 16,
        checkboxSize: 12,
        checkboxHeight: 14,
        radioHeight: 14,
        sliderHeight: 16,
        sliderTrackHeight: 3.5,
        sliderKnobDiameter: 16,
        progressHeight: 12,
        progressTrackHeight: 5)
    case .regular:
      SequoiaControlMetrics(
        height: 22,
        fontSize: 13,
        horizontalPadding: 10,
        buttonHeight: 20,
        buttonHorizontalPadding: 8.5,
        switchWidth: 38,
        switchHeight: 22,
        switchKnobDiameter: 20,
        checkboxSize: 14,
        checkboxHeight: 16,
        radioHeight: 16,
        sliderHeight: 20,
        sliderTrackHeight: 4,
        sliderKnobDiameter: 20,
        progressHeight: 18,
        progressTrackHeight: 6)
    case .large:
      SequoiaControlMetrics(
        height: 28,
        fontSize: 13,
        horizontalPadding: 14,
        buttonHeight: 28,
        buttonHorizontalPadding: 10,
        switchWidth: 38,
        switchHeight: 22,
        switchKnobDiameter: 20,
        checkboxSize: 16,
        checkboxHeight: 16,
        radioHeight: 16,
        sliderHeight: 20,
        sliderTrackHeight: 5,
        sliderKnobDiameter: 22,
        progressHeight: 18,
        progressTrackHeight: 8)
    }
  }

  /// `SequoiaControlMetrics.height` of a control of `size`.
  public func controlHeight(for size: ControlSize) -> Double {
    metrics(for: size).height
  }

  private static func makeColors(scheme: ColorScheme, accentColor: AccentColor) -> SequoiaColors {
    let accent = accentColor.color(for: scheme)
    let accentPressed = accentColor.pressedColor(for: scheme)
    let focusRing = accentColor.focusRingColor(for: scheme)

    switch scheme {
    case .light:
      return SequoiaColors(
        windowBackground: Color(red: 0.925, green: 0.925, blue: 0.925),
        controlBackground: Color(red: 1.0, green: 1.0, blue: 1.0),
        underPageBackground: Color(red: 0.898, green: 0.898, blue: 0.898),
        surfaceElevated: Color(red: 0.965, green: 0.965, blue: 0.965),
        labelPrimary: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.847),
        labelSecondary: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.498),
        labelTertiary: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.259),
        labelDisabled: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.259),
        labelOnAccent: Color(red: 1.0, green: 1.0, blue: 1.0),
        separator: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.098),
        controlFill: Color(red: 1.0, green: 1.0, blue: 1.0),
        controlFillHover: Color(red: 0.961, green: 0.961, blue: 0.961),
        controlFillPressed: Color(red: 0.902, green: 0.902, blue: 0.902),
        controlFillDisabled: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.50),
        controlBorder: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.15),
        controlBorderDisabled: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.08),
        trackOff: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.12),
        trackOffHover: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.16),
        trackInactive: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.10),
        segmentedBackground: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.06),
        segmentedSelectedFill: Color(red: 1.0, green: 1.0, blue: 1.0),
        knobFill: Color(red: 1.0, green: 1.0, blue: 1.0),
        knobBorder: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.12),
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.14),
        accent: accent,
        accentPressed: accentPressed,
        focusRing: focusRing,
        destructive: Color(red: 1.0, green: 0.231, blue: 0.188),
        destructivePressed: Color(red: 0.843, green: 0.176, blue: 0.137))
    case .dark:
      return SequoiaColors(
        windowBackground: Color(red: 0.196, green: 0.196, blue: 0.196),
        controlBackground: Color(red: 0.118, green: 0.118, blue: 0.118),
        underPageBackground: Color(red: 0.157, green: 0.157, blue: 0.157),
        surfaceElevated: Color(red: 0.235, green: 0.235, blue: 0.235),
        labelPrimary: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.847),
        labelSecondary: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.549),
        labelTertiary: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.247),
        labelDisabled: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.247),
        labelOnAccent: Color(red: 1.0, green: 1.0, blue: 1.0),
        separator: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.098),
        controlFill: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.247),
        controlFillHover: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.30),
        controlFillPressed: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.38),
        controlFillDisabled: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.08),
        controlBorder: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.14),
        controlBorderDisabled: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.06),
        trackOff: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.14),
        trackOffHover: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.20),
        trackInactive: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.10),
        segmentedBackground: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.08),
        segmentedSelectedFill: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.28),
        knobFill: Color(red: 0.96, green: 0.96, blue: 0.96),
        knobBorder: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.28),
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.35),
        accent: accent,
        accentPressed: accentPressed,
        focusRing: focusRing,
        destructive: Color(red: 1.0, green: 0.271, blue: 0.227),
        destructivePressed: Color(red: 0.851, green: 0.220, blue: 0.180))
    }
  }

  private static func makeTrafficLights(scheme: ColorScheme) -> SequoiaTrafficLights {
    let inactiveFill: Color
    let inactiveBorder: Color
    switch scheme {
    case .light:
      inactiveFill = Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.12)
      inactiveBorder = Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.15)
    case .dark:
      inactiveFill = Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.16)
      inactiveBorder = Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.12)
    }

    return SequoiaTrafficLights(
      closeActiveFill: Color(red: 1.0, green: 0.373, blue: 0.341),
      closeActiveBorder: Color(red: 0.878, green: 0.267, blue: 0.243),
      minimizeActiveFill: Color(red: 0.996, green: 0.737, blue: 0.180),
      minimizeActiveBorder: Color(red: 0.871, green: 0.631, blue: 0.137),
      zoomActiveFill: Color(red: 0.157, green: 0.784, blue: 0.251),
      zoomActiveBorder: Color(red: 0.102, green: 0.671, blue: 0.161),
      inactiveFill: inactiveFill,
      inactiveBorder: inactiveBorder)
  }
}
