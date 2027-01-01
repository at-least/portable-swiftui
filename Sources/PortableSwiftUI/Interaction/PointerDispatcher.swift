/// Pointer button identity for pointer dispatch.
public enum PointerButton: Hashable, Sendable {
  case primary
  case secondary
  case middle
}

/// Deterministic pointer input delivered to `PointerDispatcher`.
///
/// Timestamps are monotonic seconds supplied by the caller so dispatch never reads wall-clock time.
public enum PointerEvent: Hashable, Sendable {
  case move(position: Point, timestamp: Double)
  case down(button: PointerButton, position: Point, timestamp: Double)
  case up(button: PointerButton, position: Point, timestamp: Double)
  case cancel
  case leave
}

/// Actions emitted by `PointerDispatcher` in response to a `PointerEvent`.
public enum PointerAction: Hashable, Sendable {
  case hoverEntered(InteractionID)
  case hoverExited(InteractionID)
  case pressed(InteractionID, button: PointerButton, position: Point, clickCount: Int)
  case dragged(InteractionID, button: PointerButton, position: Point, isInsideTarget: Bool)
  case released(InteractionID, button: PointerButton, position: Point, isInsideTarget: Bool)
  case clicked(InteractionID, button: PointerButton, position: Point, clickCount: Int)
  case cancelled(InteractionID, button: PointerButton)

  /// The action with its position, where it has one, put through `transform`.
  func mapPosition(_ transform: (Point) -> Point) -> PointerAction {
    switch self {
    case .hoverEntered, .hoverExited, .cancelled:
      self
    case .pressed(let id, let button, let position, let clickCount):
      .pressed(id, button: button, position: transform(position), clickCount: clickCount)
    case .dragged(let id, let button, let position, let isInside):
      .dragged(id, button: button, position: transform(position), isInsideTarget: isInside)
    case .released(let id, let button, let position, let isInside):
      .released(id, button: button, position: transform(position), isInsideTarget: isInside)
    case .clicked(let id, let button, let position, let clickCount):
      .clicked(id, button: button, position: transform(position), clickCount: clickCount)
    }
  }
}

/// Tuning parameters for multi-click detection.
public struct PointerConfiguration: Hashable, Sendable {
  /// Maximum interval in seconds between consecutive presses to increment `clickCount`.
  public var doubleClickInterval: Double
  /// Maximum distance in points between consecutive presses to increment `clickCount`.
  public var doubleClickMaxDistance: Double
  /// Highest click count tracked before wrapping back to 1.
  public var maxClickCount: Int

  public init(
    doubleClickInterval: Double = 0.5,
    doubleClickMaxDistance: Double = 4.0,
    maxClickCount: Int = 3
  ) {
    self.doubleClickInterval = doubleClickInterval
    self.doubleClickMaxDistance = doubleClickMaxDistance
    self.maxClickCount = max(1, maxClickCount)
  }
}

/// Single-owner pointer state machine managing hover enter/exit, press capture across out-of-bounds drags,
/// click versus cancelled-release semantics, and deterministic multi-click timing.
public struct PointerDispatcher: Hashable, Sendable {
  public var configuration: PointerConfiguration
  /// The sole currently hovered target, or `nil` when nothing is hovered.
  public private(set) var hoveredTarget: InteractionID?
  /// The sole target holding active pointer capture during a press/drag sequence.
  public private(set) var capturedTarget: InteractionID?
  /// The button that initiated `capturedTarget`, or `nil` when uncaptured.
  public private(set) var activeButton: PointerButton?
  /// Whether the pointer is currently inside `capturedTarget` during an active capture.
  public private(set) var isPointerInsideCapturedTarget: Bool

  private var activeClickCount: Int
  private var lastClickTarget: InteractionID?
  private var lastClickButton: PointerButton?
  private var lastClickTimestamp: Double?
  private var lastClickPosition: Point?
  private var lastClickCount: Int

  public init(configuration: PointerConfiguration = PointerConfiguration()) {
    self.configuration = configuration
    self.hoveredTarget = nil
    self.capturedTarget = nil
    self.activeButton = nil
    self.isPointerInsideCapturedTarget = false
    self.activeClickCount = 0
    self.lastClickTarget = nil
    self.lastClickButton = nil
    self.lastClickTimestamp = nil
    self.lastClickPosition = nil
    self.lastClickCount = 0
  }

  /// Processes one pointer event against `tree` and returns the ordered actions produced.
  public mutating func dispatch(_ event: PointerEvent, in tree: HitTestTree) -> [PointerAction] {
    switch event {
    case .move(let position, _):
      return handleMove(position: position, in: tree)
    case .down(let button, let position, let timestamp):
      return handleDown(button: button, position: position, timestamp: timestamp, in: tree)
    case .up(let button, let position, _):
      return handleUp(button: button, position: position, in: tree)
    case .cancel:
      return handleCancel()
    case .leave:
      return handleLeave()
    }
  }

