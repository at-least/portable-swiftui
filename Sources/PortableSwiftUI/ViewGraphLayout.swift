/// Two-pass layout, `DrawOp` emission, and hit-testing integration on `ViewGraph`.
extension ViewGraph {
  /// Runs two-pass layout for `surfaceID` within `size`, updating every mounted node's `frame`,
  /// `intrinsicAccessibility.bounds`, clamped `scrollOffset`, `VirtualizedList` rows,
  /// `PointerDispatcher` reconciliation, `FocusManager` ring, and `lastLayoutMeasurementCount`. The content of
  /// every sheet and popover presented is laid out after the surface's own content, over it.
  public func layout(surface id: SurfaceID, in size: Size) {
    guard let entry = surfaces[id], let root = entry.rootNode else {
      fatalError(
        "PortableSwiftUI: layout(surface:in:) called for unknown or removed surface \(id).")
    }
    let clampedSize = Size(width: max(0, size.width), height: max(0, size.height))
    entry.focusedValuesStore.openRound()
    for pass in 1...Self.maxLayoutPasses {
      layoutPass(entry: entry, root: root, size: clampedSize)
      lastLayoutPassCount = pass
      let mayRebuild = pass < Self.maxLayoutPasses
      guard settleLayout(entry: entry, root: root, mayRebuild: mayRebuild), mayRebuild else {
        break
      }
      _ = update()
    }
  }

  /// The most layout passes one `layout(surface:in:)` makes. Where what the layout tells the views still changes the tree
  /// at the last of them, the layout stands as that pass made it and the host is woken for another: a `GeometryReader`
  /// keeps the content of its previous geometry until then, and what an action changed waits for the next `update()`.
  public static let maxLayoutPasses = 8

  private func layoutPass(entry: SurfaceEntry, root: Node, size: Size) {
    let surfaceBounds = Rect(x: 0, y: 0, width: size.width, height: size.height)
    let base = makeContentTree(for: root)

    let rootLayoutNode = LayoutNode(
      layout: FrameLayout(
        width: size.width,
        height: size.height,
        alignment: .center),
      children: [base.content])

    rootLayoutNode.layout(in: surfaceBounds)
    lastLayoutMeasurementCount = rootLayoutNode.totalMeasurementCount

    applyLayoutFrames(bindings: base.bindings, transparentNodes: base.transparentNodes)
    materializeAndLayoutVirtualLists(base.listBindings)
    applyVisualTransforms(from: root, inherited: .identity, in: entry)
    layoutPresentations(in: entry, root: root, surfaceBounds: surfaceBounds)
    reconcileInteractions(for: entry, root: root)

    entry.lastLayoutSize = size
    entry.needsLayout = false
  }

  /// Gives the views what the pass just made tells them, and returns whether that calls for another pass. The
  /// `GeometryReader`s come first, while `mayRebuild`: no action runs and no scroll offset moves on frames their content
  /// is about to change.
  private func settleLayout(entry: SurfaceEntry, root: Node, mayRebuild: Bool) -> Bool {
    takeObservedChanges()
    var nodes: [Node] = []
    collectLaidOutNodes(from: root, into: &nodes)

    var rebuilds = false
    for node in nodes {
      guard case .geometryReader = node.layoutObserver else { continue }
      let proxy = geometryProxy(of: node)
      guard proxy != node.geometryProxy else { continue }
      if mayRebuild {
        node.geometryProxy = proxy
        markDirty(node)
        rebuilds = true
      } else {
        // The next frame carries on from here.
        entry.needsLayout = true
        wakeHost()
      }
    }
    if rebuilds { return true }

    // What an `onChange` or `onAppear` changed after the last `update()` built the tree is not built yet: what is
    // published now is from before it, so the pass that builds it starts another round. A `@State` written before the
    // layout pass ended had its call for a layout cleared by that pass, which has laid out the tree from before it.
    let hasUnbuilt = dirtyNodeIDs.contains { nodesByID[$0]?.surfaceID == entry.id }
    let focusWaits = settleFocus(in: entry, mayRebuild: mayRebuild)
    if hasUnbuilt { entry.focusedValuesStore.openRound() }

    var movedScroll = false
    var waitsForUpdate = false
    var actions: [@MainActor () -> Void] = []
    for node in nodes {
      if applyDefaultScrollAnchor(to: node) { movedScroll = true }
      if let request = node.pendingScroll {
        // What the request names may be in a change no update has built yet.
        if mayRebuild, !dirtyNodeIDs.isEmpty {
          waitsForUpdate = true
        } else {
          node.pendingScroll = nil
          if performScroll(request, in: node) { movedScroll = true }
        }
      }
      switch node.layoutObserver {
      case .geometryChange(let observe):
        if let action = observe(node, geometryProxy(of: node)) { actions.append(action) }
      case .preference(let observe):
        if let action = observe(node) { actions.append(action) }
      case .geometryReader, nil:
        break
      }
    }
    if movedScroll {
      entry.needsLayout = true
      wakeHost()
    }
    for action in actions { action() }
    // What an action changes is published anew: a `Binding` it switches to is told, though this layout told one before.
    if !actions.isEmpty { entry.focusedValuesStore.openRound() }
    takeObservedChanges()
    return movedScroll || waitsForUpdate || focusWaits || hasUnbuilt
      || (!actions.isEmpty && entry.needsLayout)
  }

