public import Observation

/// A property wrapper or composite type whose storage is connected to a `ViewGraph` node on mount.
@MainActor
public protocol DynamicProperty {
  mutating func update()
}

extension DynamicProperty {
  public mutating func update() {}
}

/// Internal hook implemented by built-in property wrappers (`@State`, `@Environment`) so `ViewGraph`
/// can bind their reference boxes to a node's persistent storage.
@MainActor
internal protocol GraphBindableProperty: DynamicProperty {
  func bind(to node: Node, in graph: ViewGraph, slotIndex: inout Int)
}

/// What an `App` or a `Scene` can hold of the property wrappers: `@State` alone. Neither has a node, so `@Environment`
/// stays unbound there and traps when it is read.
@MainActor
internal protocol SceneBindableProperty: DynamicProperty {
  /// Gives the property its storage, or keeps the one it has.
  func bindToScene() -> any SceneState
}

/// The storage of an `App`'s or a `Scene`'s `@State`.
@MainActor
internal protocol SceneState {
  /// Makes the view whose `body` calls it rebuild, with all it holds, at each change of the value: what a change of a
  /// node's own state does to that node.
  func rebuildOnChange()
}

@MainActor
internal protocol AnyStateStorage: AnyObject {
  var valueType: ObjectIdentifier { get }
  func detach()
}

@MainActor
internal final class StateStorage<Value>: AnyStateStorage, Observable, SceneState {
  var value: Value
  private weak var ownerNode: Node?
  private weak var ownerGraph: ViewGraph?
  /// The root views of the windows of the `App` or `Scene` that owns the value; `nil` where a node owns it.
  private let windowRoots: ObservationRegistrar?

  var valueType: ObjectIdentifier { ObjectIdentifier(Value.self) }

  init(initialValue: Value, ownerNode: Node, ownerGraph: ViewGraph) {
    self.value = initialValue
    self.ownerNode = ownerNode
    self.ownerGraph = ownerGraph
    self.windowRoots = nil
  }

  /// The storage of an `App`'s or a `Scene`'s `@State`.
  init(sceneValue: Value) {
    self.value = sceneValue
    self.windowRoots = ObservationRegistrar()
  }

  func rebuildOnChange() {
    windowRoots?.access(self, keyPath: \.value)
  }

  func set(_ newValue: Value) {
    if let windowRoots {
      windowRoots.withMutation(of: self, keyPath: \.value) { value = newValue }
      return
    }
    value = newValue
    if let ownerNode, let ownerGraph {
      ownerGraph.markDirty(ownerNode)
    }
  }

  func detach() {
    ownerNode = nil
    ownerGraph = nil
  }
}

@MainActor
private final class StateBox<Value> {
  let makeInitialValue: @MainActor () -> Value
  var storage: StateStorage<Value>?

  init(initialValue: Value) {
    self.makeInitialValue = { initialValue }
  }
}

/// A property wrapper that stores persistent mutable state owned by a `ViewGraph` node.
///
/// Each `@State` property is connected to its node's persistent storage on mount by structural
/// identity (view type and slot index). Reading, mutating, or projecting `@State` before its
/// enclosing view is mounted in a `ViewGraph` traps immediately so unmounted mutations are never
/// silently dropped.
@MainActor
@propertyWrapper
public struct State<Value>: GraphBindableProperty, SceneBindableProperty {
  private let box: StateBox<Value>

  public init(wrappedValue value: Value) {
    self.box = StateBox(initialValue: value)
  }

  public init(initialValue value: Value) {
    self.box = StateBox(initialValue: value)
  }

  public init() where Value: ExpressibleByNilLiteral {
    self.box = StateBox(initialValue: nil)
  }

