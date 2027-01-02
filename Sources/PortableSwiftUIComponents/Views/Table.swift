public import PortableSwiftUI

// MARK: - Sorting

/// The direction a `KeyPathComparator` sorts in: `.forward` puts the least value first, `.reverse` the greatest.
public enum SortOrder: Hashable, Sendable {
  case forward
  case reverse
}

/// How a `Table` sorts its rows by one property: a key path to a `Comparable` property of `Compared`, and the order.
/// `compare(_:_:)` says whether one value comes before another, and `sorted(_:)` and `sorted(using:)` sort by it.
///
/// A property of an optional type is sorted as a column of a `Table` sorts it: `nil` comes before every value in
/// `.forward` order, so after them in `.reverse`. Two comparators are equal when their key paths and orders are.
public struct KeyPathComparator<Compared>: Hashable, Sendable {
  /// The key path in a box of `Sendable`: a `KeyPath` is `Sendable`, but `AnyKeyPath`, which the comparator is told
  /// by once the type of its value is erased, is not marked so by the standard library, so the box is what crosses to
  /// another actor, and comes back out as an `AnyKeyPath` to be compared.
  private let boxedKeyPath: any Sendable
  private let isLess: @Sendable (Compared, Compared) -> Bool
  public var order: SortOrder

  /// Creates a comparator sorting by the `Comparable` property `keyPath` reads, in `order`.
  public init<Value: Comparable & Sendable>(
    _ keyPath: any KeyPath<Compared, Value> & Sendable,
    order: SortOrder = .forward
  ) {
    self.boxedKeyPath = keyPath
    self.isLess = { $0[keyPath: keyPath] < $1[keyPath: keyPath] }
    self.order = order
  }

  /// Creates a comparator sorting by the optional `Comparable` property `keyPath` reads, in `order`, with `nil`
  /// before every value in `.forward` order.
  public init<Value: Comparable & Sendable>(
    _ keyPath: any KeyPath<Compared, Value?> & Sendable,
    order: SortOrder = .forward
  ) {
    self.boxedKeyPath = keyPath
    self.isLess = { lhs, rhs in
      switch (lhs[keyPath: keyPath], rhs[keyPath: keyPath]) {
      case (nil, nil): return false
      case (nil, _): return true
      case (_, nil): return false
      case (let lhsValue?, let rhsValue?): return lhsValue < rhsValue
      }
    }
    self.order = order
  }

  /// The property compared by, with the type of its value erased.
  var anyKeyPath: AnyKeyPath? {
    boxedKeyPath as? AnyKeyPath
  }

  /// Whether `lhs` comes before `rhs` under this comparator: the lesser one first in `.forward` order, the greater
  /// one first in `.reverse` order.
  public func compare(_ lhs: Compared, _ rhs: Compared) -> Bool {
    order == .forward ? isLess(lhs, rhs) : isLess(rhs, lhs)
  }

  /// `sequence` sorted by this comparator.
  public func sorted(_ sequence: [Compared]) -> [Compared] {
    sequence.sorted { compare($0, $1) }
  }

  /// This comparator sorting by the same property in `order`.
  func reordered(_ order: SortOrder) -> KeyPathComparator<Compared> {
    var comparator = self
    comparator.order = order
    return comparator
  }

  public static func == (
    lhs: KeyPathComparator<Compared>, rhs: KeyPathComparator<Compared>
  ) -> Bool {
    lhs.anyKeyPath == rhs.anyKeyPath && lhs.order == rhs.order
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(anyKeyPath)
    hasher.combine(order)
  }
}

extension Sequence {
  /// The elements sorted by `comparators`: the first comparator whose `compare(_:_:)` or its reverse decides two
  /// elements orders them, and elements no comparator tells apart stay in the order `sorted(by:)` leaves them.
  public func sorted(using comparators: [KeyPathComparator<Element>]) -> [Element] {
    sorted { lhs, rhs in
      for comparator in comparators {
        if comparator.compare(lhs, rhs) { return true }
        if comparator.compare(rhs, lhs) { return false }
      }
      return false
    }
  }
}

// MARK: - Columns

/// How wide a column of a `Table` is. A `.fixed` column is always that wide. A `.range` column starts at `ideal`, or
/// at `min` where there is no ideal, and takes a share of the width the other columns leave, never below `min` and
/// never above `max`; a `nil` `min` is 0 and a `max` that is `nil` or `.infinity` is unlimited. A column that sets no width is a `.range`
/// with nothing set, starting at 0.
public enum TableColumnWidth: Hashable, Sendable {
  case fixed(Double)
  case range(min: Double?, ideal: Double?, max: Double?)
}

extension TableColumnWidth {
  /// The narrowest the column can be.
  var minimum: Double {
    switch self {
    case .fixed(let width): return Self.checked(width)
    case .range(let min, _, _): return Self.checked(min ?? 0)
    }
  }

