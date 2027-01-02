public import PortableSwiftUI

/// The distances a `Label` is laid out with on macOS 15 Sequoia: the design's values, not ones measured in the macOS
/// 15 Tart VM.
enum LabelMetrics {
  /// Between the icon and the title of a label that shows the two side by side.
  static let iconTitleSpacing: Double = 6
  /// Between the icon and the title of a label that shows its icon over its title, as a `ContentUnavailableView` shows
  /// the one it is given.
  static let stackedIconTitleSpacing: Double = 12
  /// The side of a symbol a label stacks over its title, whatever the font of the environment; a symbol beside its
  /// title keeps that font's size.
  static let stackedIconSide: Double = 48
}

/// How a `Label` lays out its title and its icon, as the built-in `BuiltinLabelStyle` of its `labelStyle` resolves on
/// the macOS 15 Sequoia desktop.
public enum ResolvedLabelStyle: Hashable, Sendable {
  /// The look of the labels around it, where one is set: `.titleAndIcon`, except under a view that stacks a label's
  /// icon over its title, as `ContentUnavailableView` does.
  case automatic
  /// The icon, then the title, side by side.
  case titleAndIcon
  /// The title alone.
  case titleOnly
  /// The icon alone, named by the title to assistive technology.
  case iconOnly
}

/// The built-in look of a `Label`, as `labelStyle(_:)` sets it for a subtree: a style says how a label of it lays out
/// its title and its icon. A style of your own is a `LabelStyle`, set on the `Label` itself.
public protocol BuiltinLabelStyle: Sendable {
  /// How a `Label` of this style lays out its title and its icon.
  var resolved: ResolvedLabelStyle { get }
}

/// The style a `Label` takes where none is set: `.automatic`, the look of the labels around it, which is
/// `.titleAndIcon`.
public struct DefaultLabelStyle: BuiltinLabelStyle {
  public init() {}

  public var resolved: ResolvedLabelStyle { .automatic }
}

/// The icon, then the title, side by side.
public struct TitleAndIconLabelStyle: BuiltinLabelStyle {
  public init() {}

  public var resolved: ResolvedLabelStyle { .titleAndIcon }
}

/// The title alone.
public struct TitleOnlyLabelStyle: BuiltinLabelStyle {
  public init() {}

  public var resolved: ResolvedLabelStyle { .titleOnly }
}

/// The icon alone, named by the title to assistive technology.
public struct IconOnlyLabelStyle: BuiltinLabelStyle {
  public init() {}

  public var resolved: ResolvedLabelStyle { .iconOnly }
}

extension BuiltinLabelStyle where Self == DefaultLabelStyle {
  /// The look of the labels around it, `.titleAndIcon`.
  public static var automatic: DefaultLabelStyle { DefaultLabelStyle() }
}

extension BuiltinLabelStyle where Self == TitleAndIconLabelStyle {
  /// The icon, then the title.
  public static var titleAndIcon: TitleAndIconLabelStyle { TitleAndIconLabelStyle() }
}

extension BuiltinLabelStyle where Self == TitleOnlyLabelStyle {
  /// The title alone.
  public static var titleOnly: TitleOnlyLabelStyle { TitleOnlyLabelStyle() }
}

extension BuiltinLabelStyle where Self == IconOnlyLabelStyle {
  /// The icon alone.
  public static var iconOnly: IconOnlyLabelStyle { IconOnlyLabelStyle() }
}

/// What a `LabelStyle` is given for one label: its `title` and its `icon`.
@MainActor
public struct LabelStyleConfiguration<Title: View, Icon: View> {
  public var title: Title
  public var icon: Icon

  public init(title: Title, icon: Icon) {
    self.title = title
    self.icon = icon
  }
}

/// A style of your own for `Label` views: the views `makeBody(configuration:)` returns are the label, in place of
/// what the built-in styles lay out.
///
/// The style is generic over the title and the icon it is given, as each is a view of any type: `struct
/// TrailingIconLabelStyle<Title: View, Icon: View>: LabelStyle`. It is set on the `Label` itself by `labelStyle(_:)`
/// on `Label`, which finds those types from the label's; the built-in styles, `BuiltinLabelStyle`, are set on any view
/// and reach the labels inside it through the environment.
@MainActor
public protocol LabelStyle<Title, Icon> {
  associatedtype Title: View
  associatedtype Icon: View
  associatedtype Body: View
  @ViewBuilder @MainActor func makeBody(configuration: LabelStyleConfiguration<Title, Icon>) -> Body
}

@MainActor
private struct LabelStyleKey: EnvironmentKey {
  static let defaultValue: ResolvedLabelStyle = DefaultLabelStyle().resolved
}

