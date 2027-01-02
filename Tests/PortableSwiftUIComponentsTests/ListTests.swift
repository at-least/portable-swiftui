import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

// MARK: - Helpers

private struct Item: Identifiable {
  var id: Int
  var name: String
  var unread: Int = 0
}

/// Six rows whose ids are not their indexes: id 30 is the first row, 35 the last.
private let items = (0..<6).map { Item(id: 30 + $0, name: "Item \($0)") }

private let surfaceSize = Size(width: 300, height: 240)

/// The middle of the row at `index` of a list at the top of its surface whose rows start at `top`: each 24 pt tall.
private func rowCenterY(_ index: Int, top: Double = 0) -> Double {
  top + 24 * Double(index) + 12
}

/// The frame of the row at `index` of a list `width` wide whose rows start at `top` and are inset `inset` from
/// each side.
private func rowRect(_ index: Int, top: Double = 0, inset: Double = 0, width: Double = 300) -> Rect
{
  Rect(x: inset, y: top + 24 * Double(index), width: width - inset * 2, height: 24)
}

private func findNode(_ label: String, in root: AccessibilityNode?) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label, in: child) { return found }
  }
  return nil
}

private func requireNode(_ label: String, tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    tree.flatMap { findNode(label, in: $0) },
    "no accessibility node is labeled \"\(label)\"")
}

/// Every node under `root` whose label begins with `prefix`, in tree order.
private func nodes(labeled prefix: String, in root: AccessibilityNode) -> [AccessibilityNode] {
  var found: [AccessibilityNode] = []
  func visit(_ node: AccessibilityNode) {
    if node.info.label.hasPrefix(prefix) { found.append(node) }
    for child in node.children { visit(child) }
  }
  visit(root)
  return found
}

private func allLabels(_ node: AccessibilityNode) -> [String] {
  [node.info.label] + node.children.flatMap(allLabels)
}

private struct Fill {
  var rect: Rect
  var color: Color
}

private func fills(in ops: [DrawOp]) -> [Fill] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let color) = op else { return nil }
    return Fill(rect: rect, color: color)
  }
}

private func fills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  fills(in: ops).filter { $0.color == color }.map(\.rect)
}

/// A fill of a rounded clip: the `clipRoundedRect` and the `fillRect` right after it.
private struct RoundedFill {
  var clip: Rect
  var radius: Double
  var fill: Fill
}

private func roundedFills(in ops: [DrawOp]) -> [RoundedFill] {
  var found: [RoundedFill] = []
  for index in ops.indices {
    guard case .clipRoundedRect(let clip, let radius, _) = ops[index], index + 1 < ops.count,
      case .fillRect(let rect, let color) = ops[index + 1]
    else { continue }
    found.append(RoundedFill(clip: clip, radius: radius, fill: Fill(rect: rect, color: color)))
  }
  return found
}

/// The capsules of `color`: the rounded fills of half their height.
private func capsuleFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRoundedRect(let rect, let radius, let fillColor) = op, fillColor == color,
      radius == rect.height / 2
    else { return nil }
    return rect
  }
}

private func innerBorders(in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .innerBorder(let rect, _, _, _, _) = op else { return nil }
    return rect
  }
}

private func strokeSquircles(in ops: [DrawOp]) -> [(rect: Rect, radius: Double, color: Color)] {
  ops.compactMap { op in
    guard case .strokeSquircle(let rect, let radius, _, let color) = op else { return nil }
    return (rect, radius, color)
  }
}

private struct DrawnText {
  var string: String
  var style: TextStyle
  var at: Point
}

private func texts(in ops: [DrawOp]) -> [DrawnText] {
  ops.compactMap { op in
    guard case .text(let string, let style, let at, _) = op else { return nil }
    return DrawnText(string: string, style: style, at: at)
  }
}

@MainActor
private func click(
  _ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double = 0
) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.1))
}

/// A double-click: two clicks in the same place, the second within the double-click interval.
@MainActor
private func doubleClick(_ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double)
{
  click(graph, surface: surface, at: point, timestamp: timestamp)
  click(graph, surface: surface, at: point, timestamp: timestamp + 0.2)
}

@MainActor
private func secondaryClick(
  _ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double = 0
) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .secondary, position: point, timestamp: timestamp))
}

@MainActor
private func themed(_ theme: SequoiaTheme) -> EnvironmentValues {
  var environment = EnvironmentValues()
  environment.sequoiaTheme = theme
  return environment
}

/// The alternating fill of a `Table`, which `List` uses, as `TableTests` computes it.
private func alternatingFill(_ theme: SequoiaTheme) -> Color {
  if theme.colorScheme == .light {
    return Color(red: 0xF4 / 255.0, green: 0xF5 / 255.0, blue: 0xF5 / 255.0)
  }
  let t = 0.047
  let base = theme.colors.controlBackground
  return Color(
    red: base.red * (1 - t) + t,
    green: base.green * (1 - t) + t,
    blue: base.blue * (1 - t) + t,
    opacity: base.opacity * (1 - t) + t)
}

/// The card fill of a `Section`, which an inset list uses: the control background in Light and the elevated surface
/// in Dark.
private func cardFill(_ theme: SequoiaTheme) -> Color {
  theme.colorScheme == .light ? theme.colors.controlBackground : theme.colors.surfaceElevated
}

