import PortableSwiftUI
import PortableSwiftUIPlatform
import SwiftUI
import Testing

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

@MainActor
struct SwiftUIAppTests {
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
    #expect(
      failures.all.first?.description
        == "openWindow(id: \"nowhere\") names no scene of ScenesApp; declare in its body a Window, WindowGroup or "
        + "Settings of that id")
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
