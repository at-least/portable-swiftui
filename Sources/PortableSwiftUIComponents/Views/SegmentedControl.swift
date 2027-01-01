public import PortableSwiftUI

/// A declarative macOS 15 Sequoia segmented control backed by `SequoiaSegmentedRenderer`.
@MainActor
public struct SegmentedControl: CustomPrimitiveView {
  public var label: String
  public var segments: [String]
  public var selectedIndex: Binding<Int>

  @State private var pressedIndex: Int?
  @State private var measurerBox = TextMeasurerBox()

  public init(
    label: String = "",
    segments: [String],
    selectedIndex: Binding<Int>
  ) {
    self.label = label
    self.segments = segments
    self.selectedIndex = selectedIndex
  }

  public var isFocusable: Bool { true }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    guard !segments.isEmpty else { return Size(width: 0, height: metrics.height) }

    let horizontalPad = SequoiaSegmentedRenderer.titlePadding(for: metrics)
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .medium,
      color: theme.colors.labelPrimary)
    let maxSegmentWidth =
      segments.map { title -> Double in
        let textWidth =
          title.isEmpty
          ? 0 : textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
        return textWidth + horizontalPad * 2
      }.max() ?? 0
    return Size(width: maxSegmentWidth * Double(segments.count), height: metrics.height)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaSegmentedRenderer().render(
      label: label,
      segments: segments,
      selectedIndex: selectedIndex.wrappedValue,
      hoveredIndex: nil,
      pressedIndex: interaction.isPressed && !interaction.isDisabled ? pressedIndex : nil,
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
    SequoiaSegmentedRenderer().render(
      label: label,
      segments: segments,
      selectedIndex: selectedIndex.wrappedValue,
      hoveredIndex: nil,
      pressedIndex: interaction.isPressed && !interaction.isDisabled ? pressedIndex : nil,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer
    ).accessibility
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
    let renderer = SequoiaSegmentedRenderer()
    switch action {
    case .pressed(_, .primary, let position, _):
      pressedIndex = renderer.segmentIndex(at: position, count: segments.count, in: frame)
    case .dragged(_, .primary, let position, let isInside):
      pressedIndex =
        isInside ? renderer.segmentIndex(at: position, count: segments.count, in: frame) : nil
    case .clicked(_, .primary, let position, _):
      pressedIndex = nil
      if let index = renderer.segmentIndex(at: position, count: segments.count, in: frame) {
        selectedIndex.wrappedValue = index
      }
    case .released(_, .primary, _, _), .cancelled(_, .primary):
      pressedIndex = nil
    default:
      break
    }
  }

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard !segments.isEmpty else { return false }
    switch key {
    case .left:
      if segments.indices.contains(selectedIndex.wrappedValue) {
        selectedIndex.wrappedValue = max(0, selectedIndex.wrappedValue - 1)
      } else {
        selectedIndex.wrappedValue = segments.count - 1
      }
      return true
    case .right:
      if segments.indices.contains(selectedIndex.wrappedValue) {
        selectedIndex.wrappedValue = min(segments.count - 1, selectedIndex.wrappedValue + 1)
      } else {
        selectedIndex.wrappedValue = 0
      }
      return true
    default:
      return false
    }
  }
}
