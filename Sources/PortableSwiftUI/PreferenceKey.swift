/// A value the views of a subtree set and a view around them reads.
public protocol PreferenceKey {
  associatedtype Value
  /// The value where no view inside sets one.
  static var defaultValue: Value { get }
  /// Joins `value`, of the views before, with the one of the next view that sets one.
  static func reduce(value: inout Value, nextValue: () -> Value)
}

/// A view that sets a preference.
@MainActor
public struct PreferenceView<Content: View, Key: PreferenceKey>: View {
  public var content: Content
  public var value: Key.Value

  public var body: Never {
    fatalError("PortableSwiftUI: PreferenceView is reconciled directly by ViewGraph.")
  }
}

extension PreferenceView: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.preferenceWrite = (ObjectIdentifier(Key.self), value)
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// A view that tells its action each new value of a preference of the views inside it.
@MainActor
public struct PreferenceChangeView<Content: View, Key: PreferenceKey>: View
where Key.Value: Equatable {
  public var content: Content
  public var action: @MainActor (Key.Value) -> Void

  public var body: Never {
    fatalError("PortableSwiftUI: PreferenceChangeView is reconciled directly by ViewGraph.")
  }
}

extension PreferenceChangeView: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let action = action
    node.layoutObserver = .preference { node in
      let value = preferenceValue(of: Key.self, under: node) ?? Key.defaultValue
      if let previous = lastValue(node.observedValue, as: Key.Value.self), !(previous != value) {
        return nil
      }
      node.observedValue = value
      return { action(value) }
    }
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// The value of `Key` at `node`: what the node's view sets, else what the views under it set, reduced in their order;
/// `nil` where none sets one. What a node presents is not under it.
@MainActor
private func preferenceValue<Key: PreferenceKey>(of key: Key.Type, under node: Node) -> Key.Value? {
  if let write = node.preferenceWrite, write.key == ObjectIdentifier(Key.self) {
    guard let value = write.value as? Key.Value else {
      fatalError(
        "PortableSwiftUI: preference \(Key.self) holds a \(type(of: write.value)), not its Value \(Key.Value.self)."
      )
    }
    return value
  }
  var result: Key.Value?
  for child in node.shownChildren {
    guard let next = preferenceValue(of: key, under: child) else { continue }
    if var reduced = result {
      Key.reduce(value: &reduced) { next }
      result = reduced
    } else {
      result = next
    }
  }
  return result
}

extension View {
  /// Sets the preference `key` of this view to `value`, in place of what the views inside it set.
  public func preference<Key: PreferenceKey>(
    key: Key.Type = Key.self, value: Key.Value
  ) -> PreferenceView<Self, Key> {
    PreferenceView(content: self, value: value)
  }

  /// Runs `action` with the value of the preference `key` of this view at its first layout and after each layout that
  /// changes it.
  public func onPreferenceChange<Key: PreferenceKey>(
    _ key: Key.Type = Key.self,
    perform action: @escaping @MainActor (Key.Value) -> Void
  ) -> PreferenceChangeView<Self, Key> where Key.Value: Equatable {
    PreferenceChangeView(content: self, action: action)
  }
}
