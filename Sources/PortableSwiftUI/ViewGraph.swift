import Observation
import Synchronization

/// An opaque identifier for an independent root surface managed by a `ViewGraph`.
public struct SurfaceID: Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UInt64

  internal init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  public var description: String { "Surface(\(rawValue))" }
}

/// An immutable, equatable snapshot of a surface's accessibility tree for testing and assistive bridges.
public struct AccessibilityNode: Hashable, Sendable {
  public var info: AccessibilityInfo
  public var children: [AccessibilityNode]

  public init(info: AccessibilityInfo, children: [AccessibilityNode] = []) {
    self.info = info
    self.children = children
  }
}

internal struct NodeID: Hashable, Sendable {
  let rawValue: UInt64
}

internal enum ChildSlotKey: Hashable {
  case single
  case tupleIndex(Int)
  case conditionalBranch(Bool)
  case optionalPresent
  case forEach(AnyHashable, Int)
  case explicitID(AnyHashable)
}

/// Internal extension hook for structural views, modifier views, and primitive layout/leaf views
/// so later stages attach layout and `DrawOp` emission without rewriting `ViewGraph` reconciliation.
@MainActor
internal protocol GraphReconcilable: View {
  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues)
}

internal enum NodeLayoutSpec {
  case transparent
  case layout(makeNode: ([LayoutNode], Double) -> LayoutNode)
  case leaf(measure: (ProposedViewSize) -> Size)
  case scroll(axes: Axis.Set)
  case virtualList(VirtualListNodeSpec)
}

internal enum NodePaintSpec {
  case passthrough
  case leaf((Rect) -> [DrawOp])
  case primitive
  case backgroundContainer
  case overlayContainer
  case opacity
  case offset
  case scale(anchor: UnitPoint)
  case transition
  case clipRect
  case clipShape((Rect) -> DrawOp)
  case shadow(color: Color, radius: Double, x: Double, y: Double)
  case scrollClip
  /// The children of a lazy container: inside a `ScrollView`, the ones outside what it shows are not drawn.
  case lazyContainer
}

/// A persistent node in a `ViewGraph` owning state storage, environment, lifecycle, layout geometry,
/// `DrawOp` output, and accessibility metadata.
@MainActor
internal final class Node {
  let id: NodeID
  let surfaceID: SurfaceID
  weak var parent: Node?
  var depth: Int
  var viewType: ObjectIdentifier

  var isMounted = true
  /// Whether the node's first reconcile is not over: what is mounted under it comes with it, not by itself.
  var isMounting = true
  /// Whether the node is at or under an exiting node, and stays as last drawn.
  var isFrozen = false
  /// Whether the node and all under it stay mounted while they are not shown, as `hiddenMounted(_:)` says.
  var isHiddenMounted = false
  /// What the node's primitive drew last. A frozen one draws it again, as what its bindings read may be gone.
  var drawnOps: [DrawOp] = []
  var needsRebuild = false
  /// Whether `needsRebuild` is for a step of the node's `animatableData` alone.
  var hasOnlyMoved = false
  var needsLayout = true
  var needsPaint = true

  var frame = Rect(x: 0, y: 0, width: 0, height: 0)
  /// Where the surface draws the space the node is laid out in, as of the last layout.
  var surfaceTransform = VisualTransform.identity
  var drawOps: [DrawOp] = []
  var accessibilityOverride = AccessibilityOverride()
  var intrinsicAccessibility: AccessibilityInfo?

  var layoutSpec: NodeLayoutSpec = .transparent
  var layoutPriorityOverride: Double?
  /// The layout values a `.layoutValue(key:value:)` on this node's view sets, which `ViewGraph.layout` carries down
  /// to the layout node built for what the node stands aside for. An outer `.layoutValue` wins over an inner one.
  var layoutValuesOverride: LayoutValues?
  var paintSpec: NodePaintSpec = .passthrough
  var primitiveSpec: PrimitiveNodeSpec?
  var tapAction: (@MainActor () -> Void)?
  /// Whether the view and all that is inside it take pointer presses and hover, as `allowsHitTesting(_:)` says; a
  /// view that takes none is passed over by every pass that finds what is under the pointer.
  var allowsHitTesting = true
  /// The actions `accessibilityAction(named:_:)` gave the view, which the accessibility tree names by `customActions`
  /// and `performAccessibilityAction(surface:named:at:)` runs.
  var customAccessibilityActions: [CustomAccessibilityAction] = []
  /// What a `SecondaryClickView` runs with the places of a press of the secondary pointer button on what it stands
  /// aside for, in the coordinate spaces of `SecondaryClickPlaces`; `nil` where the view is none.
  var secondaryClickAction: (@MainActor (SecondaryClickPlaces) -> Void)?
  /// The style a `PointerStyleView` gives the pointer over what it stands aside for; `nil` where the view gives none.
  var pointerStyle: PointerStyle?
  /// What a `HoverView` runs with whether the pointer is over what it stands aside for; `nil` where the view is none.
  var hoverAction: (@MainActor (Bool) -> Void)?
  /// What a `.gesture(_:)`, a `.simultaneousGesture(_:)` or an `onTapGesture(count:coordinateSpace:perform:)` on this
  /// node's view has the graph recognize on the view's content; `nil` where the view has none. One that is not
  /// simultaneous takes the press as a tap view does, so that a view with `onTapGesture` around it is not clicked.
  var gestureRecognizer: GestureRecognizer?
  /// Whether the node's gesture runs alongside what takes the press inside the view, as `.simultaneousGesture(_:)`
  /// says, or yields to it.
  var isSimultaneousGesture = false
  /// What an `onContinuousHover(coordinateSpace:perform:)` on this node's view is told of the pointer over the view;
  /// `nil` where the view has none.
  var continuousHoverAction: ContinuousHoverAction?
  /// What an `.onDrag(_:)` on this node's view gives as a drag of the pointer starts on the view; `nil` where the view
  /// has none.
  var dragSourceAction: (@MainActor () -> DragItem)?
  /// What an `.onDrop(of:isTargeted:perform:)` on this node's view takes; `nil` where the view has none.
  var dropTarget: DropTarget?
  /// What a `.focused` modifier binds the view inside it to.
  var focusBinding: FocusBindingSpec?
  /// What a `.focusedValue` or `.focusedSceneValue` modifier publishes.
  var focusedValueWrite: FocusedValueWrite?
  /// The key press, command or shortcut modifier the node's view is.
  var keyCommand: KeyCommandSpec?
  /// The keys of the tracks the view started by `PrimitiveAnimationContext`, in the order it first started them, until
  /// the node is unmounted: the tracks are cancelled under each of them then.
  var primitiveAnimationKeys: [String] = []
  var scrollAxes: Axis.Set?
  var scrollOffset = Point(x: 0, y: 0)
  var lastScrollContentSize = Size(width: 0, height: 0)