  /// Reconciles hover and capture against a newly rebuilt `HitTestTree`, exiting or cancelling targets that
  /// disappeared or became disabled.
  public mutating func reconcile(with tree: HitTestTree) -> [PointerAction] {
    var actions: [PointerAction] = []
    if let captured = capturedTarget, !tree.containsEnabledTarget(captured) {
      let button = activeButton ?? .primary
      clearCaptureState()
      clearClickStreak()
      actions.append(.cancelled(captured, button: button))
    }
    if let hovered = hoveredTarget, !tree.containsEnabledTarget(hovered) {
      hoveredTarget = nil
      actions.append(.hoverExited(hovered))
    }
    return actions
  }

  private mutating func handleMove(position: Point, in tree: HitTestTree) -> [PointerAction] {
    var actions: [PointerAction] = []
    if let captured = capturedTarget, let button = activeButton {
      let isInside = tree.hitTargets(at: position).contains(captured)
      isPointerInsideCapturedTarget = isInside
      updateHover(to: isInside ? captured : nil, actions: &actions)
      actions.append(
        .dragged(captured, button: button, position: position, isInsideTarget: isInside))
      return actions
    }
    let hit = tree.hitTest(position)
    updateHover(to: hit, actions: &actions)
    return actions
  }

  private mutating func handleDown(
    button: PointerButton,
    position: Point,
    timestamp: Double,
    in tree: HitTestTree
  ) -> [PointerAction] {
    guard capturedTarget == nil else { return [] }

    var actions: [PointerAction] = []
    let hit = tree.hitTest(position)
    updateHover(to: hit, actions: &actions)

    guard let target = hit else {
      clearClickStreak()
      return actions
    }

    let clickCount = nextClickCount(
      for: target, button: button, position: position, timestamp: timestamp)
    capturedTarget = target
    activeButton = button
    isPointerInsideCapturedTarget = true
    activeClickCount = clickCount

    lastClickTarget = target
    lastClickButton = button
    lastClickTimestamp = timestamp
    lastClickPosition = position
    lastClickCount = clickCount

    actions.append(
      .pressed(target, button: button, position: position, clickCount: clickCount))
    return actions
  }

  private mutating func handleUp(
    button: PointerButton,
    position: Point,
    in tree: HitTestTree
  ) -> [PointerAction] {
    guard let captured = capturedTarget, activeButton == button else { return [] }

    var actions: [PointerAction] = []
    let isInside = tree.hitTargets(at: position).contains(captured)
    let clickCount = activeClickCount

    clearCaptureState()
    actions.append(
      .released(captured, button: button, position: position, isInsideTarget: isInside))

    if isInside {
      actions.append(
        .clicked(captured, button: button, position: position, clickCount: clickCount))
    } else {
      clearClickStreak()
    }

    let newHover = tree.hitTest(position)
    updateHover(to: newHover, actions: &actions)
    return actions
  }

  private mutating func handleCancel() -> [PointerAction] {
    var actions: [PointerAction] = []
    if let captured = capturedTarget, let button = activeButton {
      clearCaptureState()
      clearClickStreak()
      actions.append(.cancelled(captured, button: button))
    }
    updateHover(to: nil, actions: &actions)
    return actions
  }

  private mutating func handleLeave() -> [PointerAction] {
    var actions: [PointerAction] = []
    if capturedTarget != nil {
      isPointerInsideCapturedTarget = false
    }
    updateHover(to: nil, actions: &actions)
    return actions
  }

  private mutating func updateHover(to next: InteractionID?, actions: inout [PointerAction]) {
    guard next != hoveredTarget else { return }
    if let previous = hoveredTarget {
      actions.append(.hoverExited(previous))
    }
    hoveredTarget = next
    if let next {
      actions.append(.hoverEntered(next))
    }
  }

  private func nextClickCount(
    for target: InteractionID,
    button: PointerButton,
    position: Point,
    timestamp: Double
  ) -> Int {
    guard
      lastClickTarget == target,
      lastClickButton == button,
      let prevTime = lastClickTimestamp,
      let prevPos = lastClickPosition,
      timestamp >= prevTime,
      timestamp - prevTime <= configuration.doubleClickInterval
    else {
      return 1
    }
    let dx = position.x - prevPos.x
    let dy = position.y - prevPos.y
    let maxDist = configuration.doubleClickMaxDistance
    guard dx * dx + dy * dy <= maxDist * maxDist else { return 1 }
    return lastClickCount >= configuration.maxClickCount ? 1 : lastClickCount + 1
  }

  private mutating func clearCaptureState() {
    capturedTarget = nil
    activeButton = nil
    isPointerInsideCapturedTarget = false
    activeClickCount = 0
  }

  private mutating func clearClickStreak() {
    lastClickTarget = nil
    lastClickButton = nil
    lastClickTimestamp = nil
    lastClickPosition = nil
    lastClickCount = 0
  }
}
