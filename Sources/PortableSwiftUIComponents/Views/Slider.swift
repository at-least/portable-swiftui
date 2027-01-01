public import PortableSwiftUI

/// A macOS 15 Sequoia horizontal slider over `bounds`, showing `value` and setting it where the user drags the knob
/// or, while it has the keyboard focus, presses the arrow, Home and End keys. A `step`, where given, snaps the value
/// to its multiples; without one the arrow keys move it by a tenth of `bounds`.
///
/// `label` names the slider for accessibility and is drawn nowhere: a `Text` by its content, and a view of any other
/// type by nothing, as no text is read from it.
@MainActor
public struct Slider<Label: View>: View {
  public var value: Binding<Double>
  public var range: ClosedRange<Double>
  public var step: Double?
  public var label: Label

  public init(
    value: Binding<Double>,
    in bounds: ClosedRange<Double> = 0...1,
    @ViewBuilder label: () -> Label
  ) {
    self.value = value
    self.range = bounds
    self.step = nil
    self.label = label()
  }

  public init(
    value: Binding<Double>,
    in bounds: ClosedRange<Double> = 0...1,
    step: Double,
    @ViewBuilder label: () -> Label
  ) {
    self.value = value
    self.range = bounds
    self.step = step
    self.label = label()
  }

  public var body: some View {
    SliderControl(
      label: (label as? Text)?.content ?? "",
      value: value,
      range: range,
      step: step)
  }
}

extension Slider where Label == EmptyView {
  /// Creates a slider that accessibility names by nothing.
  public init(value: Binding<Double>, in bounds: ClosedRange<Double> = 0...1) {
    self.init(value: value, in: bounds) { EmptyView() }
  }

  /// Creates a slider that snaps to the multiples of `step` and that accessibility names by nothing.
  public init(value: Binding<Double>, in bounds: ClosedRange<Double> = 0...1, step: Double) {
    self.init(value: value, in: bounds, step: step) { EmptyView() }
  }
}

/// The slider itself, named `label` for accessibility: `SequoiaSliderRenderer` draws it in one place. The golden
/// images of the controls are of this drawing.
@MainActor
struct SliderControl: CustomPrimitiveView {
  var label: String
  var value: Binding<Double>
  var range: ClosedRange<Double>
  var step: Double?

  @Environment(\.controlSize) private var controlSize
  @Environment(\.sequoiaTheme) private var sequoiaTheme

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 160.0
    return Size(width: width, height: max(metrics.height, metrics.sliderKnobDiameter))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    render(frame: frame, environment: environment, interaction: interaction).drawOps
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    render(frame: frame, environment: environment, interaction: interaction).accessibility
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    switch action {
    case .pressed(_, .primary, let position, _),
      .dragged(_, .primary, let position, _),
      .released(_, .primary, let position, _):
      value.wrappedValue = SequoiaSliderRenderer().value(
        forPointerX: position.x,
        in: frame,
        range: range,
        step: step,
        size: controlSize,
        theme: sequoiaTheme)
    default:
      break
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    let renderer = SequoiaSliderRenderer()
    let increment: Double
    if let step, step > 0, step.isFinite {
      increment = step
    } else {
      let span = range.upperBound - range.lowerBound
      increment = span.isFinite && span > 0 ? span / 10.0 : 0
    }

    switch key {
    case .left:
      value.wrappedValue = renderer.clamp(value.wrappedValue - increment, in: range, step: step)
      return true
    case .right:
      value.wrappedValue = renderer.clamp(value.wrappedValue + increment, in: range, step: step)
      return true
    case .home:
      value.wrappedValue = renderer.clamp(range.lowerBound, in: range, step: step)
      return true
    case .end:
      value.wrappedValue = renderer.clamp(range.upperBound, in: range, step: step)
      return true
    default:
      return false
    }
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    SequoiaSliderRenderer().render(
      label: label,
      value: value.wrappedValue,
      in: range,
      step: step,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment))
  }
}