  /// What the layout pass tells the node once the frames are written; `nil` where the view observes none.
  var layoutObserver: LayoutObserverSpec?
  /// The name `.coordinateSpace(name:)` on this node's view gives the space inside it.
  var coordinateSpaceName: CoordinateSpaceName?
  /// Whether `.onGeometryChange` on this node's view has had its transform observed since the node was reconciled.
  var isGeometryTransformObserved = false
  /// The value `.preference(key:value:)` on this node's view sets, in place of what the views inside it set.
  var preferenceWrite: (key: ObjectIdentifier, value: Any)?
  /// The geometry a `GeometryReader` last rebuilt its content with, and `nil` until its first layout.
  var geometryProxy: GeometryProxy?
  /// The value `.onGeometryChange` or `.onPreferenceChange` on this node's view last told its action.
  var observedValue: Any?
  /// Whether `.defaultScrollAnchor` has set the first offset of the scroll view this node is.
  var hasAppliedScrollAnchor = false
  /// The `scrollTo` a `ScrollViewReader` on this node was last asked for, until a layout takes it.
  var pendingScroll: ScrollRequest?
  /// The clock state of the `TimelineView` this node is.
  var timeline: TimelineState?

  var childOrder: [ChildSlotKey] = []
  var childrenByKey: [ChildSlotKey: Node] = [:]

  /// The children taken out that are still drawn, the oldest first, `ViewGraph.maxExitingNodesPerParent` at most. They
  /// are in none of `children`, so that the passes over those neither lay out, press, focus nor read them.
  var exitingNodes: [ExitingNode] = []

  /// What this node presents while the `.sheet` or `.popover` on it has `isPresented` true, and `nil` otherwise. It
  /// is kept across the node's reconciles, as the one that finds `isPresented` false reads `onDismiss` from it.
  var presentationSpec: PresentationNodeSpec?
  /// The root of the subtree of what `presentationSpec` presents, mounted in a node of its own beside the node's
  /// children so that the passes over `children` lay out, paint and walk the node's own content alone; the passes
  /// that handle presentations visit it through `activePresentations(in:)`.
  var presentedChild: Node?

  /// Whether this node is showing content it presents.
  var isPresenting: Bool {
    presentationSpec != nil && presentedChild != nil
  }

  var stateStorages: [any AnyStateStorage] = []
  let environmentBox = EnvironmentBox()
  var lastEnvironment = EnvironmentValues()
  var hasReconciled = false
  var lastView: Any?
  var rebuildAction: (@MainActor (Node, ViewGraph, EnvironmentValues) -> Void)?

  var onDisappearAction: (@MainActor () -> Void)?
  var hasFiredAppear = false
  var lastOnChangeValue: Any?
  var lastAnimationValue: Any?
  /// What the node's view draws its content by, kept across its reconciles for an animation to run on.
  var animatedValues: [AnimatedProperty: AnimatedValue] = [:]
  /// The `AnimatableSpan` of the `animatableData` of the node's view, or of the modifier in it.
  var animatableSpan: Any?
  /// The transition of the `.transition` that the node's view is, and what it does now: nothing once the view is there.
  var transition: AnyTransition?
  var transitionEffects: [RunningTransitionEffect] = []
  /// The number in the track ID of the next effect, each its own as one may start while another runs.
  var nextTransitionTrack = 0
  /// The transaction the last change that marked the node dirty carried, until the reconcile that takes it.
  var pendingTransaction: Transaction?
  /// What the `.transaction` or `.animation` of this node's view does to the transaction of every view inside it.
  var transactionTransform: ((inout Transaction) -> Void)?
  var lastTaskID: Any?
  var activeTask: Task<Void, Never>?

  var children: [Node] {
    childOrder.compactMap { childrenByKey[$0] }
  }

  /// The children on screen, which every pass that lays out, draws, finds or reads what is shown goes through: none
  /// of a hidden node, and no hidden one. A pass over all that is mounted, shown or not, reads `children`.
  var shownChildren: [Node] {
    isHiddenMounted ? [] : children.filter { !$0.isHiddenMounted }
  }

  /// Whether one click on the node runs something of its view: an `onTapGesture` or a `TapGesture` of one click,
  /// simultaneous or not.
  var isClickedOnce: Bool {
    if case .tap(let tap) = gestureRecognizer, tap.count == 1 { return true }
    return tapAction != nil
  }

  func resetTransientSpecs() {
    layoutSpec = .transparent
    layoutPriorityOverride = nil
    layoutValuesOverride = nil
    paintSpec = .passthrough
    primitiveSpec = nil
    tapAction = nil
    allowsHitTesting = true
    customAccessibilityActions = []
    secondaryClickAction = nil
    pointerStyle = nil
    hoverAction = nil
    gestureRecognizer = nil
    isSimultaneousGesture = false
    continuousHoverAction = nil
    dragSourceAction = nil
    dropTarget = nil
    focusBinding = nil
    focusedValueWrite = nil
    keyCommand = nil
    scrollAxes = nil
    layoutObserver = nil
    coordinateSpaceName = nil
    isGeometryTransformObserved = false
    preferenceWrite = nil
    intrinsicAccessibility = nil
    accessibilityOverride = AccessibilityOverride()
    transactionTransform = nil
  }

  init(id: NodeID, surfaceID: SurfaceID, parent: Node?, depth: Int, viewType: ObjectIdentifier) {
    self.id = id
    self.surfaceID = surfaceID
    self.parent = parent
    self.depth = depth
    self.viewType = viewType
  }

  func stateStorage<Value>(
    at index: Int,
    in graph: ViewGraph,
    initialValue: @MainActor () -> Value
  ) -> StateStorage<Value> {
    if index < stateStorages.count, let existing = stateStorages[index] as? StateStorage<Value> {
      return existing
    }
    let created = StateStorage(initialValue: initialValue(), ownerNode: self, ownerGraph: graph)
    if index == stateStorages.count {
      stateStorages.append(created)
    } else if index < stateStorages.count {
      stateStorages[index].detach()
      stateStorages[index] = created
    } else {
      fatalError(
        "PortableSwiftUI: non-contiguous @State slot index \(index) for node \(id.rawValue).")
    }
    return created
  }
}

