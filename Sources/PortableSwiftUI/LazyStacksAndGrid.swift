// The lazy containers lay out and mount every view they hold: what is lazy of them is the drawing, which inside a
// `ScrollView` passes over the views outside what it shows (`ViewGraph.lazyOverscan` around it).

// MARK: - GridItem

/// One column, or for `.adaptive` as many as fit, of a `LazyVGrid`.
public struct GridItem: Hashable, Sendable {
  public enum Size: Hashable, Sendable {
    /// A column this many points wide.
    case fixed(Double)
    /// A column that shares what the fixed ones leave, within these bounds.
    case flexible(minimum: Double = 10, maximum: Double = .infinity)
    /// As many columns of at least `minimum` points, 1 or more, as fit in the item's share, and one at least.
    case adaptive(minimum: Double, maximum: Double = .infinity)
  }

  public var size: Size
  /// The space after the item's column, 8 points where `nil`.
  public var spacing: Double?
  /// Where a view sits in its cell, its center where `nil`.
  public var alignment: Alignment?

  public init(_ size: Size = .flexible(), spacing: Double? = nil, alignment: Alignment? = nil) {
    self.size = size
    self.spacing = spacing
    self.alignment = alignment
  }
}

private struct GridColumn {
  var width: Double
  var spacing: Double
  var alignment: Alignment
}

/// The columns `items` make in `width` points, or their least widths where `width` is `nil` or not finite.
private func resolveColumns(_ items: [GridItem], in width: Double?) -> [GridColumn] {
  // Checked here and not at `init` alone, as `LazyVGrid.columns` can be set after it.
  if items.isEmpty {
    fatalError("PortableSwiftUI: LazyVGrid(columns:) was given no GridItem: wanted one or more.")
  }
  if let spacing = items.lazy.compactMap(\.spacing).first(where: { !$0.isFinite }) {
    fatalError(
      "PortableSwiftUI: GridItem(spacing: \(spacing)) in a LazyVGrid: wanted a finite spacing, or nil."
    )
  }
  var shared = 0
  var remaining = width.flatMap { $0.isFinite ? $0 : nil }
  for (index, item) in items.enumerated() {
    if case .fixed(let fixed) = item.size {
      remaining = remaining.map { $0 - max(0, fixed) }
    } else {
      shared += 1
    }
    if index < items.count - 1 {
      remaining = remaining.map { $0 - max(0, item.spacing ?? defaultStackSpacing) }
    }
  }

  var columns: [GridColumn] = []
  for item in items {
    let spacing = max(0, item.spacing ?? defaultStackSpacing)
    let alignment = item.alignment ?? .center
    let share = remaining.map { max(0, $0 / Double(shared)) }
    var count = 1
    let columnWidth: Double
    switch item.size {
    case .fixed(let fixed):
      columns.append(GridColumn(width: max(0, fixed), spacing: spacing, alignment: alignment))
      continue
    case .flexible(let minimum, let maximum):
      let lower = max(0, minimum)
      columnWidth = min(max(share ?? lower, lower), max(lower, maximum))
    case .adaptive(let minimum, let maximum):
      guard minimum >= 1, minimum.isFinite else {
        fatalError(
          "PortableSwiftUI: GridItem(.adaptive(minimum: \(minimum))) in a LazyVGrid: wanted a finite minimum of 1 point or more."
        )
      }
      if let share {
        count = max(1, Int((share + spacing) / (minimum + spacing)))
      }
      let equal = share.map { ($0 - spacing * Double(count - 1)) / Double(count) } ?? minimum
      columnWidth = min(max(equal, minimum), max(minimum, maximum))
    }
    for _ in 0..<count {
      columns.append(GridColumn(width: columnWidth, spacing: spacing, alignment: alignment))
    }
    remaining = remaining.map {
      $0 - columnWidth * Double(count) - spacing * Double(count - 1)
    }
    shared -= 1
  }
  return columns
}

private struct LazyVGridLayout: Layout {
  var items: [GridItem]
  var alignment: HorizontalAlignment
  var spacing: Double?

