// MARK: - Gestures

/// A gesture a view recognizes by `.gesture(_:)` or `.simultaneousGesture(_:)`, which gives its actions a value as it
/// changes and as it ends. The graph recognizes `TapGesture` and `DragGesture`; a gesture of any other type stops the
/// program where the modifier builds the view.
public protocol Gesture {
  /// What the gesture gives its actions.
  associatedtype Value
}

/// A gesture that ends when the view is clicked `count` times in a row: each click released inside the view, and made
/// within `PointerConfiguration.doubleClickInterval` seconds and `doubleClickMaxDistance` points of the one before, as
/// a double click is. It gives its action no value.
@MainActor
public struct TapGesture: Gesture {
  /// The clicks in a row that end the gesture, one or more.
  public var count: Int
  /// What `onEnded(_:)` gave to run as the gesture ends, the first given first.
  private var onEndedActions: [@MainActor (Value) -> Void]

  public init(count: Int = 1) {
    self.count = Self.checkedCount(count)
    self.onEndedActions = []
  }

  public typealias Value = Void

  /// The gesture with `action` to run as it ends, after those given to it before.
  public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> TapGesture {
    var ended = self
    ended.onEndedActions.append(action)
    return ended
  }

  /// `count` where a click count is one or more, and a stop naming the gesture where it is not.
  internal nonisolated static func checkedCount(_ count: Int) -> Int {
    guard count >= 1 else {
      fatalError(
        "PortableSwiftUI: a tap gesture was given a count of \(count), and takes one click or more."
      )
    }
    return count
  }
}

/// A gesture that follows the pointer once it has moved `minimumDistance` points from where the primary button was
/// pressed on the view, until the button is released or the press cancelled, giving its actions the pointer's place in
/// `coordinateSpace`. Below that distance nothing is told: neither `onChanged(_:)` nor `onEnded(_:)` runs.
@MainActor
public struct DragGesture: Gesture {
  /// Where the pointer is at one moment of a drag, in the gesture's coordinate space.
  public struct Value: Hashable, Sendable {
    /// Where the pointer is.
    public var location: Point
    /// Where the primary button was pressed.
    public var startLocation: Point
    /// How far the pointer is from where the drag started: `location` less `startLocation`.
    public var translation: Size {
      Size(width: location.x - startLocation.x, height: location.y - startLocation.y)
    }
    /// Where the pointer would be were the drag to end now. This library projects no velocity, so it is `location`.
    public var predictedEndLocation: Point
    /// The time of the pointer event, in seconds as the event gives it.
    public var time: Double

    public init(location: Point, startLocation: Point, predictedEndLocation: Point, time: Double) {
      self.location = location
      self.startLocation = startLocation
      self.predictedEndLocation = predictedEndLocation
      self.time = time
    }
  }

  /// How far the pointer moves from the press, in points on the surface, before the drag begins.
  public var minimumDistance: Double
  /// The space `location`, `startLocation` and `predictedEndLocation` are in.
  public var coordinateSpace: CoordinateSpace
  /// What `onChanged(_:)` gave to run at each change, the first given first.
  private var onChangedActions: [@MainActor (Value) -> Void]
  /// What `onEnded(_:)` gave to run as the gesture ends, the first given first.
  private var onEndedActions: [@MainActor (Value) -> Void]

  public init(minimumDistance: Double = 10, coordinateSpace: CoordinateSpace = .local) {
    self.minimumDistance = minimumDistance
    self.coordinateSpace = coordinateSpace
    self.onChangedActions = []
    self.onEndedActions = []
  }

  /// The gesture with `action` to run at each change of the pointer's place, after those given to it before.
  public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
    var changed = self
    changed.onChangedActions.append(action)
    return changed
  }

  /// The gesture with `action` to run as it ends, with the pointer's last place, after those given to it before.
  public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
    var ended = self
    ended.onEndedActions.append(action)
    return ended
  }
}