  /// Every node at and under `node` that is not leaving, what a node presents included, each after those under it.
  private func collectLaidOutNodes(from node: Node, into nodes: inout [Node]) {
    for child in node.shownChildren {
      collectLaidOutNodes(from: child, into: &nodes)
    }
    if let presented = node.presentedChild {
      collectLaidOutNodes(from: presented, into: &nodes)
    }
    nodes.append(node)
  }

  /// Emits immutable `DrawOp` commands in paint order for the laid-out surface `surfaceID`: the surface's own content,
  /// then each presentation showing content, in traversal order, each over everything before it. The scrim of a sheet
  /// is drawn once, by the topmost sheet, right behind its card, however many sheets show content.
  public func drawOps(for surfaceID: SurfaceID) -> [DrawOp] {
    guard let entry = surfaces[surfaceID], let root = entry.rootNode else { return [] }
    var ops: [DrawOp] = []
    emitDrawOps(from: root, in: entry, into: &ops)
    let laidOut = entry.lastLayoutSize ?? Size(width: 0, height: 0)
    let surfaceBounds = Rect(x: 0, y: 0, width: laidOut.width, height: laidOut.height)
    let presentations = activePresentations(in: root)
    let scrimSheet = presentations.lastIndex { $0.spec.kind == .sheet }
    for (index, presentation) in presentations.enumerated() {
      emitDrawOps(
        of: presentation, drawsScrim: index == scrimSheet, over: surfaceBounds, in: entry,
        into: &ops)
    }
    return ops
  }

  /// Flushes pending state/observation updates, runs layout if dirty or resized, and emits the frame's `DrawOp`s.
  public func render(surface id: SurfaceID, in size: Size) -> [DrawOp] {
    _ = update()
    guard let entry = surfaces[id] else {
      fatalError(
        "PortableSwiftUI: render(surface:in:) called for unknown or removed surface \(id).")
    }
    let clampedSize = Size(width: max(0, size.width), height: max(0, size.height))
    if entry.needsLayout || entry.lastLayoutSize != clampedSize {
      layout(surface: id, in: clampedSize)
    }
    return drawOps(for: id)
  }

  /// Dispatches a primary pointer click at `point` (in surface content coordinates) using `HitTestTree`.
  /// Returns `true` if an enabled, unclipped `.onTapGesture` handler or tap gesture of one click was invoked. A
  /// presentation showing content takes the click first: one outside a popover dismisses it, and one on a sheet's scrim
  /// reaches nothing.
  @discardableResult
  public func sendPointerClick(surface id: SurfaceID, at point: Point) -> Bool {
    guard let entry = surfaces[id], let root = entry.rootNode else { return false }
    let topmost = activePresentations(in: root).last
    if let topmost, topmost.isPressOutsidePopover(at: point) {
      dismissPresentation(topmost.node)
      return false
    }
    var actionsByID: [InteractionID: @MainActor () -> Void] = [:]
    let target = buildTapOnlyHitTarget(
      for: topmost?.content ?? root, at: point, actions: &actionsByID)
    let tree = HitTestTree(roots: [target])
    guard let hitID = tree.hitTest(point), let action = actionsByID[hitID] else {
      return false
    }
    action()
    return true
  }

  /// Dispatches a scroll delta at `point` (in surface content coordinates) to the front-most enabled
  /// `ScrollView` or `VirtualizedList`. Returns `true` if a scrollable view accepted the scroll and its offset
  /// changed. While a presentation shows content, only the scroll views in it are scrolled.
  @discardableResult
  public func sendScroll(
    surface id: SurfaceID,
    deltaX: Double,
    deltaY: Double,
    at point: Point
  ) -> Bool {
    guard let entry = surfaces[id], let root = entry.rootNode else { return false }
    var scrollNodesByID: [InteractionID: Node] = [:]
    let topmost = activePresentations(in: root).last
    let target = buildScrollHitTarget(for: topmost?.content ?? root, scrollNodes: &scrollNodesByID)
    let tree = HitTestTree(roots: [target])
    guard let hitID = tree.hitTest(point), let scrollNode = scrollNodesByID[hitID],
      let axes = scrollNode.scrollAxes
    else {
      return false
    }
    let delta = scrollNode.surfaceTransform.unscaled(Point(x: deltaX, y: deltaY))
    let candidate = Point(
      x: scrollNode.scrollOffset.x + (axes.contains(.horizontal) ? delta.x : 0),
      y: scrollNode.scrollOffset.y + (axes.contains(.vertical) ? delta.y : 0))
    let clamped = ScrollLayout(axes: axes, offset: candidate).clampedOffset(
      contentSize: scrollNode.lastScrollContentSize,
      viewportSize: Size(width: scrollNode.frame.width, height: scrollNode.frame.height))
    guard clamped != scrollNode.scrollOffset else { return false }
    scrollNode.scrollOffset = clamped
    entry.needsLayout = true
    wakeHost()
    return true
  }

