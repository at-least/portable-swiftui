import Foundation
import PortableSwiftUI
import Testing

@testable import PortableSwiftUIComponents

// MARK: - Helpers

private let size = Size(width: 240, height: 100)

/// Mounts `view` alone at the top of a surface and returns the graph, the surface and the first frame's commands.
@MainActor
private func mount(_ view: some View) -> (graph: ViewGraph, surface: SurfaceID, ops: [DrawOp]) {
  let graph = ViewGraph()
  let surface = graph.addSurface(
    view.frame(width: size.width, height: size.height, alignment: .top))
  let ops = graph.render(surface: surface, in: size)
  return (graph, surface, ops)
}

@MainActor
private func elements(_ graph: ViewGraph, _ surface: SurfaceID) -> [AccessibilityInfo] {
  @MainActor func all(_ node: AccessibilityNode) -> [AccessibilityInfo] {
    [node.info] + node.children.flatMap { all($0) }
  }
  return graph.accessibilityTree(for: surface).map(all) ?? []
}

@MainActor
private func click(_ graph: ViewGraph, _ surface: SurfaceID, in rect: Rect) {
  let point = Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: 0))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
}

private struct Blur: Equatable {
  var rect: Rect
  var sigma: Double
  var tint: Color
}

private func blurs(in ops: [DrawOp]) -> [Blur] {
  ops.compactMap { op in
    guard case .backdropBlur(let rect, _, let sigma, let tint) = op else { return nil }
    return Blur(rect: rect, sigma: sigma, tint: tint)
  }
}

private func textColors(of string: String, in ops: [DrawOp]) -> [Color] {
  ops.compactMap { op in
    guard case .text(let text, let style, _, _) = op, text == string else { return nil }
    return style.color
  }
}

@MainActor
private func withTemporaryDirectory(_ body: @MainActor (URL) throws -> Void) throws {
  let files = FileManager.default
  let directory = files.temporaryDirectory.appending(path: UUID().uuidString)
  try files.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do {
      try files.removeItem(at: directory)
    } catch {
      print("\(directory.path) was left behind: \(error)")
    }
  }
  try body(directory)
}

// MARK: - Material

private let thicknesses: [Material] = [
  .ultraThinMaterial, .thinMaterial, .regularMaterial, .thickMaterial, .ultraThickMaterial,
]

@MainActor
struct Wave5BMaterialTests {
  @Test func `the six materials differ, and each spelling names the same one`() {
    #expect(Set(thicknesses + [.bar]).count == 6)
    func style<S: ShapeStyle>(_ style: S) -> S { style }
    let short: [Material] = [
      style(.ultraThin), style(.thin), style(.regular), style(.thick), style(.ultraThick),
    ]
    let long: [Material] = [
      style(.ultraThinMaterial), style(.thinMaterial), style(.regularMaterial),
      style(.thickMaterial), style(.ultraThickMaterial),
    ]
    #expect(short == thicknesses)
    #expect(long == thicknesses)
    #expect(style(.bar) == Material.bar)
    #expect([Material.ultraThin, .thin, .regular, .thick, .ultraThick] == thicknesses)
  }

