public import PortableSwiftUI

/// The dimensions of a `Section` on macOS 15 Sequoia.
enum SectionMetrics: Sendable {
  /// The size of a header's text: `SequoiaTextRole.callout`'s 12 pt.
  static let headerFontSize: Double = 12
  static let headerFontWeight: FontWeight = .semibold
  /// The size of a footer's text.
  static let footerFontSize: Double = 11
  /// Between the leading edge of a `Section` and its header and its footer.
  static let headerFooterInset: Double = 6
  /// Between a header and the card under it, and between the card and the footer under it, in a `.grouped` `Form`.
  static let groupedGap: Double = 4
  /// Between each two of the header, the content and the footer where no card is drawn.
  static let plainSpacing: Double = 6
  /// Between two views of the header, of the content or of the footer, which lie one under the other from the leading
  /// edge: none, as the rows of a grouped form on macOS 15 touch, each with its own height.
  static let stackedSpacing: Double = 0
  /// The corner radius of the card of a `Section` in a `.grouped` `Form`.
  static let cardCornerRadius: Double = 8
  /// Between each horizontal edge of the card and the content in it.
  static let cardHorizontalPadding: Double = 12
  /// Between the top and the bottom of the card and the content in it.
  static let cardVerticalPadding: Double = 10
  /// The hairline inside the edge of the card, of the separator color.
  static let cardBorderWidth: Double = 0.5

  /// The fill of the card: the control background in Light, white where it stands out of the gray window background;
  /// the elevated surface in Dark, lighter than the window background, where the control background is the darker
  /// one.
  static func cardFill(in theme: SequoiaTheme) -> Color {
    theme.colorScheme == .light ? theme.colors.controlBackground : theme.colors.surfaceElevated
  }
}

/// A macOS 15 Sequoia section: a header over its content, a footer under it, both optional, in a `.grouped` `Form`
/// the content in a rounded card between them.
///
/// The header is 12 pt semibold in the secondary label color and the footer 11 pt in it, each inset 6 pt from the
/// leading edge. In a `Form` whose `formStyle` is `.grouped` the content sits in a card of `SectionMetrics.cardFill`
/// with a hairline of the separator color, 12 pt from its horizontal edges and 10 pt from its top and bottom, 4 pt
/// under the header and over the footer, and as wide as the form. Elsewhere, outside any `Form`, in one of the
/// `.columns` style, or in what a `.sheet` or a `.popover` presents from inside a `Form`, header, content and footer
/// are 6 pt apart and no card is drawn.
///
/// A header, a content or a footer of several views stacks them from the leading edge; each is laid out with the
/// section's font, color and inset as one. The text in it is drawn in `SequoiaColors.labelPrimary` of the theme.
@MainActor
public struct Section<Parent: View, Content: View, Footer: View>: View {
  public var header: Parent
  public var content: Content
  public var footer: Footer

  @Environment(\.formStyle) private var formStyle
  @Environment(\.formPresentationDepth) private var formPresentationDepth
  @Environment(\.self) private var environment

