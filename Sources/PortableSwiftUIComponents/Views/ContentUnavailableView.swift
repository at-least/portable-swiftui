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

/// The `layoutValue` key that tells `ContentUnavailableLayout` which of its subviews are actions.
private struct ContentUnavailableActionKey: LayoutValueKey {
  static let defaultValue = false
}

/// Stacks the label and the description, `descriptionSpacing` apart, and under them the actions, as far from each
/// other, `actionsSpacing` below the rest. Actions that build no view take no room, their spacing included: they are
/// no subview, whether they are an `EmptyView`, a false `if` or a view whose body shows nothing.
private struct ContentUnavailableLayout: Layout {
  private var stack: VStackLayout {
    VStackLayout(spacing: ContentUnavailableViewMetrics.descriptionSpacing)
  }

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    let sizes = sizes(proposal: proposal, subviews: subviews, cache: &cache)
    return Size(
      width: max(sizes.rest.width, sizes.actions.width),
      height: sizes.rest.height + sizes.gap + sizes.actions.height)
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let (rest, actions) = parts(of: subviews)
    let sizes = sizes(proposal: proposal, subviews: subviews, cache: &cache)
    stack.placeSubviews(
      in: Rect(x: bounds.x, y: bounds.y, width: bounds.width, height: sizes.rest.height),
      proposal: ProposedViewSize(width: proposal.width, height: sizes.restProposal),
      subviews: rest, cache: &cache)
    // Each from the middle of the bounds, as the stack above places the rest: a stack of the actions alone would
    // center them in its own width and then in the bounds, which rounds a center off the middle.
    var y = bounds.y + sizes.rest.height + sizes.gap
    let actionProposal = ProposedViewSize(width: proposal.width, height: nil)
    for action in actions {
      let size = action.sizeThatFits(actionProposal)
      action.place(
        at: Point(x: bounds.x + bounds.width / 2 - size.width / 2, y: y), anchor: .topLeading,
        proposal: actionProposal)
      y += size.height + ContentUnavailableViewMetrics.descriptionSpacing
    }
  }

  /// The label and the description come first, the actions after them.
  private func parts(of subviews: LayoutSubviews) -> (LayoutSubviews, LayoutSubviews) {
    let start =
      subviews.firstIndex { $0[ContentUnavailableActionKey.self] } ?? subviews.endIndex
    return (subviews[subviews.startIndex..<start], subviews[start..<subviews.endIndex])
  }

  /// The actions take their ideal height; the rest is proposed what that and the gap leave.
  private func sizes(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> (rest: Size, restProposal: Double?, gap: Double, actions: Size) {
    let (rest, actions) = parts(of: subviews)
    let actionsSize = stack.sizeThatFits(
      proposal: ProposedViewSize(width: proposal.width, height: nil), subviews: actions,
      cache: &cache)
    let gap =
      rest.isEmpty || actions.isEmpty ? 0 : ContentUnavailableViewMetrics.actionsSpacing
    let restProposal = proposal.height.map { max(0, $0 - actionsSize.height - gap) }
    let restSize = stack.sizeThatFits(
      proposal: ProposedViewSize(width: proposal.width, height: restProposal), subviews: rest,
      cache: &cache)
    return (restSize, restProposal, gap, actionsSize)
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
/// actions are shown as they are, one under the other, under the rest.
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
    LayoutModifierView(
      content: Group {
        label
          .font(Font(size: titleSpec.size, weight: titleSpec.weight))
          .foregroundStyle(theme.colors.labelSecondary)
          .environment(\.labelIconAboveTitle, true)
        description
          .font(.callout)
          .foregroundStyle(theme.colors.labelSecondary)
        actions
          .layoutValue(key: ContentUnavailableActionKey.self, value: true)
      },
      layout: ContentUnavailableLayout()
    )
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
