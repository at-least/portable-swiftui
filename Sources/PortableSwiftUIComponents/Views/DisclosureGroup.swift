public import PortableSwiftUI

/// The dimensions of a `DisclosureGroup` on macOS 15 Sequoia.
enum DisclosureGroupMetrics: Sendable {
  /// The side of the square the chevron lies in: pointing right it is narrower than that, pointing down flatter.
  static let chevronSize: Double = 8
  /// Each leg of the chevron.
  static let chevronThickness: Double = 2
  /// Between the chevron and the label.
  static let labelGap: Double = 6
  /// Between the header and the content under it.
  static let contentSpacing: Double = 6
  /// How far the content is indented from the leading edge of the header.
  static let contentIndent: Double = 16
}

/// Pure-Swift renderer for the header of a `DisclosureGroup` on macOS 15 Sequoia: a chevron of two legs meeting at
/// 45 degrees, pointing right while the group is collapsed and down while it is expanded, then the title, whose
/// capitals are centered in the row by what the `textMeasurer` given to `render` measures of it. A title that is
/// empty leaves the chevron alone, centered in the row.
struct DisclosureGroupRenderer: Sendable {
  /// The text style of a header's title, in `color`.
  static func titleStyle(metrics: SequoiaControlMetrics, families: [String], color: Color)
    -> TextStyle
  {
    TextStyle(families: families, size: metrics.fontSize, weight: .regular, color: color)
  }

  /// The chevron in `box`, a square of `DisclosureGroupMetrics.chevronSize`: two rounded bars from the vertex, each
  /// `reach` along both axes, where the vertex is half of `reach` past the center of the box, towards the trailing
  /// edge for one pointing right and towards the bottom for one pointing down, so that either lies centered in the
  /// box. The bars are drawn in a rotated space; their ends, caps included, meet the edges of the box.
  static func chevron(in box: Rect, pointsDown: Bool, color: Color) -> [DrawOp] {
    let thickness = min(DisclosureGroupMetrics.chevronThickness, min(box.width, box.height))
    let radius = thickness / 2
    let half = min(box.width, box.height) / 2
    let reach = max(0, half - radius)
    let leg = reach * 2.squareRoot()
    let center = Point(x: box.x + box.width / 2, y: box.y + box.height / 2)
    let vertex: Point
    let angles: [Double]
    if pointsDown {
      vertex = Point(x: center.x, y: center.y + reach / 2)
      // y growing downwards: -135 degrees points up-left and -45 up-right.
      angles = [-135, -45]
    } else {
      vertex = Point(x: center.x + reach / 2, y: center.y)
      // -135 degrees points up-left and 135 down-left.
      angles = [-135, 135]
    }
    var ops: [DrawOp] = []
    for angle in angles {
      ops.append(.save)
      ops.append(.translate(x: vertex.x, y: vertex.y))
      ops.append(.rotate(degrees: angle))
      ops.append(
        .fillRoundedRect(
          Rect(x: 0, y: -radius, width: leg, height: thickness), cornerRadius: radius, color))
      ops.append(.restore)
    }
    return ops
  }

  /// Draws the header titled `title` in `frame`: the chevron at the leading edge, pointing down where `isExpanded`
  /// and right where it is not, then the title from `DisclosureGroupMetrics.labelGap` after it, or the chevron alone
  /// centered in the row where `title` is empty. `textMeasurer` measures the title.
  @MainActor
  func render(
    title: String,
    isExpanded: Bool,
    size: ControlSize,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let metrics = theme.metrics(for: size)
    let side = min(DisclosureGroupMetrics.chevronSize, min(frame.width, frame.height))
    let hasTitle = !title.isEmpty
    let chevronBox: Rect
    if hasTitle {
      chevronBox = Rect(
        x: frame.x, y: frame.y + (frame.height - side) / 2, width: side, height: side)
    } else {
      chevronBox = Rect(
        x: frame.x + (frame.width - side) / 2, y: frame.y + (frame.height - side) / 2, width: side,
        height: side)
    }
    let chevronColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelSecondary
    var ops = Self.chevron(in: chevronBox, pointsDown: isExpanded, color: chevronColor)

    if hasTitle {
      let titleStyle = Self.titleStyle(
        metrics: metrics,
        families: theme.typography.families,
        color: state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary)
      let titleX = chevronBox.maxX + DisclosureGroupMetrics.labelGap
      let titleRect = Rect(
        x: titleX, y: frame.y, width: max(0, frame.maxX - titleX), height: frame.height)
      let titleMetrics = textMeasurer.measureMetrics(title, style: titleStyle, proposedWidth: nil)
      let titleY =
        titleRect.y + (titleRect.height + titleMetrics.capHeight) / 2 - titleMetrics.firstBaseline
      ops.append(
        .text(title, titleStyle, at: Point(x: titleRect.x, y: titleY), width: titleRect.width))
    }

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      ops.append(
        .strokeSquircle(
          Rect(
            x: frame.x - outset,
            y: frame.y - outset,
            width: frame.width + outset * 2,
            height: frame.height + outset * 2),
          cornerRadius: theme.radii.control(for: size) + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    let accessibility = AccessibilityInfo(
      role: .button,
      label: title,
      value: isExpanded ? "expanded" : "collapsed",
      bounds: frame,
      actions: state.isDisabled ? [] : [.press, .focus])
    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }
}

/// A macOS 15 Sequoia disclosure group: a header with a chevron and a label, and the content under it only while it
/// is expanded. A click on the header, or Space or Return while it has the keyboard focus, toggles the expansion.
///
/// `init(isExpanded:content:label:)` shows and writes `isExpanded`; the initializers without it keep the expansion
/// of their own. The content is mounted only while expanded, so the state of the views in it is made when it is
/// expanded and lost when it is collapsed, and it takes no height while collapsed. Expanded, the content is indented
/// `DisclosureGroupMetrics.contentIndent` from the leading edge of the header and `DisclosureGroupMetrics.contentSpacing`
/// under it.
///
/// A label that is one `Text` is drawn by `DisclosureGroupRenderer` beside the chevron in one place. A label of any
/// other view is laid out `DisclosureGroupMetrics.labelGap` after the chevron, which alone takes the pointer and the
/// keys for the group, and a click on the label toggles it too.
@MainActor
public struct DisclosureGroup<Label: View, Content: View>: View {
  /// The expansion shown and written, `nil` where the group keeps its own.
  public var isExpanded: Binding<Bool>?
  public var content: Content
  public var label: Label
  @State private var internalExpanded = false

  public init(
    isExpanded: Binding<Bool>,
    @ViewBuilder content: () -> Content,
    @ViewBuilder label: () -> Label
  ) {
    self.isExpanded = isExpanded
    self.content = content()
    self.label = label()
  }

  public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
    self.isExpanded = nil
    self.content = content()
    self.label = label()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if isExpandedNow {
        content
          .padding(.top, DisclosureGroupMetrics.contentSpacing)
          .padding(.leading, DisclosureGroupMetrics.contentIndent)
      }
    }
  }

