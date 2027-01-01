public import PortableSwiftUI

/// The dimensions of the popup button and the dropdown list of a `Picker` in the `.menu` style on macOS 15 Sequoia.
/// They are the design's values, not ones measured in the macOS 15 Tart VM.
enum PickerMenuMetrics: Sendable {
  /// Between the selected option's title and the chevrons of the popup button; in the list, the checkmark column is
  /// as wide as this gap and the chevrons together, so the list is as wide as the button.
  static let titleIndicatorGap: Double = 8
  /// The chevrons of the popup button: two, one pointing up over one pointing down, each this wide.
  static let indicatorWidth: Double = 6
  /// Between the two chevrons.
  static let indicatorGap: Double = 1
  /// A chevron's height: half its width, as its legs meet at 45 degrees.
  static var indicatorHeight: Double { indicatorWidth / 2 }
  /// The checkmark column of the list: as wide as the gap and the chevrons of the button.
  static var checkColumnWidth: Double { titleIndicatorGap + indicatorWidth }
  /// Above the first row of the list and under the last one.
  static let listVerticalInset: Double = 5
  /// Between each side of the list and the highlight of a row.
  static let highlightInset: Double = 4
  /// The checkmark of the selected row, as wide as it is tall.
  static let checkmarkWidth: Double = 12
  /// The corner radius of the list's surface.
  static let cornerRadius: Double = 6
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

/// Pure-Swift renderer for the popup button of a `Picker` in the `.menu` style and for the dropdown list it opens,
/// on macOS 15 Sequoia: a bordered control with the selected option's title and two accent-colored chevrons, and a
/// list on the popover material with a checkmark on the selected row and the highlighted one on the accent color.
/// Each title has its capital letters centered in its row by what the `textMeasurer` given to `renderButton` and
/// `renderList` measures of them.
struct PickerMenuRenderer: Sendable {
  /// The text style of a title of the control's `metrics`, in `color`.
  static func titleStyle(
    metrics: SequoiaControlMetrics, families: [String], color: Color, weight: FontWeight = .regular
  ) -> TextStyle {
    TextStyle(families: families, size: metrics.fontSize, weight: weight, color: color)
  }

  /// The width `titles` makes the popup button and the list: that of the widest of them, measured by `textMeasurer`.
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

  /// Draws the popup button titled `title` in `frame`. The widest of the titles of the picker's options sizes the
  /// button (`width(titles:metrics:families:textMeasurer:)`), so it keeps its width as the selection changes; `title`
  /// is the selected one's, or empty where no option is selected. `isOpen` draws it pressed, as it looks while its
  /// list is open. `textMeasurer` measures the title, whose capitals are centered in the button.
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
    let cornerRadius = theme.radii.control(for: size)
    let isPressed = state.isPressed || isOpen
    var ops: [DrawOp] = []