  /// The widest the column can be; `.infinity` where unlimited.
  var maximum: Double {
    switch self {
    case .fixed(let width): return Self.checked(width)
    case .range(_, _, let max): return Self.checkedMaximum(max)
    }
  }

  /// The width the column has before any width left over is shared out: its fixed width, else its ideal held to
  /// `[min, max]`, else its minimum.
  var startingWidth: Double {
    switch self {
    case .fixed(let width):
      return Self.checked(width)
    case .range(let min, let ideal, let max):
      let lower = Self.checked(min ?? 0)
      let upper = Self.checkedMaximum(max)
      let start = Self.checked(ideal ?? lower)
      return Swift.min(upper, Swift.max(lower, start))
    }
  }

  /// The maximum of a `.range`: `.infinity`, unlimited, where `max` is `nil` or `.infinity`, else `checked(max)`.
  private static func checkedMaximum(_ max: Double?) -> Double {
    guard let max, max != .infinity else { return .infinity }
    return checked(max)
  }

  /// `width` as a width of a column, which is finite and not negative, or the program ends saying so.
  private static func checked(_ width: Double) -> Double {
    guard width.isFinite, width >= 0 else {
      fatalError(
        "PortableSwiftUIComponents: a TableColumnWidth takes widths that are finite and not negative; found "
          + "\(width). Pass a fixed width, a min, an ideal and a max of 0 or more.")
    }
    return width
  }

  /// The widths of the columns `widths` describes once laid out across `totalWidth`: each at its starting width, then
  /// the width left over shared equally among the columns that can still grow, each held to its maximum, until none is
  /// left or none can grow; where the starting widths exceed `totalWidth`, the excess taken equally from the columns
  /// that can still shrink, each held to its minimum, until it is used up or none can shrink. A column is never below
  /// its minimum, so where the minimums exceed `totalWidth` the columns together are wider than the table.
  ///
  /// A round gives every column that can still grow the same share, and stops at the maximum of a column that would
  /// grow past it: that column takes its maximum, and what is left is shared out again among the others, so that a
  /// share is added to a starting width once and not bit by bit.
  static func resolve(_ widths: [TableColumnWidth], totalWidth: Double) -> [Double] {
    let total = totalWidth.isFinite ? max(0, totalWidth) : 0
    for width in widths {
      guard width.minimum <= width.maximum else {
        fatalError(
          "PortableSwiftUIComponents: a TableColumnWidth.range has min \(width.minimum) and max \(width.maximum), "
            + "which no width fits; pass a min that is not greater than max.")
      }
    }
    var resolved = widths.map(\.startingWidth)

    while true {
      let leftover = total - resolved.reduce(0, +)
      guard leftover > 0 else { break }
      let growing = widths.indices.filter { resolved[$0] < widths[$0].maximum }
      guard !growing.isEmpty else { break }
      let share = leftover / Double(growing.count)
      let capping = growing.filter { widths[$0].maximum - resolved[$0] < share }
      guard !capping.isEmpty else {
        for index in growing {
          resolved[index] += share
        }
        break
      }
      for index in capping {
        resolved[index] = widths[index].maximum
      }
    }

    while true {
      let excess = resolved.reduce(0, +) - total
      guard excess > 0 else { break }
      let shrinking = widths.indices.filter { resolved[$0] > widths[$0].minimum }
      guard !shrinking.isEmpty else { break }
      let share = excess / Double(shrinking.count)
      let flooring = shrinking.filter { resolved[$0] - widths[$0].minimum < share }
      guard !flooring.isEmpty else {
        for index in shrinking {
          resolved[index] -= share
        }
        break
      }
      for index in flooring {
        resolved[index] = widths[index].minimum
      }
    }
    return resolved
  }
}

/// One column of a `Table` of rows of `RowValue`: a title for its header, the view each of its cells shows, and how
/// wide it is.
///
/// A column made with `value:` shows the property's string in each cell and is sortable by it: clicking its header
/// sorts the table by that property, or by the `Comparable` property `sortUsing:` names instead. A column made with a
/// `content:` closure shows what it builds for a row, a view of any type, and is sortable only where `sortUsing:`
/// names the property to sort by. The width is
/// `.range(min: nil, ideal: nil, max: nil)`, sharing what the other columns leave, until `width(_:)` or
/// `width(min:ideal:max:)` sets it.
///
/// The columns of a table are erased into `[AnyTableColumn]`, which holds each cell's view as an `AnyView`: a cell
/// keeps its `@State` across the updates that build a view of the same type, as `AnyView` does.
public struct TableColumn<RowValue, Content: View>: Sendable {
  public var title: String
  public var width: TableColumnWidth
  public let content: @MainActor (RowValue) -> Content
  /// The comparator a click on the header sorts by, or `nil` for a column that is not sortable.
  public let sortComparator: KeyPathComparator<RowValue>?

  /// Creates a column of `title` showing the string `value` reads in each cell, sortable by it.
  public init(_ title: String, value: any KeyPath<RowValue, String> & Sendable)
  where Content == Text {
    self.init(title, value: value, sortUsing: value)
  }

