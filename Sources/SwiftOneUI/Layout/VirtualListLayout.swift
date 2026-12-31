/// A single placed row within a `VirtualListLayout`.
public struct VirtualListRowPlacement: Hashable, Sendable {
  public let index: Int
  public let rect: Rect

  public init(index: Int, rect: Rect) {
    self.index = index
    self.rect = rect
  }
}

/// Fixed-row-height virtualized list geometry calculator.
///
/// Computes `contentHeight`, `visibleRange(viewportOffset:viewportHeight:)`, `rowRect(at:width:)`,
/// and hit-test row lookups in O(1) time and O(1) memory, and materializes visible row placements in
/// O(visible) memory regardless of total `rowCount`.
public struct VirtualListLayout: Hashable, Sendable {
  public let rowCount: Int
  public let rowHeight: Double
  public let spacing: Double
  public let contentInsets: EdgeInsets
  public let overscanRows: Int

  public init(
    rowCount: Int,
    rowHeight: Double,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 0
  ) {
    guard rowCount >= 0 else {
      fatalError("VirtualListLayout rowCount must be non-negative, got \(rowCount)")
    }
    guard rowHeight > 0 && rowHeight.isFinite else {
      fatalError("VirtualListLayout rowHeight must be finite and positive, got \(rowHeight)")
    }
    guard spacing >= 0 && spacing.isFinite else {
      fatalError("VirtualListLayout spacing must be finite and non-negative, got \(spacing)")
    }
    guard overscanRows >= 0 else {
      fatalError("VirtualListLayout overscanRows must be non-negative, got \(overscanRows)")
    }
    self.rowCount = rowCount
    self.rowHeight = rowHeight
    self.spacing = spacing
    self.contentInsets = contentInsets
    self.overscanRows = overscanRows
  }

  /// Distance from the top of one row to the top of the next row.
  public var rowStride: Double { rowHeight + spacing }

  /// Total vertical content height in points, computed in O(1) time.
  public var contentHeight: Double {
    guard rowCount > 0 else {
      return max(0, contentInsets.vertical)
    }
    let rowsTotal = Double(rowCount) * rowHeight + Double(rowCount - 1) * spacing
    return max(0, contentInsets.top + rowsTotal + contentInsets.bottom)
  }

  /// Clamps a scroll offset to `[0, max(0, contentHeight - viewportHeight)]`.
  public func clampedOffset(_ viewportOffset: Double, viewportHeight: Double) -> Double {
    let safeViewport = viewportHeight.isFinite ? max(0, viewportHeight) : 0
    let maxScroll = max(0, contentHeight - safeViewport)
    let safeOffset = viewportOffset.isFinite ? viewportOffset : 0
    return min(max(0, safeOffset), maxScroll)
  }

  /// Computes the half-open index range of rows intersecting `[viewportOffset, viewportOffset + viewportHeight)`,
  /// expanded by `overscanRows` on each side and clamped to `0..<rowCount`, in O(1) time and O(1) memory.
  public func visibleRange(viewportOffset: Double, viewportHeight: Double) -> Range<Int> {
    guard rowCount > 0, viewportOffset.isFinite, viewportHeight.isFinite, viewportHeight > 0 else {
      return 0..<0
    }

    let viewportStart = viewportOffset
    let viewportEnd = viewportOffset + viewportHeight
    let lastRowBottom = rowBottom(rowCount - 1)

    guard viewportEnd > contentInsets.top && viewportStart < lastRowBottom else {
      return 0..<0
    }

    let stride = rowStride
    let rawFirst = ((viewportStart - contentInsets.top) / stride).rounded(.down)
    var first = clampIndex(rawFirst)
    while first < rowCount && rowBottom(first) <= viewportStart {
      first += 1
    }
    while first > 0 && rowBottom(first - 1) > viewportStart {
      first -= 1
    }

    let rawEnd = ((viewportEnd - contentInsets.top) / stride).rounded(.up)
    var end = clampIndex(rawEnd)
    while end > 0 && rowTop(end - 1) >= viewportEnd {
      end -= 1
    }
    while end < rowCount && rowTop(end) < viewportEnd {
      end += 1
    }

    if first >= end {
      guard overscanRows > 0 else { return 0..<0 }
      let low = max(0, first - overscanRows)
      let high = min(rowCount, end + overscanRows)
      return low < high ? low..<high : 0..<0
    }

    let low = max(0, first - overscanRows)
    let high = min(rowCount, end + overscanRows)
    return low..<high
  }

  /// Computes the bounding rectangle of row `index` in content coordinates in O(1) time.
  public func rowRect(at index: Int, width: Double) -> Rect {
    guard index >= 0 && index < rowCount else {
      fatalError("Row index \(index) is outside 0..<\(rowCount)")
    }
    let rowWidth = width.isFinite ? max(0, width - contentInsets.horizontal) : 0
    return Rect(
      x: contentInsets.leading,
      y: rowTop(index),
      width: rowWidth,
      height: rowHeight
    )
  }

  /// Materializes only the currently visible row rectangles in O(visible) time and memory.
  public func visibleRowPlacements(
    viewportOffset: Double,
    viewportHeight: Double,
    width: Double
  ) -> [VirtualListRowPlacement] {
    let range = visibleRange(viewportOffset: viewportOffset, viewportHeight: viewportHeight)
    var placements: [VirtualListRowPlacement] = []
    placements.reserveCapacity(range.count)
    for index in range {
      placements.append(
        VirtualListRowPlacement(index: index, rect: rowRect(at: index, width: width)))
    }
    return placements
  }

  /// Returns the row index containing content coordinate `y`, or `nil` if `y` lies in insets,
  /// a spacing gap, or outside the list, in O(1) time.
  public func rowIndex(atY y: Double) -> Int? {
    guard rowCount > 0, y.isFinite else { return nil }
    let rel = y - contentInsets.top
    guard rel >= 0 else { return nil }
    let raw = (rel / rowStride).rounded(.down)
    guard raw >= 0 && raw < Double(rowCount) else { return nil }
    let index = Int(raw)
    guard y >= rowTop(index) && y < rowBottom(index) else { return nil }
    return index
  }

  private func rowTop(_ index: Int) -> Double {
    contentInsets.top + Double(index) * rowStride
  }

  private func rowBottom(_ index: Int) -> Double {
    rowTop(index) + rowHeight
  }

  private func clampIndex(_ value: Double) -> Int {
    if value <= 0 { return 0 }
    let limit = Double(rowCount)
    if value >= limit { return rowCount }
    return Int(value)
  }
}
