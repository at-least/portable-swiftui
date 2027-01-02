import Observation
import PortableSwiftUI
import Testing

/// What the views of a test were told.
@MainActor
private final class Log<Value> {
  var values: [Value] = []
}

@Observable
@MainActor
private final class GeometryModel {
  var height = 20.0
  var unrelated = 0
  var items = [1, 2]
}

/// A block of a fixed size, as wide as proposed where it has no width.
@MainActor
private struct Box: CustomPrimitiveView {
  var width: Double? = nil
  var height: Double = 10

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: width ?? proposal.width ?? 10, height: height)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .blue)]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "box", value: "", bounds: frame, actions: [])
  }
}

private struct NumbersKey: PreferenceKey {
  static var defaultValue: [Int] { [] }
  static func reduce(value: inout [Int], nextValue: () -> [Int]) {
    value += nextValue()
  }
}

private func filledRects(_ ops: [DrawOp]) -> [Rect] {
  ops.compactMap {
    if case .fillRect(let rect, _) = $0 { rect } else { nil }
  }
}

private let surfaceSize = Size(width: 100, height: 100)

/// A reader 40 by 30 points under a block of 10, both in the space `panel`, under a block of `model.height`.
@MainActor
private struct PanelScene: View {
  let model: GeometryModel
  let proxies: Log<GeometryProxy>

  var body: some View {
    VStack(spacing: 0) {
      Box(width: 40, height: model.height)
      VStack(spacing: 0) {
        Box(width: 40, height: 10)
        GeometryReader { proxy in
          let _ = proxies.values.append(proxy)
          Box(width: 5, height: 5)
        }
        .frame(width: 40, height: 30)
      }
      .coordinateSpace(name: "panel")
    }
  }
}

@Suite
@MainActor
struct GeometryReaderTests {
  @Test
  func
    `a GeometryReader fills its space and builds its content from its size at the top leading corner`()
  {
    let proxies = Log<GeometryProxy>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      GeometryReader { proxy in
        let _ = proxies.values.append(proxy)
        Box(width: proxy.size.width / 2, height: 5)
      })
    #expect(proxies.values.isEmpty)

    let ops = graph.render(surface: surface, in: Size(width: 120, height: 80))
    #expect(proxies.values.map(\.size) == [Size(width: 120, height: 80)])
    #expect(proxies.values.map(\.safeAreaInsets) == [.zero])
    #expect(filledRects(ops) == [Rect(x: 0, y: 0, width: 60, height: 5)])
    #expect(graph.lastLayoutPassCount == 2)

