/// One candidate entry in a window's ordered keyboard focus ring.
public struct FocusNode: Hashable, Sendable {
  public var id: InteractionID
  public var isEnabled: Bool
  public var isFocusable: Bool

  public init(id: InteractionID, isEnabled: Bool = true, isFocusable: Bool = true) {
    self.id = id
    self.isEnabled = isEnabled
    self.isFocusable = isFocusable
  }

  public var canReceiveFocus: Bool { isEnabled && isFocusable }
}

/// Direction of keyboard focus traversal.
public enum FocusDirection: Hashable, Sendable {
  case forward
  case backward
}

/// Reports a transition of logical focus.
public struct FocusChange: Hashable, Sendable {
  public var previous: InteractionID?
  public var current: InteractionID?

  public init(previous: InteractionID?, current: InteractionID?) {
    self.previous = previous
    self.current = current
  }
}

/// Single-owner manager of a window's keyboard focus ring, Tab/Shift-Tab wrap-around traversal, programmatic focus,
/// and active-window focus visibility.
public struct FocusManager: Hashable, Sendable {
  /// Ordered focus candidates for the current frame.
  public private(set) var ring: [FocusNode]
  /// Logical focused element, preserved while the window is inactive so refocusing the window restores it.
  public private(set) var focusedID: InteractionID?
  /// Whether the owning window is currently key/active.
  public var windowAppearsActive: Bool

  public init(ring: [FocusNode] = [], windowAppearsActive: Bool = true) {
    self.ring = ring
    self.focusedID = nil
    self.windowAppearsActive = windowAppearsActive
  }

  /// The element that should currently display an active focus ring, or `nil` when the window is inactive.
  public var effectiveFocusedID: InteractionID? {
    windowAppearsActive ? focusedID : nil
  }

  /// Whether `id` holds logical focus.
  public func isFocused(_ id: InteractionID) -> Bool {
    focusedID == id
  }

  /// Whether `id` should render a visible active focus ring.
  public func showsFocusRing(for id: InteractionID) -> Bool {
    windowAppearsActive && focusedID == id
  }

  /// Replaces the focus ring and clears focus if the focused element was removed or became non-focusable.
  @discardableResult
  public mutating func setRing(_ nodes: [FocusNode]) -> FocusChange? {
    ring = nodes
    guard let current = focusedID else { return nil }
    let stillFocusable = ring.contains { $0.id == current && $0.canReceiveFocus }
    if !stillFocusable {
      focusedID = nil
      return FocusChange(previous: current, current: nil)
    }
    return nil
  }

  /// Programmatically moves focus to `id` if it is present and focusable in `ring`.
  /// Returns `nil` if `id` is absent, disabled, non-focusable, or already focused.
  @discardableResult
  public mutating func focus(_ id: InteractionID) -> FocusChange? {
    guard ring.contains(where: { $0.id == id && $0.canReceiveFocus }) else { return nil }
    guard focusedID != id else { return nil }
    let previous = focusedID
    focusedID = id
    return FocusChange(previous: previous, current: id)
  }

  /// Clears logical focus if any element is focused.
  @discardableResult
  public mutating func clearFocus() -> FocusChange? {
    guard let previous = focusedID else { return nil }
    focusedID = nil
    return FocusChange(previous: previous, current: nil)
  }

  /// Advances focus forward (Tab) or backward (Shift-Tab), wrapping around the ring and skipping disabled or
  /// non-focusable nodes.
  @discardableResult
  public mutating func moveFocus(_ direction: FocusDirection) -> FocusChange? {
    let focusableIndices = ring.indices.filter { ring[$0].canReceiveFocus }
    guard !focusableIndices.isEmpty else {
      return clearFocus()
    }

    let nextID: InteractionID
    if let current = focusedID, let currentIndex = ring.firstIndex(where: { $0.id == current }) {
      switch direction {
      case .forward:
        if let after = focusableIndices.first(where: { $0 > currentIndex }) {
          nextID = ring[after].id
        } else {
          nextID = ring[focusableIndices[0]].id
        }
      case .backward:
        if let before = focusableIndices.last(where: { $0 < currentIndex }) {
          nextID = ring[before].id
        } else {
          nextID = ring[focusableIndices[focusableIndices.count - 1]].id
        }
      }
    } else {
      switch direction {
      case .forward:
        nextID = ring[focusableIndices[0]].id
      case .backward:
        nextID = ring[focusableIndices[focusableIndices.count - 1]].id
      }
    }

    guard nextID != focusedID else { return nil }
    let previous = focusedID
    focusedID = nextID
    return FocusChange(previous: previous, current: nextID)
  }

  /// Convenience for Tab forward traversal.
  @discardableResult
  public mutating func focusNext() -> FocusChange? {
    moveFocus(.forward)
  }

  /// Convenience for Shift-Tab backward traversal.
  @discardableResult
  public mutating func focusPrevious() -> FocusChange? {
    moveFocus(.backward)
  }
}
