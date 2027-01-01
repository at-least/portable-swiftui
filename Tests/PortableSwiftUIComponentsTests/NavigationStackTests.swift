import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private func findAccessibilityNode(label: String, in root: AccessibilityNode) -> AccessibilityNode?
{
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

/// The node labeled `label` under `tree`, or the test ends saying that none is.
private func requireNode(_ label: String, tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    tree.flatMap { findAccessibilityNode(label: label, in: $0) },
    "no accessibility node is labeled \"\(label)\"")
}

private func hasNode(_ label: String, in tree: AccessibilityNode?) -> Bool {
  tree.flatMap { findAccessibilityNode(label: label, in: $0) } != nil
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

/// Presses and releases the primary button at the center of `node`.
@MainActor
private func click(
  _ graph: ViewGraph, surface: SurfaceID, _ node: AccessibilityNode, timestamp: Double = 0
) {
  let point = center(of: node.info.bounds)
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.1))
}

private func fills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let fillColor) = op, fillColor == color else { return nil }
    return rect
  }
}

private struct DrawnText {
  var text: String
  var style: TextStyle
  var at: Point
  var width: Double
}

private func texts(in ops: [DrawOp]) -> [DrawnText] {
  ops.compactMap { op in
    guard case .text(let text, let style, let at, let width) = op else { return nil }
    return DrawnText(text: text, style: style, at: at, width: width)
  }
}

/// The bars of `color` that the back button's chevron is drawn with: two, in rotated spaces.
private func chevronBars(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRoundedRect(let rect, _, let fillColor) = op, fillColor == color else {
      return nil
    }
    return rect
  }
}

/// Whether `point` is where a test expects a text, to within a rounding error of the layout's arithmetic.
private func at(_ point: Point, x: Double, y: Double) -> Bool {
  abs(point.x - x) < 1e-9 && abs(point.y - y) < 1e-9
}

private func clickedActions(in actions: [PointerAction]) -> [PointerAction] {
  actions.filter {
    guard case .clicked = $0 else { return false }
    return true
  }
}

/// A value pushed onto the stacks of the tests.
private struct Item: Hashable, Sendable, CustomStringConvertible {
  var name: String
  var description: String { "Item(\(name))" }
}

/// A value of another type.
private struct Other: Hashable, Sendable {
  var id: Int
}

/// The paths of a stack given bindings, as an app holds them: in an `@Observable` model, so that the stack sees a
/// change made from outside as it sees one made from inside.
@Observable @MainActor private final class PathModel {
  var path = NavigationPath()
  var items: [Item] = []
}

/// The window the stacks of the tests are laid out in. Text is measured by `ViewGraph()`'s own
/// `FixedWidthTextMeasurer`: 0.6 of the size per character, a line 1.25 of the size rounded up, which the sizes the
/// tests expect come from.
private let stackSize = Size(width: 400, height: 300)

@MainActor
struct NavigationStackTests {
  private let theme = SequoiaTheme.light
  private let barRect = Rect(x: 0, y: 0, width: 400, height: 38)
  private let hairlineRect = Rect(x: 0, y: 37.5, width: 400, height: 0.5)
  /// The back button: a 12 pt inset, the 7 pt chevron, 4 pt, "Back" at 13 pt (4 x 7.8 = 31.2), a 12 pt inset.
  private let backRect = Rect(x: 0, y: 0, width: 66.2, height: 38)

  // MARK: NavigationPath

