public import SwiftOneUI

/// A declarative macOS 15 Sequoia push button backed by `SequoiaButtonRenderer`.
@MainActor
public struct Button: CustomPrimitiveView {
  public var title: String
  public var style: SequoiaButtonStyle?
  public var action: @MainActor () -> Void

  public init(
    _ title: String,
    style: SequoiaButtonStyle? = nil,
    action: @escaping @MainActor () -> Void
  ) {
    self.title = title
    self.style = style
    self.action = action
  }

  public var isFocusable: Bool { true }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let textWidth: Double
    if title.isEmpty {
      textWidth = 0
    } else {
      let resolvedStyle = style ?? environment.buttonStyle
      let textStyle = TextStyle(
        families: theme.typography.families,
        size: metrics.fontSize,
        weight: titleWeight(for: resolvedStyle),
        color: theme.colors.labelPrimary)
      textWidth = textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
    }
    return Size(
      width: textWidth + metrics.horizontalPadding * 2,
      height: metrics.height)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaButtonRenderer().render(
      title: title,
      style: style ?? environment.buttonStyle,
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
    SequoiaButtonRenderer().render(
      title: title,
      style: style ?? environment.buttonStyle,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment)
    ).accessibility
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      self.action()
    }
  }

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    action()
    return true
  }

  private func titleWeight(for style: SequoiaButtonStyle) -> FontWeight {
    switch style {
    case .default: .semibold
    case .borderedProminent, .destructive: .medium
    case .bordered, .plain: .regular
    }
  }
}
