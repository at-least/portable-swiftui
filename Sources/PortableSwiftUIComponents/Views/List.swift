public import PortableSwiftUI

// MARK: - Style

/// How a `List` lays out and draws its rows on the macOS 15 Sequoia desktop, as the `ListStyle` its
/// `listStyle(_:)` sets resolves to there.
public enum ResolvedListStyle: Hashable, Sendable {
  /// The rows in a rounded card of `ListMetrics.cardFill(_:)` inset 10 pt from the list's edges, a hairline of
  /// the separator color between two rows, every other row filled with the alternating row color while
  /// `alternatingRowBackgrounds(_:)` is not `.hidden`, and a selected row in a rounded highlight inset 4 pt from
  /// the card's edges. The card and the alternating rows are the background, which `scrollContentBackground(.hidden)`
  /// leaves out, with the separators and the highlights alone.
  case inset
  /// The rows edge to edge over whatever is behind the list, every other row alternating as in `.inset`, which
  /// is the background `scrollContentBackground(.hidden)` leaves out, and a selected row across the whole width of
  /// its row.
  case plain
  /// The rows on the tinted sidebar surface of `ListMetrics.sidebarFill(_:)`, which fills the list while
  /// `scrollContentBackground(_:)` is not `.hidden`, with no separators and no alternating rows, and a selected row
  /// in a rounded pill inset 5 pt from the row's edges.
  case sidebar
}

/// The built-in look of a `List`, as `listStyle(_:)` sets it for a subtree: a style says how the lists of it
/// lay out and draw their rows.
public protocol ListStyle: Sendable {
  /// How a `List` of this style lays out and draws its rows.
  var resolved: ResolvedListStyle { get }
}

/// The style a `List` takes where none is set: `.automatic`, the inset list of the macOS 15 Sequoia desktop.
public struct DefaultListStyle: ListStyle {
  public init() {}

  public var resolved: ResolvedListStyle { .inset }
}

/// A list whose rows are in a rounded card inset from the list's edges, with a hairline between two rows.
public struct InsetListStyle: ListStyle {
  public init() {}

  public var resolved: ResolvedListStyle { .inset }
}

/// A list whose rows run edge to edge over whatever is behind the list.
public struct PlainListStyle: ListStyle {
  public init() {}

  public var resolved: ResolvedListStyle { .plain }
}

/// A sidebar: rows on the tinted sidebar surface, a selected row in a rounded pill.
public struct SidebarListStyle: ListStyle {
  public init() {}

  public var resolved: ResolvedListStyle { .sidebar }
}

extension ListStyle where Self == DefaultListStyle {
  /// The inset list of the macOS 15 Sequoia desktop.
  public static var automatic: DefaultListStyle { DefaultListStyle() }
}

extension ListStyle where Self == InsetListStyle {
  /// A list whose rows are in a rounded card inset from the list's edges.
  public static var inset: InsetListStyle { InsetListStyle() }
}

extension ListStyle where Self == PlainListStyle {
  /// A list whose rows run edge to edge.
  public static var plain: PlainListStyle { PlainListStyle() }
}

extension ListStyle where Self == SidebarListStyle {
  /// A sidebar.
  public static var sidebar: SidebarListStyle { SidebarListStyle() }
}

// MARK: - Environment

/// What `.badge(_:)` shows at the trailing edge of a row: a count, or a label.
enum ListRowBadge: Hashable, Sendable {
  case count(Int)
  case label(String)

  /// The text the badge shows.
  var text: String {
    switch self {
    case .count(let count): "\(count)"
    case .label(let label): label
    }
  }
}

/// The handler `.contextMenu(forSelectionType:menu:primaryAction:)` sets on a `List`, which its rows read from
/// the environment. The identifiers are the rows' ids in `AnyHashable`; the modifier that made the handler turns
/// them back into its selection type.
struct ListSelectionContextMenu {
  /// The content of the menu for the rows `ids` selects.
  var menu: @MainActor (Set<AnyHashable>) -> any View
  /// What a double-click on a row, or Return on a row with the keyboard focus, runs with `ids`: the rows the selection
  /// holds.
  var primaryAction: (@MainActor (Set<AnyHashable>) -> Void)?
}

@MainActor
private struct ListStyleKey: EnvironmentKey {
  static let defaultValue: ResolvedListStyle = DefaultListStyle().resolved
}

@MainActor
private struct ScrollContentBackgroundKey: EnvironmentKey {
  static let defaultValue: Visibility = .automatic
}

@MainActor
private struct ListRowBadgeKey: EnvironmentKey {
  static let defaultValue: ListRowBadge? = nil
}

@MainActor
private struct ListRowSelectionDisabledKey: EnvironmentKey {
  static let defaultValue = false
}

@MainActor
private struct ListSelectionContextMenuKey: EnvironmentKey {
  static let defaultValue: ListSelectionContextMenu? = nil
}

extension EnvironmentValues {
  /// How the `List` views of this subtree lay out and draw their rows, as the `listStyle(_:)` around them
  /// resolves; `.inset` where none is set.
  public var listStyle: ResolvedListStyle {
    get { self[ListStyleKey.self] }
    set { self[ListStyleKey.self] = newValue }
  }

  /// Whether a `List` in this subtree draws the background of its style, as `scrollContentBackground(_:)`
  /// sets it: `.automatic` and `.visible` draw it, and `.hidden` leaves whatever is behind the list showing through.
  /// The background of a style is what its `ResolvedListStyle` case says: the sidebar surface of `.sidebar`, the
  /// card and the alternating rows of `.inset`, and the alternating rows of `.plain`.
  public var scrollContentBackground: Visibility {
    get { self[ScrollContentBackgroundKey.self] }
    set { self[ScrollContentBackgroundKey.self] = newValue }
  }

  /// The badge `.badge(_:)` sets on a row of a `List`, read from the row's view by value: `nil` draws none.
  var listRowBadge: ListRowBadge? {
    get { self[ListRowBadgeKey.self] }
    set { self[ListRowBadgeKey.self] = newValue }
  }

  /// Whether `.selectionDisabled(_:)` keeps the rows of this subtree of a `List` from being selected: a row
  /// reads it from the modifiers around its own view by value, and from the views around the list by inheritance.
  var listRowSelectionDisabled: Bool {
    get { self[ListRowSelectionDisabledKey.self] }
    set { self[ListRowSelectionDisabledKey.self] = newValue }
  }

  /// The context menu `.contextMenu(forSelectionType:menu:primaryAction:)` sets on the `List` in this subtree,
  /// which its rows read.
  var listSelectionContextMenu: ListSelectionContextMenu? {
    get { self[ListSelectionContextMenuKey.self] }
    set { self[ListSelectionContextMenuKey.self] = newValue }
  }
}

// MARK: - Reading a row by value

/// What the modifiers around a row's view set on the row: its badge, and whether its selection is disabled. They are
/// read through the wrappers a modifier puts around a view, one at a time, through an `AnyView` and through a `Group`
/// or an `if` of one view, until a view that is not one of these: a stack, which holds views of its own, a `Group` or
/// an `if` of several views, a view of the graph or a view with a `body` of its own. The modifier nearest the view
/// wins, as it does in the graph; the `body` of a view of its own is not read, as it may read `@State` and
/// `@Environment` there.
@MainActor
struct ListRowModifiers {
  var badge: ListRowBadge?
  var isSelectionDisabled: Bool

  init(_ row: any View) {
    var values = EnvironmentValues()
    var current = row
    while true {
      if let transforming = current as? any EnvironmentTransformingView {
        transforming.apply(to: &values)
      }
      // A badge or a selection setting inside a stack is that view's, not the row's.
      if current is any ListStackContent { break }
      let children = wrappingChildren(of: current)
      guard children.count == 1 else { break }
      current = children[0]
    }
    badge = values.listRowBadge
    isSelectionDisabled = values.listRowSelectionDisabled
  }
}

// MARK: - Metrics