@MainActor
internal final class SurfaceEntry {
  let id: SurfaceID
  var environment: EnvironmentValues
  var rootNode: Node?
  var lastLayoutSize: Size?
  var needsLayout = true
  var pointerDispatcher = PointerDispatcher()
  var focusManager: FocusManager
  /// The writes of `FocusState` properties that no layout has moved focus by yet, one for each property.
  var focusRequests: [FocusRequest] = []
  /// The `.focused` bindings that focus was inside as the properties were last brought in step, by property.
  var selectedFocusBindings: [ObjectIdentifier: FocusBindingSpec] = [:]
  let focusedValuesStore = FocusedValuesStore()
  var animationTicker = AnimationTicker()
  var animationValues: [AnimationTrackID: Double] = [:]
  private var animationValueOrder: [AnimationTrackID] = []
  /// The tracks of `.opacity`, `.offset`, `.scaleEffect`, `animatableData` and `.transition`, apart from those of
  /// `animationTicker` so that neither takes the other's place when one is full.
  var modifierTicker = AnimationTicker()
  /// The nodes whose `animatableData` a track moves, by that track.
  var animatingNodes: [AnimationTrackID: Node] = [:]
  /// The mounted `TimelineView` nodes.
  var timelineNodes: [NodeID: Node] = [:]
  /// The timestamp of the last tick, at rest or not: the date a `TimelineView` mounted now starts with.
  var clockNow = 0.0
  /// The nodes that have exiting nodes.
  var parentsOfExitingNodes: [NodeID: Node] = [:]
  /// The `HoverView` and `ContinuousHoverView` nodes the pointer is over, the outermost first, over the content the
  /// topmost presentation shows, as `ViewGraph.sendPointerEvent(surface:_:)` finds them: each was told it is hovered,
  /// and is told it is no longer as it leaves the list. The unmount of a node takes it from here.
  var hoveredNodeIDs: [NodeID] = []
  /// Where the pointer last moved, pressed or released in the surface, in its coordinate space; `nil` where the pointer
  /// left the surface or its press was cancelled, and until it first came.
  var pointerPosition: Point?
  /// The primary press in progress, as `ViewGraph.sendPointerEvent(surface:_:)` began it at the press, with the
  /// gesture recognizers and the drag-and-drop it started; `nil` between presses.
  var gesturePress: GesturePress?
  /// The clicks in a row made on the innermost tap gesture each press started, for the `count` of a tap gesture;
  /// `nil` where the last click ended one or made no streak.
  var tapStreak: TapStreak?
  /// The time of the last tick, which says nothing once the surface is at rest: `forgetClockAtRest()`.
  private var lastTickTime: Double?

  var isAnimating: Bool { animationTicker.isAnimating || modifierTicker.isAnimating }

  init(id: SurfaceID, environment: EnvironmentValues) {
    self.id = id
    self.environment = environment
    self.focusManager = FocusManager(windowAppearsActive: environment.appearsActive)
  }

  /// Advances the tracks of the modifiers and the clock to `timestamp`; returns whether one of the tracks moved.
  func tickModifiers(at timestamp: Double) -> Bool {
    lastTickTime = timestamp
    return !modifierTicker.tick(at: timestamp).isEmpty
  }

  /// Forgets the time of the last tick where the surface is at rest, as that is any time ago. Every start of a track,
  /// in either ticker, asks for it first.
  func forgetClockAtRest() {
    if !isAnimating { lastTickTime = nil }
  }

  /// When a modifier's track started now starts: at the last tick, whose values are on screen, or `nil`, at the next
  /// one, where the surface was at rest.
  func clockForNewTrack() -> Double? {
    forgetClockAtRest()
    return lastTickTime
  }

  /// The value on screen: the track's while it runs, and the target where there is none, one that the ticker dropped for
  /// want of room included.
  func displayedValue(of value: AnimatedValue) -> Double {
    value.trackID.flatMap { modifierTicker.currentValue(for: $0) } ?? value.target
  }

  /// Whether a track still moves `value`.
  func isRunning(_ value: AnimatedValue) -> Bool {
    value.trackID.flatMap { modifierTicker.currentValue(for: $0) } != nil
  }

  func setAnimationValue(_ value: Double, for trackID: AnimationTrackID) {
    if animationValues[trackID] == nil {
      if animationValueOrder.count >= animationTicker.maxActiveTracks {
        let evicted = animationValueOrder.removeFirst()
        animationValues.removeValue(forKey: evicted)
      }
      animationValueOrder.append(trackID)
    }
    animationValues[trackID] = value
  }

  /// Takes the value of the track `trackID` away, as the cancel of a track does, so that no view reads its last value.
  func removeAnimationValue(for trackID: AnimationTrackID) {
    if animationValues.removeValue(forKey: trackID) != nil {
      animationValueOrder.removeAll { $0 == trackID }
    }
  }
}

private final class ObservedDirtyBuffer: Sendable {
  // one-owner: synchronous-caller: Observation's willSet callback runs synchronously on whichever thread mutates an @Observable model, so a mutex buffers dirty node IDs before waking the main actor.
  private let pending: Mutex<Set<NodeID>> = Mutex([])

  func insert(_ id: NodeID) -> Bool {
    pending.withLock { $0.insert(id).inserted }
  }

  func drain() -> Set<NodeID> {
    pending.withLock { storage in
      let snapshot = storage
      storage.removeAll(keepingCapacity: true)
      return snapshot
    }
  }
}

/// Persistent single-owner declarative view graph supporting multiple independent surface roots,
/// structural and explicit identity, `@State`, `@Environment`, Swift `Observation`, lifecycle hooks,
/// explicit parent-change recomputation scope, and accessibility tree queries.
///
/// Parent-change recomputation scope:
/// - When a parent rebuilds, a child whose view type conforms to `Equatable` (or is wrapped in
///   `.equatable()`) skips re-evaluating its `body` when `oldView == newView`, the child is not
///   dirty from its own `@State` or observed models, and its inherited `EnvironmentValues` are
///   unchanged.
/// - A non-`Equatable` child always re-evaluates its `body` on parent rebuild while preserving its
///   mounted `@State` storage.
@MainActor
public final class ViewGraph {
  internal let textMeasurer: any TextMeasurer
  private let onNeedsUpdate: (@Sendable () -> Void)?
  private let observedDirtyNodes = ObservedDirtyBuffer()

  private var nextSurfaceRawID: UInt64 = 1
  private var nextNodeRawID: UInt64 = 1
  internal var surfaces: [SurfaceID: SurfaceEntry] = [:]
  private(set) var nodesByID: [NodeID: Node] = [:]
  private(set) var dirtyNodeIDs: Set<NodeID> = []
  /// The `.animation(_:value:)` nodes whose value changed in the update that is running.
  private var valueAnimationNodes: [Node] = []
  private var pendingAppearActions: [@MainActor () -> Void] = []

  /// Total uncached layout node measurements recorded during the most recent `layout(surface:in:)` pass.
  public internal(set) var lastLayoutMeasurementCount: Int = 0

  /// How many times the most recent `layout(surface:in:)` laid the surface out: one, plus one each time what the layout
  /// told a view changed the tree or a scroll offset, `maxLayoutPasses` at most.
  public internal(set) var lastLayoutPassCount: Int = 0

  public init(
    textMeasurer: (any TextMeasurer)? = nil,
    onNeedsUpdate: (@Sendable () -> Void)? = nil
  ) {
    self.textMeasurer = textMeasurer ?? FixedWidthTextMeasurer()
    self.onNeedsUpdate = onNeedsUpdate
    LiveGraphs.add(self)
  }

  /// Identifiers of all currently mounted surfaces.
  public var surfaceIDs: Set<SurfaceID> {
    Set(surfaces.keys)
  }

