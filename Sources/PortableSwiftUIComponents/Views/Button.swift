public import PortableSwiftUI

/// A macOS 15 Sequoia push button that runs `action` when clicked, or pressed with Space or Return while it has the
/// keyboard focus.
///
/// How it looks comes from `buttonStyle(_:)` in its environment, `.automatic` where none is set, the bordered push
/// button of the desktop. One of the built-in styles, a `SequoiaBuiltinButtonStyle`, is drawn by `SequoiaButtonRenderer`
/// with the look it names, and `role` marks a button whose action the user may regret (`.destructive`), which the look
/// says. A style of your own, any other `ButtonStyle`, is drawn by the views its `makeBody(configuration:)` returns,
/// over a frame that takes the pointer and the keys for the button and tells the style `isPressed`, as
/// `StyledButton` says.
///
/// A label that is one `Text` is drawn by `SequoiaButtonRenderer` as the button's title, and the button is as wide as
/// that title and a button's padding. A label of any other view, or of several, is laid out in a row centered on the
/// button's middle, its views `buttonLabelSpacing` apart, with a button's horizontal padding on either side and at
/// least a button's height, with the button's chrome drawn behind it by `ButtonChrome`. Its views take the color the
/// look titles a button in, as `sequoiaButtonLabelColor(look:role:environment:)` says, and the button is named for
/// assistive technology as `sequoiaButtonLabelName(_:)` says.
@MainActor
public struct Button<Label: View>: View {
  public var role: ButtonRole?
  public var action: @MainActor () -> Void
  public var label: Label

  @Environment(\.buttonStyle) private var buttonStyle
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
    if let look = (buttonStyle as? any SequoiaBuiltinButtonStyle)?.look {
      sequoiaButton(look: look)
    } else {
      StyledButton(label: label, role: role, action: action, style: buttonStyle)
    }
  }

  /// The button as `SequoiaButtonRenderer` draws a built-in one: its title over the chrome in one place where the
  /// label is one `Text`, and the label in a row over the chrome behind it where it is anything else.
  @ViewBuilder
  private func sequoiaButton(look: SequoiaButtonStyle) -> some View {
    if let text = label as? Text {
      TitleButton(title: text.content, role: role, look: look, action: action)
    } else {
      let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
      let labelColor = sequoiaButtonLabelColor(look: look, role: role, environment: environment)
      HStack(alignment: .center, spacing: buttonLabelSpacing) { label }
        .foregroundStyle(labelColor ?? environment.foregroundStyle)
        .padding(.horizontal, metrics.buttonHorizontalPadding)
        .frame(minHeight: metrics.buttonHeight)
        .background {
          ButtonChrome(
            role: role, look: look, action: action,
            accessibilityLabel: sequoiaButtonLabelName(label))
        }
    }
  }
}

/// The color the views of a label of other than one `Text` are drawn in, in a button of `look` and `role`: the one a
/// title is drawn in there, or `nil` where that is the primary label color and the views keep the one they inherit.
@MainActor
func sequoiaButtonLabelColor(
  look: SequoiaButtonStyle, role: ButtonRole?, environment: EnvironmentValues
) -> Color? {
  let theme = resolvedSequoiaTheme(in: environment)
  let color = SequoiaButtonRenderer.textColor(
    for: look, role: role,
    state: ControlState(
      isDisabled: !environment.isEnabled, appearsActive: environment.appearsActive),
    theme: theme)
  return color == theme.colors.labelPrimary ? nil : color
}

/// The name of a button behind `label`, a label of other than one `Text`: the one `Text` or accessibility label it
/// holds, and empty where it holds none or several, whose views then say their own. It reads the label by value, as
/// `wrappingChildren(of:)` does, and a `Label` by its title: the `body` of a view is not read, as one that reads the
/// environment traps outside the graph, so that a view of one's own names nothing here.
@MainActor
func sequoiaButtonLabelName(_ label: any View) -> String {
  let names = labelNames(in: label)
  return names.count == 1 ? names[0] : ""
}

