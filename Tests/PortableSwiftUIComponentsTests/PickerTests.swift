import Foundation
import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

// MARK: - Helpers

private func texts(in ops: [DrawOp]) -> [String] {
  ops.compactMap { op in
    guard case .text(let string, _, _, _) = op else { return nil }
    return string
  }
}

/// The color of each `.text` op in `ops` that draws `string`.
private func colors(of string: String, in ops: [DrawOp]) -> [Color] {
  ops.compactMap { op in
    guard case .text(let text, let style, _, _) = op, text == string else { return nil }
    return style.color
  }
}

/// Where the `.text` op drawing `string` is placed: its point and its width.
private func textOp(_ string: String, in ops: [DrawOp]) -> (point: Point, width: Double)? {
  for op in ops {
    if case .text(string, _, at: let point, let width) = op {
      return (point, width)
    }
  }
  return nil
}

/// Where each `.text` op drawing `string` is placed, in the order they are drawn.
private func textPoints(of string: String, in ops: [DrawOp]) -> [Point] {
  ops.compactMap { op in
    guard case .text(let text, _, let point, _) = op, text == string else { return nil }
    return point
  }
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

/// The rectangles filled with a squircle of `color` in `ops`.
private func squircles(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillSquircle(let rect, _, let fill) = op, fill == color else { return nil }
    return rect
  }
}

/// The rectangles filled with a rounded rectangle of `color` in `ops`.
private func roundedRectFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRoundedRect(let rect, _, let fill) = op, fill == color else { return nil }
    return rect
  }
}

private func rotateDegrees(in ops: [DrawOp]) -> [Double] {
  ops.compactMap { op in
    guard case .rotate(let degrees) = op else { return nil }
    return degrees
  }
}

private func blurShadowFrames(in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .blurShadow(let rect, _, _, _, _, _, _) = op else { return nil }
    return rect
  }
}

/// One backdrop blur as drawn.
private struct BackdropBlur: Equatable {
  var rect: Rect
  var radius: Double
  var sigma: Double
  var tint: Color
}

private func backdropBlurs(in ops: [DrawOp]) -> [BackdropBlur] {
  ops.compactMap { op in
    guard case .backdropBlur(let rect, let radius, let sigma, let tint) = op else { return nil }
    return BackdropBlur(rect: rect, radius: radius, sigma: sigma, tint: tint)
  }
}

private func hasFocusRing(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    switch op {
    case .strokeSquircle(_, _, let lineWidth, let strokeColor):
      return lineWidth == 3 && strokeColor == color
    default:
      return false
    }
  }
}

/// The first node of `root`, `root` included, that `predicate` takes.
private func firstNode(
  in root: AccessibilityNode, where predicate: (AccessibilityNode) -> Bool
) -> AccessibilityNode? {
  if predicate(root) { return root }
  for child in root.children {
    if let found = firstNode(in: child, where: predicate) { return found }
  }
  return nil
}

/// The node of `root` with `role` and `label`, whatever its value.
private func findNode(
  role: AccessibilityRole, label: String, in root: AccessibilityNode
) -> AccessibilityNode? {
  firstNode(in: root) { $0.info.role == role && $0.info.label == label }
}

/// The node of `root` with `role`, `label` and exactly `value`.
private func findNode(
  role: AccessibilityRole, label: String, value: String?, in root: AccessibilityNode
) -> AccessibilityNode? {
  firstNode(in: root) { $0.info.role == role && $0.info.label == label && $0.info.value == value }
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

/// Whether `lhs` and `rhs` are equal to within a billionth of a point.
private func nearlyEqual(_ lhs: Double, _ rhs: Double) -> Bool {
  abs(lhs - rhs) < 1e-9
}

/// A model holding a value the tests bind a `Picker` to.
@Observable
@MainActor
private final class SelectionBox<Value: Hashable> {
  var value: Value

  init(_ value: Value) {
    self.value = value
  }

  var binding: Binding<Value> {
    Binding(get: { self.value }, set: { self.value = $0 })
  }
}

private struct Flavor: Identifiable, Hashable {
  var id: String
  var name: String
}

private let flavors = [
  Flavor(id: "chip", name: "Chocolate"),
  Flavor(id: "vanilla", name: "Vanilla"),
  Flavor(id: "berry", name: "Strawberry"),
]

private let flavorTitles = ["Chocolate", "Vanilla", "Strawberry"]

/// Two tagged options for an optional selection: one tagged with nil, one with a value of the wrapped type.
@MainActor
private func optionalOptions() -> some View {
  ForEach([String?.none, "chip"], id: \.self) { tag in
    Text(tag == nil ? "None" : "Chocolate").tag(tag)
  }
}

/// The three flavors as tagged options, as a `ForEach` builds them.
@MainActor
private func flavorOptions() -> some View {
  ForEach(flavors) { flavor in
    Text(flavor.name).tag(flavor.id)
  }
}

/// A view whose `body` holds tagged options, which a `Picker` reads through its `body`.
private struct FlavorOptions: View {
  var includeThird = true

  var body: some View {
    Text("Chocolate").tag("chip")
    Text("Vanilla").tag("vanilla")
    if includeThird {
      Text("Strawberry").tag("berry")
    }
  }
}

/// A menu picker whose options shrink as `options.includeThird` turns false.
@MainActor
private struct ShrinkingPicker: View {
  var options: OptionToggle
  var selection: Binding<String>

  var body: some View {
    Picker("Flavor", selection: selection) {
      Text("Chocolate").tag("chip")
      Text("Vanilla").tag("vanilla")
      if options.includeThird {
        Text("Strawberry").tag("berry")
      }
    }
    .pickerStyle(.menu)
  }
}

/// Whether a picker's third option is shown, observed by the view that builds the options.
@Observable
@MainActor
private final class OptionToggle {
  var includeThird = true
}

/// A `Picker` of the three flavors titled "Flavor", in the style of `style`, on `selection`.
@MainActor
private func flavorPicker<Style: PickerStyle>(
  _ style: Style, selection: Binding<String>
) -> some View {
  Picker("Flavor", selection: selection, content: flavorOptions).pickerStyle(style)
}

/// A mounted view: its graph, surface and size, the frame's commands after mounting, and its accessibility tree then.
@MainActor
private struct Mounted {
  let graph: ViewGraph
  let surface: SurfaceID
  let size: Size
  var ops: [DrawOp]
  var tree: AccessibilityNode
}

private let pickerSize = Size(width: 240, height: 200)
private let regularRowHeight = SequoiaTheme.light.metrics(for: .regular).height
private let smallRowHeight = SequoiaTheme.light.metrics(for: .small).height
private let regularPadding = SequoiaTheme.light.metrics(for: .regular).horizontalPadding
/// Above the first row of an open list and under its last one.
private let listVerticalInset = 5.0

/// Mounts `view` alone at the top of a surface of `size`, its text measured by `textMeasurer`, renders it and
/// returns what the tests read and drive.
@MainActor
private func render(
  _ view: some View,
  size: Size = pickerSize,
  textMeasurer: any TextMeasurer = FixedWidthTextMeasurer()
) -> Mounted {
  let graph = ViewGraph(textMeasurer: textMeasurer)
  let surface = graph.addSurface(
    view.frame(width: size.width, height: size.height, alignment: .top))
  let ops = graph.render(surface: surface, in: size)
  let tree = graph.accessibilityTree(for: surface)
  let root = windowRoot(size: size, children: tree?.children ?? [])
  return Mounted(graph: graph, surface: surface, size: size, ops: ops, tree: root)
}

/// The root of an accessibility tree as the tests read it: the window over `size`, with `children`.
private func windowRoot(size: Size, children: [AccessibilityNode]) -> AccessibilityNode {
  AccessibilityNode(
    info: AccessibilityInfo(
      role: .window, label: "", bounds: Rect(x: 0, y: 0, width: size.width, height: size.height)),
    children: children)
}

extension Mounted {
  /// Renders again, taking the frame's commands and the accessibility tree.
  @MainActor
  @discardableResult
  mutating func render() -> [DrawOp] {
    ops = graph.render(surface: surface, in: size)
    tree = windowRoot(size: size, children: graph.accessibilityTree(for: surface)?.children ?? [])
    return ops
  }

  /// Renders again and takes the accessibility tree.
  @MainActor
  mutating func readTree() -> AccessibilityNode {
    render()
    return tree
  }

  /// Presses and releases the primary button at `point`, renders and takes the frame's commands.
  @MainActor
  mutating func click(at point: Point) -> [DrawOp] {
    press(at: point)
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
    return render()
  }

  /// Presses the primary button down at `point`, renders and takes the frame's commands.
  @MainActor
  @discardableResult
  mutating func press(at point: Point) -> [DrawOp] {
    _ = rawDown(at: point, timestamp: 0)
    return render()
  }

  /// Presses the primary button down at `point` without rendering, and returns the actions the press produced.
  @MainActor
  func rawDown(at point: Point, timestamp: Double) -> [PointerAction] {
    graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  }

  /// Releases the primary button at `point` without rendering.
  @MainActor
  func rawUp(at point: Point, timestamp: Double) {
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: timestamp))
  }

  /// Sends `key` to the surface and returns whether a control or a presentation took it.
  @MainActor
  func key(_ key: PrimitiveKey) -> Bool {
    graph.sendKey(surface: surface, key)
  }

  /// Moves the pointer to `point` without pressing, renders and takes the frame's commands.
  @MainActor
  @discardableResult
  mutating func move(to point: Point) -> [DrawOp] {
    _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: 0.5))
    return render()
  }

  /// The open list's container: the popover the picker presents, or `nil` while it is closed.
  @MainActor
  var popover: AccessibilityNode? { findNode(role: .group, label: "Popover", in: tree) }
}

