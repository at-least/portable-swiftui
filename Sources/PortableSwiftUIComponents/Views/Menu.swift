public import PortableSwiftUI

/// The distances a menu on macOS 15 Sequoia is drawn with: the values this wave's task gives, not ones measured in
/// the macOS 15 Tart VM.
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
/// A `Button` titled by one `Text` is an item that runs the button's action, colored by its role; a `Text` is an item
/// that is disabled, as a line of a menu that does nothing is; a `Divider` is a separator. A `Group`, an `if`, an
/// optional, the `TupleView` of several views and the modifiers a view can carry around any of these are looked
/// through. Of those modifiers, `.disabled(_:)` alone is read, through `EnvironmentModifierView`, as it is the one
/// that says whether the item can be picked; the rest, a font or an accessibility label, do not reach the menu.
/// Anything else in the content is refused, naming what was found.
@MainActor
enum MenuContentReader {
  static func entries(of content: any View) -> [MenuEntry] {
    var entries: [MenuEntry] = []
    appendEntries(of: content, isDisabled: false, into: &entries)
    return entries
  }

  static func appendEntries(
    of content: any View,
    isDisabled: Bool,
    into entries: inout [MenuEntry]
  ) {
    switch content {
    case is Divider:
      entries.append(.separator)
    case let text as Text:
      entries.append(.item(MenuItem(text.content, isDisabled: true) {}))
    case let button as any MenuButton:
      guard let title = button.menuTitle else {
        fatalError(
          "PortableSwiftUI: a Button in the content of a Menu or of a contextMenu is titled by one Text, as "
            + "Button(\"Title\") { … } is; found a label of \(String(describing: type(of: button.menuLabel)))"
        )
      }
      entries.append(
        .item(
          MenuItem(title, role: button.menuRole, isDisabled: isDisabled, action: button.menuAction))
      )
    case let flattening as any MenuContentFlattening:
      flattening.appendMenuEntries(isDisabled: isDisabled, into: &entries)
    case is EmptyView:
      break
    default:
      fatalError(
        "PortableSwiftUI: the content of a Menu or of a contextMenu holds Button, Text, Divider and Group views; "
          + "found \(String(describing: type(of: content))), which cannot be shown in a menu")
    }
  }
}

/// A `Button` seen by `MenuContentReader`: its title where its label is one `Text`, its role and its action.
@MainActor
private protocol MenuButton {
  var menuLabel: any View { get }
  var menuTitle: String? { get }
  var menuRole: ButtonRole? { get }
  var menuAction: @MainActor () -> Void { get }
}

extension Button: MenuButton {
  var menuLabel: any View { label }
  var menuTitle: String? { (label as? Text)?.content }
  var menuRole: ButtonRole? { role }
  var menuAction: @MainActor () -> Void { action }
}

/// A view that holds other views and shows them in its place, which `MenuContentReader` reads the entries of one
/// after another.
@MainActor
private protocol MenuContentFlattening {
  func appendMenuEntries(isDisabled: Bool, into entries: inout [MenuEntry])
}

/// A view that stands around one content: `Group`, a modifier's view or an accessibility modifier's, read as its
/// content is.
@MainActor
private protocol MenuContentHolding: MenuContentFlattening {
  var menuContent: any View { get }
}

extension MenuContentHolding {
  func appendMenuEntries(isDisabled: Bool, into entries: inout [MenuEntry]) {
    MenuContentReader.appendEntries(of: menuContent, isDisabled: isDisabled, into: &entries)
  }
}

extension Group: MenuContentHolding {
  var menuContent: any View { content }
}

extension LayoutModifierView: MenuContentHolding {
  var menuContent: any View { content }
}

extension ModifiedContent: MenuContentHolding {
  var menuContent: any View { content }
}

extension IDView: MenuContentHolding {
  var menuContent: any View { content }
}

extension EquatableView: MenuContentHolding {
  var menuContent: any View { content }
}

extension LifecycleView: MenuContentHolding {
  var menuContent: any View { content }
}

extension OnChangeView: MenuContentHolding {
  var menuContent: any View { content }
}

extension TaskView: MenuContentHolding {
  var menuContent: any View { content }
}

extension AccessibilityModifierView: MenuContentHolding {
  var menuContent: any View { content }
}

extension ConditionalView: MenuContentHolding {
  var menuContent: any View {
    switch self {
    case .first(let view): view
    case .second(let view): view
    }
  }
}

extension Optional: MenuContentFlattening where Wrapped: View {
  func appendMenuEntries(isDisabled: Bool, into entries: inout [MenuEntry]) {
    if let wrapped = self {
      MenuContentReader.appendEntries(of: wrapped, isDisabled: isDisabled, into: &entries)
    }
  }
}

extension TupleView: MenuContentFlattening {
  func appendMenuEntries(isDisabled: Bool, into entries: inout [MenuEntry]) {
    for child in repeat each value {
      MenuContentReader.appendEntries(of: child, isDisabled: isDisabled, into: &entries)
    }
  }
}