/// The dimensions and colors of the rows of a `List` on macOS 15 Sequoia: the design's values, not ones
/// measured in the macOS 15 Tart VM.
enum ListMetrics: Sendable {
  /// How tall a row is, in every style.
  static let rowHeight: Double = 24
  /// Rows mounted above and below the viewport, as a `VirtualizedList` mounts with `overscanRows:`.
  static let overscanRows: Int = 2
  /// The corner radius of the card of an `.inset` list, that of a `Section`'s card in a grouped `Form`.
  static let cardCornerRadius: Double = SectionMetrics.cardCornerRadius
  /// The hairline inside the edge of the card, of the separator color.
  static let cardBorderWidth: Double = sequoiaHairlineWidth
  /// The corner radius of the highlight of a selected row in a `.sidebar` or an `.inset` list.
  static let selectionCornerRadius: Double = 5

  /// How far the rows of a list of `style` are inset from the edges of the list.
  static func contentInsets(for style: ResolvedListStyle) -> EdgeInsets {
    switch style {
    case .inset: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
    case .plain, .sidebar: .zero
    }
  }

  /// Between the leading edge of a row of `style` and its content, between the content and a badge, and between a
  /// badge and the trailing edge.
  static func contentInset(for style: ResolvedListStyle) -> Double {
    switch style {
    case .inset, .sidebar: 10
    case .plain: 6
    }
  }

  /// Between each horizontal edge of a row of `style` and the highlight of the row when it is selected.
  static func selectionInset(for style: ResolvedListStyle) -> Double {
    switch style {
    case .inset: 4
    case .sidebar: 5
    case .plain: 0
    }
  }

  /// Whether the rows of `style` are separated by a hairline.
  static func showsSeparators(_ style: ResolvedListStyle) -> Bool {
    style == .inset
  }

  /// Whether every other row of `style` takes the alternating row color while `alternatingRowBackgrounds(_:)` lets
  /// it: a sidebar's rows never alternate.
  static func alternatesRows(_ style: ResolvedListStyle) -> Bool {
    style != .sidebar
  }

  /// The fill of the card of an `.inset` list: that of a `Section`'s card.
  static func cardFill(_ theme: SequoiaTheme) -> Color {
    SectionMetrics.cardFill(in: theme)
  }

  /// The fill of an alternating row: a `Table`'s.
  static func alternatingFill(_ theme: SequoiaTheme) -> Color {
    TableMetrics.alternatingFill(theme)
  }

  /// The surface of a `.sidebar` list: the tint of the sidebar material of `SequoiaMaterialSurface` laid over the
  /// window background, composited into one opaque color. Over a window background the material's blur changes
  /// nothing, so this is what the sidebar column of a `NavigationSplitView` shows; a list placed in such a column
  /// hides its own by `scrollContentBackground(.hidden)`.
  static func sidebarFill(_ theme: SequoiaTheme) -> Color {
    let tint = SequoiaMaterialSurface().style(for: .sidebar, theme: theme).tint
    let base = theme.colors.windowBackground
    let baseShare = base.opacity * (1 - tint.opacity)
    let alpha = tint.opacity + baseShare
    return Color(
      red: (tint.red * tint.opacity + base.red * baseShare) / alpha,
      green: (tint.green * tint.opacity + base.green * baseShare) / alpha,
      blue: (tint.blue * tint.opacity + base.blue * baseShare) / alpha,
      opacity: alpha)
  }

  /// The fill of a selected row while the window does not appear active: a neutral gray, #DCDCDC in Light and
  /// #696969 in Dark, with the row's text in `SequoiaColors.labelPrimary`.
  static func inactiveSelectionFill(_ theme: SequoiaTheme) -> Color {
    theme.colorScheme == .light ? sequoiaSRGB(0xDCDCDC) : sequoiaSRGB(0x696969)
  }

  /// The fill of a selected row: the accent of the theme while the window appears active, with its text in
  /// `SequoiaColors.labelOnAccent`, and `inactiveSelectionFill(_:)` otherwise.
  static func selectionFill(_ theme: SequoiaTheme, appearsActive: Bool) -> Color {
    appearsActive ? theme.colors.accent : inactiveSelectionFill(theme)
  }

  /// The color of a row's text: white on the accent of a selected row while the window appears active, and the
  /// primary label color elsewhere.
  static func rowTextColor(_ theme: SequoiaTheme, isSelected: Bool, appearsActive: Bool) -> Color {
    isSelected && appearsActive ? theme.colors.labelOnAccent : theme.colors.labelPrimary
  }

  // MARK: Badge

  /// How tall a badge is, and how wide one narrower than its text and padding.
  static let badgeHeight: Double = 16
  static let badgeMinWidth: Double = 16
  /// Between a badge's text and each of its ends.
  static let badgeHorizontalPadding: Double = 5
  /// The text of a badge: 10 pt medium, `SequoiaTextRole.caption2`.
  static let badgeFontSize: Double = 10
  static let badgeWeight: FontWeight = .medium

  /// The fill of a badge: the pressed control fill over a row that is not selected, and white at 22 % over the
  /// accent of a selected row while the window appears active.
  static func badgeFill(_ theme: SequoiaTheme, isSelected: Bool, appearsActive: Bool) -> Color {
    isSelected && appearsActive
      ? theme.colors.labelOnAccent.opacity(0.22) : theme.colors.controlFillPressed
  }

  /// The color of a badge's text: white on a selected row while the window appears active, and the primary label
  /// color elsewhere.
  static func badgeTextColor(_ theme: SequoiaTheme, isSelected: Bool, appearsActive: Bool) -> Color
  {
    isSelected && appearsActive ? theme.colors.labelOnAccent : theme.colors.labelPrimary
  }
}

// MARK: - Modifiers

extension View {
  /// Sets the style of the `List` views of this view's subtree: `.automatic`, `.inset`, `.plain` or
  /// `.sidebar`, which a `List` reads from `EnvironmentValues.listStyle`. A
  /// `VirtualizedList`, which a `List` mounts its rows in, draws none of a style.
  public func listStyle<S: ListStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.listStyle, style.resolved)
  }

  /// Sets whether the `List` views of this view's subtree draw the background of their style, which
  /// `ResolvedListStyle` names for each: the sidebar surface of `.sidebar`, and the card and the alternating rows of
  /// `.inset` and `.plain`. `.automatic` and `.visible` draw it, and `.hidden` leaves whatever is behind the list
  /// showing through, the separators and the selection highlights alone. The default is `.automatic`.
  public func scrollContentBackground(_ visibility: Visibility) -> EnvironmentModifierView<Self> {
    environment(\.scrollContentBackground, visibility)
  }

  /// Shows a badge with `count` at the trailing edge of this row of a `List`: a capsule with the number in
  /// 10 pt medium. A count of 0 shows none, as SwiftUI's does. The badge is read from the modifiers around the
  /// view the list's `rowContent` closure returns, or that a `List { ... }` holds as a row, so it is set on that view or on one of the modifiers around it,
  /// not in the `body` of a view of its own.
  public func badge(_ count: Int) -> EnvironmentModifierView<Self> {
    environment(\.listRowBadge, count == 0 ? nil : .count(count))
  }

  /// Shows a badge with `label` at the trailing edge of this row of a `List`, as `badge(_: Int)` shows a
  /// count; `nil` shows none.
  public func badge(_ label: String?) -> EnvironmentModifierView<Self> {
    environment(\.listRowBadge, label.map(ListRowBadge.label))
  }

  /// Shows a badge with the content of `text` at the trailing edge of this row of a `List`, as
  /// `badge(_: Int)` shows a count; `nil` shows none.
  public func badge(_ text: Text?) -> EnvironmentModifierView<Self> {
    environment(\.listRowBadge, text.map { ListRowBadge.label($0.content) })
  }

  /// Keeps this row of a `List` from being selected, by a click or by the arrow keys, while `isDisabled` is
  /// true: a click on it selects nothing, the arrow keys pass over it, and the range a Shift-click or a Shift-arrow
  /// adds leaves it out. The modifier is read from the modifiers around the view the list's `rowContent` closure
  /// returns, or around a row, a `ForEach` or a `Section` of a `List { ... }`, and one around the list itself holds
  /// for every row in it.
  public func selectionDisabled(_ isDisabled: Bool = true) -> EnvironmentModifierView<Self> {
    environment(\.listRowSelectionDisabled, isDisabled)
  }

  /// Adds a menu to the `List` in this view's subtree that the secondary pointer button opens on a row: the
  /// rows the selection then holds are passed to `menu`, whose `Button`s, `Text`s, `Divider`s and `Section`s become
  /// the entries of the menu, as a `Menu`'s content does. A secondary press on a row that is not selected selects it
  /// first, so the menu is that row's alone; on a selected row it is the whole selection's. `primaryAction`, where
  /// given, runs with the rows the selection holds when a row is double-clicked, its click having selected as a
  /// click does, and when Return is pressed on a row that has the keyboard focus, whatever row has it: where nothing
  /// is selected then, the focused row is selected first, as a click on it does.
  ///
  /// `forSelectionType` names the type of the rows' ids, which `menu` and `primaryAction` are given: the type the
  /// list's `id:` reads, or `Int` for a list of a range, and the selection's type in a `List(selection:) { ... }`. The list needs a `selection:` binding, as a row of a list
  /// without one is never selected; the modifier adds no menu to such a list.
  public func contextMenu<MenuItems: View, SelectionValue: Hashable>(
    forSelectionType: SelectionValue.Type,
    @ViewBuilder menu: @escaping @MainActor (Set<SelectionValue>) -> MenuItems,
    primaryAction: (@MainActor (Set<SelectionValue>) -> Void)? = nil
  ) -> some View {
    modifier(ListSelectionContextMenuModifier(makeMenu: menu, primaryAction: primaryAction))
  }
}