  private var rowSpacing: Double { max(0, spacing ?? defaultStackSpacing) }

  private func measure(
    width: Double?, subviews: LayoutSubviews
  ) -> (columns: [GridColumn], rowHeights: [Double], size: Size) {
    let columns = resolveColumns(items, in: width)
    var rowHeights: [Double] = []
    for (index, subview) in subviews.enumerated() {
      let column = index % columns.count
      let height = subview.sizeThatFits(
        ProposedViewSize(width: columns[column].width, height: nil)
      ).height
      if column == 0 {
        rowHeights.append(height)
      } else {
        rowHeights[rowHeights.count - 1] = max(rowHeights[rowHeights.count - 1], height)
      }
    }
    let gridWidth =
      columns.reduce(0) { $0 + $1.width } + columns.dropLast().reduce(0) { $0 + $1.spacing }
    let gridHeight =
      rowHeights.reduce(0, +) + rowSpacing * Double(max(0, rowHeights.count - 1))
    return (columns, rowHeights, Size(width: gridWidth, height: gridHeight))
  }

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    var size = measure(width: proposal.width, subviews: subviews).size
    if let width = proposal.width, width.isFinite {
      size.width = max(size.width, width)
    }
    return size
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let grid = measure(width: proposal.width, subviews: subviews)
    let leading =
      bounds.x
      + ViewDimensions(width: bounds.width, height: 0)[alignment]
      - ViewDimensions(width: grid.size.width, height: 0)[alignment]
    var x = leading
    var y = bounds.y
    for (index, subview) in subviews.enumerated() {
      let columnIndex = index % grid.columns.count
      let row = index / grid.columns.count
      if columnIndex == 0 {
        x = leading
        if row > 0 { y += grid.rowHeights[row - 1] + rowSpacing }
      }
      let column = grid.columns[columnIndex]
      let childProposal = ProposedViewSize(width: column.width, height: nil)
      let cell = ViewDimensions(width: column.width, height: grid.rowHeights[row])
      let child = subview.dimensions(in: childProposal)
      subview.place(
        at: Point(
          x: x + cell[column.alignment.horizontal] - child[column.alignment.horizontal],
          y: y + cell[column.alignment.vertical] - child[column.alignment.vertical]),
        anchor: .topLeading,
        proposal: childProposal)
      x += column.width + column.spacing
    }
  }
}

// MARK: - Lazy stacks

/// The sizes of the children of a lazy stack along `axis`, each at its ideal length, and the gaps between them.
private func measureLazyStack(
  axis: Axis, cross: Double?, spacing: Double?, subviews: LayoutSubviews
) -> (proposal: ProposedViewSize, gaps: [Double], size: Size) {
  let proposal =
    axis == .vertical
    ? ProposedViewSize(width: cross, height: nil)
    : ProposedViewSize(width: nil, height: cross)
  var gaps: [Double] = []
  var main = 0.0
  var widest = 0.0
  var previousIsSpacer: Bool?
  for subview in subviews {
    let size = subview.sizeThatFits(proposal)
    if let previousIsSpacer {
      let gap =
        spacing.map { max(0, $0) }
        ?? (previousIsSpacer || subview.isSpacer ? 0 : defaultStackSpacing)
      gaps.append(gap)
      main += gap
    }
    previousIsSpacer = subview.isSpacer
    main += axis == .vertical ? size.height : size.width
    widest = max(widest, axis == .vertical ? size.width : size.height)
  }
  if let cross, cross.isFinite { widest = max(widest, cross) }
  let size =
    axis == .vertical ? Size(width: widest, height: main) : Size(width: main, height: widest)
  return (proposal, gaps, size)
}

private struct LazyVStackLayout: Layout {
  static let layoutProperties = LayoutProperties(stackOrientation: .vertical)

