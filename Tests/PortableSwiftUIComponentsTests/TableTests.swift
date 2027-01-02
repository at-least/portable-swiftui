import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private struct Person: Identifiable {
  var id: Int
  var name: String
  var age: Int
  var city: String?
}

private func findAccessibilityNode(label: String, in root: AccessibilityNode) -> AccessibilityNode?
{
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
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

/// The node labeled `label` under `tree`, or the test ends saying that none is.
private func requireNode(_ label: String, tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    tree.flatMap { findAccessibilityNode(label: label, in: $0) },
    "no accessibility node is labeled \"\(label)\"")
}

private func fills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let fillColor) = op, fillColor == color else { return nil }
    return rect
  }
}

private func texts(in ops: [DrawOp]) -> [(
  string: String, style: TextStyle, at: Point, width: Double
)] {
  ops.compactMap { op in
    guard case .text(let string, let style, let at, let width) = op else { return nil }
    return (string, style, at, width)
  }
}

@MainActor
private func click(_ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double = 0) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.1))
}

/// The y of the middle of the row at `index` of a table at the top of its surface: under the 28 pt header, each row
/// 24 pt tall.
private func rowCenterY(_ index: Int) -> Double {
  28 + 24 * Double(index) + 12
}

/// The colors a `Table` draws a `scheme` in, as its docs name them: the grid, selection and alternating row colors.
private func tableGridColor(_ scheme: ColorScheme) -> Color {
  let gray = scheme == .light ? 0xE6 / 255.0 : 0x1A / 255.0
  return Color(red: gray, green: gray, blue: gray)
}

private func tableSelectedFill(_ scheme: ColorScheme) -> Color {
  scheme == .light
    ? Color(red: 0, green: 0x0064 / 255.0, blue: 0xE1 / 255.0)
    : Color(red: 0, green: 0x59 / 255.0, blue: 0xD1 / 255.0)
}

private func tableAlternatingFill(_ theme: SequoiaTheme) -> Color {
  if theme.colorScheme == .light {
    return Color(red: 0xF4 / 255.0, green: 0xF5 / 255.0, blue: 0xF5 / 255.0)
  }
  let t = 0.047
  let base = theme.colors.controlBackground
  return Color(
    red: base.red * (1 - t) + 1 * t,
    green: base.green * (1 - t) + 1 * t,
    blue: base.blue * (1 - t) + 1 * t,
    opacity: base.opacity * (1 - t) + 1 * t)
}

/// A row's fill when it is neither selected nor alternating: `SequoiaColors.controlBackground`.
private func tableRowFill(_ theme: SequoiaTheme) -> Color {
  theme.colors.controlBackground
}

private let people = [
  Person(id: 3, name: "Cara", age: 41, city: "Taipei"),
  Person(id: 1, name: "Abe", age: 28, city: nil),
  Person(id: 4, name: "Dan", age: 28, city: "Osaka"),
  Person(id: 2, name: "Bo", age: 35, city: "Taipei"),
]

/// How many elements of a `CountedRows` were read.
private final class ReadCounter {
  var elements = 0
}

/// Rows of a table that count each element of them read.
private struct CountedRows: RandomAccessCollection {
  var rows: [Person]
  var reads: ReadCounter

  var startIndex: Int { 0 }
  var endIndex: Int { rows.count }

  subscript(position: Int) -> Person {
    reads.elements += 1
    return rows[position]
  }
}

@MainActor
struct TableTests {
  // MARK: - Sorting

  @Test func `KeyPathComparator sorts forward and reverse, with nil before every value`() {
    let byAge = KeyPathComparator<Person>(\.age)
    let byAgeDescending = KeyPathComparator<Person>(\.age, order: .reverse)
    let byCity = KeyPathComparator<Person>(\.city)

    #expect(byAge.order == .forward)
    #expect(byAge.compare(people[0], people[1]) == false)
    #expect(byAge.compare(people[1], people[0]) == true)
    #expect(byAge.compare(people[1], people[2]) == false)
    #expect(byAgeDescending.compare(people[0], people[1]) == true)
    #expect(byAgeDescending.compare(people[1], people[0]) == false)

    #expect(byAge.sorted(people).map(\.id) == [1, 4, 2, 3])
    #expect(byAgeDescending.sorted(people).map(\.id) == [3, 2, 1, 4])
    // nil comes before every value in forward order, and after them in reverse.
    #expect(byCity.sorted(people).map(\.id) == [1, 4, 3, 2])
    #expect(
      KeyPathComparator<Person>(\.city, order: .reverse).sorted(people).map(\.id) == [3, 2, 4, 1])

    // Two comparators are equal when their key paths and orders are.
    #expect(byAge == KeyPathComparator<Person>(\.age, order: .forward))
    #expect(byAge != byAgeDescending)
    #expect(byAge != KeyPathComparator<Person>(\.name))
    #expect(Set([byAge, KeyPathComparator<Person>(\.age), byAgeDescending]).count == 2)