    let resized = graph.render(surface: surface, in: Size(width: 60, height: 40))
    #expect(proxies.values.last?.size == Size(width: 60, height: 40))
    #expect(filledRects(resized) == [Rect(x: 0, y: 0, width: 30, height: 5)])
  }

  @Test func `a proxy gives the frame in the local, global and named spaces`() throws {
    let model = GeometryModel()
    let proxies = Log<GeometryProxy>()
    let graph = ViewGraph()
    let surface = graph.addSurface(PanelScene(model: model, proxies: proxies))
    _ = graph.render(surface: surface, in: surfaceSize)

    let proxy = try #require(proxies.values.last)
    #expect(proxy.frame(in: .local) == Rect(x: 0, y: 0, width: 40, height: 30))
    #expect(proxy.frame(in: .global) == Rect(x: 30, y: 50, width: 40, height: 30))
    #expect(proxy.frame(in: .named("panel")) == Rect(x: 0, y: 10, width: 40, height: 30))
    #expect(proxy.frame(in: .named("nowhere")) == proxy.frame(in: .global))

    model.height = 40
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(proxies.values.last?.frame(in: .global) == Rect(x: 30, y: 60, width: 40, height: 30))
  }

  @Test func `an axis proposed no size takes 10 points`() {
    let proxies = Log<GeometryProxy>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollView {
        GeometryReader { proxy in
          let _ = proxies.values.append(proxy)
          Box()
        }
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(proxies.values.last?.size == Size(width: 100, height: 10))
  }

  @Test func `a tree that observes no geometry is laid out in one pass`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(Box())
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.lastLayoutPassCount == 1)
  }

  @Test func `a GeometryReader past the pass bound gets its content at the next layout`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(NestedReaders(depth: ViewGraph.maxLayoutPasses + 1))
    #expect(filledRects(graph.render(surface: surface, in: surfaceSize)).isEmpty)
    #expect(filledRects(graph.render(surface: surface, in: surfaceSize)).count == 1)
  }

  @Test func `the nearest of two spaces of one name is the one a frame is in`() {
    let proxies = Log<GeometryProxy>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Box(width: 40, height: 20)
        VStack(spacing: 0) {
          Box(width: 40, height: 10)
          GeometryReader { proxy in
            let _ = proxies.values.append(proxy)
            Box()
          }
          .frame(width: 40, height: 30)
        }
        .coordinateSpace(name: "space")
      }
      .coordinateSpace(name: "space"))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(proxies.values.last?.frame(in: .named("space")).y == 10)
  }

  @Test func `several views of a GeometryReader lie over each other at its top leading corner`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      GeometryReader { _ in
        Box(width: 10)
        Box(width: 20)
      })
    let rects = filledRects(graph.render(surface: surface, in: surfaceSize))
    #expect(
      rects == [Rect(x: 0, y: 0, width: 10, height: 10), Rect(x: 0, y: 0, width: 20, height: 10)])
  }

  @Test func `onGeometryChange tells the new value at the first layout and at each change of it`() {
    let model = GeometryModel()
    let heights = Log<Double>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      OneArgumentScene(model: model, heights: heights))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(heights.values == [20])

    model.unrelated += 1
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(heights.values == [20])

    model.height = 35
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(heights.values == [20, 35])
  }

  @Test func `onGeometryChange with two arguments tells the old and the new value`() {
    let model = GeometryModel()
    let changes = Log<[Double]>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TwoArgumentScene(model: model, changes: changes))
    _ = graph.render(surface: surface, in: surfaceSize)
    model.height = 35
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(changes.values == [[20, 20], [20, 35]])
  }

  @Test func `a change of what the transform reads beside the proxy is told`() {
    let model = GeometryModel()
    let values = Log<Int>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Box().onGeometryChange(for: Int.self) { _ in
        model.unrelated
      } action: {
        values.values.append($0)
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    model.unrelated = 3
    _ = graph.render(surface: surface, in: surfaceSize)
    model.unrelated = 5
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(values.values == [0, 3, 5])
  }

  @Test func `an action that changes the geometry it reads stops at the pass bound`() {
    let model = GeometryModel()
    let heights = Log<Double>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      OneArgumentScene(model: model, heights: heights, grows: true))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.lastLayoutPassCount == ViewGraph.maxLayoutPasses)
    #expect(heights.values.count == ViewGraph.maxLayoutPasses)

    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(heights.values.count == 2 * ViewGraph.maxLayoutPasses)
  }
}

/// `depth` GeometryReaders, each in the one before, around a block.
@MainActor
private struct NestedReaders: View {
  let depth: Int

  var body: some View {
    if depth == 0 {
      Box()
    } else {
      GeometryReader { _ in AnyView(NestedReaders(depth: depth - 1)) }
    }
  }
}

@MainActor
private struct OneArgumentScene: View {
  let model: GeometryModel
  let heights: Log<Double>
  var grows = false

  var body: some View {
    let _ = model.unrelated
    Box(width: 40, height: model.height)
      .onGeometryChange(for: Double.self) { proxy in
        proxy.size.height
      } action: { height in
        heights.values.append(height)
        if grows { model.height = height + 1 }
      }
  }
}

@MainActor
private struct TwoArgumentScene: View {
  let model: GeometryModel
  let changes: Log<[Double]>

  var body: some View {
    Box(width: 40, height: model.height)
      .onGeometryChange(for: Double.self) { proxy in
        proxy.size.height
      } action: { oldValue, newValue in
        changes.values.append([oldValue, newValue])
      }
  }
}

@MainActor
private struct NumbersScene: View {
  let model: GeometryModel
  let delivered: Log<[Int]>

  var body: some View {
    let _ = model.unrelated
    VStack {
      Box().preference(key: NumbersKey.self, value: [0])
      Box()
      VStack {
        ForEach(model.items, id: \.self) { item in
          Box().preference(key: NumbersKey.self, value: [item])
        }
      }
      Box().preference(key: NumbersKey.self, value: [9])
    }
    .onPreferenceChange(NumbersKey.self) { delivered.values.append($0) }
  }
}

/// A reader 40 by 30 points under a block of 10 in the space `panel`, which `scale` draws at that scale.
@MainActor
private struct ScaledPanelScene: View {
  let scale: Double
  let proxies: Log<GeometryProxy>

  var body: some View {
    VStack(spacing: 0) {
      Box(width: 40, height: 10)
      GeometryReader { proxy in
        let _ = proxies.values.append(proxy)
        Box(width: 5, height: 5)
      }
      .frame(width: 40, height: 30)
    }
    .coordinateSpace(name: "panel")
    .scaleEffect(scale)
  }
}

