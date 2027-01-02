/// One option of a `Picker`'s content: what `.tag(_:)` tagged the option's view with, the view's title, and whether
/// the option is disabled.
public struct TaggedOption: Hashable {
  /// The value `.tag(_:)` gave the option's view.
  public var tag: AnyHashable
  /// The title of the option's view: the content of the first `Text` in it, read through the groups and the modifiers
  /// around it, the containers holding views side by side or one of them, and the `body` of a view of its own; where
  /// there is no `Text`, the outermost accessibility label set on it, across a `.tag(_:)` too; else empty.
  public var title: String
  /// Whether the option's view is disabled: a `.disabled(true)` on it, inside its `.tag(_:)` or around it, that no
  /// `.environment(\.isEnabled, true)` on it turns back.
  public var isDisabled: Bool

  public init(tag: AnyHashable, title: String, isDisabled: Bool = false) {
    self.tag = tag
    self.title = title
    self.isDisabled = isDisabled
  }

  /// The tag as a value of `SelectionValue`, where the tag is of that type, or is of the type an optional
  /// `SelectionValue` wraps, standing for `.some(tag)` as SwiftUI's `.tag(_:includeOptional:)` takes it; `nil` for a
  /// tag of any other type.
  public func selectionValue<SelectionValue: Hashable>(
    as: SelectionValue.Type = SelectionValue.self
  ) -> SelectionValue? {
    if type(of: tag.base) == SelectionValue.self {
      return tag.base as? SelectionValue
    }
    if let optional = (SelectionValue.self as Any.Type) as? any OptionalWrappingType.Type,
      optional.wrappedType == type(of: tag.base)
    {
      return (Optional(tag.base) as Any?) as? SelectionValue
    }
    return nil
  }
}

/// `AnyHashable` is not `Sendable`, nor is an option: it is read and kept on the main actor.
@available(*, unavailable)
extension TaggedOption: Sendable {}

/// What an `Optional` type says of the type it wraps.
internal protocol OptionalWrappingType {
  static var wrappedType: Any.Type { get }
}

extension Optional: OptionalWrappingType {
  internal static var wrappedType: Any.Type { Wrapped.self }
}

/// A view tagged with `tag` for the `Picker` it is an option of: the `Picker` matches `tag` against its selection
/// and shows the view's title for it. It lays its `content` out as the content is.
@MainActor
public struct TagView<Content: View, Tag: Hashable>: View {
  public var content: Content
  public var tag: Tag

  public init(content: Content, tag: Tag) {
    self.content = content
    self.tag = tag
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TagView is reconciled directly by ViewGraph.")
  }
}

extension TagView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

// MARK: - Reading views by value

/// A view whose options are not those of the views it holds, as `optionChildren(of:)` finds them: a view tagged with
/// `.tag(_)`, which is an option of its own, and a `ForEach`, which holds those of its elements' views.
@MainActor
package protocol TaggedOptionSource: View {
  func collectTaggedOptions(
    into options: inout [TaggedOption],
    environment: EnvironmentValues,
    outerAccessibilityLabel: String?
  )
}

/// A view of this module that stands aside for one `content`: a `Group`, a stack, the wrapper a modifier puts around
/// the view it is applied to, or a view tagged with `.tag(_:)`. What is read from it by value is read from its
/// `content`.
@MainActor
package protocol ContentWrappingView: View {
  associatedtype Wrapped: View
  var content: Wrapped { get }
}

/// A view of this module that stands aside for a view of any type, an `AnyView`. What is read from it by value is read
/// from the view it holds, as it is from the `content` of a `ContentWrappingView`.
@MainActor
package protocol AnyContentWrappingView: View {
  var content: any View { get }
}

/// A view of this module that shows views side by side, one of two, or one or none: a `TupleView`, an `if` or an
/// `if let`. What is read from it by value is read from each view it shows, in order.
@MainActor
package protocol StructuralContentView: View {
  /// The views it shows, in order.
  var shownViews: [any View] { get }
}

/// A view of this module that makes a view for each element of a collection, a `ForEach`, for a reader by value that
/// takes each element's view as it comes, where `optionChildren(of:)` gives it them all. What each of them holds is
/// read as that view says, and not through the `body` of the `ForEach`, which it has none of.
@MainActor
package protocol ForEachContentEnumerable: View {
  /// Appends the view of each element of the collection, in order.
  func appendElementViews(into views: inout [any View])
}

/// A view that changes the environment of the views inside it, as the wrapper of `.environment(_:_:)`, `.disabled(_:)`
/// and `.font(_:)` does. A reader of views by value applies it to the environment it reads them with.
@MainActor
package protocol EnvironmentTransformingView: View {
  /// Changes `values` as this view changes the environment of its content.
  func apply(to values: inout EnvironmentValues)
}

