import Observation
import Testing

@testable import PortableSwiftUI

private let canvas = Size(width: 200, height: 200)
private let center = Point(x: 100, y: 100)

@MainActor
private final class EventLog {
  var events: [String] = []
  /// The surface a view of a test replaces from a callback of its own.
  var surface: SurfaceID?
}

@MainActor
@Observable
private final class Model {
  var shows = true
  var width = 20.0
}

@MainActor
private struct ModelView<Content: View>: View {
  let model: Model
  @ViewBuilder let content: @MainActor (Model) -> Content

  var body: some View { content(model) }
}

/// A control that runs `onDown` when a pointer button goes down on it.
@MainActor
private struct PressControl: CustomPrimitiveView {
  let onDown: @MainActor () -> Void

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 40, height: 40)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .blue)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .button, label: "Press", value: nil, bounds: frame, actions: [.press])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .pressed = action { onDown() }
  }
}

@MainActor
private struct Bar: View, Animatable {
  var width: Double

  var animatableData: Double {
    get { width }
    set { width = newValue }
  }

  var body: some View { Color.red.frame(width: width, height: 10) }
}

@MainActor
private func nodes(under node: Node) -> [Node] {
  [node] + node.children.flatMap(nodes)
}

private func texts(in ops: [DrawOp]) -> [String] {
  ops.compactMap { if case .text(let string, _, _, _) = $0 { string } else { nil } }
}

@MainActor
struct ReviewFixCoreTests {
  // MARK: - Hover and secondary click on unmounted views

