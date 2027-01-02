public import PortableSwiftUI

// MARK: - Style

/// How a `StyledList` lays out and draws its rows on the macOS 15 Sequoia desktop, as the `ListStyle` its
/// `listStyle(_:)` sets resolves to there.
public enum ResolvedListStyle: Hashable, Sendable {
  /// The rows in a rounded card of `StyledListMetrics.cardFill(_:)` inset 10 pt from the list's edges, a hairline of
  /// the separator color between two rows, every other row filled with the alternating row color while
  /// `alternatingRowBackgrounds(_:)` is not `.hidden`, and a selected row in a rounded highlight inset 4 pt from
  /// the card's edges. The card and the alternating rows are the background, which `scrollContentBackground(.hidden)`
  /// leaves out, with the separators and the highlights alone.
  case inset
  /// The rows edge to edge over whatever is behind the list, every other row alternating as in `.inset`, which
  /// is the background `scrollContentBackground(.hidden)` leaves out, and a selected row across the whole width of
  /// its row.
  case plain
  /// The rows on the tinted sidebar surface of `StyledListMetrics.sidebarFill(_:)`, which fills the list while
  /// `scrollContentBackground(_:)` is not `.hidden`, with no separators and no alternating rows, and a selected row
  /// in a rounded pill inset 5 pt from the row's edges.
  case sidebar
}

/// The built-in look of a `StyledList`, as `listStyle(_:)` sets it for a subtree: a style says how the lists of it
/// lay out and draw their rows.
public protocol ListStyle: Sendable {
  /// How a `StyledList` of this style lays out and draws its rows.
  var resolved: ResolvedListStyle { get }
}

/// The style a `StyledList` takes where none is set: `.automatic`, the inset list of the macOS 15 Sequoia desktop.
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

/// The handler `.contextMenu(forSelectionType:menu:primaryAction:)` sets on a `StyledList`, which its rows read from
/// the environment. The identifiers are the rows' ids in `AnyHashable`; the modifier that made the handler turns
/// them back into its selection type.
struct ListSelectionContextMenu {
  /// The content of the menu for the rows `ids` selects.
  var menu: @MainActor (Set<AnyHashable>) -> any View
  /// What a double-click on a row, or Return on a row with the keyboard focus, runs with `ids`.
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
  /// How the `StyledList` views of this subtree lay out and draw their rows, as the `listStyle(_:)` around them
  /// resolves; `.inset` where none is set.
  public var listStyle: ResolvedListStyle {
    get { self[ListStyleKey.self] }
    set { self[ListStyleKey.self] = newValue }
  }

  /// Whether a `StyledList` in this subtree draws the background of its style, as `scrollContentBackground(_:)`
  /// sets it: `.automatic` and `.visible` draw it, and `.hidden` leaves whatever is behind the list showing through.
  /// The background of a style is what its `ResolvedListStyle` case says: the sidebar surface of `.sidebar`, the
  /// card and the alternating rows of `.inset`, and the alternating rows of `.plain`.
  public var scrollContentBackground: Visibility {
    get { self[ScrollContentBackgroundKey.self] }
    set { self[ScrollContentBackgroundKey.self] = newValue }
  }

  /// The badge `.badge(_:)` sets on a row of a `StyledList`, read from the row's view by value: `nil` draws none.
  var listRowBadge: ListRowBadge? {
    get { self[ListRowBadgeKey.self] }
    set { self[ListRowBadgeKey.self] = newValue }
  }

  /// Whether `.selectionDisabled(_:)` keeps the rows of this subtree of a `StyledList` from being selected: a row
  /// reads it from the modifiers around its own view by value, and from the views around the list by inheritance.
  var listRowSelectionDisabled: Bool {
    get { self[ListRowSelectionDisabledKey.self] }
    set { self[ListRowSelectionDisabledKey.self] = newValue }
  }

