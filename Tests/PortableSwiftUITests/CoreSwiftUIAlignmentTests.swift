import PortableSwiftUI
import Testing

// MARK: - Fixtures

/// How many extra slots a cell of `TagReadingLayout` takes: its slot is one taller per unit of it.
private enum TagKey: LayoutValueKey {
  static let defaultValue: Int = 0
}

/// Whether `TagReadingLayout` indents a cell by 10 points.
private enum IndentKey: LayoutValueKey {
  static let defaultValue: Bool = false
}

/// A layout that stacks its subviews from the top of its bounds, each as wide as the layout, in a slot
/// `(subview[TagKey.self] + 1) * 10` points tall and 10 points further right where `subview[IndentKey.self]` is
/// set, so the frames of the cells show the values the layout read off them.
private struct TagReadingLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let height = subviews.reduce(0.0) { $0 + slotHeight($1) }
    return Size(width: proposal.width ?? 100, height: height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    var y = bounds.y
    for subview in subviews {
      subview.place(
        at: Point(x: bounds.x + indent(subview), y: y),
        anchor: .topLeading,
        proposal: ProposedViewSize(width: bounds.width, height: slotHeight(subview)))
      y += slotHeight(subview)
    }
  }

  private func slotHeight(_ subview: LayoutSubview) -> Double {
    Double(subview[TagKey.self] + 1) * 10
  }

  private func indent(_ subview: LayoutSubview) -> Double {
    subview[IndentKey.self] ? 10 : 0
  }
}

/// A modifier that stands aside for its content, as a `Group` does: a transparent wrapper written as a `ViewModifier`.
private struct Grouping: ViewModifier {
  func body(content: Content) -> some View {
    Group { content }
  }
}

/// A 100 x 30 block that runs `onClick` when clicked.
@MainActor
private struct ClickBlock: CustomPrimitiveView {
  let label: String
  let onClick: @MainActor () -> Void

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 100, height: 30)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .secondary)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .button, label: label, value: nil, bounds: frame, actions: [.focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked = action {
      onClick()
    }
  }
}

/// A view that submits as a text field or a search field does when its block is clicked: it runs
/// `EnvironmentValues.invokeSubmit(for:)` with `trigger`, read from the environment the view is given.
@MainActor
private struct SubmittingView: View {
  let label: String
  let trigger: SubmitTriggers
  @Environment(\.self) private var environment

  var body: some View {
    ClickBlock(label: label) { environment.invokeSubmit(for: trigger) }
  }
}

/// A view that records, each time its body runs, the submit action its environment holds.
@MainActor
private struct SubmitActionProbe: View {
  let log: SubmitLog
  @Environment(\.submitAction) private var submitAction

  var body: some View {
    log.actions.append(submitAction)
    return EmptyView()
  }
}

/// Three probes: one outside any `onSubmit`, and one inside each of two.
@MainActor
private struct ProbeHost: View {
  let log: SubmitLog

  var body: some View {
    VStack {
      SubmitActionProbe(log: log)
      SubmitActionProbe(log: log).onSubmit { log.runs.append("a") }
      SubmitActionProbe(log: log).onSubmit { log.runs.append("b") }
    }
  }
}

/// A view whose body counts its runs and holds a block that submits with `.text`. Two of them are equal where
/// their `version` is, so a parent's rebuild skips one whose `version` did not change.
@MainActor
private struct EquatableSubmittingChild: View, Equatable {
  let version: Int
  let log: SubmitLog

  var body: some View {
    log.bodyRuns += 1
    return SubmittingView(label: "Child", trigger: .text)
  }

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.version == rhs.version
  }
}

/// A host that wraps `content` in three `onSubmit(of:_:)` handlers writing `tick` and their place to `log`: the
/// innermost on `.text`, one on `.search` and the outermost on `.text`.
@MainActor
private struct SubmitHost<Content: View>: View {
  let tick: Int
  let log: SubmitLog
  let content: Content

  var body: some View {
    content
      .onSubmit { log.runs.append("inner \(tick)") }
      .onSubmit(of: .search) { log.runs.append("inner-search \(tick)") }
      .onSubmit { log.runs.append("outer \(tick)") }
  }
}

/// What the submit tests see: the handlers that ran, in order, the submit actions the probes read, and how many
/// times an `Equatable` child's body ran.
@MainActor
private final class SubmitLog {
  var runs: [String] = []
  var actions: [SubmitAction] = []
  var bodyRuns = 0
}

