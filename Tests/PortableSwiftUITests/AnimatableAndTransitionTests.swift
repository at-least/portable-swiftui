import Observation
import PortableSwiftUI
import Testing

private let canvas = Size(width: 200, height: 200)
private let wholeCanvas = Rect(x: 0, y: 0, width: 200, height: 200)
private let oneSecond = Animation.linear(duration: 1)
private let withoutAnimations: Transaction = {
  var transaction = Transaction(animation: oneSecond)
  transaction.disablesAnimations = true
  return transaction
}()

@MainActor
@Observable
private final class Model {
  var shows = false
  var value = 0.0
  var second = 0.0
  var items: [Int] = []
  var color = Color.red
  @ObservationIgnored var appeared = 0
  @ObservationIgnored var disappeared = 0
  @ObservationIgnored var pressed = 0
  @ObservationIgnored var textInputsEnded = 0
  @ObservationIgnored var pressesCancelled = 0
}

@MainActor
private struct ModelView<Content: View>: View {
  let model: Model
  @ViewBuilder let content: @MainActor (Model) -> Content

  var body: some View { content(model) }
}

/// One surface of a graph, rendered and ticked by a clock the test sets.
@MainActor
private final class Stage {
  let graph = ViewGraph()
  let surface: SurfaceID

  init(
    _ model: Model, @ViewBuilder _ content: @escaping @MainActor (Model) -> some View
  ) {
    surface = graph.addSurface(ModelView(model: model, content: content))
    _ = ops()
  }

  var isAnimating: Bool { graph.hasActiveAnimations(for: surface) }
  var nodeCount: Int { graph.mountedNodeCount(for: surface) }

  func ops() -> [DrawOp] { graph.render(surface: surface, in: canvas) }

  /// Updates the views, then advances the clock to `time`.
  func ops(at time: Double) -> [DrawOp] {
    _ = ops()
    graph.tickAnimations(surface: surface, at: time)
    return ops()
  }
}

/// The opacities of the layers in `ops`, in the order they are drawn in.
private func opacities(_ ops: [DrawOp]) -> [Double] {
  ops.compactMap { if case .saveLayer(_, let opacity) = $0 { opacity } else { nil } }
}

private func fills(_ ops: [DrawOp]) -> [Rect] {
  ops.compactMap { if case .fillRect(let rect, _) = $0 { rect } else { nil } }
}

// MARK: - VectorArithmetic

@Suite struct VectorArithmeticTests {
  /// The laws that do not hold of `a` and `b`, by name.
  private func brokenLaws<Value: VectorArithmetic>(
    _ a: Value, _ b: Value, sum: Value, difference: Value, tripled: Value, magnitudeSquared: Double
  ) -> [String] {
    var scaled = a
    scaled.scale(by: 3)
    var vanished = a
    vanished.scale(by: 0)
    let laws = [
      ("a + b", a + b == sum),
      ("a - b", a - b == difference),
      ("a + 0 = a", a + .zero == a),
      ("a - a = 0", a - a == .zero),
      ("a - b + b = a", (a - b) + b == a),
      ("3a", scaled == tripled),
      ("0a = 0", vanished == .zero),
      ("|a|²", a.magnitudeSquared == magnitudeSquared),
      ("|0|² = 0", Value.zero.magnitudeSquared == 0),
    ]
    return laws.filter { !$0.1 }.map(\.0)
  }

  @Test func `a Double and a Float add, subtract and scale as numbers`() {
    #expect(
      brokenLaws(3.0, -1.5, sum: 1.5, difference: 4.5, tripled: 9, magnitudeSquared: 9) == [])
    #expect(
      brokenLaws(
        Float(3), Float(-1.5), sum: 1.5, difference: 4.5, tripled: 9, magnitudeSquared: 9) == [])
  }

  @Test func `a pair adds, subtracts and scales each of its two, pairs in it included`() {
    #expect(
      brokenLaws(
        AnimatablePair(3.0, AnimatablePair(4.0, Float(1))),
        AnimatablePair(1.0, AnimatablePair(-2.0, Float(5))),
        sum: AnimatablePair(4, AnimatablePair(2, 6)),
        difference: AnimatablePair(2, AnimatablePair(6, -4)),
        tripled: AnimatablePair(9, AnimatablePair(12, 3)),
        magnitudeSquared: 26) == [])
    #expect(Set([AnimatablePair(1.0, 2.0), AnimatablePair(1.0, 2.0)]).count == 1)
  }

  @Test func `empty data is zero whatever is done to it`() {
    let empty = EmptyAnimatableData()
    #expect(
      brokenLaws(
        empty, empty, sum: .zero, difference: .zero, tripled: .zero, magnitudeSquared: 0) == [])
  }
}

// MARK: - Animatable

@MainActor
private struct Bar: View, Animatable {
  var width: Double
  var height: Double

  var animatableData: AnimatablePair<Double, Double> {
    get { AnimatablePair(width, height) }
    set {
      width = newValue.first
      height = newValue.second
    }
  }

