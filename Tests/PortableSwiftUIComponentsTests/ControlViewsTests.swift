import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private func findAccessibilityNode(
  label: String,
  in root: AccessibilityNode
) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

private func hasFocusRing(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    switch op {
    case .strokeSquircle(_, _, let lineWidth, let strokeColor),
      .strokeRoundedRect(_, _, let lineWidth, let strokeColor):
      return lineWidth == 3 && strokeColor == color
    default:
      return false
    }
  }
}

private func textFamilies(in ops: [DrawOp]) -> [[String]] {
  ops.compactMap { op in
    guard case .text(_, let style, _, _) = op else { return nil }
    return style.families
  }
}

/// The node of `root` with `role` and `value`, depth first, which a control's own node is found by where its label
/// names nothing.
private func findNode(
  role: AccessibilityRole, value: String? = nil, in root: AccessibilityNode
) -> AccessibilityNode? {
  if root.info.role == role, root.info.value == value { return root }
  for child in root.children {
    if let found = findNode(role: role, value: value, in: child) { return found }
  }
  return nil
}

@MainActor
struct ControlViewsTests {
  @Test func `environment defaults, modifiers, theme resolution, and control state conversion`() {
    var env = EnvironmentValues()
    #expect(env.sequoiaTheme == .light)
    #expect(env.controlSize == .regular)
    #expect(resolvedSequoiaTheme(in: env) == .light)

    env.defaultFontFamilies = ["TestFont"]
    let resolved = resolvedSequoiaTheme(in: env)
    #expect(resolved.typography.families == ["TestFont"])
    #expect(resolved.colorScheme == .light)

    let activeHover = controlState(
      from: PrimitiveInteractionState(
        isHovered: true,
        isPressed: true,
        isFocused: true,
        isDisabled: false,
        appearsActive: true))
    #expect(activeHover.isHovered)
    #expect(activeHover.isPressed)
    #expect(activeHover.isFocused)
    #expect(!activeHover.isDisabled)
    #expect(activeHover.appearsActive)
    #expect(activeHover.showsFocusRing)

    // .preferredColorScheme(.dark) preserves custom accent color, typography, and radii.
    let customLight = SequoiaTheme(
      colorScheme: .light,
      accentColor: .purple,
      typography: SequoiaTypography(families: ["BundledSans"]),
      radii: SequoiaRadii(window: 12, panel: 9, focusRingOutset: 2, focusRingLineWidth: 3))
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Button("Themed") {}
        .preferredColorScheme(.dark)
        .sequoiaTheme(customLight)
        .controlSize(.large)
    )
    let ops = graph.render(surface: surface, in: Size(width: 200, height: 60))
    #expect(textFamilies(in: ops) == [["BundledSans"]])
    // A bordered button's fill tells the dark scheme was resolved: the dark bezel's opaque gray, where the light
    // one is white (SequoiaButtonVisualTests holds the colors).
    let expectedDarkFill = Color(red: 95 / 255.0, green: 95 / 255.0, blue: 95 / 255.0)
    #expect(
      ops.contains { op in
        if case .fillSquircle(_, _, let color) = op { return color == expectedDarkFill }
        return false
      })
    let bounds =
      graph.accessibilityTree(for: surface)
      .flatMap { findAccessibilityNode(label: "Themed", in: $0) }?.info.bounds
    #expect(bounds?.height == SequoiaTheme.dark.controlHeight(for: .large))
  }

  @Test func `button handles hover, press, cancelled release, click, focus ring, and keys`() throws
  {
    var tapCount = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Button("Save") { tapCount += 1 }.buttonStyle(.borderedProminent)
    )
    let idleOps = graph.render(surface: surface, in: Size(width: 200, height: 80))
    let bounds = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Save", in: $0) }?.info.bounds)
    let inside = center(of: bounds)
    let outside = Point(x: bounds.maxX + 40, y: bounds.maxY + 20)

    // Hover changes rendered DrawOps.
    _ = graph.sendPointerEvent(surface: surface, .move(position: inside, timestamp: 0))
    let hoverOps = graph.drawOps(for: surface)
    #expect(hoverOps.snapshot != idleOps.snapshot)

    // Press inside changes DrawOps, drag outside and release does NOT fire action.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: inside, timestamp: 0.1))
    let pressOps = graph.drawOps(for: surface)
    #expect(pressOps.snapshot != hoverOps.snapshot)
    _ = graph.sendPointerEvent(surface: surface, .move(position: outside, timestamp: 0.2))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: outside, timestamp: 0.3))
    #expect(tapCount == 0)

    // Secondary button click does not fire action.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: inside, timestamp: 0.4))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .secondary, position: inside, timestamp: 0.5))
    #expect(tapCount == 0)

    // Primary click inside fires action.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: inside, timestamp: 1.0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: inside, timestamp: 1.1))
    #expect(tapCount == 1)

    // Tab focus ring, Space/Enter activation, and inactive window suppression.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      hasFocusRing(in: graph.drawOps(for: surface), color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.sendKey(surface: surface, .space))
    #expect(tapCount == 2)
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(tapCount == 3)
    #expect(!graph.sendKey(surface: surface, .escape))

    graph.updateSurfaceEnvironment(surface) { $0.appearsActive = false }
    #expect(
      !hasFocusRing(in: graph.drawOps(for: surface), color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.focusedID(for: surface) != nil)
  }

  @Test func `toggle switch and checkbox toggle on click and space or enter`() throws {
    var switchValue = false
    var checkboxValue = true
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 8) {
        Toggle("Auto Save", isOn: Binding(get: { switchValue }, set: { switchValue = $0 }))
          .toggleStyle(.switch)
        Toggle("Spell Check", isOn: Binding(get: { checkboxValue }, set: { checkboxValue = $0 }))
          .toggleStyle(.checkbox)
      }
    )
    _ = graph.render(surface: surface, in: Size(width: 240, height: 100))

    let switchNode = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Auto Save", in: $0) })
    let checkboxNode = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Spell Check", in: $0) })
    #expect(switchNode.info.value == "off")
    #expect(checkboxNode.info.value == "on")

    // Click switch on.
    let switchCenter = center(of: switchNode.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: switchCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: switchCenter, timestamp: 0.1))
    #expect(switchValue)
    _ = graph.render(surface: surface, in: Size(width: 240, height: 100))
    #expect(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Auto Save", in: $0) }?.info.value == "on")

    // Click checkbox off.
    let checkboxCenter = center(of: checkboxNode.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: checkboxCenter, timestamp: 1.0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: checkboxCenter, timestamp: 1.1))
    #expect(!checkboxValue)

    // Keyboard activation via Tab + Space + Enter.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    #expect(!switchValue)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(checkboxValue)
  }

  @Test func `radio group hit-tests option rects, skips disabled, and cycles with arrow keys`()
    throws
  {
    let options = [
      SequoiaRadioOption(id: "fast", label: "Fast"),
      SequoiaRadioOption(id: "skip", label: "Unavailable", isDisabled: true),
      SequoiaRadioOption(id: "quality", label: "Quality"),
    ]
    var selected = "fast"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      RadioGroup(
        label: "Preset",
        options: options,
        selection: Binding(get: { selected }, set: { selected = $0 }),
        axis: .vertical)
    )
    _ = graph.render(surface: surface, in: Size(width: 240, height: 120))
    let groupBounds = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Preset", in: $0) }?.info.bounds)
    let rects = SequoiaRadioGroupRenderer().optionRects(
      of: options, axis: .vertical, spacing: 6, in: groupBounds,
      textMeasurer: FixedWidthTextMeasurer())

    // Clicking disabled option does not change selection.
    let disabledCenter = center(of: rects[1])
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: disabledCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: disabledCenter, timestamp: 0.1))
    #expect(selected == "fast")

    // Pressing and dragging on enabled option renders pressed feedback; clicking selects it.
    let qualityCenter = center(of: rects[2])
    let beforePress = graph.drawOps(for: surface).snapshot
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: qualityCenter, timestamp: 1.0))
    #expect(graph.drawOps(for: surface).snapshot != beforePress)
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: qualityCenter, timestamp: 1.1))
    #expect(selected == "quality")

    // Arrow keys wrap and skip disabled options.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      hasFocusRing(in: graph.drawOps(for: surface), color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(selected == "fast")
    #expect(graph.sendKey(surface: surface, .up))
    #expect(selected == "quality")
    #expect(graph.sendKey(surface: surface, .right))
    #expect(selected == "fast")
    #expect(graph.sendKey(surface: surface, .left))
    #expect(selected == "quality")
    #expect(!graph.sendKey(surface: surface, .enter))
  }

  @Test func `slider supports drag capture clamping, step snapping, and keyboard stepping`() throws
  {
    var sliderValue = 50.0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Slider(
        value: Binding(get: { sliderValue }, set: { sliderValue = $0 }),
        in: 0...100,
        step: 10
      ) {
        Text("Volume")
      }
      .frame(width: 216, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 240, height: 60))
    let bounds = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Volume", in: $0) }?.info.bounds)
    let mid = center(of: bounds)

    // Press inside, drag far right beyond frame -> clamps to 100.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: mid, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface,
      .move(position: Point(x: bounds.maxX + 200, y: mid.y), timestamp: 0.1))
    #expect(sliderValue == 100)

    // Drag far left beyond frame -> clamps to 0.
    _ = graph.sendPointerEvent(
      surface: surface,
      .move(position: Point(x: bounds.x - 200, y: mid.y), timestamp: 0.2))
    #expect(sliderValue == 0)

    // Drag to ~44% and release outside keeps snapped value.
    let targetX = bounds.x + 8 + 200 * 0.44
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: targetX, y: mid.y), timestamp: 0.3))
    #expect(sliderValue == 40)
    _ = graph.sendPointerEvent(
      surface: surface,
      .up(button: .primary, position: Point(x: targetX, y: bounds.maxY + 50), timestamp: 0.4))
    #expect(sliderValue == 40)

    // Keyboard stepping: right, left, end, home.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      hasFocusRing(in: graph.drawOps(for: surface), color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.sendKey(surface: surface, .right))
    #expect(sliderValue == 50)
    #expect(graph.sendKey(surface: surface, .left))
    #expect(sliderValue == 40)
    #expect(graph.sendKey(surface: surface, .end))
    #expect(sliderValue == 100)
    #expect(graph.sendKey(surface: surface, .home))
    #expect(sliderValue == 0)
  }

  @Test
  func
    `button, toggle and slider take a label of any view, drawn beside or over the control's own chrome`()
    throws
  {
    var presses = 0
    var isOn = false
    var level = 0.5
    let theme = SequoiaTheme.light
    let metrics = theme.metrics(for: .regular)
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(alignment: .leading, spacing: 8) {
        Button(role: .destructive) {
          presses += 1
        } label: {
          HStack(spacing: 4) {
            Text("Remove")
            Circle().fill(theme.colors.destructive).frame(width: 8, height: 8)
          }
        }
        .buttonStyle(.borderedProminent)
        Toggle(isOn: Binding(get: { isOn }, set: { isOn = $0 })) {
          HStack(spacing: 2) {
            Text("Auto")
            Text("Sync")
          }
        }
        .toggleStyle(.checkbox)
        Slider(value: Binding(get: { level }, set: { level = $0 }), in: 0...1, step: 0.25) {
          HStack {
            Text("Level")
          }
        }
        .frame(width: 160, height: 22)
      }
      .frame(width: 240, height: 120)
    )
    let ops = graph.render(surface: surface, in: Size(width: 280, height: 160))
    let tree = try #require(graph.accessibilityTree(for: surface))

    // The button is the chrome behind its label: the accent gradient any prominent button is filled with, on the
    // button's bounds, under the label's own views, at least a button's height and a button's padding on either side
    // of the label.
    let button = try #require(findNode(role: .button, in: tree))
    let remove = try #require(findAccessibilityNode(label: "Remove", in: tree))
    #expect(button.info.bounds.height >= metrics.buttonHeight)
    #expect(
      button.info.bounds.width >= remove.info.bounds.width + metrics.buttonHorizontalPadding * 2)
    #expect(remove.info.bounds.x == button.info.bounds.x + metrics.buttonHorizontalPadding)
    #expect(button.info.actions == [.press, .focus])
    let bezel = button.info.bounds
    let buttonFill = ops.contains { op in
      guard case .fillLinearGradient(let rect, _, _, let start, let end, let stops) = op else {
        return false
      }
      return rect == bezel && start.y == bezel.y && end.y == bezel.maxY
        && stops.map(\.color) == [
          Color(red: 40 / 255.0, green: 125 / 255.0, blue: 1),
          Color(red: 1 / 255.0, green: 100 / 255.0, blue: 1),
        ]
    }
    #expect(buttonFill)
    #expect(
      ops.contains { op in
        guard case .text(let string, _, _, _) = op else { return false }
        return string == "Remove"
      })

    // A click anywhere on the button presses it, over the label too, and so do Space and Return once it is focused.
    let buttonCenter = center(of: remove.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: buttonCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: buttonCenter, timestamp: 0.1))
    #expect(presses == 1)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .space))
    #expect(presses == 2)
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(presses == 3)

    // The toggle's indicator is a checkbox beside its label, flipping on a click on either, and on Space when focused.
    let indicator = try #require(findNode(role: .button, value: "off", in: tree))
    let autoSync = try #require(findAccessibilityNode(label: "Auto", in: tree))
    #expect(indicator.info.bounds.width == metrics.checkboxSize)
    #expect(indicator.info.bounds.height == metrics.checkboxHeight)
    #expect(center(of: indicator.info.bounds).y == center(of: autoSync.info.bounds).y)
    #expect(autoSync.info.bounds.x == indicator.info.bounds.maxX + SequoiaToggleRenderer.labelGap)
    let indicatorCenter = center(of: indicator.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: indicatorCenter, timestamp: 0.2))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: indicatorCenter, timestamp: 0.3))
    #expect(isOn)
    let labelCenter = center(of: autoSync.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: labelCenter, timestamp: 0.4))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: labelCenter, timestamp: 0.5))
    #expect(!isOn)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(isOn)

    // The slider of a label that is not one Text names itself by nothing, and still drags and steps.
    let slider = try #require(findNode(role: .group, value: "0.5", in: tree))
    #expect(slider.info.label == "")
    #expect(slider.info.bounds.width == 160)
    #expect(
      !ops.contains { op in
        guard case .text(let string, _, _, _) = op else { return false }
        return string == "Level"
      })
    let sliderMid = center(of: slider.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: sliderMid, timestamp: 0.6))
    _ = graph.sendPointerEvent(
      surface: surface,
      .move(position: Point(x: slider.info.bounds.maxX, y: sliderMid.y), timestamp: 0.7))
    _ = graph.sendPointerEvent(
      surface: surface,
      .up(
        button: .primary, position: Point(x: slider.info.bounds.maxX, y: sliderMid.y),
        timestamp: 0.8))
    #expect(level == 1)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .left))
    #expect(level == 0.75)

    // The slider of a label that is one Text names itself by it, as `Slider(value:in:label:)` promises.
    let textLabeled = graph.addSurface(
      Slider(value: .constant(0.25), in: 0...1) {
        Text("Balance")
      }
      .frame(width: 100, height: 22)
    )
    _ = graph.render(surface: textLabeled, in: Size(width: 120, height: 40))
    let balance = try #require(
      graph.accessibilityTree(for: textLabeled).flatMap {
        findAccessibilityNode(label: "Balance", in: $0)
      })
    #expect(balance.info.role == .group)
    #expect(balance.info.value == "0.25")

    // A disabled button of any label presses nothing.
    var disabledPresses = 0
    let disabled = graph.addSurface(
      Button {
        disabledPresses += 1
      } label: {
        Text("Locked")
      }
      .disabled(true)
      .frame(width: 100, height: 40)
    )
    _ = graph.render(surface: disabled, in: Size(width: 120, height: 60))
    let locked = try #require(
      graph.accessibilityTree(for: disabled).flatMap {
        findAccessibilityNode(label: "Locked", in: $0)
      })
    let lockedCenter = center(of: locked.info.bounds)
    _ = graph.sendPointerEvent(
      surface: disabled, .down(button: .primary, position: lockedCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: disabled, .up(button: .primary, position: lockedCenter, timestamp: 0.1))
    #expect(disabledPresses == 0)
    let chrome = try #require(
      graph.accessibilityTree(for: disabled).flatMap { findNode(role: .button, in: $0) })
    #expect(chrome.info.actions.isEmpty)
    #expect(!graph.sendKey(surface: disabled, .tab))
  }

  @Test func `progress view renders determinate and animated indeterminate states`() throws {
    let graph = ViewGraph()
    let determinateSurface = graph.addSurface(
      ProgressView("Upload", value: 25, total: 50, style: .linear)
        .frame(width: 200, height: 12)
    )
    let detOps = graph.render(surface: determinateSurface, in: Size(width: 240, height: 40))
    let detNode = try #require(
      graph.accessibilityTree(for: determinateSurface)
        .flatMap { findAccessibilityNode(label: "Upload", in: $0) })
    #expect(detNode.info.value == "50%")
    #expect(detNode.info.actions.isEmpty)
    #expect(!detOps.isEmpty)

    let indeterminateSurface = graph.addSurface(
      ProgressView("Syncing", value: nil, style: .linear)
        .frame(width: 200, height: 12)
    )
    let startOps = graph.render(surface: indeterminateSurface, in: Size(width: 240, height: 40))
    let indNode = try #require(
      graph.accessibilityTree(for: indeterminateSurface)
        .flatMap { findAccessibilityNode(label: "Syncing", in: $0) })
    #expect(indNode.info.value == "indeterminate")

    // The view sweeps by itself: its track starts at the first tick and has carried the sweep on by the next.
    #expect(graph.hasActiveAnimations(for: indeterminateSurface))
    #expect(graph.tickAnimations(surface: indeterminateSurface, at: 0))
    #expect(graph.tickAnimations(surface: indeterminateSurface, at: 0.5))
    let midOps = graph.render(surface: indeterminateSurface, in: Size(width: 240, height: 40))
    #expect(midOps.snapshot != startOps.snapshot)

    // ProgressView is not focusable.
    #expect(!graph.sendKey(surface: indeterminateSurface, .tab))
  }

  @Test func `segmented control hit-tests segments and handles left and right arrows`() throws {
    var selectedIndex = 1
    let segments = ["List", "Grid", "Column"]
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SegmentedControl(
        label: "Layout",
        segments: segments,
        selectedIndex: Binding(get: { selectedIndex }, set: { selectedIndex = $0 })
      )
      .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 60))
    let bounds = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Layout", in: $0) }?.info.bounds)
    let rects = SequoiaSegmentedRenderer().segmentRects(count: segments.count, in: bounds)

    let beforePress = graph.drawOps(for: surface).snapshot
    let columnCenter = center(of: rects[2])
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: columnCenter, timestamp: 0))
    #expect(graph.drawOps(for: surface).snapshot != beforePress)
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: columnCenter, timestamp: 0.1))
    #expect(selectedIndex == 2)

    // Left / right arrows clamp at boundaries.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      hasFocusRing(in: graph.drawOps(for: surface), color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.sendKey(surface: surface, .right))
    #expect(selectedIndex == 2)
    #expect(graph.sendKey(surface: surface, .left))
    #expect(selectedIndex == 1)
    #expect(graph.sendKey(surface: surface, .left))
    #expect(selectedIndex == 0)
    #expect(graph.sendKey(surface: surface, .left))
    #expect(selectedIndex == 0)
  }

  @Test func `material panel wraps content with light and dark material surfaces`() {
    let graph = ViewGraph()
    let lightSurface = graph.addSurface(
      MaterialPanel(.popover, cornerRadius: 12, hasShadow: true) {
        Text("Details").padding(12)
      }
      .environment(\.defaultFontFamilies, ["BundledFont"])
    )
    let lightOps = graph.render(surface: lightSurface, in: Size(width: 200, height: 100))
    #expect(
      lightOps.contains { op in
        if case .blurShadow = op { return true }
        return false
      })
    #expect(
      lightOps.contains { op in
        if case .backdropBlur(_, let radius, _, _) = op { return radius == 12 }
        return false
      })
    #expect(
      lightOps.contains { op in
        if case .innerBorder(_, let radius, _, let lineWidth, _) = op {
          return radius == 12 && lineWidth == 0.5
        }
        return false
      })
    #expect(textFamilies(in: lightOps) == [["BundledFont"]])

    let darkSurface = graph.addSurface(
      MaterialPanel(.hud, hasShadow: false) {
        Text("Overlay").padding(8)
      }
      .sequoiaTheme(.dark)
      .environment(\.defaultFontFamilies, ["BundledFont"])
    )
    let darkOps = graph.render(surface: darkSurface, in: Size(width: 200, height: 100))
    #expect(
      !darkOps.contains { op in
        if case .blurShadow = op { return true }
        return false
      })
    #expect(
      darkOps.contains { op in
        if case .backdropBlur = op { return true }
        return false
      })
    #expect(lightOps.snapshot != darkOps.snapshot)
  }

  @Test func `disabled controls block interaction, omit actions, and focus ring skips them`()
    throws
  {
    var buttonFired = false
    var toggleValue = false
    var radioValue = "a"
    var sliderValue = 0.5
    var segmentIndex = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 6) {
        Button("DisabledButton") { buttonFired = true }.disabled(true)
        Toggle(
          "DisabledToggle",
          isOn: Binding(get: { toggleValue }, set: { toggleValue = $0 })
        )
        .disabled(true)
        RadioGroup(
          label: "DisabledRadio",
          options: [
            SequoiaRadioOption(id: "a", label: "A"), SequoiaRadioOption(id: "b", label: "B"),
          ],
          selection: Binding(get: { radioValue }, set: { radioValue = $0 })
        )
        .disabled(true)
        Slider(value: Binding(get: { sliderValue }, set: { sliderValue = $0 })) {
          Text("DisabledSlider")
        }
        .disabled(true)
        SegmentedControl(
          label: "DisabledSeg",
          segments: ["One", "Two"],
          selectedIndex: Binding(get: { segmentIndex }, set: { segmentIndex = $0 })
        )
        .disabled(true)
        Button("EnabledTail") {}
      }
      .environment(\.defaultFontFamilies, ["TestSans"])
    )
    let ops = graph.render(surface: surface, in: Size(width: 260, height: 260))

    // Every rendered text op carries defaultFontFamilies.
    let families = textFamilies(in: ops)
    #expect(!families.isEmpty)
    #expect(families.allSatisfy { $0 == ["TestSans"] })

    // Tab skips every disabled control and lands on EnabledTail.
    #expect(graph.sendKey(surface: surface, .tab))
    let enabledNode = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "EnabledTail", in: $0) })
    #expect(!enabledNode.info.actions.isEmpty)

    for label in [
      "DisabledButton", "DisabledToggle", "DisabledRadio", "DisabledSlider", "DisabledSeg",
    ] {
      let node = try #require(
        graph.accessibilityTree(for: surface)
          .flatMap { findAccessibilityNode(label: label, in: $0) })
      #expect(node.info.actions.isEmpty)
      let pt = center(of: node.info.bounds)
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: .primary, position: pt, timestamp: 0))
      _ = graph.sendPointerEvent(
        surface: surface, .up(button: .primary, position: pt, timestamp: 0.1))
    }

    #expect(!buttonFired)
    #expect(!toggleValue)
    #expect(radioValue == "a")
    #expect(sliderValue == 0.5)
    #expect(segmentIndex == 0)

    // With only one enabled focusable control, Shift-Tab produces no transition and keeps focus on EnabledTail.
    let focusedID = graph.focusedID(for: surface)
    #expect(!graph.sendKey(surface: surface, .tab, shift: true))
    #expect(graph.focusedID(for: surface) == focusedID)
  }

  @Test func `light and dark themes emit distinct DrawOps across controls`() {
    let graph = ViewGraph()
    func build(_ theme: SequoiaTheme) -> some View {
      VStack(spacing: 6) {
        Button("OK") {}.buttonStyle(.borderedProminent)
        Toggle("Sync", isOn: .constant(true)).toggleStyle(.switch)
        RadioGroup(
          label: "Mode",
          options: [SequoiaRadioOption(id: "a", label: "Auto")],
          selection: .constant("a"))
        Slider(value: .constant(0.6)) {
          Text("Level")
        }
        ProgressView("Progress", value: 0.4)
        SegmentedControl(label: "Tabs", segments: ["A", "B"], selectedIndex: .constant(0))
      }
      .sequoiaTheme(theme)
    }

    let lightSurface = graph.addSurface(build(.light))
    let darkSurface = graph.addSurface(build(.dark))
    let lightOps = graph.render(surface: lightSurface, in: Size(width: 240, height: 240))
    let darkOps = graph.render(surface: darkSurface, in: Size(width: 240, height: 240))
    #expect(lightOps.snapshot != darkOps.snapshot)
  }

  @Test func `SwiftUI style modifiers and default List row height work via EnvironmentValues`()
    throws
  {
    let graph = ViewGraph()
    var saved = false
    var syncEnabled = false
    var level = 0.25

    let surface = graph.addSurface(
      VStack(alignment: .leading, spacing: 8) {
        Button("Save") { saved = true }
          .buttonStyle(.borderedProminent)
        Toggle("Sync", isOn: Binding(get: { syncEnabled }, set: { syncEnabled = $0 }))
          .toggleStyle(.checkbox)
        Slider(value: Binding(get: { level }, set: { level = $0 }), in: 0...1)
        ProgressView(value: 0.5)
          .progressViewStyle(.linear)
        VirtualizedList(0..<20) { index in
          Text("Row \(index)")
        }
        .frame(height: 84)
      }
      .environment(\.defaultMinListRowHeight, 28)
    )

    let ops = graph.render(surface: surface, in: Size(width: 240, height: 260))
    #expect(!ops.isEmpty)

    let tree = try #require(graph.accessibilityTree(for: surface))
    let buttonNode = try #require(findAccessibilityNode(label: "Save", in: tree))
    let buttonCenter = center(of: buttonNode.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: buttonCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: buttonCenter, timestamp: 0.05))
    #expect(saved)

    let toggleNode = try #require(findAccessibilityNode(label: "Sync", in: tree))
    let toggleCenter = center(of: toggleNode.info.bounds)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: toggleCenter, timestamp: 0.1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: toggleCenter, timestamp: 0.15))
    #expect(syncEnabled)

    // Checkbox style renders a squircle box and vector checkmark when enabled.
    let toggledOps = graph.render(surface: surface, in: Size(width: 240, height: 260))
    let hasVectorCheckmark = toggledOps.contains { op in
      if case .rotate(let degrees) = op { return degrees == -45 }
      return false
    }
    #expect(hasVectorCheckmark)
  }
}

