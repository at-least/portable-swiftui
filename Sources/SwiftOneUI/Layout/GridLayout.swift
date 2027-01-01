// MARK: - Layout values

/// How many columns a grid cell fills; `GridLayout` clamps it to at least `1`.
public struct GridCellColumnsKey: LayoutValueKey, Sendable {
  public typealias Value = Int
  public static let defaultValue: Int = 1
}

/// The horizontal alignment of the column a cell starts, taking the place of the grid's own horizontal alignment
/// for every cell of that column. The last cell to set it in a column decides.
public struct GridColumnAlignmentKey: LayoutValueKey, Sendable {
  public typealias Value = HorizontalAlignment?
  public static let defaultValue: HorizontalAlignment? = nil
}

/// The axes along which a cell's own size does not count for the width of its column or the height of its row; the
/// cell is still given the width and height of its place.
public struct GridCellUnsizedAxesKey: LayoutValueKey, Sendable {
  public typealias Value = Axis.Set
  public static let defaultValue: Axis.Set = []
}

/// The row a cell belongs to and how that row aligns its cells vertically.
public struct GridRowMeta: Hashable, Sendable {
  public var rowIndex: Int
  public var rowAlignment: VerticalAlignment?
  /// The cell is a row by itself and fills every column.
  public var isStandaloneRow: Bool

  public init(rowIndex: Int, rowAlignment: VerticalAlignment? = nil, isStandaloneRow: Bool) {
    self.rowIndex = rowIndex
    self.rowAlignment = rowAlignment
    self.isStandaloneRow = isStandaloneRow
  }
}

/// The row a cell belongs to. Without a value, or with `isStandaloneRow` set, a cell is a row by itself that fills
/// every column.
public struct GridRowInfoKey: LayoutValueKey, Sendable {
  public typealias Value = GridRowMeta?
  public static let defaultValue: GridRowMeta? = nil
}

// MARK: - GridLayout

/// A two-pass layout that aligns its subviews into columns shared by every row, as a `Grid` does.
///
/// Each subview is one cell. Cells sharing `GridRowMeta.rowIndex` form a row, rows being in the order they first
/// appear; a subview with no `GridRowInfoKey` value, or one with `isStandaloneRow`, is a row by itself and fills
/// every column. A column is as wide as the widest cell it holds alone, and a cell filling several columns
/// (`GridCellColumnsKey`) that is wider than they are together makes each of them wider by the same amount. A cell
/// is measured with an unspecified proposal for its width and with its column's width for its height, and is placed
/// with the column's width and its row's height: three proposals a cell at most, so a repeated pass is answered by the
/// subviews' proposal caches. The grid's size is the size of its content, whatever the proposal.
public struct GridLayout: Layout, Hashable, Sendable {
  /// The space between two columns, and between two rows, where `horizontalSpacing` or `verticalSpacing` is `nil`.
  public static let defaultSpacing: Double = defaultStackSpacing

  /// Where a cell sits in its column and in its row where the column (`GridColumnAlignmentKey`) and the row
  /// (`GridRowMeta.rowAlignment`) name no alignment of their own.
  public var alignment: Alignment
  public var horizontalSpacing: Double?
  public var verticalSpacing: Double?

  public init(
    alignment: Alignment = .center,
    horizontalSpacing: Double? = nil,
    verticalSpacing: Double? = nil
  ) {
    self.alignment = alignment
    self.horizontalSpacing = horizontalSpacing
    self.verticalSpacing = verticalSpacing
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    GridGeometry(layout: self, subviews: subviews).size
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    let geometry = GridGeometry(layout: self, subviews: subviews)

    // A LayoutNode is placed in a frame of the size it measured to, which makes both shifts zero there; they honor
    // a larger bounds as ZStackLayout does.
    let content = ViewDimensions(size: geometry.size)
    let boundsDimensions = ViewDimensions(width: bounds.width, height: bounds.height)
    let shiftX: Double =
      content.width > 0 && bounds.width.isFinite
      ? (bounds.width - content.width) * (content[alignment.horizontal] / content.width)
      : boundsDimensions[alignment.horizontal]
    let shiftY: Double =
      content.height > 0 && bounds.height.isFinite
      ? (bounds.height - content.height) * (content[alignment.vertical] / content.height)
      : boundsDimensions[alignment.vertical]
    let origin = Point(x: bounds.x + shiftX, y: bounds.y + shiftY)

    for cell in geometry.cells {
      let box = ViewDimensions(width: cell.frame.width, height: cell.frame.height)
      let dimensions = cell.subview.dimensions(in: cell.proposal)
      let x =
        origin.x + cell.frame.x + box[cell.horizontalAlignment]
        - dimensions[cell.horizontalAlignment]
      let y =
        origin.y + cell.frame.y + box[cell.verticalAlignment] - dimensions[cell.verticalAlignment]
      cell.subview.place(at: Point(x: x, y: y), anchor: .topLeading, proposal: cell.proposal)
    }
  }
}