/// The modifier behind `.contextMenu(forSelectionType:menu:primaryAction:)`: the content with the handler on its
/// environment, which the rows of a `List` in it read. The handler hands the rows' ids on as `AnyHashable`
/// and the modifier turns them back into `SelectionValue`, ending the program where the list's rows are identified
/// by another type.
@MainActor
struct ListSelectionContextMenuModifier<MenuItems: View, SelectionValue: Hashable>: ViewModifier {
  var makeMenu: @MainActor (Set<SelectionValue>) -> MenuItems
  var primaryAction: (@MainActor (Set<SelectionValue>) -> Void)?

  func body(content: Content) -> some View {
    let makeMenu = self.makeMenu
    let menu: @MainActor (Set<AnyHashable>) -> any View = { ids in makeMenu(Self.typed(ids)) }
    let primaryAction: (@MainActor (Set<AnyHashable>) -> Void)?
    if let action = self.primaryAction {
      primaryAction = { ids in action(Self.typed(ids)) }
    } else {
      primaryAction = nil
    }
    return content.environment(
      \.listSelectionContextMenu,
      ListSelectionContextMenu(menu: menu, primaryAction: primaryAction))
  }

  /// `ids` as a set of `SelectionValue`, or the program ends naming what was found.
  private static func typed(_ ids: Set<AnyHashable>) -> Set<SelectionValue> {
    Set(
      ids.map { id in
        guard let value = id.base as? SelectionValue else {
          fatalError(
            "PortableSwiftUIComponents: contextMenu(forSelectionType:menu:primaryAction:) was given "
              + "\(SelectionValue.self) as the type of the rows' ids, and the list handed it \(type(of: id.base)); "
              + "pass the selection binding's element type.")
        }
        return value
      })
  }
}

// MARK: - The row's chrome

/// Where the arrow keys move the selection of a `List` from a row.
enum ListRowMove: Hashable, Sendable {
  case down
  case up
  case home
  case end
}

/// The chrome of one row of a `List`, drawn behind the row's content and taking its pointer and keys: the
/// background of the style, which `scrollContentBackground(.hidden)` leaves out, the separator under the row in an
/// `.inset` list, the highlight of the row while it is selected, and a focus ring while it has the keyboard focus.
/// It selects the row through `onSelect`, moves the selection through `onMoveSelection`, and runs `onActivate` on a
/// double-click and on Return. A row that cannot be selected draws no highlight and takes neither.
@MainActor
struct ListRowChrome: CustomPrimitiveView {
  /// The place of the row among the list's rows, from 0.
  var index: Int
  /// The number of rows in the list.
  var rowCount: Int
  var style: ResolvedListStyle
  var isSelected: Bool
  /// Whether the row before this one in the data is selected too, so that the two highlights join.
  var isPreviousSelected: Bool
  /// Whether the row after this one is selected too.
  var isNextSelected: Bool
  /// Whether the row takes the alternating row color, when its style alternates rows.
  var isAlternating: Bool
  /// Whether the background of the style is drawn: the card of an `.inset` list, and the alternating rows of a
  /// `.inset` or a `.plain` one. It is false under `scrollContentBackground(.hidden)`.
  var showsBackground: Bool
  /// Whether a click or a key selects the row: the list has a `selection:` binding and nothing disables the row's.
  var isSelectable: Bool
  var onSelect: @MainActor () -> Void
  /// `extends` is true of an arrow key pressed with Shift, which adds to a selection of several rows.
  var onMoveSelection: @MainActor (_ move: ListRowMove, _ extends: Bool) -> Void
  /// What a double-click on the row, or Return on it, runs; `nil` where the list has no `primaryAction`.
  var onActivate: (@MainActor () -> Void)?

  var isFocusable: Bool { isSelectable }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    var ops: [DrawOp] = rowFillOps(in: frame, theme: theme)
    if ListMetrics.showsSeparators(style), index < rowCount - 1 {
      let inset = ListMetrics.contentInset(for: style)
      ops.append(
        .fillRect(
          Rect(
            x: frame.x + inset, y: frame.maxY - 1, width: max(0, frame.width - inset), height: 1),
          theme.colors.separator))
    }
    if isSelected {
      ops.append(
        contentsOf: selectionOps(in: frame, theme: theme, appearsActive: interaction.appearsActive))
    }
    if interaction.isFocused {
      ops.append(focusRingOp(in: frame, theme: theme))
    }
    return ops
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .group,
      label: "Row \(index)",
      value: isSelected ? "selected" : nil,
      bounds: frame,
      actions: isSelectable ? [.press, .focus] : [])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    guard isSelectable, case .clicked(_, .primary, _, let clickCount) = action else { return }
    onSelect()
    if clickCount >= 2 { onActivate?() }
  }

  func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    guard isSelectable else { return false }
    let extends = modifiers.contains(.shift)
    switch key {
    case .down:
      onMoveSelection(.down, extends)
      return true
    case .up:
      onMoveSelection(.up, extends)
      return true
    case .home:
      onMoveSelection(.home, extends)
      return true
    case .end:
      onMoveSelection(.end, extends)
      return true
    case .enter:
      guard let onActivate else { return false }
      onActivate()
      return true
    default:
      return false
    }
  }

  /// The background behind the row's content, under its separator and highlight: in an `.inset` list the row's part
  /// of the card, its fill and the hairline inside its edges, clipped to the card's rounded shape; in a `.plain`
  /// list the alternating fill of every other row; nothing in a `.sidebar` list, and nothing at all where the
  /// background is hidden.
  private func rowFillOps(in frame: Rect, theme: SequoiaTheme) -> [DrawOp] {
    guard showsBackground else { return [] }
    switch style {
    case .inset:
      // The card in the row's own coordinates: it starts `index` rows above the row and is `rowCount` rows tall.
      let card = Rect(
        x: frame.x,
        y: frame.y - ListMetrics.rowHeight * Double(index),
        width: frame.width,
        height: ListMetrics.rowHeight * Double(rowCount))
      let fill =
        isAlternating ? ListMetrics.alternatingFill(theme) : ListMetrics.cardFill(theme)
      return [
        .save,
        .clip(frame),
        .clipRoundedRect(card, cornerRadius: ListMetrics.cardCornerRadius, continuous: true),
        .fillRect(frame, fill),
        .innerBorder(
          card,
          cornerRadius: ListMetrics.cardCornerRadius,
          continuous: true,
          width: ListMetrics.cardBorderWidth,
          stops: VerticalGradient(theme.colors.separator).stops),
        .restore,
      ]
    case .plain:
      guard isAlternating else { return [] }
      return [.fillRect(frame, ListMetrics.alternatingFill(theme))]
    case .sidebar:
      return []
    }
  }

  /// The highlight of the selected row: the rounded shape of its style, in the accent while the window appears
  /// active and in the neutral gray otherwise, joined with the highlight of a selected row before or after it into
  /// one shape without a corner between them.
  private func selectionOps(in frame: Rect, theme: SequoiaTheme, appearsActive: Bool) -> [DrawOp] {
    let inset = ListMetrics.selectionInset(for: style)
    let highlight = Rect(
      x: frame.x + inset, y: frame.y, width: max(0, frame.width - inset * 2), height: frame.height)
    let fill = ListMetrics.selectionFill(theme, appearsActive: appearsActive)
    guard inset > 0 else { return [.fillRect(frame, fill)] }
    let rowHeight = ListMetrics.rowHeight
    let joined = Rect(
      x: highlight.x,
      y: highlight.y - (isPreviousSelected ? rowHeight : 0),
      width: highlight.width,
      height: highlight.height + (isPreviousSelected ? rowHeight : 0)
        + (isNextSelected ? rowHeight : 0))
    return [
      .save,
      .clip(frame),
      .clipRoundedRect(
        joined, cornerRadius: ListMetrics.selectionCornerRadius, continuous: true),
      .fillRect(highlight, fill),
      .restore,
    ]
  }

  /// The focus ring around the highlight of the row, as a control's ring is drawn around its bezel.
  private func focusRingOp(in frame: Rect, theme: SequoiaTheme) -> DrawOp {
    let inset = ListMetrics.selectionInset(for: style)
    let outset = theme.radii.focusRingOutset
    let ring = Rect(
      x: frame.x + inset - outset,
      y: frame.y - outset,
      width: max(0, frame.width - inset * 2) + outset * 2,
      height: frame.height + outset * 2)
    return .strokeSquircle(
      ring,
      cornerRadius: (inset > 0 ? ListMetrics.selectionCornerRadius : 0) + outset,
      lineWidth: theme.radii.focusRingLineWidth,
      theme.colors.focusRing)
  }
}

