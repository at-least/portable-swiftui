/// How a view comes and goes where an update under an animation inserts it or takes it away.
///
/// A transition is what the view looks like while it is not there: the insertion moves it from there to how it is, and
/// the removal from how it is to there.
public struct AnyTransition: Sendable {
  /// What the view is moved by as it comes, and as it goes, the one nearest the view first.
  internal var insertion: [TransitionEffect]
  internal var removal: [TransitionEffect]

  private init(_ change: TransitionEffect.Change) {
    insertion = [TransitionEffect(change: change)]
    removal = insertion
  }

  private init(insertion: [TransitionEffect], removal: [TransitionEffect]) {
    self.insertion = insertion
    self.removal = removal
  }

  /// The view is there at once and gone at once.
  public static let identity = AnyTransition(insertion: [], removal: [])

  /// The view fades in and out.
  public static let opacity = AnyTransition(.opacity)

  /// The view grows from nothing at its center, and shrinks to it.
  public static let scale = scale(scale: 0)

  /// The view grows from `scale` times its size around `anchor`, a point of its frame, and shrinks to it.
  public static func scale(scale: Double, anchor: UnitPoint = .center) -> AnyTransition {
    AnyTransition(.scale(scale, anchor: anchor))
  }

  /// The view comes from past `edge` of its own frame and leaves over it, moving by its own width or height.
  public static func move(edge: Edge) -> AnyTransition {
    AnyTransition(.move(edge))
  }

  /// The view comes from `x` and `y` points away, and leaves to there.
  public static func offset(x: Double = 0, y: Double = 0) -> AnyTransition {
    AnyTransition(.offset(x: x, y: y))
  }

  /// The view comes from the width and the height of `offset` away, and leaves to there.
  public static func offset(_ offset: Size) -> AnyTransition {
    .offset(x: offset.width, y: offset.height)
  }

  /// This transition and `other` at once, `other` around this one.
  public func combined(with other: AnyTransition) -> AnyTransition {
    AnyTransition(
      insertion: insertion + other.insertion, removal: removal + other.removal)
  }

  /// A transition by which the view comes as by `insertion` and goes as by `removal`.
  public static func asymmetric(
    insertion: AnyTransition, removal: AnyTransition
  ) -> AnyTransition {
    AnyTransition(insertion: insertion.insertion, removal: removal.removal)
  }

  /// This transition run with `animation`, whatever animation the update carries, one without any included; `nil` has
  /// it over at once. A part of the transition that was given an animation of its own before keeps it, and a
  /// transaction that disables animations disables this one.
  public func animation(_ animation: Animation?) -> AnyTransition {
    func timed(_ effects: [TransitionEffect]) -> [TransitionEffect] {
      effects.map { effect in
        guard case .ofTransaction = effect.timing else { return effect }
        return TransitionEffect(change: effect.change, timing: .own(animation))
      }
    }
    return AnyTransition(insertion: timed(insertion), removal: timed(removal))
  }
}

/// One thing a transition does to a view, by an amount from 0, where the view is as it is, to 1, where it is not there.
internal struct TransitionEffect: Hashable, Sendable {
  enum Change: Hashable, Sendable {
    case opacity
    case scale(Double, anchor: UnitPoint)
    case move(Edge)
    case offset(x: Double, y: Double)
  }

  enum Timing: Hashable, Sendable {
    case ofTransaction
    case own(Animation?)
  }

  var change: Change
  var timing = Timing.ofTransaction

  /// The animation the effect runs with in an update under `transaction`, or `nil` where it is over at once: where
  /// there is none, and where a number that is not finite leaves nothing between the two ends.
  func animation(in transaction: Transaction) -> Animation? {
    guard isFinite, !transaction.disablesAnimations else { return nil }
    switch timing {
    case .ofTransaction: return transaction.animation
    case .own(let animation): return animation
    }
  }

  private var isFinite: Bool {
    switch change {
    case .opacity, .move: true
    case .scale(let scale, let anchor): scale.isFinite && anchor.x.isFinite && anchor.y.isFinite
    case .offset(let x, let y): x.isFinite && y.isFinite
    }
  }
}

/// An effect at work on a node: its amount moves to 0 as the view comes and to 1 as it goes.
internal struct RunningTransitionEffect {
  var effect: TransitionEffect
  var amount: AnimatedValue