// MARK: - GridGeometry

/// What `GridLayout` works out for one set of subviews: the rows and columns their layout values describe, the width
/// of every column, the height of every row, and the box and proposal of every cell, in the grid's own space.
struct GridGeometry {
  struct Cell {
    let subview: LayoutSubview
    let horizontalAlignment: HorizontalAlignment
    let verticalAlignment: VerticalAlignment
    /// The cell's place in the grid's own space, before the subview is aligned in it.
    let frame: Rect
    let proposal: ProposedViewSize
  }

  let size: Size
  let cells: [Cell]

  /// A row's cells: those of a `GridRow` by `rowIndex`, each other subview on its own.
  private enum RowKey: Hashable {
    case row(Int)
    case standalone(Int)

    var isStandalone: Bool {
      if case .standalone = self { return true }
      return false
    }
  }

  private struct RowDraft {
    var alignment: VerticalAlignment?
    var cells: [LayoutSubview] = []
  }

  /// A cell placed in its row and column, before any width is known.
  private struct CellDraft {
    let subview: LayoutSubview
    let row: Int
    let column: Int
    let span: Int
    let isWidthUnsized: Bool
    let isHeightUnsized: Bool

    var isSpanning: Bool { span > 1 }
  }

  private static func span(of subview: LayoutSubview) -> Int {
    max(1, subview[GridCellColumnsKey.self])
  }