  /// Creates a column of `title` showing the string `value` reads in each cell, sortable by the `Comparable` property
  /// `sortKeyPath` reads.
  public init<SortValue: Comparable & Sendable>(
    _ title: String,
    value: any KeyPath<RowValue, String> & Sendable,
    sortUsing sortKeyPath: any KeyPath<RowValue, SortValue> & Sendable
  ) where Content == Text {
    self.title = title
    self.width = .range(min: nil, ideal: nil, max: nil)
    self.content = { Text($0[keyPath: value]) }
    self.sortComparator = KeyPathComparator(sortKeyPath)
  }

  /// Creates a column of `title` showing the string `value` reads in each cell, sortable by the optional `Comparable`
  /// property `sortKeyPath` reads.
  public init<SortValue: Comparable & Sendable>(
    _ title: String,
    value: any KeyPath<RowValue, String> & Sendable,
    sortUsing sortKeyPath: any KeyPath<RowValue, SortValue?> & Sendable
  ) where Content == Text {
    self.title = title
    self.width = .range(min: nil, ideal: nil, max: nil)
    self.content = { Text($0[keyPath: value]) }
    self.sortComparator = KeyPathComparator(sortKeyPath)
  }

  /// Creates a column of `title` whose cell for a row is `content(row)`, a view of any type, sortable by the
  /// `Comparable` property `sortKeyPath` reads.
  public init<SortValue: Comparable & Sendable>(
    _ title: String,
    sortUsing sortKeyPath: any KeyPath<RowValue, SortValue> & Sendable,
    @ViewBuilder content: @escaping @MainActor (RowValue) -> Content
  ) {
    self.title = title
    self.width = .range(min: nil, ideal: nil, max: nil)
    self.content = content
    self.sortComparator = KeyPathComparator(sortKeyPath)
  }

  /// Creates a column of `title` whose cell for a row is `content(row)`, a view of any type, sortable by the optional
  /// `Comparable` property `sortKeyPath` reads.
  public init<SortValue: Comparable & Sendable>(
    _ title: String,
    sortUsing sortKeyPath: any KeyPath<RowValue, SortValue?> & Sendable,
    @ViewBuilder content: @escaping @MainActor (RowValue) -> Content
  ) {
    self.title = title
    self.width = .range(min: nil, ideal: nil, max: nil)
    self.content = content
    self.sortComparator = KeyPathComparator(sortKeyPath)
  }

  /// Creates a column of `title` whose cell for a row is `content(row)`, a view of any type. It is not sortable.
  public init(
    _ title: String,
    @ViewBuilder content: @escaping @MainActor (RowValue) -> Content
  ) {
    self.title = title
    self.width = .range(min: nil, ideal: nil, max: nil)
    self.content = content
    self.sortComparator = nil
  }

  /// Makes the column `width` wide, always.
  public func width(_ width: Double) -> Self {
    var column = self
    column.width = .fixed(width)
    return column
  }

  /// Makes the column `ideal` wide where the table has the room for it, sharing what the other columns leave, never
  /// below `min` and never above `max`.
  public func width(min: Double? = nil, ideal: Double? = nil, max: Double? = nil) -> Self {
    var column = self
    column.width = .range(min: min, ideal: ideal, max: max)
    return column
  }
}

/// A column of a `Table` of rows of `RowValue` whose content's type is erased: what `TableColumnBuilder` makes of
/// each `TableColumn` of the columns block, and what the table lays out and draws. Its cells are the views the column
/// builds for a row, each held in an `AnyView`.
public struct AnyTableColumn<RowValue>: Sendable {
  public var title: String
  public var width: TableColumnWidth
  /// The comparator a click on the header sorts by, or `nil` for a column that is not sortable.
  public var sortComparator: KeyPathComparator<RowValue>?
  let makeContent: @MainActor (RowValue) -> AnyView

  init<Content: View>(_ column: TableColumn<RowValue, Content>) {
    self.title = column.title
    self.width = column.width
    self.sortComparator = column.sortComparator
    let content = column.content
    self.makeContent = { AnyView(content($0)) }
  }
}

/// Takes the columns of a `Table`, each a `TableColumn` of the table's row type, and makes the array of them the table
/// is built with, in the order written.
@resultBuilder
public struct TableColumnBuilder<RowValue>: Sendable {
  public static func buildExpression<Content: View>(
    _ column: TableColumn<RowValue, Content>
  ) -> AnyTableColumn<RowValue> {
    AnyTableColumn(column)
  }

  public static func buildBlock(
    _ columns: AnyTableColumn<RowValue>...
  ) -> [AnyTableColumn<RowValue>] {
    columns
  }
}

// MARK: - Environment

@MainActor
private struct AlternatingRowBackgroundsKey: EnvironmentKey {
  static let defaultValue: Visibility = .automatic
}