private func fillRects(_ color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    if case .fillRect(let rect, let fill) = op, fill == color { return rect }
    return nil
  }
}

@MainActor
private func findNode(labelled label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(labelled: label, in: child) { return found }
  }
  return nil
}

/// Presses and releases the primary button at the center of the node labelled `label`.
@MainActor
private func click(_ graph: ViewGraph, surface: SurfaceID, label: String) throws {
  let bounds = try #require(
    graph.accessibilityTree(for: surface).flatMap { findNode(labelled: label, in: $0) },
    "no accessibility node is labelled \"\(label)\""
  ).info.bounds
  let point = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: 0))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
}

/// A cell of `TagReadingLayout`: a `color` block 20 x 10, whatever the layout proposes.
@MainActor
private func cell(_ color: Color) -> LayoutModifierView<Color, FrameLayout> {
  color.frame(width: 20, height: 10)
}

/// `content` laid out by `TagReadingLayout`, at the top-leading corner of a 100 x 200 surface.
@MainActor
private func tagStack<Content: View>(@ViewBuilder _ content: () -> Content)
  -> LayoutModifierView<LayoutModifierView<Group<Content>, TagReadingLayout>, FrameLayout>
{
  LayoutModifierView(content: Group { content() }, layout: TagReadingLayout())
    .frame(width: 100, height: 200, alignment: .topLeading)
}

private let surfaceSize = Size(width: 100, height: 200)

// MARK: - Tests

@Suite struct CoreSwiftUIAlignmentTests {
  // MARK: - layoutValue

