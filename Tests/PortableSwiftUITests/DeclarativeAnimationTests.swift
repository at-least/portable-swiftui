import Observation
import PortableSwiftUI
import Testing

private let canvas = Size(width: 200, height: 200)
private let oneSecond = Animation.linear(duration: 1)

@MainActor
@Observable
private final class MotionModel {
  var opacity = 0.0
  var x = 0.0
  var scale = 1.0
  var trigger = 0
  var shows = true
  var count = 0
}

/// Red as a view: `Color.opacity(_:)` is a color of its own, not the modifier of every view.
@MainActor
private struct RedView: View {
  var body: some View { Color.red }
}

/// A view that hands its own `@State` out, for a test to change it as a control's action would.
@MainActor
private struct StateOpacityView: View {
  @State private var opacity = 0.0
  let expose: @MainActor (Binding<Double>) -> Void

  var body: some View {
    RedView().opacity(opacity).onAppear { expose($opacity) }
  }
}

/// A view that hands two values of its own `@State` out, an opacity and an offset, for a test to change under two
/// transactions in one turn.
@MainActor
private struct StateMotionView: View {
  @State private var opacity = 0.0
  @State private var x = 0.0
  let expose: @MainActor (Binding<Double>, Binding<Double>) -> Void

  var body: some View {
    RedView().opacity(opacity).offset(x: x).onAppear { expose($opacity, $x) }
  }
}

/// A model of a list and a panel, as an app's is: a change to one reaches the views that read it alone.
@MainActor
@Observable
private final class ListModel {
  var items = ["One", "Two"]
  var panelOpen = false
}

/// A row of `ListModel`, which reads its item in `body` as a view of a list does, and counts the times it is asked
/// for its `body`.
@MainActor
private struct RowView: View {
  let model: ListModel
  let index: Int
  let onBody: @MainActor () -> Void

  var body: some View {
    onBody()
    let title = model.items.indices.contains(index) ? model.items[index] : "missing"
    return Text(title)
  }
}

@MainActor
private struct ModelView<Model, Content: View>: View {
  let model: Model
  @ViewBuilder let content: @MainActor (Model) -> Content

  var body: some View { content(model) }
}

/// Equal to every other of its model, so that an update of the view around it passes it over.
@MainActor
private struct AlikeView: View, @MainActor Equatable {
  let model: MotionModel

  var body: some View { ModelView(model: model) { RedView().opacity($0.opacity) } }

  static func == (lhs: AlikeView, rhs: AlikeView) -> Bool { lhs.model === rhs.model }
}

private struct Failure: Error {}

/// The horizontal translation of the first `translate` of `ops`, which an `.offset` draws, or `nil` where there is
/// none.
private func translation(_ ops: [DrawOp]) -> Double? {
  for case .translate(let x, _) in ops { return x }
  return nil
}

/// One surface of a graph, rendered and ticked by a clock the test sets.
@MainActor
private final class Stage {
  let graph = ViewGraph()
  let surface: SurfaceID

  init(_ view: some View) {
    surface = graph.addSurface(view)
    _ = graph.render(surface: surface, in: canvas)
  }

  convenience init(
    _ model: MotionModel, @ViewBuilder _ content: @escaping @MainActor (MotionModel) -> some View
  ) {
    self.init(ModelView(model: model, content: content))
  }

  var isAnimating: Bool { graph.hasActiveAnimations(for: surface) }

  func ops() -> [DrawOp] { graph.render(surface: surface, in: canvas) }

  /// Updates the views, then advances the clock to `time`.
  func ops(at time: Double) -> [DrawOp] {
    _ = ops()
    graph.tickAnimations(surface: surface, at: time)
    return ops()
  }

  func opacities() -> [Double] { opacities(in: ops()) }
  func opacities(at time: Double) -> [Double] { opacities(in: ops(at: time)) }

  private func opacities(in ops: [DrawOp]) -> [Double] {
    ops.compactMap { if case .saveLayer(_, let opacity) = $0 { opacity } else { nil } }
  }
}

