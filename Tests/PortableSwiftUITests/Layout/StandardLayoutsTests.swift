import PortableSwiftUI
import Testing

private enum BadgeAnchorHorizontalID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double {
    context.width / 2
  }
}

private enum CustomTagKey: LayoutValueKey {
  static let defaultValue: String = "default"
}

private struct TagReadingLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let totalWidth = subviews.reduce(0.0) { partial, subview in
      let bonus = subview[CustomTagKey.self] == "boost" ? 10.0 : 0.0
      return partial + subview.sizeThatFits(proposal).width + bonus
    }
    return Size(width: totalWidth, height: 20)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    var x = bounds.x
    for subview in subviews {
      let childSize = subview.sizeThatFits(proposal)
      subview.place(at: Point(x: x, y: bounds.y), proposal: proposal)
      x += childSize.width + (subview[CustomTagKey.self] == "boost" ? 10.0 : 0.0)
    }
  }
}

private struct CachedRowLayout: Layout {
  struct Cache: Sendable {
    var makeCount: Int
    var updateCount: Int
    var childWidths: [Double]
  }

  func makeCache(subviews: LayoutSubviews) -> Cache {
    Cache(
      makeCount: 1,
      updateCount: 0,
      childWidths: subviews.map { $0.sizeThatFits(.unspecified).width }
    )
  }

  func updateCache(_ cache: inout Cache, subviews: LayoutSubviews) {
    cache.updateCount += 1
    cache.childWidths = subviews.map { $0.sizeThatFits(.unspecified).width }
  }

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Size {
    let totalWidth = cache.childWidths.reduce(0, +) + Double(cache.updateCount) * 5
    return Size(width: totalWidth, height: 24)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) {
    var x = bounds.x
    for (index, subview) in subviews.enumerated() {
      let width = cache.childWidths[index]
      subview.place(
        at: Point(x: x, y: bounds.y),
        proposal: ProposedViewSize(width: width, height: bounds.height)
      )
      x += width
    }
  }

  func explicitAlignment(
    of guide: HorizontalAlignment,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Cache
  ) -> Double? {
    guide == .leading ? 7 : nil
  }
}

@Suite struct StandardLayoutsTests {
  // MARK: - VStackLayout & HStackLayout

  @Test func `VStackLayout uses default spacing 8 and respects alignment and origin`() {
    let top = LayoutNode.fixed(width: 40, height: 20)
    let middle = LayoutNode.fixed(width: 100, height: 30)
    let bottom = LayoutNode.fixed(width: 60, height: 10)

    let stack = LayoutNode(
      layout: VStackLayout(alignment: .trailing),
      children: [top, middle, bottom]
    )

    let measured = stack.layout(in: Rect(x: 10, y: 20, width: 200, height: 200))
    #expect(measured == Size(width: 100, height: 20 + 8 + 30 + 8 + 10))
    #expect(stack.frame == Rect(x: 10, y: 20, width: 100, height: 76))
    #expect(top.frame == Rect(x: 70, y: 20, width: 40, height: 20))
    #expect(middle.frame == Rect(x: 10, y: 48, width: 100, height: 30))
    #expect(bottom.frame == Rect(x: 50, y: 86, width: 60, height: 10))
  }

