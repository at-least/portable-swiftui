import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private func findAccessibilityNode(
  label: String,
  in root: AccessibilityNode
) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

/// The first node of `root` with `role` and `value`, depth first.
private func findNode(
  role: AccessibilityRole, value: String? = nil, in root: AccessibilityNode
) -> AccessibilityNode? {
  if root.info.role == role, root.info.value == value { return root }
  for child in root.children {
    if let found = findNode(role: role, value: value, in: child) { return found }
  }
  return nil
}

/// Every node of `root` with `label`, depth first.
private func nodes(labeled label: String, in root: AccessibilityNode) -> [AccessibilityNode] {
  var found: [AccessibilityNode] = root.info.label == label ? [root] : []
  for child in root.children {
    found.append(contentsOf: nodes(labeled: label, in: child))
  }
  return found
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

private func textStyles(of string: String, in ops: [DrawOp]) -> [TextStyle] {
  ops.compactMap { op in
    guard case .text(let text, let style, _, _) = op, text == string else { return nil }
    return style
  }
}

/// The rects of the cards of `Section`s: the continuous squircles of the card's corner radius an op fills.
private func cardRects(in ops: [DrawOp], radius: Double = 8) -> [Rect] {
  ops.compactMap { op in
    guard case .fillSquircle(let rect, let cornerRadius, _) = op, cornerRadius == radius else {
      return nil
    }
    return rect
  }
}

/// The rects of the hairlines inside the cards of `Section`s: the continuous inner borders of the card's corner
/// radius and width.
private func cardBorderRects(in ops: [DrawOp], radius: Double = 8, width: Double = 0.5) -> [Rect] {
  ops.compactMap { op in
    guard case .innerBorder(let rect, let cornerRadius, let continuous, let borderWidth, _) = op,
      cornerRadius == radius, continuous, borderWidth == width
    else {
      return nil
    }
    return rect
  }
}

private func rotations(in ops: [DrawOp]) -> [Double] {
  ops.compactMap { op in
    guard case .rotate(let degrees) = op else { return nil }
    return degrees
  }
}

private func hasFocusRing(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    switch op {
    case .strokeSquircle(_, _, let lineWidth, let strokeColor):
      return lineWidth == 3 && strokeColor == color
    default:
      return false
    }
  }
}

@MainActor
private func click(_ graph: ViewGraph, surface: SurfaceID, at point: Point) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: 0))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
}

private func midY(of rect: Rect) -> Double {
  rect.y + rect.height / 2
}

/// Whether `lhs` and `rhs` are the same point to within a billionth: layout arithmetic leaves differences far below
/// what a pixel shows.
private func nearlyEqual(_ lhs: Double, _ rhs: Double) -> Bool {
  abs(lhs - rhs) < 1e-9
}

/// A form whose `DisclosureGroup` is controlled by the `@State` of this view, as an app controls one.
@MainActor
private struct ControlledDisclosureForm: View {
  @State private var isAdvanced = false

  var body: some View {
    Form {
      Section("General") {
        DisclosureGroup("Advanced", isExpanded: $isAdvanced) {
          Text("Controlled child")
        }
      }
    }
  }
}

