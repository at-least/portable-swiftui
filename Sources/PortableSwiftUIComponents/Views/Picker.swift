public import PortableSwiftUI

/// The dimensions of the popup button and the dropdown list of a `Picker` in the `.menu` style on macOS 15 Sequoia.
/// They are the design's values, not ones measured in the macOS 15 Tart VM.
enum PickerMenuMetrics: Sendable {
  /// Between the selected option's title and the chevron of the popup button; in the list, the checkmark column is
  /// as wide as this gap and the chevron, so the list is as wide as the button.
  static let titleIndicatorGap: Double = 8
  /// The chevron of the popup button, pointing down: this wide, and as tall as a chevron whose legs meet at 45 degrees
  /// are, `chevronThickness` thick.
  static let chevronWidth: Double = 6
  static let chevronThickness: Double = 1.5
  static var chevronHeight: Double { chevronWidth / 2 + chevronThickness / 2 }
  /// The checkmark column of the list: as wide as the gap and the chevron of the button.
  static var checkColumnWidth: Double { titleIndicatorGap + chevronWidth }
  /// Above the first row of the list and under the last one.
  static let listVerticalInset: Double = 5
  /// Between each side of the list and the highlight of a row.
  static let highlightInset: Double = 4
  /// The checkmark of the selected row, as wide as it is tall.
  static let checkmarkWidth: Double = 12
  /// Between the label of a radio group picker and its options.
  static let radioGroupLabelSpacing: Double = 6

  /// The width of the popup button and of the list, each showing a title as wide as `widestTitle`: the control's
  /// padding on either side of the title, and the checkmark column after it.
  static func width(widestTitle: Double, horizontalPadding: Double) -> Double {
    horizontalPadding * 2 + widestTitle + checkColumnWidth
  }

  /// The height of a list of `count` rows `rowHeight` tall.
  static func listHeight(count: Int, rowHeight: Double) -> Double {
    listVerticalInset * 2 + Double(count) * rowHeight
  }

  /// The rows of a list of `count` options filling `frame` between its insets, as tall each as the list was made
  /// for; none for an empty list.
  static func rowRects(count: Int, in frame: Rect) -> [Rect] {
    guard count > 0 else { return [] }
    let rowHeight = max(0, (frame.height - listVerticalInset * 2) / Double(count))
    return (0..<count).map { index in
      Rect(
        x: frame.x,
        y: frame.y + listVerticalInset + Double(index) * rowHeight,
        width: frame.width,
        height: rowHeight)
    }
  }
}

/// Pure-Swift renderer for the popup button of a `Picker` in the `.menu` style and for a row of the dropdown list it
/// opens, on macOS 15 Sequoia: a `SequoiaButtonRenderer` bordered button with the selected option's title and an
/// accent-colored chevron, and a row with a checkmark on the selected one and the highlighted one on the accent color.
/// Each title has its capital letters centered in its row by what the `textMeasurer` given to `renderButton` and
/// `renderRow` measures of them.
struct PickerMenuRenderer: Sendable {
  /// The text style of a title of the control's `metrics`, in `color`.
  static func titleStyle(
    metrics: SequoiaControlMetrics, families: [String], color: Color, weight: FontWeight = .regular
  ) -> TextStyle {
    TextStyle(families: families, size: metrics.fontSize, weight: weight, color: color)
  }

  /// The width `titles` make the popup button and the list: that of the widest of them, measured by `textMeasurer`.
  @MainActor
  static func width(
    titles: [String],
    metrics: SequoiaControlMetrics,
    families: [String],
    textMeasurer: any TextMeasurer
  ) -> Double {
    let style = titleStyle(metrics: metrics, families: families, color: .black)
    let widest =
      titles
      .map { title in
        title.isEmpty ? 0 : textMeasurer.measure(title, style: style, proposedWidth: nil).width
      }
      .max() ?? 0
    return PickerMenuMetrics.width(
      widestTitle: widest, horizontalPadding: metrics.horizontalPadding)
  }

