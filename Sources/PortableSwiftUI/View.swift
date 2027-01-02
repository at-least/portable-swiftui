/// A declarative description of a piece of user interface reconciled into a persistent `ViewGraph`.
///
/// Conforming types are isolated to `@MainActor` so views can directly hold `@State`, `@Binding`,
/// `@Bindable`, `@Environment`, and main-actor action closures without manual concurrency annotations.
@MainActor
public protocol View {
  associatedtype Body: View
  @ViewBuilder @MainActor var body: Body { get }
}

extension Never: View {
  @MainActor
  public var body: Never {
    fatalError(
      "PortableSwiftUI: Never.body cannot be evaluated; primitive views are reconciled directly by ViewGraph."
    )
  }
}

extension Color: View {
  @MainActor
  public var body: Never {
    fatalError("PortableSwiftUI: Color is a primitive view and has no body.")
  }
}

/// A view that renders nothing and produces no children.
@MainActor
public struct EmptyView: View, Equatable {
  public init() {}

  public var body: Never {
    fatalError("PortableSwiftUI: EmptyView is a primitive view and has no body.")
  }
}

/// A variadic structural container created by `@ViewBuilder` for multi-statement view blocks.
@MainActor
public struct TupleView<each Child: View>: View {
  public var value: (repeat each Child)

  public init(_ value: repeat each Child) {
    self.value = (repeat each value)
  }

  public init(tuple: (repeat each Child)) {
    self.value = tuple
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TupleView is a structural view and has no body.")
  }
}

/// A structural view representing one of two mutually exclusive conditional branches.
@MainActor
public enum ConditionalView<TrueContent: View, FalseContent: View>: View {
  case first(TrueContent)
  case second(FalseContent)

  public var body: Never {
    fatalError("PortableSwiftUI: ConditionalView is a structural view and has no body.")
  }
}

extension Optional: View where Wrapped: View {
  @MainActor
  public var body: Never {
    fatalError("PortableSwiftUI: Optional is a structural view and has no body.")
  }
}

/// A transparent structural container that groups child views without altering layout or identity.
@MainActor
public struct Group<Content: View>: View {
  public var content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Group is a structural view and has no body.")
  }
}

/// A structural view that produces views on demand from an underlying random-access collection,
/// preserving per-element identity and `@State` across reorders and updates.
@MainActor
public struct ForEach<Data: RandomAccessCollection, ID: Hashable & Sendable, Content: View>: View {
  public var data: Data
  internal let idForElement: (Data.Element) -> ID
  internal let contentForElement: (Data.Element) -> Content

  public init(
    _ data: Data,
    id: KeyPath<Data.Element, ID>,
    @ViewBuilder content: @escaping (Data.Element) -> Content
  ) {
    self.data = data
    self.idForElement = { $0[keyPath: id] }
    self.contentForElement = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ForEach is a structural view and has no body.")
  }
}

extension ForEach where Data.Element: Identifiable, Data.Element.ID == ID {
  public init(
    _ data: Data,
    @ViewBuilder content: @escaping (Data.Element) -> Content
  ) {
    self.data = data
    self.idForElement = { $0.id }
    self.contentForElement = content
  }
}

extension ForEach where Data == Range<Int>, ID == Int {
  public init(
    _ data: Range<Int>,
    @ViewBuilder content: @escaping (Int) -> Content
  ) {
    self.data = data
    self.idForElement = { $0 }
    self.contentForElement = content
  }
}

/// A modifier that transforms a view or attaches reusable state, environment, and behavior.
@MainActor
public protocol ViewModifier {
  associatedtype Body: View
  typealias Content = ViewModifierContent<Self>
  @ViewBuilder @MainActor func body(content: Content) -> Body
}

/// A placeholder representing the view being transformed by a `ViewModifier`.
@MainActor
public struct ViewModifierContent<Modifier: ViewModifier>: View {
  internal let reconcileWrappedContent: @MainActor (Node, ViewGraph, EnvironmentValues) -> Void

  internal init(
    reconcileWrappedContent: @escaping @MainActor (Node, ViewGraph, EnvironmentValues) -> Void
  ) {
    self.reconcileWrappedContent = reconcileWrappedContent
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ViewModifierContent is reconciled directly by ViewGraph.")
  }
}

