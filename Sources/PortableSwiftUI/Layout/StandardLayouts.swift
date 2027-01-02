/// Default spacing between adjacent non-spacer children in `VStackLayout` and `HStackLayout`.
public let defaultStackSpacing: Double = 8

// MARK: - VStackLayout & HStackLayout

/// A layout that arranges its subviews in a vertical line using priority-grouped, flexibility-ordered
/// space distribution.
public struct VStackLayout: Layout, Hashable, Sendable {
  public static let defaultSpacing: Double = defaultStackSpacing
  public static var layoutProperties: LayoutProperties {
    LayoutProperties(stackOrientation: .vertical)
  }

  public var alignment: HorizontalAlignment
  public var spacing: Double?

  public init(alignment: HorizontalAlignment = .center, spacing: Double? = nil) {
    self.alignment = alignment
    self.spacing = spacing
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    StackLayoutEngine.measure(
      axis: .vertical,
      horizontalAlignment: alignment,
      verticalAlignment: .center,
      spacing: spacing,
      proposal: proposal,
      subviews: subviews
    ).totalSize
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    StackLayoutEngine.place(
      axis: .vertical,
      horizontalAlignment: alignment,
      verticalAlignment: .center,
      spacing: spacing,
      in: bounds,
      proposal: proposal,
      subviews: subviews
    )
  }
}

/// A layout that arranges its subviews in a horizontal line using priority-grouped, flexibility-ordered
/// space distribution.
public struct HStackLayout: Layout, Hashable, Sendable {
  public static let defaultSpacing: Double = defaultStackSpacing
  public static var layoutProperties: LayoutProperties {
    LayoutProperties(stackOrientation: .horizontal)
  }

  public var alignment: VerticalAlignment
  public var spacing: Double?

  public init(alignment: VerticalAlignment = .center, spacing: Double? = nil) {
    self.alignment = alignment
    self.spacing = spacing
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    StackLayoutEngine.measure(
      axis: .horizontal,
      horizontalAlignment: .center,
      verticalAlignment: alignment,
      spacing: spacing,
      proposal: proposal,
      subviews: subviews
    ).totalSize
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    StackLayoutEngine.place(
      axis: .horizontal,
      horizontalAlignment: .center,
      verticalAlignment: alignment,
      spacing: spacing,
      in: bounds,
      proposal: proposal,
      subviews: subviews
    )
  }
}

private enum StackLayoutEngine {
  struct ResolvedStack {
    var totalSize: Size
    var totalMain: Double
    var crossMinEdge: Double
    var crossSpan: Double
    var childProposals: [ProposedViewSize]
    var childMainSizes: [Double]
    var childCrossGuides: [Double]
    var gaps: [Double]
  }

