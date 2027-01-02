/// Where `.offset` and `.scaleEffect` draw what is inside them: each axis scaled, then moved, from the space the content
/// is laid out in to the one around it.
internal struct VisualTransform: Hashable, Sendable {
  var scaleX = 1.0
  var scaleY = 1.0
  var translationX = 0.0
  var translationY = 0.0

  static let identity = VisualTransform()

  init() {}

  init(offsetX: Double, y: Double) {
    translationX = offsetX
    translationY = y
  }

  /// A scale that leaves `anchor` where it is.
  init(scaleX: Double, y: Double, around anchor: Point) {
    self.scaleX = scaleX
    scaleY = y
    translationX = anchor.x - anchor.x * scaleX
    translationY = anchor.y - anchor.y * y
  }

  /// The transform of a space that `inner` draws into this one's.
  func containing(_ inner: VisualTransform) -> VisualTransform {
    var combined = VisualTransform()
    combined.scaleX = scaleX * inner.scaleX
    combined.scaleY = scaleY * inner.scaleY
    combined.translationX = translationX + scaleX * inner.translationX
    combined.translationY = translationY + scaleY * inner.translationY
    return combined
  }

  /// The rectangle `rect` is drawn in, its width and height not negative where a scale is.
  func applied(to rect: Rect) -> Rect {
    let width = rect.width * scaleX
    let height = rect.height * scaleY
    return Rect(
      x: rect.x * scaleX + translationX + min(0, width),
      y: rect.y * scaleY + translationY + min(0, height),
      width: abs(width),
      height: abs(height))
  }

  /// How far apart two points are that are drawn `distance` apart, an axis scaled by 0 taken as not scaled.
  func unscaled(_ distance: Point) -> Point {
    Point(
      x: distance.x / (scaleX == 0 ? 1 : scaleX), y: distance.y / (scaleY == 0 ? 1 : scaleY))
  }

  /// The point drawn at `point`. An axis scaled by 0 draws every point at one place, and is taken as not scaled.
  func unapplied(to point: Point) -> Point {
    Point(
      x: (point.x - translationX) / (scaleX == 0 ? 1 : scaleX),
      y: (point.y - translationY) / (scaleY == 0 ? 1 : scaleY))
  }
}

/// A number a modifier draws its content by, which an animation moves to its target.
internal enum AnimatedProperty: String {
  case opacity
  case offsetX
  case offsetY
  case scaleX
  case scaleY
  /// How far the `animatableData` of the node's view is from the value its animation started at, 0, to its target, 1.
  case animatableData
}

/// What a node's last reconcile set an `AnimatedProperty` to, and the track that moves it there where one ever did.
internal struct AnimatedValue {
  var target: Double
  var trackID: AnimationTrackID?
}

extension ViewGraph {
  /// Sets `property` of `node` to `target`: at once where the node has none yet, and else with the animation of the
  /// transaction in force, from the value on screen. The target it has already leaves it, and its animation, alone.
  internal func setAnimatedValue(_ property: AnimatedProperty, to target: Double, of node: Node) {
    guard let previous = node.animatedValues[property], let entry = surfaces[node.surfaceID] else {
      node.animatedValues[property] = AnimatedValue(target: target)
      return
    }
    guard previous.target != target else { return }

    let origin = entry.displayedValue(of: previous)
    guard let animation = Transaction.current.effectiveAnimation,
      origin.isFinite, target.isFinite
    else {
      if let trackID = previous.trackID { entry.modifierTicker.cancel(id: trackID) }
      node.animatedValues[property] = AnimatedValue(target: target, trackID: previous.trackID)
      return
    }
    let trackID =
      previous.trackID ?? AnimationTrackID("\(node.id.rawValue).\(property.rawValue)")
    node.animatedValues[property] = AnimatedValue(target: target, trackID: trackID)
    startModifierTrack(trackID, from: origin, to: target, animation: animation, in: entry)
  }

  /// Starts a track of `entry`'s `modifierTicker`, and wakes the host to tick it where the surface was at rest.
  internal func startModifierTrack(
    _ trackID: AnimationTrackID, from: Double, to target: Double, animation: Animation,
    in entry: SurfaceEntry
  ) {
    let wasAnimating = entry.isAnimating
    entry.modifierTicker.start(
      id: trackID, from: from, to: target, animation: animation, at: entry.clockForNewTrack())
    if !wasAnimating, entry.isAnimating { wakeHost() }
  }

