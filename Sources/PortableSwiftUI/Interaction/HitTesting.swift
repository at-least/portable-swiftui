/// Stable identifier for an interactive element across hit-testing, pointer dispatch, and focus management.
public struct InteractionID: Hashable, Sendable, CustomStringConvertible {
  public let rawValue: String

  public init(_ rawValue: String) {
    self.rawValue = rawValue
  }

  public var description: String { rawValue }
}

/// One node in a hit-testing hierarchy.
///
/// Coordinates are in root window points. When `isEnabled` is `false`, this node and all of its descendants are
/// skipped. When `clipRect` is non-nil, hit-testing for this node and all of its descendants is intersected with it.
/// When `acceptsHit` is `false`, this node does not match directly, while its children remain eligible.
public struct HitTarget: Hashable, Sendable {
  public var id: InteractionID
  public var bounds: Rect
  public var zIndex: Double
  public var isEnabled: Bool
  public var acceptsHit: Bool
  public var clipRect: Rect?
  public var children: [HitTarget]

  public init(
    id: InteractionID,
    bounds: Rect,
    zIndex: Double = 0,
    isEnabled: Bool = true,
    acceptsHit: Bool = true,
    clipRect: Rect? = nil,
    children: [HitTarget] = []
  ) {
    self.id = id
    self.bounds = bounds
    self.zIndex = zIndex
    self.isEnabled = isEnabled
    self.acceptsHit = acceptsHit
    self.clipRect = clipRect
    self.children = children
  }
}

/// Evaluates pointer hit-testing over a tree of `HitTarget`s, honoring z-order, ancestor clip rects, and disabled
/// subtrees.
public struct HitTestTree: Hashable, Sendable {
  public var roots: [HitTarget]

  public init(roots: [HitTarget] = []) {
    self.roots = roots
  }

  /// Returns the front-most enabled, unclipped target containing `point`, or `nil` if none matches.
  public func hitTest(_ point: Point) -> InteractionID? {
    hitTargets(at: point).first
  }

  /// Returns all matching targets containing `point`, ordered front-to-back by highest `zIndex` first and later paint
  /// order breaking ties.
  public func hitTargets(at point: Point) -> [InteractionID] {
    var candidates: [HitCandidate] = []
    var paintOrder = 0
    for root in roots {
      collectCandidates(
        in: root,
        at: point,
        ancestorClip: nil,
        paintOrder: &paintOrder,
        into: &candidates)
    }
    candidates.sort { lhs, rhs in
      if lhs.zIndex != rhs.zIndex {
        return lhs.zIndex > rhs.zIndex
      }
      return lhs.paintOrder > rhs.paintOrder
    }
    return candidates.map(\.id)
  }

  /// Returns whether `targetID` currently exists in an enabled subtree of the tree and accepts hits.
  public func containsEnabledTarget(_ targetID: InteractionID) -> Bool {
    for root in roots where findEnabledTarget(targetID, in: root) {
      return true
    }
    return false
  }

  private func collectCandidates(
    in node: HitTarget,
    at point: Point,
    ancestorClip: Rect?,
    paintOrder: inout Int,
    into candidates: inout [HitCandidate]
  ) {
    guard node.isEnabled else { return }

    let effectiveClip: Rect?
    switch (ancestorClip, node.clipRect) {
    case (nil, nil):
      effectiveClip = nil
    case (let clip?, nil), (nil, let clip?):
      effectiveClip = clip
    case (let outer?, let inner?):
      guard let merged = intersectRects(outer, inner) else { return }
      effectiveClip = merged
    }

    if let effectiveClip, !effectiveClip.contains(point) {
      return
    }

    let currentOrder = paintOrder
    paintOrder += 1

    if node.acceptsHit && node.bounds.contains(point) {
      candidates.append(
        HitCandidate(id: node.id, zIndex: node.zIndex, paintOrder: currentOrder))
    }

    for child in node.children {
      collectCandidates(
        in: child,
        at: point,
        ancestorClip: effectiveClip,
        paintOrder: &paintOrder,
        into: &candidates)
    }
  }

  private func findEnabledTarget(_ targetID: InteractionID, in node: HitTarget) -> Bool {
    guard node.isEnabled else { return false }
    if node.acceptsHit && node.id == targetID { return true }
    for child in node.children where findEnabledTarget(targetID, in: child) {
      return true
    }
    return false
  }
}

private struct HitCandidate {
  let id: InteractionID
  let zIndex: Double
  let paintOrder: Int
}

private func intersectRects(_ a: Rect, _ b: Rect) -> Rect? {
  let minX = max(a.x, b.x)
  let minY = max(a.y, b.y)
  let maxX = min(a.maxX, b.maxX)
  let maxY = min(a.maxY, b.maxY)
  guard maxX > minX && maxY > minY else { return nil }
  return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}
