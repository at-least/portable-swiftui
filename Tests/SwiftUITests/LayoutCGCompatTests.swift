import CoreGraphics
import Foundation
import PortableSwiftUI
import SwiftUI
import Testing

/// Places its one subview by CoreGraphics' types.
private struct CGPlaced: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    // The context wants a `Size`, which picks the declaration of `PortableSwiftUI`.
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let center = CGPoint(x: CGRect(bounds).midX, y: CGRect(bounds).midY)
    subviews[0].place(at: center, anchor: .center, proposal: ProposedViewSize(bounds.size))
  }
}

@MainActor
struct LayoutCGCompatTests {
  @Test func aProposalIsMadeOfACGSize() {
    let proposal = ProposedViewSize(CGSize(width: 30, height: 40.5))
    #expect(proposal == ProposedViewSize(width: 30, height: 40.5))
  }

  @Test func unspecifiedDimensionsAreReplacedByThoseOfACGSize() {
    let replaced: CGSize = ProposedViewSize(width: nil, height: 7)
      .replacingUnspecifiedDimensions(by: CGSize(width: 3, height: 4))
    #expect(replaced == CGSize(width: 3, height: 7))
    let byDefault: CGSize = ProposedViewSize.unspecified.replacingUnspecifiedDimensions()
    #expect(byDefault == CGSize(width: 10, height: 10))
    // No context names a type: the call is not ambiguous.
    #expect(ProposedViewSize.unspecified.replacingUnspecifiedDimensions().width == 10)
  }

  @Test func aSubviewIsPlacedAtACGPoint() {
    let leaf = LayoutNode.fixed(width: 20, height: 10)
    let root = LayoutNode(layout: CGPlaced(), children: [leaf])
    root.layout(in: Rect(x: 0, y: 0, width: 100, height: 60))
    #expect(leaf.frame == Rect(x: 40, y: 25, width: 20, height: 10))
  }
}