  /// Draws the popup button titled `title` in `frame`: the chrome `SequoiaButtonRenderer` draws for a bordered
  /// button, pressed while the list is `isOpen`, the title at the control's padding, and a chevron in the checkmark
  /// column at the trailing edge. The widest of the titles of the picker's options sizes the button
  /// (`width(titles:metrics:families:textMeasurer:)`), so it keeps its width as the selection changes; `title` is
  /// the selected one's, or empty where no option is selected. `textMeasurer` measures the title, whose capitals are
  /// centered in the button. The control is named `accessibilityLabel` and tells `title` as its value.
  @MainActor
  func renderButton(
    title: String,
    isOpen: Bool,
    accessibilityLabel: String,
    size: ControlSize,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let metrics = theme.metrics(for: size)
    var buttonState = state
    if isOpen {
      buttonState.isPressed = true
    }
    var ops = SequoiaButtonRenderer().render(
      title: "",
      style: .bordered,
      role: nil,
      size: size,
      state: buttonState,
      frame: frame,
      theme: theme,
      textMeasurer: textMeasurer
    ).drawOps

    let textColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
    if !title.isEmpty {
      let titleStyle = Self.titleStyle(
        metrics: metrics, families: theme.typography.families, color: textColor)
      let titleMetrics = textMeasurer.measureMetrics(title, style: titleStyle, proposedWidth: nil)
      ops.append(
        .text(
          title,
          titleStyle,
          at: Point(
            x: frame.x + metrics.horizontalPadding,
            y: frame.y + sequoiaVerticallyCenteredTextY(in: frame.height, metrics: titleMetrics)),
          width: max(
            0, frame.width - metrics.horizontalPadding * 2 - PickerMenuMetrics.checkColumnWidth)))
    }

    let chevronColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.accent
    ops.append(
      contentsOf: SequoiaGlyphs.chevron(
        in: Self.chevronBox(in: frame, horizontalPadding: metrics.horizontalPadding),
        direction: .down,
        color: chevronColor,
        thickness: PickerMenuMetrics.chevronThickness))

    let accessibility = AccessibilityInfo(
      role: .button,
      label: accessibilityLabel,
      value: title.isEmpty ? nil : title,
      bounds: frame,
      actions: state.isDisabled ? [] : [.press, .focus])
    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  /// The box the popup button's chevron is drawn in: `PickerMenuMetrics.chevronWidth` wide at the trailing edge of
  /// `frame`, `horizontalPadding` inside it, and centered across the button.
  static func chevronBox(in frame: Rect, horizontalPadding: Double) -> Rect {
    Rect(
      x: frame.maxX - horizontalPadding - PickerMenuMetrics.chevronWidth,
      y: frame.y + (frame.height - PickerMenuMetrics.chevronHeight) / 2,
      width: PickerMenuMetrics.chevronWidth,
      height: PickerMenuMetrics.chevronHeight)
  }

  /// Draws one row of the open list in `frame`: the `highlighted` row filled with the accent color, rounded by
  /// `highlightCornerRadius` and pressed where `isPressed`, its title and its checkmark in the on-accent color; a
  /// disabled row's title in the disabled label color; a checkmark, `SequoiaGlyphs`', on the `selected` row.
  /// `textMeasurer` measures the title, whose capitals are centered in the row.
  @MainActor
  func renderRow(
    title: String,
    isSelected: Bool,
    isHighlighted: Bool,
    isPressed: Bool,
    isDisabled: Bool,
    metrics: SequoiaControlMetrics,
    highlightCornerRadius: Double,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let textColor: Color =
      isHighlighted
      ? theme.colors.labelOnAccent
      : (isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary)
    var ops: [DrawOp] = []
    if isHighlighted {
      ops.append(
        .fillSquircle(
          Rect(
            x: frame.x + PickerMenuMetrics.highlightInset,
            y: frame.y,
            width: max(0, frame.width - PickerMenuMetrics.highlightInset * 2),
            height: frame.height),
          cornerRadius: highlightCornerRadius,
          isPressed ? theme.colors.accentPressed : theme.colors.accent))
    }
    if isSelected {
      let box = PickerMenuMetrics.checkmarkWidth
      ops.append(
        contentsOf: SequoiaGlyphs.checkmark(
          in: Rect(
            x: frame.x + metrics.horizontalPadding,
            y: frame.y + (frame.height - box) / 2,
            width: box,
            height: box),
          color: textColor,
          lineWidth: max(1.3, box * 0.13)))
    }
    let textX = frame.x + metrics.horizontalPadding + PickerMenuMetrics.checkColumnWidth
    let titleStyle = Self.titleStyle(
      metrics: metrics, families: theme.typography.families, color: textColor)
    let titleMetrics = textMeasurer.measureMetrics(title, style: titleStyle, proposedWidth: nil)
    ops.append(
      .text(
        title,
        titleStyle,
        at: Point(
          x: textX,
          y: frame.y + sequoiaVerticallyCenteredTextY(in: frame.height, metrics: titleMetrics)),
        width: max(0, frame.maxX - textX - metrics.horizontalPadding)))

    let accessibility = AccessibilityInfo(
      role: .button,
      label: title,
      value: isSelected ? "selected" : nil,
      bounds: frame,
      actions: isDisabled ? [] : [.press, .focus])
    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }
}

/// A control that picks one of several options, writing the picked option's tag to `selection` and showing as the
/// current one the option whose tag equals `selection`.
///
/// Each option of `content` is a view tagged with `.tag(_:)`, its tag a value of the selection's type, or of the type
/// an optional selection wraps: `Picker("Flavor", selection: $flavor) { Text("Chocolate").tag("Chip") }`. An option's
/// title is the content of the `Text` it is, through the modifiers around it; a view of any other type is titled by its
/// accessibility label, else by nothing. An option without a tag, or with a tag of another type, is refused when the
/// picker's content is read. An option disabled by `.disabled(true)`, inside its `.tag(_:)` or around it, takes no
/// click and no key, whatever the style, and is drawn disabled in the `.menu`, `.inline` and `.segmented` styles, its
/// segment titled in the disabled label color, as in the `.radioGroup` style.
///
/// How it looks and behaves comes from `pickerStyle(_:)` in its environment, `.automatic` where none is set, which is
/// `.menu` on the macOS 15 Sequoia desktop:
/// - `.menu`: the label, then a popup button as wide as its widest option, showing the selected option's title or
///   nothing where no option's tag equals the selection. A click on it, or Space or Return while it has the keyboard
///   focus, opens the list of the options as a popover `PresentationMetrics.popoverSpacing` under the button, as wide
///   as it, the selected row with a checkmark; where the list would leave the surface below, it opens above the
///   button, and where the surface is too short for it, its rows scroll in it. The row the pointer hovers or presses
///   is highlighted, and the one Up, Down, Home and End move the highlight to, wrapping at the ends; a click on a row,
///   a press on one followed by a release over another, or Return or Space on the highlighted one picks it and closes
///   the list; a press outside the list, or Escape, closes it without a pick. While the list is open it is the
///   surface's only focusable control, so `Tab` moves the keyboard focus into it, as into a sheet's controls. While
///   the button has the focus and the list is closed, Up and Down pick the previous and the next option.
/// - `.segmented`: a `SegmentedControl` with a segment for each option; the label is shown nowhere. A click on a
///   segment, or Left and Right while it has the keyboard focus, picks an option, a disabled one never: a disabled
///   option's segment is titled in the disabled label color and Left and Right step over it to the next that can be
///   picked.
/// - `.radioGroup`: the label over a `RadioGroup` with a radio button for each option. A click on one, or the arrow
///   keys while it has the keyboard focus, picks an option, skipping the disabled ones.
/// - `.inline`: the label over the rows of the list a `.menu` picker opens, shown in place: a row for each option, as
///   wide as the picker is proposed and as tall as the control, with a checkmark on the selected one. A click on a row
///   picks it, and Space or Return on a row with the keyboard focus picks it too, as `Tab` reaches each row that can
///   be picked; a disabled row is drawn in the disabled label color and takes no pointer and no key.
///
/// The label names the picker for accessibility, as a `Text` by its content through the modifiers around it and as a
/// view of any other type by its first `Text`, and the selected option's title is its value. Where `labelsHidden()`
/// hides the labels of the subtree, the label is drawn nowhere in any style and still names the picker. Light and Dark
/// come from `EnvironmentValues.sequoiaTheme`.
@MainActor
public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: View {
  /// The segment index `SegmentedControl` draws as none selected, for a selection that is no option's tag.
  private static var noSegmentIndex: Int { -1 }
  /// The radio option ID `RadioGroup` draws as none selected, for a selection that is no option's tag.
  private static var noRadioID: String { "" }

  public var selection: Binding<SelectionValue>
  public var content: Content
  public var label: Label

  @Environment(\.pickerStyle) private var pickerStyle
  @Environment(\.labelsHidden) private var labelsHidden
  @State private var isMenuPresented = false

  public init(
    selection: Binding<SelectionValue>,
    @ViewBuilder content: () -> Content,
    @ViewBuilder label: () -> Label
  ) {
    self.selection = selection
    self.content = content()
    self.label = label()
  }

  /// Creates a picker labeled `title`.
  public init(
    _ title: String,
    selection: Binding<SelectionValue>,
    @ViewBuilder content: () -> Content
  ) where Label == Text {
    self.init(selection: selection, content: content) { Text(title) }
  }

  public var body: some View {
    let options = pickerOptions()
    let labelTitle = label.optionTitle()
    switch pickerStyle {
    case .segmented:
      segmentedPicker(options, labelTitle: labelTitle)
    case .radioGroup:
      radioGroupPicker(options, labelTitle: labelTitle)
    case .inline:
      inlinePicker(options, labelTitle: labelTitle)
    case .menu:
      menuPicker(options, labelTitle: labelTitle)
    }
  }

  /// The `.segmented` picker: the segments are the options' titles, the selected segment the option whose tag
  /// equals the selection, and a disabled option's segment a disabled one: titled in the disabled label color, which a
  /// click, or Left or Right reaching it, changes nothing.
  private func segmentedPicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    SegmentedControl(
      label: labelTitle,
      segments: options.map(\.title),
      selectedIndex: Binding(
        get: { selectedIndex(in: options) ?? Self.noSegmentIndex },
        set: { index in
          if options.indices.contains(index), !options[index].isDisabled {
            selection.wrappedValue = value(of: options[index])
          }
        }),
      disabledSegments: Set(options.indices.filter { options[$0].isDisabled }))
  }

