import Foundation
import PortableSwiftUI
import SwiftUI
import Testing

@testable import PortableSwiftUIPlatform

private struct ScenesApp: App {
  var body: some Scene {
    WindowGroup("Main", id: "main") { Text("main") }
    Window("About", id: "about") { Text("about") }
    WindowGroup(id: "number", for: Int.self) { @MainActor $number in Text("number \(number ?? 0)") }
    WindowGroup("Name", id: "name", for: String.self) { @MainActor $name in Text(name ?? "nobody") }
    Settings { Text("settings") }
  }
}

private struct SettingsOnlyApp: App {
  var body: some Scene {
    Settings { Text("settings") }
  }
}

private struct OpensAbout: View {
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Text("opener").onAppear { openWindow(id: "about") }
  }
}

private struct OpeningApp: App {
  var body: some Scene {
    WindowGroup("Main") { OpensAbout() }
    Window("About", id: "about") { Text("about") }
  }
}

/// A window as `SceneWindows` needs one: its title and what it shows, mounted in a graph of its own.
@MainActor
private final class Shown {
  let title: String
  let graph = ViewGraph()
  let surface: SurfaceID

  init(
    _ window: WindowSceneDescriptor, _ presented: PresentedWindowValue,
    _ openWindow: OpenWindowAction
  ) {
    title = window.title
    let root = window.makeViewPresenting(presented)
    surface = graph.addSurface(AnyView(erasing: root), environment: Self.environment(openWindow))
  }

  private static func environment(_ openWindow: OpenWindowAction) -> EnvironmentValues {
    var environment = EnvironmentValues()
    environment.openWindow = openWindow
    return environment
  }

  var text: String? {
    func first(_ node: AccessibilityNode) -> String? {
      node.info.label.isEmpty ? node.children.lazy.compactMap(first).first : node.info.label
    }
    return graph.accessibilityTree(for: surface).flatMap(first)
  }
}

@MainActor
private final class Failures {
  var all: [OpenWindowError] = []
}

/// The work `SceneWindows` put off, run when the test says, as the app runs it after the event or the launch at hand.
@MainActor
private final class Later {
  private var work: [@MainActor () -> Void] = []

  func add(_ more: @escaping @MainActor () -> Void) {
    work.append(more)
  }

  func run() {
    while !work.isEmpty { work.removeFirst()() }
  }
}

/// The windows of `app` with its launch windows open, an `openWindow` running at once unless `later` takes it.
@MainActor
private func launched<A: App>(
  _ app: A, failures: Failures = Failures(), later: Later? = nil
) throws -> SceneWindows<Shown> {
  let windows = SceneWindows<Shown>(
    app: "\(A.self)", untitled: "program", scenes: resolveScenes(from: app).windows,
    schedule: { work in
      if let later { later.add(work) } else { work() }
    },
    fail: { error in
      if let error = error as? OpenWindowError { failures.all.append(error) }
    },
    make: { Shown($0, $1, $2) })
  try windows.openAtLaunch()
  return windows
}

/// What a view of a window read from its environment.
@MainActor
private final class Read {
  var sceneStores: [SceneStorageStore] = []
  var sceneIDs: [String] = []
  var notifications: [DesktopNotificationHandler] = []
}

private struct ReadsServices: View {
  let read: Read
  @Environment(\.sceneStorageStore) private var store
  @Environment(\.sceneID) private var sceneID
  @Environment(\.desktopNotificationHandler) private var notifications
  @SceneStorage("opened") private var opened = false

  var body: some View {
    Text("reader").onAppear {
      read.sceneStores.append(store)
      read.sceneIDs.append(sceneID)
      read.notifications.append(notifications)
      opened = true
    }
  }
}

/// A view with `style` that fills a surface.
private struct Styled: View {
  var style: PointerStyle

  var body: some View {
    Color.red.frame(width: 100, height: 100).pointerStyle(style)
  }
}

@Observable
@MainActor
private final class Grip {
  var isHovered = false
  var isHeld = false
}

/// A view whose pointer style follows what its own hover and press have set.
private struct Grabbable: View {
  var grip: Grip

  var body: some View {
    Color.red.frame(width: 100, height: 100)
      .pointerStyle(grip.isHeld ? .grabActive : grip.isHovered ? .grabIdle : nil)
      .onHover { grip.isHovered = $0 }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { _ in grip.isHeld = true }
          .onEnded { _ in grip.isHeld = false })
  }
}

