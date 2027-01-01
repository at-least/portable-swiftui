public import PortableSwiftUI

/// Which columns a `NavigationSplitView` shows.
public enum NavigationSplitViewVisibility: Hashable, Sendable {
  /// Every column the split view was built with, as `.all` shows on macOS 15 Sequoia.
  case automatic
  case all
  /// The sidebar and the detail of a two-column split view; the content column and the detail, without the sidebar,
  /// of a three-column one.
  case doubleColumn
  /// The detail column alone, over the whole width.
  case detailOnly
}

/// The width of one column of a `NavigationSplitView`: `ideal` until the user drags the column's divider, and never
/// below `min` nor above `max`. A `nil` `min` is 0 and a `nil` `max` is unlimited; a column whose `min` equals its
/// `max` does not move.
public struct NavigationSplitViewColumnWidth: Hashable, Sendable {
  public var min: Double?
  public var ideal: Double
  public var max: Double?

  public init(min: Double? = nil, ideal: Double, max: Double? = nil) {
    self.min = min
    self.ideal = ideal
    self.max = max
  }

  /// The width of a column that its view sets with no `navigationSplitViewColumnWidth`, as measured on macOS 15
  /// Sequoia: the sidebar's.
  public static let sidebarDefault = NavigationSplitViewColumnWidth(min: 160, ideal: 220, max: 360)

  /// The width of a column that its view sets with no `navigationSplitViewColumnWidth`, as measured on macOS 15
  /// Sequoia: the content column's of a three-column split view.
  public static let contentDefault = NavigationSplitViewColumnWidth(min: 200, ideal: 260, max: 440)

  /// Returns `width` held to `[min, max]`.
  public func clamp(_ width: Double) -> Double {
    let lower = min ?? 0
    let upper = max ?? .infinity
    guard lower <= upper else {
      fatalError(
        "PortableSwiftUIComponents: NavigationSplitViewColumnWidth has min \(lower) and max \(upper), which no width "
          + "fits; pass a min that is not greater than max.")
    }
    return Swift.min(upper, Swift.max(lower, width))
  }
}

/// The `NavigationSplitViewColumnWidth` a column's view sets with `navigationSplitViewColumnWidth(_:)` or
/// `navigationSplitViewColumnWidth(min:ideal:max:)`, for `NavigationSplitViewLayout` to read off the column's content.
private struct NavigationSplitViewColumnWidthKey: LayoutValueKey {
  static let defaultValue: NavigationSplitViewColumnWidth? = nil
}

extension View {
  /// Sets the width of the column of a `NavigationSplitView` this view is given as: the `sidebar:` or the `content:`
  /// view of the split view. The column is the fixed `width`, and its divider does not move it.
  ///
  /// Apply it to the view the split view lays out as the column, or to what that view is through the groups and the
  /// modifiers between: a `.layoutValue` reaches the layout that lays this view out, and no layout inside it.
  public func navigationSplitViewColumnWidth(_ width: Double) -> some View {
    navigationSplitViewColumnWidth(min: width, ideal: width, max: width)
  }

  /// Sets the width of the column of a `NavigationSplitView` this view is given as, as `navigationSplitViewColumnWidth(_:)`
  /// says: `ideal` until the user drags the column's divider, then within `[min, max]`.
  public func navigationSplitViewColumnWidth(
    min: Double? = nil, ideal: Double, max: Double? = nil
  ) -> some View {
    layoutValue(
      key: NavigationSplitViewColumnWidthKey.self,
      value: NavigationSplitViewColumnWidth(min: min, ideal: ideal, max: max))
  }
}