  /// The `.radioGroup` picker: the label over a radio button for each option, disabled with it, the radio IDs being
  /// the options' indexes, as `RadioGroup` selects by a `String`. The label is left out where `labelsHidden()` hides
  /// the labels of the subtree.
  private func radioGroupPicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    VStack(alignment: .leading, spacing: PickerMenuMetrics.radioGroupLabelSpacing) {
      if !labelsHidden {
        label
      }
      RadioGroup(
        label: labelTitle,
        options: options.enumerated().map { index, option in
          SequoiaRadioOption(
            id: Self.radioID(for: index), label: option.title, isDisabled: option.isDisabled)
        },
        selection: Binding(
          get: { selectedIndex(in: options).map { Self.radioID(for: $0) } ?? Self.noRadioID },
          set: { id in
            if let index = options.indices.first(where: { Self.radioID(for: $0) == id }),
              !options[index].isDisabled
            {
              selection.wrappedValue = value(of: options[index])
            }
          }))
    }
  }

  /// The `.inline` picker: the label over the rows of the list a `.menu` picker opens, shown in place, as wide as the
  /// picker is proposed. The label is left out where `labelsHidden()` hides the labels of the subtree.
  private func inlinePicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    VStack(alignment: .leading, spacing: PickerMenuMetrics.radioGroupLabelSpacing) {
      if !labelsHidden {
        label
      }
      InlinePickerList(
        options: options,
        selectedIndex: selectedIndex(in: options),
        onSelect: { pick($0, in: options) })
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(labelTitle)
    .accessibilityValue(selectedIndex(in: options).map { options[$0].title })
  }

  /// The `.menu` picker: the label, then the popup button, which presents the open list as a popover of its bounds.
  /// The label is left out where `labelsHidden()` hides the labels of the subtree.
  private func menuPicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    HStack(spacing: defaultStackSpacing) {
      if !labelsHidden {
        label
      }
      PickerMenuButton(
        titles: options.map(\.title),
        title: selectedIndex(in: options).map { options[$0].title } ?? "",
        accessibilityLabel: labelTitle,
        isOpen: isMenuPresented,
        onOpen: { isMenuPresented = true },
        onStep: { stepSelection($0, in: options) }
      )
      .popover(isPresented: $isMenuPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
        PickerMenuList(
          options: options,
          selectedIndex: selectedIndex(in: options),
          onSelect: { pick($0, in: options) })
      }
    }
  }

  /// The options of the content, each checked to be tagged with a value of the selection's type.
  private func pickerOptions() -> [TaggedOption] {
    let options = content.taggedOptions()
    for option in options {
      _ = value(of: option)
    }
    return options
  }

  /// The index of the option whose tag equals the selection, or `nil` where none does.
  private func selectedIndex(in options: [TaggedOption]) -> Int? {
    let current = selection.wrappedValue
    return options.firstIndex { $0.selectionValue(as: SelectionValue.self) == current }
  }

  /// The tag of `option` as a value of the selection's type, which every option's tag is.
  private func value(of option: TaggedOption) -> SelectionValue {
    guard let value = option.selectionValue(as: SelectionValue.self) else {
      fatalError(
        "PortableSwiftUI: the Picker option \"\(option.title)\" is tagged \(option.tag.base), of type "
          + "\(type(of: option.tag.base)), which is neither the selection's type \(SelectionValue.self) nor the type "
          + "an optional selection wraps; tag every option with a value of the selection's type.")
    }
    return value
  }

  /// Picks the option at `index` of `options`, where there is one and it is not disabled, and closes the list.
  private func pick(_ index: Int, in options: [TaggedOption]) {
    guard options.indices.contains(index), !options[index].isDisabled else { return }
    selection.wrappedValue = value(of: options[index])
    isMenuPresented = false
  }

  /// Picks the nearest option `delta`'s way from the selected one in `options`, one step, wrapping at the ends and
  /// passing over the disabled ones, whether or not the selected one is disabled itself; the first one that can be picked for a step forward and the last one for a step back where no
  /// option is selected. Nothing where there is no option that can be picked.
  private func stepSelection(_ delta: Int, in options: [TaggedOption]) {
    let enabled = options.indices.filter { !options[$0].isDisabled }
    guard !enabled.isEmpty else { return }
    let current = selectedIndex(in: options)
    let target: Int
    if let current {
      target =
        delta > 0
        ? enabled.first { $0 > current } ?? enabled[0]
        : enabled.last { $0 < current } ?? enabled[enabled.count - 1]
    } else {
      target = delta > 0 ? enabled[0] : enabled[enabled.count - 1]
    }
    selection.wrappedValue = value(of: options[target])
  }

  /// The ID `RadioGroup` knows the option at `index` by.
  private static func radioID(for index: Int) -> String {
    "option-\(index)"
  }
}

