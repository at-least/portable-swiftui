/// Where a `VirtualizedList` takes the height of each of its rows from.
@MainActor
internal enum VirtualListGeometry {
  /// Every row is `VirtualListLayout.rowHeight` tall.
  case fixed(VirtualListLayout)
  /// Every row is as tall as its content measures at the list's width. What has been measured so far is kept in
  /// `heights`, which the layout pass reads at its start and writes back with the heights it measured.
  case variable(heights: StateStorage<VariableHeightVirtualListLayout>)

  var contentHeight: Double {
    switch self {
    case .fixed(let layout): layout.contentHeight
    case .variable(let heights): heights.value.contentHeight
    }
  }

  func clampedOffset(_ viewportOffset: Double, viewportHeight: Double) -> Double {
    switch self {
    case .fixed(let layout): layout.clampedOffset(viewportOffset, viewportHeight: viewportHeight)
    case .variable(let heights):
      heights.value.clampedOffset(viewportOffset, viewportHeight: viewportHeight)
    }
  }

  func visibleRange(viewportOffset: Double, viewportHeight: Double) -> Range<Int> {
    switch self {
    case .fixed(let layout):
      layout.visibleRange(viewportOffset: viewportOffset, viewportHeight: viewportHeight)
    case .variable(let heights):
      heights.value.visibleRange(viewportOffset: viewportOffset, viewportHeight: viewportHeight)
    }
  }
}

@MainActor
internal struct VirtualListNodeSpec {
  var geometry: VirtualListGeometry
  var materializeRows: @MainActor (Range<Int>, Node, ViewGraph, EnvironmentValues) -> [Int]
}

internal struct VirtualListContainerLayout: Layout, Hashable, Sendable {
  let contentHeight: Double

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let width: Double
    if let proposedWidth = proposal.width, proposedWidth.isFinite {
      width = max(0, proposedWidth)
    } else {
      width = 0
    }
    let height: Double
    if let proposedHeight = proposal.height, proposedHeight.isFinite {
      height = max(0, proposedHeight)
    } else {
      height = contentHeight
    }
    return Size(width: width, height: height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {}
}

/// A virtualized vertical list that mounts only the rows inside its viewport plus `overscanRows` on each side.
///
/// With `rowHeight:`, every row is that tall and `VirtualListLayout` places each in O(1) time. Without it, every
/// row is as tall as its content measures at the list's width: a row starts at `estimatedRowHeight`, or at
/// `EnvironmentValues.defaultMinListRowHeight`, or at 28 points, until the list has measured it, and the measured
/// heights of at most 2048 rows are kept (`VariableHeightVirtualListLayout`), the earliest measured leaving first.
///
/// Offscreen rows are unmounted immediately via `finalizeChildren`, discarding their `@State` and keeping mounted
/// node count strictly bounded by O(visible + 2 * overscan).
@MainActor
public struct VirtualizedList<
  Data: RandomAccessCollection, ID: Hashable & Sendable, RowContent: View
>: View {
  public var data: Data
  /// The one height of every row; `nil` for rows as tall as their content measures.
  public var rowHeight: Double?
  /// The height of a row the list has not measured yet; read only when `rowHeight` is `nil`.
  public var estimatedRowHeight: Double?
  public var spacing: Double
  public var contentInsets: EdgeInsets
  public var overscanRows: Int
  internal let idForElement: (Data.Element) -> ID
  internal let rowContent: (Data.Element) -> RowContent

  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    rowHeight: Double? = nil,
    estimatedRowHeight: Double? = nil,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 2,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    if let rowHeight, let estimatedRowHeight {
      fatalError(
        "PortableSwiftUI: VirtualizedList takes rowHeight: for rows of one height or estimatedRowHeight: for rows measured at their content's height, not both (rowHeight: \(rowHeight), estimatedRowHeight: \(estimatedRowHeight)); keep the one the rows need and drop the other."
      )
    }
    self.data = data
    self.rowHeight = rowHeight
    self.estimatedRowHeight = estimatedRowHeight
    self.spacing = spacing
    self.contentInsets = contentInsets
    self.overscanRows = overscanRows
    self.idForElement = { $0[keyPath: id] }
    self.rowContent = rowContent
  }