  // MARK: - Internal Tree Builders

  /// The layout tree built under a node, as the one `LayoutNode` standing for all of it, with what building it
  /// collected for `applyLayoutFrames` and `materializeAndLayoutVirtualLists`.
  private struct ContentLayoutTree {
    let content: LayoutNode
    let bindings: [(Node, LayoutNode)]
    let transparentNodes: [Node]
    let listBindings: [(Node, LayoutNode, VirtualListNodeSpec)]
  }

  /// The layout tree under `root`: its nodes as `buildLayoutNodes` makes them, one `LayoutNode` when there is one, a
  /// centered `ZStackLayout` over them when there are several and an empty fixed one when there are none.
  private func makeContentTree(for root: Node) -> ContentLayoutTree {
    var bindings: [(Node, LayoutNode)] = []
    var transparentNodes: [Node] = []
    var listBindings: [(Node, LayoutNode, VirtualListNodeSpec)] = []
    let built = buildLayoutNodes(
      for: root,
      inheritedPriority: 0,
      inheritedLayoutValues: LayoutValues(),
      bindings: &bindings,
      transparentNodes: &transparentNodes,
      listBindings: &listBindings)
    let content: LayoutNode
    if built.count == 1 {
      content = built[0]
    } else if built.isEmpty {
      content = LayoutNode.fixed(width: 0, height: 0)
    } else {
      content = LayoutNode(layout: ZStackLayout(alignment: .center), children: built)
    }
    return ContentLayoutTree(
      content: content,
      bindings: bindings,
      transparentNodes: transparentNodes,
      listBindings: listBindings)
  }

  /// Lays out the content of every presentation showing content at or under `root`, one after another in traversal
  /// order and in surface coordinates, after the surface's own content and before it the content of every
  /// presentation before it, so that each is over what it presents on and a popover's anchor is laid out first.
  ///
  /// Each content is as large as its ideal size where that fits the surface inset by
  /// `PresentationMetrics.surfaceInset`, and is proposed that space otherwise. A sheet's card is centered on the
  /// surface; a popover is placed by `computePopoverFrame` beside the rectangle of the node presenting it that its
  /// attachment anchor names, on the side its arrow edge leaves it. The list rows mounted here are laid out here
  /// too, and a presentation one of them shows is laid out after, so the loop ends when every presentation found has
  /// been laid out.
  private func layoutPresentations(
    in entry: SurfaceEntry, root: Node, surfaceBounds: Rect
  ) {
    let inset = PresentationMetrics.surfaceInset
    let available = Size(
      width: max(0, surfaceBounds.width - inset * 2),
      height: max(0, surfaceBounds.height - inset * 2))
    var laidOut: Set<NodeID> = []
    while let presentation = activePresentations(in: root).first(where: {
      !laidOut.contains($0.node.id)
    }) {
      laidOut.insert(presentation.node.id)
      let tree = makeContentTree(for: presentation.content)
      let ideal = tree.content.measure(proposal: .unspecified)
      let proposal: ProposedViewSize
      if ideal.width <= available.width, ideal.height <= available.height {
        proposal = .unspecified
      } else {
        proposal = ProposedViewSize(available)
      }
      let size = tree.content.measure(proposal: proposal)
      let frame: Rect
      switch presentation.spec.kind {
      case .sheet:
        frame = computeSheetFrame(cardSize: size, in: surfaceBounds, inset: inset)
      case .popover(let attachmentAnchor, let arrowEdge):
        frame = computePopoverFrame(
          popoverSize: size,
          anchorFrame: presentation.node.surfaceTransform.applied(
            to: attachmentAnchor.resolvedRect(in: presentation.node.frame)),
          arrowEdge: arrowEdge,
          surfaceBounds: surfaceBounds,
          spacing: PresentationMetrics.popoverSpacing,
          inset: inset)
      }
      tree.content.place(
        at: Point(x: frame.x, y: frame.y),
        anchor: .topLeading,
        proposal: proposal,
        parentStackOrientation: nil)
      lastLayoutMeasurementCount += tree.content.totalMeasurementCount
      applyLayoutFrames(bindings: tree.bindings, transparentNodes: tree.transparentNodes)
      materializeAndLayoutVirtualLists(tree.listBindings)
      applyVisualTransforms(from: presentation.content, inherited: .identity, in: entry)
    }
  }