  @Test func `HStackLayout distributes finite width by flexibility order`() {
    let fixed = LayoutNode.fixed(width: 30, height: 20)
    let boundedFlex = LayoutNode.flexible(
      minWidth: 10, idealWidth: 20, maxWidth: 40, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let unboundedFlex = LayoutNode.flexible(
      minWidth: 0, idealWidth: 10, maxWidth: .infinity, minHeight: 20, idealHeight: 20,
      maxHeight: 20)

    let stack = LayoutNode(
      layout: HStackLayout(alignment: .top, spacing: 0),
      children: [unboundedFlex, boundedFlex, fixed]
    )

    let size = stack.layout(proposal: ProposedViewSize(width: 120, height: 50))
    #expect(size == Size(width: 120, height: 20))
    // fixed takes 30 (flex 0), remaining 90 split among boundedFlex (flex 30) and unboundedFlex (flex inf):
    // boundedFlex offered 45, caps at 40; remaining 50 goes to unboundedFlex.
    #expect(unboundedFlex.frame == Rect(x: 0, y: 0, width: 50, height: 20))
    #expect(boundedFlex.frame == Rect(x: 50, y: 0, width: 40, height: 20))
    #expect(fixed.frame == Rect(x: 90, y: 0, width: 30, height: 20))
  }

  @Test func `HStackLayout prioritizes higher layoutPriority while preserving lower minimums`() {
    let low = LayoutNode.flexible(
      minWidth: 20, idealWidth: 50, maxWidth: 100,
      minHeight: 10, idealHeight: 10, maxHeight: 10,
      priority: 0
    )
    let high = LayoutNode.flexible(
      minWidth: 10, idealWidth: 50, maxWidth: 70,
      minHeight: 10, idealHeight: 10, maxHeight: 10,
      priority: 1
    )

    let stack = LayoutNode(
      layout: HStackLayout(spacing: 0),
      children: [low, high]
    )

    let size = stack.layout(proposal: ProposedViewSize(width: 100, height: 40))
    #expect(size == Size(width: 100, height: 10))
    // high (priority 1) sees 100 - 20 (low's min) = 80 available, takes its max 70.
    // low (priority 0) gets the remaining 30.
    #expect(high.frame.width == 70)
    #expect(low.frame.width == 30)
    #expect(low.frame.x == 0)
    #expect(high.frame.x == 30)
  }

  /// A text of 117 pt that wraps: its minimum is one character wide, so its flexibility is finite, where a Spacer's is
  /// infinite.
  @Test
  func
    `HStackLayout sizes a less flexible child to its ideal width before a Spacer takes the rest`()
  {
    let text = LayoutNode.flexible(
      minWidth: 9, idealWidth: 117, maxWidth: 117, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let spacer = LayoutNode.spacer()
    let stack = LayoutNode(layout: HStackLayout(), children: [text, spacer])

    // 150 pt holds the text and the spacer's minimum of 8 with room to spare: the text is offered all the space
    // less that minimum and takes its ideal width, where an equal share of 71 used to shrink it.
    let size = stack.layout(proposal: ProposedViewSize(width: 150, height: 40))
    #expect(size == Size(width: 150, height: 20))
    #expect(text.frame == Rect(x: 0, y: 0, width: 117, height: 20))
    #expect(spacer.frame == Rect(x: 117, y: 10, width: 33, height: 0))

    // Where the text does not fit, it shrinks to the space left and the spacer keeps its minimum.
    _ = stack.layout(proposal: ProposedViewSize(width: 100, height: 40))
    #expect(text.frame.width == 92)
    #expect(spacer.frame.width == 8)

    // The same with the spacer first, each child in its own place.
    let reversed = LayoutNode(layout: HStackLayout(), children: [spacer, text])
    _ = reversed.layout(proposal: ProposedViewSize(width: 150, height: 40))
    #expect(spacer.frame == Rect(x: 0, y: 10, width: 33, height: 0))
    #expect(text.frame == Rect(x: 33, y: 0, width: 117, height: 20))
  }

  @Test func `HStackLayout divides the remainder equally between two Spacers`() {
    let fixed = LayoutNode.fixed(width: 30, height: 20)
    let first = LayoutNode.spacer()
    let second = LayoutNode.spacer()
    let stack = LayoutNode(layout: HStackLayout(), children: [fixed, first, second])

    let size = stack.layout(proposal: ProposedViewSize(width: 130, height: 40))
    #expect(size == Size(width: 130, height: 20))
    #expect(fixed.frame == Rect(x: 0, y: 0, width: 30, height: 20))
    #expect(first.frame == Rect(x: 30, y: 10, width: 50, height: 0))
    #expect(second.frame == Rect(x: 80, y: 10, width: 50, height: 0))
  }

  @Test
  func
    `HStackLayout divides the space equally between children of one flexibility that together exceed it`()
  {
    let first = LayoutNode.flexible(
      minWidth: 10, idealWidth: 100, maxWidth: 100, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let second = LayoutNode.flexible(
      minWidth: 10, idealWidth: 100, maxWidth: 100, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let stack = LayoutNode(
      layout: HStackLayout(spacing: 0), children: [first, second])

    // Two texts of the same flexibility wrap alike: 120 pt is more than either needs with the other beside it, and
    // each is offered half.
    _ = stack.layout(proposal: ProposedViewSize(width: 120, height: 20))
    #expect(first.frame == Rect(x: 0, y: 0, width: 60, height: 20))
    #expect(second.frame == Rect(x: 60, y: 0, width: 60, height: 20))

    // Of two of different flexibility, both finite, each is offered half: children of one tier share the space
    // alike, however their flexibilities differ.
    let stiff = LayoutNode.flexible(
      minWidth: 50, idealWidth: 80, maxWidth: 80, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let mixed = LayoutNode(layout: HStackLayout(spacing: 0), children: [first, stiff])
    _ = mixed.layout(proposal: ProposedViewSize(width: 120, height: 20))
    #expect(first.frame == Rect(x: 0, y: 0, width: 60, height: 20))
    #expect(stiff.frame == Rect(x: 60, y: 0, width: 60, height: 20))
  }

  @Test
  func
    `HStackLayout divides the space between two texts whose flexibilities differ by one character`()
  {
    // Two texts that wrap, the second a character longer than the first, in a stack too narrow for either.
    let shorter = LayoutNode.flexible(
      minWidth: 9, idealWidth: 117, maxWidth: 117, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let longer = LayoutNode.flexible(
      minWidth: 9, idealWidth: 126, maxWidth: 126, minHeight: 20, idealHeight: 20, maxHeight: 20)
    let stack = LayoutNode(layout: HStackLayout(spacing: 0), children: [shorter, longer])

    // Both are of a finite flexibility, so they share the space equally and wrap alike. The longer one used to be
    // sized after the shorter one, as the more flexible, and to be left the shorter one's minimum.
    _ = stack.layout(proposal: ProposedViewSize(width: 120, height: 20))
    #expect(shorter.frame == Rect(x: 0, y: 0, width: 60, height: 20))
    #expect(longer.frame == Rect(x: 60, y: 0, width: 60, height: 20))

    // A rigid child beside them is sized first, to what it is, and the two share what is left.
    let icon = LayoutNode.fixed(width: 20, height: 20)
    let withIcon = LayoutNode(layout: HStackLayout(spacing: 0), children: [icon, shorter, longer])
    _ = withIcon.layout(proposal: ProposedViewSize(width: 120, height: 20))
    #expect(icon.frame == Rect(x: 0, y: 0, width: 20, height: 20))
    #expect(shorter.frame == Rect(x: 20, y: 0, width: 50, height: 20))
    #expect(longer.frame == Rect(x: 70, y: 0, width: 50, height: 20))
  }

  @Test func `SpacerLayout adapts to parent stack orientation and spacing rules`() {
    let left = LayoutNode.fixed(width: 30, height: 24)
    let spacer = LayoutNode.spacer()
    let right = LayoutNode.fixed(width: 20, height: 24)

    let hstack = LayoutNode(layout: HStackLayout(), children: [left, spacer, right])
    let size = hstack.layout(proposal: ProposedViewSize(width: 100, height: 40))
    #expect(size == Size(width: 100, height: 24))
    #expect(left.frame == Rect(x: 0, y: 0, width: 30, height: 24))
    #expect(spacer.frame == Rect(x: 30, y: 12, width: 50, height: 0))
    #expect(right.frame == Rect(x: 80, y: 0, width: 20, height: 24))

    // Tight container: default spacer shrinks down to defaultMinLength (8), without extra default gaps.
    let tightSize = hstack.layout(proposal: ProposedViewSize(width: 40, height: 40))
    #expect(tightSize == Size(width: 58, height: 24))
    #expect(spacer.frame.width == SpacerLayout.defaultMinLength)

    // Explicit spacing applies between every pair, even adjacent to Spacer(minLength: 0).
    let zeroSpacer = LayoutNode.spacer(minLength: 0)
    let explicitStack = LayoutNode(
      layout: VStackLayout(spacing: 10),
      children: [
        LayoutNode.fixed(width: 20, height: 20), zeroSpacer,
        LayoutNode.fixed(width: 20, height: 20),
      ]
    )
    let vSize = explicitStack.layout(proposal: ProposedViewSize(width: 100, height: 100))
    #expect(vSize == Size(width: 20, height: 100))
    #expect(zeroSpacer.frame == Rect(x: 10, y: 30, width: 0, height: 40))

    // Standalone spacer expands on both axes.
    let standalone = LayoutNode.spacer(minLength: 12)
    #expect(
      standalone.layout(proposal: ProposedViewSize(width: 80, height: 50))
        == Size(width: 80, height: 50))
    #expect(standalone.layout(proposal: .unspecified) == Size(width: 12, height: 12))
  }

  @Test func `VStackLayout aligns children using custom explicit AlignmentID guides`() {
    let custom = HorizontalAlignment(BadgeAnchorHorizontalID.self)
    let a = LayoutNode.fixed(
      width: 40,
      height: 10,
      explicitHorizontalGuides: [custom: { _ in 10 }]
    )
    let b = LayoutNode.fixed(
      width: 60,
      height: 10,
      explicitHorizontalGuides: [custom: { _ in 50 }]
    )

    let stack = LayoutNode(layout: VStackLayout(alignment: custom, spacing: 0), children: [a, b])
    let size = stack.layout(proposal: ProposedViewSize(width: 200, height: 100))
    // Relative to alignment line x = 0:
    // a spans [-10, 30], b spans [-50, 10] -> combined [-50, 30], width = 80, line at x = 50.
    #expect(size == Size(width: 80, height: 20))
    #expect(a.frame == Rect(x: 40, y: 0, width: 40, height: 10))
    #expect(b.frame == Rect(x: 0, y: 10, width: 60, height: 10))
    // Verify alignment lines match: a.x + 10 == 50, b.x + 50 == 50.
    #expect(a.frame.x + 10 == b.frame.x + 50)
  }

  @Test func `Empty stacks and containers measure to zero`() {
    #expect(
      LayoutNode(layout: VStackLayout()).layout(proposal: ProposedViewSize(width: 100, height: 100))
        == Size(width: 0, height: 0))
    #expect(
      LayoutNode(layout: HStackLayout()).layout(proposal: ProposedViewSize(width: 100, height: 100))
        == Size(width: 0, height: 0))
    #expect(
      LayoutNode(layout: ZStackLayout()).layout(proposal: ProposedViewSize(width: 100, height: 100))
        == Size(width: 0, height: 0))
  }

  // MARK: - ZStackLayout

  @Test func `ZStackLayout aligns children in all corners and center`() {
    let big = LayoutNode.fixed(width: 100, height: 80)
    let small = LayoutNode.fixed(width: 20, height: 10)

    let centerZ = LayoutNode(layout: ZStackLayout(alignment: .center), children: [big, small])
    #expect(
      centerZ.layout(in: Rect(x: 5, y: 10, width: 200, height: 200)) == Size(width: 100, height: 80)
    )
    #expect(big.frame == Rect(x: 5, y: 10, width: 100, height: 80))
    #expect(small.frame == Rect(x: 45, y: 45, width: 20, height: 10))

    let bottomTrailingZ = LayoutNode(
      layout: ZStackLayout(alignment: .bottomTrailing),
      children: [big, small]
    )
    #expect(
      bottomTrailingZ.layout(in: Rect(x: 0, y: 0, width: 200, height: 200))
        == Size(width: 100, height: 80))
    #expect(small.frame == Rect(x: 80, y: 70, width: 20, height: 10))
  }

