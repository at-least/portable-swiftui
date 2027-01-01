// MARK: - Visual transforms

/// Draws `content` moved by `(x, y)` points, and laid out as if it were not.
@MainActor
public struct OffsetView<Content: View>: View {
  public var content: Content
  public var x: Double
  public var y: Double

  public init(content: Content, x: Double, y: Double) {
    self.content = content
    self.x = x
    self.y = y
  }

  public var body: Never {
    fatalError("PortableSwiftUI: OffsetView is a primitive view and has no body.")
  }
}

extension OffsetView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.setAnimatedValue(.offsetX, to: x, of: node)
    graph.setAnimatedValue(.offsetY, to: y, of: node)
    node.paintSpec = .offset
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// Draws `content` scaled by `x` and `y` around `anchor`, and laid out as if it were not.
@MainActor
public struct ScaleEffectView<Content: View>: View {
  public var content: Content
  public var x: Double
  public var y: Double
  public var anchor: UnitPoint

  public init(content: Content, x: Double, y: Double, anchor: UnitPoint) {
    self.content = content
    self.x = x
    self.y = y
    self.anchor = anchor
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ScaleEffectView is a primitive view and has no body.")
  }
}

extension ScaleEffectView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.setAnimatedValue(.scaleX, to: x, of: node)
    graph.setAnimatedValue(.scaleY, to: y, of: node)
    node.paintSpec = .scale(anchor: anchor)
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

// MARK: - Transactions

/// Updates `content` under the transaction around it with its animation replaced by `animation`, in each update that
/// changes `value`, and under the one around it as it is in every other.
@MainActor
public struct AnimationView<Content: View, Value: Equatable>: View {
  public var content: Content
  public var animation: Animation?
  public var value: Value

  public init(content: Content, animation: Animation?, value: Value) {
    self.content = content
    self.animation = animation
    self.value = value
  }

  public var body: Never {
    fatalError("PortableSwiftUI: AnimationView is a primitive view and has no body.")
  }
}

extension AnimationView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let previous = lastValue(node.lastAnimationValue, as: Value.self)
    let hasChanged = previous.map { $0 != value } ?? false
    node.lastAnimationValue = value
    guard hasChanged else {
      graph.reconcileOnlyChild(content, of: node, environment: environment)
      return
    }
    let animation = animation
    let transform: (inout Transaction) -> Void = { $0.animation = animation }
    graph.beginValueAnimation(of: node, transform: transform)
    graph.reconcileOnlyChild(
      content, of: node, environment: environment, transformingTransaction: transform)
  }
}

/// Updates `content` under the transaction around it as `transform` changes it.
@MainActor
public struct TransactionView<Content: View>: View {
  public var content: Content
  public var transform: (inout Transaction) -> Void

  public init(content: Content, transform: @escaping (inout Transaction) -> Void) {
    self.content = content
    self.transform = transform
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TransactionView is a primitive view and has no body.")
  }
}

extension TransactionView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.transactionTransform = transform
    graph.reconcileOnlyChild(
      content, of: node, environment: environment, transformingTransaction: transform)
  }
}

extension ViewGraph {
  /// Reconciles `content` as the one child of `node`.
  internal func reconcileOnlyChild<Content: View>(
    _ content: Content, of node: Node, environment: EnvironmentValues
  ) {
    var activeKeys: [ChildSlotKey] = []
    reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    finalizeChildren(of: node, activeKeys: activeKeys)
  }

  /// Reconciles `content` as the one child of `node` under the transaction in force as `transform` changes it.
  fileprivate func reconcileOnlyChild<Content: View>(
    _ content: Content, of node: Node, environment: EnvironmentValues,
    transformingTransaction transform: @escaping (inout Transaction) -> Void
  ) {
    var transaction = Transaction.current
    transform(&transaction)
    Transaction.run(transaction) {
      reconcileOnlyChild(content, of: node, environment: environment)
    }
  }
}

// MARK: - Modifiers

extension View {
  /// Draws this view moved by `x` and `y` points, where it is also pressed and read by assistive technology. Its
  /// layout, and that of the views around it, stays as without it.
  public func offset(x: Double = 0, y: Double = 0) -> OffsetView<Self> {
    OffsetView(content: self, x: x, y: y)
  }

  /// Draws this view moved by the width and the height of `offset`, as `offset(x:y:)` does.
  public func offset(_ offset: Size) -> OffsetView<Self> {
    self.offset(x: offset.width, y: offset.height)
  }

  /// Draws this view `scale` times as large around `anchor`, as `scaleEffect(x:y:anchor:)` does.
  public func scaleEffect(_ scale: Double, anchor: UnitPoint = .center) -> ScaleEffectView<Self> {
    scaleEffect(x: scale, y: scale, anchor: anchor)
  }

  /// Draws this view `x` times as wide and `y` times as tall around `anchor`, a point of its frame, where it is also
  /// pressed and read by assistive technology. Its layout, and that of the views around it, stays as without it. A view
  /// scaled by 0 draws nothing.
  public func scaleEffect(
    x: Double = 1.0, y: Double = 1.0, anchor: UnitPoint = .center
  ) -> ScaleEffectView<Self> {
    ScaleEffectView(content: self, x: x, y: y, anchor: anchor)
  }

  /// Moves the opacity, offset, scale and `animatableData` set inside this view to their targets, and runs the
  /// transitions of the views that come and go in it, with `animation` in each update that changes `value`, whatever
  /// animation the change of state carries; `nil` has them there at once. An update that leaves `value` as it was is
  /// none of its concern, and neither is the one that mounts the view.
  public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
    AnimationView(content: self, animation: animation, value: value)
  }

  /// Changes the transaction that the views inside this one are updated under, in each of their updates.
  public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some View {
    TransactionView(content: self, transform: transform)
  }
}
