/// Properties describing how a `Layout` interacts with its children and parent containers.
public struct LayoutProperties: Hashable, Sendable {
  /// The primary orientation of a stack layout, or `nil` for non-stack layouts.
  public var stackOrientation: Axis?

  public init(stackOrientation: Axis? = nil) {
    self.stackOrientation = stackOrientation
  }
}

/// A key for attaching custom metadata values to a `LayoutNode` and reading them on `LayoutSubview`.
public protocol LayoutValueKey {
  associatedtype Value: Sendable
  static var defaultValue: Value { get }
}

/// Type-erased storage for custom `LayoutValueKey` entries on a `LayoutNode`.
public struct LayoutValues: Sendable {
  private var storage: [ObjectIdentifier: any Sendable] = [:]

  public init() {}

  public subscript<K: LayoutValueKey>(key: K.Type) -> K.Value {
    get {
      (storage[ObjectIdentifier(key)] as? K.Value) ?? K.defaultValue
    }
    set {
      storage[ObjectIdentifier(key)] = newValue
    }
  }

  /// Whether no value is set.
  internal var isEmpty: Bool {
    storage.isEmpty
  }

  /// `self` with every entry of `overrides` in place of its own: where both hold a value for a key, the one of
  /// `overrides` is kept.
  internal func merging(_ overrides: LayoutValues) -> LayoutValues {
    guard !overrides.isEmpty else { return self }
    var merged = self
    for (key, value) in overrides.storage {
      merged.storage[key] = value
    }
    return merged
  }
}

/// A two-pass layout container that measures and places a collection of subviews.
public protocol Layout: Sendable {
  associatedtype Cache = Void

  static var layoutProperties: LayoutProperties { get }

  func makeCache(subviews: LayoutSubviews) -> Cache
  func updateCache(_ cache: inout Cache, subviews: LayoutSubviews)

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Size

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  )

  func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Double?

  func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Double?
}

extension Layout {
  public static var layoutProperties: LayoutProperties { LayoutProperties() }

  public func updateCache(_ cache: inout Cache, subviews: LayoutSubviews) {
    cache = makeCache(subviews: subviews)
  }

  public func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Double? {
    nil
  }

  public func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Double? {
    nil
  }
}

extension Layout where Cache == Void {
  public func makeCache(subviews: LayoutSubviews) { () }
}

/// A proxy representing a single child of a `Layout` during measurement and placement.
///
/// `LayoutSubview` is single-owner and never crosses concurrency boundaries.
public struct LayoutSubview {
  private let node: LayoutNode
  private let parentStackOrientation: Axis?

  init(node: LayoutNode, parentStackOrientation: Axis?) {
    self.node = node
    self.parentStackOrientation = parentStackOrientation
  }

  /// The layout priority assigned to this subview (default `0`).
  public var priority: Double { node.priority }

  /// Whether this subview represents a `SpacerLayout`.
  public var isSpacer: Bool { node.isSpacer }

  /// Reads a custom `LayoutValueKey` value attached to this subview.
  public subscript<K: LayoutValueKey>(key: K.Type) -> K.Value {
    node.layoutValues[key]
  }

  /// Measures the subview for `proposal`, consulting the subview's bounded proposal cache.
  public func sizeThatFits(_ proposal: ProposedViewSize) -> Size {
    node.measure(proposal: proposal, parentStackOrientation: parentStackOrientation)
  }

  /// Measures the subview and returns its `ViewDimensions` including any explicit alignment guides.
  public func dimensions(in proposal: ProposedViewSize) -> ViewDimensions {
    node.dimensions(in: proposal, parentStackOrientation: parentStackOrientation)
  }

  /// Places the subview at `position` (in the parent's coordinate space), anchored by `anchor`.
  public func place(
    at position: Point,
    anchor: UnitPoint = .topLeading,
    proposal: ProposedViewSize
  ) {
    node.place(
      at: position,
      anchor: anchor,
      proposal: proposal,
      parentStackOrientation: parentStackOrientation
    )
  }
}

@available(*, unavailable)
extension LayoutSubview: Sendable {}

/// A random-access collection of `LayoutSubview` proxies passed to a `Layout`.
public struct LayoutSubviews: RandomAccessCollection {
  public typealias Element = LayoutSubview
  public typealias Index = Int

  private let nodes: ArraySlice<LayoutNode>
  private let parentStackOrientation: Axis?