/// The popup button of a `Picker` in the `.menu` style, drawn by `PickerMenuRenderer` in one place: as wide as the
/// widest of `titles`, titled by `title`. A click on it, or Space or Return while it has the keyboard focus, runs
/// `onOpen`; Up and Down run `onStep` with `-1` and `1`.
@MainActor
struct PickerMenuButton: CustomPrimitiveView {
  var titles: [String]
  var title: String
  var accessibilityLabel: String
  var isOpen: Bool
  var onOpen: @MainActor () -> Void
  var onStep: @MainActor (Int) -> Void

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    return Size(
      width: PickerMenuRenderer.width(
        titles: titles, metrics: metrics, families: theme.typography.families,
        textMeasurer: textMeasurer),
      height: metrics.height)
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
    render(
      frame: frame, environment: environment, interaction: interaction, textMeasurer: textMeasurer
    )
    .accessibility
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      onOpen()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    switch key {
    case .space, .enter:
      onOpen()
      return true
    case .down:
      onStep(1)
      return true
    case .up:
      onStep(-1)
      return true
    default:
      return false
    }
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    PickerMenuRenderer().renderButton(
      title: title,
      isOpen: isOpen,
      accessibilityLabel: accessibilityLabel,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: textMeasurer)
  }
}

/// The rows of the list of a `Picker` in the `.inline` style, shown in place: a `PickerMenuRow` for each option, as
/// wide as the list is proposed, under one another. The highlight is on the row the pointer hovers or presses, or the
/// one the arrow keys move it to, as in the list a `.menu` picker opens; a click on a row, or Return or Space on a row
/// with the keyboard focus, picks it, running `onSelect`. A disabled row is disabled as a view, so it takes no pointer
/// and no focus.
@MainActor
struct InlinePickerList: View {
  var options: [TaggedOption]
  var selectedIndex: Int?
  var onSelect: @MainActor (Int) -> Void

