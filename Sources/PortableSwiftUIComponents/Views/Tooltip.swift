public import PortableSwiftUI

/// The distances a tooltip is drawn with, after macOS 15 Sequoia: chosen for this component and not measured in the
/// macOS 15 Tart VM.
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

/// The modifier behind `.help`: the content and, while the pointer is over it, the tooltip bubble under it, laid out
/// by `TooltipLayout` so that neither changes the content's size. `.onHover` tells whether the pointer is over the
/// view, a control or a view with a tap gesture inside it included, which takes the press in its place. While a
/// `.help` inside the content shows its bubble, this one shows none, which `TooltipShownKey` tells it.
@MainActor
struct HelpModifier: ViewModifier {
  var text: String
  @State private var isHovered = false
  /// Whether a `.help` inside the content shows its bubble.
  @State private var isShownInside = false

  func body(content: Content) -> some View {
    LayoutModifierView(
      content: TupleView(content, tooltip),
      layout: TooltipLayout()
    )
    .onPreferenceChange(TooltipShownKey.self) { isShownInside = $0 }
    .preference(key: TooltipShownKey.self, value: isShownInside || wantsTooltip)
    .onHover { isHovered = $0 }
  }

  private var wantsTooltip: Bool { isHovered && !text.isEmpty }

  @ViewBuilder
  private var tooltip: some View {
    if wantsTooltip, !isShownInside {
      TooltipBubble(text: text).layoutValue(key: TooltipBubbleKey.self, value: true)
    }
  }
}

/// Whether a `.help` at or inside a view shows its bubble.
private enum TooltipShownKey: PreferenceKey {
  static var defaultValue: Bool { false }

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = nextValue() || value
  }
}

/// The `layoutValue` key that tells `TooltipLayout` which of its subviews is the bubble.
private struct TooltipBubbleKey: LayoutValueKey {
  static let defaultValue = false
}

extension View {
  /// Shows `text` as a tooltip while the pointer is over this view: a bubble of 4 pt corner radius under the
  /// view, 4 pt below it and centered on it, its text in 11 pt, over a warm white in the Light theme and
  /// `SequoiaColors.surfaceElevated` in Dark, edged with `SequoiaColors.controlBorder` and casting a soft shadow.
  /// An empty text shows nothing. Nothing of it takes a press: the view is laid out as it is without it, what
  /// the view draws is drawn as before, and a control or a tap gesture inside the view takes the press as it
  /// does. The tooltip shows over a control inside the view too; it goes as the pointer leaves the view or the
  /// surface, and a disabled view is never hovered, so it shows none. Where one `.help` is inside another, the
  /// innermost under the pointer alone shows its tooltip. Several views given together, as a `Group`'s, are stacked
  /// as a `VStack` stacks them, with one tooltip under them all.
  ///
  /// The bubble is drawn with the view, so a view after it in the same container draws over the bubble. A toolbar
  /// draws its strip after the view under it, so the tooltip of an item in a toolbar is over that view. The
  /// modifier adds no accessibility node of its own, and the bubble is a group named "Tooltip".
  public func help(_ text: String) -> some View {
    modifier(HelpModifier(text: text))
  }
}

/// Lays out a view and its tooltip: the view as it is sized, the bubble at its ideal size under it, `gap` below
/// its bottom edge and centered on it. The bubble is the subview with `TooltipBubbleKey`, the last one, so that it
/// is drawn over the view; those before it are the view: none, which has no size, one, or several, which are stacked
/// as a `VStack` stacks them.
struct TooltipLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    let view = viewSubviews(of: subviews)
    guard view.count > 1 else {
      return view.first?.sizeThatFits(proposal) ?? Size(width: 0, height: 0)
    }
    return VStackLayout().sizeThatFits(proposal: proposal, subviews: view, cache: &cache)
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let view = viewSubviews(of: subviews)
    if view.count > 1 {
      VStackLayout().placeSubviews(in: bounds, proposal: proposal, subviews: view, cache: &cache)
    } else {
      view.first?.place(
        at: Point(x: bounds.x, y: bounds.y), anchor: .topLeading, proposal: proposal)
    }
    for bubble in subviews[view.endIndex...] {
      let size = bubble.sizeThatFits(.unspecified)
      bubble.place(
        at: Point(
          x: bounds.x + (bounds.width - size.width) / 2, y: bounds.maxY + TooltipMetrics.gap),
        anchor: .topLeading, proposal: .unspecified)
    }
  }

  private func viewSubviews(of subviews: LayoutSubviews) -> LayoutSubviews {
    let end = subviews.firstIndex { $0[TooltipBubbleKey.self] } ?? subviews.endIndex
    return subviews[subviews.startIndex..<end]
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
/// `SequoiaColors.controlBorder` inside its edge. It fills what it is proposed and is an accessibility group named
/// "Tooltip".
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
