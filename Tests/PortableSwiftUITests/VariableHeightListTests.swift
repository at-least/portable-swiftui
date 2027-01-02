import PortableSwiftUI
import Testing

/// Heights of `SizedRow` by row index, cycling: 20, 60, 120 points.
@MainActor
private func sizedRowHeight(for index: Int) -> Double {
  [20.0, 60, 120][index % 3]
}

/// A row whose height follows its index, as a List row without `@State` measures it.
@MainActor
private struct SizedRow: CustomPrimitiveView {
  let index: Int

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: proposal.width ?? 200, height: sizedRowHeight(for: index))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [
      .text(
        "Row \(index)",
        TextStyle(families: [], size: 12, weight: .regular, color: Color.black),
        at: Point(x: frame.x, y: frame.y),
        width: max(frame.width, 1))
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .staticText, label: "Row \(index)", value: nil, bounds: frame, actions: [])
  }
}

/// A row with `@State`: each tap makes it 10 points taller, so a mounted row's height can change under the list.
@MainActor
private struct GrowingRow: View {
  let index: Int

  @State private var taps = 0

  var body: some View {
    GrowingRowPrimitive(index: index, taps: taps) { taps += 1 }
  }
}

@MainActor
private struct GrowingRowPrimitive: CustomPrimitiveView {
  let index: Int
  let taps: Int
  let onTap: @MainActor () -> Void

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: proposal.width ?? 200, height: sizedRowHeight(for: index) + Double(taps) * 10)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [
      .text(
        "Row \(index) taps=\(taps)",
        TextStyle(families: [], size: 12, weight: .regular, color: Color.black),
        at: Point(x: frame.x, y: frame.y),
        width: max(frame.width, 1))
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .button, label: "Row \(index)", value: "taps=\(taps)", bounds: frame, actions: [.press])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked = action {
      onTap()
    }
  }
}

/// A row whose id every other row shares, so that nothing but its place tells it from another.
private struct SameIDRow {
  let index: Int
  let id = 0
}