  public var wrappedValue: Value {
    get {
      guard let storage = box.storage else {
        fatalError(
          "PortableSwiftUI: @State<\(Value.self)> wrappedValue was read before its view was mounted in a ViewGraph, or its App or Scene was launched. Read an App's in its body, not its init; mount a view via ViewGraph.addSurface(_:) and access @State only inside body, lifecycle callbacks, or bindings created from a mounted view."
        )
      }
      return storage.value
    }
    nonmutating set {
      guard let storage = box.storage else {
        fatalError(
          "PortableSwiftUI: @State<\(Value.self)> wrappedValue was mutated before its view was mounted in a ViewGraph, or its App or Scene was launched. Mount a view via ViewGraph.addSurface(_:) and mutate @State only from a mounted view or its bindings."
        )
      }
      storage.set(newValue)
    }
  }

  public var projectedValue: Binding<Value> {
    guard let storage = box.storage else {
      fatalError(
        "PortableSwiftUI: @State<\(Value.self)> projectedValue ($) was accessed before its view was mounted in a ViewGraph, or its App or Scene was launched. Mount a view via ViewGraph.addSurface(_:) before creating bindings."
      )
    }
    return Binding(
      get: { storage.value },
      set: { storage.set($0) }
    )
  }

  internal func bind(to node: Node, in graph: ViewGraph, slotIndex: inout Int) {
    let index = slotIndex
    slotIndex += 1
    let storage: StateStorage<Value> = node.stateStorage(
      at: index,
      in: graph,
      initialValue: box.makeInitialValue)
    box.storage = storage
  }

  internal func bindToScene() -> any SceneState {
    if let storage = box.storage { return storage }
    let storage = StateStorage(sceneValue: box.makeInitialValue())
    box.storage = storage
    return storage
  }
}

/// A two-way main-actor projection to a value owned elsewhere, such as a `@State` slot or an `@Observable` property.
@MainActor
@dynamicMemberLookup
@propertyWrapper
public struct Binding<Value> {
  private let getter: @MainActor () -> Value
  private let setter: @MainActor (Value) -> Void

  public init(
    get: @escaping @MainActor () -> Value,
    set: @escaping @MainActor (Value) -> Void
  ) {
    self.getter = get
    self.setter = set
  }

  public var wrappedValue: Value {
    get { getter() }
    nonmutating set { setter(newValue) }
  }

  public var projectedValue: Binding<Value> { self }

  /// What lets a closure name its binding by `$value in`, as the content of a `WindowGroup` of a value does. Swift
  /// 6.4 infers no actor for the body of such a closure, so one that builds views says `{ @MainActor $value in }`.
  /// Swift finds it in the type's own declaration alone, not in an extension.
  public init(projectedValue: Binding<Value>) {
    self = projectedValue
  }

  public static func constant(_ value: Value) -> Binding<Value> {
    Binding(get: { value }, set: { _ in })
  }

  public subscript<Subject>(
    dynamicMember keyPath: WritableKeyPath<Value, Subject>
  ) -> Binding<Subject> {
    let getter = self.getter
    let setter = self.setter
    return Binding<Subject>(
      get: { getter()[keyPath: keyPath] },
      set: { newValue in
        var current = getter()
        current[keyPath: keyPath] = newValue
        setter(current)
      }
    )
  }
}

/// A property wrapper that creates two-way `Binding` projections to mutable properties of an `@Observable` object.
@MainActor
@dynamicMemberLookup
@propertyWrapper
public struct Bindable<Value: AnyObject & Observable> {
  public var wrappedValue: Value

  public init(wrappedValue: Value) {
    self.wrappedValue = wrappedValue
  }

  public init(_ wrappedValue: Value) {
    self.wrappedValue = wrappedValue
  }

  public var projectedValue: Bindable<Value> { self }

  public subscript<Subject>(
    dynamicMember keyPath: ReferenceWritableKeyPath<Value, Subject>
  ) -> Binding<Subject> {
    let target = wrappedValue
    return Binding<Subject>(
      get: { target[keyPath: keyPath] },
      set: { target[keyPath: keyPath] = $0 }
    )
  }
}