extension EnvironmentModifierView: MenuContentFlattening {
  func appendMenuEntries(isDisabled: Bool, into entries: inout [MenuEntry]) {
    MenuContentReader.appendEntries(
      of: content, isDisabled: isDisabledByOwnModifiers(isDisabled), into: &entries)
  }

  /// Whether the environment modifiers this view applies around its content disable it: `isDisabled` as the views
  /// around already have it, turned by what the transform of this one does to `isEnabled`. The transform is what
  /// `EnvironmentModifierView` keeps to itself, so it is read by reflection; one no longer found there fails here,
  /// which `MenuTests` pins, until `Environment.swift` lets a menu read it.
  private func isDisabledByOwnModifiers(_ isDisabled: Bool) -> Bool {
    for child in Mirror(reflecting: self).children where child.label == "transform" {
      guard let transform = child.value as? @MainActor (inout EnvironmentValues) -> Void else {
        continue
      }
      var probe = EnvironmentValues()
      let wasEnabled = probe.isEnabled
      transform(&probe)
      return probe.isEnabled == wasEnabled ? isDisabled : !probe.isEnabled
    }
    fatalError(
      "PortableSwiftUI: a menu reads .disabled(_:) on an item of its content through the transform that "
        + "EnvironmentModifierView holds, which it no longer finds by reflection; make the transform readable in "
        + "Environment.swift")
  }
}

// MARK: - The trigger

/// The button that opens a `Menu`: a `SequoiaButtonRenderer` button titled by the menu's label, or the chrome of one
/// behind a label of any other view, as `TitleButton` and `ButtonChrome` are a `Button`'s. A click, Space or Return
/// opens the menu and a click closes it; opened by the keyboard, the menu highlights its first item that can be
/// picked. While the menu is open the button is drawn pressed and tells "expanded" as its value.
@MainActor
struct MenuTrigger: CustomPrimitiveView {
  /// The title drawn in the button, or `nil` behind a label of any other view.
  var title: String?
  var isPresented: Binding<Bool>
  var highlightedIndex: Binding<Int?>
  var firstEnabledIndex: Int?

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
    guard let title, !title.isEmpty else {
      return proposal.replacingUnspecifiedDimensions(
        by: Size(width: 0, height: metrics.buttonHeight))
    }
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: SequoiaButtonRenderer().titleWeight(for: buttonStyle),
      color: theme.colors.labelPrimary)
    let textWidth = textMeasurer.measure(title, style: textStyle, proposedWidth: nil).width
    return Size(
      width: textWidth + metrics.buttonHorizontalPadding * 2, height: metrics.buttonHeight)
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
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    var state = controlState(from: interaction)
    if isPresented.wrappedValue {
      state.isPressed = true
    }
    return SequoiaButtonRenderer().render(
      title: title ?? "",
      style: buttonStyle,
      role: nil,
      size: environment.controlSize,
      state: state,
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer)
  }
}

// MARK: - The list

/// The entries of a menu, one row each, as `MenuSurface` shows them: an item is a row of the control's height with its
/// title `MenuMetrics.itemHorizontalPadding` from the menu's edge, a separator a line of 1 pt, and every row as wide
/// as the widest title. The item at `highlightedIndex` is drawn on the accent color, in `labelOnAccent`, as the pointer
/// hovering an item or the arrow keys move the highlight to it; a disabled item, by `.disabled(_:)`, is drawn in
/// `labelDisabled` and takes no pointer and no focus; a destructive one is drawn in the destructive color.
///
/// Picking an item, by a click or by Return or Space on the row with the keyboard focus, sets `isPresented` to false
/// and runs the item's action. Down and Up move the highlight to the next or the previous item that can be picked,
/// past separators and disabled items; where nothing is highlighted they start from the row with the focus.
@MainActor
public struct MenuList: View {
  public var entries: [MenuEntry]
  public var highlightedIndex: Binding<Int?>
  public var isPresented: Binding<Bool>

  public init(entries: [MenuEntry], highlightedIndex: Binding<Int?>, isPresented: Binding<Bool>) {
    self.entries = entries
    self.highlightedIndex = highlightedIndex
    self.isPresented = isPresented
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(entries.indices) { index in
        MenuEntryRow(
          index: index,
          entries: entries,
          highlightedIndex: highlightedIndex,
          isPresented: isPresented
        )
        .disabled(entries[index].item?.isDisabled ?? false)
      }
    }
    .padding(.vertical, MenuMetrics.verticalPadding)
  }
}

/// One row of a `MenuList`: the item at `index` of `entries`, or the separator there. It takes the pointer and the
/// keys for its item alone, and moves the highlight over `entries` as `MenuList` says. An item's title has its capital
/// letters centered in the row by what the measurer of `sizeThatFits` measures of them.
@MainActor
struct MenuEntryRow: CustomPrimitiveView {
  var index: Int
  var entries: [MenuEntry]
  var highlightedIndex: Binding<Int?>
  var isPresented: Binding<Bool>

