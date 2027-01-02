/// A view that is kept mounted while it is not shown, as the root page of a navigation stack under a pushed page is.
package struct HiddenMountedView<Content: View>: View {
  var content: Content
  var isHidden: @MainActor () -> Bool

  package var body: Never { fatalError("HiddenMountedView has no body") }
}

extension View {
  /// While `hidden`, which is asked each time the modifier is reconciled, once the views inside it have been, and is
  /// observed, so that a change of a model it reads reconciles the modifier again, the view stays mounted, so that its `@State`, bindings, observations, tasks and `onChange` go on,
  /// and is otherwise not there: it takes no space, draws nothing, is not under the pointer, has no focus and no place
  /// in the accessibility tree, and what it presents is not shown. The text input inside it that holds focus as it is
  /// hidden is told by `handleTextInputEnded()`. It is not told that it disappears or appears.
  package func hiddenMounted(
    _ hidden: @autoclosure @escaping @MainActor () -> Bool
  ) -> HiddenMountedView<Self> {
    HiddenMountedView(content: self, isHidden: hidden)
  }
}

extension HiddenMountedView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.reconcileOnlyChild(content, of: node, environment: environment)
    let hidden = graph.evaluateObserved(for: node, isHidden)
    if hidden && !node.isHiddenMounted {
      graph.releaseFocus(under: node)
    }
    node.isHiddenMounted = hidden
  }
}