/// A macOS 15 Sequoia split view of two columns, a sidebar and a detail, or of three, a sidebar, a content column
/// and a detail, with a draggable divider between each two neighboring columns.
///
/// The sidebar is drawn on the `.sidebar` material, the content column on `SequoiaColors.windowBackground` and the
/// detail on `SequoiaColors.controlBackground`. The detail column takes the width the other columns leave.
///
/// A column's width comes from the `navigationSplitViewColumnWidth` its view sets, else from
/// `NavigationSplitViewColumnWidth.sidebarDefault` or `.contentDefault`; the column is `ideal` wide until the user
/// drags its divider, and never leaves `[min, max]`.
@MainActor
public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: View {
  /// How many columns the split view was built with.
  private enum ColumnCount {
    case two
    case three
  }

  public var columnVisibility: Binding<NavigationSplitViewVisibility>?
  public var sidebar: Sidebar
  public var content: Content
  public var detail: Detail
  private var columnCount: ColumnCount
  /// The width the user last dragged the sidebar to; `nil` until they do.
  @State private var draggedSidebarWidth: Double?
  /// The width the user last dragged the content column to; `nil` until they do.
  @State private var draggedContentWidth: Double?
  @Environment(\.sequoiaTheme) private var sequoiaTheme

  /// Creates a three-column split view. `columnVisibility` names the columns to show; `nil` shows every one.
  public init(
    columnVisibility: Binding<NavigationSplitViewVisibility>? = nil,
    @ViewBuilder sidebar: () -> Sidebar,
    @ViewBuilder content: () -> Content,
    @ViewBuilder detail: () -> Detail
  ) {
    self.init(
      columnVisibility: columnVisibility,
      columnCount: .three,
      sidebar: sidebar,
      content: content,
      detail: detail)
  }

  private init(
    columnVisibility: Binding<NavigationSplitViewVisibility>?,
    columnCount: ColumnCount,
    sidebar: () -> Sidebar,
    content: () -> Content,
    detail: () -> Detail
  ) {
    self.columnVisibility = columnVisibility
    self.columnCount = columnCount
    self.sidebar = sidebar()
    self.content = content()
    self.detail = detail()
  }

  public var body: some View {
    LayoutModifierView(
      content: columns,
      layout: NavigationSplitViewLayout(
        showsSidebar: showsSidebar,
        showsContent: showsContent,
        draggedSidebarWidth: draggedSidebarWidth,
        draggedContentWidth: draggedContentWidth))
  }

  /// The layout's subviews, in the order `NavigationSplitViewLayout` lays them out: each shown column as its chrome
  /// under its content and then its divider, and the detail over the rest.
  @ViewBuilder private var columns: some View {
    if showsSidebar {
      sidebarColumn
      sidebarDivider
    }
    if showsContent {
      contentColumn
      contentDivider
    }
    detailColumn
  }

  private var resolvedVisibility: NavigationSplitViewVisibility {
    columnVisibility?.wrappedValue ?? .automatic
  }

  private var showsSidebar: Bool {
    switch resolvedVisibility {
    case .automatic, .all: true
    case .doubleColumn: columnCount == .two
    case .detailOnly: false
    }
  }

  private var showsContent: Bool {
    guard columnCount == .three else { return false }
    switch resolvedVisibility {
    case .automatic, .all, .doubleColumn: return true
    case .detailOnly: return false
    }
  }

  private var sidebarDivider: NavigationSplitViewDivider {
    NavigationSplitViewDivider(label: "Sidebar divider") { draggedSidebarWidth = $0 }
  }

  private var contentDivider: NavigationSplitViewDivider {
    NavigationSplitViewDivider(label: "Content divider") { draggedContentWidth = $0 }
  }

  private var sidebarColumn: some View {
    column(
      chrome: MaterialPanelBackground(role: .sidebar, cornerRadius: 0, hasShadow: false),
      content: sidebar,
      label: "Sidebar")
  }

  private var contentColumn: some View {
    column(chrome: sequoiaTheme.colors.windowBackground, content: content, label: "Content")
  }

  private var detailColumn: some View {
    column(chrome: sequoiaTheme.colors.controlBackground, content: detail, label: "Detail")
  }

  /// A column of the split view: `chrome` filling it under `columnContent`, clipped to it, and an accessibility group
  /// named `label` holding the content. Nothing between the layout and `columnContent` lays out, so the
  /// `navigationSplitViewColumnWidth` on the content reaches `NavigationSplitViewLayout`.
  private func column<Chrome: View, ColumnContent: View>(
    chrome: Chrome,
    content columnContent: ColumnContent,
    label: String
  ) -> some View {
    TupleView(chrome, columnContent)
      .clipped()
      .accessibilityRole(.group)
      .accessibilityLabel(label)
  }
}