  @Test func `a view a press takes away is told it is no longer hovered, and nothing after`() throws
  {
    let log = EventLog()
    let graph = ViewGraph()
    log.surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50)
        .onTapGesture { log.surface.map { graph.updateSurface($0, with: Text("gone")) } }
        .onHover { log.events.append("hover-\($0)") })
    let surface = try #require(log.surface)
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: center, timestamp: 0.1))
    #expect(log.events == ["hover-true", "hover-false"])
  }

  @Test func `a view a press takes away takes no secondary click`() throws {
    let log = EventLog()
    let graph = ViewGraph()
    log.surface = graph.addSurface(
      PressControl(onDown: { log.surface.map { graph.updateSurface($0, with: Text("gone")) } })
        .onSecondaryClick { _ in log.events.append("secondary") })
    let surface = try #require(log.surface)
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: center, timestamp: 0))
    #expect(log.events == [])
  }

  @Test func `a view an exited hover callback takes away is not told it is hovered`() {
    let log = EventLog()
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ModelView(model: model) { model in
        HStack(spacing: 0) {
          Color.red.frame(width: 50, height: 50).onHover {
            log.events.append("a-\($0)")
            if !$0 {
              model.shows = false
              graph.update()
            }
          }
          if model.shows {
            Color.blue.frame(width: 50, height: 50).onHover { log.events.append("b-\($0)") }
          }
        }
      })
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 75, y: 100), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 125, y: 100), timestamp: 0.1))
    #expect(log.events == ["a-true", "a-false"])
  }

  @Test
  func `a view an exited hover callback takes away with a transition is not told it is hovered`() {
    let log = EventLog()
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ModelView(model: model) { model in
        HStack(spacing: 0) {
          Color.red.frame(width: 50, height: 50).onHover {
            log.events.append("a-\($0)")
            if !$0 {
              withAnimation(.linear(duration: 1)) { model.shows = false }
              graph.update()
            }
          }
          if model.shows {
            Color.blue.frame(width: 50, height: 50).onHover { log.events.append("b-\($0)") }
              .transition(.opacity)
          }
        }
      })
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 75, y: 100), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 125, y: 100), timestamp: 0.1))
    #expect(log.events == ["a-true", "a-false"])
  }

  @Test func `a view an inner view's exit callback takes away is told it is no longer hovered`() {
    let log = EventLog()
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ModelView(model: model) { model in
        ZStack {
          Color.white
          if model.shows {
            ZStack {
              Color.red.frame(width: 20, height: 20).onHover {
                log.events.append("inner-\($0)")
                if !$0 {
                  model.shows = false
                  graph.update()
                }
              }
            }
            .frame(width: 60, height: 60)
            .onHover { log.events.append("outer-\($0)") }
          }
        }
      })
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.sendPointerEvent(surface: surface, .move(position: center, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: 5, y: 5), timestamp: 0.1))
    #expect(log.events == ["outer-true", "inner-true", "inner-false", "outer-false"])
  }

  // MARK: - Presentation order

  @Test func `what a sheet presents is above the sheet and below the presentations after it`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.white
        .sheet(isPresented: .constant(true)) {
          Text("First").popover(isPresented: .constant(true)) { Text("Buried") }
        }
        .sheet(isPresented: .constant(true)) { Text("Second") })
    let drawn = texts(in: graph.render(surface: surface, in: Size(width: 600, height: 600)))
    #expect(drawn == ["First", "Buried", "Second"])
  }

  // MARK: - Animation durations

  @Test func `a negative delay shortens the duration by what it starts into the animation`() {
    #expect(Animation.linear(duration: 1).delay(-0.25).duration == 0.75)
    #expect(Animation.linear(duration: 1).delay(-2).duration == 0)
    let repeated = Animation.linear(duration: 1).delay(-2).repeatForever()
    #expect(repeated.evaluate(elapsed: 0.5) == AnimationEvaluation(progress: 1, isFinished: true))
    let startedIn = Animation.linear(duration: 1).delay(-0.25).repeatForever(autoreverses: false)
    #expect(startedIn.evaluate(elapsed: 0).progress == 0.25)
  }

  @Test func `a delay before a curve of negative duration is all the time it takes`() {
    let delayed = Animation.linear(duration: -5).delay(2)
    #expect(delayed.duration == 2)
    #expect(!delayed.repeatCount(1).evaluate(elapsed: 1).isFinished)
    #expect(!delayed.repeatForever().evaluate(elapsed: 1).isFinished)
  }

  @Test func `a repeat of a repeat that never ends runs as that one does`() {
    let forever = Animation.linear(duration: 1).repeatForever(autoreverses: false)
    let half = AnimationEvaluation(progress: 0.5, isFinished: false)
    #expect(forever.repeatCount(2).evaluate(elapsed: 0.5) == half)
    #expect(forever.repeatForever().evaluate(elapsed: 0.5) == half)
    #expect(forever.repeatForever().evaluate(elapsed: 7.5) == half)
  }

  @Test func `a time that is not finite settles an animation, and negative infinity is before it`()
  {
    let forever = Animation.linear(duration: 1).repeatForever()
    let settled = AnimationEvaluation(progress: 1, isFinished: true)
    #expect(forever.evaluate(elapsed: .infinity) == settled)
    #expect(forever.evaluate(elapsed: .nan) == settled)
    #expect(Animation.spring().evaluate(elapsed: .nan) == settled)
    #expect(
      forever.evaluate(elapsed: -.infinity) == AnimationEvaluation(progress: 0, isFinished: false))
  }

  // MARK: - Transitions

  @Test func `a bouncing removal never scales a view past nothing`() {
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ModelView(model: model) { model in
        if model.shows {
          Color.red.frame(width: 50, height: 50)
            .transition(.scale.animation(.bouncy(duration: 1)))
        }
      })
    _ = graph.render(surface: surface, in: canvas)
    model.shows = false
    var scales: [Double] = []
    var drawnWhileLeaving = 0
    for step in 0...200 {
      let ops = graph.render(surface: surface, in: canvas)
      if !ops.isEmpty { drawnWhileLeaving += 1 }
      for case .scale(let x, let y) in ops { scales += [x, y] }
      graph.tickAnimations(surface: surface, at: Double(step) * 0.02)
    }
    #expect(drawnWhileLeaving > 5)
    #expect(!scales.isEmpty)
    #expect(scales.allSatisfy { $0 >= 0 }, "\(scales.filter { $0 < 0 })")
  }

  // MARK: - Animatable and Image

  @Test(arguments: [
    Animation.linear(duration: 0), Animation.linear.repeatCount(0), Animation.linear.speed(0),
  ])
  func `an animation over at once leaves no animatable view to update again`(animation: Animation) {
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(ModelView(model: model) { Bar(width: $0.width) })
    _ = graph.render(surface: surface, in: canvas)
    withAnimation(animation) { model.width = 80 }
    #expect(!graph.update().isEmpty)
    #expect(graph.update().isEmpty)
  }

  @Test func `a node reconciled after a step of its animatable data is no longer only moved`()
    throws
  {
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(ModelView(model: model) { Bar(width: $0.width) })
    _ = graph.render(surface: surface, in: canvas)
    withAnimation(.linear(duration: 1)) { model.width = 80 }
    _ = graph.render(surface: surface, in: canvas)
    graph.tickAnimations(surface: surface, at: 0)
    graph.tickAnimations(surface: surface, at: 0.5)
    _ = graph.render(surface: surface, in: canvas)
    let root = try #require(graph.surfaces[surface]?.rootNode)
    let stale = nodes(under: root).filter(\.hasOnlyMoved)
    #expect(stale.isEmpty)
  }

  @Test(arguments: [-10.0, Double.infinity, Double.nan])
  func `a symbol in a font of no finite positive size takes no room`(size: Double) throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(Image(systemName: "star").font(.system(size: size)))
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let bounds = try #require(tree.children.first).info.bounds
    #expect(bounds.width == 0)
    #expect(bounds.height == 0)
  }
}