  public var body: Never {
    fatalError("PortableSwiftUI: VirtualizedList is a primitive view and has no body.")
  }
}

extension VirtualizedList where Data.Element: Identifiable, Data.Element.ID == ID {
  public init(
    _ data: Data,
    rowHeight: Double? = nil,
    estimatedRowHeight: Double? = nil,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 2,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(
      data,
      id: \.id,
      rowHeight: rowHeight,
      estimatedRowHeight: estimatedRowHeight,
      spacing: spacing,
      contentInsets: contentInsets,
      overscanRows: overscanRows,
      rowContent: rowContent)
  }
}

extension VirtualizedList where Data == Range<Int>, ID == Int {
  public init(
    _ data: Range<Int>,
    rowHeight: Double? = nil,
    estimatedRowHeight: Double? = nil,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 2,
    @ViewBuilder rowContent: @escaping (Int) -> RowContent
  ) {
    self.init(
      data,
      id: \.self,
      rowHeight: rowHeight,
      estimatedRowHeight: estimatedRowHeight,
      spacing: spacing,
      contentInsets: contentInsets,
      overscanRows: overscanRows,
      rowContent: rowContent)
  }
}

extension VirtualizedList: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let collection = data
    let getID = idForElement
    let makeRow = rowContent

    let spec = VirtualListNodeSpec(
      geometry: makeGeometry(node: node, in: graph, environment: environment),
      materializeRows: { range, listNode, targetGraph, targetEnvironment in
        var activeKeys: [ChildSlotKey] = []
        var rowIndices: [Int] = []
        activeKeys.reserveCapacity(range.count)
        rowIndices.reserveCapacity(range.count)
        for rowIndex in range {
          let elementIndex = collection.index(collection.startIndex, offsetBy: rowIndex)
          let element = collection[elementIndex]
          let rawID = AnyHashable(getID(element))
          let slotKey = ChildSlotKey.forEach(rawID, 0)
          targetGraph.reconcileChild(
            makeRow(element),
            at: slotKey,
            of: listNode,
            environment: targetEnvironment,
            activeKeys: &activeKeys)
          rowIndices.append(rowIndex)
        }
        targetGraph.finalizeChildren(of: listNode, activeKeys: activeKeys)
        return rowIndices
      })

    node.scrollAxes = .vertical
    node.layoutSpec = .virtualList(spec)
    node.paintSpec = .scrollClip
    node.lastScrollContentSize = Size(width: node.frame.width, height: spec.geometry.contentHeight)

    let clampedY = spec.geometry.clampedOffset(
      node.scrollOffset.y, viewportHeight: node.frame.height)
    node.scrollOffset = Point(x: 0, y: clampedY)

    let initialRange = spec.geometry.visibleRange(
      viewportOffset: clampedY, viewportHeight: node.frame.height)
    _ = spec.materializeRows(initialRange, node, graph, environment)
  }

  /// The geometry the rows are placed by: fixed with `rowHeight`, else measured, with what earlier reconciles and
  /// layout passes measured kept in the node's state storage slot 0 across reconciles.
  private func makeGeometry(
    node: Node,
    in graph: ViewGraph,
    environment: EnvironmentValues
  ) -> VirtualListGeometry {
    if let rowHeight {
      return .fixed(
        VirtualListLayout(
          rowCount: data.count,
          rowHeight: rowHeight,
          spacing: spacing,
          contentInsets: contentInsets,
          overscanRows: overscanRows))
    }
    let resolvedEstimate = estimatedRowHeight ?? environment.defaultMinListRowHeight ?? 28
    guard resolvedEstimate.isFinite && resolvedEstimate > 0 else {
      fatalError(
        "PortableSwiftUI: a VirtualizedList without rowHeight: starts every row at estimatedRowHeight, else EnvironmentValues.defaultMinListRowHeight, else 28, and \(resolvedEstimate) is not finite and positive; pass estimatedRowHeight: or defaultMinListRowHeight greater than 0."
      )
    }
    let heights = node.stateStorage(at: 0, in: graph) {
      VariableHeightVirtualListLayout(
        rowCount: data.count,
        estimatedRowHeight: resolvedEstimate,
        spacing: spacing,
        contentInsets: contentInsets,
        overscanRows: overscanRows)
    }
    heights.value = heights.value.reconfigured(
      rowCount: data.count,
      estimatedRowHeight: resolvedEstimate,
      spacing: spacing,
      contentInsets: contentInsets,
      overscanRows: overscanRows)
    return .variable(heights: heights)
  }
}