/// The row of a picker's list, filling `list` between its insets, that the highlight in `ops` is on, in the accent
/// color or in the pressed one, or `nil` where none is.
private func highlightedRow(in ops: [DrawOp], list: Rect) -> Int? {
  let highlight =
    (squircles(of: SequoiaTheme.light.colors.accent, in: ops)
    + squircles(of: SequoiaTheme.light.colors.accentPressed, in: ops)).first
  guard let highlight else { return nil }
  return Int((highlight.y - list.y - listVerticalInset) / regularRowHeight)
}

/// The popup button of the flavor picker in `root`.
private func popupButton(in root: AccessibilityNode) -> AccessibilityNode? {
  findNode(role: .button, label: "Flavor", in: root)
}

/// The popover of the flavor picker's open list in `root`, or `nil` while it is closed: as wide and tall as the
/// list, whose rows and material are its children.
private func openList(in root: AccessibilityNode) -> AccessibilityNode? {
  findNode(role: .group, label: "Popover", in: root)
}

/// Row `index` of `count` rows filling `bounds` between its insets: each as tall as the list was made for.
private func rowRect(_ index: Int, of count: Int, in bounds: Rect) -> Rect {
  let rowHeight = max(0, (bounds.height - listVerticalInset * 2) / Double(count))
  return Rect(
    x: bounds.x, y: bounds.y + listVerticalInset + Double(index) * rowHeight, width: bounds.width,
    height: rowHeight)
}

/// The point at the center of row `index` of `count` rows filling `bounds` between its insets.
private func rowCenter(_ index: Int, of count: Int, in bounds: Rect) -> Point {
  center(of: rowRect(index, of: count, in: bounds))
}

// MARK: - Tests

@MainActor
struct PickerTests {
  @Test
  func
    `tag extracts tagged options from a TupleView, a Group, a ForEach, conditionals and modifiers`()
    throws
  {
    let tuple = Group {
      Text("One").tag(1)
      Text("Two").tag(2)
    }.taggedOptions()
    #expect(tuple.map { $0.tag.base as? Int } == [1, 2])
    #expect(tuple.map(\.title) == ["One", "Two"])

    // A view with a body of its own is read through its body, an `if` in it included.
    let composite = FlavorOptions().taggedOptions()
    #expect(composite.map(\.title) == flavorTitles)
    #expect(composite.map { $0.tag.base as? String } == ["chip", "vanilla", "berry"])
    #expect(
      FlavorOptions(includeThird: false).taggedOptions().map(\.title) == ["Chocolate", "Vanilla"])

    let forEach = flavorOptions().taggedOptions()
    #expect(forEach.map(\.title) == flavorTitles)
    #expect(forEach.map { $0.tag.base as? String } == ["chip", "vanilla", "berry"])

    let range = ForEach(0..<3) { Text("Row \($0)").tag($0) }.taggedOptions()
    #expect(range.map(\.title) == ["Row 0", "Row 1", "Row 2"])
    #expect(range.map { $0.tag.base as? Int } == [0, 1, 2])

    // Modifiers around a tagged view and around the view a tag is on; a view of another type by its accessibility
    // label, else by nothing.
    let wrapped = Group {
      Text("A").tag(1).padding(4)
      Text("B").padding(4).tag(2)
      Text("C").foregroundStyle(.red).tag(3).padding(2).opacity(0.5)
      Group { Text("D").tag(4) }
      Circle().fill(.red).frame(width: 8, height: 8).accessibilityLabel("Red").tag(5)
      Circle().fill(.blue).frame(width: 8, height: 8).tag(6)
      EmptyView()
    }.taggedOptions()
    #expect(wrapped.map { $0.tag.base as? Int } == [1, 2, 3, 4, 5, 6])
    #expect(wrapped.map(\.title) == ["A", "B", "C", "D", "Red", ""])

    @ViewBuilder
    func conditional(_ showFirst: Bool) -> some View {
      if showFirst {
        Text("E").tag(5)
      } else {
        Text("F").tag(6)
      }
    }
    #expect(conditional(true).taggedOptions().map(\.title) == ["E"])
    #expect(conditional(false).taggedOptions().map(\.title) == ["F"])

