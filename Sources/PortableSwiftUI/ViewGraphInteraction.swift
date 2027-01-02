/// Pointer dispatch, keyboard focus ring, animation ticker, and node-count queries on `ViewGraph`.
extension ViewGraph {
  /// Dispatches a pointer event through the surface's `PointerDispatcher`, invoking matched
  /// `CustomPrimitiveView.handlePointer` handlers and primary `.onTapGesture` actions on `.clicked`. A press of the
  /// secondary button also runs the `onSecondaryClick` of the frontmost view around the press that has one, wherever a
  /// view inside takes the press as its own. A move, a press and a release tell each `.onHover` view whether the pointer
  /// is over it, a cancel and a leave tell each that it is not, and each `.onContinuousHover` view where it is or that
  /// it left; the gestures and the drag-and-drop the press started follow the event as `updateGestures(with:in:hitRoot:)`
  /// says. Marks the surface needing layout and wakes the host on hover or press transitions.
  ///
  /// The topmost presentation showing content takes the event first: one inside it reaches its controls alone; a
  /// press outside a popover dismisses it and nothing else sees it; a press on a sheet's scrim reaches nothing and
  /// leaves focus as it is.
  @discardableResult
  public func sendPointerEvent(surface id: SurfaceID, _ event: PointerEvent) -> [PointerAction] {
    guard let entry = surfaces[id], let root = entry.rootNode else { return [] }
    let topmost = activePresentations(in: root).last
    if let topmost, case .down = event, let position = pointerEventPosition(event),
      topmost.isPressOutsidePopover(at: position)
    {
      updateHover(with: event, in: entry, hitRoot: topmost.content)
      dismissPresentation(topmost.node)
      return []
    }
    let hitRoot = topmost?.content ?? root
    var tapActionsByID: [InteractionID: @MainActor () -> Void] = [:]
    var primitiveNodesByID: [InteractionID: Node] = [:]
    let target = buildHitTarget(
      for: hitRoot,
      tapActions: &tapActionsByID,
      primitiveNodes: &primitiveNodesByID)
    let tree = HitTestTree(roots: [target])

    let previousHovered = entry.pointerDispatcher.hoveredTarget
    let previousCaptured = entry.pointerDispatcher.capturedTarget
    let previousInside = entry.pointerDispatcher.isPointerInsideCapturedTarget
    let previousFocused = entry.focusManager.focusedID
    let wasUncaptured = previousCaptured == nil

    let actions = entry.pointerDispatcher.dispatch(event, in: tree)
    if wasUncaptured, case .down(.primary, let position, _) = event,
      !(topmost?.isOnScrim(at: position) ?? false)
    {
      if let hitID = tree.hitTest(position) {
        if let hitNode = primitiveNodesByID[hitID],
          let spec = hitNode.primitiveSpec,
          spec.isFocusable,
          spec.acceptsTextInput
        {
          _ = entry.focusManager.focus(hitID)
        }
      } else if !hitsDisabledControl(
        at: position, in: hitRoot, ancestorClip: nil, ancestorDisabled: false)
      {
        _ = entry.focusManager.clearFocus()
      }
    }
    // Before the field that was pressed handles it: the one that lost focus drops its composition first.
    if previousFocused != entry.focusManager.focusedID {
      notifyTextInputFocusEnded(for: previousFocused, in: entry)
      focusDidChange(in: entry)
    }
    deliverPointerActions(
      actions,
      primitiveNodes: primitiveNodesByID,
      tapActions: tapActionsByID)
    if case .down(.secondary, let position, _) = event,
      let target = secondaryClickTarget(at: position, in: hitRoot)
    {
      // The places are given in the space the view is laid out in, as a control is given the places it is pressed at,
      // in the view's own, from the origin of its frame, and in the surface's.
      let drawn = target.drawnNode
      let layoutPoint = drawn.surfaceTransform.unapplied(to: position)
      target.secondaryClickAction?(
        SecondaryClickPlaces(
          surfacePoint: position,
          layoutPoint: layoutPoint,
          viewLocalPoint: Point(x: layoutPoint.x - drawn.frame.x, y: layoutPoint.y - drawn.frame.y))
      )
    }
    updateHover(with: event, in: entry, hitRoot: hitRoot)
    updateGestures(with: event, in: entry, hitRoot: hitRoot)

    let stateChanged =
      previousHovered != entry.pointerDispatcher.hoveredTarget
      || previousCaptured != entry.pointerDispatcher.capturedTarget
      || previousInside != entry.pointerDispatcher.isPointerInsideCapturedTarget
      || previousFocused != entry.focusManager.focusedID
    if stateChanged {
      entry.needsLayout = true
      wakeHost()
    }
    return actions
  }