private let shapes: [(PointerStyle.Kind, CursorShape)] = [
  (.default, .default), (.link, .pointer), (.horizontalText, .text), (.grabIdle, .grab),
  (.grabActive, .grabbing), (.columnResize, .columnResize), (.rowResize, .rowResize),
  (.crosshair, .crosshair), (.notAllowed, .notAllowed),
]

@MainActor
struct SwiftUIAppTests {
  @Test func eachPointerStyleHasItsCursorShape() {
    #expect(shapes.map(\.0) == PointerStyle.Kind.allCases)
    for (kind, shape) in shapes {
      #expect(ViewWindowHost.cursorShape(for: PointerStyle(kind)) == shape)
    }
    #expect(ViewWindowHost.cursorShape(for: nil) == .default)
  }

  @Test func aPointerThatMovesDragsPressesOrLeavesSetsTheCursorOfTheViewUnderIt() {
    let graph = ViewGraph()
    let surface = graph.addSurface(Styled(style: .link))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 200))
    var cursors: [CursorShape] = []
    let events: [WindowEvent] = [
      .pointerMoved(Point(x: 100, y: 100)), .pointerMoved(Point(x: 10, y: 10)),
      .pointerDragged(Point(x: 100, y: 100)),
      .pointerDown(Point(x: 10, y: 10), button: .primary, clickCount: 1),
      .pointerUp(Point(x: 100, y: 100), button: .primary), .pointerExited,
    ]
    for event in events {
      ViewWindowHost.dispatchEvent(
        event, to: graph, surfaceID: surface, timestamp: 0, setCursor: { cursors.append($0) })
    }
    #expect(cursors == [.pointer, .default, .pointer, .default, .pointer, .default])
  }

  @Test func theCursorFollowsAStyleThatAHoverAndAPressChange() {
    let graph = ViewGraph()
    let surface = graph.addSurface(Grabbable(grip: Grip()))
    let size = Size(width: 200, height: 200)
    _ = graph.render(surface: surface, in: size)
    let point = Point(x: 100, y: 100)
    let events: [WindowEvent] = [
      .pointerMoved(point), .pointerDown(point, button: .primary, clickCount: 1),
      .pointerUp(point, button: .primary), .pointerExited,
    ]
    var location: Point?
    var cursor = CursorShape.default
    var shown: [CursorShape] = []
    for event in events {
      location = ViewWindowHost.pointerLocation(after: event, held: location)
      ViewWindowHost.dispatchEvent(
        event, to: graph, surfaceID: surface, timestamp: 0, setCursor: { cursor = $0 })
      // The frame that a host draws after the event.
      _ = ViewWindowHost.render(
        graph, surfaceID: surface, in: size, pointerAt: location, setCursor: { cursor = $0 })
      shown.append(cursor)
    }
    #expect(shown == [.grab, .grabbing, .grab, .default])
  }

  @Test func aHostHoldsThePointerWhereTheLastEventPutItUntilItLeaves() {
    let held = Point(x: 1, y: 2)
    let next = Point(x: 3, y: 4)
    let events: [(WindowEvent, Point?)] = [
      (.pointerMoved(next), next), (.pointerDragged(next), next),
      (.pointerDown(next, button: .primary, clickCount: 1), next),
      (.pointerUp(next, button: .primary), next), (.scroll(deltaX: 0, deltaY: 1, at: next), next),
      (.pointerExited, nil), (.geometryChanged, held),
    ]
    for (event, location) in events {
      #expect(ViewWindowHost.pointerLocation(after: event, held: held) == location)
    }
  }

  @Test func eachWindowIsGivenTheAppsStoresAndNotificationsAndItsOwnSceneID() async throws {
    let sceneStorageStore = SceneStorageStore()
    let center = InMemoryNotificationCenter()
    let services = AppServices(
      appStorageStore: AppStorageStore(), sceneStorageStore: sceneStorageStore,
      desktopNotificationHandler: center.handler,
      fileDialogHandler: AppLauncher.platformFileDialogHandler, clipboard: Clipboard(),
      systemEnvironment: [:])
    let read = Read()
    let scenes = resolveScenes(from: ScenesApp()).windows
    var untitledID = try #require(scenes.first)
    untitledID.id = nil
    untitledID.title = "Untitled"
    for scene in [scenes[0], scenes[1], untitledID] {
      let graph = ViewGraph()
      let surface = graph.addSurface(
        services.rootView(
          ReadsServices(read: read), of: scene, openWindow: OpenWindowAction { _ in }
        ))
      _ = graph.render(surface: surface, in: Size(width: 200, height: 200))
    }
    #expect(read.sceneIDs == ["main", "about", "Untitled"])
    #expect(read.sceneStores.count == 3)
    #expect(read.sceneStores.allSatisfy { $0 === sceneStorageStore })
    #expect(sceneStorageStore.sceneIDs == ["Untitled", "about", "main"])
    let request = DesktopNotificationRequest(id: "done", title: "Done", body: "")
    for handler in read.notifications { try await handler.deliver(request) }
    #expect(center.delivered == [request, request, request])
  }

  @Test func sceneStorageIsKeptBesideAppStorage() {
    let environment = ["XDG_CONFIG_HOME": "/config", "APPDATA": "C:\\config"]
    let preferences = AppStorageStore.defaultConfigURL(appName: "app", environment: environment)
    let scenes = AppServices.sceneStorageURL(appName: "app", environment: environment)
    #expect(scenes.lastPathComponent == "scene-state.json")
    #expect(scenes.deletingLastPathComponent() == preferences.deletingLastPathComponent())
  }

  @Test func eachModifierKeyBecomesThePrimitiveOne() {
    let each: [(KeyModifiers, PrimitiveKeyModifiers)] = [
      ([], []), (.shift, .shift), (.control, .control), (.option, .option), (.command, .command),
      ([.shift, .control, .option, .command], [.shift, .control, .option, .command]),
    ]
    for (keys, primitive) in each {
      #expect(AppLauncher.primitiveModifiers(from: keys) == primitive)
    }
  }

  @Test func theLaunchOpensEachSceneButSettings() throws {
    let windows = try launched(ScenesApp())
    #expect(windows.handles.map(\.title) == ["Main", "About", "program", "Name"])
    #expect(windows.handles.map(\.text) == ["main", "about", "number 0", "nobody"])
  }

  @Test func anAppOfSettingsAloneIsRefused() {
    #expect(throws: AppLaunchError.noWindow(app: "SettingsOnlyApp")) {
      try AppLauncher.openWindows(of: SettingsOnlyApp()) { _ in }
    }
  }

  @Test func aWindowGroupOpensAFurtherWindowEachTime() throws {
    let windows = try launched(ScenesApp())
    windows.action(id: "main")
    windows.action(id: "main")
    #expect(windows.handles.map(\.text).suffix(2) == ["main", "main"])
    #expect(windows.handles.count == 6)
  }

  @Test func aWindowAndSettingsHaveOneWindowAtMostUntilItCloses() throws {
    let windows = try launched(ScenesApp())
    windows.action(id: "about")
    #expect(windows.handles.count == 4)
    windows.action(id: "settings")
    windows.action(id: "settings")
    #expect(windows.handles.count == 5)
    #expect(windows.handles.last?.title == "Settings")
    #expect(windows.handles.last?.text == "settings")

    let settings = try #require(windows.handles.last)
    windows.closed(settings)
    #expect(windows.handles.count == 4)
    windows.action(id: "settings")
    #expect(windows.handles.count == 5)
    #expect(windows.handles.last !== settings)
  }

  @Test func aValueOpensOneWindowOfTheGroupOfItsType() throws {
    let windows = try launched(ScenesApp())
    windows.action(id: "number", value: 5)
    windows.action(id: "number", value: 5)
    windows.action(value: 5)
    windows.action(value: "Ada")
    windows.action(id: "number", value: 6)
    #expect(
      windows.handles.map(\.text).dropFirst(4) == ["number 5", "Ada", "number 6"])
    // With no value it is a further window each time.
    windows.action(id: "number")
    windows.action(id: "number")
    #expect(windows.handles.count == 9)
  }

  @Test func anOpenWindowThatNamesNoSceneFailsAndOpensNothing() throws {
    let failures = Failures()
    let windows = try launched(ScenesApp(), failures: failures)
    windows.action(id: "nowhere")
    windows.action(id: "number", value: "five")
    windows.action(value: 1.5)
    #expect(
      failures.all == [
        .noScene(app: "ScenesApp", id: "nowhere", valueType: nil),
        .noScene(app: "ScenesApp", id: "number", valueType: "String"),
        .noScene(app: "ScenesApp", id: nil, valueType: "Double"),
      ])
    #expect(windows.handles.count == 4)
    let opening = "names no scene of ScenesApp; declare in its body"
    #expect(
      failures.all.map(\.description) == [
        "openWindow(id: \"nowhere\") \(opening) a Window or a WindowGroup of that id",
        "openWindow(id: \"number\", value: String) \(opening) a WindowGroup(id: \"number\", for: String.self)",
        "openWindow(value: Double) \(opening) a WindowGroup(for: Double.self)",
      ])
  }

  @Test func aMissingSettingsSceneIsAskedForAsOne() {
    let missing = OpenWindowError.noScene(app: "Plain", id: "settings", valueType: nil)
    #expect(
      missing.description
        == "openWindow(id: \"settings\") names no scene of Plain; declare in its body a Settings scene"
    )
  }

  @Test func aViewOpensAWindowThroughItsEnvironment() throws {
    let later = Later()
    let windows = try launched(OpeningApp(), later: later)
    // `About` is open from the launch, so the view's call opens no second one.
    later.run()
    #expect(windows.handles.map(\.title) == ["Main", "About"])

    windows.closed(try #require(windows.handles.last))
    _ = Shown(
      try #require(resolveWindowScenes(from: OpeningApp()).first), PresentedWindowValue(),
      windows.action)
    #expect(windows.handles.map(\.title) == ["Main"])
    later.run()
    #expect(windows.handles.map(\.title) == ["Main", "About"])
  }
}