// MARK: - The badge

/// The badge of a row of a `List`: a capsule 16 pt tall, as wide as its text and `5` pt at each end or 16 pt,
/// whichever is wider, filled as `ListMetrics.badgeFill(_:)` says and with its text in 10 pt medium, its
/// capital letters centered on the row's middle line. To assistive technology it is the text it shows.
@MainActor
struct ListBadge: CustomPrimitiveView {
  var text: String
  var fill: Color
  var textColor: Color

  static let drawnWithoutMeasurer =
    "PortableSwiftUI: a list badge is drawn with the measurer of its graph, by "
    + "draw(in:environment:interaction:textMeasurer:); the three-argument draw(in:environment:interaction:) and "
    + "accessibility(in:environment:interaction:) are not called on it."

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let textWidth = textMeasurer.measure(text, style: textStyle(environment), proposedWidth: nil)
      .width
    return Size(
      width: max(
        ListMetrics.badgeMinWidth, textWidth + ListMetrics.badgeHorizontalPadding * 2),
      height: ListMetrics.badgeHeight)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    fatalError(Self.drawnWithoutMeasurer)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp] {
    let style = textStyle(environment)
    let metrics = textMeasurer.measureMetrics(text, style: style, proposedWidth: nil)
    return [
      .fillRoundedRect(frame, cornerRadius: frame.height / 2, fill),
      .text(
        text,
        style,
        at: Point(
          x: frame.x + (frame.width - metrics.size.width) / 2,
          y: frame.y + sequoiaVerticallyCenteredTextY(in: frame.height, metrics: metrics)),
        width: frame.width),
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    fatalError(Self.drawnWithoutMeasurer)
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .staticText, label: text, value: nil, bounds: frame)
  }

  private func textStyle(_ environment: EnvironmentValues) -> TextStyle {
    let theme = resolvedSequoiaTheme(in: environment)
    return TextStyle(
      families: theme.typography.families,
      size: ListMetrics.badgeFontSize,
      weight: ListMetrics.badgeWeight,
      color: textColor)
  }
}

// MARK: - The context menu of a row

/// What a row of a `List` with a `.contextMenu(forSelectionType:menu:primaryAction:)` needs of the list to
/// open its menu: to select the row as a click does where it is not selected, the ids the selection holds, and the
/// entries of the menu for a set of them.
@MainActor
struct ListRowMenu {
  var selectIfUnselected: @MainActor () -> Void
  var selectionIDs: @MainActor () -> Set<ListValue>
  var makeMenu: @MainActor (Set<ListValue>) -> [MenuEntry]
}

// MARK: - The row

/// One row of a `List`: the row's `content` from the leading edge, `ListMetrics.contentInset(for:)` in
/// and no nearer than that to what follows; the badge of the row, where it has one, at the trailing edge; and
/// `ListRowChrome` behind them, which takes the pointer and the keys. The text is drawn in
/// `ListMetrics.rowTextColor(_:)`. Where the list has a selection context menu, a secondary press on the row
/// opens it as a popover under the row, as `.contextMenu(menuItems:)` opens one, over the rows the selection holds.
@MainActor
struct ListRow<Content: View>: View {
  var content: Content
  var badge: ListRowBadge?
  var chrome: ListRowChrome
  var menu: ListRowMenu?

  @Environment(\.self) private var environment
  @Environment(\.appearsActive) private var appearsActive
  @State private var isMenuPresented = false
  @State private var menuIDs: Set<ListValue> = []
  @State private var highlightedIndex: Int?

  var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let isSelected = chrome.isSelected
    let inset = ListMetrics.contentInset(for: chrome.style)
    let row = HStack(alignment: .center, spacing: 0) {
      content.padding(.leading, inset)
      Spacer(minLength: inset)
      if let badge {
        ListBadge(
          text: badge.text,
          fill: ListMetrics.badgeFill(
            theme, isSelected: isSelected, appearsActive: appearsActive),
          textColor: ListMetrics.badgeTextColor(
            theme, isSelected: isSelected, appearsActive: appearsActive)
        )
        .padding(.trailing, inset)
      }
    }
    .frame(height: ListMetrics.rowHeight)
    .background { chrome }
    .foregroundStyle(
      ListMetrics.rowTextColor(theme, isSelected: isSelected, appearsActive: appearsActive))
    if let menu {
      row
        .onSecondaryClick { _ in presentMenu(menu) }
        .popover(isPresented: $isMenuPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
          MenuList(
            entries: menu.makeMenu(menuIDs),
            highlightedIndex: $highlightedIndex,
            isPresented: $isMenuPresented)
        }
    } else {
      row
    }
  }

  /// Selects the row as a click does where it is not selected, so that the menu is over the rows the selection
  /// holds, and opens the menu.
  private func presentMenu(_ menu: ListRowMenu) {
    menu.selectIfUnselected()
    menuIDs = menu.selectionIDs()
    highlightedIndex = nil
    isMenuPresented = true
  }
}

// MARK: - The values of a list

/// A `Hashable` and `Sendable` value with its type left out: a row's selection value, or a step of a row's identity.
/// Two are equal where their values are equal as `AnyHashable`s.
struct ListValue: Hashable, Sendable {
  let value: any Hashable & Sendable

  init(_ value: any Hashable & Sendable) {
    self.value = value
  }

  static func == (lhs: ListValue, rhs: ListValue) -> Bool {
    AnyHashable(lhs.value) == AnyHashable(rhs.value)
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(AnyHashable(value))
  }
}

/// The `selection:` binding of a list, over `ListValue`s whatever the type of its values.
@MainActor
struct ListSelection {
  /// Whether several rows can be selected at once.
  var isMultiple: Bool
  var contains: @MainActor (ListValue) -> Bool
  var values: @MainActor () -> Set<ListValue>
  /// Writes `values` to the binding: the one value of them, or none, where one row alone can be selected.
  var replace: @MainActor (Set<ListValue>) -> Void

  static func single<Value: Hashable & Sendable>(_ binding: Binding<Value?>) -> ListSelection {
    ListSelection(
      isMultiple: false,
      contains: { value in
        guard let value = value.value as? Value else { return false }
        return binding.wrappedValue == value
      },
      values: { binding.wrappedValue.map { [ListValue($0)] } ?? [] },
      replace: { binding.wrappedValue = $0.first.map { typed($0) } })
  }