  static func measure(
    axis: Axis,
    horizontalAlignment: HorizontalAlignment,
    verticalAlignment: VerticalAlignment,
    spacing: Double?,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) -> ResolvedStack {
    let count = subviews.count
    guard count > 0 else {
      return ResolvedStack(
        totalSize: Size(width: 0, height: 0),
        totalMain: 0,
        crossMinEdge: 0,
        crossSpan: 0,
        childProposals: [],
        childMainSizes: [],
        childCrossGuides: [],
        gaps: []
      )
    }

    let gaps = computeGaps(subviews: subviews, spacing: spacing)
    let totalSpacing = gaps.reduce(0, +)

    let proposedMain = axis == .vertical ? proposal.height : proposal.width
    let proposedCross = axis == .vertical ? proposal.width : proposal.height

    var childProposals = Array(repeating: ProposedViewSize.unspecified, count: count)
    var childMainSizes = Array(repeating: 0.0, count: count)

    if proposedMain == nil || proposedMain?.isNaN == true {
      let childProp = makeProposal(axis: axis, main: nil, cross: proposedCross)
      for i in 0..<count {
        let subview = subviews[subviews.startIndex + i]
        childProposals[i] = childProp
        childMainSizes[i] = mainAxis(subview.sizeThatFits(childProp), axis: axis)
      }
    } else if let mainVal = proposedMain, mainVal.isInfinite {
      let resolvedMain: Double = mainVal.sign == .minus ? 0 : .infinity
      let childProp = makeProposal(axis: axis, main: resolvedMain, cross: proposedCross)
      for i in 0..<count {
        let subview = subviews[subviews.startIndex + i]
        childProposals[i] = childProp
        childMainSizes[i] = mainAxis(subview.sizeThatFits(childProp), axis: axis)
      }
    } else if let mainVal = proposedMain, mainVal <= 0 {
      let childProp = makeProposal(axis: axis, main: 0, cross: proposedCross)
      for i in 0..<count {
        let subview = subviews[subviews.startIndex + i]
        childProposals[i] = childProp
        childMainSizes[i] = mainAxis(subview.sizeThatFits(childProp), axis: axis)
      }
    } else if count == 1 {
      let mainVal = proposedMain ?? 0
      let childProp = makeProposal(axis: axis, main: max(0, mainVal), cross: proposedCross)
      let subview = subviews[subviews.startIndex]
      childProposals[0] = childProp
      childMainSizes[0] = mainAxis(subview.sizeThatFits(childProp), axis: axis)
    } else {
      let mainVal = proposedMain ?? 0
      distributeFiniteSpace(
        axis: axis,
        proposedMain: mainVal,
        proposedCross: proposedCross,
        totalSpacing: totalSpacing,
        subviews: subviews,
        childProposals: &childProposals,
        childMainSizes: &childMainSizes
      )
    }

    var childCrossGuides = Array(repeating: 0.0, count: count)
    var minEdge = Double.infinity
    var maxEdge = -Double.infinity

    for i in 0..<count {
      let subview = subviews[subviews.startIndex + i]
      let dims = subview.dimensions(in: childProposals[i])
      let guide: Double
      let crossLength: Double
      if axis == .vertical {
        guide = dims[horizontalAlignment]
        crossLength = dims.width
      } else {
        guide = dims[verticalAlignment]
        crossLength = dims.height
      }
      childCrossGuides[i] = guide
      minEdge = min(minEdge, -guide)
      maxEdge = max(maxEdge, crossLength - guide)
    }

    let crossSpan = max(0, maxEdge - minEdge)
    let totalMain = childMainSizes.reduce(0, +) + totalSpacing
    let totalSize =
      axis == .vertical
      ? Size(width: crossSpan, height: totalMain)
      : Size(width: totalMain, height: crossSpan)

    return ResolvedStack(
      totalSize: totalSize,
      totalMain: totalMain,
      crossMinEdge: minEdge,
      crossSpan: crossSpan,
      childProposals: childProposals,
      childMainSizes: childMainSizes,
      childCrossGuides: childCrossGuides,
      gaps: gaps
    )
  }

  static func place(
    axis: Axis,
    horizontalAlignment: HorizontalAlignment,
    verticalAlignment: VerticalAlignment,
    spacing: Double?,
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) {
    guard !subviews.isEmpty else { return }

    let resolved = measure(
      axis: axis,
      horizontalAlignment: horizontalAlignment,
      verticalAlignment: verticalAlignment,
      spacing: spacing,
      proposal: proposal,
      subviews: subviews
    )

    let boundsMain = axis == .vertical ? bounds.height : bounds.width
    let boundsCross = axis == .vertical ? bounds.width : bounds.height
    let boundsMainOrigin = axis == .vertical ? bounds.y : bounds.x
    let boundsCrossOrigin = axis == .vertical ? bounds.x : bounds.y

    let mainStartOffset =
      (boundsMain.isFinite && resolved.totalMain.isFinite)
      ? (boundsMain - resolved.totalMain) / 2
      : 0

    let stackGuide = -resolved.crossMinEdge
    let crossShift: Double
    if boundsCross.isFinite && resolved.crossSpan.isFinite {
      if resolved.crossSpan > 0 {
        crossShift = (boundsCross - resolved.crossSpan) * (stackGuide / resolved.crossSpan)
      } else {
        let boundsDims = ViewDimensions(width: bounds.width, height: bounds.height)
        crossShift =
          axis == .vertical
          ? boundsDims[horizontalAlignment]
          : boundsDims[verticalAlignment]
      }
    } else {
      crossShift = 0
    }
    let alignmentLine = boundsCrossOrigin + stackGuide + crossShift

    var cursor = boundsMainOrigin + mainStartOffset
    for i in 0..<subviews.count {
      let subview = subviews[subviews.startIndex + i]
      let crossPos = alignmentLine - resolved.childCrossGuides[i]
      let point =
        axis == .vertical
        ? Point(x: crossPos, y: cursor)
        : Point(x: cursor, y: crossPos)
      subview.place(at: point, anchor: .topLeading, proposal: resolved.childProposals[i])
      cursor += resolved.childMainSizes[i]
      if i < resolved.gaps.count {
        cursor += resolved.gaps[i]
      }
    }
  }

