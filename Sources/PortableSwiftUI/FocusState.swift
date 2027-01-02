/// A property wrapper that reads and writes which view of its surface holds the keyboard focus, as the `.focused`
/// modifiers bind views to it. A `Bool` is `true` while focus is inside a view bound to it; an optional holds the value
/// of the innermost view bound to it that focus is inside, and `nil` where there is none.
///
/// A write takes effect at the next layout, once the views are built: focus moves to the first enabled focusable
/// control inside the first view on screen bound to the value, and `false` or `nil` takes focus away from the views
/// bound to the property. Where no such control is on screen, the property goes back to what focus says.
@MainActor
@propertyWrapper
public struct FocusState<Value: Hashable>: GraphBindableProperty {
  /// A projection of a `FocusState`, which the `.focused` modifiers take.
  @MainActor
  @propertyWrapper
  public struct Binding {
    let storage: StateStorage<Value>
    let cleared: Value
    weak var graph: ViewGraph?
    let surfaceID: SurfaceID

    public var wrappedValue: Value {
      get { storage.value }
      nonmutating set {
        if storage.value != newValue { storage.set(newValue) }
        graph?.requestFocus(
          FocusRequest(
            storageID: ObjectIdentifier(storage),
            isCleared: { [storage, cleared] in storage.value == cleared },
            revert: { [storage, cleared] in
              if storage.value != cleared { storage.set(cleared) }
            }),
          surface: surfaceID)
      }
    }

    public var projectedValue: Binding { self }
  }

  private final class Box {
    var binding: Binding?
  }

  private let cleared: Value
  private let box = Box()

  public init() where Value == Bool {
    self.cleared = false
  }

  public init<Wrapped: Hashable>() where Value == Wrapped? {
    self.cleared = nil
  }

  public var wrappedValue: Value {
    get { projectedValue.wrappedValue }
    nonmutating set { projectedValue.wrappedValue = newValue }
  }

  public var projectedValue: FocusState<Value>.Binding {
    guard let binding = box.binding else {
      fatalError(
        "PortableSwiftUI: @FocusState<\(Value.self)> was accessed before its view was mounted in a ViewGraph. Access it only inside body, lifecycle callbacks, or bindings created from a mounted view."
      )
    }
    return binding
  }

  internal func bind(to node: Node, in graph: ViewGraph, slotIndex: inout Int) {
    let index = slotIndex
    slotIndex += 1
    let cleared = cleared
    box.binding = Binding(
      storage: node.stateStorage(at: index, in: graph, initialValue: { cleared }),
      cleared: cleared,
      graph: graph,
      surfaceID: node.surfaceID)
  }
}

/// A write of a `FocusState` that the next layout is to move focus by.
@MainActor
internal struct FocusRequest {
  let storageID: ObjectIdentifier
  /// Whether the property holds `false` or `nil`.
  let isCleared: @MainActor () -> Bool
  /// Writes `false` or `nil`, as a write that no control on screen can take comes to.
  let revert: @MainActor () -> Void
}

/// What a `.focused` modifier binds the view inside it to.
@MainActor
internal struct FocusBindingSpec {
  let storageID: ObjectIdentifier
  /// Whether the property holds the value of this view.
  let matches: @MainActor () -> Bool
  /// Writes the value of this view into the property, as focus inside the view does.
  let select: @MainActor () -> Void
  /// Writes `false` or `nil` into the property, as focus leaving the views bound to it does.
  let deselect: @MainActor () -> Void
}

private struct FocusedBindingView<Content: View, Value: Hashable>: View, GraphReconcilable,
  ContentWrappingView
{
  var content: Content
  var binding: FocusState<Value>.Binding
  var value: Value

  var body: Never {
    fatalError("PortableSwiftUI: .focused is a primitive view and has no body.")
  }

  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let storage = binding.storage
    let cleared = binding.cleared
    let value = value
    node.focusBinding = FocusBindingSpec(
      storageID: ObjectIdentifier(storage),
      matches: { storage.value == value },
      select: { if storage.value != value { storage.set(value) } },
      deselect: { if storage.value != cleared { storage.set(cleared) } })
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  /// Makes `condition` `true` while focus is inside this view, and moves focus into it when `condition` is set.
  public func focused(_ condition: FocusState<Bool>.Binding) -> some View {
    FocusedBindingView(content: self, binding: condition, value: true)
  }

  /// Makes `binding` hold `value` while focus is inside this view, and moves focus into it when `binding` is set to it.
  public func focused<Value: Hashable>(
    _ binding: FocusState<Value?>.Binding, equals value: Value
  ) -> some View {
    FocusedBindingView(content: self, binding: binding, value: value)
  }
}

// MARK: - Keeping focus and properties in step

extension ViewGraph {
  /// Records a write of a `FocusState` for the next layout of `surface`, which takes the place of an earlier one of the
  /// same property.
  internal func requestFocus(_ request: FocusRequest, surface id: SurfaceID) {
    guard let entry = surfaces[id] else { return }
    entry.focusRequests.removeAll { $0.storageID == request.storageID }
    entry.focusRequests.append(request)
    entry.needsLayout = true
    wakeHost()
  }

