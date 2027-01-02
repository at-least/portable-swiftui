import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

// MARK: - Helpers

private func findNode(_ label: String, in root: AccessibilityNode?) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label, in: child) { return found }
  }
  return nil
}

private func findNode(
  role: AccessibilityRole, value: String? = nil, in root: AccessibilityNode?
) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.role == role, root.info.value == value { return root }
  for child in root.children {
    if let found = findNode(role: role, value: value, in: child) { return found }
  }
  return nil
}

private func hasNode(_ label: String, in tree: AccessibilityNode?) -> Bool {
  tree.flatMap { findNode(label, in: $0) } != nil
}

private func allLabels(_ node: AccessibilityNode) -> [String] {
  [node.info.label] + node.children.flatMap(allLabels)
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

@MainActor
private func click(
  _ graph: ViewGraph, surface: SurfaceID, button: PointerButton = .primary, at point: Point,
  timestamp: Double = 0
) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: button, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: button, position: point, timestamp: timestamp + 0.1))
}

private func textColors(in ops: [DrawOp]) -> [String: Color] {
  var colors: [String: Color] = [:]
  for op in ops {
    guard case .text(let string, let style, _, _) = op else { continue }
    colors[string] = style.color
  }
  return colors
}

/// Where the `.text` op drawing `string` is placed, or `nil` where none does.
@MainActor
private func textPoint(_ string: String, in ops: [DrawOp]) -> Point? {
  for op in ops {
    if case .text(string, _, let point, _) = op { return point }
  }
  return nil
}

/// Where a row whose top is `top` and which is `height` tall puts the title `title` in `style` so that the middle of
/// its capital letters is the middle of the row, by what `measurer` measures of it: the title's top
/// `(height + capHeight) / 2 - firstBaseline` below the row's top, as `SequoiaButtonRenderer` places a button's.
@MainActor
private func centeredTitleY(
  _ title: String, style: TextStyle, top: Double, height: Double, measurer: any TextMeasurer
) -> Double {
  let metrics = measurer.measureMetrics(title, style: style, proposedWidth: nil)
  return top + (height + metrics.capHeight) / 2 - metrics.firstBaseline
}

private func squircleFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillSquircle(let rect, _, let fill) = op, fill == color else { return nil }
    return rect
  }
}

/// The highlight of the item in `bounds`: inset 4 pt on either side, as tall as the row.
private func highlightRect(of bounds: Rect) -> Rect {
  Rect(x: bounds.x + 4, y: bounds.y, width: bounds.width - 8, height: bounds.height)
}

@MainActor
private func themed(_ theme: SequoiaTheme) -> EnvironmentValues {
  var environment = EnvironmentValues()
  environment.sequoiaTheme = theme
  return environment
}

/// What the menus of the tests run, counted per item.
@Observable
@MainActor
private final class MenuLog {
  var duplicates = 0
  var locked = 0
  var deletes = 0
  var copies = 0
  var pastes = 0
  var cuts = 0
  var opens = 0
  var taps = 0
  var hasSelection = true
  var extended = true
  var picked: [String] = []
}

/// `Menu("Actions")` with an item, and while `log.extended` a separator, a disabled item and a destructive one.
@MainActor
private struct ActionsMenu: View {
  var log: MenuLog

  var body: some View {
    Menu("Actions") {
      Button("Duplicate") { log.duplicates += 1 }
      if log.extended {
        Divider()
        Button("Locked") { log.locked += 1 }.disabled(true)
        Button("Delete", role: .destructive) { log.deletes += 1 }
      }
    }
  }
}

/// `Menu("Edit")` whose content spells its entries every way a menu reads: bare, in a Group, under an if, and a Text.
@MainActor
private func editedMenu(_ log: MenuLog) -> some View {
  Menu("Edit") {
    Button("Cut") { log.cuts += 1 }
    Group {
      Button("Copy") { log.copies += 1 }
      if log.hasSelection {
        Button("Paste") { log.pastes += 1 }.disabled(true)
      }
    }
    Text("Nothing to undo")
  }
}

/// `Text("Target")` of `size` with a context menu of two items.
@MainActor
private struct TargetWithContext: View {
  var log: MenuLog
  var size = Size(width: 200, height: 100)

  var body: some View {
    Text("Target")
      .frame(width: size.width, height: size.height)
      .contextMenu {
        Button("Copy") { log.copies += 1 }
        Button("Paste") { log.pastes += 1 }
      }
  }
}

private let surfaceSize = Size(width: 240, height: 200)

/// Opens the actions menu with the keyboard and lays the surface out: `Tab` focuses the button and Space opens the
/// menu with its first item highlighted. Throws where the menu did not open.
@MainActor
private func openActionsMenuByKeyboard(_ graph: ViewGraph, surface: SurfaceID) throws {
  let focused = graph.sendKey(surface: surface, .tab)
  try #require(focused, "Tab focuses the menu's button")
  let opened = graph.sendKey(surface: surface, .space)
  try #require(opened, "Space on the button opens the menu")
  _ = graph.render(surface: surface, in: surfaceSize)
  let tree = graph.accessibilityTree(for: surface)
  try #require(hasNode("Popover", in: tree), "the menu is presented")
}

// MARK: - Tests