extension NavigationSplitView where Content == EmptyView {
  /// Creates a two-column split view: a sidebar and the detail. `columnVisibility` names the columns to show; `nil`
  /// shows both.
  public init(
    columnVisibility: Binding<NavigationSplitViewVisibility>? = nil,
    @ViewBuilder sidebar: () -> Sidebar,
    @ViewBuilder detail: () -> Detail
  ) {
    self.init(
      columnVisibility: columnVisibility,
      columnCount: .two,
      sidebar: sidebar,
      content: { EmptyView() },
      detail: detail)
  }
}

/// The layout of a `NavigationSplitView`, over the subviews its `body` builds: each shown column as two subviews,
/// its chrome and then its content, followed by its divider, and the detail as its chrome and its content over the
/// width the columns leave.
///
/// A column is as wide as the `navigationSplitViewColumnWidth` of its content says, its dragged width where the user
/// dragged its divider, else its ideal, held to `[min, max]`; with none set, `NavigationSplitViewColumnWidth`'s
/// Sequoia default for the column. Each divider is proposed the width of its column and the layout's height: it lays
/// itself out 6 pt wide, and keeps the proposed width as the one it reports and drags its column from.
///
/// The split view fills the size it is proposed. Where a dimension of that is left unspecified, the dimension is the
/// columns' widths and the detail's own width along it, and the tallest content along its height.
struct NavigationSplitViewLayout: Layout {
  /// The columns of a split view, in the order they are laid out from the leading edge.
  enum Column {
    case sidebar
    case content
  }

  /// The subviews of a shown column: its chrome, then its content, then its divider.
  static let subviewsPerShownColumn = 3

  /// The width of a divider's pointer target: 3 pt on either side of its hairline.
  static let dividerWidth: Double = 6

  var showsSidebar: Bool
  var showsContent: Bool
  var draggedSidebarWidth: Double?
  var draggedContentWidth: Double?

  /// The columns to lay out before the detail.
  private var shownColumns: [Column] {
    var columns: [Column] = []
    if showsSidebar { columns.append(.sidebar) }
    if showsContent { columns.append(.content) }
    return columns
  }

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    var columnsWidth: Double = 0
    var contentsHeight: Double = 0
    var index = 0
    for column in shownColumns {
      let content = subviews[index + 1]
      let width = resolvedWidth(of: column, content: content)
      columnsWidth += width + NavigationSplitViewLayout.dividerWidth
      contentsHeight = max(
        contentsHeight,
        content.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
      index += Self.subviewsPerShownColumn
    }
    let detailWidth = proposal.width.map { max(0, $0 - columnsWidth) }
    let detailSize = subviews[index + 1].sizeThatFits(
      ProposedViewSize(width: detailWidth, height: proposal.height))
    return Size(
      width: proposal.width ?? columnsWidth + detailSize.width,
      height: proposal.height ?? max(contentsHeight, detailSize.height))
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    var leadingEdge = bounds.x
    var index = 0
    for column in shownColumns {
      let content = subviews[index + 1]
      let width = resolvedWidth(of: column, content: content)
      placeColumn(
        chrome: subviews[index], content: content,
        in: Rect(x: leadingEdge, y: bounds.y, width: width, height: bounds.height))
      leadingEdge += width
      placeDivider(
        subviews[index + 2], afterColumnWidth: width, atX: leadingEdge, y: bounds.y,
        height: bounds.height)
      leadingEdge += NavigationSplitViewLayout.dividerWidth
      index += Self.subviewsPerShownColumn
    }
    placeColumn(
      chrome: subviews[index], content: subviews[index + 1],
      in: Rect(
        x: leadingEdge, y: bounds.y, width: max(0, bounds.maxX - leadingEdge),
        height: bounds.height))
  }

