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

/// The style of each `.text` op in `ops` that draws `string`.
private func textStyles(of string: String, in ops: [DrawOp]) -> [TextStyle] {
  ops.compactMap { op in
    guard case .text(let text, let style, _, _) = op, text == string else { return nil }
    return style
  }
}

private func textPoints(of string: String, in ops: [DrawOp]) -> [Point] {
  ops.compactMap { op in
    guard case .text(let text, _, let point, _) = op, text == string else { return nil }
    return point
  }
}

private func rotateDegrees(in ops: [DrawOp]) -> [Double] {
  ops.compactMap { op in
    guard case .rotate(let degrees) = op else { return nil }
    return degrees
  }
}

private func squircleFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillSquircle(let rect, _, let fill) = op, fill == color else { return nil }
    return rect
  }
}

private func roundedRectFills(of color: Color, in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRoundedRect(let rect, _, let fill) = op, fill == color else { return nil }
    return rect
  }
}

private func fillRects(in ops: [DrawOp]) -> [(rect: Rect, color: Color)] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let color) = op else { return nil }
    return (rect, color)
  }
}

/// Whether `op` paints `color` anywhere: as a fill, a stroke, a stop or a title.
private func mentions(_ op: DrawOp, _ color: Color) -> Bool {
  switch op {
  case .fill(let fill): fill == color
  case .fillRect(_, let fill): fill == color
  case .fillRoundedRect(_, _, let fill): fill == color
  case .strokeRoundedRect(_, _, _, let fill): fill == color
  case .fillSquircle(_, _, let fill): fill == color
  case .strokeSquircle(_, _, _, let fill): fill == color
  case .fillLinearGradient(_, _, _, _, _, let stops), .innerBorder(_, _, _, _, let stops):
    stops.contains { $0.color == color }
  case .blurShadow(_, _, _, _, _, _, let fill): fill == color
  case .text(_, let style, _, _): style.color == color
  default: false
  }
}

private func ops(mentioning color: Color, in ops: [DrawOp]) -> [DrawOp] {
  ops.filter { mentions($0, color) }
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

private func findNode(
  role: AccessibilityRole, label: String, in root: AccessibilityNode
) -> AccessibilityNode? {
  firstNode(in: root) { $0.info.role == role && $0.info.label == label }
}

private func findNode(role: AccessibilityRole, in root: AccessibilityNode) -> AccessibilityNode? {
  firstNode(in: root) { $0.info.role == role }
}

/// The first node of `root` with `role` and exactly `value`, whatever its label.
private func findNode(
  role: AccessibilityRole, value: String?, in root: AccessibilityNode
) -> AccessibilityNode? {
  firstNode(in: root) { $0.info.role == role && $0.info.value == value }
}

/// The first node of `root` with `role`, `label` and exactly `value`.
private func findNode(
  role: AccessibilityRole, label: String, value: String?, in root: AccessibilityNode
) -> AccessibilityNode? {
  firstNode(in: root) { $0.info.role == role && $0.info.label == label && $0.info.value == value }
}

private func hasNode(_ label: String, in root: AccessibilityNode) -> Bool {
  firstNode(in: root) { $0.info.label == label } != nil
}

private func labels(in root: AccessibilityNode) -> [String] {
  [root.info.label] + root.children.flatMap { labels(in: $0) }
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

private func hasFocusRing(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    if case .strokeSquircle(_, _, let lineWidth, let strokeColor) = op {
      return lineWidth == 3 && strokeColor == color
    }
    return false
  }
}

/// A model holding a value the tests bind a control to.
@Observable
@MainActor
private final class ValueBox<Value> {
  var value: Value

  init(_ value: Value) {
    self.value = value
  }

  var binding: Binding<Value> {
    Binding(get: { self.value }, set: { self.value = $0 })
  }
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

/// Mounts `view` alone at the top of a surface of `size`, renders it and returns what the tests read and drive.
@MainActor
private func render(_ view: some View, size: Size = Size(width: 240, height: 200)) -> Mounted {
  let graph = ViewGraph()
  let surface = graph.addSurface(
    view.frame(width: size.width, height: size.height, alignment: .top))
  let ops = graph.render(surface: surface, in: size)
  let tree = windowRoot(size: size, children: graph.accessibilityTree(for: surface)?.children ?? [])
  return Mounted(graph: graph, surface: surface, size: size, ops: ops, tree: tree)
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
  @discardableResult
  mutating func click(at point: Point) -> [DrawOp] {
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
    return render()
  }

  /// Presses the primary button down at `point`, renders and takes the frame's commands.
  @MainActor
  @discardableResult
  mutating func press(at point: Point) -> [DrawOp] {
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    return render()
  }

  /// Releases the primary button at `point`, renders and takes the frame's commands.
  @MainActor
  @discardableResult
  mutating func release(at point: Point) -> [DrawOp] {
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
    return render()
  }

  /// Moves the pointer to `point` without pressing, renders and takes the frame's commands.
  @MainActor
  @discardableResult
  mutating func move(to point: Point) -> [DrawOp] {
    _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: 0.5))
    return render()
  }

  /// Sends `key` to the surface and returns whether a control or a presentation took it.
  @MainActor
  func key(_ key: PrimitiveKey) -> Bool {
    graph.sendKey(surface: surface, key)
  }
}

// MARK: - Styles of the tests' own

/// A label style that colors the title red and puts the icon after it, 12 pt away.
private struct TrailingIconLabelStyle: LabelStyle {
  private let red = Color(red: 1, green: 0, blue: 0)

  func makeBody(configuration: LabelStyleConfiguration) -> some View {
    HStack(spacing: 12) {
      configuration.title.foregroundStyle(red)
      configuration.icon.foregroundStyle(red)
    }
  }
}

/// A button style of a capsule around its label, filled with the accent color and gray while pressed, which tells
/// its role by a red capsule.
private struct CapsuleButtonStyle: ButtonStyle {
  private let normal = Color(red: 0, green: 0.478, blue: 1)
  private let pressed = Color(red: 0.5, green: 0.5, blue: 0.5)
  private let destructive = Color(red: 1, green: 0, blue: 0)

  func makeBody(configuration: ButtonStyleConfiguration) -> some View {
    let fill =
      configuration.role == .destructive
      ? destructive : (configuration.isPressed ? pressed : normal)
    configuration.label
      .foregroundStyle(Color.white)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background { RoundedRectangle(cornerRadius: 10).fill(fill) }
  }
}

// MARK: - Tests

@MainActor
struct Wave5AComponentsTests {
  // MARK: 1. Label and LabelStyle

  @Test
  func
    `the built-in label styles resolve, and the environment's label style is automatic by default`()
  {
    #expect(DefaultLabelStyle().resolved == .automatic)
    #expect(TitleAndIconLabelStyle().resolved == .titleAndIcon)
    #expect(TitleOnlyLabelStyle().resolved == .titleOnly)
    #expect(IconOnlyLabelStyle().resolved == .iconOnly)
    let env = EnvironmentValues()
    #expect(env.labelStyle is DefaultLabelStyle, "the environment's style is .automatic by default")
    #expect(env.buttonStyle is DefaultButtonStyle, "and so is the environment's button style")
    // The nearest style around a label wins: iconOnly here, inside titleOnly.
    let styled = render(
      Label("Star", systemImage: "star").labelStyle(.iconOnly).labelStyle(.titleOnly))
    #expect(styled.tree.children.map(\.info.label) == ["Star"])
    #expect(styled.tree.children.map(\.info.role) == [.group])
  }

  @Test func `a label lays its icon 6 pt before its title, their middles on one line`() throws {
    let mounted = render(Label("Star", systemImage: "star"))
    let icon = try #require(findNode(role: .group, label: "star", in: mounted.tree))
    let title = try #require(findNode(role: .staticText, label: "Star", in: mounted.tree))
    #expect(icon.info.bounds.size == Size(width: 14, height: 14))
    #expect(title.info.bounds.size == Size(width: 31.2, height: 17))
    #expect(icon.info.bounds.maxX + 6 == title.info.bounds.x)
    #expect(center(of: icon.info.bounds).y == center(of: title.info.bounds).y)
    #expect(labels(in: mounted.tree) == ["", "star", "Star"])
    #expect(texts(in: mounted.ops) == ["Star"])
    // The same from a title and an icon of any views: the icon is a 10 pt circle here.
    let views = render(
      Label {
        Text("Star")
      } icon: {
        Circle().fill(.blue).frame(width: 10, height: 10)
      })
    // The label, 10 + 6 + 31.2 pt wide, is centered in the 240 pt surface, and the title follows the icon and the gap.
    let viewsTitle = try #require(findNode(role: .staticText, label: "Star", in: views.tree))
    let labelX = (240.0 - (10 + 6 + 31.2)) / 2
    #expect(viewsTitle.info.bounds.x == labelX + 10 + 6)
    let circleOp = DrawOp.fillRoundedRect(
      Rect(x: labelX, y: 3.5, width: 10, height: 10), cornerRadius: 5, Color.blue)
    #expect(views.ops.contains(circleOp))
  }

  @Test func `titleOnly shows the title alone, and iconOnly the icon alone named by the title`()
    throws
  {
    let titleOnly = render(Label("Star", systemImage: "star").labelStyle(.titleOnly))
    #expect(labels(in: titleOnly.tree) == ["", "Star"])
    #expect(texts(in: titleOnly.ops) == ["Star"])

    let iconOnly = render(Label("Star", systemImage: "star").labelStyle(.iconOnly))
    #expect(labels(in: iconOnly.tree) == ["", "Star"])
    #expect(texts(in: iconOnly.ops).isEmpty)
    let icon = try #require(findNode(role: .group, label: "Star", in: iconOnly.tree))
    #expect(icon.info.bounds.size == Size(width: 14, height: 14))
    // An iconOnly label whose title says nothing is named by its icon.
    let nameless = render(
      Label {
        Circle().fill(.red).frame(width: 8, height: 8)
      } icon: {
        Image(systemName: "star")
      }.labelStyle(.iconOnly))
    #expect(labels(in: nameless.tree) == ["", "star"])
  }