    @ViewBuilder
    func optional(_ value: Int?) -> some View {
      if let value {
        Text("G\(value)").tag(value)
      }
    }
    #expect(optional(7).taggedOptions().map { $0.tag.base as? Int } == [7])
    #expect(optional(nil).taggedOptions().isEmpty)
  }

  @Test
  func
    `tag values cast to the selection's type, to the type an optional selection wraps, and to nothing else`()
  {
    let one = TaggedOption(tag: AnyHashable(1), title: "One")
    #expect(one.selectionValue(as: Int.self) == 1)
    #expect(one.selectionValue(as: Int?.self) == .some(1))
    #expect(one.selectionValue(as: String.self) == nil)
    #expect(one.selectionValue(as: Double.self) == nil)

    let none = TaggedOption(tag: AnyHashable(String?.none), title: "None")
    #expect(none.selectionValue(as: String?.self) == .some(nil))
    #expect(none.selectionValue(as: String.self) == nil)

    let id = UUID()
    #expect(TaggedOption(tag: AnyHashable(id), title: "").selectionValue(as: UUID.self) == id)
    #expect(
      TaggedOption(tag: AnyHashable("chip"), title: "").selectionValue(as: String?.self) == "chip")
  }

  @Test func `tag lays its content out as the content is`() {
    let tagged = render(Text("Solo").tag(1).frame(width: 100, height: 40))
    let plain = render(Text("Solo").frame(width: 100, height: 40))
    #expect(tagged.ops.snapshot == plain.ops.snapshot)
    #expect(tagged.tree.children.map { $0.info.label } == ["Solo"])
  }

  @Test func `picker style defaults to the menu and each style resolves to how it draws`() {
    var env = EnvironmentValues()
    #expect(env.pickerStyle == .menu)
    #expect(AutomaticPickerStyle().resolved == .menu)
    #expect(MenuPickerStyle().resolved == .menu)
    #expect(SegmentedPickerStyle().resolved == .segmented)
    #expect(RadioGroupPickerStyle().resolved == .radioGroup)
    env.pickerStyle = .segmented
    #expect(env.pickerStyle == .segmented)
    let menu: any PickerStyle = .menu
    #expect(menu.resolved == .menu)
    #expect(menu is MenuPickerStyle)
  }

  @Test
  func
    `segmented picker updates the selection on click and with the arrow keys, and shows no label`()
    throws
  {
    let selection = SelectionBox(1)
    var mounted = render(
      Picker("Layout", selection: selection.binding) {
        Text("List").tag(0)
        Text("Grid").tag(1)
        Text("Column").tag(2)
      }
      .pickerStyle(.segmented))
    #expect(texts(in: mounted.ops) == ["List", "Grid", "Column"])
    let group = try #require(findNode(role: .group, label: "Layout", in: mounted.tree))
    #expect(group.info.value == "Grid")
    #expect(group.info.actions == [.focus])
    let rects = SequoiaSegmentedRenderer().segmentRects(count: 3, in: group.info.bounds)

    _ = mounted.click(at: center(of: rects[2]))
    #expect(selection.value == 2)
    #expect(findNode(role: .group, label: "Layout", in: mounted.tree)?.info.value == "Column")

    // Left and Right step, and stay, at the ends while the control has the focus.
    #expect(mounted.key(.tab))
    _ = mounted.render()
    #expect(hasFocusRing(in: mounted.ops, color: SequoiaTheme.light.colors.focusRing))
    #expect(mounted.key(.right))
    #expect(selection.value == 2)
    #expect(mounted.key(.left))
    #expect(selection.value == 1)
    #expect(mounted.key(.left))
    #expect(selection.value == 0)
    #expect(mounted.key(.left))
    #expect(selection.value == 0)

    // A selection that is no option's tag selects no segment; Right then picks the first and Left the last.
    selection.value = 7
    _ = mounted.readTree()
    #expect(findNode(role: .group, label: "Layout", in: mounted.tree)?.info.value == nil)
    #expect(squircles(of: SequoiaTheme.light.colors.segmentedSelectedFill, in: mounted.ops).isEmpty)
    #expect(mounted.key(.right))
    #expect(selection.value == 0)
    selection.value = 7
    _ = mounted.readTree()
    #expect(mounted.key(.left))
    #expect(selection.value == 2)
  }

  @Test
  func
    `radioGroup picker shows its label over the options and updates the selection on click and with the arrow keys`()
    throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.radioGroup, selection: selection.binding))
    #expect(texts(in: mounted.ops) == ["Flavor"] + flavorTitles)
    let group = try #require(findNode(role: .group, label: "Flavor", in: mounted.tree))
    #expect(group.info.value == "Chocolate")
    let label = try #require(findNode(role: .staticText, label: "Flavor", in: mounted.tree))
    #expect(label.info.bounds.maxY <= group.info.bounds.y)
    #expect(label.info.bounds.x == group.info.bounds.x)
    let rects = SequoiaRadioGroupRenderer().optionRects(
      of: flavorTitles.map { SequoiaRadioOption(id: $0, label: $0) }, axis: .vertical, spacing: 6,
      in: group.info.bounds, textMeasurer: FixedWidthTextMeasurer())

    _ = mounted.click(at: center(of: rects[1]))
    #expect(selection.value == "vanilla")
    #expect(findNode(role: .group, label: "Flavor", in: mounted.tree)?.info.value == "Vanilla")

    // The arrow keys step through the options, wrapping at the ends.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.down))
    #expect(selection.value == "berry")
    #expect(mounted.key(.down))
    #expect(selection.value == "chip")
    #expect(mounted.key(.up))
    #expect(selection.value == "berry")
    #expect(mounted.key(.right))
    #expect(selection.value == "chip")
  }

  @Test
  func
    `menu picker opens its list under the button on click, picks a row, and closes on Escape and on an outside press`()
    throws
  {
    let selection = SelectionBox("chip")
    let presses = SelectionBox(0)
    var mounted = render(
      VStack(spacing: 12) {
        Button("Outside") { presses.value += 1 }
        flavorPicker(.menu, selection: selection.binding)
      })
    let accent = SequoiaTheme.light.colors.accent
    let button = try #require(popupButton(in: mounted.tree))
    let outside = try #require(findNode(role: .button, label: "Outside", in: mounted.tree))
    #expect(button.info.value == "Chocolate")
    #expect(button.info.actions == [.press, .focus])
    #expect(openList(in: mounted.tree) == nil)
    #expect(texts(in: mounted.ops) == ["Outside", "Flavor", "Chocolate"])
    let closedNodeCount = mounted.graph.mountedNodeCount(for: mounted.surface)

    // A click opens the list: under the button, 6 pt under its bottom edge, as wide as it and starting where it
    // starts; the selected row on the accent color, with its checkmark, and each row a button of its own.
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(openList(in: mounted.tree))
    #expect(mounted.graph.mountedNodeCount(for: mounted.surface) > closedNodeCount)
    #expect(nearlyEqual(list.info.bounds.x, button.info.bounds.x))
    #expect(nearlyEqual(list.info.bounds.width, button.info.bounds.width))
    #expect(
      nearlyEqual(list.info.bounds.y, button.info.bounds.maxY + PresentationMetrics.popoverSpacing))
    #expect(nearlyEqual(list.info.bounds.height, listVerticalInset * 2 + regularRowHeight * 3))
    #expect(list.children.map(\.info.label) == ["popover"] + flavorTitles)
    #expect(list.children.map(\.info.value) == [nil, "selected", nil, nil])
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 0)
    #expect(texts(in: mounted.ops) == ["Outside", "Flavor", "Chocolate"] + flavorTitles)
    #expect(backdropBlurs(in: mounted.ops).map(\.rect) == [list.info.bounds])
    #expect(blurShadowFrames(in: mounted.ops).contains(list.info.bounds))
    #expect(
      squircles(of: accent, in: mounted.ops)
        == [
          Rect(
            x: list.info.bounds.x + 4, y: list.info.bounds.y + listVerticalInset,
            width: list.info.bounds.width - 8, height: regularRowHeight)
        ])
    // Two bars make the chevron of the button and two the checkmark of the selected row.
    #expect(rotateDegrees(in: mounted.ops) == [-135, -45, 45, -45])

    // Pressing the second row moves the highlight to it, in the pressed accent color while the button is held;
    // releasing there picks it and closes the list.
    let vanilla = rowCenter(1, of: 3, in: list.info.bounds)
    _ = mounted.press(at: vanilla)
    #expect(
      squircles(of: SequoiaTheme.light.colors.accentPressed, in: mounted.ops).map(\.y)
        == [list.info.bounds.y + listVerticalInset + regularRowHeight])
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 1)
    #expect(selection.value == "chip")
    mounted.rawUp(at: vanilla, timestamp: 1.1)
    #expect(selection.value == "vanilla")
    _ = mounted.readTree()
    #expect(openList(in: mounted.tree) == nil)
    #expect(popupButton(in: mounted.tree)?.info.value == "Vanilla")
    #expect(mounted.graph.mountedNodeCount(for: mounted.surface) == closedNodeCount)
    #expect(texts(in: mounted.ops) == ["Outside", "Flavor", "Vanilla"])

    // Escape closes the list without a pick.
    _ = mounted.click(at: center(of: button.info.bounds))
    #expect(openList(in: mounted.tree) != nil)
    #expect(mounted.key(.escape))
    _ = mounted.readTree()
    #expect(openList(in: mounted.tree) == nil)
    #expect(selection.value == "vanilla")

    // A press outside the list closes it, and nothing else sees the press.
    _ = mounted.click(at: center(of: button.info.bounds))
    #expect(openList(in: mounted.tree) != nil)
    let outsideActions = mounted.rawDown(at: center(of: outside.info.bounds), timestamp: 2)
    #expect(outsideActions.isEmpty)
    _ = mounted.readTree()
    #expect(openList(in: mounted.tree) == nil)
    mounted.rawUp(at: center(of: outside.info.bounds), timestamp: 2.1)
    _ = mounted.render()
    #expect(presses.value == 0)
    #expect(selection.value == "vanilla")

    // The popup button itself is outside the open list: clicking it closes the list instead of opening it again.
    _ = mounted.click(at: center(of: button.info.bounds))
    #expect(openList(in: mounted.tree) != nil)
    let buttonActions = mounted.rawDown(at: center(of: button.info.bounds), timestamp: 3)
    #expect(buttonActions.isEmpty)
    mounted.rawUp(at: center(of: button.info.bounds), timestamp: 3.1)
    _ = mounted.readTree()
    #expect(openList(in: mounted.tree) == nil)
    #expect(selection.value == "vanilla")
  }

  @Test
  func
    `menu picker opens with Space or Return, Tab moves the focus into the list, arrows move the highlight and Return picks`()
    throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.menu, selection: selection.binding))
    let accent = SequoiaTheme.light.colors.accent
    let focusRing = SequoiaTheme.light.colors.focusRing
    let button = try #require(popupButton(in: mounted.tree))

    // Tab focuses the popup button and Return opens the list.
    #expect(mounted.key(.tab))
    _ = mounted.render()
    #expect(hasFocusRing(in: mounted.ops, color: focusRing))
    #expect(mounted.key(.enter))
    let list = try #require(openList(in: mounted.readTree()))
    #expect(
      nearlyEqual(list.info.bounds.y, button.info.bounds.maxY + PresentationMetrics.popoverSpacing))

    // While the list is open it is the surface's only focusable control: Tab moves the focus into it, and the arrow
    // keys move the highlight from row to row, wrapping at the ends; Home and End go to the first and the last row.
    #expect(mounted.graph.focusedID(for: mounted.surface) == nil)
    #expect(mounted.key(.tab))
    let listFocus = try #require(mounted.graph.focusedID(for: mounted.surface))
    #expect(mounted.key(.down))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 1)
    #expect(
      squircles(of: accent, in: mounted.ops).map(\.y)
        == [list.info.bounds.y + listVerticalInset + regularRowHeight])
    #expect(mounted.key(.up))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 0)
    #expect(mounted.key(.up))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 2)
    #expect(mounted.key(.home))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 0)
    #expect(mounted.key(.end))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list.info.bounds) == 2)
    #expect(mounted.graph.focusedID(for: mounted.surface) == listFocus)
    #expect(selection.value == "chip")

    // Return picks the highlighted row and closes the list.
    #expect(mounted.key(.enter))
    #expect(selection.value == "berry")
    #expect(openList(in: mounted.readTree()) == nil)
    #expect(popupButton(in: mounted.tree)?.info.value == "Strawberry")

    // Space opens the list as well, and Escape closes it.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.space))
    let reopened = try #require(openList(in: mounted.readTree()))
    #expect(highlightedRow(in: mounted.ops, list: reopened.info.bounds) == 2)
    #expect(
      nearlyEqual(
        reopened.info.bounds.y, button.info.bounds.maxY + PresentationMetrics.popoverSpacing))
    #expect(mounted.key(.escape))
    #expect(openList(in: mounted.readTree()) == nil)
    #expect(selection.value == "berry")

    // With the list closed, Up and Down on the focused button pick the previous and the next option, wrapping.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.down))
    #expect(selection.value == "chip")
    #expect(mounted.key(.up))
    #expect(selection.value == "berry")
    #expect(openList(in: mounted.readTree()) == nil)
  }

  @Test
  func
    `menu picker shows no title where no option's tag equals the selection, and Up and Down then pick the last and the first`()
    throws
  {
    let selection = SelectionBox("mint")
    var mounted = render(flavorPicker(.menu, selection: selection.binding))
    let button = try #require(popupButton(in: mounted.tree))
    #expect(button.info.value == nil)
    #expect(texts(in: mounted.ops) == ["Flavor"])
    // The button keeps the width of the widest option.
    let matched = render(flavorPicker(.menu, selection: SelectionBox("chip").binding))
    #expect(button.info.bounds.width == popupButton(in: matched.tree)?.info.bounds.width)

    #expect(mounted.key(.tab))
    #expect(mounted.key(.up))
    #expect(selection.value == "berry")
    selection.value = "mint"
    _ = mounted.readTree()
    #expect(mounted.key(.down))
    #expect(selection.value == "chip")
    #expect(popupButton(in: mounted.readTree())?.info.value == "Chocolate")
  }

  @Test func `automatic picker style draws the menu`() throws {
    let selection = SelectionBox("chip")
    var automatic = render(Picker("Flavor", selection: selection.binding, content: flavorOptions))
    let menu = render(flavorPicker(.menu, selection: SelectionBox("chip").binding))
    #expect(automatic.ops.snapshot == menu.ops.snapshot)
    let button = try #require(popupButton(in: automatic.tree))
    _ = automatic.click(at: center(of: button.info.bounds))
    #expect(openList(in: automatic.tree) != nil)
    #expect(selection.value == "chip")
  }

  @Test
  func
    `menu picker places its list above the button, ending 6 pt over its top edge, where it would leave the surface below`()
    throws
  {
    let size = Size(width: 240, height: 120)
    var mounted = render(
      VStack {
        Spacer()
        flavorPicker(.menu, selection: SelectionBox("chip").binding)
      },
      size: size)
    let button = try #require(popupButton(in: mounted.tree))
    #expect(nearlyEqual(button.info.bounds.maxY, size.height))

    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(openList(in: mounted.tree))
    #expect(
      nearlyEqual(list.info.bounds.maxY, button.info.bounds.y - PresentationMetrics.popoverSpacing))
    #expect(nearlyEqual(list.info.bounds.x, button.info.bounds.x))
    #expect(nearlyEqual(list.info.bounds.width, button.info.bounds.width))
  }

  @Test func `picker accessibility names the label and the current option in every style`() throws {
    let segmented = render(flavorPicker(.segmented, selection: SelectionBox("chip").binding))
    let radio = render(flavorPicker(.radioGroup, selection: SelectionBox("chip").binding))
    let menu = render(flavorPicker(.menu, selection: SelectionBox("chip").binding))
    #expect(findNode(role: .group, label: "Flavor", value: "Chocolate", in: segmented.tree) != nil)
    #expect(findNode(role: .group, label: "Flavor", value: "Chocolate", in: radio.tree) != nil)
    let inline = render(flavorPicker(.inline, selection: SelectionBox("chip").binding))
    #expect(findNode(role: .group, label: "Flavor", value: "Chocolate", in: inline.tree) != nil)
    let button = try #require(popupButton(in: menu.tree))
    #expect(button.info.role == .button)
    #expect(button.info.label == "Flavor")
    #expect(button.info.value == "Chocolate")
    #expect(button.info.actions == [.press, .focus])

    // Where no option's tag equals the selection, no style has a current value.
    let mint = SelectionBox("mint").binding
    let unmatchedSegmented = render(flavorPicker(.segmented, selection: mint))
    let unmatchedRadio = render(flavorPicker(.radioGroup, selection: mint))
    let unmatchedMenu = render(flavorPicker(.menu, selection: mint))
    let unmatchedInline = render(flavorPicker(.inline, selection: mint))
    #expect(findNode(role: .group, label: "Flavor", value: nil, in: unmatchedInline.tree) != nil)
    #expect(findNode(role: .group, label: "Flavor", value: nil, in: unmatchedSegmented.tree) != nil)
    #expect(findNode(role: .group, label: "Flavor", value: nil, in: unmatchedRadio.tree) != nil)
    #expect(popupButton(in: unmatchedMenu.tree)?.info.value == nil)
  }

  @Test
  func
    `menu picker draws the popup button and the open list in Sequoia layers, differently in Light and Dark`()
    throws
  {
    var snapshots: [String] = []
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = theme.colorScheme
      var mounted = render(
        flavorPicker(.menu, selection: SelectionBox("chip").binding).sequoiaTheme(theme))
      let button = try #require(popupButton(in: mounted.tree))
      let frame = button.info.bounds
      let ops = mounted.ops

      // The button: the chrome `SequoiaButtonRenderer` draws for a bordered button, its shadow, fill and hairline,
      // the title in the label color at the control's padding, and a chevron of two accent-colored bars in the
      // checkmark column at the button's trailing edge.
      let chrome = SequoiaButtonRenderer().render(
        title: "", style: .bordered, size: .regular, state: .normal, frame: frame, theme: theme,
        textMeasurer: FixedWidthTextMeasurer()
      )
      .drawOps
      let buttonOps = Array(ops.drop(while: { !isText($0, titled: "Flavor") }).dropFirst())
      #expect(Array(buttonOps.prefix(chrome.count)) == chrome, "\(scheme)")
      #expect(blurShadowFrames(in: ops) == [frame], "\(scheme)")
      #expect(texts(in: ops) == ["Flavor", "Chocolate"], "\(scheme)")
      #expect(colors(of: "Chocolate", in: ops) == [theme.colors.labelPrimary], "\(scheme)")
      let title = try #require(textOp("Chocolate", in: ops), "\(scheme)")
      #expect(title.point.x == frame.x + regularPadding, "\(scheme)")
      #expect(title.width == frame.width - regularPadding * 2 - 14, "\(scheme)")
      // The chevron's legs run from its point, half a point and a half up from the button's bottom padding, up and
      // out to the two top corners of its box.
      let chevron = SequoiaGlyphs.chevron(
        in: Rect(
          x: frame.maxX - regularPadding - 6, y: frame.y + (regularRowHeight - 3.75) / 2, width: 6,
          height: 3.75),
        direction: .down, color: theme.colors.accent, thickness: 1.5)
      #expect(Array(buttonOps.suffix(chevron.count)) == chevron, "\(scheme)")
      #expect(roundedRectFills(of: theme.colors.accent, in: ops).count == 2, "\(scheme)")
      #expect(rotateDegrees(in: ops) == [-135, -45], "\(scheme)")

      // The open list: the popover material's shadow, blur and hairline around the list, a row per option, the
      // selected row on the accent color with its text and checkmark in the on-accent color.
      _ = mounted.click(at: center(of: frame))
      let list = try #require(openList(in: mounted.tree))
      let material = SequoiaMaterialSurface().style(for: .popover, theme: theme)
      let blur = BackdropBlur(
        rect: list.info.bounds, radius: theme.radii.panel, sigma: material.sigma,
        tint: material.tint)
      #expect(backdropBlurs(in: mounted.ops) == [blur], "\(scheme)")
      #expect(blurShadowFrames(in: mounted.ops).last == list.info.bounds, "\(scheme)")
      #expect(texts(in: mounted.ops) == ["Flavor", "Chocolate"] + flavorTitles, "\(scheme)")
      let onAccent = theme.colors.labelOnAccent
      let titleColors = colors(of: "Chocolate", in: mounted.ops)
      #expect(titleColors == [theme.colors.labelPrimary, onAccent], "\(scheme)")
      #expect(colors(of: "Vanilla", in: mounted.ops) == [theme.colors.labelPrimary], "\(scheme)")
      #expect(squircles(of: theme.colors.accent, in: mounted.ops).count == 1, "\(scheme)")
      #expect(rotateDegrees(in: mounted.ops) == [-135, -45, 45, -45], "\(scheme)")
      // The checkmark's two bars are the on-accent color, as they are on the highlighted selected row.
      #expect(roundedRectFills(of: onAccent, in: mounted.ops).count == 2, "\(scheme)")
      snapshots.append(mounted.ops.snapshot)
    }
    #expect(snapshots[0] != snapshots[1])
  }

  @Test
  func
    `the popup button's title and each row's of its list have their capitals centered in their row, by the graph's measurer`()
    throws
  {
    // A measurer whose lines are 26 pt tall at 13 pt, where the default's are 17: the button and each row of the
    // list put a title's capitals in their middle by what the graph's measurer says of them, not by a line height of
    // their own.
    let measurer = FixedWidthTextMeasurer(lineHeightFactor: 2)
    let theme = SequoiaTheme.light
    let metrics = theme.metrics(for: .regular)
    let style = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: theme.colors.labelPrimary)
    var mounted = render(
      flavorPicker(.menu, selection: SelectionBox("chip").binding), textMeasurer: measurer)
    let button = try #require(popupButton(in: mounted.tree)).info.bounds
    #expect(
      textPoints(of: "Chocolate", in: mounted.ops).map(\.y)
        == [
          centeredTitleY(
            "Chocolate", style: style, top: button.y, height: button.height, measurer: measurer)
        ])

    // The list's rows start `listVerticalInset` under its top, each as tall as the control; the selected one's title
    // is the button's too, drawn before the list.
    _ = mounted.click(at: center(of: button))
    let list = try #require(openList(in: mounted.tree)).info.bounds
    for (index, title) in flavorTitles.enumerated() {
      let rowMinY = list.y + listVerticalInset + Double(index) * regularRowHeight
      let points = textPoints(of: title, in: mounted.ops)
      #expect(points.count == (title == "Chocolate" ? 2 : 1), "\(title)")
      let last = try #require(points.last)
      #expect(
        nearlyEqual(
          last.y,
          centeredTitleY(
            title, style: style, top: rowMinY, height: regularRowHeight, measurer: measurer)),
        "\(title)")
    }
    // What tells the measurer apart: by this one a title of a 22 pt row starts 2 pt above the row's top, its
    // capitals 9.458 pt high over a first baseline 17.729 pt down; by the default's it starts 2.5 pt below it.
    #expect(
      centeredTitleY(
        "Chocolate", style: style, top: 0, height: 22, measurer: FixedWidthTextMeasurer()
      ) == 2.5)
  }

  @Test
  func
    `picker with an optional selection takes tags of the wrapped type and of the optional itself`()
    throws
  {
    let selection = SelectionBox<String?>(nil)
    var segmented = render(
      Picker("Flavor", selection: selection.binding, content: optionalOptions)
        .pickerStyle(.segmented))
    let group = try #require(findNode(role: .group, label: "Flavor", in: segmented.tree))
    // A nil selection is the tag of "None", so that option is the current one.
    #expect(group.info.value == "None")
    let rects = SequoiaSegmentedRenderer().segmentRects(count: 2, in: group.info.bounds)
    _ = segmented.click(at: center(of: rects[1]))
    #expect(selection.value == "chip")
    let afterChip = segmented.readTree()
    #expect(findNode(role: .group, label: "Flavor", in: afterChip)?.info.value == "Chocolate")
    _ = segmented.click(at: center(of: rects[0]))
    #expect(selection.value == nil)

    let radio = SelectionBox<String?>(nil)
    var radioMounted = render(
      Picker("Flavor", selection: radio.binding, content: optionalOptions).pickerStyle(.radioGroup))
    let radioGroup = try #require(findNode(role: .group, label: "Flavor", in: radioMounted.tree))
    let radioRects = SequoiaRadioGroupRenderer().optionRects(
      of: ["None", "Chocolate"].map { SequoiaRadioOption(id: $0, label: $0) }, axis: .vertical,
      spacing: 6, in: radioGroup.info.bounds, textMeasurer: FixedWidthTextMeasurer())
    _ = radioMounted.click(at: center(of: radioRects[1]))
    #expect(radio.value == "chip")

    let menu = SelectionBox<String?>(nil)
    var menuMounted = render(
      Picker("Flavor", selection: menu.binding, content: optionalOptions).pickerStyle(.menu))
    #expect(popupButton(in: menuMounted.tree)?.info.value == "None")
    #expect(menuMounted.key(.tab))
    #expect(menuMounted.key(.down))
    #expect(menu.value == "chip")
    #expect(popupButton(in: menuMounted.readTree())?.info.value == "Chocolate")
  }

  @Test func `disabled menu picker takes no click, key or focus and names no action`() throws {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.menu, selection: selection.binding).disabled(true))
    let theme = SequoiaTheme.light
    let button = try #require(popupButton(in: mounted.tree))
    #expect(button.info.actions.isEmpty)
    _ = mounted.click(at: center(of: button.info.bounds))
    #expect(openList(in: mounted.tree) == nil)
    #expect(!mounted.key(.tab))
    #expect(selection.value == "chip")
    #expect(colors(of: "Chocolate", in: mounted.ops) == [theme.colors.labelDisabled])
    // Its chrome is a bordered button's disabled one, and its chevron's two bars the disabled label color.
    let chrome = SequoiaButtonRenderer().render(
      title: "", style: .bordered, size: .regular, state: .disabled, frame: button.info.bounds,
      theme: theme, textMeasurer: FixedWidthTextMeasurer()
    )
    .drawOps
    let buttonOps = Array(mounted.ops.drop(while: { !isText($0, titled: "Flavor") }).dropFirst())
    #expect(Array(buttonOps.prefix(chrome.count)) == chrome)
    #expect(roundedRectFills(of: theme.colors.labelDisabled, in: mounted.ops).count == 2)
  }

  @Test func `menu picker follows the control size of its environment`() throws {
    let small = SelectionBox("chip").binding
    var mounted = render(flavorPicker(.menu, selection: small).controlSize(.small))
    let button = try #require(popupButton(in: mounted.tree))
    #expect(button.info.bounds.height == smallRowHeight)
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(openList(in: mounted.tree))
    #expect(
      nearlyEqual(list.info.bounds.y, button.info.bounds.maxY + PresentationMetrics.popoverSpacing))
    #expect(nearlyEqual(list.info.bounds.height, listVerticalInset * 2 + smallRowHeight * 3))
    #expect(nearlyEqual(list.info.bounds.width, button.info.bounds.width))
  }

  @Test
  func `an open picker list survives its options shrinking, and the arrows come back to an option`()
    throws
  {
    let selection = SelectionBox("chip")
    let options = OptionToggle()
    var mounted = render(ShrinkingPicker(options: options, selection: selection.binding))
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(mounted.popover).info.bounds
    #expect(mounted.key(.tab))
    // Down twice highlights the last option, Strawberry at index 2.
    #expect(mounted.key(.down))
    #expect(mounted.key(.down))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 2)
    // Strawberry goes: the highlighted index is past the options now.
    options.includeThird = false
    _ = mounted.readTree()
    #expect(mounted.popover != nil)
    #expect(mounted.key(.enter))
    #expect(selection.value == "chip")
    // Down wraps to the first option, and Enter picks it.
    #expect(mounted.key(.down))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 0)
    #expect(mounted.key(.enter))
    #expect(selection.value == "chip")
    _ = mounted.readTree()
    #expect(mounted.popover == nil)
  }

  @Test
  func
    `the popover of an open picker list is as tall as the list, and a press just under its rows dismisses it`()
    throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.menu, selection: selection.binding))
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let popover = try #require(mounted.popover)
    // The list alone: three rows and the inset above and under them, with nothing unseen under it.
    #expect(popover.info.bounds.height == listVerticalInset * 2 + regularRowHeight * 3)
    // A press just under the rows is outside the popover: it dismisses the list and picks nothing.
    let under = Point(x: popover.info.bounds.x + 5, y: popover.info.bounds.maxY + 1)
    _ = mounted.click(at: under)
    #expect(mounted.popover == nil)
    #expect(selection.value == "chip")
  }

  @Test
  func `the picker list opens under the button where only its rows fit under it`() throws {
    // The button ends at 108 pt; under it the list needs 6 pt of spacing and 76 pt of rows, which fit in the 184 pt
    // the surface leaves, where a band under the rows would not.
    var mounted = render(
      VStack(spacing: 0) {
        Color.clear.frame(height: 86)
        flavorPicker(.menu, selection: SelectionBox("chip").binding)
      })
    let button = try #require(popupButton(in: mounted.tree))
    #expect(nearlyEqual(button.info.bounds.maxY, 108))
    _ = mounted.click(at: center(of: button.info.bounds))
    let popover = try #require(mounted.popover)
    #expect(
      nearlyEqual(
        popover.info.bounds.y, button.info.bounds.maxY + PresentationMetrics.popoverSpacing))
  }

  @Test
  func
    `a disabled option of a menu picker is drawn disabled, takes no click, key or hover, and the arrows skip it`()
    throws
  {
    let selection = SelectionBox("chip")
    let theme = SequoiaTheme.light
    var mounted = render(
      Picker("Flavor", selection: selection.binding) {
        Text("Chocolate").tag("chip")
        Text("Vanilla").tag("vanilla").disabled(true)
        Text("Strawberry").tag("berry")
      }.pickerStyle(.menu))
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(mounted.popover).info.bounds
    #expect(colors(of: "Vanilla", in: mounted.ops) == [theme.colors.labelDisabled])
    #expect(colors(of: "Chocolate", in: mounted.ops).last == theme.colors.labelOnAccent)
    let vanilla = try #require(findNode(role: .button, label: "Vanilla", in: mounted.tree))
    #expect(vanilla.info.actions.isEmpty)
    // Hovering Vanilla leaves the highlight on the selected Chocolate.
    _ = mounted.move(to: center(of: vanilla.info.bounds))
    #expect(highlightedRow(in: mounted.ops, list: list) == 0)
    // Clicking Vanilla picks nothing and leaves the list open.
    _ = mounted.click(at: center(of: vanilla.info.bounds))
    #expect(selection.value == "chip")
    #expect(mounted.popover != nil)
    // The arrows skip Vanilla: Down goes to Strawberry, Up back to Chocolate, Home and End to the first and the last.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.down))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 2)
    #expect(mounted.key(.up))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 0)
    #expect(mounted.key(.end))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 2)
    #expect(mounted.key(.home))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 0)
  }

  @Test
  func
    `a disabled option of a segmented picker and of a radio group picker takes no click, is drawn disabled, and the arrows skip it`()
    throws
  {
    let theme = SequoiaTheme.light
    @MainActor
    @ViewBuilder
    func options() -> some View {
      Text("Chocolate").tag("chip")
      Text("Vanilla").tag("vanilla").disabled(true)
      Text("Strawberry").tag("berry")
    }
    let segmentedSelection = SelectionBox("chip")
    var segmented = render(
      Picker("Flavor", selection: segmentedSelection.binding, content: options).pickerStyle(
        .segmented))
    let group = try #require(findNode(role: .group, label: "Flavor", in: segmented.tree))
    let rects = SequoiaSegmentedRenderer().segmentRects(count: 3, in: group.info.bounds)
    #expect(colors(of: "Vanilla", in: segmented.ops) == [theme.colors.labelDisabled])
    _ = segmented.click(at: center(of: rects[1]))
    #expect(segmentedSelection.value == "chip")
    // Right steps over Vanilla to Strawberry, and Left back over it to Chocolate.
    #expect(segmented.key(.tab))
    #expect(segmented.key(.right))
    #expect(segmentedSelection.value == "berry")
    #expect(segmented.key(.left))
    #expect(segmentedSelection.value == "chip")

    let radioSelection = SelectionBox("chip")
    var radio = render(
      Picker("Flavor", selection: radioSelection.binding, content: options).pickerStyle(.radioGroup)
    )
    let radioGroup = try #require(findNode(role: .group, label: "Flavor", in: radio.tree))
    let radioRects = SequoiaRadioGroupRenderer().optionRects(
      of: ["Chocolate", "Vanilla", "Strawberry"].map { SequoiaRadioOption(id: $0, label: $0) },
      axis: .vertical, spacing: 6, in: radioGroup.info.bounds,
      textMeasurer: FixedWidthTextMeasurer())
    _ = radio.click(at: center(of: radioRects[1]))
    #expect(radioSelection.value == "chip")
    #expect(radio.key(.tab))
    #expect(radio.key(.down))
    #expect(radioSelection.value == "berry")
    #expect(colors(of: "Vanilla", in: radio.ops) == [theme.colors.labelDisabled])
  }

  @Test
  func `a picker reads the title of a modified Text label for accessibility`() throws {
    @MainActor
    func labeledPicker() -> some View {
      Picker(selection: SelectionBox("chip").binding) {
        Text("Chocolate").tag("chip")
      } label: {
        Text("Flavor").foregroundStyle(SequoiaTheme.light.colors.destructive)
      }
    }
    let menu = render(labeledPicker().pickerStyle(.menu))
    #expect(popupButton(in: menu.tree)?.info.label == "Flavor")
    let segmented = render(labeledPicker().pickerStyle(.segmented))
    #expect(findNode(role: .group, label: "Flavor", in: segmented.tree) != nil)
    let radio = render(labeledPicker().pickerStyle(.radioGroup))
    #expect(findNode(role: .group, label: "Flavor", in: radio.tree) != nil)
  }

  @Test func `a Divider in the content of a Picker is passed over`() throws {
    let selection = SelectionBox("chip")
    @MainActor
    @ViewBuilder
    func options() -> some View {
      Divider()
      Text("Chocolate").tag("chip")
      Divider()
      Text("Vanilla").tag("vanilla")
    }
    let tagged = options().taggedOptions()
    #expect(tagged.map(\.title) == ["Chocolate", "Vanilla"])
    var mounted = render(
      Picker("Flavor", selection: selection.binding, content: options).pickerStyle(.menu))
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    #expect(texts(in: mounted.ops) == ["Flavor", "Chocolate", "Chocolate", "Vanilla"])
  }

  @Test
  func `an open picker list of 200 options is bounded to the surface`() throws {
    var mounted = render(
      Picker("Flavor", selection: SelectionBox(0).binding) {
        ForEach(0..<200) { Text("Option \($0)").tag($0) }
      }.pickerStyle(.menu))
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let popover = try #require(mounted.popover)
    // The surface is 200 pt tall; the list is held 8 pt inside its edges: 184 pt at most.
    #expect(popover.info.bounds.height == 184)
    #expect(popover.info.bounds.maxY <= pickerSize.height - PresentationMetrics.surfaceInset)
    #expect(mounted.graph.mountedNodeCount(for: mounted.surface) > 200)
  }

  @Test
  func
    `the rows of an open picker list highlight on hover, wrap at the ends, take Home and End, and Space picks`()
    throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.menu, selection: selection.binding))
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(mounted.popover).info.bounds
    // Hovering a row highlights it, and hovering a row that is not there leaves the highlight where it was.
    _ = mounted.move(to: rowCenter(2, of: 3, in: list))
    #expect(highlightedRow(in: mounted.ops, list: list) == 2)
    // The arrows wrap over the rows; Home and End go to the first and the last; Space picks the highlighted one.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.down))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 0)
    #expect(mounted.key(.up))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 2)
    #expect(mounted.key(.home))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 0)
    #expect(mounted.key(.end))
    _ = mounted.render()
    #expect(highlightedRow(in: mounted.ops, list: list) == 2)
    #expect(mounted.key(.space))
    #expect(selection.value == "berry")
    _ = mounted.readTree()
    #expect(mounted.popover == nil)
  }

  @Test
  func
    `pressing a row and releasing over another picks that one, and releasing outside the list picks nothing`()
    throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.menu, selection: selection.binding))
    let theme = SequoiaTheme.light
    let button = try #require(popupButton(in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(mounted.popover).info.bounds
    // The highlight follows the pointer from the pressed Chocolate to Vanilla, in the plain accent color on a row
    // other than the pressed one; released there, Vanilla is picked.
    _ = mounted.rawDown(at: rowCenter(0, of: 3, in: list), timestamp: 1)
    _ = mounted.move(to: rowCenter(1, of: 3, in: list))
    #expect(
      squircles(of: theme.colors.accent, in: mounted.ops).map(\.y)
        == [list.y + listVerticalInset + regularRowHeight])
    #expect(squircles(of: theme.colors.accentPressed, in: mounted.ops).isEmpty)
    mounted.rawUp(at: rowCenter(1, of: 3, in: list), timestamp: 1.1)
    #expect(selection.value == "vanilla")
    _ = mounted.readTree()
    #expect(mounted.popover == nil)

    // Released outside the list, over the button, nothing is picked and the list stays open.
    let buttonAfter = try #require(popupButton(in: mounted.tree)).info.bounds
    _ = mounted.click(at: center(of: buttonAfter))
    let openList = try #require(mounted.popover).info.bounds
    _ = mounted.rawDown(at: rowCenter(0, of: 3, in: openList), timestamp: 2)
    _ = mounted.move(to: center(of: buttonAfter))
    #expect(squircles(of: theme.colors.accentPressed, in: mounted.ops).isEmpty)
    #expect(squircles(of: theme.colors.accent, in: mounted.ops).isEmpty)
    mounted.rawUp(at: center(of: buttonAfter), timestamp: 2.1)
    #expect(selection.value == "vanilla")
    #expect(mounted.popover != nil)
  }

  @Test
  func
    `the popup button is a Sequoia bordered button with one chevron, and the list's checkmark is the shared glyph`()
    throws
  {
    let theme = SequoiaTheme.light
    let measurer = FixedWidthTextMeasurer()
    var mounted = render(flavorPicker(.menu, selection: SelectionBox("chip").binding))
    let frame = try #require(popupButton(in: mounted.tree)).info.bounds
    // The button's ops are those after the label's text: the chrome a bordered button draws, its title, one chevron.
    let buttonOps = Array(mounted.ops.drop(while: { !isText($0, titled: "Flavor") }).dropFirst())
    let chrome = SequoiaButtonRenderer().render(
      title: "", style: .bordered, size: .regular, state: .normal, frame: frame, theme: theme,
      textMeasurer: measurer
    )
    .drawOps
    #expect(Array(buttonOps.prefix(chrome.count)) == chrome)
    let rest = Array(buttonOps.dropFirst(chrome.count))
    let chevronBox = Rect(
      x: frame.maxX - regularPadding - 6, y: frame.y + (regularRowHeight - 3.75) / 2, width: 6,
      height: 3.75)
    let chevron = SequoiaGlyphs.chevron(
      in: chevronBox, direction: .down, color: theme.colors.accent, thickness: 1.5)
    #expect(Array(rest.suffix(chevron.count)) == chevron)
    let titleStyle = TextStyle(
      families: theme.typography.families, size: theme.metrics(for: .regular).fontSize,
      weight: .regular, color: theme.colors.labelPrimary)
    #expect(
      rest.first
        == .text(
          "Chocolate", titleStyle,
          at: Point(
            x: frame.x + regularPadding,
            y: frame.y
              + centeredTitleY(
                "Chocolate", style: titleStyle, top: 0, height: regularRowHeight, measurer: measurer
              )),
          width: frame.width - regularPadding * 2 - 14))
    #expect(rest.count == 1 + chevron.count)

    // The selected row's checkmark is the shared glyph, on the accent color.
    _ = mounted.click(at: center(of: frame))
    let list = try #require(mounted.popover).info.bounds
    let row = rowRect(0, of: 3, in: list)
    let checkmark = SequoiaGlyphs.checkmark(
      in: Rect(x: row.x + regularPadding, y: row.y + (row.height - 12) / 2, width: 12, height: 12),
      color: theme.colors.labelOnAccent, lineWidth: max(1.3, 12 * 0.13))
    #expect(containsSlice(checkmark, in: mounted.ops))
    #expect(roundedRectFills(of: theme.colors.labelOnAccent, in: mounted.ops).count == 2)
    #expect(rotateDegrees(in: mounted.ops) == [-135, -45, 45, -45])
  }
}

