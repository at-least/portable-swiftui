/// What a change of state carries to the views it updates: the animation their animatable values move with.
///
/// A change takes the transaction in force where it is made, `Transaction.current`, and the next reconcile of the views
/// it reaches runs under that one, each `.transaction(_:)` and `.animation(_:value:)` on the way changing it for its
/// own subtree.
public struct Transaction: Hashable, Sendable {
  /// The animation a changed value moves to its target with, or `nil` for it to be there at once.
  public var animation: Animation?

  /// Whether every changed value is at its target at once, whatever `animation` is, an `.animation(_:value:)` or a
  /// `withAnimation(_:_:)` inside included.
  public var disablesAnimations = false

  public init(animation: Animation? = nil) {
    self.animation = animation
  }

  /// The transaction in force: the innermost `withTransaction(_:_:)` or `withAnimation(_:_:)` running, or the one a
  /// view is being reconciled under, or an empty one.
  @MainActor public private(set) static var current = Transaction()

  /// The animation a value changed under the transaction moves with, or `nil` where it is at its target at once.
  var effectiveAnimation: Animation? { disablesAnimations ? nil : animation }

  /// Whether the transaction says anything that one made with nothing does not.
  var isEmpty: Bool { animation == nil && !disablesAnimations }

  /// Runs `body` with `transaction` in force, and puts the one before it back when `body` returns or throws.
  @MainActor
  static func run<Result>(
    _ transaction: Transaction, _ body: () throws -> Result
  ) rethrows -> Result {
    let previous = current
    current = transaction
    defer { current = previous }
    return try body()
  }
}

/// The graphs that are alive. Observation tells a graph on any thread that a model is about to change, and not under
/// which transaction, so `withTransaction(_:_:)` has each graph take in what has changed while that one is in force.
/// Nothing is evaluated here: a view is evaluated by the update of its own graph alone, under the transaction its node
/// keeps, after everything it reads is as the change left it.
@MainActor
internal enum LiveGraphs {
  private struct Reference {
    weak var graph: ViewGraph?
  }

  private static var references: [Reference] = []

  /// Adds `graph`, and drops the graphs that are gone, so there are never more than were alive at once.
  static func add(_ graph: ViewGraph) {
    references.removeAll { $0.graph == nil }
    references.append(Reference(graph: graph))
  }

  /// Gives every change of a model made since the last call the transaction in force.
  static func takeObservedChanges() {
    for reference in references { reference.graph?.takeObservedChanges() }
  }
}

/// Runs `body`, and has each change of state it makes carry `transaction`. The transaction before it is in force again
/// when `body` returns or throws.
///
/// Observation tells of the first change of a model a view read and of none after it until the view is evaluated again,
/// so of two changes of one model before an update, the first is what the view's node is told of: a change of `@State`
/// carries its transaction always, as `markDirty` keeps the latest for the node, and a second change of a model inside
/// this one, after one outside it, carries none.
@MainActor
public func withTransaction<Result>(
  _ transaction: Transaction, _ body: () throws -> Result
) rethrows -> Result {
  // What changed before belongs to the transaction around this one.
  LiveGraphs.takeObservedChanges()
  return try Transaction.run(transaction) {
    defer { LiveGraphs.takeObservedChanges() }
    return try body()
  }
}

/// Runs `body`, and has the values that the state it changes moves go to their targets with `animation`; `nil` moves them
/// at once. An outer transaction that disables animations stays in force.
@MainActor
public func withAnimation<Result>(
  _ animation: Animation? = .default, _ body: () throws -> Result
) rethrows -> Result {
  var transaction = Transaction.current
  transaction.animation = animation
  return try withTransaction(transaction, body)
}
