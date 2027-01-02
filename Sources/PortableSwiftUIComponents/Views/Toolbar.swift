public import PortableSwiftUI

/// The dimensions of a toolbar strip after macOS 15 Sequoia, chosen for this component and not measured in the
/// macOS 15 Tart VM.
enum ToolbarMetrics: Sendable {
  /// The height of the strip.
  static let height: Double = 38
  /// Between an edge of the strip and the item nearest to it.
  static let edgePadding: Double = 12
  /// Between two neighboring items of one group.
  static let itemSpacing: Double = 8
}

/// A hairline of `color` along the bottom of `strip`, one device pixel tall at a scale under 4, wherever the strip lies.
///
/// `SceneEncoder` puts both edges of a rect on device pixels, so a rect half a point tall can come out empty, and one
/// a point tall is two pixels at 2x; the width of a border is what it keeps at one pixel. So this is the bottom side
/// of a border around a rect that reaches a point past the other three edges, which the clip to the strip takes off.
/// The clip's corners are rounded by a hundredth of a point, which shows nowhere: Impeller's clip to a rect with square
/// corners lets half of the samples of the pixels beside its leading and top edges through.
func barBottomHairline(of strip: Rect, color: Color) -> [DrawOp] {
  [
    .save,
    .clipRoundedRect(strip, cornerRadius: 0.01, continuous: false),
    .innerBorder(
      Rect(x: strip.x - 1, y: strip.y - 1, width: strip.width + 2, height: strip.height + 1),
      cornerRadius: 0, continuous: false, width: 0.5, stops: VerticalGradient(color).stops),
    .restore,
  ]
}

/// `proposed` as a length a bar can be given: `nil` where it is not a number, as where nothing is proposed, and 0
/// where it is negative. Infinity stays, as a stack asks with it how much a view can take.
private func barLength(_ proposed: Double?) -> Double? {
  guard let proposed, !proposed.isNaN else { return nil }
  return max(0, proposed)
}

/// Where a `ToolbarItem` or a `ToolbarItemGroup` is placed in the toolbar of `.toolbar`.
public enum ToolbarItemPlacement: Hashable, Sendable {
  /// With the actions at the trailing edge: where an item goes that names no placement.
  case automatic
  /// At the trailing edge: the action the view is for, as adding or saving.
  case primaryAction
  /// At the trailing edge: an item that dismisses what is shown with no change.
  case cancellationAction
  /// At the trailing edge: an item that confirms what is shown.
  case confirmationAction
  /// At the leading edge: an item that moves back or shows the navigation, as the sidebar.
  case navigation
  /// In the middle of the strip: the title of the window or the view.
  case principal
  /// At the trailing edge: an item that shows a state.
  case status

  /// The group of the strip an item of this placement lies in.
  var bucket: ToolbarItemBucket {
    switch self {
    case .navigation: .leading
    case .principal: .center
    case .automatic, .primaryAction, .cancellationAction, .confirmationAction, .status: .trailing
    }
  }
}

/// One of the three groups of a toolbar strip: at its leading edge, in its middle and at its trailing edge.
enum ToolbarItemBucket: Hashable, Sendable {
  case leading
  case center
  case trailing
}

/// The `layoutValue` key a `ToolbarItem` sets its placement under, which `ToolbarLayout` reads.
struct ToolbarPlacementKey: LayoutValueKey {
  static let defaultValue = ToolbarItemPlacement.automatic
}

/// One item of the content of `.toolbar`, placed at `placement` in the toolbar strip: `content` laid out as it is
/// elsewhere, at its ideal size, the items of a group in the order they are declared.
public struct ToolbarItem<Content: View>: View {
  public var placement: ToolbarItemPlacement
  public var content: Content

  public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
    self.placement = placement
    self.content = content()
  }

  public var body: some View {
    content.layoutValue(key: ToolbarPlacementKey.self, value: placement)
  }
}

/// Several items of the content of `.toolbar`, each of the `content` views, placed together at `placement`.
public struct ToolbarItemGroup<Content: View>: View {
  public var placement: ToolbarItemPlacement
  public var content: Content

  public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
    self.placement = placement
    self.content = content()
  }

  public var body: some View {
    content.layoutValue(key: ToolbarPlacementKey.self, value: placement)
  }
}

/// The modifier behind `.toolbar`: the content under a 38 pt toolbar strip, which is drawn after the content so
/// that what an item shows over its edge, as a tooltip, is over the content.
@MainActor
struct ToolbarModifier<ToolbarContent: View>: ViewModifier {
  var toolbarContent: ToolbarContent

  func body(content: Content) -> some View {
    LayoutModifierView(
      content: TupleView(content, ToolbarStrip(items: toolbarContent)),
      layout: ToolbarLayout())
  }
}

extension View {
  /// Shows a 38 pt toolbar strip above this view, over `SequoiaColors.surfaceElevated` with a hairline of
  /// `SequoiaColors.separator`, one device pixel tall, along its bottom edge, as wide as the view. The content holds `ToolbarItem` and
  /// `ToolbarItemGroup` views, each at the placement it names: `.navigation` at the leading edge, `.principal`
  /// centered, and `.primaryAction`, `.confirmationAction`, `.cancellationAction`, `.status` and `.automatic` at
  /// the trailing edge, each group's items in the order they are declared, 12 pt from the edge of the strip and
  /// 8 pt apart, drawn in `SequoiaColors.labelPrimary` unless an item sets its own foreground style inside it. A
  /// view of any other kind in the content is an item of the `.automatic` placement. The strip fills the width the
  /// view is proposed and this view is laid out under it; where the strip is narrower than its items, the
  /// principal items are pushed after the leading ones and overlap the trailing ones.
  public func toolbar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    modifier(ToolbarModifier(toolbarContent: content()))
  }
}