  /// The position a move, press or release event happened at; `nil` for a cancel or a leave.
  private func pointerEventPosition(_ event: PointerEvent) -> Point? {
    switch event {
    case .move(let position, _), .down(_, let position, _), .up(_, let position, _):
      return position
    case .cancel, .leave:
      return nil
    }
  }

  /// Dispatches a keyboard key to `surfaceID`. `Tab` and `Shift-Tab` advance focus around the
  /// surface's `FocusManager` ring. It is `sendKeyPress` of a key going down, so `.onKeyPress`, the focused
  /// `CustomPrimitiveView.handleKey`, the exit and delete commands and keyboard shortcuts are tried for other keys.
  @discardableResult
  public func sendKey(surface id: SurfaceID, _ key: PrimitiveKey, shift: Bool = false) -> Bool {
    sendKey(surface: id, key, modifiers: shift ? [.shift] : [])
  }

  /// Programmatically moves focus on `surfaceID` to `targetID` if it is focusable and enabled. The text input that
  /// loses focus is told so by `handleTextInputEnded()`.
  @discardableResult
  public func focusNode(surface id: SurfaceID, id targetID: InteractionID) -> Bool {
    guard let entry = surfaces[id] else { return false }
    let previousFocused = entry.focusManager.focusedID
    if let change = entry.focusManager.focus(targetID) {
      notifyTextInputFocusEnded(for: previousFocused, in: entry)
      focusDidChange(in: entry)
      entry.needsLayout = true
      wakeHost()
      return change.current == targetID
    }
    return entry.focusManager.focusedID == targetID
  }

  /// Clears logical focus on `surfaceID`. The text input that held focus is told so by `handleTextInputEnded()`.
  public func clearFocus(surface id: SurfaceID) {
    guard let entry = surfaces[id] else { return }
    let previousFocused = entry.focusManager.focusedID
    if entry.focusManager.clearFocus() != nil {
      notifyTextInputFocusEnded(for: previousFocused, in: entry)
      focusDidChange(in: entry)
      entry.needsLayout = true
      wakeHost()
    }
  }

  /// Returns the logically focused `InteractionID` on `surfaceID`, or `nil` if none is focused.
  public func focusedID(for surfaceID: SurfaceID) -> InteractionID? {
    surfaces[surfaceID]?.focusManager.focusedID
  }

  /// Starts or replaces an animation track on `surfaceID` at `timestamp` seconds.
  public func startAnimation(
    surface id: SurfaceID,
    id trackID: AnimationTrackID,
    from: Double,
    to: Double,
    animation: Animation,
    at timestamp: Double
  ) {
    guard let entry = surfaces[id] else { return }
    entry.forgetClockAtRest()
    entry.animationTicker.start(
      id: trackID, from: from, to: to, animation: animation, at: timestamp)
    let initial = entry.animationTicker.value(for: trackID, at: timestamp) ?? to
    entry.setAnimationValue(initial, for: trackID)
    entry.needsLayout = true
    wakeHost()
  }

  /// Retargets an animation track on `surfaceID` smoothly from its current value at `timestamp`
  /// (or `defaultFrom` if inactive) toward `to`.
  public func retargetAnimation(
    surface id: SurfaceID,
    id trackID: AnimationTrackID,
    to: Double,
    defaultFrom: Double = 0,
    animation: Animation,
    at timestamp: Double
  ) {
    guard let entry = surfaces[id] else { return }
    entry.forgetClockAtRest()
    entry.animationTicker.retarget(
      id: trackID,
      to: to,
      defaultFrom: defaultFrom,
      animation: animation,
      at: timestamp)
    let current = entry.animationTicker.value(for: trackID, at: timestamp) ?? to
    entry.setAnimationValue(current, for: trackID)
    entry.needsLayout = true
    wakeHost()
  }