  init(nodes: [LayoutNode], parentStackOrientation: Axis?) {
    self.nodes = nodes[...]
    self.parentStackOrientation = parentStackOrientation
  }

  private init(slice: ArraySlice<LayoutNode>, parentStackOrientation: Axis?) {
    self.nodes = slice
    self.parentStackOrientation = parentStackOrientation
  }

  public var startIndex: Int { nodes.startIndex }
  public var endIndex: Int { nodes.endIndex }

  public subscript(index: Int) -> LayoutSubview {
    LayoutSubview(node: nodes[index], parentStackOrientation: parentStackOrientation)
  }

  public subscript(bounds: Range<Int>) -> LayoutSubviews {
    LayoutSubviews(slice: nodes[bounds], parentStackOrientation: parentStackOrientation)
  }
}

@available(*, unavailable)
extension LayoutSubviews: Sendable {}

/// Type-erased runner holding a concrete `Layout` and its typed `Cache`.
private protocol AnyLayoutRunner: AnyObject {
  var properties: LayoutProperties { get }
  var isSpacer: Bool { get }
  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    parentStackOrientation: Axis?
  ) -> Size
  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    parentStackOrientation: Axis?
  )
  func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) -> Double?
  func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) -> Double?
  func updateCache(subviews: LayoutSubviews)
  func invalidateCache()
}

private final class ConcreteLayoutRunner<L: Layout>: AnyLayoutRunner {
  private let layout: L
  private var cache: L.Cache?

  init(layout: L) {
    self.layout = layout
  }

  var properties: LayoutProperties { L.layoutProperties }
  var isSpacer: Bool { layout is SpacerLayout }

  private func ensureCache(subviews: LayoutSubviews) -> L.Cache {
    if let existing = cache {
      return existing
    }
    let created = layout.makeCache(subviews: subviews)
    cache = created
    return created
  }

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    parentStackOrientation: Axis?
  ) -> Size {
    if let spacer = layout as? SpacerLayout {
      return spacer.sizeThatFits(proposal: proposal, parentStackOrientation: parentStackOrientation)
    }
    var currentCache = ensureCache(subviews: subviews)
    let result = layout.sizeThatFits(
      proposal: proposal, subviews: subviews, cache: &currentCache)
    cache = currentCache
    return result
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    parentStackOrientation: Axis?
  ) {
    var currentCache = ensureCache(subviews: subviews)
    layout.placeSubviews(
      in: bounds, proposal: proposal, subviews: subviews, cache: &currentCache)
    cache = currentCache
  }

  func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) -> Double? {
    var currentCache = ensureCache(subviews: subviews)
    let value = layout.explicitAlignment(
      of: guide, in: bounds, proposal: proposal, subviews: subviews, cache: &currentCache)
    cache = currentCache
    return value
  }

  func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) -> Double? {
    var currentCache = ensureCache(subviews: subviews)
    let value = layout.explicitAlignment(
      of: guide, in: bounds, proposal: proposal, subviews: subviews, cache: &currentCache)
    cache = currentCache
    return value
  }

  func updateCache(subviews: LayoutSubviews) {
    if var existing = cache {
      layout.updateCache(&existing, subviews: subviews)
      cache = existing
    } else {
      cache = layout.makeCache(subviews: subviews)
    }
  }

  func invalidateCache() {
    cache = nil
  }
}

/// A single-owner layout tree node supporting two-pass measurement, placement, bounded proposal caching,
/// and deterministic measurement counting for Tier 1 unit tests.
public final class LayoutNode {
  private enum Kind {
    case container(any AnyLayoutRunner)
    case leaf((ProposedViewSize) -> Size)
  }

  private let kind: Kind
  public private(set) var children: [LayoutNode]
  public var priority: Double
  public var layoutValues: LayoutValues
  public var explicitHorizontalGuides: [HorizontalAlignment: (ViewDimensions) -> Double]
  public var explicitVerticalGuides: [VerticalAlignment: (ViewDimensions) -> Double]

  /// Bounded LRU cache of `ProposedViewSize -> Size` for this node.
  public private(set) var proposalCache: BoundedProposalCache

  /// Enables or bypasses `proposalCache` on this node. Setting `false` forces every measurement call
  /// to compute uncached, useful for verifying cache effectiveness in regression tests.
  public var isProposalCacheEnabled: Bool = true

  /// Number of uncached `sizeThatFits` evaluations executed by this node.
  public private(set) var measurementCount: Int = 0

