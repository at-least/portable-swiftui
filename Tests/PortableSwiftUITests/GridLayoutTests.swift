import PortableSwiftUI
import Testing

/// A cell that always measures to `width` x `height`, with the layout values `set` gives it.
private func fixedCell(
  _ width: Double,
  _ height: Double,
  _ set: (inout LayoutValues) -> Void = { _ in }
) -> LayoutNode {
  var values = LayoutValues()
  set(&values)
  let size = Size(width: width, height: height)
  return LayoutNode(priority: 0, layoutValues: values) { _ in size }
}

/// A cell that takes whatever it is proposed, `size` when unspecified, with the layout values `set` gives it.
private func takingCell(
  _ size: Size,
  _ set: (inout LayoutValues) -> Void = { _ in }
) -> LayoutNode {
  var values = LayoutValues()
  set(&values)
  return LayoutNode(layoutValues: values) { proposal in
    proposal.replacingUnspecifiedDimensions(by: size)
  }
}

extension LayoutValues {
  /// The values of a cell of `row`, a row of a `GridRow`.
  fileprivate func inRow(_ row: Int, alignment: VerticalAlignment? = nil) -> LayoutValues {
    var copy = self
    copy[GridRowInfoKey.self] = GridRowMeta(
      rowIndex: row, rowAlignment: alignment, isStandaloneRow: false)
    return copy
  }

  /// The values of a cell that is a row by itself, filling every column.
  fileprivate func standalone(_ row: Int) -> LayoutValues {
    var copy = self
    copy[GridRowInfoKey.self] = GridRowMeta(rowIndex: row, rowAlignment: nil, isStandaloneRow: true)
    return copy
  }
}

/// A modifier that stands aside for its content, as a `Group` does: a transparent wrapper written as a `ViewModifier`.
@MainActor
private struct CellGrouping: ViewModifier {
  func body(content: Content) -> some View {
    Group { content }
  }
}

private let rule = Color(red: 0.5, green: 0.5, blue: 0.5)

private func fillRects(_ color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    if case .fillRect(let rect, let fill) = op, fill == color { return rect }
    return nil
  }
}

@MainActor
private func findNode(labelled label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(labelled: label, in: child) { return found }
  }
  return nil
}

/// A cell whose body grows a second view when its own `@State` changes, as a rebuilt cell of a `GridRow` does.
@MainActor
private struct GrowingCell: View {
  let onMount: @MainActor (Binding<Bool>) -> Void
  @State private var showWide = false

  var body: some View {
    onMount($showWide)
    return Group {
      Color.red.frame(width: 40, height: 20)
      if showWide {
        Color.green.frame(width: 100, height: 20)
      }
    }
  }
}

@Suite struct GridLayoutTests {
  // MARK: - Columns and spacing

  @Test func `Cells in a column share its width, the widest cell of the column setting it`() {
    let topLeft = fixedCell(40, 20) { $0 = $0.inRow(0) }
    let topRight = fixedCell(10, 20) { $0 = $0.inRow(0) }
    let bottomLeft = fixedCell(100, 30) { $0 = $0.inRow(1) }
    let bottomRight = fixedCell(5, 30) { $0 = $0.inRow(1) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .topLeading),
      children: [topLeft, topRight, bottomLeft, bottomRight])

    // The grid takes the size of its content, whatever it is proposed.
    let size = grid.layout(in: Rect(x: 0, y: 0, width: 500, height: 500))

