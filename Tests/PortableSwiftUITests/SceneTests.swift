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

private struct AllScenesApp: App {
  var body: some Scene {
    WindowGroup("Main") { Named(name: "main") }
    Window("About", id: "about") { Named(name: "about") }
    WindowGroup("Document", id: "document", for: Int.self) { @MainActor $number in
      Named(name: "document \(number.map { "\($0)" } ?? "none")")
    }
    WindowGroup(id: "note", for: String.self) { @MainActor $text in Named(name: text ?? "no note") }
    Settings { Named(name: "settings") }
  }
}

private struct ResizableApp: App {
  var body: some Scene {
    WindowGroup("Default") { Named(name: "a") }
    WindowGroup("Inner") { Named(name: "b") }
      .windowResizability(.contentMinSize)
      .windowResizability(.contentSize)
    Window("Outer", id: "c") { Named(name: "c") }
      .windowResizability(.contentSize)
  }
}

private struct PhaseView: View {
  @Environment(\.scenePhase) private var phase
  var body: some View {
    Named(name: "\(phase)")
  }
}

private struct OpenerView: View {
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Named(name: "opener")
      .onAppear {
        openWindow(id: "a")
        openWindow(id: "b", value: 7)
        openWindow(value: "text")
      }
  }
}

/// The requests an `OpenWindowAction` was called with.
@MainActor
private final class Requests {
  var all: [OpenWindowRequest] = []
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

  @Test func windowAndValueGroupsOpenAtTheLaunchAndSettingsDoesNot() {
    let all = resolveScenes(from: AllScenesApp()).windows
    #expect(all.map(\.kind) == [.group, .single, .group, .group, .settings])
    #expect(all.map(\.id) == [nil, "about", "document", "note", "settings"])
    #expect(all.map(\.title) == ["Main", "About", "Document", "", "Settings"])
    let int = ObjectIdentifier(Int.self)
    let string = ObjectIdentifier(String.self)
    #expect(all.map(\.valueType) == [nil, nil, int, string, nil])

    let launched = resolveWindowScenes(from: AllScenesApp())
    #expect(launched.map(\.id) == [nil, "about", "document", "note"])
    #expect(launched.flatMap(shown) == ["main", "about", "document none", "no note"])
    #expect(all.filter { $0.id == "settings" }.flatMap(shown) == ["settings"])
  }

  @Test func aValueGroupsWindowShowsItsValueAndFollowsAChangeOfIt() throws {
    let scene = try #require(
      resolveScenes(from: AllScenesApp()).windows.first { $0.id == "document" })
    let presented = PresentedWindowValue(AnyHashable(3))
    let graph = ViewGraph()
    let root = scene.makeViewPresenting(presented)
    let surface = graph.addSurface(root)
    #expect(labels(graph, surface) == ["document 3"])

    presented.value = AnyHashable(4)
    _ = graph.update()
    #expect(labels(graph, surface) == ["document 4"])
  }

  @Test func windowResizabilityReachesEachWindowInsideAndTheInnerOneWins() {
    #expect(
      resolveWindowScenes(from: ResizableApp()).map(\.resizability)
        == [.automatic, .contentMinSize, .contentSize])
  }

  @Test func theScenePhaseIsActiveUntilItsSurfaceSaysOtherwise() {
    let graph = ViewGraph()
    let surface = graph.addSurface(PhaseView())
    #expect(EnvironmentValues().scenePhase == .active)
    #expect(labels(graph, surface) == ["active"])

    graph.updateSurfaceEnvironment(surface) { $0.scenePhase = .inactive }
    _ = graph.update()
    #expect(labels(graph, surface) == ["inactive"])
  }

  @Test func openWindowHandsEachOfItsCallsToItsHandler() {
    let requests = Requests()
    let action = OpenWindowAction { requests.all.append($0) }
    let graph = ViewGraph()
    _ = graph.addSurface(OpenerView().environment(\.openWindow, action))

    #expect(requests.all.map(\.id) == ["a", "b", nil])
    #expect(requests.all.map { $0.value.map { "\($0)" } } == [nil, "7", "text"])
    #expect(
      requests.all.map(\.valueType)
        == [nil, ObjectIdentifier(Int.self), ObjectIdentifier(String.self)])
  }
}