  /// Advances active animations and `TimelineView`s on `surfaceID` to `timestamp` seconds.
  /// Returns `true` if any active track updated or settled, or a timeline's date came, during this tick.
  ///
  /// The times of the ticks are the only clock there is. The animation that `withAnimation`, `.animation(_:value:)` or
  /// `.transaction(_:)` gives an opacity, an offset or a scale starts in the `update()` that finds its new target, at the
  /// time of the last tick while the surface is animating, and at the time of the next one where it was at rest. So do the
  /// one of an `animatableData` and of a transition. A view whose removal ends with this tick is unmounted by it.
  @discardableResult
  public func tickAnimations(surface id: SurfaceID, at timestamp: Double) -> Bool {
    guard let entry = surfaces[id] else { return false }
    let updates = entry.animationTicker.tick(at: timestamp)
    let movedModifiers = entry.tickModifiers(at: timestamp)
    entry.clockNow = timestamp
    let firedTimelines = advanceTimelines(in: entry, to: timestamp)
    updateAnimatingNodes(in: entry)
    unmountExitedNodes(in: entry)
    guard !updates.isEmpty || movedModifiers || firedTimelines else { return false }
    for (trackID, value) in updates {
      entry.setAnimationValue(value, for: trackID)
    }
    entry.needsLayout = true
    wakeHost()
    return true
  }

  /// Whether `surfaceID` currently needs frame ticks: an animation track is running, or a `TimelineView` has a date to
  /// come.
  public func hasActiveAnimations(for surfaceID: SurfaceID) -> Bool {
    guard let entry = surfaces[surfaceID] else { return false }
    return entry.isAnimating || hasScheduledTimeline(in: entry)
  }

  /// Returns the total number of currently mounted `Node`s in `surfaceID`, or `0` if absent, the content every sheet
  /// and popover presents and the views whose removal a transition still draws included.
  public func mountedNodeCount(for surfaceID: SurfaceID) -> Int {
    guard let entry = surfaces[surfaceID], let root = entry.rootNode else { return 0 }
    return countMountedNodes(from: root)
  }

  // MARK: - Internal Interaction Helpers

  internal func primitiveInteractionID(for node: Node) -> InteractionID {
    InteractionID("primitive-\(node.id.rawValue)")
  }

  /// The ID of the track `key` the primitive `node` started by `PrimitiveAnimationContext`: the key, under the node.
  internal func primitiveAnimationTrackID(_ key: String, of node: Node) -> AnimationTrackID {
    AnimationTrackID("\(node.id.rawValue).primitive.\(key)")
  }

  internal func interactionState(
    for node: Node,
    in entry: SurfaceEntry
  ) -> PrimitiveInteractionState {
    let interactionID = primitiveInteractionID(for: node)
    let isCaptured = entry.pointerDispatcher.capturedTarget == interactionID
    let effectiveAppearsActive =
      entry.environment.appearsActive && node.lastEnvironment.appearsActive
    return PrimitiveInteractionState(
      isHovered: entry.pointerDispatcher.hoveredTarget == interactionID,
      isPressed: isCaptured && entry.pointerDispatcher.isPointerInsideCapturedTarget,
      isFocused: entry.focusManager.showsFocusRing(for: interactionID)
        && node.lastEnvironment.appearsActive,
      isDisabled: !node.lastEnvironment.isEnabled,
      appearsActive: effectiveAppearsActive,
      animationValues: primitiveAnimationValues(of: node, in: entry))
  }

  /// The animation values the primitive `node` draws and is read by: those of the surface's tracks, by track ID, with
  /// the tracks the node started by `PrimitiveAnimationContext` under their keys alone, which stand over a track of the
  /// surface of the same ID.
  private func primitiveAnimationValues(
    of node: Node, in entry: SurfaceEntry
  ) -> [AnimationTrackID: Double] {
    guard !node.primitiveAnimationKeys.isEmpty else { return entry.animationValues }
    var values = entry.animationValues
    for key in node.primitiveAnimationKeys {
      if let value = entry.animationValues[primitiveAnimationTrackID(key, of: node)] {
        values[AnimationTrackID(key)] = value
      }
    }
    return values
  }