  @Test func `navigationPath appends, counts, removes and compares`() {
    var path = NavigationPath()
    #expect(path.isEmpty)
    #expect(path.count == 0)

    path.append(Item(name: "A"))
    path.append(Other(id: 2))
    #expect(!path.isEmpty)
    #expect(path.count == 2)

    // The entries keep their types: the same values in the same order make an equal path, another order or type
    // does not.
    var same = NavigationPath()
    same.append(Item(name: "A"))
    same.append(Other(id: 2))
    var reordered = NavigationPath()
    reordered.append(Other(id: 2))
    reordered.append(Item(name: "A"))
    #expect(path == same)
    #expect(path != reordered)
    #expect(path != NavigationPath([Item(name: "B")]))
    #expect(NavigationPath() == NavigationPath([] as [Item]))
    #expect(NavigationPath([Item(name: "A")]) != same)
    #expect(NavigationPath([Item(name: "A")]).count == 1)

    path.removeLast()
    #expect(path.count == 1)
    #expect(path == NavigationPath([Item(name: "A")]))
    path.removeLast(1)
    #expect(path.isEmpty)
    // Removing nothing is allowed.
    path.removeLast(0)
    #expect(path.isEmpty)
  }

  @Test func `navigationPath removeLast beyond its count stops the process`() async throws {
    // The process stops instead of leaving a path shorter than nothing.
    let result = await #expect(processExitsWith: .failure) {
      var path = NavigationPath([Item(name: "A")])
      path.removeLast(2)
    }
    try #require(result != nil)
  }

  // MARK: Stack and links

  @Test func `an empty stack shows its root under no bar, with no back button`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Open A", value: Item(name: "A"))
          Text("Root text")
        }
        .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    let ops = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    let link = try requireNode("Open A", tree: tree)
    let rootText = try requireNode("Root text", tree: tree)
    // The page starts at the top of the stack: no bar is laid out or drawn over it.
    #expect(link.info.bounds == Rect(x: 0, y: 0, width: 63.8, height: 20))
    #expect(rootText.info.bounds == Rect(x: 0, y: 24, width: 70.2, height: 17))
    #expect(!hasNode("Back", in: tree))
    #expect(fills(of: theme.colors.windowBackground, in: ops).isEmpty)
    #expect(fills(of: theme.colors.separator, in: ops).isEmpty)
    // The bar's content is one element of the accessibility tree, first of the stack's children: a static text
    // with an empty name and no bounds while the bar is not drawn.
    #expect(tree.children.count == 3)
    #expect(tree.children[0].info.role == .staticText)
    #expect(tree.children[0].info.label == "")
    #expect(tree.children[0].info.bounds == Rect(x: 0, y: 0, width: 0, height: 0))

    // The link is a button of the Sequoia theme.
    #expect(link.info.role == .button)
    #expect(link.info.actions == [.press, .focus])
  }

  @Test
  func
    `a value link pushes onto the stack's own path, resolving its destination, and the back button pops`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Open A", value: Item(name: "A"))
          Text("Root text")
        }
        .navigationDestination(for: Item.self) { item in
          VStack(alignment: .leading, spacing: 4) {
            Text("Detail \(item.name)")
            NavigationLink("Open B", value: Item(name: "B"))
          }
        }
      })
    _ = graph.render(surface: surface, in: stackSize)

    // Push: only the destination is shown, under the bar with the back button.
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    let pushedOps = graph.render(surface: surface, in: stackSize)
    let pushedTree = try #require(graph.accessibilityTree(for: surface))
    let back = try requireNode("Back", tree: pushedTree)
    let detail = try requireNode("Detail A", tree: pushedTree)
    #expect(!hasNode("Root text", in: pushedTree))
    #expect(!hasNode("Open A", in: pushedTree))
    #expect(hasNode("Open B", in: pushedTree))

    // The bar: 38 pt over the window background with a 0.5 pt hairline of the separator color under it, the back
    // button at its leading edge, the page from 38 pt down.
    #expect(fills(of: theme.colors.windowBackground, in: pushedOps) == [barRect])
    #expect(fills(of: theme.colors.separator, in: pushedOps) == [hairlineRect])
    #expect(back.info.role == .button)
    #expect(back.info.actions == [.press, .focus])
    #expect(back.info.bounds == backRect)
    #expect(detail.info.bounds == Rect(x: 0, y: 38, width: 62.4, height: 17))

    // The back button: two bars of the accent color for the chevron, and its title in the accent color, 4 pt
    // past the 7 pt chevron that starts 12 pt in.
    #expect(chevronBars(of: theme.colors.accent, in: pushedOps).count == 2)
    let backTexts = texts(in: pushedOps).filter { $0.text == "Back" }
    #expect(backTexts.count == 1)
    #expect(backTexts.first?.style.size == 13)
    #expect(backTexts.first?.style.color == theme.colors.accent)
    #expect(backTexts.first.map { at($0.at, x: 23, y: 10.5) } == true)

    // A second push goes deeper; the back button pops one entry at a time.
    click(
      graph, surface: surface,
      try requireNode("Open B", tree: graph.accessibilityTree(for: surface)),
      timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    let deeperTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Detail B", in: deeperTree))
    #expect(!hasNode("Detail A", in: deeperTree))
    #expect(try requireNode("Back", tree: deeperTree).info.bounds == backRect)
    click(graph, surface: surface, try requireNode("Back", tree: deeperTree), timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    let poppedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Detail A", in: poppedTree))
    #expect(!hasNode("Detail B", in: poppedTree))
    #expect(hasNode("Back", in: poppedTree))

    // Back to the root: the bar goes and the link is back.
    click(graph, surface: surface, try requireNode("Back", tree: poppedTree), timestamp: 3)
    let rootOps = graph.render(surface: surface, in: stackSize)
    let rootTree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("Back", in: rootTree))
    #expect(!hasNode("Detail A", in: rootTree))
    #expect(
      try requireNode("Open A", tree: rootTree).info.bounds
        == Rect(x: 0, y: 0, width: 63.8, height: 20))
    #expect(hasNode("Root text", in: rootTree))
    #expect(fills(of: theme.colors.windowBackground, in: rootOps).isEmpty)
  }

  @Test func `space on a focused link pushes and return on the back button pops`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open A", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    _ = graph.render(surface: surface, in: stackSize)

    // Tab focuses the link; Space pushes.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    _ = graph.render(surface: surface, in: stackSize)
    let pushedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Detail A", in: pushedTree))
    // The link that held the focus is unmounted with the root page: nothing is focused.
    #expect(graph.focusedID(for: surface) == nil)

    // Tab focuses the back button, the first focusable view of the stack; Return pops.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    _ = graph.render(surface: surface, in: stackSize)
    let poppedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("Detail A", in: poppedTree))
    #expect(hasNode("Open A", in: poppedTree))
  }

  @Test
  func `a bound NavigationPath receives pushes and pops, and its changes from outside are shown`()
    throws
  {
    let graph = ViewGraph()
    let model = PathModel()
    let surface = graph.addSurface(
      NavigationStack(path: Bindable(model).path) {
        NavigationLink("Open A", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    _ = graph.render(surface: surface, in: stackSize)

    // A click appends to the bound path, which the stack shows in the same frame.
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    #expect(model.path == NavigationPath([Item(name: "A")]))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Detail A", in: graph.accessibilityTree(for: surface)))

    // The back button removes from the bound path.
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 1)
    #expect(model.path.isEmpty)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(!hasNode("Detail A", in: graph.accessibilityTree(for: surface)))

    // A change made to the path from outside is shown: a push shows its destination, a pop the root.
    model.path.append(Item(name: "Z"))
    _ = graph.render(surface: surface, in: stackSize)
    let pushedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Detail Z", in: pushedTree))
    #expect(hasNode("Back", in: pushedTree))
    model.path.removeLast()
    _ = graph.render(surface: surface, in: stackSize)
    let poppedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("Detail Z", in: poppedTree))
    #expect(hasNode("Open A", in: poppedTree))
  }

  @Test func `a typed array path receives pushes and pops with the stack`() throws {
    let graph = ViewGraph()
    let model = PathModel()
    let surface = graph.addSurface(
      NavigationStack(path: Bindable(model).items) {
        NavigationLink("Open A", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    _ = graph.render(surface: surface, in: stackSize)
    #expect(model.items.isEmpty)

    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    #expect(model.items == [Item(name: "A")])
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Detail A", in: graph.accessibilityTree(for: surface)))

    // Changed from outside, the array is the stack's path too.
    model.items.append(Item(name: "B"))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Detail B", in: graph.accessibilityTree(for: surface)))

    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 1)
    #expect(model.items == [Item(name: "A")])
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Detail A", in: graph.accessibilityTree(for: surface)))
  }

  @Test func `a value of another type pushed onto a typed array path stops the process`()
    async throws
  {
    // A destination registered for a type the array cannot hold lets the link push; the write refuses.
    let result = await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let model = PathModel()
        let graph = ViewGraph()
        let surface = graph.addSurface(
          NavigationStack(path: Bindable(model).items) {
            NavigationLink("Open", value: "a string")
              .navigationDestination(for: String.self) { value in Text(value) }
          })
        _ = graph.render(surface: surface, in: stackSize)
        // The link is the page's only view: at the top-leading corner, 20 pt tall.
        _ = graph.sendPointerEvent(
          surface: surface, .down(button: .primary, position: Point(x: 5, y: 10), timestamp: 0))
        _ = graph.sendPointerEvent(
          surface: surface, .up(button: .primary, position: Point(x: 5, y: 10), timestamp: 0.1))
      }
    }
    try #require(result != nil)
  }

  @Test func `a link without a destination, outside a stack, or with a nil value pushes nothing`()
    throws
  {
    let graph = ViewGraph()
    let model = PathModel()
    let inside = graph.addSurface(
      NavigationStack(path: Bindable(model).path) {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("No destination", value: Other(id: 1))
          NavigationLink("Nil item", value: nil as Item?)
            .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
        }
      })
    _ = graph.render(surface: inside, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: inside))
    let noDestination = try requireNode("No destination", tree: tree)
    let nilItem = try requireNode("Nil item", tree: tree)

    // A link whose value has no destination is a working button that pushes nothing.
    #expect(noDestination.info.actions == [.press, .focus])
    click(graph, surface: inside, noDestination)
    #expect(model.path.isEmpty)
    _ = graph.render(surface: inside, in: stackSize)
    #expect(!hasNode("Back", in: graph.accessibilityTree(for: inside)))

    // A link with a nil value is disabled: no action, and a press on it reaches no handler.
    #expect(nilItem.info.actions.isEmpty)
    let pressActions = graph.sendPointerEvent(
      surface: inside,
      .down(button: .primary, position: center(of: nilItem.info.bounds), timestamp: 1))
    #expect(clickedActions(in: pressActions).isEmpty)
    #expect(model.path.isEmpty)

    // Outside any stack a link pushes nothing, and the process goes on.
    let outside = graph.addSurface(
      NavigationLink("Outside", value: Item(name: "A"))
        .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
        .navigationTitle("Nowhere")
    )
    _ = graph.render(surface: outside, in: stackSize)
    click(
      graph, surface: outside,
      try requireNode("Outside", tree: graph.accessibilityTree(for: outside)))
    _ = graph.render(surface: outside, in: stackSize)
    #expect(hasNode("Outside", in: graph.accessibilityTree(for: outside)))
    #expect(!hasNode("Detail A", in: graph.accessibilityTree(for: outside)))
    #expect(!hasNode("Back", in: graph.accessibilityTree(for: outside)))
    // The title set outside any stack draws no bar either.
    #expect(fills(of: theme.colors.windowBackground, in: graph.drawOps(for: outside)).isEmpty)
  }

  @Test
  func
    `a destination for the same type nested in a destination yields to the outer one, and an unmounted site is forgotten`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Open A", value: Item(name: "A"))
          NavigationLink("Root other", value: Other(id: 1))
        }
        .navigationDestination(for: Item.self) { item in
          VStack(alignment: .leading, spacing: 4) {
            Text("Outer detail \(item.name)")
            NavigationLink("Open A2", value: Item(name: "A2"))
            // The destination's own destination for Other answers a link inside it; the one for Item, the type
            // of the site around it, does not: the outer one answers.
            NavigationLink("Inner other", value: Other(id: 7))
              .navigationDestination(for: Item.self) { inner in Text("Inner detail \(inner.name)") }
              .navigationDestination(for: Other.self) { other in Text("Other \(other.id)") }
          }
        }
      })
    _ = graph.render(surface: surface, in: stackSize)

    // Into the destination: its own site for Other shows the page for a value of that type.
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Outer detail A", in: graph.accessibilityTree(for: surface)))
    click(
      graph, surface: surface,
      try requireNode("Inner other", tree: graph.accessibilityTree(for: surface)),
      timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Other 7", in: graph.accessibilityTree(for: surface)))
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)

    // A value of Item pushed from inside the destination is shown by the site closest to the root of the stack.
    click(
      graph, surface: surface,
      try requireNode("Open A2", tree: graph.accessibilityTree(for: surface)),
      timestamp: 3)
    _ = graph.render(surface: surface, in: stackSize)
    let deeperTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Outer detail A2", in: deeperTree))
    #expect(!hasNode("Inner detail A2", in: deeperTree))

    // Back on the root, the destination for Other inside the unmounted destination is forgotten: the root's link
    // for Other pushes nothing.
    click(graph, surface: surface, try requireNode("Back", tree: deeperTree), timestamp: 4)
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 5)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(!hasNode("Back", in: graph.accessibilityTree(for: surface)))
    click(
      graph, surface: surface,
      try requireNode("Root other", tree: graph.accessibilityTree(for: surface)),
      timestamp: 6)
    let afterOtherTree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("Other 1", in: afterOtherTree))
    #expect(!hasNode("Back", in: afterOtherTree))
    #expect(hasNode("Open A", in: afterOtherTree))
  }

  @Test func `the site of the root shows every page of its type, one deeper per push`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Folder 1", value: Item(name: "F1"))
          Text("Root text")
        }
        .navigationDestination(for: Item.self) { folder in
          // No destination of its own: the site of the root shows each page pushed from inside one.
          VStack(alignment: .leading, spacing: 4) {
            Text("Folder \(folder.name)")
            NavigationLink("Deeper", value: Item(name: folder.name + "x"))
          }
        }
      })
    _ = graph.render(surface: surface, in: stackSize)

    // F1: the destination for it, without the root's other content.
    click(
      graph, surface: surface,
      try requireNode("Folder 1", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    let firstTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Folder F1", in: firstTree))
    #expect(!hasNode("Root text", in: firstTree))
    #expect(try requireNode("Back", tree: firstTree).info.bounds == backRect)

    // F1x pushed from inside F1: the root's site shows the page of F1x, the last entry of its type, built anew.
    click(graph, surface: surface, try requireNode("Deeper", tree: firstTree), timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    let secondTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Folder F1x", in: secondTree))
    #expect(!hasNode("Folder F1", in: secondTree))
    #expect(hasNode("Deeper", in: secondTree))

    // F1xx, then back to the root through F1x and F1.
    click(graph, surface: surface, try requireNode("Deeper", tree: secondTree), timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Folder F1xx", in: graph.accessibilityTree(for: surface)))
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 3)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Folder F1x", in: graph.accessibilityTree(for: surface)))
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 4)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Folder F1", in: graph.accessibilityTree(for: surface)))
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 5)
    _ = graph.render(surface: surface, in: stackSize)
    let rootTree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("Back", in: rootTree))
    #expect(hasNode("Root text", in: rootTree))
  }

  // MARK: Bar

  @Test
  func `the bar shows the title and subtitle of the page, and is drawn for a title at depth 0`()
    throws
  {
    let graph = ViewGraph()
    func stack() -> some View {
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationTitle("Home")
          .navigationSubtitle("3 items")
          .navigationDestination(for: Item.self) { item in
            Text("Detail \(item.name)")
              .navigationTitle("Title \(item.name)")
              .navigationSubtitle("Sub \(item.name)")
          }
      }
    }
    let titled = graph.addSurface(stack())
    let rootOps = graph.render(surface: titled, in: stackSize)
    let rootTree = try #require(graph.accessibilityTree(for: titled))

    // The root page's title draws the bar at depth 0: 38 pt with its hairline, no back button, the page from 38 pt.
    #expect(!hasNode("Back", in: rootTree))
    #expect(fills(of: theme.colors.windowBackground, in: rootOps) == [barRect])
    #expect(fills(of: theme.colors.separator, in: rootOps) == [hairlineRect])
    let open = try requireNode("Open", tree: rootTree)
    #expect(open.info.bounds == Rect(x: 0, y: 38, width: 48.2, height: 20))

    // The bar's content is one element named by the title and valued by the subtitle, over the bar. The title,
    // 13 pt bold in the primary label color, and the subtitle, 11 pt in the secondary one, are each centered in
    // the bar: "Home" is 31.2 pt wide and 17 pt tall, "3 items" 46.2 pt and 14 pt, the two 31 pt together,
    // 3.5 pt from the top of the bar.
    let rootTitle = try requireNode("Home", tree: rootTree)
    #expect(rootTitle.info.role == .staticText)
    #expect(rootTitle.info.value == "3 items")
    #expect(rootTitle.info.bounds == barRect)
    let rootTexts = texts(in: rootOps)
    #expect(
      rootTexts.contains {
        $0.text == "Home" && $0.style.size == 13 && $0.style.weight == .bold
          && $0.style.color == theme.colors.labelPrimary && at($0.at, x: 184.4, y: 3.5)
      })
    #expect(
      rootTexts.contains {
        $0.text == "3 items" && $0.style.size == 11 && $0.style.weight == .regular
          && $0.style.color == theme.colors.labelSecondary && at($0.at, x: 176.9, y: 20.5)
      })

    // The destination sets its own title and subtitle, and the bar shows them while it is on top: centered from
    // the back button (66.2 pt) to the trailing edge of the 400 pt, "Title A" at 13 pt is 54.6 pt wide and
    // "Sub A" at 11 pt 33 pt.
    click(graph, surface: titled, open)
    let pushedOps = graph.render(surface: titled, in: stackSize)
    let pushedTitle = try requireNode("Title A", tree: graph.accessibilityTree(for: titled))
    #expect(pushedTitle.info.value == "Sub A")
    #expect(pushedTitle.info.bounds == barRect)
    let pushedTexts = texts(in: pushedOps)
    #expect(pushedTexts.contains { $0.text == "Title A" && at($0.at, x: 205.8, y: 3.5) })
    #expect(pushedTexts.contains { $0.text == "Sub A" && at($0.at, x: 216.6, y: 20.5) })
    #expect(!pushedTexts.contains { $0.text == "Home" })

    // Popped, the bar shows the root page's title and subtitle again.
    click(
      graph, surface: titled, try requireNode("Back", tree: graph.accessibilityTree(for: titled)),
      timestamp: 1)
    _ = graph.render(surface: titled, in: stackSize)
    let poppedTree = try #require(graph.accessibilityTree(for: titled))
    #expect(try requireNode("Home", tree: poppedTree).info.value == "3 items")
    #expect(!hasNode("Title A", in: poppedTree))

    // A page that sets no title and no subtitle draws no bar at depth 0, and the bar of its back button alone
    // once pushed.
    let bare = graph.addSurface(
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    let bareOps = graph.render(surface: bare, in: stackSize)
    #expect(fills(of: theme.colors.windowBackground, in: bareOps).isEmpty)
    #expect(
      try requireNode("Open", tree: graph.accessibilityTree(for: bare)).info.bounds
        == Rect(x: 0, y: 0, width: 48.2, height: 20))
    click(graph, surface: bare, try requireNode("Open", tree: graph.accessibilityTree(for: bare)))
    let pushedBareOps = graph.render(surface: bare, in: stackSize)
    let pushedBareTree = try #require(graph.accessibilityTree(for: bare))
    #expect(fills(of: theme.colors.windowBackground, in: pushedBareOps) == [barRect])
    #expect(hasNode("Back", in: pushedBareTree))
    #expect(hasNode("Detail A", in: pushedBareTree))
    #expect(texts(in: pushedBareOps).map(\.text) == ["Back", "Detail A"])
  }

  @Test func `the back button highlights on hover and presses on press`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
          .navigationTitle("Home")
      })
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface, try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    let back = try requireNode("Back", tree: graph.accessibilityTree(for: surface))
    let highlight = Rect(x: 5, y: 5, width: 56.2, height: 28)

    // Hovered: the highlight of a toolbar button, 5 pt inside the back button.
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: back.info.bounds), timestamp: 1))
    let hoveredOps = graph.render(surface: surface, in: stackSize)
    #expect(
      hoveredOps.contains {
        .fillRoundedRect(highlight, cornerRadius: 5, theme.colors.controlFillHover) == $0
      })

    // Pressed: the pressed fill.
    _ = graph.sendPointerEvent(
      surface: surface,
      .down(button: .primary, position: center(of: back.info.bounds), timestamp: 2))
    let pressedOps = graph.render(surface: surface, in: stackSize)
    #expect(
      pressedOps.contains {
        .fillRoundedRect(highlight, cornerRadius: 5, theme.colors.controlFillPressed) == $0
      })
    _ = graph.sendPointerEvent(
      surface: surface,
      .up(button: .primary, position: center(of: back.info.bounds), timestamp: 2.1))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(!hasNode("Back", in: graph.accessibilityTree(for: surface)))
  }

  @Test func `light and dark themes draw the bar with their own colors`() throws {
    let graph = ViewGraph()
    func stack(_ theme: SequoiaTheme) -> some View {
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationTitle("Home")
          .navigationDestination(for: Item.self) { item in
            Text("Detail \(item.name)").navigationTitle("Title A")
          }
      }
      .sequoiaTheme(theme)
    }
    let light = graph.addSurface(stack(.light))
    let dark = graph.addSurface(stack(.dark))
    _ = graph.render(surface: light, in: stackSize)
    _ = graph.render(surface: dark, in: stackSize)
    click(graph, surface: light, try requireNode("Open", tree: graph.accessibilityTree(for: light)))
    click(graph, surface: dark, try requireNode("Open", tree: graph.accessibilityTree(for: dark)))
    let lightOps = graph.render(surface: light, in: stackSize)
    let darkOps = graph.render(surface: dark, in: stackSize)

    // Both themes lay the same bar out and differ in the colors alone: the fill, the hairline, the chevron and the
    // title.
    for (surface, ops, theme) in [
      (light, lightOps, SequoiaTheme.light), (dark, darkOps, SequoiaTheme.dark),
    ] {
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(try requireNode("Back", tree: tree).info.bounds == backRect)
      #expect(try requireNode("Title A", tree: tree).info.bounds == barRect)
      #expect(fills(of: theme.colors.windowBackground, in: ops) == [barRect])
      #expect(fills(of: theme.colors.separator, in: ops) == [hairlineRect])
      #expect(chevronBars(of: theme.colors.accent, in: ops).count == 2)
      #expect(
        texts(in: ops).contains {
          $0.text == "Title A" && at($0.at, x: 205.8, y: 10.5)
            && $0.style.color == theme.colors.labelPrimary
        })
    }
    #expect(fills(of: SequoiaTheme.dark.colors.windowBackground, in: lightOps).isEmpty)
    #expect(fills(of: SequoiaTheme.light.colors.windowBackground, in: darkOps).isEmpty)
    #expect(lightOps.count == darkOps.count)
    #expect(lightOps.snapshot != darkOps.snapshot)
  }

  // MARK: safeAreaInset

  @Test func `safeAreaInset places the inset along each edge, aligned and spaced`() throws {
    let graph = ViewGraph()
    let size = Size(width: 200, height: 200)

    /// The content and the inset of `view` laid out in `size`: their frames, in that order.
    func frames(_ view: some View) throws -> (content: Rect, inset: Rect) {
      let surface = graph.addSurface(view)
      _ = graph.render(surface: surface, in: size)
      let tree = try #require(graph.accessibilityTree(for: surface))
      return (
        try requireNode("Content", tree: tree).info.bounds,
        try requireNode("Inset", tree: tree).info.bounds
      )
    }

    // "Content" at 13 pt is 54.6 x 17 and "Inset" 39 x 17.
    let contentSize = Size(width: 54.6, height: 17)
    let insetSize = Size(width: 39, height: 17)

    // .bottom, centered, 4 pt apart: the inset under the content, their middles aligned.
    let bottom = try frames(
      Text("Content").safeAreaInset(edge: .bottom, spacing: 4) { Text("Inset") })
    #expect(bottom.content.size == contentSize)
    #expect(bottom.inset.size == insetSize)
    #expect(bottom.inset.y == bottom.content.maxY + 4)
    #expect(bottom.inset.x + bottom.inset.width / 2 == bottom.content.x + bottom.content.width / 2)

    // .top, leading, flush (nil spacing): the inset over the content, at its leading edge.
    let top = try frames(
      Text("Content").safeAreaInset(edge: .top, alignment: .leading) { Text("Inset") })
    #expect(top.content.y == top.inset.maxY)
    #expect(top.inset.x == top.content.x)

    // .top, trailing, 6 pt apart.
    let topTrailing = try frames(
      Text("Content").safeAreaInset(edge: .top, alignment: .trailing, spacing: 6) { Text("Inset") })
    #expect(topTrailing.inset.maxX == topTrailing.content.maxX)
    #expect(topTrailing.content.y == topTrailing.inset.maxY + 6)

    // .leading, 3 pt apart: the inset before the content, centered on it.
    let leading = try frames(
      Text("Content").safeAreaInset(edge: .leading, spacing: 3) { Text("Inset") })
    #expect(leading.inset.maxX + 3 == leading.content.x)
    #expect(
      leading.inset.y + leading.inset.height / 2 == leading.content.y + leading.content.height / 2)

    // .trailing, top aligned, 6 pt apart: the inset after the content.
    let trailing = try frames(
      Text("Content").safeAreaInset(edge: .trailing, alignment: .top, spacing: 6) { Text("Inset") })
    #expect(trailing.content.maxX + 6 == trailing.inset.x)
    #expect(trailing.inset.y == trailing.content.y)

    // The modifier is as large as both: the content with the spacing and the inset along the edge's axis, and as
    // the larger of the two along the other.
    #expect(bottom.content.height + 4 + bottom.inset.height == 38)
    #expect(leading.content.width + 3 + leading.inset.width == 96.6)

    // A content that fills what it is proposed leaves the inset its band at the edge, to the window's edges.
    let filling = graph.addSurface(
      Color.red.safeAreaInset(edge: .bottom) { Color.blue.frame(height: 20) })
    _ = graph.render(surface: filling, in: size)
    let fillingOps = graph.drawOps(for: filling)
    #expect(fills(of: .red, in: fillingOps) == [Rect(x: 0, y: 0, width: 200, height: 180)])
    #expect(fills(of: .blue, in: fillingOps) == [Rect(x: 0, y: 180, width: 200, height: 20)])
  }
}