  @Test func `labelStyle set on a container reaches the labels inside it, and a nearer one wins`() {
    let mounted = render(
      VStack {
        Label("One", systemImage: "star")
        Label("Two", systemImage: "star").labelStyle(.titleOnly)
      }
      .labelStyle(.iconOnly))
    #expect(labels(in: mounted.tree) == ["", "One", "Two"])
    #expect(findNode(role: .group, label: "One", in: mounted.tree) != nil)
    #expect(findNode(role: .staticText, label: "Two", in: mounted.tree) != nil)
  }

  @Test
  func
    `a LabelStyle of the test's own lays out the title and the icon as it says, in the foreground style it names`()
    throws
  {
    let red = Color(red: 1, green: 0, blue: 0)
    let mounted = render(Label("Star", systemImage: "star").labelStyle(TrailingIconLabelStyle()))
    let icon = try #require(findNode(role: .group, label: "star", in: mounted.tree))
    let title = try #require(findNode(role: .staticText, label: "Star", in: mounted.tree))
    // The title first, the icon 12 pt after it.
    #expect(title.info.bounds.maxX + 12 == icon.info.bounds.x)
    #expect(textStyles(of: "Star", in: mounted.ops).map(\.color) == [red])
    // The symbol is drawn in the foreground style the style names too.
    #expect(ops(mentioning: red, in: mounted.ops).filter { texts(in: [$0]).isEmpty }.count >= 1)
    // The built-in style set around it does not reach a label styled of its own.
    let nested = render(
      Label("Star", systemImage: "star").labelStyle(TrailingIconLabelStyle()).labelStyle(.titleOnly)
    )
    #expect(findNode(role: .group, label: "star", in: nested.tree) != nil)
  }

  // MARK: 2. ContentUnavailableView