  /// The `HitTarget` of `node` and what is under it: a view that takes no hit testing, as `allowsHitTesting(false)` says
  /// of it and of all that is inside it, is disabled in the tree, which passes over it and its subtree. A control, a view
  /// with `onTapGesture`, and a view with a gesture that is not simultaneous take the press.
  internal func buildHitTarget(
    for node: Node,
    allowsHitTesting ancestorAllowsHitTesting: Bool = true,
    tapActions: inout [InteractionID: @MainActor () -> Void],
    primitiveNodes: inout [InteractionID: Node]
  ) -> HitTarget {
    let interactionID: InteractionID
    let acceptsHit: Bool
    if node.primitiveSpec != nil {
      interactionID = primitiveInteractionID(for: node)
      primitiveNodes[interactionID] = node
      acceptsHit = true
    } else if let tap = node.tapAction {
      interactionID = InteractionID("tap-\(node.id.rawValue)")
      tapActions[interactionID] = tap
      acceptsHit = true
    } else if node.gestureRecognizer != nil, !node.isSimultaneousGesture {
      // The gesture pass finds the node itself, never this ID: the target is here for the press to be taken.
      interactionID = InteractionID("gesture-\(node.id.rawValue)")
      acceptsHit = true
    } else {
      interactionID = InteractionID("node-\(node.id.rawValue)")
      acceptsHit = false
    }

    let allowsHitTesting = ancestorAllowsHitTesting && node.allowsHitTesting
    let orderedChildren = paintOrderedChildren(of: node)
    let childTargets = orderedChildren.map {
      buildHitTarget(
        for: $0,
        allowsHitTesting: allowsHitTesting,
        tapActions: &tapActions,
        primitiveNodes: &primitiveNodes)
    }
    return HitTarget(
      id: interactionID,
      bounds: node.drawnBounds,
      isEnabled: node.lastEnvironment.isEnabled && allowsHitTesting,
      acceptsHit: acceptsHit,
      clipRect: node.surfaceClip,
      children: childTargets)
  }

  /// Brings the surface's pointer dispatcher and focus ring in step with the tree as laid out. While a presentation
  /// shows content, both cover the content of the topmost one alone: what is behind it is neither hovered nor focused,
  /// and the text input that was focused is told by `handleTextInputEnded()` that it no longer is.
  internal func reconcileInteractions(for entry: SurfaceEntry, root: Node) {
    let hitRoot = activePresentations(in: root).last?.content ?? root
    var tapActionsByID: [InteractionID: @MainActor () -> Void] = [:]
    var primitiveNodesByID: [InteractionID: Node] = [:]
    let target = buildHitTarget(
      for: hitRoot,
      tapActions: &tapActionsByID,
      primitiveNodes: &primitiveNodesByID)
    let hitTree = HitTestTree(roots: [target])
    let reconcileActions = entry.pointerDispatcher.reconcile(with: hitTree)
    if !reconcileActions.isEmpty {
      // An exiting control is told that the pointer has left it, as it may come back with its state.
      for node in exitingPrimitives(in: entry) {
        primitiveNodesByID[primitiveInteractionID(for: node)] = node
      }
      // As is a control that was hidden, which stays mounted.
      for targetID in reconcileActions.map(pointerActionTargetID)
      where primitiveNodesByID[targetID] == nil {
        primitiveNodesByID[targetID] = hiddenNode(withPrimitiveID: targetID, in: root)
      }
      deliverPointerActions(reconcileActions, primitiveNodes: primitiveNodesByID, tapActions: [:])
    }

    var focusRing: [FocusNode] = []
    buildFocusRing(for: hitRoot, into: &focusRing)
    entry.focusManager.windowAppearsActive = entry.environment.appearsActive
    if let change = entry.focusManager.setRing(focusRing) {
      notifyTextInputFocusEnded(for: change.previous, in: entry)
    }
    exitNoLongerHovered(in: entry, root: root)
    reconcileGesturePress(in: entry, root: root)
  }

