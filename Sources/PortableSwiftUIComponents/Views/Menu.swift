public import PortableSwiftUI

/// The distances a menu on macOS 15 Sequoia is drawn with: the design's values, not ones measured in the macOS 15
/// Tart VM.
enum MenuMetrics {
  /// Between the edge of a menu and the title of an item, on either side.
  static let itemHorizontalPadding: Double = 14
  /// Between the edge of a menu and the highlight of an item, on either side.
  static let highlightInset: Double = 4
  /// Above the first entry of a menu and below its last.
  static let verticalPadding: Double = 4
  /// Between the edge of a menu and each end of a separator.
  static let separatorInset: Double = 10

  /// The 1 pt line a separator draws across `frame`, `insets` from each of its ends and on a whole point, so that it
  /// covers whole pixels at every pixel scale.
  static func hairline(in frame: Rect, insets: Double) -> Rect {
    Rect(
      x: frame.x + insets,
      y: frame.y + ((frame.height - 1) * 0.5).rounded(),
      width: max(0, frame.width - insets * 2),
      height: 1)
  }
}

/// One item of a menu, as `MenuContentReader` reads a `Button` or a `Text` in the content of a `Menu` or of a
/// `.contextMenu`, and as `MenuList` draws and runs it: its `title`, the `role` that colors a destructive one, whether
/// it `isDisabled`, and the `action` that runs when the user picks it.
@MainActor
public struct MenuItem {
  public var title: String
  public var role: ButtonRole?
  public var isDisabled: Bool
  public var action: @MainActor () -> Void

  public init(
    _ title: String,
    role: ButtonRole? = nil,
    isDisabled: Bool = false,
    action: @escaping @MainActor () -> Void
  ) {
    self.title = title
    self.role = role
    self.isDisabled = isDisabled
    self.action = action
  }
}

/// One entry of a menu: an item the user picks, or the separator between the items before and after it.
@MainActor
public enum MenuEntry {
  case item(MenuItem)
  case separator

  /// The item, where this entry is one.
  var item: MenuItem? {
    if case .item(let item) = self { return item }
    return nil
  }
}

/// A separator: a line of 1 pt in `SequoiaColors.separator`, as wide as it is proposed, between the views of a
/// `VStack`. In the content of a `Menu` or of a `.contextMenu` it is read as the separator between the items before
/// and after it.
@MainActor
public struct Divider: CustomPrimitiveView {
  /// How far each end of the line is from the edge of the frame.
  var insets: Double

  public init() {
    insets = 0
  }

  init(insets: Double) {
    self.insets = insets
  }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let width = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0)).width
    return Size(width: max(0, width), height: 1)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [
      .fillRect(
        MenuMetrics.hairline(in: frame, insets: insets),
        resolvedSequoiaTheme(in: environment).colors.separator)
    ]
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Separator", value: nil, bounds: frame, actions: [])
  }
}

// MARK: - Reading the content

/// Reads the content of a `Menu` or of a `.contextMenu` into the entries of its menu.
///
/// A `Button` is an item that runs the button's action, colored by its role and titled by the first `Text` in its
/// label, through the modifiers around it, as `optionTitle()` reads it; a `Text` is an item that is disabled, as a
/// line of a menu that does nothing is; a `Divider` is a separator. A `Section` is read as its header, its content
/// and its footer, one after another. A nested `Menu` is read as a disabled item titled by its label over the entries
/// of its content, as no submenu is shown yet. A `Group`, a stack, an `if`, an optional, the `TupleView` of several
/// views, an `AnyView`, the `body` of a view of its own and the modifiers a view can carry around any of these are
/// looked through, as `optionChildren(of:)` finds them; and a `ForEach` is read as the view of each of its elements,
/// in order, as `optionChildren(of:)` gives them through `ForEachContentEnumerable`. Of those modifiers,
/// `.disabled(_:)` alone changes what is read, through `EnvironmentTransformingView.apply(to:)`: an item is disabled
/// where the environment around it leaves it, so a `.disabled(false)` inside a `.disabled(true)` enables nothing, as
/// it does not in the graph. A view tagged with `.tag(_:)` and any other view the graph reconciles itself is refused,
/// naming what was found.
@MainActor
enum MenuContentReader {
  static func entries(of content: any View) -> [MenuEntry] {
    var entries: [MenuEntry] = []
    appendEntries(of: content, environment: EnvironmentValues(), into: &entries)
    return entries
  }

