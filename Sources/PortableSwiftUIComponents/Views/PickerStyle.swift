public import PortableSwiftUI

/// How a `Picker` draws its options, as its `PickerStyle` resolves on the macOS 15 Sequoia desktop.
public enum ResolvedPickerStyle: Hashable, Sendable {
  /// A popup button showing the selected option's title, which opens a dropdown list of the options with a checkmark
  /// on the selected one.
  case menu
  /// A segmented control with a segment for each option, as `SegmentedControl` draws it.
  case segmented
  /// A radio button for each option, as `RadioGroup` draws them.
  case radioGroup
  /// The rows of the list a `.menu` picker opens, shown in place under the picker's label, each a row of the control's
  /// height with a checkmark on the selected one, as `PickerMenuRenderer` draws them.
  case inline
}

/// The look of a `Picker`, as `pickerStyle(_:)` sets it for a subtree. A style says how a picker of it draws.
public protocol PickerStyle: Sendable {
  /// How a `Picker` of this style draws its options.
  var resolved: ResolvedPickerStyle { get }
}

/// The style a `Picker` takes where none is set: `.menu`, the popup button of the macOS 15 Sequoia desktop.
public struct AutomaticPickerStyle: PickerStyle {
  public init() {}

  public var resolved: ResolvedPickerStyle { .menu }
}

/// A popup button showing the selected option's title, which opens a dropdown list of the options.
public struct MenuPickerStyle: PickerStyle {
  public init() {}

  public var resolved: ResolvedPickerStyle { .menu }
}

/// A segmented control with a segment for each option.
public struct SegmentedPickerStyle: PickerStyle {
  public init() {}

  public var resolved: ResolvedPickerStyle { .segmented }
}

/// A radio button for each option.
public struct RadioGroupPickerStyle: PickerStyle {
  public init() {}

  public var resolved: ResolvedPickerStyle { .radioGroup }
}

/// The rows of the list under the picker's label, with a checkmark on the selected one.
public struct InlinePickerStyle: PickerStyle {
  public init() {}

  public var resolved: ResolvedPickerStyle { .inline }
}

extension PickerStyle where Self == AutomaticPickerStyle {
  /// The style a `Picker` takes on the macOS 15 Sequoia desktop: `.menu`.
  public static var automatic: AutomaticPickerStyle { AutomaticPickerStyle() }
}

extension PickerStyle where Self == MenuPickerStyle {
  /// A popup button and a dropdown list.
  public static var menu: MenuPickerStyle { MenuPickerStyle() }
}

extension PickerStyle where Self == SegmentedPickerStyle {
  /// A segmented control.
  public static var segmented: SegmentedPickerStyle { SegmentedPickerStyle() }
}

extension PickerStyle where Self == RadioGroupPickerStyle {
  /// A radio button for each option.
  public static var radioGroup: RadioGroupPickerStyle { RadioGroupPickerStyle() }
}

extension PickerStyle where Self == InlinePickerStyle {
  /// The rows of the list in place, under the label.
  public static var inline: InlinePickerStyle { InlinePickerStyle() }
}

@MainActor
private struct PickerStyleKey: EnvironmentKey {
  static let defaultValue: ResolvedPickerStyle = AutomaticPickerStyle().resolved
}

extension EnvironmentValues {
  /// How the `Picker` views of this subtree draw their options, as the `pickerStyle(_:)` around them resolves;
  /// `.menu` where none is set.
  public var pickerStyle: ResolvedPickerStyle {
    get { self[PickerStyleKey.self] }
    set { self[PickerStyleKey.self] = newValue }
  }
}

extension View {
  /// Sets the style of the `Picker` views of this view's subtree: `.automatic`, `.menu`, `.segmented`, `.radioGroup`
  /// or `.inline`. A `Picker` reads it from `EnvironmentValues.pickerStyle`.
  public func pickerStyle<S: PickerStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.pickerStyle, style.resolved)
  }
}