  /// The node of the primitive whose interaction ID is `targetID` among those at or under `node` that are hidden.
  private func hiddenNode(withPrimitiveID targetID: InteractionID, in node: Node) -> Node? {
    if node.isHiddenMounted { return findNode(withPrimitiveID: targetID, in: node) }
    for child in node.children + [node.presentedChild].compactMap(\.self) {
      if let found = hiddenNode(withPrimitiveID: targetID, in: child) {
        return found
      }
    }
    return nil
  }

  private func deliverPointerActions(
    _ actions: [PointerAction],
    primitiveNodes: [InteractionID: Node],
    tapActions: [InteractionID: @MainActor () -> Void]
  ) {
    for action in actions {
      let targetID = pointerActionTargetID(action)
      if let node = primitiveNodes[targetID], let spec = node.primitiveSpec {
        spec.handlePointer(action.mapPosition(node.surfaceTransform.unapplied), node.frame)
      }
      if case .clicked(let clickedID, let button, _, _) = action,
        button == .primary,
        let tap = tapActions[clickedID]
      {
        tap()
      }
    }
  }

  private func pointerActionTargetID(_ action: PointerAction) -> InteractionID {
    switch action {
    case .hoverEntered(let id),
      .hoverExited(let id),
      .pressed(let id, _, _, _),
      .dragged(let id, _, _, _),
      .released(let id, _, _, _),
      .clicked(let id, _, _, _),
      .cancelled(let id, _):
      return id
    }
  }

  private func buildFocusRing(for node: Node, into ring: inout [FocusNode]) {
    if let spec = node.primitiveSpec, spec.isFocusable {
      ring.append(
        FocusNode(
          id: primitiveInteractionID(for: node),
          isEnabled: node.lastEnvironment.isEnabled,
          isFocusable: true))
    }
    for child in node.shownChildren {
      buildFocusRing(for: child, into: &ring)
    }
  }

  /// The node of the primitive whose interaction ID is `targetID`, at or under `node`, in the content a
  /// presentation under `node` presents too, or `nil` when there is none.
  internal func findNode(withPrimitiveID targetID: InteractionID, in node: Node) -> Node? {
    if node.primitiveSpec != nil && primitiveInteractionID(for: node) == targetID {
      return node
    }
    for child in node.children {
      if let found = findNode(withPrimitiveID: targetID, in: child) {
        return found
      }
    }
    if let presented = node.presentedChild {
      return findNode(withPrimitiveID: targetID, in: presented)
    }
    return nil
  }

  /// Whether a disabled view that takes presses, as `isPressTaker` says, at or under `node` is at `position`, which a
  /// press there leaves focused. A view that takes no hit testing is not under the pointer, nor is what is inside it.
  private func hitsDisabledControl(
    at position: Point,
    in node: Node,
    ancestorClip: Rect?,
    ancestorDisabled: Bool
  ) -> Bool {
    guard node.allowsHitTesting else { return false }
    let effectiveClip: Rect?
    if let clip = node.surfaceClip {
      if let ancestorClip {
        guard let merged = ancestorClip.intersection(clip) else { return false }
        effectiveClip = merged
      } else {
        effectiveClip = clip
      }
    } else {
      effectiveClip = ancestorClip
    }
    if let effectiveClip, !effectiveClip.contains(position) {
      return false
    }
    let isDisabled = ancestorDisabled || !node.lastEnvironment.isEnabled
    if isDisabled && node.isPressTaker && node.drawnBounds.contains(position) {
      return true
    }
    for child in node.shownChildren
    where hitsDisabledControl(
      at: position,
      in: child,
      ancestorClip: effectiveClip,
      ancestorDisabled: isDisabled)
    {
      return true
    }
    return false
  }

  /// The node at or under `node` whose `onSecondaryClick` takes a press of the secondary button at `position`: the
  /// frontmost of those with a `secondaryClickAction`.
  private func secondaryClickTarget(at position: Point, in node: Node) -> Node? {
    frontmostNode(at: position, in: node) { $0.secondaryClickAction != nil }
  }