  static func appendEntries(
    of content: any View,
    environment: EnvironmentValues,
    into entries: inout [MenuEntry]
  ) {
    // The environment as this view leaves the views inside it.
    var innerEnvironment = environment
    if let transforming = content as? any EnvironmentTransformingView {
      transforming.apply(to: &innerEnvironment)
    }
    let isDisabled = !innerEnvironment.isEnabled

    switch content {
    case is EmptyView:
      return
    case is Divider:
      entries.append(.separator)
    case let text as Text:
      entries.append(.item(MenuItem(text.content, isDisabled: true) {}))
    case let button as any MenuButton:
      let title = button.menuLabel.optionTitle()
      guard !title.isEmpty else {
        fatalError(
          "PortableSwiftUI: a Button in the content of a Menu or of a contextMenu is titled by a Text in its label, as "
            + "Button(\"Title\") { … } is; found a label of \(String(describing: type(of: button.menuLabel))) "
            + "that holds no Text")
      }
      entries.append(
        .item(
          MenuItem(title, role: button.menuRole, isDisabled: isDisabled, action: button.menuAction))
      )
    case let section as any MenuSection:
      appendEntries(of: section.menuHeader, environment: innerEnvironment, into: &entries)
      appendEntries(of: section.menuContent, environment: innerEnvironment, into: &entries)
      appendEntries(of: section.menuFooter, environment: innerEnvironment, into: &entries)
    case let menu as any NestedMenu:
      let title = menu.menuLabel.optionTitle()
      if !title.isEmpty {
        entries.append(.item(MenuItem(title, isDisabled: true) {}))
      }
      appendEntries(of: menu.menuContent, environment: innerEnvironment, into: &entries)
    case is any ForEachContentEnumerable:
      for element in optionChildren(of: content) {
        appendEntries(of: element, environment: innerEnvironment, into: &entries)
      }
    case is any TaggedOptionSource:
      fatalError(
        "PortableSwiftUI: a view tagged with .tag(_:), in the content of a Menu or of a contextMenu, cannot be shown "
          + "in a menu, as a menu reads its items by value and a tagged view is an option of a Picker; write the "
          + "Buttons one by one, in a Group or in the body of a view of their own")
    default:
      if content is any ContentWrappingView || content is AnyView
        || content is any StructuralContentView
      {
        for child in wrappingChildren(of: content) {
          appendEntries(of: child, environment: innerEnvironment, into: &entries)
        }
        return
      }
      guard let body = optionChildren(of: content).first else {
        fatalError(
          "PortableSwiftUI: the content of a Menu or of a contextMenu holds Button, Text, Divider, Section, Menu and "
            + "Group views, and the modifiers around them; found \(String(describing: type(of: content))), which "
            + "cannot be shown in a menu")
      }
      appendEntries(of: body, environment: innerEnvironment, into: &entries)
    }
  }
}

/// A `Button` seen by `MenuContentReader`: its label, its role and its action.
@MainActor
private protocol MenuButton {
  var menuLabel: any View { get }
  var menuRole: ButtonRole? { get }
  var menuAction: @MainActor () -> Void { get }
}

extension Button: MenuButton {
  var menuLabel: any View { label }
  var menuRole: ButtonRole? { role }
  var menuAction: @MainActor () -> Void { action }
}

/// A `Section` seen by `MenuContentReader`: its header, its content and its footer. Its `body` is not read, as it
/// reads the form style from its environment in the graph.
@MainActor
private protocol MenuSection {
  var menuHeader: any View { get }
  var menuContent: any View { get }
  var menuFooter: any View { get }
}

extension Section: MenuSection {
  var menuHeader: any View { header }
  var menuContent: any View { content }
  var menuFooter: any View { footer }
}

/// A `Menu` nested in the content of another, seen by `MenuContentReader`: its label and its content. Its `body` is
/// not read, as it reads the theme from its environment in the graph.
@MainActor
private protocol NestedMenu {
  var menuLabel: any View { get }
  var menuContent: any View { get }
}

extension Menu: NestedMenu {
  var menuLabel: any View { label }
  var menuContent: any View { content }
}

/// What the primitives of a menu and of a picker's list, which lay text out as they draw, say when asked to draw
/// without the graph's measurer: the graph draws and reads them by `draw(in:environment:interaction:textMeasurer:)`
/// and `accessibility(in:environment:interaction:textMeasurer:)` alone.
@MainActor
enum MenuAndPickerText {
  static let drawnWithoutMeasurer =
    "PortableSwiftUI: a menu or picker primitive is drawn with the measurer of its graph, by "
    + "draw(in:environment:interaction:textMeasurer:); the three-argument draw(in:environment:interaction:) and "
    + "accessibility(in:environment:interaction:) are not called on it."
}

// MARK: - Style

/// How a `Menu`'s button looks, as the built-in `MenuStyle` of its `menuStyle(_:)` resolves on the macOS 15 Sequoia
/// desktop.
public enum ResolvedMenuStyle: Hashable, Sendable {
  /// A push button, as `SequoiaButtonStyle` draws it for the `buttonStyle(_:)` of the environment, `.bordered` where
  /// none is set.
  case button
  /// Its title, and its indicator, alone over a faint tint while hovered or pressed: what a `SequoiaButtonStyle`
  /// `.borderless` button is, whatever the `buttonStyle(_:)` of the environment says.
  case borderlessButton
}

