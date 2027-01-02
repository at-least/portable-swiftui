import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// How much room each Sequoia control takes up in a layout: the `intrinsicContentSize` AppKit gives it in
/// macOS 15.7.7, whatever the control draws inside.
@MainActor
@Suite struct SequoiaIntrinsicLayoutTests {
  /// What macOS 15.7.7 measures at one control size, but for `buttonPadding` at `.regular`: that one is set half a
  /// point wider, for titles in the bundled Inter to make buttons as wide as the measured ones.
  struct Measured: Sendable, CustomTestStringConvertible {
    var size: ControlSize
    var field: Double
    var button: Double
    var buttonPadding: Double
    var switchHeight: Double
    var checkbox: Double
    var slider: Double
    var progress: Double

    static let all = [
      Measured(
        size: .mini, field: 16, button: 13, buttonPadding: 5, switchHeight: 15, checkbox: 11,
        slider: 13, progress: 12),
      Measured(
        size: .small, field: 18, button: 16, buttonPadding: 6.5, switchHeight: 18, checkbox: 14,
        slider: 16, progress: 12),
      Measured(
        size: .regular, field: 22, button: 20, buttonPadding: 8.5, switchHeight: 22, checkbox: 16,
        slider: 20, progress: 18),
      Measured(
        size: .large, field: 28, button: 28, buttonPadding: 10, switchHeight: 22, checkbox: 16,
        slider: 20, progress: 18),
    ]

    var testDescription: String { "\(size)" }
  }

  private let options = [
    SequoiaRadioOption(id: "auto", label: "Automatic"),
    SequoiaRadioOption(id: "manual", label: "Manual"),
  ]

  /// The bounds of the node labelled "Control" of `view`, laid out at the size it asks for.
  private func bounds(of view: some View, at size: ControlSize) throws -> Rect {
    let graph = ViewGraph()
    let surface = graph.addSurface(view.controlSize(size))
    _ = graph.render(surface: surface, in: Size(width: 400, height: 200))
    let tree = try #require(graph.accessibilityTree(for: surface))
    return try #require(node(labelled: "Control", in: tree)).info.bounds
  }

  private func node(labelled label: String, in root: AccessibilityNode) -> AccessibilityNode? {
    if root.info.label == label { return root }
    for child in root.children {
      if let found = node(labelled: label, in: child) { return found }
    }
    return nil
  }

  @Test(arguments: Measured.all)
  func `the metrics of each control size are the measured ones`(measured: Measured) {
    for theme in [SequoiaTheme.light, .dark] {
      let metrics = theme.metrics(for: measured.size)
      #expect(metrics.height == measured.field)
      #expect(metrics.buttonHeight == measured.button)
      #expect(metrics.buttonHorizontalPadding == measured.buttonPadding)
      #expect(metrics.switchHeight == measured.switchHeight)
      #expect(metrics.checkboxHeight == measured.checkbox)
      #expect(metrics.radioHeight == measured.checkbox)
      #expect(metrics.sliderHeight == measured.slider)
      #expect(metrics.progressHeight == measured.progress)
    }
  }

  @Test(arguments: Measured.all)
  func `each control is as tall in a layout as its own metric says`(measured: Measured) throws {
    let size = measured.size
    let button = try bounds(of: Button("Control") {}, at: size)
    #expect(button.height == measured.button)
    let fontSize = SequoiaTheme.light.metrics(for: size).fontSize
    #expect(abs(button.width - (7 * 0.6 * fontSize + measured.buttonPadding * 2)) < 1e-9)
    // A menu's button is a button's, with its indicator, the chevron after its title, in the checkmark column of a
    // picker's popup button: 8 pt of gap and a 6 pt chevron.
    let menu = try bounds(of: Menu("Control") { Button("Item") {} }, at: size)
    #expect(menu.height == button.height)
    #expect(menu.width == button.width + 14)

    let toggle = Toggle("Control", isOn: .constant(true))
    #expect(try bounds(of: toggle.toggleStyle(.switch), at: size).height == measured.switchHeight)
    #expect(try bounds(of: toggle.toggleStyle(.checkbox), at: size).height == measured.checkbox)

    let slider = Slider(value: .constant(0.5)) { Text("Control") }
    #expect(try bounds(of: slider, at: size).height == measured.slider)
    #expect(
      try bounds(of: ProgressView("Control", value: 0.5), at: size).height == measured.progress)

    let column = RadioGroup(label: "Control", options: options, selection: .constant("auto"))
    #expect(try bounds(of: column, at: size).height == measured.checkbox * 2 + 6)
    let row = RadioGroup(
      label: "Control", options: options, selection: .constant("auto"), axis: .horizontal)
    #expect(try bounds(of: row, at: size).height == measured.checkbox)

    let field = TextField("Control", text: .constant(""))
    #expect(try bounds(of: field, at: size).height == measured.field)
    let segments = SegmentedControl(
      label: "Control", segments: ["A", "B"], selectedIndex: .constant(0))
    #expect(try bounds(of: segments, at: size).height == measured.field)
  }

  /// "Automatic" is 9 characters of 7.8 pt and "Manual" 6, each after a 14 pt circle and a 6 pt gap.
  @Test func `a horizontal radio group places and hits each option at its own width`() throws {
    var selected = "auto"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      RadioGroup(
        label: "Control", options: options,
        selection: Binding(get: { selected }, set: { selected = $0 }), axis: .horizontal,
        spacing: 12))
    let ops = graph.render(surface: surface, in: Size(width: 400, height: 40))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let group = try #require(node(labelled: "Control", in: tree)).info.bounds
    #expect(abs(group.width - (90.2 + 12 + 66.8)) < 1e-9)

    // The circles: "Manual" begins 12 pt after the end of "Automatic", and not in the second half of the group.
    let circles = ops.compactMap { op -> Rect? in
      guard case .fillLinearGradient(let rect, _, _, _, _, _) = op else { return nil }
      return rect
    }
    try #require(circles.count == 2)
    #expect(circles[0].x == group.x)
    #expect(abs(circles[1].x - (group.x + 102.2)) < 1e-9)

    func click(atX x: Double) {
      let position = Point(x: group.x + x, y: group.y + group.height / 2)
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: .primary, position: position, timestamp: 0))
      _ = graph.sendPointerEvent(
        surface: surface, .up(button: .primary, position: position, timestamp: 0.1))
    }
    // The gap between the options is neither's.
    click(atX: 96)
    #expect(selected == "auto")
    click(atX: 104)
    #expect(selected == "manual")
    click(atX: 89)
    #expect(selected == "auto")
  }
}