/// A view with a `ViewModifier` applied to it.
@MainActor
public struct ModifiedContent<Content: View, Modifier: ViewModifier>: View {
  public var content: Content
  public var modifier: Modifier

  public init(content: Content, modifier: Modifier) {
    self.content = content
    self.modifier = modifier
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ModifiedContent is reconciled directly by ViewGraph.")
  }
}

/// A view wrapper that skips body recomputation when `Content` compares equal to its previous value
/// and neither its own state, observed models, nor inherited environment have changed.
@MainActor
public struct EquatableView<Content: View & Equatable>: View {
  public var content: Content

  public init(content: Content) {
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: EquatableView is reconciled directly by ViewGraph.")
  }
}

/// A view wrapper that binds a subtree's identity to an explicit hashable value.
@MainActor
public struct IDView<Content: View, ID: Hashable & Sendable>: View {
  public var content: Content
  public var id: ID

  public init(content: Content, id: ID) {
    self.content = content
    self.id = id
  }

  public var body: Never {
    fatalError("PortableSwiftUI: IDView is reconciled directly by ViewGraph.")
  }
}

/// A view wrapper attaching mount and unmount lifecycle callbacks.
@MainActor
public struct LifecycleView<Content: View>: View {
  public var content: Content
  public var onAppearAction: (@MainActor () -> Void)?
  public var onDisappearAction: (@MainActor () -> Void)?

  public init(
    content: Content,
    onAppear: (@MainActor () -> Void)? = nil,
    onDisappear: (@MainActor () -> Void)? = nil
  ) {
    self.content = content
    self.onAppearAction = onAppear
    self.onDisappearAction = onDisappear
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LifecycleView is reconciled directly by ViewGraph.")
  }
}

/// A view wrapper that invokes an action whenever an `Equatable` value changes.
@MainActor
public struct OnChangeView<Content: View, Value: Equatable>: View {
  public var content: Content
  public var value: Value
  public var initial: Bool
  public var action: @MainActor (_ oldValue: Value, _ newValue: Value) -> Void

  public init(
    content: Content,
    value: Value,
    initial: Bool,
    action: @escaping @MainActor (_ oldValue: Value, _ newValue: Value) -> Void
  ) {
    self.content = content
    self.value = value
    self.initial = initial
    self.action = action
  }

  public var body: Never {
    fatalError("PortableSwiftUI: OnChangeView is reconciled directly by ViewGraph.")
  }
}

/// A view wrapper that runs an asynchronous task tied to the lifetime of the view and an optional identity value.
@MainActor
public struct TaskView<Content: View, ID: Equatable>: View {
  public var content: Content
  public var id: ID
  public var priority: TaskPriority
  public var action: @MainActor () async -> Void

  public init(
    content: Content,
    id: ID,
    priority: TaskPriority,
    action: @escaping @MainActor () async -> Void
  ) {
    self.content = content
    self.id = id
    self.priority = priority
    self.action = action
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TaskView is reconciled directly by ViewGraph.")
  }
}

/// What the `accessibility` modifiers on a view say of the element it stands for, over what the view itself says: each
/// `nil` leaves it as it is.
internal struct AccessibilityOverride: Equatable, Sendable {
  var role: AccessibilityRole?
  var label: String?
  var value: AccessibilityValueOverride = .unset
  var actions: Set<AccessibilityAction>?
  var identifier: String?
  var hint: String?
  /// The traits `accessibilityAddTraits(_:)` gave and those `accessibilityRemoveTraits(_:)` took: what was taken wins
  /// over what was given, wherever around the view each was set.
  var addedTraits: AccessibilityTraits = []
  var removedTraits: AccessibilityTraits = []
  /// The names of the actions `accessibilityAction(named:_:)` gave, the innermost first.
  var customActions: [String] = []
  /// Whether `accessibilityHidden(true)` hid the view and all that is inside it.
  var isHidden = false
  var childBehavior: AccessibilityChildBehavior?

  enum AccessibilityValueOverride: Equatable, Sendable {
    case unset
    case set(String?)
  }

  var isEmpty: Bool {
    role == nil && label == nil && value == .unset && actions == nil && identifier == nil
      && hint == nil
      && addedTraits.isEmpty && removedTraits.isEmpty && customActions.isEmpty && !isHidden
      && childBehavior == nil
  }