private struct Fruit: Identifiable {
  let id: Int
  var name: String
}

@MainActor
private final class Chosen {
  var ids: Set<Int> = []
}

private struct Failed: Error, Equatable {
  var number: Int
}

private struct DataOnlyApp: App {
  var body: some Scene {
    WindowGroup(for: Int.self) { @MainActor binding in
      Text("number \(binding.wrappedValue ?? 0)")
    }
    WindowGroup("Names", for: String.self) { @MainActor binding in
      Text(binding.wrappedValue ?? "nobody")
    }
  }
}

@MainActor
struct AppLauncherWorkTests {
  @Test func aClickRightAfterShiftIsHeldExtendsTheSelectionOfAList() throws {
    let chosen = Chosen()
    let fruits = ["Ada", "Bo", "Cy"].enumerated().map { Fruit(id: $0.offset, name: $0.element) }
    let graph = ViewGraph()
    let surface = graph.addSurface(
      List(fruits, selection: Binding(get: { chosen.ids }, set: { chosen.ids = $0 })) { fruit in
        Text(fruit.name)
      })
    let size = Size(width: 200, height: 200)
    _ = graph.render(surface: surface, in: size)
    func rect(of label: String, in node: AccessibilityNode) -> Rect? {
      node.info.label == label
        ? node.info.bounds : node.children.lazy.compactMap { rect(of: label, in: $0) }.first
    }
    func click(_ label: String) throws {
      let tree = try #require(graph.accessibilityTree(for: surface))
      let bounds = try #require(rect(of: label, in: tree))
      let point = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: .primary, position: point, timestamp: 0))
      _ = graph.sendPointerEvent(
        surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
    }
    try click("Ada")
    _ = graph.render(surface: surface, in: size)
    #expect(chosen.ids == [0])
    // No frame is drawn between the key and the click.
    _ = AppLauncher.setPressedModifiers(.shift, in: graph, surface: surface)
    try click("Cy")
    #expect(chosen.ids == [0, 1, 2])
  }

  @Test func theFirstOpenWindowThatFailsStopsTheAppAndNoLaterWorkRuns() async {
    var stops = 0
    var ran: [Int] = []
    let schedule = OpenWindowSchedule(stop: { stops += 1 })
    let first = schedule.schedule { schedule.fail(Failed(number: 1)) }
    let second = schedule.schedule {
      ran.append(2)
      schedule.fail(Failed(number: 2))
    }
    await first.value
    await second.value
    #expect(ran.isEmpty)
    #expect(stops == 1)
    #expect(schedule.failure as? Failed == Failed(number: 1))
  }

  @Test func workScheduledBeforeTheEndDoesNotRunAfterIt() async {
    var ran = false
    let schedule = OpenWindowSchedule(stop: {})
    let work = schedule.schedule { ran = true }
    schedule.end()
    await work.value
    #expect(!ran)
  }

  @Test func aWindowGroupOfATypeAndNoIDIsOpenedByAValueOfIt() throws {
    let windows = try launched(DataOnlyApp())
    windows.action(value: 7)
    windows.action(value: 7)
    windows.action(value: "Ada")
    #expect(windows.handles.map(\.title) == ["program", "Names", "program", "Names"])
    #expect(windows.handles.map(\.text) == ["number 0", "nobody", "number 7", "Ada"])
  }
}