/// The built-in look of the button that opens a `Menu`, as `menuStyle(_:)` sets it for a subtree: a style says how the
/// button of a menu of it looks.
public protocol MenuStyle: Sendable {
  /// How the button of a `Menu` of this style looks.
  var resolved: ResolvedMenuStyle { get }
}

/// The style a `Menu` takes where none is set: `.automatic`, the push button of the macOS 15 Sequoia desktop.
public struct DefaultMenuStyle: MenuStyle {
  public init() {}

  public var resolved: ResolvedMenuStyle { .button }
}

/// A push button.
public struct ButtonMenuStyle: MenuStyle {
  public init() {}

  public var resolved: ResolvedMenuStyle { .button }
}

/// A button with no bezel: its title and its indicator over a faint tint while hovered or pressed.
public struct BorderlessButtonMenuStyle: MenuStyle {
  public init() {}

  public var resolved: ResolvedMenuStyle { .borderlessButton }
}

extension MenuStyle where Self == DefaultMenuStyle {
  /// The push button of the macOS 15 Sequoia desktop.
  public static var automatic: DefaultMenuStyle { DefaultMenuStyle() }
}

extension MenuStyle where Self == ButtonMenuStyle {
  /// A push button.
  public static var button: ButtonMenuStyle { ButtonMenuStyle() }
}

extension MenuStyle where Self == BorderlessButtonMenuStyle {
  /// A button with no bezel.
  public static var borderlessButton: BorderlessButtonMenuStyle { BorderlessButtonMenuStyle() }
}

@MainActor
private struct MenuStyleKey: EnvironmentKey {
  static let defaultValue: ResolvedMenuStyle = DefaultMenuStyle().resolved
}

@MainActor
private struct MenuIndicatorKey: EnvironmentKey {
  static let defaultValue: Visibility = .automatic
}

extension EnvironmentValues {
  /// How the buttons of the `Menu` views of this subtree look, as the `menuStyle(_:)` around them resolves; `.button`
  /// where none is set.
  public var menuStyle: ResolvedMenuStyle {
    get { self[MenuStyleKey.self] }
    set { self[MenuStyleKey.self] = newValue }
  }

  /// Whether the button of a `Menu` in this subtree shows its indicator, the chevron after its title that says it opens
  /// a list, as the `menuIndicator(_:)` around it says; `.automatic` where none is set, which shows it.
  public var menuIndicator: Visibility {
    get { self[MenuIndicatorKey.self] }
    set { self[MenuIndicatorKey.self] = newValue }
  }

  /// Whether the button of a `Menu` shows its indicator under `menuIndicator`.
  var showsMenuIndicator: Bool {
    menuIndicator != .hidden
  }
}

extension View {
  /// Sets the style of the buttons of the `Menu` views of this view's subtree: `.automatic`, `.button` or
  /// `.borderlessButton`, which a `Menu` reads from `EnvironmentValues.menuStyle`.
  public func menuStyle<S: MenuStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    environment(\.menuStyle, style.resolved)
  }

  /// Sets whether the buttons of the `Menu` views of this view's subtree show their indicator, the chevron after the
  /// title: `.automatic` and `.visible` show it, and `.hidden` leaves it out, so that the button is its title alone.
  public func menuIndicator(_ visibility: Visibility) -> EnvironmentModifierView<Self> {
    environment(\.menuIndicator, visibility)
  }
}

// MARK: - The trigger

