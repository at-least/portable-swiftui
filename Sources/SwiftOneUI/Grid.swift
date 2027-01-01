// MARK: - Grid

/// A view that aligns its content into columns shared by every `GridRow` inside it, each other direct child being
/// a row by itself that fills every column.
///
/// A `GridRow` applies to the `Grid` it is placed straight into: wrapped in a modifier, it is a cell like any other
/// view, and outside a `Grid` it groups its content as a `Group` does. The cell modifiers (`gridCellColumns(_:)`,
/// `gridColumnAlignment(_:)`, `gridCellUnsizedAxes(_:)`) are read by the grid from its own cells, so each goes
/// outermost on the cell it describes.
@MainActor
public struct Grid<Content: View>: View {
  /// Where a cell sits in its column and in its row, where the column and the row name no alignment of their own.
  public var alignment: Alignment
  public var horizontalSpacing: Double?
  public var verticalSpacing: Double?
  public var content: Content

  public init(
    alignment: Alignment = .center,
    horizontalSpacing: Double? = nil,
    verticalSpacing: Double? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.horizontalSpacing = horizontalSpacing
    self.verticalSpacing = verticalSpacing
    self.content = content()
  }

  public var body: Never {
    fatalError("SwiftOneUI: Grid is a primitive view and has no body.")
  }
}

extension Grid: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = GridLayout(
      alignment: alignment,
      horizontalSpacing: horizontalSpacing,
      verticalSpacing: verticalSpacing)
    // The node is held weakly: the closure is stored on the node, and a node that is unmounted is never reconciled
    // again to replace it.
    node.layoutSpec = .layout { [weak node] children, priority in
      guard let node else {
        fatalError("SwiftOneUI: a Grid is laid out after its node was unmounted.")
      }
      var assigner = GridRowAssigner(cells: children)
      assigner.assign(from: node)
      return LayoutNode(layout: layout, children: children, priority: priority)
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

// MARK: - GridRow

/// What `Grid` reads from a `GridRow` node to tell it, when the grid is laid out, from a cell of its own.
@MainActor
protocol GridRowView: View {
  var alignment: VerticalAlignment? { get }
}

/// One row of a `Grid`: its content is the row's cells, from the left.
@MainActor
public struct GridRow<Content: View>: View {
  /// Where each cell of the row sits vertically; `nil` leaves it to the `Grid`.
  public var alignment: VerticalAlignment?
  public var content: Content

  public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Content) {
    self.alignment = alignment
    self.content = content()
  }

  public var body: Never {
    fatalError("SwiftOneUI: GridRow is a primitive view and has no body.")
  }
}

extension GridRow: GridRowView {}

extension GridRow: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    // The node stays transparent as a Group's does: the row's cells become the grid's own subviews, and the node's
    // frame is then back-filled from theirs.
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// Gives every `LayoutNode` that layout builds under a `Grid` node its `GridRowInfoKey`, which is how `GridLayout`
/// learns which subviews share a row: the content of a `GridRow` node is one row, and every other content of the
/// grid is a row by itself.
///
/// `ViewGraph.layout` builds the grid's `LayoutNode` from the nodes under it depth-first in `childOrder`, flattening
/// every transparent node and building one `LayoutNode` for a node of any other spec. This walks the same nodes by
/// the same rule to pair each with its `LayoutNode`, as the grid is laid out, so a cell that a rebuild added or
/// removed since the grid was last reconciled is paired too.
@MainActor
private struct GridRowAssigner {
  private let cells: [LayoutNode]
  private var nextCell = 0
  private var rowIndex = 0

  init(cells: [LayoutNode]) {
    self.cells = cells
  }

  mutating func assign(from gridNode: Node) {
    visit(gridNode.children)
    guard nextCell == cells.count else {
      fatalError(
        "SwiftOneUI: Grid paired \(nextCell) of the \(cells.count) layout nodes under it with its content; a NodeLayoutSpec case builds a count of LayoutNode other than one."
      )
    }
  }

  /// Each item of the grid's content: a `GridRow`, a cell, or a transparent node standing aside for its own children.
  private mutating func visit(_ items: [Node]) {
    for item in items {
      if let row = item.lastView as? any GridRowView {
        for cell in layoutNodes(under: item) {
          cell.layoutValues[GridRowInfoKey.self] = GridRowMeta(
            rowIndex: rowIndex, rowAlignment: row.alignment, isStandaloneRow: false)
        }
      } else if case .transparent = item.layoutSpec {
        visit(item.children)
        continue
      } else {
        for cell in layoutNodes(under: item) {
          cell.layoutValues[GridRowInfoKey.self] = GridRowMeta(
            rowIndex: rowIndex, rowAlignment: nil, isStandaloneRow: true)
        }
      }
      rowIndex += 1
    }
  }

  /// The `LayoutNode`s that layout builds for `node` and, where it is transparent, the nodes under it.
  private mutating func layoutNodes(under node: Node) -> [LayoutNode] {
    if case .transparent = node.layoutSpec {
      var nodes: [LayoutNode] = []
      for child in node.children {
        nodes.append(contentsOf: layoutNodes(under: child))
      }
      return nodes
    }
    guard nextCell < cells.count else {
      fatalError(
        "SwiftOneUI: Grid found more cells under row \(rowIndex) than the \(cells.count) layout nodes built for it; a NodeLayoutSpec case builds a count of LayoutNode other than one."
      )
    }
    defer { nextCell += 1 }
    return [cells[nextCell]]
  }
}

// MARK: - Cell modifiers

/// A cell of a `Grid` carrying one layout value for `GridLayout`. It is laid out as its content is, and the grid
/// reads the value from the node the content is laid out in, so it goes outermost on the cell.
@MainActor
struct GridCellValueView<Content: View, Key: LayoutValueKey>: View {
  var content: Content
  let key: Key.Type
  let value: Key.Value

  init(content: Content, key: Key.Type, value: Key.Value) {
    self.content = content
    self.key = key
    self.value = value
  }

  var body: Never {
    fatalError("SwiftOneUI: GridCellValueView is a primitive view and has no body.")
  }
}

extension GridCellValueView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let key = self.key
    let value = self.value
    // A ZStack of one child at the top-leading corner takes the size of the child, proposes what it was proposed and
    // places the child at its origin.
    node.layoutSpec = .layout { children, priority in
      let cell = LayoutNode(
        layout: ZStackLayout(alignment: .topLeading), children: children, priority: priority)
      cell.layoutValues[key] = value
      return cell
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension View {
  /// Makes this cell of a `Grid` fill `count` columns, counted from `1`. A cell on its own in the grid fills every
  /// column whatever its count.
  public func gridCellColumns(_ count: Int) -> some View {
    GridCellValueView(content: self, key: GridCellColumnsKey.self, value: count)
  }

  /// Aligns every cell of this cell's column by `guide` in place of the `Grid`'s own horizontal alignment. Where
  /// several cells of a column name one, the last of them in the grid decides.
  public func gridColumnAlignment(_ guide: HorizontalAlignment) -> some View {
    GridCellValueView(content: self, key: GridColumnAlignmentKey.self, value: guide)
  }

  /// Takes this cell's size out of the width of its column, the height of its row, or both, along `axes`; the cell
  /// is still given the width and the height of its place. A divider rule takes `.horizontal`.
  public func gridCellUnsizedAxes(_ axes: Axis.Set) -> some View {
    GridCellValueView(content: self, key: GridCellUnsizedAxesKey.self, value: axes)
  }
}
