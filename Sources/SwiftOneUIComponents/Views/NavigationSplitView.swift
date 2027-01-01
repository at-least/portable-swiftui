public import SwiftOneUI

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

  /// The width of the sidebar column when neither `NavigationSplitView`'s `sidebarWidth` nor the environment's
  /// `navigationSplitViewColumnWidth` gives one.
  public static let sidebarDefault = NavigationSplitViewColumnWidth(min: 160, ideal: 220, max: 360)

  /// The width of the content column of a three-column split view when neither `NavigationSplitView`'s `contentWidth`
  /// nor the environment's `navigationSplitViewContentColumnWidth` gives one.
  public static let contentDefault = NavigationSplitViewColumnWidth(min: 200, ideal: 260, max: 440)

  /// Returns `width` held to `[min, max]`.
  public func clamp(_ width: Double) -> Double {
    let lower = min ?? 0
    let upper = max ?? .infinity
    guard lower <= upper else {
      fatalError(
        "SwiftOneUIComponents: NavigationSplitViewColumnWidth has min \(lower) and max \(upper), which no width "
          + "fits; pass a min that is not greater than max.")
    }
    return Swift.min(upper, Swift.max(lower, width))
  }
}

@MainActor
private struct NavigationSplitViewColumnWidthKey: EnvironmentKey {
  static let defaultValue: NavigationSplitViewColumnWidth? = nil
}

@MainActor
private struct NavigationSplitViewContentColumnWidthKey: EnvironmentKey {
  static let defaultValue: NavigationSplitViewColumnWidth? = nil
}

extension EnvironmentValues {
  /// The width of the sidebar column of every `NavigationSplitView` in this subtree that is given no `sidebarWidth`.
  /// `nil` leaves the column at `NavigationSplitViewColumnWidth.sidebarDefault`.
  public var navigationSplitViewColumnWidth: NavigationSplitViewColumnWidth? {
    get { self[NavigationSplitViewColumnWidthKey.self] }
    set { self[NavigationSplitViewColumnWidthKey.self] = newValue }
  }

  /// The width of the content column of every three-column `NavigationSplitView` in this subtree that is given no
  /// `contentWidth`. `nil` leaves the column at `NavigationSplitViewColumnWidth.contentDefault`.
  public var navigationSplitViewContentColumnWidth: NavigationSplitViewColumnWidth? {
    get { self[NavigationSplitViewContentColumnWidthKey.self] }
    set { self[NavigationSplitViewContentColumnWidthKey.self] = newValue }
  }
}

extension View {
  /// Sets the sidebar column's width of the `NavigationSplitView`s in this view's subtree to the fixed `width`.
  ///
  /// Apply it to the split view or to an ancestor of it, not to the column's content: in SwiftUI the modifier goes on
  /// what `sidebar: { }` returns, but an environment value is read from the parent down, so one set inside the column
  /// never reaches the split view.
  public func navigationSplitViewColumnWidth(_ width: Double) -> EnvironmentModifierView<Self> {
    navigationSplitViewColumnWidth(min: width, ideal: width, max: width)
  }

  /// Sets the sidebar column's width of the `NavigationSplitView`s in this view's subtree: `ideal` until the user
  /// drags the column's divider, then within `[min, max]`. Apply it as `navigationSplitViewColumnWidth(_:)` says.
  public func navigationSplitViewColumnWidth(
    min: Double? = nil, ideal: Double, max: Double? = nil
  ) -> EnvironmentModifierView<Self> {
    environment(
      \.navigationSplitViewColumnWidth,
      NavigationSplitViewColumnWidth(min: min, ideal: ideal, max: max))
  }

  /// Sets the content column's width of the three-column `NavigationSplitView`s in this view's subtree to the fixed
  /// `width`. Apply it as `navigationSplitViewColumnWidth(_:)` says.
  public func navigationSplitViewContentColumnWidth(_ width: Double) -> EnvironmentModifierView<
    Self
  > {
    navigationSplitViewContentColumnWidth(min: width, ideal: width, max: width)
  }