/// The button that opens a `Menu` under one of the built-in `ButtonStyle` views: a `SequoiaButtonRenderer` button
/// titled by the menu's label, or the chrome of one behind a label of any other view, as `TitleButton` and
/// `ButtonChrome` are a `Button`'s, with the menu's indicator after the title: a chevron pointing down, as the popup
/// button of a `Picker` shows, in the accent color, which `menuIndicator(.hidden)` leaves out. How the button looks
/// comes from `menuStyle(_:)` in its environment, `.button` where none is set, the look the `buttonStyle(_:)` around
/// the menu names, or `.borderlessButton`, a `.borderless` button whatever `buttonStyle(_:)` says. A click, Space or
/// Return opens the menu and a click closes it; opened by the keyboard, the menu highlights its first item that can be
/// picked. While the menu is open the button is drawn pressed and tells "expanded" as its value.
@MainActor
struct MenuTrigger: CustomPrimitiveView {
  /// The title drawn in the button, or `nil` behind a label of any other view.
  var title: String?
  /// The built-in look the `buttonStyle(_:)` around the menu names, which the button is drawn in under the `.button`
  /// look of `menuStyle(_:)`.
  var look: SequoiaButtonStyle
  var isPresented: Binding<Bool>
  var highlightedIndex: Binding<Int?>
  var firstEnabledIndex: Int?
  /// The name of a button behind a label of any other view; a titled one is named by its title.
  var labelOfOtherViews = ""

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    guard let title else {
      return proposal.replacingUnspecifiedDimensions(
        by: Size(width: 0, height: metrics.buttonHeight))
    }
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: SequoiaButtonRenderer().titleWeight(for: look, role: nil),
      color: theme.colors.labelPrimary)
    let textWidth = textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
    // The indicator, where there is one, takes the checkmark column of a picker's popup button after the title.
    let indicatorWidth = environment.showsMenuIndicator ? PickerMenuMetrics.checkColumnWidth : 0
    return Size(
      width: textWidth + metrics.buttonHorizontalPadding * 2 + indicatorWidth,
      height: metrics.buttonHeight)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    fatalError(MenuAndPickerText.drawnWithoutMeasurer)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp] {
    render(
      frame: frame, environment: environment, interaction: interaction, textMeasurer: textMeasurer
    )
    .drawOps
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    fatalError(MenuAndPickerText.drawnWithoutMeasurer)
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo {
    var info = render(
      frame: frame, environment: environment, interaction: interaction, textMeasurer: textMeasurer
    ).accessibility
    if title == nil { info.label = labelOfOtherViews }
    info.value = isPresented.wrappedValue ? "expanded" : "collapsed"
    return info
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    guard case .clicked(_, .primary, _, _) = action else { return }
    open(highlightingFirstItem: false)
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    open(highlightingFirstItem: true)
    return true
  }

  private func open(highlightingFirstItem: Bool) {
    highlightedIndex.wrappedValue = highlightingFirstItem ? firstEnabledIndex : nil
    isPresented.wrappedValue.toggle()
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    var state = controlState(from: interaction)
    if isPresented.wrappedValue {
      state.isPressed = true
    }
    let theme = resolvedSequoiaTheme(in: environment)
    let button = SequoiaButtonRenderer().render(
      title: title ?? "",
      style: Self.look(for: environment, builtIn: look),
      role: nil,
      size: environment.controlSize,
      state: state,
      frame: frame,
      theme: theme,
      textMeasurer: textMeasurer)
    guard environment.showsMenuIndicator else { return button }
    let metrics = theme.metrics(for: environment.controlSize)
    let isOnAccent =
      Self.look(for: environment, builtIn: look) == .borderedProminent && state.appearsActive
    let chevronColor =
      state.isDisabled
      ? theme.colors.labelDisabled : isOnAccent ? theme.colors.labelOnAccent : theme.colors.accent
    let indicator = SequoiaGlyphs.chevron(
      in: PickerMenuRenderer.chevronBox(
        in: frame, horizontalPadding: metrics.buttonHorizontalPadding),
      direction: .down,
      color: chevronColor,
      thickness: PickerMenuMetrics.chevronThickness)
    return RenderedControl(
      drawOps: button.drawOps + indicator, accessibility: button.accessibility)
  }

  /// The `SequoiaButtonStyle` the button is drawn with: `builtIn`, the look of the `buttonStyle(_:)` around the menu,
  /// for a push button, and `.borderless` for a `.borderlessButton` menu.
  private static func look(
    for environment: EnvironmentValues, builtIn: SequoiaButtonStyle
  ) -> SequoiaButtonStyle {
    environment.menuStyle == .borderlessButton ? .borderless : builtIn
  }
}

/// The button of a `Menu` under a `ButtonStyle` of one's own, which is none of the built-in ones: the views the
/// style's `makeBody(configuration:)` returns for the menu's label, told pressed while the menu is presented, over a
/// `MenuPressSurface` behind them that opens the menu as `MenuTrigger` does.
@MainActor
struct StyledMenuTrigger<Label: View>: View {
  var label: Label
  var style: any ButtonStyle
  var isPresented: Binding<Bool>
  var highlightedIndex: Binding<Int?>
  var firstEnabledIndex: Int?

  var body: some View {
    AnyView(
      holding: style.makeBody(
        configuration: ButtonStyleConfiguration(
          label: AnyView(label), role: nil, isPressed: isPresented.wrappedValue))
    )
    .background {
      MenuPressSurface(
        isPresented: isPresented,
        highlightedIndex: highlightedIndex,
        firstEnabledIndex: firstEnabledIndex,
        accessibilityLabel: sequoiaButtonLabelName(label))
    }
  }
}