  private static func distributeFiniteSpace(
    axis: Axis,
    proposedMain: Double,
    proposedCross: Double?,
    totalSpacing: Double,
    subviews: LayoutSubviews,
    childProposals: inout [ProposedViewSize],
    childMainSizes: inout [Double]
  ) {
    let count = subviews.count
    let minProposal = makeProposal(axis: axis, main: 0, cross: proposedCross)
    let maxProposal = makeProposal(axis: axis, main: .infinity, cross: proposedCross)

    struct ChildProbe {
      let index: Int
      let priority: Double
      let minSize: Double
      let flexibility: Double
      let tier: FlexibilityTier
    }

    var probes: [ChildProbe] = []
    probes.reserveCapacity(count)

    for i in 0..<count {
      let subview = subviews[subviews.startIndex + i]
      let minMain = mainAxis(subview.sizeThatFits(minProposal), axis: axis)
      let maxMain = mainAxis(subview.sizeThatFits(maxProposal), axis: axis)
      let flex: Double
      if maxMain.isInfinite && !minMain.isInfinite {
        flex = .infinity
      } else {
        flex = max(0, maxMain - minMain)
      }
      probes.append(
        ChildProbe(
          index: i, priority: subview.priority, minSize: minMain, flexibility: flex,
          tier: FlexibilityTier(flexibility: flex)))
    }

    // Order by priority descending, then by tier, rigid before finite before infinite, then flexibility ascending
    // within the tier, then original index for determinism.
    probes.sort { lhs, rhs in
      if lhs.priority != rhs.priority {
        return lhs.priority > rhs.priority
      }
      if lhs.tier != rhs.tier {
        return lhs.tier.rawValue < rhs.tier.rawValue
      }
      if lhs.flexibility != rhs.flexibility {
        return lhs.flexibility < rhs.flexibility
      }
      return lhs.index < rhs.index
    }

    var remainingSpace = max(0, proposedMain - totalSpacing)

    // The children are sized by priority group from the highest, and in a group by tier from the rigid: the children of
    // one tier share what is left for the group equally, and are all sized before those of the tier after it, which
    // divide what remains among themselves. So a Text, of a finite flexibility, takes its ideal width beside a Spacer,
    // of the infinite one, where the space left less the minimums of the children after it holds it; two Spacers share
    // equally; two Texts, however their flexibilities differ, share equally and wrap alike.
    var groupStart = 0
    while groupStart < count {
      let currentPriority = probes[groupStart].priority
      let currentTier = probes[groupStart].tier
      var groupEnd = groupStart + 1
      while groupEnd < count, probes[groupEnd].priority == currentPriority,
        probes[groupEnd].tier == currentTier
      {
        groupEnd += 1
      }

      var remainingInGroupCount = groupEnd - groupStart
      // The minimum sizes of the children still to be placed are summed here: those of the rest of this group, and those
      // of the groups of a lower priority and of a greater flexibility after it, never taken from a total that each
      // placed child subtracts its minimum from: a fractional minimum leaves such a total a unit in the last place away
      // from zero at a group's last child, whose share then comes out that much short of the space left (308 as
      // 307.99999999999994).
      let laterMinReserve = max(0, probes[groupEnd..<count].reduce(0.0) { $0 + $1.minSize })

      for j in groupStart..<groupEnd {
        let probe = probes[j]
        let remainingGroupMin = max(0, probes[(j + 1)..<groupEnd].reduce(0.0) { $0 + $1.minSize })

        let availableForGroup = max(0, remainingSpace - laterMinReserve)
        let equalShare = availableForGroup / Double(remainingInGroupCount)
        let cappedShare = min(equalShare, max(0, availableForGroup - remainingGroupMin))

        let childProp = makeProposal(axis: axis, main: cappedShare, cross: proposedCross)
        let subview = subviews[subviews.startIndex + probe.index]
        let measured = mainAxis(subview.sizeThatFits(childProp), axis: axis)

        childProposals[probe.index] = childProp
        childMainSizes[probe.index] = measured

        remainingSpace = max(0, remainingSpace - measured)
        remainingInGroupCount -= 1
      }

      groupStart = groupEnd
    }
  }

  /// How flexible a child is, in the order the children of one priority are sized.
  private enum FlexibilityTier: Int {
    case rigid
    case finite
    case infinite