  /// Draws what `presentation` shows over `surfaceBounds`: a sheet's scrim over all of it where `drawsScrim`, the plain
  /// card around content that brings no chrome of its own, clipped to the card, and the content.
  private func emitDrawOps(
    of presentation: ActivePresentation,
    drawsScrim: Bool,
    over surfaceBounds: Rect,
    in entry: SurfaceEntry,
    into ops: inout [DrawOp]
  ) {
    if drawsScrim, case .sheet = presentation.spec.kind {
      ops.append(.fillRect(surfaceBounds, PresentationMetrics.sheetScrim))
    }
    let card = presentation.content.frame
    let drawsCard = presentation.spec.drawsPlainCard && card.width > 0 && card.height > 0
    if drawsCard {
      ops.append(contentsOf: PlainPresentationCard.drawOpsBehindContent(in: card))
    }
    emitDrawOps(from: presentation.content, in: entry, into: &ops)
    if drawsCard {
      ops.append(contentsOf: PlainPresentationCard.drawOpsOverContent(in: card))
    }
  }

  private func applyLayoutFrames(
    bindings: [(Node, LayoutNode)],
    transparentNodes: [Node]
  ) {
    // Write back concrete layout frames first.
    for (node, layoutNode) in bindings {
      node.frame = layoutNode.frame
      if node.intrinsicAccessibility != nil {
        node.intrinsicAccessibility?.bounds = layoutNode.frame
      }
      if case .scroll(let axes) = node.layoutSpec {
        let contentSize = layoutNode.children.first?.size ?? Size(width: 0, height: 0)
        node.lastScrollContentSize = contentSize
        let viewportSize = Size(width: layoutNode.frame.width, height: layoutNode.frame.height)
        node.scrollOffset = ScrollLayout(axes: axes, offset: node.scrollOffset)
          .clampedOffset(contentSize: contentSize, viewportSize: viewportSize)
      }
    }

    // Back-fill transparent wrapper frames from their laid-out descendants (deepest first).
    for node in transparentNodes.reversed() {
      let childFrames = node.shownChildren.map(\.frame)
      if childFrames.isEmpty {
        node.frame = Rect(x: 0, y: 0, width: 0, height: 0)
      } else if childFrames.count == 1 {
        node.frame = childFrames[0]
      } else {
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for rect in childFrames {
          minX = min(minX, rect.x)
          minY = min(minY, rect.y)
          maxX = max(maxX, rect.maxX)
          maxY = max(maxY, rect.maxY)
        }
        node.frame = Rect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
      }
      if node.intrinsicAccessibility != nil {
        node.intrinsicAccessibility?.bounds = node.frame
      }
    }
  }

  private func materializeAndLayoutVirtualLists(
    _ initialLists: [(Node, LayoutNode, VirtualListNodeSpec)]
  ) {
    guard !initialLists.isEmpty else { return }
    var queue = initialLists
    var index = 0
    while index < queue.count {
      let (listNode, listLayoutNode, spec) = queue[index]
      index += 1

      let viewport = listLayoutNode.frame
      let nestedLists: [(Node, LayoutNode, VirtualListNodeSpec)]
      switch spec.geometry {
      case .fixed(let layout):
        nestedLists = layoutFixedHeightRows(
          of: listNode, layout: layout, materializeRows: spec.materializeRows, viewport: viewport)
      case .variable(let heights):
        nestedLists = layoutMeasuredHeightRows(
          of: listNode, heights: heights, materializeRows: spec.materializeRows, viewport: viewport)
      }
      queue.append(contentsOf: nestedLists)
    }
    flushPendingAppearActions()
  }

  /// Clamps the scroll offset, mounts the rows of the visible range, and lays each out in a frame `rowHeight` tall.
  private func layoutFixedHeightRows(
    of listNode: Node,
    layout: VirtualListLayout,
    materializeRows: @MainActor (Range<Int>, Node, ViewGraph, EnvironmentValues) -> [Int],
    viewport: Rect
  ) -> [(Node, LayoutNode, VirtualListNodeSpec)] {
    let clampedY = layout.clampedOffset(listNode.scrollOffset.y, viewportHeight: viewport.height)
    listNode.scrollOffset = Point(x: 0, y: clampedY)
    listNode.lastScrollContentSize = Size(width: viewport.width, height: layout.contentHeight)

    let visibleRange = layout.visibleRange(
      viewportOffset: clampedY, viewportHeight: viewport.height)
    let rowIndices = materializeRows(visibleRange, listNode, self, listNode.lastEnvironment)
    let rowNodes = listNode.children

    var nestedLists: [(Node, LayoutNode, VirtualListNodeSpec)] = []
    for (childOffset, rowNode) in rowNodes.enumerated() where childOffset < rowIndices.count {
      let rowIndex = rowIndices[childOffset]
      let rowRect = layout.rowRect(at: rowIndex, width: viewport.width)
      let placedRect = Rect(
        x: viewport.x + rowRect.x,
        y: viewport.y + rowRect.y - clampedY,
        width: rowRect.width,
        height: rowRect.height)

      var rowBindings: [(Node, LayoutNode)] = []
      var rowTransparent: [Node] = []
      let rowContentNode = buildRowContentNode(
        for: rowNode,
        bindings: &rowBindings,
        transparentNodes: &rowTransparent,
        listBindings: &nestedLists)

      let rowFrameNode = LayoutNode(
        layout: FrameLayout(
          width: placedRect.width,
          height: placedRect.height,
          alignment: .leading),
        children: [rowContentNode])
      rowFrameNode.layout(in: placedRect)
      lastLayoutMeasurementCount += rowFrameNode.totalMeasurementCount

      applyLayoutFrames(bindings: rowBindings, transparentNodes: rowTransparent)
    }
    return nestedLists
  }