@MainActor
@Suite struct TransactionTests {
  @Test func `withTransaction and withAnimation nest and put the transaction before them back`() {
    #expect(Transaction.current == Transaction())
    let returned = withTransaction(Transaction(animation: .easeIn)) {
      #expect(Transaction.current.animation == .easeIn)
      withAnimation(.linear) {
        #expect(Transaction.current.animation == .linear)
        withAnimation(nil) { #expect(Transaction.current.animation == nil) }
        #expect(Transaction.current.animation == .linear)
      }
      #expect(Transaction.current.animation == .easeIn)
      withAnimation { #expect(Transaction.current.animation == .default) }
      return 7
    }
    #expect(returned == 7)
    #expect(Transaction.current == Transaction())
  }

  @Test func `a throwing body puts the transaction before it back`() {
    withAnimation(.easeOut) {
      #expect(throws: Failure.self) {
        try withAnimation(.linear) {
          #expect(Transaction.current.animation == .linear)
          throw Failure()
        }
      }
      #expect(throws: Failure.self) {
        try withTransaction(Transaction(animation: .easeIn)) {
          #expect(Transaction.current.animation == .easeIn)
          throw Failure()
        }
      }
      #expect(Transaction.current.animation == .easeOut)
    }
    #expect(Transaction.current == Transaction())
  }

  @Test
  func `a transaction that disables animations holds over withAnimation and animation inside it`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      RedView().opacity(model.opacity).animation(oneSecond, value: model.opacity)
    }
    var disabling = Transaction(animation: oneSecond)
    disabling.disablesAnimations = true

    withTransaction(disabling) {
      withAnimation(oneSecond) {
        #expect(Transaction.current.disablesAnimations)
        #expect(Transaction.current.animation == oneSecond)
        model.opacity = 1
      }
    }
    #expect(stage.opacities() == [1])
    #expect(!stage.isAnimating)

    // The same view animates once nothing disables it.
    model.opacity = 0
    #expect(stage.opacities() == [1])
    #expect(stage.isAnimating)
  }
}

@Suite struct AnimationCurveTests {
  @Test func `the animations without parameters are the ones of their name at one duration`() {
    #expect(Animation.linear == .linear(duration: 0.35))
    #expect(Animation.easeIn == .easeIn(duration: 0.35))
    #expect(Animation.easeOut == .easeOut(duration: 0.35))
    #expect(Animation.easeInOut == .easeInOut(duration: 0.35))
    #expect(Animation.default == .spring(duration: 0.35, bounce: 0))
  }

  @Test func `smooth, snappy and bouncy are springs of a growing bounce`() {
    #expect(Animation.smooth() == .spring(duration: 0.5, bounce: 0))
    #expect(Animation.snappy() == .spring(duration: 0.5, bounce: 0.15))
    #expect(Animation.bouncy() == .spring(duration: 0.5, bounce: 0.3))
    #expect(
      Animation.smooth(duration: 1, extraBounce: 0.25) == .spring(duration: 1, bounce: 0.25))
    #expect(Animation.snappy(duration: 1, extraBounce: 0.25) == .spring(duration: 1, bounce: 0.4))
    #expect(Animation.bouncy(duration: 1, extraBounce: 0.25) == .spring(duration: 1, bounce: 0.55))
  }

  @Test func `a delay holds the start, and one that is not finite settles at once`() {
    let delayed = oneSecond.delay(0.5)
    #expect(delayed.evaluate(elapsed: 0) == AnimationEvaluation(progress: 0, isFinished: false))
    #expect(delayed.evaluate(elapsed: 0.25) == AnimationEvaluation(progress: 0, isFinished: false))
    #expect(
      delayed.evaluate(elapsed: 0.75) == AnimationEvaluation(progress: 0.25, isFinished: false))
    #expect(delayed.evaluate(elapsed: 1.5) == AnimationEvaluation(progress: 1, isFinished: true))

    let immediate = Animation.linear(duration: 0).delay(0.5)
    #expect(
      immediate.evaluate(elapsed: 0.25) == AnimationEvaluation(progress: 0, isFinished: false))
    #expect(immediate.evaluate(elapsed: 0.5) == AnimationEvaluation(progress: 1, isFinished: true))

    for delay in [Double.infinity, -.infinity, .nan] {
      #expect(
        oneSecond.delay(delay).evaluate(elapsed: 0)
          == AnimationEvaluation(progress: 1, isFinished: true))
    }
  }

  @Test func `a speed scales the time, and one that never advances settles at once`() {
    #expect(
      oneSecond.speed(2).evaluate(elapsed: 0.25)
        == AnimationEvaluation(progress: 0.5, isFinished: false))
    #expect(
      oneSecond.speed(2).evaluate(elapsed: 0.5)
        == AnimationEvaluation(progress: 1, isFinished: true))
    #expect(
      oneSecond.speed(0.5).evaluate(elapsed: 1)
        == AnimationEvaluation(progress: 0.5, isFinished: false))
    for speed in [0, -1, Double.infinity, .nan] {
      #expect(
        oneSecond.speed(speed).evaluate(elapsed: 0)
          == AnimationEvaluation(progress: 1, isFinished: true))
    }
  }

  @Test func `a delay and a speed apply in the order they are written`() {
    // The delay runs at double speed as well, and ends at 0.25 s; the other way round it takes its 0.5 s.
    #expect(oneSecond.delay(0.5).speed(2).evaluate(elapsed: 0.5).progress == 0.5)
    #expect(oneSecond.speed(2).delay(0.5).evaluate(elapsed: 0.5).progress == 0)
  }
}