@MainActor
struct MenuTests {
  @Test
  func `Menu opens on a click, on Space and on Return, and closes on a press outside or on Escape`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)

    // Closed: a button named for its title, collapsed, with nothing presented.
    let closed = try #require(graph.accessibilityTree(for: surface))
    let trigger = try #require(findNode("Actions", in: closed))
    #expect(trigger.info.role == .button)
    #expect(trigger.info.value == "collapsed")
    #expect(trigger.info.actions == [.press, .focus])
    #expect(allLabels(closed) == ["", "Actions"])
    let triggerCenter = center(of: trigger.info.bounds)

    // A click opens it: the button is expanded and the entries are grouped under the popover's container.
    click(graph, surface: surface, at: triggerCenter, timestamp: 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    var tree = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode("Actions", in: tree)?.info.value == "expanded")
    #expect(
      allLabels(tree) == [
        "", "Actions", "Popover", "popover", "Duplicate", "Separator", "Locked", "Delete",
      ])

    // A press outside the menu, on the button itself, closes it and reaches nothing.
    click(graph, surface: surface, at: triggerCenter, timestamp: 1)
    _ = graph.render(surface: surface, in: surfaceSize)
    tree = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode("Actions", in: tree)?.info.value == "collapsed")
    #expect(allLabels(tree) == ["", "Actions"])

    // Space on the focused button opens it and Escape closes it. Opening the menu moves the focus ring to its rows
    // alone, as any presentation does, so the button is focused again by Tab before Return opens it.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(
      findNode("Actions", in: graph.accessibilityTree(for: surface))?.info.value == "expanded")
    #expect(graph.sendKey(surface: surface, .escape))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(
      findNode("Actions", in: graph.accessibilityTree(for: surface))?.info.value == "collapsed")
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(
      findNode("Actions", in: graph.accessibilityTree(for: surface))?.info.value == "expanded")
    #expect(graph.sendKey(surface: surface, .escape))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(allLabels(try #require(graph.accessibilityTree(for: surface))) == ["", "Actions"])
    #expect(log.duplicates == 0)
    #expect(log.locked == 0)
    #expect(log.deletes == 0)
  }

  @Test
  func
    `picking an item runs its action and closes the menu, by a click and by Return or Space, and a disabled item does nothing`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    let triggerBounds = try #require(
      findNode("Actions", in: graph.accessibilityTree(for: surface))
    ).info.bounds
    let triggerCenter = center(of: triggerBounds)

    // A click on an item: the menu closes and the action runs once.
    click(graph, surface: surface, at: triggerCenter, timestamp: 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let delete = try #require(findNode("Delete", in: tree)).info.bounds
    click(graph, surface: surface, at: center(of: delete), timestamp: 1)
    #expect(log.deletes == 1)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // A click on a disabled item runs nothing and leaves the menu open.
    click(graph, surface: surface, at: triggerCenter, timestamp: 2)
    _ = graph.render(surface: surface, in: surfaceSize)
    let locked = try #require(
      findNode("Locked", in: graph.accessibilityTree(for: surface))
    ).info.bounds
    click(graph, surface: surface, at: center(of: locked), timestamp: 3)
    #expect(log.locked == 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    #expect(graph.sendKey(surface: surface, .escape))
    _ = graph.render(surface: surface, in: surfaceSize)

    // By the keyboard: the button opens the menu with its first item highlighted, Tab moves the focus into the menu,
    // Down moves the highlight to the destructive item past the separator and the disabled item, Return picks it.
    try openActionsMenuByKeyboard(graph, surface: surface)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.deletes == 2)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // Space picks the highlighted item too.
    try openActionsMenuByKeyboard(graph, surface: surface)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    #expect(log.duplicates == 1)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    #expect(log.locked == 0)
  }

  @Test
  func
    `Down and Up move the highlight over the items that can be picked alone, and so does the pointer`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    let accent = SequoiaTheme.light.colors.accent

    // Opened by the keyboard, the first item is highlighted: a squircle of the accent color over its row.
    try openActionsMenuByKeyboard(graph, surface: surface)
    var tree = try #require(graph.accessibilityTree(for: surface))
    let duplicate = try #require(findNode("Duplicate", in: tree)).info.bounds
    let delete = try #require(findNode("Delete", in: tree)).info.bounds
    var highlights = squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize))
    #expect(highlights == [highlightRect(of: duplicate)])

    // Down skips the separator and the disabled item to the last one; Down again wraps to the first, and Up wraps
    // back to the last.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down))
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(squircleFills(of: accent, in: ops) == [highlightRect(of: delete)])
    #expect(textColors(in: ops)["Delete"] == SequoiaTheme.light.colors.labelOnAccent)
    #expect(textColors(in: ops)["Duplicate"] == SequoiaTheme.light.colors.labelPrimary)
    #expect(graph.sendKey(surface: surface, .down))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: duplicate)
      ])
    #expect(graph.sendKey(surface: surface, .up))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: delete)
      ])
    #expect(graph.sendKey(surface: surface, .up))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: duplicate)
      ])

    // Escape with an item highlighted closes the menu and runs nothing.
    #expect(graph.sendKey(surface: surface, .escape))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    #expect(log.duplicates == 0)
    #expect(log.locked == 0)
    #expect(log.deletes == 0)

    // Opened by a click, nothing is highlighted until the pointer moves over an item; the highlight stays on the last
    // item the pointer left, and a press outside closes the menu without running anything.
    tree = try #require(graph.accessibilityTree(for: surface))
    let triggerCenter = center(of: try #require(findNode("Actions", in: tree)).info.bounds)
    click(graph, surface: surface, at: triggerCenter, timestamp: 0)
    highlights = squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize))
    #expect(highlights.isEmpty)
    tree = try #require(graph.accessibilityTree(for: surface))
    let deleteAfterClick = try #require(findNode("Delete", in: tree)).info.bounds
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: deleteAfterClick), timestamp: 0.2))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: deleteAfterClick)
      ])
    _ = graph.sendPointerEvent(surface: surface, .move(position: triggerCenter, timestamp: 0.3))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: deleteAfterClick)
      ])
    click(graph, surface: surface, at: triggerCenter, timestamp: 0.4)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    #expect(log.duplicates == 0)
    #expect(log.locked == 0)
    #expect(log.deletes == 0)

    // With nothing highlighted, the arrows start from the row with the focus, the first one: Up wraps to the last
    // item that can be picked, and Down from there wraps back to the first.
    try openActionsMenuByKeyboard(graph, surface: surface)
    click(graph, surface: surface, at: triggerCenter, timestamp: 0.5)
    _ = graph.render(surface: surface, in: surfaceSize)
    click(graph, surface: surface, at: triggerCenter, timestamp: 0.6)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(squircleFills(of: accent, in: graph.drawOps(for: surface)).isEmpty)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .up))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: deleteAfterClick)
      ])
    #expect(graph.sendKey(surface: surface, .down))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize)) == [
        highlightRect(of: duplicate)
      ])
  }

  @Test
  func
    `contextMenu opens on a secondary press, below it and centered on it, moved inside the surface, and runs its items`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let size = Size(width: 260, height: 200)
    let surface = graph.addSurface(TargetWithContext(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: size)
    // The target is centered on the surface, 200 x 100 over 30...230 and 50...150, and adds no node of its own; a
    // primary press on it opens nothing.
    let closed = try #require(graph.accessibilityTree(for: surface))
    let target = try #require(findNode("Target", in: closed)).info.bounds
    #expect(allLabels(closed) == ["", "Target"])
    #expect(center(of: target) == Point(x: 130, y: 100))
    click(graph, surface: surface, at: Point(x: 60, y: 60), timestamp: 0)
    _ = graph.render(surface: surface, in: size)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // A secondary press opens the menu 6 pt below the press, centered on it: "Paste" is 39 pt wide at the default
    // measurer, so the menu is 39 + 28 pt wide, and two rows and the padding make it 52 pt tall.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: Point(x: 60, y: 60), timestamp: 0.5))
    _ = graph.render(surface: surface, in: size)
    var tree = try #require(graph.accessibilityTree(for: surface))
    let popover = try #require(findNode("Popover", in: tree))
    #expect(popover.info.bounds == Rect(x: 60 - 33.5, y: 66, width: 67, height: 52))
    #expect(popover.children.map(\.info.label) == ["popover", "Copy", "Paste"])
    #expect(popover.children.map(\.info.actions) == [[], [.press, .focus], [.press, .focus]])
    #expect(graph.sendKey(surface: surface, .escape))
    _ = graph.render(surface: surface, in: size)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // Its items are MenuList's: a click on one runs it and closes the menu.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: Point(x: 200, y: 100), timestamp: 1))
    _ = graph.render(surface: surface, in: size)
    tree = try #require(graph.accessibilityTree(for: surface))
    let paste = try #require(findNode("Paste", in: tree)).info.bounds
    click(graph, surface: surface, at: center(of: paste), timestamp: 2)
    #expect(log.pastes == 1)
    _ = graph.render(surface: surface, in: size)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // And its keys are too: Tab moves the focus into it, Down to the next item, Return picks it.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: Point(x: 60, y: 60), timestamp: 2.5))
    _ = graph.render(surface: surface, in: size)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.pastes == 2)
    _ = graph.render(surface: surface, in: size)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    #expect(log.copies == 0)
  }

  @Test
  func
    `contextMenu is moved inside the surface at its edges and opens above the press where it would leave it below`()
    throws
  {
    let log = MenuLog()
    let size = Size(width: 260, height: 200)
    // A 60 x 100 target in a corner of the surface; the menu is 67 pt wide and 52 pt tall, as the test above finds.
    @MainActor
    func mount(_ alignment: Alignment) -> (ViewGraph, SurfaceID) {
      let graph = ViewGraph()
      let surface = graph.addSurface(
        TargetWithContext(log: log, size: Size(width: 60, height: 100))
          .frame(width: size.width, height: size.height, alignment: alignment),
        environment: themed(.light))
      _ = graph.render(surface: surface, in: size)
      return (graph, surface)
    }
    func open(_ graph: ViewGraph, surface: SurfaceID, at point: Point) throws -> Rect {
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: .secondary, position: point, timestamp: 0))
      _ = graph.render(surface: surface, in: size)
      return try #require(findNode("Popover", in: graph.accessibilityTree(for: surface))).info
        .bounds
    }

    // At the top trailing corner, pressed at 230: centered on the press it would leave the surface on the right, so
    // it is moved 8 pt inside that edge, still 6 pt below the press.
    let (trailingGraph, trailingSurface) = mount(.topTrailing)
    let trailing = try open(trailingGraph, surface: trailingSurface, at: Point(x: 230, y: 50))
    #expect(trailing == Rect(x: 185, y: 56, width: 67, height: 52))
    #expect(trailing.maxX == size.width - PresentationMetrics.surfaceInset)

    // At the bottom leading corner, pressed at 30, 150: it would leave the surface below, so it opens above the press,
    // ending 6 pt over it, and moved 8 pt inside the left edge.
    let (leadingGraph, leadingSurface) = mount(.bottomLeading)
    let leading = try open(leadingGraph, surface: leadingSurface, at: Point(x: 30, y: 150))
    #expect(leading == Rect(x: 8, y: 92, width: 67, height: 52))
  }

  @Test
  func
    `the open menu draws the material with its shadow and hairline, the highlight and the separator, Light and Dark`()
    throws
  {
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = Comment("\(theme.colorScheme)")
      let graph = ViewGraph()
      let surface = graph.addSurface(ActionsMenu(log: MenuLog()), environment: themed(theme))
      _ = graph.render(surface: surface, in: surfaceSize)
      let trigger = try #require(
        findNode("Actions", in: graph.accessibilityTree(for: surface))
      ).info.bounds

      try openActionsMenuByKeyboard(graph, surface: surface)
      let tree = try #require(graph.accessibilityTree(for: surface))
      let popover = try #require(findNode("Popover", in: tree)).info.bounds
      let duplicate = try #require(findNode("Duplicate", in: tree)).info.bounds
      let separator = try #require(findNode("Separator", in: tree)).info.bounds
      let locked = try #require(findNode("Locked", in: tree)).info.bounds
      let delete = try #require(findNode("Delete", in: tree)).info.bounds
      let ops = graph.render(surface: surface, in: surfaceSize)

      // Below the button, 6 pt under it and centered on it; as wide as the widest title, "Duplicate" at 70.2 pt, and
      // the padding; the rows span the menu's width from its top padding, 22 pt an item and 1 pt a separator.
      #expect(popover.y == trigger.maxY + PresentationMetrics.popoverSpacing, scheme)
      #expect(popover.x + popover.width / 2 == trigger.x + trigger.width / 2, scheme)
      #expect(popover.width == 70.2 + 28, scheme)
      #expect(popover.height == 22 * 3 + 1 + 8, scheme)
      #expect(
        duplicate == Rect(x: popover.x, y: popover.y + 4, width: popover.width, height: 22), scheme)
      #expect(
        separator == Rect(x: popover.x, y: popover.y + 26, width: popover.width, height: 1), scheme)
      #expect(
        locked == Rect(x: popover.x, y: popover.y + 27, width: popover.width, height: 22), scheme)
      #expect(
        delete == Rect(x: popover.x, y: popover.y + 49, width: popover.width, height: 22), scheme)

      // The button is drawn pressed while its menu is open: its bezel, the whole of its bounds, in the
      // pressed fill of its appearance (SequoiaButtonVisualTests holds the colors).
      let pressedFill =
        theme.colorScheme == .light
        ? theme.colors.controlFillPressed
        : Color(red: 120 / 255.0, green: 120 / 255.0, blue: 120 / 255.0)
      let material = SequoiaMaterialSurface().style(for: .popover, theme: theme)
      #expect(
        squircleFills(of: pressedFill, in: ops) == [trigger],
        scheme)
      // The material of the popover role at the panel's corner radius: one shadow, the blur and the hairline.
      var shadows = 0
      for op in ops {
        if case .blurShadow = op { shadows += 1 }
      }
      #expect(shadows == 1, scheme)
      #expect(
        ops.contains(
          .blurShadow(
            popover, cornerRadius: theme.radii.panel, continuous: true,
            offset: material.shadowOffset,
            blurSigma: material.shadowBlurSigma, spread: material.shadowSpread,
            material.shadowColor)),
        scheme)
      #expect(
        ops.contains(
          .backdropBlur(
            popover, cornerRadius: theme.radii.panel, sigma: material.sigma, tint: material.tint)),
        scheme)
      #expect(
        ops.contains(
          .innerBorder(
            popover, cornerRadius: theme.radii.panel, continuous: true, width: material.borderWidth,
            stops: material.borderStops)),
        scheme)
      // The highlight over the first item, in the accent color, its title on it; the separator a 1 pt line of the
      // separator color 10 pt from each end of the menu; the other items in their colors.
      #expect(
        squircleFills(of: theme.colors.accent, in: ops) == [highlightRect(of: duplicate)], scheme)
      #expect(
        ops.contains(
          .fillSquircle(highlightRect(of: duplicate), cornerRadius: 5, theme.colors.accent)), scheme
      )
      let colors = textColors(in: ops)
      #expect(colors["Duplicate"] == theme.colors.labelOnAccent, scheme)
      #expect(colors["Locked"] == theme.colors.labelDisabled, scheme)
      #expect(colors["Delete"] == theme.colors.destructive, scheme)
      #expect(colors["Actions"] == theme.colors.labelPrimary, scheme)
      #expect(
        ops.contains(
          .fillRect(
            Rect(x: popover.x + 10, y: separator.y, width: popover.width - 20, height: 1),
            theme.colors.separator)),
        scheme)
    }

    // The two themes draw differently.
    func openOps(_ theme: SequoiaTheme) throws -> [DrawOp] {
      let graph = ViewGraph()
      let surface = graph.addSurface(ActionsMenu(log: MenuLog()), environment: themed(theme))
      _ = graph.render(surface: surface, in: surfaceSize)
      try openActionsMenuByKeyboard(graph, surface: surface)
      return graph.render(surface: surface, in: surfaceSize)
    }
    #expect(try openOps(.light).snapshot != openOps(.dark).snapshot)
  }

  @Test
  func
    `the button's title and each item's have their capitals centered in their row, by the graph's measurer`()
    throws
  {
    // A measurer whose lines are 26 pt tall at 13 pt, where the default's are 17: the button and each row put a
    // title's capitals in their middle by what the graph's measurer says of them, not by a line height of their own.
    let measurer = FixedWidthTextMeasurer(lineHeightFactor: 2)
    let theme = SequoiaTheme.light
    let metrics = theme.metrics(for: .regular)
    let style = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: theme.colors.labelPrimary)
    let graph = ViewGraph(textMeasurer: measurer)
    let surface = graph.addSurface(ActionsMenu(log: MenuLog()), environment: themed(theme))
    _ = graph.render(surface: surface, in: surfaceSize)
    let trigger = try #require(
      findNode("Actions", in: graph.accessibilityTree(for: surface))
    ).info.bounds
    try openActionsMenuByKeyboard(graph, surface: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let ops = graph.render(surface: surface, in: surfaceSize)

    #expect(
      textPoint("Actions", in: ops)?.y
        == centeredTitleY(
          "Actions", style: style, top: trigger.y, height: trigger.height, measurer: measurer))
    for title in ["Duplicate", "Locked", "Delete"] {
      let row = try #require(findNode(title, in: tree)).info.bounds
      #expect(
        textPoint(title, in: ops)?.y
          == centeredTitleY(
            title, style: style, top: row.y, height: row.height, measurer: measurer),
        "\(title)")
    }
    // What tells the measurer apart: by this one a title of a 22 pt row starts 2 pt above the row's top, its
    // capitals 9.458 pt high over a first baseline 17.729 pt down; by the default's it starts 2.5 pt below it.
    #expect(
      centeredTitleY(
        "Duplicate", style: style, top: 0, height: 22, measurer: FixedWidthTextMeasurer()
      ) == 2.5)
  }

  @Test
  func
    `accessibility names the button and its state, and each item with its disabled state, from every content spelling`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(editedMenu(log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // A Group, an if and a Text are read: the Text is a disabled item, and the if by its condition.
    try openActionsMenuByKeyboard(graph, surface: surface)
    var tree = try #require(graph.accessibilityTree(for: surface))
    var popover = try #require(findNode("Popover", in: tree))
    #expect(popover.info.role == .group)
    #expect(
      popover.children.map(\.info.label)
        == ["popover", "Cut", "Copy", "Paste", "Nothing to undo"])
    #expect(popover.children.map(\.info.role) == [.group, .button, .button, .button, .button])
    #expect(
      popover.children.map(\.info.actions) == [[], [.press, .focus], [.press, .focus], [], []])
    #expect(popover.children[3].info.bounds.height == popover.children[1].info.bounds.height)
    #expect(popover.children[4].info.bounds.height == popover.children[1].info.bounds.height)
    #expect(findNode("Edit", in: tree)?.info.value == "expanded")

    // Return picks the highlighted first item; Down moves to the second, which Return picks; and Down twice from the
    // first wraps back to it, past the disabled item and the Text, which run nothing.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.cuts == 1)
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.copies == 1)
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.cuts == 2)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.pastes == 0)

    // Read again as the condition turns false.
    log.hasSelection = false
    graph.updateSurface(surface, with: editedMenu(log))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    tree = try #require(graph.accessibilityTree(for: surface))
    popover = try #require(findNode("Popover", in: tree))
    #expect(popover.children.map(\.info.label) == ["popover", "Cut", "Copy", "Nothing to undo"])
  }

  @Test
  func
    `a label of any other view is laid out over the button's chrome and opens the menu, and a Divider draws a line`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Menu {
        Button("Duplicate") { log.duplicates += 1 }
      } label: {
        HStack(spacing: 4) {
          Text("Options")
          Circle().fill(SequoiaTheme.light.colors.accent).frame(width: 8, height: 8)
        }
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    var tree = try #require(graph.accessibilityTree(for: surface))
    let options = try #require(findNode("Options", in: tree)).info.bounds
    let button = try #require(findNode(role: .button, value: "collapsed", in: tree)).info.bounds
    let metrics = SequoiaTheme.light.metrics(for: .regular)
    // The chrome is at least a button's height, with a button's padding on either side of the label and the room of
    // its indicator, the chevron after the label, at the trailing edge.
    #expect(button.height >= metrics.buttonHeight)
    #expect(options.x == button.x + metrics.buttonHorizontalPadding)
    #expect(button.width == options.width + 4 + 8 + metrics.buttonHorizontalPadding * 2 + 8 + 6)

    // A click on the label opens the menu, and picking the item runs it.
    click(graph, surface: surface, at: center(of: options), timestamp: 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    tree = try #require(graph.accessibilityTree(for: surface))
    #expect(findNode(role: .button, value: "expanded", in: tree) != nil)
    #expect(findNode("Popover", in: tree)?.children.map(\.info.label) == ["popover", "Duplicate"])
    let duplicate = try #require(findNode("Duplicate", in: tree)).info.bounds
    click(graph, surface: surface, at: center(of: duplicate), timestamp: 1)
    #expect(log.duplicates == 1)

    // Outside a menu, a Divider is a 1 pt line as wide as its stack, in the separator color, named for a screen reader.
    let plain = graph.addSurface(
      VStack(spacing: 0) {
        Text("Above")
        Divider()
        Text("Below")
      },
      environment: themed(.dark))
    let ops = graph.render(surface: plain, in: Size(width: 100, height: 60))
    let plainTree = try #require(graph.accessibilityTree(for: plain))
    #expect(allLabels(plainTree) == ["", "Above", "Separator", "Below"])
    let divider = try #require(findNode("Separator", in: plainTree)).info.bounds
    // Two lines of 17 pt and the divider's 1 pt, centered: the line is 29.5 pt down, as wide as the surface.
    #expect(divider == Rect(x: 0, y: 29.5, width: 100, height: 1))
    #expect(ops.contains(.fillRect(divider, SequoiaTheme.dark.colors.separator)))
  }

  @Test
  func
    `Menu reads a view's body, modified and composite Button labels, a Section, a nested Menu, stacks and modifiers`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Menu("Edit") {
        VStack(spacing: 0) {
          Button {
            log.cuts += 1
          } label: {
            Text("Cut").foregroundStyle(SequoiaTheme.light.colors.destructive)
          }
          Button {
            log.duplicates += 1
          } label: {
            HStack(spacing: 4) {
              Text("Duplicate")
              Circle().fill(SequoiaTheme.light.colors.accent).frame(width: 8, height: 8)
            }
          }
          .opacity(0.5)
        }
        Section("Recent") { Button("Reopen") { log.pastes += 1 } }
        Menu("Sort By") { Button("Oldest First") { log.locked += 1 } }
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let popover = try #require(findNode("Popover", in: tree))
    #expect(
      popover.children.map(\.info.label)
        == ["popover", "Cut", "Duplicate", "Recent", "Reopen", "Sort By", "Oldest First"])
    #expect(
      popover.children.map(\.info.actions)
        == [[], [.press, .focus], [.press, .focus], [], [.press, .focus], [], [.press, .focus]]
    )
  }

  @Test
  func
    `Menu reads a Button with a body of several levels of nesting and .disabled(false) inside .disabled(true) as disabled`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Menu("Edit") {
        Group {
          Button("Cut") { log.cuts += 1 }.disabled(false)
          Button("Copy") { log.copies += 1 }
        }
        .disabled(true)
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let popover = try #require(findNode("Popover", in: tree))
    #expect(popover.children.map(\.info.label) == ["popover", "Cut", "Copy"])
    #expect(popover.children.map(\.info.actions) == [[], [], []])
  }

  @Test
  func `Menu shrinks safely while open and the arrows come back to an item`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    #expect(graph.sendKey(surface: surface, .tab))
    // Down highlights the last item, Delete at index 3.
    #expect(graph.sendKey(surface: surface, .down))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let delete = try #require(findNode("Delete", in: tree)).info.bounds
    #expect(
      squircleFills(
        of: SequoiaTheme.light.colors.accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: delete)])
    // Shrink the entries: the separator, Locked and Delete go, leaving Duplicate alone.
    log.extended = false
    graph.updateSurface(surface, with: ActionsMenu(log: log))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    // Enter on the focused row, whose highlighted index is past the entries now, picks nothing and crashes nothing.
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.deletes == 0)
    #expect(log.duplicates == 0)
    // And the arrows come back to an item: Down wraps to the first one, and Enter picks it.
    #expect(graph.sendKey(surface: surface, .down))
    let ops = graph.render(surface: surface, in: surfaceSize)
    let shrunken = try #require(graph.accessibilityTree(for: surface))
    let duplicate = try #require(findNode("Duplicate", in: shrunken)).info.bounds
    #expect(
      squircleFills(of: SequoiaTheme.light.colors.accent, in: ops) == [highlightRect(of: duplicate)]
    )
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.duplicates == 1)
  }

  @Test
  func
    `Menu reads a ForEach as the views of its elements, in order and as the modifiers around them leave them`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Menu("Recent") {
        Button("Clear") { log.picked.append("Clear") }
        ForEach(["Cut", "Copy", "Paste"], id: \.self) { title in
          Button(title) { log.picked.append(title) }
            .disabled(title == "Copy")
        }
        Divider()
        ForEach(0..<2) { index in Text("Line \(index)") }
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let popover = try #require(findNode("Popover", in: tree))
    // The items of the ForEach follow the ones before it in the order of the data, a disabled one among them
    // staying disabled, and the texts of the second one are items that cannot be picked.
    #expect(
      popover.children.map(\.info.label)
        == ["popover", "Clear", "Cut", "Copy", "Paste", "Separator", "Line 0", "Line 1"])
    #expect(
      popover.children.map(\.info.actions)
        == [
          [], [.press, .focus], [.press, .focus], [], [.press, .focus], [], [], [],
        ])
    // The highlight skips the disabled Copy and the texts: End goes to Paste, the last item that can be picked, and
    // Enter picks it.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .end))
    let paste = try #require(findNode("Paste", in: tree)).info.bounds
    #expect(
      squircleFills(
        of: SequoiaTheme.light.colors.accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: paste)])
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.picked == ["Paste"])
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
  }

  @Test
  func `contextMenu reads a ForEach as the views of its elements, and picking one runs it`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Text("Target").frame(width: 200, height: 100).contextMenu {
        ForEach(["Copy", "Paste"], id: \.self) { title in
          Button(title) { log.picked.append(title) }
        }
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(allLabels(try #require(graph.accessibilityTree(for: surface))) == ["", "Target"])
    click(
      graph, surface: surface, button: .secondary, at: Point(x: 120, y: 100))
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let popover = try #require(findNode("Popover", in: tree))
    #expect(popover.children.map(\.info.label) == ["popover", "Copy", "Paste"])
    #expect(popover.children.map(\.info.actions) == [[], [.press, .focus], [.press, .focus]])
    click(
      graph, surface: surface,
      at: center(of: try #require(findNode("Paste", in: tree)).info.bounds), timestamp: 1)
    #expect(log.picked == ["Paste"])
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
  }

  @Test
  func `hovering a separator leaves the highlight where it was, and Enter picks the item`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let triggerCenter = center(of: try #require(findNode("Actions", in: tree)).info.bounds)
    click(graph, surface: surface, at: triggerCenter, timestamp: 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    let open = try #require(graph.accessibilityTree(for: surface))
    let duplicate = try #require(findNode("Duplicate", in: open)).info.bounds
    let separator = try #require(findNode("Separator", in: open)).info.bounds
    // Hover Duplicate, then the separator under it: the highlight stays on Duplicate.
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: duplicate), timestamp: 0.1))
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: separator), timestamp: 0.2))
    #expect(
      squircleFills(
        of: SequoiaTheme.light.colors.accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: duplicate)])
    // Enter picks the highlighted item, as the focused row is the first one.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(log.duplicates == 1)
  }

  @Test
  func
    `pressing an item and releasing over another that can be picked picks that one, and releasing outside picks nothing`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    let closed = try #require(graph.accessibilityTree(for: surface))
    let triggerCenter = center(of: try #require(findNode("Actions", in: closed)).info.bounds)
    click(graph, surface: surface, at: triggerCenter, timestamp: 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    let open = try #require(graph.accessibilityTree(for: surface))
    let duplicate = try #require(findNode("Duplicate", in: open)).info.bounds
    let locked = try #require(findNode("Locked", in: open)).info.bounds
    let delete = try #require(findNode("Delete", in: open)).info.bounds
    let accent = SequoiaTheme.light.colors.accent
    let accentPressed = SequoiaTheme.light.colors.accentPressed

    // Pressing Duplicate highlights it, in the pressed color while the button is held; the highlight follows the
    // pointer over the items that can be picked, past the separator and the disabled Locked, where nothing is
    // highlighted, in the plain accent color on a row other than the pressed one; released over Delete, that one is
    // picked and the menu closes.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center(of: duplicate), timestamp: 1))
    #expect(
      squircleFills(of: accentPressed, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: duplicate)])
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: locked), timestamp: 1.1))
    let overLocked = graph.render(surface: surface, in: surfaceSize)
    #expect(squircleFills(of: accentPressed, in: overLocked).isEmpty)
    #expect(squircleFills(of: accent, in: overLocked).isEmpty)
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: delete), timestamp: 1.2))
    let overDelete = graph.render(surface: surface, in: surfaceSize)
    #expect(squircleFills(of: accent, in: overDelete) == [highlightRect(of: delete)])
    #expect(squircleFills(of: accentPressed, in: overDelete).isEmpty)
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: center(of: delete), timestamp: 1.3))
    #expect(log.deletes == 1)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))

    // Released outside the menu, over the button, nothing is picked and the menu stays open.
    click(graph, surface: surface, at: triggerCenter, timestamp: 2)
    _ = graph.render(surface: surface, in: surfaceSize)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center(of: duplicate), timestamp: 3))
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: triggerCenter, timestamp: 3.1))
    let outside = graph.render(surface: surface, in: surfaceSize)
    #expect(squircleFills(of: accentPressed, in: outside).isEmpty)
    #expect(squircleFills(of: accent, in: outside).isEmpty)
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: triggerCenter, timestamp: 3.2))
    #expect(log.duplicates == 0)
    #expect(log.deletes == 1)
    #expect(hasNode("Popover", in: graph.accessibilityTree(for: surface)))
  }

  @Test
  func
    `Down and Up wrap at the ends and Home and End go to the first and the last item that can be picked`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionsMenu(log: log), environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    let accent = SequoiaTheme.light.colors.accent
    try openActionsMenuByKeyboard(graph, surface: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let duplicate = try #require(findNode("Duplicate", in: tree)).info.bounds
    let delete = try #require(findNode("Delete", in: tree)).info.bounds
    #expect(graph.sendKey(surface: surface, .tab))
    // End is the last item that can be picked, Delete; Down wraps to Duplicate; Up wraps back to Delete.
    #expect(graph.sendKey(surface: surface, .end))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: delete)])
    #expect(graph.sendKey(surface: surface, .down))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: duplicate)])
    #expect(graph.sendKey(surface: surface, .up))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: delete)])
    // Home is the first one; Space picks it.
    #expect(graph.sendKey(surface: surface, .home))
    #expect(
      squircleFills(of: accent, in: graph.render(surface: surface, in: surfaceSize))
        == [highlightRect(of: duplicate)])
    #expect(graph.sendKey(surface: surface, .space))
    #expect(log.duplicates == 1)
  }

  @Test
  func `a menu measures each title a few times over, however many items it has`()
    throws
  {
    // The width of the list is measured once for all its rows by MenuListSurface, and each row measures its own
    // title once as it draws: a count that grows with the items, not with their square.
    let counter = MeasureCounter()
    let graph = ViewGraph(textMeasurer: CountingMeasurer(counter: counter))
    let surface = graph.addSurface(
      Menu("Many") { ManyButtons(range: 0..<64) }, environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    let count = counter.metrics
    #expect(count <= 64 * 8)
  }

  @Test
  func `a menu of 200 items is bounded to the surface and scrolls`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Menu("Many") { ManyButtons(range: 0..<200) }, environment: themed(.light))
    _ = graph.render(surface: surface, in: surfaceSize)
    try openActionsMenuByKeyboard(graph, surface: surface)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let popover = try #require(findNode("Popover", in: tree)).info.bounds
    // The surface is 200 pt tall; the list is held 8 pt inside its edges: 184 pt at most.
    #expect(popover.height == 184)
    #expect(popover.maxY <= surfaceSize.height - PresentationMetrics.surfaceInset)
    // And it scrolls: a scroll of 44 pt moves the rows up by two rows, Item 0 to 40 pt above the list and Item 2 to
    // the list's top padding, where it is the first row shown.
    #expect(
      graph.sendScroll(
        surface: surface, deltaX: 0, deltaY: 44, at: center(of: popover)))
    _ = graph.render(surface: surface, in: surfaceSize)
    let scrolled = try #require(graph.accessibilityTree(for: surface))
    #expect(try #require(findNode("Item 0", in: scrolled)).info.bounds.y == popover.y - 40)
    #expect(try #require(findNode("Item 2", in: scrolled)).info.bounds.y == popover.y + 4)
  }

  @Test
  func
    `contextMenu opens on a Button, an onTapGesture view, a TextField, a Section and a MaterialPanel, and adds no node of its own`()
    throws
  {
    let log = MenuLog()
    // Each target: a view to mount, the point to press at and the labels of its closed tree.
    @MainActor
    func mount(_ view: any View) -> (ViewGraph, SurfaceID) {
      let graph = ViewGraph()
      let surface = graph.addSurface(view, environment: themed(.light))
      _ = graph.render(surface: surface, in: surfaceSize)
      return (graph, surface)
    }
    let targets: [(String, any View, Point, [String])] = [
      (
        "Button",
        Button("Open") { log.opens += 1 }.contextMenu { Button("Copy") { log.copies += 1 } },
        Point(x: 120, y: 100), ["", "Open"]
      ),
      (
        "onTapGesture",
        Color(red: 1, green: 0, blue: 0).frame(width: 100, height: 40).onTapGesture {
          log.taps += 1
        }
        .contextMenu { Button("Copy") { log.copies += 1 } },
        Point(x: 120, y: 100), ["", ""]
      ),
      (
        "TextField",
        TextField("Name", text: .constant("")).contextMenu { Button("Copy") { log.copies += 1 } },
        Point(x: 120, y: 100), ["", "Name"]
      ),
      (
        "Section",
        Section("Group") { Text("Row") }.contextMenu { Button("Copy") { log.copies += 1 } },
        Point(x: 120, y: 100), ["", "Group", "Row"]
      ),
      (
        "MaterialPanel",
        MaterialPanel { Text("Panel").frame(width: 100, height: 50) }
          .contextMenu { Button("Copy") { log.copies += 1 } },
        Point(x: 120, y: 100), ["", "Panel", "popover"]
      ),
    ]
    for (name, view, point, labels) in targets {
      let (graph, surface) = mount(view)
      let tree = try #require(graph.accessibilityTree(for: surface), "\(name)")
      #expect(allLabels(tree) == labels, "\(name)")
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: .secondary, position: point, timestamp: 0))
      _ = graph.sendPointerEvent(
        surface: surface, .up(button: .secondary, position: point, timestamp: 0.1))
      _ = graph.render(surface: surface, in: surfaceSize)
      #expect(hasNode("Popover", in: graph.accessibilityTree(for: surface)), "\(name)")
      #expect(graph.sendKey(surface: surface, .escape), "\(name)")
    }
    #expect(log.opens == 0)
    #expect(log.taps == 0)
    #expect(log.copies == 0)
  }

  @Test
  func
    `contextMenu opens where the view is drawn under an offset or a scale, anchored where the press is laid out in it`()
    throws
  {
    let log = MenuLog()
    let size = Size(width: 260, height: 200)
    let surfaceBounds = Rect(x: 0, y: 0, width: 260, height: 200)
    // Where a menu of the size it has opens for a press laid out at `laidOut`, 6 pt below it and centered on it.
    func frame(laidOut: Point, menuSize: Size) -> Rect {
      computePopoverFrame(
        popoverSize: menuSize,
        anchorFrame: Rect(x: laidOut.x, y: laidOut.y, width: 0, height: 0),
        arrowEdge: .top,
        surfaceBounds: surfaceBounds,
        spacing: PresentationMetrics.popoverSpacing,
        inset: PresentationMetrics.surfaceInset)
    }

    // Under an offset: laid out over 80...180 across, drawn over 140...240. Pressed at 230, the press reaches the view
    // at 170 in its laid-out space; the menu opens from there, as the popover presentation places its anchor by the
    // laid-out frame of the view.
    let offsetGraph = ViewGraph()
    let offsetSurface = offsetGraph.addSurface(
      Text("Target").frame(width: 100, height: 100).offset(x: 60)
        .contextMenu { Button("Copy") { log.copies += 1 } },
      environment: themed(.light))
    _ = offsetGraph.render(surface: offsetSurface, in: size)
    #expect(
      allLabels(try #require(offsetGraph.accessibilityTree(for: offsetSurface)))
        == ["", "Target"])
    _ = offsetGraph.sendPointerEvent(
      surface: offsetSurface,
      .down(button: .secondary, position: Point(x: 230, y: 100), timestamp: 0)
    )
    _ = offsetGraph.render(surface: offsetSurface, in: size)
    let offsetTree = try #require(offsetGraph.accessibilityTree(for: offsetSurface))
    let offsetPopover = try #require(findNode("Popover", in: offsetTree)).info.bounds
    #expect(
      sameRect(
        offsetPopover, frame(laidOut: Point(x: 170, y: 100), menuSize: offsetPopover.size)))
    #expect(offsetPopover.y == 100 + PresentationMetrics.popoverSpacing)

    // Under a scale: laid out over 80...180, drawn over 55...205. Pressed at 200, 70 pt right of the center the view
    // is scaled around, the press is at 130 + 70 / 1.5 = 176.67 in its laid-out space, where the menu opens.
    let scaleGraph = ViewGraph()
    let scaleSurface = scaleGraph.addSurface(
      Text("Target").frame(width: 100, height: 100).scaleEffect(1.5)
        .contextMenu { Button("Copy") { log.copies += 1 } },
      environment: themed(.light))
    _ = scaleGraph.render(surface: scaleSurface, in: size)
    _ = scaleGraph.sendPointerEvent(
      surface: scaleSurface,
      .down(button: .secondary, position: Point(x: 200, y: 100), timestamp: 0)
    )
    _ = scaleGraph.render(surface: scaleSurface, in: size)
    let scaleTree = try #require(scaleGraph.accessibilityTree(for: scaleSurface))
    let scalePopover = try #require(findNode("Popover", in: scaleTree)).info.bounds
    #expect(
      sameRect(
        scalePopover,
        frame(laidOut: Point(x: 130 + 70 / 1.5, y: 100), menuSize: scalePopover.size)))
    #expect(log.copies == 0)
  }

  @Test
  func
    `contextMenu opens anchored at the press: below it and centered on it, moved inside the surface, and above it near the bottom`()
    throws
  {
    let log = MenuLog()
    let graph = ViewGraph()
    // A target 300 x 150 pt in a 320 x 200 surface, with a menu of two items.
    let size = Size(width: 320, height: 200)
    let surface = graph.addSurface(
      Text("Target").frame(width: 300, height: 150).padding(10).contextMenu {
        Button("Copy") { log.picked.append("Copy") }
        Button("Paste") { log.picked.append("Paste") }
      },
      environment: themed(.light))
    _ = graph.render(surface: surface, in: size)

    /// The frame of the menu a secondary press at `point` of the surface opens, which stays open.
    @MainActor
    func menuOpened(at point: Point) throws -> Rect {
      click(graph, surface: surface, button: .secondary, at: point)
      _ = graph.render(surface: surface, in: size)
      let tree = try #require(graph.accessibilityTree(for: surface))
      return try #require(findNode("Popover", in: tree)).info.bounds
    }
    func closes() {
      #expect(graph.sendKey(surface: surface, .escape))
      #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
    }
    func menu(at origin: Point, _ size: Size) -> Rect {
      Rect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    // In the middle of the target, the menu lies 6 pt below the press, centered on it. "Paste" is 39 pt wide at the
    // default measurer, so the menu is 39 + 28 pt wide, and two rows and the padding make it 52 pt tall.
    let middle = try menuOpened(at: Point(x: 160, y: 100))
    let menuSize = middle.size
    #expect(menuSize == Size(width: 39 + 28, height: 52))
    #expect(
      sameRect(middle, menu(at: Point(x: 160 - menuSize.width / 2, y: 106), menuSize)))
    closes()

    // Near an edge of the surface it is moved inside it, 8 pt from the edge, and still anchored on the other axis.
    let leading = try menuOpened(at: Point(x: 20, y: 60))
    #expect(sameRect(leading, menu(at: Point(x: 8, y: 60 + 6), menuSize)))
    closes()
    let trailing = try menuOpened(at: Point(x: 300, y: 100))
    #expect(
      sameRect(trailing, menu(at: Point(x: 320 - 8 - menuSize.width, y: 106), menuSize)))
    closes()

    // Near the bottom of the target, which ends at 175, where the menu would leave the surface below the press, it
    // opens above the press, 6 pt over it.
    let above = try menuOpened(at: Point(x: 200, y: 170))
    #expect(
      sameRect(
        above, menu(at: Point(x: 200 - menuSize.width / 2, y: 170 - 6 - menuSize.height), menuSize))
    )
    closes()

    // The menu is the same as any context menu's: an item picked runs its action.
    _ = try menuOpened(at: Point(x: 160, y: 100))
    let tree = try #require(graph.accessibilityTree(for: surface))
    click(
      graph, surface: surface,
      at: center(of: try #require(findNode("Paste", in: tree)).info.bounds), timestamp: 1)
    #expect(log.picked == ["Paste"])
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!hasNode("Popover", in: graph.accessibilityTree(for: surface)))
  }
}