  /// Mounts the rows of the visible range, measures each at the list's width, records the heights, and lays the
  /// rows out one under another from the first one's top, `spacing` apart. The measurements move the content above
  /// the viewport wherever a row measured differs from its estimate, so the scroll offset follows, within the
  /// content's bounds, to keep the row at the viewport's top edge where it was; the rows the measurements then show
  /// the viewport needs are mounted and measured in one more round, and a viewport still not filled after that
  /// waits for the next layout.
  private func layoutMeasuredHeightRows(
    of listNode: Node,
    heights: StateStorage<VariableHeightVirtualListLayout>,
    materializeRows: @MainActor (Range<Int>, Node, ViewGraph, EnvironmentValues) -> [Int],
    viewport: Rect
  ) -> [(Node, LayoutNode, VirtualListNodeSpec)] {
    var layout = heights.value
    var offset = layout.clampedOffset(listNode.scrollOffset.y, viewportHeight: viewport.height)
    let proposal = ProposedViewSize(width: layout.rowWidth(for: viewport.width), height: nil)

    // The first row reaching below the viewport's top edge, and where its top is before anything is measured.
    let anchorIndex = layout.firstRowIndex(withBottomBelow: offset)
    let anchorTop = anchorIndex.map { layout.rowTop(at: $0) }

    var measuredRows: [Int: MeasuredRow] = [:]
    var range = layout.visibleRange(viewportOffset: offset, viewportHeight: viewport.height)
    var rowIndices = materializeRows(range, listNode, self, listNode.lastEnvironment)
    measureRows(
      rowIndices, of: listNode, into: &measuredRows, layout: &layout, proposal: proposal)
    if let anchorIndex, let anchorTop {
      offset += layout.rowTop(at: anchorIndex) - anchorTop
    }
    offset = layout.clampedOffset(offset, viewportHeight: viewport.height)

    let filledRange = layout.visibleRange(viewportOffset: offset, viewportHeight: viewport.height)
    if filledRange != range {
      range = filledRange
      rowIndices = materializeRows(range, listNode, self, listNode.lastEnvironment)
      measureRows(
        rowIndices, of: listNode, into: &measuredRows, layout: &layout, proposal: proposal)
      offset = layout.clampedOffset(offset, viewportHeight: viewport.height)
    }

    listNode.scrollOffset = Point(x: 0, y: offset)
    listNode.lastScrollContentSize = Size(width: viewport.width, height: layout.contentHeight)
    // Written to the storage's value directly, not through set(_:), which would mark the node dirty for a rebuild:
    // the heights measured in this pass are placed by this pass.
    heights.value = layout

    var nestedLists: [(Node, LayoutNode, VirtualListNodeSpec)] = []
    let rowNodes = listNode.children
    guard let firstRowIndex = range.first else { return nestedLists }
    var top = layout.rowTop(at: firstRowIndex)
    for childOffset in rowNodes.indices where childOffset < rowIndices.count {
      let rowIndex = rowIndices[childOffset]
      guard let row = measuredRows[rowIndex] else {
        fatalError(
          "PortableSwiftUI: row \(rowIndex) of a VirtualizedList that measures its rows was mounted after the layout pass measured its rows."
        )
      }
      // Measured at `proposal` above; placing at the same proposal reads that measurement from the cache.
      row.content.place(
        at: Point(x: viewport.x + layout.contentInsets.leading, y: viewport.y + top - offset),
        anchor: .topLeading,
        proposal: proposal,
        parentStackOrientation: nil)
      applyLayoutFrames(bindings: row.bindings, transparentNodes: row.transparent)
      nestedLists.append(contentsOf: row.nestedLists)
      top += layout.rowHeight(at: rowIndex) + layout.spacing
    }
    return nestedLists
  }

  /// Measures, at `proposal`, every mounted row of `rowIndices` this pass has not measured yet, records its height
  /// in `layout` and keeps what lays it out under its index. Measuring counts here; placing later at the same
  /// proposal is served by the proposal cache.
  private func measureRows(
    _ rowIndices: [Int],
    of listNode: Node,
    into measuredRows: inout [Int: MeasuredRow],
    layout: inout VariableHeightVirtualListLayout,
    proposal: ProposedViewSize
  ) {
    let rowNodes = listNode.children
    for (childOffset, rowNode) in rowNodes.enumerated() where childOffset < rowIndices.count {
      let rowIndex = rowIndices[childOffset]
      guard measuredRows[rowIndex] == nil else { continue }
      var bindings: [(Node, LayoutNode)] = []
      var transparent: [Node] = []
      var nestedLists: [(Node, LayoutNode, VirtualListNodeSpec)] = []
      let content = buildRowContentNode(
        for: rowNode, bindings: &bindings, transparentNodes: &transparent,
        listBindings: &nestedLists)
      layout.recordMeasuredHeight(content.measure(proposal: proposal).height, for: rowIndex)
      lastLayoutMeasurementCount += content.totalMeasurementCount
      measuredRows[rowIndex] = MeasuredRow(
        content: content, bindings: bindings, transparent: transparent, nestedLists: nestedLists)
    }
  }

