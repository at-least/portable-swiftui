import Observation
import PortableSwiftUI
import Testing

@testable import PortableSwiftUIComponents

// MARK: - Helpers

private func findNode(_ label: String, in root: AccessibilityNode?) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label, in: child) { return found }
  }
  return nil
}

private func findNode(role: AccessibilityRole, in root: AccessibilityNode?) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.role == role { return root }
  for child in root.children {
    if let found = findNode(role: role, in: child) { return found }
  }
  return nil
}

private func findNodes(role: AccessibilityRole, in root: AccessibilityNode?) -> [AccessibilityNode]
{
  guard let root else { return [] }
  var nodes = root.info.role == role ? [root] : []
  for child in root.children {
    nodes.append(contentsOf: findNodes(role: role, in: child))
  }
  return nodes
}

private func allLabels(_ node: AccessibilityNode) -> [String] {
  [node.info.label] + node.children.flatMap(allLabels)
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

@MainActor
private func click(_ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double = 0) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.1))
}

@MainActor
private func hover(_ graph: ViewGraph, surface: SurfaceID, at point: Point) {
  _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: 0))
}

/// Where the `.text` op drawing `string` is placed, or `nil` where none does.
private func textPoint(_ string: String, in ops: [DrawOp]) -> Point? {
  for op in ops {
    if case .text(string, _, let point, _) = op { return point }
  }
  return nil
}

private func textStyle(_ string: String, in ops: [DrawOp]) -> TextStyle? {
  for op in ops {
    if case .text(string, let style, _, _) = op { return style }
  }
  return nil
}

private func textIndex(_ string: String, in ops: [DrawOp]) -> Int? {
  ops.firstIndex {
    if case .text(string, _, _, _) = $0 { return true }
    return false
  }
}

private func rectFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let fill) = op, fill == color else { return nil }
    return rect
  }
}

private func roundedRectFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRoundedRect(let rect, _, let fill) = op, fill == color else { return nil }
    return rect
  }
}

/// Whether `ops` holds `sequence` as a run of neighboring commands.
private func containsRun(_ ops: [DrawOp], _ sequence: [DrawOp]) -> Bool {
  guard !sequence.isEmpty, ops.count >= sequence.count else { return sequence.isEmpty }
  return ops.indices.contains(ops.count - sequence.count)
    && (0...(ops.count - sequence.count)).contains { start in
      ops[start..<(start + sequence.count)].elementsEqual(sequence)
    }
}

private func midX(of rect: Rect) -> Double { rect.x + rect.width / 2 }

/// Whether two rectangles are the same to within a rounding error of their computation.
private func sameRect(_ a: Rect, _ b: Rect) -> Bool {
  abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.width - b.width) < 1e-9
    && abs(a.height - b.height) < 1e-9
}

private func samePoint(_ a: Point, _ b: Point) -> Bool {
  abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9
}

/// The commands of the hairline along the bottom of `strip`: a border of a rect that reaches 1 pt past its leading, top
/// and trailing edges, clipped to the strip, so that the bottom side alone shows.
private func hairline(_ strip: Rect, _ color: Color) -> [DrawOp] {
  [
    .save,
    .clipRoundedRect(strip, cornerRadius: 0.01, continuous: false),
    .innerBorder(
      Rect(x: strip.x - 1, y: strip.y - 1, width: strip.width + 2, height: strip.height + 1),
      cornerRadius: 0, continuous: false, width: 0.5,
      stops: [GradientStop(color: color, location: 0), GradientStop(color: color, location: 1)]),
    .restore,
  ]
}

@MainActor
private func themed(_ theme: SequoiaTheme) -> EnvironmentValues {
  var environment = EnvironmentValues()
  environment.sequoiaTheme = theme
  return environment
}

/// What the toolbars of the tests run, counted per item.
@Observable
@MainActor
private final class ToolbarLog {
  var backs = 0
  var adds = 0
  var mores = 0
}

/// A 300 x 100 pt body with a toolbar of every placement: a navigation button of a symbol, a principal title, a
/// primary action button of a symbol, an automatic button, and a status group of two texts.
@MainActor
private struct TooledBody: View {
  var log: ToolbarLog

  var body: some View {
    Text("Body")
      .frame(width: 300, height: 100)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            log.backs += 1
          } label: {
            Image(systemName: "chevron.left")
          }
        }
        ToolbarItem(placement: .principal) { Text("Title") }
        ToolbarItem(placement: .primaryAction) {
          Button {
            log.adds += 1
          } label: {
            Image(systemName: "plus")
          }
        }
        ToolbarItem(placement: .automatic) { Button("More") { log.mores += 1 } }
        ToolbarItemGroup(placement: .status) {
          Text("S1")
          Text("S2")
        }
      }
  }
}