  var body: some View { Color.red.frame(width: width, height: height) }
}

/// Has the default `animatableData`, which is empty.
@MainActor
private struct PlainBar: View, Animatable {
  var width: Double

  var body: some View { Color.red.frame(width: width, height: 10) }
}

@MainActor
private struct Widen: AnimatableModifier {
  var width: Double

  var animatableData: Double {
    get { width }
    set { width = newValue }
  }

  func body(content: Content) -> some View { content.frame(width: width, height: 10) }
}

/// Moves by a modifier that animates by itself too.
@MainActor
private struct Shift: AnimatableModifier {
  var x: Double

  var animatableData: Double {
    get { x }
    set { x = newValue }
  }

  func body(content: Content) -> some View { content.offset(x: x) }
}

@MainActor
private struct WidenBeside<Inner: View>: AnimatableModifier {
  var width: Double
  let inner: Inner

  var animatableData: Double {
    get { width }
    set { width = newValue }
  }

  func body(content: Content) -> some View {
    ZStack {
      content.frame(width: width, height: 10)
      inner
    }
  }
}

@MainActor
private struct ShiftedView: View {
  @State private var x = 0.0
  let expose: @MainActor (Binding<Double>) -> Void

  var body: some View { Color.red.offset(x: x).onAppear { expose($x) } }
}

/// A primitive that draws as wide as its data.
@MainActor
private struct PrimitiveBar: CustomPrimitiveView, Animatable {
  var width: Double

  var animatableData: Double {
    get { width }
    set { width = newValue }
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: width, height: 10)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .red)]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Bar", bounds: frame)
  }
}

@MainActor
@Suite struct AnimatableTests {
  private func widths(_ ops: [DrawOp]) -> [Double] { fills(ops).map(\.width) }

  @Test func `an animatable view is evaluated between its values and settles at the new one`() {
    let model = Model()
    let stage = Stage(model) { Bar(width: 10 + $0.value, height: 10 + $0.second) }
    withAnimation(oneSecond) {
      model.value = 100
      model.second = 40
    }
    func size(at time: Double) -> [Size] { fills(stage.ops(at: time)).map(\.size) }
    #expect(size(at: 5) == [Size(width: 10, height: 10)])
    #expect(size(at: 5.25) == [Size(width: 35, height: 20)])
    #expect(size(at: 5.5) == [Size(width: 60, height: 30)])
    #expect(size(at: 6) == [Size(width: 110, height: 50)])
    #expect(!stage.isAnimating)
    #expect(stage.graph.update().isEmpty)
  }

  @Test func `an animatable modifier is evaluated between its values and settles at the new one`() {
    let model = Model()
    let stage = Stage(model) { Color.red.modifier(Widen(width: $0.value)) }
    withAnimation(oneSecond) { model.value = 80 }
    #expect(widths(stage.ops(at: 0)) == [0])
    #expect(widths(stage.ops(at: 0.5)) == [40])
    #expect(widths(stage.ops(at: 1)) == [80])
    #expect(!stage.isAnimating)
  }

  @Test func `an animatable primitive is drawn between its values`() {
    let model = Model()
    let stage = Stage(model) { PrimitiveBar(width: $0.value) }
    withAnimation(oneSecond) { model.value = 80 }
    _ = stage.ops(at: 0)
    #expect(widths(stage.ops(at: 0.5)) == [40])
    #expect(widths(stage.ops(at: 1)) == [80])
  }

  @Test func `a new target in mid flight is approached from the data on screen`() {
    let model = Model()
    let stage = Stage(model) { Bar(width: $0.value, height: 10) }
    withAnimation(oneSecond) { model.value = 100 }
    _ = stage.ops(at: 0)
    #expect(widths(stage.ops(at: 0.5)) == [50])
    withAnimation(oneSecond) { model.value = 0 }
    #expect(widths(stage.ops()) == [50])
    #expect(widths(stage.ops(at: 1)) == [25])
    #expect(widths(stage.ops(at: 1.5)) == [0])
    #expect(!stage.isAnimating)
  }

  @Test func `data changed without an animation is there at once and stops the one running`() {
    let model = Model()
    let stage = Stage(model) { Bar(width: $0.value, height: 10) }
    withAnimation(oneSecond) { model.value = 100 }
    _ = stage.ops(at: 0)
    #expect(widths(stage.ops(at: 0.5)) == [50])
    model.value = 20
    #expect(widths(stage.ops()) == [20])
    #expect(!stage.isAnimating)
    #expect(stage.graph.update().isEmpty)

    withTransaction(withoutAnimations) { model.value = 30 }
    #expect(widths(stage.ops()) == [30])
    #expect(!stage.isAnimating)
  }

  @Test func `data that is not finite is there at once`() {
    let model = Model()
    let stage = Stage(model) { PrimitiveBar(width: $0.value) }
    withAnimation(oneSecond) { model.value = .infinity }
    _ = stage.ops()
    #expect(!stage.isAnimating)
  }

