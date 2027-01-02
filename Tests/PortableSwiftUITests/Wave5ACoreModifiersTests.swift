import PortableSwiftUI
import Testing

/// Reads what the text and tint modifiers set in the environment, by an element's value.
@MainActor
private struct TextEnvironmentReader: View {
  @Environment(\.textSelection) private var textSelection
  @Environment(\.tintColor) private var tintColor

  var body: some View {
    EmptyView()
      .accessibilityRole(.staticText)
      .accessibilityLabel("reader")
      .accessibilityValue(
        "\(textSelection)|\(tintColor == Color.purple ? "purple" : tintColor == Color.accentColor ? "accent" : "other")"
      )
  }
}

/// The labels of an element's children, in order.
@MainActor
private func labels(_ element: AccessibilityNode) -> [String] {
  element.children.map(\.info.label)
}

/// The element of the surface's tree named by `accessibilityIdentifier(_:)` as `identifier`, the first in reading
/// order.
@MainActor
private func element(
  identifier: String, _ graph: ViewGraph, _ surface: SurfaceID
) -> AccessibilityNode? {
  func find(_ element: AccessibilityNode) -> AccessibilityNode? {
    if element.info.identifier == identifier { return element }
    for child in element.children {
      if let found = find(child) { return found }
    }
    return nil
  }
  return graph.accessibilityTree(for: surface).flatMap { find($0) }
}

/// The laid-out bounds of the `Text` named by `identifier`, as the accessibility tree gives them; a rect of no size at
/// (-1, -1) where there is none.
@MainActor
private func textBounds(_ identifier: String, _ graph: ViewGraph, _ surface: SurfaceID) -> Rect {
  element(identifier: identifier, graph, surface)?.info.bounds
    ?? Rect(x: -1, y: -1, width: -1, height: -1)
}

/// The solid rectangles `ops` fills, with their colors, in order.
private func fillRects(_ ops: [DrawOp]) -> [(rect: Rect, color: Color)] {
  ops.compactMap {
    if case .fillRect(let rect, let color) = $0 { return (rect, color) }
    return nil
  }
}

/// The text ops of `ops`, in order: what they draw, how, at which point and in which width.
private func textOps(_ ops: [DrawOp]) -> [(
  string: String, style: TextStyle, at: Point, width: Double
)] {
  ops.compactMap {
    if case .text(let string, let style, let at, let width) = $0 {
      return (string, style, at, width)
    }
    return nil
  }
}

@MainActor
struct Wave5ACoreModifiersTests {
  private let canvas = Size(width: 200, height: 200)

  // MARK: - Accessibility

  @Test func `AccessibilityInfo keeps its init and defaults what it did not hold`() {
    let info = AccessibilityInfo(
      role: .group, label: "Pair", bounds: Rect(x: 1, y: 2, width: 3, height: 4))
    #expect(info.identifier == nil)
    #expect(info.hint == nil)
    #expect(info.traits == [])
    #expect(info.customActions == [])
    #expect(info.actions == [])
    var full = info
    full.identifier = "pair"
    full.hint = "Two lines"
    full.traits = [.isHeader, .isSelected]
    full.customActions = ["Rename"]
    #expect(info != full)
  }