    if !state.isDisabled && !isPressed {
      ops.append(
        .blurShadow(
          frame,
          cornerRadius: cornerRadius,
          continuous: true,
          offset: Point(x: 0, y: 0.5),
          blurSigma: 1.5,
          spread: 0,
          theme.colors.shadowColor))
    }
    ops.append(
      .fillSquircle(
        frame,
        cornerRadius: cornerRadius,
        Self.buttonFill(state: state, isPressed: isPressed, theme: theme)))
    ops.append(
      .strokeSquircle(
        frame,
        cornerRadius: cornerRadius,
        lineWidth: 1,
        state.isDisabled ? theme.colors.controlBorderDisabled : theme.colors.controlBorder))

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      ops.append(
        .strokeSquircle(
          Rect(
            x: frame.x - outset,
            y: frame.y - outset,
            width: frame.width + outset * 2,
            height: frame.height + outset * 2),
          cornerRadius: cornerRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    let textColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
    if !title.isEmpty {
      let titleStyle = Self.titleStyle(
        metrics: metrics, families: theme.typography.families, color: textColor)
      let titleMetrics = textMeasurer.measureMetrics(title, style: titleStyle, proposedWidth: nil)
      let titleY =
        frame.y + (frame.height + titleMetrics.capHeight) / 2 - titleMetrics.firstBaseline
      let titleX = frame.x + metrics.horizontalPadding
      ops.append(
        .text(
          title,
          titleStyle,
          at: Point(x: titleX, y: titleY),
          width: max(
            0, frame.width - metrics.horizontalPadding * 2 - PickerMenuMetrics.checkColumnWidth)))
    }

    let indicatorColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.accent
    ops.append(
      contentsOf: Self.chevrons(
        centerX: frame.maxX - metrics.horizontalPadding - PickerMenuMetrics.indicatorWidth / 2,
        centerY: frame.y + frame.height / 2,
        width: PickerMenuMetrics.indicatorWidth,
        gap: PickerMenuMetrics.indicatorGap,
        color: indicatorColor))

    let accessibility = AccessibilityInfo(
      role: .button,
      label: accessibilityLabel,
      value: title.isEmpty ? nil : title,
      bounds: frame,
      actions: state.isDisabled ? [] : [.press, .focus])
    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  /// The fill of the popup button: that of a bordered button, pressed while its list is open.
  private static func buttonFill(
    state: ControlState, isPressed: Bool, theme: SequoiaTheme
  ) -> Color {
    if state.isDisabled { return theme.colors.controlFillDisabled }
    if isPressed { return theme.colors.controlFillPressed }
    if !state.appearsActive { return theme.colors.controlFill }
    if state.isHovered { return theme.colors.controlFillHover }
    return theme.colors.controlFill
  }

  /// Two chevrons one over the other, the upper pointing up and the lower pointing down, `width` wide each and `gap`
  /// apart, centered on `(centerX, centerY)`: the indicator of a popup button.
  static func chevrons(
    centerX: Double, centerY: Double, width: Double, gap: Double, color: Color
  ) -> [DrawOp] {
    let height = width / 2
    let top = centerY - (height * 2 + gap) / 2
    return
      chevron(vertex: Point(x: centerX, y: top), width: width, pointsDown: false, color: color)
      + chevron(
        vertex: Point(x: centerX, y: top + height + gap + height), width: width, pointsDown: true,
        color: color)
  }

  /// One chevron `width` wide whose point is `vertex`, pointing down or up: two legs meeting there at 45 degrees.
  static func chevron(vertex: Point, width: Double, pointsDown: Bool, color: Color) -> [DrawOp] {
    let leg = width / 2 * 2.squareRoot()
    let thickness = max(1, width / 6)
    let radius = thickness / 2
    var ops: [DrawOp] = []
    for angle in [45.0, -45.0] {
      // A bar lies along the axis rotated by `angle`, y growing downwards: 45 degrees points down-right, -45 up-right.
      // A leg runs from the vertex down and out for a chevron pointing up, and up and out for one pointing down.
      let fromVertex = (angle > 0) != pointsDown
      ops.append(.save)
      ops.append(.translate(x: vertex.x, y: vertex.y))
      ops.append(.rotate(degrees: angle))
      ops.append(
        .fillRoundedRect(
          Rect(x: fromVertex ? 0 : -leg, y: -radius, width: leg, height: thickness),
          cornerRadius: radius,
          color))
      ops.append(.restore)
    }
    return ops
  }

  /// Draws the open list of `titles` in `frame` on the popover material, its rows those of
  /// `PickerMenuMetrics.rowRects(count:in:)`: a checkmark on the `selectedIndex` row, and the `highlightedIndex` row
  /// filled with the accent color, rounded by `highlightCornerRadius`, its text and checkmark in the on-accent color.
  /// `textMeasurer` measures each title, whose capitals are centered in its row.
  @MainActor
  func renderList(
    titles: [String],
    selectedIndex: Int?,
    highlightedIndex: Int?,
    label: String,
    metrics: SequoiaControlMetrics,
    highlightCornerRadius: Double,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    var ops = SequoiaMaterialSurface().drawOps(
      role: .popover,
      frame: frame,
      cornerRadius: PickerMenuMetrics.cornerRadius,
      showsShadow: true,
      theme: theme)
    let validSelected = selectedIndex.flatMap { titles.indices.contains($0) ? $0 : nil }
    let validHighlighted =
      state.isDisabled ? nil : highlightedIndex.flatMap { titles.indices.contains($0) ? $0 : nil }
    let rects = PickerMenuMetrics.rowRects(count: titles.count, in: frame)

    for (index, rect) in rects.enumerated() {
      let isHighlighted = index == validHighlighted
      if isHighlighted {
        let highlight = Rect(
          x: frame.x + PickerMenuMetrics.highlightInset,
          y: rect.y,
          width: max(0, frame.width - PickerMenuMetrics.highlightInset * 2),
          height: rect.height)
        ops.append(
          .fillSquircle(highlight, cornerRadius: highlightCornerRadius, theme.colors.accent))
      }
      let textColor: Color
      if isHighlighted {
        textColor = theme.colors.labelOnAccent
      } else if state.isDisabled {
        textColor = theme.colors.labelDisabled
      } else {
        textColor = theme.colors.labelPrimary
      }
      if index == validSelected {
        let box = PickerMenuMetrics.checkmarkWidth
        ops.append(
          contentsOf: Self.checkmark(
            in: Rect(
              x: rect.x + metrics.horizontalPadding,
              y: rect.y + (rect.height - box) / 2,
              width: box,
              height: box),
            color: textColor))
      }
      let textX = rect.x + metrics.horizontalPadding + PickerMenuMetrics.checkColumnWidth
      let titleStyle = Self.titleStyle(
        metrics: metrics, families: theme.typography.families, color: textColor)
      let titleMetrics =
        textMeasurer.measureMetrics(titles[index], style: titleStyle, proposedWidth: nil)
      let textY = rect.y + (rect.height + titleMetrics.capHeight) / 2 - titleMetrics.firstBaseline
      ops.append(
        .text(
          titles[index],
          titleStyle,
          at: Point(x: textX, y: textY),
          width: max(0, rect.maxX - textX - metrics.horizontalPadding)))
    }

    let accessibility = AccessibilityInfo(
      role: .group,
      label: label,
      value: validHighlighted.map { titles[$0] },
      bounds: frame,
      actions: [])
    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  /// A checkmark in `rect`: a short leg and a long leg meeting at its vertex, as the checkbox of a toggle draws it.
  static func checkmark(in rect: Rect, color: Color) -> [DrawOp] {
    let boxSize = rect.width
    let stroke = max(1.3, boxSize * 0.13)
    let corner = stroke * 0.5
    let pivotX = rect.x + boxSize * 0.42
    let pivotY = rect.y + boxSize * 0.67
    let shortLength = boxSize * 0.28
    let longLength = boxSize * 0.50
    return [
      .save,
      .translate(x: pivotX, y: pivotY),
      .rotate(degrees: 45),
      .fillRoundedRect(
        Rect(x: -shortLength + corner, y: -corner, width: shortLength, height: stroke),
        cornerRadius: corner,
        color),
      .restore,
      .save,
      .translate(x: pivotX, y: pivotY),
      .rotate(degrees: -45),
      .fillRoundedRect(
        Rect(x: -corner, y: -corner, width: longLength, height: stroke),
        cornerRadius: corner,
        color),
      .restore,
    ]
  }
}

/// A control that picks one of several options, writing the picked option's tag to `selection` and showing as the
/// current one the option whose tag equals `selection`.
///
/// Each option of `content` is a view tagged with `.tag(_:)`, its tag a value of the selection's type, or of the type
/// an optional selection wraps: `Picker("Flavor", selection: $flavor) { Text("Chocolate").tag("Chip") }`. An option's
/// title is the content of the `Text` it is, through the modifiers around it; a view of any other type is titled by its
/// accessibility label, else by nothing. An option without a tag, or with a tag of another type, is refused when the
/// picker's content is read.
///
/// How it looks and behaves comes from `pickerStyle(_:)` in its environment, `.automatic` where none is set, which is
/// `.menu` on the macOS 15 Sequoia desktop:
/// - `.menu`: the label, then a popup button as wide as its widest option, showing the selected option's title or
///   nothing where no option's tag equals the selection. A click on it, or Space or Return while it has the keyboard
///   focus, opens the list of the options as a popover under the button, meeting its bottom edge and as wide as it,
///   the selected row with a checkmark. A click on a row picks it and closes the list; a press outside the list, or
///   Escape, closes it without a pick. While the list is open it is the surface's only focusable control, so `Tab`
///   moves the keyboard focus into it, as into a sheet's controls: Up and Down move the highlight from row to row,
///   wrapping at the ends, and Return picks the highlighted row. While the button has the focus and the list is
///   closed, Up and Down pick the previous and the next option.
/// - `.segmented`: a `SegmentedControl` with a segment for each option; the label is shown nowhere. A click on a
///   segment, or Left and Right while it has the keyboard focus, picks an option.
/// - `.radioGroup`: the label over a `RadioGroup` with a radio button for each option. A click on one, or the arrow
///   keys while it has the keyboard focus, picks an option.
///
/// The label names the picker for accessibility, as a `Text` by its content and as a view of any other type by
/// nothing, and the selected option's title is its value. Light and Dark come from `EnvironmentValues.sequoiaTheme`.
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
  @Environment(\.self) private var environment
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
    let labelTitle = (label as? Text)?.content ?? ""
    switch pickerStyle {
    case .segmented:
      segmentedPicker(options, labelTitle: labelTitle)
    case .radioGroup:
      radioGroupPicker(options, labelTitle: labelTitle)
    case .menu:
      menuPicker(options, labelTitle: labelTitle)
    }
  }

  /// The `.segmented` picker: the segments are the options' titles, and the selected segment the option whose tag
  /// equals the selection.
  private func segmentedPicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    SegmentedControl(
      label: labelTitle,
      segments: options.map(\.title),
      selectedIndex: Binding(
        get: { selectedIndex(in: options) ?? Self.noSegmentIndex },
        set: { index in
          if options.indices.contains(index) {
            selection.wrappedValue = value(of: options[index])
          }
        }))
  }