    init(flexibility: Double) {
      if flexibility == 0 {
        self = .rigid
      } else if flexibility.isFinite {
        self = .finite
      } else {
        self = .infinite
      }
    }
  }

  private static func computeGaps(subviews: LayoutSubviews, spacing: Double?) -> [Double] {
    let count = subviews.count
    guard count > 1 else { return [] }
    var gaps: [Double] = []
    gaps.reserveCapacity(count - 1)
    for i in 0..<(count - 1) {
      if let spacing {
        gaps.append(max(0, spacing))
      } else {
        let left = subviews[subviews.startIndex + i]
        let right = subviews[subviews.startIndex + i + 1]
        gaps.append((left.isSpacer || right.isSpacer) ? 0 : defaultStackSpacing)
      }
    }
    return gaps
  }

  private static func makeProposal(
    axis: Axis,
    main: Double?,
    cross: Double?
  ) -> ProposedViewSize {
    axis == .vertical
      ? ProposedViewSize(width: cross, height: main)
      : ProposedViewSize(width: main, height: cross)
  }

  private static func mainAxis(_ size: Size, axis: Axis) -> Double {
    axis == .vertical ? size.height : size.width
  }
}

// MARK: - ZStackLayout

/// A layout that overlays its subviews, aligning them along both axes.
public struct ZStackLayout: Layout, Hashable, Sendable {
  public var alignment: Alignment

  public init(alignment: Alignment = .center) {
    self.alignment = alignment
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    guard !subviews.isEmpty else { return Size(width: 0, height: 0) }
    var minX = Double.infinity
    var maxX = -Double.infinity
    var minY = Double.infinity
    var maxY = -Double.infinity

    for subview in subviews {
      let dims = subview.dimensions(in: proposal)
      let gx = dims[alignment.horizontal]
      let gy = dims[alignment.vertical]
      minX = min(minX, -gx)
      maxX = max(maxX, dims.width - gx)
      minY = min(minY, -gy)
      maxY = max(maxY, dims.height - gy)
    }

    return Size(width: max(0, maxX - minX), height: max(0, maxY - minY))
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard !subviews.isEmpty else { return }

    var dimensionsList: [ViewDimensions] = []
    dimensionsList.reserveCapacity(subviews.count)
    var minX = Double.infinity
    var maxX = -Double.infinity
    var minY = Double.infinity
    var maxY = -Double.infinity

    for subview in subviews {
      let dims = subview.dimensions(in: proposal)
      dimensionsList.append(dims)
      let gx = dims[alignment.horizontal]
      let gy = dims[alignment.vertical]
      minX = min(minX, -gx)
      maxX = max(maxX, dims.width - gx)
      minY = min(minY, -gy)
      maxY = max(maxY, dims.height - gy)
    }

    let contentWidth = max(0, maxX - minX)
    let contentHeight = max(0, maxY - minY)
    let guideX = -minX
    let guideY = -minY

    let boundsDims = ViewDimensions(width: bounds.width, height: bounds.height)
    let shiftX: Double =
      contentWidth > 0
      ? (bounds.width - contentWidth) * (guideX / contentWidth)
      : boundsDims[alignment.horizontal]
    let shiftY: Double =
      contentHeight > 0
      ? (bounds.height - contentHeight) * (guideY / contentHeight)
      : boundsDims[alignment.vertical]

    let lineX = bounds.x + guideX + shiftX
    let lineY = bounds.y + guideY + shiftY

    for (index, subview) in subviews.enumerated() {
      let dims = dimensionsList[index]
      let x = lineX - dims[alignment.horizontal]
      let y = lineY - dims[alignment.vertical]
      subview.place(at: Point(x: x, y: y), anchor: .topLeading, proposal: proposal)
    }
  }
}

// MARK: - FrameLayout

/// A layout that constrains a child to fixed dimensions or flexible min/ideal/max bounds.
public struct FrameLayout: Layout, Hashable, Sendable {
  public enum Mode: Hashable, Sendable {
    case fixed(width: Double?, height: Double?)
    case flexible(
      minWidth: Double?,
      idealWidth: Double?,
      maxWidth: Double?,
      minHeight: Double?,
      idealHeight: Double?,
      maxHeight: Double?
    )
  }

  public var mode: Mode
  public var alignment: Alignment

