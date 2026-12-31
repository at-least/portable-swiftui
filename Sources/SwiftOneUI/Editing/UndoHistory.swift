/// A snapshot type that reports its estimated memory cost in bytes for bounded undo history eviction.
public protocol UndoSnapshotCost: Sendable {
  /// Estimated memory footprint in bytes (for example, the UTF-8 byte count of stored text).
  var undoMemoryCost: Int { get }
}

extension String: UndoSnapshotCost {
  public var undoMemoryCost: Int { utf8.count }
}

/// Identifies a coalescing run of consecutive edits in `UndoHistory`.
///
/// Adjacent edits recorded with the same non-nil group merge into the earliest snapshot of the run
/// until coalescing is broken by a different group, a `nil` group, `breakCoalescing()`, `undo`, or `redo`.
public enum UndoCoalescingGroup: Hashable, Sendable {
  case typing
  case custom(String)
}

/// A bounded undo/redo stack with both an entry-count limit and a total memory-byte budget.
///
/// Bounds and eviction behavior:
/// - `undoCount` and `redoCount` each never exceed `maxEntryCount`.
/// - `memoryUsageBytes` (the sum of `undoMemoryCost` across undo and redo stacks) never exceeds `maxMemoryBytes`.
/// - When recording or transferring a snapshot would exceed a bound, the oldest entries are evicted first.
///   If a single snapshot alone exceeds `maxMemoryBytes`, it is not retained so the byte budget invariant holds strictly.
public struct UndoHistory<Snapshot: Equatable & Sendable & UndoSnapshotCost>: Equatable, Sendable {
  public static var defaultMaxEntryCount: Int { 200 }
  public static var defaultMaxMemoryBytes: Int { 1_048_576 }

  public let maxEntryCount: Int
  public let maxMemoryBytes: Int

  private var undoStack: BoundedDeque<Snapshot> = BoundedDeque()
  private var redoStack: BoundedDeque<Snapshot> = BoundedDeque()
  private var activeCoalescingGroup: UndoCoalescingGroup?

  public private(set) var undoMemoryBytes: Int = 0
  public private(set) var redoMemoryBytes: Int = 0

  public init(
    maxEntryCount: Int = Self.defaultMaxEntryCount,
    maxMemoryBytes: Int = Self.defaultMaxMemoryBytes
  ) {
    self.maxEntryCount = max(0, maxEntryCount)
    self.maxMemoryBytes = max(0, maxMemoryBytes)
  }

  public var undoCount: Int { undoStack.count }
  public var redoCount: Int { redoStack.count }
  public var canUndo: Bool { !undoStack.isEmpty }
  public var canRedo: Bool { !redoStack.isEmpty }
  public var memoryUsageBytes: Int { undoMemoryBytes + redoMemoryBytes }

  /// Records the snapshot captured immediately before a mutation.
  ///
  /// Recording always clears the redo stack. If `coalescingGroup` is non-nil and matches the
  /// active coalescing group while the undo stack is non-empty, the snapshot is merged into the
  /// open run rather than pushing a new entry.
  public mutating func record(
    before snapshot: Snapshot,
    coalescingGroup: UndoCoalescingGroup? = nil
  ) {
    clearRedoStack()

    if let coalescingGroup, coalescingGroup == activeCoalescingGroup, !undoStack.isEmpty {
      return
    }

    guard maxEntryCount > 0 else {
      activeCoalescingGroup = nil
      return
    }

    let cost = sanitizedCost(of: snapshot)
    guard cost <= maxMemoryBytes else {
      undoStack.removeAll()
      undoMemoryBytes = 0
      activeCoalescingGroup = nil
      return
    }

    undoStack.append(snapshot)
    undoMemoryBytes += cost
    activeCoalescingGroup = coalescingGroup
    enforceUndoBounds()
    if undoStack.isEmpty {
      activeCoalescingGroup = nil
    }
  }

  /// Ends the current coalescing run so the next recorded edit always creates a fresh undo entry.
  public mutating func breakCoalescing() {
    activeCoalescingGroup = nil
  }

  /// Pops the most recent undo snapshot and records `current` on the redo stack.
  public mutating func undo(current: Snapshot) -> Snapshot? {
    guard let previous = undoStack.popLast() else { return nil }
    undoMemoryBytes = max(0, undoMemoryBytes - sanitizedCost(of: previous))
    activeCoalescingGroup = nil

    pushRedo(current)
    return previous
  }

  /// Pops the most recent redo snapshot and records `current` on the undo stack.
  public mutating func redo(current: Snapshot) -> Snapshot? {
    guard let next = redoStack.popLast() else { return nil }
    redoMemoryBytes = max(0, redoMemoryBytes - sanitizedCost(of: next))
    activeCoalescingGroup = nil

    pushUndoAfterRedo(current)
    return next
  }

  /// Empties both undo and redo stacks and resets coalescing state.
  public mutating func clear() {
    undoStack.removeAll()
    redoStack.removeAll()
    undoMemoryBytes = 0
    redoMemoryBytes = 0
    activeCoalescingGroup = nil
  }

