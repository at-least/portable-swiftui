@MainActor
internal struct VirtualListNodeSpec {
  var layout: VirtualListLayout
  var materializeRows: @MainActor (Range<Int>, Node, ViewGraph, EnvironmentValues) -> [Int]
}

internal struct VirtualListContainerLayout: Layout, Hashable, Sendable {
  let virtualLayout: VirtualListLayout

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
      height = virtualLayout.contentHeight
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

/// A fixed-row-height virtualized vertical list backed by `VirtualListLayout`.
///
/// Only rows inside the visible viewport plus `overscanRows` on each side are mounted as live
/// `Node`s. Offscreen rows are unmounted immediately via `finalizeChildren`, discarding their
/// `@State` and keeping mounted node count strictly bounded by `O(visible + 2 * overscan)`.
@MainActor
public struct List<Data: RandomAccessCollection, ID: Hashable & Sendable, RowContent: View>: View {
  public var data: Data
  public var rowHeight: Double?
  public var spacing: Double
  public var contentInsets: EdgeInsets
  public var overscanRows: Int
  internal let idForElement: (Data.Element) -> ID
  internal let rowContent: (Data.Element) -> RowContent

  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    rowHeight: Double? = nil,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 2,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.data = data
    self.rowHeight = rowHeight
    self.spacing = spacing
    self.contentInsets = contentInsets
    self.overscanRows = overscanRows
    self.idForElement = { $0[keyPath: id] }
    self.rowContent = rowContent
  }

  public var body: Never {
    fatalError("SwiftOneUI: List is a primitive view and has no body.")
  }
}

extension List where Data.Element: Identifiable, Data.Element.ID == ID {
  public init(
    _ data: Data,
    rowHeight: Double? = nil,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 2,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.data = data
    self.rowHeight = rowHeight
    self.spacing = spacing
    self.contentInsets = contentInsets
    self.overscanRows = overscanRows
    self.idForElement = { $0.id }
    self.rowContent = rowContent
  }
}

extension List where Data == Range<Int>, ID == Int {
  public init(
    _ data: Range<Int>,
    rowHeight: Double? = nil,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 2,
    @ViewBuilder rowContent: @escaping (Int) -> RowContent
  ) {
    self.data = data
    self.rowHeight = rowHeight
    self.spacing = spacing
    self.contentInsets = contentInsets
    self.overscanRows = overscanRows
    self.idForElement = { $0 }
    self.rowContent = rowContent
  }
}

extension List: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let resolvedRowHeight = rowHeight ?? environment.defaultMinListRowHeight ?? 28
    let virtualLayout = VirtualListLayout(
      rowCount: data.count,
      rowHeight: resolvedRowHeight,
      spacing: spacing,
      contentInsets: contentInsets,
      overscanRows: overscanRows)
    let collection = data
    let getID = idForElement
    let makeRow = rowContent

    let spec = VirtualListNodeSpec(
      layout: virtualLayout,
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
    node.lastScrollContentSize = Size(
      width: node.frame.width, height: virtualLayout.contentHeight)

    let clampedY = virtualLayout.clampedOffset(
      node.scrollOffset.y, viewportHeight: node.frame.height)
    node.scrollOffset = Point(x: 0, y: clampedY)

    let initialRange = virtualLayout.visibleRange(
      viewportOffset: clampedY, viewportHeight: node.frame.height)
    _ = spec.materializeRows(initialRange, node, graph, environment)
  }
}