  init(layout: GridLayout, subviews: LayoutSubviews) {
    let horizontalSpacing = max(0, layout.horizontalSpacing ?? GridLayout.defaultSpacing)
    let verticalSpacing = max(0, layout.verticalSpacing ?? GridLayout.defaultSpacing)

    // Rows, in the order they first appear.
    var rowKeys: [RowKey] = []
    var rowsByKey: [RowKey: RowDraft] = [:]
    for (position, subview) in subviews.enumerated() {
      let meta = subview[GridRowInfoKey.self]
      let key: RowKey
      if let meta, !meta.isStandaloneRow {
        key = .row(meta.rowIndex)
      } else {
        key = .standalone(position)
      }
      if rowsByKey[key] == nil {
        rowKeys.append(key)
        rowsByKey[key] = RowDraft(alignment: meta?.rowAlignment)
      }
      rowsByKey[key]?.cells.append(subview)
    }

    // Columns: a row's cells take columns from the left by their span and the longest row sets how many there are;
    // a cell on its own fills them all.
    var columnCount = 0
    for key in rowKeys {
      guard case .row = key, let draft = rowsByKey[key] else { continue }
      columnCount = max(columnCount, draft.cells.reduce(0) { $0 + Self.span(of: $1) })
    }
    if !rowKeys.isEmpty {
      columnCount = max(columnCount, 1)
    }

    var drafts: [CellDraft] = []
    var columnAlignments = [HorizontalAlignment?](repeating: nil, count: columnCount)
    for (rowIndex, key) in rowKeys.enumerated() {
      guard let draft = rowsByKey[key] else { continue }
      let isStandalone = key.isStandalone
      var column = 0
      for subview in draft.cells {
        let span = isStandalone ? columnCount : Self.span(of: subview)
        // A cell on its own has no single column to align.
        if !isStandalone, let guide = subview[GridColumnAlignmentKey.self] {
          columnAlignments[column] = guide
        }
        let unsizedAxes = subview[GridCellUnsizedAxesKey.self]
        drafts.append(
          CellDraft(
            subview: subview,
            row: rowIndex,
            column: column,
            span: span,
            isWidthUnsized: unsizedAxes.contains(.horizontal),
            isHeightUnsized: unsizedAxes.contains(.vertical)))
        column += span
      }
    }

    // Column widths: the widest cell alone in a column, then what a wider cell filling several columns adds to each.
    var columnWidths = [Double](repeating: 0, count: columnCount)
    let idealProposal = ProposedViewSize(width: nil, height: nil)
    var idealWidths: [Double] = []
    idealWidths.reserveCapacity(drafts.count)
    for draft in drafts {
      idealWidths.append(max(0, draft.subview.sizeThatFits(idealProposal).width))
    }
    for (index, draft) in drafts.enumerated() where !draft.isSpanning && !draft.isWidthUnsized {
      columnWidths[draft.column] = max(columnWidths[draft.column], idealWidths[index])
    }
    for (index, draft) in drafts.enumerated() where draft.isSpanning && !draft.isWidthUnsized {
      let available = Self.spannedWidth(
        of: draft, columnWidths: columnWidths, spacing: horizontalSpacing)
      guard idealWidths[index] > available else { continue }
      let excessPerColumn = (idealWidths[index] - available) / Double(draft.span)
      for column in draft.column..<(draft.column + draft.span) {
        columnWidths[column] += excessPerColumn
      }
    }

    // Row heights: the tallest cell of a row, measured at the width it is given.
    var rowHeights = [Double](repeating: 0, count: rowKeys.count)
    for draft in drafts where !draft.isHeightUnsized {
      let width = Self.spannedWidth(
        of: draft, columnWidths: columnWidths, spacing: horizontalSpacing)
      let height = draft.subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
      rowHeights[draft.row] = max(rowHeights[draft.row], max(0, height))
    }

    // Positions and the grid's size. A row without cells takes no height and no spacing.
    var columnOrigins = [Double](repeating: 0, count: columnCount)
    var rowOrigins = [Double](repeating: 0, count: rowKeys.count)
    var cursor = 0.0
    for column in 0..<columnCount {
      columnOrigins[column] = cursor
      cursor += columnWidths[column] + horizontalSpacing
    }
    let width = columnCount > 0 ? cursor - horizontalSpacing : 0
    var occupiedRows: Set<Int> = []
    for draft in drafts {
      occupiedRows.insert(draft.row)
    }
    cursor = 0
    for row in 0..<rowKeys.count {
      rowOrigins[row] = cursor
      if occupiedRows.contains(row) {
        cursor += rowHeights[row] + verticalSpacing
      }
    }
    let height = occupiedRows.isEmpty ? 0 : cursor - verticalSpacing

    // Each cell's box and proposal, and the alignment it is placed by.
    var cells: [Cell] = []
    cells.reserveCapacity(drafts.count)
    for draft in drafts {
      let cellWidth = Self.spannedWidth(
        of: draft, columnWidths: columnWidths, spacing: horizontalSpacing)
      // A cell filling several columns has no single column to take an alignment from.
      let horizontalAlignment =
        draft.isSpanning
        ? layout.alignment.horizontal
        : (columnAlignments[draft.column] ?? layout.alignment.horizontal)
      let verticalAlignment = rowsByKey[rowKeys[draft.row]]?.alignment ?? layout.alignment.vertical
      let frame = Rect(
        x: columnOrigins[draft.column],
        y: rowOrigins[draft.row],
        width: max(0, cellWidth),
        height: rowHeights[draft.row])
      cells.append(
        Cell(
          subview: draft.subview,
          horizontalAlignment: horizontalAlignment,
          verticalAlignment: verticalAlignment,
          frame: frame,
          proposal: ProposedViewSize(width: frame.width, height: frame.height)))
    }

    self.size = Size(width: max(0, width), height: max(0, height))
    self.cells = cells
  }

  /// The width a cell fills: its columns' widths and the spacing between them.
  private static func spannedWidth(of draft: CellDraft, columnWidths: [Double], spacing: Double)
    -> Double
  {
    let end = min(columnWidths.count, draft.column + draft.span)
    guard end > draft.column else { return 0 }
    let columns = columnWidths[draft.column..<end].reduce(0, +)
    return columns + spacing * Double(end - draft.column - 1)
  }
}