// MARK: - What the graph recognizes

/// A gesture the graph recognizes on a node: `TapGesture` and `DragGesture`, with whatever `onChanged(_:)` and
/// `onEnded(_:)` gave them.
@MainActor
internal protocol GraphGesture: Gesture {
  /// What the graph listens for on the node, and what it runs.
  func recognizer() -> GestureRecognizer
}

/// What the graph listens for on a node for one gesture, whatever the gesture's type, and what it runs.
internal enum GestureRecognizer {
  case tap(TapGestureRecognizer)
  case drag(DragGestureRecognizer)
}

/// A click `count` times in a row, each released inside the view: `onEnded` gets the place of the last one in
/// `coordinateSpace`.
internal struct TapGestureRecognizer {
  var count: Int
  var coordinateSpace: CoordinateSpace
  var onEnded: @MainActor (Point) -> Void

  init(
    count: Int, coordinateSpace: CoordinateSpace,
    onEnded: @escaping @MainActor (Point) -> Void
  ) {
    self.count = TapGesture.checkedCount(count)
    self.coordinateSpace = coordinateSpace
    self.onEnded = onEnded
  }
}

/// The pointer moving `minimumDistance` points from the press on the view, in points on the surface, then following it
/// until the release or the cancel.
internal struct DragGestureRecognizer {
  var minimumDistance: Double
  var coordinateSpace: CoordinateSpace
  var onChanged: @MainActor (DragGesture.Value) -> Void
  var onEnded: @MainActor (DragGesture.Value) -> Void
}

extension TapGesture: GraphGesture {
  func recognizer() -> GestureRecognizer {
    let actions = onEndedActions
    return .tap(
      TapGestureRecognizer(count: count, coordinateSpace: .local) { _ in
        for action in actions { action(()) }
      })
  }
}

extension DragGesture: GraphGesture {
  func recognizer() -> GestureRecognizer {
    let changed = onChangedActions
    let ended = onEndedActions
    return .drag(
      DragGestureRecognizer(
        minimumDistance: minimumDistance,
        coordinateSpace: coordinateSpace,
        onChanged: { value in for action in changed { action(value) } },
        onEnded: { value in for action in ended { action(value) } }))
  }
}

/// The primary press in progress on a surface, as `ViewGraph.sendPointerEvent(surface:_:)` began it at the press: where
/// that was made, and the recognizers of the gestures and the drag-and-drop it started, which it tells of the moves and
/// the release.
internal struct GesturePress {
  /// A tap gesture started under the press, waiting for a release inside its view and the `count`th click in a row.
  struct Tap {
    let node: Node
    let recognizer: TapGestureRecognizer
  }

  /// A drag gesture started under the press, following the pointer once it moved `minimumDistance`.
  struct Drag {
    let node: Node
    let recognizer: DragGestureRecognizer
    /// Where the press was made, in the gesture's coordinate space.
    let startLocation: Point
    var isActive = false
    /// The value of the last change told; where the drag has not begun, the press itself.
    var lastValue: DragGesture.Value

    /// The drag of the press made at surface `position` at `time`.
    @MainActor
    init(
      node: Node, recognizer: DragGestureRecognizer, at position: Point, time: Double,
      in graph: ViewGraph
    ) {
      self.node = node
      self.recognizer = recognizer
      let startLocation = graph.surfacePoint(position, in: recognizer.coordinateSpace, of: node)
      self.startLocation = startLocation
      self.isActive = false
      self.lastValue = DragGesture.Value(
        location: startLocation,
        startLocation: startLocation,
        predictedEndLocation: startLocation,
        time: time)
    }

    /// The value for the pointer at surface `position` at `time`.
    @MainActor
    func value(at position: Point, time: Double, in graph: ViewGraph) -> DragGesture.Value {
      let location = graph.surfacePoint(position, in: recognizer.coordinateSpace, of: node)
      return DragGesture.Value(
        location: location,
        startLocation: startLocation,
        predictedEndLocation: location,
        time: time)
    }
  }

