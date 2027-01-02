public import PortableSwiftUI

@MainActor
private struct SequoiaThemeKey: EnvironmentKey {
  static let defaultValue = SequoiaTheme.light
}

@MainActor
private struct ControlSizeKey: EnvironmentKey {
  static let defaultValue = ControlSize.regular
}

@MainActor
private struct ButtonStyleKey: EnvironmentKey {
  static let defaultValue: any ButtonStyle = DefaultButtonStyle()
}

@MainActor
private struct ToggleStyleKey: EnvironmentKey {
  static let defaultValue = SequoiaToggleStyle.switch
}

@MainActor
private struct ProgressViewStyleKey: EnvironmentKey {
  static let defaultValue = SequoiaProgressStyle.linear
}

@MainActor
private struct TextFieldStyleKey: EnvironmentKey {
  static let defaultValue = SequoiaTextFieldStyle.roundedBorder
}

@MainActor
private struct LabelsHiddenKey: EnvironmentKey {
  static let defaultValue = false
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

  /// The style of the `Button` views of this subtree, as the `buttonStyle(_:)` around them sets it: `.automatic`
  /// where none is set, the bordered push button of the macOS 15 Sequoia desktop. A style that is `Equatable`, as the
  /// built-in ones are, is compared with the one set before it, so that a view under it is reconciled again only where
  /// the style differs; one that is not is taken as new each time the view that sets it is reconciled.
  public var buttonStyle: any ButtonStyle {
    get { self[ButtonStyleKey.self] }
    set { self[ButtonStyleKey.self] = newValue }
  }

  /// The default style applied to `Toggle` views in this subtree.
  public var toggleStyle: SequoiaToggleStyle {
    get { self[ToggleStyleKey.self] }
    set { self[ToggleStyleKey.self] = newValue }
  }

  /// The default style applied to `ProgressView` views in this subtree.
  public var progressViewStyle: SequoiaProgressStyle {
    get { self[ProgressViewStyleKey.self] }
    set { self[ProgressViewStyleKey.self] = newValue }
  }

  /// The default style applied to `TextField` and `SecureField` views in this subtree.
  public var textFieldStyle: SequoiaTextFieldStyle {
    get { self[TextFieldStyleKey.self] }
    set { self[TextFieldStyleKey.self] = newValue }
  }

  /// Whether the labels of the controls in this subtree are hidden, as `labelsHidden()` sets it for them; `false`
  /// where none is set. A `Picker`, a `TextField`, a `SecureField` and a `ProgressView` whose label is hidden draws
  /// no label and still names itself by it to assistive technology.
  public var labelsHidden: Bool {
    get { self[LabelsHiddenKey.self] }
    set { self[LabelsHiddenKey.self] = newValue }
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

  /// Sets the style of the `Button` views of this view's subtree, the nearest style around a button winning: one of
  /// the built-in ones, `.automatic`, `.bordered`, `.borderedProminent`, `.plain`, `.borderless` or `.link`, or a style
  /// of your own, a `ButtonStyle`, with which `Button` says how a button draws itself. The button of a `Menu` of the
  /// `.button` look takes the built-in style around it too, and a style of your own makes its button as it makes a
  /// `Button`'s.
  public func buttonStyle<S: ButtonStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.buttonStyle, style)
  }

  /// Sets the style for `Toggle` views within this view's subtree.
  public func toggleStyle(_ style: SequoiaToggleStyle) -> EnvironmentModifierView<Self> {
    environment(\.toggleStyle, style)
  }

  /// Sets the style for `ProgressView` views within this view's subtree.
  public func progressViewStyle(_ style: SequoiaProgressStyle) -> EnvironmentModifierView<Self> {
    environment(\.progressViewStyle, style)
  }

  /// Sets the style for `TextField` and `SecureField` views within this view's subtree.
  public func textFieldStyle(_ style: SequoiaTextFieldStyle) -> EnvironmentModifierView<Self> {
    environment(\.textFieldStyle, style)
  }

  /// Hides the labels of the `Picker`, `TextField`, `SecureField` and `ProgressView` views in this view's subtree:
  /// a picker shows its options alone, a field shows no placeholder, and a progress view, which draws no label
  /// whatever, names itself as before. Each still names itself by its label to assistive technology.
  public func labelsHidden() -> EnvironmentModifierView<Self> {
    environment(\.labelsHidden, true)
  }
}
