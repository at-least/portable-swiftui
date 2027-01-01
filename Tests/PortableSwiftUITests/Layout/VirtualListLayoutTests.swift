import PortableSwiftUI
import Testing

@Suite struct VirtualListLayoutTests {
  @Test func `Empty virtual list has zero visible rows and respects insets`() {
    let plain = VirtualListLayout(rowCount: 0, rowHeight: 32)
    #expect(plain.contentHeight == 0)
    #expect(plain.visibleRange(viewportOffset: 0, viewportHeight: 400) == 0..<0)
    #expect(plain.visibleRowPlacements(viewportOffset: 0, viewportHeight: 400, width: 300).isEmpty)
    #expect(plain.rowIndex(atY: 0) == nil)

    let inset = VirtualListLayout(
      rowCount: 0,
      rowHeight: 32,
      contentInsets: EdgeInsets(top: 12, leading: 8, bottom: 16, trailing: 8)
    )
    #expect(inset.contentHeight == 28)
    #expect(inset.clampedOffset(50, viewportHeight: 100) == 0)
  }

  @Test
  func `Visible range handles exact boundaries, sub-pixel offsets, spacing gaps, and overscan`() {
    let list = VirtualListLayout(
      rowCount: 100,
      rowHeight: 20,
      spacing: 4,
      contentInsets: EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 12)
    )
    // Row 0: [10, 30), gap [30, 34), Row 1: [34, 54), gap [54, 58), Row 2: [58, 78)
    #expect(list.contentHeight == 10 + 100 * 20 + 99 * 4 + 10)
    #expect(list.rowRect(at: 0, width: 200) == Rect(x: 8, y: 10, width: 180, height: 20))
    #expect(list.rowRect(at: 1, width: 200) == Rect(x: 8, y: 34, width: 180, height: 20))

    // Exact boundary: viewport [10, 54) covers row 0 and row 1 exactly.
    #expect(list.visibleRange(viewportOffset: 10, viewportHeight: 44) == 0..<2)
    // Starting right at end of row 0 (y = 30) excludes row 0; ends at 58 excludes row 2.
    #expect(list.visibleRange(viewportOffset: 30, viewportHeight: 28) == 1..<2)
    // Sub-pixel overlap into row 0 (y = 29.5) includes row 0.
    #expect(list.visibleRange(viewportOffset: 29.5, viewportHeight: 28.5) == 0..<2)
    // Viewport strictly inside the spacing gap [31, 33) sees no rows.
    #expect(list.visibleRange(viewportOffset: 31, viewportHeight: 2) == 0..<0)

    // Overscroll above top or below bottom.
    #expect(list.visibleRange(viewportOffset: -50, viewportHeight: 70) == 0..<1)
    #expect(list.visibleRange(viewportOffset: -100, viewportHeight: 50) == 0..<0)
    #expect(
      list.visibleRange(viewportOffset: list.contentHeight + 10, viewportHeight: 100) == 0..<0)

    // Hit testing rowIndex(atY:).
    #expect(list.rowIndex(atY: 9.9) == nil)
    #expect(list.rowIndex(atY: 10.0) == 0)
    #expect(list.rowIndex(atY: 29.9) == 0)
    #expect(list.rowIndex(atY: 30.0) == nil)
    #expect(list.rowIndex(atY: 33.9) == nil)
    #expect(list.rowIndex(atY: 34.0) == 1)

    // Overscan expands visible window while clamping to 0..<rowCount.
    let overscanned = VirtualListLayout(rowCount: 10, rowHeight: 20, overscanRows: 2)
    #expect(overscanned.visibleRange(viewportOffset: 0, viewportHeight: 40) == 0..<4)
    #expect(overscanned.visibleRange(viewportOffset: 60, viewportHeight: 40) == 1..<7)
    #expect(overscanned.visibleRange(viewportOffset: 160, viewportHeight: 40) == 6..<10)
  }

  @Test
  func
    `10_000_000-row virtual list computes contentHeight, visibleRange, and rowRect in O(1) time and O(visible) memory`()
  {
    let rowCount = 10_000_000
    let rowHeight = 32.0
    let spacing = 2.0
    let list = VirtualListLayout(
      rowCount: rowCount,
      rowHeight: rowHeight,
      spacing: spacing,
      contentInsets: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16),
      overscanRows: 2
    )

    let expectedHeight = 8.0 + Double(rowCount) * rowHeight + Double(rowCount - 1) * spacing + 8.0
    #expect(list.contentHeight == expectedHeight)

    let viewportHeight = 600.0
    let viewportWidth = 400.0

    // Top of 10M-row list.
    let topRange = list.visibleRange(viewportOffset: 0, viewportHeight: viewportHeight)
    #expect(topRange.lowerBound == 0)
    #expect(topRange.count <= 25)

    // Middle of 10M-row list (around row 5,000,000).
    let midIndex = 5_000_000
    let midOffset = list.rowRect(at: midIndex, width: viewportWidth).y
    let midRange = list.visibleRange(viewportOffset: midOffset, viewportHeight: viewportHeight)
    #expect(midRange.lowerBound == midIndex - 2)
    #expect(midRange.contains(midIndex))
    #expect(midRange.count <= 25)

    let midPlacements = list.visibleRowPlacements(
      viewportOffset: midOffset,
      viewportHeight: viewportHeight,
      width: viewportWidth
    )
    #expect(midPlacements.count == midRange.count)
    #expect(midPlacements.first?.index == midRange.lowerBound)
    #expect(midPlacements.last?.index == midRange.upperBound - 1)
    #expect(
      list.rowRect(at: midIndex, width: viewportWidth)
        == Rect(x: 16, y: 8 + Double(midIndex) * 34, width: 368, height: 32))
    #expect(list.rowIndex(atY: midOffset + 10) == midIndex)

    // Bottom of 10M-row list.
    let maxScroll = list.clampedOffset(.greatestFiniteMagnitude, viewportHeight: viewportHeight)
    #expect(maxScroll == expectedHeight - viewportHeight)
    let bottomRange = list.visibleRange(viewportOffset: maxScroll, viewportHeight: viewportHeight)
    #expect(bottomRange.upperBound == rowCount)
    #expect(bottomRange.contains(rowCount - 1))
    #expect(bottomRange.count <= 25)

    let lastRect = list.rowRect(at: rowCount - 1, width: viewportWidth)
    #expect(lastRect.maxY == expectedHeight - 8)
    #expect(list.rowIndex(atY: lastRect.y + 1) == rowCount - 1)
  }
}