extension View {
  /// Tags this view with `tag` for the `Picker` it is an option of: a `Picker` selects through the tags of its
  /// options, not through their text, as in `Picker("Flavor", selection: $flavor) { Text("Chocolate").tag("Chip") }`.
  public func tag<V: Hashable>(_ tag: V) -> TagView<Self, V> {
    TagView(content: self, tag: tag)
  }

  /// The options a `Picker` reads from `self`, its content: for each view tagged with `.tag(_:)`, in order, the tag,
  /// the title of the option's view, and whether it is disabled.
  ///
  /// The content is read by value. An option is a tagged view on its own, or in a `TupleView`, a `Group`, a stack, a
  /// `ForEach`, an `if` or an `if let`, or through the modifiers around any of these, an `AnyView` included. A view with
  /// a `body` of its own is read through its `body`, which is evaluated outside the graph, so one that holds a dynamic
  /// property, as `@State` or `@Environment`, is passed over: it holds no option and no title. A view the graph
  /// reconciles itself, as a `Divider` or a control, holds no option and is passed over.
  public func taggedOptions() -> [TaggedOption] {
    var options: [TaggedOption] = []
    collectTaggedOptions(
      into: &options, environment: EnvironmentValues(), outerAccessibilityLabel: nil)
    return options
  }

  package func collectTaggedOptions(
    into options: inout [TaggedOption],
    environment: EnvironmentValues,
    outerAccessibilityLabel: String?
  ) {
    if let source = self as? any TaggedOptionSource {
      source.collectTaggedOptions(
        into: &options, environment: environment, outerAccessibilityLabel: outerAccessibilityLabel)
      return
    }
    // The environment as this view changes it for what is inside, and the outermost accessibility label so far.
    var innerEnvironment = environment
    if let transforming = self as? any EnvironmentTransformingView {
      transforming.apply(to: &innerEnvironment)
    }
    let label =
      outerAccessibilityLabel
      ?? (self as? any OptionAccessibilityLabelling)?.optionAccessibilityLabel
    for child in optionChildren(of: self) {
      child.collectTaggedOptions(
        into: &options, environment: innerEnvironment, outerAccessibilityLabel: label)
    }
  }

  /// The title of this view as a tagged option's: the content of the first `Text` in it, read as `TaggedOption.title`
  /// says, where `outerAccessibilityLabel` is the outermost accessibility label set around the option, which no label
  /// inside it replaces.
  package func optionTitle(outerAccessibilityLabel: String? = nil) -> String {
    taggedOptionTitle(of: self, outerAccessibilityLabel: outerAccessibilityLabel)
  }
}

/// A view named by a title it holds, which is read in place of its `body` where it is an option or a button's label.
@MainActor
package protocol TitledView: View {
  var titleView: any View { get }
}

/// The views `view` holds, as they are read by value outside the graph: its `content` where it stands aside for one,
/// an `AnyView` included, the views a `TupleView`, an `if` or an `if let` shows, its title where it is a `TitledView`,
/// the view of each element where it is a `ForEach`, and the `body` of a view of its own. None where the graph
/// reconciles it itself, and none where it holds a dynamic property, as `@Environment` or `@State`, whose `body` can
/// not be read outside the graph.
@MainActor
package func optionChildren(of view: any View) -> [any View] {
  if let wrapping = view as? any ContentWrappingView { return [wrapping.content] }
  if let wrapping = view as? any AnyContentWrappingView { return [wrapping.content] }
  if let structural = view as? any StructuralContentView { return structural.shownViews }
  if let titled = view as? any TitledView { return [titled.titleView] }
  if let enumerable = view as? any ForEachContentEnumerable {
    var views: [any View] = []
    enumerable.appendElementViews(into: &views)
    return views
  }
  if view is any GraphReconcilable || view is any CustomPrimitiveView { return [] }
  // A `body` that may read a dynamic property, which holds nothing until the graph mounts the view, would trap here.
  if Mirror(reflecting: view).children.contains(where: { $0.value is any DynamicProperty }) {
    return []
  }
  return [view.body]
}

/// The views `view` stands aside for, as `optionChildren(of:)` finds them, without reading the `body` of a view of its
/// own: a reader that may not evaluate a `body` outside the graph looks through these alone.
@MainActor
package func wrappingChildren(of view: any View) -> [any View] {
  if let wrapping = view as? any ContentWrappingView { return [wrapping.content] }
  if let wrapping = view as? any AnyContentWrappingView { return [wrapping.content] }
  if let structural = view as? any StructuralContentView { return structural.shownViews }
  return []
}

/// The title of `view` as a tagged option's, as `TaggedOption.title` says.
@MainActor
package func taggedOptionTitle(of view: any View, outerAccessibilityLabel: String?) -> String {
  var accessibilityLabel = outerAccessibilityLabel
  return firstText(in: view, accessibilityLabel: &accessibilityLabel) ?? accessibilityLabel ?? ""
}