  @Test func `accessibilityIdentifier and accessibilityHint reach the element`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("Pair").accessibilityIdentifier("pair-label").accessibilityHint("Two lines of a poem"))
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.count == 1)
    let info = tree.children[0].info
    #expect(info.identifier == "pair-label")
    #expect(info.hint == "Two lines of a poem")
    #expect(info.role == .staticText)
    #expect(info.label == "Pair")
  }

  @Test func `accessibilityHidden leaves the view and its subtree out of the tree`() throws {
    let graph = ViewGraph()
    let hidden = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
      }
      .accessibilityHidden(true)
    )
    _ = graph.render(surface: hidden, in: canvas)
    #expect(graph.accessibilityTree(for: hidden)?.children.isEmpty == true)

    let partlyHidden = graph.addSurface(
      VStack {
        Text("One").accessibilityHidden(true)
        Text("Two")
        VStack {
          Text("Three")
          Text("Four")
        }
        .accessibilityHidden(true)
      }
    )
    _ = graph.render(surface: partlyHidden, in: canvas)
    #expect(graph.accessibilityTree(for: partlyHidden)?.children.map(\.info.label) == ["Two"])

    // False hides nothing, and a hidden view is still drawn and laid out as it is.
    let shown = graph.addSurface(
      Text("One").accessibilityHidden(false).accessibilityIdentifier("one"))
    let ops = graph.render(surface: shown, in: canvas)
    #expect(textOps(ops).map(\.string) == ["One"])
    #expect(graph.accessibilityTree(for: shown)?.children.map(\.info.identifier) == ["one"])
  }

  @Test func `accessibilityElement children ignore exposes one element and hides what is inside`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
      }
      .accessibilityElement(children: .ignore)
    )
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.count == 1)
    #expect(tree.children[0].info.role == .group)
    #expect(tree.children[0].info.label == "")
    #expect(tree.children[0].children.isEmpty)

    // On an element of its own, with no label set, the element's own label, role and value are kept.
    let text = graph.addSurface(Text("One").accessibilityElement(children: .ignore))
    _ = graph.render(surface: text, in: canvas)
    let textTree = try #require(graph.accessibilityTree(for: text))
    #expect(textTree.children.count == 1)
    #expect(textTree.children[0].info.role == .staticText)
    #expect(textTree.children[0].info.label == "One")
    #expect(textTree.children[0].children.isEmpty)

    // With a label set, the one element is named by it.
    let titled = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Pair")
      .accessibilityIdentifier("pair")
    )
    _ = graph.render(surface: titled, in: canvas)
    let titledTree = try #require(graph.accessibilityTree(for: titled))
    #expect(titledTree.children.map(\.info.label) == ["Pair"])
    #expect(titledTree.children.map(\.info.identifier) == ["pair"])
    #expect(titledTree.children.flatMap(\.children).isEmpty)
  }

  @Test func `accessibilityElement children combine names one element by the labels inside`() throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
        HStack {
          Text("Three")
          Text("Four")
        }
        .accessibilityElement(children: .combine)
      }
      .accessibilityElement(children: .combine)
    )
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.count == 1)
    #expect(tree.children[0].info.label == "One, Two, Three, Four")
    #expect(tree.children[0].info.role == .group)
    #expect(tree.children[0].children.isEmpty)

    // A label set on the view is its element's name, and what is inside adds nothing.
    let titled = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Pair")
    )
    _ = graph.render(surface: titled, in: canvas)
    #expect(graph.accessibilityTree(for: titled)?.children.map(\.info.label) == ["Pair"])

    // On an element of its own, the element keeps its label.
    let text = graph.addSurface(Text("One").accessibilityElement(children: .combine))
    _ = graph.render(surface: text, in: canvas)
    #expect(graph.accessibilityTree(for: text)?.children.map(\.info.label) == ["One"])
  }

  @Test func `accessibilityElement children contain keeps the view's element over what is inside`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Pair")
    )
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.count == 1)
    #expect(tree.children[0].info.role == .group)
    #expect(tree.children[0].info.label == "Pair")
    #expect(labels(tree.children[0]) == ["One", "Two"])

    // On an element of its own, the group holds it as its child, unnamed where no label is set.
    let text = graph.addSurface(Text("One").accessibilityElement(children: .contain))
    _ = graph.render(surface: text, in: canvas)
    let textTree = try #require(graph.accessibilityTree(for: text))
    #expect(textTree.children.count == 1)
    #expect(textTree.children[0].info.role == .group)
    #expect(textTree.children[0].info.label == "")
    #expect(labels(textTree.children[0]) == ["One"])
  }

  @Test func `accessibilityAddTraits and accessibilityRemoveTraits change the element's traits`()
    throws
  {
    let graph = ViewGraph()
    let header = graph.addSurface(
      Text("One").accessibilityAddTraits(.isHeader)
        .accessibilityAddTraits([.isSelected, .updatesFrequently]))
    _ = graph.render(surface: header, in: canvas)
    #expect(
      graph.accessibilityTree(for: header)?.children.map(\.info.traits) == [
        [.isHeader, .isSelected, .updatesFrequently]
      ])

    // What is taken wins over what is added, whichever way around the modifiers are.
    let removedOutside = graph.addSurface(
      Text("One").accessibilityAddTraits([.isHeader, .isSelected]).accessibilityRemoveTraits(
        .isSelected))
    let removedInside = graph.addSurface(
      Text("One").accessibilityRemoveTraits(.isSelected).accessibilityAddTraits([
        .isHeader, .isSelected,
      ]))
    _ = graph.render(surface: removedOutside, in: canvas)
    _ = graph.render(surface: removedInside, in: canvas)
    #expect(
      graph.accessibilityTree(for: removedOutside)?.children.map(\.info.traits) == [[.isHeader]])
    #expect(
      graph.accessibilityTree(for: removedInside)?.children.map(\.info.traits) == [[.isHeader]])
  }

  @Test func `accessibilityAction named is listed on the element and runs by its path`() throws {
    var renamed = 0
    var opened = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("One").accessibilityAction(named: "Rename") { renamed += 1 }
        Text("Two").accessibilityAction(named: "Open") { opened += 1 }
      }
    )
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.label) == ["One", "Two"])
    #expect(tree.children.map(\.info.customActions) == [["Rename"], ["Open"]])

    // The path is the one in the tree the reader has: the stack's children are its two texts.
    #expect(graph.performAccessibilityAction(surface: surface, named: "Rename", at: [0]))
    #expect(graph.performAccessibilityAction(surface: surface, named: "Open", at: [1]))
    #expect(renamed == 1)
    #expect(opened == 1)
    // No element at the path, or no action of that name on it: nothing runs.
    #expect(!graph.performAccessibilityAction(surface: surface, named: "Rename", at: [1]))
    #expect(!graph.performAccessibilityAction(surface: surface, named: "Rename", at: []))
    #expect(!graph.performAccessibilityAction(surface: surface, named: "Rename", at: [2]))
    #expect(!graph.performAccessibilityAction(surface: surface, named: "Close", at: [0]))
    #expect(renamed == 1)
  }

  @Test func `two accessibilityAction modifiers list the innermost first and each runs`() throws {
    var first = 0
    var second = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("One")
        .accessibilityAction(named: "First") { first += 1 }
        .accessibilityAction(named: "Second") { second += 1 }
    )
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.customActions) == [["First", "Second"]])
    #expect(graph.performAccessibilityAction(surface: surface, named: "First", at: [0]))
    #expect(graph.performAccessibilityAction(surface: surface, named: "Second", at: [0]))
    #expect(first == 1)
    #expect(second == 1)
  }

  // MARK: - Text

  @Test func `the default text style and its snapshot line are what they were`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(Text("a"))
    let ops = graph.render(surface: surface, in: canvas)
    let texts = textOps(ops)
    #expect(texts.count == 1)
    #expect(
      texts[0].style
        == TextStyle(families: [], size: 13, weight: .regular, color: .primary, letterSpacing: 0))
    #expect(
      ops.snapshot
        == "text \"a\" at=(96.1, 91.5) width=7.8 font=[] size=13 weight=regular rgba(0, 0, 0, 0.85)\n"
    )
  }

  @Test func `lineLimit one bounds a wrapped text to one line`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Text("aaa bbb ccc").font(.system(size: 10)).frame(width: 30).accessibilityIdentifier("free")
        Text("aaa bbb ccc").font(.system(size: 10)).frame(width: 30).lineLimit(1)
          .accessibilityIdentifier("one")
        Text("aaa bbb ccc").font(.system(size: 10)).frame(width: 30).lineLimit(2)
          .accessibilityIdentifier("two")
      }
    )
    _ = graph.render(surface: surface, in: canvas)
    // Three words of three characters wrap to three lines of 13 pt in 30 pt; the limits cut the height to one and two.
    #expect(textBounds("free", graph, surface).height == 39)
    #expect(textBounds("one", graph, surface).height == 13)
    #expect(textBounds("two", graph, surface).height == 26)
    // The lines follow one another: the cut text takes one line of the stack.
    #expect(textBounds("one", graph, surface).maxY == textBounds("two", graph, surface).y)
    // A limit below one leaves no line.
    let none = graph.addSurface(
      Text("aaa").font(.system(size: 10)).lineLimit(0).accessibilityIdentifier("none"))
    _ = graph.render(surface: none, in: canvas)
    #expect(textBounds("none", graph, none).height == 0)
  }

  @Test func `lineLimit reservesSpace keeps the height of its lines`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Text("a").font(.system(size: 10)).lineLimit(3, reservesSpace: true)
          .accessibilityIdentifier("reserved")
        Text("a").font(.system(size: 10)).lineLimit(3).accessibilityIdentifier("plain")
        Text("a").font(.system(size: 10)).lineLimit(nil, reservesSpace: true)
          .accessibilityIdentifier("no-limit")
      }
    )
    _ = graph.render(surface: surface, in: canvas)
    #expect(textBounds("reserved", graph, surface).height == 39)
    #expect(textBounds("plain", graph, surface).height == 13)
    #expect(textBounds("no-limit", graph, surface).height == 13)
    #expect(textBounds("reserved", graph, surface).maxY == textBounds("plain", graph, surface).y)
  }

  @Test func `lineSpacing adds space between the wrapped lines alone`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Text("aaa bbb").font(.system(size: 10)).frame(width: 30).accessibilityIdentifier("tight")
        Text("aaa bbb").font(.system(size: 10)).frame(width: 30).lineSpacing(4)
          .accessibilityIdentifier("loose")
        Text("a").font(.system(size: 10)).lineSpacing(4).accessibilityIdentifier("single")
      }
    )
    _ = graph.render(surface: surface, in: canvas)
    // Two lines of 13 pt, with 4 pt between them: 26 and 30. One line gets no spacing.
    #expect(textBounds("tight", graph, surface).height == 26)
    #expect(textBounds("loose", graph, surface).height == 30)
    #expect(textBounds("single", graph, surface).height == 13)
    #expect(textBounds("tight", graph, surface).maxY == textBounds("loose", graph, surface).y)
  }

  @Test func `the text modifiers reach the style of the text op`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("a").font(.system(size: 20)).lineLimit(2).lineSpacing(3).truncationMode(.head)
        .multilineTextAlignment(.center).monospaced().monospacedDigit()
    )
    let ops = graph.render(surface: surface, in: canvas)
    var style = textOps(ops)[0].style
    #expect(style.lineLimit == 2)
    #expect(style.lineSpacing == 3)
    #expect(style.truncationMode == .head)
    #expect(style.alignment == .center)
    #expect(style.design == .monospaced)
    #expect(style.monospacedDigit)
    #expect(style.size == 20)
    #expect(style.families == [])
    // The snapshot line says what is not the default, and nothing of what is.
    #expect(
      ops.snapshot.hasSuffix(
        "size=20 weight=regular lineLimit=2 lineSpacing=3 truncation=head alignment=center design=monospaced monospacedDigit rgba(0, 0, 0, 0.85)\n"
      ))
    // A limit that reserves space says so.
    style.lineLimit = 3
    style.reservesLineLimitSpace = true
    #expect(
      DrawOp.text("a", style, at: Point(x: 0, y: 0), width: 1).description.contains("reservesSpace")
    )
  }

  @Test func `monospaced and monospacedDigit false leave the font and the digits as they are`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("a").font(.system(size: 20)).monospaced(false)
        Text("b").font(.custom("DejaVu Sans Mono", size: 11)).monospacedDigit()
        Text("c").monospaced(false).monospaced()
        Text("d").monospacedDigit(false).monospacedDigit()
        Text("e").monospaced().font(.system(size: 20))
      }
    )
    let ops = graph.render(surface: surface, in: canvas)
    let styles = textOps(ops).map(\.style)
    // The design and the digits are set apart from the font, so a font set around them keeps them and they keep its
    // size, weight and family; false is the default, whatever the same modifier around set.
    #expect(styles.map(\.design) == [.default, .default, .default, .default, .monospaced])
    #expect(styles.map(\.monospacedDigit) == [false, true, false, false, false])
    #expect(styles.map(\.families) == [[], ["DejaVu Sans Mono"], [], [], []])
    #expect(styles.map(\.size) == [20, 11, 13, 13, 20])
  }

  @Test func `monospaced around a text keeps a design its font names that has no fixed width`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("a").font(.system(size: 14, design: .serif))
        Text("b").font(.system(size: 14, design: .rounded))
        Text("c").font(.system(size: 14, design: .monospaced))
        Text("d")
      }
      .monospaced()
    )
    let designs = textOps(graph.render(surface: surface, in: canvas)).map(\.style.design)
    #expect(designs == [.serif, .rounded, .monospaced, .monospaced])
  }

  @Test func `a line a lineLimit drops gives the text no width`() {
    var style = TextStyle(
      families: [], size: 10, weight: .regular, color: .primary, letterSpacing: 0)
    style.lineLimit = 1
    let measurer = FixedWidthTextMeasurer()
    #expect(
      measurer.measure("a\nbbbbbbbbbbbb", style: style, proposedWidth: nil)
        == Size(width: 6, height: 13))
    #expect(
      measurer.measure("aa bbbbbbbb", style: style, proposedWidth: 60)
        == Size(width: 12, height: 13))
    style.lineLimit = 3
    style.reservesLineLimitSpace = true
    #expect(
      measurer.measure("a\nbbbbbbbbbbbb", style: style, proposedWidth: nil)
        == Size(width: 72, height: 39))
  }

  @Test func `combine names an element by the labels under the unnamed ones too`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        Text("One").onTapGesture {}
        VStack {
          Text("Two")
          Text("Three")
        }
        .accessibilityElement(children: .contain)
      }
      .accessibilityElement(children: .combine)
    )
    _ = graph.render(surface: surface, in: canvas)
    #expect(
      graph.accessibilityTree(for: surface)?.children.map(\.info.label) == ["One, Two, Three"])
  }

  @Test func `a custom action stays listed under accessibility modifiers past a layout modifier`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("One").accessibilityAction(named: "First") {}.padding(8)
        .accessibilityAction(named: "Second") {}.accessibilityIdentifier("id")
    )
    _ = graph.render(surface: surface, in: canvas)
    #expect(
      graph.accessibilityTree(for: surface)?.children.map(\.info.customActions) == [
        ["First", "Second"]
      ])
  }

  @Test(arguments: [false, true])
  func `two accessibilityAction modifiers of one name list it once`(padded: Bool) {
    let graph = ViewGraph()
    let inner = Text("One").accessibilityAction(named: "Rename") {}
    let surface =
      padded
      ? graph.addSurface(inner.padding(8).accessibilityAction(named: "Rename") {})
      : graph.addSurface(inner.accessibilityAction(named: "Rename") {})
    _ = graph.render(surface: surface, in: canvas)
    #expect(
      graph.accessibilityTree(for: surface)?.children.map(\.info.customActions) == [["Rename"]])
  }

  @Test func `a trait taken inside a layout modifier is not added back outside it`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("One").accessibilityRemoveTraits(.isSelected).padding(8)
        .accessibilityAddTraits([.isHeader, .isSelected]).padding(8)
        .accessibilityAddTraits(.isSelected)
    )
    let group = graph.addSurface(
      VStack {
        Text("One")
        Text("Two")
      }
      .accessibilityElement(children: .contain)
      .accessibilityRemoveTraits(.isSelected)
      .padding(8)
      .accessibilityAddTraits(.isSelected)
    )
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.render(surface: group, in: canvas)
    #expect(graph.accessibilityTree(for: surface)?.children.map(\.info.traits) == [[.isHeader]])
    #expect(graph.accessibilityTree(for: group)?.children.map(\.info.traits) == [[]])
  }

  @Test func `textSelection and tint are read from the environment`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        TextEnvironmentReader()
        TextEnvironmentReader().textSelection(.enabled)
        TextEnvironmentReader().textSelection(.enabled).textSelection(.disabled)
        TextEnvironmentReader().tint(.purple)
        TextEnvironmentReader().tint(nil)
      }
    )
    _ = graph.render(surface: surface, in: canvas)
    let values = graph.accessibilityTree(for: surface)?.children.map(\.info.value)
    // The modifier next to the reader wins, as any environment modifier's does; `tint(nil)` is the accent.
    #expect(
      values
        == [
          "disabled|accent", "enabled|accent", "enabled|accent", "disabled|purple",
          "disabled|accent",
        ])
  }

  // MARK: - Colors, ShapeStyle and gradients

  @Test func `Color has the named SwiftUI colors`() {
    #expect(Color.accentColor == Color.blue)
    #expect(Color.orange == Color(red: 1, green: 0.584, blue: 0))
    #expect(Color.yellow == Color(red: 1, green: 0.8, blue: 0))
    #expect(Color.pink == Color(red: 1, green: 0.176, blue: 0.333))
    #expect(Color.purple == Color(red: 0.686, green: 0.322, blue: 0.871))
    #expect(Color.indigo == Color(red: 0.345, green: 0.337, blue: 0.839))
    #expect(Color.teal == Color(red: 0.188, green: 0.69, blue: 0.78))
    #expect(Color.mint == Color(red: 0, green: 0.78, blue: 0.745))
    #expect(Color.cyan == Color(red: 0.196, green: 0.678, blue: 0.902))
    #expect(Color.brown == Color(red: 0.635, green: 0.518, blue: 0.369))
    #expect(Color.gray == Color(red: 0.557, green: 0.557, blue: 0.576))
    // The names are fifteen colors apart.
    let named: Set<Color> = [
      Color.red, Color.green, Color.blue, Color.orange, Color.yellow, Color.pink, Color.purple,
      Color.indigo,
      Color.teal, Color.mint, Color.cyan, Color.brown, Color.gray, Color.black, Color.white,
    ]
    #expect(named.count == 15)
  }

  @Test func `HierarchicalShapeStyle scales the opacity of the ink`() {
    let environment = EnvironmentValues()
    #expect(HierarchicalShapeStyle.primary.resolveColor(in: environment) == Color.primary)
    // Under the default ink, the levels are macOS 15's labels.
    let secondary = HierarchicalShapeStyle.secondary.resolveColor(in: environment)
    #expect(Color(red: secondary.red, green: secondary.green, blue: secondary.blue) == Color.black)
    #expect(abs(secondary.alpha - Color.secondary.alpha) < 1e-9)
    #expect(abs(HierarchicalShapeStyle.tertiary.resolveColor(in: environment).alpha - 0.26) < 1e-9)
    #expect(abs(HierarchicalShapeStyle.quaternary.resolveColor(in: environment).alpha - 0.1) < 1e-9)

    // Under another ink, each level is that ink at the same share of its opacity.
    var blue = EnvironmentValues()
    blue.foregroundStyle = .blue
    let blueSecondary = HierarchicalShapeStyle.secondary.resolveColor(in: blue)
    #expect(
      Color(red: blueSecondary.red, green: blueSecondary.green, blue: blueSecondary.blue)
        == Color.blue)
    #expect(abs(blueSecondary.alpha - 0.5 / 0.85) < 1e-9)
    #expect(HierarchicalShapeStyle.quaternary.resolveColor(in: blue).opacity == 0.1 / 0.85)
    #expect(HierarchicalShapeStyle.Level.quaternary == .quaternary)
  }

  @Test func `TintShapeStyle is the tint of the environment`() {
    var environment = EnvironmentValues()
    #expect(TintShapeStyle.tint.resolveColor(in: environment) == Color.accentColor)
    environment.tintColor = .orange
    #expect(TintShapeStyle.tint.resolveColor(in: environment) == .orange)
    #expect(Color.mint.resolveColor(in: environment) == .mint)
  }

  @Test func `foregroundStyle takes a ShapeStyle`() {
    let graph = ViewGraph()
    // A `Rectangle` is filled with the foreground style of its environment, as a `Text` is drawn in it. A level is
    // resolved against the ink set around it, so the blue is set on a stack and the level inside it.
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Rectangle().frame(width: 20, height: 20).foregroundStyle(.red)
        Rectangle().frame(width: 20, height: 20).foregroundStyle(.tint)
        Rectangle().frame(width: 20, height: 20).foregroundStyle(.tertiary)
        VStack {
          Rectangle().frame(width: 20, height: 20).foregroundStyle(.secondary)
        }
        .foregroundStyle(.blue)
        VStack {
          Rectangle().frame(width: 20, height: 20).foregroundStyle(.primary)
        }
        .foregroundStyle(.blue)
        Rectangle().frame(width: 20, height: 20).foregroundStyle(HierarchicalShapeStyle.quaternary)
      }
    )
    let ops = graph.render(surface: surface, in: canvas)
    let colors = fillRects(ops).map(\.color)
    #expect(colors.count == 6)
    #expect(colors[0] == Color.red)
    #expect(colors[1] == Color.accentColor)
    #expect(abs(colors[2].alpha - 0.26) < 1e-9)
    // The levels scale the ink around them: blue at its share of the opacity.
    #expect(Color(red: colors[3].red, green: colors[3].green, blue: colors[3].blue) == Color.blue)
    #expect(abs(colors[3].alpha - 0.5 / 0.85) < 1e-9)
    #expect(colors[4] == Color.blue)
    #expect(colors[5] == Color.primary.opacity(0.1 / 0.85))

    // A `Color` is a `ShapeStyle` where a `Color` is asked for.
    let ink: Color = .secondary
    #expect(ink == Color.secondary)
  }

  @Test func `Gradient spreads its colors and LinearGradient fills its frame along its line`() {
    #expect(Gradient(colors: [.red, .green, .blue]).stops.map(\.location) == [0, 0.5, 1])
    #expect(Gradient(colors: [.red, .green, .blue]).stops.map(\.color) == [.red, .green, .blue])
    #expect(
      Gradient(colors: [.purple]).stops
        == [Gradient.Stop(color: .purple, location: 0), Gradient.Stop(color: .purple, location: 1)])
    #expect(Gradient(colors: []).stops.isEmpty)
    #expect(
      Gradient(stops: [Gradient.Stop(color: .red, location: 0.25)]).stops
        == [GradientStop(color: .red, location: 0.25)])

    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        LinearGradient(colors: [.red, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
          .frame(width: 40, height: 20)
        LinearGradient(
          stops: [
            Gradient.Stop(color: .green, location: 0), Gradient.Stop(color: .white, location: 1),
          ],
          startPoint: .leading, endPoint: .trailing
        )
        .frame(width: 40, height: 20)
        LinearGradient(colors: [], startPoint: .top, endPoint: .bottom).frame(width: 40, height: 20)
      }
    )
    let ops = graph.render(surface: surface, in: canvas)
    #expect(ops.count == 2)
    let diagonal: DrawOp = .fillLinearGradient(
      Rect(x: 80, y: 70, width: 40, height: 20), cornerRadius: 0, continuous: false,
      start: Point(x: 80, y: 70), end: Point(x: 120, y: 90),
      stops: [GradientStop(color: .red, location: 0), GradientStop(color: .blue, location: 1)])
    #expect(ops[0] == diagonal)
    let across: DrawOp = .fillLinearGradient(
      Rect(x: 80, y: 90, width: 40, height: 20), cornerRadius: 0, continuous: false,
      start: Point(x: 80, y: 100), end: Point(x: 120, y: 100),
      stops: [GradientStop(color: .green, location: 0), GradientStop(color: .white, location: 1)])
    #expect(ops[1] == across)

    // With no proposal it is 10 by 10, as a `Color` is.
    let bare = graph.addSurface(
      LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom).fixedSize())
    let bareOps = graph.render(surface: bare, in: canvas)
    let vertical: DrawOp = .fillLinearGradient(
      Rect(x: 95, y: 95, width: 10, height: 10), cornerRadius: 0, continuous: false,
      start: Point(x: 100, y: 95), end: Point(x: 100, y: 105),
      stops: [GradientStop(color: .red, location: 0), GradientStop(color: .blue, location: 1)])
    #expect(bareOps == [vertical])
  }

  @Test func `background style in a shape paints the shape behind in that style`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 10) {
        Text("One").background(.tint, in: Capsule())
        Text("Two").background(
          Color.orange, in: RoundedRectangle(cornerRadius: 4, style: .circular))
        Text("Three").background(.tint, in: Capsule()).tint(.purple)
        Text("Four").background(.secondary, in: Rectangle()).foregroundStyle(.blue)
      }
    )
    let ops = graph.render(surface: surface, in: canvas)
    let texts = textOps(ops)
    #expect(texts.map(\.string) == ["One", "Two", "Three", "Four"])
    var backgrounds: [(rect: Rect, radius: Double, color: Color)] = []
    for op in ops {
      switch op {
      case .fillSquircle(let rect, let radius, let color):
        backgrounds.append((rect, radius, color))
      case .fillRoundedRect(let rect, let radius, let color):
        backgrounds.append((rect, radius, color))
      case .fillRect(let rect, let color):
        backgrounds.append((rect, 0, color))
      default: break
      }
    }
    // Each background is the frame of its text, in the style as the environment around the background resolves it:
    // the tint and the ink are set outside `.background(_:in:)`, as the background is outside the text's modifiers.
    #expect(backgrounds.count == 4)
    for (background, text) in zip(backgrounds, texts) {
      #expect(Point(x: background.rect.x, y: background.rect.y) == text.at)
      #expect(background.rect.width == text.width)
      #expect(background.rect.height == 17)
    }
    #expect(backgrounds[0].radius == backgrounds[0].rect.height / 2)
    #expect(backgrounds[0].color == Color.accentColor)
    #expect(backgrounds[1].radius == 4)
    #expect(backgrounds[1].color == Color.orange)
    #expect(backgrounds[2].radius == backgrounds[2].rect.height / 2)
    #expect(backgrounds[2].color == Color.purple)
    // `.secondary` is the ink around the text at its secondary level: the blue set on it, at 0.5 over 0.85.
    #expect(backgrounds[3].radius == 0)
    #expect(
      Color(
        red: backgrounds[3].color.red, green: backgrounds[3].color.green,
        blue: backgrounds[3].color.blue)
        == Color.blue)
    #expect(abs(backgrounds[3].color.alpha - 0.5 / 0.85) < 1e-9)
    // The first op is the first background, and the first text follows it.
    guard case .fillSquircle = ops[0] else {
      Issue.record("the first op is not the first text's capsule: \(ops[0])")
      return
    }
    guard case .text("One", _, _, _) = ops[1] else {
      Issue.record("the second op is not the first text: \(ops[1])")
      return
    }
  }

  @Test func `strokeBorder strokes inside the frame`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Rectangle().strokeBorder(.red, lineWidth: 2).frame(width: 20, height: 20)
        RoundedRectangle(cornerRadius: 6).strokeBorder(.blue, lineWidth: 2).frame(
          width: 20, height: 20)
        Circle().strokeBorder(.green, lineWidth: 2).frame(width: 20, height: 20)
        Rectangle().strokeBorder(.black).frame(width: 20, height: 20)
      }
    )
    let ops = graph.render(surface: surface, in: canvas)
    // Four 20 pt squares in a column from y = 60: each stroke is the frame inset by half the line width.
    #expect(
      ops
        == [
          .strokeRoundedRect(
            Rect(x: 91, y: 61, width: 18, height: 18), cornerRadius: 0, lineWidth: 2, .red),
          .strokeSquircle(
            Rect(x: 91, y: 81, width: 18, height: 18), cornerRadius: 5, lineWidth: 2, .blue),
          .strokeRoundedRect(
            Rect(x: 91, y: 101, width: 18, height: 18), cornerRadius: 9, lineWidth: 2, .green),
          .strokeRoundedRect(
            Rect(x: 90.5, y: 120.5, width: 19, height: 19), cornerRadius: 0, lineWidth: 1, .black),
        ])

    // A stroke centered on the edge is the frame itself.
    let centered = graph.addSurface(
      Rectangle().stroke(.red, lineWidth: 2).frame(width: 20, height: 20))
    #expect(
      graph.render(surface: centered, in: canvas)
        == [
          .strokeRoundedRect(
            Rect(x: 90, y: 90, width: 20, height: 20), cornerRadius: 0, lineWidth: 2, .red)
        ])
  }

  // MARK: - Layout and hit-testing

  @Test
  func
    `allowsHitTesting false keeps the presses and the hover from the view and what is inside it`()
  {
    var behind = 0
    var front = 0
    var frontSecondary = 0
    var behindHover: [Bool] = []
    var frontHover: [Bool] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100)
          .onTapGesture { behind += 1 }
          .onHover { behindHover.append($0) }
        VStack {
          Color.red.frame(width: 100, height: 100)
            .onTapGesture { front += 1 }
            .onSecondaryClick { _ in frontSecondary += 1 }
            .onHover { frontHover.append($0) }
        }
        .allowsHitTesting(false)
      }
      .frame(width: 200, height: 200)
    )
    _ = graph.render(surface: surface, in: canvas)
    // The two views cover the same 100 pt square, the red one on top, and it takes no hits.
    #expect(graph.sendPointerClick(surface: surface, at: Point(x: 100, y: 100)))
    #expect(behind == 1)
    #expect(front == 0)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: Point(x: 100, y: 100), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .secondary, position: Point(x: 100, y: 100), timestamp: 0.1))
    #expect(frontSecondary == 0)
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 100, y: 100), timestamp: 0.2))
    #expect(behindHover == [true])
    #expect(frontHover.isEmpty)
    // Outside both: nothing.
    #expect(!graph.sendPointerClick(surface: surface, at: Point(x: 10, y: 10)))

    // Allowed again, the view on top takes the press alone.
    let allowed = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100).onTapGesture { behind += 1 }
        Color.red.frame(width: 100, height: 100).onTapGesture { front += 1 }
          .allowsHitTesting(true)
      }
      .frame(width: 200, height: 200)
    )
    _ = graph.render(surface: allowed, in: canvas)
    #expect(graph.sendPointerClick(surface: allowed, at: Point(x: 100, y: 100)))
    #expect(behind == 1)
    #expect(front == 1)
  }

  @Test func `allowsHitTesting false keeps a scroll view inside from scrolling`() {
    let graph = ViewGraph()
    let refused = graph.addSurface(
      ScrollView(.vertical) {
        Color.blue.frame(width: 100, height: 300)
      }
      .frame(width: 100, height: 100)
      .allowsHitTesting(false)
    )
    _ = graph.render(surface: refused, in: canvas)
    #expect(!graph.sendScroll(surface: refused, deltaX: 0, deltaY: 40, at: Point(x: 100, y: 100)))

    let allowed = graph.addSurface(
      ScrollView(.vertical) {
        Color.blue.frame(width: 100, height: 300)
      }
      .frame(width: 100, height: 100)
    )
    _ = graph.render(surface: allowed, in: canvas)
    #expect(graph.sendScroll(surface: allowed, deltaX: 0, deltaY: 40, at: Point(x: 100, y: 100)))
  }

  @Test func `contentShape keeps the whole frame of a transparent container hittable`() {
    var taps = 0
    var secondary = 0
    var hovers: [Bool] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.clear.frame(width: 10, height: 10)
      }
      .frame(width: 100, height: 100)
      .contentShape(Rectangle())
      .onTapGesture { taps += 1 }
      .onSecondaryClick { _ in secondary += 1 }
      .onHover { hovers.append($0) }
    )
    _ = graph.render(surface: surface, in: canvas)
    // The container is at 50...150; the clear view covers 95...105 alone. The frame's corners take the press.
    #expect(graph.sendPointerClick(surface: surface, at: Point(x: 60, y: 140)))
    #expect(taps == 1)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: Point(x: 140, y: 60), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .secondary, position: Point(x: 140, y: 60), timestamp: 0.1))
    #expect(secondary == 1)
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 145, y: 145), timestamp: 0.2))
    #expect(hovers == [true])
    _ = graph.sendPointerEvent(surface: surface, .leave)
    #expect(hovers == [true, false])
    // Outside the frame: nothing.
    #expect(!graph.sendPointerClick(surface: surface, at: Point(x: 40, y: 100)))
    #expect(taps == 1)

    // A shape of another outline is the frame as well: a circle's corners are pressed.
    let circle = graph.addSurface(
      Color.clear.frame(width: 100, height: 100).contentShape(Circle()).onTapGesture { taps += 1 })
    _ = graph.render(surface: circle, in: canvas)
    #expect(graph.sendPointerClick(surface: circle, at: Point(x: 52, y: 52)))
    #expect(taps == 2)
  }

  @Test func `aspectRatio fit keeps the ratio inside the proposal`() {
    let graph = ViewGraph()
    func rects(_ view: some View) -> [Rect] {
      let surface = graph.addSurface(view)
      return fillRects(graph.render(surface: surface, in: canvas)).map(\.rect)
    }
    // In a 100 by 60 frame, at 50...150 across and 70...130 down, a 2 to 1 view is 100 by 50 and a 1 to 2 one 30 by
    // 60, each centered in the frame.
    #expect(
      rects(Color.red.aspectRatio(2, contentMode: .fit).frame(width: 100, height: 60)) == [
        Rect(x: 50, y: 75, width: 100, height: 50)
      ])
    #expect(
      rects(Color.red.aspectRatio(0.5, contentMode: .fit).frame(width: 100, height: 60)) == [
        Rect(x: 85, y: 70, width: 30, height: 60)
      ])
    // With one side proposed, the view is that side where the ratio leaves it the lesser, and the ratio gives the other.
    #expect(
      rects(Color.red.aspectRatio(2, contentMode: .fit).frame(width: 100, height: 20)) == [
        Rect(x: 80, y: 90, width: 40, height: 20)
      ])
    #expect(
      rects(Color.red.aspectRatio(2, contentMode: .fit).frame(height: 20)) == [
        Rect(x: 80, y: 90, width: 40, height: 20)
      ])
    #expect(
      rects(Color.red.aspectRatio(2, contentMode: .fit).frame(width: 40)) == [
        Rect(x: 80, y: 90, width: 40, height: 20)
      ])
  }

  @Test func `aspectRatio fill is the proposal, which the content covers and overflows`() {
    let graph = ViewGraph()
    // The view is its 100 by 60 frame; its content is 120 wide, or 200 tall, centered on the frame.
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Color.red.aspectRatio(2, contentMode: .fill).frame(width: 100, height: 60)
        Color.green.aspectRatio(0.5, contentMode: .fill).frame(width: 100, height: 60)
      }
    )
    #expect(
      fillRects(graph.render(surface: surface, in: canvas)).map(\.rect)
        == [
          Rect(x: 40, y: 40, width: 120, height: 60),
          Rect(x: 50, y: 30, width: 100, height: 200),
        ])
    // Clipped, the overflow is cut off at the frame.
    let clipped = graph.addSurface(
      Color.red.aspectRatio(2, contentMode: .fill).frame(width: 100, height: 60).clipped())
    let clippedOps = graph.render(surface: clipped, in: canvas)
    #expect(clippedOps[1] == .clip(Rect(x: 50, y: 70, width: 100, height: 60)))
    #expect(fillRects(clippedOps).map(\.rect) == [Rect(x: 40, y: 70, width: 120, height: 60)])
    // With one side proposed, the view is that side and the ratio gives the other.
    let tall = graph.addSurface(
      Color.red.aspectRatio(0.5, contentMode: .fill).frame(width: 100, height: 60))
    #expect(
      fillRects(graph.render(surface: tall, in: canvas)).map(\.rect) == [
        Rect(x: 50, y: 0, width: 100, height: 200)
      ])
  }

  @Test func `aspectRatio without a ratio takes the content's own`() throws {
    let buffer = try ImageBuffer(
      width: 40, height: 20, rgbaBytes: Array(repeating: 255, count: 3200))
    let graph = ViewGraph()
    func images(_ view: some View) -> [Rect] {
      let surface = graph.addSurface(view)
      return graph.render(surface: surface, in: canvas).compactMap {
        if case .image(_, let rect) = $0 { return rect }
        return nil
      }
    }
    // The image is 2 to 1: it fits a 100 by 100 frame as 100 by 50, and covers it as 200 by 100.
    let picture = Image(buffer).resizable()
    #expect(
      images(picture.aspectRatio(contentMode: .fit).frame(width: 100, height: 100)) == [
        Rect(x: 50, y: 75, width: 100, height: 50)
      ])
    #expect(
      images(picture.aspectRatio(contentMode: .fill).frame(width: 100, height: 100)) == [
        Rect(x: 0, y: 50, width: 200, height: 100)
      ])
    #expect(
      images(picture.aspectRatio(contentMode: .fit).frame(width: 100, height: 20)) == [
        Rect(x: 80, y: 90, width: 40, height: 20)
      ])
    // Under .fill the view is the frame proposed and the content covers it, from its center.
    #expect(
      images(picture.aspectRatio(contentMode: .fill).frame(width: 100, height: 20)) == [
        Rect(x: 50, y: 75, width: 100, height: 50)
      ])
    // A content of no aspect, a side of 0, is laid out as the modifier were not there.
    #expect(
      fillRects(
        graph.render(
          surface: graph.addSurface(
            Color.red.frame(width: 0, height: 30).aspectRatio(contentMode: .fit).frame(height: 30)),
          in: canvas)
      ).map(\.rect)
        == [Rect(x: 100, y: 85, width: 0, height: 30)])
  }

  @Test func `position centers the view at the point of the space it fills`() {
    let graph = ViewGraph()
    // The 100 pt space is at 50...150; the red square's center is at its (30, 40).
    let surface = graph.addSurface(
      Color.red.frame(width: 20, height: 20).position(x: 30, y: 40).frame(width: 100, height: 100))
    #expect(
      graph.render(surface: surface, in: canvas)
        == [.fillRect(Rect(x: 70, y: 80, width: 20, height: 20), .red)])

    // A view that fills what it is proposed covers the whole space, wherever it is positioned.
    let full = graph.addSurface(
      Color.red.position(x: 10, y: 10).frame(width: 100, height: 100))
    #expect(
      graph.render(surface: full, in: canvas)
        == [.fillRect(Rect(x: 10, y: 10, width: 100, height: 100), .red)])

    // A text is proposed the space and keeps its own size: 12 by 13 pt centered at (70, 70).
    let positioned = graph.addSurface(
      Text("aa").font(.system(size: 10)).position(x: 20, y: 20).frame(width: 100, height: 100))
    let positionedText = textOps(graph.render(surface: positioned, in: canvas))
    #expect(positionedText.map(\.style.size) == [10])
    #expect(positionedText.map(\.at) == [Point(x: 64, y: 63.5)])
    #expect(positionedText.map(\.width) == [12])

    // With nothing proposed, the space is the view's own size and the point is in it from its corner.
    let bare = graph.addSurface(
      Color.red.frame(width: 20, height: 20).position(x: 10, y: 10).fixedSize())
    #expect(
      graph.render(surface: bare, in: canvas)
        == [.fillRect(Rect(x: 90, y: 90, width: 20, height: 20), .red)])
  }
}