  /// Creates a fixed-dimension frame layout; `nil` axes pass through the parent proposal and child size.
  public init(width: Double? = nil, height: Double? = nil, alignment: Alignment = .center) {
    self.mode = .fixed(width: width, height: height)
    self.alignment = alignment
  }

  /// Creates a flexible frame layout with optional minimum, ideal, and maximum bounds per axis.
  public init(
    minWidth: Double? = nil,
    idealWidth: Double? = nil,
    maxWidth: Double? = nil,
    minHeight: Double? = nil,
    idealHeight: Double? = nil,
    maxHeight: Double? = nil,
    alignment: Alignment = .center
  ) {
    self.mode = .flexible(
      minWidth: minWidth,
      idealWidth: idealWidth,
      maxWidth: maxWidth,
      minHeight: minHeight,
      idealHeight: idealHeight,
      maxHeight: maxHeight
    )
    self.alignment = alignment
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let childProposal = makeChildProposal(for: proposal)
    let childSize = subviews.first?.sizeThatFits(childProposal) ?? Size(width: 0, height: 0)

    switch mode {
    case .fixed(let width, let height):
      return Size(
        width: width.map { max(0, $0) } ?? childSize.width,
        height: height.map { max(0, $0) } ?? childSize.height
      )
    case .flexible(
      let minW, let idealW, let maxW,
      let minH, let idealH, let maxH
    ):
      return Size(
        width: Self.resolveFlexibleAxis(
          proposed: proposal.width, childSize: childSize.width,
          min: minW, ideal: idealW, max: maxW),
        height: Self.resolveFlexibleAxis(
          proposed: proposal.height, childSize: childSize.height,
          min: minH, ideal: idealH, max: maxH)
      )
    }
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let child = subviews.first else { return }
    let childProposal = makeChildProposal(for: proposal)
    let containerDims = ViewDimensions(width: bounds.width, height: bounds.height)
    let childDims = child.dimensions(in: childProposal)
    let x = bounds.x + containerDims[alignment.horizontal] - childDims[alignment.horizontal]
    let y = bounds.y + containerDims[alignment.vertical] - childDims[alignment.vertical]
    child.place(at: Point(x: x, y: y), anchor: .topLeading, proposal: childProposal)
  }

  private func makeChildProposal(for proposal: ProposedViewSize) -> ProposedViewSize {
    switch mode {
    case .fixed(let width, let height):
      return ProposedViewSize(
        width: width.map { max(0, $0) } ?? proposal.width,
        height: height.map { max(0, $0) } ?? proposal.height
      )
    case .flexible(
      let minW, let idealW, let maxW,
      let minH, let idealH, let maxH
    ):
      return ProposedViewSize(
        width: Self.proposeFlexibleAxis(
          proposal.width, min: minW, ideal: idealW, max: maxW),
        height: Self.proposeFlexibleAxis(
          proposal.height, min: minH, ideal: idealH, max: maxH)
      )
    }
  }

  private static func proposeFlexibleAxis(
    _ proposed: Double?,
    min minBound: Double?,
    ideal: Double?,
    max maxBound: Double?
  ) -> Double? {
    guard let proposed, !proposed.isNaN else {
      guard var target = ideal else { return nil }
      if let maxBound { target = Swift.min(target, maxBound) }
      if let minBound { target = Swift.max(target, minBound) }
      return Swift.max(0, target)
    }
    var value = Swift.max(0, proposed)
    if let maxBound { value = Swift.min(value, maxBound) }
    if let minBound { value = Swift.max(value, minBound) }
    return value
  }

  private static func resolveFlexibleAxis(
    proposed: Double?,
    childSize: Double,
    min minBound: Double?,
    ideal: Double?,
    max maxBound: Double?
  ) -> Double {
    guard let proposed, !proposed.isNaN else {
      var value = ideal ?? childSize
      if let maxBound { value = Swift.min(value, maxBound) }
      if let minBound { value = Swift.max(value, minBound) }
      return Swift.max(0, value)
    }
    var clampedProposal = Swift.max(0, proposed)
    if let maxBound { clampedProposal = Swift.min(clampedProposal, maxBound) }
    if let minBound { clampedProposal = Swift.max(clampedProposal, minBound) }

    var value = childSize
    if let maxBound {
      value = Swift.min(Swift.max(value, clampedProposal), maxBound)
    }
    if let minBound {
      value = Swift.max(value, minBound)
    }
    return Swift.max(0, value)
  }
}

