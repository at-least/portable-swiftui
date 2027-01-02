public import PortableSwiftUI

/// A macOS 15 Sequoia switch or checkbox that shows `isOn` and flips it when clicked, or pressed with Space or
/// Return while it has the keyboard focus.
///
/// How it looks comes from `toggleStyle(_:)` in its environment, `.switch` where none is set. The thumb of a switch
/// slides from where it is to the end `isOn` names as the binding changes, by `ToggleThumbAnimation`; a checkbox
/// changes at once, as macOS 15.7.7 draws no slide in it. A toggle mounts at rest, its thumb at that end, and rests
/// again once the thumb arrives.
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
    // Read here, under observation, so that a value held by an observed model marks this view as the binding
    // changes and the view is reconciled: its thumb then slides, by `ToggleThumbAnimation`, from where it is.
    let _ = isOn.wrappedValue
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

/// How the thumb of a switch moves: a track of the primitive's own, which `reconcileAnimations(in:)` starts where a
/// reconcile finds `isOn` other than the one before it did, from where the thumb is to the end `isOn` names, and leaves
/// alone where they agree, so that a reconcile for another reason costs the spring nothing. A toggle mounts with no
/// track, and one bound to a value nothing observes is never reconciled as it flips: its thumb is drawn where
/// `SequoiaToggleRenderer` puts it for `isOn`, as it is wherever the track is for another value than `isOn` holds, by
/// `thumbProgress(isOn:memory:in:)`. A switch changed to a checkbox loses its track. The spring is the value chosen for
/// it, not one measured in the macOS 15 Tart VM.
@MainActor
public enum ToggleThumbAnimation {
  /// The key of the track of the thumb under the toggle's node, whose value `PrimitiveInteractionState.animationValues`
  /// holds for the toggle under `AnimationTrackID(track)`.
  public static let track = "thumb"
  /// The spring the thumb slides with.
  public static let animation = Animation.smooth(duration: 0.25)

  /// Starts, keeps or ends the track of the thumb of a toggle bound to `isOn`, drawn as `style`.
  static func reconcile(
    isOn: Binding<Bool>, style: SequoiaToggleStyle, memory: ToggleThumbMemory,
    in context: PrimitiveAnimationContext
  ) {
    let current = isOn.wrappedValue
    let previous = memory.reconciledIsOn
    memory.reconciledIsOn = current
    guard style == .switch else {
      context.cancel(key: track)
      return
    }
    guard let previous, previous != current else { return }
    // Drawn at this end already, by a frame no reconcile came before: there is nothing to slide.
    guard memory.drawnIsOn != current else {
      context.cancel(key: track)
      return
    }
    context.start(
      key: track, from: context.value(for: track) ?? (previous ? 1 : 0), to: current ? 1 : 0,
      animation: animation)
  }

  /// The progress of the thumb to draw with, `0` off and `1` on: the track's value where the node has one for the
  /// value `isOn` holds, else `nil`, which leaves the thumb at the end `isOn` names.
  static func thumbProgress(
    isOn: Bool, memory: ToggleThumbMemory, in interaction: PrimitiveInteractionState
  ) -> Double? {
    guard memory.reconciledIsOn == isOn else { return nil }
    return interaction.animationValues[AnimationTrackID(track)]
  }
}

/// What a switch keeps between its reconciles and its frames. A reference, so that writing it marks nothing.
@MainActor
final class ToggleThumbMemory {
  /// `isOn` as the last reconcile found it; `nil` before the first.
  var reconciledIsOn: Bool?
  /// `isOn` as the last frame drew it; `nil` before the first.
  var drawnIsOn: Bool?
}

/// The toggle whose label is one `Text`: `SequoiaToggleRenderer` draws the indicator and the title beside it in one
/// place. The golden images of the controls are of this drawing, at rest.
@MainActor
struct TitleToggle: CustomPrimitiveView {
  var title: String
  var isOn: Binding<Bool>

  @Environment(\.toggleStyle) private var toggleStyle
  @State private var measurerBox = TextMeasurerBox()
  @State private var thumb = ToggleThumbMemory()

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
    thumb.drawnIsOn = isOn.wrappedValue
    return render(frame: frame, environment: environment, interaction: interaction).drawOps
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

  func reconcileAnimations(in context: PrimitiveAnimationContext) {
    ToggleThumbAnimation.reconcile(isOn: isOn, style: toggleStyle, memory: thumb, in: context)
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
      thumbProgress: ToggleThumbAnimation.thumbProgress(
        isOn: isOn.wrappedValue, memory: thumb, in: interaction),
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer)
  }
}

/// The indicator of a toggle around a label of any other view: the switch or the checkbox alone, as
/// `SequoiaToggleRenderer` draws it with no title, its thumb sliding as `ToggleThumbAnimation` says. It takes the
/// pointer and the keys for the toggle.
@MainActor
struct ToggleIndicator: CustomPrimitiveView {
  var isOn: Binding<Bool>

  @Environment(\.toggleStyle) private var toggleStyle
  @State private var thumb = ToggleThumbMemory()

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
    thumb.drawnIsOn = isOn.wrappedValue
    return render(frame: frame, environment: environment, interaction: interaction).drawOps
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

  func reconcileAnimations(in context: PrimitiveAnimationContext) {
    ToggleThumbAnimation.reconcile(isOn: isOn, style: toggleStyle, memory: thumb, in: context)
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
      thumbProgress: ToggleThumbAnimation.thumbProgress(
        isOn: isOn.wrappedValue, memory: thumb, in: interaction),
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      // The indicator draws no label, so nothing is measured of it.
      textMeasurer: FixedWidthTextMeasurer())
  }
}