/// The sidebar surface: the sidebar material's tint laid over the window background, composited.
private func sidebarFill(_ theme: SequoiaTheme) -> Color {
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

private func inactiveSelectionFill(_ theme: SequoiaTheme) -> Color {
  let gray = theme.colorScheme == .light ? 0xDC / 255.0 : 0x69 / 255.0
  return Color(red: gray, green: gray, blue: gray)
}

/// Whether two colors are equal to within a billionth of a channel, which compositing leaves between them.
private func nearlyEqual(_ lhs: Color, _ rhs: Color) -> Bool {
  abs(lhs.red - rhs.red) < 1e-9 && abs(lhs.green - rhs.green) < 1e-9
    && abs(lhs.blue - rhs.blue) < 1e-9 && abs(lhs.opacity - rhs.opacity) < 1e-9
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

/// A list of the six `items` selecting one row through `selection`, in the style of the environment.
@MainActor
private func singleSelectionList(_ selection: Binding<Int?>) -> List<[Item], Int, Text> {
  List(items, selection: selection) { item in Text(item.name) }
}

/// What the context menu tests count.
@Observable
@MainActor
private final class MenuLog {
  var opened: [Int] = []
  var copied: [Int] = []
  var primaries: [[Int]] = []
}

@MainActor
struct ListTests {
  // MARK: - Style

  @Test
  func
    `listStyle resolves automatic to inset, and the environment starts there with its background shown`()
  {
    #expect(DefaultListStyle().resolved == .inset)
    #expect(InsetListStyle().resolved == .inset)
    #expect(PlainListStyle().resolved == .plain)
    #expect(SidebarListStyle().resolved == .sidebar)
    var environment = EnvironmentValues()
    #expect(environment.listStyle == DefaultListStyle().resolved)
    #expect(environment.listStyle == .inset)
    environment.listStyle = .sidebar
    #expect(environment.listStyle == .sidebar)
    environment.listStyle = .plain
    #expect(environment.listStyle == .plain)
    environment.listStyle = .inset
    #expect(environment.listStyle == .inset)
    #expect(environment.scrollContentBackground == .automatic)
  }

  // MARK: - Rendering by style

  @Test
  func
    `Light and Dark draw an inset list in a card with separators, alternating rows and a rounded selection`()
    throws
  {
    let graph = ViewGraph()
    var selection: Int? = 32
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })

    for scheme in ColorScheme.allCases {
      let theme = SequoiaTheme(colorScheme: scheme)
      let surface = graph.addSurface(singleSelectionList(binding), environment: themed(theme))
      _ = graph.render(surface: surface, in: surfaceSize)
      let ops = graph.drawOps(for: surface)
      let card = cardFill(theme)
      let alternating = alternatingFill(theme)

      // The rows are inset 10 pt from the list's edges and start 10 pt below its top: six rows in a card from y 10
      // to 154. Even rows are the card's fill and odd rows the alternating fill; each row draws its own part of the
      // card, clipped to the whole card's rounded shape, with the card's hairline inside its edge.
      let rowFrames = (0..<6).map { rowRect($0, top: 10, inset: 10) }
      #expect(
        fills(of: card, in: ops) == [rowFrames[0], rowFrames[2], rowFrames[4]])
      #expect(
        fills(of: alternating, in: ops) == [rowFrames[1], rowFrames[3], rowFrames[5]])
      let wholeCard = Rect(x: 10, y: 10, width: 280, height: 144)
      let cards = roundedFills(in: ops).filter { $0.radius == 8 }
      #expect(cards.map(\.clip) == Array(repeating: wholeCard, count: 6))
      #expect(cards.map(\.fill.rect) == rowFrames)
      #expect(cards.map(\.fill.color) == [card, alternating, card, alternating, card, alternating])
      #expect(innerBorders(in: ops) == Array(repeating: wholeCard, count: 6))

      // A hairline of the separator color runs from the content's inset to the card's trailing edge under every
      // row but the last.
      #expect(
        fills(of: theme.colors.separator, in: ops)
          == (0..<5).map { Rect(x: 20, y: 10 + 24 * Double($0 + 1) - 1, width: 270, height: 1) })

      // Row 2 is selected: a highlight inset 4 pt from the card's edges, rounded, in the accent while the window
      // appears active, joined with nothing as no neighbor is selected.
      #expect(
        roundedFills(in: ops).filter { $0.fill.color == theme.colors.accent }.map(\.clip)
          == [Rect(x: 14, y: 58, width: 272, height: 24)])
      #expect(
        roundedFills(in: ops).filter { $0.fill.color == theme.colors.accent }.map(\.fill.rect)
          == [Rect(x: 14, y: 58, width: 272, height: 24)])

      // The text sits 10 pt inside the row, a line of 13 pt centered in the row, in the primary label color, and
      // in white on the selected row.
      let drawn = texts(in: ops)
      #expect(drawn.map(\.string) == items.map(\.name))
      for (index, text) in drawn.enumerated() {
        #expect(text.at.x == 20)
        #expect(text.at.y == 10 + 24 * Double(index) + 3.5)
        #expect(text.style.size == 13)
        #expect(
          text.style.color == (index == 2 ? theme.colors.labelOnAccent : theme.colors.labelPrimary))
      }

      // The colors are AppKit's: white and #1E1E1E for the card's plain rows in Light and Dark, the elevated surface
      // for the card in Dark, and the accent for the selection.
      #expect(
        card == (scheme == .light ? Color.white : Color(red: 0.235, green: 0.235, blue: 0.235)))
      #expect(theme.colors.accent == AccentColor.blue.color(for: scheme))

      // Accessibility: the list is a group named "List", each row a group named for its index whose value says
      // whether it is selected, with the row's text under it.
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(tree.info.role == .window)
      let list = try #require(tree.children.first)
      #expect(list.info.role == .group)
      #expect(list.info.label == "List")
      #expect(list.info.bounds == Rect(x: 0, y: 0, width: 300, height: 240))
      // Each row's chrome is a group behind the row's content, so it comes after that content, as the card of a
      // `Section` does.
      #expect(
        list.children.map(\.info.label) == (0..<6).flatMap { ["Item \($0)", "Row \($0)"] })
      let rows = list.children.filter { $0.info.role == .group }
      #expect(rows.map(\.info.label) == (0..<6).map { "Row \($0)" })
      #expect(rows.map(\.info.bounds) == rowFrames)
      #expect(rows.map(\.info.value) == [nil, nil, "selected", nil, nil, nil])
      #expect(rows.allSatisfy { $0.info.actions == [.press, .focus] })
      // "Item 2" is 46.8 pt wide at 13 pt in the default measurer.
      let item2 = try requireNode("Item 2", tree: tree)
      #expect(item2.info.bounds == Rect(x: 20, y: 61.5, width: 46.8, height: 17))
      graph.removeSurface(surface)
    }
  }

  @Test
  func
    `a sidebar list draws its surface, a selection pill and no separators, and scrollContentBackground hides the surface`()
    throws
  {
    let graph = ViewGraph()
    var selection: Int? = 31
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })

    for scheme in ColorScheme.allCases {
      let theme = SequoiaTheme(colorScheme: scheme)
      let surface = graph.addSurface(
        singleSelectionList(binding).listStyle(.sidebar), environment: themed(theme))
      _ = graph.render(surface: surface, in: surfaceSize)
      let ops = graph.drawOps(for: surface)

      // The sidebar surface fills the list; the rows run from its top edge, inset nothing, and have no fill and no
      // separator of their own.
      #expect(fills(of: sidebarFill(theme), in: ops) == [Rect(x: 0, y: 0, width: 300, height: 240)])
      #expect(fills(of: cardFill(theme), in: ops).isEmpty)
      #expect(fills(of: alternatingFill(theme), in: ops).isEmpty)
      #expect(innerBorders(in: ops).isEmpty)

      // Row 1 is selected in a pill inset 5 pt from the row's edges, rounded, in the accent.
      let pills = roundedFills(in: ops).filter { $0.fill.color == theme.colors.accent }
      #expect(pills.map(\.clip) == [Rect(x: 5, y: 24, width: 290, height: 24)])
      #expect(pills.map(\.fill.rect) == [Rect(x: 5, y: 24, width: 290, height: 24)])
      #expect(pills.map(\.radius) == [5])

      // The surface is the sidebar material's tint laid over the window background: #FAFAFA to the eye in Light.
      #expect(sidebarFill(theme).opacity == 1)
      #expect(
        nearlyEqual(
          sidebarFill(theme),
          scheme == .light
            ? Color(red: 0.979, green: 0.979, blue: 0.979)
            : Color(red: 0.15344, green: 0.15344, blue: 0.16104)))

      // The text is inset 10 pt, white on the selected row and in the primary label color elsewhere.
      let drawn = texts(in: ops)
      #expect(drawn.map(\.at.x) == Array(repeating: 10, count: 6))
      #expect(drawn[1].style.color == theme.colors.labelOnAccent)
      #expect(drawn[0].style.color == theme.colors.labelPrimary)
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(nodes(labeled: "Row ", in: tree).map(\.info.bounds) == (0..<6).map { rowRect($0) })

      // With the background hidden, whatever is behind the list shows through: no surface is drawn, and the rows
      // draw their pills alone.
      let hidden = graph.addSurface(
        singleSelectionList(binding).listStyle(.sidebar).scrollContentBackground(.hidden),
        environment: themed(theme))
      _ = graph.render(surface: hidden, in: surfaceSize)
      let hiddenOps = graph.drawOps(for: hidden)
      #expect(fills(of: sidebarFill(theme), in: hiddenOps).isEmpty)
      #expect(
        roundedFills(in: hiddenOps).filter { $0.fill.color == theme.colors.accent }.map(\.fill.rect)
          == [Rect(x: 5, y: 24, width: 290, height: 24)])
      graph.removeSurface(hidden)
      graph.removeSurface(surface)
    }
  }

  @Test
  func
    `scrollContentBackground hidden leaves an inset list's card and alternating rows off, and visible keeps them`()
    throws
  {
    let graph = ViewGraph()
    let theme = SequoiaTheme.light
    let hidden = graph.addSurface(
      singleSelectionList(.constant(nil)).scrollContentBackground(.hidden))
    _ = graph.render(surface: hidden, in: surfaceSize)
    let hiddenOps = graph.drawOps(for: hidden)
    #expect(fills(of: cardFill(theme), in: hiddenOps).isEmpty)
    #expect(innerBorders(in: hiddenOps).isEmpty)
    #expect(roundedFills(in: hiddenOps).isEmpty)
    // Nor an alternating row: the separators and the selection highlights are the rows' own.
    #expect(fills(of: alternatingFill(theme), in: hiddenOps).isEmpty)
    #expect(fills(of: theme.colors.separator, in: hiddenOps).count == 5)

    let visible = graph.addSurface(
      singleSelectionList(.constant(nil)).scrollContentBackground(.visible))
    _ = graph.render(surface: visible, in: surfaceSize)
    #expect(fills(of: cardFill(theme), in: graph.drawOps(for: visible)).count == 3)

    // A plain list draws no card, no separator and no surface, edge to edge from the list's top.
    let plain = graph.addSurface(singleSelectionList(.constant(nil)).listStyle(.plain))
    _ = graph.render(surface: plain, in: surfaceSize)
    let plainOps = graph.drawOps(for: plain)
    #expect(fills(of: cardFill(theme), in: plainOps).isEmpty)
    #expect(innerBorders(in: plainOps).isEmpty)
    #expect(roundedFills(in: plainOps).isEmpty)
    #expect(fills(of: theme.colors.separator, in: plainOps).isEmpty)
    #expect(fills(of: alternatingFill(theme), in: plainOps) == [1, 3, 5].map { rowRect($0) })
    let tree = try #require(graph.accessibilityTree(for: plain))
    #expect(nodes(labeled: "Row ", in: tree).map(\.info.bounds) == (0..<6).map { rowRect($0) })
    #expect(texts(in: plainOps).map(\.at.x) == Array(repeating: 6, count: 6))
  }

  @Test
  func
    `a plain list draws its selection across the row, and alternating row backgrounds are off when hidden`()
    throws
  {
    let graph = ViewGraph()
    var selection: Set<Int> = [31]
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let surface = graph.addSurface(
      List(items, selection: binding) { item in Text(item.name) }.listStyle(.plain))
    _ = graph.render(surface: surface, in: surfaceSize)
    let theme = SequoiaTheme.light
    #expect(
      fills(of: theme.colors.accent, in: graph.drawOps(for: surface)) == [rowRect(1)])
    // No clip surrounds it: the fill is the row itself.
    #expect(roundedFills(in: graph.drawOps(for: surface)).isEmpty)

    let hidden = graph.addSurface(
      List(items, selection: binding) { item in Text(item.name) }
        .listStyle(.plain)
        .alternatingRowBackgrounds(.hidden))
    _ = graph.render(surface: hidden, in: surfaceSize)
    #expect(fills(of: alternatingFill(theme), in: graph.drawOps(for: hidden)).isEmpty)
  }

  @Test func `rows selected one after the other join their highlights into one shape`() {
    let graph = ViewGraph()
    var selection: Set<Int> = [31, 32, 34]
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let surface = graph.addSurface(
      List(items, selection: binding) { item in Text(item.name) }
        .listStyle(.sidebar))
    _ = graph.render(surface: surface, in: surfaceSize)
    let accent = SequoiaTheme.light.colors.accent
    let pills = roundedFills(in: graph.drawOps(for: surface)).filter { $0.fill.color == accent }
    // Each row fills its own pill; the clip of a row whose neighbor is selected too reaches over that neighbor, so
    // the corner between them is cut off and the two pills are one shape. Row 1's clip reaches down over row 2,
    // row 2's up over row 1, and row 4's, with no selected neighbor, is its own pill.
    #expect(
      pills.map(\.fill.rect)
        == [1, 2, 4].map { Rect(x: 5, y: 24 * Double($0), width: 290, height: 24) })
    #expect(
      pills.map(\.clip)
        == [
          Rect(x: 5, y: 24, width: 290, height: 48),
          Rect(x: 5, y: 24, width: 290, height: 48),
          Rect(x: 5, y: 96, width: 290, height: 24),
        ])
    #expect(pills.map(\.radius) == [5, 5, 5])
  }

  @Test func `a list of 10,000 rows mounts only the rows of the viewport and the overscan`() throws
  {
    let graph = ViewGraph()
    let rows = (0..<10_000).map { Item(id: $0, name: "Row \($0)") }
    let surface = graph.addSurface(
      List(rows) { item in Text(item.name) }.listStyle(.sidebar))
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let mounted = nodes(labeled: "Row ", in: tree).filter { $0.info.role == .group }.map(
      \.info.label)
    // Ten rows of 24 pt fill the 240 pt surface, and 2 more are mounted above and below.
    #expect(mounted == (0..<12).map { "Row \($0)" })
    #expect(graph.mountedNodeCount(for: surface) < 200)
    #expect(texts(in: graph.drawOps(for: surface)).map(\.string) == (0..<12).map { "Row \($0)" })
  }

  // MARK: - Selection

  @Test func `a click selects one row and a Command-click on the selected row selects none`() throws
  {
    var selection: Int? = nil
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    var modifiers: PrimitiveKeyModifiers = []
    let graph = ViewGraph()
    func list() -> some View {
      singleSelectionList(binding).environment(\.pressedKeyModifiers, modifiers)
    }
    let surface = graph.addSurface(list())
    _ = graph.render(surface: surface, in: surfaceSize)

    func row(_ index: Int) throws -> AccessibilityNode {
      try requireNode("Row \(index)", tree: graph.accessibilityTree(for: surface))
    }
    func clickRow(_ index: Int, timestamp: Double) throws {
      click(graph, surface: surface, at: Point(x: 100, y: rowCenterY(index)), timestamp: timestamp)
      _ = graph.render(surface: surface, in: surfaceSize)
    }
    func held(_ held: PrimitiveKeyModifiers, _ body: () throws -> Void) rethrows {
      modifiers = held
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
      try body()
      modifiers = []
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
    }

    #expect(selection == nil)
    #expect(try row(0).info.actions == [.press, .focus])
    #expect(try row(0).info.value == nil)

    // The row's id is selected, not its index.
    try clickRow(2, timestamp: 0)
    #expect(selection == 32)
    #expect(try row(2).info.value == "selected")
    #expect(try row(1).info.value == nil)

    try clickRow(0, timestamp: 1)
    #expect(selection == 30)

    // A Command-click on the selected row selects none; on another row it selects that row.
    try held(.command) {
      try clickRow(0, timestamp: 2)
      #expect(selection == nil)
      #expect(try row(0).info.value == nil)
      try clickRow(5, timestamp: 3)
      #expect(selection == 35)
    }
    // A Shift-click is a click where one row is selected.
    try held(.shift) {
      try clickRow(1, timestamp: 4)
      #expect(selection == 31)
    }
    // A click in the surface below the last row selects nothing.
    click(graph, surface: surface, at: Point(x: 100, y: 230), timestamp: 5)
    #expect(selection == 31)
  }

  @Test
  func
    `Command-click toggles a row and Shift-click extends the selection from the last clicked row`()
    throws
  {
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    var modifiers: PrimitiveKeyModifiers = []
    let graph = ViewGraph()
    func list() -> some View {
      List(items, selection: binding) { item in Text(item.name) }
        .environment(\.pressedKeyModifiers, modifiers)
    }
    let surface = graph.addSurface(list())
    _ = graph.render(surface: surface, in: surfaceSize)

    func selectedRows() throws -> [String] {
      let tree = try #require(graph.accessibilityTree(for: surface))
      return nodes(labeled: "Row ", in: tree).filter { $0.info.value == "selected" }.map(
        \.info.label)
    }
    func clickRow(_ index: Int, timestamp: Double) throws {
      // Inset rows start 10 pt below the top and 10 pt in from the left.
      click(
        graph, surface: surface, at: Point(x: 100, y: rowCenterY(index, top: 10)),
        timestamp: timestamp)
      _ = graph.render(surface: surface, in: surfaceSize)
    }
    func held(_ held: PrimitiveKeyModifiers, click index: Int, timestamp: Double) throws {
      modifiers = held
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
      try clickRow(index, timestamp: timestamp)
      modifiers = []
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
    }

    try clickRow(1, timestamp: 0)
    #expect(selection == [31])
    #expect(try selectedRows() == ["Row 1"])

    try held(.command, click: 3, timestamp: 1)
    #expect(selection == [31, 33])
    #expect(try selectedRows() == ["Row 1", "Row 3"])
    try held(.command, click: 1, timestamp: 2)
    #expect(selection == [33])

    // A Shift-click adds the rows from the one last clicked, whichever key was held then, to this one.
    try held(.shift, click: 5, timestamp: 3)
    #expect(selection == [31, 32, 33, 34, 35])

    try clickRow(4, timestamp: 4)
    #expect(selection == [34])
    try held(.shift, click: 2, timestamp: 5)
    #expect(selection == [32, 33, 34])

    // Where the app set the selection and nothing was clicked yet, a Shift-click extends from the first selected
    // row.
    selection = [33]
    let appSurface = graph.addSurface(list())
    _ = graph.render(surface: appSurface, in: surfaceSize)
    modifiers = .shift
    graph.updateSurface(appSurface, with: list())
    click(graph, surface: appSurface, at: Point(x: 100, y: rowCenterY(5, top: 10)), timestamp: 6)
    #expect(selection == [33, 34, 35])
  }

  @Test
  func
    `a click selects nothing where the list has no selection binding, and its rows cannot be pressed`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      List(items) { item in Text(item.name) }.listStyle(.sidebar))
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = graph.accessibilityTree(for: surface)
    #expect(try requireNode("Row 0", tree: tree).info.actions.isEmpty)
    click(graph, surface: surface, at: Point(x: 100, y: rowCenterY(0)))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(try requireNode("Row 0", tree: graph.accessibilityTree(for: surface)).info.value == nil)
    // No row is focusable, so Tab moves the focus nowhere and the arrow keys reach no row.
    #expect(!graph.sendKey(surface: surface, .tab))
    #expect(graph.focusedID(for: surface) == nil)
    #expect(!graph.sendKey(surface: surface, .down))
    #expect(!graph.sendKey(surface: surface, .enter))
  }

  @Test
  func
    `selectionDisabled keeps a row from a click and from the arrow keys, on the row or around the list`()
    throws
  {
    // Row 1 is disabled on its own view, through a padding, and row 3 on a Group around it.
    var selection: Int? = nil
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    let graph = ViewGraph()
    func list() -> some View {
      List(items, selection: binding) { item in
        switch item.id {
        case 31:
          Text(item.name).padding(2).selectionDisabled(true)
        case 33:
          Group { Text(item.name) }.selectionDisabled()
        default:
          Text(item.name)
        }
      }
      .listStyle(.sidebar)
    }
    let surface = graph.addSurface(list())
    _ = graph.render(surface: surface, in: surfaceSize)

    func row(_ index: Int) throws -> AccessibilityNode {
      try requireNode("Row \(index)", tree: graph.accessibilityTree(for: surface))
    }
    func clickRow(_ index: Int, timestamp: Double) throws {
      click(graph, surface: surface, at: Point(x: 100, y: rowCenterY(index)), timestamp: timestamp)
      _ = graph.render(surface: surface, in: surfaceSize)
    }

    #expect(try row(1).info.actions.isEmpty)
    #expect(try row(3).info.actions.isEmpty)
    #expect(try row(0).info.actions == [.press, .focus])

    // A click on a disabled row selects nothing; the keys pass over it.
    try clickRow(1, timestamp: 0)
    #expect(selection == nil)
    try clickRow(3, timestamp: 1)
    #expect(selection == nil)
    try clickRow(0, timestamp: 2)
    #expect(selection == 30)

    // Tab focuses the first row that can be; Down moves the selection from it to the next row that can be.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == 32)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(try row(2).info.value == "selected")
    // The focus stays on row 0, which is not selected now: the next Down goes on from the selection.
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == 34)
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == 35)
    // At the end Down selects nothing new, and Up goes back over row 3.
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == 35)
    #expect(graph.sendKey(surface: surface, .up))
    #expect(selection == 34)
    #expect(graph.sendKey(surface: surface, .up))
    #expect(selection == 32)

    // A modifier around the list holds for every row in it.
    let allDisabled = graph.addSurface(
      List(items, selection: binding) { item in Text(item.name) }
        .selectionDisabled())
    _ = graph.render(surface: allDisabled, in: surfaceSize)
    let tree = graph.accessibilityTree(for: allDisabled)
    for index in 0..<6 {
      #expect(try requireNode("Row \(index)", tree: tree).info.actions.isEmpty)
    }
    click(graph, surface: allDisabled, at: Point(x: 100, y: rowCenterY(4)), timestamp: 3)
    #expect(selection == 32)
    #expect(graph.focusedID(for: allDisabled) == nil)
  }

  @Test
  func
    `a Shift-click and a Shift-arrow add the rows of their range that can be selected, and leave a disabled row out`()
    throws
  {
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    var modifiers: PrimitiveKeyModifiers = []
    let graph = ViewGraph()
    func list() -> some View {
      List(items, selection: binding) { item in Text(item.name).selectionDisabled(item.id == 32) }
        .environment(\.pressedKeyModifiers, modifiers)
    }
    let surface = graph.addSurface(list())
    _ = graph.render(surface: surface, in: surfaceSize)

    func clickRow(_ index: Int, held: PrimitiveKeyModifiers = [], timestamp: Double) throws {
      modifiers = held
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
      // Inset rows start 10 pt below the top.
      click(
        graph, surface: surface, at: Point(x: 100, y: rowCenterY(index, top: 10)),
        timestamp: timestamp)
      modifiers = []
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
    }

    // A Shift-click from row 0 to row 5 adds the rows between that can be selected, and not row 2; and the same
    // from row 5 back to row 0.
    try clickRow(0, timestamp: 0)
    try clickRow(5, held: .shift, timestamp: 1)
    #expect(selection == [30, 31, 33, 34, 35])
    try clickRow(5, timestamp: 2)
    #expect(selection == [35])
    try clickRow(0, held: .shift, timestamp: 3)
    #expect(selection == [30, 31, 33, 34, 35])

    // Tab focuses row 0 and a plain click on it selects it alone; each Shift-Down extends the selection from row 0
    // to the next row that can be selected, over the rows between that can be: row 2 is left out while the
    // extension reaches past it, and row 5 is added by the last one.
    try clickRow(0, timestamp: 4)
    #expect(selection == [30])
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31, 33])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31, 33, 34])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31, 33, 34, 35])
  }

  @Test
  func
    `Home and End go to the first and the last row that can be selected, Down from a selection of several rows goes on from its last, and Shift extends it`()
    throws
  {
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let rows = (0..<20).map { Item(id: $0, name: "Row \($0)") }
    let graph = ViewGraph()
    let surface = graph.addSurface(
      List(rows, selection: binding) { item in
        Text(item.name).selectionDisabled(item.id == 0 || item.id == 19 || item.id % 2 == 1)
      })
    _ = graph.render(surface: surface, in: surfaceSize)

    // Tab focuses the first row that can be selected, row 2, as rows 0 and 1 cannot be. With nothing selected,
    // Home goes to the first row that can be and End to the last, which are rows 2 and 18 here; Down at the end
    // keeps the selection, as there is no row after it that can be selected.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .home))
    #expect(selection == [2])
    #expect(graph.sendKey(surface: surface, .end))
    #expect(selection == [18])
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == [18])
    #expect(graph.sendKey(surface: surface, .up))
    #expect(selection == [16])

    // A click on row 4 selects it and makes it the anchor; the focus stays on row 2, which is not selected, so
    // Shift-Down goes on from the last selected row, to row 6 as row 5 cannot be selected, and extends the
    // selection from the anchor over the rows between that can be selected, leaving row 5 out as a Shift-click does.
    click(graph, surface: surface, at: Point(x: 100, y: rowCenterY(4, top: 10)), timestamp: 0)
    #expect(selection == [4])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [4, 6])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [4, 6, 8])
    // A plain Down replaces the selection with the next row after the last selected one.
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == [10])
    #expect(graph.sendKey(surface: surface, .end))
    #expect(selection == [18])
    #expect(graph.sendKey(surface: surface, .home))
    #expect(selection == [2])
  }

  @Test
  func
    `Shift-Down and Shift-Up after one another go on extending a selection that holds the focused row, which keeps the focus`()
  {
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let graph = ViewGraph()
    let surface = graph.addSurface(
      List(items, selection: binding) { item in Text(item.name) })
    _ = graph.render(surface: surface, in: surfaceSize)

    // Tab focuses row 0 and Home selects it. Each Shift-Down extends the selection one row further from row 0, which
    // stays selected and focused throughout: the second and the third go on from where the one before ended.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .home))
    #expect(selection == [30])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31, 32])
    #expect(graph.sendKey(surface: surface, .down, shift: true))
    #expect(selection == [30, 31, 32, 33])

    // Tab four times focuses row 3 and a click selects row 4. Each Shift-Up extends the selection one row further up
    // over the focused row 3, which the first of them selects: the third reaches row 1, not row 2 again.
    let up = graph.addSurface(
      List(items, selection: binding) { item in Text(item.name) })
    _ = graph.render(surface: up, in: surfaceSize)
    for _ in 0..<4 {
      #expect(graph.sendKey(surface: up, .tab))
    }
    click(graph, surface: up, at: Point(x: 100, y: rowCenterY(4, top: 10)), timestamp: 0)
    #expect(selection == [34])
    #expect(graph.sendKey(surface: up, .up, shift: true))
    #expect(selection == [33, 34])
    #expect(graph.sendKey(surface: up, .up, shift: true))
    #expect(selection == [32, 33, 34])
    #expect(graph.sendKey(surface: up, .up, shift: true))
    #expect(selection == [31, 32, 33, 34])
  }

  @Test
  func
    `an inactive window draws the selection in a neutral gray with the primary label text and badge`()
    throws
  {
    let graph = ViewGraph()
    var selection: Set<Int> = [31]
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let rows = items.map { item in Item(id: item.id, name: item.name, unread: item.id - 29) }
    for scheme in ColorScheme.allCases {
      let theme = SequoiaTheme(colorScheme: scheme)
      let surface = graph.addSurface(
        List(rows, selection: binding) { item in Text(item.name).badge(item.unread) }
          .listStyle(.sidebar),
        environment: themed(theme))
      _ = graph.render(surface: surface, in: surfaceSize)
      let activeOps = graph.drawOps(for: surface)
      #expect(
        fills(of: theme.colors.accent, in: activeOps) == [Rect(x: 5, y: 24, width: 290, height: 24)]
      )
      #expect(
        texts(in: activeOps).first { $0.string == "Item 1" }?.style.color
          == theme.colors.labelOnAccent)

      graph.updateSurfaceEnvironment(surface) { $0.appearsActive = false }
      _ = graph.update()
      _ = graph.render(surface: surface, in: surfaceSize)
      let ops = graph.drawOps(for: surface)
      // The selection is the neutral gray, with no accent anywhere, and the row's text is in the primary label
      // color; the rows that are not selected draw as before.
      #expect(fills(of: theme.colors.accent, in: ops).isEmpty)
      #expect(
        fills(of: inactiveSelectionFill(theme), in: ops) == [
          Rect(x: 5, y: 24, width: 290, height: 24)
        ])
      #expect(
        texts(in: ops).first { $0.string == "Item 1" }?.style.color == theme.colors.labelPrimary)
      #expect(
        texts(in: ops).first { $0.string == "Item 0" }?.style.color == theme.colors.labelPrimary)
      // Every badge is the capsule of an unselected row, 4 pt below its row's top.
      #expect(
        capsuleFills(of: theme.colors.controlFillPressed, in: ops).map(\.y)
          == [4, 28, 52, 76, 100, 124])
      #expect(capsuleFills(of: theme.colors.labelOnAccent.opacity(0.22), in: ops).isEmpty)
      #expect(
        inactiveSelectionFill(theme)
          == Color(
            red: scheme == .light ? 0xDC / 255.0 : 0x69 / 255.0,
            green: scheme == .light ? 0xDC / 255.0 : 0x69 / 255.0,
            blue: scheme == .light ? 0xDC / 255.0 : 0x69 / 255.0))
      // The tree still says which row is selected.
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(try requireNode("Row 1", tree: tree).info.value == "selected")
      graph.removeSurface(surface)
    }
  }

  // MARK: - Badges

  @Test
  func
    `a badge shows a count or a label in a capsule at the trailing edge, and a count of 0 or nil shows none`()
    throws
  {
    let graph = ViewGraph()
    let theme = SequoiaTheme.light
    let rows = [
      Item(id: 1, name: "Inbox", unread: 12),
      Item(id: 2, name: "Drafts", unread: 0),
      Item(id: 3, name: "Sent", unread: 1),
      Item(id: 4, name: "Trash"),
      Item(id: 5, name: "Archive"),
    ]
    let surface = graph.addSurface(
      List(rows) { item in
        switch item.id {
        case 1: Text(item.name).badge(item.unread)
        case 2: Text(item.name).badge(item.unread)
        case 3: Text(item.name).padding(4).badge("New")
        case 4: Text(item.name).badge(Text("Today"))
        default: Text(item.name).badge(nil as String?)
        }
      }
      .listStyle(.sidebar))
    _ = graph.render(surface: surface, in: surfaceSize)
    let ops = graph.drawOps(for: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // A badge is a capsule 16 pt tall, as wide as its text at 10 pt medium and 5 pt at each end or 16 pt, whichever
    // is wider: "12" is 12 pt wide in the default measurer, so its capsule is 22 pt; "New" 18 pt, so 28 pt;
    // "Today" 30 pt, so 40 pt. It ends 10 pt from the row's trailing edge, 4 pt below the row's top, and is a text
    // to assistive technology.
    func badge(_ text: String) throws -> Rect {
      try #require(findNode(text, in: tree)).info.bounds
    }
    #expect(try badge("12") == Rect(x: 300 - 10 - 22, y: 4, width: 22, height: 16))
    #expect(try badge("New") == Rect(x: 300 - 10 - 28, y: 48 + 4, width: 28, height: 16))
    #expect(try badge("Today") == Rect(x: 300 - 10 - 40, y: 72 + 4, width: 40, height: 16))
    #expect(findNode("0", in: tree) == nil)
    #expect(findNode("1", in: tree) == nil)
    #expect(
      nodes(labeled: "Row ", in: tree).filter { $0.info.role == .group }.map(\.info.label)
        == (0..<5).map { "Row \($0)" })
    #expect(
      capsuleFills(of: theme.colors.controlFillPressed, in: ops)
        == [try badge("12"), try badge("New"), try badge("Today")])
    let badgeTexts = texts(in: ops).filter { $0.style.size == 10 }
    #expect(badgeTexts.map(\.string) == ["12", "New", "Today"])
    #expect(badgeTexts.allSatisfy { $0.style.weight == .medium })
    #expect(badgeTexts.allSatisfy { $0.style.color == theme.colors.labelPrimary })
    // The text of the capsule sits centered: its capital letters on the capsule's middle line.
    let capsule = try badge("12")
    #expect(abs(badgeTexts[0].at.x - (capsule.x + (22 - 12) / 2)) < 1e-9)

    // The badge nearest the view wins, as an environment value set twice does: a 0 there takes an outer badge away.
    let stacked = graph.addSurface(
      List(rows) { item in Text(item.name).badge(3).badge(5) })
    _ = graph.render(surface: stacked, in: surfaceSize)
    #expect(findNode("3", in: graph.accessibilityTree(for: stacked)) != nil)
    #expect(findNode("5", in: graph.accessibilityTree(for: stacked)) == nil)
    let zeroWithin = graph.addSurface(
      List(rows) { item in Text(item.name).badge(0).badge(3) })
    _ = graph.render(surface: zeroWithin, in: surfaceSize)
    #expect(findNode("3", in: graph.accessibilityTree(for: zeroWithin)) == nil)
  }

  @Test func `a badge on a selected row takes the accent's colors while the window appears active`()
    throws
  {
    let graph = ViewGraph()
    let theme = SequoiaTheme.light
    var selection: Int? = 1
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    let rows = [Item(id: 1, name: "Inbox", unread: 12), Item(id: 2, name: "Drafts", unread: 7)]
    let surface = graph.addSurface(
      List(rows, selection: binding) { item in Text(item.name).badge(item.unread) }
        .listStyle(.sidebar))
    _ = graph.render(surface: surface, in: surfaceSize)
    let ops = graph.drawOps(for: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let inbox = try #require(findNode("Inbox", in: tree)).info.bounds
    #expect(inbox == Rect(x: 10, y: 3.5, width: 39, height: 17))
    let onAccent = theme.colors.labelOnAccent.opacity(0.22)
    // The selected row's badge is white at 22 % over the accent, its text white; the other row's badge is the
    // plain capsule with the primary label color.
    #expect(
      capsuleFills(of: onAccent, in: ops) == [Rect(x: 300 - 10 - 22, y: 4, width: 22, height: 16)])
    // "7" is 6 pt wide, so its capsule is the narrowest one, 16 pt.
    #expect(
      capsuleFills(of: theme.colors.controlFillPressed, in: ops)
        == [Rect(x: 300 - 10 - 16, y: 24 + 4, width: 16, height: 16)])
    #expect(texts(in: ops).first { $0.string == "12" }?.style.color == theme.colors.labelOnAccent)
    #expect(texts(in: ops).first { $0.string == "7" }?.style.color == theme.colors.labelPrimary)
    // The text stops short of the badge: at least the content inset, 10 pt, before it.
    let seven = try #require(findNode("7", in: tree)).info.bounds
    #expect(inbox.maxX + 10 <= seven.x)
  }

  @Test
  func
    `a badge or a selection setting inside a stack is not the row's, and one inside a Group of one view is`()
    throws
  {
    let graph = ViewGraph()
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let surface = graph.addSurface(
      List(items, selection: binding) { item in
        switch item.id {
        case 30: HStack { Text(item.name).badge(5) }
        case 31: VStack { Text(item.name).selectionDisabled(true) }
        case 32: Group { Text(item.name).badge(5) }
        default: Text(item.name)
        }
      }
      .listStyle(.plain))
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // A stack is the row, and what its content carries is its own: row 0 shows no badge, and row 1 can be selected.
    #expect(
      texts(in: graph.drawOps(for: surface)).map(\.string)
        == ["Item 0", "Item 1", "Item 2", "5", "Item 3", "Item 4", "Item 5"])
    #expect(try requireNode("Row 0", tree: tree).info.actions == [.press, .focus])
    #expect(try requireNode("Row 1", tree: tree).info.actions == [.press, .focus])
    // A Group of one view is seen through to the view, as a static List sees through it to the row.
    #expect(try requireNode("Row 2", tree: tree).info.actions == [.press, .focus])
    click(graph, surface: surface, at: Point(x: 100, y: rowCenterY(1)), timestamp: 0)
    #expect(selection == [31])

    // The same of a static List: a stack is one row whose inside is not read for a badge, and a modifier on the
    // stack itself is the row's.
    let staticList = graph.addSurface(
      List {
        HStack { Text("Inbox").badge(5) }
        VStack { Text("Drafts") }.badge(7)
      }
      .listStyle(.plain))
    _ = graph.render(surface: staticList, in: surfaceSize)
    #expect(
      texts(in: graph.drawOps(for: staticList)).map(\.string) == ["Inbox", "Drafts", "7"])
  }

  // MARK: - Context menu

  @Test
  func
    `contextMenu opens on a secondary press with the rows the selection holds, and primaryAction runs on a double-click and on Return`()
    throws
  {
    let log = MenuLog()
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    var modifiers: PrimitiveKeyModifiers = []
    let graph = ViewGraph()
    func list() -> some View {
      List(items, selection: binding) { item in
        Text(item.name).selectionDisabled(item.id == 35)
      }
      .listStyle(.sidebar)
      .environment(\.pressedKeyModifiers, modifiers)
      .contextMenu(forSelectionType: Int.self) { ids in
        Button("Open \(ids.sorted())") { log.opened = ids.sorted() }
        Button("Copy") { log.copied = ids.sorted() }
      } primaryAction: { ids in
        log.primaries.append(ids.sorted())
      }
    }
    let surface = graph.addSurface(list())
    _ = graph.render(surface: surface, in: surfaceSize)

    func clickRow(_ index: Int, timestamp: Double) throws {
      click(graph, surface: surface, at: Point(x: 100, y: rowCenterY(index)), timestamp: timestamp)
      _ = graph.render(surface: surface, in: surfaceSize)
    }
    func secondaryClickRow(_ index: Int, timestamp: Double) throws {
      secondaryClick(
        graph, surface: surface, at: Point(x: 100, y: rowCenterY(index)), timestamp: timestamp)
      _ = graph.render(surface: surface, in: surfaceSize)
    }
    func commandClickRow(_ index: Int, timestamp: Double) throws {
      modifiers = .command
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
      try clickRow(index, timestamp: timestamp)
      modifiers = []
      graph.updateSurface(surface, with: list())
      _ = graph.render(surface: surface, in: surfaceSize)
    }
    func menuItem(_ title: String) throws -> Rect {
      try requireNode(title, tree: graph.accessibilityTree(for: surface)).info.bounds
    }
    func popoverLabels() -> [String]? {
      findNode("Popover", in: graph.accessibilityTree(for: surface))?.children.map(\.info.label)
    }

    // A primary press opens nothing.
    try clickRow(1, timestamp: 0)
    #expect(popoverLabels() == nil)
    #expect(log.primaries.isEmpty)

    // A secondary press on a row that is not selected selects it first, and the menu is that row's alone: its
    // items are the menu's for [32].
    try secondaryClickRow(2, timestamp: 1)
    #expect(selection == [32])
    #expect(popoverLabels() == ["popover", "Open [32]", "Copy"])
    // The menu opens under the row, centered on it, inside the surface.
    let tree = try #require(graph.accessibilityTree(for: surface))
    let popoverBounds = try #require(findNode("Popover", in: tree)).info.bounds
    #expect((0...300).contains(popoverBounds.x))
    #expect(popoverBounds.maxX <= 300)
    #expect(abs(popoverBounds.x + popoverBounds.width / 2 - 150) < 1e-9)
    #expect(popoverBounds.y >= 72)
    // Picking an item runs it with the rows the selection holds, and closes the menu.
    try click(graph, surface: surface, at: center(of: menuItem("Copy")), timestamp: 2)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.copied == [32])
    #expect(popoverLabels() == nil)

    // With two rows selected, a secondary press on one of them keeps the selection and the menu is both rows'.
    try clickRow(0, timestamp: 3)
    try commandClickRow(2, timestamp: 4)
    #expect(selection == [30, 32])
    try secondaryClickRow(2, timestamp: 5)
    #expect(selection == [30, 32])
    #expect(popoverLabels() == ["popover", "Open [30, 32]", "Copy"])
    try click(graph, surface: surface, at: center(of: menuItem("Open [30, 32]")), timestamp: 6)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.opened == [30, 32])
    #expect(popoverLabels() == nil)

    // A secondary press on a row whose selection is disabled opens nothing and selects nothing.
    try secondaryClickRow(5, timestamp: 7)
    #expect(selection == [30, 32])
    #expect(popoverLabels() == nil)
    // A secondary press on a row that is not selected selects it alone, replacing the selection; a press outside
    // the menu closes it, as a popover's does.
    try secondaryClickRow(4, timestamp: 8)
    #expect(selection == [34])
    #expect(popoverLabels() == ["popover", "Open [34]", "Copy"])
    click(graph, surface: surface, at: Point(x: 100, y: 230), timestamp: 9)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(popoverLabels() == nil)

    // A double-click runs the primary action with the selection, the row having been selected by the first click.
    doubleClick(graph, surface: surface, at: Point(x: 100, y: rowCenterY(1)), timestamp: 10)
    #expect(selection == [31])
    #expect(log.primaries == [[31]])

    // Return on a row with the keyboard focus runs the primary action with the rows the selection holds, whichever
    // row has the focus: Tab focuses row 0, which is not selected, and Return runs it with row 1 alone.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(selection == [31])
    #expect(log.primaries == [[31], [31]])
    // Down moves the selection on from row 1, which is selected, to row 2, the focus staying on row 0; Return on
    // row 0 runs it with row 2.
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selection == [32])
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.primaries == [[31], [31], [32]])
    // Where nothing is selected, Return selects the focused row first, as a click on it does, and runs it with that
    // row.
    selection = []
    graph.updateSurface(surface, with: list())
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(selection == [30])
    #expect(log.primaries == [[31], [31], [32], [30]])
    #expect(log.copied == [32])
  }

  @Test
  func
    `a contextMenu on a list without a selection binding adds nothing, and a plain menu opens on no row`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      List(items) { item in Text(item.name) }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: Int.self) { _ in Button("Copy") { log.copied = [1] } })
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = graph.accessibilityTree(for: surface)
    #expect(try requireNode("Row 0", tree: tree).info.actions.isEmpty)
    secondaryClick(graph, surface: surface, at: Point(x: 100, y: rowCenterY(0)))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(findNode("Popover", in: graph.accessibilityTree(for: surface)) == nil)
    doubleClick(graph, surface: surface, at: Point(x: 100, y: rowCenterY(0)), timestamp: 1)
    #expect(log.copied.isEmpty)
  }

  // MARK: - Static content

  @Test
  func `a List of static content has a row for each view, and for a Section's header and footer`()
    throws
  {
    let list = List {
      Section {
        Text("Inbox")
        ForEach(0..<2) { Text("Folder \($0)") }
      } header: {
        Text("Mail")
      } footer: {
        Text("Synced")
      }
      Text("Trash")
    }
    .listStyle(.sidebar)
    let mounted = mountStatic(list)
    let tree = try #require(mounted.graph.accessibilityTree(for: mounted.surface))
    #expect(
      texts(in: mounted.graph.drawOps(for: mounted.surface)).map(\.string)
        == ["Mail", "Inbox", "Folder 0", "Folder 1", "Synced", "Trash"])
    #expect(nodes(labeled: "Row ", in: tree).filter { $0.info.actions.isEmpty }.count == 6)
    let header = try #require(
      texts(in: mounted.graph.drawOps(for: mounted.surface)).first { $0.string == "Mail" })
    #expect(header.style.size == 12)
    #expect(header.style.weight == .semibold)
    #expect(header.style.color == SequoiaTheme(colorScheme: .light).colors.labelSecondary)
  }

  @Test func `a static List selects one row by its tag, and never a header or a row without one`()
    throws
  {
    var selection: String?
    let binding = Binding<String?>(get: { selection }, set: { selection = $0 })
    let mounted = mountStatic(
      List(selection: binding) {
        Section("Mail") {
          Text("Inbox").tag("inbox")
          Text("Plain")
          Text("Sent").tag("sent")
        }
      }
      .listStyle(.plain))
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(1)))
    #expect(selection == "inbox")
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(0)), timestamp: 1)
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(2)), timestamp: 2)
    #expect(selection == "inbox")
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(3)), timestamp: 3)
    #expect(selection == "sent")
  }

  @Test func `a static List selects several ForEach elements by their ids, across Sections`() throws
  {
    var selection: Set<Int> = []
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    func list(_ modifiers: PrimitiveKeyModifiers) -> some View {
      List(selection: binding) {
        Section("A") {
          ForEach(0..<2) { Text("A\($0)") }
        }
        Section("B") {
          ForEach(items) { Text($0.name) }
        }
      }
      .listStyle(.plain)
      .environment(\.pressedKeyModifiers, modifiers)
    }
    let mounted = mountStatic(list([]))
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(1)))
    #expect(selection == [0])
    mounted.graph.updateSurface(mounted.surface, with: list(.shift))
    _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(4)), timestamp: 1)
    // The header of the second section, between them, is not selected.
    #expect(selection == [0, 1, 30])
  }

  @Test func `selectionDisabled and badge around a Section or on a row hold in a static List`()
    throws
  {
    var selection: Int?
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    let mounted = mountStatic(
      List(selection: binding) {
        Section {
          Text("Locked").tag(1)
        }
        .selectionDisabled()
        Text("Off").tag(2).selectionDisabled()
        Text("New").tag(3).badge(7)
        ForEach(4..<6) { Text("Row \($0)") }.badge("x")
      }
      .listStyle(.plain))
    for (row, timestamp) in [(0, 0.0), (1, 1.0)] {
      click(
        mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(row)),
        timestamp: timestamp)
    }
    #expect(selection == nil)
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(2)), timestamp: 2)
    #expect(selection == 3)
    _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
    #expect(
      texts(in: mounted.graph.drawOps(for: mounted.surface)).map(\.string)
        == ["Locked", "Off", "New", "7", "Row 4", "x", "Row 5", "x"])
  }

  @Test
  func `a static List mounts a ForEach's rows in view alone, and reads no body outside the graph`()
    throws
  {
    var made: [Int] = []
    let list = List {
      EnvironmentRow()
      ForEach(0..<100_000) { index -> Text in
        made.append(index)
        return Text("Row \(index)")
      }
    }
    .listStyle(.plain)
    let mounted = mountStatic(list)
    #expect(
      texts(in: mounted.graph.drawOps(for: mounted.surface)).first?.string == "Environment active")
    #expect(Set(made).count <= 13)
  }

  @Test func `ScrollViewProxy scrolls a static List to a ForEach element by its id`() throws {
    var proxy: ScrollViewProxy?
    let mounted = mountStatic(
      ScrollViewReader { reader -> List<ListContentRows, ListRowKey, AnyView> in
        proxy = reader
        return List {
          Text("Top")
          ForEach(0..<12) { Text("Row \($0)") }
        }
      }
      .listStyle(.plain))
    // Row 9 is the eleventh of the list: mounted below the viewport, as an overscan row.
    proxy?.scrollTo(9)
    _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
    _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
    let last = try #require(
      texts(in: mounted.graph.drawOps(for: mounted.surface)).first { $0.string == "Row 9" })
    #expect(last.at.y < surfaceSize.height)
  }

  @Test
  func
    `a static List reads if, if else, Group and a ForEach of ifs, each branch's rows with their own state`()
    throws
  {
    var selection: Int?
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    func list(_ first: Bool) -> some View {
      List(selection: binding) {
        if first {
          Remember(name: "first")
        } else {
          Remember(name: "second")
        }
        Group {
          Text("Grouped")
        }
        .selectionDisabled()
        ForEach(0..<4) { index in
          if index.isMultiple(of: 2) { Text("Even \(index)") }
        }
      }
      .listStyle(.plain)
    }
    let mounted = mountStatic(list(true))
    func shown() -> [String] {
      _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
      return texts(in: mounted.graph.drawOps(for: mounted.surface)).map(\.string)
    }
    #expect(shown() == ["first", "Grouped", "Even 0", "Even 2"])
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(1)))
    #expect(selection == nil)
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(3)), timestamp: 1)
    #expect(selection == 2)
    mounted.graph.updateSurface(mounted.surface, with: list(false))
    _ = shown()
    #expect(shown() == ["second", "Grouped", "Even 0", "Even 2"])
  }

  @Test func `a stack is one row of a static List, and a tag inside it does not tag the row`()
    throws
  {
    var selection: Int?
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    let mounted = mountStatic(
      List(selection: binding) {
        LazyVStack {
          ForEach(0..<1) { Text("Lazy \($0)") }
        }
        VStack {
          Text("Inner").tag(7)
        }
      }
      .listStyle(.plain))
    let tree = try #require(mounted.graph.accessibilityTree(for: mounted.surface))
    #expect(nodes(labeled: "Row ", in: tree).count == 2)
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(1)))
    #expect(selection == nil)
  }

  @Test func `a tag of another type than the selection's leaves a ForEach row unselectable`() throws
  {
    var selection: Int?
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    let mounted = mountStatic(
      List(selection: binding) {
        ForEach(0..<2) { Text("Row \($0)").tag("row") }
      }
      .listStyle(.plain))
    click(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(1)))
    #expect(selection == nil)
  }

  @Test func `a ForEach whose views are AnyViews of differing shapes is read whole`() throws {
    let list = List {
      ForEach(0..<40) { index in
        index == 30 ? AnyView(EmptyView()) : AnyView(Text("Row \(index)"))
      }
      Text("End")
    }
    #expect(list.data.count == 40)
  }

  @Test func `a badge around a Section is its rows' and not its header's or footer's`() throws {
    let mounted = mountStatic(
      List {
        Section {
          Text("Inbox")
        } header: {
          Text("Mail")
        } footer: {
          Text("Synced")
        }
        .badge(3)
      }
      .listStyle(.plain))
    #expect(
      texts(in: mounted.graph.drawOps(for: mounted.surface)).map(\.string)
        == ["Mail", "Inbox", "3", "Synced"])
  }

  @Test func `a static List's context menu and primaryAction are given the selection's values`()
    throws
  {
    var selection: Set<String> = []
    let binding = Binding<Set<String>>(get: { selection }, set: { selection = $0 })
    var primaries: [Set<String>] = []
    let mounted = mountStatic(
      List(selection: binding) {
        Text("Inbox").tag("inbox")
        Text("Sent").tag("sent")
      }
      .listStyle(.plain)
      .contextMenu(forSelectionType: String.self) { ids in
        Button("Open \(ids.sorted())") {}
      } primaryAction: { ids in
        primaries.append(ids)
      })
    secondaryClick(mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(1)))
    _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
    #expect(selection == ["sent"])
    #expect(
      findNode("Popover", in: mounted.graph.accessibilityTree(for: mounted.surface))?.children.map(
        \.info.label) == ["popover", "Open [\"sent\"]"])
    click(mounted.graph, surface: mounted.surface, at: Point(x: 250, y: 230), timestamp: 1)
    _ = mounted.graph.render(surface: mounted.surface, in: surfaceSize)
    doubleClick(
      mounted.graph, surface: mounted.surface, at: Point(x: 50, y: rowCenterY(0)), timestamp: 2)
    #expect(primaries == [["inbox"]])
  }

  @Test
  func
    `a static List ends the program on a modifier around several rows that is not of the environment`()
    async throws
  {
    let result = await #expect(
      processExitsWith: .failure, observing: [\.standardErrorContent]
    ) {
      await MainActor.run {
        _ = mountStatic(
          List {
            Group {
              Text("A")
              Text("B")
            }
            .padding()
          })
      }
    }
    let message = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
    #expect(message.contains("only modifiers that change the environment"))
  }
}

private struct EnvironmentRow: View {
  @Environment(\.appearsActive) private var appearsActive

  var body: some View {
    Text("Environment \(appearsActive ? "active" : "inactive")")
  }
}

@MainActor
private func mountStatic<V: View>(_ view: V) -> (graph: ViewGraph, surface: SurfaceID) {
  let graph = ViewGraph()
  let surface = graph.addSurface(view, environment: themed(SequoiaTheme(colorScheme: .light)))
  _ = graph.render(surface: surface, in: surfaceSize)
  return (graph, surface)
}

private struct Remember: View {
  var name: String
  @State private var remembered: String?

  var body: some View {
    Text(remembered ?? name).onAppear { remembered = name }
  }
}