  static func multiple<Value: Hashable & Sendable>(_ binding: Binding<Set<Value>>) -> ListSelection
  {
    ListSelection(
      isMultiple: true,
      contains: { value in
        guard let value = value.value as? Value else { return false }
        return binding.wrappedValue.contains(value)
      },
      values: { Set(binding.wrappedValue.map { ListValue($0) }) },
      replace: { binding.wrappedValue = Set($0.map { typed($0) }) })
  }

  /// A value of a row of this list, which was made as a `Value`.
  private static func typed<Value>(_ value: ListValue) -> Value {
    guard let typed = value.value as? Value else {
      fatalError(
        "PortableSwiftUIComponents: a List wrote \(value.value) to its selection of \(Value.self); a row's selection "
          + "value is made of the binding's type.")
    }
    return typed
  }
}

// MARK: - The static content of a list

/// What a row of a `List { ... }` is: a row of its content, or the header or the footer of a `Section` in it.
enum ListRowKind: Hashable, Sendable {
  case row
  case header
  case footer
}

/// The identity of a row of a `List { ... }`: the way to it through the content, by the place of a view among the
/// views beside it and by the id of an element of a `ForEach`.
public struct ListRowKey: Hashable, Sendable {
  var path: [ListValue]
}

/// One row of a `List { ... }`, read from its content.
public struct ListContentRow {
  var key: ListRowKey
  var view: AnyView
  var kind: ListRowKind
  /// What selects the row: its `.tag(_:)`, else the id of the `ForEach` element it is, where that is of the type the
  /// list's `selection:` holds; `nil` for a row that cannot be selected.
  var selectionValue: ListValue?
}

/// A row holds views, which are read and kept on the main actor.
@available(*, unavailable)
extension ListContentRow: Sendable {}

/// The rows of a `List { ... }`, in order. The rows of a `ForEach` whose element is one row are made when asked for,
/// so a list mounts them as it does those of `List(data)`; every other view is held as the list read it.
@MainActor
public struct ListContentRows: @MainActor RandomAccessCollection {
  /// The rows from `start` on: `count` of them, made by `row` from their place among these.
  struct Segment {
    var start: Int
    var count: Int
    var row: @MainActor (Int) -> ListContentRow
  }

  var segments: [Segment] = []
  private(set) public var endIndex = 0
  public var startIndex: Int { 0 }

  public subscript(position: Int) -> ListContentRow {
    var low = 0
    var high = segments.count - 1
    while low < high {
      let middle = (low + high + 1) / 2
      if segments[middle].start <= position { low = middle } else { high = middle - 1 }
    }
    let segment = segments[low]
    return segment.row(position - segment.start)
  }

  mutating func append(count: Int, row: @escaping @MainActor (Int) -> ListContentRow) {
    guard count > 0 else { return }
    segments.append(Segment(start: endIndex, count: count, row: row))
    endIndex += count
  }
}

@available(*, unavailable)
extension ListContentRows: Sendable {}

/// A `Section` seen by a list: its header, its content and its footer. Its `body` is not read, as it reads the form
/// style from its environment in the graph.
@MainActor
private protocol ListSectionContent {
  var listHeader: any View { get }
  var listContent: any View { get }
  var listFooter: any View { get }
}

extension Section: ListSectionContent {
  var listHeader: any View { header }
  var listContent: any View { content }
  var listFooter: any View { footer }
}

/// An `if` with an `else`: which of its two views it shows, so that the rows of each have their own identity.
@MainActor
private protocol ListBranchContent: StructuralContentView {
  var listBranch: Int { get }
}

extension ConditionalView: ListBranchContent {
  var listBranch: Int {
    switch self {
    case .first: 0
    case .second: 1
    }
  }
}

/// A stack, which is a `ContentWrappingView` as the modifier views are, told apart from them; a `Group` is one too, as
/// `GroupOfViews` says.
private protocol ListStackContent {}

extension VStack: ListStackContent {}
extension HStack: ListStackContent {}
extension ZStack: ListStackContent {}
extension LazyVStack: ListStackContent {}
extension LazyHStack: ListStackContent {}
extension LazyVGrid: ListStackContent {}

/// What a view in the content of a list is, looked for through the modifiers around it.
@MainActor
private enum ListContentShape {
  /// One row, which is the view with all its modifiers.
  case row
  case section(any ListSectionContent, modifiers: ListWrappers)
  case forEach(any ForEachRowAccess, modifiers: ListWrappers)
  /// The views of a `TupleView`, a `Group`, an `if` without `else`, or none.
  case several([any View], modifiers: ListWrappers)
  /// The view an `if` with an `else` shows, and which of the two it is.
  case branch(Int, any View, modifiers: ListWrappers)

  struct ListWrappers {
    /// The modifiers that change the environment, the outermost first.
    var environment: [any EnvironmentTransformingView] = []
    /// A modifier that does anything else, which cannot be put around several rows.
    var other: (any View)?
  }

  init(_ view: any View) {
    var wrappers = ListWrappers()
    var current = view
    while true {
      if let section = current as? any ListSectionContent {
        self = .section(section, modifiers: wrappers)
      } else if let forEach = current as? any ForEachRowAccess {
        self = .forEach(forEach, modifiers: wrappers)
      } else if current is EmptyView {
        self = .several([], modifiers: wrappers)
      } else if let conditional = current as? any ListBranchContent,
        let shown = conditional.shownViews.first
      {
        self = .branch(conditional.listBranch, shown, modifiers: wrappers)
      } else if let structural = current as? any StructuralContentView {
        self = .several(structural.shownViews, modifiers: wrappers)
      } else if current is any GroupOfViews {
        self = .several(wrappingChildren(of: current), modifiers: wrappers)
      } else if !(current is any ListStackContent), let child = wrappingChildren(of: current).first
      {
        if let transforming = current as? any EnvironmentTransformingView {
          wrappers.environment.append(transforming)
        } else if !(current is AnyView) {
          wrappers.other = current
        }
        current = child
        continue
      } else {
        self = .row
      }
      return
    }
  }
}

/// Reads the content of a `List { ... }` by value into its rows. No `body` is read: a view of its own is one row.
@MainActor
struct ListContentReader {
  /// The selection value a tag or an element's id stands for, or `nil` where it is of another type than the list
  /// selects.
  var selectionValue: @MainActor (AnyHashable) -> ListValue?
  var rows = ListContentRows()

  /// A reader for a list that selects nothing.
  init() {
    selectionValue = { _ in nil }
  }

  /// A reader for a list that selects values of `Value`.
  init<Value: Hashable & Sendable>(selecting: Value.Type) {
    selectionValue = { tag in
      TaggedOption(tag: tag, title: "").selectionValue(as: Value.self).map { ListValue($0) }
    }
  }

  /// Appends the rows of `view`, found at `path`, under `environment`, the modifiers around it. `elementID` is the id
  /// of the `ForEach` element the view is the whole of, through `if`s.
  mutating func read(
    _ view: any View,
    path: [ListValue],
    kind: ListRowKind = .row,
    environment: [any EnvironmentTransformingView] = [],
    elementID: (any Hashable & Sendable)? = nil
  ) {
    switch ListContentShape(view) {
    case .row:
      let row = Self.row(
        view, path: path, kind: kind, environment: environment, elementID: elementID,
        selectionValue: selectionValue)
      rows.append(count: 1) { _ in row }
    case .section(let section, let modifiers):
      let inner = environment + Self.checked(modifiers)
      read(section.listHeader, path: path + [ListValue(0)], kind: .header, environment: inner)
      read(section.listContent, path: path + [ListValue(1)], kind: kind, environment: inner)
      read(section.listFooter, path: path + [ListValue(2)], kind: .footer, environment: inner)
    case .branch(let branch, let shown, let modifiers):
      read(
        shown, path: path + [ListValue(branch)], kind: kind,
        environment: environment + Self.checked(modifiers), elementID: elementID)
    case .several(let views, let modifiers):
      let inner = environment + Self.checked(modifiers)
      // An `if` without `else` is one view or none and hands the element's id on; several views share no id.
      let isIf = views.count == 1
      for (place, child) in views.enumerated() {
        read(
          child, path: path + [ListValue(place)], kind: kind, environment: inner,
          elementID: isIf ? elementID : nil)
      }
    case .forEach(let forEach, let modifiers):
      read(forEach, path: path, kind: kind, environment: environment + Self.checked(modifiers))
    }
  }