  /// The context menu `.contextMenu(forSelectionType:menu:primaryAction:)` sets on the `StyledList` in this subtree,
  /// which its rows read.
  var listSelectionContextMenu: ListSelectionContextMenu? {
    get { self[ListSelectionContextMenuKey.self] }
    set { self[ListSelectionContextMenuKey.self] = newValue }
  }
}

// MARK: - Reading a row by value

/// What the modifiers around a row's view set on the row: its badge, and whether its selection is disabled. They are
/// read through the wrappers a modifier puts around a view, one at a time, until a view that is not one: a stack, a
/// `Group`, a view of the graph or a view with a `body` of its own. The modifier nearest the view wins, as it does
/// in the graph; the `body` of a view of its own is not read, as it may read `@State` and `@Environment` there.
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
      let children = wrappingChildren(of: current)
      guard children.count == 1 else { break }
      current = children[0]
    }
    badge = values.listRowBadge
    isSelectionDisabled = values.listRowSelectionDisabled
  }
}

// MARK: - Metrics

/// The dimensions and colors of the rows of a `StyledList` on macOS 15 Sequoia: the design's values, not ones
/// measured in the macOS 15 Tart VM.
enum StyledListMetrics: Sendable {
  /// How tall a row is, in every style.
  static let rowHeight: Double = 24
  /// Rows mounted above and below the viewport, as a `List` mounts with `overscanRows:`.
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
  /// Sets the style of the `StyledList` views of this view's subtree: `.automatic`, `.inset`, `.plain` or
  /// `.sidebar`, which a `StyledList` reads from `EnvironmentValues.listStyle`. The `List` of `PortableSwiftUI` is
  /// the virtualized list a `StyledList` mounts its rows in and draws none of a style.
  public func listStyle<S: ListStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.listStyle, style.resolved)
  }

  /// Sets whether the `StyledList` views of this view's subtree draw the background of their style, which
  /// `ResolvedListStyle` names for each: the sidebar surface of `.sidebar`, and the card and the alternating rows of
  /// `.inset` and `.plain`. `.automatic` and `.visible` draw it, and `.hidden` leaves whatever is behind the list
  /// showing through, the separators and the selection highlights alone. The default is `.automatic`.
  public func scrollContentBackground(_ visibility: Visibility) -> EnvironmentModifierView<Self> {
    environment(\.scrollContentBackground, visibility)
  }

  /// Shows a badge with `count` at the trailing edge of this row of a `StyledList`: a capsule with the number in
  /// 10 pt medium. A count of 0 shows none, as SwiftUI's does. The badge is read from the modifiers around the
  /// view the list's `rowContent` closure returns, so it is set on that view or on one of the modifiers around it,
  /// not in the `body` of a view of its own.
  public func badge(_ count: Int) -> EnvironmentModifierView<Self> {
    environment(\.listRowBadge, count == 0 ? nil : .count(count))
  }

  /// Shows a badge with `label` at the trailing edge of this row of a `StyledList`, as `badge(_: Int)` shows a
  /// count; `nil` shows none.
  public func badge(_ label: String?) -> EnvironmentModifierView<Self> {
    environment(\.listRowBadge, label.map(ListRowBadge.label))
  }

  /// Shows a badge with the content of `text` at the trailing edge of this row of a `StyledList`, as
  /// `badge(_: Int)` shows a count; `nil` shows none.
  public func badge(_ text: Text?) -> EnvironmentModifierView<Self> {
    environment(\.listRowBadge, text.map { ListRowBadge.label($0.content) })
  }

  /// Keeps this row of a `StyledList` from being selected, by a click or by the arrow keys, while `isDisabled` is
  /// true: a click on it selects nothing and the arrow keys pass over it. The modifier is read from the modifiers
  /// around the view the list's `rowContent` closure returns, and one around the list itself holds for every row in
  /// it.
  public func selectionDisabled(_ isDisabled: Bool = true) -> EnvironmentModifierView<Self> {
    environment(\.listRowSelectionDisabled, isDisabled)
  }

  /// Adds a menu to the `StyledList` in this view's subtree that the secondary pointer button opens on a row: the
  /// rows the selection then holds are passed to `menu`, whose `Button`s, `Text`s, `Divider`s and `Section`s become
  /// the entries of the menu, as a `Menu`'s content does. A secondary press on a row that is not selected selects it
  /// first, so the menu is that row's alone; on a selected row it is the whole selection's. `primaryAction`, where
  /// given, runs with the selection when a row is double-clicked, or when Return is pressed on a row that has the
  /// keyboard focus.
  ///
  /// `forSelectionType` names the type of the rows' ids, which `menu` and `primaryAction` are given: the type the
  /// list's `id:` reads, or `Int` for a list of a range. The list needs a `selection:` binding, as a row of a list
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
/// environment, which the rows of a `StyledList` in it read. The handler hands the rows' ids on as `AnyHashable`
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
              + "pass the type the list's id: reads, as the selection binding's element type.")
        }
        return value
      })
  }
}