  /// Mounts a new independent surface root and returns its identifier.
  public func addSurface<Content: View>(
    _ rootView: Content,
    environment: EnvironmentValues = EnvironmentValues()
  ) -> SurfaceID {
    let surfaceID = SurfaceID(rawValue: nextSurfaceRawID)
    nextSurfaceRawID += 1
    let entry = SurfaceEntry(id: surfaceID, environment: environment)
    surfaces[surfaceID] = entry
    reconcileRoot(rootView, in: entry)
    flushPendingAppearActions()
    return surfaceID
  }

  /// Replaces the root view of an existing surface and reconciles changes immediately.
  public func updateSurface<Content: View>(_ id: SurfaceID, with rootView: Content) {
    guard let entry = surfaces[id] else {
      fatalError(
        "PortableSwiftUI: updateSurface(_:with:) called for unknown or removed surface \(id).")
    }
    takeObservedChanges()
    reconcileRoot(rootView, in: entry)
    settleDroppedTracks(in: entry)
    // A view inside that is dirty and was passed over is reconciled by the next update, which ends them.
    if dirtyNodeIDs.isEmpty { endValueAnimations() }
    flushPendingAppearActions()
  }

  /// Updates the root `EnvironmentValues` for a surface, marking its root dirty for the next `update()`. The focused
  /// text input is told by `handleTextInputEnded()` when the surface stops appearing active.
  public func updateSurfaceEnvironment(
    _ id: SurfaceID,
    _ transform: @MainActor (inout EnvironmentValues) -> Void
  ) {
    guard let entry = surfaces[id] else {
      fatalError(
        "PortableSwiftUI: updateSurfaceEnvironment(_:_:) called for unknown or removed surface \(id)."
      )
    }
    var updated = entry.environment
    transform(&updated)
    guard updated.differs(from: entry.environment) else { return }
    let wasActive = entry.environment.appearsActive
    entry.environment = updated
    entry.focusManager.windowAppearsActive = updated.appearsActive
    if wasActive, !updated.appearsActive {
      notifyTextInputFocusEnded(for: entry.focusManager.focusedID, in: entry)
    }
    if let root = entry.rootNode {
      markDirty(root)
    }
  }

  /// Tears down a surface, firing `onDisappear`, cancelling active tasks, and discarding all state.
  public func removeSurface(_ id: SurfaceID) {
    guard let entry = surfaces.removeValue(forKey: id) else { return }
    if let root = entry.rootNode {
      unmount(root)
      entry.rootNode = nil
    }
  }

  /// Processes all pending dirty nodes (from `@State`, environment updates, and cross-thread
  /// `@Observable` mutations) and returns the set of surfaces that were rebuilt.
  @discardableResult
  public func update() -> Set<SurfaceID> {
    takeObservedChanges()

    guard !dirtyNodeIDs.isEmpty else { return [] }

    let batch = dirtyNodeIDs
    dirtyNodeIDs.removeAll(keepingCapacity: true)

    let orderedNodes = batch.compactMap { nodesByID[$0] }
      .filter { $0.isMounted }
      .sorted { lhs, rhs in
        if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
        return lhs.id.rawValue < rhs.id.rawValue
      }

    var changedSurfaces: Set<SurfaceID> = []
    for node in orderedNodes {
      guard node.isMounted, node.needsRebuild else { continue }
      guard let entry = surfaces[node.surfaceID] else { continue }
      let environment = node.parent == nil ? entry.environment : node.lastEnvironment
      // What the body draws by a step of an animation is not to be animated to it by a `.transaction` around the view.
      let transaction =
        takePendingTransaction(of: node)
        ?? (node.hasOnlyMoved ? Transaction() : effectiveTransaction(Transaction(), at: node))
      Transaction.run(transaction) {
        node.rebuildAction?(node, self, environment)
      }
      changedSurfaces.insert(node.surfaceID)
    }

    for surfaceID in changedSurfaces {
      if let entry = surfaces[surfaceID] { settleDroppedTracks(in: entry) }
    }
    endValueAnimations()
    flushPendingAppearActions()
    return changedSurfaces
  }

  /// Ends what the tracks moved that the ones an update started took the place of, as no tick may come to do it.
  private func settleDroppedTracks(in entry: SurfaceEntry) {
    updateNodesDoneAnimating(in: entry)
    unmountExitedNodes(in: entry)
  }

  /// Returns an immutable accessibility tree snapshot for `surfaceID`, or `nil` if the surface does not exist.
  ///
  /// While a sheet is presented, the window's one child is the modal container of the topmost sheet, holding the
  /// sheet's controls in place of the ones behind it. A popover's controls are grouped under a container of their own
  /// after those of the view it is attached to, as the ones behind a popover stay reachable.
  ///
  /// A view hidden by `accessibilityHidden(true)` and all that is inside it are left out. What
  /// `accessibilityElement(children:)` made of a view is one element: alone by `.ignore`, named by what is inside by
  /// `.combine`, or a group holding what is inside by `.contain`.
  public func accessibilityTree(for surfaceID: SurfaceID) -> AccessibilityNode? {
    guard let entry = surfaces[surfaceID] else { return nil }
    return accessibilityRoot(in: entry)?.node
  }

  /// Runs the custom action `name` that `accessibilityAction(named:_:)` gave the element at `path` in the tree of
  /// `accessibilityTree(for:)`: the root is `[]`, and each index of `path` a child of the node before it. Returns whether
  /// an element is at `path` and has an action of that name, which ran.
  @discardableResult
  public func performAccessibilityAction(
    surface id: SurfaceID, named name: String, at path: [Int]
  ) -> Bool {
    guard let entry = surfaces[id], var element = accessibilityRoot(in: entry) else { return false }
    for index in path {
      guard element.children.indices.contains(index) else { return false }
      element = element.children[index]
    }
    guard let handler = element.actions.first(where: { $0.name == name })?.handler else {
      return false
    }
    handler()
    return true
  }

  /// The root of what `accessibilityTree(for:)` gives for `entry`, as `collectAccessibilityElements(from:in:)` collects
  /// it, with the custom actions of each element beside it.
  private func accessibilityRoot(in entry: SurfaceEntry) -> CollectedAccessibility? {
    guard let root = entry.rootNode else { return nil }
    let rootInfo = AccessibilityInfo(
      role: .window,
      label: "",
      value: nil,
      bounds: root.frame,
      actions: [])
    let children: [CollectedAccessibility]
    if let sheet = activePresentations(in: root).last(where: { $0.spec.kind == .sheet }) {
      children = [
        CollectedAccessibility(
          info: sheet.spec.containerAccessibilityInfo(bounds: sheet.content.frame),
          children: collectAccessibilityElements(from: sheet.content, in: entry))
      ]
    } else {
      children = collectAccessibilityElements(from: root, in: entry)
    }
    return CollectedAccessibility(info: rootInfo, children: children)
  }