/// Lays out a view and its toolbar strip: the strip across the top `ToolbarMetrics.height` of the bounds, the
/// view under it in the rest. The strip is the second subview, so that it is drawn over the view. Bounds shorter than
/// the strip make it as tall as they are. A proposed length that is not a number counts as none and a negative one as 0.
struct ToolbarLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    guard let content = subviews.first, let strip = subviews.last, subviews.count == 2 else {
      return Size(width: 0, height: 0)
    }
    let width = barLength(proposal.width)
    let height = barLength(proposal.height)
    let stripSize = strip.sizeThatFits(
      ProposedViewSize(width: width, height: ToolbarMetrics.height))
    let contentSize = content.sizeThatFits(
      ProposedViewSize(
        width: width, height: height.map { max(0, $0 - ToolbarMetrics.height) }))
    return Size(
      width: width ?? max(stripSize.width, contentSize.width),
      height: height ?? ToolbarMetrics.height + contentSize.height)
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    guard subviews.count == 2 else { return }
    let height = min(ToolbarMetrics.height, max(0, bounds.height))
    subviews[1].place(
      at: Point(x: bounds.x, y: bounds.y), anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: height))
    subviews[0].place(
      at: Point(x: bounds.x, y: bounds.y + height), anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: max(0, bounds.height - height)))
  }
}

/// The toolbar strip: its items over its background, as tall as `ToolbarItemsLayout` makes it and as wide as proposed,
/// in `SequoiaColors.labelPrimary` where an item sets no foreground style of its own.
struct ToolbarStrip<Items: View>: View {
  var items: Items

  @Environment(\.sequoiaTheme) private var theme

  var body: some View {
    LayoutModifierView(content: items, layout: ToolbarItemsLayout())
      .foregroundStyle(theme.colors.labelPrimary)
      .background { ToolbarBackground() }
  }
}

/// Lays out the items of a toolbar strip in their three groups: the leading ones from the leading edge, the
/// trailing ones from the trailing edge, `ToolbarMetrics.edgePadding` from it and `ToolbarMetrics.itemSpacing`
/// apart, each at its ideal size and centered on the strip's height; the principal ones centered on the strip,
/// moved after the leading group where they would meet it. It is `ToolbarMetrics.height` tall, or the height proposed
/// where that is less.
struct ToolbarItemsLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    let groups = groups(of: subviews)
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    func groupWidth(_ items: [Int]) -> Double {
      let itemsWidth = items.reduce(0.0) { $0 + sizes[$1].width }
      let spacings = Double(max(0, items.count - 1)) * ToolbarMetrics.itemSpacing
      return itemsWidth + spacings
    }
    // The three groups side by side, a gap between neighboring ones whether they hold items or not.
    let natural =
      groupWidth(groups.leading) + groupWidth(groups.center) + groupWidth(groups.trailing)
      + ToolbarMetrics.edgePadding * 2 + ToolbarMetrics.itemSpacing * 2
    return Size(
      width: barLength(proposal.width) ?? natural,
      height: min(barLength(proposal.height) ?? ToolbarMetrics.height, ToolbarMetrics.height))
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let groups = groups(of: subviews)
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    func place(_ index: Int, atX x: Double) {
      subviews[index].place(
        at: Point(x: x, y: bounds.y + (bounds.height - sizes[index].height) / 2),
        anchor: .topLeading, proposal: .unspecified)
    }

    var x = bounds.x + ToolbarMetrics.edgePadding
    for index in groups.leading {
      place(index, atX: x)
      x += sizes[index].width + ToolbarMetrics.itemSpacing
    }
    // One spacing past the last leading item, where a principal item may begin at the earliest.
    let leadingEnd = x

    var trailingX = bounds.maxX - ToolbarMetrics.edgePadding
    for index in groups.trailing.reversed() {
      trailingX -= sizes[index].width
      place(index, atX: trailingX)
      trailingX -= ToolbarMetrics.itemSpacing
    }

    let centerWidth =
      groups.center.reduce(0.0) { $0 + sizes[$1].width }
      + Double(max(0, groups.center.count - 1)) * ToolbarMetrics.itemSpacing
    var centerX = max(bounds.x + (bounds.width - centerWidth) / 2, leadingEnd)
    for index in groups.center {
      place(index, atX: centerX)
      centerX += sizes[index].width + ToolbarMetrics.itemSpacing
    }
  }

  /// The subviews of each group, in the order they are declared.
  private func groups(of subviews: LayoutSubviews) -> (
    leading: [Int], center: [Int], trailing: [Int]
  ) {
    var leading: [Int] = []
    var center: [Int] = []
    var trailing: [Int] = []
    for index in subviews.indices {
      switch subviews[index][ToolbarPlacementKey.self].bucket {
      case .leading: leading.append(index)
      case .center: center.append(index)
      case .trailing: trailing.append(index)
      }
    }
    return (leading, center, trailing)
  }
}

/// The background of a toolbar strip: `SequoiaColors.surfaceElevated` over its frame, with a one-pixel hairline of
/// `SequoiaColors.separator` along its bottom edge, and an accessibility group named for the strip.
struct ToolbarBackground: CustomPrimitiveView {
  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    return [.fillRect(frame, theme.colors.surfaceElevated)]
      + barBottomHairline(of: frame, color: theme.colors.separator)
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Toolbar", value: nil, bounds: frame, actions: [])
  }
}