// MARK: - The row's chrome

/// Where the arrow keys move the selection of a `StyledList` from a row.
enum ListRowMove: Hashable, Sendable {
  case down
  case up
  case home
  case end
}

/// The chrome of one row of a `StyledList`, drawn behind the row's content and taking its pointer and keys: the
/// background of the style, which `scrollContentBackground(.hidden)` leaves out, the separator under the row in an
/// `.inset` list, the highlight of the row while it is selected, and a focus ring while it has the keyboard focus.
/// It selects the row through `onSelect`, moves the selection through `onMoveSelection`, and runs `onActivate` on a
/// double-click and on Return. A row that cannot be selected draws no highlight and takes neither.
@MainActor
struct StyledListRowChrome<ID: Hashable & Sendable>: CustomPrimitiveView {
  var id: ID
  /// The place of the row in the list's data, from 0.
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
    if StyledListMetrics.showsSeparators(style), index < rowCount - 1 {
      let inset = StyledListMetrics.contentInset(for: style)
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
        y: frame.y - StyledListMetrics.rowHeight * Double(index),
        width: frame.width,
        height: StyledListMetrics.rowHeight * Double(rowCount))
      let fill =
        isAlternating ? StyledListMetrics.alternatingFill(theme) : StyledListMetrics.cardFill(theme)
      return [
        .save,
        .clip(frame),
        .clipRoundedRect(card, cornerRadius: StyledListMetrics.cardCornerRadius, continuous: true),
        .fillRect(frame, fill),
        .innerBorder(
          card,
          cornerRadius: StyledListMetrics.cardCornerRadius,
          continuous: true,
          width: StyledListMetrics.cardBorderWidth,
          stops: VerticalGradient(theme.colors.separator).stops),
        .restore,
      ]
    case .plain:
      guard isAlternating else { return [] }
      return [.fillRect(frame, StyledListMetrics.alternatingFill(theme))]
    case .sidebar:
      return []
    }
  }

  /// The highlight of the selected row: the rounded shape of its style, in the accent while the window appears
  /// active and in the neutral gray otherwise, joined with the highlight of a selected row before or after it into
  /// one shape without a corner between them.
  private func selectionOps(in frame: Rect, theme: SequoiaTheme, appearsActive: Bool) -> [DrawOp] {
    let inset = StyledListMetrics.selectionInset(for: style)
    let highlight = Rect(
      x: frame.x + inset, y: frame.y, width: max(0, frame.width - inset * 2), height: frame.height)
    let fill = StyledListMetrics.selectionFill(theme, appearsActive: appearsActive)
    guard inset > 0 else { return [.fillRect(frame, fill)] }
    let rowHeight = StyledListMetrics.rowHeight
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
        joined, cornerRadius: StyledListMetrics.selectionCornerRadius, continuous: true),
      .fillRect(highlight, fill),
      .restore,
    ]
  }

  /// The focus ring around the highlight of the row, as a control's ring is drawn around its bezel.
  private func focusRingOp(in frame: Rect, theme: SequoiaTheme) -> DrawOp {
    let inset = StyledListMetrics.selectionInset(for: style)
    let outset = theme.radii.focusRingOutset
    let ring = Rect(
      x: frame.x + inset - outset,
      y: frame.y - outset,
      width: max(0, frame.width - inset * 2) + outset * 2,
      height: frame.height + outset * 2)
    return .strokeSquircle(
      ring,
      cornerRadius: (inset > 0 ? StyledListMetrics.selectionCornerRadius : 0) + outset,
      lineWidth: theme.radii.focusRingLineWidth,
      theme.colors.focusRing)
  }
}

