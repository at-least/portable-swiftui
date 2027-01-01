import PortableSwiftUI
import Testing

private enum CustomQuarterHorizontalID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double {
    context.width * 0.25
  }
}

private enum CustomThirdVerticalID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double {
    context.height / 3.0
  }
}

@Suite struct LayoutTypesTests {
  @Test func `ProposedViewSize constants and replacingUnspecifiedDimensions`() {
    #expect(ProposedViewSize.zero == ProposedViewSize(width: 0, height: 0))
    #expect(ProposedViewSize.infinity == ProposedViewSize(width: .infinity, height: .infinity))
    #expect(ProposedViewSize.unspecified == ProposedViewSize(width: nil, height: nil))

    let fromSize = ProposedViewSize(Size(width: 120, height: 48))
    #expect(fromSize.width == 120)
    #expect(fromSize.height == 48)

    #expect(
      ProposedViewSize.unspecified.replacingUnspecifiedDimensions() == Size(width: 10, height: 10))
    #expect(
      ProposedViewSize(width: 80, height: nil).replacingUnspecifiedDimensions(
        by: Size(width: 20, height: 30)) == Size(width: 80, height: 30))
    #expect(
      ProposedViewSize(width: nil, height: 40).replacingUnspecifiedDimensions(
        by: Size(width: 20, height: 30)) == Size(width: 20, height: 40))
    #expect(
      ProposedViewSize(width: .nan, height: 50).replacingUnspecifiedDimensions(
        by: Size(width: 15, height: 25)) == Size(width: 15, height: 50))
  }

  @Test func `HorizontalAlignment, VerticalAlignment, Alignment, and ViewDimensions guides`() {
    let customH = HorizontalAlignment(CustomQuarterHorizontalID.self)
    let customV = VerticalAlignment(CustomThirdVerticalID.self)

    let dims = ViewDimensions(
      width: 100,
      height: 60,
      explicitHorizontal: [.leading: 12],
      explicitVertical: [.firstTextBaseline: 44]
    )

    #expect(dims.size == Size(width: 100, height: 60))
    #expect(dims[.leading] == 12)
    #expect(dims[explicit: .leading] == 12)
    #expect(dims[explicit: HorizontalAlignment.center] == nil)
    #expect(dims[HorizontalAlignment.center] == 50)
    #expect(dims[.trailing] == 100)
    #expect(dims[customH] == 25)

    #expect(dims[.top] == 0)
    #expect(dims[VerticalAlignment.center] == 30)
    #expect(dims[.bottom] == 60)
    #expect(dims[.firstTextBaseline] == 44)
    #expect(dims[explicit: .firstTextBaseline] == 44)
    #expect(dims[.lastTextBaseline] == 60)
    #expect(dims[explicit: .lastTextBaseline] == nil)
    #expect(dims[customV] == 20)

    #expect(Alignment.topLeading == Alignment(horizontal: .leading, vertical: .top))
    #expect(Alignment.center == Alignment(horizontal: .center, vertical: .center))
    #expect(Alignment.bottomTrailing == Alignment(horizontal: .trailing, vertical: .bottom))
    #expect(HorizontalAlignment.leading != HorizontalAlignment.trailing)
    #expect(HorizontalAlignment(CustomQuarterHorizontalID.self) == customH)
    #expect(VerticalAlignment(CustomThirdVerticalID.self) == customV)
  }

  @Test func `Edge, Edge.Set, EdgeInsets, UnitPoint, Axis, and Axis.Set`() {
    let edges: Edge.Set = [.top, .bottom]
    #expect(edges == .vertical)
    #expect(Edge.Set.horizontal == [.leading, .trailing])
    #expect(Edge.Set.all == [.horizontal, .vertical])
    #expect(Edge.Set(.leading) == .leading)

    let insets = EdgeInsets(top: 4, leading: 8, bottom: 12, trailing: 16)
    #expect(insets.horizontal == 24)
    #expect(insets.vertical == 16)
    #expect(EdgeInsets.zero == EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

    #expect(UnitPoint.zero == UnitPoint(x: 0, y: 0))
    #expect(UnitPoint.center == UnitPoint(x: 0.5, y: 0.5))
    #expect(UnitPoint.topTrailing == UnitPoint(x: 1, y: 0))
    #expect(UnitPoint.bottomLeading == UnitPoint(x: 0, y: 1))
    #expect(UnitPoint.bottomTrailing == UnitPoint(x: 1, y: 1))

    #expect(Axis.Set(.horizontal) == .horizontal)
    #expect(Axis.Set(.vertical) == .vertical)
    #expect(Axis.Set.all == [.horizontal, .vertical])
  }
}
