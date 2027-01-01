import PortableSwiftUI
import Testing

@Suite struct ProposalCacheTests {
  @Test func `CanonicalProposedSize eliminates NaN and signed-zero key hazards`() {
    let nanA = CanonicalProposedSize(ProposedViewSize(width: .nan, height: 10))
    let nanB = CanonicalProposedSize(ProposedViewSize(width: .signalingNaN, height: 10))
    #expect(nanA == nanB)
    #expect(nanA.hashValue == nanB.hashValue)

    let negZero = CanonicalProposedSize(ProposedViewSize(width: -0.0, height: -0.0))
    let posZero = CanonicalProposedSize(ProposedViewSize(width: 0.0, height: 0.0))
    #expect(negZero == posZero)
    #expect(negZero.hashValue == posZero.hashValue)

    let unspecified = CanonicalProposedSize(.unspecified)
    let zero = CanonicalProposedSize(.zero)
    let posInf = CanonicalProposedSize(.infinity)
    let negInf = CanonicalProposedSize(ProposedViewSize(width: -.infinity, height: -.infinity))
    #expect(unspecified != zero)
    #expect(zero != posInf)
    #expect(posInf != negInf)
    #expect(unspecified != nanA)
  }

  @Test func `BoundedProposalCache handles NaN lookups without duplicating entries`() {
    var cache = BoundedProposalCache(capacity: 8)
    let nanProposal = ProposedViewSize(width: .nan, height: .nan)
    let expectedSize = Size(width: 20, height: 30)

    #expect(cache.lookup(for: nanProposal) == nil)
    cache.store(expectedSize, for: nanProposal)
    #expect(cache.count == 1)

    for _ in 0..<25 {
      #expect(
        cache.lookup(for: ProposedViewSize(width: .nan, height: .signalingNaN)) == expectedSize)
      cache.store(expectedSize, for: ProposedViewSize(width: .nan, height: .nan))
    }

    #expect(cache.count == 1)
    #expect(cache.hits == 25)
    #expect(cache.misses == 1)
    #expect(cache.evictions == 0)
  }

  @Test func `BoundedProposalCache enforces LRU eviction and strict capacity cap`() {
    var cache = BoundedProposalCache(capacity: 3)
    let p1 = ProposedViewSize(width: 10, height: 10)
    let p2 = ProposedViewSize(width: 20, height: 20)
    let p3 = ProposedViewSize(width: 30, height: 30)
    let p4 = ProposedViewSize(width: 40, height: 40)

    cache.store(Size(width: 1, height: 1), for: p1)
    cache.store(Size(width: 2, height: 2), for: p2)
    cache.store(Size(width: 3, height: 3), for: p3)
    #expect(cache.count == 3)

    // Promote p1 to most-recently-used so p2 becomes least-recently-used.
    #expect(cache.lookup(for: p1) == Size(width: 1, height: 1))

    // Inserting p4 must evict p2, keeping p1, p3, p4.
    cache.store(Size(width: 4, height: 4), for: p4)
    #expect(cache.count == 3)
    #expect(cache.evictions == 1)
    #expect(cache.lookup(for: p2) == nil)
    #expect(cache.lookup(for: p1) == Size(width: 1, height: 1))
    #expect(cache.lookup(for: p3) == Size(width: 3, height: 3))
    #expect(cache.lookup(for: p4) == Size(width: 4, height: 4))
  }

  @Test func `BoundedProposalCache stays bounded under 10_000 distinct proposals`() {
    var cache = BoundedProposalCache(capacity: BoundedProposalCache.defaultCapacity)
    for i in 0..<10_000 {
      let proposal = ProposedViewSize(width: Double(i), height: Double(i * 2))
      cache.store(Size(width: Double(i), height: Double(i)), for: proposal)
      #expect(cache.count <= BoundedProposalCache.defaultCapacity)
    }
    #expect(cache.count == BoundedProposalCache.defaultCapacity)
    #expect(cache.evictions == 10_000 - BoundedProposalCache.defaultCapacity)

    // Most recent entries are retained; oldest entry was evicted.
    #expect(cache.lookup(for: ProposedViewSize(width: 0, height: 0)) == nil)
    #expect(
      cache.lookup(for: ProposedViewSize(width: 9_999, height: 19_998))
        == Size(width: 9_999, height: 9_999))

    cache.reset()
    #expect(cache.isEmpty)
    #expect(cache.hits == 0)
    #expect(cache.misses == 0)
    #expect(cache.evictions == 0)
  }

  @Test func `Zero-capacity BoundedProposalCache stores nothing`() {
    var cache = BoundedProposalCache(capacity: 0)
    let proposal = ProposedViewSize(width: 50, height: 50)
    cache.store(Size(width: 50, height: 50), for: proposal)
    #expect(cache.isEmpty)
    #expect(cache.lookup(for: proposal) == nil)
    #expect(cache.misses == 1)
  }
}