  @State private var measurerBox = TextMeasurerBox()

  private var entry: MenuEntry {
    guard entries.indices.contains(index) else {
      fatalError("PortableSwiftUI: a menu row was asked for entry \(index) of \(entries.count).")
    }
    return entries[index]
  }

  var isFocusable: Bool { entry.item != nil }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
    let textStyle = TextStyle(
      families: resolvedSequoiaTheme(in: environment).typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: Color.black)
    let widestTitle =
      entries.compactMap(\.item)
      .map { textMeasurer.measure($0.title, style: textStyle, proposedWidth: nil).width }
      .max() ?? 0
    return Size(
      width: widestTitle + MenuMetrics.itemHorizontalPadding * 2,
      height: entry.item == nil ? 1 : metrics.height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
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
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: color)
    let textMetrics =
      measurerBox.measurer.measureMetrics(item.title, style: textStyle, proposedWidth: nil)
    let textY = frame.y + (frame.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
    ops.append(
      .text(
        item.title,
        textStyle,
        at: Point(
          x: frame.x + MenuMetrics.itemHorizontalPadding,
          y: textY),
        width: max(0, frame.width - MenuMetrics.itemHorizontalPadding * 2)
      )
    )
    return ops
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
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

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    switch action {
    case .hoverEntered:
      highlightedIndex.wrappedValue = index
    case .clicked(_, .primary, _, _):
      activate(index)
    default:
      break
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    switch key {
    case .down:
      highlightedIndex.wrappedValue = Self.nextEnabledIndex(
        after: highlightedIndex.wrappedValue ?? index, in: entries)
      return true
    case .up:
      highlightedIndex.wrappedValue = Self.previousEnabledIndex(
        before: highlightedIndex.wrappedValue ?? index, in: entries)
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

  /// The first item that can be picked after `current`, which is `current` itself where there is none.
  static func nextEnabledIndex(after current: Int, in entries: [MenuEntry]) -> Int {
    let enabled = enabledItemIndices(in: entries)
    return enabled.first { $0 > current } ?? current
  }

  /// The last item that can be picked before `current`, which is `current` itself where there is none.
  static func previousEnabledIndex(before current: Int, in entries: [MenuEntry]) -> Int {
    let enabled = enabledItemIndices(in: entries)
    return enabled.last { $0 < current } ?? current
  }

  private func activate(_ target: Int?) {
    guard let target, let item = entries[target].item, !item.isDisabled else { return }
    isPresented.wrappedValue = false
    item.action()
  }
}

// MARK: - The surface and the view

/// The surface a menu is shown on, on macOS 15 Sequoia: the `.popover` material of `SequoiaMaterialSurface` as a
/// squircle of the panel corner radius over its shadow, in the Light or Dark theme of the environment, and the content
/// in `SequoiaColors.labelPrimary`. A `.popover` presenting it draws no card of its own, as it is a
/// `PresentationChromeView`.
@MainActor
public struct MenuSurface<Content: View>: View {
  public var content: Content

  @Environment(\.sequoiaTheme) private var theme

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    MaterialPanel(.popover, cornerRadius: theme.radii.panel, hasShadow: true) {
      content.foregroundStyle(theme.colors.labelPrimary)
    }
  }
}

extension MenuSurface: PresentationChromeView {}

/// A menu on macOS 15 Sequoia: a button showing `label` that opens the entries of `content` on a `MenuSurface`, as a
/// popover below the button, over everything else on the surface and moved inside its edges where it would leave it.
/// A click on the button, or Space or Return while it has the keyboard focus, opens the menu; a press outside it or
/// Escape, handled by no row, closes it, as the popover presentation does.
///
/// The content is read by `MenuContentReader`: a `Button` titled by one `Text` is an item, a `Text` a disabled item
/// and a `Divider` a separator. While the menu is open the keyboard focus ring holds its rows alone, so `Tab` moves
/// the focus from the button into the menu, where Down, Up, Return and Space act as `MenuList` says.
@MainActor
public struct Menu<Label: View, Content: View>: View {
  public var content: Content
  public var label: Label

  @Environment(\.self) private var environment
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
        MenuSurface {
          MenuList(entries: entries, highlightedIndex: $highlightedIndex, isPresented: $isPresented)
        }
      }
  }

  @ViewBuilder
  private func trigger(for entries: [MenuEntry]) -> some View {
    let firstEnabledIndex = MenuEntryRow.enabledItemIndices(in: entries).first
    if let text = label as? Text {
      MenuTrigger(
        title: text.content,
        isPresented: $isPresented,
        highlightedIndex: $highlightedIndex,
        firstEnabledIndex: firstEnabledIndex
      )
    } else {
      let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
      label
        .padding(.horizontal, metrics.buttonHorizontalPadding)
        .frame(minHeight: metrics.buttonHeight)
        .background {
          MenuTrigger(
            title: nil,
            isPresented: $isPresented,
            highlightedIndex: $highlightedIndex,
            firstEnabledIndex: firstEnabledIndex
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