  @State private var highlightedIndex: Int?
  /// No scroll view clips the rows shown in place, so that its frame stays unknown.
  @State private var viewport = ListViewport()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(options.indices) { index in
        PickerMenuRow(
          index: index,
          options: options,
          selectedIndex: selectedIndex,
          highlightedIndex: $highlightedIndex,
          onSelect: onSelect,
          viewport: viewport,
          clearsHighlightOnExit: true
        )
        .disabled(options[index].isDisabled)
      }
    }
  }
}

/// The open list of a `Picker` in the `.menu` style, on the popover material of `MenuListSurface`: a row for each of
/// `options`, as wide as the popup button, with a checkmark on the `selectedIndex` one. The highlighted row is that
/// one when the list mounts, else the first that can be picked, and then the row the pointer hovers or presses, or
/// the one Up, Down, Home and End move the highlight to, wrapping at the ends and passing over the disabled rows; a
/// disabled row is drawn in the disabled label color and takes no pointer and no key. A click picks the row it is on,
/// a press on a row followed by a release over another picks that one, and Return or Space the highlighted one,
/// running `onSelect`; Escape is left to the presentation, which closes the list. The rows are the list's only
/// focusable controls while it is open.
@MainActor
struct PickerMenuList: View, PresentationChromeView {
  var options: [TaggedOption]
  var selectedIndex: Int?
  var onSelect: @MainActor (Int) -> Void

