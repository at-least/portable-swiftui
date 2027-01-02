import PortableSwiftUI
import Testing

/// What the views and controls of these tests are told by the graph, and what they draw and read.
@MainActor
private final class Log {
  var hover: [String] = []
  var actions: [PointerAction] = []
  /// The phase a `PhaseBar` drew with, at each draw; `nil` where its track gave it none.
  var drawn: [Double?] = []
  /// The value a `PhaseBar` read for its track at each reconcile, before it started or cancelled it.
  var read: [Double?] = []
}

/// A control as wide and tall as it is proposed, which records the pointer actions the graph gives it.
@MainActor
private struct PlainControl: CustomPrimitiveView {
  let log: Log

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    proposal.replacingUnspecifiedDimensions(by: Size(width: 20, height: 20))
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
    AccessibilityInfo(role: .button, label: "Control", value: nil, bounds: frame, actions: [.press])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    log.actions.append(action)
  }
}

/// A view that shows a red square at an offset, hovered by its `.onHover`, or nothing, as its parent chooses.
@MainActor
private struct SquareHolder: View {
  var shows = true
  var offset: Double = 0
  let log: Log

  var body: some View {
    if shows {
      Color.red.frame(width: 50, height: 50).offset(x: offset).onHover {
        log.hover.append("square-\($0)")
      }
    }
  }
}

/// A control that fills its frame with a red of the phase of its own track, which it starts in
/// `reconcileAnimations(in:)` where `runs`, and cancels where not. It records the phase it draws with and the value it
/// reads for its track at each reconcile.
@MainActor
private struct PhaseBar: CustomPrimitiveView {
  static let key = "phase"
  var runs: Bool
  var animation = Animation.linear(duration: 1).repeatForever(autoreverses: false)
  let log: Log

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    proposal.replacingUnspecifiedDimensions(by: Size(width: 100, height: 10))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let phase = interaction.animationValues[AnimationTrackID(Self.key)]
    log.drawn.append(phase)
    return [.fillRect(frame, Color(red: phase ?? 0, green: 0, blue: 0))]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "", value: nil, bounds: frame, actions: [])
  }

  func reconcileAnimations(in context: PrimitiveAnimationContext) {
    log.read.append(context.value(for: Self.key))
    if runs {
      context.start(key: Self.key, from: 0, to: 1, animation: animation)
    } else {
      context.cancel(key: Self.key)
    }
  }
}

/// A view that shows a `PhaseBar` or a `Text`, as its parent chooses.
@MainActor
private struct PhaseBarHolder: View {
  var bar: PhaseBar

  var body: some View {
    if bar.runs {
      bar.frame(width: 100, height: 10)
    } else {
      Text("At rest")
    }
  }
}

@MainActor
private func move(_ graph: ViewGraph, _ surface: SurfaceID, to point: Point, at time: Double = 0) {
  _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: time))
}

@MainActor
struct HoverTests {
  private let canvas = Size(width: 200, height: 200)
  private let center = Point(x: 100, y: 100)