extension ViewGraph {
  /// The layout of every `VirtualizedList` mounted in `surfaceID` that measures its rows, in tree order, holding what each
  /// has measured up to the last layout pass.
  public func variableHeightListLayouts(for surfaceID: SurfaceID)
    -> [VariableHeightVirtualListLayout]
  {
    guard let entry = surfaces[surfaceID], let root = entry.rootNode else { return [] }
    var layouts: [VariableHeightVirtualListLayout] = []
    collectVariableHeightListLayouts(from: root, into: &layouts)
    return layouts
  }

  private func collectVariableHeightListLayouts(
    from node: Node,
    into layouts: inout [VariableHeightVirtualListLayout]
  ) {
    if case .virtualList(let spec) = node.layoutSpec, case .variable(let heights) = spec.geometry {
      layouts.append(heights.value)
    }
    for child in node.shownChildren {
      collectVariableHeightListLayouts(from: child, into: &layouts)
    }
  }
}

// MARK: - Reading the static content of a list

/// A `ForEach` as a list reads its rows by value: one element at a time, so that a list over it builds the views of
/// the rows it mounts alone.
@MainActor
package protocol ForEachRowAccess {
  var forEachRowCount: Int { get }
  /// The id of the element `offset` elements after the first.
  func forEachRowID(at offset: Int) -> any Hashable & Sendable
  /// The view the `ForEach` makes of the element `offset` elements after the first.
  func forEachRowView(at offset: Int) -> any View
}

extension ForEach: ForEachRowAccess {
  package var forEachRowCount: Int { data.count }

  package func forEachRowID(at offset: Int) -> any Hashable & Sendable {
    idForElement(data[data.index(data.startIndex, offsetBy: offset)])
  }

  package func forEachRowView(at offset: Int) -> any View {
    contentForElement(data[data.index(data.startIndex, offsetBy: offset)])
  }
}

/// A view tagged with `.tag(_:)`, as a list reads the tag of a row without reading anything of the row's view.
@MainActor
package protocol TagValueCarrying {
  var carriedTag: AnyHashable { get }
}

extension TagView: TagValueCarrying {
  package var carriedTag: AnyHashable { AnyHashable(tag) }
}

/// `view` with the environment changed around it as each of `wrappers`, the outermost first, changes it for its
/// content: what a modifier around several rows of a list does to each of them.
@MainActor
package func viewApplyingEnvironment(
  of wrappers: [any EnvironmentTransformingView], to view: any View
) -> AnyView {
  var result = AnyView(erasing: view)
  for wrapper in wrappers.reversed() {
    result = AnyView(
      erasing: EnvironmentModifierView(content: result) { wrapper.apply(to: &$0) })
  }
  return result
}

/// `view` identified by `id`, as `.id(_:)` identifies one, which `ScrollViewProxy.scrollTo` finds.
@MainActor
package func viewIdentified(_ view: AnyView, by id: any Hashable & Sendable) -> AnyView {
  func identify<ID: Hashable & Sendable>(_ id: ID) -> AnyView {
    AnyView(erasing: IDView(content: view, id: id))
  }
  return identify(id)
}