private let tooledSize = Size(width: 300, height: 138)

/// A 240 x 60 pt content under a searchable field of `query`, `prompt` "Filter", submitting on `.search`.
@MainActor
private struct SearchableBody: View {
  var query: Binding<String>
  var placement: SearchFieldPlacement
  var submitted: @MainActor (String) -> Void

  var body: some View {
    Text("Content")
      .frame(width: 240, height: 60)
      .searchable(text: query, placement: placement, prompt: "Filter")
      .onSubmit(of: .search) { submitted("search") }
  }
}

@Observable
@MainActor
private final class Shown {
  var isShown = true
}

/// Two texts around a third that has a tooltip and goes when `model` says so.
@MainActor
private struct VanishingBody: View {
  var model: Shown

  var body: some View {
    VStack(spacing: 0) {
      Text("Above")
      Group {
        if model.isShown { Text("Middle") }
      }
      .help("Tip")
      Text("Below")
    }
  }
}

/// Measures its one subview at `proposal` and tells `report` the size it answers with.
private struct ProposalProbeLayout: Layout {
  var proposal: ProposedViewSize
  var report: @MainActor (Size) -> Void

  func sizeThatFits(
    proposal _: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    let size = subviews.first?.sizeThatFits(proposal) ?? Size(width: 0, height: 0)
    MainActor.assumeIsolated { report(size) }
    return Size(width: 0, height: 0)
  }

  func placeSubviews(
    in bounds: Rect, proposal _: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {}
}

@MainActor
private struct ProposalProbe<Content: View>: View {
  var proposal: ProposedViewSize
  var report: @MainActor (Size) -> Void
  @ViewBuilder var content: Content

  var body: some View {
    LayoutModifierView(
      content: content, layout: ProposalProbeLayout(proposal: proposal, report: report))
  }
}

// MARK: - Tests

@MainActor
struct ToolbarTooltipSearchableTests {
  @Test
  func
    `toolbar places navigation leading, principal centered and the actions trailing, in a 38 pt strip over the content`()
    throws
  {
    let log = ToolbarLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(TooledBody(log: log), environment: themed(.light))
    let ops = graph.render(surface: surface, in: tooledSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let theme = SequoiaTheme.light

    // The strip across the top, 38 pt tall, the body under it as it was.
    let strip = try #require(findNode("Toolbar", in: tree)).info.bounds
    #expect(strip == Rect(x: 0, y: 0, width: 300, height: 38))
    // The body's text centered in its 300 x 100 pt frame under the strip.
    #expect(
      try #require(findNode("Body", in: tree)).info.bounds
        == Rect(x: 134.4, y: 79.5, width: 31.2, height: 17))

    // The navigation item at the leading edge: a button of a 14 pt symbol, 31 pt wide and 20 pt tall, 12 pt from
    // the edge and centered on the strip's height, the symbol 8.5 pt in.
    let back = try #require(findNode("chevron.left", in: tree)).info.bounds
    #expect(back == Rect(x: 20.5, y: 12, width: 14, height: 14))
    let buttons = findNodes(role: .button, in: tree)
    let backButton = try #require(buttons.first { $0.info.bounds.contains(center(of: back)) })
    #expect(backButton.info.bounds == Rect(x: 12, y: 9, width: 31, height: 20))

    // The principal title centered on the strip: its 39 pt of text in the middle of the 300 pt.
    #expect(
      try #require(findNode("Title", in: tree)).info.bounds
        == Rect(x: 130.5, y: 10.5, width: 39, height: 17))