  /// The width of `column`, whose content is laid out in `content`: the `NavigationSplitViewColumnWidth` its view
  /// sets, else the Sequoia default, with the dragged width in place of its ideal where the user dragged the column.
  private func resolvedWidth(of column: Column, content: LayoutSubview) -> Double {
    let spec =
      content[NavigationSplitViewColumnWidthKey.self]
      ?? (column == .sidebar ? .sidebarDefault : .contentDefault)
    let draggedWidth = column == .sidebar ? draggedSidebarWidth : draggedContentWidth
    return spec.clamp(draggedWidth ?? spec.ideal)
  }

  private func placeColumn(chrome: LayoutSubview, content: LayoutSubview, in frame: Rect) {
    let proposal = ProposedViewSize(width: frame.width, height: frame.height)
    let origin = Point(x: frame.x, y: frame.y)
    chrome.place(at: origin, anchor: .topLeading, proposal: proposal)
    content.place(at: origin, anchor: .topLeading, proposal: proposal)
  }

  private func placeDivider(
    _ divider: LayoutSubview, afterColumnWidth columnWidth: Double, atX x: Double, y: Double,
    height: Double
  ) {
    divider.place(
      at: Point(x: x, y: y),
      anchor: .topLeading,
      proposal: ProposedViewSize(width: columnWidth, height: height))
  }
}

/// The divider between two columns of a `NavigationSplitView`: a pointer target 6 pt wide that draws a 1 pt hairline
/// of `SequoiaColors.separator` down its middle, and when dragged resizes the column on its left.
///
/// `NavigationSplitViewLayout` proposes the divider the width of that column, which it keeps as `columnWidth`: the
/// value it reports, and the width the drag starts from. A drag reports the column's width moved by the pointer's
/// distance, in whole points; the layout holds it to the column's `[min, max]`.
@MainActor
private struct NavigationSplitViewDivider: CustomPrimitiveView {
  /// Where a drag began: the column's width and the pointer's x, both read when the pointer went down.
  struct DragOrigin {
    var columnWidth: Double
    var pointerX: Double
  }

  var label: String
  var resizeColumn: @MainActor (Double) -> Void
  /// The width last proposed for the column; `nil` before the first layout pass, which no pointer reaches.
  @State private var columnWidth = DividerColumnWidth()
  @State private var dragOrigin: DragOrigin?

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    columnWidth.value = proposal.width
    let proposed = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: NavigationSplitViewLayout.dividerWidth, height: max(0, proposed.height))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [
      .fillRect(
        Self.hairlineRect(in: frame), resolvedSequoiaTheme(in: environment).colors.separator)
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .group,
      label: label,
      value: columnWidth.value.map(formatControlNumber),
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.setValue])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    switch action {
    case .pressed(_, .primary, let position, _):
      guard let columnWidth = columnWidth.value else { return }
      dragOrigin = DragOrigin(columnWidth: columnWidth, pointerX: position.x)
    case .dragged(_, .primary, let position, _):
      if let dragOrigin {
        resizeColumn(Self.draggedWidth(from: dragOrigin, toPointerX: position.x))
      }
    case .released, .cancelled:
      dragOrigin = nil
    case .hoverEntered, .hoverExited, .pressed, .dragged, .clicked:
      break
    }
  }

  /// The 1 pt hairline down the middle of the pointer target, moved to a whole point so that it covers whole pixels
  /// at every pixel scale.
  static func hairlineRect(in frame: Rect) -> Rect {
    Rect(x: (frame.x + frame.width / 2 - 0.5).rounded(), y: frame.y, width: 1, height: frame.height)
  }

  /// The column's width once the pointer has moved from where the drag began to `pointerX`: the width at the press
  /// moved by that distance, in whole points.
  static func draggedWidth(from dragOrigin: DragOrigin, toPointerX pointerX: Double) -> Double {
    (dragOrigin.columnWidth + pointerX - dragOrigin.pointerX).rounded()
  }
}

/// The width a `NavigationSplitViewDivider` was last proposed for its column, kept apart from `@State`: the layout
/// pass writes it on every frame through `sizeThatFits`, and a `@State` written there would make the divider due
/// again after each pass. Nothing depends on a change of it.
@MainActor
private final class DividerColumnWidth {
  var value: Double?
}