  /// The style the pointer at `position` on the surface `id` has: that of the frontmost, innermost view under it that
  /// `pointerStyle(_:)` gave one, and `nil` where none did. While a presentation shows content, only the content of the
  /// topmost one is looked at.
  public func activePointerStyle(surface id: SurfaceID, at position: Point) -> PointerStyle? {
    guard let root = surfaces[id]?.rootNode else { return nil }
    let hitRoot = activePresentations(in: root).last?.content ?? root
    return frontmostNode(at: position, in: hitRoot) { $0.pointerStyle != nil }?.pointerStyle
  }

  /// The frontmost node at or under `node` that `isWanted` says of and whose `drawnBounds` hold the point. Its content
  /// is visited before the node itself, and a child painted later before one painted before it; a disabled subtree, and
  /// one that takes no hit testing, is not visited, and the point is taken inside the clips of the views around it.
  private func frontmostNode(
    at position: Point, in node: Node, where isWanted: (Node) -> Bool
  ) -> Node? {
    frontmostNode(
      at: position, in: node, ancestorClip: nil, ancestorDisabled: false, where: isWanted)
  }

  private func frontmostNode(
    at position: Point,
    in node: Node,
    ancestorClip: Rect?,
    ancestorDisabled: Bool,
    where isWanted: (Node) -> Bool
  ) -> Node? {
    guard
      let reached = reaches(
        position, in: node, ancestorClip: ancestorClip, ancestorDisabled: ancestorDisabled)
    else { return nil }
    for child in paintOrderedChildren(of: node).reversed() {
      if let found = frontmostNode(
        at: position, in: child, ancestorClip: reached.clip, ancestorDisabled: reached.isDisabled,
        where: isWanted)
      {
        return found
      }
    }
    if isWanted(node), node.drawnBounds.contains(position) {
      return node
    }
    return nil
  }

  // MARK: - Hover

  /// Brings the `.onHover` and `.onContinuousHover` views of `entry` in step with `event` over the content `hitRoot`: a
  /// move, a press and a release have the pointer at their place, over the views whose content draws it, and a cancel
  /// and a leave have it nowhere. A continuous hover view the pointer is over is told where on each of these events.
  private func updateHover(with event: PointerEvent, in entry: SurfaceEntry, hitRoot: Node) {
    guard let position = pointerEventPosition(event) else {
      entry.pointerPosition = nil
      setHovered([], entering: false, in: entry)
      return
    }
    entry.pointerPosition = position
    setHovered(hoveredNodes(at: position, in: hitRoot), entering: true, in: entry)
    for id in entry.hoveredNodeIDs {
      guard let node = nodesByID[id], node.isShown, let hover = node.continuousHoverAction else {
        continue
      }
      hover.action(.active(surfacePoint(position, in: hover.coordinateSpace, of: node)))
    }
  }

  /// Tells `false` the `.onHover` views of `entry` the pointer is no longer over, as the tree changed under it: a view
  /// taken away, moved or clipped from under the pointer, or a presentation showing content over it. A view the pointer
  /// is newly over is told `true` by the next pointer event, not here.
  private func exitNoLongerHovered(in entry: SurfaceEntry, root: Node) {
    guard let position = entry.pointerPosition, !entry.hoveredNodeIDs.isEmpty else { return }
    let hitRoot = activePresentations(in: root).last?.content ?? root
    setHovered(hoveredNodes(at: position, in: hitRoot), entering: false, in: entry)
  }

  /// Has `hovered` as the `.onHover` views of `entry` the pointer is over. A view among them that was not is told `true`
  /// where `enters`, the outermost first, and is kept for the next pointer event to tell where not; a view told it is
  /// hovered that is no longer among them is told `false`, the innermost first.
  private func setHovered(_ hovered: [Node], entering: Bool, in entry: SurfaceEntry) {
    let previous = Set(entry.hoveredNodeIDs)
    let current = Set(hovered.map(\.id))
    var kept: [NodeID] = []
    var entered: [Node] = []
    for node in hovered where previous.contains(node.id) || entering {
      kept.append(node.id)
      if !previous.contains(node.id) { entered.append(node) }
    }
    let exited = entry.hoveredNodeIDs.filter { !current.contains($0) }
    guard !entered.isEmpty || !exited.isEmpty else { return }
    // Each view's place among the hovered changes only as it is about to be told: one a callback before then takes away
    // is told `false` by `unmount` where it was told `true`, and nothing where it was not.
    for id in exited.reversed() {
      guard let index = entry.hoveredNodeIDs.firstIndex(of: id) else { continue }
      entry.hoveredNodeIDs.remove(at: index)
      if let node = nodesByID[id] { tellHoverEnded(node) }
    }
    for node in entered where node.isMounted && !node.isFrozen {
      let hoveredNow = Set(entry.hoveredNodeIDs).union([node.id])
      entry.hoveredNodeIDs = kept.filter(hoveredNow.contains)
      node.hoverAction?(true)
    }
  }