  @ViewBuilder private var header: some View {
    if let text = label as? Text {
      TitleDisclosureHeader(title: text.content, isExpanded: expansion)
    } else {
      HStack(spacing: DisclosureGroupMetrics.labelGap) {
        DisclosureIndicator(isExpanded: expansion)
        label.onTapGesture { expansion.wrappedValue.toggle() }
      }
    }
  }

  /// Whether the group is expanded: what `isExpanded` holds, else the group's own state.
  private var isExpandedNow: Bool {
    isExpanded?.wrappedValue ?? internalExpanded
  }

  /// The expansion the header toggles: `isExpanded` where given, else the group's own state.
  private var expansion: Binding<Bool> {
    isExpanded ?? $internalExpanded
  }
}

extension DisclosureGroup where Label == Text {
  /// Creates a disclosure group of `content` labeled `label`, showing and writing `isExpanded`.
  public init(
    _ label: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content
  ) {
    self.init(isExpanded: isExpanded, content: content) { Text(label) }
  }

  /// Creates a disclosure group of `content` labeled `label`, keeping its own expansion, collapsed at first.
  public init(_ label: String, @ViewBuilder content: () -> Content) {
    self.init(content: content) { Text(label) }
  }
}

/// The header of a `DisclosureGroup` whose label is one `Text`: `DisclosureGroupRenderer` draws the chevron and the
/// title beside it in one place. A click on it, or Space or Return while it has the keyboard focus, toggles
/// `isExpanded`.
@MainActor
struct TitleDisclosureHeader: CustomPrimitiveView {
  var title: String
  var isExpanded: Binding<Bool>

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
    var width = min(DisclosureGroupMetrics.chevronSize, max(0, metrics.height))
    var height = max(metrics.height, DisclosureGroupMetrics.chevronSize)
    if !title.isEmpty {
      let style = DisclosureGroupRenderer.titleStyle(
        metrics: metrics, families: theme.typography.families, color: theme.colors.labelPrimary)
      let textSize = textMeasurer.measure(title, style: style, proposedWidth: nil)
      width += DisclosureGroupMetrics.labelGap + textSize.width
      height = max(height, textSize.height)
    }
    return Size(width: width, height: height)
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
      isExpanded.wrappedValue.toggle()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    isExpanded.wrappedValue.toggle()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    DisclosureGroupRenderer().render(
      title: title,
      isExpanded: isExpanded.wrappedValue,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: measurerBox.measurer)
  }
}

/// The chevron of a `DisclosureGroup` around a label of any other view, as `DisclosureGroupRenderer` draws it with
/// no title: centered in a row the height of the control. It takes the pointer and the keys for the group.
@MainActor
struct DisclosureIndicator: CustomPrimitiveView {
  var isExpanded: Binding<Bool>

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let metrics = resolvedSequoiaTheme(in: environment).metrics(for: environment.controlSize)
    return Size(
      width: min(DisclosureGroupMetrics.chevronSize, max(0, metrics.height)),
      height: max(metrics.height, DisclosureGroupMetrics.chevronSize))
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
      isExpanded.wrappedValue.toggle()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    isExpanded.wrappedValue.toggle()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    DisclosureGroupRenderer().render(
      title: "",
      isExpanded: isExpanded.wrappedValue,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      // The indicator draws no title, so nothing is measured of it.
      textMeasurer: FixedWidthTextMeasurer())
  }
}
