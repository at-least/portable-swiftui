/// A result builder that composes declarative view hierarchies from closures.
@resultBuilder
public struct ViewBuilder: Sendable {
  @MainActor
  public static func buildBlock() -> EmptyView {
    EmptyView()
  }

  @MainActor
  public static func buildBlock<Content: View>(_ content: Content) -> Content {
    content
  }

  @MainActor
  public static func buildBlock<First: View, Second: View, each Rest: View>(
    _ first: First,
    _ second: Second,
    _ rest: repeat each Rest
  ) -> TupleView<First, Second, repeat each Rest> {
    TupleView(first, second, repeat each rest)
  }

  @MainActor
  public static func buildOptional<Content: View>(_ content: Content?) -> Content? {
    content
  }

  @MainActor
  public static func buildEither<TrueContent: View, FalseContent: View>(
    first component: TrueContent
  ) -> ConditionalView<TrueContent, FalseContent> {
    .first(component)
  }

  @MainActor
  public static func buildEither<TrueContent: View, FalseContent: View>(
    second component: FalseContent
  ) -> ConditionalView<TrueContent, FalseContent> {
    .second(component)
  }

  @MainActor
  public static func buildLimitedAvailability<Content: View>(_ content: Content) -> Content {
    content
  }
}