@MainActor
private func sameIDList(rowHeight: Double?, rowCount: Int = 30) -> some View {
  VirtualizedList(
    (0..<rowCount).map { SameIDRow(index: $0) }, id: \.id, rowHeight: rowHeight, overscanRows: 2
  ) { row in GrowingRow(index: row.index) }
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

private func findAccessibilityNode(label: String, in root: AccessibilityNode) -> AccessibilityNode?
{
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

/// The bounds of every `SizedRow` and `GrowingRow` in `tree`, by row index.
private func rowFrames(in tree: AccessibilityNode) -> [Int: Rect] {
  var frames: [Int: Rect] = [:]
  func visit(_ node: AccessibilityNode) {
    if node.info.label.hasPrefix("Row "), let index = Int(node.info.label.dropFirst(4)) {
      frames[index] = node.info.bounds
    }
    for child in node.children {
      visit(child)
    }
  }
  visit(tree)
  return frames
}

private func accessibilityValues(in tree: AccessibilityNode) -> [Int: String] {
  var values: [Int: String] = [:]
  func visit(_ node: AccessibilityNode) {
    if node.info.label.hasPrefix("Row "), let index = Int(node.info.label.dropFirst(4)),
      let value = node.info.value
    {
      values[index] = value
    }
    for child in node.children {
      visit(child)
    }
  }
  visit(tree)
  return values
}

/// Mounts a 30-row list of `SizedRow` with `spacing` 4, `overscanRows` 2 and the default estimate of 28 in a
/// 300 x 400 viewport, and returns the graph, the surface and the row frames after the first layout.
@MainActor
private func makeHeterogeneousList() throws -> (ViewGraph, SurfaceID, [Int: Rect]) {
  let graph = ViewGraph()
  let surface = graph.addSurface(
    VirtualizedList(0..<30, spacing: 4, overscanRows: 2) { index in SizedRow(index: index) })
  _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
  let tree = try #require(graph.accessibilityTree(for: surface))
  return (graph, surface, rowFrames(in: tree))
}

@MainActor
private func currentRowFrames(_ graph: ViewGraph, _ surface: SurfaceID) throws -> [Int: Rect] {
  rowFrames(in: try #require(graph.accessibilityTree(for: surface)))
}

@MainActor
@Suite struct VariableHeightVirtualListLayoutTests {
  @Test
  func
    `contentHeight counts unmeasured rows at the estimate and measured ones at their height, in O(1)`()
  {
    var layout = VariableHeightVirtualListLayout(
      rowCount: 10,
      estimatedRowHeight: 28,
      spacing: 4,
      contentInsets: EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 12))
    let estimateOnly: Double = 10 + 10 * 28 + 9 * 4 + 10
    #expect(layout.contentHeight == estimateOnly)
    #expect(layout.measuredCount == 0)
    #expect(layout.measuredHeightSum == 0)

    layout.recordMeasuredHeight(60, for: 1)
    layout.recordMeasuredHeight(120, for: 2)
    #expect(layout.measuredCount == 2)
    #expect(layout.measuredHeightSum == 180)
    let twoMeasured: Double = 10 + 8 * 28 + 180 + 9 * 4 + 10
    #expect(layout.contentHeight == twoMeasured)

    let empty = VariableHeightVirtualListLayout(
      rowCount: 0, estimatedRowHeight: 28, contentInsets: EdgeInsets(top: 12, bottom: 16))
    #expect(empty.contentHeight == 28)
    #expect(empty.visibleRange(viewportOffset: 0, viewportHeight: 400) == 0..<0)
    #expect(empty.rowIndex(atY: 12) == nil)
    #expect(empty.clampedOffset(50, viewportHeight: 100) == 0)
  }

  @Test
  func
    `recordMeasuredHeight ignores heights that are not finite and positive and indices out of range`()
  {
    var layout = VariableHeightVirtualListLayout(rowCount: 10, estimatedRowHeight: 28)
    let before = layout.contentHeight
    for height in [Double.nan, .infinity, -.infinity, 0, -5] {
      layout.recordMeasuredHeight(height, for: 3)
    }
    layout.recordMeasuredHeight(40, for: -1)
    layout.recordMeasuredHeight(40, for: 10)
    layout.recordMeasuredHeight(40, for: Int.max)
    #expect(layout.measuredCount == 0)
    #expect(layout.measuredHeights.isEmpty)
    #expect(layout.measuredHeightSum == 0)
    #expect(layout.contentHeight == before)
    #expect(layout.rowHeight(at: 3) == 28)
  }

  @Test
  func
    `rowTop, rowHeight and rowRect place measured rows at their heights and the others at the estimate`()
  {
    var layout = VariableHeightVirtualListLayout(
      rowCount: 10,
      estimatedRowHeight: 28,
      spacing: 4,
      contentInsets: EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 12))
    layout.recordMeasuredHeight(60, for: 1)
    layout.recordMeasuredHeight(20, for: 3)

    // Row 0 [10, 38), gap, row 1 [42, 102), row 2 [106, 134), row 3 [138, 158), row 4 [162, 190), row 5 [194, 222).
    #expect(layout.rowHeight(at: 0) == 28)
    #expect(layout.rowHeight(at: 1) == 60)
    #expect(layout.rowHeight(at: 2) == 28)
    #expect(layout.rowHeight(at: 3) == 20)
    #expect(layout.rowTop(at: 0) == 10)
    #expect(layout.rowTop(at: 1) == 42)
    #expect(layout.rowTop(at: 2) == 106)
    #expect(layout.rowTop(at: 3) == 138)
    #expect(layout.rowTop(at: 4) == 162)
    #expect(layout.rowTop(at: 5) == 194)
    #expect(layout.rowBottom(at: 1) == 102)
    #expect(layout.rowBottom(at: 9) == 350)
    #expect(layout.rowRect(at: 1, width: 200) == Rect(x: 8, y: 42, width: 180, height: 60))
    #expect(layout.rowRect(at: 2, width: 200) == Rect(x: 8, y: 106, width: 180, height: 28))
    // The last row's bottom edge is the content height without the bottom inset.
    #expect(layout.rowBottom(at: 9) == layout.contentHeight - 10)
    let contentHeight: Double = 10 + 8 * 28 + 80 + 9 * 4 + 10
    #expect(layout.contentHeight == contentHeight)
  }

  @Test func `visibleRange covers the rows intersecting the viewport, expanded by overscan`() {
    var layout = VariableHeightVirtualListLayout(rowCount: 6, estimatedRowHeight: 28)
    for index in 0..<6 {
      layout.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    // Tops 0, 20, 80, 200, 220, 280; bottoms 20, 80, 200, 220, 280, 400.
    #expect(layout.contentHeight == 400)
    #expect(layout.visibleRange(viewportOffset: 0, viewportHeight: 100) == 0..<3)
    #expect(layout.visibleRange(viewportOffset: 25, viewportHeight: 1) == 1..<2)
    #expect(layout.visibleRange(viewportOffset: 80, viewportHeight: 0.5) == 2..<3)
    #expect(layout.visibleRange(viewportOffset: 199.5, viewportHeight: 1) == 2..<4)
    #expect(layout.visibleRange(viewportOffset: 399, viewportHeight: 1) == 5..<6)
    #expect(layout.visibleRange(viewportOffset: 400, viewportHeight: 50) == 0..<0)
    #expect(layout.visibleRange(viewportOffset: 1_000, viewportHeight: 50) == 0..<0)
    // Above the top, a viewport ending inside the top edge of row 0 sees no row; one reaching into it sees row 0.
    #expect(layout.visibleRange(viewportOffset: -50, viewportHeight: 50) == 0..<0)
    #expect(layout.visibleRange(viewportOffset: -50, viewportHeight: 51) == 0..<1)
    #expect(layout.visibleRange(viewportOffset: -50, viewportHeight: 130) == 0..<2)
    #expect(layout.visibleRange(viewportOffset: 0, viewportHeight: 0) == 0..<0)
    #expect(layout.visibleRange(viewportOffset: 0, viewportHeight: -10) == 0..<0)
    #expect(layout.visibleRange(viewportOffset: .nan, viewportHeight: 100) == 0..<0)
    #expect(layout.visibleRange(viewportOffset: .infinity, viewportHeight: 100) == 0..<0)

    let overscanned = VariableHeightVirtualListLayout(
      rowCount: 6, estimatedRowHeight: 28, overscanRows: 1)
    var overscannedMeasured = overscanned
    for index in 0..<6 {
      overscannedMeasured.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    #expect(overscannedMeasured.visibleRange(viewportOffset: 25, viewportHeight: 1) == 0..<3)
    #expect(overscannedMeasured.visibleRange(viewportOffset: 399, viewportHeight: 1) == 4..<6)
    #expect(overscannedMeasured.visibleRange(viewportOffset: -50, viewportHeight: 50) == 0..<0)
    #expect(overscannedMeasured.visibleRange(viewportOffset: -50, viewportHeight: 51) == 0..<2)

    // With spacing 4 the tops are 0, 24, 88, 212, 236, 300: a viewport strictly inside the gap [20, 24) sees no
    // row, which overscan still reaches.
    var spaced = VariableHeightVirtualListLayout(rowCount: 6, estimatedRowHeight: 28, spacing: 4)
    for index in 0..<6 {
      spaced.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    let spacedHeight: Double = 400 + 5 * 4
    #expect(spaced.contentHeight == spacedHeight)
    #expect(spaced.visibleRange(viewportOffset: 21, viewportHeight: 3) == 0..<0)
    var spacedOverscan = VariableHeightVirtualListLayout(
      rowCount: 6, estimatedRowHeight: 28, spacing: 4, overscanRows: 2)
    for index in 0..<6 {
      spacedOverscan.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    #expect(spacedOverscan.visibleRange(viewportOffset: 21, viewportHeight: 3) == 0..<3)

    // A viewport entirely inside the top inset sees no row, as VirtualListLayout holds.
    let inset = VariableHeightVirtualListLayout(
      rowCount: 6, estimatedRowHeight: 28, contentInsets: EdgeInsets(top: 10), overscanRows: 2)
    #expect(inset.visibleRange(viewportOffset: 0, viewportHeight: 10) == 0..<0)
    #expect(inset.visibleRange(viewportOffset: 0, viewportHeight: 10.5) == 0..<3)
  }

  @Test func `rowIndex atY finds the row containing a point and skips insets and spacing gaps`() {
    var layout = VariableHeightVirtualListLayout(
      rowCount: 6, estimatedRowHeight: 28, contentInsets: EdgeInsets(top: 10))
    for index in 0..<6 {
      layout.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    // Tops 10, 30, 90, 210, 230, 290; bottoms 30, 90, 210, 230, 290, 410.
    #expect(layout.rowIndex(atY: 9.9) == nil)
    #expect(layout.rowIndex(atY: 10) == 0)
    #expect(layout.rowIndex(atY: 29.9) == 0)
    #expect(layout.rowIndex(atY: 30) == 1)
    #expect(layout.rowIndex(atY: 89.9) == 1)
    #expect(layout.rowIndex(atY: 90) == 2)
    #expect(layout.rowIndex(atY: 209.9) == 2)
    #expect(layout.rowIndex(atY: 210) == 3)
    #expect(layout.rowIndex(atY: 409.9) == 5)
    #expect(layout.rowIndex(atY: 410) == nil)
    #expect(layout.rowIndex(atY: 1_000) == nil)
    #expect(layout.rowIndex(atY: -1) == nil)
    #expect(layout.rowIndex(atY: .nan) == nil)
    #expect(layout.rowIndex(atY: .infinity) == nil)

    var spaced = VariableHeightVirtualListLayout(rowCount: 6, estimatedRowHeight: 28, spacing: 4)
    for index in 0..<6 {
      spaced.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    // Row 0 [0, 20), gap [20, 24), row 1 [24, 84).
    #expect(spaced.rowIndex(atY: 19.9) == 0)
    #expect(spaced.rowIndex(atY: 20) == nil)
    #expect(spaced.rowIndex(atY: 23.9) == nil)
    #expect(spaced.rowIndex(atY: 24) == 1)

    // An unmeasured list answers by its estimates.
    let estimates = VariableHeightVirtualListLayout(rowCount: 6, estimatedRowHeight: 28, spacing: 4)
    #expect(estimates.rowIndex(atY: 27.9) == 0)
    #expect(estimates.rowIndex(atY: 28) == nil)
    #expect(estimates.rowIndex(atY: 32) == 1)
  }

  @Test func `clampedOffset keeps the viewport inside the content`() {
    var layout = VariableHeightVirtualListLayout(rowCount: 6, estimatedRowHeight: 28)
    for index in 0..<6 {
      layout.recordMeasuredHeight(sizedRowHeight(for: index), for: index)
    }
    #expect(layout.clampedOffset(-50, viewportHeight: 100) == 0)
    #expect(layout.clampedOffset(250, viewportHeight: 100) == 250)
    #expect(layout.clampedOffset(350, viewportHeight: 100) == 300)
    #expect(layout.clampedOffset(10_000, viewportHeight: 100) == 300)
    #expect(layout.clampedOffset(350, viewportHeight: 400) == 0)
    #expect(layout.clampedOffset(350, viewportHeight: 500) == 0)
    #expect(layout.clampedOffset(.nan, viewportHeight: 100) == 0)
    #expect(layout.clampedOffset(.infinity, viewportHeight: 100) == 0)
    #expect(layout.clampedOffset(350, viewportHeight: .nan) == 350)
  }

  @Test
  func `measuring past maxCachedHeights evicts the earliest measured row and keeps the sum exact`()
  {
    var layout = VariableHeightVirtualListLayout(
      rowCount: 10, estimatedRowHeight: 28, maxCachedHeights: 4)
    layout.recordMeasuredHeight(20, for: 0)
    layout.recordMeasuredHeight(60, for: 1)
    layout.recordMeasuredHeight(120, for: 2)
    layout.recordMeasuredHeight(40, for: 3)
    #expect(layout.measuredCount == 4)
    #expect(layout.measuredHeightSum == 240)

    // Row 4 is the fifth: row 0, measured first, leaves with its 20.
    layout.recordMeasuredHeight(80, for: 4)
    #expect(layout.measuredCount == 4)
    #expect(layout.measuredHeightSum == 300)
    #expect(layout.measuredHeights[0] == nil)
    #expect(layout.rowHeight(at: 0) == 28)
    #expect(layout.measuredHeights[4] == 80)

    // Measuring a kept row again changes the sum by the difference and evicts nothing: row 1 stays the earliest.
    layout.recordMeasuredHeight(100, for: 1)
    #expect(layout.measuredCount == 4)
    #expect(layout.measuredHeightSum == 340)
    layout.recordMeasuredHeight(10, for: 5)
    #expect(layout.measuredCount == 4)
    #expect(layout.measuredHeightSum == 120 + 40 + 80 + 10)
    #expect(layout.measuredHeights[1] == nil)
    #expect(layout.measuredHeights.keys.sorted() == [2, 3, 4, 5])
    let sixAtEstimate: Double = 6 * 28 + 250
    #expect(layout.contentHeight == sixAtEstimate)
  }

  @Test func `the running sum stays exact across a thousand measurements and evictions`() {
    let rowCount = 1_000
    var layout = VariableHeightVirtualListLayout(
      rowCount: rowCount,
      estimatedRowHeight: 28,
      spacing: 3,
      contentInsets: EdgeInsets(top: 7, bottom: 9),
      maxCachedHeights: 64)
    var expectedHeights: [Int: Double] = [:]
    var order: [Int] = []
    func record(_ index: Int, _ height: Double) {
      layout.recordMeasuredHeight(height, for: index)
      if expectedHeights[index] == nil {
        order.append(index)
        expectedHeights[index] = height
        if order.count > 64 {
          expectedHeights[order.removeFirst()] = nil
        }
      } else {
        expectedHeights[index] = height
      }
    }
    for index in 0..<rowCount {
      record(index, Double(20 + (index % 7) * 8))
    }
    for step in 0..<300 {
      let index = (step * 37 + 11) % rowCount
      record(index, Double(40 + (step % 5) * 4))
    }

    #expect(layout.measuredCount == 64)
    #expect(layout.measuredHeights == expectedHeights)
    #expect(layout.measuredHeightSum == expectedHeights.values.reduce(0, +))
    // The O(1) content height agrees with a walk down every row.
    var walkedTop = 7.0
    for index in 0..<rowCount {
      #expect(layout.rowTop(at: index) == walkedTop)
      walkedTop += layout.rowHeight(at: index) + 3
    }
    // The walk added the gap after the last row too, which the content height does not count.
    #expect(layout.contentHeight == walkedTop - 3 + 9)
    let formulaHeight =
      7 + Double(rowCount - 64) * 28 + expectedHeights.values.reduce(0, +) + 999 * 3 + 9
    #expect(layout.contentHeight == formulaHeight)
  }

  @Test func `reconfigured keeps the measured heights that fit the new configuration`() {
    var layout = VariableHeightVirtualListLayout(
      rowCount: 10, estimatedRowHeight: 28, spacing: 4, overscanRows: 2, maxCachedHeights: 4)
    for index in 0..<4 {
      layout.recordMeasuredHeight(Double(30 + index), for: index)
    }

    let shrunk = layout.reconfigured(
      rowCount: 2,
      estimatedRowHeight: 50,
      spacing: 9,
      contentInsets: EdgeInsets(top: 3),
      overscanRows: 0)
    #expect(shrunk.measuredHeights == [0: 30, 1: 31])
    #expect(shrunk.measuredCount == 2)
    #expect(shrunk.measuredHeightSum == 61)
    #expect(shrunk.rowCount == 2)
    #expect(shrunk.estimatedRowHeight == 50)
    #expect(shrunk.spacing == 9)
    #expect(shrunk.contentInsets == EdgeInsets(top: 3))
    #expect(shrunk.overscanRows == 0)
    #expect(shrunk.maxCachedHeights == 4)
    let shrunkHeight: Double = 3 + 61 + 9
    #expect(shrunk.contentHeight == shrunkHeight)

    let grown = layout.reconfigured(
      rowCount: 100,
      estimatedRowHeight: 28,
      spacing: 4,
      contentInsets: .zero,
      overscanRows: 1)
    #expect(grown.measuredHeights == [0: 30, 1: 31, 2: 32, 3: 33])
    let grownHeight: Double = 126 + 96 * 28 + 99 * 4
    #expect(grown.contentHeight == grownHeight)
    // The measurement order survives, so the next row measured evicts row 0 still.
    var grownMeasured = grown
    grownMeasured.recordMeasuredHeight(10, for: 99)
    #expect(grownMeasured.measuredHeights.keys.sorted() == [1, 2, 3, 99])
    // The original is untouched.
    #expect(layout.measuredCount == 4)
    #expect(layout.rowCount == 10)
  }

  @Test
  func `a million rows with a full cache keep contentHeight, visibleRange and rowIndex bounded`() {
    let rowCount = 1_000_000
    var layout = VariableHeightVirtualListLayout(
      rowCount: rowCount,
      estimatedRowHeight: 28,
      spacing: 2,
      contentInsets: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16),
      overscanRows: 2)
    for index in 499_000..<502_000 where index % 2 == 0 {
      layout.recordMeasuredHeight(Double(20 + (index % 5) * 20), for: index)
    }
    #expect(layout.measuredCount == 1_500)
    #expect(
      layout.contentHeight
        == 8 + Double(rowCount - 1_500) * 28 + layout.measuredHeightSum + Double(rowCount - 1) * 2
        + 8)

    let viewportHeight = 600.0
    let middleTop = layout.rowTop(at: 500_000)
    let middleRange = layout.visibleRange(viewportOffset: middleTop, viewportHeight: viewportHeight)
    #expect(middleRange.lowerBound == 500_000 - 2)
    #expect(middleRange.count <= 30)
    #expect(layout.rowIndex(atY: middleTop + 1) == 500_000)
    // Row 499_999 is unmeasured, 28 tall, ending 2 points of spacing above row 500_000.
    #expect(layout.rowIndex(atY: middleTop - 3) == 499_999)
    #expect(layout.rowIndex(atY: middleTop - 1) == nil)
    #expect(
      layout.rowRect(at: 500_000, width: 400)
        == Rect(x: 16, y: middleTop, width: 368, height: 20))

    let bottomRange = layout.visibleRange(
      viewportOffset: layout.clampedOffset(
        .greatestFiniteMagnitude, viewportHeight: viewportHeight),
      viewportHeight: viewportHeight)
    #expect(bottomRange.upperBound == rowCount)
    #expect(bottomRange.count <= 30)
    #expect(layout.firstRowIndex(withBottomBelow: .greatestFiniteMagnitude) == nil)
    #expect(layout.firstRowIndex(withBottomBelow: layout.contentHeight) == nil)
    #expect(layout.firstRowIndex(withBottomBelow: -1) == 0)
  }

  @Test func `layouts are equal by configuration, measured heights and their order`() {
    let plain = VariableHeightVirtualListLayout(rowCount: 10, estimatedRowHeight: 28, spacing: 4)
    let same = VariableHeightVirtualListLayout(rowCount: 10, estimatedRowHeight: 28, spacing: 4)
    #expect(plain == same)
    #expect(
      plain != VariableHeightVirtualListLayout(rowCount: 11, estimatedRowHeight: 28, spacing: 4))

    var measured = plain
    measured.recordMeasuredHeight(60, for: 3)
    #expect(measured != plain)
    let copy = measured
    #expect(copy == measured)
    #expect(Set([plain, same, measured]).count == 2)

    var otherOrder = plain
    otherOrder.recordMeasuredHeight(60, for: 3)
    otherOrder.recordMeasuredHeight(40, for: 4)
    var reordered = plain
    reordered.recordMeasuredHeight(40, for: 4)
    reordered.recordMeasuredHeight(60, for: 3)
    #expect(reordered.measuredHeights == otherOrder.measuredHeights)
    #expect(reordered != otherOrder)
  }
}

@MainActor
@Suite struct VariableHeightListTests {
  @Test
  func
    `rows of different heights are placed one under another, spacing apart, with no overlap or gap`()
    throws
  {
    let (graph, surface, frames) = try makeHeterogeneousList()

    // From the estimate of 28 the first round mounts rows 0..<15 and measures them; the measurements then fill the
    // 400-point viewport with rows 0...5, so rows 6 and 7 stay mounted as overscan and 8..<15 are unmounted, their
    // heights kept: 1000 measured + 15 unmeasured * 28 + 29 gaps * 4.
    let layout = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(graph.variableHeightListLayouts(for: surface).count == 1)
    #expect(layout.measuredCount == 15)
    #expect(Set(layout.measuredHeights.keys) == Set(0..<15))
    let partlyMeasuredHeight: Double = 1000 + 15 * 28 + 29 * 4
    #expect(layout.contentHeight == partlyMeasuredHeight)
    // The list node and one node per mounted row.
    #expect(graph.mountedNodeCount(for: surface) == 9)
    #expect(Set(frames.keys) == Set(0..<8))
    // Tops 0, 24, 88, 212, 236, 300, 424, 448 at scroll offset 0.
    #expect(frames[0] == Rect(x: 0, y: 0, width: 300, height: 20))
    #expect(frames[1] == Rect(x: 0, y: 24, width: 300, height: 60))
    #expect(frames[2] == Rect(x: 0, y: 88, width: 300, height: 120))
    #expect(frames[3] == Rect(x: 0, y: 212, width: 300, height: 20))
    #expect(frames[4] == Rect(x: 0, y: 236, width: 300, height: 60))
    #expect(frames[5] == Rect(x: 0, y: 300, width: 300, height: 120))
    #expect(frames[6] == Rect(x: 0, y: 424, width: 300, height: 20))
    #expect(frames[7] == Rect(x: 0, y: 448, width: 300, height: 60))
    for index in 0..<7 {
      let row = try #require(frames[index])
      let next = try #require(frames[index + 1])
      #expect(next.y - row.maxY == 4)
    }
    let ops = graph.drawOps(for: surface)
    #expect(
      ops.contains {
        if case .clip(let rect) = $0 { return rect == Rect(x: 0, y: 0, width: 300, height: 400) }
        return false
      })
  }

  @Test
  func
    `scrolling moves the measured rows exactly, keeps the row at the top edge in place when rows above are measured, and clamps at the bottom`()
    throws
  {
    let (graph, surface, _) = try makeHeterogeneousList()

    // 250 down: rows 4...9 fill the viewport, rows 2..<12 are mounted, each 250 points up from where it was.
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 250, at: Point(x: 100, y: 200)))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    var frames = try currentRowFrames(graph, surface)
    #expect(Set(frames.keys) == Set(2..<12))
    #expect(frames[4]?.y == -14)
    #expect(frames[4]?.height == 60)
    #expect(frames[5]?.y == 50)
    #expect(frames[6]?.y == 174)
    #expect(frames[7]?.y == 198)
    #expect(frames[8]?.y == 262)
    #expect(frames[9]?.y == 386)
    #expect(frames[10]?.y == 410)
    #expect(frames[11]?.y == 474)
    for index in 2..<11 {
      let row = try #require(frames[index])
      let next = try #require(frames[index + 1])
      #expect(next.y - row.maxY == 4)
    }

    // To the bottom of what is measured so far (rows 0..<15, content 1536): offset 1136 puts row 17 at the top
    // edge, by estimate at 1124, and mounts rows 15..<30, which measures 15..<30. Row 17 is really at 1148, 24
    // lower: the offset follows by 24 to 1160 so that row 17 stays where it was on screen, which is not the bottom
    // of the now fully measured 2116-point content; rows 17...22 fill the viewport and rows 15..<25 stay mounted.
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: 10_000, at: Point(x: 100, y: 200)))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    frames = try currentRowFrames(graph, surface)
    let measured = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(measured.measuredCount == 30)
    let fullyMeasuredHeight: Double = 10 * 200 + 29 * 4
    #expect(measured.contentHeight == fullyMeasuredHeight)
    #expect(Set(frames.keys) == Set(15..<25))
    #expect(frames[17]?.y == -12)
    #expect(frames[16]?.y == -76)
    #expect(frames[18]?.y == 112)
    #expect(frames[22]?.y == 348)
    #expect(frames[29] == nil)
    for index in 15..<24 {
      let row = try #require(frames[index])
      let next = try #require(frames[index + 1])
      #expect(next.y - row.maxY == 4)
    }

    // To the bottom of the measured content: offset 1716, rows 25...29 fill the viewport, the last row ending
    // exactly at the viewport's bottom; rows 23..<30 stay mounted.
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: 10_000, at: Point(x: 100, y: 200)))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    frames = try currentRowFrames(graph, surface)
    #expect(Set(frames.keys) == Set(23..<30))
    #expect(frames[23]?.y == -144)
    #expect(frames[24]?.y == -20)
    #expect(frames[25]?.y == 4)
    #expect(frames[26]?.y == 68)
    #expect(frames[27]?.y == 192)
    #expect(frames[28]?.y == 216)
    #expect(frames[29]?.y == 280)
    #expect(frames[29]?.maxY == 400)
    #expect(!graph.sendScroll(surface: surface, deltaX: 0, deltaY: 10, at: Point(x: 100, y: 200)))

    // 200 up: offset 1516, rows 22...27 fill the viewport, rows 20..<30 are mounted.
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: -200, at: Point(x: 100, y: 200)))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    frames = try currentRowFrames(graph, surface)
    #expect(Set(frames.keys) == Set(20..<30))
    #expect(frames[20]?.y == -156)
    #expect(frames[21]?.y == -32)
    #expect(frames[22]?.y == -8)
    #expect(frames[23]?.y == 56)
    #expect(frames[24]?.y == 180)
    #expect(frames[25]?.y == 204)
    #expect(frames[26]?.y == 268)
    #expect(frames[27]?.y == 392)
    #expect(frames[28]?.y == 416)
    #expect(frames[29]?.y == 480)
    for index in 20..<29 {
      let row = try #require(frames[index])
      let next = try #require(frames[index + 1])
      #expect(next.y - row.maxY == 4)
    }
    #expect(graph.mountedNodeCount(for: surface) == 11)

    // Above the top: offset 0 again, every row measured now, rows 0..<8 mounted.
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: -10_000, at: Point(x: 100, y: 200)))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    frames = try currentRowFrames(graph, surface)
    #expect(frames[0]?.y == 0)
    #expect(frames[7]?.y == 448)
    #expect(!graph.sendScroll(surface: surface, deltaX: 0, deltaY: -10, at: Point(x: 100, y: 200)))
  }

  @Test func `a row that grows while mounted pushes the rows below it down`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VirtualizedList(0..<30, spacing: 4, overscanRows: 1) { index in GrowingRow(index: index) })
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    var frames = try currentRowFrames(graph, surface)
    // The estimate of 28 mounts rows 0..<14 first; measured, rows 0...5 fill the viewport, row 6 is overscan.
    #expect(Set(frames.keys) == Set(0..<7))
    #expect(frames[2]?.y == 88)
    #expect(frames[3]?.y == 212)
    let tapPoint = center(of: try #require(frames[1]))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: tapPoint, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: tapPoint, timestamp: 0.1))

    // Row 1 is 70 now: rows from 2 on are 10 lower, the heights above unchanged.
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    frames = try currentRowFrames(graph, surface)
    let values = accessibilityValues(in: try #require(graph.accessibilityTree(for: surface)))
    #expect(values[1] == "taps=1")
    #expect(frames[1]?.height == 70)
    #expect(frames[1]?.y == 24)
    #expect(frames[2]?.y == 98)
    #expect(frames[3]?.y == 222)
    let layout = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(layout.measuredHeights[1] == 70)
    #expect(layout.measuredHeightSum == layout.measuredHeights.values.reduce(0, +))

    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: tapPoint, timestamp: 1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: tapPoint, timestamp: 1.1))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    frames = try currentRowFrames(graph, surface)
    #expect(frames[2]?.y == 108)
    let regrown = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(regrown.measuredHeights[1] == 80)
    #expect(regrown.measuredHeightSum == regrown.measuredHeights.values.reduce(0, +))
  }

  @Test func `offscreen rows are unmounted and their state discarded`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VirtualizedList(0..<1_000_000, overscanRows: 2) { index in GrowingRow(index: index) })
    let viewport = Size(width: 300, height: 300)
    _ = graph.render(surface: surface, in: viewport)
    var frames = try currentRowFrames(graph, surface)
    #expect(frames[0]?.y == 0)
    let tapPoint = center(of: try #require(frames[0]))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: tapPoint, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: tapPoint, timestamp: 0.1))
    _ = graph.render(surface: surface, in: viewport)
    var values = accessibilityValues(in: try #require(graph.accessibilityTree(for: surface)))
    #expect(values[0] == "taps=1")
    frames = try currentRowFrames(graph, surface)
    #expect(frames[0]?.height == 30)
    // The list node and two nodes per mounted row (GrowingRow and its primitive).
    #expect(graph.mountedNodeCount(for: surface) <= 1 + 2 * 20)

    // Far down: row 0 is gone, and back at the top its @State starts over.
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 3_000, at: Point(x: 100, y: 150)))
    _ = graph.render(surface: surface, in: viewport)
    frames = try currentRowFrames(graph, surface)
    #expect(frames[0] == nil)
    #expect(frames.keys.min().map { $0 > 20 } == true)
    #expect(graph.mountedNodeCount(for: surface) <= 1 + 2 * 20)
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: -1_000_000, at: Point(x: 100, y: 150)))
    _ = graph.render(surface: surface, in: viewport)
    values = accessibilityValues(in: try #require(graph.accessibilityTree(for: surface)))
    #expect(values[0] == "taps=0")
    frames = try currentRowFrames(graph, surface)
    #expect(frames[0]?.y == 0)
    #expect(frames[0]?.height == 20)
    #expect(graph.mountedNodeCount(for: surface) <= 1 + 2 * 20)
  }

  @Test func `a row of a shared id that arrives takes no state from a row that scrolled away`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(sameIDList(rowHeight: nil))
    let viewport = Size(width: 300, height: 300)
    _ = graph.render(surface: surface, in: viewport)
    let tapPoint = center(of: try #require(try currentRowFrames(graph, surface)[0]))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: tapPoint, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: tapPoint, timestamp: 0.1))
    _ = graph.render(surface: surface, in: viewport)

    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 600, at: Point(x: 100, y: 150)))
    _ = graph.render(surface: surface, in: viewport)
    let values = accessibilityValues(in: try #require(graph.accessibilityTree(for: surface)))
    #expect(values[0] == nil)
    #expect(!values.isEmpty)
    #expect(values.values.allSatisfy { $0 == "taps=0" })
  }

  @Test func `rows of a shared id keep their state as rowHeight comes and goes`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(sameIDList(rowHeight: nil))
    let viewport = Size(width: 300, height: 300)
    _ = graph.render(surface: surface, in: viewport)
    // Far enough that the first mounted rows are no longer the first of their id to have been mounted.
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 400, at: Point(x: 100, y: 150)))
    _ = graph.render(surface: surface, in: viewport)
    let tapPoint = center(of: try #require(try currentRowFrames(graph, surface)[6]))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: tapPoint, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: tapPoint, timestamp: 0.1))
    _ = graph.render(surface: surface, in: viewport)

    for rowHeight in [60, nil, 60] as [Double?] {
      graph.updateSurface(surface, with: sameIDList(rowHeight: rowHeight))
      _ = graph.render(surface: surface, in: viewport)
      let values = accessibilityValues(in: try #require(graph.accessibilityTree(for: surface)))
      #expect(values.filter { $0.value != "taps=0" } == [6: "taps=1"])
    }
    graph.updateSurface(surface, with: sameIDList(rowHeight: nil))
    _ = graph.render(surface: surface, in: viewport)
    // Row 0, measured before the scroll and mounted no more: its height outlasts the fixed rowHeight.
    #expect(try currentRowFrames(graph, surface)[0] == nil)
    #expect(graph.variableHeightListLayouts(for: surface).first?.measuredHeights[0] == 20)

    // Data that ends before the mounted rows did: none of them is read where the data has no row.
    graph.updateSurface(surface, with: sameIDList(rowHeight: nil, rowCount: 3))
    _ = graph.render(surface: surface, in: viewport)
    #expect(try currentRowFrames(graph, surface).keys.sorted() == [0, 1, 2])
  }

  @Test
  func
    `a million rows keep mounted nodes under 50 and the measured heights under maxCachedHeights across maxCachedHeights plus 500 rows`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VirtualizedList(0..<1_000_000, overscanRows: 2) { index in SizedRow(index: index) })
    let viewport = Size(width: 300, height: 300)
    _ = graph.render(surface: surface, in: viewport)
    #expect(graph.mountedNodeCount(for: surface) <= 50)
    let first = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(first.maxCachedHeights == 2048)
    #expect(first.rowCount == 1_000_000)
    #expect(first.estimatedRowHeight == 28)

    // 1_200 steps of 200 points walk down about 3_400 rows of 20, 60 and 120 points with 0 spacing: more than
    // maxCachedHeights + 500 distinct rows, each mounted and measured as it comes into the viewport or its overscan.
    var highestMounted = 0
    for _ in 0..<1_200 {
      #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 200, at: Point(x: 100, y: 150)))
      _ = graph.render(surface: surface, in: viewport)
      #expect(graph.mountedNodeCount(for: surface) <= 50)
      let frames = try currentRowFrames(graph, surface)
      highestMounted = max(highestMounted, frames.keys.max() ?? 0)
    }
    #expect(highestMounted >= 2048 + 500)

    let layout = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(layout.measuredCount == 2048)
    #expect(layout.measuredHeightSum == layout.measuredHeights.values.reduce(0, +))
    #expect(layout.measuredHeightSum > 0)
    for (index, height) in layout.measuredHeights {
      #expect(height == sizedRowHeight(for: index))
    }
    #expect(layout.measuredHeights.keys.min().map { $0 > 0 } == true)
    #expect(
      layout.contentHeight == Double(1_000_000 - 2048) * 28 + layout.measuredHeightSum)
    // The rows on screen are the ones the layout places there, with no overlap and no gap.
    let frames = try currentRowFrames(graph, surface)
    let mounted = frames.keys.sorted()
    #expect(mounted.count >= 5)
    let lowestIndex = try #require(mounted.first)
    #expect(mounted == Array(lowestIndex..<lowestIndex + mounted.count))
    for index in mounted.dropLast() {
      let row = try #require(frames[index])
      let next = try #require(frames[index + 1])
      #expect(next.y == row.maxY)
    }
    let lowest = try #require(frames[lowestIndex])
    #expect(lowest.y <= 0)
    let highestIndex = try #require(mounted.last)
    let highest = try #require(frames[highestIndex])
    #expect(highest.maxY >= 300)
  }

  @Test func `the estimate comes from estimatedRowHeight, then defaultMinListRowHeight, then 28`()
    throws
  {
    let graph = ViewGraph()
    let explicit = graph.addSurface(
      VirtualizedList(0..<10, estimatedRowHeight: 40) { index in SizedRow(index: index) })
    _ = graph.render(surface: explicit, in: Size(width: 300, height: 300))
    #expect(graph.variableHeightListLayouts(for: explicit).first?.estimatedRowHeight == 40)

    let fromEnvironment = graph.addSurface(
      VirtualizedList(0..<10) { index in SizedRow(index: index) }
        .environment(\.defaultMinListRowHeight, 50))
    _ = graph.render(surface: fromEnvironment, in: Size(width: 300, height: 300))
    #expect(graph.variableHeightListLayouts(for: fromEnvironment).first?.estimatedRowHeight == 50)

    let fallback = graph.addSurface(
      VirtualizedList(0..<10) { index in SizedRow(index: index) })
    _ = graph.render(surface: fallback, in: Size(width: 300, height: 300))
    #expect(graph.variableHeightListLayouts(for: fallback).first?.estimatedRowHeight == 28)

    let fixed = graph.addSurface(
      VirtualizedList(0..<10, rowHeight: 22) { index in SizedRow(index: index) })
    _ = graph.render(surface: fixed, in: Size(width: 300, height: 300))
    #expect(graph.variableHeightListLayouts(for: fixed).isEmpty)
  }

  @Test func `reconciling with other rows or spacing keeps the measured heights that still apply`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VirtualizedList(0..<30, spacing: 4, overscanRows: 2) { index in SizedRow(index: index) })
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    let before = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(before.measuredCount == 15)

    graph.updateSurface(
      surface,
      with: VirtualizedList(0..<10, spacing: 8, overscanRows: 0) { index in SizedRow(index: index) }
    )
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    let after = try #require(graph.variableHeightListLayouts(for: surface).first)
    #expect(after.rowCount == 10)
    #expect(after.spacing == 8)
    #expect(after.overscanRows == 0)
    #expect(Set(after.measuredHeights.keys) == Set(0..<10))
    #expect(after.measuredHeights[9] == 20)
    #expect(after.measuredHeightSum == after.measuredHeights.values.reduce(0, +))
    let frames = try currentRowFrames(graph, surface)
    #expect(frames[1]?.y == 28)
    #expect(frames[2]?.y == 96)

    // A fixed rowHeight turns the list to VirtualListLayout; the storage of the measured heights stays with the node.
    graph.updateSurface(
      surface,
      with: VirtualizedList(0..<10, rowHeight: 50) { index in SizedRow(index: index) })
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    #expect(graph.variableHeightListLayouts(for: surface).isEmpty)
    // VirtualListLayout centers each row's content in its 50-point frame: row 0, 20 tall, at 15.
    let fixedFrames = try currentRowFrames(graph, surface)
    #expect(fixedFrames[0]?.y == 15)
    #expect(fixedFrames[0]?.height == 20)
    #expect(fixedFrames.count == 10)

    graph.removeSurface(surface)
    #expect(graph.variableHeightListLayouts(for: surface).isEmpty)
  }
}