  /// Sets the content column's width of the three-column `NavigationSplitView`s in this view's subtree: `ideal`
  /// until the user drags the column's divider, then within `[min, max]`. Apply it as
  /// `navigationSplitViewColumnWidth(_:)` says.
  public func navigationSplitViewContentColumnWidth(
    min: Double? = nil, ideal: Double, max: Double? = nil
  ) -> EnvironmentModifierView<Self> {
    environment(
      \.navigationSplitViewContentColumnWidth,
      NavigationSplitViewColumnWidth(min: min, ideal: ideal, max: max))
  }
}

/// A macOS 15 Sequoia split view of two columns, a sidebar and a detail, or of three, a sidebar, a content column
/// and a detail, with a draggable divider between each two neighboring columns.
///
/// The sidebar is drawn on the `.sidebar` material, the content column on `SequoiaColors.windowBackground` and the
/// detail on `SequoiaColors.controlBackground`. The detail column takes the width the other columns leave.
///
/// A column's width comes from the split view's own `sidebarWidth` or `contentWidth`, else from the environment's
/// `navigationSplitViewColumnWidth` or `navigationSplitViewContentColumnWidth`, else from
/// `NavigationSplitViewColumnWidth.sidebarDefault` or `.contentDefault`; in each the column is `ideal` wide until the
/// user drags its divider.
@MainActor
public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: View {
  /// How many columns the split view was built with.
  private enum ColumnCount {
    case two
    case three
  }

  public var columnVisibility: Binding<NavigationSplitViewVisibility>?
  public var sidebarWidth: NavigationSplitViewColumnWidth?
  public var contentWidth: NavigationSplitViewColumnWidth?
  public var sidebar: Sidebar
  public var content: Content
  public var detail: Detail
  private var columnCount: ColumnCount
  /// The width the user last dragged the sidebar to; `nil` until they do.
  @State private var draggedSidebarWidth: Double?
  /// The width the user last dragged the content column to; `nil` until they do.
  @State private var draggedContentWidth: Double?
  @Environment(\.sequoiaTheme) private var sequoiaTheme
  @Environment(\.navigationSplitViewColumnWidth) private var environmentSidebarWidth
  @Environment(\.navigationSplitViewContentColumnWidth) private var environmentContentWidth

  /// Creates a three-column split view. `columnVisibility` names the columns to show; `nil` shows every one. A
  /// `nil` `sidebarWidth` or `contentWidth` leaves that column's width to the environment and then to the Sequoia
  /// default, as this type's documentation says.
  public init(
    columnVisibility: Binding<NavigationSplitViewVisibility>? = nil,
    sidebarWidth: NavigationSplitViewColumnWidth? = nil,
    contentWidth: NavigationSplitViewColumnWidth? = nil,
    @ViewBuilder sidebar: () -> Sidebar,
    @ViewBuilder content: () -> Content,
    @ViewBuilder detail: () -> Detail
  ) {
    self.init(
      columnVisibility: columnVisibility,
      sidebarWidth: sidebarWidth,
      contentWidth: contentWidth,
      columnCount: .three,
      sidebar: sidebar,
      content: content,
      detail: detail)
  }

  private init(
    columnVisibility: Binding<NavigationSplitViewVisibility>?,
    sidebarWidth: NavigationSplitViewColumnWidth?,
    contentWidth: NavigationSplitViewColumnWidth?,
    columnCount: ColumnCount,
    sidebar: () -> Sidebar,
    content: () -> Content,
    detail: () -> Detail
  ) {
    self.columnVisibility = columnVisibility
    self.sidebarWidth = sidebarWidth
    self.contentWidth = contentWidth
    self.columnCount = columnCount
    self.sidebar = sidebar()
    self.content = content()
    self.detail = detail()
  }

  public var body: some View {
    HStack(spacing: 0) {
      if showsSidebar {
        sidebarColumn
        NavigationSplitViewDivider(
          label: "Sidebar divider",
          columnWidth: sidebarColumnWidth
        ) { draggedSidebarWidth = $0 }
      }
      if showsContent {
        contentColumn
        NavigationSplitViewDivider(
          label: "Content divider",
          columnWidth: contentColumnWidth
        ) { draggedContentWidth = $0 }
      }
      detailColumn
    }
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

  private var sidebarColumnWidthSpec: NavigationSplitViewColumnWidth {
    sidebarWidth ?? environmentSidebarWidth ?? .sidebarDefault
  }

  private var contentColumnWidthSpec: NavigationSplitViewColumnWidth {
    contentWidth ?? environmentContentWidth ?? .contentDefault
  }

  private var sidebarColumnWidth: Double {
    resolvedColumnWidth(spec: sidebarColumnWidthSpec, draggedWidth: draggedSidebarWidth)
  }

  private var contentColumnWidth: Double {
    resolvedColumnWidth(spec: contentColumnWidthSpec, draggedWidth: draggedContentWidth)
  }

  /// The column's width: what the user dragged it to, else its `ideal`, either held to the column's `[min, max]`.
  private func resolvedColumnWidth(
    spec: NavigationSplitViewColumnWidth, draggedWidth: Double?
  ) -> Double {
    spec.clamp(draggedWidth ?? spec.ideal)
  }

  private var sidebarColumn: some View {
    MaterialPanel(.sidebar, cornerRadius: 0, hasShadow: false) {
      sidebar.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(width: sidebarColumnWidth)
    .clipped()
    .accessibilityRole(.group)
    .accessibilityLabel("Sidebar")
  }

  private var contentColumn: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(sequoiaTheme.colors.windowBackground)
      .frame(width: contentColumnWidth)
      .clipped()
      .accessibilityRole(.group)
      .accessibilityLabel("Content")
  }

  private var detailColumn: some View {
    detail
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(sequoiaTheme.colors.controlBackground)
      .clipped()
      .accessibilityRole(.group)
      .accessibilityLabel("Detail")
  }
}

extension NavigationSplitView where Content == EmptyView {
  /// Creates a two-column split view: a sidebar and the detail. `columnVisibility` names the columns to show; `nil`
  /// shows both. A `nil` `sidebarWidth` leaves the sidebar's width to the environment and then to the Sequoia
  /// default, as this type's documentation says.
  public init(
    columnVisibility: Binding<NavigationSplitViewVisibility>? = nil,
    sidebarWidth: NavigationSplitViewColumnWidth? = nil,
    @ViewBuilder sidebar: () -> Sidebar,
    @ViewBuilder detail: () -> Detail
  ) {
    self.init(
      columnVisibility: columnVisibility,
      sidebarWidth: sidebarWidth,
      contentWidth: nil,
      columnCount: .two,
      sidebar: sidebar,
      content: { EmptyView() },
      detail: detail)
  }
}

/// The divider between two columns of a `NavigationSplitView`: a pointer target 6 pt wide that draws a 1 pt hairline
/// of `SequoiaColors.separator` down its middle, and when dragged resizes the column on its left.
@MainActor
private struct NavigationSplitViewDivider: CustomPrimitiveView {
  /// The width of the pointer target: 3 pt on either side of the hairline.
  static let hitAreaWidth: Double = 6

  /// Where a drag began: the column's width and the pointer's x, both read when the pointer went down.
  struct DragOrigin {
    var columnWidth: Double
    var pointerX: Double
  }

  var label: String
  /// The width of the column on the divider's left.
  var columnWidth: Double
  var resizeColumn: @MainActor (Double) -> Void
  @State private var dragOrigin: DragOrigin?

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let proposed = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: Self.hitAreaWidth, height: max(0, proposed.height))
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
      value: formatControlNumber(columnWidth),
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.setValue])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    switch action {
    case .pressed(_, .primary, let position, _):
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