// MARK: - AspectRatioLayout

/// How a view scaled to an aspect ratio, by `aspectRatio(_:contentMode:)`, meets the size it is proposed.
public enum ContentMode: Hashable, Sendable {
  /// The view is as large as the proposal holds, leaving the rest to the views around it.
  case fit
  /// The view is the proposal's size and its content covers it, overflowing evenly on both sides where it must.
  case fill
}

/// A layout that scales its child to `aspectRatio`, its width over its height, as `ContentMode` says of the proposal.
/// Where `aspectRatio` is `nil`, the child's ideal width over its height is taken; a child of no ideal aspect, with a
/// side of 0, is laid out as the layout were not there.
public struct AspectRatioLayout: Layout, Hashable, Sendable {
  public var aspectRatio: Double?
  public var contentMode: ContentMode

  public init(aspectRatio: Double? = nil, contentMode: ContentMode) {
    self.aspectRatio = aspectRatio
    self.contentMode = contentMode
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    guard let child = subviews.first else { return Size(width: 0, height: 0) }
    let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil }
    let height = proposal.height.flatMap { $0.isFinite ? max(0, $0) : nil }
    let ideal = child.sizeThatFits(.unspecified)
    guard let ratio = aspectRatio ?? Self.ratio(of: ideal), ratio.isFinite, ratio > 0 else {
      return child.sizeThatFits(proposal)
    }
    switch contentMode {
    case .fit:
      switch (width, height) {
      case (let width?, let height?):
        return width <= height * ratio
          ? Size(width: width, height: width / ratio) : fitted(height, ratio)
      case (let width?, nil):
        return Size(width: width, height: width / ratio)
      case (nil, let height?):
        return fitted(height, ratio)
      case (nil, nil):
        return
          ideal.width <= ideal.height * ratio
          ? Size(width: ideal.width, height: ideal.width / ratio) : fitted(ideal.height, ratio)
      }
    case .fill:
      switch (width, height) {
      case (let width?, let height?):
        return Size(width: width, height: height)
      case (let width?, nil):
        return Size(width: width, height: width / ratio)
      case (nil, let height?):
        return fitted(height, ratio)
      case (nil, nil):
        return
          ideal.width >= ideal.height * ratio
          ? Size(width: ideal.width, height: ideal.width / ratio) : fitted(ideal.height, ratio)
      }
    }
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let child = subviews.first else { return }
    let width = bounds.width
    let height = bounds.height
    let ideal = child.sizeThatFits(.unspecified)
    guard let ratio = aspectRatio ?? Self.ratio(of: ideal), ratio.isFinite, ratio > 0 else {
      child.place(at: Point(x: bounds.x, y: bounds.y), anchor: .topLeading, proposal: proposal)
      return
    }
    // The content covers the bounds, overflowing evenly where it must; under .fit the bounds are the content's size.
    let content =
      width >= height * ratio
      ? Size(width: width, height: width / ratio) : fitted(height, ratio)
    child.place(
      at: Point(x: bounds.x + width / 2, y: bounds.y + height / 2),
      anchor: .center,
      proposal: ProposedViewSize(content))
  }

  /// A size `ratio` wide for each point of height that is `height` tall.
  private func fitted(_ height: Double, _ ratio: Double) -> Size {
    Size(width: height * ratio, height: height)
  }

  private static func ratio(of size: Size) -> Double? {
    size.width > 0 && size.height > 0 ? size.width / size.height : nil
  }
}

// MARK: - PositionLayout

/// A layout that fills what it is proposed and places its child's center at `(x, y)` of that space, as
/// `position(x:y:)` does. The child is proposed the space's size; where none is proposed, the layout is the child's size.
public struct PositionLayout: Layout, Hashable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let childSize = subviews.first?.sizeThatFits(proposal) ?? Size(width: 0, height: 0)
    return Size(
      width: proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? childSize.width,
      height: proposal.height.flatMap { $0.isFinite ? max(0, $0) : nil } ?? childSize.height)
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let child = subviews.first else { return }
    child.place(
      at: Point(x: bounds.x + x, y: bounds.y + y), anchor: .center, proposal: proposal)
  }
}

// MARK: - PaddingLayout

/// A layout that adds edge insets around its child, subtracting the insets from the child's proposal.
public struct PaddingLayout: Layout, Hashable, Sendable {
  public static let defaultPadding: Double = 16

  public var insets: EdgeInsets