  /// Every presentation showing content at or under `node`, in traversal order, the last one on top: first what the
  /// nodes at or under `node` present, the content of a node's children before the node's own, so that of several
  /// presentations chained on one view the outermost modifier is on top; each of those is followed at once by what
  /// the content it shows presents, which so sits on top of its host and under every presentation after its host.
  internal func activePresentations(in node: Node) -> [ActivePresentation] {
    var presentations: [ActivePresentation] = []
    collectPresentations(from: node, into: &presentations)
    return presentations
  }

  private func collectPresentations(
    from node: Node, into presentations: inout [ActivePresentation]
  ) {
    var own: [ActivePresentation] = []
    collectOwnPresentations(from: node, into: &own)
    for presentation in own {
      presentations.append(presentation)
      collectPresentations(from: presentation.content, into: &presentations)
    }
  }

  /// What the nodes at or under `node` present, a node's children before the node itself.
  private func collectOwnPresentations(
    from node: Node, into presentations: inout [ActivePresentation]
  ) {
    for child in node.shownChildren {
      collectOwnPresentations(from: child, into: &presentations)
    }
    if node.isPresenting, let spec = node.presentationSpec, let presented = node.presentedChild {
      presentations.append(ActivePresentation(node: node, spec: spec, content: presented))
    }
  }

  /// Mounts or re-reconciles `view`, the content a presentation on `node` presents, in the node's `presentedChild`:
  /// a new node when there is none or the content is of another type, else the one there, so the content keeps its
  /// `@State` across the reconciles of the node presenting it.
  internal func reconcilePresented<Presented: View>(
    _ view: Presented,
    of node: Node,
    environment: EnvironmentValues
  ) {
    let viewType = ObjectIdentifier(Presented.self)
    let presented: Node
    if let existing = node.presentedChild, existing.viewType == viewType {
      presented = existing
    } else {
      unmountPresented(of: node)
      presented = makeNode(
        surfaceID: node.surfaceID,
        parent: node,
        depth: node.depth + 1,
        viewType: viewType)
      node.presentedChild = presented
    }
    reconcileView(view, in: presented, environment: environment)
  }

  /// Unmounts the content `node` presents, if it presents any, firing the `onDisappear` of its views. The text input
  /// among them that holds focus is told first, by `handleTextInputEnded()`, that it is no longer the input method's:
  /// once the content is unmounted no pass finds it, and the layout that clears its focus could not reach it.
  internal func unmountPresented(of node: Node) {
    guard let presented = node.presentedChild else { return }
    releaseFocus(under: presented)
    node.presentedChild = nil
    unmount(presented)
  }

  /// Takes the focus from the primitive at or under `node` that holds it, if one does, telling its text input first, by
  /// `handleTextInputEnded()`, that it is no longer the input method's.
  internal func releaseFocus(under node: Node) {
    if let entry = surfaces[node.surfaceID], let focusedID = entry.focusManager.focusedID,
      findNode(withPrimitiveID: focusedID, in: node) != nil
    {
      notifyTextInputFocusEnded(for: focusedID, in: entry)
      entry.focusManager.clearFocus()
    }
  }

  /// Dismisses the presentation `node` is showing, as `EnvironmentValues.dismiss`, Escape and a press outside a
  /// popover do: `isPresented` is set to false, the content is unmounted, the `onDismiss` of a sheet runs, as a
  /// popover has none, and the node is marked dirty for its surface to be laid out again and the host woken. A
  /// node showing nothing is left alone.
  internal func dismissPresentation(_ node: Node) {
    guard node.isMounted, let spec = node.presentationSpec else { return }
    node.presentationSpec = nil
    spec.isPresented.wrappedValue = false
    unmountPresented(of: node)
    spec.onDismiss?()
    markDirty(node)
  }

  // MARK: - Internal Reconciliation

  /// Marks dirty each node that read a model which has changed since, the change carrying the transaction in force.
  internal func takeObservedChanges() {
    let observedIDs = observedDirtyNodes.drain()
    for nodeID in observedIDs {
      if let node = nodesByID[nodeID], node.isMounted, !node.isFrozen {
        node.needsRebuild = true
        node.hasOnlyMoved = false
        keepTransaction(for: node)
        surfaces[node.surfaceID]?.needsLayout = true
        dirtyNodeIDs.insert(nodeID)
      }
    }
  }

  internal func markDirty(_ node: Node) {
    guard node.isMounted, !node.isFrozen else { return }
    node.needsRebuild = true
    node.hasOnlyMoved = false
    keepTransaction(for: node)
    surfaces[node.surfaceID]?.needsLayout = true
    let inserted = dirtyNodeIDs.insert(node.id).inserted
    if inserted {
      onNeedsUpdate?()
    }
  }

  /// Has no update evaluate `node` for what has changed so far.
  internal func forgetChanges(of node: Node) {
    node.needsRebuild = false
    node.pendingTransaction = nil
    dirtyNodeIDs.remove(node.id)
  }

  /// Keeps the transaction in force for the next reconcile of `node`. One that says nothing leaves an earlier change's
  /// in place, as both changes are seen by the one reconcile.
  private func keepTransaction(for node: Node) {
    if !Transaction.current.isEmpty { node.pendingTransaction = Transaction.current }
  }

  /// Has the `.animation(_:value:)` of `node` change the transaction of every view inside it until the update ends, one
  /// that the reconcile of the modifier passes over and the update then comes to included.
  internal func beginValueAnimation(
    of node: Node, transform: @escaping (inout Transaction) -> Void
  ) {
    node.transactionTransform = transform
    valueAnimationNodes.append(node)
  }

  /// Ends what each `.animation(_:value:)` began: a later update, its value as it is, is not that modifier's to animate.
  internal func endValueAnimations() {
    for node in valueAnimationNodes { node.transactionTransform = nil }
    valueAnimationNodes.removeAll()
  }

  /// Takes the transaction `node` keeps, as the modifiers around it change it; `nil` where it keeps none.
  private func takePendingTransaction(of node: Node) -> Transaction? {
    guard let pending = node.pendingTransaction else { return nil }
    node.pendingTransaction = nil
    return effectiveTransaction(pending, at: node)
  }

  /// `transaction` as each `.transaction` and `.animation` around `node` changes it, the outermost first.
  private func effectiveTransaction(_ transaction: Transaction, at node: Node) -> Transaction {
    var transforms: [(inout Transaction) -> Void] = []
    var ancestor = node.parent
    while let current = ancestor {
      if let transform = current.transactionTransform { transforms.append(transform) }
      ancestor = current.parent
    }
    var effective = transaction
    for transform in transforms.reversed() { transform(&effective) }
    return effective
  }

  internal func wakeHost() {
    onNeedsUpdate?()
  }

  internal func enqueueAppear(_ action: @escaping @MainActor () -> Void) {
    pendingAppearActions.append(action)
  }

  internal func flushPendingAppearActions() {
    while !pendingAppearActions.isEmpty {
      let actions = pendingAppearActions
      pendingAppearActions.removeAll(keepingCapacity: true)
      for action in actions {
        action()
      }
    }
  }

