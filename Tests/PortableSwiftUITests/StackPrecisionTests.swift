import PortableSwiftUI
import Testing

/// `StackLayoutEngine.distributeFiniteSpace` hands a stack's main-axis space out child by child, each share capped so
/// that the children placed after it keep at least their minimum sizes: those of the rest of its priority group, and
/// those of the groups of a lower priority. These tests give that stack what a `NavigationSplitView` gives an
/// `HStackLayout`: whole columns, and a detail column whose minimum is the fractional width of a text.
@Suite struct StackPrecisionTests {
  /// The columns of a three-column split view in an 800 pt window: 220, a 6 pt divider, 260, a 6 pt divider, and the
  /// detail, whose minimum width is fractional.
  private static func threeColumns(
    detailMinimum: Double
  ) -> (stack: LayoutNode, detail: LayoutNode) {
    let sidebar = LayoutNode.fixed(width: 220, height: 600)
    let sidebarDivider = LayoutNode.fixed(width: 6, height: 600)
    let content = LayoutNode.fixed(width: 260, height: 600)
    let contentDivider = LayoutNode.fixed(width: 6, height: 600)
    let detail = LayoutNode.flexible(
      minWidth: detailMinimum, idealWidth: detailMinimum, maxWidth: .infinity,
      minHeight: 600, idealHeight: 600, maxHeight: 600)
    let stack = LayoutNode(
      layout: HStackLayout(spacing: 0),
      children: [sidebar, sidebarDivider, content, contentDivider, detail])
    return (stack, detail)
  }

  @Test func `a fractional minimum leaves the last child exactly the space left`() {
    let (stack, detail) = Self.threeColumns(detailMinimum: 31.2)

    // 800 - 220 - 6 - 260 - 6 is 308: exactly, not one unit in the last place short of it, as the minimum sizes
    // subtracted one after the other from a running total used to leave it.
    let size = stack.layout(proposal: ProposedViewSize(width: 800, height: 600))
    #expect(size == Size(width: 800, height: 600))
    #expect(detail.frame == Rect(x: 492, y: 0, width: 308, height: 600))
    #expect(detail.frame.width == 308.0)
    #expect(detail.frame.maxX == 800)

    // Whole numbers give whole numbers, whatever the minimum: the detail is exactly what is left at each width.
    for (width, detailWidth) in [(800.0, 308.0), (900.0, 408.0), (1_024.5, 532.5)] {
      _ = stack.layout(proposal: ProposedViewSize(width: width, height: 600))
      #expect(detail.frame.width == detailWidth)
      #expect(detail.frame.maxX == width)
    }
  }

  @Test func `a fractional minimum above leaves the lower priority group exactly the space left`() {
    // A child of priority 1 whose maximum holds it to 200 pt, then two of priority 0 that each take what they are
    // given above a fractional minimum.
    let leading = LayoutNode.flexible(
      minWidth: 31.2, idealWidth: 31.2, maxWidth: 200,
      minHeight: 20, idealHeight: 20, maxHeight: 20,
      priority: 1)
    let middle = LayoutNode.flexible(
      minWidth: 29.7, idealWidth: 29.7, maxWidth: .infinity,
      minHeight: 20, idealHeight: 20, maxHeight: 20)
    let trailing = LayoutNode.flexible(
      minWidth: 100.1, idealWidth: 100.1, maxWidth: .infinity,
      minHeight: 20, idealHeight: 20, maxHeight: 20)
    let stack = LayoutNode(
      layout: HStackLayout(spacing: 0), children: [leading, middle, trailing])

    // The leading child takes its 200 pt. Of the 200 left, the trailing child's minimum of 100.1 caps the middle
    // one's half to 99.9: exactly, as the minimums of the lower group subtracted from a running total used to leave
    // it at 99.89999999999999.
    let size = stack.layout(proposal: ProposedViewSize(width: 400, height: 20))
    #expect(size == Size(width: 400, height: 20))
    #expect(leading.frame == Rect(x: 0, y: 0, width: 200, height: 20))
    #expect(middle.frame.width == 99.9)
    #expect(trailing.frame.width == 100.1)
    #expect(leading.frame.maxX == middle.frame.x)
    #expect(middle.frame.maxX == trailing.frame.x)
    #expect(trailing.frame.maxX == 400)
  }
}