  /// Number of `place` calls executed on this node.
  public private(set) var placementCount: Int = 0

  /// Most recently placed size of this node.
  public private(set) var size: Size = Size(width: 0, height: 0)

  /// Most recently placed frame of this node in the root layout coordinate space.
  public private(set) var frame: Rect = Rect(x: 0, y: 0, width: 0, height: 0)

  private var lastParentStackOrientation: Axis?

  /// Creates a container node driven by `layout`.
  public init<L: Layout>(
    layout: L,
    children: [LayoutNode] = [],
    priority: Double = 0,
    layoutValues: LayoutValues = LayoutValues(),
    explicitHorizontalGuides: [HorizontalAlignment: (ViewDimensions) -> Double] = [:],
    explicitVerticalGuides: [VerticalAlignment: (ViewDimensions) -> Double] = [:],
    proposalCacheCapacity: Int = BoundedProposalCache.defaultCapacity
  ) {
    self.kind = .container(ConcreteLayoutRunner(layout: layout))
    self.children = children
    self.priority = priority
    self.layoutValues = layoutValues
    self.explicitHorizontalGuides = explicitHorizontalGuides
    self.explicitVerticalGuides = explicitVerticalGuides
    self.proposalCache = BoundedProposalCache(capacity: proposalCacheCapacity)
  }

  /// Creates a leaf node backed by a custom measurement function.
  public init(
    priority: Double = 0,
    layoutValues: LayoutValues = LayoutValues(),
    explicitHorizontalGuides: [HorizontalAlignment: (ViewDimensions) -> Double] = [:],
    explicitVerticalGuides: [VerticalAlignment: (ViewDimensions) -> Double] = [:],
    proposalCacheCapacity: Int = BoundedProposalCache.defaultCapacity,
    measure: @escaping (ProposedViewSize) -> Size
  ) {
    self.kind = .leaf(measure)
    self.children = []
    self.priority = priority
    self.layoutValues = layoutValues
    self.explicitHorizontalGuides = explicitHorizontalGuides
    self.explicitVerticalGuides = explicitVerticalGuides
    self.proposalCache = BoundedProposalCache(capacity: proposalCacheCapacity)
  }

  /// Creates a fixed-size stub leaf that always measures to `(width, height)`.
  public static func fixed(
    width: Double,
    height: Double,
    priority: Double = 0,
    explicitHorizontalGuides: [HorizontalAlignment: (ViewDimensions) -> Double] = [:],
    explicitVerticalGuides: [VerticalAlignment: (ViewDimensions) -> Double] = [:],
    proposalCacheCapacity: Int = BoundedProposalCache.defaultCapacity
  ) -> LayoutNode {
    let fixedSize = Size(width: max(0, width), height: max(0, height))
    return LayoutNode(
      priority: priority,
      explicitHorizontalGuides: explicitHorizontalGuides,
      explicitVerticalGuides: explicitVerticalGuides,
      proposalCacheCapacity: proposalCacheCapacity
    ) { _ in fixedSize }
  }

  /// Creates a flexible stub leaf that clamps finite proposals to `[min, max]` and uses `ideal` when unspecified.
  public static func flexible(
    minWidth: Double = 0,
    idealWidth: Double = 10,
    maxWidth: Double = .infinity,
    minHeight: Double = 0,
    idealHeight: Double = 10,
    maxHeight: Double = .infinity,
    priority: Double = 0,
    explicitHorizontalGuides: [HorizontalAlignment: (ViewDimensions) -> Double] = [:],
    explicitVerticalGuides: [VerticalAlignment: (ViewDimensions) -> Double] = [:],
    proposalCacheCapacity: Int = BoundedProposalCache.defaultCapacity
  ) -> LayoutNode {
    LayoutNode(
      priority: priority,
      explicitHorizontalGuides: explicitHorizontalGuides,
      explicitVerticalGuides: explicitVerticalGuides,
      proposalCacheCapacity: proposalCacheCapacity
    ) { proposal in
      let width = Self.resolveFlexibleLeafAxis(
        proposal.width, min: minWidth, ideal: idealWidth, max: maxWidth)
      let height = Self.resolveFlexibleLeafAxis(
        proposal.height, min: minHeight, ideal: idealHeight, max: maxHeight)
      return Size(width: width, height: height)
    }
  }

