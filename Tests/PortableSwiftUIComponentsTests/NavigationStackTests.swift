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

/// The `.text` op drawing `string`, or `nil` where none does.
private func drawnText(_ string: String, in ops: [DrawOp]) -> DrawnText? {
  texts(in: ops).first { $0.text == string }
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

/// Whether `ops` holds `run` whole, one command after another.
private func contains(_ run: [DrawOp], in ops: [DrawOp]) -> Bool {
  guard run.count <= ops.count else { return false }
  return ops.indices.dropLast(max(0, run.count - 1)).contains { index in
    Array(ops[index..<index + run.count]) == run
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

/// A measurer of the vertical metrics of the bundled Inter: a line `1.25` of the size rounded up, its first baseline
/// at the ascent rounded, `0.969` of the size, and its capitals `1490/2048` of it. The baseline is not the middle of
/// the line's capitals, as `FixedWidthTextMeasurer` puts it, so a text centered by its line and one centered by its
/// capitals lie at different heights.
@MainActor
private struct AscentTextMeasurer: TextMeasurer {
  static let ascentRatio = 0.969

  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
    let size = FixedWidthTextMeasurer().measure(text, style: style, proposedWidth: proposedWidth)
    return TextMetrics(
      size: size,
      firstBaseline: (style.size * Self.ascentRatio).rounded(),
      capHeight: style.size * FixedWidthTextMeasurer.capHeightRatio)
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

/// Whether the root of a stack shows its subtitle, as an app holds such a flag: in an `@Observable` model.
@Observable @MainActor private final class LoadingModel {
  var loading = true
}

/// A count an app shows in a title, held as an app holds it.
@Observable @MainActor private final class CountModel {
  var count = 0
}

/// The pages of a stack that appeared and disappeared, in their order.
@MainActor private final class PageLog {
  var appeared: [String] = []
  var disappeared: [String] = []
}

/// The path of a stack given a binding and whether its page for an `Item` declares a destination for `Other`, as an
/// app holds them.
@Observable @MainActor private final class ConditionalModel {
  var path = NavigationPath()
  var declares = true
}

/// The root of a stack whose page for an `Item` declares a destination for `Other` while `model.declares`, with a
/// link to that type and one to a deeper page of `Item`.
private struct ConditionalRoot: View {
  var model: ConditionalModel

  var body: some View {
    NavigationStack(path: Bindable(model).path) {
      VStack(alignment: .leading, spacing: 4) {
        NavigationLink("Open A", value: Item(name: "A"))
        NavigationLink("Root other", value: Other(id: 9))
      }
      .navigationDestination(for: Item.self) { item in
        VStack(alignment: .leading, spacing: 4) {
          Text("Page \(item.name)")
          NavigationLink("Open other", value: Other(id: 1))
          if model.declares {
            EmptyView().navigationDestination(for: Other.self) { other in
              Text("Other page \(other.id)")
            }
          }
          NavigationLink("Deeper", value: Item(name: "A2"))
        }
      }
    }
  }
}

/// The root of a stack whose subtitle comes and goes with `model.loading`, as a view's body reads the model.
private struct LoadingRoot: View {
  var model: LoadingModel

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 4) {
        NavigationLink("Open", value: Item(name: "A"))
        if model.loading {
          EmptyView().navigationSubtitle("Loading...")
        }
      }
      .navigationTitle("Home")
      .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
    }
  }
}

/// A view setting the title of its page from `model.count`, around an inner view that sets its own.
private struct TitledOuter: View {
  var model: CountModel

  var body: some View {
    TitledInner().navigationTitle("Outer \(model.count)")
  }
}

/// An inner view that sets the title of its page and compares equal to any other of its kind, so a rebuild of the
/// view around it passes it over.
private struct TitledInner: View, Equatable {
  var body: some View {
    Text("Inner").navigationTitle("Inner")
  }

  nonisolated static func == (lhs: TitledInner, rhs: TitledInner) -> Bool { true }
}

/// A page of a folder: its name with a count of its own state, a button counting, and a link to a folder under it.
private struct FolderPage: View {
  var folder: String
  var log: PageLog
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Folder \(folder) count \(count)")
      Button("Increment \(folder)") { count += 1 }
      NavigationLink("Open \(folder)/sub", value: Item(name: folder + "/sub"))
    }
    .onAppear { log.appeared.append(folder) }
    .onDisappear { log.disappeared.append(folder) }
  }
}