  @Test func `onHover tells a view when the pointer comes over it and when it leaves it`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onHover { log.hover.append("\($0)") })
    _ = graph.render(surface: surface, in: canvas)
    // The view is centered in the surface, at 75...125 on both axes.
    move(graph, surface, to: Point(x: 10, y: 10))
    #expect(log.hover == [])
    move(graph, surface, to: center)
    #expect(log.hover == ["true"])
    move(graph, surface, to: Point(x: 120, y: 124))
    #expect(log.hover == ["true"])
    move(graph, surface, to: Point(x: 125, y: 100))
    #expect(log.hover == ["true", "false"])
    move(graph, surface, to: center)
    #expect(log.hover == ["true", "false", "true"])
    // A press and a release count as moves: a press elsewhere leaves the view, and one over it enters it again.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: 10, y: 10), timestamp: 1))
    #expect(log.hover == ["true", "false", "true", "false"])
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: Point(x: 10, y: 10), timestamp: 1.1))
    #expect(log.hover.count == 4)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: center, timestamp: 2))
    #expect(log.hover.last == "true")
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .secondary, position: center, timestamp: 2.1))
    #expect(log.hover.count == 5)
  }

  @Test
  func
    `onHover sees the pointer over a control and over a view with onTapGesture, which take the press`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        PlainControl(log: log).frame(width: 50, height: 50).onHover {
          log.hover.append("control-\($0)")
        }
        Color.red.frame(width: 50, height: 50).onTapGesture { log.hover.append("tap") }
          .onHover { log.hover.append("around-tap-\($0)") }
        // The other order: the hover view is inside the one taking the tap.
        Color.green.frame(width: 50, height: 50).onHover { log.hover.append("under-tap-\($0)") }
          .onTapGesture { log.hover.append("tap") }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: surface, in: canvas)
    // The rows are 50 points tall, the stack from 25 to 175 down: the control at 25...75, the red view at 75...125 and
    // the green at 125...175.
    move(graph, surface, to: Point(x: 100, y: 50))
    #expect(log.hover == ["control-true"])
    // The control takes the press as before, and the hover stays.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: 100, y: 50), timestamp: 1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: Point(x: 100, y: 50), timestamp: 1.1))
    #expect(log.actions.count == 4)
    #expect(log.hover == ["control-true"])
    // Into the red view: the control is left, the tap view is entered, and a tap there runs its action.
    move(graph, surface, to: Point(x: 100, y: 100))
    #expect(log.hover == ["control-true", "control-false", "around-tap-true"])
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: 100, y: 100), timestamp: 2))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: Point(x: 100, y: 100), timestamp: 2.1))
    #expect(log.hover.last == "tap")
    // Into the green view, where the hover view is inside the tap view: hovered all the same, and tapped.
    move(graph, surface, to: Point(x: 100, y: 150))
    #expect(log.hover.suffix(2) == ["around-tap-false", "under-tap-true"])
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: 100, y: 150), timestamp: 3))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: Point(x: 100, y: 150), timestamp: 3.1))
    #expect(log.hover.last == "tap")
    move(graph, surface, to: Point(x: 100, y: 190))
    #expect(log.hover.last == "under-tap-false")
  }

  @Test
  func
    `nested onHover views each report the pointer over their own view, the outermost first in and last out`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100).onHover { log.hover.append("outer-\($0)") }
        Color.red.frame(width: 40, height: 40).onHover { log.hover.append("inner-\($0)") }
      }
      .frame(width: 200, height: 200)
      .onHover { log.hover.append("around-\($0)") })
    _ = graph.render(surface: surface, in: canvas)
    // The green square is at 50...150, the red at 80...120, the one around everything at 0...200.
    move(graph, surface, to: Point(x: 10, y: 10))
    #expect(log.hover == ["around-true"])
    move(graph, surface, to: Point(x: 60, y: 100))
    #expect(log.hover == ["around-true", "outer-true"])
    move(graph, surface, to: center)
    #expect(log.hover == ["around-true", "outer-true", "inner-true"])
    move(graph, surface, to: Point(x: 149, y: 100))
    #expect(log.hover == ["around-true", "outer-true", "inner-true", "inner-false"])
    move(graph, surface, to: Point(x: 190, y: 100))
    #expect(log.hover == ["around-true", "outer-true", "inner-true", "inner-false", "outer-false"])
    move(graph, surface, to: Point(x: 250, y: 100))
    #expect(
      log.hover == [
        "around-true", "outer-true", "inner-true", "inner-false", "outer-false", "around-false",
      ])
  }

  @Test
  func `leaving the surface, cancelling the pointer and taking the view away each tell it false`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(SquareHolder(log: log))
    _ = graph.render(surface: surface, in: canvas)
    move(graph, surface, to: center)
    #expect(log.hover == ["square-true"])
    _ = graph.sendPointerEvent(surface: surface, .leave)
    #expect(log.hover == ["square-true", "square-false"])
    // A press held, then cancelled, as the window loses the pointer: the view is left.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center, timestamp: 1))
    #expect(log.hover == ["square-true", "square-false", "square-true"])
    _ = graph.sendPointerEvent(surface: surface, .cancel)
    #expect(log.hover == ["square-true", "square-false", "square-true", "square-false"])
    // Unmounted while hovered: told at once, by the update that takes it away.
    move(graph, surface, to: center)
    #expect(log.hover.last == "square-true")
    graph.updateSurface(surface, with: SquareHolder(shows: false, log: log))
    #expect(log.hover.last == "square-false")
    // Moved from under the pointer by an update: told by the layout that moves it.
    graph.updateSurface(surface, with: SquareHolder(log: log))
    _ = graph.render(surface: surface, in: canvas)
    move(graph, surface, to: center)
    #expect(log.hover.last == "square-true")
    graph.updateSurface(surface, with: SquareHolder(offset: 200, log: log))
    _ = graph.render(surface: surface, in: canvas)
    #expect(log.hover.last == "square-false")
    // Back under the pointer: not told until the pointer moves, as a view newly come is not.
    graph.updateSurface(surface, with: SquareHolder(log: log))
    _ = graph.render(surface: surface, in: canvas)
    #expect(log.hover.last == "square-false")
    move(graph, surface, to: Point(x: 100, y: 101))
    #expect(log.hover.last == "square-true")
  }

  @Test func `a disabled view and the part of a view that a clip takes off are not hovered`() {
    let log = Log()
    let graph = ViewGraph()
    let disabled = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onHover { log.hover.append("disabled-\($0)") }
        .disabled(true))
    _ = graph.render(surface: disabled, in: canvas)
    move(graph, disabled, to: center)
    #expect(log.hover == [])

    // The blue view is laid out at 70...130 across, drawn 30 points to the right of that, and clipped to where it is
    // laid out, so that it is seen at 100...130.
    let clipped = graph.addSurface(
      Color.blue.frame(width: 60, height: 100)
        .onHover { log.hover.append("clipped-\($0)") }
        .offset(x: 30)
        .clipShape(Rectangle()))
    _ = graph.render(surface: clipped, in: canvas)
    move(graph, clipped, to: Point(x: 145, y: 100))
    #expect(log.hover == [])
    move(graph, clipped, to: Point(x: 115, y: 100))
    #expect(log.hover == ["clipped-true"])
    move(graph, clipped, to: Point(x: 145, y: 100))
    #expect(log.hover == ["clipped-true", "clipped-false"])
  }

  @Test func `onHover adds no accessibility node`() throws {
    let graph = ViewGraph()
    let labelled = graph.addSurface(
      Color.red.frame(width: 20, height: 20).accessibilityLabel("Square").onHover { _ in })
    _ = graph.render(surface: labelled, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: labelled))
    #expect(tree.children.map(\.info.label) == ["Square"])
    #expect(tree.children.map(\.info.bounds) == [Rect(x: 90, y: 90, width: 20, height: 20)])
    #expect(tree.children.flatMap(\.children).isEmpty)

    let bare = graph.addSurface(Color.red.frame(width: 20, height: 20).onHover { _ in })
    _ = graph.render(surface: bare, in: canvas)
    #expect(try #require(graph.accessibilityTree(for: bare)).children.isEmpty)
  }
}

