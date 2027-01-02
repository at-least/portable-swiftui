public import PortableSwiftUI

/// A macOS 15 Sequoia push button that runs `action` when clicked, or pressed with Space or Return while it has the
/// keyboard focus.
///
/// How it looks comes from `buttonStyle(_:)` in its environment, `.bordered` where none is set, one of the
/// `SequoiaButtonStyle` looks; `role` marks a button whose action the user may regret (`.destructive`), which
/// `SequoiaButtonStyle` says the look of. A style of your own, a `ButtonStyle`, is set on the button itself by
/// `buttonStyle(_:)` on `Button`, and the views its `makeBody(configuration:)` returns are the button.
///
/// A label that is one `Text` is drawn by `SequoiaButtonRenderer` as the button's title, and the button is as wide as
/// that title and a button's padding. A label of any other view, or of several, is laid out in a row centered on the
/// button's middle, its views `buttonLabelSpacing` apart, with a button's horizontal padding on either side and at
/// least a button's height, with the button's chrome drawn behind it by `ButtonChrome`.
@MainActor
public struct Button<Label: View>: View {
  public var role: ButtonRole?
  public var action: @MainActor () -> Void
  public var label: Label

  @Environment(\.self) private var environment

  public init(
    role: ButtonRole? = nil,
    action: @escaping @MainActor () -> Void,
    @ViewBuilder label: () -> Label
  ) {
    self.role = role
    self.action = action
    self.label = label()
  }

  public var body: some View {
    if let text = label as? Text {
      TitleButton(title: text.content, role: role, action: action)
    } else {
      let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
      HStack(alignment: .center, spacing: buttonLabelSpacing) { label }
        .padding(.horizontal, metrics.buttonHorizontalPadding)
        .frame(minHeight: metrics.buttonHeight)
        .background { ButtonChrome(role: role, action: action) }
    }
  }
}

/// Between two views of a `Button`'s label of any other view than one `Text`, as a symbol and its title are: the value
/// chosen for it, not one measured in the macOS 15 Tart VM.
private let buttonLabelSpacing: Double = 4

extension Button where Label == Text {
  /// Creates a button titled `title`.
  public init(
    _ title: String,
    role: ButtonRole? = nil,
    action: @escaping @MainActor () -> Void
  ) {
    self.init(role: role, action: action) { Text(title) }
  }
}

extension Button {
  /// Styles this button with `style`, a style of your own: the views `style.makeBody(configuration:)` returns are
  /// the button, over its frame, which takes the pointer and the keys for it and runs its action, and is a button to
  /// assistive technology named by its label where that is one `Text`. `makeBody` is called again as the button is
  /// pressed and released, with `configuration.isPressed` as it is then. The style is generic over the label it is
  /// given, so `.buttonStyle(MyStyle())` names no type: `MyStyle<Label>` is found from the button's label.
  ///
  /// Unlike a `SequoiaButtonStyle`, which `View.buttonStyle(_:)` sets on any view for the buttons inside it, a style
  /// of your own is set on the `Button` itself, as it is part of the button's view.
  public func buttonStyle<S: ButtonStyle<Label>>(_ style: S) -> some View {
    StyledButton(label: label, role: role, action: action, style: style)
  }
}

/// A `Button` of a style of its own, `Style`: the views `Style.makeBody(configuration:)` returns, over a
/// `ButtonPressSurface` behind them that takes the pointer and the keys for the button, runs its action and tells
/// `isPressed` back, so that the style's views are made again as the button is pressed and released.
@MainActor
struct StyledButton<Label: View, Style: ButtonStyle<Label>>: View {
  var label: Label
  var role: ButtonRole?
  var action: @MainActor () -> Void
  var style: Style
  @State private var isPressed = false

  var body: some View {
    style.makeBody(
      configuration: ButtonStyleConfiguration(label: label, role: role, isPressed: isPressed)
    )
    .background {
      ButtonPressSurface(
        isPressed: $isPressed,
        action: action,
        accessibilityLabel: (label as? Text)?.content ?? "")
    }
  }
}

/// What takes the pointer, the keys and the accessibility of a button of a style of its own, behind the style's
/// views: it draws nothing but the focus ring a `SequoiaButtonStyle` button draws around itself while it has the
/// keyboard focus, is as large as the style's views, and keeps `isPressed` true from the press on it to the release,
/// and again while the held pointer is dragged back over it, as `ButtonStyleConfiguration.isPressed` says.
@MainActor
struct ButtonPressSurface: CustomPrimitiveView {
  var isPressed: Binding<Bool>
  var action: @MainActor () -> Void
  var accessibilityLabel: String

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let state = controlState(from: interaction)
    guard state.showsFocusRing else { return [] }
    let theme = resolvedSequoiaTheme(in: environment)
    let outset = theme.radii.focusRingOutset
    return [
      .strokeSquircle(
        Rect(
          x: frame.x - outset,
          y: frame.y - outset,
          width: frame.width + outset * 2,
          height: frame.height + outset * 2),
        cornerRadius: theme.radii.control(for: environment.controlSize) + outset,
        lineWidth: theme.radii.focusRingLineWidth,
        theme.colors.focusRing)
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .button,
      label: accessibilityLabel,
      value: nil,
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.press, .focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    switch action {
    case .pressed(_, .primary, _, _):
      isPressed.wrappedValue = true
    case .dragged(_, .primary, _, let isInside):
      isPressed.wrappedValue = isInside
    case .released(_, .primary, _, _), .cancelled(_, .primary):
      isPressed.wrappedValue = false
    case .clicked(_, .primary, _, _):
      self.action()
    default:
      break
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    action()
    return true
  }
}

/// The button whose label is one `Text`: `SequoiaButtonRenderer` draws the title over the chrome in one place, and
/// the button is as wide as the title and a button's padding on either side. The golden images of the controls are
/// of this drawing.
@MainActor
struct TitleButton: CustomPrimitiveView {
  var title: String
  var role: ButtonRole?
  var action: @MainActor () -> Void

  @Environment(\.buttonStyle) private var buttonStyle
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
    let textWidth: Double
    if title.isEmpty {
      textWidth = 0
    } else {
      let textStyle = TextStyle(
        families: theme.typography.families,
        size: metrics.fontSize,
        weight: SequoiaButtonRenderer().titleWeight(for: buttonStyle, role: role),
        color: theme.colors.labelPrimary)
      textWidth = textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
    }
    return Size(
      width: textWidth + metrics.buttonHorizontalPadding * 2,
      height: metrics.buttonHeight)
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
      self.action()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    action()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    SequoiaButtonRenderer().render(
      title: title,
      style: buttonStyle,
      role: role,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer)
  }
}

/// The chrome of a button around a label of any other view: the fill, border, shadow and focus ring that
/// `SequoiaButtonRenderer` draws for a button with no title, over the frame of the label it is placed behind. It takes
/// the pointer and the keys for the whole button, as a label of another view takes none itself.
@MainActor
struct ButtonChrome: CustomPrimitiveView {
  var role: ButtonRole?
  var action: @MainActor () -> Void

  @Environment(\.buttonStyle) private var buttonStyle

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let height = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
      .buttonHeight
    return proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: height))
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
      self.action()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    action()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    SequoiaButtonRenderer().render(
      title: "",
      style: buttonStyle,
      role: role,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      // The chrome draws no title, so nothing is measured of it.
      textMeasurer: FixedWidthTextMeasurer())
  }
}