  /// What tells one press from another, for a pass that calls out and then reads the press anew.
  final class Identity {}

  let identity = Identity()
  /// Where the press was made, on the surface.
  let startLocation: Point
  var taps: [Tap] = []
  var drags: [Drag] = []
  var dragAndDrop: DragAndDropSession?

  var isEmpty: Bool { taps.isEmpty && drags.isEmpty && dragAndDrop == nil }

  /// How far the pointer at surface `position` is from the press, squared.
  func squaredDistance(fromPressAt position: Point) -> Double {
    let dx = position.x - startLocation.x
    let dy = position.y - startLocation.y
    return dx * dx + dy * dy
  }
}

/// The clicks in a row made on the innermost tap gesture a press started, for the `count` of a tap gesture: the node,
/// and the time, the place and the number of the last click.
internal struct TapStreak {
  let node: Node
  let time: Double
  let position: Point
  let count: Int
}

extension Node {
  /// Whether the node is on screen now: mounted, neither leaving nor hidden, under ancestors that are neither.
  var isShown: Bool {
    guard isMounted, !isFrozen, !isHiddenMounted else { return false }
    return parent?.isShown ?? true
  }

  /// Whether the node is `other` or is under it.
  func isAtOrUnder(_ other: Node) -> Bool {
    var current: Node? = self
    while let node = current {
      if node === other { return true }
      current = node.parent
    }
    return false
  }

  /// Whether the node takes a press on it as its own, so that a gesture around the view yields to it: a control, a view
  /// with `onTapGesture(perform:)`, or a view with a gesture that is not simultaneous. In the hit tree such a node
  /// takes the press, so that a view with `onTapGesture` around it is not clicked.
  var isPressTaker: Bool {
    primitiveSpec != nil || tapAction != nil || (gestureRecognizer != nil && !isSimultaneousGesture)
  }
}

// MARK: - Coordinate spaces

extension ViewGraph {
  /// The surface point `point` in `space`, the space `GeometryProxy.frame(in:)` places `node` in. `.global` is the
  /// surface's own. `.local` is the view's own, its origin at the view's and its points unscaled by a `.scaleEffect`
  /// inside it, as `SecondaryClickPlaces.viewLocalPoint` is. `.named` is the space a `.coordinateSpace(name:)` on the
  /// nearest view around names, whose origin that view is drawn at on the surface and whose points a `.scaleEffect`
  /// leaves unscaled; a name no view around carries gives the surface's.
  internal func surfacePoint(_ point: Point, in space: CoordinateSpace, of node: Node) -> Point {
    switch space {
    case .global:
      return point
    case .local:
      let drawn = node.drawnNode
      let layout = drawn.surfaceTransform.unapplied(to: point)
      return Point(x: layout.x - drawn.frame.x, y: layout.y - drawn.frame.y)
    case .namedSpace(let name):
      return geometryProxy(of: node).point(drawnAt: point, inNamed: name)
    }
  }
}

// MARK: - Gesture views

/// A view that has the graph recognize a gesture on what it stands aside for, as `.gesture(_:)` and
/// `.simultaneousGesture(_:)` do, and `onTapGesture(count:coordinateSpace:perform:)`, which is a tap gesture. It lays
/// its `content` out and draws it as without it. Assistive technology reads it as `Node.isClickedOnce` says.
@MainActor
struct GestureView<Content: View>: View {
  var content: Content
  var recognizer: GestureRecognizer
  var isSimultaneous: Bool

  var body: Never {
    fatalError("PortableSwiftUI: GestureView is reconciled directly by ViewGraph.")
  }
}

extension GestureView: ContentWrappingView {}