/// What takes the pointer, the keys and the accessibility of the button of a `Menu` of a style of its own, behind the
/// style's views: it draws nothing but the focus ring a `SequoiaButtonStyle` button draws around itself while it has
/// the keyboard focus, is as large as the style's views, and opens the menu on a click, and on Space or Return with
/// its first item highlighted, as `MenuTrigger` does. It is a button to assistive technology, named as
/// `sequoiaButtonLabelName(_:)` says, whose value is "expanded" while the menu is presented and "collapsed" else.
@MainActor
struct MenuPressSurface: CustomPrimitiveView {
  var isPresented: Binding<Bool>
  var highlightedIndex: Binding<Int?>
  var firstEnabledIndex: Int?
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
      value: isPresented.wrappedValue ? "expanded" : "collapsed",
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.press, .focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      open(highlightingFirstItem: false)
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    open(highlightingFirstItem: true)
    return true
  }

  private func open(highlightingFirstItem: Bool) {
    highlightedIndex.wrappedValue = highlightingFirstItem ? firstEnabledIndex : nil
    isPresented.wrappedValue.toggle()
  }
}

// MARK: - The list

/// What sizes the surface of a list of menu rows, as `MenuListSurface` measures it once for all its rows: the widest
/// of `titles`, `leadingInset` before it and `trailingInset` after it make the list's width, and `verticalInset`
/// above and under `rowCount` rows of the control's height and `separatorCount` separators of 1 pt make its height.
struct MenuListSizing: Hashable, Sendable {
  var titles: [String]
  var leadingInset: Double
  var trailingInset: Double
  var rowCount: Int
  var separatorCount: Int
  var verticalInset: Double
}

/// The surface of a list of menu rows, `MenuList`'s or the open list of a `Picker`'s, and what sizes it: the `.popover`
/// material of `SequoiaMaterialSurface` as a squircle of the panel corner radius over its shadow, in the Light or Dark
/// theme of the environment, and an accessibility group named for the material's role, as the background of a
/// `MaterialPanel` is. The `content`, the rows, is laid out over the surface, as wide and tall as it; where the
/// surface is shorter than its rows, as a presentation holds it inside the surface, the rows scroll in it. A
/// `.popover` presenting it draws no card of its own.
@MainActor
struct MenuListSurface<Content: View>: View, PresentationChromeView {
  var sizing: MenuListSizing
  var content: Content

  @Environment(\.sequoiaTheme) private var theme

  init(sizing: MenuListSizing, @ViewBuilder content: () -> Content) {
    self.sizing = sizing
    self.content = content()
  }

  var body: some View {
    MenuListSizer(sizing: sizing, cornerRadius: theme.radii.panel)
      .overlay(alignment: .topLeading) { content }
  }
}

/// What `MenuListSurface` is sized and painted by: the popover material over its frame, and the measure of the list
/// by `sizing`, each title measured once. The width is the list's own whatever the proposal; the height is the list's
/// own where the proposal asks no shorter one, and that shorter one else.
@MainActor
struct MenuListSizer: CustomPrimitiveView {
  var sizing: MenuListSizing
  var cornerRadius: Double

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let style = TextStyle(
      families: theme.typography.families, size: metrics.fontSize, weight: .regular, color: .black)
    let widest =
      sizing.titles
      .map { title in
        title.isEmpty ? 0 : textMeasurer.measure(title, style: style, proposedWidth: nil).width
      }
      .max() ?? 0
    let width = sizing.leadingInset + widest + sizing.trailingInset
    let height =
      sizing.verticalInset * 2 + Double(sizing.rowCount) * metrics.height
      + Double(sizing.separatorCount)
    if let proposedHeight = proposal.height, proposedHeight.isFinite {
      return Size(width: width, height: min(height, max(0, proposedHeight)))
    }
    return Size(width: width, height: height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaMaterialSurface().drawOps(
      role: .popover,
      frame: frame,
      cornerRadius: cornerRadius,
      showsShadow: true,
      theme: resolvedSequoiaTheme(in: environment))
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .group, label: SequoiaMaterialRole.popover.rawValue, value: nil, bounds: frame,
      actions: [])
  }
}

/// The entries of a menu, one row each, on the popover material of `MenuListSurface`: an item is a row of the
/// control's height with its title `MenuMetrics.itemHorizontalPadding` from the menu's edge, a separator a line of
/// 1 pt, and every row as wide as the widest title, which `MenuListSurface` measures once. Where the entries are
/// taller than the surface has room for, they scroll in it. The item at `highlightedIndex` is drawn on the accent
/// color, in `labelOnAccent`, as the pointer hovers an item or the arrow keys move the highlight to it; a disabled
/// item, by `.disabled(_:)`, is drawn in `labelDisabled` and takes no pointer and no focus; a separator takes none
/// either; a destructive one is drawn in the destructive color.
///
/// Picking an item, by a click or by Return or Space on the row with the keyboard focus, sets `isPresented` to false
/// and runs the item's action; a press on an item followed by a release over another that can be picked picks that
/// one. Down and Up move the highlight to the next or the previous item that can be picked, wrapping at the ends,
/// past separators and disabled items; Home and End move it to the first and the last of them; where nothing is
/// highlighted they start from the row with the focus.
@MainActor
public struct MenuList: View, PresentationChromeView {
  public var entries: [MenuEntry]
  public var highlightedIndex: Binding<Int?>
  public var isPresented: Binding<Bool>