/// A value the hidden root of a stack reads, as an app holds it.
@Observable @MainActor private final class FeedModel {
  var revision = 0
}

/// What the root of `HomeRoot` was told, in its order.
@MainActor private final class HomeLog {
  var appeared = 0
  var disappeared = 0
  var counts: [Int] = []
  var revisions: [Int] = []
  var presses = 0
  var hovers: [Bool] = []
}

/// The root of a stack with state of its own, whose destination for an `Item` is declared on a view inside it, beside
/// a header, and whose pushed page shows and changes that state.
private struct HomeRoot: View {
  var path: Binding<NavigationPath>
  var feed: FeedModel
  var log: HomeLog

  var body: some View {
    NavigationStack(path: path) {
      Home(feed: feed, log: log)
    }
  }
}

private struct Home: View {
  var feed: FeedModel
  var log: HomeLog
  @State private var count = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("Root Header")
      Text("Home count \(count) revision \(feed.revision)")
        .onChange(of: count) { log.counts.append(count) }
        .onChange(of: feed.revision) { log.revisions.append(feed.revision) }
      Button("Root press") { log.presses += 1 }
        .onHover { log.hovers.append($0) }
      HomeLinks(count: $count)
    }
    .onAppear { log.appeared += 1 }
    .onDisappear { log.disappeared += 1 }
  }
}