  /// `self` as the modifiers around the view carrying `base` say of it: what `self` sets wins, the traits and the custom
  /// action names of both are joined, and a view hidden by either is hidden.
  func merged(over base: AccessibilityOverride) -> AccessibilityOverride {
    var result = base
    if let role { result.role = role }
    if let label { result.label = label }
    if case .set = value { result.value = value }
    if let actions { result.actions = actions }
    if let identifier { result.identifier = identifier }
    if let hint { result.hint = hint }
    result.addedTraits = base.addedTraits.union(addedTraits)
    result.removedTraits = base.removedTraits.union(removedTraits)
    result.customActions = Self.joined(base.customActions, customActions)
    if isHidden { result.isHidden = true }
    if let childBehavior { result.childBehavior = childBehavior }
    return result
  }

  func applied(to info: AccessibilityInfo) -> AccessibilityInfo {
    var result = info
    if let role { result.role = role }
    if let label { result.label = label }
    if case .set(let newValue) = value { result.value = newValue }
    if let actions { result.actions = actions }
    if let identifier { result.identifier = identifier }
    if let hint { result.hint = hint }
    result.traits = result.traits.union(addedTraits).subtracting(removedTraits)
    result.customActions = Self.joined(info.customActions, customActions)
    return result
  }

  /// `inner` and the names of `outer` it lacks, each name once, as one name runs one handler.
  private static func joined(_ inner: [String], _ outer: [String]) -> [String] {
    var seen: Set<String> = []
    return (inner + outer).filter { seen.insert($0).inserted }
  }
}

/// An action `accessibilityAction(named:_:)` gave a view, kept on its node apart from the `AccessibilityInfo` the tree
/// shows, which names it alone.
internal struct CustomAccessibilityAction {
  var name: String
  var handler: @MainActor () -> Void
}

extension Array where Element == CustomAccessibilityAction {
  /// `self` as the nodes around a view carrying `base` carry theirs: those of `base`, the view's own, first, and of
  /// `self` those whose name `base` does not have.
  func merged(over base: [CustomAccessibilityAction]) -> [CustomAccessibilityAction] {
    let baseNames = Set(base.map(\.name))
    return base + filter { !baseNames.contains($0.name) }
  }
}

/// A view wrapper that attaches accessibility metadata to its wrapped subtree.
@MainActor
public struct AccessibilityModifierView<Content: View>: View {
  public var content: Content
  internal var override: AccessibilityOverride

  internal init(content: Content, override: AccessibilityOverride) {
    self.content = content
    self.override = override
  }

  public var body: Never {
    fatalError("PortableSwiftUI: AccessibilityModifierView is reconciled directly by ViewGraph.")
  }
}

/// A view wrapper that gives what it stands aside for an action a screen reader names, as `accessibilityAction(named:_:)`
/// does. It lays its `content` out as the content is, draws nothing, and names the action on the element the content is.
@MainActor
public struct AccessibilityActionView<Content: View>: View {
  public var content: Content
  public var name: String
  public var handler: @MainActor () -> Void

  internal init(content: Content, name: String, handler: @escaping @MainActor () -> Void) {
    self.content = content
    self.name = name
    self.handler = handler
  }

  public var body: Never {
    fatalError("PortableSwiftUI: AccessibilityActionView is reconciled directly by ViewGraph.")
  }
}

extension AccessibilityActionView: ContentWrappingView {}

extension View {
  /// Applies a reusable `ViewModifier` to this view.
  public func modifier<Modifier: ViewModifier>(
    _ modifier: Modifier
  ) -> ModifiedContent<Self, Modifier> {
    ModifiedContent(content: self, modifier: modifier)
  }

  /// Binds this view's identity to `id`; when `id` changes, the old subtree unmounts and a new subtree mounts.
  public func id<ID: Hashable & Sendable>(_ id: ID) -> IDView<Self, ID> {
    IDView(content: self, id: id)
  }

  /// Runs `action` once when this view is first mounted in a `ViewGraph`.
  public func onAppear(perform action: (@MainActor () -> Void)? = nil) -> LifecycleView<Self> {
    LifecycleView(content: self, onAppear: action)
  }

  /// Runs `action` once when this view is unmounted from a `ViewGraph`.
  public func onDisappear(perform action: (@MainActor () -> Void)? = nil) -> LifecycleView<Self> {
    LifecycleView(content: self, onDisappear: action)
  }