  @State private var viewport = ListViewport()

  public init(entries: [MenuEntry], highlightedIndex: Binding<Int?>, isPresented: Binding<Bool>) {
    self.entries = entries
    self.highlightedIndex = highlightedIndex
    self.isPresented = isPresented
  }

  public var body: some View {
    MenuListSurface(
      sizing: MenuListSizing(
        titles: entries.compactMap(\.item).map(\.title),
        leadingInset: MenuMetrics.itemHorizontalPadding,
        trailingInset: MenuMetrics.itemHorizontalPadding,
        rowCount: entries.filter { $0.item != nil }.count,
        separatorCount: entries.filter { $0.item == nil }.count,
        verticalInset: MenuMetrics.verticalPadding)
    ) {
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(entries.indices) { index in
            MenuEntryRow(
              index: index,
              entries: entries,
              highlightedIndex: highlightedIndex,
              isPresented: isPresented,
              viewport: viewport
            )
            // A separator is disabled too, so that it takes no pointer: hovering it leaves the highlight where it is.
            .disabled(entries[index].item?.isDisabled ?? true)
          }
        }
        .padding(.vertical, MenuMetrics.verticalPadding)
      }
      .onGeometryChange(for: Rect.self, of: { $0.frame(in: .global) }) { viewport.frame = $0 }
    }
  }
}

/// Where the scroll view of an open list is on the surface, which its rows ask before they pick by a drag: the rows
/// scrolled out of it are not shown, and a release there picks nothing. A reference, so that writing it marks nothing.
@MainActor
final class ListViewport {
  var frame: Rect?

  /// Whether the list shows `position`: anywhere before the scroll view's frame is known.
  func shows(_ position: Point) -> Bool { frame?.contains(position) ?? true }
}

/// One row of a `MenuList`: the item at `index` of `entries`, or the separator there. It is as wide as it is proposed,
/// by `MenuListSurface`, and takes the pointer and the keys for its item alone, moving the highlight over `entries`
/// as `MenuList` says. An item's title has its capital letters centered in the row by what the graph's measurer
/// measures of them.
@MainActor
struct MenuEntryRow: CustomPrimitiveView {
  var index: Int
  var entries: [MenuEntry]
  var highlightedIndex: Binding<Int?>
  var isPresented: Binding<Bool>
  var viewport: ListViewport

  private var entry: MenuEntry {
    guard entries.indices.contains(index) else {
      fatalError("PortableSwiftUI: a menu row was asked for entry \(index) of \(entries.count).")
    }
    return entries[index]
  }

