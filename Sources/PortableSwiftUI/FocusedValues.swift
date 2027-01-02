public import Observation

/// A key for a value that views publish for as long as they, or their surface, have the keyboard focus.
@MainActor
public protocol FocusedValueKey {
  associatedtype Value
}

private enum FocusedValueID: Hashable {
  case key(ObjectIdentifier)
  case object(ObjectIdentifier)
}

/// A value that stands for what it holds now, which is what tells a change of it apart.
@MainActor
private protocol FocusedSnapshotting {
  var focusedSnapshot: Any { get }
}

extension Binding: FocusedSnapshotting {
  fileprivate var focusedSnapshot: Any { wrappedValue }
}

/// One build of a publishing modifier, told from the next by its identity.
internal final class FocusedPublication {}

private struct FocusedEntry {
  let publication: FocusedPublication?
  let value: Any
  let source: NodeID?
  /// Whether `other` is what `value` was when published; `nil` for a value nothing can be compared with, as a closure.
  let isSame: (@MainActor (Any) -> Bool)?
  let snapshot: Any

  @MainActor
  init(_ value: Any, source: NodeID?, publication: FocusedPublication?) {
    self.publication = publication
    self.value = value
    self.source = source
    let snapshot = (value as? any FocusedSnapshotting)?.focusedSnapshot ?? value
    self.snapshot = snapshot
    // An object is itself alone, equal to another or not, as what observes it observes that one.
    if type(of: snapshot) is AnyClass {
      let object = ObjectIdentifier(snapshot as AnyObject)
      self.isSame = { other in
        type(of: other) is AnyClass && ObjectIdentifier(other as AnyObject) == object
      }
    } else if let equatable = snapshot as? any Equatable {
      self.isSame = { other in openFocusedEquality(equatable, other) }
    } else {
      self.isSame = nil
    }
  }

  /// A value that cannot be compared is taken to have changed when another view publishes it, and, where
  /// `tellsRepublished`, when its view was built again. So is a `Binding`, equal as what it holds may be, as it may be
  /// written to another place.
  @MainActor
  func differs(from other: FocusedEntry, tellsRepublished: Bool) -> Bool {
    let isRepublished =
      source != other.source || (tellsRepublished && publication !== other.publication)
    guard let isSame else { return isRepublished || other.isSame != nil }
    return (value is any FocusedSnapshotting && isRepublished) || !isSame(other.snapshot)
  }
}

@MainActor
private func openFocusedEquality<T: Equatable>(_ lhs: T, _ rhs: Any) -> Bool {
  guard let rhs = rhs as? T else { return false }
  return lhs == rhs
}

/// The values published for the focused view and its surface, read by `@FocusedValue`. A view declares its own as it
/// declares an environment value: a computed property in an extension over a `FocusedValueKey`.
@MainActor
public struct FocusedValues {
  private var entries: [FocusedValueID: FocusedEntry] = [:]
  /// The node whose modifier is writing, while one is.
  internal var source: NodeID?
  internal var publication: FocusedPublication?

  internal init() {}

  public subscript<Key: FocusedValueKey>(_ key: Key.Type) -> Key.Value? {
    get { entries[.key(ObjectIdentifier(Key.self))]?.value as? Key.Value }
    set {
      entries[.key(ObjectIdentifier(Key.self))] = newValue.map {
        FocusedEntry($0, source: source, publication: publication)
      }
    }
  }

  internal subscript<T: AnyObject & Observable>(observableType type: T.Type) -> T? {
    get { entries[.object(ObjectIdentifier(T.self))]?.value as? T }
    set {
      entries[.object(ObjectIdentifier(T.self))] = newValue.map {
        FocusedEntry($0, source: source, publication: publication)
      }
    }
  }

  internal func differs(from other: FocusedValues, tellsRepublished: Bool) -> Bool {
    guard entries.count == other.entries.count else { return true }
    return entries.contains { id, entry in
      guard let old = other.entries[id] else { return true }
      return entry.differs(from: old, tellsRepublished: tellsRepublished)
    }
  }
}

/// The focused values of one surface. A view that reads them in its `body` is rebuilt when they change.
@MainActor
internal final class FocusedValuesStore: Observable {
  private let registrar = ObservationRegistrar()
  private var stored = FocusedValues()

  /// Whether the next publish tells the readers of a value nothing compares that its view was built again. Once a
  /// round: a reader that is, or holds, that view builds it again by being built.
  private var tellsRepublished = true

  /// Starts a round, which is a layout, what follows the actions a layout runs, or a change of focus.
  func openRound() {
    tellsRepublished = true
  }

  var values: FocusedValues {
    registrar.access(self, keyPath: \.values)
    return stored
  }

