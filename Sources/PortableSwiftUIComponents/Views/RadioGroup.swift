public import PortableSwiftUI

/// A declarative macOS 15 Sequoia radio group backed by `SequoiaRadioGroupRenderer`.
@MainActor
public struct RadioGroup: CustomPrimitiveView {
  public var label: String
  public var options: [SequoiaRadioOption]
  public var selection: Binding<String>
  public var axis: SequoiaRadioAxis
  public var spacing: Double

  @State private var pressedID: String?
  @State private var measurerBox = TextMeasurerBox()

  public init(
    label: String = "",
    options: [SequoiaRadioOption],
    selection: Binding<String>,
    axis: SequoiaRadioAxis = .vertical,
    spacing: Double = 6
  ) {
    self.label = label
    self.options = options
    self.selection = selection
    self.axis = axis
    self.spacing = spacing
  }

  public var isFocusable: Bool { true }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    guard !options.isEmpty else { return Size(width: 0, height: 0) }
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: theme.colors.labelPrimary)
    let gap = max(0, spacing)
    let itemHeight = metrics.height
    let maxItemWidth =
      options.map { option -> Double in
        if option.label.isEmpty {
          return metrics.checkboxSize
        }
        let width = textMeasurer.measure(option.label, style: textStyle, proposedWidth: nil).width
        return metrics.checkboxSize + 6.0 + width
      }.max() ?? 0
    let totalGap = gap * Double(max(0, options.count - 1))

    switch axis {
    case .vertical:
      return Size(
        width: maxItemWidth,
        height: Double(options.count) * itemHeight + totalGap)
    case .horizontal:
      return Size(
        width: Double(options.count) * maxItemWidth + totalGap,
        height: itemHeight)
    }
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaRadioGroupRenderer().render(
      label: label,
      options: options,
      selectedID: selection.wrappedValue,
      hoveredID: nil,
      pressedID: interaction.isPressed && !interaction.isDisabled ? pressedID : nil,
      focusedID: nil,
      axis: axis,
      spacing: spacing,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer
    ).drawOps
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    SequoiaRadioGroupRenderer().render(
      label: label,
      options: options,
      selectedID: selection.wrappedValue,
      hoveredID: nil,
      pressedID: interaction.isPressed && !interaction.isDisabled ? pressedID : nil,
      focusedID: nil,
      axis: axis,
      spacing: spacing,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer
    ).accessibility
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
    let renderer = SequoiaRadioGroupRenderer()
    switch action {
    case .pressed(_, .primary, let position, _):
      pressedID = enabledOptionID(at: position, in: frame, renderer: renderer)
    case .dragged(_, .primary, let position, let isInside):
      pressedID = isInside ? enabledOptionID(at: position, in: frame, renderer: renderer) : nil
    case .clicked(_, .primary, let position, _):
      pressedID = nil
      if let optionID = enabledOptionID(at: position, in: frame, renderer: renderer) {
        selection.wrappedValue = optionID
      }
    case .released(_, .primary, _, _), .cancelled(_, .primary):
      pressedID = nil
    default:
      break
    }
  }

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    let delta: Int
    switch key {
    case .down, .right: delta = 1
    case .up, .left: delta = -1
    default: return false
    }
    let enabled = options.filter { !$0.isDisabled }
    guard !enabled.isEmpty else { return false }
    if let currentIndex = enabled.firstIndex(where: { $0.id == selection.wrappedValue }) {
      let nextIndex = (currentIndex + delta + enabled.count) % enabled.count
      selection.wrappedValue = enabled[nextIndex].id
    } else {
      selection.wrappedValue = delta > 0 ? enabled[0].id : enabled[enabled.count - 1].id
    }
    return true
  }

  private func enabledOptionID(
    at position: Point,
    in frame: Rect,
    renderer: SequoiaRadioGroupRenderer
  ) -> String? {
    guard
      let index = renderer.optionIndex(
        at: position,
        count: options.count,
        axis: axis,
        spacing: spacing,
        in: frame),
      options.indices.contains(index),
      !options[index].isDisabled
    else {
      return nil
    }
    return options[index].id
  }
}