  var isFocusable: Bool { entry.item?.isDisabled == false }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let height = entry.item == nil ? 1 : metrics.height
    guard let proposedWidth = proposal.width, proposedWidth.isFinite else {
      // Proposed no width, outside a `MenuList`: as wide as its own title and the padding.
      let textStyle = TextStyle(
        families: theme.typography.families, size: metrics.fontSize, weight: .regular, color: .black
      )
      let titleWidth =
        entry.item.map {
          textMeasurer.measure($0.title, style: textStyle, proposedWidth: nil).width
        } ?? 0
      return Size(width: titleWidth + MenuMetrics.itemHorizontalPadding * 2, height: height)
    }
    return Size(width: max(0, proposedWidth), height: height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    fatalError(MenuAndPickerText.drawnWithoutMeasurer)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    guard let item = entry.item else {
      return [
        .fillRect(
          MenuMetrics.hairline(in: frame, insets: MenuMetrics.separatorInset),
          theme.colors.separator)
      ]
    }
    let metrics = theme.metrics(for: environment.controlSize)
    let isHighlighted = highlightedIndex.wrappedValue == index && !interaction.isDisabled
    var ops: [DrawOp] = []
    if isHighlighted {
      ops.append(
        .fillSquircle(
          Self.highlightRect(in: frame),
          cornerRadius: theme.radii.control(for: environment.controlSize),
          interaction.isPressed ? theme.colors.accentPressed : theme.colors.accent))
    }
    let color: Color
    if interaction.isDisabled {
      color = theme.colors.labelDisabled
    } else if isHighlighted {
      color = theme.colors.labelOnAccent
    } else {
      color = item.role == .destructive ? theme.colors.destructive : theme.colors.labelPrimary
    }
    let textStyle = TextStyle(
      families: theme.typography.families, size: metrics.fontSize, weight: .regular, color: color)
    let textMetrics = textMeasurer.measureMetrics(item.title, style: textStyle, proposedWidth: nil)
    ops.append(
      .text(
        item.title,
        textStyle,
        at: Point(
          x: frame.x + MenuMetrics.itemHorizontalPadding,
          y: frame.y + sequoiaVerticallyCenteredTextY(in: frame.height, metrics: textMetrics)),
        width: max(0, frame.width - MenuMetrics.itemHorizontalPadding * 2)
      )
    )
    return ops
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo {
    guard let item = entry.item else {
      return AccessibilityInfo(
        role: .group, label: "Separator", value: nil, bounds: frame, actions: [])
    }
    return AccessibilityInfo(
      role: .button,
      label: item.title,
      value: nil,
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.press, .focus])
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    fatalError(MenuAndPickerText.drawnWithoutMeasurer)
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    guard let item = entry.item, !item.isDisabled else { return }
    switch action {
    case .hoverEntered, .pressed(_, .primary, _, _):
      highlightedIndex.wrappedValue = index
    case .dragged(_, .primary, let position, _):
      highlightedIndex.wrappedValue =
        viewport.shows(position)
        ? enabledItemIndex(at: position, in: listFrame(for: frame), rowHeight: frame.height) : nil
    case .released(_, .primary, let position, let isInside):
      if !isInside, viewport.shows(position),
        let target = enabledItemIndex(
          at: position, in: listFrame(for: frame), rowHeight: frame.height)
      {
        activate(target)
      }
    case .clicked(_, .primary, _, _):
      activate(index)
    default:
      break
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    let current = highlightedIndex.wrappedValue ?? index
    switch key {
    case .down:
      highlightedIndex.wrappedValue = Self.nextEnabledIndex(after: current, in: entries)
      return true
    case .up:
      highlightedIndex.wrappedValue = Self.previousEnabledIndex(before: current, in: entries)
      return true
    case .home:
      highlightedIndex.wrappedValue = Self.enabledItemIndices(in: entries).first
      return true
    case .end:
      highlightedIndex.wrappedValue = Self.enabledItemIndices(in: entries).last
      return true
    case .enter, .space:
      activate(highlightedIndex.wrappedValue ?? index)
      return true
    default:
      return false
    }
  }

  /// The highlight of an item, `MenuMetrics.highlightInset` from each side of the menu and as tall as the row.
  static func highlightRect(in frame: Rect) -> Rect {
    Rect(
      x: frame.x + MenuMetrics.highlightInset,
      y: frame.y,
      width: max(0, frame.width - MenuMetrics.highlightInset * 2),
      height: frame.height)
  }

  /// The indices of the items of `entries` that can be picked.
  static func enabledItemIndices(in entries: [MenuEntry]) -> [Int] {
    entries.indices.filter { entries[$0].item?.isDisabled == false }
  }

  /// The first item that can be picked after `current`, wrapping to the first of them where there is none, and
  /// `current` where there is none at all.
  static func nextEnabledIndex(after current: Int, in entries: [MenuEntry]) -> Int {
    let enabled = enabledItemIndices(in: entries)
    return enabled.first { $0 > current } ?? enabled.first ?? current
  }

  /// The last item that can be picked before `current`, wrapping to the last of them where there is none, and
  /// `current` where there is none at all.
  static func previousEnabledIndex(before current: Int, in entries: [MenuEntry]) -> Int {
    let enabled = enabledItemIndices(in: entries)
    return enabled.last { $0 < current } ?? enabled.last ?? current
  }

  /// The frame of the whole list this row is in, from the row's own `frame`: `MenuMetrics.verticalPadding` and the
  /// entries before this one above it, a row of the control's height for an item and 1 pt for a separator.
  private func listFrame(for frame: Rect) -> Rect {
    let heightBefore = entries[..<index].reduce(0.0) { $0 + ($1.item == nil ? 1 : frame.height) }
    return Rect(
      x: frame.x,
      y: frame.y - MenuMetrics.verticalPadding - heightBefore,
      width: frame.width,
      height: MenuMetrics.verticalPadding * 2 + heightBefore + frame.height
        + entries[(index + 1)...].reduce(0.0) { $0 + ($1.item == nil ? 1 : frame.height) })
  }

  /// The item that can be picked whose row, `rowHeight` tall, holds `position` in the list's `frame`, or `nil`.
  private func enabledItemIndex(at position: Point, in list: Rect, rowHeight: Double) -> Int? {
    var y = list.y + MenuMetrics.verticalPadding
    for (entryIndex, entry) in entries.enumerated() {
      let height = entry.item == nil ? 1 : rowHeight
      if position.y >= y, position.y < y + height, list.contains(position),
        entry.item?.isDisabled == false
      {
        return entryIndex
      }
      y += height
    }
    return nil
  }

  private func activate(_ target: Int?) {
    guard let target, entries.indices.contains(target), let item = entries[target].item,
      !item.isDisabled
    else { return }
    isPresented.wrappedValue = false
    item.action()
  }
}

// MARK: - The view

/// A menu on macOS 15 Sequoia: a button showing `label` that opens the entries of `content` on the popover material,
/// as a popover below the button, `PresentationMetrics.popoverSpacing` under it and centered on it, over everything
/// else on the surface, moved inside its edges where it would leave it and as tall as the surface has room for, its
/// rows scrolling where there are more. A click on the button, or Space or Return while it has the keyboard focus,
/// opens the menu; a press outside it or Escape, handled by no row, closes it, as the popover presentation does.
///
/// The button shows the menu's indicator, a chevron after its title, unless `menuIndicator(.hidden)` hides it, and
/// looks as `menuStyle(_:)` in its environment says: `.automatic`, a push button as `buttonStyle(_:)` draws it, or
/// `.borderlessButton`, its title and indicator over a faint tint while hovered or pressed.
///
/// The content is read by `MenuContentReader`: a `Button` is an item, a `Text` a disabled item, a `Divider` a
/// separator, a `Section` its header, content and footer, a `ForEach` the views of its elements and a nested `Menu`
/// a disabled item over its entries. While the menu is open the keyboard focus ring holds its rows alone, so `Tab`
/// moves the focus from the button into the menu, where Down, Up, Home, End, Return and Space act as `MenuList` says.
///
/// The button takes the `buttonStyle(_:)` around it: under one of the built-in styles it is drawn as the paragraph
/// above says, with that style's look; under a style of your own, a `ButtonStyle`, the style makes the button as it
/// makes a `Button`'s, told pressed while the menu is presented, and the frame behind its views opens the menu; a
/// `.borderlessButton` menu is a borderless button under any of them.
@MainActor
public struct Menu<Label: View, Content: View>: View {
  public var content: Content
  public var label: Label