  /// The layout node standing for a mounted row's content: the row's own when it has one, a `ZStackLayout`
  /// aligned leading over its children when it has several, or an empty fixed one.
  private func buildRowContentNode(
    for rowNode: Node,
    bindings: inout [(Node, LayoutNode)],
    transparentNodes: inout [Node],
    listBindings: inout [(Node, LayoutNode, VirtualListNodeSpec)]
  ) -> LayoutNode {
    let builtRow = buildLayoutNodes(
      for: rowNode,
      inheritedPriority: 0,
      inheritedLayoutValues: LayoutValues(),
      bindings: &bindings,
      transparentNodes: &transparentNodes,
      listBindings: &listBindings)

    if builtRow.count == 1 {
      return builtRow[0]
    }
    if builtRow.isEmpty {
      return LayoutNode.fixed(width: 0, height: 0)
    }
    return LayoutNode(layout: ZStackLayout(alignment: .leading), children: builtRow)
  }

  /// The `LayoutNode`s that stand for `node` and, through its children, for what is under it.
  ///
  /// `inheritedPriority` and `inheritedLayoutValues` are what the nodes standing aside for `node` (the transparent
  /// ones around it) pass down: a `.layoutPriority` or a `.layoutValue` set on a view reaches the layout node built
  /// for the view it is set on, whichever transparent wrappers stand between, and no further. A value set outermost
  /// wins over one set inside it. The children of a layout, a scroll view or a row start with none of either, as a
  /// layout's subviews are laid out by it alone.
  private func buildLayoutNodes(
    for node: Node,
    inheritedPriority: Double,
    inheritedLayoutValues: LayoutValues,
    bindings: inout [(Node, LayoutNode)],
    transparentNodes: inout [Node],
    listBindings: inout [(Node, LayoutNode, VirtualListNodeSpec)]
  ) -> [LayoutNode] {
    let effectivePriority = node.layoutPriorityOverride ?? inheritedPriority
    let effectiveLayoutValues = (node.layoutValuesOverride ?? LayoutValues())
      .merging(inheritedLayoutValues)

    switch node.layoutSpec {
    case .transparent:
      transparentNodes.append(node)
      var collected: [LayoutNode] = []
      for child in node.shownChildren {
        collected.append(
          contentsOf: buildLayoutNodes(
            for: child,
            inheritedPriority: effectivePriority,
            inheritedLayoutValues: effectiveLayoutValues,
            bindings: &bindings,
            transparentNodes: &transparentNodes,
            listBindings: &listBindings))
      }
      return collected

    case .leaf(let measure):
      let leaf = LayoutNode(
        priority: effectivePriority, layoutValues: effectiveLayoutValues, measure: measure)
      bindings.append((node, leaf))
      return [leaf]

    case .layout(let makeNode):
      var childNodes: [LayoutNode] = []
      for child in node.shownChildren {
        childNodes.append(
          contentsOf: buildLayoutNodes(
            for: child,
            inheritedPriority: 0,
            inheritedLayoutValues: LayoutValues(),
            bindings: &bindings,
            transparentNodes: &transparentNodes,
            listBindings: &listBindings))
      }
      let container = makeNode(childNodes, effectivePriority)
      // Merged, not assigned: a layout may set values of its own on the node it makes, which stay for the keys
      // `.layoutValue` around it does not name.
      container.layoutValues = container.layoutValues.merging(effectiveLayoutValues)
      bindings.append((node, container))
      return [container]

    case .scroll(let axes):
      var childNodes: [LayoutNode] = []
      for child in node.shownChildren {
        childNodes.append(
          contentsOf: buildLayoutNodes(
            for: child,
            inheritedPriority: 0,
            inheritedLayoutValues: LayoutValues(),
            bindings: &bindings,
            transparentNodes: &transparentNodes,
            listBindings: &listBindings))
      }
      let scrollNode = LayoutNode(
        layout: ScrollLayout(axes: axes, offset: node.scrollOffset),
        children: childNodes,
        priority: effectivePriority)
      scrollNode.layoutValues = scrollNode.layoutValues.merging(effectiveLayoutValues)
      bindings.append((node, scrollNode))
      return [scrollNode]

    case .virtualList(let spec):
      let listNode = LayoutNode(
        layout: VirtualListContainerLayout(contentHeight: spec.geometry.contentHeight),
        priority: effectivePriority)
      listNode.layoutValues = listNode.layoutValues.merging(effectiveLayoutValues)
      bindings.append((node, listNode))
      listBindings.append((node, listNode, spec))
      return [listNode]
    }
  }

