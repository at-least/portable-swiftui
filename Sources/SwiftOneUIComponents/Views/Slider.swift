public import SwiftOneUI

/// A declarative macOS 15 Sequoia horizontal slider backed by `SequoiaSliderRenderer`.
@MainActor
public struct Slider: CustomPrimitiveView {
  public var label: String
  public var value: Binding<Double>
  public var range: ClosedRange<Double>
  public var step: Double?

  @Environment(\.controlSize) private var controlSize
  @Environment(\.sequoiaTheme) private var sequoiaTheme

  public init(
    _ label: String = "",
    value: Binding<Double>,
    in range: ClosedRange<Double> = 0...1,
    step: Double? = nil
  ) {
    self.label = label
    self.value = value
    self.range = range
    self.step = step
  }

  public var isFocusable: Bool { true }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 160.0
    return Size(width: width, height: max(metrics.height, metrics.sliderKnobDiameter))
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaSliderRenderer().render(
      label: label,
      value: value.wrappedValue,
      in: range,
      step: step,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment)
    ).drawOps
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    SequoiaSliderRenderer().render(
      label: label,
      value: value.wrappedValue,
      in: range,
      step: step,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment)
    ).accessibility
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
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

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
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
}