/// A switch's state, observed so that a change reconciles the toggle bound to it.
@Observable
@MainActor
private final class ThumbModel {
  var isOn = false
}

/// The left edge of the switch's knob, which alone of a toggle casts a shadow.
private func knobX(in ops: [DrawOp]) -> Double? {
  for op in ops {
    if case .blurShadow(let rect, _, _, _, _, _, _) = op { return rect.x }
  }
  return nil
}

extension ControlViewsTests {
  @Test func `a switch bound to a value nothing observes draws its thumb at the end isOn names`()
    throws
  {
    for titled in [true, false] {
      var isOn = false
      let binding = Binding(get: { isOn }, set: { isOn = $0 })
      let graph = ViewGraph()
      let surface = graph.addSurface(
        Group {
          if titled {
            Toggle("Auto Save", isOn: binding)
          } else {
            Toggle(isOn: binding) { EmptyView() }
          }
        }.toggleStyle(.switch))
      let size = Size(width: 240, height: 40)
      let off = try #require(knobX(in: graph.render(surface: surface, in: size)))

      #expect(graph.sendKey(surface: surface, .tab))
      #expect(graph.sendKey(surface: surface, .space))
      #expect(isOn)
      let on = try #require(knobX(in: graph.render(surface: surface, in: size)))
      #expect(on > off, "titled: \(titled)")

      #expect(graph.sendKey(surface: surface, .enter))
      #expect(!isOn)
      #expect(knobX(in: graph.render(surface: surface, in: size)) == off, "titled: \(titled)")
    }
  }