  @Test func `a view with the empty data jumps to its new value`() {
    let model = Model()
    let stage = Stage(model) { PlainBar(width: 10 + $0.value) }
    withAnimation(oneSecond) { model.value = 10 }
    #expect(widths(stage.ops()) == [20])
    #expect(!stage.isAnimating)
  }

  @Test func `a step of the data is not animated again by a transaction around the view`() {
    let model = Model()
    let stage = Stage(model) { model in
      Color.red.modifier(Shift(x: model.value)).transaction { $0.animation = oneSecond }
    }
    model.value = 80
    _ = stage.ops(at: 0)
    #expect(stage.ops(at: 0.5).contains(.translate(x: 40, y: 0)))
    #expect(stage.ops(at: 1).contains(.translate(x: 80, y: 0)))
    #expect(!stage.isAnimating)
  }

  @Test func `a change beside a step of the data takes the transaction around the view`() throws {
    let model = Model()
    var exposed: Binding<Double>?
    let stage = Stage(model) { model in
      Color.clear.modifier(WidenBeside(width: model.value, inner: ShiftedView { exposed = $0 }))
        .transaction { $0.animation = oneSecond }
    }
    model.value = 80
    _ = stage.ops(at: 0)
    try #require(exposed).wrappedValue = 10
    _ = stage.graph.tickAnimations(surface: stage.surface, at: 0.5)
    #expect(stage.ops().contains(.translate(x: 0, y: 0)))
    #expect(stage.ops(at: 1).contains(.translate(x: 5, y: 0)))
    #expect(stage.ops(at: 1.5).contains(.translate(x: 10, y: 0)))
  }

  @Test func `animation with a value moves the data inside it`() {
    let model = Model()
    let stage = Stage(model) { model in
      Bar(width: model.value, height: 10).animation(oneSecond, value: model.value)
    }
    model.value = 80
    _ = stage.ops(at: 0)
    #expect(widths(stage.ops(at: 0.5)) == [40])
    #expect(widths(stage.ops(at: 1)) == [80])
  }

  @Test func `taking an animatable view away stops its animation`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows { Bar(width: model.value, height: 10) }
    }
    withAnimation(oneSecond) { model.value = 100 }
    _ = stage.ops(at: 0)
    #expect(stage.isAnimating)
    model.shows = false
    #expect(stage.ops() == [])
    #expect(!stage.isAnimating)
  }

  @Test func `more animatable views than a ticker holds leave the oldest at their targets`() {
    let model = Model()
    let limit = AnimationTicker().maxActiveTracks
    let extra = 20
    let stage = Stage(model) { model in
      let value = model.value
      ZStack { ForEach(0..<(limit + extra), id: \.self) { _ in Bar(width: value, height: 10) } }
    }
    withAnimation(oneSecond) { model.value = 100 }
    _ = stage.ops()
    // No tick need come for it, as what took the room may be gone before one does.
    #expect(
      widths(stage.ops())
        == Array(repeating: 100, count: extra) + Array(repeating: 0, count: limit))
    _ = stage.ops(at: 0)
    #expect(
      widths(stage.ops(at: 0.5))
        == Array(repeating: 100, count: extra) + Array(repeating: 50, count: limit))
    #expect(Set(widths(stage.ops(at: 1))) == [100])
    #expect(!stage.isAnimating)
  }
}

// MARK: - Transitions

/// Where a 40 by 20 view in the middle of the canvas is laid out.
private let middle = Rect(x: 80, y: 90, width: 40, height: 20)

@MainActor
private struct Middle: View {
  var body: some View { Color.red.frame(width: 40, height: 20) }
}

/// What `Middle` is drawn as, faded, moved and then scaled.
private func drawnMiddle(
  opacity: Double? = nil, in layer: Rect = middle, x: Double = 0, y: Double = 0, scale: Double = 1
) -> [DrawOp] {
  var ops: [DrawOp] = [.fillRect(middle, .red)]
  if x != 0 || y != 0 || scale != 1 {
    let scaling: [DrawOp] = scale == 1 ? [] : [.scale(x: scale, y: scale)]
    ops = [.save, .translate(x: x, y: y)] + scaling + ops + [.restore]
  }
  if let opacity { ops = [.saveLayer(bounds: layer, opacity: opacity)] + ops + [.restore] }
  return ops
}

@MainActor
@Suite struct TransitionTests {
  private func stage(_ model: Model, _ transition: AnyTransition) -> Stage {
    Stage(model) { model in
      if model.shows { Middle().transition(transition) }
    }
  }