@MainActor
private struct PressedKeyModifiersKey: EnvironmentKey {
  static let defaultValue: PrimitiveKeyModifiers = []
}

extension EnvironmentValues {
  /// Whether a `Table` fills every other of its rows with the alternating row color, as `alternatingRowBackgrounds(_:)`
  /// sets it: `.automatic` and `.visible` do, and `.hidden` leaves every row on the plain row fill.
  public var alternatingRowBackgrounds: Visibility {
    get { self[AlternatingRowBackgroundsKey.self] }
    set { self[AlternatingRowBackgroundsKey.self] = newValue }
  }

  /// The modifier keys held on the keyboard at the pointer event a view is handling, which the host of the surface
  /// writes as they change: `Table` reads it when a row is clicked, and a Command-click or a Shift-click extends the
  /// selection only where it says so. Where nothing writes it, every click is a plain click.
  public var pressedKeyModifiers: PrimitiveKeyModifiers {
    get { self[PressedKeyModifiersKey.self] }
    set { self[PressedKeyModifiersKey.self] = newValue }
  }
}

extension View {
  /// Sets whether a `Table` in this subtree fills every other of its rows with the alternating row color: `.automatic`
  /// and `.visible` do, and `.hidden` leaves every row on the plain row fill. The default is `.automatic`.
  public func alternatingRowBackgrounds(_ visibility: Visibility) -> EnvironmentModifierView<Self> {
    environment(\.alternatingRowBackgrounds, visibility)
  }
}

// MARK: - Metrics

/// The dimensions and colors of a `Table` on macOS 15 Sequoia: a header 28 pt tall, rows 24 pt tall, the colors of
/// AppKit's table there. They are the design's values, not ones measured in the macOS 15 Tart VM.
enum TableMetrics: Sendable {
  static let headerHeight: Double = 28
  static let rowHeight: Double = 24
  /// Rows mounted above and below the viewport, as a `VirtualizedList` mounts with `overscanRows:`.
  static let overscanRows: Int = 2
  /// Between a column's leading edge and its text, and between the text and the column's trailing edge.
  static let cellInset: Double = 6
  /// The size of a header's title: `SequoiaTextRole.subheadline`'s 11 pt.
  static let headerTextRole: SequoiaTextRole = .subheadline
  /// How wide the sort chevron of a header is; it is half as tall, as its legs meet at 45 degrees.
  static let sortChevronWidth: Double = 7
  /// Between a sorted column's title and its chevron.
  static let sortChevronGap: Double = 4
  /// The header's fill: the elevated surface of the theme.
  static func headerFill(_ theme: SequoiaTheme) -> Color {
    theme.colors.surfaceElevated
  }
  /// The fill of a row that is neither selected nor alternating: `SequoiaColors.controlBackground`, white in Light
  /// and #1E1E1E in Dark.
  static func rowFill(_ theme: SequoiaTheme) -> Color {
    theme.colors.controlBackground
  }
  /// The fill of an alternating row: #F4F5F5 in Light; in Dark white at 4.7% over the row fill, blended into one
  /// opaque color.
  static func alternatingFill(_ theme: SequoiaTheme) -> Color {
    theme.colorScheme == .light
      ? sequoiaSRGB(0xF4F5F5) : blendColors(rowFill(theme), .white, t: 0.047)
  }
  /// The color of the hairlines between the columns of the header and under it: #E6E6E6 in Light and #1A1A1A in Dark.
  static func gridColor(_ theme: SequoiaTheme) -> Color {
    theme.colorScheme == .light ? sequoiaSRGB(0xE6E6E6) : sequoiaSRGB(0x1A1A1A)
  }
  /// The fill of a selected row, whose text is drawn in `SequoiaColors.labelOnAccent`: #0064E1 in Light and #0059D1
  /// in Dark.
  static func selectedFill(_ theme: SequoiaTheme) -> Color {
    theme.colorScheme == .light ? sequoiaSRGB(0x0064E1) : sequoiaSRGB(0x0059D1)
  }
}

// MARK: - Layout

/// The layout of one row of a `Table`, its header included: a subview per column, placed side by side from the leading
/// edge, each as wide as `TableColumnWidth.resolve(_:totalWidth:)` makes it at the row's width, its content inset
/// `horizontalInset` from the column's leading edge and centered on the row's middle line. The header's cells take the
/// whole of their columns, inset by nothing, as they draw their titles inset themselves. The row fills the width it is
/// proposed, or is as wide as its columns' starting widths where that is left unspecified, and fills the height it is
/// proposed, or is as tall as its tallest subview.
struct TableColumnsLayout: Layout, Hashable, Sendable {
  var widths: [TableColumnWidth]
  var horizontalInset: Double

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let totalWidth = resolvedTotalWidth(for: proposal)
    let resolved = TableColumnWidth.resolve(widths, totalWidth: totalWidth)
    checkSubviewCount(subviews)
    var contentHeight: Double = 0
    for (index, subview) in subviews.enumerated() {
      contentHeight = max(
        contentHeight,
        subview.sizeThatFits(cellProposal(width: resolved[index], height: proposal.height)).height)
    }
    let height = proposal.height.flatMap { $0.isFinite ? max(0, $0) : nil } ?? contentHeight
    return Size(width: totalWidth, height: height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    checkSubviewCount(subviews)
    let resolved = TableColumnWidth.resolve(widths, totalWidth: max(0, bounds.width))
    let middleY = bounds.y + bounds.height / 2
    var leadingEdge = bounds.x
    for (index, subview) in subviews.enumerated() {
      subview.place(
        at: Point(x: leadingEdge + horizontalInset, y: middleY),
        anchor: .leading,
        proposal: cellProposal(width: resolved[index], height: bounds.height))
      leadingEdge += resolved[index]
    }
  }