  @Environment(\.self) private var environment
  @State private var highlightedIndex: Int?
  @State private var viewport = ListViewport()

  init(
    options: [TaggedOption],
    selectedIndex: Int?,
    onSelect: @escaping @MainActor (Int) -> Void
  ) {
    self.options = options
    self.selectedIndex = selectedIndex
    self.onSelect = onSelect
    let enabled = options.indices.filter { !options[$0].isDisabled }
    _highlightedIndex = State(
      initialValue: selectedIndex.flatMap { enabled.contains($0) ? $0 : nil } ?? enabled.first)
  }

  var body: some View {
    let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
    MenuListSurface(
      sizing: MenuListSizing(
        titles: options.map(\.title),
        leadingInset: metrics.horizontalPadding,
        trailingInset: metrics.horizontalPadding + PickerMenuMetrics.checkColumnWidth,
        rowCount: options.count,
        separatorCount: 0,
        verticalInset: PickerMenuMetrics.listVerticalInset)
    ) {
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(options.indices) { index in
            PickerMenuRow(
              index: index,
              options: options,
              selectedIndex: selectedIndex,
              highlightedIndex: $highlightedIndex,
              onSelect: onSelect,
              viewport: viewport
            )
            .disabled(options[index].isDisabled)
          }
        }
        .padding(.vertical, PickerMenuMetrics.listVerticalInset)
      }
      .onGeometryChange(for: Rect.self, of: { $0.frame(in: .global) }) { viewport.frame = $0 }
    }
  }
}

/// One row of the open list of a `Picker`: the option at `index` of `options`, as wide as it is proposed, by
/// `MenuListSurface`, and as tall as the control. It takes the pointer and the keys for its row alone and moves the
/// highlight over `options` as `PickerMenuList` says.
@MainActor
struct PickerMenuRow: CustomPrimitiveView {
  var index: Int
  var options: [TaggedOption]
  var selectedIndex: Int?
  var highlightedIndex: Binding<Int?>
  var onSelect: @MainActor (Int) -> Void
  var viewport: ListViewport
  /// Whether the highlight goes as the pointer leaves the row: in the `.inline` style, whose rows are focusable beside
  /// one another. An open list keeps it.
  var clearsHighlightOnExit = false