/// Whether two rectangles are the same to within a rounding error of their computation.
private func sameRect(_ a: Rect, _ b: Rect) -> Bool {
  abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.width - b.width) < 1e-9
    && abs(a.height - b.height) < 1e-9
}

/// How many titles a `CountingMeasurer` was asked to measure.
@MainActor
private final class MeasureCounter {
  var metrics = 0
}

/// A measurer measuring as the default one does, counting each title it is asked of.
private struct CountingMeasurer: TextMeasurer {
  let counter: MeasureCounter

  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
    counter.metrics += 1
    return FixedWidthTextMeasurer().measureMetrics(text, style: style, proposedWidth: proposedWidth)
  }
}

/// `count` buttons titled "Item 0", "Item 1"…, each reading its index, in a tree of `Group`s and `if`s that a menu
/// reads through.
@MainActor
private struct ManyButtons: View {
  var range: Range<Int>

  var body: some View {
    if range.count > 1 {
      Group {
        ManyButtons(range: range.lowerBound..<(range.lowerBound + range.count / 2))
        ManyButtons(range: (range.lowerBound + range.count / 2)..<range.upperBound)
      }
    } else {
      Button("Item \(range.lowerBound)") {}
    }
  }
}

/// A style of one's own that writes "styled" above the label.
private struct CaptionedButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack {
      Text("styled")
      configuration.label
    }
  }

  typealias Configuration = ButtonStyleConfiguration
}