  /// Appends the rows of the elements of `forEach`: one each, made as they are asked for, where the view of the first
  /// is one row with no `AnyView` around it, which its type then says of every element. Else every element is read
  /// now.
  private mutating func read(
    _ forEach: any ForEachRowAccess,
    path: [ListValue],
    kind: ListRowKind,
    environment: [any EnvironmentTransformingView]
  ) {
    let count = forEach.forEachRowCount
    guard count > 0 else { return }
    let first = forEach.forEachRowView(at: 0)
    guard case .row = ListContentShape(first), !Self.isErased(first) else {
      for offset in 0..<count {
        let id = forEach.forEachRowID(at: offset)
        read(
          forEach.forEachRowView(at: offset), path: path + [ListValue(id)], kind: kind,
          environment: environment, elementID: id)
      }
      return
    }
    // The closure holds the selection's reading alone: holding `self` would copy every earlier row into it.
    let selectionValue = self.selectionValue
    rows.append(count: count) { offset in
      let id = forEach.forEachRowID(at: offset)
      return Self.row(
        forEach.forEachRowView(at: offset), path: path + [ListValue(id)], kind: kind,
        environment: environment, elementID: id, selectionValue: selectionValue)
    }
  }

  /// Whether an `AnyView` is `view` or among the modifiers around it.
  private static func isErased(_ view: any View) -> Bool {
    var current = view
    while true {
      if current is AnyView { return true }
      if current is any ListStackContent { return false }
      let children = wrappingChildren(of: current)
      guard children.count == 1 else { return false }
      current = children[0]
    }
  }

  private static func row(
    _ view: any View,
    path: [ListValue],
    kind: ListRowKind,
    environment: [any EnvironmentTransformingView],
    elementID: (any Hashable & Sendable)?,
    selectionValue: @MainActor (AnyHashable) -> ListValue?
  ) -> ListContentRow {
    var shown: any View = view
    if kind != .row {
      // A badge set around a `Section` is its rows', not its header's or footer's.
      shown = ListSectionText(content: viewApplyingEnvironment(of: [], to: view), kind: kind)
        .environment(\.listRowBadge, nil)
    }
    var wrapped = viewApplyingEnvironment(of: environment, to: shown)
    if let elementID { wrapped = viewIdentified(wrapped, by: elementID) }
    let value: ListValue?
    if kind != .row {
      value = nil
    } else if let tag = tag(of: view) {
      value = selectionValue(tag)
    } else {
      value = elementID.flatMap { selectionValue(AnyHashable($0)) }
    }
    return ListContentRow(
      key: ListRowKey(path: path), view: wrapped, kind: kind, selectionValue: value)
  }

  /// The tag of the row `view`, read through the modifiers around it.
  private static func tag(of view: any View) -> AnyHashable? {
    var current = view
    while true {
      if let tagged = current as? any TagValueCarrying { return tagged.carriedTag }
      // A tag inside a stack is that view's, not the row's.
      if current is any ListStackContent { return nil }
      let children = wrappingChildren(of: current)
      guard children.count == 1 else { return nil }
      current = children[0]
    }
  }

  /// The environment modifiers of `wrappers`, or the program ends where another modifier is around several rows.
  private static func checked(
    _ wrappers: ListContentShape.ListWrappers
  ) -> [any EnvironmentTransformingView] {
    if let other = wrappers.other {
      fatalError(
        "PortableSwiftUIComponents: a List takes around a Section, a ForEach, a Group or several rows only modifiers "
          + "that change the environment, as selectionDisabled(_:), badge(_:) and font(_:); found \(type(of: other)). "
          + "Put the modifier on each row's view.")
    }
    return wrappers.environment
  }
}

/// The header or the footer of a `Section` in a list: in the font and color `Section` draws its own in.
@MainActor
struct ListSectionText: View {
  var content: AnyView
  var kind: ListRowKind

  @Environment(\.self) private var environment

  var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let isHeader = kind == .header
    content
      .font(
        Font(
          size: isHeader ? SectionMetrics.headerFontSize : SectionMetrics.footerFontSize,
          weight: isHeader ? SectionMetrics.headerFontWeight : .regular,
          families: theme.typography.families)
      )
      .foregroundStyle(theme.colors.labelSecondary)
  }
}

// MARK: - The list

/// An element of the data of a list with its place in it.
struct ListSlot<Element> {
  var index: Int
  var element: Element
}

/// The data of a list, each element with its place.
struct ListSlots<Data: RandomAccessCollection>: RandomAccessCollection {
  var data: Data
  var startIndex: Int { 0 }
  var endIndex: Int { data.count }

  subscript(position: Int) -> ListSlot<Data.Element> {
    ListSlot(index: position, element: data[data.index(data.startIndex, offsetBy: position)])
  }
}