  /// The value of `property` that `node` is drawn with now.
  internal func displayedValue(
    _ property: AnimatedProperty, of node: Node, in entry: SurfaceEntry
  ) -> Double {
    guard let value = node.animatedValues[property] else {
      fatalError(
        "PortableSwiftUI: node \(node.id.rawValue) is drawn by its \(property.rawValue), which its reconcile did not set."
      )
    }
    return entry.displayedValue(of: value)
  }

  /// Where `node` itself draws its children, or `nil` where it draws them in place.
  internal func ownTransform(of node: Node, in entry: SurfaceEntry) -> VisualTransform? {
    switch node.paintSpec {
    case .offset:
      return VisualTransform(
        offsetX: displayedValue(.offsetX, of: node, in: entry),
        y: displayedValue(.offsetY, of: node, in: entry))
    case .scale(let anchor):
      return VisualTransform(
        scaleX: displayedValue(.scaleX, of: node, in: entry),
        y: displayedValue(.scaleY, of: node, in: entry),
        around: anchor.point(in: node.frame))
    case .transition:
      return transitionLook(of: node, in: entry)?.transform
    default:
      return nil
    }
  }

  /// Records on every node at and under `node` where the surface draws it, `inherited` being where it draws `node`. What
  /// a node presents is over the surface, and is drawn where it is laid out.
  internal func applyVisualTransforms(
    from node: Node, inherited: VisualTransform, in entry: SurfaceEntry
  ) {
    node.surfaceTransform = inherited
    let inner = ownTransform(of: node, in: entry).map { inherited.containing($0) } ?? inherited
    for child in node.children {
      applyVisualTransforms(from: child, inherited: inner, in: entry)
    }
  }

  /// The bounds of what the offsets, scales and transitions at and under `node` draw elsewhere than where it is laid
  /// out, and of its exiting nodes, in the space `node` is laid out in; `nil` where there is none.
  internal func movedBounds(of node: Node, in entry: SurfaceEntry) -> Rect? {
    var moved: Rect?
    for child in node.shownChildren {
      guard let childMoved = movedBounds(of: child, in: entry) else { continue }
      moved = moved?.union(childMoved) ?? childMoved
    }
    for exiting in node.exitingNodes {
      let frame = exiting.node.frame
      let drawn = movedBounds(of: exiting.node, in: entry)?.union(frame) ?? frame
      moved = moved?.union(drawn) ?? drawn
    }
    if let transform = ownTransform(of: node, in: entry), transform != .identity {
      return transform.applied(to: moved?.union(node.frame) ?? node.frame)
    }
    if node.clipsChildren { return moved.flatMap { $0.intersection(node.frame) } }
    return moved
  }
}

extension Node {
  /// Whether the node cuts its children off at its frame.
  var clipsChildren: Bool {
    switch paintSpec {
    case .clipRect, .clipShape, .scrollClip: true
    default: false
    }
  }

  /// The node's frame where the surface draws it.
  var surfaceFrame: Rect { surfaceTransform.applied(to: frame) }

  /// The node's clip where the surface draws it, or `nil` where it has none.
  var surfaceClip: Rect? { clipsChildren ? surfaceFrame : nil }

  /// Where the surface draws what the node stands aside for, which is where it is pressed and read by assistive
  /// technology: a tap or a label set around an offset or a scale follows it as one set inside does.
  var drawnBounds: Rect { drawnNode.surfaceFrame }

  /// The node that draws what the node stands aside for: itself, or through the wrappers of one child each that lay
  /// nothing out and clip nothing, the one at the end of them, whose space is the one the node's content is laid out in.
  var drawnNode: Node {
    var drawn = self
    while case .transparent = drawn.layoutSpec, !drawn.clipsChildren, drawn.childOrder.count == 1,
      let onlyChild = drawn.childrenByKey[drawn.childOrder[0]],
      !onlyChild.isHiddenMounted
    {
      drawn = onlyChild
    }
    return drawn
  }
}

extension UnitPoint {
  func point(in frame: Rect) -> Point {
    Point(x: frame.x + frame.width * x, y: frame.y + frame.height * y)
  }
}

extension Rect {
  func union(_ other: Rect) -> Rect {
    let left = min(x, other.x)
    let top = min(y, other.y)
    return Rect(
      x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
  }

  /// What both rectangles cover, or `nil` where that has no area.
  func intersection(_ other: Rect) -> Rect? {
    let left = max(x, other.x)
    let top = max(y, other.y)
    let right = min(maxX, other.maxX)
    let bottom = min(maxY, other.maxY)
    guard right > left, bottom > top else { return nil }
    return Rect(x: left, y: top, width: right - left, height: bottom - top)
  }
}
