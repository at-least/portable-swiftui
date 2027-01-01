import CoreGraphics
import Foundation
import PortableSwiftUI
import SwiftUI
import Testing

private struct CGFloatModifiers: View {
  var body: some View {
    VStack(spacing: CGFloat(6)) {
      Text("One")
        .font(Font.system(size: CGFloat(14)))
        .frame(width: CGFloat(100), height: CGFloat(20))
      Text("Two").frame(width: 50, height: 20)
    }
    .padding(CGFloat(8))
    .accessibilityRole(.group)
    .accessibilityLabel("stack")
  }
}

private struct TwoWindowApp: App {
  var body: some Scene {
    WindowGroup("Main") { Text("main root") }
      .defaultSize(CGSize(width: 900, height: 500))
    WindowGroup { Text("second root") }
  }
}

/// Two windows with a control on the app's own state, which a control reads as it draws, in no `body`.
private struct SharedToggleApp: App {
  @State private var isOn = false

  var body: some Scene {
    WindowGroup("First") { Toggle("Shared", isOn: $isOn) }
    WindowGroup("Second") { Toggle("Shared", isOn: $isOn) }
  }
}

private struct NoWindowApp: App {
  var body: some Scene { EmptyScene() }
}

private struct OpenRefused: Error {}

@MainActor
private func bounds(of label: String, in node: AccessibilityNode) -> PortableSwiftUI.Rect? {
  if node.info.label == label { return node.info.bounds }
  return node.children.lazy.compactMap { bounds(of: label, in: $0) }.first
}

@MainActor
struct SwiftUIModuleTests {
  @Test func aCGFloatIsTakenWhereverAModifierTakesADouble() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(CGFloatModifiers())
    _ = graph.render(surface: surface, in: Size(width: 400, height: 300))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let one = try #require(bounds(of: "One", in: tree))
    let two = try #require(bounds(of: "Two", in: tree))
    let stack = try #require(bounds(of: "stack", in: tree))
    // 8 of padding at each side of 100, and two frames of 20 with 6 between.
    #expect(stack.size == Size(width: 116, height: 62))
    #expect(two.y + two.height / 2 - (one.y + one.height / 2) == 26)
    #expect(Font.system(size: CGFloat(14)).size == 14)
  }

  @Test func geometryConvertsBothWays() {
    let (point, size) = (CGPoint(x: 1.5, y: -2), CGSize(width: 3, height: 4.25))
    let rect = CGRect(x: 5, y: 6, width: 7, height: 8)
    #expect(Point(point) == Point(x: 1.5, y: -2))
    #expect(Size(size) == Size(width: 3, height: 4.25))
    #expect(Rect(rect) == Rect(x: 5, y: 6, width: 7, height: 8))
    #expect(CGPoint(Point(point)) == point)
    #expect(CGSize(Size(size)) == size)
    #expect(CGRect(Rect(rect)) == rect)
    // Foundation's `width` of a rectangle is never negative, its size may be.
    #expect(Rect(CGRect(x: 5, y: 6, width: -7, height: 8)).width == -7)
  }

  @Test func theLauncherOpensEachWindowInOrderAndMountsItsRoot() throws {
    var opened: [(title: String, size: Size, root: String?)] = []
    try AppLauncher.openWindows(of: TwoWindowApp()) { window in
      let graph = ViewGraph()
      let surface = graph.addSurface(window.makeView())
      let tree = try #require(graph.accessibilityTree(for: surface))
      let label = tree.info.label.isEmpty ? tree.children.first?.info.label : tree.info.label
      opened.append((window.title, window.defaultSize, label))
    }
    // A window without a title of its own has the program's name.
    #expect(opened.map(\.title) == ["Main", ProcessInfo.processInfo.processName])
    #expect(
      opened.map(\.size) == [Size(width: 900, height: 500), Size(width: 800, height: 600)])
    #expect(opened.map(\.root) == ["main root", "second root"])
  }

  @Test func aControlOnTheAppsStateIsRedrawnInEachWindow() throws {
    var graphs: [(graph: ViewGraph, surface: SurfaceID)] = []
    try AppLauncher.openWindows(of: SharedToggleApp()) { window in
      let graph = ViewGraph()
      let root = window.makeView()
      graphs.append((graph, graph.addSurface(root)))
    }
    func drawn() -> [[DrawOp]] {
      graphs.map { $0.render(surface: $1, in: Size(width: 200, height: 60)) }
    }
    let off = drawn()
    #expect(graphs[0].graph.sendKey(surface: graphs[0].surface, .tab))
    #expect(graphs[0].graph.sendKey(surface: graphs[0].surface, .space))
    for (graph, surface) in graphs { #expect(graph.update() == [surface]) }
    #expect(drawn()[1] != off[1])
  }

  @Test func aDefaultSizeWrittenByItsInitializerAloneIsACGSize() {
    let (width, height): (Double, Double) = (300, 200)
    let scene = WindowGroup("Sized") { Text("sized") }
      .defaultSize(.init(width: width, height: height))
    #expect(
      resolveWindowScenes(from: scene).map(\.defaultSize) == [Size(width: 300, height: 200)])
  }

  @Test func theLauncherStopsAtTheFirstWindowThatCannotOpen() {
    var attempts = 0
    #expect(throws: OpenRefused.self) {
      try AppLauncher.openWindows(of: TwoWindowApp()) { _ in
        attempts += 1
        throw OpenRefused()
      }
    }
    #expect(attempts == 1)
  }

  @Test func anAppOfNoWindowIsRefused() {
    #expect(throws: AppLaunchError.noWindow(app: "NoWindowApp")) {
      try AppLauncher.openWindows(of: NoWindowApp()) { _ in }
    }
  }
}