private struct HomeLinks: View {
  @Binding var count: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      NavigationLink("Open", value: Item(name: "one"))
    }
    .navigationDestination(for: Item.self) { item in
      VStack(alignment: .leading, spacing: 4) {
        Text("Page of \(item.name) sees \(count)")
        Button("Add to home") { count += 1 }
      }
    }
  }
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

  @Test func `a stack whose root is an EmptyView lays out no page and draws no bar`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(NavigationStack { EmptyView() })
    let ops = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // The bar's content alone is under the window: no page node, no back button and no fill.
    #expect(tree.children.count == 1)
    #expect(tree.children[0].info.role == .staticText)
    #expect(fills(of: theme.colors.windowBackground, in: ops).isEmpty)
    #expect(!hasNode("Back", in: tree))
  }

  @Test func `a stack whose root is a false condition lays out no page`() throws {
    let show = false
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        if show { Text("Shown") }
      })
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    #expect(!hasNode("Shown", in: tree))
    #expect(tree.children.count == 1)
  }

  @Test func `a stack whose root holds two views lays both out in its page`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        Text("First")
        Text("Second")
      })
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // Each view is laid out in the page at the stack's top-leading corner, as the surface lays a root of several
    // views out: neither is left with no frame.
    let first = try requireNode("First", tree: tree).info.bounds
    let second = try requireNode("Second", tree: tree).info.bounds
    #expect(first.width > 0)
    #expect(first.height > 0)
    #expect(second.width > 0)
    #expect(second.height > 0)
    #expect(Point(x: first.x, y: first.y) == Point(x: 0, y: 0))
    #expect(Point(x: second.x, y: second.y) == Point(x: 0, y: 0))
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

  @Test func `pressing the back button twice before the next frame pops once`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open A", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    let back = try requireNode("Back", tree: graph.accessibilityTree(for: surface))

    // The back button is still in the tree until the next frame: a second press on it finds nothing to pop, and
    // the process goes on.
    click(graph, surface: surface, back, timestamp: 1)
    click(graph, surface: surface, back, timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Open A", in: tree))
    #expect(!hasNode("Back", in: tree))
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

    // A link with a nil value is disabled: no action, and a press and a release on it reach no handler.
    #expect(nilItem.info.actions.isEmpty)
    let point = center(of: nilItem.info.bounds)
    _ = graph.sendPointerEvent(
      surface: inside, .down(button: .primary, position: point, timestamp: 1))
    let releaseActions = graph.sendPointerEvent(
      surface: inside, .up(button: .primary, position: point, timestamp: 1.1))
    #expect(clickedActions(in: releaseActions).isEmpty)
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

  @Test func `a disabled link takes no press, no focus and no action`() throws {
    let model = PathModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack(path: Bindable(model).path) {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Own disabled", value: Item(name: "A")).disabled(true)
          VStack(alignment: .leading, spacing: 4) {
            NavigationLink("Inside disabled", value: Item(name: "B"))
          }
          .disabled(true)
          NavigationLink("Enabled", value: Item(name: "C"))
        }
        .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // A link disabled by its own modifier or by one around it is no button to assistive technology, and a press
    // and a release on it reach no handler.
    for label in ["Own disabled", "Inside disabled"] {
      let node = try requireNode(label, tree: tree)
      #expect(node.info.actions.isEmpty, "\(label) offers no action")
      click(graph, surface: surface, node, timestamp: 1)
    }
    #expect(model.path.isEmpty)

    // Tab passes the disabled links over: Space on the focused view is the enabled link's push.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    #expect(model.path == NavigationPath([Item(name: "C")]))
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

    // Into the destination: its own site for Other shows the page for a value of that type in place of the whole
    // page, as a site on the page's root would: nothing of the page it was declared in stays beside it.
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
    let otherTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Other 7", in: otherTree))
    #expect(!hasNode("Outer detail A", in: otherTree), "the page is replaced whole")
    #expect(!hasNode("Inner other", in: otherTree))
    #expect(hasNode("Back", in: otherTree))
    click(
      graph, surface: surface, try requireNode("Back", tree: otherTree),
      timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Outer detail A", in: graph.accessibilityTree(for: surface)))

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
    _ = graph.render(surface: surface, in: stackSize)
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

  @Test func `chained destinations show the page of the top entry alone`() throws {
    let model = PathModel()
    model.path.append(Item(name: "first"))
    model.path.append(Other(id: 2))
    model.path.append(Item(name: "top"))
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack(path: Bindable(model).path) {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Open", value: Item(name: "x"))
          Text("Root text")
        }
        .navigationDestination(for: Item.self) { item in Text("Page A \(item.name)") }
        .navigationDestination(for: Other.self) { other in Text("Page B \(other.id)") }
      })
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // The destinations chained on the root each answer their own type: the page shown is the top entry's, not
    // the one of the type declared last, and nothing of the root stays beside it.
    #expect(hasNode("Page A top", in: tree))
    #expect(!hasNode("Page B 2", in: tree))
    #expect(!hasNode("Root text", in: tree))
    #expect(hasNode("Back", in: tree))
  }

  @Test
  func `a value pushed from inside the page of another type resolves its chained destination`()
    throws
  {
    let model = PathModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack(path: Bindable(model).path) {
        VStack(alignment: .leading, spacing: 4) {
          NavigationLink("Open B", value: Other(id: 1))
          NavigationLink("Open A", value: Item(name: "x"))
        }
        .navigationDestination(for: Item.self) { item in
          VStack(alignment: .leading, spacing: 4) {
            Text("Page A \(item.name)")
            NavigationLink("Open B again", value: Other(id: 9))
          }
        }
        .navigationDestination(for: Other.self) { other in
          VStack(alignment: .leading, spacing: 4) {
            Text("Page B \(other.id)")
            NavigationLink("Open A from B", value: Item(name: "from B"))
          }
        }
      })
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open B", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Page B 1", in: graph.accessibilityTree(for: surface)))

    // The destination for Item, chained beside the one for Other that shows this page, still answers a link
    // inside the page.
    click(
      graph, surface: surface,
      try requireNode("Open A from B", tree: graph.accessibilityTree(for: surface)), timestamp: 1)
    #expect(model.path.count == 2)
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Page A from B", in: tree))
    #expect(!hasNode("Page B 1", in: tree))
  }

  @Test func `a pushed destination replaces the page it was pushed from, alone`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        VStack(alignment: .leading, spacing: 4) {
          Text("Sidebar")
          NavigationLink("Open", value: Item(name: "x"))
        }
        .navigationDestination(for: Item.self) { item in
          VStack(alignment: .leading, spacing: 4) {
            Text("Page \(item.name)")
            NavigationLink("Deeper", value: Item(name: "y"))
          }
        }
      })
    _ = graph.render(surface: surface, in: stackSize)

    // The destination takes the page's place whole: nothing of the root stays beside it.
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    let pushedTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Page x", in: pushedTree))
    #expect(!hasNode("Sidebar", in: pushedTree))
    #expect(!hasNode("Open", in: pushedTree))

    // As it does again one level deeper.
    click(
      graph, surface: surface,
      try requireNode("Deeper", tree: graph.accessibilityTree(for: surface)), timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    let deeperTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Page y", in: deeperTree))
    #expect(!hasNode("Page x", in: deeperTree))
    #expect(!hasNode("Sidebar", in: deeperTree))
  }

  @Test
  func
    `pushing a value of the same type mounts the page anew, with fresh state and its own appear and disappear`()
    throws
  {
    let log = PageLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open A", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in
            FolderPage(folder: item.name, log: log)
          }
      })
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Increment A", tree: graph.accessibilityTree(for: surface)), timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Folder A count 1", in: graph.accessibilityTree(for: surface)))

    // A/sub pushed from inside A: the page of A disappears with its state, and the page of A/sub starts afresh.
    click(
      graph, surface: surface,
      try requireNode("Open A/sub", tree: graph.accessibilityTree(for: surface)), timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Folder A/sub count 0", in: tree))
    #expect(!hasNode("Folder A count 1", in: tree))
    #expect(log.appeared == ["A", "A/sub"])
    #expect(log.disappeared == ["A"])
  }

  // MARK: A destination declared inside the root

  @Test func `a destination declared inside the root replaces the whole root page`() throws {
    let model = PathModel()
    let log = HomeLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      HomeRoot(path: Bindable(model).path, feed: FeedModel(), log: log))
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    let ops = graph.render(surface: surface, in: stackSize)

    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Page of one sees 0", in: tree))
    #expect(hasNode("Back", in: tree))
    #expect(!hasNode("Root Header", in: tree))
    #expect(!hasNode("Home count 0 revision 0", in: tree))
    #expect(!hasNode("Root press", in: tree))
    #expect(drawnText("Page of one sees 0", in: ops) != nil)
    #expect(drawnText("Root Header", in: ops) == nil)
    #expect(drawnText("Root press", in: ops) == nil)

    click(graph, surface: surface, try requireNode("Back", tree: tree), timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    let backTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Root Header", in: backTree))
    #expect(!hasNode("Page of one", in: backTree))
    #expect(!hasNode("Back", in: backTree))
  }

  @Test
  func `the hidden root keeps its state, stays mounted and takes what the pushed page changes`()
    throws
  {
    let model = PathModel()
    let feed = FeedModel()
    let log = HomeLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(HomeRoot(path: Bindable(model).path, feed: feed, log: log))
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)

    click(
      graph, surface: surface,
      try requireNode("Add to home", tree: graph.accessibilityTree(for: surface)), timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    _ = graph.render(surface: surface, in: stackSize)
    // The hidden root reacted to the change of its state, and the page of the destination reads it.
    #expect(log.counts == [1])
    #expect(hasNode("Page of one sees 1", in: graph.accessibilityTree(for: surface)))

    // As it does to a change of a model it reads.
    feed.revision = 7
    _ = graph.render(surface: surface, in: stackSize)
    #expect(log.revisions == [7])
    // Nothing is left to do: the page and the root under it settle.
    _ = graph.render(surface: surface, in: stackSize)
    #expect(graph.update().isEmpty)

    click(
      graph, surface: surface,
      try requireNode("Back", tree: graph.accessibilityTree(for: surface)), timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Home count 1 revision 7", in: graph.accessibilityTree(for: surface)))
    #expect(log.appeared == 1)
    #expect(log.disappeared == 0)

    // The state is the same one for the next push.
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)), timestamp: 3)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Page of one sees 1", in: graph.accessibilityTree(for: surface)))
  }

  @Test
  func `a path filled before the first render shows the page of a destination inside the root`()
    throws
  {
    let model = PathModel()
    model.path.append(Item(name: "first"))
    let log = HomeLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      HomeRoot(path: Bindable(model).path, feed: FeedModel(), log: log))
    let ops = graph.render(surface: surface, in: stackSize)

    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Page of first sees 0", in: tree))
    #expect(!hasNode("Root Header", in: tree))
    #expect(drawnText("Root Header", in: ops) == nil)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(graph.update().isEmpty)
  }

  @Test func `the controls of the hidden root are neither pressed, hovered nor focused`() throws {
    let model = PathModel()
    let log = HomeLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      HomeRoot(path: Bindable(model).path, feed: FeedModel(), log: log))
    _ = graph.render(surface: surface, in: stackSize)
    let rootPress = try requireNode("Root press", tree: graph.accessibilityTree(for: surface))
    let position = center(of: rootPress.info.bounds)

    // Focus on the root's button, and the pointer over it.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    #expect(log.presses == 1)
    _ = graph.sendPointerEvent(surface: surface, .move(position: position, timestamp: 1))
    #expect(log.hovers == [true])

    model.path.append(Item(name: "one"))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(log.hovers == [true, false])
    #expect(graph.focusedID(for: surface) == nil)

    // Where the button was, a press and a move find nothing of the root.
    click(graph, surface: surface, rootPress, timestamp: 2)
    _ = graph.sendPointerEvent(surface: surface, .move(position: position, timestamp: 3))
    #expect(log.presses == 1)
    #expect(log.hovers == [true, false])

    // Tab goes round the back button and the button of the page alone.
    var focused: [InteractionID] = []
    for _ in 0..<6 {
      #expect(graph.sendKey(surface: surface, .tab))
      focused.append(try #require(graph.focusedID(for: surface)))
    }
    #expect(Set(focused).count == 2)
  }

  // MARK: Bar

  @Test
  func
    `a destination declared inside a page shows the page of its entry whole, which leaves and comes back mounted anew`()
    throws
  {
    let log = PageLog()
    let graph = ViewGraph()
    // The page for an Item declares, on a view inside it, the destination for Other: a page of folders that counts
    // its own state, and a page for Other.
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open A", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in
            VStack(alignment: .leading, spacing: 4) {
              NavigationLink("Open other", value: Other(id: 7))
                .navigationDestination(for: Other.self) { other in
                  VStack(alignment: .leading, spacing: 4) {
                    Text("Other page \(other.id)")
                    NavigationLink("Deeper item", value: Item(name: "A9"))
                  }
                  .onAppear { log.appeared.append("Other \(other.id)") }
                  .onDisappear { log.disappeared.append("Other \(other.id)") }
                }
              FolderPage(folder: item.name, log: log)
            }
          }
      })
    _ = graph.render(surface: surface, in: stackSize)
    // The root shows the link alone; the page for A, with the destination for Other declared inside it, comes on
    // the push.
    #expect(log.appeared == [])
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)
    #expect(log.appeared == ["A"])
    click(
      graph, surface: surface,
      try requireNode("Increment A", tree: graph.accessibilityTree(for: surface)), timestamp: 0.5)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Folder A count 1", in: graph.accessibilityTree(for: surface)))

    // The page for Other replaces the page that declared it whole, and that page disappears with its state.
    click(
      graph, surface: surface,
      try requireNode("Open other", tree: graph.accessibilityTree(for: surface)), timestamp: 1)
    _ = graph.render(surface: surface, in: stackSize)
    let otherTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Other page 7", in: otherTree))
    #expect(!hasNode("Folder A count 1", in: otherTree))
    #expect(!hasNode("Open other", in: otherTree))
    #expect(hasNode("Back", in: otherTree))
    #expect(log.appeared == ["A", "Other 7"])
    #expect(log.disappeared == ["A"])

    // An Item pushed from inside that page is shown by the site on the root, the one closest to it, as a page of its
    // own; back from it, the page for Other is shown again, mounted anew, and back once more, the page that declared
    // it, mounted anew too: its count starts over.
    click(
      graph, surface: surface,
      try requireNode("Deeper item", tree: otherTree), timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)
    let itemTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Folder A9 count 0", in: itemTree))
    #expect(!hasNode("Other page 7", in: itemTree))
    click(graph, surface: surface, try requireNode("Back", tree: itemTree), timestamp: 3)
    _ = graph.render(surface: surface, in: stackSize)
    let backOther = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Other page 7", in: backOther))
    #expect(!hasNode("Folder A count", in: backOther))
    #expect(log.appeared == ["A", "Other 7", "A9", "Other 7"])
    click(graph, surface: surface, try requireNode("Back", tree: backOther), timestamp: 4)
    _ = graph.render(surface: surface, in: stackSize)
    let backA = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Folder A count 0", in: backA))
    #expect(hasNode("Open other", in: backA))
    #expect(log.appeared == ["A", "Other 7", "A9", "Other 7", "A"])
    #expect(log.disappeared == ["A", "Other 7", "A9", "Other 7"])
    // The page that declared the destination is back: its link pushes again.
    click(graph, surface: surface, try requireNode("Open other", tree: backA), timestamp: 5)
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Other page 7", in: graph.accessibilityTree(for: surface)))
  }

  @Test func `a destination gone from a page shown again no longer answers`() throws {
    let model = ConditionalModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(ConditionalRoot(model: model))
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open A", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: stackSize)

    // The page declares the destination: its link pushes.
    click(
      graph, surface: surface,
      try requireNode("Open other", tree: graph.accessibilityTree(for: surface)), timestamp: 1)
    #expect(model.path.count == 2)
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 2)
    _ = graph.render(surface: surface, in: stackSize)

    // A deeper page is pushed over it, the declaration leaves the model, and the page is shown again: the
    // declaration it had is gone with its view, and the link pushes nothing.
    click(
      graph, surface: surface,
      try requireNode("Deeper", tree: graph.accessibilityTree(for: surface)), timestamp: 3)
    _ = graph.render(surface: surface, in: stackSize)
    model.declares = false
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface, try requireNode("Back", tree: graph.accessibilityTree(for: surface)),
      timestamp: 4)
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open other", tree: graph.accessibilityTree(for: surface)), timestamp: 5)
    #expect(model.path.count == 1)
  }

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

  @Test func `a subtitle removed from the page leaves the bar at once`() throws {
    let model = LoadingModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(LoadingRoot(model: model))
    let loadingOps = graph.render(surface: surface, in: stackSize)
    let loadingTree = try #require(graph.accessibilityTree(for: surface))

    // While the page sets its subtitle, the bar shows it under the title.
    #expect(drawnText("Home", in: loadingOps) != nil)
    #expect(drawnText("Loading...", in: loadingOps) != nil)
    #expect(try requireNode("Home", tree: loadingTree).info.value == "Loading...")

    // The modifier gone from the page, the bar shows the title alone.
    model.loading = false
    let bareOps = graph.render(surface: surface, in: stackSize)
    let bareTree = try #require(graph.accessibilityTree(for: surface))
    #expect(drawnText("Home", in: bareOps) != nil)
    #expect(drawnText("Loading...", in: bareOps) == nil)
    #expect(try requireNode("Home", tree: bareTree).info.value == nil)
  }

  @Test func `the innermost title wins while an outer view rebuilds around an equal inner view`()
    throws
  {
    let model = CountModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(NavigationStack { TitledOuter(model: model) })
    _ = graph.render(surface: surface, in: stackSize)
    #expect(hasNode("Inner", in: graph.accessibilityTree(for: surface)))

    // The outer view rebuilds for its model and sets its title again; the inner one, equal, is passed over, and
    // its title stays the page's.
    model.count = 1
    _ = graph.render(surface: surface, in: stackSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Inner", in: tree))
    #expect(!hasNode("Outer 1", in: tree))
  }

  @Test func `a narrow bar keeps its title past the back button and clips it to the bar`() throws {
    let graph = ViewGraph()
    // Narrower than the back button and a title together.
    let narrow = Size(width: 40, height: 100)
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in
            Text("Detail \(item.name)").navigationTitle("Title A")
          }
      })
    _ = graph.render(surface: surface, in: narrow)
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    let ops = graph.render(surface: surface, in: narrow)

    // The title never starts left of the back button's end, and what the bar draws of it stays inside the bar: the
    // bar's content saves the clip of the bar around its text.
    let title = try #require(drawnText("Title A", in: ops))
    #expect(title.at.x >= backRect.maxX)
    let titleIndex = try #require(
      ops.firstIndex {
        guard case .text("Title A", _, _, _) = $0 else { return false }
        return true
      })
    #expect(
      Array(ops[(titleIndex - 2)..<titleIndex])
        == [.save, .clip(Rect(x: 0, y: 0, width: 40, height: 38))])
    #expect(ops[titleIndex + 1] == .restore)
  }

  @Test func `the bar centers the capitals of its title`() throws {
    let graph = ViewGraph(textMeasurer: AscentTextMeasurer())
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in
            Text("Detail \(item.name)").navigationTitle("Title A")
          }
      })
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    let ops = graph.render(surface: surface, in: stackSize)

    // A title of 13 pt: its capitals are 13 x 1490/2048 pt tall and its baseline 13 x 0.969 pt rounded below the
    // top of its line. Their middle is the middle of the 38 pt bar, which the middle of the 17 pt line is not.
    let capHeight = 13 * FixedWidthTextMeasurer.capHeightRatio
    let baseline = (13 * AscentTextMeasurer.ascentRatio).rounded()
    let title = try #require(drawnText("Title A", in: ops))
    #expect(abs(title.at.y - ((38 + capHeight) / 2 - baseline)) < 1e-9)
  }

  @Test func `the bar centers the capitals of a wrapped title on its first line`() throws {
    let measurer = AscentTextMeasurer()
    let graph = ViewGraph(textMeasurer: measurer)
    // Past the back button (66.2 pt) and the trailing inset, 21.8 pt are left for the title: "Title A" at 13 pt wraps
    // onto four lines of two, two, one and one character, 15.6 pt at the widest and 68 pt tall, more than the bar.
    let narrow = Size(width: 100, height: 100)
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in
            Text("Detail \(item.name)").navigationTitle("Title A")
          }
      })
    _ = graph.render(surface: surface, in: narrow)
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    let ops = graph.render(surface: surface, in: narrow)

    // The block starts at the bar's top, as it is taller than the bar, and its first line's capitals at the middle of
    // that line, not of the block: the title is drawn wrapped at 21.8 pt, from 12 pt inside the trailing edge.
    let style = TextStyle(families: [], size: 13, weight: .bold, color: Color.primary)
    let line = measurer.measureMetrics("Title A", style: style, proposedWidth: nil)
    let title = try #require(drawnText("Title A", in: ops))
    #expect(abs(title.at.y - ((line.size.height + line.capHeight) / 2 - line.firstBaseline)) < 1e-9)
    #expect(abs(title.width - 21.8) < 1e-9)
    #expect(abs(title.at.x - (100 - 12 - 15.6)) < 1e-9)
  }

  @Test func `the back button draws the shared left chevron`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationStack {
        NavigationLink("Open", value: Item(name: "A"))
          .navigationDestination(for: Item.self) { item in Text("Detail \(item.name)") }
      })
    _ = graph.render(surface: surface, in: stackSize)
    click(
      graph, surface: surface,
      try requireNode("Open", tree: graph.accessibilityTree(for: surface)))
    let ops = graph.render(surface: surface, in: stackSize)

    // The chevron of the theme's glyphs, 12 pt in and 13 pt down, 7 x 12 pt, each leg 2 pt wide.
    let chevron = SequoiaGlyphs.chevron(
      in: Rect(x: 12, y: 13, width: 7, height: 12), direction: .left,
      color: theme.colors.accent, thickness: 2)
    #expect(contains(chevron, in: ops))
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

  @Test func `safeAreaInset lays out a content of several views, and an inset that is nothing`()
    throws
  {
    let graph = ViewGraph()
    let size = Size(width: 200, height: 200)
    let show = false

    // A content of two views is one content: each view is laid out, and the inset under the two, 4 pt below, as wide
    // as the layout, which is as wide as the wider of the two.
    let grouped = graph.addSurface(
      Group {
        Text("A")
        Text("B")
      }
      .safeAreaInset(edge: .bottom, spacing: 4) { Text("Bar") })
    _ = graph.render(surface: grouped, in: size)
    let groupedTree = try #require(graph.accessibilityTree(for: grouped))
    for label in ["A", "B", "Bar"] {
      let bounds = try requireNode(label, tree: groupedTree).info.bounds
      #expect(bounds.width > 0, "\(label) is laid out")
      #expect(bounds.height > 0, "\(label) is laid out")
    }
    let content = try requireNode("A", tree: groupedTree).info.bounds
    let bar = try requireNode("Bar", tree: groupedTree).info.bounds
    #expect(content.size == Size(width: 7.8, height: 17))
    #expect(bar.size == Size(width: 23.4, height: 17))
    #expect(bar.y == content.maxY + 4)
    #expect(bar.x == content.x)

    // An inset of a false condition is no inset: the content is laid out as the view itself, and no node of an
    // inset is in the tree.
    let bare = graph.addSurface(
      Text("Content").safeAreaInset(edge: .bottom, spacing: 4) {
        if show { Text("Inset") }
      })
    _ = graph.render(surface: bare, in: size)
    let bareTree = try #require(graph.accessibilityTree(for: bare))
    #expect(!hasNode("Inset", in: bareTree))
    #expect(
      try requireNode("Content", tree: bareTree).info.bounds.size == Size(width: 54.6, height: 17))
  }
}
