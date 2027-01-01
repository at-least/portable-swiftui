import Observation
import PortableSwiftUI
import Testing

// MARK: - Fixtures

private struct Named: View {
  let name: String
  var body: some View {
    EmptyView().accessibilityRole(.staticText).accessibilityLabel(name)
  }
}

private struct SingleWindowApp: App {
  var body: some Scene {
    WindowGroup("Main") { Named(name: "root") }
  }
}

private struct FourInitializersApp: App {
  var body: some Scene {
    WindowGroup { Named(name: "a") }
    WindowGroup("B") { Named(name: "b") }
    WindowGroup("C", id: "c") { Named(name: "c") }
    WindowGroup(id: "d") { Named(name: "d") }
  }
}

private struct EmptyApp: App {
  var body: some Scene {}
}

private struct Documents: Scene {
  var body: some Scene {
    WindowGroup("Documents") { Named(name: "documents") }
    Inspector()
  }
}

private struct Inspector: Scene {
  var body: some Scene {
    WindowGroup("Inspector") { Named(name: "inspector") }
      .defaultSize(width: 240, height: 480)
  }
}

private struct ConditionalApp: Scene {
  var hasFirst: Bool
  var branch: Int

  var body: some Scene {
    if hasFirst {
      WindowGroup("First") { Named(name: "first") }
    }
    if branch == 0 {
      WindowGroup("Zero") { Named(name: "zero") }
    } else {
      WindowGroup("Other") { Named(name: "other") }
      WindowGroup("Another") { Named(name: "another") }
    }
  }
}

@Observable
@MainActor
private final class Model {
  var name = "before"
}

/// Hands a test the bindings to the state that the app itself owns.
@MainActor
private final class Handle {
  var count: Binding<Int>?
  var model: Model?

  func take(_ count: Binding<Int>, _ model: Model) {
    self.count = count
    self.model = model
  }
}

private struct StatefulApp: App {
  @State private var count = 1
  @State private var model = Model()
  var handle = Handle()

  var body: some Scene {
    let _ = handle.take($count, model)
    WindowGroup("First") { Named(name: "first \(count)") }
    WindowGroup("Second") { Named(name: "second \(count) \(model.name)") }
  }
}

private struct StatefulScene: Scene {
  @State private var title = "From the scene's state"
  var body: some Scene {
    WindowGroup(title) { Named(name: title) }
  }
}

@MainActor
private func labels(_ graph: ViewGraph, _ surface: SurfaceID) -> [String] {
  func collect(_ node: AccessibilityNode) -> [String] {
    [node.info.label].filter { !$0.isEmpty } + node.children.flatMap(collect)
  }
  return graph.accessibilityTree(for: surface).map(collect) ?? []
}

/// What the root view of `window` shows, mounted in a graph of its own.
@MainActor
private func shown(_ window: WindowSceneDescriptor) -> [String] {
  let graph = ViewGraph()
  return labels(graph, graph.addSurface(window.makeView()))
}

// MARK: - Tests

@MainActor
struct SceneTests {
  @Test func oneWindowGroupIsOneWindowOfTheDefaultSize() throws {
    let windows = resolveWindowScenes(from: SingleWindowApp())
    let window = try #require(windows.first)
    #expect(windows.count == 1)
    #expect(window.title == "Main")
    #expect(window.id == nil)
    #expect(window.defaultSize == Size(width: 800, height: 600))
    #expect(shown(window) == ["root"])
  }

  @Test func eachInitializerSaysItsTitleAndIDAndTheWindowsKeepTheirOrder() {
    let windows = resolveWindowScenes(from: FourInitializersApp())
    #expect(windows.map(\.title) == ["", "B", "C", ""])
    #expect(windows.map(\.id) == [nil, nil, "c", "d"])
    #expect(windows.flatMap(shown) == ["a", "b", "c", "d"])
  }

  @Test func anEmptyBodyOpensNoWindow() {
    #expect(resolveWindowScenes(from: EmptyApp()).isEmpty)
    #expect(resolveWindowScenes(from: EmptyScene()).isEmpty)
  }

  @Test func aTupleSceneBuiltByHandOpensEachOfItsScenes() {
    let scene = TupleScene(Inspector(), EmptyScene(), WindowGroup("Last") { Named(name: "last") })
    #expect(resolveWindowScenes(from: scene).map(\.title) == ["Inspector", "Last"])
  }

  @Test func scenesOfOnesOwnComposeAtAnyDepth() {
    let windows = resolveWindowScenes(from: Documents())
    #expect(windows.map(\.title) == ["Documents", "Inspector"])
    #expect(
      windows.map(\.defaultSize) == [Size(width: 800, height: 600), Size(width: 240, height: 480)])
  }

  @Test(arguments: [
    (true, 0, ["First", "Zero"]), (false, 0, ["Zero"]),
    (true, 1, ["First", "Other", "Another"]), (false, 1, ["Other", "Another"]),
  ])
  func aConditionOpensTheWindowsOfItsBranch(hasFirst: Bool, branch: Int, titles: [String]) {
    let scene = ConditionalApp(hasFirst: hasFirst, branch: branch)
    #expect(resolveWindowScenes(from: scene).map(\.title) == titles)
  }

  @Test func aDefaultSizeReachesEachWindowInsideAndTheInnerOneWins() {
    let windows = resolveWindowScenes(
      from: Documents().defaultSize(Size(width: 1000, height: 700)))
    #expect(
      windows.map(\.defaultSize) == [Size(width: 1000, height: 700), Size(width: 240, height: 480)])

    let conditional = ConditionalApp(hasFirst: true, branch: 1).defaultSize(width: 320, height: 200)
    #expect(
      resolveWindowScenes(from: conditional).map(\.defaultSize)
        == Array(repeating: Size(width: 320, height: 200), count: 3))
  }

  @Test func theStateOfAnAppIsSharedByItsWindowsAndRebuildsThem() {
    let app = StatefulApp()
    let windows = resolveWindowScenes(from: app)
    // A graph for each window, as on the screen.
    let graphs = windows.map { _ in ViewGraph() }
    let surfaces = zip(graphs, windows).map { graph, window in
      let root = window.makeView()
      return graph.addSurface(root)
    }
    func all() -> [String] { zip(graphs, surfaces).flatMap { labels($0, $1) } }
    #expect(all() == ["first 1", "second 1 before"])

    app.handle.count?.wrappedValue = 2
    for graph in graphs { _ = graph.update() }
    #expect(all() == ["first 2", "second 2 before"])

    app.handle.model?.name = "after"
    for graph in graphs { _ = graph.update() }
    #expect(all() == ["first 2", "second 2 after"])

    // Resolved again it is the same app, whose state stays.
    #expect(resolveWindowScenes(from: app).flatMap(shown) == ["first 2", "second 2 after"])
  }

  @Test func aSceneOfOnesOwnReadsItsStateInItsBody() {
    let windows = resolveWindowScenes(from: StatefulScene())
    #expect(windows.map(\.title) == ["From the scene's state"])
    #expect(windows.flatMap(shown) == ["From the scene's state"])
  }
}
