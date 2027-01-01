import SwiftOneUI
import SwiftOneUIComponents
import Testing

private func findAccessibilityNode(label: String, in root: AccessibilityNode) -> AccessibilityNode?
{
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

/// The node labeled `label` under `tree`, or the test ends saying that none is.
private func requireNode(_ label: String, tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    tree.flatMap { findAccessibilityNode(label: label, in: $0) },
    "no accessibility node is labeled \"\(label)\"")
}

private func hasNode(_ label: String, in tree: AccessibilityNode?) -> Bool {
  tree.flatMap { findAccessibilityNode(label: label, in: $0) } != nil
}

/// `rect` with each edge rounded to a millionth of a point.
///
/// `HStackLayout` hands out the space left by the fixed columns by subtracting the children's minimum widths one
/// after the other, and a fractional minimum leaves the last child's share that far short: 308 pt comes out as
/// 307.99999999999994. The sidebar, the content column and the dividers are whole numbers of points wide by
/// themselves, so they are compared exactly; the detail column takes what is left, so its bounds go through this
/// before they are compared.
private func withinRounding(_ rect: Rect) -> Rect {
  func toMillionth(_ value: Double) -> Double { (value * 1_000_000).rounded() / 1_000_000 }
  return Rect(
    x: toMillionth(rect.x),
    y: toMillionth(rect.y),
    width: toMillionth(rect.width),
    height: toMillionth(rect.height))
}

private func hairlines(in ops: [DrawOp], color: Color) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let fillColor) = op, fillColor == color, rect.width == 1 else {
      return nil
    }
    return rect
  }
}

private func fills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let fillColor) = op, fillColor == color else { return nil }
    return rect
  }
}

private func hasBlurShadow(_ ops: [DrawOp]) -> Bool {
  ops.contains { op in
    if case .blurShadow = op { return true }
    return false
  }
}