  var isLeaving: Bool { amount.target == 1 }
}

/// A child taken out of its parent that is still drawn, until its transition is over.
internal struct ExitingNode {
  let key: ChildSlotKey
  let node: Node
  /// The `.transition` nodes at or under `node` that it stays for.
  let leaving: [Node]
}

// MARK: - The modifier

/// Draws `content` as `transition` has it while it is inserted or taken away, and as it is in between.
@MainActor
public struct TransitionView<Content: View>: View {
  public var content: Content
  public var transition: AnyTransition

  public init(content: Content, transition: AnyTransition) {
    self.content = content
    self.transition = transition
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TransitionView is a primitive view and has no body.")
  }
}

extension TransitionView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.transition = transition
    node.paintSpec = .transition
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  /// Has this view come and go as `t` says where an `if`, a `ForEach` or an `.id(_:)` inserts it or takes it away in an
  /// update under an animation, or where `t` has an animation of its own.
  ///
  /// The modifier counts where it is the view inserted, or is inside it with nothing but groups, bodies and modifiers
  /// that lay nothing out between: one inside a stack, or inside a `.padding` or a `.frame`, comes and goes with that
  /// as it is, so write it after those. A view that is there when its surface is first shown and a row of a
  /// `VirtualizedList`, which scrolling too mounts and unmounts, run no transition.
  ///
  /// The views around one that is going are laid out as if it were gone. It is drawn in the frame it last had, behind
  /// what else the view holding it draws, so where an `if` had it, at that `if`'s place among the views around it,
  /// whatever `@State` or model of it changes and however a `ScrollView` around it is scrolled, and is neither
  /// pressed, focused nor read by assistive technology. What it presents is taken down at once. `onDisappear` runs,
  /// and its tasks are cancelled, once it is no longer drawn. Inserted again before that, it comes back from where it
  /// is, with its `@State`.
  public func transition(_ t: AnyTransition) -> some View {
    TransitionView(content: self, transition: t)
  }
}

extension IDView {
  /// As `transition(_:)` of every view: a new `id` takes the old view away and inserts the new one, each with `t`.
  public func transition(_ t: AnyTransition) -> some View {
    IDView<TransitionView<Content>, ID>(
      content: TransitionView(content: content, transition: t), id: id)
  }
}

// MARK: - Coming and going

extension ViewGraph {
  /// The most children taken out of one parent that are drawn until their transitions are over. One more drops the
  /// oldest at once.
  public static let maxExitingNodesPerParent = 32

  /// Takes `child` out of `parent`: into its exiting nodes where a transition is to run, and else unmounts it.
  internal func removeChild(_ child: Node, at key: ChildSlotKey, of parent: Node) {
    var leaving: [Node] = []
    guard !parent.hasRows, let entry = surfaces[parent.surfaceID],
      startLeaving(child, under: Transaction.current, leaving: &leaving, in: entry)
    else {
      unmount(child)
      return
    }
    freeze(child)
    parent.exitingNodes.append(ExitingNode(key: key, node: child, leaving: leaving))
    entry.parentsOfExitingNodes[parent.id] = parent
    if parent.exitingNodes.count > Self.maxExitingNodesPerParent {
      unmount(parent.exitingNodes.removeFirst().node)
    }
  }

  /// Takes the newest exiting node of `parent` that was the child at `key` and of type `viewType` back, for it to be
  /// reconciled as the child there; `nil` where there is none.
  internal func takeExitingNode(
    at key: ChildSlotKey, viewType: ObjectIdentifier, of parent: Node
  ) -> Node? {
    guard
      let index = parent.exitingNodes.lastIndex(where: {
        $0.key == key && $0.node.viewType == viewType
      })
    else { return nil }
    let node = parent.exitingNodes.remove(at: index).node
    thaw(node)
    return node
  }

  /// Starts the insertion of `node`, a child of `parent` just mounted, or taken back, and reconciled. One mounted with
  /// its parent comes as part of that.
  internal func startArriving(_ node: Node, in parent: Node) {
    guard !parent.isMounting, !parent.hasRows, let entry = surfaces[node.surfaceID] else { return }
    startArriving(node, under: Transaction.current, in: entry)
  }