  public init(
    @ViewBuilder content: () -> Content,
    @ViewBuilder header: () -> Parent,
    @ViewBuilder footer: () -> Footer
  ) {
    self.content = content()
    self.header = header()
    self.footer = footer()
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    // The card is the form's own: a `Section` a presentation shows from inside a form is in no form of its own.
    let drawsCard = formStyle == .grouped && formPresentationDepth == environment.presentationDepth
    VStack(
      alignment: .leading,
      spacing: drawsCard ? SectionMetrics.groupedGap : SectionMetrics.plainSpacing
    ) {
      if hasHeader {
        VStack(alignment: .leading, spacing: SectionMetrics.stackedSpacing) {
          header
        }
        .font(
          Font(
            size: SectionMetrics.headerFontSize,
            weight: SectionMetrics.headerFontWeight,
            families: theme.typography.families)
        )
        .foregroundStyle(theme.colors.labelSecondary)
        .padding(.leading, SectionMetrics.headerFooterInset)
      }
      if drawsCard {
        VStack(alignment: .leading, spacing: SectionMetrics.stackedSpacing) {
          content
        }
        .padding(.horizontal, SectionMetrics.cardHorizontalPadding)
        .padding(.vertical, SectionMetrics.cardVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { SectionCardChrome() }
      } else {
        VStack(alignment: .leading, spacing: SectionMetrics.stackedSpacing) {
          content
        }
      }
      if hasFooter {
        VStack(alignment: .leading, spacing: SectionMetrics.stackedSpacing) {
          footer
        }
        .font(Font(size: SectionMetrics.footerFontSize, families: theme.typography.families))
        .foregroundStyle(theme.colors.labelSecondary)
        .padding(.leading, SectionMetrics.headerFooterInset)
      }
    }
    .foregroundStyle(theme.colors.labelPrimary)
  }

  /// Whether a header was given: an `EmptyView`, or an `if` that shows nothing, is none, and is laid out as nothing,
  /// so it takes no gap.
  private var hasHeader: Bool {
    !showsNoView(header)
  }

  /// Whether a footer was given, as `hasHeader` says of a header.
  private var hasFooter: Bool {
    !showsNoView(footer)
  }
}

/// A `Group`, which is a `ContentWrappingView` as the modifier views are, told apart from them: by `Section`, which reads
/// through it to the views it shows, and by `List`, which makes a row of each of them.
protocol GroupOfViews {}

extension Group: GroupOfViews {}

/// Whether `view` is known by value to show no view: an `EmptyView`, or only such views in an `if`, a `Group`, a
/// `ForEach` or an `AnyView`. A view under a modifier counts as shown, as the modifier may act or take room, and so
/// does a view of its own, whose `body` is not read.
@MainActor
private func showsNoView(_ view: any View) -> Bool {
  if view is EmptyView { return true }
  if let enumerable = view as? any ForEachContentEnumerable {
    var views: [any View] = []
    enumerable.appendElementViews(into: &views)
    return views.allSatisfy(showsNoView)
  }
  guard
    view is any StructuralContentView || view is AnyView
      || view is any GroupOfViews
  else { return false }
  return wrappingChildren(of: view).allSatisfy(showsNoView)
}

extension Section where Parent == EmptyView, Footer == EmptyView {
  /// Creates a section of `content` with neither header nor footer.
  public init(@ViewBuilder content: () -> Content) {
    self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
  }
}

extension Section where Parent == Text, Footer == EmptyView {
  /// Creates a section of `content` under a header of `title`.
  public init(_ title: String, @ViewBuilder content: () -> Content) {
    self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
  }
}

extension Section where Footer == EmptyView {
  /// Creates a section of `content` under `header`, with no footer.
  public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) {
    self.init(content: content, header: header, footer: { EmptyView() })
  }
}

extension Section where Parent == EmptyView {
  /// Creates a section of `content` over `footer`, with no header.
  public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
    self.init(content: content, header: { EmptyView() }, footer: footer)
  }
}

/// The card behind the content of a `Section` in a `.grouped` `Form`, as `Section` describes it: a continuous rounded
/// rectangle filled with `SectionMetrics.cardFill`, edged with a hairline of the separator color. It fills what it is
/// proposed, and is an accessibility group named for the card, after the nodes of the content it is behind.
@MainActor
struct SectionCardChrome: CustomPrimitiveView {
  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let theme = resolvedSequoiaTheme(in: environment)
    return [
      .fillSquircle(
        frame, cornerRadius: SectionMetrics.cardCornerRadius, SectionMetrics.cardFill(in: theme)),
      .innerBorder(
        frame,
        cornerRadius: SectionMetrics.cardCornerRadius,
        continuous: true,
        width: SectionMetrics.cardBorderWidth,
        stops: VerticalGradient(theme.colors.separator).stops),
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "Section card", value: nil, bounds: frame, actions: [])
  }
}