  private mutating func clearRedoStack() {
    redoStack.removeAll()
    redoMemoryBytes = 0
  }

  private mutating func pushRedo(_ snapshot: Snapshot) {
    guard maxEntryCount > 0 else { return }
    let cost = sanitizedCost(of: snapshot)
    guard cost <= maxMemoryBytes else {
      clearRedoStack()
      return
    }

    redoStack.append(snapshot)
    redoMemoryBytes += cost
    while redoStack.count > maxEntryCount {
      if let dropped = redoStack.popFirst() {
        redoMemoryBytes = max(0, redoMemoryBytes - sanitizedCost(of: dropped))
      }
    }
    enforceCombinedMemoryBudget(preferringEvictionFromUndo: true)
  }

  private mutating func pushUndoAfterRedo(_ snapshot: Snapshot) {
    guard maxEntryCount > 0 else { return }
    let cost = sanitizedCost(of: snapshot)
    guard cost <= maxMemoryBytes else {
      undoStack.removeAll()
      undoMemoryBytes = 0
      return
    }

    undoStack.append(snapshot)
    undoMemoryBytes += cost
    while undoStack.count > maxEntryCount {
      if let dropped = undoStack.popFirst() {
        undoMemoryBytes = max(0, undoMemoryBytes - sanitizedCost(of: dropped))
      }
    }
    enforceCombinedMemoryBudget(preferringEvictionFromUndo: false)
  }

  private mutating func enforceUndoBounds() {
    while undoStack.count > maxEntryCount {
      if let dropped = undoStack.popFirst() {
        undoMemoryBytes = max(0, undoMemoryBytes - sanitizedCost(of: dropped))
      }
    }
    while memoryUsageBytes > maxMemoryBytes, let dropped = undoStack.popFirst() {
      undoMemoryBytes = max(0, undoMemoryBytes - sanitizedCost(of: dropped))
    }
  }

  private mutating func enforceCombinedMemoryBudget(preferringEvictionFromUndo: Bool) {
    while memoryUsageBytes > maxMemoryBytes {
      if preferringEvictionFromUndo {
        if let dropped = undoStack.popFirst() {
          undoMemoryBytes = max(0, undoMemoryBytes - sanitizedCost(of: dropped))
        } else if let dropped = redoStack.popFirst() {
          redoMemoryBytes = max(0, redoMemoryBytes - sanitizedCost(of: dropped))
        } else {
          break
        }
      } else {
        if let dropped = redoStack.popFirst() {
          redoMemoryBytes = max(0, redoMemoryBytes - sanitizedCost(of: dropped))
        } else if let dropped = undoStack.popFirst() {
          undoMemoryBytes = max(0, undoMemoryBytes - sanitizedCost(of: dropped))
        } else {
          break
        }
      }
    }
  }

  private func sanitizedCost(of snapshot: Snapshot) -> Int {
    max(0, snapshot.undoMemoryCost)
  }
}

extension UndoHistory: Hashable where Snapshot: Hashable {}

/// Amortized O(1) double-ended queue backed by a contiguous array with periodic head compaction.
///
/// Evicted front slots are cleared to `nil` immediately so evicted snapshots release their heap
/// storage right away rather than waiting for compaction.
private struct BoundedDeque<Element: Sendable>: Sendable {
  private var storage: [Element?] = []
  private var head: Int = 0

  var count: Int { storage.count - head }
  var isEmpty: Bool { count == 0 }

  mutating func append(_ element: Element) {
    storage.append(element)
  }

  mutating func popLast() -> Element? {
    guard !isEmpty else { return nil }
    guard let element = storage.removeLast() else {
      fatalError("BoundedDeque invariant violated: active tail slot was nil")
    }
    if isEmpty {
      storage.removeAll(keepingCapacity: false)
      head = 0
    }
    return element
  }

  mutating func popFirst() -> Element? {
    guard !isEmpty else { return nil }
    let element = storage[head]
    storage[head] = nil
    head += 1
    if isEmpty {
      storage.removeAll(keepingCapacity: false)
      head = 0
    } else if head >= 64 && head * 2 >= storage.count {
      storage.removeFirst(head)
      head = 0
    }
    guard let element else {
      fatalError("BoundedDeque invariant violated: active head slot was nil")
    }
    return element
  }

  mutating func removeAll() {
    storage.removeAll(keepingCapacity: false)
    head = 0
  }
}

extension BoundedDeque: Equatable where Element: Equatable {
  static func == (lhs: BoundedDeque<Element>, rhs: BoundedDeque<Element>) -> Bool {
    guard lhs.count == rhs.count else { return false }
    for offset in 0..<lhs.count
    where lhs.storage[lhs.head + offset] != rhs.storage[rhs.head + offset] {
      return false
    }
    return true
  }
}

extension BoundedDeque: Hashable where Element: Hashable {
  func hash(into hasher: inout Hasher) {
    hasher.combine(count)
    for slot in storage[head...] {
      guard let element = slot else {
        fatalError("BoundedDeque invariant violated: active slot was nil during hashing")
      }
      hasher.combine(element)
    }
  }
}