@MainActor struct RepeatAnimationTests {
  @Test
  func `repeatCount plays the animation forward and backward in each repeat with autoreverses`() {
    let pingPong = Animation.linear(duration: 1).repeatCount(2, autoreverses: true)
    // Four legs of a second: 0 -> 1 -> 0 -> 1 -> 0, then at the target once the repeat is over.
    #expect(pingPong.evaluate(elapsed: 0) == AnimationEvaluation(progress: 0, isFinished: false))
    #expect(pingPong.evaluate(elapsed: 0.25).progress == 0.25)
    #expect(pingPong.evaluate(elapsed: 0.75).progress == 0.75)
    #expect(pingPong.evaluate(elapsed: 1).progress == 1)
    #expect(pingPong.evaluate(elapsed: 1.25).progress == 0.75)
    #expect(pingPong.evaluate(elapsed: 1.75).progress == 0.25)
    #expect(pingPong.evaluate(elapsed: 2).progress == 0)
    #expect(pingPong.evaluate(elapsed: 2.25).progress == 0.25)
    #expect(pingPong.evaluate(elapsed: 3.75).progress == 0.25)
    #expect(pingPong.evaluate(elapsed: 3.999).isFinished == false)
    #expect(pingPong.evaluate(elapsed: 4) == AnimationEvaluation(progress: 1, isFinished: true))
    #expect(pingPong.evaluate(elapsed: 40) == AnimationEvaluation(progress: 1, isFinished: true))

    // A backward leg plays the animation backward in time, not its progress mirrored: an ease-in goes up slowly and
    // comes down slowly.
    let easeIn = Animation.easeIn(duration: 1)
    let eased = easeIn.repeatCount(1, autoreverses: true)
    #expect(eased.evaluate(elapsed: 1.25).progress == easeIn.evaluate(elapsed: 0.75).progress)
    #expect(eased.evaluate(elapsed: 1.25).progress != 1 - easeIn.evaluate(elapsed: 0.25).progress)
    #expect(eased.evaluate(elapsed: 2).isFinished)
  }