    // sorted(using:) orders by the first comparator that tells two elements apart.
    #expect(
      people.sorted(using: [byAge, KeyPathComparator(\.name)]).map(\.id) == [1, 4, 2, 3])
    #expect(
      people.sorted(using: [KeyPathComparator(\.age), KeyPathComparator(\.name, order: .reverse)])
        .map(\.id) == [4, 1, 2, 3])
    #expect(people.sorted(using: []).map(\.id) == people.map(\.id))
  }

  // MARK: - Sorting through the header

  @Test
  func
    `clicking a column header sorts by it forward, toggles to reverse, and promotes another column to primary`()
    throws
  {
    var sortOrder: [KeyPathComparator<Person>] = []
    let binding = Binding<[KeyPathComparator<Person>]>(
      get: { sortOrder }, set: { sortOrder = $0 })
    let graph = ViewGraph()
    let size = Size(width: 400, height: 240)
    func table() -> some View {
      Table(people, sortOrder: binding) {
        TableColumn("Name", value: \.name).width(120)
        TableColumn("Age", value: \.ageText, sortUsing: \.age).width(140)
        TableColumn("City") { person in Text(person.city ?? "—") }
      }
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)

    func header(_ title: String) throws -> AccessibilityNode {
      try requireNode(title, tree: graph.accessibilityTree(for: surface))
    }
    // An app rebuilds its table as the binding it handed over changes, as a @State or an @Observable property would.
    func clickHeader(_ title: String, at x: Double, timestamp: Double) throws {
      click(graph, surface: surface, at: Point(x: x, y: 14), timestamp: timestamp)
      graph.updateSurface(surface, with: table())
      _ = graph.render(surface: surface, in: size)
    }

    // Before any click nothing is sorted: the sortable headers are buttons naming no order, and the one without a
    // sort key is a text that cannot be pressed.
    #expect(sortOrder.isEmpty)
    #expect(try header("Name").info.role == .button)
    #expect(try header("Name").info.actions == [.press])
    #expect(try header("Name").info.value == nil)
    #expect(try header("Age").info.value == nil)
    #expect(try header("City").info.role == .staticText)
    #expect(try header("City").info.actions.isEmpty)

    // A first click sorts by the column forward, by the property sortUsing: names.
    try clickHeader("Age", at: 190, timestamp: 0)
    #expect(sortOrder == [KeyPathComparator<Person>(\.age)])
    #expect(try header("Age").info.value == "forward")
    #expect(try header("Name").info.value == nil)

    // A second click on the primary column reverses it.
    try clickHeader("Age", at: 190, timestamp: 1)
    #expect(sortOrder == [KeyPathComparator<Person>(\.age, order: .reverse)])
    #expect(try header("Age").info.value == "reverse")

    // A click on another sortable column makes it the primary, the others following it.
    try clickHeader("Name", at: 60, timestamp: 2)
    #expect(
      sortOrder == [
        KeyPathComparator<Person>(\.name), KeyPathComparator<Person>(\.age, order: .reverse),
      ])
    #expect(try header("Name").info.value == "forward")
    #expect(try header("Age").info.value == nil)

    // Promoting a column that follows puts it first in forward order, wherever it was.
    try clickHeader("Age", at: 190, timestamp: 3)
    #expect(
      sortOrder == [
        KeyPathComparator<Person>(\.age), KeyPathComparator<Person>(\.name),
      ])

    // A column without a sort key sorts nothing.
    try clickHeader("City", at: 330, timestamp: 4)
    #expect(sortOrder.count == 2)
    #expect(try header("City").info.value == nil)

    // The chevron is on the primary sorted column alone, after the title, pointing up for forward and down for
    // reverse: the chevron of `SequoiaGlyphs`, in a box 7 pt wide and 3.5 pt tall about the header's middle, its two
    // legs starting at its point, the top of the box pointing up and the bottom of it pointing down, half of a leg's
    // thickness inside.
    func chevronPoints(near title: String) throws -> [Point] {
      let cell = try header(title).info.bounds
      let ops = graph.drawOps(for: surface)
      var points: [Point] = []
      for (index, op) in ops.enumerated() where index + 2 < ops.count {
        guard case .translate(let x, let y) = op, cell.contains(Point(x: x, y: y)),
          case .rotate = ops[index + 1], case .fillRoundedRect = ops[index + 2]
        else { continue }
        points.append(Point(x: x, y: y))
      }
      return points
    }
    let radius = 7.0 / 6 / 2
    let up = 14 - 1.75 + radius
    let down = 14 + 1.75 - radius
    try clickHeader("Name", at: 60, timestamp: 5)
    #expect(try header("Name").info.value == "forward")
    let forwardPoints = try chevronPoints(near: "Name")
    #expect(forwardPoints.map(\.y) == [up, up])
    #expect(forwardPoints.allSatisfy { $0.x > 6 + 26.4 && $0.x < 120 - 6 })
    #expect(try chevronPoints(near: "Age").isEmpty)
    try clickHeader("Name", at: 60, timestamp: 6)
    #expect(try header("Name").info.value == "reverse")
    #expect(try chevronPoints(near: "Name").map(\.y) == [down, down])
    try clickHeader("Age", at: 190, timestamp: 7)
    #expect(try chevronPoints(near: "Name").isEmpty)
    #expect(try chevronPoints(near: "Age").map(\.y) == [up, up])

    // The table does not sort its rows: they stay in the order of the data, whichever column is sorted.
    let tree = graph.accessibilityTree(for: surface)
    #expect(
      try requireNode("Row 0", tree: tree).children.map(\.info.label) == ["Cara", "41", "Taipei"])
    #expect(try requireNode("Row 1", tree: tree).children.map(\.info.label) == ["Abe", "28", "—"])
  }

  @Test func `a column header sorts nothing where the table has no sortOrder binding`() throws {
    let graph = ViewGraph()
    let size = Size(width: 300, height: 200)
    let surface = graph.addSurface(
      Table(people) {
        TableColumn("Name", value: \.name)
        TableColumn("Age", value: \.ageText, sortUsing: \.age)
      })
    _ = graph.render(surface: surface, in: size)

    let tree = graph.accessibilityTree(for: surface)
    #expect(try requireNode("Name", tree: tree).info.role == .staticText)
    #expect(try requireNode("Name", tree: tree).info.actions.isEmpty)
    click(graph, surface: surface, at: Point(x: 75, y: 14))
    _ = graph.render(surface: surface, in: size)
    #expect(try requireNode("Name", tree: graph.accessibilityTree(for: surface)).info.value == nil)
  }

  // MARK: - Column widths

  @Test
  func `column widths honor fixed and range columns and share the remainder among flexible ones`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Table(people) {
        TableColumn("Fixed", value: \.name).width(100)
        TableColumn("Ranged", value: \.name).width(min: 50, ideal: 80, max: 120)
        TableColumn("Flex", value: \.name)
        TableColumn("AtLeast", value: \.ageText).width(min: 60)
      })

    func render(_ width: Double) throws -> [AccessibilityNode] {
      _ = graph.render(surface: surface, in: Size(width: width, height: 240))
      let tree = graph.accessibilityTree(for: surface)
      return try ["Fixed", "Ranged", "Flex", "AtLeast"].map { try requireNode($0, tree: tree) }
    }

    // With room to spare the fixed column keeps its width, the ranged column grows to its max, and the flexible
    // columns share what is left equally.
    var headers = try render(600)
    #expect(headers.map(\.info.bounds.width) == [100, 120, 160, 220])
    #expect(headers.map(\.info.bounds.x) == [0, 100, 220, 380])
    #expect(headers.allSatisfy { $0.info.bounds.height == 28 && $0.info.bounds.y == 0 })

    // Less room: the ranged column still reaches its max, and the flexible columns split the rest.
    headers = try render(400)
    #expect(headers.map(\.info.bounds.width) == [100, 120, 60, 120])

    // Not enough room for the starting widths: the ranged column gives up width down to its min, and a flexible
    // column that has no minimum goes to 0.
    headers = try render(210)
    #expect(headers.map(\.info.bounds.width) == [100, 50, 0, 60])

    // Below the minimums the columns stay at them and together are wider than the table.
    headers = try render(200)
    #expect(headers.map(\.info.bounds.width) == [100, 50, 0, 60])

    // The cells of a row sit under their headers, inset from the column's leading edge.
    _ = graph.render(surface: surface, in: Size(width: 600, height: 240))
    let tree = graph.accessibilityTree(for: surface)
    let row0 = try requireNode("Row 0", tree: tree)
    #expect(row0.info.bounds == Rect(x: 0, y: 28, width: 600, height: 24))
    #expect(row0.children.map(\.info.bounds.x) == [6, 106, 226, 386])
    // Each cell's text is as wide as its text, a line of 13 pt being 17 pt tall, and centered in the row.
    #expect(row0.children.map(\.info.bounds.y) == Array(repeating: 31.5, count: 4))
    #expect(row0.children.map(\.info.bounds.width) == [31.2, 31.2, 31.2, 15.6])
    // A hairline of the grid color runs down the trailing edge of every column but the last, and one under the header.
    let grid = tableGridColor(.light)
    #expect(
      fills(of: grid, in: graph.drawOps(for: surface)) == [
        Rect(x: 100, y: 0, width: 1, height: 28), Rect(x: 220, y: 0, width: 1, height: 28),
        Rect(x: 380, y: 0, width: 1, height: 28), Rect(x: 0, y: 27, width: 600, height: 1),
      ])
  }

  // MARK: - Selection

  @Test func `a click selects one row and a Command-click on the selected row selects none`() throws
  {
    var selection: Int? = nil
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    var modifiers: PrimitiveKeyModifiers = []
    let graph = ViewGraph()
    let size = Size(width: 300, height: 240)
    func table() -> some View {
      Table(people, selection: binding) {
        TableColumn("Name", value: \.name).width(200)
      }
      .environment(\.pressedKeyModifiers, modifiers)
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)

    func row(_ index: Int) throws -> AccessibilityNode {
      try requireNode("Row \(index)", tree: graph.accessibilityTree(for: surface))
    }
    func clickRow(_ index: Int, timestamp: Double) throws {
      click(graph, surface: surface, at: Point(x: 50, y: rowCenterY(index)), timestamp: timestamp)
      _ = graph.render(surface: surface, in: size)
    }
    func pressWith(_ held: PrimitiveKeyModifiers, _ body: () throws -> Void) rethrows {
      modifiers = held
      graph.updateSurface(surface, with: table())
      _ = graph.render(surface: surface, in: size)
      try body()
      modifiers = []
      graph.updateSurface(surface, with: table())
      _ = graph.render(surface: surface, in: size)
    }

    // Every row can be pressed and none is selected.
    #expect(selection == nil)
    for index in people.indices {
      #expect(try row(index).info.role == .group)
      #expect(try row(index).info.actions == [.press])
      #expect(try row(index).info.value == nil)
    }

    try clickRow(2, timestamp: 0)
    #expect(selection == 4)
    #expect(try row(2).info.value == "selected")
    #expect(try row(1).info.value == nil)

    try clickRow(0, timestamp: 1)
    #expect(selection == 3)
    #expect(try row(0).info.value == "selected")
    #expect(try row(2).info.value == nil)

    // A Command-click on the selected row selects none; on another row it selects that row.
    try pressWith(.command) {
      try clickRow(0, timestamp: 2)
      #expect(selection == nil)
      #expect(try row(0).info.value == nil)
      try clickRow(3, timestamp: 3)
      #expect(selection == 2)
    }

    // A Shift-click is a click where one row is selected.
    try pressWith(.shift) {
      try clickRow(1, timestamp: 4)
      #expect(selection == 1)
    }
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
    let rows = (0..<20).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }
    let size = Size(width: 300, height: 240)
    func table() -> some View {
      Table(rows, selection: binding) {
        TableColumn("Name", value: \.name).width(200)
      }
      .environment(\.pressedKeyModifiers, modifiers)
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)

    func selectedLabels() throws -> [String] {
      let tree = try #require(graph.accessibilityTree(for: surface))
      return nodes(labeled: "Row ", in: tree)
        .filter { $0.info.value == "selected" }
        .map(\.info.label)
    }
    func clickRow(_ index: Int, timestamp: Double) throws {
      click(graph, surface: surface, at: Point(x: 50, y: rowCenterY(index)), timestamp: timestamp)
      _ = graph.render(surface: surface, in: size)
    }
    func held(_ held: PrimitiveKeyModifiers, click index: Int, timestamp: Double) throws {
      modifiers = held
      graph.updateSurface(surface, with: table())
      _ = graph.render(surface: surface, in: size)
      try clickRow(index, timestamp: timestamp)
      modifiers = []
      graph.updateSurface(surface, with: table())
      _ = graph.render(surface: surface, in: size)
    }

    // A click selects that row alone.
    try clickRow(1, timestamp: 0)
    #expect(selection == [1])
    #expect(try selectedLabels() == ["Row 1"])

    // A Command-click adds a row, and takes one out that is in.
    try held(.command, click: 3, timestamp: 1)
    #expect(selection == [1, 3])
    #expect(try selectedLabels() == ["Row 1", "Row 3"])
    try held(.command, click: 1, timestamp: 2)
    #expect(selection == [3])

    // A Shift-click adds the rows from the one last clicked, whichever key was held then, to this one.
    try held(.shift, click: 5, timestamp: 3)
    #expect(selection == [1, 2, 3, 4, 5])
    #expect(try selectedLabels() == ["Row 1", "Row 2", "Row 3", "Row 4", "Row 5"])

    // A plain click starts over, and a Shift-click from it reaches backwards too.
    try clickRow(6, timestamp: 4)
    #expect(selection == [6])
    try held(.shift, click: 4, timestamp: 5)
    #expect(selection == [4, 5, 6])

    // Where the app set the selection and nothing was clicked yet, a Shift-click extends from the first selected row.
    selection = [2]
    let appSurface = graph.addSurface(table())
    _ = graph.render(surface: appSurface, in: size)
    modifiers = .shift
    graph.updateSurface(appSurface, with: table())
    click(graph, surface: appSurface, at: Point(x: 50, y: rowCenterY(6)), timestamp: 6)
    #expect(selection == [2, 3, 4, 5, 6])
  }

  @Test func `a click selects nothing where the table has no selection binding`() throws {
    let graph = ViewGraph()
    let size = Size(width: 300, height: 200)
    let surface = graph.addSurface(
      Table(people) {
        TableColumn("Name", value: \.name)
      })
    _ = graph.render(surface: surface, in: size)
    let tree = graph.accessibilityTree(for: surface)
    #expect(try requireNode("Row 0", tree: tree).info.actions.isEmpty)
    click(graph, surface: surface, at: Point(x: 50, y: rowCenterY(0)))
    _ = graph.render(surface: surface, in: size)
    #expect(try requireNode("Row 0", tree: graph.accessibilityTree(for: surface)).info.value == nil)
  }

  // MARK: - Virtualization

  @Test func `scrollTo reaches a row of a table by its id`() throws {
    let graph = ViewGraph()
    let rows = (0..<1_000).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }
    let size = Size(width: 400, height: 240)
    let surface = graph.addSurface(
      ScrollViewReader { proxy in
        VStack(spacing: 0) {
          Button("Jump") { proxy.scrollTo(9, anchor: .top) }
          Table(rows) {
            TableColumn("Name", value: \.name)
          }
        }
      })
    _ = graph.render(surface: surface, in: size)
    let button = try requireNode("Jump", tree: graph.accessibilityTree(for: surface))
    click(
      graph, surface: surface,
      at: Point(
        x: button.info.bounds.x + button.info.bounds.width / 2,
        y: button.info.bounds.y + button.info.bounds.height / 2))
    _ = graph.render(surface: surface, in: size)
    // Row 9 is mounted as overscan, and at the top of the viewport it brings the rows after it.
    _ = try requireNode("Row 16", tree: graph.accessibilityTree(for: surface))
  }

  @Test func `a table of 10,000 rows mounts only the rows of the viewport and the overscan`() throws
  {
    let graph = ViewGraph()
    let rows = (0..<10_000).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }
    let size = Size(width: 400, height: 240)
    let surface = graph.addSurface(
      Table(rows) {
        TableColumn("Name", value: \.name).width(200)
        TableColumn("Age", value: \.ageText)
      })
    _ = graph.render(surface: surface, in: size)

    func mountedRowNumbers() throws -> Set<Int> {
      let tree = try #require(graph.accessibilityTree(for: surface))
      var numbers: Set<Int> = []
      for node in nodes(labeled: "Row ", in: tree) {
        numbers.insert(try #require(Int(node.info.label.dropFirst(4))))
      }
      return numbers
    }

    // Under the 28 pt header the viewport is 212 pt: 9 rows of 24 pt, and 2 more mounted above and below.
    let first = try mountedRowNumbers()
    #expect(first.count == 11)
    #expect(first == Set(0...10))
    #expect(graph.mountedNodeCount(for: surface) < 300)

    // Rendering again mounts nothing more.
    graph.updateSurface(
      surface,
      with: Table(rows) {
        TableColumn("Name", value: \.name).width(200)
        TableColumn("Age", value: \.ageText)
      })
    _ = graph.render(surface: surface, in: size)
    #expect(try mountedRowNumbers() == first)

    // Scrolling far down mounts the rows there alone.
    #expect(
      graph.sendScroll(
        surface: surface, deltaX: 0, deltaY: 24 * 5_000, at: Point(x: 200, y: 100)))
    _ = graph.render(surface: surface, in: size)
    let scrolled = try mountedRowNumbers()
    #expect(scrolled.count == 13)
    #expect(scrolled == Set(4_998...5_010))
    #expect(!scrolled.contains(0))
    #expect(graph.mountedNodeCount(for: surface) < 300)

    // The rows of the viewport are where their indexes put them: row 5000 starts at the top of the viewport.
    let tree = graph.accessibilityTree(for: surface)
    #expect(
      try requireNode("Row 5000", tree: tree).info.bounds
        == Rect(x: 0, y: 28, width: 400, height: 24))
    #expect(try requireNode("Row 5001", tree: tree).info.bounds.y == 52)
    #expect(try requireNode("Row 4998", tree: tree).info.bounds.y == 28 - 48)
  }

  @Test
  func `a table reads each row of its data as it mounts the row, and no row apart from those`()
    throws
  {
    let graph = ViewGraph()
    let reads = ReadCounter()
    let rows = CountedRows(
      rows: (0..<10_000).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }, reads: reads
    )
    let size = Size(width: 400, height: 240)
    func table() -> some View {
      Table(rows) { TableColumn("Name", value: \.name).width(200) }
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)

    // Eleven rows are mounted, each read once as the list mounts it; an update reads each once more as it mounts
    // them and once as it lays them out: a few dozen reads, not one per row of the data.
    _ = try requireNode("Row 10", tree: graph.accessibilityTree(for: surface))
    #expect(reads.elements < 100)
    reads.elements = 0
    graph.updateSurface(surface, with: table())
    _ = graph.render(surface: surface, in: size)
    #expect(reads.elements > 0)
    #expect(reads.elements < 100)
  }

  @Test
  func `a table scrolled far down reads the rows it mounts there, and no row apart from those`()
    throws
  {
    let graph = ViewGraph()
    let reads = ReadCounter()
    let rows = CountedRows(
      rows: (0..<10_000).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }, reads: reads
    )
    let size = Size(width: 400, height: 240)
    func table() -> some View {
      Table(rows) { TableColumn("Name", value: \.name).width(200) }
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)

    // Scrolling to row 5,000 mounts the thirteen rows there, each read once as it is mounted: not one per row before
    // them, which read the five thousand rows above each row thirteen times over.
    reads.elements = 0
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: 24 * 5_000, at: Point(x: 200, y: 100)))
    _ = graph.render(surface: surface, in: size)
    _ = try requireNode("Row 5000", tree: graph.accessibilityTree(for: surface))
    #expect(reads.elements > 0)
    #expect(reads.elements < 100)

    // An update of the scrolled table reads the mounted rows once more as it mounts them and once as it lays them.
    reads.elements = 0
    graph.updateSurface(surface, with: table())
    _ = graph.render(surface: surface, in: size)
    #expect(reads.elements > 0)
    #expect(reads.elements < 100)
  }

  @Test func `the rows keep their list, and its scroll, when an id comes to repeat`() throws {
    let graph = ViewGraph()
    var rows = (0..<1_000).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }
    let size = Size(width: 400, height: 240)
    func table() -> some View {
      Table(rows) { TableColumn("Name", value: \.name).width(200) }
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: 24 * 500, at: Point(x: 200, y: 100)))
    _ = graph.render(surface: surface, in: size)
    let top = Rect(x: 0, y: 28, width: 400, height: 24)
    #expect(
      try requireNode("Row 500", tree: graph.accessibilityTree(for: surface)).info.bounds == top)

    // A row whose id is already among the rows is added: the list is the same list, where it was scrolled.
    rows.append(Person(id: 3, name: "Again", age: 0, city: nil))
    graph.updateSurface(surface, with: table())
    _ = graph.render(surface: surface, in: size)
    #expect(
      try requireNode("Row 500", tree: graph.accessibilityTree(for: surface)).info.bounds == top)
    #expect(
      graph.accessibilityTree(for: surface).flatMap {
        findAccessibilityNode(label: "Row 0", in: $0)
      } == nil)
  }

  @Test func `scrollTo reaches the first of the rows of an id that repeats`() throws {
    let graph = ViewGraph()
    let scores = (0..<20).map { Score(id: $0, name: "score \($0)") } + [Score(id: 5, name: "again")]
    let size = Size(width: 400, height: 240)
    let surface = graph.addSurface(
      ScrollViewReader { proxy in
        VStack(spacing: 0) {
          Button("Jump") { proxy.scrollTo(5, anchor: .top) }
          Table(scores) { TableColumn("Name", value: \.name).width(200) }
        }
      })
    _ = graph.render(surface: surface, in: size)
    // The viewport of the table starts under the button and the header, where row 0 is.
    let top = try requireNode("Row 0", tree: graph.accessibilityTree(for: surface)).info.bounds
    #expect(top == Rect(x: 0, y: 48, width: 400, height: 24))
    let button = try requireNode("Jump", tree: graph.accessibilityTree(for: surface))
    click(
      graph, surface: surface,
      at: Point(
        x: button.info.bounds.x + button.info.bounds.width / 2,
        y: button.info.bounds.y + button.info.bounds.height / 2))
    _ = graph.render(surface: surface, in: size)
    // Row 5, the first of the two of id 5, is at the top of the viewport; the second, row 20, is far below it.
    let tree = graph.accessibilityTree(for: surface)
    #expect(try requireNode("Row 5", tree: tree).info.bounds == top)
    #expect(tree.flatMap { findAccessibilityNode(label: "Row 20", in: $0) } == nil)
  }

  // MARK: - Alternating row backgrounds

  @Test func `alternating row backgrounds are on by default and off when hidden`() throws {
    let graph = ViewGraph()
    let rows = (0..<6).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }
    let size = Size(width: 300, height: 240)
    let light = SequoiaTheme.light
    let alternating = tableAlternatingFill(light)
    let plain = tableRowFill(light)
    let selected = tableSelectedFill(.light)

    func mount(_ content: some View) -> SurfaceID {
      let surface = graph.addSurface(content)
      _ = graph.render(surface: surface, in: size)
      return surface
    }
    // By default every other row, the second, fourth and so on, is filled with the alternating color over the 6 rows
    // the viewport shows; the rest with the plain row fill.
    let automatic = mount(
      Table(rows) {
        TableColumn("Name", value: \.name).width(200)
      })
    let alternatingRects = fills(of: alternating, in: graph.drawOps(for: automatic))
    #expect(
      alternatingRects == [
        Rect(x: 0, y: 28 + 24, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 3, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 5, width: 300, height: 24),
      ])
    #expect(
      fills(of: plain, in: graph.drawOps(for: automatic)) == [
        Rect(x: 0, y: 28, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 2, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 4, width: 300, height: 24),
      ])

    // .visible is the same as .automatic.
    let visible = mount(
      Table(rows) {
        TableColumn("Name", value: \.name).width(200)
      }
      .alternatingRowBackgrounds(.visible))
    #expect(fills(of: alternating, in: graph.drawOps(for: visible)) == alternatingRects)

    // .hidden leaves every row on the plain row fill.
    let hidden = mount(
      Table(rows) {
        TableColumn("Name", value: \.name).width(200)
      }
      .alternatingRowBackgrounds(.hidden))
    #expect(fills(of: alternating, in: graph.drawOps(for: hidden)).isEmpty)
    #expect(
      fills(of: plain, in: graph.drawOps(for: hidden))
        == (0..<6).map {
          Rect(x: 0, y: 28 + 24 * Double($0), width: 300, height: 24)
        })

    // A selected row takes the selection fill in place of either.
    var selection: Set<Int> = [1, 2]
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let withSelection = mount(
      Table(rows, selection: binding) {
        TableColumn("Name", value: \.name).width(200)
      })
    let selectedOps = graph.drawOps(for: withSelection)
    #expect(
      fills(of: selected, in: selectedOps) == [
        Rect(x: 0, y: 28 + 24, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 2, width: 300, height: 24),
      ])
    #expect(
      fills(of: alternating, in: selectedOps) == [
        Rect(x: 0, y: 28 + 24 * 3, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 5, width: 300, height: 24),
      ])
    #expect(
      fills(of: plain, in: selectedOps) == [
        Rect(x: 0, y: 28, width: 300, height: 24),
        Rect(x: 0, y: 28 + 24 * 4, width: 300, height: 24),
      ])
  }

  // MARK: - Colors

  @Test
  func `Light and Dark draw the header, hairlines, rows and selection in their Sequoia colors`()
    throws
  {
    let graph = ViewGraph()
    var selection: Set<Int> = [1]
    let binding = Binding<Set<Int>>(get: { selection }, set: { selection = $0 })
    let size = Size(width: 400, height: 240)
    let rows = (0..<6).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }

    for scheme in ColorScheme.allCases {
      let theme = SequoiaTheme(colorScheme: scheme)
      let surface = graph.addSurface(
        Table(rows, selection: binding) {
          TableColumn("Name", value: \.name).width(200)
          TableColumn("Age", value: \.ageText).width(200)
        }
        .sequoiaTheme(theme))
      _ = graph.render(surface: surface, in: size)
      let ops = graph.drawOps(for: surface)

      // The header is filled with the elevated surface over exactly its 28 pt, with hairlines of the grid color
      // between the columns and under it.
      #expect(
        fills(of: theme.colors.surfaceElevated, in: ops) == [
          Rect(x: 0, y: 0, width: 400, height: 28)
        ])
      #expect(
        fills(of: tableGridColor(scheme), in: ops) == [
          Rect(x: 200, y: 0, width: 1, height: 28), Rect(x: 0, y: 27, width: 400, height: 1),
        ])

      // Row 1 is selected and row 3 and row 5 alternate; the rest are plain.
      #expect(
        fills(of: tableSelectedFill(scheme), in: ops) == [
          Rect(x: 0, y: 28 + 24, width: 400, height: 24)
        ])
      #expect(
        fills(of: tableAlternatingFill(theme), in: ops) == [
          Rect(x: 0, y: 28 + 24 * 3, width: 400, height: 24),
          Rect(x: 0, y: 28 + 24 * 5, width: 400, height: 24),
        ])
      #expect(
        fills(of: tableRowFill(theme), in: ops) == [
          Rect(x: 0, y: 28, width: 400, height: 24),
          Rect(x: 0, y: 28 + 24 * 2, width: 400, height: 24),
          Rect(x: 0, y: 28 + 24 * 4, width: 400, height: 24),
        ])

      // The colors are AppKit's table colors: #0064E1 and #0059D1 for the selection, #E6E6E6 and #1A1A1A for the
      // grid, #F4F5F5 for an alternating row in Light and white at 4.7% over the row fill in Dark, which the theme
      // gives as 0.118, #1E1E1E to the eye.
      switch scheme {
      case .light:
        #expect(tableSelectedFill(scheme) == Color(red: 0, green: 0x64 / 255.0, blue: 0xE1 / 255.0))
        #expect(
          tableGridColor(scheme)
            == Color(red: 0xE6 / 255.0, green: 0xE6 / 255.0, blue: 0xE6 / 255.0))
        #expect(
          tableAlternatingFill(theme)
            == Color(red: 0xF4 / 255.0, green: 0xF5 / 255.0, blue: 0xF5 / 255.0))
        #expect(tableRowFill(theme) == Color.white)
      case .dark:
        #expect(tableSelectedFill(scheme) == Color(red: 0, green: 0x59 / 255.0, blue: 0xD1 / 255.0))
        #expect(
          tableGridColor(scheme)
            == Color(red: 0x1A / 255.0, green: 0x1A / 255.0, blue: 0x1A / 255.0))
        #expect(
          tableAlternatingFill(theme)
            == Color(
              red: 0.118 * (1 - 0.047) + 0.047, green: 0.118 * (1 - 0.047) + 0.047,
              blue: 0.118 * (1 - 0.047) + 0.047))
        #expect(tableRowFill(theme) == Color(red: 0.118, green: 0.118, blue: 0.118))
      }

      // The header's titles are 11 pt in the primary label color, a selected row's text is white, and the other
      // rows' text is in the primary label color.
      let drawn = texts(in: ops)
      for title in ["Name", "Age"] {
        let header = try #require(drawn.first { $0.string == title && $0.at.y < 28 })
        #expect(header.style.size == 11)
        #expect(header.style.weight == .regular)
        #expect(header.style.color == theme.colors.labelPrimary)
      }
      #expect(drawn.first { $0.string == "Row 1" }?.style.color == theme.colors.labelOnAccent)
      for index in [0, 2, 3, 4, 5] {
        #expect(
          drawn.first { $0.string == "Row \(index)" }?.style.color == theme.colors.labelPrimary)
      }

      graph.removeSurface(surface)
    }
  }

  // MARK: - Accessibility

  @Test func `the table is a group of its headers and its rows, each row a group of its cells`()
    throws
  {
    let graph = ViewGraph()
    var selection: Int? = 1
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    let size = Size(width: 320, height: 240)
    let surface = graph.addSurface(
      Table(people, selection: binding) {
        TableColumn("Name", value: \.name).width(160)
        TableColumn("City", value: \.cityText).width(160)
      })
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let window = tree
    #expect(window.info.role == .window)
    let table = try #require(window.children.first)
    #expect(table.info.role == .group)
    #expect(table.info.label == "Table")
    #expect(table.info.bounds == Rect(x: 0, y: 0, width: 320, height: 240))
    #expect(
      table.children.map(\.info.label) == ["Name", "City", "Row 0", "Row 1", "Row 2", "Row 3"])

    let row1 = try requireNode("Row 1", tree: tree)
    #expect(row1.info.bounds == Rect(x: 0, y: 28 + 24, width: 320, height: 24))
    #expect(row1.info.value == "selected")
    #expect(row1.children.map(\.info.role) == [.staticText, .staticText])
    #expect(row1.children.map(\.info.label) == ["Abe", ""])
    #expect(row1.children.map(\.info.bounds.x) == [6, 166])
    #expect(try requireNode("Row 2", tree: tree).info.value == nil)
  }

  // MARK: - Cells of any view

  @Test
  func
    `a column's cell is any view, laid out under its header and keeping its state across updates of the table`()
    throws
  {
    var edits: [Int] = []
    let graph = ViewGraph()
    let size = Size(width: 400, height: 240)
    var selection: Int? = nil
    let binding = Binding<Int?>(get: { selection }, set: { selection = $0 })
    func table() -> some View {
      Table(people, selection: binding) {
        TableColumn("Name", value: \.name).width(120)
        TableColumn("Person") { person in
          HStack(spacing: 4) {
            Image(systemName: "person")
            Text(person.name)
            Button("Edit") { edits.append(person.id) }
            CountingCell()
          }
        }
      }
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)

    // The cell is the row of the views the closure builds, under the header of its column and inset from its edge:
    // the symbol, the text, a button that is one to assistive technology, and the counting cell; the Text cells of
    // the first column are where they were.
    let tree = try #require(graph.accessibilityTree(for: surface))
    let person = try requireNode("Person", tree: tree)
    #expect(person.info.bounds == Rect(x: 120, y: 0, width: 280, height: 28))
    let row0 = try requireNode("Row 0", tree: tree)
    let symbol = try requireNode("person", tree: row0)
    #expect(symbol.info.bounds.x == 120 + 6)
    #expect(symbol.info.bounds.size == Size(width: 14, height: 14))
    // The Name column's own "Cara" comes first under the row; the cell's text is the one past its column.
    let text = try #require(
      row0.children.first { $0.info.label == "Cara" && $0.info.bounds.x > 120 })
    #expect(text.info.bounds.x == symbol.info.bounds.maxX + 4)
    #expect(abs(center(of: symbol.info.bounds).y - rowCenterY(0)) < 1e-9)
    #expect(abs(center(of: text.info.bounds).y - rowCenterY(0)) < 1e-9)
    let edit = try #require(row0.children.first { $0.info.label == "Edit" })
    #expect(edit.info.role == .button)
    #expect(edit.info.bounds.x == text.info.bounds.maxX + 4)
    #expect(edit.info.bounds.height == 20)
    let count = try #require(row0.children.first { $0.info.label == "Count 0" })
    #expect(count.info.bounds.x == edit.info.bounds.maxX + 4)
    // Nothing of the cell is drawn in the header, and the symbol is drawn where its node is, in the row's color.
    #expect(
      opsContain(
        SystemIcons.drawOps(
          for: "person", in: symbol.info.bounds, color: SequoiaTheme.light.colors.labelPrimary),
        in: graph.drawOps(for: surface)))

    // The button and the counting cell keep their state across an update of the table that builds the same views.
    click(graph, surface: surface, at: center(of: edit.info.bounds), timestamp: 0)
    #expect(edits == [3])
    let increment = try #require(row0.children.first { $0.info.label == "Count 0" })
    click(graph, surface: surface, at: center(of: increment.info.bounds), timestamp: 1)
    selection = 3
    graph.updateSurface(surface, with: table())
    _ = graph.render(surface: surface, in: size)
    let updated = try requireNode("Row 0", tree: graph.accessibilityTree(for: surface))
    #expect(updated.info.value == "selected")
    #expect(hasNode("Count 1", in: updated), "the cell's state survives the update")
    #expect(updated.children.map(\.info.label) == ["Cara", "person", "Cara", "Edit", "Count 1"])
    click(
      graph, surface: surface,
      at: center(of: try requireNode("Edit", tree: updated).info.bounds), timestamp: 2)
    #expect(edits == [3, 3])
  }

  @Test func `a row keeps its cells' state when a sort, an insert or a delete moves it`() throws {
    let graph = ViewGraph()
    var rows = (0..<4).map { Person(id: $0, name: "Row\($0)", age: $0, city: nil) }
    let size = Size(width: 400, height: 240)
    func table() -> some View {
      Table(rows) { TableColumn("Name") { person in NamedCountingCell(name: person.name) } }
    }
    let surface = graph.addSurface(table())
    _ = graph.render(surface: surface, in: size)
    let cell = try requireNode("Row1-Count-0", tree: graph.accessibilityTree(for: surface))
    click(graph, surface: surface, at: center(of: cell.info.bounds))

    func expectCounts(at position: Int) throws {
      graph.updateSurface(surface, with: table())
      _ = graph.render(surface: surface, in: size)
      let tree = graph.accessibilityTree(for: surface)
      let moved = try requireNode("Row1-Count-1", tree: tree)
      #expect(center(of: moved.info.bounds).y == rowCenterY(position))
      for name in rows.map(\.name) where name != "Row1" {
        _ = try requireNode("\(name)-Count-0", tree: tree)
      }
    }

    // Sorted the other way round.
    rows.reverse()
    try expectCounts(at: 2)
    // A row inserted above it.
    rows.insert(Person(id: 9, name: "New", age: 0, city: nil), at: 0)
    try expectCounts(at: 3)
    // Two rows above it deleted.
    rows.removeFirst(2)
    try expectCounts(at: 1)
  }

  @Test func `rows of one id keep their own state as the table scrolls`() throws {
    let graph = ViewGraph()
    // Every row has one id, so nothing but its place tells a row from another.
    let rows = (0..<100).map { Person(id: 0, name: "Row\($0)", age: $0, city: nil) }
    let size = Size(width: 400, height: 240)
    let surface = graph.addSurface(
      Table(rows) { TableColumn("Name") { person in NamedCountingCell(name: person.name) } })
    _ = graph.render(surface: surface, in: size)
    for name in ["Row0", "Row4", "Row8"] {
      let cell = try requireNode("\(name)-Count-0", tree: graph.accessibilityTree(for: surface))
      click(graph, surface: surface, at: center(of: cell.info.bounds))
      _ = graph.render(surface: surface, in: size)
    }

    // Seven rows down: Row0 and Row4 leave, Row8 stays, and rows that were not mounted arrive.
    #expect(
      graph.sendScroll(surface: surface, deltaX: 0, deltaY: 24 * 7, at: Point(x: 200, y: 100)))
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    _ = try requireNode("Row8-Count-1", tree: tree)
    let counted = nodes(labeled: "Row", in: tree).map(\.info.label)
      .filter { $0.hasSuffix("-Count-1") }
    #expect(counted == ["Row8-Count-1"])
    #expect(findAccessibilityNode(label: "Row15-Count-0", in: tree) != nil)
  }

  @Test
  func `a table of 10,000 rows of cells of several views mounts only the rows of the viewport`()
    throws
  {
    let graph = ViewGraph()
    let rows = (0..<10_000).map { Person(id: $0, name: "Row \($0)", age: $0, city: nil) }
    let size = Size(width: 400, height: 240)
    let surface = graph.addSurface(
      Table(rows) {
        TableColumn("Person") { person in
          HStack(spacing: 4) {
            Image(systemName: "person")
            Text(person.name)
            Button("Edit") {}
          }
        }
      })
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    var numbers: Set<Int> = []
    for node in nodes(labeled: "Row ", in: tree) {
      numbers.insert(try #require(Int(node.info.label.dropFirst(4))))
    }
    #expect(numbers == Set(0...10))
    #expect(nodes(labeled: "Edit", in: tree).count == 11)
    #expect(graph.mountedNodeCount(for: surface) < 500)
  }
}

