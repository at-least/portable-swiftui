public import SwiftOneUI

@MainActor
private struct SequoiaThemeKey: EnvironmentKey {
  static let defaultValue = SequoiaTheme.light
}

@MainActor
private struct ControlSizeKey: EnvironmentKey {
  static let defaultValue = ControlSize.regular
}

extension EnvironmentValues {
  /// The active macOS 15 Sequoia visual theme for controls and material surfaces in this subtree.
  public var sequoiaTheme: SequoiaTheme {
    get { self[SequoiaThemeKey.self] }
    set { self[SequoiaThemeKey.self] = newValue }
  }

  /// The standard macOS 15 Sequoia control size scale for controls in this subtree.
  public var controlSize: ControlSize {
    get { self[ControlSizeKey.self] }
    set { self[ControlSizeKey.self] = newValue }
  }
}

/// Returns `environment.sequoiaTheme`, replacing `typography.families` when
/// `environment.defaultFontFamilies` is non-empty so bundled test fonts propagate without host font fallback.
@MainActor
public func resolvedSequoiaTheme(in environment: EnvironmentValues) -> SequoiaTheme {
  var theme = environment.sequoiaTheme
  if !environment.defaultFontFamilies.isEmpty {
    theme.typography.families = environment.defaultFontFamilies
  }
  return theme
}

/// Converts a `ViewGraph` `PrimitiveInteractionState` into a renderer `ControlState`.
public func controlState(from interaction: PrimitiveInteractionState) -> ControlState {
  ControlState(
    isHovered: interaction.isHovered,
    isPressed: interaction.isPressed,
    isFocused: interaction.isFocused,
    isDisabled: interaction.isDisabled,
    appearsActive: interaction.appearsActive)
}

@MainActor
private struct PreferredColorSchemeModifier: ViewModifier {
  let colorScheme: ColorScheme
  @Environment(\.sequoiaTheme) private var currentTheme

  func body(content: Content) -> some View {
    content.sequoiaTheme(
      SequoiaTheme(
        colorScheme: colorScheme,
        accentColor: currentTheme.accentColor,
        typography: currentTheme.typography,
        radii: currentTheme.radii))
  }
}

extension View {
  /// Overrides the active `SequoiaTheme` for this view's subtree.
  public func sequoiaTheme(_ theme: SequoiaTheme) -> EnvironmentModifierView<Self> {
    environment(\.sequoiaTheme, theme)
  }

  /// Switches the subtree's `SequoiaTheme` polarity while preserving its accent color, typography, and radii.
  public func preferredColorScheme(_ colorScheme: ColorScheme) -> some View {
    modifier(PreferredColorSchemeModifier(colorScheme: colorScheme))
  }

  /// Overrides the `ControlSize` applied to controls in this view's subtree.
  public func controlSize(_ size: ControlSize) -> EnvironmentModifierView<Self> {
    environment(\.controlSize, size)
  }
}
