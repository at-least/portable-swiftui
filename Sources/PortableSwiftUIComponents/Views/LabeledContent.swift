public import PortableSwiftUI

/// The dimensions of a `LabeledContent` on macOS 15 Sequoia.
enum LabeledContentMetrics: Sendable {
  /// Between the label, the space and the content.
  static let spacing: Double = 12
  /// The least room between the label and the content, which the space between them keeps however wide the content is.
  static let minimumGap: Double = 12
}

/// A macOS 15 Sequoia labeled content: a label at the leading edge and its content at the trailing edge of the row,
/// their middles on one line, with at least `LabeledContentMetrics.minimumGap` between them.
///
/// The label is drawn in the primary label color. `LabeledContent(_:value:)` draws its value in the secondary label
/// color, as a value the user does not edit; a content of any other view keeps the colors it draws itself in.
@MainActor
public struct LabeledContent<Label: View, Content: View>: View {
  public var label: Label
  public var content: Content
  /// Whether `content` is the value of `LabeledContent(_:value:)`, drawn in the secondary label color.
  private var showsValueInSecondaryColor: Bool

  @Environment(\.self) private var environment

  public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
    self.content = content()
    self.label = label()
    self.showsValueInSecondaryColor = false
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    HStack(alignment: .center, spacing: LabeledContentMetrics.spacing) {
      label.foregroundStyle(theme.colors.labelPrimary)
      Spacer(minLength: LabeledContentMetrics.minimumGap)
      if showsValueInSecondaryColor, let value = content as? Text {
        value.foregroundStyle(theme.colors.labelSecondary)
      } else {
        content
      }
    }
  }
}

extension LabeledContent where Label == Text {
  /// Creates a labeled content of `content` labeled `title`.
  public init(_ title: String, @ViewBuilder content: () -> Content) {
    self.init(content: content) { Text(title) }
  }
}

extension LabeledContent where Label == Text, Content == Text {
  /// Creates a labeled content showing the value `value` of `title`, in the secondary label color.
  public init(_ title: String, value: String) {
    self.label = Text(title)
    self.content = Text(value)
    self.showsValueInSecondaryColor = true
  }
}
