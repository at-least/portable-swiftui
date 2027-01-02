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

/// How a `Label` of one of the built-in styles lays out its title and its icon, which `resolved` says, as
/// `labelStyle(_:)` sets the style for a subtree.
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

/// What a `LabelStyle` is given for one label: its `title` and its `icon`, views of any type held in an `AnyView` each.
@MainActor
public struct LabelStyleConfiguration {
  public var title: AnyView
  public var icon: AnyView

  public init(title: AnyView, icon: AnyView) {
    self.title = title
    self.icon = icon
  }
}

/// A style for `Label` views: the views `makeBody(configuration:)` returns are the label, in place of what the
/// built-in styles lay out. The style says nothing of the types of the title and the icon, which it reads from the
/// configuration.
///
/// A style is set on a label itself or on any view around it by `labelStyle(_:)`, which reaches the labels inside
/// through the environment, the nearest one around a label winning. The built-in styles conform too, and a `Label`
/// lays itself out for one of them as a `SequoiaBuiltinLabelStyle` says; a style of your own makes the label. A style
/// that is `Equatable` is compared with the one set before it, so that the views under it are reconciled again only
/// where it differs.
@MainActor
public protocol LabelStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor func makeBody(configuration: LabelStyleConfiguration) -> Body
}

/// What the built-in `LabelStyle` views of this module say: how a label of the style lays out its title and its icon,
/// `resolved`. A `Label` lays itself out so for a style of this protocol, and by `makeBody(configuration:)` for any
/// other style.
@MainActor
public protocol SequoiaBuiltinLabelStyle: LabelStyle {
  /// How a `Label` of this style lays out its title and its icon.
  var resolved: ResolvedLabelStyle { get }
}

extension SequoiaBuiltinLabelStyle {
  /// A label of this style with the configuration's title and icon: what a view that calls a built-in style's
  /// `makeBody` itself gets.
  public func makeBody(configuration: LabelStyleConfiguration) -> some View {
    Label {
      configuration.title
    } icon: {
      configuration.icon
    }.labelStyle(self)
  }
}

/// The style a `Label` takes where none is set: `.automatic`, the look of the labels around it, which is
/// `.titleAndIcon`.
public struct DefaultLabelStyle: SequoiaBuiltinLabelStyle, Hashable {
  public init() {}

  public var resolved: ResolvedLabelStyle { .automatic }
}

/// The icon, then the title, side by side.
public struct TitleAndIconLabelStyle: SequoiaBuiltinLabelStyle, Hashable {
  public init() {}

  public var resolved: ResolvedLabelStyle { .titleAndIcon }
}

/// The title alone.
public struct TitleOnlyLabelStyle: SequoiaBuiltinLabelStyle, Hashable {
  public init() {}

  public var resolved: ResolvedLabelStyle { .titleOnly }
}

/// The icon alone, named by the title to assistive technology.
public struct IconOnlyLabelStyle: SequoiaBuiltinLabelStyle, Hashable {
  public init() {}

  public var resolved: ResolvedLabelStyle { .iconOnly }
}

extension LabelStyle where Self == DefaultLabelStyle {
  /// The look of the labels around it, `.titleAndIcon`.
  public static var automatic: DefaultLabelStyle { DefaultLabelStyle() }
}

extension LabelStyle where Self == TitleAndIconLabelStyle {
  /// The icon, then the title.
  public static var titleAndIcon: TitleAndIconLabelStyle { TitleAndIconLabelStyle() }
}

extension LabelStyle where Self == TitleOnlyLabelStyle {
  /// The title alone.
  public static var titleOnly: TitleOnlyLabelStyle { TitleOnlyLabelStyle() }
}

extension LabelStyle where Self == IconOnlyLabelStyle {
  /// The icon alone.
  public static var iconOnly: IconOnlyLabelStyle { IconOnlyLabelStyle() }
}

@MainActor
private struct LabelStyleKey: EnvironmentKey {
  static let defaultValue: any LabelStyle = DefaultLabelStyle()
}

/// Whether the view is one that shows a label's icon over its title, which `ContentUnavailableView` sets for the label
/// it shows: an `.automatic` label then stacks the two.
@MainActor
private struct LabelIconAboveTitleKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// The style of the `Label` views of this subtree, as the `labelStyle(_:)` around them sets it: `.automatic` where
  /// none is set, the look of the labels around it. A style that is `Equatable`, as the built-in ones are, is compared
  /// with the one set before it, so that a view under it is reconciled again only where the style differs; one that is
  /// not is taken as new each time the view that sets it is reconciled.
  public var labelStyle: any LabelStyle {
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
  /// Sets the style of the `Label` views of this view's subtree, the nearest style around a label winning: one of the
  /// built-in ones, `.automatic`, `.titleAndIcon`, `.titleOnly` or `.iconOnly`, or a style of your own, a `LabelStyle`,
  /// with which `Label` says how a label lays itself out.
  public func labelStyle<S: LabelStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.labelStyle, style)
  }
}

/// A label on macOS 15 Sequoia: an icon with a title, as `Label("Star", systemImage: "star")`, or any two views, as
/// `Label { Text("Star") } icon: { Circle() }`; a symbol is drawn in the foreground style and the title in the font of
/// the environment.
///
/// How it lays out the two comes from `labelStyle(_:)` in its environment, `.automatic` where none is set, which is
/// `.titleAndIcon`: the icon, `LabelMetrics.iconTitleSpacing` before the title, their middles on one line. `.titleOnly`
/// shows the title alone and `.iconOnly` the icon alone, named by the title to assistive technology where the title
/// says something; a title whose `body` is read through a dynamic property, as `@Environment`, says nothing here. A style of your own, any other `LabelStyle`, is made by `Label` as its `makeBody(configuration:)`
/// says, with the title and the icon it is given.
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
    if let builtIn = labelStyle as? any SequoiaBuiltinLabelStyle {
      builtInLabel(resolved: builtIn.resolved)
    } else {
      AnyView(
        holding: labelStyle.makeBody(
          configuration: LabelStyleConfiguration(title: AnyView(title), icon: AnyView(icon))))
    }
  }

  /// The label as the built-in style of `resolved` lays it out.
  @ViewBuilder
  private func builtInLabel(resolved: ResolvedLabelStyle) -> some View {
    switch resolved {
    case .titleOnly:
      title
    case .iconOnly:
      let titleText = title.optionTitle()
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

extension Label: TitledView {
  package var titleView: any View { title }
}

extension Label where Title == Text, Icon == Image {
  /// Creates a label titled `title` with the symbol `name`, as `Image(systemName:)` draws it.
  public init(_ title: String, systemImage name: String) {
    self.title = Text(title)
    self.icon = Image(systemName: name)
  }
}
