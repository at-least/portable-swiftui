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
  var inserted: Binding<Bool>?
  var title: Binding<String>?

  func take(_ count: Binding<Int>, _ model: Model) {
    self.count = count
    self.model = model
  }

  func takeCount(_ count: Binding<Int>) {
    self.count = count
  }

  func takeInserted(_ inserted: Binding<Bool>) {
    self.inserted = inserted
  }

  func takeTitle(_ title: Binding<String>) {
    self.title = title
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

/// What `view` shows, mounted in a graph of its own.
@MainActor
private func shown(_ view: any View) -> [String] {
  let graph = ViewGraph()
  return labels(graph, graph.addSurface(AnyView(erasing: view)))
}

/// What the root view of `window` shows, mounted in a graph of its own.
@MainActor
private func shown(_ window: WindowSceneDescriptor) -> [String] {
  shown(window.makeView())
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

/// Two windows and, between them, an extra by each of the four initializers of `MenuBarExtra`.
private struct ExtrasApp: App {
  var body: some Scene {
    WindowGroup("Main") { Named(name: "main") }
    MenuBarExtra("Sync", systemImage: "arrow.clockwise") { Named(name: "sync") }
    Window("About", id: "about") { Named(name: "about") }
    MenuBarExtra("Clock", systemImage: "clock", isInserted: .constant(true)) {
      Named(name: "clock")
    }
    MenuBarExtra {
      Named(name: "tools")
    } label: {
      Text("Tools")
    }
    MenuBarExtra(isInserted: .constant(false)) {
      Named(name: "notes")
    } label: {
      Image(systemName: "note.text")
    }
  }
}

private struct OnlyAnExtraApp: App {
  var body: some Scene {
    MenuBarExtra("Sync", systemImage: "arrow.clockwise") { Named(name: "sync") }
  }
}

/// An extra by each way a style is named: none, on the extra itself, around a `Scene` of one's own, and on one
/// inside that scene, which wins over the one around it. A window among them is left a window.
private struct StyledExtras: Scene {
  var body: some Scene {
    MenuBarExtra("Inner menu", systemImage: "arrow.clockwise") { Named(name: "inner menu") }
      .menuBarExtraStyle(.menu)
    MenuBarExtra("Outer window", systemImage: "arrow.clockwise") { Named(name: "outer window") }
    WindowGroup("Unstyled") { Named(name: "unstyled") }
      .menuBarExtraStyle(.window)
  }
}

private struct StyledExtrasApp: App {
  var body: some Scene {
    MenuBarExtra("Plain", systemImage: "arrow.clockwise") { Named(name: "plain") }
    MenuBarExtra("Window", systemImage: "arrow.clockwise") { Named(name: "window") }
      .menuBarExtraStyle(.window)
    StyledExtras()
      .menuBarExtraStyle(.window)
  }
}

private struct InsertedApp: App {
  @State private var inserted = false
  var handle = Handle()

  var body: some Scene {
    let _ = handle.takeInserted($inserted)
    MenuBarExtra("Sync", systemImage: "arrow.clockwise", isInserted: $inserted) {
      Named(name: "sync")
    }
    MenuBarExtra("Clock", systemImage: "clock") { Named(name: "clock") }
  }
}

private struct StatefulExtras: Scene {
  @State private var title = "From the scene's state"
  var handle = Handle()

  var body: some Scene {
    let _ = handle.takeTitle($title)
    MenuBarExtra {
      Named(name: title)
    } label: {
      Text(title)
    }
  }
}

private struct StatefulExtrasApp: App {
  @State private var count = 1
  var handle = Handle()
  var extras = StatefulExtras()

  var body: some Scene {
    let _ = handle.takeCount($count)
    MenuBarExtra("Count", systemImage: "arrow.clockwise") { Named(name: "extra \(count)") }
    MenuBarExtra(isInserted: .constant(true)) {
      Named(name: "inserted \(count)")
    } label: {
      Text("count \(count)")
    }
    extras
  }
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

  // MARK: Menu bar extras

  @Test func eachMenuBarExtraInitializerResolvesItsTitleSymbolLabelContentAndInsertion() {
    let extras = resolveMenuBarExtras(from: ExtrasApp())
    #expect(extras.count == 4)
    #expect(extras.map(\.title) == ["Sync", "Clock", nil, nil])
    #expect(extras.map(\.systemImage) == ["arrow.clockwise", "clock", nil, nil])
    #expect(extras.map(\.style) == [.menu, .menu, .menu, .menu])
    #expect(extras.map { $0.isInserted?.wrappedValue } == [nil, true, nil, false])
    #expect(extras.flatMap { shown($0.makeContent()) } == ["sync", "clock", "tools", "notes"])
    #expect(
      extras.flatMap { shown($0.makeLabel()) } == [
        "arrow.clockwise", "clock", "Tools", "note.text",
      ])
  }

  @Test func aTitleWithASymbolMakesAnImageTheLabelOfTheExtra() {
    // The type the two initializers that name a symbol build, `Label == Image` as in SwiftUI.
    let always: MenuBarExtra<Image, Named> =
      MenuBarExtra("Sync", systemImage: "arrow.clockwise") { Named(name: "sync") }
    let inserted: MenuBarExtra<Image, Named> =
      MenuBarExtra("Sync", systemImage: "arrow.clockwise", isInserted: .constant(true)) {
        Named(name: "sync")
      }
    #expect(
      resolveMenuBarExtras(from: always).flatMap { shown($0.makeLabel()) } == ["arrow.clockwise"])
    #expect(
      resolveMenuBarExtras(from: inserted).flatMap { shown($0.makeLabel()) } == ["arrow.clockwise"])
  }

  @Test func aMenuBarExtraIsOfTheMenuStyleUntilOneIsNamedAndTheNearestOneWins() {
    let extras = resolveMenuBarExtras(from: StyledExtrasApp())
    #expect(extras.map(\.title) == ["Plain", "Window", "Inner menu", "Outer window"])
    #expect(extras.map(\.style) == [.menu, .window, .menu, .window])
    // Of its own, the scene names no style around its extras: the one on the extra alone stands.
    let own = resolveMenuBarExtras(from: StyledExtras())
    #expect(own.map(\.title) == ["Inner menu", "Outer window"])
    #expect(own.map(\.style) == [.menu, .menu])
    // A `.menuBarExtraStyle` around a window leaves it a window of the app.
    #expect(resolveWindowScenes(from: StyledExtrasApp()).flatMap(shown) == ["unstyled"])
  }

  @Test func isInsertedSaysWhetherTheExtraIsInTheMenuBarAndFollowsItsBinding() {
    let app = InsertedApp()
    let extras = resolveMenuBarExtras(from: app)
    #expect(extras.map(\.title) == ["Sync", "Clock"])
    #expect(extras.map { $0.isInserted?.wrappedValue } == [false, nil])

    app.handle.inserted?.wrappedValue = true
    #expect(extras.map { $0.isInserted?.wrappedValue } == [true, nil])
  }

  @Test func theStateOfAnAppAndOfASceneIsBoundInsideAMenuBarExtraAndRebuildsIt() {
    let app = StatefulExtrasApp()
    let extras = resolveMenuBarExtras(from: app)
    #expect(extras.map(\.title) == ["Count", nil, nil])
    // A graph for the content of each and for the label of each of a label of its own, as on the screen.
    let views =
      extras.map { AnyView(erasing: $0.makeContent()) }
      + extras.dropFirst().map { AnyView(erasing: $0.makeLabel()) }
    let graphs = views.map { _ in ViewGraph() }
    let surfaces = zip(graphs, views).map { graph, view in graph.addSurface(view) }
    func all() -> [String] { zip(graphs, surfaces).flatMap { labels($0, $1) } }
    #expect(
      all() == [
        "extra 1", "inserted 1", "From the scene's state", "count 1", "From the scene's state",
      ])

    app.handle.count?.wrappedValue = 2
    for graph in graphs { _ = graph.update() }
    #expect(
      all() == [
        "extra 2", "inserted 2", "From the scene's state", "count 2", "From the scene's state",
      ])

    app.extras.handle.title?.wrappedValue = "Changed"
    for graph in graphs { _ = graph.update() }
    #expect(all() == ["extra 2", "inserted 2", "Changed", "count 2", "Changed"])
  }

  @Test func aMenuBarExtraOpensNoWindow() {
    let all = resolveScenes(from: ExtrasApp())
    #expect(all.windows.map(\.title) == ["Main", "About"])
    #expect(all.menuBarExtras.map(\.title) == ["Sync", "Clock", nil, nil])
    #expect(resolveWindowScenes(from: ExtrasApp()).flatMap(shown) == ["main", "about"])

    #expect(resolveWindowScenes(from: OnlyAnExtraApp()).isEmpty)
    #expect(resolveScenes(from: OnlyAnExtraApp()).windows.isEmpty)
    #expect(resolveMenuBarExtras(from: OnlyAnExtraApp()).map(\.title) == ["Sync"])
  }
}
