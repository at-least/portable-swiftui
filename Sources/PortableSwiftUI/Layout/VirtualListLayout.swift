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

/// Geometry of a virtualized list whose rows are each as tall as their content measures.
///
/// A row whose content has been measured is `measuredHeights[index]` tall; every other row is `estimatedRowHeight`
/// tall. At most `maxCachedHeights` measured heights are kept, the one measured earliest leaving first, so memory
/// stays bounded however many rows the list has, and a row evicted is measured again when it is next mounted.
/// `contentHeight` is O(1); `rowTop(at:)` is O(measured), as it sums the measured heights above the row.
/// Two layouts are equal when their configuration, measured heights, measurement order and sum are equal.
public struct VariableHeightVirtualListLayout: Hashable, Sendable {
  /// `maxCachedHeights` where none is given.
  public static let defaultMaxCachedHeights = 2048

  public let rowCount: Int
  public let estimatedRowHeight: Double
  public let spacing: Double
  public let contentInsets: EdgeInsets
  public let overscanRows: Int
  /// The most measured heights kept at once; measuring another row evicts the one measured earliest.
  public let maxCachedHeights: Int

  /// The measured heights by row index, never more than `maxCachedHeights` of them.
  public private(set) var measuredHeights: [Int: Double]
  /// The indices of `measuredHeights` in the order they were first measured, the earliest first.
  private var measurementOrder: [Int]
  /// The sum of the values of `measuredHeights`, which `recordMeasuredHeight` adds to and subtracts from.
  public private(set) var measuredHeightSum: Double

  public init(
    rowCount: Int,
    estimatedRowHeight: Double,
    spacing: Double = 0,
    contentInsets: EdgeInsets = .zero,
    overscanRows: Int = 0,
    maxCachedHeights: Int = VariableHeightVirtualListLayout.defaultMaxCachedHeights
  ) {
    guard rowCount >= 0 else {
      fatalError(
        "VariableHeightVirtualListLayout rowCount must be non-negative, got \(rowCount)")
    }
    guard estimatedRowHeight > 0 && estimatedRowHeight.isFinite else {
      fatalError(
        "VariableHeightVirtualListLayout estimatedRowHeight must be finite and positive, got \(estimatedRowHeight)"
      )
    }
    guard spacing >= 0 && spacing.isFinite else {
      fatalError(
        "VariableHeightVirtualListLayout spacing must be finite and non-negative, got \(spacing)")
    }
    guard overscanRows >= 0 else {
      fatalError(
        "VariableHeightVirtualListLayout overscanRows must be non-negative, got \(overscanRows)")
    }
    guard maxCachedHeights >= 1 else {
      fatalError(
        "VariableHeightVirtualListLayout maxCachedHeights must be at least 1, got \(maxCachedHeights); a list that keeps no measured height places every row at its estimate"
      )
    }
    self.rowCount = rowCount
    self.estimatedRowHeight = estimatedRowHeight
    self.spacing = spacing
    self.contentInsets = contentInsets
    self.overscanRows = overscanRows
    self.maxCachedHeights = maxCachedHeights
    self.measuredHeights = [:]
    self.measurementOrder = []
    self.measuredHeightSum = 0
  }

  /// The number of rows whose height is kept, never more than `maxCachedHeights`.
  public var measuredCount: Int { measuredHeights.count }

  /// Distance from the top of an unmeasured row to the top of the next row.
  public var rowStride: Double { estimatedRowHeight + spacing }

  /// Total vertical content height in points, with every unmeasured row at `estimatedRowHeight`, in O(1) time.
  public var contentHeight: Double {
    let unmeasuredHeight = Double(rowCount - measuredCount) * estimatedRowHeight
    let gaps = Double(max(0, rowCount - 1)) * spacing
    return max(
      0, contentInsets.top + unmeasuredHeight + measuredHeightSum + gaps + contentInsets.bottom)
  }

  /// The height of row `index`: its measured one, or `estimatedRowHeight`.
  public func rowHeight(at index: Int) -> Double {
    measuredHeights[index] ?? estimatedRowHeight
  }

  /// The width of a row in a list `width` points wide: `width` less the horizontal insets, and 0 where `width` is
  /// not finite.
  public func rowWidth(for width: Double) -> Double {
    width.isFinite ? max(0, width - contentInsets.horizontal) : 0
  }

  /// The top edge of row `index` in content coordinates: `contentInsets.top`, then each row's height and
  /// `spacing`. O(measured), as it sums the measured heights above the row. The sum runs in dictionary order, so
  /// with heights the binary floating-point format does not hold exactly the last bit can differ between two runs.
  public func rowTop(at index: Int) -> Double {
    guard index >= 0 && index < rowCount else {
      fatalError("Row index \(index) is outside 0..<\(rowCount)")
    }
    var measuredCorrection = 0.0
    for (measuredIndex, height) in measuredHeights where measuredIndex < index {
      measuredCorrection += height - estimatedRowHeight
    }
    return contentInsets.top + Double(index) * rowStride + measuredCorrection
  }

