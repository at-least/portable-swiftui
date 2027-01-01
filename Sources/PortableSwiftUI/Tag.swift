/// One option of a `Picker`'s content: what `.tag(_:)` tagged the option's view with, and the view's title.
public struct TaggedOption: Hashable {
  /// The value `.tag(_:)` gave the option's view.
  public var tag: AnyHashable
  /// The title of the option's view: the content of the `Text` it is, through the groups and modifiers around it;
  /// where it is no `Text`, the outermost accessibility label set on it; else empty.
  public var title: String

  public init(tag: AnyHashable, title: String) {
    self.tag = tag
    self.title = title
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

/// A view that a `Picker`'s content is read through: the tagged options it holds, in order.
@MainActor
internal protocol TaggedOptionSource: View {
  func collectTaggedOptions(into options: inout [TaggedOption])
}

/// A view of this module that stands aside for one `content`: a `Group`, or the wrapper a modifier puts around the
/// view it is applied to. Its options are its `content`'s.
@MainActor
internal protocol ContentWrappingView: TaggedOptionSource {
  associatedtype Wrapped: View
  var content: Wrapped { get }
}

extension ContentWrappingView {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    content.collectTaggedOptions(into: &options)
  }
}

/// A view that carries an accessibility label a tagged option's title falls back on.
@MainActor
internal protocol OptionAccessibilityLabelling {
  var optionAccessibilityLabel: String? { get }
}

extension View {
  /// Tags this view with `tag` for the `Picker` it is an option of: a `Picker` selects through the tags of its
  /// options, not through their text, as in `Picker("Flavor", selection: $flavor) { Text("Chocolate").tag("Chip") }`.
  public func tag<V: Hashable>(_ tag: V) -> TagView<Self, V> {
    TagView(content: self, tag: tag)
  }

  /// The options a `Picker` reads from `self`, its content: for each view tagged with `.tag(_:)`, in order, the tag
  /// and the title of the option's view.
  ///
  /// The content is read by value. An option is a tagged view on its own, or in a `TupleView`, a `Group`, a `ForEach`,
  /// an `if` or an `if let`, or through the modifiers around any of these. A view with a `body` of its own is read
  /// through its `body`, which so reads no `@State` and no `@Environment`, as it is evaluated outside the graph.
  /// A view that is none of these has no tag, which is refused.
  public func taggedOptions() -> [TaggedOption] {
    var options: [TaggedOption] = []
    collectTaggedOptions(into: &options)
    return options
  }

  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    if let source = self as? any TaggedOptionSource {
      source.collectTaggedOptions(into: &options)
      return
    }
    if self is any GraphReconcilable || self is any CustomPrimitiveView {
      fatalError(
        "PortableSwiftUI: the option \(self) of a Picker's content has no .tag(_:): tag every option with a value of "
          + "the selection's type, as Text(\"One\").tag(1).")
    }
    body.collectTaggedOptions(into: &options)
  }

  /// The title of a tagged option's view: the content of the `Text` it is, through the groups and modifiers around
  /// it; where it is no `Text`, the outermost accessibility label set on it; else empty.
  internal func optionTitle() -> String {
    var accessibilityLabel: String?
    var current: any View = self
    while true {
      if let text = current as? Text {
        return text.content
      }
      if let labelled = current as? any OptionAccessibilityLabelling,
        let label = labelled.optionAccessibilityLabel, accessibilityLabel == nil
      {
        accessibilityLabel = label
      }
      guard let wrapping = current as? any ContentWrappingView else { break }
      current = wrapping.content
    }
    return accessibilityLabel ?? ""
  }
}

// MARK: - Containers and wrappers read through

extension TagView: TaggedOptionSource {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    options.append(TaggedOption(tag: AnyHashable(tag), title: content.optionTitle()))
  }
}

extension TupleView: TaggedOptionSource {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    for child in repeat each value {
      child.collectTaggedOptions(into: &options)
    }
  }
}

extension ForEach: TaggedOptionSource {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    for element in data {
      contentForElement(element).collectTaggedOptions(into: &options)
    }
  }
}

extension ConditionalView: TaggedOptionSource {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    switch self {
    case .first(let content): content.collectTaggedOptions(into: &options)
    case .second(let content): content.collectTaggedOptions(into: &options)
    }
  }
}

extension Optional: TaggedOptionSource where Wrapped: View {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {
    if let wrapped = self {
      wrapped.collectTaggedOptions(into: &options)
    }
  }
}

extension EmptyView: TaggedOptionSource {
  internal func collectTaggedOptions(into options: inout [TaggedOption]) {}
}

extension Group: ContentWrappingView {}
extension EquatableView: ContentWrappingView {}
extension IDView: ContentWrappingView {}
extension LifecycleView: ContentWrappingView {}
extension OnChangeView: ContentWrappingView {}
extension TaskView: ContentWrappingView {}
extension ModifiedContent: ContentWrappingView {}
extension EnvironmentModifierView: ContentWrappingView {}
extension AccessibilityModifierView: ContentWrappingView {}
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

extension AccessibilityModifierView: OptionAccessibilityLabelling {
  internal var optionAccessibilityLabel: String? { override.label }
}