  @Test
  func
    `repeatCount plays the animation forward from its start in each repeat without autoreverses`()
  {
    let sawtooth = Animation.linear(duration: 1).repeatCount(2, autoreverses: false)
    #expect(sawtooth.evaluate(elapsed: 0.25).progress == 0.25)
    #expect(sawtooth.evaluate(elapsed: 0.75).progress == 0.75)
    // The second leg starts over at the boundary, and the repeat ends at the target.
    #expect(sawtooth.evaluate(elapsed: 1).progress == 0)
    #expect(sawtooth.evaluate(elapsed: 1.25).progress == 0.25)
    #expect(sawtooth.evaluate(elapsed: 1.75).progress == 0.75)
    #expect(sawtooth.evaluate(elapsed: 1.999).isFinished == false)
    #expect(sawtooth.evaluate(elapsed: 2) == AnimationEvaluation(progress: 1, isFinished: true))
  }

  @Test func `a repeatCount of 0 or less is over at once, at the target`() {
    for count in [0, -2] {
      let none = Animation.linear(duration: 1).repeatCount(count, autoreverses: true)
      #expect(none.evaluate(elapsed: 0) == AnimationEvaluation(progress: 1, isFinished: true))
      #expect(none.evaluate(elapsed: 0.5) == AnimationEvaluation(progress: 1, isFinished: true))
    }
  }

  @Test
  func
    `repeatForever cycles through its legs without ending, backward in each other leg with autoreverses`()
  {
    let pingPong = Animation.linear(duration: 1).repeatForever(autoreverses: true)
    for period in 0..<5 {
      let start = Double(period * 2)
      #expect(pingPong.evaluate(elapsed: start + 0.25).progress == 0.25)
      #expect(pingPong.evaluate(elapsed: start + 0.75).progress == 0.75)
      #expect(pingPong.evaluate(elapsed: start + 1.25).progress == 0.75)
      #expect(pingPong.evaluate(elapsed: start + 1.75).progress == 0.25)
    }
    #expect(
      pingPong.evaluate(elapsed: 1_000.5) == AnimationEvaluation(progress: 0.5, isFinished: false))

    let sawtooth = Animation.linear(duration: 1).repeatForever(autoreverses: false)
    for leg in 0..<6 {
      #expect(sawtooth.evaluate(elapsed: Double(leg) + 0.25).progress == 0.25)
      #expect(sawtooth.evaluate(elapsed: Double(leg) + 0.75).progress == 0.75)
    }
    #expect(
      sawtooth.evaluate(elapsed: 1_000) == AnimationEvaluation(progress: 0, isFinished: false))
  }

  @Test
  func
    `a repeat takes a delay and a speed as parts of each leg, and an animation that settles at once settles`()
  {
    let delayed = Animation.linear(duration: 1).delay(0.5).repeatForever(autoreverses: false)
    // Each leg is the delay and the second: the value waits, goes to the target, and starts over.
    #expect(delayed.evaluate(elapsed: 0.25).progress == 0)
    #expect(delayed.evaluate(elapsed: 1.25).progress == 0.75)
    #expect(delayed.evaluate(elapsed: 1.5).progress == 0)
    #expect(delayed.evaluate(elapsed: 2.25).progress == 0.25)

    let sped = Animation.linear(duration: 1).speed(2).repeatCount(1, autoreverses: false)
    #expect(sped.evaluate(elapsed: 0.25).progress == 0.5)
    #expect(sped.evaluate(elapsed: 0.5) == AnimationEvaluation(progress: 1, isFinished: true))

    // A delay that never ends, or a speed of 0, settles at once inside a repeat as outside one.
    #expect(
      Animation.linear(duration: 1).delay(.infinity).repeatForever().evaluate(elapsed: 0)
        == AnimationEvaluation(progress: 1, isFinished: true))
    #expect(
      Animation.linear(duration: 1).speed(0).repeatForever().evaluate(elapsed: 0)
        == AnimationEvaluation(progress: 1, isFinished: true))
  }

  @Test
  func
    `a repeating track keeps a ticker animating until it is cancelled, and a counted one ends at its target`()
  {
    var ticker = AnimationTicker()
    let track = AnimationTrackID("sweep")
    ticker.start(
      id: track, from: 0, to: 10,
      animation: .linear(duration: 1).repeatForever(autoreverses: false), at: 0)
    for second in [0.5, 1.5, 2.5, 3.5, 100.25] {
      #expect(ticker.tick(at: second)[track] == (second == 100.25 ? 2.5 : 5))
      #expect(ticker.isAnimating)
    }
    ticker.cancel(id: track)
    #expect(!ticker.isAnimating)

    ticker.start(
      id: track, from: 0, to: 10,
      animation: .linear(duration: 1).repeatCount(2, autoreverses: true), at: 0)
    #expect(ticker.tick(at: 1.5)[track] == 5)
    #expect(ticker.tick(at: 3.5)[track] == 5)
    #expect(ticker.tick(at: 4)[track] == 10)
    #expect(!ticker.isAnimating)
    #expect(ticker.tick(at: 4.5).isEmpty)

    // A count of 0 starts no track.
    ticker.start(id: track, from: 0, to: 10, animation: .linear(duration: 1).repeatCount(0), at: 5)
    #expect(!ticker.isAnimating)
  }

  @Test func `a surface keeps animating a repeating track until the surface is gone`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(EmptyView())
    graph.startAnimation(
      surface: surface, id: AnimationTrackID("pulse"), from: 0, to: 1,
      animation: .linear(duration: 1).repeatForever(), at: 0)
    for second in [1.5, 3.5, 100.5] {
      #expect(graph.tickAnimations(surface: surface, at: second))
      #expect(graph.hasActiveAnimations(for: surface))
    }
    graph.removeSurface(surface)
    #expect(!graph.hasActiveAnimations(for: surface))
  }
}