  /// The bottom edge of row `index` in content coordinates.
  public func rowBottom(at index: Int) -> Double {
    rowTop(at: index) + rowHeight(at: index)
  }

  /// Clamps a scroll offset to `[0, max(0, contentHeight - viewportHeight)]`.
  public func clampedOffset(_ viewportOffset: Double, viewportHeight: Double) -> Double {
    let safeViewport = viewportHeight.isFinite ? max(0, viewportHeight) : 0
    let maxScroll = max(0, contentHeight - safeViewport)
    let safeOffset = viewportOffset.isFinite ? viewportOffset : 0
    return min(max(0, safeOffset), maxScroll)
  }

  /// The bounding rectangle of row `index` in content coordinates.
  public func rowRect(at index: Int, width: Double) -> Rect {
    guard index >= 0 && index < rowCount else {
      fatalError("Row index \(index) is outside 0..<\(rowCount)")
    }
    return Rect(
      x: contentInsets.leading,
      y: rowTop(at: index),
      width: rowWidth(for: width),
      height: rowHeight(at: index))
  }

  /// The first row whose bottom edge lies below `y`, or `nil` when `y` is at or below the bottom of the last row.
  /// O(log(rowCount) * measured), by a binary search over rows whose bottoms are `rowBottom(at:)`.
  public func firstRowIndex(withBottomBelow y: Double) -> Int? {
    guard rowCount > 0, y.isFinite, rowBottom(at: rowCount - 1) > y else { return nil }
    var low = 0
    var high = rowCount - 1
    while low < high {
      let middle = low + (high - low) / 2
      if rowBottom(at: middle) > y {
        high = middle
      } else {
        low = middle + 1
      }
    }
    return low
  }

  /// The half-open index range of rows intersecting `[viewportOffset, viewportOffset + viewportHeight)`,
  /// expanded by `overscanRows` on each side and clamped to `0..<rowCount`. O(log(rowCount) * measured + visible).
  public func visibleRange(viewportOffset: Double, viewportHeight: Double) -> Range<Int> {
    guard
      rowCount > 0, viewportOffset.isFinite, viewportHeight.isFinite, viewportHeight > 0,
      viewportOffset + viewportHeight > contentInsets.top,
      let first = firstRowIndex(withBottomBelow: viewportOffset)
    else {
      return 0..<0
    }
    let viewportEnd = viewportOffset + viewportHeight
    var end = first
    var top = rowTop(at: first)
    while end < rowCount, top < viewportEnd {
      top += rowHeight(at: end) + spacing
      end += 1
    }
    let low = max(0, first - overscanRows)
    let high = min(rowCount, end + overscanRows)
    return low < high ? low..<high : 0..<0
  }

  /// Returns the row index containing content coordinate `y`, or `nil` if `y` lies in insets,
  /// a spacing gap, or outside the list.
  public func rowIndex(atY y: Double) -> Int? {
    guard y.isFinite, let index = firstRowIndex(withBottomBelow: y), y >= rowTop(at: index) else {
      return nil
    }
    return index
  }

  /// Records that row `index` measured `height` tall. A height that is not finite and positive, or an index outside
  /// `0..<rowCount`, is ignored. O(1): the running sum changes by the difference, and a row measured past
  /// `maxCachedHeights` evicts the one measured earliest, its height leaving the sum with it.
  public mutating func recordMeasuredHeight(_ height: Double, for index: Int) {
    guard index >= 0 && index < rowCount, height.isFinite, height > 0 else { return }
    if let previous = measuredHeights[index] {
      measuredHeightSum += height - previous
      measuredHeights[index] = height
      return
    }
    measuredHeights[index] = height
    measurementOrder.append(index)
    measuredHeightSum += height
    while measuredHeights.count > maxCachedHeights {
      let evicted = measurementOrder.removeFirst()
      if let evictedHeight = measuredHeights.removeValue(forKey: evicted) {
        measuredHeightSum -= evictedHeight
      }
    }
  }

  /// A copy with this configuration and the measured heights that fit it: a row past `rowCount` is dropped, and
  /// the earliest measured go first where there are more than `maxCachedHeights`. `maxCachedHeights` stays.
  public func reconfigured(
    rowCount: Int,
    estimatedRowHeight: Double,
    spacing: Double,
    contentInsets: EdgeInsets,
    overscanRows: Int
  ) -> VariableHeightVirtualListLayout {
    var result = VariableHeightVirtualListLayout(
      rowCount: rowCount,
      estimatedRowHeight: estimatedRowHeight,
      spacing: spacing,
      contentInsets: contentInsets,
      overscanRows: overscanRows,
      maxCachedHeights: maxCachedHeights)
    for index in measurementOrder {
      if let height = measuredHeights[index] {
        result.recordMeasuredHeight(height, for: index)
      }
    }
    return result
  }
}