  @Test func `a reconcile while the thumb slides does not start the slide over`() throws {
    let model = ThumbModel()
    func toggle() -> some View {
      Toggle("Auto Save", isOn: Bindable(model).isOn).toggleStyle(.switch)
    }
    let graph = ViewGraph()
    let surface = graph.addSurface(toggle())
    let size = Size(width: 240, height: 40)
    let off = try #require(knobX(in: graph.render(surface: surface, in: size)))
    model.isOn = true
    _ = graph.render(surface: surface, in: size)
    #expect(graph.tickAnimations(surface: surface, at: 0))
    #expect(graph.tickAnimations(surface: surface, at: 0.125))
    let early = try #require(knobX(in: graph.render(surface: surface, in: size)))

    graph.updateSurface(surface, with: toggle())
    #expect(graph.render(surface: surface, in: size).isEmpty == false)
    #expect(graph.tickAnimations(surface: surface, at: 0.25))
    let later = try #require(knobX(in: graph.render(surface: surface, in: size)))
    let travelled = (early - off) / ToggleThumbAnimation.animation.evaluate(elapsed: 0.125).progress
    let expected = off + travelled * ToggleThumbAnimation.animation.evaluate(elapsed: 0.25).progress
    #expect(abs(later - expected) < 1e-9)
  }
}