  private func reconcileRoot<Content: View>(_ rootView: Content, in entry: SurfaceEntry) {
    let viewType = ObjectIdentifier(Content.self)
    let rootNode: Node
    if let existing = entry.rootNode, existing.viewType == viewType {
      rootNode = existing
    } else {
      if let existing = entry.rootNode {
        unmount(existing)
      }
      rootNode = makeNode(surfaceID: entry.id, parent: nil, depth: 0, viewType: viewType)
      entry.rootNode = rootNode
    }
    reconcileView(rootView, in: rootNode, environment: entry.environment)
  }

  private func makeNode(
    surfaceID: SurfaceID,
    parent: Node?,
    depth: Int,
    viewType: ObjectIdentifier
  ) -> Node {
    let nodeID = NodeID(rawValue: nextNodeRawID)
    nextNodeRawID += 1
    let node = Node(
      id: nodeID,
      surfaceID: surfaceID,
      parent: parent,
      depth: depth,
      viewType: viewType)
    nodesByID[nodeID] = node
    return node
  }

  internal func reconcileChild<Child: View>(
    _ view: Child,
    at key: ChildSlotKey,
    of parent: Node,
    environment: EnvironmentValues,
    activeKeys: inout [ChildSlotKey]
  ) {
    activeKeys.append(key)
    let viewType = ObjectIdentifier(Child.self)
    if let existing = parent.childrenByKey[key], existing.viewType == viewType {
      reconcileView(view, in: existing, environment: environment)
      return
    }
    if let existing = parent.childrenByKey[key] {
      removeChild(existing, at: key, of: parent)
    }
    let childNode =
      takeExitingNode(at: key, viewType: viewType, of: parent)
      ?? makeNode(
        surfaceID: parent.surfaceID,
        parent: parent,
        depth: parent.depth + 1,
        viewType: viewType)
    parent.childrenByKey[key] = childNode
    reconcileView(view, in: childNode, environment: environment)
    startArriving(childNode, in: parent)
  }

  internal func finalizeChildren(of node: Node, activeKeys: [ChildSlotKey]) {
    let activeSet = Set(activeKeys)
    let removedKeys = node.childOrder.filter { !activeSet.contains($0) }
    for key in removedKeys {
      if let child = node.childrenByKey.removeValue(forKey: key) {
        removeChild(child, at: key, of: node)
      }
    }
    node.childOrder = activeKeys
  }

  internal func unmount(_ node: Node) {
    guard node.isMounted else { return }
    unmountPresented(of: node)
    for key in node.childOrder {
      if let child = node.childrenByKey[key] {
        unmount(child)
      }
    }
    node.childrenByKey.removeAll()
    node.childOrder.removeAll()
    for exiting in node.exitingNodes { unmount(exiting.node) }
    node.exitingNodes.removeAll()
    surfaces[node.surfaceID]?.parentsOfExitingNodes[node.id] = nil
    surfaces[node.surfaceID]?.timelineNodes[node.id] = nil
    node.geometryProxy = nil
    node.observedValue = nil
    node.pendingScroll = nil
    node.timeline = nil

    node.activeTask?.cancel()
    node.activeTask = nil
    node.isMounted = false
    node.needsRebuild = false
    dirtyNodeIDs.remove(node.id)
    nodesByID.removeValue(forKey: node.id)

    for storage in node.stateStorages {
      storage.detach()
    }
    node.stateStorages.removeAll()
    node.environmentBox.values = nil
    node.lastView = nil
    node.rebuildAction = nil
    node.lastOnChangeValue = nil
    node.lastAnimationValue = nil
    node.pendingTransaction = nil
    node.transactionTransform = nil
    for value in Array(node.animatedValues.values) + node.transitionEffects.map(\.amount) {
      if let trackID = value.trackID {
        surfaces[node.surfaceID]?.modifierTicker.cancel(id: trackID)
        surfaces[node.surfaceID]?.animatingNodes[trackID] = nil
      }
    }
    node.animatedValues.removeAll()
    node.animatableSpan = nil
    node.transition = nil
    node.transitionEffects.removeAll()
    node.lastTaskID = nil

    // The tracks the primitive started, the hover its `.onHover` and `.onContinuousHover` hold, and the gestures and
    // the drag-and-drop a press started under it, end with it.
    if let entry = surfaces[node.surfaceID] {
      let keys = node.primitiveAnimationKeys
      node.primitiveAnimationKeys = []
      for key in keys { cancelPrimitiveAnimation(key, of: node) }
      if let hovered = entry.hoveredNodeIDs.firstIndex(of: node.id) {
        entry.hoveredNodeIDs.remove(at: hovered)
        tellHoverEnded(node)
      }
      forgetGesturePress(under: node, in: entry)
    }
    // An event still on its way through the graph as it was finds nothing to run here.
    node.hoverAction = nil
    node.continuousHoverAction = nil
    node.secondaryClickAction = nil

    if let onDisappear = node.onDisappearAction {
      node.onDisappearAction = nil
      onDisappear()
    }
  }

  /// Reconciles `node` with `view`, under the transaction of the change that marked the node dirty where it keeps one,
  /// and else under the one in force, which is its parent's.
  internal func reconcileView<V: View>(
    _ view: V,
    in node: Node,
    environment: EnvironmentValues
  ) {
    defer { node.isMounting = false }
    // A change made without a transaction takes the ones around the view, also where an update without any comes by it
    // on its way from a view around it.
    let ofOwnChange =
      node.needsRebuild && !node.hasOnlyMoved && Transaction.current.isEmpty
      ? effectiveTransaction(Transaction(), at: node) : nil
    guard let transaction = takePendingTransaction(of: node) ?? ofOwnChange else {
      reconcileUnderCurrentTransaction(view, in: node, environment: environment)
      return
    }
    Transaction.run(transaction) {
      reconcileUnderCurrentTransaction(view, in: node, environment: environment)
    }
  }

