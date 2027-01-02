/// A view that holds a view of any type, for a view whose type changes from one update to the next: the content a
/// `Picker`, a `Menu` or a `TabView` reads by value, a branch of an `if` kept in a property, or a view returned by a
/// function that picks among several types. It lays the view it holds out as that view is laid out, draws nothing of its
/// own, and is nothing to assistive technology.
///
/// The view it holds keeps its `@State`, and all else mounted under it, across the updates that hold a view of the same
/// type, and loses it where an update holds a view of another type: the old view's `onDisappear` runs, and the new
/// one's `onAppear`. `taggedOptions()` and `optionTitle()` read through it.
@MainActor
public struct AnyView: View {
  /// The view held, of the type it had where the `AnyView` was made.
  package var content: any View

  /// Holds `view`.
  public init<V: View>(_ view: V) {
    content = view
  }

  /// Holds `view`, its type left out of the `AnyView`'s own.
  public init<V: View>(erasing view: V) {
    content = view
  }

  public var body: Never {
    fatalError("PortableSwiftUI: AnyView is reconciled directly by ViewGraph.")
  }
}

extension AnyView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension AnyView: AnyContentWrappingView {}