/// A macOS 15 Sequoia list, of the rows of `data` (`List(data) { ... }`) or of the views of its content
/// (`List { ... }`): it lays its rows out in a `VirtualizedList`, so that only the rows in the viewport and
/// `ListMetrics.overscanRows` above and below it are mounted however many rows there are, and draws around each what
/// its style says. The style comes from the
/// `listStyle(_:)` in its environment, `.automatic` where none is set, and the rows are 24 pt tall in every style:
///
/// - `.automatic` and `.inset`: the rows in a rounded card inset 10 pt from the list's edges, on
///   `ListMetrics.cardFill(_:)` with a hairline of the separator color inside the card's edges and between two
///   rows; every other row takes the alternating row color while `alternatingRowBackgrounds(_:)` is not `.hidden`.
/// - `.plain`: the rows edge to edge over whatever is behind the list, alternating as `.inset` does.
/// - `.sidebar`: the rows on `ListMetrics.sidebarFill(_:)`, which fills the list, with no separators and no
///   alternating rows.
///
/// `scrollContentBackground(.hidden)` leaves the background of the style undrawn: the sidebar surface of `.sidebar`,
/// and the card and the alternating rows of `.inset` and `.plain`, so that the rows draw their separators and their
/// selection highlights alone over whatever is behind the list.
///
/// A click on a row selects it where the list has a `selection:` binding: with `Binding<ID?>` the row becomes the
/// one selected, and a Command-click on the selected row selects none; with `Binding<Set<ID>>` a click selects that
/// row alone, a Command-click adds the row to the selection or takes it out, and a Shift-click adds the rows from the
/// one last clicked to this one that can be selected. The modifier keys are read from
/// `EnvironmentValues.pressedKeyModifiers`. A selected row is filled with the accent of the theme while the window
/// appears active, with its text in `SequoiaColors.labelOnAccent`, and with `ListMetrics.inactiveSelectionFill(_:)`
/// otherwise, with its text in `SequoiaColors.labelPrimary`; where rows selected one after the other are joined,
/// their highlights join too.
/// Down, Up, Home and End move the selection to the next, the previous, the first or the last row that can be
/// selected, from the row with the keyboard focus where it is selected and else from the selection, and replace the
/// selection, or with Shift add to it the rows from the anchor to the row they reach that can be selected, starting
/// from the edge of the selection in the key's direction so that one after another goes on extending it; the list
/// does not scroll after a selection the keys move out of the viewport. A row marked `.selectionDisabled(true)`, in
/// the modifiers around its view or by a modifier around the list, is selected by neither, passed over by the keys
/// and left out of the range a Shift-click or a Shift-arrow adds. A row shows the badge its `.badge(_:)` sets at its
/// trailing edge, one set inside a stack being that view's and not the row's, and the list takes a
/// `.contextMenu(forSelectionType:menu:primaryAction:)`.
///
/// For accessibility the list is a group named "List"; each row a group named "Row n", `n` its place among the rows,
/// whose value is "selected" while it is selected and which can be pressed and focused where it can be selected,
/// with the row's content and its badge under it.
///
/// The content of a `List { ... }` is read by value: each view of a `Group`, a `TupleView` or an `if` and each element
/// of a `ForEach` is a row, and a `Section` is a row for its header, its rows and a row for its footer, the header and
/// the footer never selected and without a badge set around the `Section`. A stack is one row, and so is a view with a
/// `body` of its own, its `body` not read. With `selection:`, a
/// row is selected by its `.tag(_:)`, else by the id of the `ForEach` element it is, where that is of the selection's
/// type, and a row with neither is never selected. A modifier around a `Section`, a `ForEach` or a `Group` changes
/// the environment of each of its rows; one that does anything else ends the program. A `ForEach` whose first element
/// is one row makes its rows as they are mounted; one whose elements are `Section`s, `ForEach`es, several views,
/// `if`s or `AnyView`s is read whole.
@MainActor
public struct List<Data: RandomAccessCollection, ID: Hashable & Sendable, RowContent: View>:
  View
{
  public var data: Data
  public var id: KeyPath<Data.Element, ID>
  /// The `selection:` binding, where the list has one.
  var selection: ListSelection?
  /// The value that selects the row of an element, where it has one.
  let selectionValue: @MainActor (Data.Element) -> ListValue?
  let rowContent: (Data.Element) -> RowContent

  @Environment(\.self) private var environment
  /// The value of the row last clicked without Shift, from which a Shift-click extends the selection.
  @State private var anchor: ListValue?

  /// Creates a list of `data` whose rows are identified by `id`, selecting nothing.
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(
      data, id: id, selection: nil, selectionValue: { _ in nil }, rowContent: rowContent)
  }

  /// Creates a list of `data` whose rows are identified by `id`, selecting one row through `selection`.
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    selection: Binding<ID?>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(
      data, id: id, selection: .single(selection), selectionValue: { ListValue($0[keyPath: id]) },
      rowContent: rowContent)
  }

  /// Creates a list of `data` whose rows are identified by `id`, selecting rows through `selection`.
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    selection: Binding<Set<ID>>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(
      data, id: id, selection: .multiple(selection), selectionValue: { ListValue($0[keyPath: id]) },
      rowContent: rowContent)
  }

  private init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    selection: ListSelection?,
    selectionValue: @escaping @MainActor (Data.Element) -> ListValue?,
    rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.data = data
    self.id = id
    self.selection = selection
    self.selectionValue = selectionValue
    self.rowContent = rowContent
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let style = environment.listStyle
    let showsBackground = environment.scrollContentBackground != .hidden
    let showsAlternatingRows =
      showsBackground && ListMetrics.alternatesRows(style)
      && environment.alternatingRowBackgrounds != .hidden
    let pressedKeyModifiers = environment.pressedKeyModifiers
    let rows = VirtualizedList(
      ListSlots(data: data),
      id: (\ListSlot<Data.Element>.element).appending(path: id),
      rowHeight: ListMetrics.rowHeight,
      contentInsets: ListMetrics.contentInsets(for: style),
      overscanRows: ListMetrics.overscanRows
    ) { slot in
      self.row(
        slot, theme: theme, style: style, showsAlternatingRows: showsAlternatingRows,
        pressedKeyModifiers: pressedKeyModifiers)
    }
    return listBody(rows, showsSidebarSurface: showsBackground && style == .sidebar, theme: theme)
      .accessibilityRole(.group)
      .accessibilityLabel("List")
  }

  /// The rows, on the sidebar surface of a `.sidebar` list whose background is shown.
  @ViewBuilder
  private func listBody<Rows: View>(_ rows: Rows, showsSidebarSurface: Bool, theme: SequoiaTheme)
    -> some View
  {
    if showsSidebarSurface {
      rows.background(ListMetrics.sidebarFill(theme))
    } else {
      rows
    }
  }

  // MARK: Rows

  /// One row: its content as `rowContent` makes it, with the badge and the selection setting the modifiers around
  /// that view carry, on the chrome of its place in the list.
  private func row(
    _ slot: ListSlot<Data.Element>,
    theme: SequoiaTheme,
    style: ResolvedListStyle,
    showsAlternatingRows: Bool,
    pressedKeyModifiers: PrimitiveKeyModifiers
  ) -> some View {
    let index = slot.index
    let content = rowContent(slot.element)
    let modifiers = ListRowModifiers(content)
    let canSelect =
      selection != nil && selectionValue(slot.element) != nil
      && !environment.listRowSelectionDisabled
      && !modifiers.isSelectionDisabled
    let onSelect: @MainActor () -> Void = { select(at: index, with: pressedKeyModifiers) }
    let onMoveSelection: @MainActor (ListRowMove, Bool) -> Void = { move, extends in
      moveSelection(move, extends: extends, from: index)
    }
    let onActivate: (@MainActor () -> Void)?
    if environment.listSelectionContextMenu?.primaryAction == nil {
      onActivate = nil
    } else {
      onActivate = { activate(at: index) }
    }
    let chrome = ListRowChrome(
      index: index,
      rowCount: data.count,
      style: style,
      isSelected: isSelected(at: index),
      isPreviousSelected: index > 0 && isSelected(at: index - 1),
      isNextSelected: index + 1 < data.count && isSelected(at: index + 1),
      isAlternating: showsAlternatingRows && index % 2 == 1,
      showsBackground: environment.scrollContentBackground != .hidden,
      isSelectable: canSelect,
      onSelect: onSelect,
      onMoveSelection: onMoveSelection,
      onActivate: onActivate)
    var menu: ListRowMenu? = nil
    if canSelect, environment.listSelectionContextMenu != nil {
      let selectIfUnselected: @MainActor () -> Void = { self.selectIfUnselected(at: index) }
      let selectionIDs: @MainActor () -> Set<ListValue> = { self.selection?.values() ?? [] }
      let makeMenu: @MainActor (Set<ListValue>) -> [MenuEntry] = { ids in self.menuEntries(for: ids)
      }
      menu = ListRowMenu(
        selectIfUnselected: selectIfUnselected, selectionIDs: selectionIDs, makeMenu: makeMenu)
    }
    return ListRow(content: content, badge: modifiers.badge, chrome: chrome, menu: menu)
  }

  // MARK: Selection

  private func element(at index: Int) -> Data.Element {
    data[data.index(data.startIndex, offsetBy: index)]
  }

  /// The selection value of the row at `index`.
  private func value(at index: Int) -> ListValue? {
    selectionValue(element(at: index))
  }

  private func isSelected(at index: Int) -> Bool {
    guard let selection, let value = value(at: index) else { return false }
    return selection.contains(value)
  }

  /// The index of the first row `value` selects, or `nil` where there is none: a search from the first row.
  private func index(of value: ListValue) -> Int? {
    var index = 0
    for element in data {
      if selectionValue(element) == value { return index }
      index += 1
    }
    return nil
  }

  /// Whether the row at `index` can be selected: it has a selection value, and no modifier around the list or around
  /// its own view disables it.
  private func isSelectable(at index: Int) -> Bool {
    let element = element(at: index)
    return selectionValue(element) != nil && !environment.listRowSelectionDisabled
      && !ListRowModifiers(rowContent(element)).isSelectionDisabled
  }

  /// Selects the row at `index` as the modifier keys held say: `List` describes what each does.
  private func select(at index: Int, with pressedKeyModifiers: PrimitiveKeyModifiers) {
    guard let selection, let value = value(at: index) else { return }
    if !selection.isMultiple {
      let deselects = pressedKeyModifiers.contains(.command) && selection.contains(value)
      selection.replace(deselects ? [] : [value])
      anchor = value
      return
    }
    var values = selection.values()
    if pressedKeyModifiers.contains(.shift), let from = anchorIndex(in: values) {
      insert(into: &values, from: from, to: index)
    } else if pressedKeyModifiers.contains(.command) {
      if values.contains(value) {
        values.remove(value)
      } else {
        values.insert(value)
      }
      anchor = value
    } else {
      values = [value]
      anchor = value
    }
    selection.replace(values)
  }

  /// Adds to `values` those of the rows from one index to the other that can be selected: a row whose selection is
  /// disabled is left out, as the arrow keys pass over it.
  private func insert(into values: inout Set<ListValue>, from: Int, to: Int) {
    for rowIndex in Swift.min(from, to)...Swift.max(from, to) {
      guard isSelectable(at: rowIndex), let value = value(at: rowIndex) else { continue }
      values.insert(value)
    }
  }

  /// Selects the row at `index` as a plain click does, where it is not selected already.
  private func selectIfUnselected(at index: Int) {
    guard !isSelected(at: index) else { return }
    select(at: index, with: [])
  }

  /// The index a Shift-click extends the selection from: the row last clicked without Shift where it is still in
  /// `data`, else the first selected row.
  private func anchorIndex(in values: Set<ListValue>) -> Int? {
    if let anchor, let index = index(of: anchor) {
      return index
    }
    var index = 0
    for element in data {
      if let value = selectionValue(element), values.contains(value) { return index }
      index += 1
    }
    return nil
  }

  /// Moves the selection by the arrow key `move` pressed on the row at `focusedIndex`, which has the keyboard focus:
  /// from that row where it is selected, else from the selection, to the next row that can be selected in the key's
  /// direction, or to the first or the last of them by Home and End; where nothing is selected the keys start from
  /// the first row. The selection becomes that row, or takes it and the rows from the anchor to it that can be
  /// selected where `extends` and the list selects several. Where `extends`, Down and Up start from the edge of the
  /// selection in the key's direction and not from the focused row, so that one Shift-arrow after another goes on
  /// from where the one before ended, the focus staying on its row.
  private func moveSelection(_ move: ListRowMove, extends: Bool, from focusedIndex: Int) {
    guard let selection else { return }
    // Down and End go toward the end of the data, Up and Home toward its start.
    let towardEnd: Bool
    switch move {
    case .down, .end: towardEnd = true
    case .up, .home: towardEnd = false
    }
    // Home and End start from nothing, wherever the focus and the selection are. Down and Up start from the focused
    // row where it is selected, else from the selection: the row of a selection of one, the last selected row of a
    // selection of several going toward the end and the first one going toward the start. With Shift they start from
    // the selection always: the focused row stays where it is while the selection grows from it, and a Shift-arrow
    // that started from the focused row would go on reaching the row the one before did.
    let start: Int?
    if move == .home || move == .end {
      start = nil
    } else if isSelected(at: focusedIndex), !extends {
      start = focusedIndex
    } else if !selection.isMultiple {
      start = selection.values().first.flatMap { index(of: $0) }
    } else {
      // The last selected row toward the end of the data, and the first one toward its start.
      let values = selection.values()
      var found: Int?
      for (index, element) in data.enumerated() {
        guard let value = selectionValue(element), values.contains(value) else { continue }
        if towardEnd { found = index } else if found == nil { found = index }
      }
      start = found
    }
    let target: Int?
    if let start {
      target = selectableIndex(after: start, towardEnd: towardEnd)
    } else {
      // Home, and Down with nothing selected, take the first row that can be selected; End, and Up with nothing
      // selected, the last one.
      target = selectableIndex(fromStart: move == .home || move == .down)
    }
    guard let target, let targetValue = value(at: target) else { return }
    if !selection.isMultiple {
      selection.replace([targetValue])
      anchor = targetValue
      return
    }
    var values = selection.values()
    if extends, let from = anchorIndex(in: values) {
      insert(into: &values, from: from, to: target)
    } else {
      values = [targetValue]
      anchor = targetValue
    }
    selection.replace(values)
  }

  /// The first row that can be selected after `index`, or the last one before it, or `nil` where there is none.
  private func selectableIndex(after index: Int, towardEnd: Bool) -> Int? {
    var index = index + (towardEnd ? 1 : -1)
    while index >= 0 && index < data.count {
      if isSelectable(at: index) { return index }
      index += towardEnd ? 1 : -1
    }
    return nil
  }

  /// The first row that can be selected from the start of the data, or from its end, or `nil` where there is none.
  private func selectableIndex(fromStart: Bool) -> Int? {
    selectableIndex(after: fromStart ? -1 : data.count, towardEnd: fromStart)
  }

  // MARK: Context menu

  /// The entries of the list's context menu for the rows `ids`.
  private func menuEntries(for ids: Set<ListValue>) -> [MenuEntry] {
    guard let contextMenu = environment.listSelectionContextMenu else { return [] }
    return MenuContentReader.entries(of: contextMenu.menu(Set(ids.map { AnyHashable($0.value) })))
  }

  /// Runs the list's `primaryAction` with the rows the selection holds, after a double-click on the row at `index`,
  /// whose click has selected as a click does, or after Return where that row has the keyboard focus. Return acts on
  /// what is highlighted and not on the focused row, which the arrow keys leave as they move the selection; where
  /// nothing is selected then, the row is selected first as a plain click selects it, so that there is a row for the
  /// action to run on.
  private func activate(at index: Int) {
    guard let primaryAction = environment.listSelectionContextMenu?.primaryAction else { return }
    if (selection?.values() ?? []).isEmpty {
      selectIfUnselected(at: index)
    }
    primaryAction(Set((selection?.values() ?? []).map { AnyHashable($0.value) }))
  }
}