extension GestureView: GraphReconcilable {
  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.gestureRecognizer = recognizer
    node.isSimultaneousGesture = isSimultaneous
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// What the graph recognizes for `gesture`, and a stop naming it where it is of a type the graph knows not.
@MainActor
private func recognizedGesture<G: Gesture>(_ gesture: G) -> GestureRecognizer {
  guard let known = gesture as? any GraphGesture else {
    fatalError(
      "PortableSwiftUI: .gesture(_:) and .simultaneousGesture(_:) take a TapGesture or a DragGesture, with onChanged(_:) and onEnded(_:) on it; a gesture of type \(type(of: gesture)) is neither. Write the gesture as one of those two."
    )
  }
  return known.recognizer()
}

// MARK: - Gesture modifiers

extension View {
  /// Runs `action` with the place of each click on this view, in `coordinateSpace`, once `count` clicks in a row are
  /// made on it, each released inside it and within the interval and the distance a double click is made in
  /// (`PointerConfiguration`). The place is as `onContinuousHover(coordinateSpace:perform:)` gives it.
  ///
  /// The view takes the press as `onTapGesture(perform:)` makes it: a control or a view with a tap inside takes the
  /// click alone, and a view with `onTapGesture` around this one is not clicked by it. A tap of one click here and a
  /// gesture of several around it do not both run; `simultaneousGesture(_:)` runs alongside.
  public func onTapGesture(
    count: Int = 1,
    coordinateSpace: CoordinateSpace = .local,
    perform action: @escaping @MainActor (Point) -> Void
  ) -> some View {
    GestureView(
      content: self,
      recognizer: .tap(
        TapGestureRecognizer(count: count, coordinateSpace: coordinateSpace, onEnded: action)),
      isSimultaneous: false)
  }

  /// Runs `action` once `count` clicks in a row are made on this view, as `onTapGesture(count:coordinateSpace:perform:)`
  /// does, without the place of the click.
  public func onTapGesture(count: Int, perform action: @escaping @MainActor () -> Void) -> some View
  {
    onTapGesture(count: count, coordinateSpace: .local) { _ in action() }
  }

  /// Has the graph recognize `gesture` on this view: a `TapGesture` or a `DragGesture`, with `onChanged(_:)` and
  /// `onEnded(_:)` on it. The view takes the press as `onTapGesture(perform:)` makes it, and the gesture yields to what
  /// takes the press inside the view, where it does not run: a control, a view with `onTapGesture`, or a view with a
  /// gesture of its own that is not simultaneous. `simultaneousGesture(_:)` runs alongside all of them.
  public func gesture<T: Gesture>(_ gesture: T) -> some View {
    GestureView(content: self, recognizer: recognizedGesture(gesture), isSimultaneous: false)
  }

  /// Has the graph recognize `gesture` on this view as `gesture(_:)` does, alongside whatever takes the press inside it:
  /// the controls and the views with `onTapGesture` there are clicked as without it. So a row or a button is clicked
  /// once by `onTapGesture` and a `TapGesture(count: 2)` here ends at the second click, neither stealing the other.
  public func simultaneousGesture<T: Gesture>(_ gesture: T) -> some View {
    GestureView(content: self, recognizer: recognizedGesture(gesture), isSimultaneous: true)
  }
}

// MARK: - The gesture pass

extension ViewGraph {
  /// Brings the gestures and the drag-and-drop of `entry` in step with `event` over the content `hitRoot`. A press of
  /// the primary button starts the recognizers of the gestures on the frontmost views under it and the drag-and-drop of
  /// an `.onDrag` among them; a move tells the drags and retargets the drag-and-drop; the release ends the drags with
  /// the pointer's last place, ends the taps that made their count of clicks and drops the drag-and-drop; a cancel ends
  /// the drags with the value of their last change, tells no tap and drops nothing. A press or a release of another
  /// button changes nothing, and a leave ends no press, as the dispatcher keeps the one it has: it only takes the
  /// drag-and-drop's target away, the pointer being over nothing.
  func updateGestures(with event: PointerEvent, in entry: SurfaceEntry, hitRoot: Node) {
    switch event {
    case .down(.primary, let position, let timestamp):
      beginGesturePress(at: position, time: timestamp, in: entry, hitRoot: hitRoot)
    case .move(let position, let timestamp):
      moveGesturePress(to: position, time: timestamp, in: entry, hitRoot: hitRoot)
    case .up(.primary, let position, let timestamp):
      endGesturePress(at: position, time: timestamp, in: entry, hitRoot: hitRoot)
    case .cancel:
      cancelGesturePress(in: entry)
    case .leave:
      leaveGesturePress(in: entry)
    case .down, .up:
      break
    }
  }