  @Test(arguments: [SequoiaTheme.light, SequoiaTheme.dark])
  func `a material resolves to its tint, more opaque the thicker it is`(theme: SequoiaTheme) {
    var environment = EnvironmentValues()
    environment.sequoiaTheme = theme
    let colors = thicknesses.map { $0.resolveColor(in: environment) }
    #expect(colors == thicknesses.map { $0.blur(in: theme).tint })
    let alphas = colors.map(\.alpha)
    #expect(zip(alphas, alphas.dropFirst()).allSatisfy { $0 < $1 }, "\(alphas)")
    let surface = SequoiaMaterialSurface()
    #expect(
      Material.bar.resolveColor(in: environment) == surface.style(for: .hud, theme: theme).tint)
    #expect(Material.bar.blur(in: theme).sigma == surface.style(for: .hud, theme: theme).sigma)
  }

  @Test func `a material's tint is darker in Dark than in Light`() {
    for material in thicknesses + [.bar] {
      let light = material.blur(in: .light).tint
      let dark = material.blur(in: .dark).tint
      #expect(dark.red < light.red)
    }
  }

  @Test(arguments: [SequoiaTheme.light, SequoiaTheme.dark])
  func `background of a material blurs what is behind the view's frame`(theme: SequoiaTheme) throws
  {
    let mounted = mount(
      Color.clear.frame(width: 60, height: 40).background(.regularMaterial)
        .environment(\.sequoiaTheme, theme))
    let blur = try #require(blurs(in: mounted.ops).first)
    #expect(blurs(in: mounted.ops).count == 1)
    #expect(blur.rect.size == Size(width: 60, height: 40))
    #expect(blur.sigma == Material.regular.blur(in: theme).sigma)
    #expect(blur.tint == Material.regular.blur(in: theme).tint)
    #expect(mounted.ops.contains(.clip(blur.rect)))
    // The material is nothing to a screen reader.
    #expect(!elements(mounted.graph, mounted.surface).contains { $0.role == .group })
  }

  @Test func `background of a material in a shape clips the blur to the shape`() throws {
    let shape = RoundedRectangle(cornerRadius: 8)
    let mounted = mount(
      Color.clear.frame(width: 60, height: 40).background(.thinMaterial, in: shape))
    let blur = try #require(blurs(in: mounted.ops).first)
    #expect(blur.tint == Material.thin.blur(in: .light).tint)
    let clip = try #require(mounted.ops.firstIndex(of: shape.clipDrawOp(in: blur.rect)))
    let drawn = try #require(
      mounted.ops.firstIndex(
        of: .backdropBlur(blur.rect, cornerRadius: 0, sigma: blur.sigma, tint: blur.tint)))
    #expect(mounted.ops[clip - 1] == .save)
    #expect(drawn == clip + 1)
    #expect(mounted.ops[drawn + 1] == .restore)
  }

  @Test func `a press on a material goes to the view it is the background of`() {
    var taps = 0
    let tapped = mount(
      Color.clear.frame(width: 60, height: 40).background(.regular).onTapGesture { taps += 1 })
    click(tapped.graph, tapped.surface, in: Rect(x: 90, y: 0, width: 60, height: 40))
    #expect(taps == 1)
    var presses = 0
    let pressed = mount(
      Button {
        presses += 1
      } label: {
        Color.clear.frame(width: 60, height: 40).background(.thin)
      })
    let blurred = blurs(in: pressed.ops).map(\.rect)
    #expect(blurred.count == 1)
    for rect in blurred {
      click(pressed.graph, pressed.surface, in: rect)
    }
    #expect(presses == 1)
  }

  @Test func `a material as a foreground style is its tint and blurs nothing`() {
    let mounted = mount(Text("Ink").foregroundStyle(.regularMaterial))
    #expect(textColors(of: "Ink", in: mounted.ops) == [Material.regular.blur(in: .light).tint])
    #expect(blurs(in: mounted.ops).isEmpty)
  }
}

// MARK: - SceneStorage

/// A view reading one value of each type, drawn into its accessibility value, its `Binding`s handed out.
private struct SceneView: View {
  @SceneStorage("flag") private var flag = false
  @SceneStorage("count") private var count = 0
  @SceneStorage("ratio") private var ratio = 0.5
  @SceneStorage("name") private var name = "none"
  @SceneStorage("optionalFlag") private var optionalFlag: Bool?
  @SceneStorage("optionalCount") private var optionalCount: Int?
  @SceneStorage("optionalRatio") private var optionalRatio: Double?
  @SceneStorage("optionalName") private var optionalName: String?
  let onBindings: @MainActor (SceneBindings) -> Void