@MainActor
struct FormControlsTests {
  @Test
  func
    `formStyle is grouped by default, and the form's padding, background and section spacing follow it`()
    throws
  {
    var environment = EnvironmentValues()
    #expect(environment.formStyle == .grouped)
    environment.formStyle = .columns
    #expect(environment.formStyle == .columns)
    #expect(FormStyle.allCases == [.grouped, .columns])

    let theme = SequoiaTheme.light
    let graph = ViewGraph()

    // The default: grouped, 16 pt from the edges and between sections, each section's content in a card as wide
    // as the form.
    let grouped = graph.addSurface(
      Form {
        Section("Alpha") { Text("Alpha row") }
        Section("Beta") { Text("Beta row") }
      })
    let groupedOps = graph.render(surface: grouped, in: Size(width: 300, height: 400))
    let groupedTree = try #require(graph.accessibilityTree(for: grouped))
    let alphaHeader = try #require(findAccessibilityNode(label: "Alpha", in: groupedTree))
    let alphaRow = try #require(findAccessibilityNode(label: "Alpha row", in: groupedTree))
    let betaHeader = try #require(findAccessibilityNode(label: "Beta", in: groupedTree))
    let betaRow = try #require(findAccessibilityNode(label: "Beta row", in: groupedTree))
    #expect(
      groupedOps.contains(
        .fillRect(Rect(x: 0, y: 0, width: 300, height: 400), theme.colors.windowBackground)))
    #expect(alphaHeader.info.bounds.x == 16 + 6)
    #expect(alphaHeader.info.bounds.y == 16)
    let cards = cardRects(in: groupedOps)
    try #require(cards.count == 2, "two cards, one per section")
    #expect(cards[0].x == 16)
    #expect(cards[0].maxX == 300 - 16)
    // The content sits 12 pt from the card's horizontal edges and 10 pt from its top and bottom, the header 4 pt
    // above the card, and the next section 16 pt below the one before it.
    #expect(alphaRow.info.bounds.x == 16 + 12)
    #expect(alphaRow.info.bounds.y == cards[0].y + 10)
    #expect(cards[0].y == alphaHeader.info.bounds.maxY + 4)
    #expect(cards[0].maxY == alphaRow.info.bounds.maxY + 10)
    #expect(betaHeader.info.bounds.y == cards[0].maxY + 16)
    #expect(cards[1].y == betaHeader.info.bounds.maxY + 4)
    #expect(betaRow.info.bounds.x == 16 + 12)
    #expect(betaRow.info.bounds.y == cards[1].y + 10)
    // Each card has a hairline of the separator color inside its own edge.
    #expect(cardBorderRects(in: groupedOps) == cards)
    #expect(
      groupedOps.contains { op in
        guard case .innerBorder(_, _, _, _, let stops) = op else { return false }
        return stops.map(\.color) == [theme.colors.separator, theme.colors.separator]
      })

    // `.formStyle(.columns)` on the form: 12 pt from the edges and between sections, and no card.
    let columns = graph.addSurface(
      Form {
        Section("Alpha") { Text("Alpha row") }
        Section("Beta") { Text("Beta row") }
      }
      .formStyle(.columns))
    let columnsOps = graph.render(surface: columns, in: Size(width: 300, height: 400))
    let columnsTree = try #require(graph.accessibilityTree(for: columns))
    let columnsAlphaHeader = try #require(findAccessibilityNode(label: "Alpha", in: columnsTree))
    let columnsAlphaRow = try #require(findAccessibilityNode(label: "Alpha row", in: columnsTree))
    let columnsBetaHeader = try #require(findAccessibilityNode(label: "Beta", in: columnsTree))
    #expect(cardRects(in: columnsOps).isEmpty)
    #expect(cardBorderRects(in: columnsOps).isEmpty)
    #expect(
      columnsOps.contains(
        .fillRect(Rect(x: 0, y: 0, width: 300, height: 400), theme.colors.windowBackground)))
    #expect(columnsAlphaHeader.info.bounds.x == 12 + 6)
    #expect(columnsAlphaHeader.info.bounds.y == 12)
    #expect(columnsAlphaRow.info.bounds.x == 12)
    #expect(columnsAlphaRow.info.bounds.y == columnsAlphaHeader.info.bounds.maxY + 6)
    #expect(columnsBetaHeader.info.bounds.y == columnsAlphaRow.info.bounds.maxY + 12)
    #expect(groupedOps.snapshot != columnsOps.snapshot)

    // A style set around the form reaches it through the environment.
    let surrounded = graph.addSurface(
      VStack {
        Form {
          Section("Alpha") { Text("Alpha row") }
        }
      }
      .formStyle(.columns))
    let surroundedOps = graph.render(surface: surrounded, in: Size(width: 300, height: 400))
    let surroundedTree = try #require(graph.accessibilityTree(for: surrounded))
    #expect(cardRects(in: surroundedOps).isEmpty)
    let surroundedHeader = try #require(findAccessibilityNode(label: "Alpha", in: surroundedTree))
    #expect(surroundedHeader.info.bounds.x == 18)

    // A section outside any form draws no card, whatever the style, and keeps its plain spacing.
    let bare = graph.addSurface(
      Section("Alpha") { Text("Alpha row") }
        .frame(width: 300, height: 400, alignment: .topLeading))
    let bareOps = graph.render(surface: bare, in: Size(width: 300, height: 400))
    let bareTree = try #require(graph.accessibilityTree(for: bare))
    let bareHeader = try #require(findAccessibilityNode(label: "Alpha", in: bareTree))
    let bareRow = try #require(findAccessibilityNode(label: "Alpha row", in: bareTree))
    #expect(cardRects(in: bareOps).isEmpty)
    #expect(bareHeader.info.bounds.x == 6)
    #expect(bareHeader.info.bounds.y == 0)
    #expect(bareRow.info.bounds.x == 0)
    #expect(bareRow.info.bounds.y == bareHeader.info.bounds.maxY + 6)
  }

  @Test
  func
    `section draws its header, content and footer from each initializer, in a card inside a grouped form`()
    throws
  {
    let theme = SequoiaTheme.light
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Form {
        Section { Text("Plain row") }
        Section("Titled") { Text("Titled row") }
        Section {
          Text("Headered row")
        } header: {
          Text("Header")
        }
        Section {
          Text("Footered row")
        } footer: {
          Text("Footer")
        }
        Section {
          Text("Both row")
        } header: {
          Text("Head")
        } footer: {
          Text("Foot")
        }
      })
    let ops = graph.render(surface: surface, in: Size(width: 320, height: 600))
    let tree = try #require(graph.accessibilityTree(for: surface))

    // Each initializer gives its content a card as wide as the form; a section with no header starts a card right
    // at the top of the form's content.
    let cards = cardRects(in: ops)
    try #require(cards.count == 5, "five cards, one per section")
    #expect(cards.allSatisfy { $0.x == 16 && $0.maxX == 320 - 16 })
    #expect(nodes(labeled: "Section card", in: tree).map(\.info.bounds) == cards)
    let plain = try #require(findAccessibilityNode(label: "Plain row", in: tree))
    #expect(cards[0].y == 16)
    #expect(plain.info.bounds.x == 16 + 12)
    #expect(plain.info.bounds.y == cards[0].y + 10)
    #expect(cards[0].maxY == plain.info.bounds.maxY + 10)

    // The header of a titled section: 12 pt semibold in the secondary label color, inset 6 pt, 4 pt over the card.
    let titled = try #require(findAccessibilityNode(label: "Titled", in: tree))
    let titledRow = try #require(findAccessibilityNode(label: "Titled row", in: tree))
    #expect(textStyles(of: "Titled", in: ops).count == 1)
    #expect(textStyles(of: "Titled", in: ops).first?.size == 12)
    #expect(textStyles(of: "Titled", in: ops).first?.weight == .semibold)
    #expect(textStyles(of: "Titled", in: ops).first?.color == theme.colors.labelSecondary)
    #expect(titled.info.bounds.x == cards[1].x + 6)
    #expect(titled.info.bounds.y == cards[0].maxY + 16)
    #expect(cards[1].y == titled.info.bounds.maxY + 4)
    #expect(titledRow.info.bounds.x == cards[1].x + 12)
    #expect(titledRow.info.bounds.y == cards[1].y + 10)

    // A header alone, then a footer alone, each 4 pt from the card and 16 pt from the section before.
    let header = try #require(findAccessibilityNode(label: "Header", in: tree))
    let headeredRow = try #require(findAccessibilityNode(label: "Headered row", in: tree))
    #expect(header.info.bounds.y == cards[1].maxY + 16)
    #expect(cards[2].y == header.info.bounds.maxY + 4)
    #expect(headeredRow.info.bounds.y == cards[2].y + 10)
    let footer = try #require(findAccessibilityNode(label: "Footer", in: tree))
    let footeredRow = try #require(findAccessibilityNode(label: "Footered row", in: tree))
    #expect(cards[3].y == cards[2].maxY + 16)
    #expect(footeredRow.info.bounds.y == cards[3].y + 10)
    // The footer: 11 pt regular in the secondary label color, inset 6 pt, 4 pt under the card.
    #expect(textStyles(of: "Footer", in: ops).count == 1)
    #expect(textStyles(of: "Footer", in: ops).first?.size == 11)
    #expect(textStyles(of: "Footer", in: ops).first?.weight == .regular)
    #expect(textStyles(of: "Footer", in: ops).first?.color == theme.colors.labelSecondary)
    #expect(footer.info.bounds.x == cards[3].x + 6)
    #expect(footer.info.bounds.y == cards[3].maxY + 4)

    // Both, and the next section 16 pt under the footer.
    let head = try #require(findAccessibilityNode(label: "Head", in: tree))
    let foot = try #require(findAccessibilityNode(label: "Foot", in: tree))
    #expect(head.info.bounds.y == footer.info.bounds.maxY + 16)
    #expect(cards[4].y == head.info.bounds.maxY + 4)
    #expect(foot.info.bounds.y == cards[4].maxY + 4)
    #expect(foot.info.bounds.x == cards[4].x + 6)

    // Every section's header and footer text is drawn where its node says, with the font families of the theme.
    #expect(textStyles(of: "Head", in: ops).first?.families == theme.typography.families)

    // Outside a form: no card, and header, content and footer 6 pt apart.
    let bare = graph.addSurface(
      Section {
        Text("Row")
      } header: {
        Text("Head")
      } footer: {
        Text("Foot")
      }
      .frame(width: 320, height: 200, alignment: .topLeading))
    let bareOps = graph.render(surface: bare, in: Size(width: 320, height: 200))
    let bareTree = try #require(graph.accessibilityTree(for: bare))
    let bareHead = try #require(findAccessibilityNode(label: "Head", in: bareTree))
    let bareRow = try #require(findAccessibilityNode(label: "Row", in: bareTree))
    let bareFoot = try #require(findAccessibilityNode(label: "Foot", in: bareTree))
    #expect(cardRects(in: bareOps).isEmpty)
    #expect(cardBorderRects(in: bareOps).isEmpty)
    #expect(nodes(labeled: "Section card", in: bareTree).isEmpty)
    #expect(bareHead.info.bounds.x == 6)
    #expect(bareHead.info.bounds.y == 0)
    #expect(bareRow.info.bounds.x == 0)
    #expect(bareRow.info.bounds.y == bareHead.info.bounds.maxY + 6)
    #expect(bareFoot.info.bounds.x == 6)
    #expect(bareFoot.info.bounds.y == bareRow.info.bounds.maxY + 6)
    // The header keeps its style outside a form.
    #expect(textStyles(of: "Head", in: bareOps).first?.color == theme.colors.labelSecondary)

    // In a form of the columns style: no card either, and the plain spacing.
    let columns = graph.addSurface(
      Form {
        Section {
          Text("Row")
        } header: {
          Text("Head")
        } footer: {
          Text("Foot")
        }
      }
      .formStyle(.columns))
    let columnsOps = graph.render(surface: columns, in: Size(width: 320, height: 200))
    let columnsTree = try #require(graph.accessibilityTree(for: columns))
    let columnsHead = try #require(findAccessibilityNode(label: "Head", in: columnsTree))
    let columnsRow = try #require(findAccessibilityNode(label: "Row", in: columnsTree))
    #expect(cardRects(in: columnsOps).isEmpty)
    #expect(columnsHead.info.bounds.x == 12 + 6)
    #expect(columnsRow.info.bounds.y == columnsHead.info.bounds.maxY + 6)
  }

  @Test
  func
    `labeled content puts the label leading and the content trailing, with a gap and centered on one line`()
    throws
  {
    let theme = SequoiaTheme.light
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(alignment: .leading, spacing: 8) {
        LabeledContent("Name", value: "Ada Lovelace").frame(width: 240)
        LabeledContent("Host") { Text("example.com") }.frame(width: 240)
        LabeledContent {
          Text("Trailing")
        } label: {
          Text("Custom")
        }.frame(width: 240)
      }
      .frame(width: 260, height: 120, alignment: .topLeading))
    let ops = graph.render(surface: surface, in: Size(width: 260, height: 120))
    let tree = try #require(graph.accessibilityTree(for: surface))

    // `(_:value:)`: the label at the leading edge, the value at the trailing edge, a gap of at least 12 pt between.
    let name = try #require(findAccessibilityNode(label: "Name", in: tree))
    let ada = try #require(findAccessibilityNode(label: "Ada Lovelace", in: tree))
    #expect(nearlyEqual(name.info.bounds.x, 0))
    #expect(nearlyEqual(ada.info.bounds.maxX, 240))
    #expect(name.info.bounds.maxX < ada.info.bounds.x)
    #expect(ada.info.bounds.x - name.info.bounds.maxX >= 12)
    #expect(nearlyEqual(midY(of: name.info.bounds), midY(of: ada.info.bounds)))
    // The label in the primary label color, the value in the secondary one.
    #expect(textStyles(of: "Name", in: ops).first?.color == theme.colors.labelPrimary)
    #expect(textStyles(of: "Ada Lovelace", in: ops).first?.color == theme.colors.labelSecondary)

    // `(_:content:)`: the content keeps the color it draws itself in.
    let host = try #require(findAccessibilityNode(label: "Host", in: tree))
    let address = try #require(findAccessibilityNode(label: "example.com", in: tree))
    #expect(nearlyEqual(host.info.bounds.x, 0))
    #expect(nearlyEqual(address.info.bounds.maxX, 240))
    #expect(address.info.bounds.x - host.info.bounds.maxX >= 12)
    #expect(nearlyEqual(host.info.bounds.y, name.info.bounds.maxY + 8))
    #expect(nearlyEqual(midY(of: host.info.bounds), midY(of: address.info.bounds)))
    #expect(textStyles(of: "Host", in: ops).first?.color == theme.colors.labelPrimary)
    #expect(textStyles(of: "example.com", in: ops).first?.color == Color.primary)

    // `content:label:`: a label of any view leading, the content trailing.
    let custom = try #require(findAccessibilityNode(label: "Custom", in: tree))
    let trailing = try #require(findAccessibilityNode(label: "Trailing", in: tree))
    #expect(nearlyEqual(custom.info.bounds.x, 0))
    #expect(nearlyEqual(trailing.info.bounds.maxX, 240))
    #expect(trailing.info.bounds.x - custom.info.bounds.maxX >= 12)
    #expect(nearlyEqual(custom.info.bounds.y, host.info.bounds.maxY + 8))
    #expect(textStyles(of: "Custom", in: ops).first?.color == theme.colors.labelPrimary)
    #expect(textStyles(of: "Trailing", in: ops).first?.color == Color.primary)

    // Narrower than both and the gap, the row keeps at least the 12 pt between the label and the content, which
    // then runs past the row's edge.
    let narrow = graph.addSurface(
      LabeledContent("Name", value: "Ada Lovelace")
        .frame(width: 120, height: 40, alignment: .topLeading))
    _ = graph.render(surface: narrow, in: Size(width: 260, height: 40))
    let narrowTree = try #require(graph.accessibilityTree(for: narrow))
    let narrowName = try #require(findAccessibilityNode(label: "Name", in: narrowTree))
    let narrowAda = try #require(findAccessibilityNode(label: "Ada Lovelace", in: narrowTree))
    #expect(narrowAda.info.bounds.maxX > 120)
    #expect(narrowAda.info.bounds.x - narrowName.info.bounds.maxX >= 12)

    // A control as the content is centered on the label's line and sits at the trailing edge.
    var isOn = true
    let control = graph.addSurface(
      LabeledContent {
        Toggle("On", isOn: Binding(get: { isOn }, set: { isOn = $0 }))
      } label: {
        Text("Setting")
      }
      .frame(width: 240)
      .frame(width: 260, height: 40, alignment: .topLeading))
    _ = graph.render(surface: control, in: Size(width: 260, height: 40))
    let controlTree = try #require(graph.accessibilityTree(for: control))
    let setting = try #require(findAccessibilityNode(label: "Setting", in: controlTree))
    let toggle = try #require(findAccessibilityNode(label: "On", in: controlTree))
    #expect(nearlyEqual(setting.info.bounds.x, 0))
    #expect(nearlyEqual(toggle.info.bounds.maxX, 240))
    #expect(toggle.info.bounds.x - setting.info.bounds.maxX >= 12)
    #expect(nearlyEqual(midY(of: setting.info.bounds), midY(of: toggle.info.bounds)))
  }

  @Test
  func
    `a disclosure group mounts its content only while expanded, which a click or Space or Return toggles`()
    throws
  {
    let theme = SequoiaTheme.light
    let controlHeight = theme.metrics(for: .regular).height
    let graph = ViewGraph()
    let surface = graph.addSurface(
      DisclosureGroup("Advanced") {
        Text("Child")
      }
      .frame(width: 300, height: 200, alignment: .topLeading))
    let collapsedOps = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let collapsedTree = try #require(graph.accessibilityTree(for: surface))
    let collapsedNodes = graph.mountedNodeCount(for: surface)

    // Collapsed: a button naming the label, valued collapsed, pressing and focusing; no content mounted; a chevron
    // pointing right, two legs at 45 degrees from a vertex at the trailing edge.
    let collapsedHeader = try #require(
      findNode(role: .button, value: "collapsed", in: collapsedTree))
    #expect(collapsedHeader.info.label == "Advanced")
    #expect(collapsedHeader.info.actions == [.press, .focus])
    #expect(collapsedHeader.info.bounds == Rect(x: 0, y: 0, width: 76.4, height: controlHeight))
    #expect(collapsedHeader.children.isEmpty)
    #expect(findAccessibilityNode(label: "Child", in: collapsedTree) == nil)
    #expect(textStyles(of: "Child", in: collapsedOps).isEmpty)
    #expect(rotations(in: collapsedOps) == [-135, 135])
    #expect(textStyles(of: "Advanced", in: collapsedOps).first?.color == theme.colors.labelPrimary)

    // A click expands: the content is mounted 6 pt under the header and indented 16 pt, the chevron points down,
    // and the header reports expanded.
    click(graph, surface: surface, at: center(of: collapsedHeader.info.bounds))
    let expandedOps = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let expandedTree = try #require(graph.accessibilityTree(for: surface))
    let expandedHeader = try #require(findNode(role: .button, value: "expanded", in: expandedTree))
    let child = try #require(findAccessibilityNode(label: "Child", in: expandedTree))
    #expect(expandedHeader.info.label == "Advanced")
    #expect(expandedHeader.info.bounds == collapsedHeader.info.bounds)
    #expect(child.info.bounds.x == collapsedHeader.info.bounds.x + 16)
    #expect(child.info.bounds.y == collapsedHeader.info.bounds.maxY + 6)
    #expect(textStyles(of: "Child", in: expandedOps).count == 1)
    #expect(rotations(in: expandedOps) == [-135, -45])
    #expect(graph.mountedNodeCount(for: surface) > collapsedNodes)

    // A click collapses again, unmounting the content.
    click(graph, surface: surface, at: center(of: expandedHeader.info.bounds))
    let recollapsedOps = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let recollapsedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "collapsed", in: recollapsedTree) != nil)
    #expect(findAccessibilityNode(label: "Child", in: recollapsedTree) == nil)
    #expect(graph.mountedNodeCount(for: surface) == collapsedNodes)
    #expect(recollapsedOps.snapshot == collapsedOps.snapshot)

    // Space and Return toggle while the header has the keyboard focus, which draws the focus ring; other keys do
    // nothing.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(hasFocusRing(in: graph.drawOps(for: surface), color: theme.colors.focusRing))
    #expect(!graph.sendKey(surface: surface, .down))
    #expect(!graph.sendKey(surface: surface, .escape))
    #expect(graph.sendKey(surface: surface, .space))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let bySpace = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "expanded", in: bySpace) != nil)
    #expect(findAccessibilityNode(label: "Child", in: bySpace) != nil)
    #expect(graph.sendKey(surface: surface, .enter))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let byReturn = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "collapsed", in: byReturn) != nil)
    #expect(findAccessibilityNode(label: "Child", in: byReturn) == nil)
  }

  @Test
  func
    `a disclosure group of a controlled binding shows and writes it, from either labeled initializer`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ControlledDisclosureForm())
    _ = graph.render(surface: surface, in: Size(width: 320, height: 300))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let header = try #require(findNode(role: .button, value: "collapsed", in: tree))
    #expect(header.info.label == "Advanced")
    #expect(findAccessibilityNode(label: "Controlled child", in: tree) == nil)

    // The click writes the binding, whose owner rebuilds the form with the content mounted inside the section's card.
    let card = try #require(cardRects(in: graph.drawOps(for: surface)).first)
    click(graph, surface: surface, at: center(of: header.info.bounds))
    _ = graph.render(surface: surface, in: Size(width: 320, height: 300))
    let expandedTree = try #require(graph.accessibilityTree(for: surface))
    let child = try #require(findAccessibilityNode(label: "Controlled child", in: expandedTree))
    #expect(
      findNode(role: .button, value: "expanded", in: expandedTree)?.info.bounds
        == header.info.bounds)
    #expect(header.info.bounds.x == card.x + 12)
    #expect(child.info.bounds.x == header.info.bounds.x + 16)
    #expect(child.info.bounds.y == header.info.bounds.maxY + 6)

    click(graph, surface: surface, at: center(of: header.info.bounds))
    _ = graph.render(surface: surface, in: Size(width: 320, height: 300))
    let collapsedAgain = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "collapsed", in: collapsedAgain) != nil)
    #expect(findAccessibilityNode(label: "Controlled child", in: collapsedAgain) == nil)
  }

  @Test
  func `a disclosure group of a label that is not one Text toggles from its chevron or its label`()
    throws
  {
    let theme = SequoiaTheme.light
    let controlHeight = theme.metrics(for: .regular).height
    let graph = ViewGraph()
    let surface = graph.addSurface(
      DisclosureGroup {
        Text("Child")
      } label: {
        HStack(spacing: 4) {
          Text("Auto")
          Text("Sync")
        }
      }
      .frame(width: 300, height: 200, alignment: .topLeading))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let tree = try #require(graph.accessibilityTree(for: surface))

    // The chevron alone is the control, unnamed, 8 pt wide and the control's height, 6 pt before the label; a click
    // on the label toggles too.
    let indicator = try #require(findNode(role: .button, value: "collapsed", in: tree))
    #expect(indicator.info.label == "")
    #expect(indicator.info.bounds == Rect(x: 0, y: 0, width: 8, height: controlHeight))
    let auto = try #require(findAccessibilityNode(label: "Auto", in: tree))
    let sync = try #require(findAccessibilityNode(label: "Sync", in: tree))
    #expect(auto.info.bounds.x == indicator.info.bounds.maxX + 6)
    #expect(sync.info.bounds.x == auto.info.bounds.maxX + 4)
    #expect(findAccessibilityNode(label: "Child", in: tree) == nil)

    let labelTap = try #require(findNode(role: .button, value: nil, in: tree))
    #expect(labelTap.info.bounds.x == auto.info.bounds.x)
    click(graph, surface: surface, at: center(of: auto.info.bounds))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let byLabel = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "expanded", in: byLabel) != nil)
    let child = try #require(findAccessibilityNode(label: "Child", in: byLabel))
    #expect(child.info.bounds.x == 16)
    #expect(child.info.bounds.y == indicator.info.bounds.maxY + 6)

    click(graph, surface: surface, at: center(of: indicator.info.bounds))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let byIndicator = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "collapsed", in: byIndicator) != nil)
    #expect(findAccessibilityNode(label: "Child", in: byIndicator) == nil)
  }

  @Test
  func
    `a disabled disclosure group draws its chevron and title disabled, and neither clicks nor keys expand it`()
    throws
  {
    let theme = SequoiaTheme.light
    let graph = ViewGraph()
    let surface = graph.addSurface(
      DisclosureGroup("Locked") {
        Text("Child")
      }
      .disabled(true)
      .frame(width: 300, height: 200, alignment: .topLeading))
    let ops = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let header = try #require(findNode(role: .button, value: "collapsed", in: tree))
    #expect(header.info.actions == [])
    #expect(textStyles(of: "Locked", in: ops).first?.color == theme.colors.labelDisabled)
    #expect(
      ops.contains { op in
        guard case .fillRoundedRect(_, _, let color) = op else { return false }
        return color == theme.colors.labelDisabled
      })

    click(graph, surface: surface, at: center(of: header.info.bounds))
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let afterClick = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "collapsed", in: afterClick)?.info.actions == [])
    #expect(findAccessibilityNode(label: "Child", in: afterClick) == nil)

    // The header takes no focus, so no key reaches it.
    #expect(!graph.sendKey(surface: surface, .tab))
    #expect(!graph.sendKey(surface: surface, .space))
    #expect(!graph.sendKey(surface: surface, .enter))
    #expect(graph.focusedID(for: surface) == nil)
    let afterKeys = try #require(graph.accessibilityTree(for: surface))
    #expect(findAccessibilityNode(label: "Child", in: afterKeys) == nil)
  }

  @Test
  func
    `form, section, labeled content and disclosure group render in the light and the dark theme`()
    throws
  {
    let graph = ViewGraph()
    func build(_ theme: SequoiaTheme) -> some View {
      Form {
        Section {
          LabeledContent("Name", value: "Ada")
          LabeledContent("Host") { Text("example.com") }
          Toggle("Auto Sync", isOn: .constant(true))
        } header: {
          Text("General")
        } footer: {
          Text("Shown to others")
        }
        Section("Advanced") {
          DisclosureGroup("Privacy") { Text("Privacy child") }
          DisclosureGroup("Security") { Text("Security child") }
        }
      }
      .sequoiaTheme(theme)
    }

    // Both themes draw the same layout: the two cards as wide as the form, each with its hairline, over the window
    // background; the headers and footers in the theme's secondary label color; both disclosure groups collapsed.
    var collapsed: [ColorScheme: (ops: [DrawOp], tree: AccessibilityNode, cards: [Rect])] = [:]
    for theme in [SequoiaTheme.light, SequoiaTheme.dark] {
      let surface = graph.addSurface(build(theme))
      let ops = graph.render(surface: surface, in: Size(width: 320, height: 600))
      let tree = try #require(graph.accessibilityTree(for: surface))
      let cards = cardRects(in: ops)
      try #require(cards.count == 2, "two cards, one per section")
      #expect(cards.allSatisfy { $0.x == 16 && $0.maxX == 320 - 16 })
      #expect(cardBorderRects(in: ops) == cards)
      #expect(
        ops.contains(
          .fillRect(Rect(x: 0, y: 0, width: 320, height: 600), theme.colors.windowBackground)))
      // The card is white, the control background, in Light, and the elevated surface in Dark.
      let cardFill =
        theme.colorScheme == .light ? theme.colors.controlBackground : theme.colors.surfaceElevated
      #expect(
        ops.contains { op in
          guard case .fillSquircle(_, _, let color) = op else { return false }
          return color == cardFill
        })
      #expect(textStyles(of: "General", in: ops).first?.color == theme.colors.labelSecondary)
      #expect(
        textStyles(of: "Shown to others", in: ops).first?.color == theme.colors.labelSecondary)
      #expect(textStyles(of: "Name", in: ops).first?.color == theme.colors.labelPrimary)
      #expect(textStyles(of: "Ada", in: ops).first?.color == theme.colors.labelSecondary)
      let privacy = try #require(findNode(role: .button, value: "collapsed", in: tree))
      #expect(privacy.info.label == "Privacy")
      #expect(privacy.info.bounds.x == cards[1].x + 12)
      #expect(findAccessibilityNode(label: "Privacy child", in: tree) == nil)
      #expect(findAccessibilityNode(label: "Security child", in: tree) == nil)
      collapsed[theme.colorScheme] = (ops, tree, cards)

      // Expanding one group mounts its content under its header inside the card, which grows to hold it.
      click(graph, surface: surface, at: center(of: privacy.info.bounds))
      let expandedOps = graph.render(surface: surface, in: Size(width: 320, height: 600))
      let expandedTree = try #require(graph.accessibilityTree(for: surface))
      let expandedCards = cardRects(in: expandedOps)
      try #require(expandedCards.count == 2, "two cards, one per section")
      #expect(expandedCards[0] == cards[0])
      #expect(expandedCards[1].height > cards[1].height)
      let privacyChild = try #require(
        findAccessibilityNode(label: "Privacy child", in: expandedTree))
      #expect(privacyChild.info.bounds.x == privacy.info.bounds.x + 16)
      #expect(privacyChild.info.bounds.y == privacy.info.bounds.maxY + 6)
      #expect(findAccessibilityNode(label: "Security child", in: expandedTree) == nil)
      #expect(expandedOps.snapshot != ops.snapshot)
    }

    #expect(collapsed[.light]?.ops.snapshot != collapsed[.dark]?.ops.snapshot)
    // The layout is the same in both themes: every node of the light tree lies where the dark one does.
    func frames(_ node: AccessibilityNode) -> [Rect] {
      [node.info.bounds] + node.children.flatMap(frames)
    }
    let light = try #require(collapsed[.light])
    let dark = try #require(collapsed[.dark])
    #expect(frames(light.tree) == frames(dark.tree))
  }
}