@Suite
@MainActor
struct NamedCoordinateSpaceTests {
  @Test(arguments: [2.0, 0.5, -1.0])
  func `a frame in a named space is in its points, whatever scales the space`(scale: Double) {
    let proxies = Log<GeometryProxy>()
    let graph = ViewGraph()
    let surface = graph.addSurface(ScaledPanelScene(scale: scale, proxies: proxies))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(
      proxies.values.last?.frame(in: .named("panel")) == Rect(x: 0, y: 10, width: 40, height: 30))
  }

  @Test func `a sheet's content does not see the named spaces of the view that presents it`() throws
  {
    let proxies = Log<GeometryProxy>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Box()
        .sheet(isPresented: .constant(true)) {
          GeometryReader { proxy in
            let _ = proxies.values.append(proxy)
            Box()
          }
          .frame(width: 40, height: 30)
        }
        .coordinateSpace(name: "behind"))
    _ = graph.render(surface: surface, in: surfaceSize)
    let proxy = try #require(proxies.values.last)
    #expect(proxy.frame(in: .named("behind")) == proxy.frame(in: .global))
  }

  @Test(arguments: [2.0, -1.0])
  func `a point in a named space under a scale is in the space's own points`(scale: Double) {
    let tapped = Log<Point>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Box(width: 40, height: 10)
        Box(width: 40, height: 30)
          .onTapGesture(count: 1, coordinateSpace: .named("panel")) { tapped.values.append($0) }
      }
      .coordinateSpace(name: "panel")
      .scaleEffect(scale))
    _ = graph.render(surface: surface, in: surfaceSize)
    // The panel is 40 by 40, its point (20, 20) at the surface's middle; the click is on its point (10, 35).
    let click = Point(x: 50 - 10 * scale, y: 50 + 15 * scale)
    #expect(graph.sendPointerClick(surface: surface, at: click))
    #expect(tapped.values == [Point(x: 10, y: 35)])
  }
}

@Suite
@MainActor
struct PreferenceTests {
  @Test func `preferences reduce bottom up in the order of the views and are told only on change`()
  {
    let model = GeometryModel()
    let delivered = Log<[Int]>()
    let graph = ViewGraph()
    let surface = graph.addSurface(NumbersScene(model: model, delivered: delivered))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(delivered.values == [[0, 1, 2, 9]])

    model.unrelated += 1
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(delivered.values == [[0, 1, 2, 9]])

    model.items = [2, 1, 3]
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(delivered.values == [[0, 1, 2, 9], [0, 2, 1, 3, 9]])
  }

  @Test
  func `a preference set around views takes the place of theirs, and none set gives the default`() {
    let replaced = Log<[Int]>()
    let unset = Log<[Int]>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        VStack {
          Box().preference(key: NumbersKey.self, value: [1])
        }
        .preference(key: NumbersKey.self, value: [7])
        .onPreferenceChange(NumbersKey.self) { replaced.values.append($0) }
        Box().onPreferenceChange(NumbersKey.self) { unset.values.append($0) }
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(replaced.values == [[7]])
    #expect(unset.values == [[]])
  }

  @Test func `a preference of a sheet's content stays in the sheet`() {
    let delivered = Log<[Int]>()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Box()
        .sheet(isPresented: Binding(get: { true }, set: { _ in })) {
          Box().preference(key: NumbersKey.self, value: [1])
        }
        .onPreferenceChange(NumbersKey.self) { delivered.values.append($0) })
    _ = graph.render(surface: surface, in: surfaceSize)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(delivered.values == [[]])
  }

  @Test func `an action that writes the same preference again is told once`() {
    let model = GeometryModel()
    let delivered = Log<[Int]>()
    let graph = ViewGraph()
    let surface = graph.addSurface(FeedbackScene(model: model, delivered: delivered))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(delivered.values == [[20]])
    #expect(graph.lastLayoutPassCount == 2)
  }
}

/// A view whose preference action writes the state the preference comes from.
@MainActor
private struct FeedbackScene: View {
  let model: GeometryModel
  let delivered: Log<[Int]>

  var body: some View {
    let _ = model.unrelated
    Box()
      .preference(key: NumbersKey.self, value: [Int(model.height)])
      .onPreferenceChange(NumbersKey.self) { numbers in
        delivered.values.append(numbers)
        model.unrelated += 1
      }
  }
}
