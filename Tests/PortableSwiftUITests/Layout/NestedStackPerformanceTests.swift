import PortableSwiftUI
import Testing

@Suite struct NestedStackPerformanceTests {
  /// Builds an alternating `depth`-level VStackLayout / HStackLayout chain where each level contains
  /// a fixed sibling leaf plus the nested stack, ending in a flexible leaf so every level performs
  /// flexibility-ordered distribution.
  private func makeAlternatingNestedStack(depth: Int) -> (root: LayoutNode, deepestLeaf: LayoutNode)
  {
    let deepestLeaf = LayoutNode.flexible(
      minWidth: 10, idealWidth: 40, maxWidth: .infinity,
      minHeight: 10, idealHeight: 20, maxHeight: .infinity
    )
    var current = deepestLeaf

    for level in stride(from: depth - 1, through: 0, by: -1) {
      let sibling = LayoutNode.fixed(width: 16, height: 12)
      if level.isMultiple(of: 2) {
        current = LayoutNode(
          layout: VStackLayout(alignment: .leading, spacing: 4),
          children: [sibling, current]
        )
      } else {
        current = LayoutNode(
          layout: HStackLayout(alignment: .top, spacing: 4),
          children: [sibling, current]
        )
      }
    }

    return (current, deepestLeaf)
  }

  @Test
  func
    `12-level alternating nested VStack and HStack stays within bounded measurement budget and fails without cache`()
  {
    let depth = 12
    let proposal = ProposedViewSize(width: 800, height: 600)
    let measurementBudget = 500
    let uncachedBlowupFloor = 50_000

    // 1. With BoundedProposalCache enabled: linear/polynomial measurements, zero cache overflow.
    let (cachedRoot, cachedLeaf) = makeAlternatingNestedStack(depth: depth)
    let cachedSize = cachedRoot.layout(proposal: proposal)
    let cachedMeasurements = cachedRoot.totalMeasurementCount
    let cachedHits = cachedRoot.totalCacheHitCount
    let maxCacheEntries = cachedRoot.maxProposalCacheEntries

    // 6 horizontal levels subtract 6 * (16 + 4) = 120 width; 6 vertical levels subtract 6 * (12 + 4) = 96 height.
    #expect(cachedSize == Size(width: 800, height: 600))
    #expect(cachedLeaf.frame == Rect(x: 120, y: 96, width: 680, height: 504))
    #expect(cachedMeasurements <= measurementBudget)
    #expect(cachedHits > 0)
    #expect(maxCacheEntries <= BoundedProposalCache.defaultCapacity)

    // 2. With BoundedProposalCache bypassed on the exact same tree: triggers exponential blowup (> 50,000),
    // proving the measurement budget above would fail if the proposal cache were bypassed.
    let (uncachedRoot, uncachedLeaf) = makeAlternatingNestedStack(depth: depth)
    uncachedRoot.setProposalCacheEnabled(false)
    let uncachedSize = uncachedRoot.layout(proposal: proposal)
    let uncachedMeasurements = uncachedRoot.totalMeasurementCount

    #expect(uncachedSize == cachedSize)
    #expect(uncachedLeaf.frame == cachedLeaf.frame)
    #expect(uncachedMeasurements > uncachedBlowupFloor)
    #expect(uncachedMeasurements > cachedMeasurements * 100)
  }

  @Test func `Repeated layout pass with same proposal uses proposal cache cleanly`() {
    let (root, _) = makeAlternatingNestedStack(depth: 12)
    let proposal = ProposedViewSize(width: 640, height: 480)

    root.layout(proposal: proposal)
    let firstPassMeasurements = root.totalMeasurementCount

    // Second pass with identical proposal should require zero additional uncached measurements.
    root.layout(proposal: proposal)
    let secondPassMeasurements = root.totalMeasurementCount
    #expect(secondPassMeasurements == firstPassMeasurements)

    // Invalidating layout clears caches so measurements run fresh again.
    root.invalidateLayout()
    root.layout(proposal: proposal)
    #expect(root.totalMeasurementCount == firstPassMeasurements * 2)
  }
}