  public init(insets: EdgeInsets) {
    self.insets = insets
  }

  public init(_ edges: Edge.Set = .all, _ length: Double = PaddingLayout.defaultPadding) {
    self.insets = EdgeInsets(
      top: edges.contains(.top) ? length : 0,
      leading: edges.contains(.leading) ? length : 0,
      bottom: edges.contains(.bottom) ? length : 0,
      trailing: edges.contains(.trailing) ? length : 0
    )
  }

  public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
    self.insets = EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let childProposal = insetProposal(proposal)
    let childSize = subviews.first?.sizeThatFits(childProposal) ?? Size(width: 0, height: 0)
    return Size(
      width: max(0, childSize.width + insets.horizontal),
      height: max(0, childSize.height + insets.vertical)
    )
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let child = subviews.first else { return }
    let childProposal = insetProposal(proposal)
    child.place(
      at: Point(x: bounds.x + insets.leading, y: bounds.y + insets.top),
      anchor: .topLeading,
      proposal: childProposal
    )
  }

  private func insetProposal(_ proposal: ProposedViewSize) -> ProposedViewSize {
    let w = proposal.width.map { $0.isInfinite ? $0 : max(0, $0 - insets.horizontal) }
    let h = proposal.height.map { $0.isInfinite ? $0 : max(0, $0 - insets.vertical) }
    return ProposedViewSize(width: w, height: h)
  }
}

// MARK: - FixedSizeLayout

/// A layout that proposes `nil` (unspecified / ideal) along the enabled axes, ignoring parent constraints.
public struct FixedSizeLayout: Layout, Hashable, Sendable {
  public var horizontal: Bool
  public var vertical: Bool

  public init(horizontal: Bool = true, vertical: Bool = true) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    guard let child = subviews.first else { return Size(width: 0, height: 0) }
    let childProposal = ProposedViewSize(
      width: horizontal ? nil : proposal.width,
      height: vertical ? nil : proposal.height
    )
    return child.sizeThatFits(childProposal)
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let child = subviews.first else { return }
    let childProposal = ProposedViewSize(
      width: horizontal ? nil : proposal.width,
      height: vertical ? nil : proposal.height
    )
    child.place(
      at: Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2),
      anchor: .center,
      proposal: childProposal
    )
  }
}

// MARK: - OverlayLayout & BackgroundLayout

/// A layout sized strictly by its first (primary) subview, aligning subsequent overlay subviews within
/// the primary subview's bounds.
public struct OverlayLayout: Layout, Hashable, Sendable {
  public var alignment: Alignment

  public init(alignment: Alignment = .center) {
    self.alignment = alignment
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    subviews.first?.sizeThatFits(proposal) ?? Size(width: 0, height: 0)
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    SecondaryLayerLayout.place(
      alignment: alignment, in: bounds, primaryProposal: proposal, subviews: subviews)
  }
}

/// A layout sized strictly by its first (primary) subview, aligning subsequent background subviews within
/// the primary subview's bounds.
public struct BackgroundLayout: Layout, Hashable, Sendable {
  public var alignment: Alignment

  public init(alignment: Alignment = .center) {
    self.alignment = alignment
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    subviews.first?.sizeThatFits(proposal) ?? Size(width: 0, height: 0)
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    SecondaryLayerLayout.place(
      alignment: alignment, in: bounds, primaryProposal: proposal, subviews: subviews)
  }
}

private enum SecondaryLayerLayout {
  static func place(
    alignment: Alignment,
    in bounds: Rect,
    primaryProposal: ProposedViewSize,
    subviews: LayoutSubviews
  ) {
    guard let primary = subviews.first else { return }
    primary.place(
      at: Point(x: bounds.x, y: bounds.y),
      anchor: .topLeading,
      proposal: primaryProposal
    )

    guard subviews.count > 1 else { return }
    let secondaryProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
    let primaryDims = ViewDimensions(width: bounds.width, height: bounds.height)
    for secondary in subviews.dropFirst() {
      let secondaryDims = secondary.dimensions(in: secondaryProposal)
      let x = bounds.x + primaryDims[alignment.horizontal] - secondaryDims[alignment.horizontal]
      let y = bounds.y + primaryDims[alignment.vertical] - secondaryDims[alignment.vertical]
      secondary.place(
        at: Point(x: x, y: y),
        anchor: .topLeading,
        proposal: secondaryProposal
      )
    }
  }
}

