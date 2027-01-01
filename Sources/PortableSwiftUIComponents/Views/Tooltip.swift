public import PortableSwiftUI

/// The distances a tooltip on macOS 15 Sequoia is drawn with: the values this wave's task gives, not ones measured
/// in the macOS 15 Tart VM.
enum TooltipMetrics: Sendable {
  /// The corner radius of the bubble.
  static let cornerRadius: Double = 4
  /// Between the view and the bubble under it.
  static let gap: Double = 4
  /// Around the bubble's text.
  static let horizontalPadding: Double = 7
  static let verticalPadding: Double = 4
  /// The size of the bubble's text.
  static let fontSize: Double = 11
  /// The width of the bubble's border, a hairline inside its edge.
  static let borderWidth: Double = 0.5

  /// The bubble's fill in the Light theme, a warm white; in Dark it is `SequoiaColors.surfaceElevated`.
  static let lightFill = sequoiaSRGB(0xFFFDF5)
}

/// The modifier behind `.help`: the content with a hover catcher behind it and, while the pointer is over the
/// catcher, the tooltip bubble under the content, laid out by `TooltipLayout` so that neither changes the
/// content's size.
@MainActor
struct HelpModifier: ViewModifier {
  var text: String
  @State private var isHovered = false

  func body(content: Content) -> some View {
    LayoutModifierView(
      content: TupleView(
        content.background { HoverCatcher(isHovered: $isHovered) },
        tooltip
      ),
      layout: TooltipLayout())
  }

  @ViewBuilder
  private var tooltip: some View {
    if isHovered, !text.isEmpty {
      TooltipBubble(text: text)
    }
  }
}

extension View {
  /// Shows `text` as a tooltip while the pointer is over this view: a bubble of 4 pt corner radius under the
  /// view, 4 pt below it and centered on it, its text in 11 pt, over a warm white in the Light theme and
  /// `SequoiaColors.surfaceElevated` in Dark, edged with `SequoiaColors.controlBorder` and casting a soft shadow.
  /// An empty text shows nothing. Nothing of it takes a press: the view is laid out as it is without it, and what
  /// the view draws is drawn as before.
  ///
  /// The catcher lies behind the view, so a control or a tap gesture inside the view is hovered in its place and
  /// no tooltip shows over that part of the view; and the bubble is drawn with the view, so a view after it in
  /// the same container draws over the bubble. A toolbar draws its strip after the view under it, so the tooltip
  /// of an item in a toolbar is over that view.
  public func help(_ text: String) -> some View {
    modifier(HelpModifier(text: text))
  }
}

/// Lays out a view and its tooltip: the view as it is sized, the bubble at its ideal size under it, `gap` below
/// its bottom edge and centered on it. The bubble is the second subview, so that it is drawn over the view.
struct TooltipLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    subviews.first?.sizeThatFits(proposal) ?? Size(width: 0, height: 0)
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    subviews.first?.place(
      at: Point(x: bounds.x, y: bounds.y), anchor: .topLeading, proposal: proposal)
    guard subviews.count > 1 else { return }
    let bubble = subviews[1]
    let size = bubble.sizeThatFits(.unspecified)
    bubble.place(
      at: Point(x: bounds.x + (bounds.width - size.width) / 2, y: bounds.maxY + TooltipMetrics.gap),
      anchor: .topLeading, proposal: .unspecified)
  }
}

/// Behind the content of a `.help`, as wide and tall as it: tells whether the pointer is over it, and takes no
/// other pointer action. It draws nothing and is a group without a name to a screen reader.
@MainActor
struct HoverCatcher: CustomPrimitiveView {
  var isHovered: Binding<Bool>

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    []
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "", value: nil, bounds: frame, actions: [])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    switch action {
    case .hoverEntered:
      isHovered.wrappedValue = true
    case .hoverExited:
      isHovered.wrappedValue = false
    default:
      break
    }
  }
}

/// The tooltip bubble: its text over the bubble's chrome, which fills what the text asks for.
struct TooltipBubble: View {
  var text: String

  @Environment(\.sequoiaTheme) private var theme

  var body: some View {
    Text(text)
      .font(.system(size: TooltipMetrics.fontSize))
      .foregroundStyle(theme.colors.labelPrimary)
      .padding(.horizontal, TooltipMetrics.horizontalPadding)
      .padding(.vertical, TooltipMetrics.verticalPadding)
      .background { TooltipBackground() }
  }
}

/// The chrome of a tooltip bubble over its frame: a soft shadow, the fill of the theme, and a hairline of
/// `SequoiaColors.controlBorder` inside its edge. It fills what it is proposed and is a group without a name.
struct TooltipBackground: CustomPrimitiveView {
  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  /// The bubble's fill in `theme`.
  static func fill(in theme: SequoiaTheme) -> Color {
    theme.colorScheme == .dark ? theme.colors.surfaceElevated : TooltipMetrics.lightFill
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    let radius = TooltipMetrics.cornerRadius
    return [
      .blurShadow(
        frame, cornerRadius: radius, continuous: false, offset: Point(x: 0, y: 2), blurSigma: 3,
        spread: 0, Color(red: 0, green: 0, blue: 0, opacity: 0.18)),
      .fillRoundedRect(frame, cornerRadius: radius, Self.fill(in: theme)),
      .innerBorder(
        frame, cornerRadius: radius, continuous: false, width: TooltipMetrics.borderWidth,
        stops: VerticalGradient(theme.colors.controlBorder).stops),
    ]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Tooltip", value: nil, bounds: frame, actions: [])
  }
}