  /// Starts a press made at `position`: the gestures on the frontmost nodes under it that are not yielded to what takes
  /// the press inside them, and the drag-and-drop of the innermost `.onDrag` among them. A press the surface already has
  /// is kept, as the dispatcher keeps the one it captured.
  private func beginGesturePress(
    at position: Point, time: Double, in entry: SurfaceEntry, hitRoot: Node
  ) {
    guard entry.gesturePress == nil else { return }
    let path = frontmostNodes(at: position, in: hitRoot)
    let firstTaker = path.firstIndex { $0.isPressTaker }
    var press = GesturePress(startLocation: position)
    for (index, node) in path.enumerated() {
      guard let recognizer = node.gestureRecognizer else { continue }
      if !node.isSimultaneousGesture && index != firstTaker { continue }
      switch recognizer {
      case .tap(let tap):
        press.taps.append(GesturePress.Tap(node: node, recognizer: tap))
      case .drag(let drag):
        press.drags.append(
          GesturePress.Drag(node: node, recognizer: drag, at: position, time: time, in: self))
      }
    }
    if let source = dragSource(in: path) {
      press.dragAndDrop = DragAndDropSession(
        source: source.node, giveItem: source.giveItem, startLocation: position)
    }
    // A click that starts no tap gesture comes between the clicks of a streak, which ends there.
    if press.taps.isEmpty { entry.tapStreak = nil }
    guard !press.isEmpty else { return }
    entry.gesturePress = press
    // A drag of no distance has begun as the press is made.
    tellDrags(at: position, time: time, of: press.identity, in: entry)
  }

  /// Tells each drag of the press in progress of the pointer at `position`, beginning it where the pointer has moved
  /// `minimumDistance` from the press, and moves the drag-and-drop of the press.
  private func moveGesturePress(
    to position: Point, time: Double, in entry: SurfaceEntry, hitRoot: Node
  ) {
    guard let identity = entry.gesturePress?.identity else { return }
    tellDrags(at: position, time: time, of: identity, in: entry)
    moveDragAndDrop(to: position, of: identity, in: entry, hitRoot: hitRoot)
  }

  /// Tells the drags of the press `identity` of `entry` that have begun, or begin at `position`, of the pointer there. An
  /// `onChanged` may cancel or change the press, so the press is read anew after each and written before each.
  private func tellDrags(
    at position: Point, time: Double, of identity: GesturePress.Identity, in entry: SurfaceEntry
  ) {
    for node in entry.gesturePress(identity)?.drags.map(\.node) ?? [] {
      guard let press = entry.gesturePress(identity),
        let index = press.drags.firstIndex(where: { $0.node === node }), node.isShown
      else { continue }
      var drag = press.drags[index]
      if !drag.isActive {
        let minimum = max(0, drag.recognizer.minimumDistance)
        guard press.squaredDistance(fromPressAt: position) >= minimum * minimum else { continue }
        drag.isActive = true
      }
      let value = drag.value(at: position, time: time, in: self)
      drag.lastValue = value
      entry.gesturePress?.drags[index] = drag
      drag.recognizer.onChanged(value)
    }
  }