/// Whether the view is one that shows a label's icon over its title, which `ContentUnavailableView` sets for the label
/// it shows: an `.automatic` label then stacks the two.
@MainActor
private struct LabelIconAboveTitleKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// How the `Label` views of this subtree lay out their title and icon, as the `labelStyle(_:)` around them
  /// resolves; `.automatic` where none is set.
  public var labelStyle: ResolvedLabelStyle {
    get { self[LabelStyleKey.self] }
    set { self[LabelStyleKey.self] = newValue }
  }

  /// Whether an `.automatic` `Label` in this subtree stacks its icon over its title, as `ContentUnavailableView` shows
  /// the one it is given.
  var labelIconAboveTitle: Bool {
    get { self[LabelIconAboveTitleKey.self] }
    set { self[LabelIconAboveTitleKey.self] = newValue }
  }
}

extension View {
  /// Sets the style of the `Label` views of this view's subtree: `.automatic`, `.titleAndIcon`, `.titleOnly` or
  /// `.iconOnly`, the built-in looks, which a `Label` reads from `EnvironmentValues.labelStyle`. A style of your own,
  /// a `LabelStyle`, is set on the label itself, by `labelStyle(_:)` on `Label`.
  public func labelStyle<S: BuiltinLabelStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.labelStyle, style.resolved)
  }
}

/// A label on macOS 15 Sequoia: an icon with a title, as `Label("Star", systemImage: "star")`, or any two views, as
/// `Label { Text("Star") } icon: { Circle() }`; a symbol is drawn in the foreground style and the title in the font of
/// the environment.
///
/// How it lays out the two comes from the built-in `labelStyle(_:)` in its environment, `.automatic` where none is
/// set, which is `.titleAndIcon`: the icon, `LabelMetrics.iconTitleSpacing` before the title, their middles on one
/// line. `.titleOnly` shows the title alone and `.iconOnly` the icon alone, named by the title to assistive technology
/// where the title says something. A style of your own is set on the label itself, by `labelStyle(_:)` on `Label`.
@MainActor
public struct Label<Title: View, Icon: View>: View {
  public var title: Title
  public var icon: Icon

  @Environment(\.labelStyle) private var labelStyle
  @Environment(\.labelIconAboveTitle) private var labelIconAboveTitle

  /// Creates a label of the views `title` and `icon` build.
  public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) {
    self.title = title()
    self.icon = icon()
  }

  public var body: some View {
    let titleText = title.optionTitle()
    switch labelStyle {
    case .titleOnly:
      title
    case .iconOnly:
      if titleText.isEmpty {
        icon
      } else {
        icon.accessibilityLabel(titleText)
      }
    case .titleAndIcon:
      HStack(alignment: .center, spacing: LabelMetrics.iconTitleSpacing) {
        icon
        title
      }
    case .automatic where labelIconAboveTitle:
      VStack(alignment: .center, spacing: LabelMetrics.stackedIconTitleSpacing) {
        icon.font(Font(size: LabelMetrics.stackedIconSide))
        title
      }
    case .automatic:
      HStack(alignment: .center, spacing: LabelMetrics.iconTitleSpacing) {
        icon
        title
      }
    }
  }
}

extension Label where Title == Text, Icon == Image {
  /// Creates a label titled `title` with the symbol `name`, as `Image(systemName:)` draws it.
  public init(_ title: String, systemImage name: String) {
    self.title = Text(title)
    self.icon = Image(systemName: name)
  }
}

extension Label {
  /// Styles this label with `style`, a style of your own: the views `style.makeBody(configuration:)` returns are the
  /// label, in place of what the built-in styles lay out. The style is generic over the title and the icon it is
  /// given, so `.labelStyle(MyStyle())` names no type: `MyStyle<Title, Icon>` is found from the label's.
  ///
  /// Unlike a `BuiltinLabelStyle`, which `View.labelStyle(_:)` sets on any view for the labels inside it, a style of
  /// your own is set on the `Label` itself, as it is part of the label's view.
  public func labelStyle<S: LabelStyle<Title, Icon>>(_ style: S) -> some View {
    StyledLabel(title: title, icon: icon, style: style)
  }
}

/// A `Label` of a style of its own, `Style`: the views `Style.makeBody(configuration:)` returns.
@MainActor
struct StyledLabel<Title: View, Icon: View, Style: LabelStyle<Title, Icon>>: View {
  var title: Title
  var icon: Icon
  var style: Style

  var body: some View {
    style.makeBody(configuration: LabelStyleConfiguration(title: title, icon: icon))
  }
}