// MARK: - SpacerLayout

/// A flexible space that expands along the containing stack's main axis, or along both axes when outside a stack.
public struct SpacerLayout: Layout, Hashable, Sendable {
  public static let defaultMinLength: Double = defaultStackSpacing

  public var minLength: Double?
  public var axis: Axis?

  public init(minLength: Double? = nil, axis: Axis? = nil) {
    self.minLength = minLength
    self.axis = axis
  }

  public var effectiveMinLength: Double {
    max(0, minLength ?? Self.defaultMinLength)
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    sizeThatFits(proposal: proposal, parentStackOrientation: nil)
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {}

  func sizeThatFits(
    proposal: ProposedViewSize,
    parentStackOrientation: Axis?
  ) -> Size {
    let resolvedAxis = axis ?? parentStackOrientation
    let expandsH = resolvedAxis == nil || resolvedAxis == .horizontal
    let expandsV = resolvedAxis == nil || resolvedAxis == .vertical
    let minLen = effectiveMinLength

    let width = expandsH ? resolveAxis(proposal.width, minLength: minLen) : 0
    let height = expandsV ? resolveAxis(proposal.height, minLength: minLen) : 0
    return Size(width: width, height: height)
  }

  private func resolveAxis(_ proposed: Double?, minLength: Double) -> Double {
    guard let proposed, !proposed.isNaN else { return minLength }
    if proposed.isInfinite {
      return proposed.sign == .minus ? minLength : .infinity
    }
    return max(minLength, proposed)
  }
}

// MARK: - ScrollLayout

/// A scrollable viewport layout that proposes unspecified space along its scrollable axes and clamps
/// the scroll offset to the valid content range.
public struct ScrollLayout: Layout, Hashable, Sendable {
  public var axes: Axis.Set
  public var offset: Point

  public init(axes: Axis.Set = .vertical, offset: Point = Point(x: 0, y: 0)) {
    self.axes = axes
    self.offset = offset
  }

  /// Returns the maximum valid scroll offset for `contentSize` inside `viewportSize`.
  public func maxOffset(contentSize: Size, viewportSize: Size) -> Point {
    let maxX = axes.contains(.horizontal) ? max(0, contentSize.width - viewportSize.width) : 0
    let maxY = axes.contains(.vertical) ? max(0, contentSize.height - viewportSize.height) : 0
    return Point(x: maxX, y: maxY)
  }

  /// Clamps `offset` to `[0, maxOffset]` along each scrollable axis, and locks non-scrollable axes to `0`.
  public func clampedOffset(contentSize: Size, viewportSize: Size) -> Point {
    let limit = maxOffset(contentSize: contentSize, viewportSize: viewportSize)
    let rawX = offset.x.isFinite ? offset.x : 0
    let rawY = offset.y.isFinite ? offset.y : 0
    let x = axes.contains(.horizontal) ? min(max(0, rawX), limit.x) : 0
    let y = axes.contains(.vertical) ? min(max(0, rawY), limit.y) : 0
    return Point(x: x, y: y)
  }

  public func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let contentProposal = makeContentProposal(for: proposal)
    let contentSize = subviews.first?.sizeThatFits(contentProposal) ?? Size(width: 0, height: 0)

    let width: Double
    if axes.contains(.horizontal), let proposedWidth = proposal.width, proposedWidth.isFinite {
      width = max(0, proposedWidth)
    } else {
      width = contentSize.width
    }

    let height: Double
    if axes.contains(.vertical), let proposedHeight = proposal.height, proposedHeight.isFinite {
      height = max(0, proposedHeight)
    } else {
      height = contentSize.height
    }

    return Size(width: width, height: height)
  }

  public func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let content = subviews.first else { return }
    let viewportSize = Size(width: bounds.width, height: bounds.height)
    let contentProposal = makeContentProposal(for: proposal)
    let contentSize = content.sizeThatFits(contentProposal)
    let clamped = clampedOffset(contentSize: contentSize, viewportSize: viewportSize)
    content.place(
      at: Point(x: bounds.x - clamped.x, y: bounds.y - clamped.y),
      anchor: .topLeading,
      proposal: contentProposal
    )
  }

  private func makeContentProposal(for proposal: ProposedViewSize) -> ProposedViewSize {
    ProposedViewSize(
      width: axes.contains(.horizontal) ? nil : proposal.width,
      height: axes.contains(.vertical) ? nil : proposal.height
    )
  }
}