  /// Inserts and removes a view by `transition`, in a second each, and returns what is not as the two say by how far out
  /// it is: 1 where it is not there.
  private func wrongMoments(
    of transition: AnyTransition, insertion: (Double) -> [DrawOp], removal: (Double) -> [DrawOp]
  ) -> [String] {
    let model = Model()
    let stage = stage(model, transition)
    let empty = stage.nodeCount
    var wrong: [String] = []
    func note(_ moment: String, _ isRight: Bool) { if !isRight { wrong.append(moment) } }

    withAnimation(oneSecond) { model.shows = true }
    note("insertion at 0", stage.ops(at: 0) == insertion(1))
    note("insertion at 1/4", stage.ops(at: 0.25) == insertion(0.75))
    note("insertion at 1/2", stage.ops(at: 0.5) == insertion(0.5))
    note("inserted", stage.ops(at: 1) == drawnMiddle())
    note("at rest inserted", !stage.isAnimating)

    withAnimation(oneSecond) { model.shows = false }
    note("removal at 0", stage.ops(at: 2) == drawnMiddle())
    note("removal at 1/2", stage.ops(at: 2.5) == removal(0.5))
    note("removal at 3/4", stage.ops(at: 2.75) == removal(0.75))
    note("mounted in removal", stage.nodeCount > empty)
    note("removed", stage.ops(at: 3) == [])
    note("at rest removed", !stage.isAnimating)
    note("unmounted", stage.nodeCount == empty)
    return wrong
  }

  private func wrongMoments(
    of transition: AnyTransition, both: (Double) -> [DrawOp]
  ) -> [String] {
    wrongMoments(of: transition, insertion: both, removal: both)
  }

  @Test func `opacity fades a view in and out`() {
    #expect(
      wrongMoments(of: .opacity, both: { drawnMiddle(opacity: 1 - $0) }) == [])
  }

  @Test func `scale grows a view from its anchor and shrinks it to there`() {
    #expect(
      wrongMoments(
        of: .scale(scale: 0.5, anchor: .topLeading),
        both: { out in
          let scale = 1 - 0.5 * out
          return drawnMiddle(x: 80 * (1 - scale), y: 90 * (1 - scale), scale: scale)
        }) == [])
    #expect(
      wrongMoments(
        of: .scale,
        both: { out in
          out == 1 ? [] : drawnMiddle(x: 100 * out, y: 100 * out, scale: 1 - out)
        }) == [])
  }

  @Test func `move brings a view over an edge by its own width or height`() {
    #expect(
      wrongMoments(of: .move(edge: .top), both: { drawnMiddle(y: -20 * $0) }) == [])
    #expect(
      wrongMoments(of: .move(edge: .leading), both: { drawnMiddle(x: -40 * $0) }) == [])
    #expect(
      wrongMoments(of: .move(edge: .bottom), both: { drawnMiddle(y: 20 * $0) }) == [])
    #expect(
      wrongMoments(of: .move(edge: .trailing), both: { drawnMiddle(x: 40 * $0) }) == [])
  }

  @Test func `offset brings a view from a distance and takes it there`() {
    #expect(
      wrongMoments(of: .offset(x: 8, y: -16), both: { drawnMiddle(x: 8 * $0, y: -16 * $0) }) == [])
    #expect(
      wrongMoments(
        of: .offset(Size(width: 8, height: 16)),
        both: {
          drawnMiddle(x: 8 * $0, y: 16 * $0)
        }) == [])
  }

  @Test func `combined runs both transitions, the second around the first`() {
    let combined = AnyTransition.scale(scale: 0.5, anchor: .topLeading)
      .combined(with: .offset(x: 80)).combined(with: .opacity)
    #expect(
      wrongMoments(
        of: combined,
        both: { out in
          let scale = 1 - 0.5 * out
          let x = 80 * (1 - scale) + 80 * out
          let y = 90 * (1 - scale)
          // From the frame to the far edge of where the view is drawn.
          let layer = Rect(x: 80, y: 90, width: 80 * out + 40 * scale, height: 20)
          return drawnMiddle(opacity: 1 - out, in: layer, x: x, y: y, scale: scale)
        }) == [])
  }

  @Test func `asymmetric comes by one transition and goes by the other`() {
    #expect(
      wrongMoments(
        of: .asymmetric(insertion: .offset(x: 8), removal: .opacity),
        insertion: { drawnMiddle(x: 8 * $0) }, removal: { drawnMiddle(opacity: 1 - $0) }) == [])
  }

  @Test func `a transition's own animation runs without one around it and in place of it`() {
    for around in [nil, oneSecond] {
      let model = Model()
      let stage = stage(model, .opacity.animation(.linear(duration: 2)).animation(oneSecond))
      withAnimation(around) { model.shows = true }
      #expect(stage.ops(at: 0) == drawnMiddle(opacity: 0))
      #expect(stage.ops(at: 1) == drawnMiddle(opacity: 0.5))
      #expect(stage.ops(at: 2) == drawnMiddle())
      withAnimation(around) { model.shows = false }
      _ = stage.ops(at: 3)
      #expect(stage.ops(at: 4) == drawnMiddle(opacity: 0.5))
      #expect(stage.ops(at: 5) == [])
      #expect(!stage.isAnimating)
    }
  }

  @Test func `the parts of a combined transition end each in its own time`() {
    let model = Model()
    model.shows = true
    let stage = stage(
      model,
      .opacity.animation(oneSecond).combined(with: .offset(x: 8).animation(.linear(duration: 2))))
    model.shows = false
    _ = stage.ops(at: 0)
    #expect(
      stage.ops(at: 1)
        == drawnMiddle(opacity: 0, in: Rect(x: 80, y: 90, width: 44, height: 20), x: 4))
    #expect(stage.ops(at: 2) == [])
    #expect(!stage.isAnimating)
  }

  @Test func `identity, a nil animation and a distance that is not finite run nothing`() {
    for transition in [
      AnyTransition.identity, .opacity.animation(nil), .offset(x: .infinity), .scale(scale: .nan),
    ] {
      let model = Model()
      let stage = stage(model, transition)
      withAnimation(oneSecond) { model.shows = true }
      #expect(stage.ops() == drawnMiddle())
      #expect(!stage.isAnimating)
      withAnimation(oneSecond) { model.shows = false }
      #expect(stage.ops() == [])
      #expect(!stage.isAnimating)
    }
  }

  @Test func `a new id takes the old view away and brings the new one`() {
    let model = Model()
    let stage = Stage(model) { Middle().id($0.value).transition(.opacity) }
    withAnimation(oneSecond) { model.value = 1 }
    _ = stage.ops(at: 0)
    #expect(opacities(stage.ops(at: 0.25)) == [0.75, 0.25])
    #expect(stage.ops(at: 1) == drawnMiddle())
  }

  @Test func `a transition inside a group, a body and modifiers that lay nothing out is found`() {
    let model = Model()
    let stage = Stage(model) { model in
      if model.shows {
        Group {
          Middle().transition(.opacity)
          Color.blue
        }.onAppear {}.transaction { $0.animation = .linear(duration: 2) }
      }
    }
    withAnimation(oneSecond) { model.shows = true }
    _ = stage.ops(at: 0)
    #expect(opacities(stage.ops(at: 1)) == [0.5])
    _ = stage.ops(at: 2)
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 3)
    // What has no transition is gone at once.
    #expect(stage.ops(at: 4) == drawnMiddle(opacity: 0.5))
    #expect(stage.ops(at: 5) == [])
  }

  @Test func `a view there from the start, one inside an inserted stack and a list's row just are`()
  {
    let shown = Model()
    shown.shows = true
    withAnimation(oneSecond) {
      let stage = stage(shown, .opacity.animation(oneSecond))
      #expect(stage.ops() == drawnMiddle())
      #expect(!stage.isAnimating)
    }

    let model = Model()
    let nested = Stage(model) { model in
      if model.shows { VStack { Middle().transition(.opacity) } }
    }
    withAnimation(oneSecond) { model.shows = true }
    #expect(nested.ops() == drawnMiddle())
    withAnimation(oneSecond) { model.shows = false }
    #expect(nested.ops() == [])
    #expect(!nested.isAnimating)

    let list = Stage(Model()) { _ in
      VirtualizedList(0..<1000, id: \.self, rowHeight: 50) { _ in
        Middle().transition(.opacity.animation(oneSecond))
      }
    }
    let before = list.nodeCount
    #expect(
      list.graph.sendScroll(
        surface: list.surface, deltaX: 0, deltaY: 5000, at: Point(x: 100, y: 100)))
    #expect(opacities(list.ops()) == [])
    #expect(!list.isAnimating)
    #expect(abs(list.nodeCount - before) < 20)
  }
}