  var body: some View {
    onBindings(
      SceneBindings(
        flag: $flag, count: $count, ratio: $ratio, name: $name, optionalFlag: $optionalFlag,
        optionalCount: $optionalCount, optionalRatio: $optionalRatio, optionalName: $optionalName))
    let optionals = [
      optionalFlag.map { "\($0)" }, optionalCount.map { "\($0)" }, optionalRatio.map { "\($0)" },
      optionalName,
    ].map { $0 ?? "-" }.joined(separator: " ")
    return EmptyView()
      .accessibilityRole(.staticText)
      .accessibilityLabel("scene")
      .accessibilityValue("\(flag) \(count) \(ratio) \(name) \(optionals)")
  }
}

private struct SceneBindings {
  var flag: Binding<Bool>
  var count: Binding<Int>
  var ratio: Binding<Double>
  var name: Binding<String>
  var optionalFlag: Binding<Bool?>
  var optionalCount: Binding<Int?>
  var optionalRatio: Binding<Double?>
  var optionalName: Binding<String?>
}

private let untouched = "false 0 0.5 none - - - -"

@MainActor
private func mountScene(_ store: SceneStorageStore, id: String) throws -> (
  graph: ViewGraph, surface: SurfaceID, bindings: SceneBindings
) {
  var bindings: SceneBindings?
  let mounted = mount(
    SceneView { bindings = $0 }
      .environment(\.sceneStorageStore, store)
      .environment(\.sceneID, id))
  return (mounted.graph, mounted.surface, try #require(bindings))
}

@MainActor
private func value(_ graph: ViewGraph, _ surface: SurfaceID) -> String? {
  elements(graph, surface).first { $0.label == "scene" }?.value
}

@MainActor
struct Wave5BSceneStorageTests {
  @Test func `SceneStorage writes each type through its Binding and the view is rebuilt`() throws {
    let store = SceneStorageStore()
    let scene = try mountScene(store, id: "a")
    #expect(value(scene.graph, scene.surface) == untouched)

    scene.bindings.flag.wrappedValue = true
    scene.bindings.count.wrappedValue = 3
    scene.bindings.ratio.wrappedValue = 2
    scene.bindings.name.wrappedValue = "Ann"
    scene.bindings.optionalFlag.wrappedValue = false
    scene.bindings.optionalCount.wrappedValue = 4
    scene.bindings.optionalRatio.wrappedValue = 1.5
    scene.bindings.optionalName.wrappedValue = "Bo"
    #expect(scene.graph.update() == [scene.surface])
    #expect(value(scene.graph, scene.surface) == "true 3 2.0 Ann false 4 1.5 Bo")
    #expect(store.bool(forKey: "flag", inScene: "a") == true)
    #expect(store.int(forKey: "count", inScene: "a") == 3)
    #expect(store.double(forKey: "ratio", inScene: "a") == 2)
    #expect(store.string(forKey: "name", inScene: "a") == "Ann")

    scene.bindings.optionalFlag.wrappedValue = nil
    scene.bindings.optionalCount.wrappedValue = nil
    scene.bindings.optionalRatio.wrappedValue = nil
    scene.bindings.optionalName.wrappedValue = nil
    #expect(scene.graph.update() == [scene.surface])
    #expect(value(scene.graph, scene.surface) == "true 3 2.0 Ann - - - -")
    #expect(store.keys(inScene: "a") == ["count", "flag", "name", "ratio"])

    // A write of the store itself rebuilds the view too.
    try store.set(9, forKey: "count", inScene: "a")
    #expect(scene.graph.update() == [scene.surface])
    #expect(value(scene.graph, scene.surface) == "true 9 2.0 Ann - - - -")
  }

  @Test func `two scenes of one store keep their own values of one key`() throws {
    let store = SceneStorageStore()
    let a = try mountScene(store, id: "a")
    let b = try mountScene(store, id: "b")
    a.bindings.count.wrappedValue = 1
    b.graph.update()
    #expect(value(b.graph, b.surface) == untouched)
    b.bindings.count.wrappedValue = 2
    a.graph.update()
    #expect(a.bindings.count.wrappedValue == 1)
    #expect(b.bindings.count.wrappedValue == 2)
    #expect(store.sceneIDs == ["a", "b"])

    try store.removeScene("a")
    #expect(store.sceneIDs == ["b"])
    #expect(store.int(forKey: "count", inScene: "b") == 2)
    try store.removeValue(forKey: "count", inScene: "b")
    #expect(store.sceneIDs.isEmpty)
  }

  @Test func `the environment's defaults are one store in memory and the scene default`() {
    let environment = EnvironmentValues()
    #expect(environment.sceneID == "default")
    #expect(environment.sceneStorageStore === EnvironmentValues().sceneStorageStore)
    #expect(environment.sceneStorageStore.fileURL == nil)
  }

  @Test func `a store of a file holds for the next one what was written`() throws {
    try withTemporaryDirectory { directory in
      let url = directory.appending(path: "made/scenes.json")
      let store = try SceneStorageStore(fileURL: url)
      try store.set(true, forKey: "flag", inScene: "a")
      try store.set(7, forKey: "count", inScene: "a")
      try store.set(2.0, forKey: "ratio", inScene: "b")
      try store.set("Ann", forKey: "name", inScene: "b")

      let next = try SceneStorageStore(fileURL: url)
      #expect(next.sceneIDs == ["a", "b"])
      #expect(next.bool(forKey: "flag", inScene: "a") == true)
      #expect(next.int(forKey: "count", inScene: "a") == 7)
      #expect(next.double(forKey: "ratio", inScene: "b") == 2)
      #expect(next.string(forKey: "name", inScene: "b") == "Ann")
    }
  }

  @Test(arguments: [Double.nan, .infinity, -.infinity])
  func `a Double that is not finite is refused`(number: Double) throws {
    let store = SceneStorageStore()
    try store.set(1.0, forKey: "ratio", inScene: "a")
    #expect(throws: SceneStorageStoreError.valueNotJSON(key: "ratio")) {
      try store.set(number, forKey: "ratio", inScene: "a")
    }
    #expect(store.double(forKey: "ratio", inScene: "a") == 1)
  }

  @Test func `a new key over maxEntries, counted over all scenes, changes nothing`() throws {
    try withTemporaryDirectory { directory in
      let url = directory.appending(path: "scenes.json")
      let store = try SceneStorageStore(fileURL: url, maxEntries: 2)
      try store.set(1, forKey: "one", inScene: "a")
      try store.set(2, forKey: "two", inScene: "b")
      let before = try Data(contentsOf: url)
      for number in 0..<1000 {
        #expect(throws: SceneStorageStoreError.entryLimitExceeded(limit: 2)) {
          try store.set(number, forKey: "more\(number)", inScene: "scene\(number)")
        }
      }
      #expect(store.sceneIDs == ["a", "b"])
      #expect(try Data(contentsOf: url) == before)
      // A key already held is written.
      try store.set(3, forKey: "one", inScene: "a")
      #expect(store.int(forKey: "one", inScene: "a") == 3)
    }
  }

  @Test func `a value over maxFileBytes changes nothing`() throws {
    try withTemporaryDirectory { directory in
      let url = directory.appending(path: "scenes.json")
      let store = try SceneStorageStore(fileURL: url, maxFileBytes: 100)
      try store.set("short", forKey: "name", inScene: "a")
      let before = try Data(contentsOf: url)
      #expect {
        try store.set(String(repeating: "x", count: 1_000_000), forKey: "name", inScene: "a")
      } throws: { error in
        guard case .fileTooLarge(_, let limit) = error as? SceneStorageStoreError else {
          return false
        }
        return limit == 100
      }
      #expect(store.string(forKey: "name", inScene: "a") == "short")
      #expect(try Data(contentsOf: url) == before)
    }
  }

  @Test func `a write that cannot be saved changes nothing`() throws {
    try withTemporaryDirectory { directory in
      let file = directory.appending(path: "file")
      try Data().write(to: file)
      let store = try SceneStorageStore(fileURL: file.appending(path: "scenes.json"))
      #expect {
        try store.set(1, forKey: "count", inScene: "a")
      } throws: { error in
        guard case .saveFailed = error as? SceneStorageStoreError else { return false }
        return true
      }
      #expect(store.sceneIDs.isEmpty)
    }
  }

  @Test func `a refused write through a Binding leaves the value`() throws {
    let scene = try mountScene(SceneStorageStore(), id: "a")
    scene.bindings.ratio.wrappedValue = .nan
    #expect(scene.bindings.ratio.wrappedValue == 0.5)
  }

  @Test(
    .enabled(if: FileManager.default.fileExists(atPath: "/usr/bin/env"), "the mode is a POSIX one"))
  func `a write keeps the permissions of the file it replaces`() throws {
    try withTemporaryDirectory { directory in
      let files = FileManager.default
      let url = directory.appending(path: "scenes.json")
      try Data("{}".utf8).write(to: url)
      try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
      try SceneStorageStore(fileURL: url).set(1, forKey: "count", inScene: "a")
      let mode = try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
      #expect(mode == 0o640)
    }
  }

  @Test func `a store of a symbolic link writes its target and the link stays`() throws {
    try withTemporaryDirectory { directory in
      let files = FileManager.default
      let link = directory.appending(path: "link.json")
      try files.createSymbolicLink(atPath: link.path, withDestinationPath: "made/real.json")
      let real = directory.appending(path: "made/real.json")
      for number in 1...2 {
        // The link dangles at the first write and has its target at the second.
        try SceneStorageStore(fileURL: link).set(number, forKey: "count", inScene: "a")
        #expect(try files.destinationOfSymbolicLink(atPath: link.path) == "made/real.json")
        #expect(try SceneStorageStore(fileURL: real).int(forKey: "count", inScene: "a") == number)
      }
    }
  }

  @Test func `the size limit of a file holds through a symbolic link`() throws {
    try withTemporaryDirectory { directory in
      let real = directory.appending(path: "real.json")
      try Data(repeating: 0x20, count: 200).write(to: real)
      let link = directory.appending(path: "link.json")
      try FileManager.default.createSymbolicLink(
        atPath: link.path, withDestinationPath: "real.json")
      let error = try #require(throws: SceneStorageStoreError.self) {
        try SceneStorageStore(fileURL: link, maxFileBytes: 100)
      }
      #expect(error.description.contains("200 bytes, over the limit of 100"))
    }
  }

  @Test func `a whole Double set again after a reload writes nothing`() throws {
    try withTemporaryDirectory { directory in
      let url = directory.appending(path: "scenes.json")
      let written = Data(#"{"a":{"n":2}}"#.utf8)
      try written.write(to: url)
      try SceneStorageStore(fileURL: url).set(2.0, forKey: "n", inScene: "a")
      #expect(try Data(contentsOf: url) == written)
    }
  }

  @Test func `a file over a limit or of no store is refused`() throws {
    try withTemporaryDirectory { directory in
      @MainActor func refused(_ text: String, maxEntries: Int = 1024, maxFileBytes: Int = 1_048_576)
        throws
        -> String
      {
        let url = directory.appending(path: "\(UUID().uuidString).json")
        try Data(text.utf8).write(to: url)
        do {
          _ = try SceneStorageStore(
            fileURL: url, maxEntries: maxEntries, maxFileBytes: maxFileBytes)
        } catch SceneStorageStoreError.loadFailed(_, let reason) {
          return reason
        }
        return "loaded"
      }
      let large = "{\"a\":{\"name\":\"\(String(repeating: "x", count: 1_000_000))\"}}"
      let tooLarge = try refused(large, maxFileBytes: 100)
      #expect(tooLarge.contains("over the limit of 100"))
      let tooMany = try refused("{\"a\":{\"x\":1},\"b\":{\"y\":2}}", maxEntries: 1)
      #expect(tooMany.contains("2 entries, over the limit of 1"))
      let flat = try refused("{\"name\":\"flat\"}")
      #expect(flat.contains("not read as a JSON object of scenes"))
    }
  }
}

