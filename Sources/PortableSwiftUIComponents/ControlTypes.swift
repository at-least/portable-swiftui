public import PortableSwiftUI

/// Appearance polarity matching macOS 15 Sequoia Light and Dark modes.
public enum ColorScheme: String, CaseIterable, Hashable, Sendable {
  case light
  case dark
}

/// Standard macOS 15 Sequoia control size scale.
public enum ControlSize: String, CaseIterable, Hashable, Sendable {
  case mini
  case small
  case regular
  case large
}

/// macOS 15 Sequoia accent color choices.
public enum AccentColor: Hashable, Sendable {
  case blue
  case purple
  case pink
  case red
  case orange
  case yellow
  case green
  case graphite
  case custom(light: Color, dark: Color)

  /// Primary accent sRGB color for the given appearance.
  public func color(for scheme: ColorScheme) -> Color {
    switch (self, scheme) {
    case (.blue, .light): Color(red: 0.0, green: 0.478, blue: 1.0)
    case (.blue, .dark): Color(red: 0.039, green: 0.518, blue: 1.0)
    case (.purple, .light): Color(red: 0.584, green: 0.239, blue: 0.588)
    case (.purple, .dark): Color(red: 0.647, green: 0.314, blue: 0.655)
    case (.pink, .light): Color(red: 0.969, green: 0.310, blue: 0.620)
    case (.pink, .dark): Color(red: 1.0, green: 0.388, blue: 0.667)
    case (.red, .light): Color(red: 0.878, green: 0.220, blue: 0.243)
    case (.red, .dark): Color(red: 0.925, green: 0.298, blue: 0.318)
    case (.orange, .light): Color(red: 0.969, green: 0.510, blue: 0.106)
    case (.orange, .dark): Color(red: 1.0, green: 0.573, blue: 0.188)
    case (.yellow, .light): Color(red: 0.969, green: 0.722, blue: 0.145)
    case (.yellow, .dark): Color(red: 1.0, green: 0.784, blue: 0.224)
    case (.green, .light): Color(red: 0.384, green: 0.729, blue: 0.275)
    case (.green, .dark): Color(red: 0.443, green: 0.784, blue: 0.333)
    case (.graphite, .light): Color(red: 0.549, green: 0.549, blue: 0.549)
    case (.graphite, .dark): Color(red: 0.596, green: 0.596, blue: 0.596)
    case (.custom(let light, _), .light): light
    case (.custom(_, let dark), .dark): dark
    }
  }

  /// Pressed-state accent sRGB color (slightly darkened in Light, slightly brightened/shifted in Dark).
  public func pressedColor(for scheme: ColorScheme) -> Color {
    let base = color(for: scheme)
    switch scheme {
    case .light:
      return Color(
        red: max(0, base.red * 0.84),
        green: max(0, base.green * 0.84),
        blue: max(0, base.blue * 0.84),
        opacity: base.opacity)
    case .dark:
      return Color(
        red: min(1, base.red + (1 - base.red) * 0.16),
        green: min(1, base.green + (1 - base.green) * 0.16),
        blue: min(1, base.blue + (1 - base.blue) * 0.16),
        opacity: base.opacity)
    }
  }

  /// Translucent halo used for keyboard focus rings.
  public func focusRingColor(for scheme: ColorScheme) -> Color {
    let base = color(for: scheme)
    return Color(red: base.red, green: base.green, blue: base.blue, opacity: 0.5)
  }
}

/// Interactive and window-activation state passed into control renderers.
public struct ControlState: Hashable, Sendable {
  public var isHovered: Bool
  public var isPressed: Bool
  public var isFocused: Bool
  public var isDisabled: Bool
  public var appearsActive: Bool

  public static let normal = ControlState()
  public static let disabled = ControlState(isDisabled: true)

  public init(
    isHovered: Bool = false,
    isPressed: Bool = false,
    isFocused: Bool = false,
    isDisabled: Bool = false,
    appearsActive: Bool = true
  ) {
    self.isHovered = isHovered
    self.isPressed = isPressed
    self.isFocused = isFocused
    self.isDisabled = isDisabled
    self.appearsActive = appearsActive
  }

  /// Whether a keyboard focus ring should be drawn for this control.
  public var showsFocusRing: Bool {
    isFocused && appearsActive && !isDisabled
  }
}

/// Pure-Swift rendering output for a single control: its ordered draw commands and accessibility metadata.
public struct RenderedControl: Hashable, Sendable {
  public var drawOps: [DrawOp]
  public var accessibility: AccessibilityInfo

  public init(drawOps: [DrawOp], accessibility: AccessibilityInfo) {
    self.drawOps = drawOps
    self.accessibility = accessibility
  }
}

/// Linearly interpolates two sRGB colors by `t` clamped to `0...1`.
package func blendColors(_ a: Color, _ b: Color, t: Double) -> Color {
  let clamped = min(1, max(0, t))
  let inv = 1 - clamped
  return Color(
    red: a.red * inv + b.red * clamped,
    green: a.green * inv + b.green * clamped,
    blue: a.blue * inv + b.blue * clamped,
    opacity: a.opacity * inv + b.opacity * clamped)
}

/// Scales a color's opacity channel by `factor` clamped to `0...1`.
package func scaleAlpha(_ color: Color, by factor: Double) -> Color {
  Color(
    red: color.red,
    green: color.green,
    blue: color.blue,
    opacity: min(1, max(0, color.opacity * factor)))
}

/// Formats a floating-point number cleanly for accessibility labels, dropping a trailing `.0`.
package func formatControlNumber(_ value: Double) -> String {
  let rounded = (value * 1000).rounded() / 1000
  let text = rounded.description
  return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
}