  private func resolvedTotalWidth(for proposal: ProposedViewSize) -> Double {
    if let width = proposal.width, width.isFinite {
      return max(0, width)
    }
    return widths.map(\.startingWidth).reduce(0, +)
  }

  private func cellProposal(width: Double, height: Double?) -> ProposedViewSize {
    ProposedViewSize(width: max(0, width - horizontalInset * 2), height: height)
  }

  private func checkSubviewCount(_ subviews: LayoutSubviews) {
    guard subviews.count == widths.count else {
      fatalError(
        "PortableSwiftUIComponents: a Table row lays out one subview per column, and was given \(subviews.count) "
          + "subviews for \(widths.count) columns; this is a fault of the table, not of the code using it."
      )
    }
  }
}

// MARK: - Header

/// The header of one column of a `Table`, drawn in one place: the title in 11 pt in the primary label color, inset
/// `TableMetrics.cellInset` from the column's leading edge and centered by its capital letters; on the primary sorted
/// column, a chevron after the title pointing up for `.forward` and down for `.reverse`; and, between two columns, a
/// 1 pt hairline of the grid color down the trailing edge. A click on the header of a sortable column runs `onSort`;
/// the header of a column that is not sortable, or of a table that has no `sortOrder:` binding, is a text.
@MainActor
struct TableColumnHeader: CustomPrimitiveView {
  var title: String
  var drawsTrailingDivider: Bool
  /// The order the table is sorted by this column, or `nil` when it is not the primary sorted column.
  var sortOrder: SortOrder?
  var onSort: (@MainActor () -> Void)?

  @State private var measurerBox = TextMeasurerBox()

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 0
    return Size(width: width, height: TableMetrics.headerHeight)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    let style = theme.typography.textStyle(
      for: TableMetrics.headerTextRole, color: theme.colors.labelPrimary)
    let metrics = measurerBox.measurer.measureMetrics(title, style: style, proposedWidth: nil)
    let textX = frame.x + TableMetrics.cellInset
    let textY = frame.y + (frame.height + metrics.capHeight) / 2 - metrics.firstBaseline
    let chevronRoom: Double =
      sortOrder == nil ? 0 : TableMetrics.sortChevronGap + TableMetrics.sortChevronWidth
    var ops: [DrawOp] = [
      .text(
        title,
        style,
        at: Point(x: textX, y: textY),
        width: max(0, frame.maxX - TableMetrics.cellInset - chevronRoom - textX))
    ]
    if let sortOrder {
      let halfWidth = TableMetrics.sortChevronWidth / 2
      let afterTitle = textX + metrics.size.width + TableMetrics.sortChevronGap + halfWidth
      let centerX = Swift.min(frame.maxX - TableMetrics.cellInset - halfWidth, afterTitle)
      let height = TableMetrics.sortChevronWidth / 2
      let box = Rect(
        x: centerX - halfWidth, y: frame.y + (frame.height - height) / 2,
        width: TableMetrics.sortChevronWidth, height: height)
      let color = theme.colors.labelSecondary
      let thickness = max(1, TableMetrics.sortChevronWidth / 6)
      ops.append(
        contentsOf: sortOrder == .forward
          ? SequoiaGlyphs.upwardChevron(in: box, color: color, thickness: thickness)
          : SequoiaGlyphs.chevron(
            in: box, direction: .down, color: color, thickness: thickness))
    }
    if drawsTrailingDivider {
      ops.append(
        .fillRect(
          Rect(x: (frame.maxX - 0.5).rounded(), y: frame.y, width: 1, height: frame.height),
          TableMetrics.gridColor(theme)))
    }
    return ops
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: onSort == nil ? .staticText : .button,
      label: title,
      value: sortOrder.map { $0 == .forward ? "forward" : "reverse" },
      bounds: frame,
      actions: onSort == nil ? [] : [.press])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      onSort?()
    }
  }
}

// MARK: - Table