@MainActor struct PrimitiveAnimationTests {
  @Test
  func
    `a CustomPrimitiveView drives a repeating track by reconcileAnimations, which goes on across reconciles`()
  {
    let log = Log()
    let graph = ViewGraph()
    let canvas = Size(width: 200, height: 20)
    let surface = graph.addSurface(PhaseBar(runs: true, log: log).frame(width: 100, height: 10))
    // Mounted: the track is started, read as absent before, and drawn at its start value; the surface animates.
    #expect(log.read == [nil])
    #expect(graph.hasActiveAnimations(for: surface))
    _ = graph.render(surface: surface, in: canvas)
    #expect(log.drawn == [0])

    // The track starts at the first tick, as any track does, and goes on from there.
    #expect(graph.tickAnimations(surface: surface, at: 0))
    #expect(graph.tickAnimations(surface: surface, at: 0.25))
    _ = graph.drawOps(for: surface)
    #expect(log.drawn.last == 0.25)
    #expect(graph.tickAnimations(surface: surface, at: 1.25))
    _ = graph.drawOps(for: surface)
    #expect(log.drawn.last == 0.25)

    // Reconciled again with the same track: it goes on from where it is, and is not started over.
    graph.updateSurface(surface, with: PhaseBar(runs: true, log: log).frame(width: 100, height: 10))
    #expect(log.read == [nil, 0.25])
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(graph.tickAnimations(surface: surface, at: 1.5))
    _ = graph.drawOps(for: surface)
    #expect(log.drawn.last == 0.5)

    // Told to stop: the track is cancelled, its value is gone, and nothing ticks.
    graph.updateSurface(
      surface, with: PhaseBar(runs: false, log: log).frame(width: 100, height: 10))
    #expect(log.read.last == 0.5)
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 2))
    _ = graph.drawOps(for: surface)
    #expect(log.drawn.last == .some(nil))
  }

  @Test
  func
    `a track a CustomPrimitiveView starts ends with its node, and a counted one ends at its target`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(PhaseBarHolder(bar: PhaseBar(runs: true, log: log)))
    #expect(graph.hasActiveAnimations(for: surface))

    // Another animation for the track starts it over. A counted animation ends by itself, at its target, and the value
    // stays there to be read.
    graph.updateSurface(
      surface,
      with: PhaseBarHolder(
        bar: PhaseBar(
          runs: true, animation: .linear(duration: 1).repeatCount(2, autoreverses: false), log: log)
      ))
    #expect(log.read.last == 0)
    #expect(graph.tickAnimations(surface: surface, at: 0))
    #expect(graph.tickAnimations(surface: surface, at: 1.5))
    _ = graph.drawOps(for: surface)
    #expect(log.drawn.last == 0.5)
    #expect(graph.tickAnimations(surface: surface, at: 2))
    _ = graph.drawOps(for: surface)
    #expect(log.drawn.last == 1)
    #expect(!graph.hasActiveAnimations(for: surface))

    // Reconciled again, it reads the target its last track ended at; the repeating one it starts runs.
    graph.updateSurface(surface, with: PhaseBarHolder(bar: PhaseBar(runs: true, log: log)))
    #expect(log.read.last == 1)
    #expect(graph.hasActiveAnimations(for: surface))
    // Unmounted while its track runs: the track ends with the node, and the surface is at rest.
    graph.updateSurface(surface, with: PhaseBarHolder(bar: PhaseBar(runs: false, log: log)))
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 3))
  }
}