/// The names in `view`, in order: an accessibility label stands for every `Text` inside the view it is set on.
@MainActor
private func labelNames(in view: any View) -> [String] {
  if let text = view as? Text { return [text.content] }
  if let titled = view as? any TitledView { return labelNames(in: titled.titleView) }
  if let label = (view as? any OptionAccessibilityLabelling)?.optionAccessibilityLabel {
    return [label]
  }
  return wrappingChildren(of: view).flatMap { labelNames(in: $0) }
}

/// A view named by its title, which `labelNames(in:)` reads in place of its `body`.
@MainActor
private protocol TitledView {
  var titleView: any View { get }
}

extension Label: TitledView {
  fileprivate var titleView: any View { title }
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

/// What a `ButtonStyle` is given for one button: the button's `label`, of any type of view held in an `AnyView`, its
/// `role`, and whether it `isPressed`, which is so from the press on it to the release, and again while a held pointer
/// is dragged back over it.
@MainActor
public struct ButtonStyleConfiguration {
  public var label: AnyView
  public var role: ButtonRole?
  public var isPressed: Bool

  public init(label: AnyView, role: ButtonRole?, isPressed: Bool) {
    self.label = label
    self.role = role
    self.isPressed = isPressed
  }
}

/// A style for `Button` views: the views `makeBody(configuration:)` returns are the button, drawn over a frame that
/// takes the pointer and the keys for it and runs its action, as `Button` says. `makeBody` is called again as the
/// button is pressed and released, with `isPressed` as it is then. The style says nothing of the type of the label,
/// which it reads from the configuration.
///
/// A style is set on a button itself or on any view around it by `buttonStyle(_:)`, which reaches the buttons inside
/// through the environment, the nearest one around a button winning. The built-in styles conform too, and `Button`
/// draws a button of one of them itself, as a `SequoiaBuiltinButtonStyle` says; a style of your own is made by
/// `StyledButton`. A style that is `Equatable` is compared with the one set before it, so that the views under it are
/// reconciled again only where it differs.
@MainActor
public protocol ButtonStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor func makeBody(configuration: ButtonStyleConfiguration) -> Body
}

/// What the built-in `ButtonStyle` views of this module say: the look `SequoiaButtonRenderer` draws a button of the
/// style with, its label and the press taken by the button's own primitives, `TitleButton` and `ButtonChrome`. A
/// `Button` draws itself so for a style of this protocol, which keeps the drawing of the controls as the golden images
/// hold it, and by `makeBody(configuration:)` for any other style.
@MainActor
public protocol SequoiaBuiltinButtonStyle: ButtonStyle {
  /// The look of a button of this style.
  var look: SequoiaButtonStyle { get }
}

extension SequoiaBuiltinButtonStyle {
  /// A button of this style with the configuration's label and role, which runs nothing: what a view that calls a
  /// built-in style's `makeBody` itself gets. `isPressed` is not read, as the look draws the press from the pointer.
  public func makeBody(configuration: ButtonStyleConfiguration) -> some View {
    Button(role: configuration.role, action: {}) { configuration.label }.buttonStyle(self)
  }
}

/// The style a `Button` takes where none is set: `.automatic`, the bordered push button of the macOS 15 Sequoia desktop.
public struct DefaultButtonStyle: SequoiaBuiltinButtonStyle, Hashable {
  public init() {}

  public var look: SequoiaButtonStyle { .automatic }
}

/// A button with a bezel on the control fill.
public struct BorderedButtonStyle: SequoiaBuiltinButtonStyle, Hashable {
  public init() {}

  public var look: SequoiaButtonStyle { .bordered }
}

/// A button filled with the accent, whatever its role.
public struct BorderedProminentButtonStyle: SequoiaBuiltinButtonStyle, Hashable {
  public init() {}

  public var look: SequoiaButtonStyle { .borderedProminent }
}

/// A button with no fill until it is hovered or pressed.
public struct PlainButtonStyle: SequoiaBuiltinButtonStyle, Hashable {
  public init() {}

  public var look: SequoiaButtonStyle { .plain }
}

/// A button that is its title alone over a faint tint while hovered or pressed.
public struct BorderlessButtonStyle: SequoiaBuiltinButtonStyle, Hashable {
  public init() {}