  private func emitDrawOps(from node: Node, in entry: SurfaceEntry, into ops: inout [DrawOp]) {
    // The nodes that are leaving are drawn before the parent's other children: each at the place the parent has among
    // the views around it, and behind what else the parent draws. A background or an overlay has none, as the types of
    // both its children are part of its own.
    guard !node.isHiddenMounted else { return }
    let children = node.exitingNodes.map(\.node) + node.children
    switch node.paintSpec {
    case .passthrough:
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }

    case .leaf(let emit):
      ops.append(contentsOf: emit(node.frame))

    case .primitive:
      if node.isFrozen {
        ops.append(contentsOf: node.drawnOps)
      } else if let primitive = node.primitiveSpec {
        let interaction = interactionState(for: node, in: entry)
        var effectiveEnvironment = node.lastEnvironment
        effectiveEnvironment.appearsActive = interaction.appearsActive
        node.drawnOps = primitive.draw(node.frame, effectiveEnvironment, interaction, textMeasurer)
        ops.append(contentsOf: node.drawnOps)
      }

    case .backgroundContainer:
      // Background children (1..<count) paint behind primary child (0).
      if children.count > 1 {
        for index in 1..<children.count {
          emitDrawOps(from: children[index], in: entry, into: &ops)
        }
      }
      if let primary = children.first {
        emitDrawOps(from: primary, in: entry, into: &ops)
      }

    case .overlayContainer:
      // Primary child (0) paints behind overlay children (1..<count).
      if let primary = children.first {
        emitDrawOps(from: primary, in: entry, into: &ops)
      }
      if children.count > 1 {
        for index in 1..<children.count {
          emitDrawOps(from: children[index], in: entry, into: &ops)
        }
      }

    case .opacity:
      let bounds = movedBounds(of: node, in: entry)?.union(node.frame) ?? node.frame
      ops.append(
        .saveLayer(bounds: bounds, opacity: displayedValue(.opacity, of: node, in: entry)))
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
      ops.append(.restore)

    case .offset:
      ops.append(.save)
      ops.append(
        .translate(
          x: displayedValue(.offsetX, of: node, in: entry),
          y: displayedValue(.offsetY, of: node, in: entry)))
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
      ops.append(.restore)

    case .scale(let unitAnchor):
      let scaleX = displayedValue(.scaleX, of: node, in: entry)
      let scaleY = displayedValue(.scaleY, of: node, in: entry)
      guard scaleX != 0, scaleY != 0 else { return }
      let anchor = unitAnchor.point(in: node.frame)
      ops.append(.save)
      ops.append(.translate(x: anchor.x, y: anchor.y))
      ops.append(.scale(x: scaleX, y: scaleY))
      ops.append(.translate(x: -anchor.x, y: -anchor.y))
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
      ops.append(.restore)

    case .transition:
      guard let look = transitionLook(of: node, in: entry),
        look.transform.scaleX != 0, look.transform.scaleY != 0
      else { return }
      if let opacity = look.opacity {
        let bounds = movedBounds(of: node, in: entry)?.union(node.frame) ?? node.frame
        ops.append(.saveLayer(bounds: bounds, opacity: opacity))
      }
      if look.transform != .identity {
        ops.append(.save)
        ops.append(.translate(x: look.transform.translationX, y: look.transform.translationY))
        if look.transform.scaleX != 1 || look.transform.scaleY != 1 {
          ops.append(.scale(x: look.transform.scaleX, y: look.transform.scaleY))
        }
      }
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
      if look.transform != .identity { ops.append(.restore) }
      if look.opacity != nil { ops.append(.restore) }

    case .clipRect, .scrollClip:
      ops.append(.save)
      ops.append(.clip(node.frame))
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
      ops.append(.restore)

    case .lazyContainer:
      let viewport = scrollViewport(around: node)
      for child in children {
        emitVisibleDrawOps(from: child, within: viewport, in: entry, into: &ops)
      }

    case .clipShape(let makeClip):
      ops.append(.save)
      ops.append(makeClip(node.frame))
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
      ops.append(.restore)

    case .shadow(let color, let radius, let x, let y):
      ops.append(
        .blurShadow(
          node.frame,
          cornerRadius: 0,
          continuous: false,
          offset: Point(x: x, y: y),
          blurSigma: radius,
          spread: 0,
          color))
      for child in children {
        emitDrawOps(from: child, in: entry, into: &ops)
      }
    }
  }

  /// How far outside what a `ScrollView` shows a child of a lazy container is still drawn, for what it draws beyond its
  /// own bounds, as a shadow.
  static let lazyOverscan = 64.0

  /// What the scroll views around `node` show of the surface, or `nil` where there is none around it. A presentation
  /// ends the look: what it presents is not clipped by what is around the view presenting it.
  private func scrollViewport(around node: Node) -> Rect? {
    var viewport: Rect?
    var current = node
    while let parent = current.parent, parent.presentedChild !== current {
      if parent.scrollAxes != nil {
        let shown = parent.surfaceFrame
        if let previous = viewport {
          viewport =
            previous.intersection(shown) ?? Rect(x: previous.x, y: previous.y, width: 0, height: 0)
        } else {
          viewport = shown
        }
      }
      current = parent
    }
    return viewport
  }

  /// Draws `node`, a child of a lazy container, unless all it draws is outside `viewport`. The wrappers that lay out and
  /// draw nothing of their own, as a `ForEach`, are looked through, so each of their views is passed over alone.
  private func emitVisibleDrawOps(
    from node: Node, within viewport: Rect?, in entry: SurfaceEntry, into ops: inout [DrawOp]
  ) {
    guard !node.isHiddenMounted else { return }
    guard let viewport else {
      emitDrawOps(from: node, in: entry, into: &ops)
      return
    }
    if case .transparent = node.layoutSpec, case .passthrough = node.paintSpec,
      node.primitiveSpec == nil
    {
      for child in node.exitingNodes.map(\.node) + node.children {
        emitVisibleDrawOps(from: child, within: viewport, in: entry, into: &ops)
      }
      return
    }
    let drawn = node.surfaceTransform.applied(
      to: movedBounds(of: node, in: entry)?.union(node.frame) ?? node.frame)
    let margin = Self.lazyOverscan
    guard drawn.maxX >= viewport.x - margin, drawn.x <= viewport.maxX + margin,
      drawn.maxY >= viewport.y - margin, drawn.y <= viewport.maxY + margin
    else { return }
    emitDrawOps(from: node, in: entry, into: &ops)
  }

  /// The tap view or tap gesture at or under `node` takes the click at `point`, where one is enabled and takes hit
  /// testing; a view that takes none, as `allowsHitTesting(false)` says, is disabled in the tree with all that is inside
  /// it.
  private func buildTapOnlyHitTarget(
    for node: Node,
    at point: Point,
    allowsHitTesting ancestorAllowsHitTesting: Bool = true,
    actions: inout [InteractionID: @MainActor () -> Void]
  ) -> HitTarget {
    let interactionID = InteractionID("tap-\(node.id.rawValue)")
    var takesClick = false
    if let tap = node.tapAction {
      actions[interactionID] = tap
      takesClick = true
    } else if let recognizer = node.gestureRecognizer, !node.isSimultaneousGesture {
      // A gesture that waits for more clicks takes this one, and runs nothing at it.
      takesClick = true
      if case .tap(let tap) = recognizer, tap.count == 1 {
        actions[interactionID] = {
          tap.onEnded(self.surfacePoint(point, in: tap.coordinateSpace, of: node))
        }
      }
    }
    let allowsHitTesting = ancestorAllowsHitTesting && node.allowsHitTesting
    let orderedChildren = paintOrderedChildren(of: node)
    let childTargets = orderedChildren.map {
      buildTapOnlyHitTarget(
        for: $0, at: point, allowsHitTesting: allowsHitTesting, actions: &actions)
    }
    return HitTarget(
      id: interactionID,
      bounds: node.drawnBounds,
      isEnabled: node.lastEnvironment.isEnabled && allowsHitTesting,
      acceptsHit: takesClick,
      clipRect: node.surfaceClip,
      children: childTargets)
  }

  /// The scroll view at or under `node` takes the scroll, where it is enabled and takes hit testing.
  private func buildScrollHitTarget(
    for node: Node,
    allowsHitTesting ancestorAllowsHitTesting: Bool = true,
    scrollNodes: inout [InteractionID: Node]
  ) -> HitTarget {
    let interactionID = InteractionID("scroll-\(node.id.rawValue)")
    let isScroll = node.scrollAxes != nil && !node.lastEnvironment.isScrollDisabled
    if isScroll {
      scrollNodes[interactionID] = node
    }
    let allowsHitTesting = ancestorAllowsHitTesting && node.allowsHitTesting
    let orderedChildren = paintOrderedChildren(of: node)
    let childTargets = orderedChildren.map {
      buildScrollHitTarget(for: $0, allowsHitTesting: allowsHitTesting, scrollNodes: &scrollNodes)
    }
    return HitTarget(
      id: interactionID,
      bounds: node.drawnBounds,
      isEnabled: node.lastEnvironment.isEnabled && allowsHitTesting,
      acceptsHit: isScroll,
      clipRect: node.surfaceClip,
      children: childTargets)
  }

  /// The shown children of `node`, the one painted first first.
  internal func paintOrderedChildren(of node: Node) -> [Node] {
    var ordered = node.children
    if case .backgroundContainer = node.paintSpec, ordered.count > 1 {
      ordered = Array(ordered[1...]) + [ordered[0]]
    }
    return node.isHiddenMounted ? [] : ordered.filter { !$0.isHiddenMounted }
  }
}

/// A row of a `VirtualizedList` that measures its rows, as measured and built in one layout pass: `content` is laid out at
/// its index's turn, and `bindings`, `transparent` and `nestedLists` are what `buildLayoutNodes` collected for it.
private struct MeasuredRow {
  let content: LayoutNode
  let bindings: [(Node, LayoutNode)]
  let transparent: [Node]
  let nestedLists: [(Node, LayoutNode, VirtualListNodeSpec)]
}