  private func reconcileUnderCurrentTransaction<V: View>(
    _ view: V,
    in node: Node,
    environment: EnvironmentValues
  ) {
    node.environmentBox.values = environment
    node.hasOnlyMoved = false
    if let builtIn = view as? any GraphReconcilable {
      node.lastEnvironment = environment
      node.needsRebuild = false
      dirtyNodeIDs.remove(node.id)
      node.hasReconciled = true
      node.lastView = view
      node.rebuildAction = { targetNode, targetGraph, targetEnvironment in
        targetGraph.reconcileView(view, in: targetNode, environment: targetEnvironment)
      }
      node.resetTransientSpecs()
      surfaces[node.surfaceID]?.needsLayout = true
      builtIn.reconcile(node: node, in: self, environment: environment)
      return
    }

    if let primitive = view as? any CustomPrimitiveView {
      node.lastEnvironment = environment
      node.needsRebuild = false
      dirtyNodeIDs.remove(node.id)
      node.hasReconciled = true
      node.lastView = view
      node.rebuildAction = { targetNode, targetGraph, targetEnvironment in
        targetGraph.reconcileView(view, in: targetNode, environment: targetEnvironment)
      }
      node.resetTransientSpecs()
      surfaces[node.surfaceID]?.needsLayout = true
      animated(primitive, on: node).reconcilePrimitive(
        node: node, in: self, environment: environment)
      return
    }

    // Composite View: apply explicit Equatable parent-change recomputation scope.
    let environmentChanged = !node.hasReconciled || environment.differs(from: node.lastEnvironment)
    if node.hasReconciled,
      !node.needsRebuild,
      !environmentChanged,
      let previousView = node.lastView,
      viewsAreEqual(view, previousView)
    {
      return
    }

    node.resetTransientSpecs()
    surfaces[node.surfaceID]?.needsLayout = true

    var slotIndex = 0
    bindDynamicProperties(of: view, to: node, slotIndex: &slotIndex)
    let shown = animated(view, on: node)

    node.lastView = view
    node.lastEnvironment = environment
    node.needsRebuild = false
    dirtyNodeIDs.remove(node.id)
    node.hasReconciled = true
    node.rebuildAction = { targetNode, targetGraph, targetEnvironment in
      targetGraph.reconcileView(view, in: targetNode, environment: targetEnvironment)
    }

    let body = evaluateObserved(for: node) {
      shown.body
    }

    var activeKeys: [ChildSlotKey] = []
    reconcileChild(body, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    finalizeChildren(of: node, activeKeys: activeKeys)
  }

  /// Evaluates `evaluate` under observation, so that a change of a model it reads marks the node dirty and wakes the
  /// host; observation tells of the first change alone until this is called again, as the node's reconcile does.
  internal func evaluateObserved<Result>(
    for node: Node,
    _ evaluate: @escaping @MainActor () -> Result
  ) -> Result {
    let nodeID = node.id
    let dirtyBuffer = self.observedDirtyNodes
    let wake = self.onNeedsUpdate
    return withObservationTracking {
      evaluate()
    } onChange: {
      if dirtyBuffer.insert(nodeID) {
        wake?()
      }
    }
  }

  internal func bindDynamicProperties(
    of value: Any,
    to node: Node,
    slotIndex: inout Int
  ) {
    let mirror = Mirror(reflecting: value)
    for child in mirror.children {
      if let bindable = child.value as? any GraphBindableProperty {
        bindable.bind(to: node, in: self, slotIndex: &slotIndex)
      } else if child.value is any DynamicProperty {
        // Recurse only inside custom DynamicProperty structs, never into nested View values.
        bindDynamicProperties(of: child.value, to: node, slotIndex: &slotIndex)
      }
    }
  }

  /// The elements of `node` and what is under it, each presentation's content grouped under its container after the
  /// elements of the view it is attached to.
  private func collectAccessibilityElements(
    from node: Node,
    in entry: SurfaceEntry
  ) -> [CollectedAccessibility] {
    var elements = collectOwnAccessibilityElements(from: node, in: entry)
    if node.isPresenting, let spec = node.presentationSpec, let presented = node.presentedChild {
      elements.append(
        CollectedAccessibility(
          info: spec.containerAccessibilityInfo(bounds: presented.frame),
          children: collectAccessibilityElements(from: presented, in: entry)))
    }
    return elements
  }

  /// The elements `node` stands for: those of the view it is, as the `accessibility` modifiers around it change them,
  /// and those of what is under it. The modifiers on the wrappers of one child each between `node` and the view are
  /// read as one with those on `node`: where two set the same thing, the outermost wins.
  ///
  /// The view itself is an element where it is a control, a text, a symbol or a view with a tap of one click; the
  /// modifiers' label, role, value, traits and actions change that element, and a label alone on what is no element
  /// changes the one element under it where there is exactly one. `accessibilityElement(children:)` makes one element
  /// either way, as its behavior says of what is inside.
  private func collectOwnAccessibilityElements(
    from node: Node,
    in entry: SurfaceEntry
  ) -> [CollectedAccessibility] {
    // The root of a surface or of a presentation has no parent's `shownChildren` to leave it out.
    guard !node.isHiddenMounted else { return [] }
    var override = node.accessibilityOverride
    var actions = node.customAccessibilityActions
    var current = node
    var isWrapperClickedOnce = false

    while current.intrinsicAccessibility == nil,
      current.primitiveSpec == nil,
      current.childOrder.count == 1,
      let onlyChild = current.childrenByKey[current.childOrder[0]],
      !onlyChild.isHiddenMounted,
      !onlyChild.accessibilityOverride.isEmpty
    {
      override = override.merged(over: onlyChild.accessibilityOverride)
      actions = actions.merged(over: onlyChild.customAccessibilityActions)
      isWrapperClickedOnce = isWrapperClickedOnce || current.isClickedOnce
      current = onlyChild
    }
    if override.isHidden { return [] }
    // A tap on a wrapper read as one with the view makes it a button too.
    let isClickedOnce = current.isClickedOnce || isWrapperClickedOnce

    let childElements = current.shownChildren.flatMap {
      collectAccessibilityElements(from: $0, in: entry)
    }
    /// The element the modifiers make for the view as a container, named as they name it.
    func container() -> AccessibilityInfo {
      override.applied(
        to: AccessibilityInfo(
          role: override.role ?? .group, label: override.label ?? "", value: nil,
          bounds: current.drawnBounds))
    }
    /// The view's own element `info` as the modifiers on its own node change it, with what is under it. The modifiers
    /// a view carries sit on wrappers around it, so they are read by `container()` and the single element below, never
    /// here. A tap of one click adds the press before them, so that the actions a modifier names stand as named.
    func element(_ info: AccessibilityInfo) -> CollectedAccessibility {
      var intrinsic = info
      if isClickedOnce { intrinsic.actions.insert(.press) }
      return CollectedAccessibility(
        info: override.applied(to: intrinsic), children: childElements, actions: actions,
        removedTraits: override.removedTraits)
    }

    if let primitive = current.primitiveSpec {
      let interaction = interactionState(for: current, in: entry)
      var effectiveEnvironment = current.lastEnvironment
      effectiveEnvironment.appearsActive = interaction.appearsActive
      var intrinsic = primitive.accessibility(
        current.frame, effectiveEnvironment, interaction, textMeasurer)
      intrinsic.bounds = current.surfaceTransform.applied(to: intrinsic.bounds)
      return [element(intrinsic)]
    }

    if var intrinsic = current.intrinsicAccessibility {
      intrinsic.bounds = current.surfaceTransform.applied(to: intrinsic.bounds)
      return [element(intrinsic)]
    }

    /// `single` as the behavior of `accessibilityElement(children:)` has it: what is inside left out, and by `.combine`
    /// naming it where no modifier does.
    func behaving(_ single: CollectedAccessibility) -> CollectedAccessibility {
      var single = single
      switch override.childBehavior {
      case .ignore:
        single.children = []
      case .combine:
        if override.label == nil {
          let labels = CollectedAccessibility.labels(in: single.children)
          if !labels.isEmpty { single.info.label = labels.joined(separator: ", ") }
        }
        single.children = []
      case .contain, nil:
        break
      }
      return single
    }

    if isClickedOnce {
      let button = AccessibilityInfo(
        role: .button, label: "", value: nil, bounds: current.drawnBounds)
      return [behaving(element(button))]
    }

    guard !override.isEmpty else { return childElements }
    if override.childBehavior == .contain {
      return [
        CollectedAccessibility(
          info: container(), children: childElements, actions: actions,
          removedTraits: override.removedTraits)
      ]
    }

    var single: CollectedAccessibility
    if childElements.count == 1,
      override.role == nil || override.role == childElements[0].info.role
    {
      single = childElements[0]
      single.removedTraits.formUnion(override.removedTraits)
      single.info = override.applied(to: single.info)
      single.info.traits.subtract(single.removedTraits)
      single.actions = actions.merged(over: single.actions)
    } else {
      single = CollectedAccessibility(
        info: container(), children: childElements, actions: actions,
        removedTraits: override.removedTraits)
    }
    return [behaving(single)]
  }
}

/// One element of a surface's accessibility tree as `ViewGraph` collects it: what a reader is told of it, what is under
/// it, and the actions `accessibilityAction(named:_:)` gave its view, by name.
@MainActor
struct CollectedAccessibility {
  var info: AccessibilityInfo
  var children: [CollectedAccessibility] = []
  var actions: [CustomAccessibilityAction] = []
  /// The traits the modifiers read into this element so far took from it, which those around a wrapper that lays it
  /// out do not add back.
  var removedTraits: AccessibilityTraits = []