  /// Creates a spacer node using `SpacerLayout`.
  public static func spacer(
    minLength: Double? = nil,
    axis: Axis? = nil,
    priority: Double = 0,
    proposalCacheCapacity: Int = BoundedProposalCache.defaultCapacity
  ) -> LayoutNode {
    LayoutNode(
      layout: SpacerLayout(minLength: minLength, axis: axis),
      priority: priority,
      proposalCacheCapacity: proposalCacheCapacity
    )
  }

  public var isSpacer: Bool {
    switch kind {
    case .container(let runner): runner.isSpacer
    case .leaf: false
    }
  }

  public var isLeaf: Bool {
    switch kind {
    case .container: false
    case .leaf: true
    }
  }

  /// Sum of uncached measurement evaluations across this node and all descendants.
  public var totalMeasurementCount: Int {
    children.reduce(measurementCount) { $0 + $1.totalMeasurementCount }
  }

  /// Sum of uncached measurement evaluations across leaf nodes in this subtree.
  public var leafMeasurementCount: Int {
    let own = isLeaf ? measurementCount : 0
    return children.reduce(own) { $0 + $1.leafMeasurementCount }
  }

  /// Sum of proposal cache hits across this node and all descendants.
  public var totalCacheHitCount: Int {
    children.reduce(proposalCache.hits) { $0 + $1.totalCacheHitCount }
  }

  /// Maximum number of entries currently stored in any single node's proposal cache in this subtree.
  public var maxProposalCacheEntries: Int {
    children.reduce(proposalCache.count) { max($0, $1.maxProposalCacheEntries) }
  }

  /// Enables or disables the proposal cache recursively across this subtree.
  public func setProposalCacheEnabled(_ enabled: Bool) {
    isProposalCacheEnabled = enabled
    for child in children {
      child.setProposalCacheEnabled(enabled)
    }
  }

  /// Updates the layout's custom cache via `Layout.updateCache(_:subviews:)` and clears cached proposals.
  public func updateLayoutCache() {
    proposalCache.removeAll()
    if case .container(let runner) = kind {
      let subviews = LayoutSubviews(
        nodes: children,
        parentStackOrientation: runner.properties.stackOrientation
      )
      runner.updateCache(subviews: subviews)
    }
  }

  /// Clears cached layout state across this subtree without resetting diagnostic counters.
  public func invalidateLayout() {
    proposalCache.removeAll()
    if case .container(let runner) = kind {
      runner.invalidateCache()
    }
    for child in children {
      child.invalidateLayout()
    }
  }

  /// Clears all caches and resets measurement, placement, and cache counters across this subtree.
  public func resetCountersAndCaches() {
    measurementCount = 0
    placementCount = 0
    proposalCache.reset()
    if case .container(let runner) = kind {
      runner.invalidateCache()
    }
    for child in children {
      child.resetCountersAndCaches()
    }
  }

  /// Runs a full two-pass layout (measure then place) with `proposal`, placing the root at `origin`.
  @discardableResult
  public func layout(proposal: ProposedViewSize, origin: Point = Point(x: 0, y: 0)) -> Size {
    let measured = measure(proposal: proposal, parentStackOrientation: nil)
    place(at: origin, anchor: .topLeading, proposal: proposal, parentStackOrientation: nil)
    return measured
  }

  /// Runs a full two-pass layout proposing `rect.width` x `rect.height` at `(rect.x, rect.y)`.
  @discardableResult
  public func layout(in rect: Rect) -> Size {
    layout(
      proposal: ProposedViewSize(width: rect.width, height: rect.height),
      origin: Point(x: rect.x, y: rect.y)
    )
  }

  /// Measures this node for `proposal`, consulting `proposalCache` when enabled.
  public func measure(
    proposal: ProposedViewSize,
    parentStackOrientation: Axis? = nil
  ) -> Size {
    if isSpacer && lastParentStackOrientation != parentStackOrientation {
      proposalCache.removeAll()
      lastParentStackOrientation = parentStackOrientation
    }

    if isProposalCacheEnabled, let cached = proposalCache.lookup(for: proposal) {
      return cached
    }

    measurementCount += 1
    let measured: Size
    switch kind {
    case .leaf(let measureLeaf):
      measured = measureLeaf(proposal)
    case .container(let runner):
      let subviews = LayoutSubviews(
        nodes: children,
        parentStackOrientation: runner.properties.stackOrientation
      )
      measured = runner.sizeThatFits(
        proposal: proposal,
        subviews: subviews,
        parentStackOrientation: parentStackOrientation
      )
    }

    if isProposalCacheEnabled {
      proposalCache.store(measured, for: proposal)
    }
    return measured
  }