  @Test @MainActor
  func
    `layoutValue reaches the enclosing layout through a Group and a ViewModifier, set inside them and outside them`()
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      tagStack {
        // Set inside a ViewModifier whose body is a Group.
        cell(.red).layoutValue(key: TagKey.self, value: 2).modifier(Grouping())
        // Set inside a Group.
        Group { cell(.green).layoutValue(key: TagKey.self, value: 1) }
        // Set outside a ViewModifier.
        cell(.blue).modifier(Grouping()).layoutValue(key: TagKey.self, value: 3)
        // Set outside a Group.
        Group { cell(.black) }.layoutValue(key: TagKey.self, value: 4)
        // A last cell, whose place shows the slot of the one before it.
        cell(.white)
      })

    // The slots are 30, 20, 40 and 50 tall, then 10: each cell sits at the top of its own.
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 20, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 0, y: 30, width: 20, height: 10)])
    #expect(fillRects(.blue, in: ops) == [Rect(x: 0, y: 50, width: 20, height: 10)])
    #expect(fillRects(.black, in: ops) == [Rect(x: 0, y: 90, width: 20, height: 10)])
    #expect(fillRects(.white, in: ops) == [Rect(x: 0, y: 140, width: 20, height: 10)])
  }

  @Test @MainActor
  func
    `a layoutValue on a view with no layout of its own, a Color, reaches the layout that places it`()
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      tagStack {
        // A Color takes the size it is proposed, so each cell shows the slot the layout gave it.
        Color.red.layoutValue(key: TagKey.self, value: 2).opacity(0.5)
        Color.green
      })

    // Red fills a slot 30 tall and green one 10 tall.
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 100, height: 30)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 0, y: 30, width: 100, height: 10)])
  }

  @Test @MainActor
  func `a layoutValue on a VirtualizedList reaches the layout that places it`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      tagStack {
        VirtualizedList(0..<2, rowHeight: 10) { row in
          cell(row == 0 ? .green : .blue)
        }
        .layoutValue(key: TagKey.self, value: 2)
        cell(.black)
      })

    // The list takes its slot, 30 tall, and lays its two rows out from its origin, so black follows at 30.
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(fillRects(.green, in: ops) == [Rect(x: 0, y: 0, width: 20, height: 10)])
    #expect(fillRects(.blue, in: ops) == [Rect(x: 0, y: 10, width: 20, height: 10)])
    #expect(fillRects(.black, in: ops) == [Rect(x: 0, y: 30, width: 20, height: 10)])
  }

  @Test @MainActor
  func `an outer layoutValue overrides an inner one for its key, and each key is read apart`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      tagStack {
        cell(.red)
          .layoutValue(key: TagKey.self, value: 1)
          .layoutValue(key: TagKey.self, value: 3)
        cell(.green)
          .layoutValue(key: IndentKey.self, value: true)
          .layoutValue(key: TagKey.self, value: 2)
      })

    // Red's slot is 40 tall: the outer value wins. Green keeps both of its keys: indented, in a slot 20 tall.
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 20, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 10, y: 40, width: 20, height: 10)])
  }

  @Test @MainActor
  func
    `a layoutValue stays in its subtree: a sibling reads none of it, and no layout inside the view does`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      tagStack {
        cell(.red).layoutValue(key: TagKey.self, value: 2)
        // A layout of its own under the value: the outer stack reads 3 off it, the inner one nothing off its cell.
        LayoutModifierView(content: Group { cell(.green) }, layout: TagReadingLayout())
          .accessibilityLabel("inner")
          .layoutValue(key: TagKey.self, value: 3)
        cell(.blue)
        cell(.black)
      })

    // Red's slot is 30 tall. The inner stack is given a slot 40 tall and takes the 10 of its own cell, which
    // reads no value. Blue and black read none either: their slots are 10 tall each.
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 20, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 0, y: 30, width: 20, height: 10)])
    #expect(fillRects(.blue, in: ops) == [Rect(x: 0, y: 70, width: 20, height: 10)])
    #expect(fillRects(.black, in: ops) == [Rect(x: 0, y: 80, width: 20, height: 10)])
    let inner = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(labelled: "inner", in: $0) })
    #expect(inner.info.bounds == Rect(x: 0, y: 30, width: 100, height: 10))
  }

  @Test @MainActor
  func
    `a layoutValue reaches the layout that lays its view out and no layout further out, past a layout or a ScrollView`()
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      tagStack {
        // The inner stack reads 2 off its cell; the outer reads nothing off the inner stack, whose slot is 10 tall.
        LayoutModifierView(
          content: Group { cell(.red).layoutValue(key: TagKey.self, value: 2) },
          layout: TagReadingLayout())
        // The outer reads 3 off the scroll view; the stack inside it reads nothing off its own cells.
        ScrollView {
          tagStack {
            cell(.green)
            cell(.blue)
          }
        }
        .layoutValue(key: TagKey.self, value: 3)
        cell(.black)
      })

    // Red sits at the top of the inner stack, which is at the top of the outer one. The scroll view's slot is 40
    // tall, so black follows at 50; inside the scroll view, where the slots are 10 tall, blue sits 10 under green.
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(fillRects(.red, in: ops) == [Rect(x: 0, y: 0, width: 20, height: 10)])
    #expect(fillRects(.green, in: ops) == [Rect(x: 0, y: 10, width: 20, height: 10)])
    #expect(fillRects(.blue, in: ops) == [Rect(x: 0, y: 20, width: 20, height: 10)])
    #expect(fillRects(.black, in: ops) == [Rect(x: 0, y: 50, width: 20, height: 10)])
  }

  // MARK: - ButtonRole and SubmitTriggers

  @Test
  func
    `ButtonRole.destructive and ButtonRole.cancel are two roles, each equal to itself and hashable`()
  {
    #expect(ButtonRole.destructive != ButtonRole.cancel)
    #expect(ButtonRole.destructive == ButtonRole.destructive)
    #expect(ButtonRole.cancel == ButtonRole.cancel)
    #expect(Set([ButtonRole.destructive, ButtonRole.cancel, ButtonRole.destructive]).count == 2)
  }

  @Test func `SubmitTriggers.text and SubmitTriggers.search are two triggers of one option set`() {
    #expect(SubmitTriggers.text != SubmitTriggers.search)
    #expect(SubmitTriggers([.text, .search]).contains(.text))
    #expect(SubmitTriggers([.text, .search]).contains(.search))
    #expect(!SubmitTriggers.text.contains(.search))
    #expect(SubmitTriggers.text.rawValue == 1)
    #expect(SubmitTriggers.search.rawValue == 1 << 1)
  }

  // MARK: - onSubmit

  @Test @MainActor
  func
    `onSubmit runs, through the environment, the handlers around a control that take the trigger it submits with`()
    throws
  {
    let log = SubmitLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        SubmittingView(label: "Text", trigger: .text).onSubmit { log.runs.append("text") }
        SubmittingView(label: "Search", trigger: .search).onSubmit(of: .search) {
          log.runs.append("search")
        }
        SubmittingView(label: "Both", trigger: .text).onSubmit(of: [.text, .search]) {
          log.runs.append("both")
        }
        SubmittingView(label: "Unheard", trigger: .text).onSubmit(of: .search) {
          log.runs.append("unheard")
        }
        SubmittingView(label: "Orphan", trigger: .text)
      })
    _ = graph.render(surface: surface, in: Size(width: 200, height: 200))

    try click(graph, surface: surface, label: "Text")
    #expect(log.runs == ["text"])
    try click(graph, surface: surface, label: "Search")
    #expect(log.runs == ["text", "search"])
    try click(graph, surface: surface, label: "Both")
    #expect(log.runs == ["text", "search", "both"])
    // A handler on `.search` alone does not run for a text submit; outside any `onSubmit`, nothing runs.
    try click(graph, surface: surface, label: "Unheard")
    try click(graph, surface: surface, label: "Orphan")
    #expect(log.runs == ["text", "search", "both"])
  }

  @Test @MainActor
  func
    `nested onSubmit handlers chain from the innermost, each running where its triggers hold the submit`()
    throws
  {
    let log = SubmitLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        SubmittingView(label: "Text", trigger: .text)
          .onSubmit { log.runs.append("inner") }
          .onSubmit(of: .search) { log.runs.append("inner-search") }
          .onSubmit { log.runs.append("outer") }
        SubmittingView(label: "Search", trigger: .search)
          .onSubmit { log.runs.append("inner") }
          .onSubmit(of: [.text, .search]) { log.runs.append("both") }
          .onSubmit { log.runs.append("outer") }
        SubmittingView(label: "Wrapped", trigger: .text)
          .onSubmit { log.runs.append("inner") }
          .modifier(Grouping())
          .onSubmit { log.runs.append("outer") }
      })
    _ = graph.render(surface: surface, in: Size(width: 200, height: 200))

    try click(graph, surface: surface, label: "Text")
    #expect(log.runs == ["inner", "outer"])
    log.runs.removeAll()
    try click(graph, surface: surface, label: "Search")
    #expect(log.runs == ["both"])
    // A ViewModifier between two `onSubmit` views breaks no chain.
    log.runs.removeAll()
    try click(graph, surface: surface, label: "Wrapped")
    #expect(log.runs == ["inner", "outer"])
  }

  @Test @MainActor
  func
    `the submit action a view reads names the onSubmit views around it, and stays the same across their reconciles`()
  {
    let log = SubmitLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ProbeHost(log: log))
    _ = graph.render(surface: surface, in: surfaceSize)

    // Outside any `onSubmit` the action is the default; inside each one it is another, as each is another node's.
    #expect(log.actions.count == 3)
    let first = log.actions
    #expect(first[0] != first[1])
    #expect(first[0] != first[2])
    #expect(first[1] != first[2])

    // The host rebuilds with equal views: the probes' bodies run again, and each reads the action it read before, as
    // the `onSubmit` nodes are the same and only their closures are new.
    log.actions.removeAll()
    graph.updateSurface(surface, with: ProbeHost(log: log))
    #expect(log.actions.count == 3)
    #expect(log.actions[0] == first[0])
    #expect(log.actions[1] == first[1])
    #expect(log.actions[2] == first[2])
  }

  @Test @MainActor
  func
    `an unchanged onSubmit keeps an Equatable child from rebuilding, and a changed child reads the latest handlers`()
    throws
  {
    let log = SubmitLog()
    let graph = ViewGraph()
    let makeView: @MainActor (Int, Int) -> SubmitHost<EquatableSubmittingChild> = { tick, version in
      SubmitHost(
        tick: tick, log: log, content: EquatableSubmittingChild(version: version, log: log))
    }
    let surface = graph.addSurface(makeView(0, 0))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.bodyRuns == 1)

    // The host rebuilds with new handlers and an equal child: its `onSubmit` nodes are reconciled again, and the
    // environment they pass down compares equal to what the child last saw, so the child's body does not run. The
    // child keeps the handlers of its own last build, as a skipped view keeps its environment.
    graph.updateSurface(surface, with: makeView(1, 0))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.bodyRuns == 1)
    try click(graph, surface: surface, label: "Child")
    #expect(log.runs == ["inner 0", "outer 0"])

    // A child that changed rebuilds, and reads the host's latest handlers.
    graph.updateSurface(surface, with: makeView(2, 1))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.bodyRuns == 2)
    try click(graph, surface: surface, label: "Child")
    #expect(log.runs == ["inner 0", "outer 0", "inner 2", "outer 2"])
  }
}
