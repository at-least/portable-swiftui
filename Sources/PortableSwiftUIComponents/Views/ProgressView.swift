public import PortableSwiftUI

/// Visual styles for `ProgressView`.
public enum SequoiaProgressStyle: String, CaseIterable, Hashable, Sendable {
  case linear
}

/// A declarative macOS 15 Sequoia determinate or indeterminate progress indicator backed by
/// `SequoiaProgressRenderer`.
///
/// `value` out of `total` fills the bar; `nil` shows the indeterminate sweep, whose phase
/// `PrimitiveInteractionState.animationValues` holds under `indeterminatePhaseTrackID`. The bar draws
/// no title: `label` is what assistive technology reads, and a label given as a view is one `Text`.
@MainActor
public struct ProgressView: CustomPrimitiveView {
  /// Animation track identifier read for indeterminate sweep phase (`0...1`).
  public static let indeterminatePhaseTrackID = AnimationTrackID("sequoia.progress.indeterminate")

  public var label: String
  public var value: Double?
  public var total: Double
  public var style: SequoiaProgressStyle?

  public init(
    _ label: String = "",
    value: Double? = nil,
    total: Double = 1.0,
    style: SequoiaProgressStyle? = nil
  ) {
    self.label = label
    self.value = value
    self.total = total
    self.style = style
  }

  /// Creates an indeterminate progress view with no label.
  public init() {
    self.init("", value: nil)
  }

  /// Creates an indeterminate progress view whose label assistive technology reads as `title`.
  public init(_ title: String) {
    self.init(title, value: nil)
  }

  /// Creates a progress view with no label that is `value` of the way to `total`; `nil` shows the
  /// indeterminate sweep.
  public init(value: Double?, total: Double = 1.0) {
    self.init("", value: value, total: total)
  }

  /// Creates a progress view whose label is the one `Text` of `label`, that is `value` of the way
  /// to `total`; `nil` shows the indeterminate sweep.
  public init(value: Double?, total: Double = 1.0, @ViewBuilder label: () -> Text) {
    self.init(label().content, value: value, total: total)
  }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 160.0
    return Size(width: width, height: metrics.progressHeight)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaProgressRenderer().render(
      label: label,
      value: resolvedProgressValue(interaction: interaction),
      size: environment.controlSize,
      appearsActive: interaction.appearsActive,
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment)
    ).drawOps
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    SequoiaProgressRenderer().render(
      label: label,
      value: resolvedProgressValue(interaction: interaction),
      size: environment.controlSize,
      appearsActive: interaction.appearsActive,
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment)
    ).accessibility
  }

  private func resolvedProgressValue(
    interaction: PrimitiveInteractionState
  ) -> SequoiaProgressValue {
    guard let value else {
      return .indeterminate(phase: interaction.animationValues[Self.indeterminatePhaseTrackID] ?? 0)
    }
    guard total > 0 && total.isFinite else {
      return .determinate(0)
    }
    return .determinate(value / total)
  }
}