  private func startArriving(
    _ node: Node, under transaction: Transaction, in entry: SurfaceEntry
  ) {
    if let transition = node.transition {
      arrive(node, by: transition, under: transaction, in: entry)
      return
    }
    guard node.standsAside else { return }
    var transaction = transaction
    node.transactionTransform?(&transaction)
    for child in node.children { startArriving(child, under: transaction, in: entry) }
  }

  private func arrive(
    _ node: Node, by transition: AnyTransition, under transaction: Transaction,
    in entry: SurfaceEntry
  ) {
    guard !node.transitionEffects.isEmpty else {
      for effect in transition.insertion {
        guard let animation = effect.animation(in: transaction) else { continue }
        addEffect(effect, to: node, from: 1, to: 0, animation: animation, in: entry)
      }
      return
    }
    // Taken back while it was going: what moved it there moves it back.
    for index in node.transitionEffects.indices {
      let running = node.transitionEffects[index].effect
      let effect = transition.insertion.first { $0.change == running.change } ?? running
      retargetEffect(
        at: index, of: node, to: 0, animation: effect.animation(in: transaction), in: entry)
    }
  }

  /// Starts the removal of the `.transition` nodes that `node` comes and goes with, adds them to `leaving` and unmounts
  /// what is beside them. Returns whether there is one whose removal runs.
  private func startLeaving(
    _ node: Node, under transaction: Transaction, leaving: inout [Node], in entry: SurfaceEntry
  ) -> Bool {
    if let transition = node.transition {
      guard leave(node, by: transition, under: transaction, in: entry) else { return false }
      leaving.append(node)
      return true
    }
    guard node.standsAside else { return false }
    var transaction = transaction
    node.transactionTransform?(&transaction)
    let countBefore = leaving.count
    var staying: [ChildSlotKey] = []
    for key in node.childOrder {
      guard let child = node.childrenByKey[key] else { continue }
      if startLeaving(child, under: transaction, leaving: &leaving, in: entry) {
        staying.append(key)
      } else {
        node.childrenByKey[key] = nil
        unmount(child)
      }
    }
    node.childOrder = staying
    // The ones that were going already go on.
    if transaction.effectiveAnimation != nil {
      for exiting in node.exitingNodes { leaving += exiting.leaving }
    }
    return leaving[countBefore...].contains { isLeaving($0, in: entry) }
  }

  private func leave(
    _ node: Node, by transition: AnyTransition, under transaction: Transaction,
    in entry: SurfaceEntry
  ) -> Bool {
    // One that was never laid out was never on screen.
    guard node.frame.width != 0 || node.frame.height != 0 else { return false }
    let moves = transition.removal.map { ($0, $0.animation(in: transaction)) }
    guard moves.contains(where: { $0.1 != nil }) else { return false }

    // What is left of an insertion goes on to 0, or turns around where the removal does the same.
    node.transitionEffects.removeAll { !entry.isRunning($0.amount) }
    var ofInsertion = Array(node.transitionEffects.indices)
    for (effect, animation) in moves {
      if let found = ofInsertion.firstIndex(where: {
        node.transitionEffects[$0].effect.change == effect.change
      }) {
        let index = ofInsertion.remove(at: found)
        retargetEffect(at: index, of: node, to: 1, animation: animation, in: entry)
      } else {
        addEffect(effect, to: node, from: 0, to: 1, animation: animation, in: entry)
      }
    }
    return isLeaving(node, in: entry)
  }

  private func addEffect(
    _ effect: TransitionEffect, to node: Node, from: Double, to target: Double,
    animation: Animation?, in entry: SurfaceEntry
  ) {
    let trackID = AnimationTrackID("\(node.id.rawValue).transition\(node.nextTransitionTrack)")
    node.nextTransitionTrack += 1
    node.transitionEffects.append(
      RunningTransitionEffect(
        effect: effect, amount: AnimatedValue(target: target, trackID: trackID)))
    if let animation {
      startModifierTrack(trackID, from: from, to: target, animation: animation, in: entry)
    }
  }

  private func retargetEffect(
    at index: Int, of node: Node, to target: Double, animation: Animation?, in entry: SurfaceEntry
  ) {
    let amount = node.transitionEffects[index].amount
    let origin = entry.displayedValue(of: amount)
    node.transitionEffects[index].amount.target = target
    guard let trackID = amount.trackID else { return }
    if let animation {
      startModifierTrack(trackID, from: origin, to: target, animation: animation, in: entry)
    } else {
      entry.modifierTicker.cancel(id: trackID)
    }
  }

