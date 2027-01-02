public import PortableSwiftUI

/// The looks of a `ProgressView`: a bar, or a spinner of radial ticks.
public enum SequoiaProgressStyle: String, CaseIterable, Hashable, Sendable {
  case linear
  case circular
}

/// The built-in look of a `ProgressView`, as `progressViewStyle(_:)` sets it for a subtree: a style says how a progress
/// view of it draws.
public protocol ProgressViewStyle: Sendable {
  /// How a `ProgressView` of this style draws.
  var resolved: SequoiaProgressStyle { get }
}

/// The style a `ProgressView` takes where none is set: `.automatic`, the bar of the macOS 15 Sequoia desktop.
public struct AutomaticProgressViewStyle: ProgressViewStyle {
  public init() {}

  public var resolved: SequoiaProgressStyle { .linear }
}

/// A bar that fills from its leading edge.
public struct LinearProgressViewStyle: ProgressViewStyle {
  public init() {}

  public var resolved: SequoiaProgressStyle { .linear }
}

/// A spinner: radial ticks around a circle, those of which the leading one is the most opaque stepping as the
/// indeterminate view turns.
public struct CircularProgressViewStyle: ProgressViewStyle {
  public init() {}

  public var resolved: SequoiaProgressStyle { .circular }
}

extension ProgressViewStyle where Self == AutomaticProgressViewStyle {
  /// The bar of the macOS 15 Sequoia desktop.
  public static var automatic: AutomaticProgressViewStyle { AutomaticProgressViewStyle() }
}

extension ProgressViewStyle where Self == LinearProgressViewStyle {
  /// A bar that fills from its leading edge.
  public static var linear: LinearProgressViewStyle { LinearProgressViewStyle() }
}

extension ProgressViewStyle where Self == CircularProgressViewStyle {
  /// A spinner of radial ticks.
  public static var circular: CircularProgressViewStyle { CircularProgressViewStyle() }
}

extension View {
  /// Sets the style of the `ProgressView` views of this view's subtree: `.automatic`, `.linear` or `.circular`. A
  /// `ProgressView` reads it from `EnvironmentValues.progressViewStyle`.
  public func progressViewStyle<S: ProgressViewStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.progressViewStyle, style.resolved)
  }
}

/// How the phase of an indeterminate `ProgressView` moves: `reconcileAnimations(in:)` starts a track of the
/// primitive's own under `ProgressView.indeterminatePhaseTrackID` as the view mounts, a linear sweep from 0 to 1
/// repeated for as long as the view is mounted, which the surface's ticker advances, and cancels it as the view turns
/// determinate or is unmounted. The phase is read back from `PrimitiveInteractionState.animationValues` under the same
/// identifier: the bar's sweep crosses its track once a second and the spinner turns once a second, values chosen for
/// them, not ones measured in the macOS 15 Tart VM. A determinate view starts no track.
@MainActor
enum ProgressPhaseAnimation {
  static let sweep = Animation.linear(duration: 1).repeatForever(autoreverses: false)
}

/// A declarative macOS 15 Sequoia determinate or indeterminate progress indicator backed by
/// `SequoiaProgressRenderer`: a bar by default, or a spinner of radial ticks under `.circular`.
///
/// `value` out of `total` fills the bar, or the ticks of the spinner from its top clockwise; `nil` shows the
/// indeterminate sweep of the bar or the turning of the spinner, moving by itself from the moment the view mounts, as
/// `ProgressPhaseAnimation` says. The look comes from `progressViewStyle(_:)` in the environment, `.automatic` where
/// none is set, which is the bar, or from `style` where the view was given one. The view draws no label: `label` is
/// what assistive technology reads, whether `labelsHidden()` hides the labels of the subtree or not, and a label given
/// as a view is one `Text`.
@MainActor
public struct ProgressView: CustomPrimitiveView {
  /// The identifier the phase of the indeterminate sweep and of the spinner is read under, `0...1` over one sweep
  /// or one turn, from `PrimitiveInteractionState.animationValues`: the track `ProgressPhaseAnimation` keeps running
  /// under it while the view is indeterminate.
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
    switch resolvedStyle(in: environment) {
    case .linear:
      let theme = resolvedSequoiaTheme(in: environment)
      let metrics = theme.metrics(for: environment.controlSize)
      let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 160.0
      return Size(width: width, height: metrics.progressHeight)
    case .circular:
      // A spinner is of its own size, whatever it is proposed.
      let side = SequoiaProgressRenderer.spinnerDiameter(for: environment.controlSize)
      return Size(width: side, height: side)
    }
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

  /// Keeps the phase of an indeterminate view moving, as `ProgressPhaseAnimation` says; a determinate view has no
  /// track.
  public func reconcileAnimations(in context: PrimitiveAnimationContext) {
    guard value == nil else {
      context.cancel(key: Self.indeterminatePhaseTrackID.rawValue)
      return
    }
    context.start(
      key: Self.indeterminatePhaseTrackID.rawValue, from: 0, to: 1,
      animation: ProgressPhaseAnimation.sweep)
  }

  /// The look the view draws with: its own `style` where it has one, and else the one of its environment.
  private func resolvedStyle(in environment: EnvironmentValues) -> SequoiaProgressStyle {
    style ?? environment.progressViewStyle
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    let value = resolvedProgressValue(interaction: interaction)
    let size = environment.controlSize
    let appearsActive = interaction.appearsActive
    let theme = resolvedSequoiaTheme(in: environment)
    switch resolvedStyle(in: environment) {
    case .linear:
      return SequoiaProgressRenderer().render(
        label: label,
        value: value,
        size: size,
        appearsActive: appearsActive,
        frame: frame,
        theme: theme)
    case .circular:
      return SequoiaProgressRenderer().renderCircular(
        label: label,
        value: value,
        size: size,
        appearsActive: appearsActive,
        frame: frame,
        theme: theme)
    }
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