// MARK: - Link

private func docsURL() throws -> URL {
  try #require(URL(string: "https://example.com/docs?a=1&b=2"))
}

@MainActor
private final class Opened {
  var urls: [URL] = []
  var system: [URL] = []
  var environments: [[String: String]] = []
  var outcomes: [Bool] = []

  /// An action whose handler answers `result`, and whose system opens nothing but keeps the URL.
  func action(_ result: OpenURLAction.Result) -> OpenURLAction {
    OpenURLAction(
      handler: { url in
        self.urls.append(url)
        return result
      },
      system: { url, environment, completion in
        self.system.append(url)
        self.environments.append(environment)
        completion(true)
      })
  }
}

@MainActor
struct Wave5BLinkTests {
  @Test func `a titled link is a link in the accent color that opens its destination`() throws {
    let docs = try docsURL()
    let opened = Opened()
    let mounted = mount(
      Link("Docs", destination: docs).environment(\.openURL, opened.action(.handled)))
    let link = try #require(
      elements(mounted.graph, mounted.surface).first { $0.label == "Docs" })
    #expect(link.role == .button)
    #expect(link.traits.contains(.isLink))
    #expect(link.hint == docs.absoluteString)
    #expect(textColors(of: "Docs", in: mounted.ops) == [SequoiaTheme.light.colors.accent])
    click(mounted.graph, mounted.surface, in: link.bounds)
    #expect(opened.urls == [docs])
    #expect(opened.system.isEmpty)
  }

  @Test func `a link of any label opens its destination, its label in the accent color`() throws {
    let docs = try docsURL()
    let opened = Opened()
    let mounted = mount(
      Link(destination: docs) {
        HStack {
          Text("Read")
          Text("more")
        }
      }
      .environment(\.openURL, opened.action(.handled)))
    let accent = SequoiaTheme.light.colors.accent
    #expect(textColors(of: "Read", in: mounted.ops) == [accent])
    #expect(textColors(of: "more", in: mounted.ops) == [accent])
    // One element under the window: the button, named by its label.
    let found = elements(mounted.graph, mounted.surface).dropFirst()
    let button = try #require(found.first)
    #expect(found.count == 1)
    #expect(button.role == .button)
    #expect(button.label == "Read, more")
    #expect(button.traits.contains(.isLink))
    #expect(button.hint == docs.absoluteString)
    #expect(button.actions == [.press, .focus])
    click(mounted.graph, mounted.surface, in: button.bounds)
    #expect(opened.urls == [docs])
  }

  @Test func `a disabled link is dimmed and opens nothing`() throws {
    let docs = try docsURL()
    let opened = Opened()
    let mounted = mount(
      Link(destination: docs) { HStack { Text("Read") } }
        .disabled(true)
        .environment(\.openURL, opened.action(.handled)))
    #expect(textColors(of: "Read", in: mounted.ops) == [SequoiaTheme.light.colors.labelDisabled])
    let button = try #require(elements(mounted.graph, mounted.surface).dropFirst().first)
    #expect(button.actions.isEmpty)
    click(mounted.graph, mounted.surface, in: button.bounds)
    #expect(opened.urls.isEmpty)
  }

  @Test func `the handler's result says whether the system opens the URL and what is reported`()
    throws
  {
    let docs = try docsURL()
    let opened = Opened()
    for result in [OpenURLAction.Result.handled, .discarded, .systemAction] {
      opened.action(result)(docs) { opened.outcomes.append($0) }
    }
    #expect(opened.urls == [docs, docs, docs])
    #expect(opened.system == [docs])
    #expect(opened.outcomes == [true, false, true])
    opened.action(.systemAction)(docs)
    #expect(opened.system == [docs, docs])
  }

  @Test func `an action of an app's own is given the system's environment of the window`() throws {
    let docs = try docsURL()
    let opened = Opened()
    var values = EnvironmentValues()
    values.openURL = opened.action(.systemAction)
    values.openURL(docs)
    values.openURLSystemEnvironment = ["SystemRoot": "C:\\Windows"]
    values.openURL(docs)
    #expect(opened.environments == [[:], ["SystemRoot": "C:\\Windows"]])
  }

  @Test(arguments: [
    "https://example.com", "HTTP://example.com/a%20b?q=1&r=%7C", "mailto:someone@example.com",
  ])
  func `the system is given web and mail URLs`(text: String) throws {
    let url = try #require(URL(string: text))
    #expect(SystemURLOpener.refusal(of: url) == nil)
    #expect(
      SystemURLOpener.command(for: url, environment: ["SystemRoot": "C:\\Windows"])?.arguments.last
        == url.absoluteString)
  }

  @Test(arguments: [
    "javascript:alert(1)", "file:///etc/passwd", "ftp://example.com", "example.com", "https:",
    "https://example.com/%0Aa", "mailto:a@example.com?subject=%7f", "https://example.com/\u{7}",
    "https://example.com/%C2%85", "https://example.com/\u{9F}",
  ])
  func `the system is given no other URL`(text: String) throws {
    let url = try #require(URL(string: text))
    // Required, so that a URL let through is never given to a program here.
    try #require(SystemURLOpener.refusal(of: url) != nil)
    // The refusal comes before any program is started, and is told at once.
    var outcome: Bool?
    SystemURLOpener().open(url, environment: [:]) { outcome = $0 }
    #expect(outcome == false)
  }

  @Test func `a program that cannot be started is told as not opened`() {
    var outcome: Bool?
    let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    SystemURLOpener().run(missing, arguments: []) { outcome = $0 }
    #expect(outcome == false)
  }

  @Test(
    .enabled(
      if: FileManager.default.isExecutableFile(atPath: "/usr/bin/env"),
      "runs true, false and sleep by /usr/bin/env, which Windows has none of"))
  func `the exit status is told, and a program over the limit is refused`() async {
    #expect(SystemURLOpener().limit == 8)
    let opener = SystemURLOpener(limit: 1)
    let env = URL(filePath: "/usr/bin/env")
    for (program, expected) in [("true", true), ("false", false)] {
      let opened = await withCheckedContinuation { continuation in
        opener.run(env, arguments: [program]) { continuation.resume(returning: $0) }
      }
      #expect(opened == expected)
    }
    var second: Bool?
    let first = await withCheckedContinuation { continuation in
      opener.run(env, arguments: ["sleep", "0.2"]) { continuation.resume(returning: $0) }
      opener.run(env, arguments: ["true"]) { second = $0 }
    }
    #expect(second == false)
    #expect(first)
  }
}

@MainActor
struct Wave5BLinkRedirectTests {
  @Test func `systemAction of a URL has the system open that one in the place of the one called`()
    throws
  {
    let called = try #require(URL(string: "https://example.com/called"))
    let other = try #require(URL(string: "https://example.org/other"))
    var opened: [URL] = []
    var completed: [Bool] = []
    let action = OpenURLAction(
      handler: { _ in .systemAction(other) },
      system: { url, _, completion in
        opened.append(url)
        completion(true)
      })
    action(called) { completed.append($0) }
    #expect(opened == [other])
    #expect(completed == [true])
    #expect(OpenURLAction.Result.systemAction(other) != .systemAction)
    #expect(OpenURLAction.Result.systemAction(other) == .systemAction(other))
  }
}