  /// What the user, or `focusNode` and `clearFocus`, made of focus: it stands over writes not yet applied, and the
  /// `FocusState` properties and focused values follow it at once.
  internal func focusDidChange(in entry: SurfaceEntry) {
    entry.focusRequests.removeAll()
    syncFocusStates(in: entry)
    entry.focusedValuesStore.openRound()
    publishFocusedValues(in: entry)
  }

  /// Brings focus, the `FocusState` properties and the focused values in step with the tree as just laid out. Returns
  /// whether that calls for another pass: a view is to be rebuilt, or a write waits for one to be.
  internal func settleFocus(in entry: SurfaceEntry, mayRebuild: Bool) -> Bool {
    if !entry.focusRequests.isEmpty {
      // The view a write names may be in a change no update has built yet.
      if mayRebuild, !dirtyNodeIDs.isEmpty { return true }
      let requests = entry.focusRequests
      entry.focusRequests = []
      for request in requests { apply(request, in: entry) }
    }
    let dirtyBefore = dirtyNodeIDs.count
    syncFocusStates(in: entry)
    publishFocusedValues(in: entry)
    takeObservedChanges()
    return dirtyNodeIDs.count > dirtyBefore
  }

  /// The node of the focused primitive and those around it, innermost first, up to the root of the surface or of the
  /// content of the topmost presentation; empty where nothing there has focus.
  internal func focusedScopeChain(in entry: SurfaceEntry) -> [Node] {
    guard let root = entry.rootNode, let focused = entry.focusManager.focusedID else { return [] }
    let scope = activePresentations(in: root).last?.content ?? root
    var chain: [Node] = []
    var next = findNode(withPrimitiveID: focused, in: scope)
    while let node = next {
      chain.append(node)
      if node === scope { break }
      next = node.parent
    }
    return chain
  }

  private func apply(_ request: FocusRequest, in entry: SurfaceEntry) {
    guard let root = entry.rootNode else { return }
    let bound = focusedScopeChain(in: entry).compactMap(\.focusBinding)
      .filter { $0.storageID == request.storageID }
    let previous = entry.focusManager.focusedID
    if request.isCleared() {
      guard !bound.isEmpty else { return }
      entry.focusManager.clearFocus()
    } else {
      guard !bound.contains(where: { $0.matches() }) else { return }
      let scope = activePresentations(in: root).last?.content ?? root
      guard let target = focusTarget(of: request.storageID, in: scope) else {
        // The bound views on screen are written by what focus says of them; this is for a property with none.
        request.revert()
        return
      }
      entry.focusManager.focus(primitiveInteractionID(for: target))
    }
    if previous != entry.focusManager.focusedID {
      notifyTextInputFocusEnded(for: previous, in: entry)
      wakeHost()
    }
  }

  /// The first control that can take focus inside the first view at or under `node` that holds the value of
  /// `storageID`.
  private func focusTarget(of storageID: ObjectIdentifier, in node: Node) -> Node? {
    if let spec = node.focusBinding, spec.storageID == storageID, spec.matches(),
      let target = firstFocusable(in: node)
    {
      return target
    }
    for child in node.shownChildren {
      if let found = focusTarget(of: storageID, in: child) { return found }
    }
    return nil
  }

  private func firstFocusable(in node: Node) -> Node? {
    if node.primitiveSpec?.isFocusable == true, node.lastEnvironment.isEnabled { return node }
    for child in node.shownChildren {
      if let found = firstFocusable(in: child) { return found }
    }
    return nil
  }

  /// Writes into each `FocusState` bound on screen what focus says of it, and into one whose bound view that had focus
  /// is gone or hidden that it has none.
  private func syncFocusStates(in entry: SurfaceEntry) {
    // A write not yet applied is not to be undone by the focus it is about to move.
    guard entry.focusRequests.isEmpty, let root = entry.rootNode else { return }
    var selected: [ObjectIdentifier: FocusBindingSpec] = [:]
    for spec in focusedScopeChain(in: entry).compactMap(\.focusBinding)
    where selected[spec.storageID] == nil {
      selected[spec.storageID] = spec
    }
    var others = entry.selectedFocusBindings
    collectFocusBindings(from: root, into: &others)
    for (storageID, spec) in others where selected[storageID] == nil {
      spec.deselect()
    }
    for spec in selected.values { spec.select() }
    entry.selectedFocusBindings = selected
  }

  private func collectFocusBindings(
    from node: Node, into bindings: inout [ObjectIdentifier: FocusBindingSpec]
  ) {
    guard !node.isHiddenMounted else { return }
    if let spec = node.focusBinding { bindings[spec.storageID] = spec }
    for child in node.shownChildren {
      collectFocusBindings(from: child, into: &bindings)
    }
    if let presented = node.presentedChild {
      collectFocusBindings(from: presented, into: &bindings)
    }
  }
}
