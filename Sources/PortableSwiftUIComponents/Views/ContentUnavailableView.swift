public import PortableSwiftUI

/// The distances a `ContentUnavailableView` is laid out with on macOS 15 Sequoia, and the text it shows where it says
/// that a search found nothing: the design's values, not ones measured in the macOS 15 Tart VM. Its symbol is
/// `LabelMetrics.stackedIconSide` on a side, over its title, as the label it shows is an `.automatic` one under a view
/// that stacks the two.
enum ContentUnavailableViewMetrics {
  /// Between the label, with its icon over its title, and the description under it.
  static let descriptionSpacing: Double = 8
  /// Between the description, or the label where there is none, and the actions under them.
  static let actionsSpacing: Double = 20
  /// The least room between the view and the edges of what it is proposed.
  static let edgePadding: Double = 24
  /// What the title of the view of a search that found nothing says.
  static let searchTitle = "No Results"
  /// The symbol of the view of a search that found nothing.
  static let searchIconName = "magnifyingglass"
}

/// What a `ContentUnavailableView` says of a search that found nothing: the view titled "No Results" under a
/// magnifying glass, and the same with a description naming what was looked for.
extension ContentUnavailableView
where
  Label == PortableSwiftUIComponents.Label<Text, Image>, Description == EmptyView,
  Actions == EmptyView
{
  /// The view of a search that found nothing, its title under a magnifying glass.
  public static var search: ContentUnavailableView<Label, EmptyView, EmptyView> {
    ContentUnavailableView<Label, EmptyView, EmptyView>(
      ContentUnavailableViewMetrics.searchTitle,
      systemImage: ContentUnavailableViewMetrics.searchIconName)
  }
}

extension ContentUnavailableView
where
  Label == PortableSwiftUIComponents.Label<Text, Image>, Description == Text?, Actions == EmptyView
{
  /// The view of a search for `text` that found nothing: "No Results" under a magnifying glass, and a description
  /// naming `text`.
  public static func search(text: String) -> ContentUnavailableView<Label, Text?, EmptyView> {
    ContentUnavailableView<Label, Text?, EmptyView>(
      ContentUnavailableViewMetrics.searchTitle,
      systemImage: ContentUnavailableViewMetrics.searchIconName,
      description: Text("No results for “\(text)”"))
  }
}

/// The empty state of a content area on macOS 15 Sequoia: a label, its icon over its title, centered in the view with
/// a description under it and the actions under them, in the muted typography of the theme: the title at
/// `SequoiaTextRole.title2` and the description at `.callout`, both in `SequoiaColors.labelSecondary`, the icon too.
/// It fills the size it is proposed, so that it is centered in it, and keeps
/// `ContentUnavailableViewMetrics.edgePadding` from its edges.
///
/// `ContentUnavailableView(_:systemImage:)` shows a `Label` of a title and a symbol, with a `description` under it
/// where one is given; `ContentUnavailableView(label:description:actions:)` shows any views. The label is shown as a
/// label of the `.automatic` built-in style with its icon over its title, `LabelMetrics.stackedIconSide` on a side; the
/// actions are shown as they are, under the rest.
@MainActor
public struct ContentUnavailableView<Label: View, Description: View, Actions: View>: View {
  public var label: Label
  public var description: Description
  public var actions: Actions

  @Environment(\.self) private var environment

  /// Creates a view showing the views `label`, `description` and `actions` build, centered: the label, the
  /// description under it and the actions under them.
  public init(
    @ViewBuilder label: () -> Label,
    @ViewBuilder description: () -> Description = { EmptyView() },
    @ViewBuilder actions: () -> Actions = { EmptyView() }
  ) {
    self.label = label()
    self.description = description()
    self.actions = actions()
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let titleSpec = theme.typography.spec(for: .title2)
    VStack(alignment: .center, spacing: ContentUnavailableViewMetrics.descriptionSpacing) {
      label
        .font(Font(size: titleSpec.size, weight: titleSpec.weight))
        .foregroundStyle(theme.colors.labelSecondary)
        .environment(\.labelIconAboveTitle, true)
      description
        .font(.callout)
        .foregroundStyle(theme.colors.labelSecondary)
      // The padded actions take no room where there are none, as an `EmptyView` padded takes its padding.
      if actions is EmptyView {
        EmptyView()
      } else {
        actions
          .padding(
            .top,
            ContentUnavailableViewMetrics.actionsSpacing
              - ContentUnavailableViewMetrics.descriptionSpacing)
      }
    }
    .padding(ContentUnavailableViewMetrics.edgePadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

extension ContentUnavailableView
where
  Label == PortableSwiftUIComponents.Label<Text, Image>, Description == EmptyView,
  Actions == EmptyView
{
  /// Creates a view titled `title` with the symbol `name` over it.
  public init(_ title: String, systemImage name: String) {
    self.label = PortableSwiftUIComponents.Label(title, systemImage: name)
    self.description = EmptyView()
    self.actions = EmptyView()
  }
}

extension ContentUnavailableView
where
  Label == PortableSwiftUIComponents.Label<Text, Image>, Description == Text?, Actions == EmptyView
{
  /// Creates a view titled `title` with the symbol `name` over it, showing `description` under it where there is one.
  public init(_ title: String, systemImage name: String, description: Text?) {
    self.label = PortableSwiftUIComponents.Label(title, systemImage: name)
    self.description = description
    self.actions = EmptyView()
  }
}