/// A macOS 15 Sequoia table of rows of `Value`: a header 28 pt tall with a titled cell per column, hairlines of the
/// grid color between the columns and under the header, and rows 24 pt tall mounted as a `List` mounts them, so that
/// only the rows in the viewport and `TableMetrics.overscanRows` above and below it are mounted however many rows
/// there are.
///
/// Each row is a row of cells, one per column, each cell inset `TableMetrics.cellInset` from its column's edges and
/// showing the column's content in `SequoiaColors.labelPrimary`. The columns are as wide as
/// `TableColumnWidth.resolve(_:totalWidth:)` makes them across the table's width. A row that is neither selected nor
/// alternating is filled with `TableMetrics.rowFill`, every other row with `TableMetrics.alternatingFill` while
/// `alternatingRowBackgrounds` is not `.hidden`, and a selected row with `TableMetrics.selectedFill`, its text in
/// `SequoiaColors.labelOnAccent`.
///
/// The columns are given by the `columns` block, a `TableColumn` per column. A column made with `value:` or
/// `sortUsing:` is sortable: where the table has a `sortOrder:` binding, a click on its header makes the column the
/// primary sort comparator in `.forward` order, or reverses the order where it already is the primary, keeping the
/// other comparators after it; the header of the primary sorted column shows a chevron. The table does not sort its
/// rows itself: the app sorts `data` by the binding, as `data.sorted(using: sortOrder)`, and builds the table from the
/// sorted rows. A click on the header of a column that is not sortable, or of a table without a `sortOrder:` binding,
/// sorts nothing.
///
/// A click on a row selects it where the table has a `selection:` binding: with `Binding<Value.ID?>` the row becomes
/// the one selected, and a Command-click on the selected row selects none; with `Binding<Set<Value.ID>>` a click
/// selects that row alone, a Command-click adds the row to the selection or takes it out, and a Shift-click adds the
/// rows from the one last clicked to this one. The modifier keys are read from `EnvironmentValues.pressedKeyModifiers`.
///
/// For accessibility the table is a group named "Table"; each column header a button named for its title whose value
/// is "forward" or "reverse" while it is the primary sorted column, else a text; and each row a group named "Row n",
/// `n` its index in `data`, whose value is "selected" while it is selected, with the cells under it. A
/// `ScrollViewProxy.scrollTo` reaches a row by its id where the row is mounted, the first of the rows of an id that
/// repeats.
@MainActor
public struct Table<Value: Identifiable>: View where Value.ID: Sendable {
  public var data: AnyRandomAccessCollection<Value>
  public var columns: [AnyTableColumn<Value>]
  public var singleSelection: Binding<Value.ID?>?
  public var setSelection: Binding<Set<Value.ID>>?
  public var sortOrder: Binding<[KeyPathComparator<Value>]>?

  @Environment(\.self) private var environment
  @Environment(\.alternatingRowBackgrounds) private var alternatingRowBackgrounds
  @Environment(\.pressedKeyModifiers) private var pressedKeyModifiers
  /// The row last clicked without Shift, from which a Shift-click extends the selection: its id, and the index it had,
  /// which tells it from the other rows of that id.
  @State private var anchor: (id: Value.ID, index: Int)? = nil

  /// Creates a table of `data` with the columns of `columns`, selecting nothing.
  public init<Data: RandomAccessCollection>(
    _ data: Data,
    @TableColumnBuilder<Value> columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    self.init(data, singleSelection: nil, setSelection: nil, sortOrder: nil, columns: columns)
  }

  /// Creates a table of `data` with the columns of `columns`, selecting one row through `selection`.
  public init<Data: RandomAccessCollection>(
    _ data: Data,
    selection: Binding<Value.ID?>,
    @TableColumnBuilder<Value> columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    self.init(data, singleSelection: selection, setSelection: nil, sortOrder: nil, columns: columns)
  }

  /// Creates a table of `data` with the columns of `columns`, selecting rows through `selection`.
  public init<Data: RandomAccessCollection>(
    _ data: Data,
    selection: Binding<Set<Value.ID>>,
    @TableColumnBuilder<Value> columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    self.init(data, singleSelection: nil, setSelection: selection, sortOrder: nil, columns: columns)
  }

  /// Creates a table of `data` with the columns of `columns`, selecting one row through `selection` and sorting
  /// through `sortOrder`.
  public init<Data: RandomAccessCollection>(
    _ data: Data,
    selection: Binding<Value.ID?>,
    sortOrder: Binding<[KeyPathComparator<Value>]>,
    @TableColumnBuilder<Value> columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    self.init(
      data, singleSelection: selection, setSelection: nil, sortOrder: sortOrder, columns: columns)
  }

  /// Creates a table of `data` with the columns of `columns`, selecting rows through `selection` and sorting through
  /// `sortOrder`.
  public init<Data: RandomAccessCollection>(
    _ data: Data,
    selection: Binding<Set<Value.ID>>,
    sortOrder: Binding<[KeyPathComparator<Value>]>,
    @TableColumnBuilder<Value> columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    self.init(
      data, singleSelection: nil, setSelection: selection, sortOrder: sortOrder, columns: columns)
  }