  /// Ends the press in progress at `position`: each drag with the pointer's place there, the taps that made their count
  /// of clicks, and the drag-and-drop, dropped where the pointer is.
  private func endGesturePress(
    at position: Point, time: Double, in entry: SurfaceEntry, hitRoot: Node
  ) {
    guard let press = entry.gesturePress else { return }
    entry.gesturePress = nil
    for drag in press.drags where drag.isActive && drag.node.isShown {
      drag.recognizer.onEnded(drag.value(at: position, time: time, in: self))
    }
    endTaps(of: press, at: position, time: time, in: entry, hitRoot: hitRoot)
    if let dragAndDrop = press.dragAndDrop {
      endDragAndDrop(dragAndDrop, at: position, hitRoot: hitRoot)
    }
  }

  /// Ends the taps of the press released at `position` inside their views: those whose `count` is the number of the
  /// click in a row made on the innermost of them run, with the place of the click in their coordinate space.
  private func endTaps(
    of press: GesturePress, at position: Point, time: Double, in entry: SurfaceEntry, hitRoot: Node
  ) {
    // A view is released inside where it or a view in it draws the point, as `appendFrontmostNodes` takes a press.
    let inside = nodes(at: position, in: hitRoot) { _ in true }
    let taps = press.taps.filter { tap in
      tap.node.isShown && inside.contains { $0.isAtOrUnder(tap.node) }
    }
    guard let innermost = taps.first else {
      entry.tapStreak = nil
      return
    }
    let configuration = entry.pointerDispatcher.configuration
    // The streak wraps at the dispatcher's click count, or at the largest count a tap here waits for.
    let longestStreak = taps.reduce(configuration.maxClickCount) { max($0, $1.recognizer.count) }
    var count = 1
    if let streak = entry.tapStreak, streak.node === innermost.node, time >= streak.time,
      time - streak.time <= configuration.doubleClickInterval
    {
      let dx = position.x - streak.position.x
      let dy = position.y - streak.position.y
      let maxDistance = configuration.doubleClickMaxDistance
      if dx * dx + dy * dy <= maxDistance * maxDistance {
        count = streak.count >= longestStreak ? 1 : streak.count + 1
      }
    }
    entry.tapStreak = TapStreak(node: innermost.node, time: time, position: position, count: count)
    for tap in taps where tap.recognizer.count == count {
      tap.recognizer.onEnded(
        surfacePoint(position, in: tap.recognizer.coordinateSpace, of: tap.node))
    }
  }

  /// Cancels the press in progress: each drag ends with the value of its last change, no tap runs, and the
  /// drag-and-drop drops nothing.
  private func cancelGesturePress(in entry: SurfaceEntry) {
    guard let press = entry.gesturePress else { return }
    entry.gesturePress = nil
    entry.tapStreak = nil
    for drag in press.drags where drag.isActive && drag.node.isShown {
      drag.recognizer.onEnded(drag.lastValue)
    }
    if let dragAndDrop = press.dragAndDrop { untarget(dragAndDrop) }
  }

  /// Takes the target away from the drag-and-drop of the press in progress, the pointer having left the surface; the
  /// press goes on until its release or its cancel.
  private func leaveGesturePress(in entry: SurfaceEntry) {
    guard let identity = entry.gesturePress?.identity else { return }
    untarget(identity, in: entry)
  }

  /// Brings the press in progress in step with the tree as laid out: a recognizer whose view is no longer shown hears
  /// nothing more and is dropped, a drag-and-drop whose source is gone ends, and the one in progress tells targeted the
  /// matching drop target under the pointer now, as the tree may have moved under it.
  func reconcileGesturePress(in entry: SurfaceEntry, root: Node) {
    if let streak = entry.tapStreak, !streak.node.isShown { entry.tapStreak = nil }
    guard var press = entry.gesturePress else { return }
    press.taps.removeAll { !$0.node.isShown }
    press.drags.removeAll { !$0.node.isShown }
    var ended: DragAndDropSession?
    if let dragAndDrop = press.dragAndDrop, !dragAndDrop.source.isShown {
      ended = dragAndDrop
      press.dragAndDrop = nil
    }
    entry.gesturePress = press.isEmpty ? nil : press
    if let ended {
      untarget(ended)
      return
    }
    guard let dragAndDrop = press.dragAndDrop else { return }
    if let targeted = dragAndDrop.targeted, !targeted.isShown {
      untarget(press.identity, in: entry)
    }
    if dragAndDrop.isActive, let position = entry.pointerPosition {
      let hitRoot = activePresentations(in: root).last?.content ?? root
      retarget(
        press.identity, in: entry,
        to: dropTarget(at: position, in: hitRoot, for: dragAndDrop.items))
    }
  }

