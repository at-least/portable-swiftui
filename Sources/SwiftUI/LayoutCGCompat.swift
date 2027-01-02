public import CoreGraphics
public import Foundation
public import PortableSwiftUI

// CoreGraphics spellings of `Layout`'s types. Each is disfavored beside the `Size` or `Point` declaration of
// `PortableSwiftUI`, so that a call both match, as `replacingUnspecifiedDimensions()` or `place(at: .zero, ...)`, is not
// ambiguous and means the latter; a call that gives or wants a CoreGraphics type takes these.
//
// `LayoutSubview.sizeThatFits(_:)` has no `CGSize` twin: the two would differ by their return type alone, which is
// ambiguous wherever the context names none (`subview.sizeThatFits(proposal).width`). Convert where a `CGSize` is
// wanted: `CGSize(subview.sizeThatFits(proposal))`.

extension ProposedViewSize {
  @_disfavoredOverload
  public init(_ size: CGSize) {
    self.init(Size(size))
  }

  /// `self` with each `nil` or NaN dimension taken from `size`.
  @_disfavoredOverload
  public func replacingUnspecifiedDimensions(
    by size: CGSize = CGSize(width: 10, height: 10)
  ) -> CGSize {
    CGSize(replacingUnspecifiedDimensions(by: Size(size)))
  }
}

extension LayoutSubview {
  /// Places the subview at `position` (in the parent's coordinate space), anchored by `anchor`.
  @_disfavoredOverload
  public func place(
    at position: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize
  ) {
    place(at: Point(position), anchor: anchor, proposal: proposal)
  }
}