  /// Creates a table of `data` with the columns of `columns`, sorting through `sortOrder`.
  public init<Data: RandomAccessCollection>(
    _ data: Data,
    sortOrder: Binding<[KeyPathComparator<Value>]>,
    @TableColumnBuilder<Value> columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    self.init(data, singleSelection: nil, setSelection: nil, sortOrder: sortOrder, columns: columns)
  }

  private init<Data: RandomAccessCollection>(
    _ data: Data,
    singleSelection: Binding<Value.ID?>?,
    setSelection: Binding<Set<Value.ID>>?,
    sortOrder: Binding<[KeyPathComparator<Value>]>?,
    columns: () -> [AnyTableColumn<Value>]
  ) where Data.Element == Value {
    let columns = columns()
    guard !columns.isEmpty else {
      fatalError(
        "PortableSwiftUIComponents: a Table takes at least one column, and its columns block built none; write a "
          + "TableColumn in it, as TableColumn(\"Name\", value: \\.name).")
    }
    self.data = AnyRandomAccessCollection(data)
    self.columns = columns
    self.singleSelection = singleSelection
    self.setSelection = setSelection
    self.sortOrder = sortOrder
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let showsAlternatingRows = alternatingRowBackgrounds != .hidden
    VStack(spacing: 0) {
      header(theme: theme)
      rowList(theme: theme, showsAlternatingRows: showsAlternatingRows)
    }
    .accessibilityRole(.group)
    .accessibilityLabel("Table")
  }

  /// The header bar: a `TableColumnHeader` per column on `TableColumnsLayout`, 28 pt tall, on the header fill with a
  /// hairline of the grid color under it, clipped to its height. Each header takes the whole of its column, so that a
  /// click anywhere in the column's header sorts by it.
  private func header(theme: SequoiaTheme) -> some View {
    LayoutModifierView(
      content: ForEach(0..<columns.count) { index in
        columnHeader(at: index)
      },
      layout: TableColumnsLayout(widths: columns.map(\.width), horizontalInset: 0)
    )
    .frame(height: TableMetrics.headerHeight)
    .background(TableMetrics.headerFill(theme))
    .overlay(alignment: .bottom) {
      TableMetrics.gridColor(theme).frame(height: 1)
    }
    .clipped()
  }

  /// The header of the column at `index`, sorting by the column's comparator when clicked where the column is
  /// sortable and the table has a `sortOrder:` binding.
  private func columnHeader(at index: Int) -> TableColumnHeader {
    let column = columns[index]
    let onSort: (@MainActor () -> Void)?
    if let comparator = column.sortComparator, sortOrder != nil {
      onSort = { self.sort(by: comparator) }
    } else {
      onSort = nil
    }
    return TableColumnHeader(
      title: column.title,
      drawsTrailingDivider: index < columns.count - 1,
      sortOrder: sortedOrder(of: column),
      onSort: onSort)
  }

  /// A row of `data` with its index there, and which of the rows of its id it is.
  private struct IndexedRow {
    struct Key: Hashable, Sendable {
      var id: Value.ID
      var occurrence: Int
    }

    var index: Int
    var key: Key
    var value: Value
  }

  /// The rows of `data` for the list, each made as the list mounts it and none before: a row with its index there, and
  /// with which of the rows of its id it is, counted from the start of `data` as the row is made, a read of the rows
  /// before it that keeps nothing. However many rows there are, a drawing of the table makes the rows it mounts.
  private struct IndexedRows: RandomAccessCollection {
    var data: AnyRandomAccessCollection<Value>
    var startIndex: Int { 0 }
    var endIndex: Int { data.count }

    subscript(position: Int) -> IndexedRow {
      let value = data[data.index(data.startIndex, offsetBy: position)]
      return IndexedRow(
        index: position,
        key: IndexedRow.Key(id: value.id, occurrence: occurrence(of: value.id, before: position)),
        value: value)
    }

    /// How many of the rows before `index` are of `id`.
    private func occurrence(of id: Value.ID, before index: Int) -> Int {
      var count = 0
      for offset in 0..<index where data[data.index(data.startIndex, offsetBy: offset)].id == id {
        count += 1
      }
      return count
    }
  }

  /// The list of the rows, which knows a row by its id with which of the rows of that id it is, so that rows of one id
  /// are each their own row and a row keeps its state across the updates that move it. It is one list whatever the
  /// data, so that an id that comes to repeat, or to repeat no more, from one update to the next leaves the list where
  /// it was scrolled and its rows as they were. Each row's content is identified by its id alone, which
  /// `ScrollViewProxy.scrollTo` finds where the row is mounted: the first of the rows of an id where there are several.
  private func rowList(theme: SequoiaTheme, showsAlternatingRows: Bool) -> some View {
    VirtualizedList(
      IndexedRows(data: data), id: \.key, rowHeight: TableMetrics.rowHeight,
      overscanRows: TableMetrics.overscanRows
    ) { item in
      row(item.value, at: item.index, theme: theme, showsAlternatingRows: showsAlternatingRows)
        .id(item.value.id)
    }
  }