  /// Ends what the press in progress of `entry` started at or under `node`, which is unmounted: the recognizers there
  /// hear nothing more and are dropped, a drag-and-drop whose source is there ends, and the target it told targeted
  /// there is told no more.
  func forgetGesturePress(under node: Node, in entry: SurfaceEntry) {
    if let streak = entry.tapStreak, streak.node.isAtOrUnder(node) { entry.tapStreak = nil }
    guard var press = entry.gesturePress else { return }
    press.taps.removeAll { $0.node.isAtOrUnder(node) }
    press.drags.removeAll { $0.node.isAtOrUnder(node) }
    var ended: DragAndDropSession?
    if let dragAndDrop = press.dragAndDrop, dragAndDrop.source.isAtOrUnder(node) {
      ended = dragAndDrop
      press.dragAndDrop = nil
    }
    entry.gesturePress = press.isEmpty ? nil : press
    if let ended {
      untarget(ended)
    } else if let targeted = press.dragAndDrop?.targeted, targeted.isAtOrUnder(node) {
      untarget(press.identity, in: entry)
    }
  }
}

// MARK: - Continuous hover

/// Whether the pointer is over a view and where, as `onContinuousHover(coordinateSpace:perform:)` tells the view.
public enum HoverPhase: Hashable, Sendable {
  /// The pointer is over the view, at the point, in the coordinate space the modifier names.
  case active(Point)
  /// The pointer left the view, or the view went away from under it.
  case ended
}

/// What `.onContinuousHover` on a node's view is told of the pointer over the view.
internal struct ContinuousHoverAction {
  var coordinateSpace: CoordinateSpace
  var action: @MainActor (HoverPhase) -> Void
}

/// A view that is told of the pointer over what it stands aside for, as `onContinuousHover(coordinateSpace:perform:)`
/// says. It lays its `content` out, draws it and reads it to assistive technology as without it.
@MainActor
struct ContinuousHoverView<Content: View>: View {
  var content: Content
  var hover: ContinuousHoverAction

  var body: Never {
    fatalError("PortableSwiftUI: ContinuousHoverView is reconciled directly by ViewGraph.")
  }
}

extension ContinuousHoverView: ContentWrappingView {}

extension ContinuousHoverView: GraphReconcilable {
  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.continuousHoverAction = hover
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  /// Tells `action` where the pointer is over this view as it comes over it and as it moves over it, in
  /// `coordinateSpace` as `onTapGesture(count:coordinateSpace:perform:)` gives the place of a click, and tells it
  /// `.ended` as the pointer leaves the view, leaves the surface, or is cancelled, and when the view goes away or is
  /// no longer under the pointer. The pointer is over the view as `.onHover(perform:)` says: a control or a view with
  /// `onTapGesture` inside hides nothing from it, views nested one in another are each told, a disabled view and the
  /// part of a view a clip takes off are not hovered, and a view that went away is told nothing more.
  public func onContinuousHover(
    coordinateSpace: CoordinateSpace = .local,
    perform action: @escaping @MainActor (HoverPhase) -> Void
  ) -> some View {
    ContinuousHoverView(
      content: self,
      hover: ContinuousHoverAction(coordinateSpace: coordinateSpace, action: action))
  }
}