  /// Tells the hover views of `node` that the pointer is no longer over it: `.onHover` is told `false`, and
  /// `.onContinuousHover` `.ended`.
  internal func tellHoverEnded(_ node: Node) {
    node.hoverAction?(false)
    node.continuousHoverAction?.action(.ended)
  }

  /// The `.onHover` and `.onContinuousHover` nodes at or under `node` whose content draws the point `position`, the
  /// outermost first: each node with a `hoverAction` or a `continuousHoverAction` whose `drawnBounds` hold the point.
  /// The frontmost view taking presses, as a control or a view with `.onTapGesture`, hides nothing from it. A disabled
  /// subtree, and one that takes no hit testing, is not visited, and the point is taken inside the clips of the views
  /// around it.
  private func hoveredNodes(at position: Point, in node: Node) -> [Node] {
    nodes(at: position, in: node) { $0.hoverAction != nil || $0.continuousHoverAction != nil }
  }

  /// The nodes at or under `node` whose content draws the point `position` and that `isWanted` says of, the outermost
  /// first and, of two beside each other, the one painted first first. A disabled subtree, and one that takes no hit
  /// testing, is not visited, and the point is taken inside the clips of the views around it.
  internal func nodes(at position: Point, in node: Node, where isWanted: (Node) -> Bool) -> [Node] {
    var found: [Node] = []
    appendNodes(
      at: position, in: node, ancestorClip: nil, ancestorDisabled: false, where: isWanted,
      into: &found)
    return found
  }

  private func appendNodes(
    at position: Point,
    in node: Node,
    ancestorClip: Rect?,
    ancestorDisabled: Bool,
    where isWanted: (Node) -> Bool,
    into found: inout [Node]
  ) {
    guard
      let reached = reaches(
        position, in: node, ancestorClip: ancestorClip, ancestorDisabled: ancestorDisabled)
    else { return }
    if isWanted(node), node.drawnBounds.contains(position) { found.append(node) }
    for child in paintOrderedChildren(of: node) {
      appendNodes(
        at: position, in: child, ancestorClip: reached.clip, ancestorDisabled: reached.isDisabled,
        where: isWanted, into: &found)
    }
  }

  /// The nodes at or under `node` along the frontmost path under `position`, the innermost first: at each level the
  /// child painted last that has at the point a view a press is for, and the node itself where no child has one and it
  /// is one. Such a view is a control, a view with a tap or a gesture, or one with `.onDrag`; any other drawn over it
  /// hides it from no press, as it hides no `onTapGesture`. A disabled subtree, and one that takes no hit testing, is
  /// not visited, and the point is taken inside the clips of the views around it. The gestures and the drag-and-drop
  /// start on the nodes of this path.
  internal func frontmostNodes(at position: Point, in node: Node) -> [Node] {
    var path: [Node] = []
    _ = appendFrontmostNodes(
      at: position, in: node, ancestorClip: nil, ancestorDisabled: false, into: &path)
    return path
  }

  /// Appends to `path` the nodes at or under `node` along the frontmost path under `position`, the innermost first, and
  /// returns whether there are any.
  private func appendFrontmostNodes(
    at position: Point,
    in node: Node,
    ancestorClip: Rect?,
    ancestorDisabled: Bool,
    into path: inout [Node]
  ) -> Bool {
    guard
      let reached = reaches(
        position, in: node, ancestorClip: ancestorClip, ancestorDisabled: ancestorDisabled)
    else { return false }
    for child in paintOrderedChildren(of: node).reversed()
    where appendFrontmostNodes(
      at: position, in: child, ancestorClip: reached.clip, ancestorDisabled: reached.isDisabled,
      into: &path)
    {
      path.append(node)
      return true
    }
    let isForPresses =
      node.primitiveSpec != nil || node.tapAction != nil || node.gestureRecognizer != nil
      || node.dragSourceAction != nil
    // Content inside such a view may be drawn outside its frame, as by `.offset`.
    guard isForPresses, !nodes(at: position, in: node, where: { _ in true }).isEmpty else {
      return false
    }
    path.append(node)
    return true
  }

