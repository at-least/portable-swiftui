public import PortableSwiftUI

/// Where `.searchable` places its search field: the names SwiftUI's `SearchFieldPlacement` gives.
public enum SearchFieldPlacement: Hashable, Sendable {
  /// Above the view, in a strip of the window background: where the field goes that names no placement, and
  /// where a sidebar's goes.
  case automatic
  /// Above the view, in a strip 38 pt tall over `SequoiaColors.surfaceElevated`, as a toolbar's.
  case toolbar
  /// Above the view, in a strip of the window background, as a sidebar's search field.
  case sidebar
}

/// The distances a search strip is drawn with: the values this wave's task gives, not ones measured in the macOS
/// 15 Tart VM.
enum SearchableMetrics: Sendable {
  /// The height of the strip of the `.toolbar` placement, a toolbar's.
  static let toolbarHeight: Double = 38
  /// Around the field in the strip of the `.automatic` and `.sidebar` placements.
  static let horizontalPadding: Double = 10
  static let verticalPadding: Double = 6
  /// The width of the hairline along the bottom of the strip.
  static let separatorWidth: Double = 0.5
}

/// The modifier behind `.searchable`: a strip with a `SearchField` of the query `text` and the `prompt` above the
/// content, over the strip's background with a hairline along its bottom edge.
@MainActor
struct SearchableModifier: ViewModifier {
  var text: Binding<String>
  var placement: SearchFieldPlacement
  var prompt: String

  func body(content: Content) -> some View {
    VStack(spacing: 0) {
      strip
      content
    }
  }

  /// The strip: the field 10 pt from its sides and 6 pt from its top and bottom over the strip's background, which
  /// the `.toolbar` placement makes 38 pt tall, as a toolbar's.
  @ViewBuilder
  private var strip: some View {
    let field = SearchField(prompt, text: text)
      .padding(.horizontal, SearchableMetrics.horizontalPadding)
      .padding(.vertical, SearchableMetrics.verticalPadding)
    if placement == .toolbar {
      field
        .frame(height: SearchableMetrics.toolbarHeight)
        .background { SearchStripBackground(placement: placement) }
    } else {
      field.background { SearchStripBackground(placement: placement) }
    }
  }
}

extension View {
  /// Shows a `SearchField` of the query `text`, with `prompt` in place of the query while it is empty, in a strip
  /// above this view, as wide as the view, with a 0.5 pt hairline of `SequoiaColors.separator` along the strip's
  /// bottom edge. The field is the `SearchField` elsewhere: it keeps its clear button, submits on Return and clears
  /// on Escape.
  ///
  /// `placement` names the strip's look: `.automatic` and `.sidebar` a strip of the window background with the
  /// field 10 pt from its sides and 6 pt from its top and bottom; `.toolbar` a strip 38 pt tall over
  /// `SequoiaColors.surfaceElevated`, as a toolbar's, with the field centered in it.
  public func searchable(
    text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: String = "Search"
  ) -> some View {
    modifier(SearchableModifier(text: text, placement: placement, prompt: prompt))
  }
}

/// The background of a search strip: the window background, or `SequoiaColors.surfaceElevated` for the `.toolbar`
/// placement, over its frame, with a hairline along its bottom edge, and an accessibility group named for the
/// strip.
struct SearchStripBackground: CustomPrimitiveView {
  var placement: SearchFieldPlacement

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    let fill = placement == .toolbar ? theme.colors.surfaceElevated : theme.colors.windowBackground
    return [
      .fillRect(frame, fill),
      .innerBorder(
        Rect(
          x: frame.x, y: frame.maxY - SearchableMetrics.separatorWidth, width: frame.width,
          height: SearchableMetrics.separatorWidth),
        cornerRadius: 0, continuous: false, width: SearchableMetrics.separatorWidth,
        stops: VerticalGradient(theme.colors.separator).stops),
    ]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Search strip", value: nil, bounds: frame, actions: [])
  }
}
