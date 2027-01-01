public import PortableSwiftUI

/// A macOS 15 Sequoia switch or checkbox that shows `isOn` and flips it when clicked, or pressed with Space or
/// Return while it has the keyboard focus.
///
/// How it looks comes from `toggleStyle(_:)` in its environment, `.switch` where none is set.
///
/// A label that is one `Text` is drawn by `SequoiaToggleRenderer` beside the indicator in one
/// place: before a switch, after a checkbox. A label of any other view is laid out the same way,
/// `SequoiaToggleRenderer.switchLabelGap` before a switch or `SequoiaToggleRenderer.labelGap` after
/// a checkbox, and a click on it flips the toggle too.
@MainActor
public struct Toggle<Label: View>: View {
  public var isOn: Binding<Bool>
  public var label: Label

  @Environment(\.toggleStyle) private var toggleStyle

  public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
    self.isOn = isOn
    self.label = label()
  }

  public var body: some View {
    if let text = label as? Text {
      TitleToggle(title: text.content, isOn: isOn)
    } else if toggleStyle == .switch {
      HStack(spacing: SequoiaToggleRenderer.switchLabelGap) {
        togglingLabel
        ToggleIndicator(isOn: isOn)
      }
    } else {
      HStack(spacing: SequoiaToggleRenderer.labelGap) {
        ToggleIndicator(isOn: isOn)
        togglingLabel
      }
    }
  }

  private var togglingLabel: some View {
    label.onTapGesture { isOn.wrappedValue.toggle() }
  }
}

extension Toggle where Label == Text {
  /// Creates a toggle titled `title`.
  public init(_ title: String, isOn: Binding<Bool>) {
    self.init(isOn: isOn) { Text(title) }
  }
}

/// The toggle whose label is one `Text`: `SequoiaToggleRenderer` draws the indicator and the title beside it in one
/// place. The golden images of the controls are of this drawing.
@MainActor
struct TitleToggle: CustomPrimitiveView {
  var title: String
  var isOn: Binding<Bool>

  @Environment(\.toggleStyle) private var toggleStyle
  @State private var measurerBox = TextMeasurerBox()

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let indicator =
      switch toggleStyle {
      case .switch: Size(width: metrics.switchWidth, height: metrics.switchHeight)
      case .checkbox: Size(width: metrics.checkboxSize, height: metrics.checkboxHeight)
      }
    let labelGap =
      toggleStyle == .switch ? SequoiaToggleRenderer.switchLabelGap : SequoiaToggleRenderer.labelGap
    let labelWidth: Double
    if title.isEmpty {
      labelWidth = 0
    } else {
      let textStyle = TextStyle(
        families: theme.typography.families,
        size: metrics.fontSize,
        weight: .regular,
        color: theme.colors.labelPrimary)
      labelWidth =
        labelGap + textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
    }
    return Size(width: indicator.width + labelWidth, height: indicator.height)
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
    if case .clicked(_, .primary, _, _) = action {
      isOn.wrappedValue.toggle()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    isOn.wrappedValue.toggle()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    SequoiaToggleRenderer().render(
      label: title,
      isOn: isOn.wrappedValue,
      style: toggleStyle,
      thumbProgress: nil,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer)
  }
}

/// The indicator of a toggle around a label of any other view: the switch or the checkbox alone, as
/// `SequoiaToggleRenderer` draws it with no title. It takes the pointer and the keys for the toggle.
@MainActor
struct ToggleIndicator: CustomPrimitiveView {
  var isOn: Binding<Bool>

  @Environment(\.toggleStyle) private var toggleStyle

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
    return switch toggleStyle {
    case .switch: Size(width: metrics.switchWidth, height: metrics.switchHeight)
    case .checkbox: Size(width: metrics.checkboxSize, height: metrics.checkboxHeight)
    }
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
    if case .clicked(_, .primary, _, _) = action {
      isOn.wrappedValue.toggle()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    isOn.wrappedValue.toggle()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    SequoiaToggleRenderer().render(
      label: "",
      isOn: isOn.wrappedValue,
      style: toggleStyle,
      thumbProgress: nil,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      // The indicator draws no label, so nothing is measured of it.
      textMeasurer: FixedWidthTextMeasurer())
  }
}