@MainActor
@Suite struct VisualTransformTests {
  private let content = Rect(x: 0, y: 0, width: 200, height: 200)

  @Test func `offset moves the drawing and leaves the layout`() {
    let expected: [DrawOp] = [
      .save, .translate(x: 10, y: -5), .fillRect(content, .red), .restore,
    ]
    #expect(Stage(Color.red.offset(x: 10, y: -5)).ops() == expected)
    #expect(Stage(Color.red.offset(Size(width: 10, height: -5))).ops() == expected)
  }

  @Test func `scaleEffect scales the drawing around its anchor`() {
    #expect(
      Stage(Color.red.scaleEffect(2)).ops() == [
        .save, .translate(x: 100, y: 100), .scale(x: 2, y: 2), .translate(x: -100, y: -100),
        .fillRect(content, .red), .restore,
      ])
    #expect(
      Stage(Color.red.scaleEffect(x: 0.5, anchor: .bottomTrailing)).ops() == [
        .save, .translate(x: 200, y: 200), .scale(x: 0.5, y: 1), .translate(x: -200, y: -200),
        .fillRect(content, .red), .restore,
      ])
  }

  @Test func `a view scaled by 0 draws nothing and is pressed nowhere`() {
    var taps = 0
    let stage = Stage(Color.red.onTapGesture { taps += 1 }.scaleEffect(x: 0))
    #expect(stage.ops() == [])
    #expect(!stage.graph.sendPointerClick(surface: stage.surface, at: Point(x: 100, y: 100)))
    #expect(taps == 0)
  }

  @Test func `an opacity layer holds what an offset and a scale inside it move out of its frame`() {
    let moved = Color.red.frame(width: 20, height: 20).offset(x: 50).scaleEffect(2)
    let layers = Stage(moved.opacity(0.5)).ops().filter {
      if case .saveLayer = $0 { true } else { false }
    }
    // The frame is 90...110 on both axes. The offset reaches to 160 across, and the scale doubles 90...160 around 100.
    #expect(
      layers == [.saveLayer(bounds: Rect(x: 80, y: 80, width: 140, height: 40), opacity: 0.5)])
  }

  @Test func `a tap is taken where the offset and the scale draw the view`() {
    for tapsOutside in [false, true] {
      var taps = 0
      let square = Color.red.frame(width: 20, height: 20)
      let stage =
        tapsOutside
        ? Stage(square.scaleEffect(2).offset(x: 50).onTapGesture { taps += 1 })
        : Stage(square.onTapGesture { taps += 1 }.scaleEffect(2).offset(x: 50))
      let drawn = Point(x: 165, y: 115)
      let laidOut = Point(x: 100, y: 100)

      #expect(stage.graph.sendPointerClick(surface: stage.surface, at: drawn))
      #expect(!stage.graph.sendPointerClick(surface: stage.surface, at: laidOut))
      #expect(taps == 1)

      stage.graph.sendPointerEvent(
        surface: stage.surface, .down(button: .primary, position: drawn, timestamp: 0))
      stage.graph.sendPointerEvent(
        surface: stage.surface, .up(button: .primary, position: drawn, timestamp: 0.1))
      #expect(taps == 2)
      let tree = stage.graph.accessibilityTree(for: stage.surface)
      #expect(tree?.children.map(\.info.bounds) == [Rect(x: 130, y: 80, width: 40, height: 40)])
    }
  }

  @Test
  func `a control gets positions in its own space and gives its caret and bounds in the window`() {
    let log = ProbeLog()
    let stage = Stage(ProbeField(log: log).scaleEffect(2).offset(x: 50))
    // The field is laid out at 90...110 on both axes, and drawn at 130...170 across and 80...120 down.
    stage.graph.sendPointerEvent(
      surface: stage.surface,
      .down(button: .primary, position: Point(x: 134, y: 90), timestamp: 0))
    #expect(log.pressed == [Point(x: 92, y: 95)])

    let drawn = Rect(x: 130, y: 80, width: 40, height: 40)
    #expect(stage.graph.activeTextInputCaretRect(for: stage.surface) == drawn)
    let tree = stage.graph.accessibilityTree(for: stage.surface)
    #expect(tree?.children.map(\.info.bounds) == [drawn])
  }

  @Test func `a label around an offset is where the offset draws the view`() {
    let stage = Stage(
      Color.red.frame(width: 20, height: 20).offset(x: 50).accessibilityLabel("Square"))
    let tree = stage.graph.accessibilityTree(for: stage.surface)
    #expect(tree?.children.map(\.info.bounds) == [Rect(x: 140, y: 90, width: 20, height: 20)])
  }

  @Test func `a scrolled view moves on screen by what it is scrolled, however it is scaled`() {
    let stage = Stage(
      ScrollView { Color.red.frame(width: 200, height: 1000) }.scaleEffect(x: 1, y: 2))
    #expect(
      stage.graph.sendScroll(
        surface: stage.surface, deltaX: 0, deltaY: 30, at: Point(x: 100, y: 100)))
    let tops = stage.ops().compactMap {
      if case .fillRect(let rect, _) = $0 { rect.y } else { nil }
    }
    #expect(tops == [-15])
  }

  @Test func `the options of a picker are read through the modifiers that move and animate them`() {
    let options = Group { Text("One").offset(x: 1).tag(1) }
      .offset(x: 2).scaleEffect(2).animation(.linear, value: 0).transaction { _ in }
      .taggedOptions()
    #expect(options.map(\.title) == ["One"])
    #expect(options.map { $0.tag.base as? Int } == [1])
  }

  @Test func `a popover is attached where the offset draws the view presenting it`() {
    func contentFrames(x: Double) -> [Rect] {
      let anchor = Color.red.frame(width: 20, height: 20)
        .popover(isPresented: .constant(true)) { Color.blue.frame(width: 30, height: 30) }
      return Stage(anchor.offset(x: x)).ops().compactMap {
        if case .fillRect(let rect, .blue) = $0 { rect } else { nil }
      }
    }
    #expect(contentFrames(x: 0) == [Rect(x: 85, y: 116, width: 30, height: 30)])
    #expect(contentFrames(x: 40) == [Rect(x: 125, y: 116, width: 30, height: 30)])
  }
}