// MARK: - The badge

/// The badge of a row of a `StyledList`: a capsule 16 pt tall, as wide as its text and `5` pt at each end or 16 pt,
/// whichever is wider, filled as `StyledListMetrics.badgeFill(_:)` says and with its text in 10 pt medium, its
/// capital letters centered on the row's middle line. To assistive technology it is the text it shows.
@MainActor
struct StyledListBadge: CustomPrimitiveView {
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
        StyledListMetrics.badgeMinWidth, textWidth + StyledListMetrics.badgeHorizontalPadding * 2),
      height: StyledListMetrics.badgeHeight)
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
      size: StyledListMetrics.badgeFontSize,
      weight: StyledListMetrics.badgeWeight,
      color: textColor)
  }
}

// MARK: - The context menu of a row

/// What a row of a `StyledList` with a `.contextMenu(forSelectionType:menu:primaryAction:)` needs of the list to
/// open its menu: to select the row as a click does where it is not selected, the ids the selection holds, and the
/// entries of the menu for a set of them.
@MainActor
struct StyledListRowMenu<ID: Hashable & Sendable> {
  var selectIfUnselected: @MainActor (ID, Int) -> Void
  var selectionIDs: @MainActor () -> Set<ID>
  var makeMenu: @MainActor (Set<ID>) -> [MenuEntry]
}

// MARK: - The row

/// One row of a `StyledList`: the row's `content` from the leading edge, `StyledListMetrics.contentInset(for:)` in
/// and no nearer than that to what follows; the badge of the row, where it has one, at the trailing edge; and
/// `StyledListRowChrome` behind them, which takes the pointer and the keys. The text is drawn in
/// `StyledListMetrics.rowTextColor(_:)`. Where the list has a selection context menu, a secondary press on the row
/// opens it as a popover under the row, as `.contextMenu(menuItems:)` opens one, over the rows the selection holds.
@MainActor
struct StyledListRow<ID: Hashable & Sendable, Content: View>: View {
  var content: Content
  var badge: ListRowBadge?
  var chrome: StyledListRowChrome<ID>
  var menu: StyledListRowMenu<ID>?

  @Environment(\.self) private var environment
  @Environment(\.appearsActive) private var appearsActive
  @State private var isMenuPresented = false
  @State private var menuIDs: Set<ID> = []
  @State private var highlightedIndex: Int?

  var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let isSelected = chrome.isSelected
    let inset = StyledListMetrics.contentInset(for: chrome.style)
    let row = HStack(alignment: .center, spacing: 0) {
      content.padding(.leading, inset)
      Spacer(minLength: inset)
      if let badge {
        StyledListBadge(
          text: badge.text,
          fill: StyledListMetrics.badgeFill(
            theme, isSelected: isSelected, appearsActive: appearsActive),
          textColor: StyledListMetrics.badgeTextColor(
            theme, isSelected: isSelected, appearsActive: appearsActive)
        )
        .padding(.trailing, inset)
      }
    }
    .frame(height: StyledListMetrics.rowHeight)
    .background { chrome }
    .foregroundStyle(
      StyledListMetrics.rowTextColor(theme, isSelected: isSelected, appearsActive: appearsActive))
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
  private func presentMenu(_ menu: StyledListRowMenu<ID>) {
    menu.selectIfUnselected(chrome.id, chrome.index)
    menuIDs = menu.selectionIDs()
    highlightedIndex = nil
    isMenuPresented = true
  }
}