/// The places and colors of the chevron's two legs, the only rounded rectangles of a menu's button.
private func chevronLegs(in ops: [DrawOp]) -> [(vertex: Point, color: Color)] {
  var legs: [(Point, Color)] = []
  var vertex = Point(x: 0, y: 0)
  for op in ops {
    if case .translate(let x, let y) = op { vertex = Point(x: x, y: y) }
    if case .fillRoundedRect(_, _, let color) = op { legs.append((vertex, color)) }
  }
  return legs
}

@MainActor
private func mountedMenu(_ view: some View) -> (graph: ViewGraph, surface: SurfaceID, ops: [DrawOp])
{
  let graph = ViewGraph()
  let surface = graph.addSurface(view, environment: themed(.light))
  let ops = graph.render(surface: surface, in: surfaceSize)
  return (graph, surface, ops)
}

extension MenuTests {
  @Test func `a borderless menu stays borderless inside a button style of one's own`() {
    let menu = mountedMenu(
      Menu("Actions") { Button("Copy") {} }
        .menuStyle(.borderlessButton)
        .buttonStyle(CaptionedButtonStyle()))
    #expect(textColors(in: menu.ops)["styled"] == nil)
    #expect(!chevronLegs(in: menu.ops).isEmpty)
  }

  @Test func `a prominent menu draws its chevron in the color of a label on the accent`() {
    let menu = mountedMenu(
      Menu("Actions") { Button("Copy") {} }.buttonStyle(.borderedProminent))
    let legs = chevronLegs(in: menu.ops)
    #expect(legs.count == 2)
    #expect(legs.allSatisfy { $0.color == SequoiaTheme.light.colors.labelOnAccent })
  }