  private var option: TaggedOption {
    guard options.indices.contains(index) else {
      fatalError(
        "PortableSwiftUI: a picker list row was asked for option \(index) of \(options.count).")
    }
    return options[index]
  }

  private var enabledIndices: [Int] {
    options.indices.filter { !options[$0].isDisabled }
  }

  var isFocusable: Bool { !option.isDisabled }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    guard let proposedWidth = proposal.width, proposedWidth.isFinite else {
      // Proposed no width, outside a `PickerMenuList`: as wide as its own title makes the popup button.
      return Size(
        width: PickerMenuRenderer.width(
          titles: [option.title], metrics: metrics, families: theme.typography.families,
          textMeasurer: textMeasurer),
        height: metrics.height)
    }
    return Size(width: max(0, proposedWidth), height: metrics.height)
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
    render(
      frame: frame, environment: environment, interaction: interaction, textMeasurer: textMeasurer
    )
    .accessibility
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    guard !option.isDisabled else { return }
    switch action {
    case .hoverEntered, .pressed(_, .primary, _, _):
      highlightedIndex.wrappedValue = index
    case .hoverExited:
      // Left highlighted, the row the pointer was on would be the one Space or Return picks from another.
      if clearsHighlightOnExit, highlightedIndex.wrappedValue == index {
        highlightedIndex.wrappedValue = nil
      }
    case .dragged(_, .primary, let position, _):
      highlightedIndex.wrappedValue = enabledRow(at: position, around: frame)
    case .released(_, .primary, let position, let isInside):
      if !isInside, let row = enabledRow(at: position, around: frame) {
        onSelect(row)
      }
    case .clicked(_, .primary, _, _):
      onSelect(index)
    default:
      break
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    let enabled = enabledIndices
    guard !enabled.isEmpty else { return false }
    let current = highlightedIndex.wrappedValue ?? index
    switch key {
    case .down:
      highlightedIndex.wrappedValue = enabled.first { $0 > current } ?? enabled[0]
      return true
    case .up:
      highlightedIndex.wrappedValue = enabled.last { $0 < current } ?? enabled[enabled.count - 1]
      return true
    case .home:
      highlightedIndex.wrappedValue = enabled[0]
      return true
    case .end:
      highlightedIndex.wrappedValue = enabled[enabled.count - 1]
      return true
    case .enter, .space:
      onSelect(highlightedIndex.wrappedValue ?? index)
      return true
    default:
      return false
    }
  }

  /// The frame of the whole list, from this row's own `frame`: the inset and the rows above it, and the rows under.
  private func listFrame(for frame: Rect) -> Rect {
    Rect(
      x: frame.x,
      y: frame.y - PickerMenuMetrics.listVerticalInset - Double(index) * frame.height,
      width: frame.width,
      height: PickerMenuMetrics.listVerticalInset * 2 + Double(options.count) * frame.height)
  }

  /// The option that can be picked whose row holds `position` in the list this `frame` is a row of, or `nil`, as where
  /// the list does not show `position`.
  private func enabledRow(at position: Point, around frame: Rect) -> Int? {
    guard viewport.shows(position) else { return nil }
    let rects = PickerMenuMetrics.rowRects(count: options.count, in: listFrame(for: frame))
    return zip(rects, options.indices).first {
      $0.contains(position) && !options[$1].isDisabled
    }?.1
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let theme = resolvedSequoiaTheme(in: environment)
    return PickerMenuRenderer().renderRow(
      title: option.title,
      isSelected: selectedIndex == index,
      isHighlighted: highlightedIndex.wrappedValue == index,
      isPressed: interaction.isPressed,
      isDisabled: option.isDisabled || interaction.isDisabled,
      metrics: theme.metrics(for: environment.controlSize),
      highlightCornerRadius: theme.radii.control(for: environment.controlSize),
      frame: frame,
      theme: theme,
      textMeasurer: textMeasurer)
  }
}