  // MARK: - FrameLayout

  @Test func `FrameLayout supports fixed dimensions, partial pass-through, and overflow centering`()
  {
    let child = LayoutNode.fixed(width: 40, height: 20)
    let fixedFrame = LayoutNode(
      layout: FrameLayout(width: 100, height: 60, alignment: .bottomTrailing),
      children: [child]
    )
    #expect(
      fixedFrame.layout(proposal: ProposedViewSize(width: 300, height: 300))
        == Size(width: 100, height: 60))
    #expect(child.frame == Rect(x: 60, y: 40, width: 40, height: 20))

    // Width-only fixed frame passes height through from child.
    let widthOnly = LayoutNode(
      layout: FrameLayout(width: 80, alignment: .leading), children: [child])
    #expect(
      widthOnly.layout(proposal: ProposedViewSize(width: 300, height: 300))
        == Size(width: 80, height: 20))
    #expect(child.frame == Rect(x: 0, y: 0, width: 40, height: 20))

    // Child larger than fixed frame centers with negative offset.
    let largeChild = LayoutNode.fixed(width: 100, height: 60)
    let smallFrame = LayoutNode(
      layout: FrameLayout(width: 40, height: 20, alignment: .center), children: [largeChild])
    #expect(
      smallFrame.layout(proposal: ProposedViewSize(width: 200, height: 200))
        == Size(width: 40, height: 20))
    #expect(largeChild.frame == Rect(x: -30, y: -20, width: 100, height: 60))
  }

  @Test func `FrameLayout flexible min ideal max semantics`() {
    let leaf = LayoutNode.fixed(width: 30, height: 16)

    // .frame(maxWidth: .infinity, alignment: .leading) expands to fill proposal.
    let expand = LayoutNode(
      layout: FrameLayout(maxWidth: .infinity, alignment: .leading),
      children: [leaf]
    )
    #expect(
      expand.layout(proposal: ProposedViewSize(width: 240, height: 100))
        == Size(width: 240, height: 16))
    #expect(leaf.frame == Rect(x: 0, y: 0, width: 30, height: 16))
    // Unspecified proposal uses child size rather than .infinity.
    #expect(expand.measure(proposal: .unspecified) == Size(width: 30, height: 16))

    // Flexible min/ideal/max clamping.
    let clamped = LayoutNode(
      layout: FrameLayout(
        minWidth: 50, idealWidth: 80, maxWidth: 120, minHeight: 20, idealHeight: 30, maxHeight: 40),
      children: [leaf]
    )
    #expect(clamped.measure(proposal: .unspecified) == Size(width: 80, height: 30))
    #expect(
      clamped.measure(proposal: ProposedViewSize(width: 20, height: 10))
        == Size(width: 50, height: 20))
    #expect(
      clamped.measure(proposal: ProposedViewSize(width: 90, height: 35))
        == Size(width: 90, height: 35))
    #expect(
      clamped.measure(proposal: ProposedViewSize(width: 200, height: 100))
        == Size(width: 120, height: 40))

    // Min-only frame enforces minimum without expanding to large proposals.
    let minOnly = LayoutNode(layout: FrameLayout(minWidth: 60), children: [leaf])
    #expect(
      minOnly.measure(proposal: ProposedViewSize(width: 200, height: 100))
        == Size(width: 60, height: 16))
  }

  // MARK: - PaddingLayout

  @Test func `PaddingLayout insets proposals and offsets child frames`() {
    let flexChild = LayoutNode.flexible(
      minWidth: 0, idealWidth: 50, maxWidth: .infinity, minHeight: 0, idealHeight: 20,
      maxHeight: .infinity)
    let padded = LayoutNode(
      layout: PaddingLayout(insets: EdgeInsets(top: 10, leading: 12, bottom: 14, trailing: 16)),
      children: [flexChild]
    )

    let size = padded.layout(in: Rect(x: 5, y: 7, width: 100, height: 80))
    #expect(size == Size(width: 100, height: 80))
    #expect(flexChild.frame == Rect(x: 17, y: 17, width: 72, height: 56))

    // Edge-set initializer.
    let fixedChild = LayoutNode.fixed(width: 40, height: 20)
    let horizontalPad = LayoutNode(layout: PaddingLayout(.horizontal, 10), children: [fixedChild])
    #expect(
      horizontalPad.layout(proposal: ProposedViewSize(width: 200, height: 200))
        == Size(width: 60, height: 20))
    #expect(fixedChild.frame == Rect(x: 10, y: 0, width: 40, height: 20))
  }

  // MARK: - FixedSizeLayout

  @Test func `FixedSizeLayout proposes nil along enabled axes`() {
    // Wrapping text-like stub: ideal single line is 200x20; constrained width wraps into taller lines.
    let wrappingLeaf = LayoutNode { proposal in
      guard let w = proposal.width, w < 200 else {
        return Size(width: 200, height: 20)
      }
      let lines = (200.0 / max(1, w)).rounded(.up)
      return Size(width: w, height: lines * 20)
    }

    // Without FixedSizeLayout, 100pt width wraps to 2 lines (40pt tall).
    #expect(
      wrappingLeaf.measure(proposal: ProposedViewSize(width: 100, height: 200))
        == Size(width: 100, height: 40))

    // Horizontal fixed size forces ideal width 200x20 even in a 100pt proposal.
    let fixedH = LayoutNode(
      layout: FixedSizeLayout(horizontal: true, vertical: false),
      children: [wrappingLeaf]
    )
    #expect(
      fixedH.layout(proposal: ProposedViewSize(width: 100, height: 200))
        == Size(width: 200, height: 20))
    #expect(wrappingLeaf.frame == Rect(x: 0, y: 0, width: 200, height: 20))

    // Vertical-only fixed size lets width wrap to 100pt while giving vertical ideal height 40pt.
    let fixedV = LayoutNode(
      layout: FixedSizeLayout(horizontal: false, vertical: true),
      children: [wrappingLeaf]
    )
    #expect(
      fixedV.layout(proposal: ProposedViewSize(width: 100, height: 15))
        == Size(width: 100, height: 40))
  }

  // MARK: - OverlayLayout & BackgroundLayout

  @Test func `OverlayLayout and BackgroundLayout size strictly from primary child`() {
    let primary = LayoutNode.fixed(width: 80, height: 40)
    let badge = LayoutNode.fixed(width: 16, height: 16)
    let oversizedBg = LayoutNode.flexible(
      minWidth: 0, idealWidth: 200, maxWidth: .infinity, minHeight: 0, idealHeight: 200,
      maxHeight: .infinity)

    let overlay = LayoutNode(
      layout: OverlayLayout(alignment: .topTrailing),
      children: [primary, badge]
    )
    #expect(
      overlay.layout(in: Rect(x: 10, y: 20, width: 300, height: 300)) == Size(width: 80, height: 40)
    )
    #expect(primary.frame == Rect(x: 10, y: 20, width: 80, height: 40))
    #expect(badge.frame == Rect(x: 74, y: 20, width: 16, height: 16))

    let background = LayoutNode(
      layout: BackgroundLayout(alignment: .center),
      children: [primary, oversizedBg]
    )
    #expect(
      background.layout(in: Rect(x: 0, y: 0, width: 300, height: 300))
        == Size(width: 80, height: 40))
    // Flexible background receives primary's 80x40 bounds as its proposal.
    #expect(oversizedBg.frame == Rect(x: 0, y: 0, width: 80, height: 40))
  }

  // MARK: - ScrollLayout

  @Test func `ScrollLayout proposes unspecified along scroll axes and clamps offset`() {
    let tallContent = LayoutNode.fixed(width: 300, height: 1200)

    // Excess positive offset clamps to maxOffset (1200 - 400 = 800); non-scrollable x locks to 0.
    let overScrolled = ScrollLayout(axes: .vertical, offset: Point(x: 50, y: 1000))
    let scrollNode = LayoutNode(layout: overScrolled, children: [tallContent])
    let viewport = scrollNode.layout(in: Rect(x: 10, y: 20, width: 300, height: 400))
    #expect(viewport == Size(width: 300, height: 400))
    #expect(
      overScrolled.maxOffset(contentSize: Size(width: 300, height: 1200), viewportSize: viewport)
        == Point(x: 0, y: 800))
    #expect(
      overScrolled.clampedOffset(
        contentSize: Size(width: 300, height: 1200), viewportSize: viewport) == Point(x: 0, y: 800))
    #expect(tallContent.frame == Rect(x: 10, y: 20 - 800, width: 300, height: 1200))

    // Negative offset clamps to 0.
    let negativeScroll = ScrollLayout(axes: .vertical, offset: Point(x: -10, y: -50))
    let negNode = LayoutNode(layout: negativeScroll, children: [tallContent])
    negNode.layout(in: Rect(x: 0, y: 0, width: 300, height: 400))
    #expect(tallContent.frame == Rect(x: 0, y: 0, width: 300, height: 1200))

    // Content smaller than viewport clamps offset to 0.
    let shortContent = LayoutNode.fixed(width: 200, height: 150)
    let shortScroll = ScrollLayout(axes: .vertical, offset: Point(x: 0, y: 100))
    let shortNode = LayoutNode(layout: shortScroll, children: [shortContent])
    #expect(
      shortNode.layout(proposal: ProposedViewSize(width: 200, height: 400))
        == Size(width: 200, height: 400))
    #expect(shortContent.frame == Rect(x: 0, y: 0, width: 200, height: 150))

    // Horizontal scrolling proposes nil width and viewport height.
    var observedProposal = ProposedViewSize.zero
    let wideProbe = LayoutNode { proposal in
      observedProposal = proposal
      return Size(width: 900, height: proposal.height ?? 50)
    }
    let hScroll = ScrollLayout(axes: .horizontal, offset: Point(x: 250, y: 99))
    let hNode = LayoutNode(layout: hScroll, children: [wideProbe])
    #expect(
      hNode.layout(proposal: ProposedViewSize(width: 300, height: 80))
        == Size(width: 300, height: 80))
    #expect(observedProposal == ProposedViewSize(width: nil, height: 80))
    #expect(wideProbe.frame == Rect(x: -250, y: 0, width: 900, height: 80))
  }

  // MARK: - Custom Layout & LayoutValueKey

  @Test func `Custom Layout reads LayoutValueKey from LayoutSubview`() {
    var boostedValues = LayoutValues()
    boostedValues[CustomTagKey.self] = "boost"

    let plain = LayoutNode.fixed(width: 20, height: 20)
    let boosted = LayoutNode(layoutValues: boostedValues) { _ in Size(width: 20, height: 20) }
    let container = LayoutNode(layout: TagReadingLayout(), children: [plain, boosted])

    let size = container.layout(proposal: ProposedViewSize(width: 100, height: 20))
    #expect(size == Size(width: 50, height: 20))
    #expect(plain.frame == Rect(x: 0, y: 0, width: 20, height: 20))
    #expect(boosted.frame == Rect(x: 20, y: 0, width: 20, height: 20))
  }

  @Test func `Custom Layout preserves typed Cache across passes and exposes explicitAlignment`() {
    let a = LayoutNode.fixed(width: 30, height: 24)
    let b = LayoutNode.fixed(width: 45, height: 24)
    let node = LayoutNode(layout: CachedRowLayout(), children: [a, b])

    #expect(
      node.layout(proposal: ProposedViewSize(width: 200, height: 40)) == Size(width: 75, height: 24)
    )
    #expect(a.frame == Rect(x: 0, y: 0, width: 30, height: 24))
    #expect(b.frame == Rect(x: 30, y: 0, width: 45, height: 24))

    let leadingGuide = node.explicitAlignment(
      of: .leading,
      in: node.frame,
      proposal: ProposedViewSize(width: 200, height: 40)
    )
    #expect(leadingGuide == 7)

    // Updating cache invokes Layout.updateCache(_:subviews:) in place without recreating Cache.
    node.updateLayoutCache()
    #expect(
      node.layout(proposal: ProposedViewSize(width: 200, height: 40)) == Size(width: 80, height: 24)
    )
  }
}