extension List where Data.Element: Identifiable, Data.Element.ID == ID {
  /// Creates a list of the identifiable rows of `data`, selecting nothing.
  public init(
    _ data: Data,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(data, id: \.id, rowContent: rowContent)
  }

  /// Creates a list of the identifiable rows of `data`, selecting one row through `selection`.
  public init(
    _ data: Data,
    selection: Binding<ID?>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(data, id: \.id, selection: selection, rowContent: rowContent)
  }

  /// Creates a list of the identifiable rows of `data`, selecting rows through `selection`.
  public init(
    _ data: Data,
    selection: Binding<Set<ID>>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(data, id: \.id, selection: selection, rowContent: rowContent)
  }
}

extension List where Data == Range<Int>, ID == Int {
  /// Creates a list of the numbers of `data`, selecting nothing.
  public init(
    _ data: Range<Int>,
    @ViewBuilder rowContent: @escaping (Int) -> RowContent
  ) {
    self.init(data, id: \.self, rowContent: rowContent)
  }

  /// Creates a list of the numbers of `data`, selecting one row through `selection`.
  public init(
    _ data: Range<Int>,
    selection: Binding<Int?>,
    @ViewBuilder rowContent: @escaping (Int) -> RowContent
  ) {
    self.init(data, id: \.self, selection: selection, rowContent: rowContent)
  }

  /// Creates a list of the numbers of `data`, selecting rows through `selection`.
  public init(
    _ data: Range<Int>,
    selection: Binding<Set<Int>>,
    @ViewBuilder rowContent: @escaping (Int) -> RowContent
  ) {
    self.init(data, id: \.self, selection: selection, rowContent: rowContent)
  }
}

extension List where Data == ListContentRows, ID == ListRowKey, RowContent == AnyView {
  /// Creates a list of the views of `content`, selecting nothing.
  public init<Content: View>(@ViewBuilder content: () -> Content) {
    self.init(reading: content(), by: ListContentReader(), selection: nil)
  }

  /// Creates a list of the views of `content`, selecting one row through `selection`.
  public init<SelectionValue: Hashable & Sendable, Content: View>(
    selection: Binding<SelectionValue?>,
    @ViewBuilder content: () -> Content
  ) {
    self.init(
      reading: content(), by: ListContentReader(selecting: SelectionValue.self),
      selection: .single(selection))
  }

  /// Creates a list of the views of `content`, selecting rows through `selection`.
  public init<SelectionValue: Hashable & Sendable, Content: View>(
    selection: Binding<Set<SelectionValue>>,
    @ViewBuilder content: () -> Content
  ) {
    self.init(
      reading: content(), by: ListContentReader(selecting: SelectionValue.self),
      selection: .multiple(selection))
  }

  private init(reading content: any View, by reader: ListContentReader, selection: ListSelection?) {
    var reader = reader
    reader.read(content, path: [])
    self.init(
      reader.rows, id: \.key, selection: selection, selectionValue: { $0.selectionValue },
      rowContent: { $0.view })
  }
}
