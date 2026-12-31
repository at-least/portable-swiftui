/// A canonicalized single-axis proposal dimension with a strict equivalence relation.
///
/// IEEE 754 `NaN` values are collapsed to a single `.nan` case and `-0.0` is normalized to `+0.0`,
/// so dictionary lookups never suffer from non-reflexive equality or duplicate zero keys.
public enum CanonicalDimension: Hashable, Sendable {
  case unspecified
  case finite(UInt64)
  case positiveInfinity
  case negativeInfinity
  case nan

  public init(_ value: Double?) {
    guard let value else {
      self = .unspecified
      return
    }
    if value.isNaN {
      self = .nan
    } else if value.isInfinite {
      self = value.sign == .minus ? .negativeInfinity : .positiveInfinity
    } else if value == 0 {
      self = .finite(0.0.bitPattern)
    } else {
      self = .finite(value.bitPattern)
    }
  }
}

/// A canonicalized `ProposedViewSize` suitable for hashing and dictionary keys without NaN hazards.
public struct CanonicalProposedSize: Hashable, Sendable {
  public let width: CanonicalDimension
  public let height: CanonicalDimension

  public init(_ proposal: ProposedViewSize) {
    self.width = CanonicalDimension(proposal.width)
    self.height = CanonicalDimension(proposal.height)
  }
}

/// A bounded LRU cache mapping canonicalized `ProposedViewSize` keys to measured `Size` values.
///
/// Memory is strictly capped at `capacity` entries: once full, inserting a new proposal reuses the
/// least-recently-used slot in place in O(1) time.
public struct BoundedProposalCache: Sendable {
  public static let defaultCapacity = 64

  private struct Entry: Sendable {
    var key: CanonicalProposedSize
    var value: Size
    var prev: Int?
    var next: Int?
  }

  public let capacity: Int
  public private(set) var hits: Int = 0
  public private(set) var misses: Int = 0
  public private(set) var evictions: Int = 0

  private var entries: [Entry] = []
  private var indexByKey: [CanonicalProposedSize: Int] = [:]
  private var head: Int?
  private var tail: Int?

  public init(capacity: Int = BoundedProposalCache.defaultCapacity) {
    guard capacity >= 0 else {
      fatalError("BoundedProposalCache capacity must be non-negative, got \(capacity)")
    }
    self.capacity = capacity
  }

  public var count: Int { entries.count }
  public var isEmpty: Bool { entries.isEmpty }

  /// Returns the cached size for `proposal`, promoting the entry to most-recently-used on hit.
  public mutating func lookup(for proposal: ProposedViewSize) -> Size? {
    guard capacity > 0 else {
      misses += 1
      return nil
    }
    let key = CanonicalProposedSize(proposal)
    guard let index = indexByKey[key] else {
      misses += 1
      return nil
    }
    hits += 1
    moveToHead(index)
    return entries[index].value
  }

  /// Stores `size` for `proposal`, evicting the least-recently-used entry when at capacity.
  public mutating func store(_ size: Size, for proposal: ProposedViewSize) {
    guard capacity > 0 else { return }
    let key = CanonicalProposedSize(proposal)

    if let existingIndex = indexByKey[key] {
      entries[existingIndex].value = size
      moveToHead(existingIndex)
      return
    }

    if entries.count < capacity {
      let newIndex = entries.count
      entries.append(Entry(key: key, value: size, prev: nil, next: head))
      if let oldHead = head {
        entries[oldHead].prev = newIndex
      } else {
        tail = newIndex
      }
      head = newIndex
      indexByKey[key] = newIndex
      return
    }

    // At capacity: reuse the least-recently-used tail slot in place.
    guard let evictIndex = tail else { return }
    let evictedKey = entries[evictIndex].key
    indexByKey.removeValue(forKey: evictedKey)
    evictions += 1

    entries[evictIndex].key = key
    entries[evictIndex].value = size
    indexByKey[key] = evictIndex
    moveToHead(evictIndex)
  }

  /// Clears all cached entries while keeping capacity intact.
  public mutating func removeAll() {
    entries.removeAll(keepingCapacity: false)
    indexByKey.removeAll(keepingCapacity: false)
    head = nil
    tail = nil
  }

  /// Clears all cached entries and resets hit, miss, and eviction counters.
  public mutating func reset() {
    removeAll()
    hits = 0
    misses = 0
    evictions = 0
  }

  private mutating func moveToHead(_ index: Int) {
    guard head != index else { return }

    let prevIndex = entries[index].prev
    let nextIndex = entries[index].next

    if let prevIndex {
      entries[prevIndex].next = nextIndex
    }
    if let nextIndex {
      entries[nextIndex].prev = prevIndex
    }
    if tail == index {
      tail = prevIndex
    }

    entries[index].prev = nil
    entries[index].next = head
    if let oldHead = head {
      entries[oldHead].prev = index
    }
    head = index
    if tail == nil {
      tail = index
    }
  }
}