    // The trailing group from the trailing edge, in the order declared: the status texts nearest the edge, then
    // the automatic button, then the primary action, 8 pt apart and 12 pt from the edge.
    let s2 = try #require(findNode("S2", in: tree)).info.bounds
    let s1 = try #require(findNode("S1", in: tree)).info.bounds
    let more = try #require(findNode("More", in: tree)).info.bounds
    let plus = try #require(findNode("plus", in: tree)).info.bounds
    #expect(s2 == Rect(x: 272.4, y: 10.5, width: 15.6, height: 17))
    #expect(sameRect(s1, Rect(x: 248.8, y: 10.5, width: 15.6, height: 17)))
    #expect(sameRect(more, Rect(x: 192.6, y: 9, width: 48.2, height: 20)))
    #expect(sameRect(plus, Rect(x: 162.1, y: 12, width: 14, height: 14)))
    let plusButton = try #require(buttons.first { $0.info.bounds.contains(center(of: plus)) })
    #expect(sameRect(plusButton.info.bounds, Rect(x: 153.6, y: 9, width: 31, height: 20)))
    #expect(
      abs(plusButton.info.bounds.maxX + 8 - more.x) < 1e-9,
      "8 pt between the primary action and the automatic button")
    #expect(
      abs(more.maxX + 8 - s1.x) < 1e-9, "8 pt between the automatic button and the status group")
    #expect(s1.maxX + 8 == s2.x, "8 pt between the status texts")
    #expect(buttons.count == 3, "the three buttons of the toolbar")
    // The items in the order they are declared, then the strip's own node.
    #expect(
      allLabels(tree) == [
        "", "Body", "chevron.left", "", "Title", "plus", "", "More", "S1", "S2", "Toolbar",
      ])

    // The strip is drawn after the content: the body's text comes first in the frame, then the strip's fill and
    // its hairline, then the items, so that what an item shows over the strip's edge is over the content.
    let bodyText = try #require(textIndex("Body", in: ops))
    let stripFill = try #require(
      ops.firstIndex {
        if case .fillRect(let rect, let color) = $0 {
          return rect == strip && color == theme.colors.surfaceElevated
        }
        return false
      })
    #expect(bodyText < stripFill)
    #expect(stripFill < textIndex("Title", in: ops) ?? -1)
    #expect(
      containsRun(ops, hairline(strip, theme.colors.separator)),
      "the hairline along the strip's bottom edge")
    // The symbols are drawn where their buttons are, in the theme's primary label color, the title too.
    #expect(
      containsRun(
        ops, SystemIcons.drawOps(for: "chevron.left", in: back, color: theme.colors.labelPrimary)))
    #expect(
      containsRun(ops, SystemIcons.drawOps(for: "plus", in: plus, color: theme.colors.labelPrimary))
    )
    #expect(textStyle("Title", in: ops)?.color == theme.colors.labelPrimary)
    #expect(
      textStyle("Body", in: ops)?.color == .primary, "the content keeps its own foreground style")

    // Each button runs its action when clicked.
    click(graph, surface: surface, at: center(of: backButton.info.bounds))
    click(graph, surface: surface, at: center(of: plusButton.info.bounds), timestamp: 1)
    click(graph, surface: surface, at: center(of: more), timestamp: 2)
    #expect(log.backs == 1)
    #expect(log.adds == 1)
    #expect(log.mores == 1)
  }

  @Test
  func `a toolbar narrower than its items keeps its leading items and pushes the title after them`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("Body").frame(width: 160, height: 40).toolbar {
        ToolbarItem(placement: .navigation) { Text("Back") }
        ToolbarItem(placement: .principal) { Text("A long title") }
        ToolbarItem(placement: .primaryAction) { Text("Add") }
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: Size(width: 160, height: 78))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let back = try #require(findNode("Back", in: tree)).info.bounds
    let title = try #require(findNode("A long title", in: tree)).info.bounds
    let add = try #require(findNode("Add", in: tree)).info.bounds
    // "Back" 12 pt from the leading edge; the title, 93.6 pt wide, does not fit centered without meeting it, so
    // it starts 8 pt after "Back"; "Add" stays 12 pt from the trailing edge.
    #expect(back == Rect(x: 12, y: 10.5, width: 31.2, height: 17))
    #expect(title == Rect(x: back.maxX + 8, y: 10.5, width: 93.6, height: 17))
    #expect(add == Rect(x: 124.6, y: 10.5, width: 23.4, height: 17))
    #expect(add.maxX == 160 - 12)
  }

  @Test
  func
    `help shows a tooltip bubble under the hovered view, changes nothing else, and omits an empty text`()
    throws
  {
    let size = Size(width: 200, height: 100)
    let theme = SequoiaTheme.light
    let plain = ViewGraph()
    let plainSurface = plain.addSurface(
      Text("Hover me").font(.system(size: 13)).padding(8), environment: themed(theme))
    let plainOps = plain.render(surface: plainSurface, in: size)
    let plainBounds = try #require(plain.accessibilityTree(for: plainSurface)).info.bounds

    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("Hover me").font(.system(size: 13)).padding(8).help("Explanation"),
      environment: themed(theme))
    let idleOps = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The padded text: the root's frame, as the modifier adds no node of its own.
    let bounds = tree.info.bounds

    // The same size and place as without the tooltip, the same frame while the pointer is away, and no bubble.
    #expect(bounds == plainBounds)
    #expect(idleOps == plainOps)
    #expect(textPoint("Explanation", in: idleOps) == nil)
    #expect(findNode("Tooltip", in: tree) == nil)

    // Hovering shows the bubble: 4 pt under the view and centered on it, its 11 pt text in the primary label
    // color, 7 pt and 4 pt of padding in, over the warm white with its border and its shadow. The view stays.
    hover(graph, surface: surface, at: center(of: bounds))
    let hoveredOps = graph.render(surface: surface, in: size)
    let hoveredTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hoveredTree.info.bounds == bounds, "the view does not move")
    let bubble = try #require(findNode("Tooltip", in: hoveredTree)).info.bounds
    #expect(
      sameRect(
        bubble, Rect(x: midX(of: bounds) - 43.3, y: bounds.maxY + 4, width: 86.6, height: 22)))
    let text = try #require(textStyle("Explanation", in: hoveredOps))
    #expect(text.size == 11)
    #expect(text.color == theme.colors.labelPrimary)
    #expect(
      samePoint(
        try #require(textPoint("Explanation", in: hoveredOps)),
        Point(x: bubble.x + 7, y: bubble.y + 4)))
    #expect(
      sameRect(
        try #require(
          roundedRectFills(of: Color(red: 1, green: 253 / 255, blue: 245 / 255), in: hoveredOps)
            .first), bubble))
    #expect(
      opsContainsBorder(hoveredOps, bubble, theme.colors.controlBorder),
      "the hairline inside the bubble's edge")
    var shadows: [DrawOp] = []
    for op in hoveredOps {
      if case .blurShadow = op { shadows.append(op) }
    }
    #expect(
      shadows == [
        .blurShadow(
          bubble, cornerRadius: 4, continuous: false, offset: Point(x: 0, y: 2), blurSigma: 3,
          spread: 0,
          Color(red: 0, green: 0, blue: 0, opacity: 0.18))
      ], "a soft shadow under the bubble")

    // Leaving hides it again, and the frame is the plain one once more.
    _ = graph.sendPointerEvent(surface: surface, .leave)
    #expect(graph.render(surface: surface, in: size) == plainOps)

    // An empty text shows nothing, hovered or not.
    let empty = ViewGraph()
    let emptySurface = empty.addSurface(
      Text("Hover me").font(.system(size: 13)).padding(8).help(""), environment: themed(theme))
    _ = empty.render(surface: emptySurface, in: size)
    hover(empty, surface: emptySurface, at: center(of: bounds))
    #expect(empty.render(surface: emptySurface, in: size) == plainOps)
  }

  @Test func `help intercepts no click: a tap gesture inside the view still runs`() throws {
    var taps = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("Tap me").font(.system(size: 13)).padding(8).onTapGesture { taps += 1 }.help(
        "A tooltip"),
      environment: themed(.light))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))
    let bounds = try #require(
      findNode("Tap me", in: graph.accessibilityTree(for: surface))
    ).info.bounds
    #expect(taps == 0)
    click(graph, surface: surface, at: center(of: bounds))
    #expect(taps == 1)
    // The pointer is over the tap view, which takes the press: the tooltip shows over it all the same.
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))
    #expect(findNode("Tooltip", in: graph.accessibilityTree(for: surface)) != nil)
  }

  @Test
  func
    `help fires over an interactive Button, stays through a press and hides when the pointer leaves`()
    throws
  {
    var presses = 0
    let size = Size(width: 200, height: 100)
    let theme = SequoiaTheme.light
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Button("Save") { presses += 1 }.help("Save changes"), environment: themed(theme))
    let idle = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The button alone is in the tree: the modifier adds no node, and no bubble shows while the pointer is away.
    #expect(allLabels(tree) == ["", "Save"])
    #expect(findNode("Tooltip", in: tree) == nil)
    #expect(textPoint("Save changes", in: idle) == nil)
    let save = try #require(findNode("Save", in: tree)).info.bounds

    // Over the button, which takes the press itself, the bubble shows: 4 pt under the button and centered on it.
    hover(graph, surface: surface, at: center(of: save))
    let hovered = graph.render(surface: surface, in: size)
    let hoveredTree = try #require(graph.accessibilityTree(for: surface))
    let bubble = try #require(findNode("Tooltip", in: hoveredTree)).info.bounds
    // "Save changes" is 12 characters at 11 pt: 79.2 pt, with 7 pt of padding on either side, in a 22 pt line box.
    #expect(
      sameRect(
        bubble,
        Rect(x: midX(of: save) - (79.2 + 14) / 2, y: save.maxY + 4, width: 79.2 + 14, height: 22)))
    let text = try #require(textStyle("Save changes", in: hovered))
    #expect(text.size == 11)
    #expect(text.color == theme.colors.labelPrimary)
    #expect(
      sameRect(
        try #require(
          roundedRectFills(of: Color(red: 1, green: 253 / 255, blue: 245 / 255), in: hovered).first),
        bubble))

    // The button still takes the press under the pointer, and the bubble stays over the press.
    click(graph, surface: surface, at: center(of: save), timestamp: 1)
    #expect(presses == 1)
    _ = graph.render(surface: surface, in: size)
    #expect(findNode("Tooltip", in: graph.accessibilityTree(for: surface)) != nil)

    // Leaving the button hides it, with the frame the view has without the tooltip; coming back shows it again,
    // and leaving the surface hides it too.
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 10, y: 90), timestamp: 2))
    #expect(graph.render(surface: surface, in: size) == idle)
    hover(graph, surface: surface, at: Point(x: save.x, y: save.y))
    _ = graph.render(surface: surface, in: size)
    #expect(findNode("Tooltip", in: graph.accessibilityTree(for: surface)) != nil)
    _ = graph.sendPointerEvent(surface: surface, .leave)
    #expect(graph.render(surface: surface, in: size) == idle)

    // A disabled view is not hovered, so a tooltip set inside the `.disabled` shows none over it.
    let disabled = ViewGraph()
    let disabledSurface = disabled.addSurface(
      Button("Save") {}.help("Save changes").disabled(true), environment: themed(theme))
    let disabledIdle = disabled.render(surface: disabledSurface, in: size)
    hover(disabled, surface: disabledSurface, at: center(of: save))
    #expect(disabled.render(surface: disabledSurface, in: size) == disabledIdle)
  }

  @Test
  func
    `searchable mounts a SearchField bound to the text above the content, with the prompt and the hairline`()
    throws
  {
    var query = ""
    var submitted: [String] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SearchableBody(
        query: Binding(get: { query }, set: { query = $0 }), placement: .automatic,
        submitted: { submitted.append($0) }),
      environment: themed(.light))
    let size = Size(width: 240, height: 94)
    let ops = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let theme = SequoiaTheme.light

    // The strip 34 pt tall over the window background: the field 10 pt from its sides and 6 pt from its top and
    // bottom, 22 pt as a regular field; the content under the strip; a hairline along the strip's bottom.
    let strip = try #require(findNode("Search strip", in: tree)).info.bounds
    let field = try #require(findNode("Filter", in: tree)).info.bounds
    #expect(strip == Rect(x: 0, y: 0, width: 240, height: 34))
    #expect(field == Rect(x: 10, y: 6, width: 220, height: 22))
    #expect(try #require(findNode(role: .textField, in: tree)).info.bounds == field)
    // The content's text centered in its 240 x 60 pt frame under the strip.
    #expect(
      try #require(findNode("Content", in: tree)).info.bounds
        == Rect(x: 92.7, y: 55.5, width: 54.6, height: 17))
    #expect(rectFills(of: theme.colors.windowBackground, in: ops) == [strip])
    #expect(
      containsRun(ops, hairline(strip, theme.colors.separator)))
    #expect(textPoint("Filter", in: ops) != nil, "the prompt shows while the query is empty")

    // The field is the SearchField: a click focuses it, typed text reaches the binding, Return submits on
    // `.search`, and Escape clears the query, then has nothing left to clear.
    click(graph, surface: surface, at: center(of: field))
    #expect(graph.focusedID(for: surface) != nil)
    #expect(graph.sendTextCommitted(surface: surface, "abc"))
    #expect(query == "abc")
    let typed = graph.render(surface: surface, in: size)
    #expect(textPoint("abc", in: typed) != nil)
    #expect(textPoint("Filter", in: typed) == nil, "the prompt goes once there is a query")
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(submitted == ["search"])
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(query == "")
    #expect(!graph.sendKey(surface: surface, .escape))
  }

  @Test
  func
    `searchable of the sidebar placement is the automatic strip, of the toolbar placement a 38 pt one`()
    throws
  {
    let theme = SequoiaTheme.dark
    let sidebar = ViewGraph()
    let sidebarSurface = sidebar.addSurface(
      SearchableBody(query: .constant(""), placement: .sidebar, submitted: { _ in }),
      environment: themed(theme))
    let sidebarOps = sidebar.render(surface: sidebarSurface, in: Size(width: 240, height: 94))
    let sidebarTree = try #require(sidebar.accessibilityTree(for: sidebarSurface))
    #expect(
      try #require(findNode("Search strip", in: sidebarTree)).info.bounds
        == Rect(x: 0, y: 0, width: 240, height: 34))
    #expect(rectFills(of: theme.colors.windowBackground, in: sidebarOps).count == 1)

    let toolbar = ViewGraph()
    let toolbarSurface = toolbar.addSurface(
      SearchableBody(query: .constant(""), placement: .toolbar, submitted: { _ in }),
      environment: themed(theme))
    let ops = toolbar.render(surface: toolbarSurface, in: Size(width: 240, height: 98))
    let tree = try #require(toolbar.accessibilityTree(for: toolbarSurface))
    let strip = try #require(findNode("Search strip", in: tree)).info.bounds
    let field = try #require(findNode("Filter", in: tree)).info.bounds
    #expect(strip == Rect(x: 0, y: 0, width: 240, height: 38))
    #expect(field == Rect(x: 10, y: 8, width: 220, height: 22), "the field centered in the strip")
    #expect(
      try #require(findNode("Content", in: tree)).info.bounds
        == Rect(x: 92.7, y: 59.5, width: 54.6, height: 17))
    #expect(rectFills(of: theme.colors.surfaceElevated, in: ops) == [strip])
    #expect(
      containsRun(ops, hairline(strip, theme.colors.separator)))
  }

  @Test func `help lays out every view of a Group, and the bubble under all of them`() throws {
    let size = Size(width: 200, height: 100)
    let plain = ViewGraph()
    let plainSurface = plain.addSurface(
      VStack {
        Group {
          Text("First")
          Text("Second")
        }
      }, environment: themed(.light))
    _ = plain.render(surface: plainSurface, in: size)
    let plainTree = try #require(plain.accessibilityTree(for: plainSurface))

    let graph = ViewGraph()
    let surface = graph.addSurface(
      Group {
        Text("First")
        Text("Second")
      }.help("Tip"), environment: themed(.light))
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let first = try #require(findNode("First", in: tree)).info.bounds
    let second = try #require(findNode("Second", in: tree)).info.bounds
    // The two stacked as a `VStack` stacks them.
    #expect(first == findNode("First", in: plainTree)?.info.bounds)
    #expect(second == findNode("Second", in: plainTree)?.info.bounds)

    hover(graph, surface: surface, at: center(of: first))
    let hovered = graph.render(surface: surface, in: size)
    let hoveredTree = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode("First", in: hoveredTree)?.info.bounds == first)
    #expect(findNode("Second", in: hoveredTree)?.info.bounds == second)
    let bubble = try #require(findNode("Tooltip", in: hoveredTree)).info.bounds
    #expect(abs(bubble.y - (second.maxY + 4)) < 1e-9)
    #expect(bubble.height == 22)
    #expect(textPoint("Tip", in: hovered) != nil)
  }

  @Test func `help over content that goes leaves no room behind, the bubble's size included`()
    throws
  {
    let size = Size(width: 200, height: 100)
    let model = Shown()
    let graph = ViewGraph()
    let surface = graph.addSurface(VanishingBody(model: model), environment: themed(.light))
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let middle = try #require(findNode("Middle", in: tree)).info.bounds
    hover(graph, surface: surface, at: center(of: middle))
    let hovered = graph.render(surface: surface, in: size)
    #expect(textPoint("Tip", in: hovered) != nil)

    model.isShown = false
    _ = graph.render(surface: surface, in: size)
    // The view under the pointer is told it left as that render ends, and the next one shows it.
    _ = graph.render(surface: surface, in: size)
    let after = try #require(graph.accessibilityTree(for: surface))
    let above = try #require(findNode("Above", in: after)).info.bounds
    let below = try #require(findNode("Below", in: after)).info.bounds
    #expect(above.maxY == below.y)
    #expect(findNode("Tooltip", in: after) == nil)
  }

  @Test func `of nested help, the innermost under the pointer alone shows its tooltip`() throws {
    let size = Size(width: 200, height: 100)
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 10) {
        Text("Both").help("Inner")
        Text("Outer only")
      }.help("Outer"), environment: themed(.light))
    let idle = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let both = try #require(findNode("Both", in: tree)).info.bounds
    let outerOnly = try #require(findNode("Outer only", in: tree)).info.bounds
    func shown(at point: Point) -> [String] {
      hover(graph, surface: surface, at: point)
      let ops = graph.render(surface: surface, in: size)
      return ["Inner", "Outer"].filter { textPoint($0, in: ops) != nil }
    }
    #expect(shown(at: center(of: both)) == ["Inner"])
    #expect(shown(at: center(of: outerOnly)) == ["Outer"])
    #expect(shown(at: center(of: both)) == ["Inner"])
    _ = graph.sendPointerEvent(surface: surface, .leave)
    #expect(graph.render(surface: surface, in: size) == idle)

    // Three on one view: the innermost.
    let triple = ViewGraph()
    let tripleSurface = triple.addSurface(
      Text("Nested").help("Inner").help("Middle").help("Outer"), environment: themed(.light))
    _ = triple.render(surface: tripleSurface, in: size)
    hover(triple, surface: tripleSurface, at: Point(x: 100, y: 50))
    let ops = triple.render(surface: tripleSurface, in: size)
    #expect(["Inner", "Middle", "Outer"].filter { textPoint($0, in: ops) != nil } == ["Inner"])
    let tripleTree = try #require(triple.accessibilityTree(for: tripleSurface))
    #expect(allLabels(tripleTree).filter { $0 == "Tooltip" }.count == 1)

    // An inner `.help` of no text shows nothing, so the outer one shows.
    let blank = ViewGraph()
    let blankSurface = blank.addSurface(
      Text("Nested").help("").help("Outer"), environment: themed(.light))
    _ = blank.render(surface: blankSurface, in: size)
    hover(blank, surface: blankSurface, at: Point(x: 100, y: 50))
    let blankOps = blank.render(surface: blankSurface, in: size)
    #expect(textPoint("Outer", in: blankOps) != nil)
  }

  @Test func `searchable pins its strip to the top over content shorter than the surface`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SearchableBody(query: .constant(""), placement: .automatic, submitted: { _ in }),
      environment: themed(.light))
    _ = graph.render(surface: surface, in: Size(width: 240, height: 200))
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(
      try #require(findNode("Search strip", in: tree)).info.bounds
        == Rect(x: 0, y: 0, width: 240, height: 34))
    #expect(
      try #require(findNode("Content", in: tree)).info.bounds
        == Rect(x: 92.7, y: 55.5, width: 54.6, height: 17))
  }

  @Test(arguments: [-Double.infinity, .nan, -10])
  func `the toolbar layouts answer a proposal that is no length with a finite size`(value: Double)
    throws
  {
    let graph = ViewGraph()
    var sizes: [Size] = []
    let surface = graph.addSurface(
      ProposalProbe(
        proposal: ProposedViewSize(width: value, height: value), report: { sizes.append($0) }
      ) {
        Text("Body").toolbar { Text("Add") }
      }, environment: themed(.light))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))
    let size = try #require(sizes.last)
    #expect(size.width.isFinite)
    #expect(size.width >= 0)
    #expect(size.height.isFinite)
    #expect(size.height >= 0)
  }

  @Test func `the toolbar layouts take an infinite proposal, the strip still 38 pt tall`() throws {
    let infinite = ProposedViewSize(width: .infinity, height: .infinity)
    let graph = ViewGraph()
    var whole: [Size] = []
    var strip: [Size] = []
    let surface = graph.addSurface(
      VStack {
        ProposalProbe(proposal: infinite, report: { whole.append($0) }) {
          Text("Body").toolbar { Text("Add") }
        }
        ProposalProbe(proposal: infinite, report: { strip.append($0) }) {
          LayoutModifierView(content: Text("Add"), layout: ToolbarItemsLayout())
        }
      }, environment: themed(.light))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))
    #expect(whole.last == Size(width: .infinity, height: .infinity))
    #expect(strip.last == Size(width: .infinity, height: 38))
  }

  @Test(arguments: [0.0, 20, 38, 100])
  func `a toolbar strip is no taller than the bounds it is placed in`(height: Double) throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("Body").toolbar { Text("Add") }, environment: themed(.light))
    _ = graph.render(surface: surface, in: Size(width: 200, height: height))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let strip = try #require(findNode("Toolbar", in: tree)).info.bounds
    #expect(strip.height == min(38, height))
    #expect(strip.width == 200)
  }

  @Test
  func `toolbar, tooltip and searchable draw in the Light and the Dark theme, each its own colors`()
    throws
  {
    let light = SequoiaTheme.light
    let dark = SequoiaTheme.dark
    var frames: [SequoiaTheme: [DrawOp]] = [:]
    for theme in [light, dark] {
      let scheme = Comment("\(theme.colorScheme)")
      let graph = ViewGraph()
      let surface = graph.addSurface(
        Text("Body").frame(width: 200, height: 60)
          .toolbar {
            ToolbarItem(placement: .primaryAction) { Text("Add").help("Adds a row") }
          }
          .searchable(text: .constant(""), prompt: "Filter"),
        environment: themed(theme))
      let size = Size(width: 200, height: 132)
      let ops = graph.render(surface: surface, in: size)
      let tree = try #require(graph.accessibilityTree(for: surface))
      // The search strip above the toolbar strip, each over the elevated surface in the toolbar's case and the
      // window background in the search's, the body under both.
      let search = try #require(findNode("Search strip", in: tree)).info.bounds
      let toolbar = try #require(findNode("Toolbar", in: tree)).info.bounds
      #expect(search == Rect(x: 0, y: 0, width: 200, height: 34), "\(scheme)")
      #expect(toolbar == Rect(x: 0, y: 34, width: 200, height: 38), "\(scheme)")
      #expect(
        try #require(findNode("Body", in: tree)).info.bounds
          == Rect(x: 84.4, y: 93.5, width: 31.2, height: 17))
      #expect(rectFills(of: theme.colors.surfaceElevated, in: ops) == [toolbar], "\(scheme)")
      #expect(rectFills(of: theme.colors.windowBackground, in: ops) == [search], "\(scheme)")

      // The tooltip of a toolbar item is drawn over the body: the bubble, 4 pt under the item, reaches below the
      // strip into the body, and its text comes after the body's in the frame.
      let add = try #require(findNode("Add", in: tree)).info.bounds
      #expect(add == Rect(x: 164.6, y: 44.5, width: 23.4, height: 17), "\(scheme)")
      hover(graph, surface: surface, at: center(of: add))
      let hovered = graph.render(surface: surface, in: size)
      let hoveredTree = try #require(graph.accessibilityTree(for: surface))
      let bubble = try #require(findNode("Tooltip", in: hoveredTree)).info.bounds
      #expect(
        sameRect(bubble, Rect(x: midX(of: add) - 40, y: add.maxY + 4, width: 80, height: 22)),
        "\(scheme)")
      #expect(bubble.maxY > 72, "\(scheme): the bubble reaches into the body")
      let bodyText = try #require(textIndex("Body", in: hovered))
      let tipText = try #require(textIndex("Adds a row", in: hovered))
      #expect(bodyText < tipText, "\(scheme): the tooltip is drawn over the body")
      let bubbleFill =
        theme.colorScheme == .dark
        ? theme.colors.surfaceElevated : Color(red: 1, green: 253 / 255, blue: 245 / 255)
      #expect(
        sameRect(try #require(roundedRectFills(of: bubbleFill, in: hovered).first), bubble),
        "\(scheme)")
      #expect(roundedRectFills(of: bubbleFill, in: hovered).count == 1, "\(scheme)")
      let text = try #require(textStyle("Adds a row", in: hovered))
      #expect(text.color == theme.colors.labelPrimary, "\(scheme)")
      #expect(text.size == 11, "\(scheme)")
      frames[theme] = hovered
    }
    let lightOps = try #require(frames[light])
    let darkOps = try #require(frames[dark])
    #expect(lightOps.snapshot != darkOps.snapshot)
    #expect(
      roundedRectFills(of: Color(red: 1, green: 253 / 255, blue: 245 / 255), in: lightOps).count
        == 1,
      "the Light bubble is the warm white")
    #expect(
      roundedRectFills(of: dark.colors.surfaceElevated, in: darkOps).count == 1,
      "the Dark bubble is the elevated surface")
  }
}

private func opsContainsBorder(_ ops: [DrawOp], _ rect: Rect, _ color: Color) -> Bool {
  ops.contains(
    .innerBorder(
      rect, cornerRadius: 4, continuous: false, width: 0.5,
      stops: [GradientStop(color: color, location: 0), GradientStop(color: color, location: 1)]))
}