  /// Whether a pointer at `position` reaches `node`: the point is inside the clips of the views around it and of its
  /// own, and the view and those around it are enabled and take hit testing. A hidden subtree and a leaving one are not
  /// visited at all, as `shownChildren` and `paintOrderedChildren` leave them out. Returns the clip and the disabled
  /// state its children are read under; `nil` where it does not reach the node.
  private func reaches(
    _ position: Point, in node: Node, ancestorClip: Rect?, ancestorDisabled: Bool
  ) -> (clip: Rect?, isDisabled: Bool)? {
    guard node.isMounted, !node.isFrozen else { return nil }
    let effectiveClip: Rect?
    if let clip = node.surfaceClip {
      if let ancestorClip {
        guard let merged = ancestorClip.intersection(clip) else { return nil }
        effectiveClip = merged
      } else {
        effectiveClip = clip
      }
    } else {
      effectiveClip = ancestorClip
    }
    if let effectiveClip, !effectiveClip.contains(position) { return nil }
    guard node.allowsHitTesting else { return nil }
    let isDisabled = ancestorDisabled || !node.lastEnvironment.isEnabled
    guard !isDisabled else { return nil }
    return (effectiveClip, isDisabled)
  }

  // MARK: - Tracks a primitive starts

  /// Starts the track `key` of the primitive `node` from `from` to `to` with `animation`, at the time of the last tick and
  /// at the next one where the surface is at rest, unless a track of that key runs so already, which is left to go on.
  internal func startPrimitiveAnimation(
    _ key: String, of node: Node, from: Double, to: Double, animation: Animation
  ) {
    guard let entry = surfaces[node.surfaceID] else { return }
    let trackID = primitiveAnimationTrackID(key, of: node)
    guard !entry.animationTicker.isRunning(trackID, from: from, to: to, animation: animation) else {
      return
    }
    if !node.primitiveAnimationKeys.contains(key) { node.primitiveAnimationKeys.append(key) }
    let start = entry.clockForNewTrack()
    entry.animationTicker.start(
      id: trackID, from: from, to: to, animation: animation, at: start)
    entry.setAnimationValue(
      entry.animationTicker.value(for: trackID, at: start ?? 0) ?? to, for: trackID)
    entry.needsLayout = true
    wakeHost()
  }

  /// Ends the track `key` of the primitive `node` wherever it is and takes its value away, as
  /// `PrimitiveAnimationContext.cancel(key:)` does and the unmount of the node does for each of its tracks.
  internal func cancelPrimitiveAnimation(_ key: String, of node: Node) {
    guard let entry = surfaces[node.surfaceID] else { return }
    let trackID = primitiveAnimationTrackID(key, of: node)
    entry.animationTicker.cancel(id: trackID)
    entry.removeAnimationValue(for: trackID)
    node.primitiveAnimationKeys.removeAll { $0 == key }
  }

  /// The controls at and under the exiting nodes of `entry`.
  internal func exitingPrimitives(in entry: SurfaceEntry) -> [Node] {
    var found: [Node] = []
    var rest = entry.parentsOfExitingNodes.values.flatMap { $0.exitingNodes.map(\.node) }
    while let node = rest.popLast() {
      if node.primitiveSpec != nil { found.append(node) }
      rest.append(contentsOf: node.children)
    }
    return found
  }

  private func countMountedNodes(from node: Node) -> Int {
    let presented = node.presentedChild.map { countMountedNodes(from: $0) } ?? 0
    let exiting = node.exitingNodes.reduce(0) { $0 + countMountedNodes(from: $1.node) }
    return node.children.reduce(1 + presented + exiting) { $0 + countMountedNodes(from: $1) }
  }
}