  /// Whether a removal still moves `node`.
  private func isLeaving(_ node: Node, in entry: SurfaceEntry) -> Bool {
    node.transitionEffects.contains { $0.isLeaving && entry.isRunning($0.amount) }
  }

  /// Unmounts each exiting node of `entry` whose transitions are over, one whose track the ticker dropped for want of
  /// room included.
  internal func unmountExitedNodes(in entry: SurfaceEntry) {
    // In the order they were mounted in, as `onDisappear` tells of it.
    let parents = entry.parentsOfExitingNodes.values.sorted { $0.id.rawValue < $1.id.rawValue }
    for parent in parents {
      let exited = parent.exitingNodes.filter { exiting in
        !exiting.leaving.contains { isLeaving($0, in: entry) }
      }
      if !exited.isEmpty {
        let ids = Set(exited.map(\.node.id))
        parent.exitingNodes.removeAll { ids.contains($0.node.id) }
        entry.needsLayout = true
      }
      if parent.exitingNodes.isEmpty { entry.parentsOfExitingNodes[parent.id] = nil }
      for exiting in exited { unmount(exiting.node) }
    }
  }

  /// Has `node` and what is under it stay as last drawn, whatever changes, and takes down what it presents.
  private func freeze(_ node: Node) {
    node.isFrozen = true
    forgetChanges(of: node)
    unmountPresented(of: node)
    for child in node.children { freeze(child) }
  }

  /// Has the reconcile about to come evaluate `node` and what is under it again, as no change reached them meanwhile.
  private func thaw(_ node: Node) {
    node.isFrozen = false
    node.needsRebuild = true
    node.hasOnlyMoved = false
    for child in node.children { thaw(child) }
  }

  // MARK: - Drawing

  /// What the transition of `node` does to its drawing now: the opacity, `nil` where none of its effects fades it, and
  /// where it is drawn. `nil` where the node has gone and waits for another to be unmounted with.
  internal func transitionLook(
    of node: Node, in entry: SurfaceEntry
  ) -> (opacity: Double?, transform: VisualTransform)? {
    let effects = node.transitionEffects
    if effects.contains(where: \.isLeaving), !isLeaving(node, in: entry) { return nil }

    var opacity: Double?
    var transform = VisualTransform.identity
    for running in effects {
      let amount = entry.displayedValue(of: running.amount)
      guard amount != 0 else { continue }
      switch running.effect.change {
      case .opacity:
        // A spring that bounces goes past both ends, where there is no opacity.
        opacity = (opacity ?? 1) * min(1, max(0, 1 - amount))
      case .scale(let scale, let anchor):
        // A spring that bounces goes past the end, where a scale that never mirrors the view would turn it over.
        let spring = 1 + (scale - 1) * amount
        let current = scale >= 0 ? max(0, spring) : spring
        transform = VisualTransform(
          scaleX: current, y: current, around: anchor.point(in: node.frame)
        ).containing(transform)
      case .move(let edge):
        let distance = edge.pointingOut(of: node.frame.size)
        transform = VisualTransform(offsetX: distance.x * amount, y: distance.y * amount)
          .containing(transform)
      case .offset(let x, let y):
        transform = VisualTransform(offsetX: x * amount, y: y * amount).containing(transform)
      }
    }
    return (opacity, transform)
  }
}

extension Edge {
  /// How far a view of `size` moves to be past this edge of where it was.
  fileprivate func pointingOut(of size: Size) -> Point {
    switch self {
    case .top: Point(x: 0, y: -size.height)
    case .leading: Point(x: -size.width, y: 0)
    case .bottom: Point(x: 0, y: size.height)
    case .trailing: Point(x: size.width, y: 0)
    }
  }
}

extension Node {
  /// Whether the node is neither laid out nor a control, so that what is under it comes and goes as the node does.
  fileprivate var standsAside: Bool {
    if case .transparent = layoutSpec { primitiveSpec == nil } else { false }
  }

  /// Whether the children are the rows of a `VirtualizedList`, which the layout mounts and unmounts as they are scrolled.
  fileprivate var hasRows: Bool {
    if case .virtualList = layoutSpec { true } else { false }
  }
}