  /// Keeps `new`, telling the readers only where it differs, so that publishing what they read does not rebuild them
  /// for ever.
  func publish(_ new: FocusedValues) {
    let differs = new.differs(from: stored, tellsRepublished: tellsRepublished)
    tellsRepublished = false
    if differs {
      registrar.withMutation(of: self, keyPath: \.values) { stored = new }
    } else {
      stored = new
    }
  }
}

/// What a `.focusedValue` or `.focusedSceneValue` modifier publishes.
@MainActor
internal struct FocusedValueWrite {
  let isSceneWide: Bool
  let publication = FocusedPublication()
  let write: @MainActor (inout FocusedValues) -> Void
}

private struct FocusedValueView<Content: View>: View, GraphReconcilable, ContentWrappingView {
  var content: Content
  var published: FocusedValueWrite?

  var body: Never {
    fatalError("PortableSwiftUI: .focusedValue is a primitive view and has no body.")
  }

  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.focusedValueWrite = published
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  private func publishingFocused<Value>(
    _ value: Value?,
    isSceneWide: Bool,
    write: @escaping @MainActor (inout FocusedValues, Value) -> Void
  ) -> FocusedValueView<Self> {
    FocusedValueView(
      content: self,
      published: value.map { value in
        FocusedValueWrite(isSceneWide: isSceneWide, write: { write(&$0, value) })
      })
  }

  /// Publishes `value` while focus is inside this view; of two views around the focus the inner one's stands. `nil`
  /// publishes nothing.
  public func focusedValue<Value>(
    _ keyPath: WritableKeyPath<FocusedValues, Value?>, _ value: Value?
  ) -> some View {
    publishingFocused(value, isSceneWide: false) { $0[keyPath: keyPath] = $1 }
  }

  /// Publishes `value` for as long as this view is on screen in its surface, wherever focus is.
  public func focusedSceneValue<Value>(
    _ keyPath: WritableKeyPath<FocusedValues, Value?>, _ value: Value?
  ) -> some View {
    publishingFocused(value, isSceneWide: true) { $0[keyPath: keyPath] = $1 }
  }

  /// Publishes `object` under its type while focus is inside this view.
  public func focusedValue<T: AnyObject & Observable>(_ object: T?) -> some View {
    publishingFocused(object, isSceneWide: false) { $0[observableType: T.self] = $1 }
  }

  /// Publishes `object` under its type for as long as this view is on screen in its surface.
  public func focusedSceneValue<T: AnyObject & Observable>(_ object: T?) -> some View {
    publishingFocused(object, isSceneWide: true) { $0[observableType: T.self] = $1 }
  }
}

/// A property wrapper that reads a focused value of the surface its view is in, and rebuilds the view when it changes.
/// It is `nil` where nothing publishes it, as it is outside a mounted view, in `Commands` for one.
@MainActor
@propertyWrapper
public struct FocusedValue<Value>: GraphBindableProperty {
  private final class Box {
    weak var store: FocusedValuesStore?
  }

  private let read: @MainActor (FocusedValues) -> Value?
  private let box = Box()

  public init(_ keyPath: KeyPath<FocusedValues, Value?>) {
    self.read = { $0[keyPath: keyPath] }
  }

  public init(_ objectType: Value.Type) where Value: AnyObject & Observable {
    self.read = { $0[observableType: Value.self] }
  }

  public var wrappedValue: Value? {
    box.store.flatMap { read($0.values) }
  }

  internal func bind(to node: Node, in graph: ViewGraph, slotIndex: inout Int) {
    box.store = graph.surfaces[node.surfaceID]?.focusedValuesStore
  }
}

extension ViewGraph {
  /// Publishes what the surface's views say under the focus as it is: what is published for the surface, by every view
  /// on screen, and over it what the focused view and those around it publish, the innermost last.
  internal func publishFocusedValues(in entry: SurfaceEntry) {
    guard let root = entry.rootNode else { return }
    var values = FocusedValues()
    collectSceneValues(from: root, into: &values)
    for node in focusedScopeChain(in: entry).reversed() {
      publish(node.focusedValueWrite, of: node, into: &values)
    }
    entry.focusedValuesStore.publish(values)
  }

  private func collectSceneValues(from node: Node, into values: inout FocusedValues) {
    guard !node.isHiddenMounted else { return }
    if node.focusedValueWrite?.isSceneWide == true {
      publish(node.focusedValueWrite, of: node, into: &values)
    }
    for child in node.shownChildren {
      collectSceneValues(from: child, into: &values)
    }
    if let presented = node.presentedChild {
      collectSceneValues(from: presented, into: &values)
    }
  }

  private func publish(
    _ published: FocusedValueWrite?, of node: Node, into values: inout FocusedValues
  ) {
    guard let published else { return }
    values.source = node.id
    values.publication = published.publication
    published.write(&values)
    values.source = nil
    values.publication = nil
  }
}