// MARK: - The list

/// A macOS 15 Sequoia list of the rows of `data`: a `StyledList` lays its rows out in the virtualized `List` of
/// `PortableSwiftUI`, so that only the rows in the viewport and `StyledListMetrics.overscanRows` above and below it
/// are mounted however many rows there are, and draws around each what its style says. The style comes from the
/// `listStyle(_:)` in its environment, `.automatic` where none is set, and the rows are 24 pt tall in every style:
///
/// - `.automatic` and `.inset`: the rows in a rounded card inset 10 pt from the list's edges, on
///   `StyledListMetrics.cardFill(_:)` with a hairline of the separator color inside the card's edges and between two
///   rows; every other row takes the alternating row color while `alternatingRowBackgrounds(_:)` is not `.hidden`.
/// - `.plain`: the rows edge to edge over whatever is behind the list, alternating as `.inset` does.
/// - `.sidebar`: the rows on `StyledListMetrics.sidebarFill(_:)`, which fills the list, with no separators and no
///   alternating rows.
///
/// `scrollContentBackground(.hidden)` leaves the background of the style undrawn: the sidebar surface of `.sidebar`,
/// and the card and the alternating rows of `.inset` and `.plain`, so that the rows draw their separators and their
/// selection highlights alone over whatever is behind the list.
///
/// A click on a row selects it where the list has a `selection:` binding: with `Binding<ID?>` the row becomes the
/// one selected, and a Command-click on the selected row selects none; with `Binding<Set<ID>>` a click selects that
/// row alone, a Command-click adds the row to the selection or takes it out, and a Shift-click adds the rows from the
/// one last clicked to this one. The modifier keys are read from `EnvironmentValues.pressedKeyModifiers`. A
/// selected row is filled with the accent of the theme while the window appears active, with its text in
/// `SequoiaColors.labelOnAccent`, and with `StyledListMetrics.inactiveSelectionFill(_:)` otherwise, with its text in
/// `SequoiaColors.labelPrimary`; where rows selected one after the other are joined, their highlights join too.
/// Down, Up, Home and End move the selection to the next, the previous, the first or the last row that can be
/// selected, from the row with the keyboard focus where it is selected and else from the selection, and replace the
/// selection, or with Shift add to it; the list does not scroll after a selection the keys move out of the viewport.
/// A row marked `.selectionDisabled(true)`, in the modifiers around its view or by a modifier around the list, is
/// selected by neither and passed over by the keys. A row shows the badge its `.badge(_:)` sets at its trailing
/// edge, and the list takes a `.contextMenu(forSelectionType:menu:primaryAction:)`.
///
/// For accessibility the list is a group named "List"; each row a group named "Row n", `n` its index in `data`,
/// whose value is "selected" while it is selected and which can be pressed and focused where it can be selected,
/// with the row's content and its badge under it.
///
/// `StyledList` is the list of styles and selection; the `List` of `PortableSwiftUI` is the virtualized list it
/// mounts its rows in, which takes a `rowHeight:` and draws no style, and the two are used side by side.
@MainActor
public struct StyledList<Data: RandomAccessCollection, ID: Hashable & Sendable, RowContent: View>:
  View
{
  public var data: Data
  public var id: KeyPath<Data.Element, ID>
  /// The one selected row, where the list selects one.
  public var singleSelection: Binding<ID?>?
  /// The selected rows, where the list selects several.
  public var setSelection: Binding<Set<ID>>?
  let rowContent: (Data.Element) -> RowContent

  @Environment(\.self) private var environment
  /// The row last clicked without Shift, from which a Shift-click extends the selection.
  @State private var anchorID: ID?

  /// Creates a list of `data` whose rows are identified by `id`, selecting nothing.
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(data, id: id, singleSelection: nil, setSelection: nil, rowContent: rowContent)
  }

  /// Creates a list of `data` whose rows are identified by `id`, selecting one row through `selection`.
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    selection: Binding<ID?>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(data, id: id, singleSelection: selection, setSelection: nil, rowContent: rowContent)
  }

  /// Creates a list of `data` whose rows are identified by `id`, selecting rows through `selection`.
  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    selection: Binding<Set<ID>>,
    @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.init(data, id: id, singleSelection: nil, setSelection: selection, rowContent: rowContent)
  }

  private init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    singleSelection: Binding<ID?>?,
    setSelection: Binding<Set<ID>>?,
    rowContent: @escaping (Data.Element) -> RowContent
  ) {
    self.data = data
    self.id = id
    self.singleSelection = singleSelection
    self.setSelection = setSelection
    self.rowContent = rowContent
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    let style = environment.listStyle
    let showsBackground = environment.scrollContentBackground != .hidden
    let showsAlternatingRows =
      showsBackground && StyledListMetrics.alternatesRows(style)
      && environment.alternatingRowBackgrounds != .hidden
    let pressedKeyModifiers = environment.pressedKeyModifiers
    let rows = PortableSwiftUI.List(
      data,
      id: id,
      rowHeight: StyledListMetrics.rowHeight,
      contentInsets: StyledListMetrics.contentInsets(for: style),
      overscanRows: StyledListMetrics.overscanRows
    ) { element in
      self.row(
        element, theme: theme, style: style, showsAlternatingRows: showsAlternatingRows,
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
      rows.background(StyledListMetrics.sidebarFill(theme))
    } else {
      rows
    }
  }

  // MARK: Rows

  /// One row: its content as `rowContent` makes it, with the badge and the selection setting the modifiers around
  /// that view carry, on the chrome of its place in the list.
  private func row(
    _ element: Data.Element,
    theme: SequoiaTheme,
    style: ResolvedListStyle,
    showsAlternatingRows: Bool,
    pressedKeyModifiers: PrimitiveKeyModifiers
  ) -> some View {
    let rowID = idForElement(element)
    let content = rowContent(element)
    let modifiers = ListRowModifiers(content)
    guard let index = indexOf(rowID) else {
      fatalError(
        "PortableSwiftUIComponents: a StyledList laid out a row whose id is not among the rows it was built from; "
          + "the data of a StyledList does not change under it, as a new data makes a new StyledList."
      )
    }
    let canSelect =
      hasSelection && !environment.listRowSelectionDisabled && !modifiers.isSelectionDisabled
    let hasContextMenu = environment.listSelectionContextMenu != nil
    let onSelect: @MainActor () -> Void = { select(rowID, at: index, with: pressedKeyModifiers) }
    let onMoveSelection: @MainActor (ListRowMove, Bool) -> Void = { move, extends in
      moveSelection(move, extends: extends, from: index, focusedID: rowID)
    }
    let onActivate: (@MainActor () -> Void)?
    if environment.listSelectionContextMenu?.primaryAction == nil {
      onActivate = nil
    } else {
      onActivate = { activate(rowID, at: index) }
    }
    let chrome = StyledListRowChrome(
      id: rowID,
      index: index,
      rowCount: data.count,
      style: style,
      isSelected: isSelected(rowID),
      isPreviousSelected: index > 0 && isSelected(idAt(index - 1)),
      isNextSelected: index + 1 < data.count && isSelected(idAt(index + 1)),
      isAlternating: showsAlternatingRows && index % 2 == 1,
      showsBackground: environment.scrollContentBackground != .hidden,
      isSelectable: canSelect,
      onSelect: onSelect,
      onMoveSelection: onMoveSelection,
      onActivate: onActivate)
    var menu: StyledListRowMenu<ID>? = nil
    if canSelect, hasContextMenu {
      let selectIfUnselected: @MainActor (ID, Int) -> Void = { selectedID, selectedIndex in
        self.selectIfUnselected(selectedID, at: selectedIndex)
      }
      let selectionIDs: @MainActor () -> Set<ID> = { self.selectionIDs() }
      let makeMenu: @MainActor (Set<ID>) -> [MenuEntry] = { ids in self.menuEntries(for: ids) }
      menu = StyledListRowMenu(
        selectIfUnselected: selectIfUnselected, selectionIDs: selectionIDs, makeMenu: makeMenu)
    }
    return StyledListRow(content: content, badge: modifiers.badge, chrome: chrome, menu: menu)
  }

  // MARK: Selection

  private var hasSelection: Bool {
    singleSelection != nil || setSelection != nil
  }

  private func idForElement(_ element: Data.Element) -> ID {
    element[keyPath: id]
  }

  /// The id of the row at `index` of `data`.
  private func idAt(_ index: Int) -> ID {
    idForElement(data[data.index(data.startIndex, offsetBy: index)])
  }

  private func isSelected(_ rowID: ID) -> Bool {
    if let singleSelection { return singleSelection.wrappedValue == rowID }
    if let setSelection { return setSelection.wrappedValue.contains(rowID) }
    return false
  }

  /// The ids the selection holds.
  private func selectionIDs() -> Set<ID> {
    if let singleSelection { return singleSelection.wrappedValue.map { [$0] } ?? [] }
    return setSelection?.wrappedValue ?? []
  }

  /// The index in `data` of the row whose id is `rowID`, or `nil` where there is none: a search from the first row.
  private func indexOf(_ rowID: ID) -> Int? {
    var index = 0
    for element in data {
      if idForElement(element) == rowID { return index }
      index += 1
    }
    return nil
  }

  /// Whether the row of `element` can be selected: no modifier around the list disables it, and none around the
  /// row's own view does.
  private func isSelectable(_ element: Data.Element) -> Bool {
    !environment.listRowSelectionDisabled
      && !ListRowModifiers(rowContent(element)).isSelectionDisabled
  }

  /// Selects the row at `index` as the modifier keys held say: `StyledList` describes what each does.
  private func select(_ rowID: ID, at index: Int, with pressedKeyModifiers: PrimitiveKeyModifiers) {
    if let singleSelection {
      let deselects =
        pressedKeyModifiers.contains(.command) && singleSelection.wrappedValue == rowID
      singleSelection.wrappedValue = deselects ? nil : rowID
      anchorID = rowID
      return
    }
    guard let setSelection else { return }
    var selection = setSelection.wrappedValue
    if pressedKeyModifiers.contains(.shift), let anchor = anchorIndex(in: selection) {
      for rowIndex in Swift.min(anchor, index)...Swift.max(anchor, index) {
        selection.insert(idAt(rowIndex))
      }
    } else if pressedKeyModifiers.contains(.command) {
      if selection.contains(rowID) {
        selection.remove(rowID)
      } else {
        selection.insert(rowID)
      }
      anchorID = rowID
    } else {
      selection = [rowID]
      anchorID = rowID
    }
    setSelection.wrappedValue = selection
  }

  /// Selects the row at `index` as a plain click does, where it is not selected already.
  private func selectIfUnselected(_ rowID: ID, at index: Int) {
    guard !isSelected(rowID) else { return }
    select(rowID, at: index, with: [])
  }

  /// The index a Shift-click extends the selection from: the row last clicked without Shift where it is still in
  /// `data`, else the first selected row.
  private func anchorIndex(in selection: Set<ID>) -> Int? {
    if let anchorID, let index = indexOf(anchorID) {
      return index
    }
    var index = 0
    for element in data {
      if selection.contains(idForElement(element)) { return index }
      index += 1
    }
    return nil
  }

  /// Moves the selection by the arrow key `move` pressed on the row at `from`, which has the keyboard focus: from
  /// that row where it is selected, else from the selection, to the next row that can be selected in the key's
  /// direction, or to the first or the last of them by Home and End; where nothing is selected the keys start from
  /// the first row. The selection becomes that row, or takes it and the rows from the anchor to it where `extends`
  /// and the list selects several.
  private func moveSelection(
    _ move: ListRowMove, extends: Bool, from focusedIndex: Int, focusedID: ID
  ) {
    guard hasSelection else { return }
    // Down and End go toward the end of the data, Up and Home toward its start.
    let towardEnd: Bool
    switch move {
    case .down, .end: towardEnd = true
    case .up, .home: towardEnd = false
    }
    // Home and End start from nothing, wherever the focus and the selection are. Down and Up start from the focused
    // row where it is selected, else from the selection: the row of a selection of one, the last selected row of a
    // selection of several going toward the end and the first one going toward the start.
    let start: Int?
    if move == .home || move == .end {
      start = nil
    } else if isSelected(focusedID) {
      start = focusedIndex
    } else if let singleSelection, let selectedID = singleSelection.wrappedValue {
      start = indexOf(selectedID)
    } else if let setSelection {
      // The last selected row toward the end of the data, and the first one toward its start.
      let selected = setSelection.wrappedValue
      var found: Int?
      for (index, element) in data.enumerated() where selected.contains(idForElement(element)) {
        if towardEnd { found = index } else if found == nil { found = index }
      }
      start = found
    } else {
      start = nil
    }
    let target: Int?
    if let start {
      target = selectableIndex(after: start, towardEnd: towardEnd)
    } else {
      // Home, and Down with nothing selected, take the first row that can be selected; End, and Up with nothing
      // selected, the last one.
      target = selectableIndex(fromStart: move == .home || move == .down)
    }
    guard let target else { return }
    let targetID = idAt(target)
    if let singleSelection {
      singleSelection.wrappedValue = targetID
      anchorID = targetID
      return
    }
    guard let setSelection else { return }
    var selection = setSelection.wrappedValue
    if extends, let anchor = anchorIndex(in: selection) {
      for rowIndex in Swift.min(anchor, target)...Swift.max(anchor, target) {
        selection.insert(idAt(rowIndex))
      }
    } else {
      selection = [targetID]
      anchorID = targetID
    }
    setSelection.wrappedValue = selection
  }

  /// The first row that can be selected after `index`, or the last one before it, or `nil` where there is none.
  private func selectableIndex(after index: Int, towardEnd: Bool) -> Int? {
    var index = index + (towardEnd ? 1 : -1)
    while index >= 0 && index < data.count {
      if isSelectable(data[data.index(data.startIndex, offsetBy: index)]) { return index }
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
  private func menuEntries(for ids: Set<ID>) -> [MenuEntry] {
    guard let contextMenu = environment.listSelectionContextMenu else { return [] }
    return MenuContentReader.entries(of: contextMenu.menu(Set(ids.map(AnyHashable.init))))
  }

  /// Runs the list's `primaryAction` with the rows the selection holds, the row at `index` selected first as a
  /// plain click selects it where it is not.
  private func activate(_ rowID: ID, at index: Int) {
    guard let contextMenu = environment.listSelectionContextMenu,
      let primaryAction = contextMenu.primaryAction
    else { return }
    selectIfUnselected(rowID, at: index)
    primaryAction(Set(selectionIDs().map(AnyHashable.init)))
  }
}

extension StyledList where Data.Element: Identifiable, Data.Element.ID == ID {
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

extension StyledList where Data == Range<Int>, ID == Int {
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