  @Environment(\.self) private var environment
  @Environment(\.buttonStyle) private var buttonStyle
  @State private var isPresented = false
  @State private var highlightedIndex: Int?

  public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
    self.content = content()
    self.label = label()
  }

  public var body: some View {
    let entries = MenuContentReader.entries(of: content)
    trigger(for: entries)
      .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
        MenuList(entries: entries, highlightedIndex: $highlightedIndex, isPresented: $isPresented)
      }
  }

  @ViewBuilder
  private func trigger(for entries: [MenuEntry]) -> some View {
    let firstEnabledIndex = MenuEntryRow.enabledItemIndices(in: entries).first
    let builtInLook = (buttonStyle as? any SequoiaBuiltinButtonStyle)?.look
    // A `.borderlessButton` menu is a borderless button under a style of one's own too.
    let isBorderless = environment.menuStyle == .borderlessButton
    if let look = isBorderless ? .borderless : builtInLook {
      builtInTrigger(look: look, firstEnabledIndex: firstEnabledIndex)
    } else {
      StyledMenuTrigger(
        label: label,
        style: buttonStyle,
        isPresented: $isPresented,
        highlightedIndex: $highlightedIndex,
        firstEnabledIndex: firstEnabledIndex
      )
    }
  }

  /// The trigger of the `.button` look, drawn by `MenuTrigger` with `look`: the button titled by a label of one
  /// `Text`, or the chrome behind a label of any other view.
  @ViewBuilder
  private func builtInTrigger(look: SequoiaButtonStyle, firstEnabledIndex: Int?) -> some View {
    if let text = label as? Text {
      MenuTrigger(
        title: text.content,
        look: look,
        isPresented: $isPresented,
        highlightedIndex: $highlightedIndex,
        firstEnabledIndex: firstEnabledIndex
      )
    } else {
      let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
      // The indicator, where there is one, is drawn by the chrome behind the label, in the room left after it.
      let indicatorWidth = environment.showsMenuIndicator ? PickerMenuMetrics.checkColumnWidth : 0
      let labelColor = sequoiaButtonLabelColor(look: look, role: nil, environment: environment)
      label
        .foregroundStyle(labelColor ?? environment.foregroundStyle)
        .padding(
          EdgeInsets(
            top: 0,
            leading: metrics.buttonHorizontalPadding,
            bottom: 0,
            trailing: metrics.buttonHorizontalPadding + indicatorWidth)
        )
        .frame(minHeight: metrics.buttonHeight)
        .background {
          MenuTrigger(
            title: nil,
            look: look,
            isPresented: $isPresented,
            highlightedIndex: $highlightedIndex,
            firstEnabledIndex: firstEnabledIndex,
            labelOfOtherViews: sequoiaButtonLabelName(label)
          )
        }
    }
  }
}

extension Menu where Label == Text {
  /// Creates a menu titled `title`.
  public init(_ title: String, @ViewBuilder content: () -> Content) {
    self.init(content: content) { Text(title) }
  }
}