  /// Queries an explicit horizontal alignment guide from this node's explicit overrides or its `Layout`.
  public func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize
  ) -> Double? {
    if let override = explicitHorizontalGuides[guide] {
      return override(ViewDimensions(width: bounds.width, height: bounds.height))
    }
    guard case .container(let runner) = kind else { return nil }
    let subviews = LayoutSubviews(
      nodes: children,
      parentStackOrientation: runner.properties.stackOrientation
    )
    return runner.explicitAlignment(of: guide, in: bounds, proposal: proposal, subviews: subviews)
  }

  /// Queries an explicit vertical alignment guide from this node's explicit overrides or its `Layout`.
  public func explicitAlignment(
    of guide: VerticalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize
  ) -> Double? {
    if let override = explicitVerticalGuides[guide] {
      return override(ViewDimensions(width: bounds.width, height: bounds.height))
    }
    guard case .container(let runner) = kind else { return nil }
    let subviews = LayoutSubviews(
      nodes: children,
      parentStackOrientation: runner.properties.stackOrientation
    )
    return runner.explicitAlignment(of: guide, in: bounds, proposal: proposal, subviews: subviews)
  }

  func dimensions(
    in proposal: ProposedViewSize,
    parentStackOrientation: Axis?
  ) -> ViewDimensions {
    let measured = measure(proposal: proposal, parentStackOrientation: parentStackOrientation)
    let base = ViewDimensions(size: measured)
    let localBounds = Rect(x: 0, y: 0, width: measured.width, height: measured.height)

    var resolvedH: [HorizontalAlignment: Double] = [:]
    var resolvedV: [VerticalAlignment: Double] = [:]

    if case .container(let runner) = kind {
      let subviews = LayoutSubviews(
        nodes: children,
        parentStackOrientation: runner.properties.stackOrientation
      )
      for guide in [HorizontalAlignment.leading, .center, .trailing] {
        if let value = runner.explicitAlignment(
          of: guide, in: localBounds, proposal: proposal, subviews: subviews)
        {
          resolvedH[guide] = value
        }
      }
      for guide in [
        VerticalAlignment.top, .center, .bottom, .firstTextBaseline, .lastTextBaseline,
      ] {
        if let value = runner.explicitAlignment(
          of: guide, in: localBounds, proposal: proposal, subviews: subviews)
        {
          resolvedV[guide] = value
        }
      }
    }

    for (guide, compute) in explicitHorizontalGuides {
      resolvedH[guide] = compute(base)
    }
    for (guide, compute) in explicitVerticalGuides {
      resolvedV[guide] = compute(base)
    }

    guard !resolvedH.isEmpty || !resolvedV.isEmpty else {
      return base
    }
    return ViewDimensions(
      size: measured,
      explicitHorizontal: resolvedH,
      explicitVertical: resolvedV
    )
  }

  func place(
    at position: Point,
    anchor: UnitPoint,
    proposal: ProposedViewSize,
    parentStackOrientation: Axis?
  ) {
    placementCount += 1
    let measured = measure(proposal: proposal, parentStackOrientation: parentStackOrientation)
    let originX = position.x - measured.width * anchor.x
    let originY = position.y - measured.height * anchor.y
    size = measured
    frame = Rect(x: originX, y: originY, width: measured.width, height: measured.height)

    if case .container(let runner) = kind {
      let subviews = LayoutSubviews(
        nodes: children,
        parentStackOrientation: runner.properties.stackOrientation
      )
      runner.placeSubviews(
        in: frame,
        proposal: proposal,
        subviews: subviews,
        parentStackOrientation: parentStackOrientation
      )
    }
  }

  private static func resolveFlexibleLeafAxis(
    _ proposed: Double?,
    min minVal: Double,
    ideal: Double,
    max maxVal: Double
  ) -> Double {
    let lower = Swift.max(0, minVal)
    let upper = Swift.max(lower, maxVal)
    guard let proposed, !proposed.isNaN else {
      return Swift.min(upper, Swift.max(lower, ideal))
    }
    if proposed.isInfinite {
      return proposed.sign == .minus ? lower : upper
    }
    return Swift.min(upper, Swift.max(lower, proposed))
  }
}

@available(*, unavailable)
extension LayoutNode: Sendable {}