/// A cell that counts its presses in `@State` and names itself by the count.
private struct CountingCell: View {
  @State private var count = 0

  var body: some View {
    Button("Count \(count)") { count += 1 }
  }
}

/// A cell that counts its presses in `@State` and names itself by its row and the count.
private struct NamedCountingCell: View {
  var name: String
  @State private var count = 0

  var body: some View {
    Button("\(name)-Count-\(count)") { count += 1 }
  }
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

private func hasNode(_ label: String, in node: AccessibilityNode) -> Bool {
  findAccessibilityNode(label: label, in: node) != nil
}

private func opsContain(_ run: [DrawOp], in ops: [DrawOp]) -> Bool {
  guard !run.isEmpty, run.count <= ops.count else { return false }
  return ops.indices.contains(ops.count - run.count)
    && (0...(ops.count - run.count)).contains { start in
      ops[start..<(start + run.count)].elementsEqual(run)
    }
}

extension Person {
  /// The age as a column shows it.
  fileprivate var ageText: String {
    "\(age)"
  }

  /// The city as a column shows it, empty where there is none.
  fileprivate var cityText: String {
    city ?? ""
  }
}

private struct Score: Identifiable {
  var id: Int
  var name: String
  var points: Int?
}

extension TableTests {
  @Test func `a column ranged up to infinity takes the width left over`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Table(people) {
        TableColumn("Fixed", value: \.name).width(100)
        TableColumn("Open", value: \.name).width(min: 80, max: .infinity)
      })
    _ = graph.render(surface: surface, in: Size(width: 600, height: 240))
    let open = try requireNode("Open", tree: graph.accessibilityTree(for: surface))
    #expect(open.info.bounds.width == 500)
  }

  @Test func `rows of one id are each their own row`() throws {
    let scores = [
      Score(id: 1, name: "a"), Score(id: 1, name: "b"), Score(id: 2, name: "c"),
    ]
    var selection: Set<Int> = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Table(scores, selection: Binding(get: { selection }, set: { selection = $0 })) {
        TableColumn("Name", value: \.name)
      })
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(
      nodes(labeled: "Row ", in: tree).map(\.info.label) == ["Row 0", "Row 1", "Row 2"])
    #expect(
      nodes(labeled: "Row ", in: tree).map(\.info.bounds.y) == [28, 52, 76])
    #expect(findAccessibilityNode(label: "b", in: tree) != nil)
  }

  @Test func `a table of one selection and a sort order takes both`() {
    var selection: Int? = nil
    var order: [KeyPathComparator<Person>] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Table(
        people,
        selection: Binding(get: { selection }, set: { selection = $0 }),
        sortOrder: Binding(get: { order }, set: { order = $0 })
      ) {
        TableColumn("Name", value: \.name, sortUsing: \.name)
      })
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    click(graph, surface: surface, at: Point(x: 20, y: 14))
    #expect(order.count == 1)
    click(graph, surface: surface, at: Point(x: 20, y: rowCenterY(0)), timestamp: 1)
    #expect(selection == people[0].id)
  }

  @Test func `optional values and columns of views of one's own sort by their key path`() {
    let scores = [Score(id: 1, name: "a", points: 2), Score(id: 2, name: "b", points: nil)]
    var order: [KeyPathComparator<Score>] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Table(scores, sortOrder: Binding(get: { order }, set: { order = $0 })) {
        TableColumn("Points", value: \Score.name, sortUsing: \Score.points)
        TableColumn("Custom", sortUsing: \Score.name) { score in Text(score.name) }
      })
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    click(graph, surface: surface, at: Point(x: 20, y: 14))
    #expect(scores.sorted(using: order).map(\.id) == [2, 1])
    click(graph, surface: surface, at: Point(x: 170, y: 14), timestamp: 1)
    #expect(scores.sorted(using: order).map(\.id) == [1, 2])
  }
}