  @Test
  func
    `ContentUnavailableView centers its icon over its title, the description under them and the actions under those`()
    throws
  {
    let theme = SequoiaTheme.light
    let mounted = render(
      ContentUnavailableView(
        label: { Label("Nothing Here", systemImage: "folder") },
        description: { Text("No items yet") },
        actions: { Button("Add") {} }
      ))
    let icon = try #require(findNode(role: .group, label: "folder", in: mounted.tree))
    let title = try #require(findNode(role: .staticText, label: "Nothing Here", in: mounted.tree))
    let description = try #require(
      findNode(role: .staticText, label: "No items yet", in: mounted.tree))
    let add = try #require(findNode(role: .button, label: "Add", in: mounted.tree))
    // The icon is 48 pt on a side, over the title 12 pt under it, the description 8 pt under that and the actions 20 pt
    // under them; all centered across the view, and the whole stack down its middle.
    #expect(icon.info.bounds.size == Size(width: 48, height: 48))
    #expect(center(of: icon.info.bounds).x == 120)
    #expect(title.info.bounds.y == icon.info.bounds.maxY + 12)
    #expect(description.info.bounds.y == title.info.bounds.maxY + 8)
    #expect(add.info.bounds.y == description.info.bounds.maxY + 20)
    #expect(center(of: title.info.bounds).x == 120)
    #expect(center(of: add.info.bounds).x == 120)
    #expect((icon.info.bounds.y + add.info.bounds.maxY) / 2 == 100)
    // Muted typography: the title at title2 and the description at callout, both in the secondary label color, the
    // icon too.
    let titleStyle = try #require(textStyles(of: "Nothing Here", in: mounted.ops).first)
    #expect(titleStyle.size == 17)
    #expect(titleStyle.color == theme.colors.labelSecondary)
    let descriptionStyle = try #require(textStyles(of: "No items yet", in: mounted.ops).first)
    #expect(descriptionStyle.size == 12)
    #expect(descriptionStyle.color == theme.colors.labelSecondary)
    #expect(textStyles(of: "Add", in: mounted.ops).first?.color == theme.colors.labelPrimary)
    #expect(
      !ops(mentioning: theme.colors.labelSecondary, in: mounted.ops).filter {
        texts(in: [$0]).isEmpty
      }.isEmpty)
  }

  @Test
  func
    `a content unavailable view without description or actions holds its label alone, named as its title`()
    throws
  {
    let mounted = render(ContentUnavailableView("Nothing Here", systemImage: "folder"))
    #expect(labels(in: mounted.tree) == ["", "folder", "Nothing Here"])
    let icon = try #require(findNode(role: .group, label: "folder", in: mounted.tree))
    let title = try #require(findNode(role: .staticText, label: "Nothing Here", in: mounted.tree))
    #expect(title.info.bounds.y == icon.info.bounds.maxY + 12)
    #expect((icon.info.bounds.y + title.info.bounds.maxY) / 2 == 100)
    // A nil description leaves it out too, and the generic init with no actions adds nothing.
    let nilDescribed = render(
      ContentUnavailableView("Nothing Here", systemImage: "folder", description: nil))
    #expect(nilDescribed.ops.snapshot == mounted.ops.snapshot)
    let generic = render(ContentUnavailableView(label: { Text("Alone") }))
    #expect(labels(in: generic.tree) == ["", "Alone"])
  }

  @Test
  func
    `search shows No Results under a magnifying glass, and search(text:) names what was looked for`()
    throws
  {
    let search = render(ContentUnavailableView.search)
    #expect(texts(in: search.ops) == ["No Results"])
    #expect(labels(in: search.tree) == ["", "magnifyingglass", "No Results"])
    #expect(
      findNode(role: .group, label: "magnifyingglass", in: search.tree)?.info.bounds.size
        == Size(width: 48, height: 48))

    let searched = render(ContentUnavailableView.search(text: "clock"))
    #expect(texts(in: searched.ops) == ["No Results", "No results for “clock”"])
    let description = try #require(
      findNode(role: .staticText, label: "No results for “clock”", in: searched.tree))
    let title = try #require(findNode(role: .staticText, label: "No Results", in: searched.tree))
    #expect(description.info.bounds.y == title.info.bounds.maxY + 8)
    #expect(textStyles(of: "No results for “clock”", in: searched.ops).first?.size == 12)
  }

  @Test func `a content unavailable view draws differently in Light and Dark`() {
    let light = render(ContentUnavailableView.search.sequoiaTheme(.light))
    let dark = render(ContentUnavailableView.search.sequoiaTheme(.dark))
    #expect(light.ops.snapshot != dark.ops.snapshot)
    #expect(
      textStyles(of: "No Results", in: light.ops).first?.color
        == SequoiaTheme.light.colors.labelSecondary)
    #expect(
      textStyles(of: "No Results", in: dark.ops).first?.color
        == SequoiaTheme.dark.colors.labelSecondary)
  }

  // MARK: 3. labelsHidden

  @Test
  func
    `labelsHidden hides a menu picker's label, a text field's and a secure field's placeholders, keeping their names`()
    throws
  {
    @MainActor
    func controls() -> some View {
      VStack(alignment: .leading, spacing: 8) {
        Picker("Flavor", selection: ValueBox("chip").binding) {
          Text("Chocolate").tag("chip")
          Text("Vanilla").tag("vanilla")
        }
        TextField("Name", text: ValueBox("").binding)
        SecureField("Passcode", text: ValueBox("").binding)
      }
    }
    let shown = render(controls())
    #expect(texts(in: shown.ops) == ["Flavor", "Chocolate", "Name", "Passcode"])
    let hidden = render(controls().labelsHidden())
    #expect(texts(in: hidden.ops) == ["Chocolate"])
    #expect(findNode(role: .button, label: "Flavor", in: hidden.tree)?.info.value == "Chocolate")
    #expect(findNode(role: .textField, label: "Name", in: hidden.tree) != nil)
    #expect(findNode(role: .textField, label: "Passcode", in: hidden.tree) != nil)
    // The labels are gone, not just unpainted: the button starts where the label was.
    #expect(
      findNode(role: .button, label: "Flavor", in: hidden.tree)?.info.bounds.x
        == findNode(role: .staticText, label: "Flavor", in: shown.tree)?.info.bounds.x)
    // A field with text shows its text and no placeholder either way.
    let filled = render(TextField("Name", text: .constant("Ada")).labelsHidden())
    #expect(texts(in: filled.ops) == ["Ada"])
  }

  @Test
  func
    `labelsHidden hides the label of a radioGroup picker and of an inline picker, and leaves a progress view as it is`()
    throws
  {
    @MainActor
    @ViewBuilder
    func options() -> some View {
      Text("Chocolate").tag("chip")
      Text("Vanilla").tag("vanilla")
    }
    let radio = render(
      Picker("Flavor", selection: ValueBox("chip").binding, content: options).pickerStyle(
        .radioGroup
      )
      .labelsHidden())
    #expect(texts(in: radio.ops) == ["Chocolate", "Vanilla"])
    #expect(findNode(role: .group, label: "Flavor", value: "Chocolate", in: radio.tree) != nil)
    let inline = render(
      Picker("Flavor", selection: ValueBox("chip").binding, content: options).pickerStyle(.inline)
        .labelsHidden())
    #expect(texts(in: inline.ops) == ["Chocolate", "Vanilla"])
    // A progress view draws no label whether the labels are hidden or not, and names itself as before.
    let progress = render(ProgressView("Download", value: 0.5))
    let progressHidden = render(ProgressView("Download", value: 0.5).labelsHidden())
    #expect(progressHidden.ops.snapshot == progress.ops.snapshot)
    #expect(texts(in: progressHidden.ops).isEmpty)
    #expect(findNode(role: .group, label: "Download", in: progressHidden.tree)?.info.value == "50%")
    var env = EnvironmentValues()
    #expect(env.labelsHidden == false)
    env.labelsHidden = true
    #expect(env.labelsHidden)
  }

  // MARK: 4. ButtonStyle, borderless and link

  @Test
  func
    `a borderless button is its title alone over half a plain button's tint, and a link one is in the accent color`()
  {
    let renderer = SequoiaButtonRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 10, y: 20, width: 96, height: 20)
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      let colors = theme.colors
      func render(
        _ style: SequoiaButtonStyle, role: ButtonRole? = nil, state: ControlState = .normal
      ) -> [DrawOp] {
        renderer.render(
          title: "OK", style: style, role: role, state: state, frame: frame, theme: theme,
          textMeasurer: measurer
        ).drawOps
      }
      let bezel = SequoiaButtonRenderer.bezelRect(for: frame)
      let text = render(.borderless)
      // At rest: the title alone, in the label color, as a plain button's; a destructive one in the destructive color.
      #expect(text.count == 1, Comment(rawValue: scheme))
      #expect(
        textStyles(of: "OK", in: text).first?.color == colors.labelPrimary,
        Comment(rawValue: scheme))
      #expect(
        textStyles(of: "OK", in: render(.borderless, role: .destructive)).first?.color
          == colors.destructive, Comment(rawValue: scheme))
      #expect(
        textStyles(of: "OK", in: render(.borderless, state: .disabled)).first?.color
          == colors.labelDisabled, Comment(rawValue: scheme))
      #expect(render(.borderless, state: .disabled).count == 1, Comment(rawValue: scheme))
      // Hovered and pressed: half of what a plain button is filled with.
      #expect(
        squircleFills(
          of: colors.segmentedBackground.opacity(0.5),
          in: render(.borderless, state: ControlState(isHovered: true)))
          == [bezel], Comment(rawValue: scheme))
      #expect(
        squircleFills(
          of: colors.controlFillPressed.opacity(0.5),
          in: render(.borderless, state: ControlState(isPressed: true)))
          == [bezel], Comment(rawValue: scheme))
      #expect(
        render(.borderless, state: ControlState(isPressed: true)).count == 2,
        Comment(rawValue: scheme))
      // No hairline and no shadow in any state.
      for state in [
        ControlState.normal, ControlState(isHovered: true), ControlState(isPressed: true),
      ] {
        let ops = render(.borderless, state: state)
        #expect(
          !ops.contains {
            if case .innerBorder = $0 { return true }
            return false
          }, Comment(rawValue: scheme))
        #expect(
          !ops.contains {
            if case .blurShadow = $0 { return true }
            return false
          }, Comment(rawValue: scheme))
      }
      // A link: in the accent color whatever its role, with no bezel; underlined while hovered or pressed, the line 1 pt
      // under the title's baseline and as wide as the title, in the pressed accent while pressed.
      let link = render(.link)
      #expect(link.count == 1, Comment(rawValue: scheme))
      #expect(
        textStyles(of: "OK", in: link).first?.color == colors.accent, Comment(rawValue: scheme))
      #expect(
        textStyles(of: "OK", in: render(.link, role: .destructive)).first?.color == colors.accent,
        Comment(rawValue: scheme))
      let metrics = measurer.measureMetrics(
        "OK", style: textStyles(of: "OK", in: link)[0], proposedWidth: nil)
      let point = textPoints(of: "OK", in: link)[0]
      let underline = Rect(
        x: point.x, y: point.y + metrics.firstBaseline + 1, width: metrics.size.width, height: 1)
      let hovered = render(.link, state: ControlState(isHovered: true))
      #expect(hovered.count == 2, Comment(rawValue: scheme))
      #expect(fillRects(in: hovered).map(\.rect) == [underline], Comment(rawValue: scheme))
      #expect(fillRects(in: hovered).map(\.color) == [colors.accent], Comment(rawValue: scheme))
      let pressedLink = render(.link, state: ControlState(isPressed: true))
      #expect(
        textStyles(of: "OK", in: pressedLink).first?.color == colors.accentPressed,
        Comment(rawValue: scheme))
      #expect(
        fillRects(in: pressedLink).map(\.color) == [colors.accentPressed], Comment(rawValue: scheme)
      )
      let disabledLink = render(.link, state: .disabled)
      #expect(disabledLink.count == 1, Comment(rawValue: scheme))
      #expect(
        textStyles(of: "OK", in: disabledLink).first?.color == colors.labelDisabled,
        Comment(rawValue: scheme))
    }
    #expect(SequoiaButtonStyle.automatic == .bordered)
    #expect(
      SequoiaButtonStyle.allCases == [.bordered, .borderedProminent, .plain, .borderless, .link])
    // Light and Dark draw each of the two styles apart.
    for style in [SequoiaButtonStyle.borderless, .link] {
      let light = renderer.render(
        title: "OK", style: style, state: ControlState(isHovered: true), frame: frame,
        theme: .light,
        textMeasurer: measurer
      ).drawOps
      let dark = renderer.render(
        title: "OK", style: style, state: ControlState(isHovered: true), frame: frame, theme: .dark,
        textMeasurer: measurer
      ).drawOps
      #expect(light.snapshot != dark.snapshot)
    }
  }

  @Test
  func
    `a borderless Button takes a click and tints while hovered or pressed, and a link Button underlines`()
    throws
  {
    var presses = 0
    let theme = SequoiaTheme.light
    var borderless = render(Button("Open") { presses += 1 }.buttonStyle(.borderless))
    let open = try #require(findNode(role: .button, label: "Open", in: borderless.tree))
    let point = center(of: open.info.bounds)
    #expect(textStyles(of: "Open", in: borderless.ops).first?.color == theme.colors.labelPrimary)
    // Hovering tints the bezel faintly; pressing tints it with half the pressed fill; releasing runs the action.
    let idle = borderless.ops
    let hovered = borderless.move(to: point)
    #expect(
      squircleFills(of: theme.colors.segmentedBackground.opacity(0.5), in: hovered) == [
        open.info.bounds
      ])
    #expect(idle.count == 1)
    let pressed = borderless.press(at: point)
    #expect(
      squircleFills(of: theme.colors.controlFillPressed.opacity(0.5), in: pressed) == [
        open.info.bounds
      ])
    _ = borderless.release(at: point)
    #expect(presses == 1)
    // Released, the pointer still hovers it: the faint tint stays.
    #expect(
      squircleFills(of: theme.colors.segmentedBackground.opacity(0.5), in: borderless.ops) == [
        open.info.bounds
      ])
    #expect(borderless.ops.count == 2)
    // Space and Return run it too, and the focus ring is drawn around it.
    #expect(borderless.key(.tab))
    _ = borderless.render()
    #expect(hasFocusRing(in: borderless.ops, color: theme.colors.focusRing))
    #expect(borderless.key(.space))
    #expect(presses == 2)

    var link = render(Button("More") {}.buttonStyle(.link))
    let more = try #require(findNode(role: .button, label: "More", in: link.tree))
    #expect(textStyles(of: "More", in: link.ops).first?.color == theme.colors.accent)
    #expect(fillRects(in: link.ops).isEmpty)
    let linkHovered = link.move(to: center(of: more.info.bounds))
    #expect(fillRects(in: linkHovered).map(\.color) == [theme.colors.accent])
    // The line is as wide as the title and 1 pt under its baseline.
    let style = try #require(textStyles(of: "More", in: linkHovered).first)
    let metrics = FixedWidthTextMeasurer().measureMetrics("More", style: style, proposedWidth: nil)
    let line = try #require(fillRects(in: linkHovered).first)
    #expect(line.rect.width == metrics.size.width)
    #expect(line.rect.height == 1)
  }

  @Test
  func
    `a ButtonStyle of the test's own makes the button's views, told the press and the role, and the button still runs`()
    throws
  {
    var presses = 0
    var deletes = 0
    let normal = Color(red: 0, green: 0.478, blue: 1)
    let pressed = Color(red: 0.5, green: 0.5, blue: 0.5)
    let destructive = Color(red: 1, green: 0, blue: 0)
    var mounted = render(
      VStack(spacing: 10) {
        Button("Go") { presses += 1 }.buttonStyle(CapsuleButtonStyle())
        Button(role: .destructive) {
          deletes += 1
        } label: {
          Text("Remove")
        }
        .buttonStyle(CapsuleButtonStyle())
      })
    let go = try #require(findNode(role: .button, label: "Go", in: mounted.tree))
    let remove = try #require(findNode(role: .button, label: "Remove", in: mounted.tree))
    #expect(go.info.actions == [.press, .focus])
    #expect(remove.info.actions == [.press, .focus])
    // The style's views: a capsule of the accent color around the title, a destructive one's in red, both titled in
    // white; the button is as large as its views, with its title inside.
    #expect(squircleFills(of: normal, in: mounted.ops) == [go.info.bounds])
    #expect(squircleFills(of: destructive, in: mounted.ops) == [remove.info.bounds])
    #expect(go.info.bounds.width == 2 * 12 + 2 * 0.6 * 13)
    #expect(go.info.bounds.height == 2 * 6 + 17)
    #expect(textStyles(of: "Go", in: mounted.ops).first?.color == Color.white)
    #expect(findNode(role: .staticText, label: "Go", in: mounted.tree) != nil)
    // The press is told to the style: while the pointer is held the capsule is gray, and it is the accent color again
    // on the release, which runs the action.
    let point = center(of: go.info.bounds)
    let held = mounted.press(at: point)
    #expect(squircleFills(of: pressed, in: held) == [go.info.bounds])
    #expect(squircleFills(of: normal, in: held).isEmpty)
    #expect(presses == 0)
    // Dragged off the button while held, it is not pressed; dragged back, it is.
    let outside = Point(x: 300, y: 300)
    _ = mounted.graph.sendPointerEvent(
      surface: mounted.surface, .move(position: outside, timestamp: 0.2))
    let draggedOut = mounted.render()
    #expect(squircleFills(of: normal, in: draggedOut) == [go.info.bounds])
    _ = mounted.graph.sendPointerEvent(
      surface: mounted.surface, .move(position: point, timestamp: 0.3))
    let draggedIn = mounted.render()
    #expect(squircleFills(of: pressed, in: draggedIn) == [go.info.bounds])
    _ = mounted.release(at: point)
    #expect(presses == 1)
    #expect(squircleFills(of: normal, in: mounted.ops) == [go.info.bounds])
    // Keys run the action as for any button: Tab reaches the first, Space runs it, Tab the second, Return runs it.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.space))
    #expect(presses == 2)
    #expect(mounted.key(.tab))
    _ = mounted.render()
    #expect(hasFocusRing(in: mounted.ops, color: SequoiaTheme.light.colors.focusRing))
    #expect(mounted.key(.enter))
    #expect(deletes == 1)
    // A disabled button of a style of its own presses nothing.
    var lockedPresses = 0
    let locked = render(
      Button("Locked") { lockedPresses += 1 }.buttonStyle(CapsuleButtonStyle()).disabled(true))
    let lockedNode = try #require(findNode(role: .button, label: "Locked", in: locked.tree))
    #expect(lockedNode.info.actions.isEmpty)
    #expect(!locked.key(.tab))
  }

  @Test
  func
    `a ButtonStyle of the test's own set on a container makes the buttons inside it, the nearest style around a button winning`()
    throws
  {
    var presses = 0
    var edits = 0
    let normal = Color(red: 0, green: 0.478, blue: 1)
    let pressed = Color(red: 0.5, green: 0.5, blue: 0.5)
    let theme = SequoiaTheme.light
    var mounted = render(
      VStack(spacing: 10) {
        Button("Save") { presses += 1 }
        Button("Edit") { edits += 1 }.buttonStyle(.bordered)
        Button("Open") {}
          .buttonStyle(CapsuleButtonStyle())
          .buttonStyle(CapsuleButtonStyle())
      }
      .buttonStyle(CapsuleButtonStyle()))
    let save = try #require(findNode(role: .button, label: "Save", in: mounted.tree))
    let edit = try #require(findNode(role: .button, label: "Edit", in: mounted.tree))
    let open = try #require(findNode(role: .button, label: "Open", in: mounted.tree))
    // Save and Open are the style's capsules, the style set on the container and on Open itself alike; Edit, with a
    // built-in style set on itself nearer than the container's, is the bordered push button, as wide as its title and
    // a button's padding and as tall as a button, on the control fill.
    #expect(squircleFills(of: normal, in: mounted.ops) == [save.info.bounds, open.info.bounds])
    // "Save" and "Edit" are 31.2 pt wide at the default measurer.
    #expect(save.info.bounds.width == 2 * 12 + 31.2)
    #expect(save.info.bounds.height == 2 * 6 + 17)
    #expect(open.info.bounds.size == save.info.bounds.size)
    #expect(textStyles(of: "Save", in: mounted.ops).first?.color == Color.white)
    #expect(edit.info.bounds.size == Size(width: 2 * 8.5 + 31.2, height: 20))
    #expect(
      squircleFills(of: theme.colors.controlBackground, in: mounted.ops).contains(edit.info.bounds))
    #expect(textStyles(of: "Edit", in: mounted.ops).first?.color == theme.colors.labelPrimary)

    // The style is told the press of a button in the container: held on Save, its capsule is gray, and the release
    // runs the action; Edit runs on a click as any bordered button.
    let point = center(of: save.info.bounds)
    _ = mounted.press(at: point)
    #expect(squircleFills(of: pressed, in: mounted.ops) == [save.info.bounds])
    #expect(squircleFills(of: normal, in: mounted.ops) == [open.info.bounds])
    _ = mounted.release(at: point)
    #expect(presses == 1)
    #expect(squircleFills(of: normal, in: mounted.ops) == [save.info.bounds, open.info.bounds])
    _ = mounted.click(at: center(of: edit.info.bounds))
    #expect(edits == 1)
    // Keys reach a button of the container's style too: Tab to Save, Space runs it.
    #expect(mounted.key(.tab))
    _ = mounted.render()
    #expect(hasFocusRing(in: mounted.ops, color: theme.colors.focusRing))
    #expect(mounted.key(.space))
    #expect(presses == 2)
  }

  @Test
  func
    `a LabelStyle of the test's own set on a container makes the labels inside it, the nearest style around a label winning`()
    throws
  {
    let red = Color(red: 1, green: 0, blue: 0)
    let mounted = render(
      VStack(spacing: 10) {
        Label("One", systemImage: "star")
        Label("Two", systemImage: "star").labelStyle(.titleOnly)
        Label("Three", systemImage: "star").labelStyle(TrailingIconLabelStyle())
      }
      .labelStyle(TrailingIconLabelStyle()))
    // The stack adds no node: the window's children are the labels' views in order.
    #expect(labels(in: mounted.tree) == ["", "One", "star", "Two", "Three", "star"])
    let children = mounted.tree.children
    let oneTitle = children[0]
    let oneIcon = children[1]
    let twoTitle = children[2]
    let threeTitle = children[3]
    let threeIcon = children[4]
    // One and Three put the title first and the icon 12 pt after it, in the red the style names: the style of the
    // container reaches One, and the one set on Three itself is the same. Two, with the built-in `.titleOnly` set on
    // itself nearer than the container's style, shows the title alone, "Two" being 23.4 pt wide.
    #expect(oneTitle.info.label == "One")
    #expect(threeTitle.info.label == "Three")
    #expect(oneTitle.info.bounds.maxX + 12 == oneIcon.info.bounds.x)
    #expect(threeTitle.info.bounds.maxX + 12 == threeIcon.info.bounds.x)
    #expect(textStyles(of: "One", in: mounted.ops).map(\.color) == [red])
    #expect(textStyles(of: "Three", in: mounted.ops).map(\.color) == [red])
    #expect(twoTitle.info.bounds.width == 3 * 7.8)
    #expect(
      ops(mentioning: SequoiaTheme.light.colors.labelPrimary, in: mounted.ops).filter {
        texts(in: [$0]).isEmpty
      }.isEmpty,
      "no icon is drawn in the label color: both icons are red")
  }

  @Test
  func
    `a Menu takes the ButtonStyle around it: under a style of the test's own its button is the style's`()
    throws
  {
    var duplicates = 0
    let normal = Color(red: 0, green: 0.478, blue: 1)
    let pressed = Color(red: 0.5, green: 0.5, blue: 0.5)
    var mounted = render(
      Menu("Actions") { Button("Duplicate") { duplicates += 1 } }
        .buttonStyle(CapsuleButtonStyle()))
    let trigger = try #require(findNode(role: .button, label: "Actions", in: mounted.tree))
    // The button of the menu is the style's capsule, titled in white, telling "collapsed".
    #expect(squircleFills(of: normal, in: mounted.ops) == [trigger.info.bounds])
    #expect(textStyles(of: "Actions", in: mounted.ops).first?.color == Color.white)
    #expect(trigger.info.value == "collapsed")
    #expect(trigger.info.actions == [.press, .focus])
    // A click opens the menu as before: the button is told pressed while the menu is up, and Escape closes it.
    _ = mounted.click(at: center(of: trigger.info.bounds))
    #expect(hasNode("Duplicate", in: mounted.tree))
    #expect(squircleFills(of: pressed, in: mounted.ops) == [trigger.info.bounds])
    #expect(
      findNode(role: .button, label: "Actions", in: mounted.tree)?.info.value == "expanded")
    #expect(mounted.key(.escape))
    _ = mounted.render()
    #expect(!hasNode("Duplicate", in: mounted.tree))
    #expect(squircleFills(of: normal, in: mounted.ops) == [trigger.info.bounds])
    // Space on the focused button opens the menu with its first item highlighted, and Return on the focused row picks
    // it.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.space))
    _ = mounted.render()
    #expect(findNode(role: .button, label: "Actions", in: mounted.tree)?.info.value == "expanded")
    #expect(mounted.key(.tab))
    _ = mounted.render()
    let duplicate = try #require(findNode(role: .button, label: "Duplicate", in: mounted.tree))
    #expect(
      squircleFills(of: SequoiaTheme.light.colors.accent, in: mounted.ops)
        == [
          Rect(
            x: duplicate.info.bounds.x + 4, y: duplicate.info.bounds.y,
            width: duplicate.info.bounds.width - 8, height: duplicate.info.bounds.height)
        ])
    #expect(mounted.key(.enter))
    #expect(duplicates == 1)
  }

  // MARK: 5. inline picker, menuStyle and menuIndicator

  @Test
  func
    `an inline picker shows its label over a row per option with a checkmark on the selected one, and picks on click`()
    throws
  {
    let selection = ValueBox("chip")
    var mounted = render(
      Picker("Flavor", selection: selection.binding) {
        Text("Chocolate").tag("chip")
        Text("Vanilla").tag("vanilla")
        Text("Strawberry").tag("berry")
      }.pickerStyle(.inline))
    let metrics = SequoiaTheme.light.metrics(for: .regular)
    #expect(texts(in: mounted.ops) == ["Flavor", "Chocolate", "Vanilla", "Strawberry"])
    let chocolate = try #require(findNode(role: .button, label: "Chocolate", in: mounted.tree))
    let vanilla = try #require(findNode(role: .button, label: "Vanilla", in: mounted.tree))
    let strawberry = try #require(findNode(role: .button, label: "Strawberry", in: mounted.tree))
    #expect(chocolate.info.value == "selected")
    #expect(vanilla.info.value == nil)
    #expect(chocolate.info.actions == [.press, .focus])
    // The rows fill the picker's width, each as tall as the control, under the label.
    #expect(chocolate.info.bounds.width == 240)
    #expect(chocolate.info.bounds.height == metrics.height)
    #expect(vanilla.info.bounds.y == chocolate.info.bounds.maxY)
    #expect(strawberry.info.bounds.y == vanilla.info.bounds.maxY)
    let label = try #require(findNode(role: .staticText, label: "Flavor", in: mounted.tree))
    #expect(chocolate.info.bounds.y == label.info.bounds.maxY + 6)
    // The checkmark of the selected row is on the label color, as a menu's is.
    #expect(rotateDegrees(in: mounted.ops) == [45, -45])
    // A click picks a row, and the checkmark moves to it.
    _ = mounted.click(at: center(of: strawberry.info.bounds))
    #expect(selection.value == "berry")
    #expect(
      findNode(role: .button, label: "Strawberry", in: mounted.tree)?.info.value == "selected")
    #expect(findNode(role: .button, label: "Chocolate", in: mounted.tree)?.info.value == nil)
    // Hovering a row highlights it on the accent color, in the pressed accent while pressed.
    let vanillaPoint = center(of: vanilla.info.bounds)
    let hovered = mounted.move(to: vanillaPoint)
    let theme = SequoiaTheme.light
    #expect(
      squircleFills(of: theme.colors.accent, in: hovered).map(\.y)
        == [vanilla.info.bounds.y])
    let pressed = mounted.press(at: vanillaPoint)
    #expect(squircleFills(of: theme.colors.accentPressed, in: pressed).count == 1)
    _ = mounted.release(at: vanillaPoint)
    #expect(selection.value == "vanilla")
    // Tab reaches each row in turn, and Down moves the highlight from Vanilla, the row last hovered, to the row after
    // it; Return picks the highlighted row.
    #expect(mounted.key(.tab))
    #expect(mounted.graph.focusedID(for: mounted.surface) != nil)
    #expect(mounted.key(.tab))
    #expect(mounted.key(.tab))
    #expect(mounted.key(.down))
    _ = mounted.render()
    #expect(
      squircleFills(of: theme.colors.accent, in: mounted.ops).map(\.y) == [strawberry.info.bounds.y]
    )
    #expect(mounted.key(.enter))
    #expect(selection.value == "berry")
  }

  @Test
  func
    `an inline picker draws a disabled row in the disabled color, and it takes no click, hover or focus`()
    throws
  {
    let selection = ValueBox("chip")
    let theme = SequoiaTheme.light
    var mounted = render(
      Picker("Flavor", selection: selection.binding) {
        Text("Chocolate").tag("chip")
        Text("Vanilla").tag("vanilla").disabled(true)
        Text("Strawberry").tag("berry")
      }.pickerStyle(.inline))
    let vanilla = try #require(findNode(role: .button, label: "Vanilla", in: mounted.tree))
    #expect(vanilla.info.actions.isEmpty)
    #expect(textStyles(of: "Vanilla", in: mounted.ops).map(\.color) == [theme.colors.labelDisabled])
    _ = mounted.click(at: center(of: vanilla.info.bounds))
    #expect(selection.value == "chip")
    // Hovering Vanilla highlights nothing.
    let hovered = mounted.move(to: center(of: vanilla.info.bounds))
    #expect(squircleFills(of: theme.colors.accent, in: hovered).isEmpty)
    // Tab skips Vanilla: from Chocolate the next focus is Strawberry.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.tab))
    #expect(mounted.key(.space))
    #expect(selection.value == "berry")
    // Light and Dark draw the rows apart.
    let dark = render(
      Picker("Flavor", selection: .constant("chip")) {
        Text("Chocolate").tag("chip")
        Text("Vanilla").tag("vanilla").disabled(true)
      }.pickerStyle(.inline).sequoiaTheme(.dark))
    #expect(
      textStyles(of: "Vanilla", in: dark.ops).map(\.color) == [
        SequoiaTheme.dark.colors.labelDisabled
      ])
    #expect(dark.ops.snapshot != mounted.ops.snapshot)
  }

  @Test
  func
    `the menu styles resolve, and the environment's menu style is button and its indicator automatic by default`()
  {
    #expect(DefaultMenuStyle().resolved == .button)
    #expect(ButtonMenuStyle().resolved == .button)
    #expect(BorderlessButtonMenuStyle().resolved == .borderlessButton)
    var env = EnvironmentValues()
    #expect(env.menuStyle == .button)
    #expect(env.menuIndicator == .automatic)
    env.menuIndicator = .hidden
    #expect(env.menuIndicator == .hidden)
    let automatic: any MenuStyle = .automatic
    #expect(automatic is DefaultMenuStyle)
  }

  @Test
  func
    `a Menu's button shows a chevron after its title in the accent color, which menuIndicator(.hidden) leaves out`()
    throws
  {
    let theme = SequoiaTheme.light
    let metrics = theme.metrics(for: .regular)
    let actions = ActionsMenu()
    let shown = render(actions)
    let trigger = try #require(findNode(role: .button, label: "Actions", in: shown.tree))
    // The button is as wide as its title, a button's padding and the indicator, the chevron of a picker's popup button:
    // two accent-colored bars in the checkmark column at the trailing edge.
    let titleWidth = Double("Actions".count) * 0.6 * metrics.fontSize
    #expect(trigger.info.bounds.width == titleWidth + metrics.buttonHorizontalPadding * 2 + 14)
    #expect(rotateDegrees(in: shown.ops) == [-135, -45])
    #expect(roundedRectFills(of: theme.colors.accent, in: shown.ops).count == 2)
    #expect(texts(in: shown.ops) == ["Actions"])

    let hidden = render(actions.menuIndicator(.hidden))
    let hiddenTrigger = try #require(findNode(role: .button, label: "Actions", in: hidden.tree))
    #expect(hiddenTrigger.info.bounds.width == titleWidth + metrics.buttonHorizontalPadding * 2)
    #expect(rotateDegrees(in: hidden.ops).isEmpty)
    #expect(roundedRectFills(of: theme.colors.accent, in: hidden.ops).isEmpty)
    #expect(texts(in: hidden.ops) == ["Actions"])
    // The menu opens either way.
    var openable = hidden
    _ = openable.click(at: center(of: hiddenTrigger.info.bounds))
    #expect(findNode(role: .button, label: "Actions", in: openable.tree)?.info.value == "expanded")
    var shownOpenable = shown
    _ = shownOpenable.click(at: center(of: trigger.info.bounds))
    #expect(
      findNode(role: .button, label: "Actions", in: shownOpenable.tree)?.info.value == "expanded")
    // A disabled menu's chevron is in the disabled label color.
    let disabled = render(actions.disabled(true))
    #expect(roundedRectFills(of: theme.colors.labelDisabled, in: disabled.ops).count == 2)
  }

  @Test
  func
    `a menu of a label of any other view shows its indicator behind the label, in the room left after it`()
    throws
  {
    let metrics = SequoiaTheme.light.metrics(for: .regular)
    // A label of a stack, which is not one Text, is laid out over the chrome, which draws the indicator behind it.
    @MainActor
    func menu() -> some View {
      Menu {
        Button("Duplicate") {}
      } label: {
        HStack(spacing: 0) { Text("Options") }
      }
    }
    let hidden = render(menu().menuIndicator(.hidden))
    let hiddenButton = try #require(findNode(role: .button, value: "collapsed", in: hidden.tree))
    #expect(
      hiddenButton.info.bounds.width == 7 * 0.6 * metrics.fontSize + metrics.buttonHorizontalPadding
        * 2)
    #expect(rotateDegrees(in: hidden.ops).isEmpty)

    let shown = render(menu())
    let button = try #require(findNode(role: .button, value: "collapsed", in: shown.tree))
    let title = try #require(findNode(role: .staticText, label: "Options", in: shown.tree))
    #expect(button.info.bounds.width == hiddenButton.info.bounds.width + 14)
    #expect(title.info.bounds.x == button.info.bounds.x + metrics.buttonHorizontalPadding)
    #expect(rotateDegrees(in: shown.ops) == [-135, -45])
  }

  @Test
  func
    `a borderlessButton menu draws no bezel, tints while hovered or pressed, and opens, picks and names itself as a button`()
    throws
  {
    let log = MenuLog()
    let theme = SequoiaTheme.light
    var mounted = render(ActionsMenu(log: log).menuStyle(.borderlessButton))
    let trigger = try #require(findNode(role: .button, label: "Actions", in: mounted.tree))
    #expect(trigger.info.actions == [.press, .focus])
    #expect(trigger.info.value == "collapsed")
    // No bezel: no fill, no hairline and no shadow, the title in the label color and the chevron in the accent color.
    #expect(texts(in: mounted.ops) == ["Actions"])
    #expect(squircleFills(of: Color(red: 1, green: 1, blue: 1), in: mounted.ops).isEmpty)
    #expect(
      !mounted.ops.contains {
        if case .innerBorder = $0 { return true }
        return false
      })
    #expect(
      !mounted.ops.contains {
        if case .blurShadow = $0 { return true }
        return false
      })
    #expect(textStyles(of: "Actions", in: mounted.ops).first?.color == theme.colors.labelPrimary)
    #expect(rotateDegrees(in: mounted.ops) == [-135, -45])
    // Hovered: half a plain button's fill; pressed: half its pressed fill.
    let point = center(of: trigger.info.bounds)
    let hovered = mounted.move(to: point)
    #expect(
      squircleFills(of: theme.colors.segmentedBackground.opacity(0.5), in: hovered) == [
        trigger.info.bounds
      ])
    let pressed = mounted.press(at: point)
    #expect(
      squircleFills(of: theme.colors.controlFillPressed.opacity(0.5), in: pressed) == [
        trigger.info.bounds
      ])
    // Released over it, the press is a click: the menu opens, the button drawn pressed; Escape closes it.
    _ = mounted.release(at: point)
    #expect(findNode(role: .button, label: "Actions", in: mounted.tree)?.info.value == "expanded")
    #expect(
      squircleFills(of: theme.colors.controlFillPressed.opacity(0.5), in: mounted.ops)
        == [findNode(role: .button, label: "Actions", in: mounted.tree)?.info.bounds])
    #expect(mounted.key(.escape))
    #expect(
      findNode(role: .button, label: "Actions", in: mounted.readTree())?.info.value == "collapsed")
    // A click opens it again, and an item picked runs its action.
    _ = mounted.click(at: point)
    #expect(findNode(role: .button, label: "Actions", in: mounted.tree)?.info.value == "expanded")
    let duplicate = try #require(findNode(role: .button, label: "Duplicate", in: mounted.tree))
    _ = mounted.click(at: center(of: duplicate.info.bounds))
    #expect(log.duplicates == 1)
    #expect(findNode(role: .button, label: "Actions", in: mounted.tree)?.info.value == "collapsed")
    // Space opens it too, and it takes the focus.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.space))
    #expect(
      findNode(role: .button, label: "Actions", in: mounted.readTree())?.info.value == "expanded")
    // Light and Dark draw it apart.
    let dark = render(ActionsMenu(log: MenuLog()).menuStyle(.borderlessButton).sequoiaTheme(.dark))
    #expect(
      dark.ops.snapshot
        != render(ActionsMenu(log: MenuLog()).menuStyle(.borderlessButton)).ops.snapshot)
  }

  // MARK: 6. TextField and SecureField prompt

  @Test
  func
    `a text field and a secure field show a prompt in place of the text, and keep the title as their name`()
    throws
  {
    let prompted = render(
      VStack(spacing: 8) {
        TextField("Name", text: ValueBox("").binding, prompt: Text("Your name"))
        SecureField("Passcode", text: ValueBox("").binding, prompt: Text("A secret"))
      })
    #expect(texts(in: prompted.ops) == ["Your name", "A secret"])
    #expect(findNode(role: .textField, label: "Name", in: prompted.tree) != nil)
    #expect(findNode(role: .textField, label: "Passcode", in: prompted.tree) != nil)
    // A nil prompt shows the title, as a field with no prompt does; text in the field shows no placeholder.
    let titled = render(
      VStack(spacing: 8) {
        TextField("Name", text: ValueBox("").binding, prompt: nil)
        SecureField("Passcode", text: ValueBox("").binding)
        TextField("Email", text: .constant("ada@example.com"), prompt: Text("Your email"))
        SecureField("Token", text: .constant("abc"), prompt: Text("A token"))
      })
    // The secure field's dots are shapes, not text.
    #expect(texts(in: titled.ops) == ["Name", "Passcode", "ada@example.com"])
    // With the labels hidden nothing takes the text's place, and the fields are named as before.
    let hidden = render(
      VStack(spacing: 8) {
        TextField("Name", text: ValueBox("").binding, prompt: Text("Your name"))
        SecureField("Passcode", text: ValueBox("").binding, prompt: Text("A secret"))
      }.labelsHidden())
    #expect(texts(in: hidden.ops).isEmpty)
    #expect(findNode(role: .textField, label: "Name", in: hidden.tree) != nil)
    #expect(findNode(role: .textField, label: "Passcode", in: hidden.tree) != nil)
  }

  // MARK: 7. circular ProgressView and ProgressViewStyle

  @Test
  func `the progress view styles resolve, and the environment's is automatic, a bar, by default`() {
    #expect(AutomaticProgressViewStyle().resolved == .linear)
    #expect(LinearProgressViewStyle().resolved == .linear)
    #expect(CircularProgressViewStyle().resolved == .circular)
    let env = EnvironmentValues()
    #expect(env.progressViewStyle == .linear)
    // The automatic and the linear style draw the bar as no style does.
    let plain = render(ProgressView("Download", value: 0.5).frame(width: 100))
    let automatic = render(
      ProgressView("Download", value: 0.5).progressViewStyle(.automatic).frame(width: 100))
    let linear = render(
      ProgressView("Download", value: 0.5).progressViewStyle(.linear).frame(width: 100))
    #expect(automatic.ops.snapshot == plain.ops.snapshot)
    #expect(linear.ops.snapshot == plain.ops.snapshot)
    // The bar: its track, the hairline inside it, and the half that is filled in a clip.
    #expect(plain.ops.count == 6)
    // The 100 pt bar is centered in the 240 pt surface, its 6 pt track 6 pt down.
    let gray = Color(red: 0xE8 / 255.0, green: 0xE8 / 255.0, blue: 0xE8 / 255.0)
    #expect(
      plain.ops.contains(
        .fillLinearGradient(
          Rect(x: 70, y: 6, width: 100, height: 6), cornerRadius: 3, continuous: false,
          start: Point(x: 70, y: 6), end: Point(x: 70, y: 12),
          stops: [GradientStop(color: gray, location: 0), GradientStop(color: gray, location: 1)])))
  }

  @Test
  func
    `a circular progress view is a spinner of eight radial ticks whose opacities step with the phase, by size and appearance`()
  {
    let renderer = SequoiaProgressRenderer()
    #expect(SequoiaProgressRenderer.spinnerDiameter(for: .mini) == 12)
    #expect(SequoiaProgressRenderer.spinnerDiameter(for: .small) == 16)
    #expect(SequoiaProgressRenderer.spinnerDiameter(for: .regular) == 20)
    #expect(SequoiaProgressRenderer.spinnerDiameter(for: .large) == 24)
    let frame = Rect(x: 0, y: 0, width: 20, height: 20)
    for theme in [SequoiaTheme.light, .dark] {
      let scheme = "\(theme.colorScheme)"
      let filled = SequoiaTrackColors.of(theme).filled
      func ticks(_ value: SequoiaProgressValue, appearsActive: Bool = true) -> [(
        degrees: Double, color: Color
      )] {
        let ops = renderer.renderCircular(
          label: "Sync", value: value, appearsActive: appearsActive, frame: frame, theme: theme
        ).drawOps
        // Each tick is drawn in a space of its own, turned about the spinner's center: save, translate, rotate, fill,
        // restore.
        #expect(ops.count == 8 * 5, Comment(rawValue: scheme))
        var result: [(Double, Color)] = []
        for index in 0..<8 {
          let tick = Array(ops[(index * 5)..<(index * 5 + 5)])
          #expect(tick[0] == .save, Comment(rawValue: scheme))
          #expect(tick[1] == .translate(x: 10, y: 10), Comment(rawValue: scheme))
          guard case .rotate(let degrees) = tick[2],
            case .fillRoundedRect(_, _, let color) = tick[3]
          else {
            Issue.record("\(scheme): a tick is not turned and filled: \(tick[2]), \(tick[3])")
            continue
          }
          #expect(tick[4] == .restore, Comment(rawValue: scheme))
          result.append((degrees, color))
        }
        return result
      }
      // Indeterminate: the ticks turn clockwise from the top. At phase 0 the top tick leads, in the filled color at
      // full opacity; the trail is behind it, counter-clockwise, each tick fainter by an eighth of the way down to
      // 0.2, so the tick before the leader, at 315 degrees, is the brightest of the trail and the one after it, at 45
      // degrees, the faintest.
      let start = ticks(.indeterminate(phase: 0))
      #expect(
        start.map(\.degrees) == [0, 45, 90, 135, 180, 225, 270, 315], Comment(rawValue: scheme))
      let fade = 0.8 / 7
      // The opacity of the tick `behind` steps behind the leading one.
      func opacity(behind: Int) -> Double { 0.2 + fade * Double(7 - behind) }
      let expectedAlphas = (0..<8).map { opacity(behind: (8 - $0) % 8) }
      #expect(
        zip(start.map(\.color.alpha), expectedAlphas).allSatisfy { abs($0 - $1) < 1e-9 },
        Comment(rawValue: scheme))
      #expect(start[0].color == filled, Comment(rawValue: scheme))
      #expect(start[1].color == filled.opacity(0.2), Comment(rawValue: scheme))
      #expect(abs(start[7].color.alpha - opacity(behind: 1)) < 1e-9, Comment(rawValue: scheme))
      #expect(start[1].color.red == filled.red, Comment(rawValue: scheme))
      #expect(start[1].color.green == filled.green, Comment(rawValue: scheme))
      // Half a turn later the bottom tick leads, the one before it is the brightest of the trail.
      let half = ticks(.indeterminate(phase: 0.5))
      #expect(half[4].color == filled, Comment(rawValue: scheme))
      #expect(abs(half[3].color.alpha - opacity(behind: 1)) < 1e-9, Comment(rawValue: scheme))
      #expect(half[5].color == filled.opacity(0.2), Comment(rawValue: scheme))
      #expect(half.map(\.degrees) == start.map(\.degrees), Comment(rawValue: scheme))
      // A phase past one turn wraps.
      #expect(
        ticks(.indeterminate(phase: 2.5)).map(\.color) == half.map(\.color),
        Comment(rawValue: scheme))
      // Determinate: the first half of the ticks in the filled color and the rest in the unfilled track's, all opaque.
      let determinate = ticks(.determinate(0.5))
      let unfilled = SequoiaTrackColors.of(theme).unfilled
      #expect(determinates(determinate, in: filled) == [0, 1, 2, 3], Comment(rawValue: scheme))
      #expect(determinates(determinate, in: unfilled) == [4, 5, 6, 7], Comment(rawValue: scheme))
      #expect(
        ticks(.determinate(-1)).map(\.color) == Array(repeating: unfilled, count: 8),
        Comment(rawValue: scheme))
      #expect(
        ticks(.determinate(2)).map(\.color) == Array(repeating: filled, count: 8),
        Comment(rawValue: scheme))
      // In a window that is not active the filled color is the inactive track's.
      let inactive = ticks(.indeterminate(phase: 0), appearsActive: false)
      #expect(inactive[0].color == theme.colors.trackInactive, Comment(rawValue: scheme))
      // The tick of a 20 pt spinner: 2 pt wide and 5 pt long, from 1 pt inside its edge.
      let ops = renderer.renderCircular(
        label: "Sync", value: .indeterminate(phase: 0), frame: frame, theme: theme
      ).drawOps
      guard case .fillRoundedRect(let rect, let cornerRadius, _) = ops[3] else {
        Issue.record("\(scheme): the first tick is not a rounded rect: \(ops[3])")
        continue
      }
      #expect(rect == Rect(x: -1, y: -9, width: 2, height: 5), Comment(rawValue: scheme))
      #expect(cornerRadius == 1, Comment(rawValue: scheme))
      // In a frame wider than the spinner the spinner keeps its size, centered in it: only the translation differs.
      let wide = renderer.renderCircular(
        label: "Sync", value: .indeterminate(phase: 0),
        frame: Rect(x: 5, y: 5, width: 30, height: 20),
        theme: theme
      ).drawOps
      func translations(_ ops: [DrawOp]) -> [DrawOp] {
        ops.filter {
          if case .translate = $0 { return false }
          return true
        }
      }
      #expect(translations(wide) == translations(ops), Comment(rawValue: scheme))
      #expect(wide[1] == .translate(x: 20, y: 15), Comment(rawValue: scheme))
    }
    // Light and Dark draw the spinner apart.
    let light = renderer.renderCircular(
      label: "Sync", value: .indeterminate(phase: 0), frame: frame, theme: .light
    ).drawOps
    let dark = renderer.renderCircular(
      label: "Sync", value: .indeterminate(phase: 0), frame: frame, theme: .dark
    ).drawOps
    #expect(light.snapshot != dark.snapshot)
    // The linear renderer's drawing is the bar's, unchanged by the spinner's.
    let bar = renderer.render(label: "Sync", value: .determinate(0.5), frame: frame, theme: .light)
      .drawOps
    #expect(bar.count == 6)
  }

  @Test
  func
    `a circular ProgressView is of its own size by control size, tells indeterminate or a percentage, and turns with its animation`()
    throws
  {
    let theme = SequoiaTheme.light
    var mounted = render(
      VStack(spacing: 10) {
        ProgressView("Sync", value: nil).progressViewStyle(.circular)
        ProgressView("Load", value: 0.25, total: 1).progressViewStyle(.circular)
        ProgressView(value: nil, style: .circular).controlSize(.mini)
        ProgressView("Big", value: nil).progressViewStyle(.circular).controlSize(.large)
        ProgressView("Bar", value: 0.5).progressViewStyle(.circular).frame(width: 100, height: 100)
      })
    let sync = try #require(findNode(role: .group, label: "Sync", in: mounted.tree))
    let load = try #require(findNode(role: .group, label: "Load", in: mounted.tree))
    let mini = try #require(findNode(role: .group, label: "", in: mounted.tree))
    let big = try #require(findNode(role: .group, label: "Big", in: mounted.tree))
    let bar = try #require(findNode(role: .group, label: "Bar", in: mounted.tree))
    #expect(sync.info.bounds.size == Size(width: 20, height: 20))
    #expect(sync.info.value == "indeterminate")
    #expect(load.info.bounds.size == Size(width: 20, height: 20))
    #expect(load.info.value == "25%")
    #expect(mini.info.bounds.size == Size(width: 12, height: 12))
    #expect(big.info.bounds.size == Size(width: 24, height: 24))
    // In a frame larger than itself it is centered, at its own size.
    #expect(bar.info.bounds.size == Size(width: 20, height: 20))
    #expect(center(of: bar.info.bounds).x == 120)
    #expect(sync.info.actions.isEmpty)
    #expect(texts(in: mounted.ops).isEmpty)
    // Eight ticks of the filled color, the top one at full opacity.
    #expect(rotateDegrees(in: mounted.ops).count == 5 * 8)
    let syncOps = Array(mounted.ops[0..<40])
    #expect(ops(mentioning: SequoiaTrackColors.of(theme).filled, in: syncOps).count == 1)
    // The view turns by itself, by the track it starts: its track begins at the first tick, and a quarter of a second
    // on the phase is a quarter turn, the third tick from the top, at 90 degrees, leading at full opacity.
    #expect(mounted.graph.hasActiveAnimations(for: mounted.surface))
    let before = mounted.ops.snapshot
    #expect(mounted.graph.tickAnimations(surface: mounted.surface, at: 0))
    #expect(mounted.graph.tickAnimations(surface: mounted.surface, at: 0.25))
    _ = mounted.render()
    #expect(mounted.ops.snapshot != before)
    let turned = Array(mounted.ops[0..<40])
    let leading = turned.firstIndex { mentions($0, SequoiaTrackColors.of(theme).filled) }
    #expect(leading.map { $0 / 5 } == 2)
    // It takes no focus.
    #expect(!mounted.key(.tab))
    // Light and Dark draw it apart.
    let light = render(ProgressView("Sync", value: nil).progressViewStyle(.circular))
    let dark = render(
      ProgressView("Sync", value: nil).progressViewStyle(.circular).sequoiaTheme(.dark))
    #expect(light.ops.snapshot != dark.ops.snapshot)
  }

  // MARK: 8. disabled segments

  @Test
  func
    `a segment of disabledSegments is titled in the disabled label color, names no action and is not highlighted`()
  {
    let theme = SequoiaTheme.light
    let renderer = SequoiaSegmentedRenderer()
    let frame = Rect(x: 0, y: 0, width: 150, height: 22)
    let segments = ["Chocolate", "Vanilla", "Strawberry"]
    func render(_ disabled: Set<Int>, hovered: Int? = nil, pressed: Int? = nil)
      -> RenderedSegmentedControl
    {
      renderer.render(
        label: "Flavor", segments: segments, selectedIndex: 0, hoveredIndex: hovered,
        pressedIndex: pressed, disabledSegments: disabled, frame: frame, theme: theme,
        textMeasurer: FixedWidthTextMeasurer())
    }
    let none = render([])
    let vanillaDisabled = render([1])
    // With no disabled segment, every title is in the label color and every segment can be pressed.
    for title in segments {
      #expect(textStyles(of: title, in: none.drawOps).first?.color == theme.colors.labelPrimary)
    }
    #expect(none.segmentAccessibility.map(\.actions) == [[.press], [.press], [.press]])
    // A disabled segment's title is in the disabled color and it names no action; the others are as before.
    #expect(
      textStyles(of: "Vanilla", in: vanillaDisabled.drawOps).map(\.color) == [
        theme.colors.labelDisabled
      ])
    #expect(
      textStyles(of: "Chocolate", in: vanillaDisabled.drawOps).first?.color
        == theme.colors.labelPrimary)
    #expect(
      textStyles(of: "Strawberry", in: vanillaDisabled.drawOps).first?.color
        == theme.colors.labelPrimary)
    #expect(vanillaDisabled.segmentAccessibility.map(\.actions) == [[.press], [], [.press]])
    #expect(vanillaDisabled.segmentAccessibility.map(\.label) == segments)
    #expect(vanillaDisabled.segmentAccessibility.map(\.value) == ["selected", nil, nil])
    // Only the title's color changes: everything else is drawn as it is with no disabled segment.
    #expect(vanillaDisabled.drawOps.count == none.drawOps.count)
    #expect(
      zip(vanillaDisabled.drawOps, none.drawOps).filter { $0 != $1 }.allSatisfy { op, _ in
        texts(in: [op]) == ["Vanilla"]
      })
    // A disabled segment is not highlighted while hovered or pressed, and the selected pill is drawn as before.
    let highlighted = render([1], hovered: 1, pressed: 1)
    #expect(highlighted.drawOps == vanillaDisabled.drawOps)
    let hoveredEnabled = render([1], hovered: 2)
    #expect(hoveredEnabled.drawOps != vanillaDisabled.drawOps)
    // The control disabled itself: every segment titled so and naming no action.
    let all = renderer.render(
      label: "Flavor", segments: segments, selectedIndex: 0, disabledSegments: [1],
      state: .disabled,
      frame: frame, theme: theme, textMeasurer: FixedWidthTextMeasurer())
    #expect(all.segmentAccessibility.map(\.actions) == [[], [], []])
    for title in segments {
      #expect(textStyles(of: title, in: all.drawOps).first?.color == theme.colors.labelDisabled)
    }
    // In Dark the disabled title is the Dark theme's.
    let dark = renderer.render(
      label: "Flavor", segments: segments, selectedIndex: 0, disabledSegments: [1], frame: frame,
      theme: .dark, textMeasurer: FixedWidthTextMeasurer())
    #expect(
      textStyles(of: "Vanilla", in: dark.drawOps).first?.color
        == SequoiaTheme.dark.colors.labelDisabled)
    #expect(dark.drawOps.snapshot != vanillaDisabled.drawOps.snapshot)
    // The container is as before: the group named for its label, telling the selected segment.
    #expect(vanillaDisabled.accessibility.role == .group)
    #expect(vanillaDisabled.accessibility.label == "Flavor")
    #expect(vanillaDisabled.accessibility.value == "Chocolate")
  }

  @Test
  func
    `a segmented control skips its disabled segments: a click changes nothing, and Left and Right step over them`()
    throws
  {
    let selection = ValueBox(0)
    let theme = SequoiaTheme.light
    var mounted = render(
      SegmentedControl(
        label: "Layout", segments: ["List", "Grid", "Column", "Row"],
        selectedIndex: selection.binding, disabledSegments: [1])
    )
    // The control is one node to accessibility, named for its label and telling the selected segment; its segments'
    // own records are the renderer's, held by the renderer test above.
    let group = try #require(findNode(role: .group, label: "Layout", in: mounted.tree))
    #expect(group.info.value == "List")
    #expect(group.info.actions == [.focus])
    #expect(textStyles(of: "Grid", in: mounted.ops).map(\.color) == [theme.colors.labelDisabled])
    #expect(textStyles(of: "List", in: mounted.ops).map(\.color) == [theme.colors.labelPrimary])
    let rects = SequoiaSegmentedRenderer().segmentRects(count: 4, in: group.info.bounds)
    let grid = rects[1]
    // A click on Grid changes nothing, and a press on it highlights nothing.
    let idle = mounted.ops.snapshot
    let pressed = mounted.press(at: center(of: grid))
    #expect(pressed.snapshot == idle)
    _ = mounted.release(at: center(of: grid))
    #expect(selection.value == 0)
    // A click on Column picks it, and a press on it highlights it.
    let columnPress = mounted.press(at: center(of: rects[2]))
    #expect(columnPress.snapshot != mounted.click(at: center(of: rects[2])).snapshot)
    #expect(selection.value == 2)
    // Left steps back over Grid to List, and Left again stays; Right steps over Grid to Column, and Right goes on to Row.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.left))
    #expect(selection.value == 0)
    #expect(mounted.key(.left))
    #expect(selection.value == 0)
    #expect(mounted.key(.right))
    #expect(selection.value == 2)
    #expect(mounted.key(.right))
    #expect(selection.value == 3)
    #expect(mounted.key(.right))
    #expect(selection.value == 3)
    _ = mounted.render()
    #expect(hasFocusRing(in: mounted.ops, color: theme.colors.focusRing))
    // A selection on a disabled segment is drawn selected, and Left and Right leave it for a segment that can be picked.
    selection.value = 1
    #expect(findNode(role: .group, label: "Layout", in: mounted.readTree())?.info.value == "Grid")
    #expect(mounted.key(.right))
    #expect(selection.value == 2)
    selection.value = 1
    _ = mounted.readTree()
    #expect(mounted.key(.left))
    #expect(selection.value == 0)
    // Where every segment is disabled, the arrows change nothing.
    let locked = ValueBox(0)
    let allDisabled = render(
      SegmentedControl(
        label: "Layout", segments: ["List", "Grid"], selectedIndex: locked.binding,
        disabledSegments: [0, 1]))
    #expect(allDisabled.key(.tab))
    #expect(allDisabled.key(.right))
    #expect(locked.value == 0)
    #expect(allDisabled.key(.left))
    #expect(locked.value == 0)
  }

  @Test
  func
    `a segmented picker draws a disabled option's segment disabled, takes no click on it, and steps over it`()
    throws
  {
    let selection = ValueBox("chip")
    let theme = SequoiaTheme.light
    var mounted = render(
      Picker("Flavor", selection: selection.binding) {
        Text("Chocolate").tag("chip")
        Text("Vanilla").tag("vanilla").disabled(true)
        Text("Strawberry").tag("berry")
      }.pickerStyle(.segmented))
    let group = try #require(findNode(role: .group, label: "Flavor", in: mounted.tree))
    #expect(textStyles(of: "Vanilla", in: mounted.ops).map(\.color) == [theme.colors.labelDisabled])
    #expect(group.info.value == "Chocolate")
    let rects = SequoiaSegmentedRenderer().segmentRects(count: 3, in: group.info.bounds)
    let idle = mounted.ops.snapshot
    let pressed = mounted.press(at: center(of: rects[1]))
    #expect(pressed.snapshot == idle)
    _ = mounted.release(at: center(of: rects[1]))
    #expect(selection.value == "chip")
    // Right steps over Vanilla to Strawberry, and stays there at the end; Left steps back over Vanilla to Chocolate.
    #expect(mounted.key(.tab))
    #expect(mounted.key(.right))
    #expect(selection.value == "berry")
    #expect(mounted.key(.right))
    #expect(selection.value == "berry")
    #expect(mounted.key(.left))
    #expect(selection.value == "chip")
    // In Dark the disabled segment is titled in the Dark theme's disabled color.
    let dark = render(
      Picker("Flavor", selection: .constant("chip")) {
        Text("Chocolate").tag("chip")
        Text("Vanilla").tag("vanilla").disabled(true)
      }.pickerStyle(.segmented).sequoiaTheme(.dark))
    #expect(
      textStyles(of: "Vanilla", in: dark.ops).map(\.color) == [
        SequoiaTheme.dark.colors.labelDisabled
      ])
  }
}