  @Test func `a menu titled by an empty string is a button around its chevron`() throws {
    let menu = mountedMenu(Menu("") { Button("Copy") {} })
    let node = try #require(
      findNode(
        role: .button, value: "collapsed", in: menu.graph.accessibilityTree(for: menu.surface)))
    let frame = node.info.bounds
    #expect(frame.height == SequoiaTheme.light.metrics(for: .regular).buttonHeight)
    #expect(frame.width > SequoiaTheme.light.metrics(for: .regular).buttonHorizontalPadding * 2)
    let legs = chevronLegs(in: menu.ops)
    #expect(legs.count == 2)
    #expect(legs.allSatisfy { $0.vertex.x > frame.x && $0.vertex.x < frame.maxX })
  }

  @Test func `a menu's chevron lies the button's own padding inside its trailing edge`() throws {
    var insets: [Double] = []
    for size in [ControlSize.regular, .large] {
      let menu = mountedMenu(Menu("Actions") { Button("Copy") {} }.controlSize(size))
      let node = try #require(
        findNode("Actions", in: menu.graph.accessibilityTree(for: menu.surface)))
      let leg = try #require(chevronLegs(in: menu.ops).first)
      insets.append(
        node.info.bounds.maxX - leg.vertex.x
          - SequoiaTheme.light.metrics(for: size).buttonHorizontalPadding)
    }
    #expect(abs(insets[0] - insets[1]) < 1e-9)
  }

  @Test func `a release below a scrolled menu picks no item the menu does not show`() throws {
    var picked: [Int] = []
    let menu = mountedMenu(
      Menu("Many") {
        ForEach(0..<200) { index in Button("Item \(index)") { picked.append(index) } }
      })
    try openActionsMenuByKeyboard(menu.graph, surface: menu.surface)
    let tree = try #require(menu.graph.accessibilityTree(for: menu.surface))
    let popover = try #require(findNode("Popover", in: tree)).info.bounds
    let first = try #require(findNode("Item 0", in: tree)).info.bounds
    _ = menu.graph.sendPointerEvent(
      surface: menu.surface, .down(button: .primary, position: center(of: first), timestamp: 0))
    _ = menu.graph.sendPointerEvent(
      surface: menu.surface,
      .up(
        button: .primary, position: Point(x: center(of: first).x, y: popover.maxY + 4),
        timestamp: 0.1))
    #expect(picked.isEmpty)
  }

  @Test func `a prominent menu of other views draws them on the accent and is named for its text`()
    throws
  {
    let menus: [(any View, String)] = [
      (
        Menu {
          Button("Copy") {}
        } label: {
          Text("Save").font(.headline)
        }.buttonStyle(.borderedProminent), "Save"
      ),
      (
        Menu {
          Button("Copy") {}
        } label: {
          HStack { Text("Save") }
        }.buttonStyle(.borderedProminent), "Save"
      ),
      (
        Menu {
          Button("Copy") {}
        } label: {
          HStack { Text("Save") }
        }.buttonStyle(CaptionedButtonStyle()), "Save"
      ),
    ]
    for (index, (view, title)) in menus.enumerated() {
      let graph = ViewGraph()
      let surface = graph.addSurface(view, environment: themed(.light))
      let ops = graph.render(surface: surface, in: surfaceSize)
      let node = findNode(
        role: .button, value: "collapsed", in: graph.accessibilityTree(for: surface))
      #expect(node?.info.label == title, "menu \(index)")
      if index < 2 {
        #expect(
          textColors(in: ops)["Save"] == SequoiaTheme.light.colors.labelOnAccent, "menu \(index)")
      }
    }
  }

  @Test func `a button of other views takes the color of its look and is named for its text`() {
    let colors = SequoiaTheme.light.colors
    func mounted(_ view: some View) -> (label: String?, color: Color?) {
      let graph = ViewGraph()
      let surface = graph.addSurface(view, environment: themed(.light))
      let ops = graph.render(surface: surface, in: surfaceSize)
      let node = findNode(role: .button, in: graph.accessibilityTree(for: surface))
      return (node?.info.label, textColors(in: ops)["Save"])
    }
    func button(role: ButtonRole? = nil) -> Button<some View> {
      Button(role: role, action: {}, label: { HStack { Text("Save") } })
    }
    let prominent = mounted(button().buttonStyle(.borderedProminent))
    #expect(prominent.label == "Save")
    #expect(prominent.color == colors.labelOnAccent)
    #expect(mounted(button(role: .destructive)).color == colors.destructive)
    #expect(mounted(button().buttonStyle(.link)).color == colors.accent)
    #expect(mounted(button().disabled(true)).color == colors.labelDisabled)
    #expect(
      mounted(button().buttonStyle(.borderedProminent).disabled(true)).color == colors.labelDisabled
    )
    #expect(mounted(button().foregroundStyle(Color.red)).color == Color.red)
    let headline = mounted(
      Button(action: {}) { Text("Save").font(.headline) }.buttonStyle(.borderedProminent))
    #expect(headline.label == "Save")
    #expect(headline.color == colors.labelOnAccent)
    #expect(mounted(button().buttonStyle(CaptionedButtonStyle())).label == "Save")
  }

  @Test
  func `a button or menu labelled by a Label or by a view reading the environment is mounted`() {
    func buttonLabel(_ view: some View, value: String? = nil) -> String? {
      let graph = ViewGraph()
      let surface = graph.addSurface(view, environment: themed(.light))
      _ = graph.render(surface: surface, in: surfaceSize)
      let tree = graph.accessibilityTree(for: surface)
      return findNode(role: .button, value: value, in: tree)?.info.label
    }
    #expect(buttonLabel(Button(action: {}) { Label("Save", systemImage: "star") }) == "Save")
    #expect(buttonLabel(Button(action: {}) { EnvironmentCaption() }) == "")
    for style in 0..<2 {
      let label = Menu {
        Button("A") {}
      } label: {
        Label("Save", systemImage: "star")
      }
      let reading = Menu {
        Button("A") {}
      } label: {
        EnvironmentCaption()
      }
      if style == 0 {
        #expect(buttonLabel(label, value: "collapsed") == "Save")
        #expect(buttonLabel(reading, value: "collapsed") == "")
      } else {
        #expect(
          buttonLabel(label.buttonStyle(CaptionedButtonStyle()), value: "collapsed") == "Save")
        #expect(buttonLabel(reading.buttonStyle(CaptionedButtonStyle()), value: "collapsed") == "")
      }
    }
  }
}

/// A view of one's own that reads the environment, whose `body` so traps outside the graph.
private struct EnvironmentCaption: View {
  @Environment(\.isEnabled) private var isEnabled

  var body: some View { Text(isEnabled ? "On" : "Off") }
}
