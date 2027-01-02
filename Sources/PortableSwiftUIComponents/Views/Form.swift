public import PortableSwiftUI

/// How a `Form` on macOS 15 Sequoia lays out its content, as `formStyle(_:)` sets it for a subtree.
public enum FormStyle: String, CaseIterable, Hashable, Sendable {
  /// The content over the window background, 16 pt from its edges and 16 pt between neighboring views, and each
  /// `Section` in it a rounded card (`Section`).
  case grouped
  /// The content over the window background, 12 pt from its edges and 12 pt between neighboring views, and each
  /// `Section` in it as it is, with no card. The labels of the controls in it are not aligned into columns.
  case columns
}

/// The dimensions of a `Form` on macOS 15 Sequoia.
enum FormMetrics: Sendable {
  /// Between the edges of a `Form` of `style` and its content.
  static func padding(for style: FormStyle) -> Double {
    switch style {
    case .grouped: 16
    case .columns: 12
    }
  }

  /// Between two neighboring views in a `Form` of `style`.
  static func spacing(for style: FormStyle) -> Double {
    switch style {
    case .grouped: 16
    case .columns: 12
    }
  }
}

@MainActor
private struct FormStyleKey: EnvironmentKey {
  static let defaultValue = FormStyle.grouped
}

@MainActor
private struct FormPresentationDepthKey: EnvironmentKey {
  /// No `Form` holds the view. No presentation is that deep, so this equals no view's `presentationDepth`.
  static let defaultValue = -1
}

extension EnvironmentValues {
  /// How the `Form` views of this subtree lay out their content, and whether the `Section`s in them draw a card, as
  /// the `formStyle(_:)` around them sets it; `.grouped` where none is set.
  public var formStyle: FormStyle {
    get { self[FormStyleKey.self] }
    set { self[FormStyleKey.self] = newValue }
  }

  /// How many presentations deep the `Form` is whose content holds the view, which the `Form` sets there: 0 in a
  /// form over the surface's own content, 1 in one a `.sheet` presents, and -1 in no form. A `Section` draws its card
  /// only where this equals the view's own `presentationDepth`: a presentation made from inside a `Form` inherits the
  /// value, and a `Section` in what it shows stands in no form, whatever it inherits.
  var formPresentationDepth: Int {
    get { self[FormPresentationDepthKey.self] }
    set { self[FormPresentationDepthKey.self] = newValue }
  }
}

extension View {
  /// Sets the style of the `Form` views of this view's subtree, `.grouped` or `.columns`, which a `Form` and the
  /// `Section`s in it read from `EnvironmentValues.formStyle`.
  public func formStyle(_ style: FormStyle) -> EnvironmentModifierView<Self> {
    environment(\.formStyle, style)
  }
}

/// A macOS 15 Sequoia form: its content in a vertical line from its top-leading corner over the window background,
/// inset and spaced as its `FormStyle` says, which comes from `formStyle(_:)` in its environment and is `.grouped`
/// where none is set. It fills the size it is proposed, as a window's content, and comes to its content's size where
/// that is left unspecified. Content taller than the form scrolls vertically, from its top edge, and never starts
/// above it.
///
/// Each `Section` in it draws its rounded card where the style is `.grouped`, and is laid out plainly where it is
/// `.columns`. A view of any other kind is laid out as it is. The text in it is drawn in `SequoiaColors.labelPrimary`
/// of the theme, which is the Dark theme's light color in Dark Mode, where `Text` alone draws in the Light one.
@MainActor
public struct Form<Content: View>: View {
  public var content: Content

  @Environment(\.formStyle) private var formStyle
  @Environment(\.self) private var environment

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    let theme = resolvedSequoiaTheme(in: environment)
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: FormMetrics.spacing(for: formStyle)) {
        content
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .padding(FormMetrics.padding(for: formStyle))
    }
    .background(theme.colors.windowBackground)
    .foregroundStyle(theme.colors.labelPrimary)
    .environment(\.formPresentationDepth, environment.presentationDepth)
  }
}