// MARK: - Exiting nodes

/// A focusable text field that counts its presses.
@MainActor
private struct Field: CustomPrimitiveView {
  let model: Model

  var isFocusable: Bool { true }
  var acceptsTextInput: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    middle.size
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .red)]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .textField, label: "Field", bounds: frame)
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .pressed = action { model.pressed += 1 }
    if case .cancelled = action { model.pressesCancelled += 1 }
  }

  func handleTextInputEnded() { model.textInputsEnded += 1 }

  func textInputCaretRect(
    in frame: Rect, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Rect? {
    frame
  }
}

/// Draws a square for each time its `@State` was changed.
@MainActor
private struct StatefulView: View {
  @State private var count = 1
  let expose: @MainActor (Binding<Int>) -> Void

  var body: some View {
    ZStack { ForEach(0..<count, id: \.self) { _ in Middle() } }.onAppear { expose($count) }
  }
}

/// Equal to every other, so that an update of the view around it passes it over, and draws its `@State`.
@MainActor
private struct AlikeView: View, @MainActor Equatable {
  @State private var count = 1
  let expose: @MainActor (Binding<Int>) -> Void

  var body: some View {
    ZStack { ForEach(0..<count, id: \.self) { _ in Middle() } }.onAppear { expose($count) }
  }

  static func == (lhs: AlikeView, rhs: AlikeView) -> Bool { true }
}

