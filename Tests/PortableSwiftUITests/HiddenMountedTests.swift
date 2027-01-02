import Observation
import PortableSwiftUI
import Testing

@Observable @MainActor private final class Cover {
  var hidden = false
  var count = 0
  var presented = false
}

/// What the views of the tests were told, in its order.
@MainActor private final class Told {
  var events: [String] = []
}

private struct Width: PreferenceKey {
  static let defaultValue = 0
  static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}

private struct Covered: View {
  var cover: Cover
  var told: Told

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("covered \(cover.count)")
        .onTapGesture { told.events.append("tap") }
        .onSecondaryClick { _ in told.events.append("secondary") }
        .onHover { told.events.append("hover \($0)") }
        .onChange(of: cover.count) { told.events.append("count \(cover.count)") }
        .onAppear { told.events.append("appear") }
        .onDisappear { told.events.append("disappear") }
        .preference(key: Width.self, value: 1)
        .sheet(isPresented: Bindable(cover).presented) { Text("sheet") }
    }
    .hiddenMounted(cover.hidden)
  }
}

private struct Root: View {
  var cover: Cover
  var told: Told

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Grid {
        GridRow {
          Covered(cover: cover, told: told)
          Text("beside")
        }
      }
      Text("below")
    }
    .onPreferenceChange(Width.self) { told.events.append("width \($0)") }
  }
}

private func labels(in node: AccessibilityNode?) -> [String] {
  guard let node else { return [] }
  return (node.info.label.isEmpty ? [] : [node.info.label])
    + node.children.flatMap { labels(in: $0) }
}

private func drawnStrings(in ops: [DrawOp]) -> [String] {
  ops.compactMap { op in
    guard case .text(let text, _, _, _) = op else { return nil }
    return text
  }
}

@MainActor
struct HiddenMountedTests {
  private let size = Size(width: 300, height: 200)

  /// Renders until nothing is left to update.
  private func settle(_ graph: ViewGraph, _ surface: SurfaceID) -> [DrawOp] {
    var ops = graph.render(surface: surface, in: size)
    for _ in 0..<3 { ops = graph.render(surface: surface, in: size) }
    return ops
  }

  @Test func `a hidden view draws nothing and is not read, and comes back as it was`() {
    let cover = Cover()
    let told = Told()
    let graph = ViewGraph()
    let surface = graph.addSurface(Root(cover: cover, told: told))
    let shown = settle(graph, surface)
    #expect(told.events == ["appear", "width 1"])

    cover.hidden = true
    let hidden = settle(graph, surface)
    #expect(drawnStrings(in: hidden) == ["beside", "below"])
    #expect(labels(in: graph.accessibilityTree(for: surface)) == ["beside", "below"])

    cover.hidden = false
    #expect(settle(graph, surface) == shown)
    // It was mounted the whole time; its preference was out while it was hidden.
    #expect(told.events == ["appear", "width 1", "width 0", "width 1"])
  }

  @Test func `a hidden view is not under the pointer and goes on observing`() throws {
    let cover = Cover()
    let told = Told()
    let graph = ViewGraph()
    let surface = graph.addSurface(Root(cover: cover, told: told))
    _ = settle(graph, surface)
    let bounds = try #require(
      graph.accessibilityTree(for: surface).flatMap { find("covered 0", in: $0) }
    ).info.bounds
    let point = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
    _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: 0))
    told.events = []

    cover.hidden = true
    _ = settle(graph, surface)
    for (index, button) in [PointerButton.primary, .secondary].enumerated() {
      let time = Double(index)
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: button, position: point, timestamp: time))
      _ = graph.sendPointerEvent(
        surface: surface, .up(button: button, position: point, timestamp: time + 0.1))
    }
    _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: 3))
    cover.count = 2
    _ = settle(graph, surface)
    #expect(told.events == ["hover false", "width 0", "count 2"])
  }

  @Test func `a hidden view shows nothing it presents until it is shown again`() {
    let cover = Cover()
    let graph = ViewGraph()
    let surface = graph.addSurface(Root(cover: cover, told: Told()))
    _ = settle(graph, surface)
    cover.presented = true
    #expect(drawnStrings(in: settle(graph, surface)).contains("sheet"))

    cover.hidden = true
    #expect(drawnStrings(in: settle(graph, surface)) == ["beside", "below"])

    cover.hidden = false
    #expect(drawnStrings(in: settle(graph, surface)).contains("sheet"))
  }

  @Test func `a hidden view at the root of a surface or a sheet is not read`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(Text("secret").accessibilityLabel("secret").hiddenMounted(true))
    _ = settle(graph, surface)
    #expect(labels(in: graph.accessibilityTree(for: surface)) == [])

    let sheet = graph.addSurface(
      Text("host").sheet(isPresented: .constant(true)) {
        Text("secret").accessibilityLabel("secret").hiddenMounted(true)
      })
    _ = settle(graph, sheet)
    #expect(!labels(in: graph.accessibilityTree(for: sheet)).contains("secret"))
  }

  private func find(_ label: String, in node: AccessibilityNode) -> AccessibilityNode? {
    if node.info.label == label { return node }
    return node.children.lazy.compactMap { find(label, in: $0) }.first
  }
}