    #expect(size == Size(width: 100 + 8 + 10, height: 20 + 8 + 30))
    #expect(grid.frame == Rect(x: 0, y: 0, width: 118, height: 58))
    #expect(topLeft.frame == Rect(x: 0, y: 0, width: 40, height: 20))
    #expect(topRight.frame == Rect(x: 108, y: 0, width: 10, height: 20))
    #expect(bottomLeft.frame == Rect(x: 0, y: 28, width: 100, height: 30))
    #expect(bottomRight.frame == Rect(x: 108, y: 28, width: 5, height: 30))
  }

  @Test func `The grid alignment places each cell in its column and in its row`() {
    let leading = fixedCell(40, 10) { $0 = $0.inRow(0) }
    let wide = fixedCell(100, 30) { $0 = $0.inRow(1) }
    let centered = LayoutNode(layout: GridLayout(alignment: .center), children: [leading, wide])
    centered.layout(in: Rect(x: 0, y: 0, width: 100, height: 40))

    // Column 0 is 100 wide and row 0 is 10 tall: the 40 x 10 cell sits in the middle of the width.
    #expect(leading.frame == Rect(x: 30, y: 0, width: 40, height: 10))
    #expect(wide.frame == Rect(x: 0, y: 18, width: 100, height: 30))

    let tall = fixedCell(10, 30) { $0 = $0.inRow(0) }
    let short = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let bottomTrailing = LayoutNode(
      layout: GridLayout(alignment: .bottomTrailing), children: [tall, short])
    bottomTrailing.layout(in: Rect(x: 0, y: 0, width: 100, height: 30))

    // Both columns are 10 wide; the short cell sits at the bottom of the 30-tall row.
    #expect(tall.frame == Rect(x: 0, y: 0, width: 10, height: 30))
    #expect(short.frame == Rect(x: 18, y: 20, width: 10, height: 10))
    #expect(bottomTrailing.frame == Rect(x: 0, y: 0, width: 28, height: 30))
  }

  @Test func `horizontalSpacing and verticalSpacing separate columns and rows, by 8 where nil`() {
    let topLeft = fixedCell(40, 20) { $0 = $0.inRow(0) }
    let topRight = fixedCell(10, 20) { $0 = $0.inRow(0) }
    let bottomLeft = fixedCell(100, 30) { $0 = $0.inRow(1) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .topLeading, horizontalSpacing: 4, verticalSpacing: 6),
      children: [topLeft, topRight, bottomLeft])

    let size = grid.layout(proposal: ProposedViewSize.unspecified)

    #expect(GridLayout.defaultSpacing == 8)
    #expect(size == Size(width: 100 + 4 + 10, height: 20 + 6 + 30))
    #expect(topRight.frame.x == 104)
    #expect(bottomLeft.frame.y == 26)

    // A negative spacing brings the columns together and no further.
    let touching = LayoutNode(
      layout: GridLayout(alignment: .topLeading, horizontalSpacing: -20, verticalSpacing: -1),
      children: [
        fixedCell(40, 20) { $0 = $0.inRow(0) },
        fixedCell(10, 20) { $0 = $0.inRow(0) },
      ])
    #expect(touching.layout(proposal: .unspecified) == Size(width: 50, height: 20))
  }

  // MARK: - Cells filling several columns

  @Test
  func `gridCellColumns makes a cell fill contiguous columns, widening each by the same amount`() {
    let spanning = takingCell(Size(width: 40, height: 20)) {
      $0 = $0.inRow(0)
      $0[GridCellColumnsKey.self] = 2
    }
    let topRight = fixedCell(10, 20) { $0 = $0.inRow(0) }
    let left = fixedCell(10, 20) { $0 = $0.inRow(1) }
    let middle = fixedCell(10, 20) { $0 = $0.inRow(1) }
    let right = fixedCell(10, 20) { $0 = $0.inRow(1) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .topLeading),
      children: [spanning, topRight, left, middle, right])

    // Columns 0 and 1 are 10 wide, 28 together with the spacing; the 40-wide cell adds 6 to each and fills the 40.
    // A fixed cell keeps its size in the widened column: the cells of the second row show the columns' origins.
    let size = grid.layout(proposal: .unspecified)

    #expect(size == Size(width: 16 + 8 + 16 + 8 + 10, height: 20 + 8 + 20))
    #expect(spanning.frame == Rect(x: 0, y: 0, width: 40, height: 20))
    #expect(topRight.frame == Rect(x: 48, y: 0, width: 10, height: 20))
    #expect(left.frame == Rect(x: 0, y: 28, width: 10, height: 20))
    #expect(middle.frame == Rect(x: 24, y: 28, width: 10, height: 20))
    #expect(right.frame == Rect(x: 48, y: 28, width: 10, height: 20))
  }

  @Test func `A spanning cell no wider than its columns leaves them alone and fills them`() {
    let narrowSpan = takingCell(Size(width: 20, height: 20)) {
      $0 = $0.inRow(0)
      $0[GridCellColumnsKey.self] = 2
    }
    let topRight = fixedCell(10, 20) { $0 = $0.inRow(0) }
    let left = fixedCell(10, 20) { $0 = $0.inRow(1) }
    let middle = fixedCell(30, 20) { $0 = $0.inRow(1) }
    let right = fixedCell(10, 20) { $0 = $0.inRow(1) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .topLeading),
      children: [narrowSpan, topRight, left, middle, right])

    // Columns 0 and 1 are 10 and 30 wide, 48 together: more than the 20 of the spanning cell, which fills the 48.
    #expect(grid.layout(proposal: .unspecified) == Size(width: 10 + 8 + 30 + 8 + 10, height: 48))
    #expect(narrowSpan.frame == Rect(x: 0, y: 0, width: 48, height: 20))
  }

  @Test(arguments: [0, -3])
  func `A column count below 1 fills one column`(count: Int) {
    let clamped = fixedCell(10, 10) {
      $0 = $0.inRow(0)
      $0[GridCellColumnsKey.self] = count
    }
    let other = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let grid = LayoutNode(layout: GridLayout(alignment: .topLeading), children: [clamped, other])

    #expect(grid.layout(proposal: .unspecified) == Size(width: 28, height: 10))
    #expect(clamped.frame == Rect(x: 0, y: 0, width: 10, height: 10))
    #expect(other.frame == Rect(x: 18, y: 0, width: 10, height: 10))
  }

  @Test func `A cell on its own fills every column, widening each by the same amount`() {
    let left = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let right = fixedCell(20, 10) { $0 = $0.inRow(0) }
    let standalone = fixedCell(160, 30) { $0 = $0.standalone(1) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .topLeading), children: [left, right, standalone])

    // The two columns are 38 together; the 160-wide cell adds 61 to each. The fixed cells keep their sizes at the
    // leading edges of the widened columns.
    let size = grid.layout(proposal: .unspecified)

    #expect(size == Size(width: 71 + 8 + 81, height: 10 + 8 + 30))
    #expect(left.frame == Rect(x: 0, y: 0, width: 10, height: 10))
    #expect(right.frame == Rect(x: 79, y: 0, width: 20, height: 10))
    #expect(standalone.frame == Rect(x: 0, y: 18, width: 160, height: 30))

    // A cell with no row at all is a row by itself in the same way.
    let unmarked = fixedCell(160, 30)
    let unmarkedGrid = LayoutNode(layout: GridLayout(alignment: .topLeading), children: [unmarked])
    #expect(unmarkedGrid.layout(proposal: .unspecified) == Size(width: 160, height: 30))
    #expect(unmarked.frame == Rect(x: 0, y: 0, width: 160, height: 30))

    // A cell marked standalone leaves the row whose index it carries.
    let inRow = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let markedStandalone = fixedCell(10, 10) { $0 = $0.standalone(0) }
    let split = LayoutNode(
      layout: GridLayout(alignment: .topLeading), children: [inRow, markedStandalone])
    #expect(split.layout(proposal: .unspecified) == Size(width: 10, height: 28))
    #expect(inRow.frame == Rect(x: 0, y: 0, width: 10, height: 10))
    #expect(markedStandalone.frame == Rect(x: 0, y: 18, width: 10, height: 10))
  }

  // MARK: - Column alignment

  @Test
  func `gridColumnAlignment aligns every cell of the column in place of the grid's alignment`() {
    let trailingTop = fixedCell(40, 20) {
      $0 = $0.inRow(0)
      $0[GridColumnAlignmentKey.self] = .trailing
    }
    let wide = fixedCell(100, 20) { $0 = $0.inRow(1) }
    let trailing = LayoutNode(
      layout: GridLayout(alignment: .topLeading), children: [trailingTop, wide])
    trailing.layout(proposal: .unspecified)

    // The grid aligns leading; the column's own alignment puts the 40-wide cell at its trailing edge.
    #expect(trailingTop.frame == Rect(x: 60, y: 0, width: 40, height: 20))
    #expect(wide.frame == Rect(x: 0, y: 28, width: 100, height: 20))

    // The alignment a cell names holds for its whole column, the cells before it included.
    let centeredTop = fixedCell(40, 20) { $0 = $0.inRow(0) }
    let leadingBottom = fixedCell(100, 20) {
      $0 = $0.inRow(1)
      $0[GridColumnAlignmentKey.self] = .leading
    }
    let leading = LayoutNode(
      layout: GridLayout(alignment: .center), children: [centeredTop, leadingBottom])
    leading.layout(proposal: .unspecified)
    #expect(centeredTop.frame == Rect(x: 0, y: 0, width: 40, height: 20))

    // It is the column's alone: the cell beside it still follows the grid.
    let centered = fixedCell(40, 20) {
      $0 = $0.inRow(0)
      $0[GridColumnAlignmentKey.self] = .center
    }
    let tall = fixedCell(100, 20) { $0 = $0.inRow(1) }
    let beside = fixedCell(10, 20) { $0 = $0.inRow(1) }
    let besideGrid = LayoutNode(
      layout: GridLayout(alignment: .topLeading), children: [centered, tall, beside])
    besideGrid.layout(proposal: .unspecified)
    #expect(centered.frame == Rect(x: 30, y: 0, width: 40, height: 20))
    #expect(beside.frame == Rect(x: 108, y: 28, width: 10, height: 20))

    // The last cell to name one in a column decides.
    let first = fixedCell(10, 10) {
      $0 = $0.inRow(0)
      $0[GridColumnAlignmentKey.self] = .leading
    }
    let last = fixedCell(50, 10) {
      $0 = $0.inRow(1)
      $0[GridColumnAlignmentKey.self] = .trailing
    }
    let lastDecides = LayoutNode(layout: GridLayout(alignment: .center), children: [first, last])
    lastDecides.layout(proposal: .unspecified)
    #expect(first.frame == Rect(x: 40, y: 0, width: 10, height: 10))
  }

  // MARK: - Unsized axes

  @Test
  func
    `gridCellUnsizedAxes keeps a cell's size out of its column and row while it still fills its place`()
  {
    let wideRule = takingCell(Size(width: 300, height: 1)) {
      $0 = $0.inRow(0)
      $0[GridCellUnsizedAxesKey.self] = .horizontal
    }
    let label = fixedCell(50, 20) { $0 = $0.inRow(1) }
    let grid = LayoutNode(layout: GridLayout(alignment: .topLeading), children: [wideRule, label])

    // The rule's 300 do not count: the column is as wide as the label, and the rule is given that width.
    #expect(grid.layout(proposal: .unspecified) == Size(width: 50, height: 1 + 8 + 20))
    #expect(wideRule.frame == Rect(x: 0, y: 0, width: 50, height: 1))
    #expect(label.frame == Rect(x: 0, y: 9, width: 50, height: 20))

    // Vertically: a 500-tall cell's height does not count, and the cell is given the row's height.
    let heading = fixedCell(50, 20) { $0 = $0.inRow(0) }
    let tall = takingCell(Size(width: 50, height: 500)) {
      $0 = $0.inRow(1)
      $0[GridCellUnsizedAxesKey.self] = .vertical
    }
    let sized = fixedCell(50, 20) { $0 = $0.inRow(1) }
    let verticalGrid = LayoutNode(
      layout: GridLayout(alignment: .topLeading), children: [heading, sized, tall])
    #expect(
      verticalGrid.layout(proposal: .unspecified) == Size(width: 50 + 8 + 50, height: 20 + 8 + 20))
    #expect(sized.frame == Rect(x: 0, y: 28, width: 50, height: 20))
    #expect(tall.frame == Rect(x: 58, y: 28, width: 50, height: 20))

    // Both axes at once: a 10 x 10 cell neither widens its column nor heights its row, and fills both.
    let fill = takingCell(Size(width: 10, height: 10)) {
      $0 = $0.inRow(0)
      $0[GridCellUnsizedAxesKey.self] = .all
    }
    let sizedSmall = fixedCell(20, 6) { $0 = $0.inRow(0) }
    let sizedLarge = fixedCell(40, 10) { $0 = $0.inRow(1) }
    let fillGrid = LayoutNode(
      layout: GridLayout(alignment: .topLeading), children: [fill, sizedSmall, sizedLarge])
    #expect(fillGrid.layout(proposal: .unspecified) == Size(width: 40 + 8 + 20, height: 6 + 8 + 10))
    #expect(fill.frame == Rect(x: 0, y: 0, width: 40, height: 6))
  }

  // MARK: - Rows of different lengths, and nothing

  @Test func `Rows of different lengths share the longest row's columns`() {
    let a = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let b = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let c = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let d = fixedCell(30, 10) { $0 = $0.inRow(1) }
    let e = fixedCell(10, 10) { $0 = $0.inRow(2) }
    let f = fixedCell(10, 10) { $0 = $0.inRow(2) }
    let grid = LayoutNode(layout: GridLayout(alignment: .topLeading), children: [a, b, c, d, e, f])

    // Three columns of 30, 10 and 10; the single cell of row 1 makes column 0 as wide as itself.
    #expect(
      grid.layout(proposal: .unspecified)
        == Size(width: 30 + 8 + 10 + 8 + 10, height: 10 + 8 + 10 + 8 + 10))
    #expect(a.frame == Rect(x: 0, y: 0, width: 10, height: 10))
    #expect(b.frame == Rect(x: 38, y: 0, width: 10, height: 10))
    #expect(d.frame == Rect(x: 0, y: 18, width: 30, height: 10))
    #expect(e.frame == Rect(x: 0, y: 36, width: 10, height: 10))
    #expect(f.frame == Rect(x: 38, y: 36, width: 10, height: 10))
  }

  @Test func `Rows come in the order their indexes first appear, and a row's cells stay together`()
  {
    let secondRowFirst = fixedCell(10, 10) { $0 = $0.inRow(1) }
    let firstRowCell = fixedCell(10, 10) { $0 = $0.inRow(0) }
    let secondRowRest = fixedCell(20, 10) { $0 = $0.inRow(1) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .topLeading),
      children: [secondRowFirst, firstRowCell, secondRowRest])

    grid.layout(proposal: .unspecified)

    #expect(secondRowFirst.frame == Rect(x: 0, y: 0, width: 10, height: 10))
    #expect(secondRowRest.frame == Rect(x: 18, y: 0, width: 20, height: 10))
    #expect(firstRowCell.frame == Rect(x: 0, y: 18, width: 10, height: 10))
  }

  @Test
  func `An empty grid measures to nothing, and a lone cell is a grid of one column and one row`() {
    let empty = LayoutNode(layout: GridLayout(), children: [])

    #expect(empty.layout(proposal: .unspecified) == Size(width: 0, height: 0))
    #expect(empty.frame == Rect(x: 0, y: 0, width: 0, height: 0))
    #expect(
      empty.layout(proposal: ProposedViewSize(width: 100, height: 50)) == Size(width: 0, height: 0))

    let alone = fixedCell(12, 34)
    let single = LayoutNode(layout: GridLayout(), children: [alone])
    #expect(single.layout(proposal: .unspecified) == Size(width: 12, height: 34))
    #expect(alone.frame == Rect(x: 0, y: 0, width: 12, height: 34))
  }

  // MARK: - Row alignment

  @Test
  func `A row's own alignment places its cells vertically, the grid's placing the other rows`() {
    let bottomShort = fixedCell(10, 10) { $0 = $0.inRow(0, alignment: .bottom) }
    let bottomTall = fixedCell(10, 30) { $0 = $0.inRow(0, alignment: .bottom) }
    let centerShort = fixedCell(10, 10) { $0 = $0.inRow(1) }
    let centerTall = fixedCell(10, 30) { $0 = $0.inRow(1) }
    let topShort = fixedCell(10, 10) { $0 = $0.inRow(2, alignment: .top) }
    let topTall = fixedCell(10, 30) { $0 = $0.inRow(2, alignment: .top) }
    let grid = LayoutNode(
      layout: GridLayout(alignment: .center),
      children: [bottomShort, bottomTall, centerShort, centerTall, topShort, topTall])

    #expect(grid.layout(proposal: .unspecified) == Size(width: 28, height: 30 + 8 + 30 + 8 + 30))

    // Every cell is alone in a 10-wide column, so each is centered horizontally; every row is 30 tall.
    #expect(bottomShort.frame == Rect(x: 0, y: 20, width: 10, height: 10))
    #expect(bottomTall.frame == Rect(x: 18, y: 0, width: 10, height: 30))
    #expect(centerShort.frame == Rect(x: 0, y: 48, width: 10, height: 10))
    #expect(centerTall.frame == Rect(x: 18, y: 38, width: 10, height: 30))
    #expect(topShort.frame == Rect(x: 0, y: 76, width: 10, height: 10))
    #expect(topTall.frame == Rect(x: 18, y: 76, width: 10, height: 30))
  }

  // MARK: - Measurement counts

  @Test func `A cell costs at most three measurements, and a repeated proposal costs none`() {
    let rows = 6
    let columns = 5
    var cells: [LayoutNode] = []
    for row in 0..<rows {
      for column in 0..<columns {
        cells.append(fixedCell(Double(10 + column), Double(10 + row)) { $0 = $0.inRow(row) })
      }
    }
    let grid = LayoutNode(layout: GridLayout(), children: cells)
    let proposal = ProposedViewSize(width: 300, height: 200)
    let size = grid.layout(proposal: proposal)

    // Each cell: its width, its height at its column's width, and the proposal it is placed with; then the grid.
    let firstPass = grid.totalMeasurementCount
    #expect(
      size
        == Size(
          width: (10 + 11 + 12 + 13 + 14) + 4 * 8, height: (10 + 11 + 12 + 13 + 14 + 15) + 5 * 8))
    #expect(firstPass <= 30 * 3 + 1)

    // The same proposal again: every answer comes from a cache.
    grid.layout(proposal: proposal)
    #expect(grid.totalMeasurementCount == firstPass)

    // Other proposals of the grid measure the grid alone: the cells were measured at fixed proposals.
    let otherProposals = [
      ProposedViewSize.unspecified, ProposedViewSize.zero, ProposedViewSize.infinity,
      ProposedViewSize(width: 100, height: 50),
    ]
    for other in otherProposals {
      #expect(grid.measure(proposal: other) == size)
    }
    let afterOtherProposals = grid.totalMeasurementCount
    #expect(afterOtherProposals == firstPass + otherProposals.count)

    // Clearing the caches makes a pass cost the same again.
    grid.invalidateLayout()
    grid.layout(proposal: proposal)
    #expect(grid.totalMeasurementCount == afterOtherProposals + firstPass)
  }

  @Test func `Grids inside a grid cost measurements linear in their layout nodes`() {
    func innerGrid() -> LayoutNode {
      LayoutNode(
        layout: GridLayout(),
        children: (0..<4).map { index in fixedCell(10, 10) { $0 = $0.inRow(index / 2) } })
    }

    // Four inner grids of four cells, as the cells of a 2 x 2 outer grid: 21 layout nodes in all, each measured
    // at most three times, and none again for the same proposal.
    let outer = LayoutNode(
      layout: GridLayout(),
      children: (0..<4).map { index in
        let inner = innerGrid()
        inner.layoutValues = LayoutValues().inRow(index / 2)
        return inner
      })

    #expect(outer.layout(proposal: .unspecified) == Size(width: 28 + 8 + 28, height: 28 + 8 + 28))
    #expect(
      outer.children.map(\.frame) == [
        Rect(x: 0, y: 0, width: 28, height: 28), Rect(x: 36, y: 0, width: 28, height: 28),
        Rect(x: 0, y: 36, width: 28, height: 28), Rect(x: 36, y: 36, width: 28, height: 28),
      ])
    #expect(
      outer.children[0].children.map(\.frame) == [
        Rect(x: 0, y: 0, width: 10, height: 10), Rect(x: 18, y: 0, width: 10, height: 10),
        Rect(x: 0, y: 18, width: 10, height: 10), Rect(x: 18, y: 18, width: 10, height: 10),
      ])

    let firstPass = outer.totalMeasurementCount
    #expect(firstPass <= 21 * 3)
    outer.layout(proposal: .unspecified)
    #expect(outer.totalMeasurementCount == firstPass)
  }

  // MARK: - Through a ViewGraph

  @Test @MainActor
  func
    `Grid and GridRow align cells across rows in a ViewGraph, and a row's node covers its cells`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Grid(alignment: .topLeading) {
        GridRow {
          Color.red.frame(width: 40, height: 20)
          Color.green.frame(width: 10, height: 20)
        }
        .accessibilityLabel("top row")
        GridRow {
          Color.blue.frame(width: 100, height: 30)
        }
        .accessibilityLabel("bottom row")
      })

    // The grid is 118 x 58 in a 300 x 200 surface, so it sits at (91, 71); column 0 is as wide as the blue cell.
    let ops = graph.render(surface: surface, in: Size(width: 300, height: 200))

    #expect(fillRects(.red, in: ops) == [Rect(x: 91, y: 71, width: 40, height: 20)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 91 + 108, y: 71, width: 10, height: 20)])
    #expect(fillRects(.blue, in: ops) == [Rect(x: 91, y: 71 + 28, width: 100, height: 30)])

    // A GridRow node's frame is the union of its cells' frames, across the whole of column 0.
    let tree = try #require(graph.accessibilityTree(for: surface))
    let topRow = try #require(findNode(labelled: "top row", in: tree))
    let bottomRow = try #require(findNode(labelled: "bottom row", in: tree))
    #expect(topRow.info.bounds == Rect(x: 91, y: 71, width: 118, height: 20))
    #expect(bottomRow.info.bounds == Rect(x: 91, y: 99, width: 100, height: 30))
  }

  @Test @MainActor func `The cell modifiers reach the grid through a ViewGraph`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow(alignment: .bottom) {
          Color.red.frame(width: 20, height: 10).gridCellColumns(2)
          Color.green.frame(width: 10, height: 20)
        }
        GridRow {
          Color.blue.frame(width: 10, height: 10)
          Color.white.frame(width: 6, height: 10).gridColumnAlignment(.trailing)
          Color.black.frame(width: 5, height: 5)
        }
        GridRow {
          Color.blue.frame(width: 3, height: 10)
          Color.blue.frame(width: 4, height: 10)
        }
        rule.frame(width: 500, height: 7).gridCellUnsizedAxes(.horizontal)
      })

    // The rule's 500 do not count: the columns are 10 wide each, from the second row, and the 20-wide red fills
    // two of them as they are. Red is placed at the bottom of its row. Column 1 aligns trailing, for the white
    // cell that names it and for the 4-wide blue cell of the third row alike. The rule is given the grid's width.
    let ops = graph.render(surface: surface, in: Size(width: 30, height: 47))

    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 10, width: 20, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 20, y: 0, width: 10, height: 20)])
    #expect(fillRects(.white, in: ops) == [Rect(x: 14, y: 20, width: 6, height: 10)])
    #expect(fillRects(.black, in: ops) == [Rect(x: 20, y: 20, width: 5, height: 5)])
    // In paint order: the second row's blue cell, then the third row's two.
    #expect(
      fillRects(.blue, in: ops)
        == [
          Rect(x: 0, y: 20, width: 10, height: 10), Rect(x: 0, y: 30, width: 3, height: 10),
          Rect(x: 16, y: 30, width: 4, height: 10),
        ])
    #expect(fillRects(rule, in: ops) == [Rect(x: 0, y: 40, width: 500, height: 7)])
  }

  @Test @MainActor
  func
    `The cell modifiers reach the grid through a Group, a ViewModifier and another modifier around the cell`()
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow(alignment: .bottom) {
          // Inside a ViewModifier whose body is a Group.
          Color.red.frame(width: 20, height: 10)
            .gridCellColumns(2)
            .modifier(CellGrouping())
          Color.green.frame(width: 10, height: 20)
        }
        GridRow {
          Color.blue.frame(width: 10, height: 10)
          // Outside a Group.
          Group { Color.white.frame(width: 6, height: 10) }.gridColumnAlignment(.trailing)
          Color.black.frame(width: 5, height: 5)
        }
        GridRow {
          Color.blue.frame(width: 3, height: 10)
          Color.blue.frame(width: 4, height: 10)
        }
        // Outside a ViewModifier and a modifier that paints only.
        rule.frame(width: 500, height: 7)
          .modifier(CellGrouping())
          .opacity(0.5)
          .gridCellUnsizedAxes(.horizontal)
      })

    // The same grid as the test above: red fills two columns at the bottom of its row, column 1 aligns trailing
    // for each of its cells, and the rule's 500 do not count for the columns though it is given their width.
    let ops = graph.render(surface: surface, in: Size(width: 30, height: 47))

    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 10, width: 20, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 20, y: 0, width: 10, height: 20)])
    #expect(fillRects(.white, in: ops) == [Rect(x: 14, y: 20, width: 6, height: 10)])
    #expect(fillRects(.black, in: ops) == [Rect(x: 20, y: 20, width: 5, height: 5)])
    #expect(
      fillRects(.blue, in: ops)
        == [
          Rect(x: 0, y: 20, width: 10, height: 10), Rect(x: 0, y: 30, width: 3, height: 10),
          Rect(x: 16, y: 30, width: 4, height: 10),
        ])
    #expect(fillRects(rule, in: ops) == [Rect(x: 0, y: 40, width: 500, height: 7)])
  }

  @Test @MainActor func `A view on its own widens every column when it is not unsized`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow {
          Color.blue.frame(width: 10, height: 10)
          Color.white.frame(width: 10, height: 10)
        }
        rule.frame(width: 90, height: 7)
      })

    // Columns of 10 are 20 together; the 90-wide rule adds 35 to each.
    let ops = graph.render(surface: surface, in: Size(width: 90, height: 17))

    #expect(fillRects(.blue, in: ops) == [Rect(x: 0, y: 0, width: 10, height: 10)])
    #expect(fillRects(.white, in: ops) == [Rect(x: 45, y: 0, width: 10, height: 10)])
    #expect(fillRects(rule, in: ops) == [Rect(x: 0, y: 10, width: 90, height: 7)])
  }

  @Test @MainActor func `Rows of a ForEach and a GridRow under a Group are rows`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Grid(alignment: .topLeading, verticalSpacing: 0) {
        ForEach(0..<3, id: \.self) { row in
          GridRow {
            Color.red.frame(width: 10, height: 5)
            Color.blue.frame(width: 10 + Double(row) * 10, height: 5)
          }
        }
        Group {
          GridRow {
            Color.green.frame(width: 4, height: 6)
          }
        }
      })

    // The widest blue cell makes column 1 30 wide; the red cells stay at the leading edge of column 0.
    let ops = graph.render(surface: surface, in: Size(width: 48, height: 21))

    #expect(
      fillRects(.red, in: ops)
        == [
          Rect(x: 0, y: 0, width: 10, height: 5), Rect(x: 0, y: 5, width: 10, height: 5),
          Rect(x: 0, y: 10, width: 10, height: 5),
        ])
    #expect(
      fillRects(.blue, in: ops)
        == [
          Rect(x: 18, y: 0, width: 10, height: 5), Rect(x: 18, y: 5, width: 20, height: 5),
          Rect(x: 18, y: 10, width: 30, height: 5),
        ])
    #expect(fillRects(.green, in: ops) == [Rect(x: 0, y: 15, width: 4, height: 6)])
  }

  @Test @MainActor
  func `A cell that a rebuilt cell adds is laid in its column without the grid reconciling again`()
  {
    let graph = ViewGraph()
    var showWide: Binding<Bool>?
    let surface = graph.addSurface(
      Grid(alignment: .topLeading) {
        GridRow {
          GrowingCell(onMount: { showWide = $0 })
          Color.blue.frame(width: 10, height: 10)
        }
      })

    // Two cells: the blue one is in column 1.
    #expect(
      fillRects(.blue, in: graph.render(surface: surface, in: Size(width: 58, height: 20)))
        == [Rect(x: 48, y: 0, width: 10, height: 10)])

    // The cell's own @State change rebuilds the cell alone and gives the row a third cell: the blue one moves to
    // column 2, past the 100-wide green one.
    showWide?.wrappedValue = true
    let ops = graph.render(surface: surface, in: Size(width: 166, height: 20))
    #expect(fillRects(.green, in: ops) == [Rect(x: 48, y: 0, width: 100, height: 20)])
    #expect(fillRects(.blue, in: ops) == [Rect(x: 156, y: 0, width: 10, height: 10)])
  }

  @Test @MainActor func `An empty GridRow between two rows takes no height and no spacing`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Grid(alignment: .topLeading) {
        GridRow {
          Color.red.frame(width: 10, height: 10)
        }
        GridRow {
          EmptyView()
          if false {
            Color.green.frame(width: 10, height: 10)
          }
        }
        GridRow {
          Color.blue.frame(width: 10, height: 10)
        }
      })

    let ops = graph.render(surface: surface, in: Size(width: 10, height: 28))

    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 10, height: 10)])
    #expect(fillRects(.green, in: ops).isEmpty)
    #expect(fillRects(.blue, in: ops) == [Rect(x: 0, y: 18, width: 10, height: 10)])
  }

  @Test @MainActor func `A GridRow outside a Grid groups its content as a Group does`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      HStack(spacing: 0) {
        GridRow {
          Color.red.frame(width: 10, height: 10)
          Color.green.frame(width: 10, height: 10)
        }
      })

    let ops = graph.render(surface: surface, in: Size(width: 20, height: 10))
    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 10, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 10, y: 0, width: 10, height: 10)])
  }
}