  public var look: SequoiaButtonStyle { .borderless }
}

/// A button whose title is in the accent color, underlined while it is hovered or pressed.
public struct LinkButtonStyle: SequoiaBuiltinButtonStyle, Hashable {
  public init() {}

  public var look: SequoiaButtonStyle { .link }
}

extension ButtonStyle where Self == DefaultButtonStyle {
  /// The bordered push button of the macOS 15 Sequoia desktop.
  public static var automatic: DefaultButtonStyle { DefaultButtonStyle() }
}

extension ButtonStyle where Self == BorderedButtonStyle {
  /// A button with a bezel on the control fill.
  public static var bordered: BorderedButtonStyle { BorderedButtonStyle() }
}

extension ButtonStyle where Self == BorderedProminentButtonStyle {
  /// A button filled with the accent, whatever its role.
  public static var borderedProminent: BorderedProminentButtonStyle {
    BorderedProminentButtonStyle()
  }
}

extension ButtonStyle where Self == PlainButtonStyle {
  /// A button with no fill until it is hovered or pressed.
  public static var plain: PlainButtonStyle { PlainButtonStyle() }
}

extension ButtonStyle where Self == BorderlessButtonStyle {
  /// A button that is its title alone over a faint tint while hovered or pressed.
  public static var borderless: BorderlessButtonStyle { BorderlessButtonStyle() }
}

extension ButtonStyle where Self == LinkButtonStyle {
  /// A button whose title is in the accent color, underlined while it is hovered or pressed.
  public static var link: LinkButtonStyle { LinkButtonStyle() }
}

extension AnyView {
  /// Holds `view`, a view whose type is erased already: what `makeBody(configuration:)` returns for a style held as
  /// `any ButtonStyle` or `any LabelStyle`, which `AnyView(_:)'s own initializers, taking a view of a concrete type,
  /// cannot hold.
  init(holding view: any View) {
    self.init(EmptyView())
    content = view
  }
}

/// A `Button` of a style of its own, held type-erased as any `ButtonStyle` that is none of the built-in ones: the views
/// `makeBody(configuration:)` returns, the label in the configuration held in an `AnyView`, over a
/// `ButtonPressSurface` behind them that takes the pointer and the keys for the button, runs its action and tells
/// `isPressed` back, so that the style's views are made again as the button is pressed and released.
@MainActor
struct StyledButton<Label: View>: View {
  var label: Label
  var role: ButtonRole?
  var action: @MainActor () -> Void
  var style: any ButtonStyle
  @State private var isPressed = false

  var body: some View {
    AnyView(
      holding: style.makeBody(
        configuration: ButtonStyleConfiguration(
          label: AnyView(label), role: role, isPressed: isPressed))
    )
    .background {
      ButtonPressSurface(
        isPressed: $isPressed,
        action: action,
        accessibilityLabel: sequoiaButtonLabelName(label))
    }
  }
}

/// The focus ring a `SequoiaButtonStyle` button draws around itself while it has the keyboard focus, around `frame`:
/// nothing where the control is not focused, disabled or in a window that is not active.
@MainActor
func pressSurfaceFocusRing(
  in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
) -> [DrawOp] {
  guard controlState(from: interaction).showsFocusRing else { return [] }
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
    pressSurfaceFocusRing(in: frame, environment: environment, interaction: interaction)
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
  /// The built-in look the title and the chrome are drawn in, which the style of the environment names.
  var look: SequoiaButtonStyle
  var action: @MainActor () -> Void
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
        weight: SequoiaButtonRenderer().titleWeight(for: look, role: role),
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
      style: look,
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
  /// The built-in look the chrome is drawn in, which the style of the environment names.
  var look: SequoiaButtonStyle
  var action: @MainActor () -> Void
  var accessibilityLabel: String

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
    var info = render(frame: frame, environment: environment, interaction: interaction)
      .accessibility
    info.label = accessibilityLabel
    return info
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
      style: look,
      role: role,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      // The chrome draws no title, so nothing is measured of it.
      textMeasurer: FixedWidthTextMeasurer())
  }
}