  /// Runs `action` with the old and new values whenever `value` changes (and on initial mount when `initial` is true).
  public func onChange<V: Equatable>(
    of value: V,
    initial: Bool = false,
    _ action: @escaping @MainActor (_ oldValue: V, _ newValue: V) -> Void
  ) -> OnChangeView<Self, V> {
    OnChangeView(content: self, value: value, initial: initial, action: action)
  }

  /// Runs `action` whenever `value` changes (and on initial mount when `initial` is true).
  public func onChange<V: Equatable>(
    of value: V,
    initial: Bool = false,
    _ action: @escaping @MainActor () -> Void
  ) -> OnChangeView<Self, V> {
    OnChangeView(content: self, value: value, initial: initial) { _, _ in action() }
  }

  /// Starts an asynchronous task when this view mounts and cancels it when this view unmounts.
  public func task(
    priority: TaskPriority = .userInitiated,
    _ action: @escaping @MainActor () async -> Void
  ) -> TaskView<Self, Int> {
    TaskView(content: self, id: 0, priority: priority, action: action)
  }

  /// Starts an asynchronous task when this view mounts, cancelling and restarting it whenever `value` changes.
  public func task<T: Equatable>(
    id value: T,
    priority: TaskPriority = .userInitiated,
    _ action: @escaping @MainActor () async -> Void
  ) -> TaskView<Self, T> {
    TaskView(content: self, id: value, priority: priority, action: action)
  }

  /// Sets the accessibility label for this view.
  public func accessibilityLabel(_ label: String) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(label: label))
  }

  /// Sets the accessibility role for this view.
  public func accessibilityRole(_ role: AccessibilityRole) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(role: role))
  }

  /// Sets the accessibility value for this view.
  public func accessibilityValue(_ value: String?) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(value: .set(value)))
  }

  /// Sets the accessibility actions supported by this view.
  public func accessibilityActions(
    _ actions: Set<AccessibilityAction>
  ) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(actions: actions))
  }

  /// Names the element for a test or an agent that finds it by `identifier` in the accessibility tree.
  public func accessibilityIdentifier(_ identifier: String) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(identifier: identifier))
  }

  /// Gives the element a sentence a screen reader says after its label.
  public func accessibilityHint(_ hint: String) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(hint: hint))
  }

  /// Hides this view and all that is inside it from the accessibility tree while `hidden` is true. A hidden view is
  /// drawn and pressed as it is without it; `accessibilityTree(for:)` leaves it and its subtree out.
  public func accessibilityHidden(_ hidden: Bool = true) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(isHidden: hidden))
  }

  /// Makes this view one element for a screen reader, saying by `behavior` what becomes of what is inside it: `.ignore`
  /// leaves it out and keeps the view's element alone; `.combine` leaves it out too and names the element by the labels
  /// of what is inside, joined with a comma, where the view has no label of its own; `.contain` keeps the view's element
  /// as a group holding what is inside as its children. Where the view is an element of its own, as a `Text` is, and
  /// no label is set on it, `.ignore` and `.combine` keep that element's label, role and value.
  public func accessibilityElement(
    children behavior: AccessibilityChildBehavior = .ignore
  ) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(childBehavior: behavior))
  }

  /// Adds `traits` to what the element is to a screen reader.
  public func accessibilityAddTraits(
    _ traits: AccessibilityTraits
  ) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(addedTraits: traits))
  }

  /// Takes `traits` from what the element is to a screen reader, wherever around the view they were added: what is taken
  /// wins over what is added.
  public func accessibilityRemoveTraits(
    _ traits: AccessibilityTraits
  ) -> AccessibilityModifierView<Self> {
    AccessibilityModifierView(
      content: self,
      override: AccessibilityOverride(removedTraits: traits))
  }

  /// Gives the element the custom action `name`, which a screen reader offers by its name and runs by
  /// `ViewGraph.performAccessibilityAction(surface:named:at:)`; the element's `customActions` lists it.
  public func accessibilityAction(
    named name: String, _ handler: @escaping @MainActor () -> Void
  ) -> AccessibilityActionView<Self> {
    AccessibilityActionView(content: self, name: name, handler: handler)
  }
}

extension View where Self: Equatable {
  /// Marks this view for equality-based recomputation skipping on parent rebuilds.
  public func equatable() -> EquatableView<Self> {
    EquatableView(content: self)
  }
}