  var node: AccessibilityNode {
    AccessibilityNode(info: info, children: children.map(\.node))
  }

  /// The labels of `elements` and of what is under each, in order, the empty ones left out.
  static func labels(in elements: [CollectedAccessibility]) -> [String] {
    elements.flatMap {
      ($0.info.label.isEmpty ? [] : [$0.info.label]) + labels(in: $0.children)
    }
  }
}

@MainActor
private func viewsAreEqual<V>(_ lhs: V, _ rhs: Any) -> Bool {
  guard let lhsEquatable = lhs as? any Equatable else { return false }
  return openViewEquatable(lhsEquatable, rhs)
}

@MainActor
private func openViewEquatable<T: Equatable>(_ lhs: T, _ rhs: Any) -> Bool {
  guard let rhsTyped = rhs as? T else { return false }
  return lhs == rhsTyped
}

// MARK: - Built-in Structural and Modifier Reconciliation

extension EmptyView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

extension Color: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let color = self
    node.layoutSpec = .leaf { proposal in
      let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 10, height: 10))
      return Size(width: max(0, size.width), height: max(0, size.height))
    }
    node.paintSpec = .leaf { frame in
      [.fillRect(frame, color)]
    }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

extension TupleView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    var index = 0
    for child in repeat each value {
      graph.reconcileChild(
        child,
        at: .tupleIndex(index),
        of: node,
        environment: environment,
        activeKeys: &activeKeys)
      index += 1
    }
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension ConditionalView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    switch self {
    case .first(let content):
      graph.reconcileChild(
        content,
        at: .conditionalBranch(true),
        of: node,
        environment: environment,
        activeKeys: &activeKeys)
    case .second(let content):
      graph.reconcileChild(
        content,
        at: .conditionalBranch(false),
        of: node,
        environment: environment,
        activeKeys: &activeKeys)
    }
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension Optional: GraphReconcilable where Wrapped: View {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    if let wrapped = self {
      graph.reconcileChild(
        wrapped,
        at: .optionalPresent,
        of: node,
        environment: environment,
        activeKeys: &activeKeys)
    }
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension Group: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension ForEach: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    var seenCounts: [AnyHashable: Int] = [:]
    for element in data {
      let rawID = AnyHashable(idForElement(element))
      let occurrence = seenCounts[rawID, default: 0]
      seenCounts[rawID] = occurrence + 1
      let childView = contentForElement(element)
      graph.reconcileChild(
        childView,
        at: .forEach(rawID, occurrence),
        of: node,
        environment: environment,
        activeKeys: &activeKeys)
    }
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension ViewModifierContent: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    reconcileWrappedContent(node, graph, environment)
  }
}

extension ModifiedContent: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var slotIndex = 0
    graph.bindDynamicProperties(of: modifier, to: node, slotIndex: &slotIndex)
    let shown = graph.animated(modifier, on: node)
    let wrapped = content
    let placeholder = ViewModifierContent<Modifier> { placeholderNode, targetGraph, targetEnv in
      var placeholderKeys: [ChildSlotKey] = []
      targetGraph.reconcileChild(
        wrapped,
        at: .single,
        of: placeholderNode,
        environment: targetEnv,
        activeKeys: &placeholderKeys)
      targetGraph.finalizeChildren(of: placeholderNode, activeKeys: placeholderKeys)
    }
    let body = graph.evaluateObserved(for: node) {
      shown.body(content: placeholder)
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      body,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension EquatableView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension IDView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .explicitID(AnyHashable(id)),
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension LifecycleView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.onDisappearAction = onDisappearAction
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
    if !node.hasFiredAppear {
      node.hasFiredAppear = true
      if let onAppearAction {
        graph.enqueueAppear(onAppearAction)
      }
    }
  }
}

/// The value a node keeps from its last reconcile, or `nil` where it has none yet. `stored as? Value` is not that: for an
/// Optional `Value`, it casts the absence of a value to the value `nil`.
internal func lastValue<Value>(_ stored: Any?, as type: Value.Type) -> Value? {
  guard let stored else { return nil }
  return stored as? Value
}

extension OnChangeView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)

    if let previous = lastValue(node.lastOnChangeValue, as: Value.self) {
      if previous != value {
        node.lastOnChangeValue = value
        let callback = action
        let newValue = value
        graph.enqueueAppear {
          callback(previous, newValue)
        }
      }
    } else {
      node.lastOnChangeValue = value
      if initial {
        let callback = action
        let currentValue = value
        graph.enqueueAppear {
          callback(currentValue, currentValue)
        }
      }
    }
  }
}

extension TaskView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)

    let shouldStart: Bool
    if let previousID = lastValue(node.lastTaskID, as: ID.self) {
      shouldStart = previousID != id
    } else {
      shouldStart = true
    }

    if shouldStart {
      node.activeTask?.cancel()
      node.lastTaskID = id
      let taskAction = action
      node.activeTask = Task(priority: priority) { @MainActor in
        await taskAction()
      }
    }
  }
}

extension EnvironmentModifierView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var updated = environment
    transform(&updated)
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: updated,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension AccessibilityModifierView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.accessibilityOverride = override
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content,
      at: .single,
      of: node,
      environment: environment,
      activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

extension AccessibilityActionView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.customAccessibilityActions = [CustomAccessibilityAction(name: name, handler: handler)]
    node.accessibilityOverride = AccessibilityOverride(customActions: [name])
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}