@MainActor
private final class ProbeLog {
  var pressed: [Point] = []
}

@MainActor
private struct ProbeField: CustomPrimitiveView {
  let log: ProbeLog

  var isFocusable: Bool { true }
  var acceptsTextInput: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 20, height: 20)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    []
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .textField, label: "Probe", value: nil, bounds: frame, actions: [])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .pressed(_, _, let position, _) = action { log.pressed.append(position) }
  }

  func textInputCaretRect(
    in frame: Rect, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Rect? {
    frame
  }
}

@MainActor
@Suite struct DeclarativeAnimationTests {
  @Test func `opacity, offset and scale move to their targets and reach them exactly`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      Color.red.scaleEffect(x: model.scale, anchor: .topLeading).offset(x: model.x, y: -model.x)
        .opacity(model.opacity)
    }
    func expected(opacity: Double, x: Double, scale: Double) -> [DrawOp] {
      let drawn = Rect(x: min(0, x), y: -x, width: 200 * scale, height: 200)
      let bounds = Rect(x: 0, y: drawn.y, width: max(200, drawn.width + x), height: 200 + x)
      return [
        .saveLayer(bounds: bounds, opacity: opacity), .save, .translate(x: x, y: -x), .save,
        .translate(x: 0, y: 0), .scale(x: scale, y: 1), .translate(x: 0, y: 0),
        .fillRect(Rect(x: 0, y: 0, width: 200, height: 200), .red), .restore, .restore, .restore,
      ]
    }
    withAnimation(oneSecond) {
      model.opacity = 1
      model.x = 40
      model.scale = 3
    }
    #expect(stage.ops() == expected(opacity: 0, x: 0, scale: 1))
    #expect(stage.isAnimating)
    // The first tick is when the animation starts, whatever the clock says then.
    #expect(stage.ops(at: 100) == expected(opacity: 0, x: 0, scale: 1))
    #expect(stage.ops(at: 100.25) == expected(opacity: 0.25, x: 10, scale: 1.5))
    #expect(stage.ops(at: 100.5) == expected(opacity: 0.5, x: 20, scale: 2))
    #expect(stage.isAnimating)
    #expect(stage.ops(at: 101) == expected(opacity: 1, x: 40, scale: 3))
    #expect(!stage.isAnimating)
    #expect(!stage.graph.tickAnimations(surface: stage.surface, at: 102))
  }

  @Test func `a change of a view's own state moves with the animation it was made under`() throws {
    var exposed: Binding<Double>?
    let stage = Stage(StateOpacityView { exposed = $0 })
    let opacity = try #require(exposed)
    withAnimation(oneSecond) { opacity.wrappedValue = 1 }
    #expect(stage.opacities(at: 0) == [0])
    #expect(stage.opacities(at: 0.5) == [0.5])
    #expect(stage.opacities(at: 1) == [1])

    opacity.wrappedValue = 0.25
    #expect(stage.opacities() == [0.25])
    #expect(!stage.isAnimating)
  }

  @Test func `changes of a model carry the transaction each was made under`() {
    let animated = MotionModel()
    let plain = MotionModel()
    let stage = Stage(
      HStack {
        ModelView(model: animated) { RedView().opacity($0.opacity) }
        ModelView(model: plain) { RedView().opacity($0.opacity) }
      })
    plain.opacity = 1
    withAnimation(oneSecond) { animated.opacity = 1 }
    #expect(stage.opacities(at: 0) == [0, 1])
    #expect(stage.opacities(at: 0.5) == [0.5, 1])

    // A change outside, after the animated one and before any update, is not animated either.
    withAnimation(oneSecond) { animated.opacity = 0 }
    plain.opacity = 0
    #expect(stage.opacities() == [0.5, 0])
  }

  @Test
  func `an unrelated withAnimation does not animate an earlier change of a model`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      ZStack { Color(red: Double(model.count), green: 0, blue: 0) }.opacity(model.opacity)
        .offset(x: model.x)
    }
    model.opacity = 0.5
    // Nothing the view reads is changed by the animated change, so the one before it is not animated.
    withAnimation(oneSecond) { model.trigger += 1 }
    #expect(stage.opacities() == [0.5])
  }

  @Test
  func `repeated writes of a view's own state in one turn move with the latest transaction`() throws
  {
    var exposed: (Binding<Double>, Binding<Double>)?
    let stage = Stage(StateMotionView { exposed = ($0, $1) })
    let (opacity, x) = try #require(exposed)
    withAnimation(.linear(duration: 4)) { opacity.wrappedValue = 0.5 }
    withAnimation(oneSecond) { x.wrappedValue = 10 }
    // One update sees both changes, and both move as the transaction of the last write.
    _ = stage.ops(at: 5)
    #expect(stage.opacities(at: 5.5) == [0.25])
    #expect(translation(stage.ops(at: 5.5)) == 5)
    #expect(translation(stage.ops(at: 6)) == 10)
  }

  @Test
  func `withAnimation does not evaluate the body of a dirty observed node of another graph`() throws
  {
    let model = MotionModel()
    var bodies = 0
    let observed = Stage(model) { model in
      bodies += 1
      return RedView().opacity(model.opacity)
    }
    #expect(bodies == 1)
    // The change makes the view dirty, to be evaluated by its own graph's next update and by nothing else.
    model.opacity = 0.5
    #expect(bodies == 1)

    var exposed: Binding<Double>?
    let other = Stage(StateOpacityView { exposed = $0 })
    let opacity = try #require(exposed)
    withAnimation(oneSecond) { opacity.wrappedValue = 1 }
    #expect(bodies == 1)
    #expect(other.opacities(at: 0) == [0])

    #expect(observed.graph.update() == [observed.surface])
    #expect(bodies == 2)
    #expect(observed.opacities() == [0.5])
  }

  @Test
  func `withAnimation does not evaluate the body of a row whose item an earlier change took away`()
    throws
  {
    let model = ListModel()
    var bodies = 0
    let stage = Stage(
      ModelView(model: model) { model in
        VStack {
          ForEach(model.items.indices, id: \.self) { index in
            RowView(model: model, index: index) { bodies += 1 }
          }
        }
      })
    #expect(bodies == 2)

    // The list and its rows all read `items`, so all are dirty; the rows stay mounted until the list's own reconcile
    // takes them away, and are asked for nothing until then.
    model.items.removeAll()
    withAnimation(oneSecond) { model.panelOpen.toggle() }
    #expect(bodies == 2)

    #expect(stage.ops() == [])
    #expect(bodies == 2)
  }

  @Test func `a change without an animation stops the one running and is there at once`() {
    let model = MotionModel()
    let stage = Stage(model) { RedView().opacity($0.opacity) }
    withAnimation(oneSecond) { model.opacity = 1 }
    _ = stage.opacities(at: 0)
    #expect(stage.opacities(at: 0.5) == [0.5])
    model.opacity = 0.75
    #expect(stage.opacities() == [0.75])
    #expect(!stage.isAnimating)
  }

  @Test func `an update that leaves the target alone leaves the animation running`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      ZStack { Color(red: Double(model.count), green: 0, blue: 0) }.opacity(model.opacity)
    }
    withAnimation(oneSecond) { model.opacity = 1 }
    _ = stage.opacities(at: 0)
    #expect(stage.opacities(at: 0.25) == [0.25])
    model.count = 1
    #expect(stage.opacities() == [0.25])
    #expect(stage.opacities(at: 0.5) == [0.5])
  }

  @Test func `a new target in mid flight is approached from the value on screen`() {
    let model = MotionModel()
    let stage = Stage(model) { Color.red.offset(x: $0.x) }
    withAnimation(oneSecond) { model.x = 100 }
    _ = stage.ops(at: 10)
    #expect(translation(stage.ops(at: 10.5)) == 50)

    withAnimation(oneSecond) { model.x = 0 }
    #expect(translation(stage.ops()) == 50)
    #expect(translation(stage.ops(at: 11)) == 25)
    #expect(translation(stage.ops(at: 11.5)) == 0)
    #expect(!stage.isAnimating)
  }

  @Test func `an animation started after another was cancelled starts at its own first tick`() {
    let model = MotionModel()
    let stage = Stage(model) { RedView().opacity($0.opacity).offset(x: $0.x) }
    withAnimation(oneSecond) { model.opacity = 1 }
    _ = stage.ops(at: 10)
    model.opacity = 0.5
    _ = stage.ops()
    #expect(!stage.isAnimating)

    withAnimation(oneSecond) {
      model.opacity = 0
      model.x = 100
    }
    #expect(stage.opacities(at: 50) == [0.5])
    #expect(stage.opacities(at: 50.5) == [0.25])
  }

  @Test func `animation with a value moves nothing on mount and nothing while the value stays`() {
    let model = MotionModel()
    model.opacity = 1
    let stage = Stage(model) { model in
      RedView().opacity(model.opacity).animation(oneSecond, value: model.trigger)
    }
    #expect(stage.opacities() == [1])
    #expect(!stage.isAnimating)

    model.opacity = 0.5
    #expect(stage.opacities() == [0.5])
    #expect(!stage.isAnimating)

    model.opacity = 0
    model.trigger = 1
    #expect(stage.opacities(at: 0) == [0.5])
    #expect(stage.opacities(at: 0.5) == [0.25])
    #expect(stage.opacities(at: 1) == [0])

    // That change was the value's last: the animation does not stay with the view.
    model.opacity = 1
    #expect(stage.opacities() == [1])
  }

  @Test func `animation with a value reaches a changed view inside one that stays as it was`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      AlikeView(model: model).animation(oneSecond, value: model.trigger)
    }
    model.trigger += 1
    model.opacity = 1
    #expect(stage.opacities(at: 0) == [0])
    #expect(stage.opacities(at: 0.5) == [0.5])
    #expect(stage.opacities(at: 1) == [1])

    // In that update alone.
    model.opacity = 0
    #expect(stage.opacities() == [0])
  }

  @Test
  func `animation with a value is over with an update from outside that it reaches nothing in`() {
    let model = MotionModel()
    func view(_ value: Int) -> some View {
      AlikeView(model: model).animation(oneSecond, value: value)
    }
    let stage = Stage(view(0))
    stage.graph.updateSurface(stage.surface, with: view(1))
    model.opacity = 1
    #expect(stage.opacities() == [1])
  }

  @Test func `animation with an optional value takes none for a value as any other`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      RedView().opacity(model.opacity)
        .animation(oneSecond, value: model.trigger == 0 ? nil : model.trigger)
    }
    model.opacity = 1
    #expect(stage.opacities() == [1])
    model.opacity = 0
    model.trigger = 1
    #expect(stage.opacities(at: 0) == [1])
    #expect(stage.opacities(at: 0.5) == [0.5])
  }

  @Test func `animation with a value replaces the one around it where the value changed alone`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      HStack {
        RedView().opacity(model.opacity).animation(nil, value: model.trigger)
        RedView().opacity(model.opacity)
          .animation(.linear(duration: 2), value: model.trigger)
        RedView().opacity(model.opacity)
      }
    }
    withAnimation(oneSecond) {
      model.opacity = 1
      model.trigger = 1
    }
    #expect(stage.opacities(at: 0) == [1, 0, 0])
    #expect(stage.opacities(at: 0.5) == [1, 0.25, 0.5])
    #expect(stage.opacities(at: 2) == [1, 1, 1])

    withAnimation(oneSecond) { model.opacity = 0 }
    #expect(stage.opacities(at: 3) == [1, 1, 1])
    #expect(stage.opacities(at: 3.5) == [0.5, 0.5, 0.5])
  }

  @Test func `transaction changes the transaction of what is inside it, however deep it changes`()
    throws
  {
    var exposed: Binding<Double>?
    let model = MotionModel()
    let stage = Stage(
      HStack {
        StateOpacityView { exposed = $0 }.transaction { $0.animation = oneSecond }
        ModelView(model: model) { RedView().opacity($0.opacity) }
          .transaction { $0.animation = nil }
      })
    let opacity = try #require(exposed)
    opacity.wrappedValue = 1
    withAnimation(oneSecond) { model.opacity = 1 }
    #expect(stage.opacities(at: 0) == [0, 1])
    #expect(stage.opacities(at: 0.5) == [0.5, 1])
  }

  @Test func `a list moves the rows it shows`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      let opacity = model.opacity
      VirtualizedList(0..<1000, id: \.self, rowHeight: 50) { _ in RedView().opacity(opacity) }
    }
    withAnimation(oneSecond) { model.opacity = 1 }
    #expect(Set(stage.opacities(at: 0)) == [0])
    #expect(Set(stage.opacities(at: 0.5)) == [0.5])
    #expect(Set(stage.opacities(at: 1)) == [1])
  }

  @Test func `taking a view away stops its animations`() {
    let model = MotionModel()
    let stage = Stage(model) { model in
      if model.shows { RedView().opacity(model.opacity).offset(x: model.x) }
    }
    withAnimation(oneSecond) {
      model.opacity = 1
      model.x = 10
    }
    _ = stage.ops(at: 0)
    #expect(stage.isAnimating)
    model.shows = false
    #expect(stage.ops() == [])
    #expect(!stage.isAnimating)
  }

  @Test func `more animations than a ticker holds leave the oldest at their targets`() {
    let model = MotionModel()
    let limit = AnimationTicker().maxActiveTracks
    let extra = 44
    let stage = Stage(model) { model in
      let opacity = model.opacity
      ZStack { ForEach(0..<(limit + extra), id: \.self) { _ in RedView().opacity(opacity) } }
    }
    withAnimation(oneSecond) { model.opacity = 1 }
    _ = stage.ops(at: 0)
    let halfway = stage.opacities(at: 0.5)
    #expect(halfway == Array(repeating: 1, count: extra) + Array(repeating: 0.5, count: limit))
    #expect(Set(stage.opacities(at: 1)) == [1])
    #expect(!stage.isAnimating)
  }

  @Test func `an animation that starts from rest wakes the host to tick it`() async {
    let model = MotionModel()
    // Once for the change, and once for the animation the update starts.
    await confirmation(expectedCount: 2) { woken in
      let graph = ViewGraph(onNeedsUpdate: { woken() })
      _ = graph.addSurface(ModelView(model: model) { RedView().opacity($0.opacity) })
      withAnimation(oneSecond) { model.opacity = 1 }
      graph.update()
    }
  }

  @Test func `a surface animates while a control's track or a modifier's does`() {
    let model = MotionModel()
    let stage = Stage(model) { RedView().opacity($0.opacity) }
    withAnimation(oneSecond) { model.opacity = 1 }
    _ = stage.ops(at: 0)
    for (duration, start) in [(0.5, 0.0), (1.0, 0.5)] {
      #expect(stage.isAnimating)
      stage.graph.startAnimation(
        surface: stage.surface, id: AnimationTrackID("control"), from: 0, to: 1,
        animation: .linear(duration: duration), at: start)
      #expect(stage.opacities(at: start + 0.5) == [start + 0.5])
    }
    // The modifier's is done at 1, the control's at 1.5.
    #expect(stage.isAnimating)
    stage.graph.tickAnimations(surface: stage.surface, at: 1.5)
    #expect(!stage.isAnimating)
  }

  @Test func `an animation beside a control's track that starts from rest starts no earlier`() {
    let model = MotionModel()
    let stage = Stage(model) { RedView().opacity($0.opacity) }
    for retargets in [false, true] {
      withAnimation(oneSecond) { model.opacity = 1 }
      _ = stage.ops(at: 9)
      #expect(stage.opacities(at: 10) == [1])

      let control = AnimationTrackID("control")
      if retargets {
        stage.graph.retargetAnimation(
          surface: stage.surface, id: control, to: 1, animation: oneSecond, at: 100)
      } else {
        stage.graph.startAnimation(
          surface: stage.surface, id: control, from: 0, to: 1, animation: oneSecond, at: 100)
      }
      withAnimation(oneSecond) { model.opacity = 0 }
      #expect(stage.opacities(at: 100) == [1])
      #expect(stage.opacities(at: 100.5) == [0.5])
      #expect(stage.opacities(at: 101) == [0])
    }
  }
}
