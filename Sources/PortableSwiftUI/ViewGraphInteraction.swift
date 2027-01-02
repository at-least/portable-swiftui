/// Pointer dispatch, keyboard focus ring, animation ticker, and node-count queries on `ViewGraph`.
extension ViewGraph {
  /// Dispatches a pointer event through the surface's `PointerDispatcher`, invoking matched
  /// `CustomPrimitiveView.handlePointer` handlers and primary `.onTapGesture` actions on `.clicked`. A press of the
  /// secondary button also runs the `onSecondaryClick` of the frontmost view around the press that has one, wherever a
  /// view inside takes the press as its own. Marks the surface needing layout and wakes the host on hover or press
  /// transitions.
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
    }
    deliverPointerActions(
      actions,
      primitiveNodes: primitiveNodesByID,
      tapActions: tapActionsByID)
    if case .down(.secondary, let position, _) = event,
      let target = secondaryClickTarget(at: position, in: hitRoot)
    {
      // The place is given in the space the view is laid out in, as a control is given the places it is pressed at.
      target.secondaryClickAction?(
        target.drawnNode.surfaceTransform.unapplied(to: position))
    }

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
  /// surface's `FocusManager` ring; other keys route to the focused `CustomPrimitiveView.handleKey`.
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

  /// Advances active animations on `surfaceID` to `timestamp` seconds.
  /// Returns `true` if any active track updated or settled during this tick.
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
    updateAnimatingNodes(in: entry)
    unmountExitedNodes(in: entry)
    guard !updates.isEmpty || movedModifiers else { return false }
    for (trackID, value) in updates {
      entry.setAnimationValue(value, for: trackID)
    }
    entry.needsLayout = true
    wakeHost()
    return true
  }

  /// Whether `surfaceID` currently has any active animation tracks requiring frame ticks.
  public func hasActiveAnimations(for surfaceID: SurfaceID) -> Bool {
    surfaces[surfaceID]?.isAnimating ?? false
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
      animationValues: entry.animationValues)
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
      deliverPointerActions(reconcileActions, primitiveNodes: primitiveNodesByID, tapActions: [:])
    }

    var focusRing: [FocusNode] = []
    buildFocusRing(for: hitRoot, into: &focusRing)
    entry.focusManager.windowAppearsActive = entry.environment.appearsActive
    if let change = entry.focusManager.setRing(focusRing) {
      notifyTextInputFocusEnded(for: change.previous, in: entry)
    }
  }

  internal func buildHitTarget(
    for node: Node,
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
    } else {
      interactionID = InteractionID("node-\(node.id.rawValue)")
      acceptsHit = false
    }

    let orderedChildren = paintOrderedChildren(of: node)
    let childTargets = orderedChildren.map {
      buildHitTarget(for: $0, tapActions: &tapActions, primitiveNodes: &primitiveNodes)
    }
    return HitTarget(
      id: interactionID,
      bounds: node.drawnBounds,
      isEnabled: node.lastEnvironment.isEnabled,
      acceptsHit: acceptsHit,
      clipRect: node.surfaceClip,
      children: childTargets)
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
    for child in node.children {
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

  private func hitsDisabledControl(
    at position: Point,
    in node: Node,
    ancestorClip: Rect?,
    ancestorDisabled: Bool
  ) -> Bool {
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
    if isDisabled && (node.primitiveSpec != nil || node.tapAction != nil)
      && node.drawnBounds.contains(position)
    {
      return true
    }
    for child in node.children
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
  /// frontmost of those with a `secondaryClickAction` whose `drawnBounds` hold the point. Its content is visited before
  /// the node itself, and a child painted later before one painted before it; a disabled subtree is not visited, and
  /// the point is taken inside the clips of the views around it.
  private func secondaryClickTarget(at position: Point, in node: Node) -> Node? {
    secondaryClickTarget(
      at: position, in: node, ancestorClip: nil, ancestorDisabled: false)
  }

  private func secondaryClickTarget(
    at position: Point,
    in node: Node,
    ancestorClip: Rect?,
    ancestorDisabled: Bool
  ) -> Node? {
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
    if let effectiveClip, !effectiveClip.contains(position) {
      return nil
    }
    let isDisabled = ancestorDisabled || !node.lastEnvironment.isEnabled
    guard !isDisabled else { return nil }
    for child in paintOrderedChildren(of: node).reversed() {
      if let found = secondaryClickTarget(
        at: position, in: child, ancestorClip: effectiveClip, ancestorDisabled: isDisabled)
      {
        return found
      }
    }
    if node.secondaryClickAction != nil, node.drawnBounds.contains(position) {
      return node
    }
    return nil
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
