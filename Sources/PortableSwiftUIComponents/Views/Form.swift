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

/// Whether the view is in the content of a `Form`, which sets it there: a `Section` draws its card only there, where
/// a `Section` outside any `Form` reads the same `formStyle` as one inside.
@MainActor
private struct IsInsideFormKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// How the `Form` views of this subtree lay out their content, and whether the `Section`s in them draw a card, as
  /// the `formStyle(_:)` around them sets it; `.grouped` where none is set.
  public var formStyle: FormStyle {
    get { self[FormStyleKey.self] }
    set { self[FormStyleKey.self] = newValue }
  }

  /// Whether the view is in the content of a `Form`.
  var isInsideForm: Bool {
    get { self[IsInsideFormKey.self] }
    set { self[IsInsideFormKey.self] = newValue }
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
/// that is left unspecified.
///
/// Each `Section` in it draws its rounded card where the style is `.grouped`, and is laid out plainly where it is
/// `.columns`. A view of any other kind is laid out as it is.
@MainActor
public struct Form<Content: View>: View {
  public var content: Content

  @Environment(\.formStyle) private var formStyle
  @Environment(\.self) private var environment

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: FormMetrics.spacing(for: formStyle)) {
      content
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(FormMetrics.padding(for: formStyle))
    .background(resolvedSequoiaTheme(in: environment).colors.windowBackground)
    .environment(\.isInsideForm, true)
  }
}