@MainActor
struct NavigationSplitViewTests {
  @Test func `two-column split view lays sidebar, divider and detail across the whole width`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } detail: {
        Text("Beta")
      })
    let ops = graph.render(surface: surface, in: Size(width: 800, height: 600))
    let tree = graph.accessibilityTree(for: surface)

    let sidebar = try requireNode("Sidebar", tree: tree)
    let divider = try requireNode("Sidebar divider", tree: tree)
    let detail = try requireNode("Detail", tree: tree)
    let alpha = try requireNode("Alpha", tree: tree)
    let beta = try requireNode("Beta", tree: tree)

    // The sidebar is 220 pt, its divider 6 pt, and the detail the remaining 574 pt of the 800 pt width.
    #expect(sidebar.info.bounds == Rect(x: 0, y: 0, width: 220, height: 600))
    #expect(divider.info.bounds == Rect(x: 220, y: 0, width: 6, height: 600))
    #expect(withinRounding(detail.info.bounds) == Rect(x: 226, y: 0, width: 574, height: 600))
    #expect(sidebar.info.bounds.maxX == divider.info.bounds.x)
    #expect(divider.info.bounds.maxX == detail.info.bounds.x)
    #expect(withinRounding(detail.info.bounds).maxX == 800)

    // Each column's content sits at the top-leading corner of its column.
    #expect(alpha.info.bounds.x == 0)
    #expect(alpha.info.bounds.y == 0)
    #expect(beta.info.bounds.x == 226)
    #expect(beta.info.bounds.y == 0)

    // A two-column split view has no content column.
    #expect(!hasNode("Content", in: tree))
    #expect(!hasNode("Content divider", in: tree))

    // One 1 pt hairline of the separator color runs down the middle of the divider.
    let theme = SequoiaTheme.light
    #expect(
      hairlines(in: ops, color: theme.colors.separator) == [
        Rect(x: 223, y: 0, width: 1, height: 600)
      ])

    // The detail column is drawn on controlBackground, over exactly its own bounds.
    #expect(fills(of: theme.colors.controlBackground, in: ops) == [detail.info.bounds])
  }

  @Test
  func
    `three-column split view lays sidebar, divider, content, divider and detail across the whole width`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } content: {
        Text("Gamma")
      } detail: {
        Text("Beta")
      })
    let ops = graph.render(surface: surface, in: Size(width: 800, height: 600))
    let tree = graph.accessibilityTree(for: surface)

    let sidebar = try requireNode("Sidebar", tree: tree)
    let sidebarDivider = try requireNode("Sidebar divider", tree: tree)
    let content = try requireNode("Content", tree: tree)
    let contentDivider = try requireNode("Content divider", tree: tree)
    let detail = try requireNode("Detail", tree: tree)
    let gamma = try requireNode("Gamma", tree: tree)

    // The sidebar is 220 pt, the content column 260 pt, each divider 6 pt, and the detail the remaining 308 pt.
    #expect(sidebar.info.bounds == Rect(x: 0, y: 0, width: 220, height: 600))
    #expect(sidebarDivider.info.bounds == Rect(x: 220, y: 0, width: 6, height: 600))
    #expect(content.info.bounds == Rect(x: 226, y: 0, width: 260, height: 600))
    #expect(contentDivider.info.bounds == Rect(x: 486, y: 0, width: 6, height: 600))
    #expect(withinRounding(detail.info.bounds) == Rect(x: 492, y: 0, width: 308, height: 600))
    #expect(sidebar.info.bounds.maxX == sidebarDivider.info.bounds.x)
    #expect(sidebarDivider.info.bounds.maxX == content.info.bounds.x)
    #expect(content.info.bounds.maxX == contentDivider.info.bounds.x)
    #expect(contentDivider.info.bounds.maxX == detail.info.bounds.x)
    #expect(withinRounding(detail.info.bounds).maxX == 800)
    #expect(gamma.info.bounds.x == 226)

    let theme = SequoiaTheme.light
    #expect(
      hairlines(in: ops, color: theme.colors.separator)
        == [Rect(x: 223, y: 0, width: 1, height: 600), Rect(x: 489, y: 0, width: 1, height: 600)])

    // The content column is drawn on windowBackground and the detail on controlBackground, each over exactly its
    // own bounds.
    #expect(fills(of: theme.colors.windowBackground, in: ops) == [content.info.bounds])
    #expect(fills(of: theme.colors.controlBackground, in: ops) == [detail.info.bounds])
  }

  @Test func `column visibility hides and shows columns through all, doubleColumn and detailOnly`()
    throws
  {
    var visibility: NavigationSplitViewVisibility = .all
    let binding = Binding<NavigationSplitViewVisibility>(
      get: { visibility }, set: { visibility = $0 })
    let graph = ViewGraph()
    let size = Size(width: 800, height: 600)

    func threeColumns() -> some View {
      NavigationSplitView(columnVisibility: binding) {
        Text("Alpha")
      } content: {
        Text("Gamma")
      } detail: {
        Text("Beta")
      }
    }
    let three = graph.addSurface(threeColumns())
    _ = graph.render(surface: three, in: size)

    // .all shows every column.
    let allTree = graph.accessibilityTree(for: three)
    #expect(hasNode("Sidebar", in: allTree))
    #expect(hasNode("Content", in: allTree))
    #expect(
      withinRounding(try requireNode("Detail", tree: allTree).info.bounds)
        == Rect(x: 492, y: 0, width: 308, height: 600))

    // .doubleColumn drops the sidebar: the content column leads and the detail widens.
    visibility = .doubleColumn
    graph.updateSurface(three, with: threeColumns())
    _ = graph.render(surface: three, in: size)
    let doubleTree = graph.accessibilityTree(for: three)
    #expect(!hasNode("Sidebar", in: doubleTree))
    #expect(!hasNode("Sidebar divider", in: doubleTree))
    #expect(
      try requireNode("Content", tree: doubleTree).info.bounds
        == Rect(x: 0, y: 0, width: 260, height: 600))
    #expect(
      try requireNode("Content divider", tree: doubleTree).info.bounds
        == Rect(x: 260, y: 0, width: 6, height: 600))
    #expect(
      withinRounding(try requireNode("Detail", tree: doubleTree).info.bounds)
        == Rect(x: 266, y: 0, width: 534, height: 600))

    // .detailOnly leaves the detail over the whole width, with no divider.
    visibility = .detailOnly
    graph.updateSurface(three, with: threeColumns())
    _ = graph.render(surface: three, in: size)
    let detailOnlyTree = graph.accessibilityTree(for: three)
    #expect(!hasNode("Sidebar", in: detailOnlyTree))
    #expect(!hasNode("Content", in: detailOnlyTree))
    #expect(!hasNode("Content divider", in: detailOnlyTree))
    #expect(
      try requireNode("Detail", tree: detailOnlyTree).info.bounds
        == Rect(x: 0, y: 0, width: 800, height: 600))
    #expect(
      hairlines(in: graph.drawOps(for: three), color: SequoiaTheme.light.colors.separator).isEmpty)

    // Back to .all restores the first layout.
    visibility = .all
    graph.updateSurface(three, with: threeColumns())
    _ = graph.render(surface: three, in: size)
    let restoredTree = graph.accessibilityTree(for: three)
    #expect(
      try requireNode("Sidebar", tree: restoredTree).info.bounds
        == Rect(x: 0, y: 0, width: 220, height: 600))
    #expect(
      withinRounding(try requireNode("Detail", tree: restoredTree).info.bounds)
        == Rect(x: 492, y: 0, width: 308, height: 600))

    // A two-column split view: .doubleColumn is its whole layout and .detailOnly the detail alone.
    func twoColumns() -> some View {
      NavigationSplitView(columnVisibility: binding) {
        Text("Alpha")
      } detail: {
        Text("Beta")
      }
    }
    visibility = .doubleColumn
    let two = graph.addSurface(twoColumns())
    _ = graph.render(surface: two, in: size)
    let twoTree = graph.accessibilityTree(for: two)
    #expect(
      try requireNode("Sidebar", tree: twoTree).info.bounds
        == Rect(x: 0, y: 0, width: 220, height: 600))
    #expect(
      withinRounding(try requireNode("Detail", tree: twoTree).info.bounds)
        == Rect(x: 226, y: 0, width: 574, height: 600))

    visibility = .detailOnly
    graph.updateSurface(two, with: twoColumns())
    _ = graph.render(surface: two, in: size)
    let twoDetailTree = graph.accessibilityTree(for: two)
    #expect(!hasNode("Sidebar", in: twoDetailTree))
    #expect(
      try requireNode("Detail", tree: twoDetailTree).info.bounds
        == Rect(x: 0, y: 0, width: 800, height: 600))

    // No binding is .automatic, which shows every column.
    let automatic = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } detail: {
        Text("Beta")
      })
    _ = graph.render(surface: automatic, in: size)
    let automaticTree = graph.accessibilityTree(for: automatic)
    #expect(
      try requireNode("Sidebar", tree: automaticTree).info.bounds
        == Rect(x: 0, y: 0, width: 220, height: 600))
    #expect(
      withinRounding(try requireNode("Detail", tree: automaticTree).info.bounds)
        == Rect(x: 226, y: 0, width: 574, height: 600))
  }

  @Test func `dragging the sidebar divider resizes the sidebar and clamps at min and max`() throws {
    let graph = ViewGraph()
    let size = Size(width: 800, height: 600)
    let surface = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } detail: {
        Text("Beta")
      })
    _ = graph.render(surface: surface, in: size)
    let divider = try requireNode("Sidebar divider", tree: graph.accessibilityTree(for: surface))
    #expect(divider.info.bounds == Rect(x: 220, y: 0, width: 6, height: 600))
    #expect(divider.info.value == "220")

    func sidebarWidth() throws -> Double {
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: surface)).info.bounds.width
    }
    func dividerValue() throws -> String? {
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Sidebar divider", in: $0) }?.info.value
    }
    func drag(_ events: [PointerEvent]) throws {
      for event in events {
        _ = graph.sendPointerEvent(surface: surface, event)
      }
      _ = graph.render(surface: surface, in: size)
    }

    // Press on the hairline, drag 100 pt right: the sidebar grows by 100 and the divider moves with it.
    let press = Point(x: 223, y: 300)
    try drag([
      .down(button: .primary, position: press, timestamp: 0),
      .move(position: Point(x: 323, y: 300), timestamp: 0.1),
    ])
    #expect(try sidebarWidth() == 320)
    #expect(try dividerValue() == "320")
    let draggedTree = graph.accessibilityTree(for: surface)
    #expect(
      try requireNode("Sidebar divider", tree: draggedTree).info.bounds
        == Rect(x: 320, y: 0, width: 6, height: 600))
    #expect(
      withinRounding(try requireNode("Detail", tree: draggedTree).info.bounds)
        == Rect(x: 326, y: 0, width: 474, height: 600))

    // The drag is absolute: the pointer back on the press point restores the width at the press, 220.
    try drag([.move(position: press, timestamp: 0.2)])
    #expect(try sidebarWidth() == 220)

    // Moving in whole points: a quarter point does not move the column, three quarters move it by one.
    try drag([.move(position: Point(x: 223.25, y: 300), timestamp: 0.3)])
    #expect(try sidebarWidth() == 220)
    try drag([.move(position: Point(x: 223.75, y: 300), timestamp: 0.4)])
    #expect(try sidebarWidth() == 221)

    // Far right, outside the divider and the window, stops at the Sequoia default max of 360.
    try drag([.move(position: Point(x: 5_000, y: 300), timestamp: 0.5)])
    #expect(try sidebarWidth() == 360)
    #expect(try dividerValue() == "360")
    // Far left stops at the default min of 160.
    try drag([.move(position: Point(x: -5_000, y: 300), timestamp: 0.6)])
    #expect(try sidebarWidth() == 160)

    // Releasing ends the drag and keeps the width; a move afterwards resizes nothing.
    try drag([.up(button: .primary, position: Point(x: 800, y: 300), timestamp: 0.7)])
    #expect(try sidebarWidth() == 160)
    try drag([.move(position: Point(x: 700, y: 300), timestamp: 0.8)])
    #expect(try sidebarWidth() == 160)

    // The secondary button does not drag.
    let secondaryPress = Point(x: 163, y: 300)
    try drag([
      .down(button: .secondary, position: secondaryPress, timestamp: 0.9),
      .move(position: Point(x: 463, y: 300), timestamp: 1.0),
      .up(button: .secondary, position: Point(x: 463, y: 300), timestamp: 1.1),
    ])
    #expect(try sidebarWidth() == 160)

    // A cancelled drag ends where it was last dragged and moves no further.
    try drag([
      .down(button: .primary, position: secondaryPress, timestamp: 1.2),
      .move(position: Point(x: 263, y: 300), timestamp: 1.3),
      .cancel,
    ])
    #expect(try sidebarWidth() == 260)
    try drag([.move(position: Point(x: 663, y: 300), timestamp: 1.4)])
    #expect(try sidebarWidth() == 260)
  }

  @Test
  func `dragging the content divider of a three-column split view resizes the content column`()
    throws
  {
    let graph = ViewGraph()
    let size = Size(width: 800, height: 600)
    let surface = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } content: {
        Text("Gamma")
      } detail: {
        Text("Beta")
      })
    _ = graph.render(surface: surface, in: size)
    let tree = graph.accessibilityTree(for: surface)
    #expect(
      try requireNode("Content divider", tree: tree).info.bounds
        == Rect(x: 486, y: 0, width: 6, height: 600))

    func drag(_ events: [PointerEvent]) throws {
      for event in events {
        _ = graph.sendPointerEvent(surface: surface, event)
      }
      _ = graph.render(surface: surface, in: size)
    }

    // The content divider resizes the content column alone: 100 pt left is the default min of 200.
    try drag([
      .down(button: .primary, position: Point(x: 489, y: 300), timestamp: 0),
      .move(position: Point(x: 389, y: 300), timestamp: 0.1),
    ])
    let narrowedTree = graph.accessibilityTree(for: surface)
    #expect(
      try requireNode("Content", tree: narrowedTree).info.bounds
        == Rect(x: 226, y: 0, width: 200, height: 600))
    #expect(
      try requireNode("Sidebar", tree: narrowedTree).info.bounds
        == Rect(x: 0, y: 0, width: 220, height: 600))
    #expect(
      withinRounding(try requireNode("Detail", tree: narrowedTree).info.bounds)
        == Rect(x: 432, y: 0, width: 368, height: 600))
    #expect(try requireNode("Content divider", tree: narrowedTree).info.value == "200")

    // 300 pt right of the press is past the default max of 440, which holds after the release.
    try drag([
      .move(position: Point(x: 789, y: 300), timestamp: 0.2),
      .up(button: .primary, position: Point(x: 789, y: 300), timestamp: 0.3),
    ])
    let widenedTree = graph.accessibilityTree(for: surface)
    #expect(try requireNode("Content", tree: widenedTree).info.bounds.width == 440)
    #expect(try requireNode("Content divider", tree: widenedTree).info.value == "440")
  }

  @Test
  func `column width comes from the initializer, the environment modifier, or the Sequoia default`()
    throws
  {
    let graph = ViewGraph()
    let size = Size(width: 900, height: 600)

    // A sidebarWidth from the initializer is ideal wide, and its min and max hold a drag.
    let initial = graph.addSurface(
      NavigationSplitView(
        sidebarWidth: NavigationSplitViewColumnWidth(min: 100, ideal: 150, max: 200)
      ) {
        Text("Alpha")
      } detail: {
        Text("Beta")
      })
    _ = graph.render(surface: initial, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: initial)).info.bounds.width
        == 150)
    _ = graph.sendPointerEvent(
      surface: initial, .down(button: .primary, position: Point(x: 153, y: 300), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: initial, .move(position: Point(x: 900, y: 300), timestamp: 0.1))
    _ = graph.render(surface: initial, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: initial)).info.bounds.width
        == 200)
    _ = graph.sendPointerEvent(
      surface: initial, .move(position: Point(x: -900, y: 300), timestamp: 0.2))
    _ = graph.render(surface: initial, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: initial)).info.bounds.width
        == 100)

    // A fixed width from the environment modifier is 300 pt and does not move.
    let fixed = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } detail: {
        Text("Beta")
      }
      .navigationSplitViewColumnWidth(300))
    _ = graph.render(surface: fixed, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: fixed)).info.bounds
        == Rect(x: 0, y: 0, width: 300, height: 600))
    _ = graph.sendPointerEvent(
      surface: fixed, .down(button: .primary, position: Point(x: 303, y: 300), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: fixed, .move(position: Point(x: 603, y: 300), timestamp: 0.1))
    _ = graph.render(surface: fixed, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: fixed)).info.bounds.width == 300
    )

    // A range from the environment modifier starts at its ideal, for the sidebar and for the content column.
    let ranged = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } content: {
        Text("Gamma")
      } detail: {
        Text("Beta")
      }
      .navigationSplitViewColumnWidth(min: 120, ideal: 180, max: 240)
      .navigationSplitViewContentColumnWidth(min: 220, ideal: 280, max: 340))
    _ = graph.render(surface: ranged, in: size)
    let rangedTree = graph.accessibilityTree(for: ranged)
    #expect(try requireNode("Sidebar", tree: rangedTree).info.bounds.width == 180)
    #expect(
      try requireNode("Content", tree: rangedTree).info.bounds
        == Rect(x: 186, y: 0, width: 280, height: 600))

    // The environment modifier on an ancestor reaches the split views below it.
    let inherited = graph.addSurface(
      Group {
        NavigationSplitView {
          Text("Alpha")
        } detail: {
          Text("Beta")
        }
      }
      .navigationSplitViewColumnWidth(250))
    _ = graph.render(surface: inherited, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: inherited)).info.bounds.width
        == 250)

    // The initializer's width wins over the environment's.
    let both = graph.addSurface(
      NavigationSplitView(sidebarWidth: NavigationSplitViewColumnWidth(ideal: 140)) {
        Text("Alpha")
      } detail: {
        Text("Beta")
      }
      .navigationSplitViewColumnWidth(300))
    _ = graph.render(surface: both, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: both)).info.bounds.width == 140)

    // An ideal outside the range is held to it.
    let beyond = graph.addSurface(
      NavigationSplitView(
        sidebarWidth: NavigationSplitViewColumnWidth(min: 200, ideal: 150, max: 300)
      ) {
        Text("Alpha")
      } detail: {
        Text("Beta")
      })
    _ = graph.render(surface: beyond, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: beyond)).info.bounds.width
        == 200)
  }

  @Test func `light and dark themes draw their own separator, column and sidebar material colors`()
    throws
  {
    let graph = ViewGraph()
    let size = Size(width: 800, height: 600)
    func splitView(_ theme: SequoiaTheme) -> some View {
      NavigationSplitView {
        Text("Alpha")
      } content: {
        Text("Gamma")
      } detail: {
        Text("Beta")
      }
      .sequoiaTheme(theme)
    }
    let light = graph.addSurface(splitView(.light))
    let dark = graph.addSurface(splitView(.dark))
    let lightOps = graph.render(surface: light, in: size)
    let darkOps = graph.render(surface: dark, in: size)

    // Each theme draws its separator hairlines at the dividers, its column backgrounds over the columns, and the
    // sidebar on its own .sidebar material.
    let hairlineRects = [
      Rect(x: 223, y: 0, width: 1, height: 600), Rect(x: 489, y: 0, width: 1, height: 600),
    ]
    for (surface, ops, theme) in [
      (light, lightOps, SequoiaTheme.light), (dark, darkOps, SequoiaTheme.dark),
    ] {
      let tree = graph.accessibilityTree(for: surface)
      let sidebarRect = try requireNode("Sidebar", tree: tree).info.bounds
      let contentRect = try requireNode("Content", tree: tree).info.bounds
      let detailRect = try requireNode("Detail", tree: tree).info.bounds
      #expect(hairlines(in: ops, color: theme.colors.separator) == hairlineRects)
      #expect(fills(of: theme.colors.windowBackground, in: ops) == [contentRect])
      #expect(fills(of: theme.colors.controlBackground, in: ops) == [detailRect])
      let material = SequoiaMaterialSurface().style(for: .sidebar, theme: theme)
      let sidebarBlur = ops.first { op in
        guard case .backdropBlur(let rect, let radius, let sigma, let tint) = op else {
          return false
        }
        return rect == sidebarRect && radius == 0 && sigma == material.sigma
          && tint == material.tint
      }
      try #require(
        sidebarBlur != nil,
        "no .sidebar material is drawn over the sidebar in \(theme.colorScheme)")
      #expect(!hasBlurShadow(ops))
    }

    // The two themes differ in the same number of commands.
    #expect(lightOps.snapshot != darkOps.snapshot)
    #expect(lightOps.count == darkOps.count)
  }

  @Test
  func
    `accessibility tree names the columns and their dividers with their roles, bounds and values`()
    throws
  {
    let graph = ViewGraph()
    let size = Size(width: 800, height: 600)
    let surface = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } content: {
        Text("Gamma")
      } detail: {
        Text("Beta")
      })
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // The columns are groups, named for what they hold, each with its content below it.
    let sidebar = try requireNode("Sidebar", tree: tree)
    let content = try requireNode("Content", tree: tree)
    let detail = try requireNode("Detail", tree: tree)
    #expect(sidebar.info.role == .group)
    #expect(content.info.role == .group)
    #expect(detail.info.role == .group)
    #expect(hasNode("Alpha", in: sidebar))
    #expect(!hasNode("Gamma", in: sidebar))
    #expect(hasNode("Gamma", in: content))
    #expect(hasNode("Beta", in: detail))
    #expect(hasNode("Sidebar divider", in: tree))
    #expect(!hasNode("Sidebar divider", in: sidebar))

    // Each divider is a group that sets a value: the width in points of the column on its left.
    for (label, width, bounds) in [
      ("Sidebar divider", "220", Rect(x: 220, y: 0, width: 6, height: 600)),
      ("Content divider", "260", Rect(x: 486, y: 0, width: 6, height: 600)),
    ] {
      let divider = try requireNode(label, tree: tree)
      #expect(divider.info.role == .group)
      #expect(divider.info.value == width)
      #expect(divider.info.bounds == bounds)
      #expect(divider.info.actions == [.setValue])
      #expect(divider.children.isEmpty)
    }

    // A disabled split view's divider offers no action and does not drag.
    let disabled = graph.addSurface(
      NavigationSplitView {
        Text("Alpha")
      } detail: {
        Text("Beta")
      }
      .disabled(true))
    _ = graph.render(surface: disabled, in: size)
    let disabledDivider = try requireNode(
      "Sidebar divider", tree: graph.accessibilityTree(for: disabled))
    #expect(disabledDivider.info.actions.isEmpty)
    _ = graph.sendPointerEvent(
      surface: disabled, .down(button: .primary, position: Point(x: 223, y: 300), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: disabled, .move(position: Point(x: 423, y: 300), timestamp: 0.1))
    _ = graph.render(surface: disabled, in: size)
    #expect(
      try requireNode("Sidebar", tree: graph.accessibilityTree(for: disabled)).info.bounds.width
        == 220)
  }

  @Test func `column width clamp holds to min and max, with nil bounds open`() {
    let ranged = NavigationSplitViewColumnWidth(min: 100, ideal: 150, max: 200)
    #expect(ranged.clamp(150) == 150)
    #expect(ranged.clamp(50) == 100)
    #expect(ranged.clamp(500) == 200)
    #expect(ranged.clamp(100) == 100)
    #expect(ranged.clamp(200) == 200)

    let open = NavigationSplitViewColumnWidth(ideal: 30)
    #expect(open.clamp(-5) == 0)
    #expect(open.clamp(1_000_000) == 1_000_000)

    let fixed = NavigationSplitViewColumnWidth(min: 75, ideal: 75, max: 75)
    #expect(fixed.clamp(10) == 75)
    #expect(fixed.clamp(1_000) == 75)

    // The Sequoia defaults are the widths the split view lays its columns out with when nothing else says.
    #expect(NavigationSplitViewColumnWidth.sidebarDefault.ideal == 220)
    #expect(NavigationSplitViewColumnWidth.contentDefault.ideal == 260)
  }

  @Test func `a column width whose min is above its max is refused`() async throws {
    // The process stops instead of clamping to a width outside the range asked for.
    let result = await #expect(processExitsWith: .failure) {
      _ = NavigationSplitViewColumnWidth(min: 300, ideal: 320, max: 200).clamp(310)
    }
    try #require(result != nil)
  }
}
