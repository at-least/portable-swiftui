public import SwiftOneUI

/// A declarative macOS 15 Sequoia switch or checkbox backed by `SequoiaToggleRenderer`.
@MainActor
public struct Toggle: CustomPrimitiveView {
  public var title: String
  public var isOn: Binding<Bool>
  public var style: SequoiaToggleStyle?

  public init(
    _ title: String,
    isOn: Binding<Bool>,
    style: SequoiaToggleStyle? = nil
  ) {
    self.title = title
    self.isOn = isOn
    self.style = style
  }

  public var isFocusable: Bool { true }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let resolvedStyle = style ?? environment.toggleStyle
    let indicatorWidth =
      switch resolvedStyle {
      case .switch: metrics.switchWidth
      case .checkbox: metrics.checkboxSize
      }
    let labelWidth: Double
    if title.isEmpty {
      labelWidth = 0
    } else {
      let textStyle = TextStyle(
        families: theme.typography.families,
        size: metrics.fontSize,
        weight: .regular,
        color: theme.colors.labelPrimary)
      labelWidth = 6.0 + textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
    }
    return Size(width: indicatorWidth + labelWidth, height: metrics.height)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaToggleRenderer().render(
      label: title,
      isOn: isOn.wrappedValue,
      style: style ?? environment.toggleStyle,
      thumbProgress: nil,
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
    SequoiaToggleRenderer().render(
      label: title,
      isOn: isOn.wrappedValue,
      style: style ?? environment.toggleStyle,
      thumbProgress: nil,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment)
    ).accessibility
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      isOn.wrappedValue.toggle()
    }
  }

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    isOn.wrappedValue.toggle()
    return true
  }
}
