public import PortableSwiftUI

/// A declarative macOS 15 Sequoia segmented control backed by `SequoiaSegmentedRenderer`.
///
/// A segment of `disabledSegments` is a disabled one: titled in the disabled label color, which a press, a click, or
/// Left or Right reaching it changes nothing; the arrows step over the disabled segments to the next that can be
/// picked, and stay where there is none.
@MainActor
public struct SegmentedControl: CustomPrimitiveView {
  public var label: String
  public var segments: [String]
  public var selectedIndex: Binding<Int>
  /// The indexes of the segments that are disabled; none by default.
  public var disabledSegments: Set<Int>

  @State private var pressedIndex: Int?
  @State private var measurerBox = TextMeasurerBox()

  public init(
    label: String = "",
    segments: [String],
    selectedIndex: Binding<Int>,
    disabledSegments: Set<Int> = []
  ) {
    self.label = label
    self.segments = segments
    self.selectedIndex = selectedIndex
    self.disabledSegments = disabledSegments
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
    render(frame: frame, environment: environment, interaction: interaction).drawOps
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    render(frame: frame, environment: environment, interaction: interaction).accessibility
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedSegmentedControl {
    SequoiaSegmentedRenderer().render(
      label: label,
      segments: segments,
      selectedIndex: selectedIndex.wrappedValue,
      hoveredIndex: nil,
      pressedIndex: interaction.isPressed && !interaction.isDisabled ? pressedIndex : nil,
      disabledSegments: disabledSegments,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer
    )
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
    let renderer = SequoiaSegmentedRenderer()
    // A disabled segment takes no press: the pressed highlight stays off it.
    func enabledSegmentIndex(at position: Point) -> Int? {
      renderer.segmentIndex(at: position, count: segments.count, in: frame).flatMap {
        disabledSegments.contains($0) ? nil : $0
      }
    }
    switch action {
    case .pressed(_, .primary, let position, _):
      pressedIndex = enabledSegmentIndex(at: position)
    case .dragged(_, .primary, let position, let isInside):
      pressedIndex = isInside ? enabledSegmentIndex(at: position) : nil
    case .clicked(_, .primary, let position, _):
      pressedIndex = nil
      if let index = enabledSegmentIndex(at: position) {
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
    let current = selectedIndex.wrappedValue
    switch key {
    case .left:
      // The segment before the current one that can be picked, the last one of them where no segment is current, and
      // the current one where there is none before it.
      if segments.indices.contains(current) {
        selectedIndex.wrappedValue =
          segments.indices.last { $0 < current && !disabledSegments.contains($0) } ?? current
      } else {
        selectedIndex.wrappedValue =
          segments.indices.last { !disabledSegments.contains($0) } ?? segments.count - 1
      }
      return true
    case .right:
      if segments.indices.contains(current) {
        selectedIndex.wrappedValue =
          segments.indices.first { $0 > current && !disabledSegments.contains($0) } ?? current
      } else {
        selectedIndex.wrappedValue =
          segments.indices.first { !disabledSegments.contains($0) } ?? 0
      }
      return true
    default:
      return false
    }
  }
}