/// The indexes of the ticks in `ticks` drawn in `color`.
private func determinates(_ ticks: [(degrees: Double, color: Color)], in color: Color) -> [Int] {
  ticks.indices.filter { ticks[$0].color == color }
}

/// `Menu("Actions")` with an item and a disabled one.
@MainActor
private struct ActionsMenu: View {
  var log = MenuLog()

  var body: some View {
    Menu("Actions") {
      Button("Duplicate") { log.duplicates += 1 }
      Button("Locked") { log.locked += 1 }.disabled(true)
    }
  }
}

/// What the menus of the tests run, counted per item.
@Observable
@MainActor
private final class MenuLog {
  var duplicates = 0
  var locked = 0
}

extension Wave5AComponentsTests {
  @Test func `a segmented control with every segment disabled leaves an out of range selection`() {
    var selected = -1
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SegmentedControl(
        segments: ["A", "B"],
        selectedIndex: Binding(get: { selected }, set: { selected = $0 }),
        disabledSegments: [0, 1]))
    _ = graph.render(surface: surface, in: Size(width: 240, height: 40))
    _ = graph.sendKey(surface: surface, .tab)
    for key in [PrimitiveKey.left, .right] {
      _ = graph.sendKey(surface: surface, key)
      #expect(selected == -1)
    }
  }

  @Test func `a spinner in an empty frame draws no ticks`() {
    let ops = SequoiaProgressRenderer().renderCircular(
      label: "Sync", value: .indeterminate(phase: 0),
      frame: Rect(x: 0, y: 0, width: 0, height: 0), theme: .light
    ).drawOps
    #expect(ops.isEmpty)
  }

  @Test func `a switch and a checkbox on in an inactive window take the border of the off ones`() {
    for theme in [SequoiaTheme.light, .dark] {
      for style in SequoiaToggleStyle.allCases {
        func borders(isOn: Bool, active: Bool) -> [DrawOp] {
          var state = ControlState.normal
          state.appearsActive = active
          return SequoiaToggleRenderer().render(
            label: "", isOn: isOn, style: style, state: state,
            frame: Rect(x: 0, y: 0, width: 40, height: 20), theme: theme,
            textMeasurer: FixedWidthTextMeasurer()
          ).drawOps.filter {
            guard case .innerBorder = $0 else { return false }
            return true
          }
        }
        func stops(_ ops: [DrawOp]) -> [GradientStop] {
          guard case .innerBorder(_, _, _, _, let stops) = ops.first else { return [] }
          return stops
        }
        let off = stops(borders(isOn: false, active: false))
        #expect(!off.isEmpty)
        #expect(stops(borders(isOn: true, active: false)) == off, "\(theme.colorScheme) \(style)")
      }
    }
  }

  @Test func `a link button narrower than its title underlines no further than the title's room`() {
    let frame = Rect(x: 0, y: 0, width: 40, height: 22)
    var state = ControlState.normal
    state.isHovered = true
    let ops = SequoiaButtonRenderer().render(
      title: "A very long link title", style: .link, state: state, frame: frame,
      theme: .light, textMeasurer: FixedWidthTextMeasurer()
    ).drawOps
    let padding = SequoiaTheme.light.metrics(for: .regular).buttonHorizontalPadding
    let underlines = ops.compactMap { op -> Rect? in
      guard case .fillRect(let rect, _) = op, rect.height == 1 else { return nil }
      return rect
    }
    #expect(underlines.map(\.width) == [frame.width - padding * 2])
  }
}