/// Reads its binding as it draws, as a control does.
@MainActor
private struct BoundBar: CustomPrimitiveView {
  let width: Binding<Int>

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: Double(width.wrappedValue), height: 10)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(Rect(x: 0, y: 0, width: Double(width.wrappedValue), height: 10), .red)]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Bar", bounds: frame)
  }
}

@MainActor
@Suite struct ExitingNodeTests {
  /// A view that counts its coming and going in `model`.
  private func counted(_ model: Model) -> some View {
    Middle().onAppear { model.appeared += 1 }.onDisappear { model.disappeared += 1 }
  }

  @Test func `an exiting view is drawn, and neither pressed, focused, typed in nor read`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows { Field(model: model).transition(.opacity) }
    }
    let (graph, surface) = (stage.graph, stage.surface)
    func press() {
      graph.sendPointerEvent(
        surface: surface,
        .down(button: .primary, position: Point(x: 100, y: 100), timestamp: 0))
      graph.sendPointerEvent(
        surface: surface, .up(button: .primary, position: Point(x: 100, y: 100), timestamp: 0))
    }
    press()
    #expect(model.pressed == 1)
    #expect(graph.focusedID(for: surface) != nil)
    #expect(graph.activeTextInputCaretRect(for: surface) != nil)
    #expect(graph.accessibilityTree(for: surface)?.children.count == 1)

    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    #expect(model.textInputsEnded == 1)
    #expect(stage.ops(at: 0.5) == drawnMiddle(opacity: 0.5))
    press()
    #expect(model.pressed == 1)
    #expect(graph.focusedID(for: surface) == nil)
    graph.sendKey(surface: surface, .tab)
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)
    #expect(graph.accessibilityTree(for: surface)?.children.isEmpty == true)
  }

  @Test func `an exiting view keeps its frame behind the siblings laid out without it`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      VStack(spacing: 0) {
        if model.shows { Middle().transition(.opacity) }
        Color.blue.frame(width: 40, height: 20)
      }
    }
    let above = Rect(x: 80, y: 80, width: 40, height: 20)
    #expect(fills(stage.ops()) == [above, Rect(x: 80, y: 100, width: 40, height: 20)])
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    #expect(
      stage.ops(at: 0.5) == [
        .saveLayer(bounds: above, opacity: 0.5), .fillRect(above, .red), .restore,
        .fillRect(middle, .blue),
      ])
    #expect(stage.ops(at: 1) == [.fillRect(middle, .blue)])
  }

  @Test func `an exiting row is drawn behind the other rows of its ForEach`() {
    let model = Model()
    model.items = [0, 1, 2]
    let stage = Stage(model) { model in
      ZStack {
        ForEach(model.items, id: \.self) { item in
          Color.red.frame(width: 40 + 20 * Double(item), height: 20).transition(.opacity)
        }
      }
    }
    withAnimation(oneSecond) { model.items = [0, 2] }
    _ = stage.ops(at: 0)
    let wide = Rect(x: 70, y: 90, width: 60, height: 20)
    let widest = Rect(x: 60, y: 90, width: 80, height: 20)
    #expect(
      stage.ops(at: 0.5) == [
        .saveLayer(bounds: wide, opacity: 0.5), .fillRect(wide, .red), .restore,
        .fillRect(middle, .red), .fillRect(widest, .red),
      ])
    #expect(stage.ops(at: 1) == [.fillRect(middle, .red), .fillRect(widest, .red)])
  }

  @Test func `an exiting view stays as it was last drawn whatever its model becomes`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows {
        ModelView(model: model) { $0.color.frame(width: 40, height: 20) }.transition(.opacity)
      }
    }
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    model.color = .blue
    #expect(stage.ops(at: 0.5) == drawnMiddle(opacity: 0.5))

    // Back again, it follows its model as before.
    withAnimation(oneSecond) { model.shows = true }
    #expect(stage.ops(at: 1.5) == [.fillRect(middle, .blue)])
    model.color = .red
    #expect(stage.ops() == drawnMiddle())
  }

  @Test func `an exiting control does not read its binding, whose element may be gone`() {
    let model = Model()
    model.items = [30]
    let stage = Stage(model) { model in
      ZStack {
        ForEach(Array(model.items.indices), id: \.self) { index in
          BoundBar(width: Binding(get: { model.items[index] }, set: { model.items[index] = $0 }))
            .transition(.opacity)
        }
      }
    }
    withAnimation(oneSecond) { model.items = [] }
    _ = stage.ops(at: 0)
    #expect(fills(stage.ops(at: 0.5)) == [Rect(x: 0, y: 0, width: 30, height: 10)])
    #expect(stage.ops(at: 1) == [])
  }

  @Test func `a control that exits while it is pressed is told that the press is over`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows { Field(model: model).transition(.opacity) }
    }
    stage.graph.sendPointerEvent(
      surface: stage.surface,
      .down(button: .primary, position: Point(x: 100, y: 100), timestamp: 0))
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops()
    #expect(model.pressesCancelled == 1)
  }

  @Test func `a view equal to itself before it exited shows the state it was given meanwhile`()
    throws
  {
    let model = Model()
    model.shows = true
    var exposed: Binding<Int>?
    let stage = Stage(model) { model in
      if model.shows { AlikeView { exposed = $0 }.transition(.opacity) }
    }
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    try #require(exposed).wrappedValue = 2
    #expect(fills(stage.ops(at: 0.5)).count == 1)
    model.shows = true
    #expect(fills(stage.ops()).count == 2)
  }

  @Test func `a view that exits goes on as the group around it is taken away under an animation`() {
    for (animation, drawn) in [(oneSecond, [0.25, 0.5]), (nil, [])] {
      let model = Model()
      model.shows = true
      model.items = [1]
      let stage = Stage(model) { model in
        if model.shows {
          Group {
            if !model.items.isEmpty { Middle().transition(.opacity) }
            Middle().transition(.opacity)
          }
        }
      }
      withAnimation(oneSecond) { model.items = [] }
      _ = stage.ops(at: 0)
      _ = stage.ops(at: 0.25)
      withAnimation(animation) { model.shows = false }
      #expect(opacities(stage.ops(at: 0.75)) == drawn)
      #expect(stage.ops(at: 1.25) == [])
      #expect(!stage.isAnimating)
    }
  }

  @Test func `animation with a value runs the transitions inside it`() {
    let model = Model()
    let stage = Stage(model) { model in
      Group { if model.shows { Middle().transition(.opacity) } }
        .animation(oneSecond, value: model.shows)
    }
    model.shows = true
    _ = stage.ops(at: 0)
    #expect(opacities(stage.ops(at: 0.25)) == [0.25])
    _ = stage.ops(at: 1)
    model.shows = false
    _ = stage.ops(at: 2)
    #expect(opacities(stage.ops(at: 2.25)) == [0.75])
  }

  @Test func `an exiting view stays where it is as the view around it scrolls`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      ScrollView {
        ZStack(alignment: .top) {
          Color.blue.frame(width: 200, height: 1000)
          if model.shows { Middle().transition(.opacity) }
        }
      }
    }
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    stage.graph.sendScroll(
      surface: stage.surface, deltaX: 0, deltaY: 30, at: Point(x: 100, y: 100))
    // Middle stays in the frame it last had, over the view under it, as the stack draws them.
    #expect(
      fills(stage.ops(at: 0.5)) == [
        Rect(x: 0, y: -30, width: 200, height: 1000), Rect(x: 80, y: 0, width: 40, height: 20),
      ])
  }

  @Test func `what an exiting view presents is taken down at once`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows {
        Middle().popover(isPresented: .constant(true)) { counted(model) }.transition(.opacity)
      }
    }
    #expect(model.appeared == 1)
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    #expect(model.disappeared == 1)
    #expect(stage.ops(at: 0.5) == drawnMiddle(opacity: 0.5))
  }

  @Test func `a view removed before it was ever laid out is gone at once`() {
    let model = Model()
    let stage = Stage(model) { model in
      if model.shows { counted(model).transition(.opacity.animation(oneSecond)) }
    }
    model.shows = true
    stage.graph.update()
    model.shows = false
    stage.graph.update()
    #expect(model.disappeared == 1)
    #expect(!stage.isAnimating)
  }

  @Test func `the task of an exiting view is cancelled when its transition is over`() async {
    let model = Model()
    model.shows = true
    let (ends, end) = AsyncStream.makeStream(of: Void.self)
    let stage = Stage(model) { model in
      if model.shows {
        Middle().task {
          await withTaskCancellationHandler {
            for await _ in AsyncStream<Void>.makeStream().stream {}
          } onCancel: {
            end.yield()
            end.finish()
          }
        }.transition(.opacity)
      }
    }
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    _ = stage.ops(at: 0.5)
    #expect(stage.isAnimating)
    _ = stage.ops(at: 1)
    // Only the cancellation ends the stream: where the task is not cancelled, the deadline ends it and the count
    // fails, instead of the test waiting for ever.
    let deadline = Task {
      try? await Task.sleep(for: .seconds(5))
      end.finish()
    }
    var ended = 0
    for await _ in ends { ended += 1 }
    deadline.cancel()
    #expect(ended == 1)
  }

  @Test func `an exiting view is unmounted once, when its transition is over`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows { counted(model).transition(.opacity) }
    }
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    _ = stage.ops(at: 0.9)
    #expect(model.disappeared == 0)
    #expect(stage.isAnimating)
    _ = stage.ops(at: 1)
    #expect(model.disappeared == 1)
    #expect(!stage.isAnimating)
  }

  @Test func `a removal without an animation keeps no exiting view, one in mid insertion included`()
  {
    for midInsertion in [false, true] {
      for transaction in [Transaction(), withoutAnimations] {
        let model = Model()
        let stage = Stage(model) { model in
          if model.shows { counted(model).transition(.opacity) }
        }
        let empty = stage.nodeCount
        withAnimation(oneSecond) { model.shows = true }
        _ = stage.ops(at: 0)
        _ = stage.ops(at: midInsertion ? 0.5 : 1)
        withTransaction(transaction) { model.shows = false }
        #expect(stage.ops() == [])
        #expect(stage.nodeCount == empty)
        #expect(model.disappeared == 1)
        #expect(!stage.isAnimating)
      }
    }
  }

  @Test func `a view removed in mid insertion goes from where it is`() {
    let model = Model()
    let stage = Stage(model) { model in
      if model.shows { Middle().transition(.opacity) }
    }
    withAnimation(oneSecond) { model.shows = true }
    _ = stage.ops(at: 0)
    #expect(opacities(stage.ops(at: 0.5)) == [0.5])
    withAnimation(oneSecond) { model.shows = false }
    #expect(opacities(stage.ops()) == [0.5])
    #expect(opacities(stage.ops(at: 1)) == [0.25])
    #expect(stage.ops(at: 1.5) == [])
    #expect(!stage.isAnimating)
  }

  @Test func `a view inserted again while it exits comes back from where it is with its state`()
    throws
  {
    let model = Model()
    model.shows = true
    var exposed: Binding<Int>?
    let stage = Stage(model) { model in
      if model.shows {
        StatefulView { exposed = $0 }
          .onAppear { model.appeared += 1 }.onDisappear { model.disappeared += 1 }
          .transition(.opacity)
      }
    }
    try #require(exposed).wrappedValue = 2
    _ = stage.ops()
    let count = stage.nodeCount
    for start in [0.0, 10.0] {
      withAnimation(oneSecond) { model.shows = false }
      _ = stage.ops(at: start)
      #expect(opacities(stage.ops(at: start + 0.5)) == [0.5])
      withAnimation(oneSecond) { model.shows = true }
      #expect(opacities(stage.ops()) == [0.5])
      #expect(stage.nodeCount == count)
      #expect(opacities(stage.ops(at: start + 1)) == [0.75])
      #expect(stage.ops(at: start + 1.5) == [.fillRect(middle, .red), .fillRect(middle, .red)])
      #expect(!stage.isAnimating)
    }
    #expect(stage.nodeCount == count)
    #expect(model.appeared == 1)
    #expect(model.disappeared == 0)
  }

  @Test func `a view inserted again without an animation is there at once`() {
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      if model.shows { Middle().transition(.opacity) }
    }
    let count = stage.nodeCount
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops(at: 0)
    #expect(opacities(stage.ops(at: 0.5)) == [0.5])
    model.shows = true
    #expect(stage.ops() == drawnMiddle())
    #expect(!stage.isAnimating)
    #expect(stage.nodeCount == count)
  }

  @Test func `a parent keeps its newest exiting views and drops the oldest beyond its bound`() {
    let bound = ViewGraph.maxExitingNodesPerParent
    #expect(bound == 32)
    let model = Model()
    model.items = Array(0..<50)
    var gone: [Int] = []
    let stage = Stage(model) { model in
      ZStack {
        ForEach(model.items, id: \.self) { item in
          Middle().onDisappear { gone.append(item) }.transition(.opacity)
        }
      }
    }
    withAnimation(oneSecond) { model.items = [] }
    _ = stage.ops(at: 0)
    #expect(gone == Array(0..<18))
    #expect(opacities(stage.ops(at: 0.5)) == Array(repeating: 0.5, count: bound))
    #expect(stage.ops(at: 1) == [])
    #expect(gone == Array(0..<50))
    #expect(!stage.isAnimating)
  }

  @Test func `exiting views whose tracks the ticker has no room for are unmounted at once`() {
    let limit = AnimationTicker().maxActiveTracks
    let model = Model()
    model.shows = true
    let stage = Stage(model) { model in
      let shows = model.shows
      ZStack {
        ForEach(0..<(limit + 20), id: \.self) { _ in
          ZStack { if shows { counted(model).transition(.opacity) } }
        }
      }
    }
    withAnimation(oneSecond) { model.shows = false }
    _ = stage.ops()
    #expect(model.disappeared == 20)
    _ = stage.ops(at: 0)
    #expect(opacities(stage.ops(at: 0.5)).count == limit)
    #expect(stage.ops(at: 1) == [])
    #expect(model.disappeared == limit + 20)
  }

  @Test func `a parent taken away takes its exiting views with it`() {
    let model = Model()
    model.shows = true
    model.items = [1]
    let stage = Stage(model) { model in
      if model.shows {
        ZStack { ForEach(model.items, id: \.self) { _ in counted(model).transition(.opacity) } }
      }
    }
    withAnimation(oneSecond) { model.items = [] }
    _ = stage.ops(at: 0)
    #expect(model.disappeared == 0)
    withAnimation(oneSecond) { model.shows = false }
    #expect(stage.ops() == [])
    #expect(model.disappeared == 1)
    #expect(!stage.isAnimating)
  }
}