  /// One row: its cells on `TableColumnsLayout`, on the row's fill, clipped to its height, a group named for its
  /// index that selects the row when clicked.
  private func row(
    _ value: Value, at index: Int, theme: SequoiaTheme, showsAlternatingRows: Bool
  ) -> some View {
    let isSelected = isSelected(value.id)
    let fill = rowFill(
      index: index, isSelected: isSelected, theme: theme, showsAlternatingRows: showsAlternatingRows
    )
    return LayoutModifierView(
      content: ForEach(0..<columns.count) { columnIndex in
        columns[columnIndex].makeContent(value)
      },
      layout: TableColumnsLayout(
        widths: columns.map(\.width), horizontalInset: TableMetrics.cellInset)
    )
    .background(fill)
    .clipped()
    .foregroundStyle(isSelected ? theme.colors.labelOnAccent : theme.colors.labelPrimary)
    .accessibilityRole(.group)
    .accessibilityLabel("Row \(index)")
    .accessibilityValue(isSelected ? "selected" : nil)
    .accessibilityActions(hasSelection ? [.press] : [])
    .onTapGesture { select(value, at: index) }
  }

  private var hasSelection: Bool {
    singleSelection != nil || setSelection != nil
  }

  private func rowFill(
    index: Int, isSelected: Bool, theme: SequoiaTheme, showsAlternatingRows: Bool
  ) -> Color {
    if isSelected { return TableMetrics.selectedFill(theme) }
    if showsAlternatingRows && index % 2 == 1 { return TableMetrics.alternatingFill(theme) }
    return TableMetrics.rowFill(theme)
  }

  private func isSelected(_ id: Value.ID) -> Bool {
    if let singleSelection { return singleSelection.wrappedValue == id }
    if let setSelection { return setSelection.wrappedValue.contains(id) }
    return false
  }

  /// The index in `data` of the row whose id is `id`, or `nil` where there is none.
  private func indexOf(_ id: Value.ID) -> Int? {
    guard let found = data.firstIndex(where: { $0.id == id }) else { return nil }
    return data.distance(from: data.startIndex, to: found)
  }

  /// Selects the row at `index` as the modifier keys held say: `Table` describes what each does.
  private func select(_ value: Value, at index: Int) {
    let id = value.id
    if let singleSelection {
      let deselects = pressedKeyModifiers.contains(.command) && singleSelection.wrappedValue == id
      singleSelection.wrappedValue = deselects ? nil : id
      anchor = (id, index)
      return
    }
    guard let setSelection else { return }
    var selection = setSelection.wrappedValue
    if pressedKeyModifiers.contains(.shift), let anchorIndex = anchorIndex(in: selection) {
      let range = Swift.min(anchorIndex, index)...Swift.max(anchorIndex, index)
      for rowIndex in range {
        selection.insert(data[data.index(data.startIndex, offsetBy: rowIndex)].id)
      }
    } else if pressedKeyModifiers.contains(.command) {
      if selection.contains(id) {
        selection.remove(id)
      } else {
        selection.insert(id)
      }
      anchor = (id, index)
    } else {
      selection = [id]
      anchor = (id, index)
    }
    setSelection.wrappedValue = selection
  }

  /// The index a Shift-click extends the selection from: the row last clicked without Shift where it is still in
  /// `data`, else the first selected row.
  private func anchorIndex(in selection: Set<Value.ID>) -> Int? {
    if let anchor {
      // Where the rows have moved since, the first of that id.
      if anchor.index < data.count,
        data[data.index(data.startIndex, offsetBy: anchor.index)].id == anchor.id
      {
        return anchor.index
      }
      if let index = indexOf(anchor.id) { return index }
    }
    for (offset, element) in data.enumerated() where selection.contains(element.id) {
      return offset
    }
    return nil
  }

  /// The order the table is sorted by `column`, or `nil` when the column is not the primary sorted one.
  private func sortedOrder(of column: AnyTableColumn<Value>) -> SortOrder? {
    guard let comparator = column.sortComparator, let first = sortOrder?.wrappedValue.first,
      first.anyKeyPath == comparator.anyKeyPath
    else { return nil }
    return first.order
  }

  /// Makes `comparator` the primary sort comparator in `.forward` order, or reverses it where its property already is
  /// the primary one; the other comparators follow it.
  private func sort(by comparator: KeyPathComparator<Value>) {
    guard let sortOrder else { return }
    var comparators = sortOrder.wrappedValue
    if let first = comparators.first, first.anyKeyPath == comparator.anyKeyPath {
      comparators[0] = first.reordered(first.order == .forward ? .reverse : .forward)
    } else {
      comparators.removeAll { $0.anyKeyPath == comparator.anyKeyPath }
      comparators.insert(comparator, at: 0)
    }
    sortOrder.wrappedValue = comparators
  }
}