  /// The `.radioGroup` picker: the label over a radio button for each option, the radio IDs being the options'
  /// indexes, as `RadioGroup` selects by a `String`.
  private func radioGroupPicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    VStack(alignment: .leading, spacing: PickerMenuMetrics.radioGroupLabelSpacing) {
      label
      RadioGroup(
        label: labelTitle,
        options: options.enumerated().map { index, option in
          SequoiaRadioOption(id: Self.radioID(for: index), label: option.title)
        },
        selection: Binding(
          get: { selectedIndex(in: options).map { Self.radioID(for: $0) } ?? Self.noRadioID },
          set: { id in
            if let index = options.indices.first(where: { Self.radioID(for: $0) == id }) {
              selection.wrappedValue = value(of: options[index])
            }
          }))
    }
  }

  /// The `.menu` picker: the label, then the popup button, which presents the open list as a popover attached at
  /// `menuAnchor(controlHeight:)`, with the band `menuBandHeight(controlHeight:)` under the list.
  private func menuPicker(_ options: [TaggedOption], labelTitle: String) -> some View {
    let controlHeight =
      resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize).height
    return HStack(spacing: defaultStackSpacing) {
      label
      PickerMenuButton(
        titles: options.map(\.title),
        title: selectedIndex(in: options).map { options[$0].title } ?? "",
        accessibilityLabel: labelTitle,
        isOpen: isMenuPresented,
        onOpen: { isMenuPresented = true },
        onStep: { stepSelection($0, in: options) }
      )
      .popover(
        isPresented: $isMenuPresented,
        attachmentAnchor: .point(Self.menuAnchor(controlHeight: controlHeight)),
        arrowEdge: .top
      ) {
        PickerMenuPresentation(bandHeight: Self.menuBandHeight(controlHeight: controlHeight)) {
          PickerMenuList(
            label: labelTitle,
            titles: options.map(\.title),
            selectedIndex: selectedIndex(in: options),
            onSelect: { index in
              selection.wrappedValue = value(of: options[index])
              isMenuPresented = false
            })
        }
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

  /// Picks the option `delta` rows from the selected one in `options`, wrapping at the ends; the first one for a
  /// step forward and the last one for a step back where no option is selected. Nothing where there is no option.
  private func stepSelection(_ delta: Int, in options: [TaggedOption]) {
    let index = stepped(delta, from: selectedIndex(in: options), count: options.count)
    guard options.indices.contains(index) else { return }
    selection.wrappedValue = value(of: options[index])
  }

  /// The index `delta` rows from `index` among `count` options, wrapping at the ends; the first one for a step
  /// forward and the last one for a step back where `index` is `nil`. `0` where there is no option, which the caller
  /// finds to be past the options.
  private func stepped(_ delta: Int, from index: Int?, count: Int) -> Int {
    guard count > 0 else { return 0 }
    guard let index else { return delta > 0 ? 0 : count - 1 }
    return (index + delta + count) % count
  }

  /// The ID `RadioGroup` knows the option at `index` by.
  private static func radioID(for index: Int) -> String {
    "option-\(index)"
  }

  /// Where the open list is attached to the popup button: the point of the button's horizontal center that is
  /// `PresentationMetrics.popoverSpacing` above its bottom edge. A popover lies that far below what it is attached
  /// to, so the list meets the button's bottom edge; placed above the button, the list ends that far above the point,
  /// and the band `menuBandHeight(controlHeight:)` under it there makes its rows meet the button's top edge.
  private static func menuAnchor(controlHeight: Double) -> UnitPoint {
    UnitPoint(x: 0.5, y: (controlHeight - PresentationMetrics.popoverSpacing) / controlHeight)
  }

  /// The band under the open list, as tall as the control is taller than twice `PresentationMetrics.popoverSpacing`:
  /// unseen below the button, and between the list and the button where the list is placed above it, where the list
  /// would otherwise cover the button's lower part.
  private static func menuBandHeight(controlHeight: Double) -> Double {
    max(0, controlHeight - PresentationMetrics.popoverSpacing * 2)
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
    return Size(
      width: PickerMenuRenderer.width(
        titles: titles,
        metrics: metrics,
        families: theme.typography.families,
        textMeasurer: textMeasurer),
      height: metrics.height)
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
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    PickerMenuRenderer().renderButton(
      title: title,
      isOpen: isOpen,
      accessibilityLabel: accessibilityLabel,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer)
  }
}

/// What a `Picker` in the `.menu` style presents while its list is open: the list, which `PickerMenuList` draws on
/// the popover material, and under it a transparent band `bandHeight` tall that draws nothing, so the `.popover`
/// draws no card of its own. `Picker.menuAnchor(controlHeight:)` and `Picker.menuBandHeight(controlHeight:)` say
/// where the band takes the place the popover's spacing leaves.
@MainActor
struct PickerMenuPresentation: PresentationChromeView {
  var bandHeight: Double
  var list: PickerMenuList

  init(bandHeight: Double, @ViewBuilder list: () -> PickerMenuList) {
    self.bandHeight = bandHeight
    self.list = list()
  }

  var body: some View {
    VStack(spacing: 0) {
      list
      EmptyView().frame(height: bandHeight)
    }
  }
}

/// The open list of a `Picker` in the `.menu` style, drawn by `PickerMenuRenderer` in one place: a row for each of
/// `titles`, with a checkmark on the `selectedIndex` one. The highlighted row is that one when the list mounts, then
/// the row the pointer presses or drags over, or the one Up, Down, Home and End move the highlight to, wrapping at
/// the ends. A click picks the row it is on and Return the highlighted one, running `onSelect`; Escape is left to
/// the presentation, which closes the list. The list takes the keyboard focus while it is open.
@MainActor
struct PickerMenuList: CustomPrimitiveView {
  var label: String
  var titles: [String]
  var selectedIndex: Int?
  var onSelect: @MainActor (Int) -> Void

  @State private var highlightedIndex: Int?
  @State private var measurerBox = TextMeasurerBox()

  init(
    label: String,
    titles: [String],
    selectedIndex: Int?,
    onSelect: @escaping @MainActor (Int) -> Void
  ) {
    self.label = label
    self.titles = titles
    self.selectedIndex = selectedIndex
    self.onSelect = onSelect
    _highlightedIndex = State(initialValue: selectedIndex ?? titles.indices.first)
  }

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    return Size(
      width: PickerMenuRenderer.width(
        titles: titles,
        metrics: metrics,
        families: theme.typography.families,
        textMeasurer: textMeasurer),
      height: PickerMenuMetrics.listHeight(count: titles.count, rowHeight: metrics.height))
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
    switch action {
    case .pressed(_, .primary, let position, _):
      highlightedIndex = rowIndex(at: position, in: frame)
    case .dragged(_, .primary, let position, let isInside):
      highlightedIndex = isInside ? rowIndex(at: position, in: frame) : nil
    case .clicked(_, .primary, let position, _):
      if let index = rowIndex(at: position, in: frame) {
        onSelect(index)
      }
    default:
      break
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard !titles.isEmpty else { return false }
    let current = highlightedIndex ?? selectedIndex ?? 0
    switch key {
    case .down:
      highlightedIndex = (current + 1) % titles.count
      return true
    case .up:
      highlightedIndex = (current - 1 + titles.count) % titles.count
      return true
    case .home:
      highlightedIndex = 0
      return true
    case .end:
      highlightedIndex = titles.count - 1
      return true
    case .enter:
      if let index = highlightedIndex {
        onSelect(index)
      }
      return true
    default:
      return false
    }
  }

  /// The row containing `point`, or `nil` outside every row.
  private func rowIndex(at point: Point, in frame: Rect) -> Int? {
    PickerMenuMetrics.rowRects(count: titles.count, in: frame).firstIndex { $0.contains(point) }
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    let theme = resolvedSequoiaTheme(in: environment)
    return PickerMenuRenderer().renderList(
      titles: titles,
      selectedIndex: selectedIndex,
      highlightedIndex: highlightedIndex,
      label: label,
      metrics: theme.metrics(for: environment.controlSize),
      highlightCornerRadius: theme.radii.control(for: environment.controlSize),
      state: controlState(from: interaction),
      frame: frame,
      theme: theme,
      textMeasurer: measurerBox.measurer)
  }
}