/// The content of the first `Text` met in `view`, in order, and in the views it holds; `nil` where there is none.
/// `accessibilityLabel` takes the outermost accessibility label met before it, which a label further in does not replace.
@MainActor
private func firstText(in view: any View, accessibilityLabel: inout String?) -> String? {
  if let text = view as? Text { return text.content }
  if accessibilityLabel == nil, let labelled = view as? any OptionAccessibilityLabelling {
    accessibilityLabel = labelled.optionAccessibilityLabel
  }
  for child in optionChildren(of: view) {
    if let found = firstText(in: child, accessibilityLabel: &accessibilityLabel) { return found }
  }
  return nil
}

/// The environment of the views a tagged option holds, from `environment` as the modifiers between the `.tag(_:)` and
/// them change it: the wrappers around them are looked through, as a `.tag(_:)` looks at what it is on, and a view
/// that holds views side by side, shows one of them or is a view of the graph ends the look.
@MainActor
private func optionContentEnvironment(
  _ view: any View, from environment: EnvironmentValues
) -> EnvironmentValues {
  var values = environment
  var current = view
  while true {
    if let transforming = current as? any EnvironmentTransformingView {
      transforming.apply(to: &values)
    }
    let children = wrappingChildren(of: current)
    guard children.count == 1 else { return values }
    current = children[0]
  }
}

// MARK: - Options read through

extension TagView: ContentWrappingView, TaggedOptionSource {
  package func collectTaggedOptions(
    into options: inout [TaggedOption],
    environment: EnvironmentValues,
    outerAccessibilityLabel: String?
  ) {
    let contentEnvironment = optionContentEnvironment(content, from: environment)
    options.append(
      TaggedOption(
        tag: AnyHashable(tag),
        title: content.optionTitle(outerAccessibilityLabel: outerAccessibilityLabel),
        isDisabled: !contentEnvironment.isEnabled))
  }
}

extension ForEach: TaggedOptionSource {
  package func collectTaggedOptions(
    into options: inout [TaggedOption],
    environment: EnvironmentValues,
    outerAccessibilityLabel: String?
  ) {
    for element in data {
      contentForElement(element).collectTaggedOptions(
        into: &options, environment: environment, outerAccessibilityLabel: outerAccessibilityLabel)
    }
  }
}

extension ForEach: ForEachContentEnumerable {
  package func appendElementViews(into views: inout [any View]) {
    for element in data {
      views.append(contentForElement(element))
    }
  }
}

extension EnvironmentModifierView: ContentWrappingView, EnvironmentTransformingView {}

extension AccessibilityModifierView: ContentWrappingView {}
extension TupleView: StructuralContentView {
  package var shownViews: [any View] {
    var views: [any View] = []
    for child in repeat each value { views.append(child) }
    return views
  }
}

extension ConditionalView: StructuralContentView {
  package var shownViews: [any View] {
    switch self {
    case .first(let content): [content]
    case .second(let content): [content]
    }
  }
}

extension Optional: StructuralContentView where Wrapped: View {
  package var shownViews: [any View] {
    self.map { [$0] } ?? []
  }
}

extension Group: ContentWrappingView {}
extension EquatableView: ContentWrappingView {}
extension IDView: ContentWrappingView {}
extension LifecycleView: ContentWrappingView {}
extension OnChangeView: ContentWrappingView {}
extension TaskView: ContentWrappingView {}
extension ModifiedContent: ContentWrappingView {}
extension LayoutModifierView: ContentWrappingView {}
extension LayoutPriorityView: ContentWrappingView {}
extension LayoutValueView: ContentWrappingView {}
extension BackgroundView: ContentWrappingView {}
extension OverlayView: ContentWrappingView {}
extension OpacityView: ContentWrappingView {}
extension OffsetView: ContentWrappingView {}
extension ScaleEffectView: ContentWrappingView {}
extension AnimationView: ContentWrappingView {}
extension TransactionView: ContentWrappingView {}
extension TransitionView: ContentWrappingView {}
extension ClipRectView: ContentWrappingView {}
extension ClipShapeView: ContentWrappingView {}
extension ShadowView: ContentWrappingView {}
extension TapGestureView: ContentWrappingView {}
extension OnSubmitView: ContentWrappingView {}
extension PresentationView: ContentWrappingView {}
extension SecondaryClickView: ContentWrappingView {}
extension HoverView: ContentWrappingView {}
extension VStack: ContentWrappingView {}
extension HStack: ContentWrappingView {}
extension ZStack: ContentWrappingView {}

/// A view that carries an accessibility label a tagged option's title falls back on.
@MainActor
package protocol OptionAccessibilityLabelling {
  var optionAccessibilityLabel: String? { get }
}

extension AccessibilityModifierView: OptionAccessibilityLabelling {
  package var optionAccessibilityLabel: String? { override.label }
}