  var alignment: HorizontalAlignment
  var spacing: Double?

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    measureLazyStack(
      axis: .vertical, cross: proposal.width, spacing: spacing, subviews: subviews
    ).size
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let stack = measureLazyStack(
      axis: .vertical, cross: proposal.width, spacing: spacing, subviews: subviews)
    let guide = ViewDimensions(width: bounds.width, height: bounds.height)[alignment]
    var y = bounds.y
    for (index, subview) in subviews.enumerated() {
      let child = subview.dimensions(in: stack.proposal)
      subview.place(
        at: Point(x: bounds.x + guide - child[alignment], y: y),
        anchor: .topLeading,
        proposal: stack.proposal)
      y += child.height + (index < stack.gaps.count ? stack.gaps[index] : 0)
    }
  }
}

private struct LazyHStackLayout: Layout {
  static let layoutProperties = LayoutProperties(stackOrientation: .horizontal)

  var alignment: VerticalAlignment
  var spacing: Double?

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    measureLazyStack(
      axis: .horizontal, cross: proposal.height, spacing: spacing, subviews: subviews
    ).size
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let stack = measureLazyStack(
      axis: .horizontal, cross: proposal.height, spacing: spacing, subviews: subviews)
    let guide = ViewDimensions(width: bounds.width, height: bounds.height)[alignment]
    var x = bounds.x
    for (index, subview) in subviews.enumerated() {
      let child = subview.dimensions(in: stack.proposal)
      subview.place(
        at: Point(x: x, y: bounds.y + guide - child[alignment]),
        anchor: .topLeading,
        proposal: stack.proposal)
      x += child.width + (index < stack.gaps.count ? stack.gaps[index] : 0)
    }
  }
}

/// Reconciles `content` under `node`, which lays what it holds out by `layout`.
@MainActor
private func reconcileLazyContainer<Content: View, Container: Layout>(
  _ content: Content,
  layout: Container,
  node: Node,
  in graph: ViewGraph,
  environment: EnvironmentValues
) {
  node.layoutSpec = .layout { children, priority in
    LayoutNode(layout: layout, children: children, priority: priority)
  }
  node.paintSpec = .lazyContainer
  graph.reconcileOnlyChild(content, of: node, environment: environment)
}

// MARK: - Views

/// A grid of the views of its content in the columns `columns` make, row after row, as wide as it is proposed.
@MainActor
public struct LazyVGrid<Content: View>: View {
  public var columns: [GridItem]
  public var alignment: HorizontalAlignment
  public var spacing: Double?
  public var content: Content

  public init(
    columns: [GridItem],
    alignment: HorizontalAlignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> Content
  ) {
    if columns.isEmpty {
      fatalError("PortableSwiftUI: LazyVGrid(columns:) was given no GridItem: wanted one or more.")
    }
    self.columns = columns
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LazyVGrid is reconciled directly by ViewGraph.")
  }
}

/// A column of views, each at its ideal height, as wide as it is proposed.
@MainActor
public struct LazyVStack<Content: View>: View {
  public var alignment: HorizontalAlignment
  public var spacing: Double?
  public var content: Content

  public init(
    alignment: HorizontalAlignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LazyVStack is reconciled directly by ViewGraph.")
  }
}

/// A row of views, each at its ideal width, as tall as it is proposed.
@MainActor
public struct LazyHStack<Content: View>: View {
  public var alignment: VerticalAlignment
  public var spacing: Double?
  public var content: Content

  public init(
    alignment: VerticalAlignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LazyHStack is reconciled directly by ViewGraph.")
  }
}

extension LazyVGrid: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    reconcileLazyContainer(
      content,
      layout: LazyVGridLayout(items: columns, alignment: alignment, spacing: spacing),
      node: node, in: graph, environment: environment)
  }
}

extension LazyVStack: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    reconcileLazyContainer(
      content, layout: LazyVStackLayout(alignment: alignment, spacing: spacing),
      node: node, in: graph, environment: environment)
  }
}

extension LazyHStack: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    reconcileLazyContainer(
      content, layout: LazyHStackLayout(alignment: alignment, spacing: spacing),
      node: node, in: graph, environment: environment)
  }
}