/// Whether `op` is the `.text` op drawing `string`.
private func isText(_ op: DrawOp, titled string: String) -> Bool {
  if case .text(let drawn, _, _, _) = op { return drawn == string }
  return false
}

/// Whether `ops` holds the ops of `slice` one after another.
private func containsSlice(_ slice: [DrawOp], in ops: [DrawOp]) -> Bool {
  guard slice.count <= ops.count else { return false }
  return (0...(ops.count - slice.count)).contains { Array(ops[$0..<($0 + slice.count)]) == slice }
}

/// Options of which the second cannot be picked.
@MainActor
private func fourOptions() -> some View {
  Group {
    Text("One").tag("1")
    Text("Two").tag("2").disabled(true)
    Text("Three").tag("3")
    Text("Four").tag("4")
  }
}

extension PickerTests {
  @Test func `an inline picker is named for its label, shown or hidden`() {
    for hidden in [false, true] {
      let picker = flavorPicker(.inline, selection: SelectionBox("chip").binding)
      let mounted =
        hidden ? render(picker.labelsHidden()) : render(picker)
      #expect(
        findNode(role: .group, label: "Flavor", value: "Chocolate", in: mounted.tree) != nil,
        "hidden: \(hidden)")
    }
  }

  @Test func `a disabled inline picker draws its rows disabled and offers no action`() throws {
    let mounted = render(
      flavorPicker(.inline, selection: SelectionBox("chip").binding).disabled(true))
    for title in flavorTitles {
      let row = try #require(findNode(role: .button, label: title, in: mounted.tree))
      #expect(row.info.actions.isEmpty)
      #expect(colors(of: title, in: mounted.ops) == [SequoiaTheme.light.colors.labelDisabled])
    }
  }

  @Test func `a key picks the focused inline row once the pointer has left the row it hovered`()
    throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.inline, selection: selection.binding))
    let row = try #require(findNode(role: .button, label: "Strawberry", in: mounted.tree))
    #expect(mounted.key(.tab))
    mounted.move(to: center(of: row.info.bounds))
    mounted.move(to: Point(x: 1, y: pickerSize.height - 1))
    #expect(squircles(of: SequoiaTheme.light.colors.accent, in: mounted.ops).isEmpty)
    #expect(mounted.key(.space))
    #expect(selection.value == "chip")
  }

  @Test func `the open list of a picker keeps its highlight once the pointer leaves a row`() throws
  {
    let selection = SelectionBox("chip")
    var mounted = render(flavorPicker(.menu, selection: selection.binding))
    let button = try #require(findNode(role: .button, label: "Flavor", in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    _ = mounted.readTree()
    #expect(mounted.key(.tab))
    let row = try #require(findNode(role: .button, label: "Strawberry", in: mounted.readTree()))
    mounted.move(to: center(of: row.info.bounds))
    mounted.move(to: Point(x: 1, y: pickerSize.height - 1))
    #expect(mounted.key(.enter))
    #expect(selection.value == "berry")
  }

  @Test func `stepping from a selected disabled option goes to its neighbors`() {
    for (key, expected) in [(PrimitiveKey.down, "3"), (.up, "1")] {
      let selection = SelectionBox("2")
      let mounted = render(
        Picker("Number", selection: selection.binding, content: fourOptions).pickerStyle(.menu))
      #expect(mounted.key(.tab))
      #expect(mounted.key(key))
      #expect(selection.value == expected)
    }
  }

  @Test func `a release below a scrolled list picks no row the list does not show`() throws {
    let selection = SelectionBox(0)
    var mounted = render(
      Picker("Number", selection: selection.binding) {
        ForEach(0..<40) { Text("N\($0)").tag($0) }
      }.pickerStyle(.menu))
    let button = try #require(findNode(role: .button, label: "Number", in: mounted.tree))
    _ = mounted.click(at: center(of: button.info.bounds))
    let list = try #require(openList(in: mounted.tree))
    let first = try #require(findNode(role: .button, label: "N0", in: mounted.tree))
    mounted.press(at: center(of: first.info.bounds))
    // Over where an unclipped list would have a row, outside the part of the list that shows.
    let outside = Point(x: center(of: first.info.bounds).x, y: list.info.bounds.maxY + 4)
    mounted.rawUp(at: outside, timestamp: 0.2)
    #expect(selection.value == 0)
    #expect(openList(in: mounted.readTree()) != nil)
  }
}
