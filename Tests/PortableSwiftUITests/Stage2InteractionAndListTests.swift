import PortableSwiftUI
import Testing

@MainActor
private final class PrimitiveEventLog {
  var pointerActions: [PointerAction] = []
  var keys: [(PrimitiveKey, Bool)] = []
}

@MainActor
private struct TestInteractiveControl: CustomPrimitiveView {
  let label: String
  let width: Double
  let height: Double
  let focusable: Bool
  let trackID: AnimationTrackID?
  let log: PrimitiveEventLog
  let onClick: (@MainActor () -> Void)?

  init(
    label: String,
    width: Double = 80,
    height: Double = 28,
    focusable: Bool = true,
    trackID: AnimationTrackID? = nil,
    log: PrimitiveEventLog = PrimitiveEventLog(),
    onClick: (@MainActor () -> Void)? = nil
  ) {
    self.label = label
    self.width = width
    self.height = height
    self.focusable = focusable
    self.trackID = trackID
    self.log = log
    self.onClick = onClick
  }

  var isFocusable: Bool { focusable }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: width, height: height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let fillColor: Color
    if interaction.isDisabled {
      fillColor = Color(red: 0.5, green: 0.5, blue: 0.5, opacity: 1)
    } else if interaction.isPressed {
      fillColor = Color(red: 0.1, green: 0.2, blue: 0.9, opacity: 1)
    } else if interaction.isHovered {
      fillColor = Color(red: 0.2, green: 0.7, blue: 0.3, opacity: 1)
    } else {
      fillColor = Color(red: 0.9, green: 0.9, blue: 0.9, opacity: 1)
    }

    var ops: [DrawOp] = [.fillRect(frame, fillColor)]
    if interaction.isFocused {
      ops.append(
        .strokeSquircle(
          frame,
          cornerRadius: 6,
          lineWidth: 2,
          Color(red: 0.0, green: 0.45, blue: 1.0, opacity: 1)))
    }
    if let trackID, let value = interaction.animationValues[trackID] {
      ops.append(
        .text(
          "\(label):\(value)",
          TextStyle(families: [], size: 12, weight: .regular, color: Color.black),
          at: Point(x: frame.x, y: frame.y),
          width: max(frame.width, 1)))
    } else {
      ops.append(
        .text(
          label,
          TextStyle(families: [], size: 12, weight: .regular, color: Color.black),
          at: Point(x: frame.x, y: frame.y),
          width: max(frame.width, 1)))
    }
    return ops
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    var flags: [String] = []
    if interaction.isHovered { flags.append("hovered") }
    if interaction.isPressed { flags.append("pressed") }
    if interaction.isFocused { flags.append("focused") }
    if interaction.isDisabled { flags.append("disabled") }
    if !interaction.appearsActive { flags.append("inactive") }
    return AccessibilityInfo(
      role: .button,
      label: label,
      value: flags.joined(separator: ","),
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.press, .focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    log.pointerActions.append(action)
    if case .clicked(_, .primary, _, _) = action {
      onClick?()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    log.keys.append((key, shift))
    if key == .space || key == .enter {
      onClick?()
      return true
    }
    return false
  }
}

@MainActor
private struct StatefulListRow: View {
  let index: Int

  @State private var counter = 0

  var body: some View {
    RowTapPrimitive(
      text: "Row \(index) count=\(counter)",
      onTap: {
        counter += 1
      }
    )
  }
}

@MainActor
private struct RowTapPrimitive: CustomPrimitiveView {
  let text: String
  let onTap: @MainActor () -> Void

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: proposal.width ?? 200, height: 28)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [
      .text(
        text,
        TextStyle(families: [], size: 12, weight: .regular, color: Color.black),
        at: Point(x: frame.x, y: frame.y),
        width: max(frame.width, 1))
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .staticText, label: text, value: nil, bounds: frame, actions: [.press])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      onTap()
    }
  }
}

private struct IdentifiableItem: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
}

private func findAccessibilityNode(label: String, in root: AccessibilityNode) -> AccessibilityNode?
{
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

private func primaryFillColor(in ops: [DrawOp]) -> Color? {
  for op in ops {
    if case .fillRect(_, let color) = op { return color }
  }
  return nil
}

private func hasFocusRing(in ops: [DrawOp]) -> Bool {
  ops.contains {
    if case .strokeSquircle = $0 { return true }
    return false
  }
}

private func rowTexts(in ops: [DrawOp]) -> [(String, Double)] {
  ops.compactMap { op in
    guard case .text(let string, _, let point, _) = op else { return nil }
    return (string, point.y)
  }
}

@MainActor
struct Stage2InteractionAndListTests {
  @Test func `custom primitive handles hover press drag capture cancel and click`() {
    let log = PrimitiveEventLog()
    var clickCount = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TestInteractiveControl(label: "Save", width: 100, height: 40, log: log) {
        clickCount += 1
      }
      .frame(width: 100, height: 40, alignment: .topLeading)
    )

    let idleOps = graph.render(surface: surface, in: Size(width: 200, height: 100))
    let controlNode = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "Save", in: $0)
    }
    let bounds = controlNode?.info.bounds ?? Rect(x: 0, y: 0, width: 0, height: 0)
    let inside = Point(x: bounds.x + 20, y: bounds.y + 20)
    let outside = Point(x: bounds.maxX + 40, y: bounds.maxY + 40)
    let idleColor = primaryFillColor(in: idleOps)

    // Hover enter and exit.
    let hoverIn = graph.sendPointerEvent(surface: surface, .move(position: inside, timestamp: 0))
    #expect(hoverIn.count == 1)
    let hoveredOps = graph.drawOps(for: surface)
    #expect(primaryFillColor(in: hoveredOps) != idleColor)
    let hoveredA11y = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "Save", in: $0)
    }
    #expect(hoveredA11y?.info.value == "hovered")

    let hoverOut = graph.sendPointerEvent(surface: surface, .move(position: outside, timestamp: 1))
    #expect(hoverOut.count == 1)
    #expect(primaryFillColor(in: graph.drawOps(for: surface)) == idleColor)

    // Press inside, drag outside (capture kept, pressed visual off), drag back in, release outside (no click).
    let pressed = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: inside, timestamp: 2))
    #expect(
      pressed.contains {
        if case .pressed = $0 { return true }
        return false
      })
    let pressedA11y = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "Save", in: $0)
    }
    #expect(pressedA11y?.info.value == "hovered,pressed")

    let draggedOut = graph.sendPointerEvent(
      surface: surface, .move(position: outside, timestamp: 2.1))
    #expect(
      draggedOut.contains {
        if case .dragged(_, .primary, _, let isInside) = $0 { return !isInside }
        return false
      })
    let draggedOutA11y = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "Save", in: $0)
    }
    #expect(draggedOutA11y?.info.value == "")

    let draggedBack = graph.sendPointerEvent(
      surface: surface, .move(position: inside, timestamp: 2.2))
    #expect(
      draggedBack.contains {
        if case .dragged(_, .primary, _, let isInside) = $0 { return isInside }
        return false
      })
    let draggedBackA11y = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "Save", in: $0)
    }
    #expect(draggedBackA11y?.info.value == "hovered,pressed")

    let releaseOut = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: outside, timestamp: 2.3))
    #expect(
      releaseOut.contains {
        if case .released(_, .primary, _, let isInside) = $0 { return !isInside }
        return false
      })
    #expect(
      !releaseOut.contains {
        if case .clicked = $0 { return true }
        return false
      })
    #expect(clickCount == 0)

    // Press and cancel event.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: inside, timestamp: 3))
    let cancelled = graph.sendPointerEvent(surface: surface, .cancel)
    #expect(
      cancelled.contains {
        if case .cancelled(_, .primary) = $0 { return true }
        return false
      })
    #expect(clickCount == 0)

    // Press and release inside triggers click.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: inside, timestamp: 4))
    let clicked = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: inside, timestamp: 4.1))
    #expect(
      clicked.contains {
        if case .clicked(_, .primary, _, _) = $0 { return true }
        return false
      })
    #expect(clickCount == 1)
    #expect(!log.pointerActions.isEmpty)
  }

  @Test func `disabled primitive cancels active capture on layout reconcile`() {
    let log = PrimitiveEventLog()
    var clicked = false
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TestInteractiveControl(label: "Action", width: 80, height: 30, log: log) {
        clicked = true
      }
      .disabled(false)
    )
    _ = graph.render(surface: surface, in: Size(width: 100, height: 100))
    let bounds =
      graph.accessibilityTree(for: surface)
      .flatMap { findAccessibilityNode(label: "Action", in: $0) }?.info.bounds
      ?? Rect(x: 0, y: 0, width: 0, height: 0)
    let center = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)

    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center, timestamp: 0))
    graph.updateSurface(
      surface,
      with: TestInteractiveControl(label: "Action", width: 80, height: 30, log: log) {
        clicked = true
      }
      .disabled(true))
    _ = graph.render(surface: surface, in: Size(width: 100, height: 100))

    #expect(
      log.pointerActions.contains {
        if case .cancelled(_, .primary) = $0 { return true }
        return false
      })
    let disabledClick = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: center, timestamp: 0.1))
    #expect(disabledClick.isEmpty)
    #expect(!clicked)
  }

  @Test func `tab and shift tab wrap focus skip disabled and respect inactive window`() {
    let logA = PrimitiveEventLog()
    let logB = PrimitiveEventLog()
    let logC = PrimitiveEventLog()
    var aActivated = 0
    var cActivated = 0

    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 4) {
        TestInteractiveControl(label: "A", focusable: true, log: logA) { aActivated += 1 }
        TestInteractiveControl(label: "B-disabled", focusable: true, log: logB)
          .disabled(true)
        TestInteractiveControl(label: "NonFocus", focusable: false)
        TestInteractiveControl(label: "C", focusable: true, log: logC) { cActivated += 1 }
      }
    )
    _ = graph.render(surface: surface, in: Size(width: 200, height: 200))
    #expect(graph.focusedID(for: surface) == nil)

    // Tab moves to A.
    #expect(graph.sendKey(surface: surface, .tab))
    let idA = graph.focusedID(for: surface)
    #expect(idA != nil)
    #expect(hasFocusRing(in: graph.drawOps(for: surface)))
    let a11yA = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "A", in: $0)
    }
    #expect(a11yA?.info.value == "focused")

    // Tab skips B-disabled and NonFocus, lands on C.
    #expect(graph.sendKey(surface: surface, .tab))
    let idC = graph.focusedID(for: surface)
    #expect(idC != nil)
    #expect(idC != idA)
    let a11yC = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "C", in: $0)
    }
    #expect(a11yC?.info.value == "focused")

    // Tab wraps back to A.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.focusedID(for: surface) == idA)

    // Shift-Tab wraps backward to C.
    #expect(graph.sendKey(surface: surface, .tab, shift: true))
    #expect(graph.focusedID(for: surface) == idC)

    // Key routes to focused primitive C.
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(cActivated == 1)
    #expect(aActivated == 0)
    #expect(logC.keys.count == 1)

    // Unhandled key returns false.
    #expect(!graph.sendKey(surface: surface, .escape))

    // Inactive window hides focus ring while preserving logical focusedID.
    graph.updateSurfaceEnvironment(surface) { $0.appearsActive = false }
    #expect(graph.focusedID(for: surface) == idC)
    #expect(!hasFocusRing(in: graph.drawOps(for: surface)))
    let inactiveA11yC = graph.accessibilityTree(for: surface).flatMap {
      findAccessibilityNode(label: "C", in: $0)
    }
    #expect(inactiveA11yC?.info.value == "inactive")

    // Restoring active window restores focus ring on preserved focusedID.
    graph.updateSurfaceEnvironment(surface) { $0.appearsActive = true }
    #expect(hasFocusRing(in: graph.drawOps(for: surface)))

    // Programmatic focus and clearFocus.
    if let idA {
      #expect(graph.focusNode(surface: surface, id: idA))
      #expect(graph.focusedID(for: surface) == idA)
      #expect(graph.sendKey(surface: surface, .space))
      #expect(aActivated == 1)
    }
    #expect(!graph.focusNode(surface: surface, id: InteractionID("nonexistent")))
    graph.clearFocus(surface: surface)
    #expect(graph.focusedID(for: surface) == nil)
    #expect(!hasFocusRing(in: graph.drawOps(for: surface)))
  }

  @Test func `animation ticker drives deterministic values and settles to idle`() {
    let trackID = AnimationTrackID("opacity")
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TestInteractiveControl(label: "Anim", trackID: trackID)
    )
    _ = graph.render(surface: surface, in: Size(width: 120, height: 40))
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 0))

    graph.startAnimation(
      surface: surface,
      id: trackID,
      from: 0,
      to: 100,
      animation: .linear(duration: 1.0),
      at: 10.0)
    #expect(graph.hasActiveAnimations(for: surface))

    // Halfway tick.
    #expect(graph.tickAnimations(surface: surface, at: 10.5))
    #expect(graph.hasActiveAnimations(for: surface))
    let midTexts = rowTexts(in: graph.drawOps(for: surface))
    #expect(midTexts.first?.0 == "Anim:50.0")

    // Retarget smoothly from current value (50) toward 150 over 1.0s.
    graph.retargetAnimation(
      surface: surface,
      id: trackID,
      to: 150,
      animation: .linear(duration: 1.0),
      at: 10.5)
    #expect(graph.tickAnimations(surface: surface, at: 11.0))
    let retargetMidTexts = rowTexts(in: graph.drawOps(for: surface))
    #expect(retargetMidTexts.first?.0 == "Anim:100.0")

    // Settle at end timestamp.
    #expect(graph.tickAnimations(surface: surface, at: 11.5))
    #expect(!graph.hasActiveAnimations(for: surface))
    let finalTexts = rowTexts(in: graph.drawOps(for: surface))
    #expect(finalTexts.first?.0 == "Anim:150.0")

    // Subsequent ticks are idle no-ops.
    #expect(!graph.tickAnimations(surface: surface, at: 12.0))
  }

  @Test func `million row list bounds mounted nodes and discards offscreen state`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VirtualizedList(0..<1_000_000, rowHeight: 28, overscanRows: 2) { row in
        StatefulListRow(index: row)
      }
    )

    // 5 visible rows (140 / 28 = 5) + overscan 2 => 7 rows at top, 9 in middle, 7 at bottom.
    // Each row mounts 2 nodes (StatefulListRow + RowTapPrimitive), plus 1 List node => <= 19 nodes.
    let viewport = Size(width: 300, height: 140)
    let topOps = graph.render(surface: surface, in: viewport)
    #expect(graph.mountedNodeCount(for: surface) <= 20)
    #expect(
      topOps.contains {
        if case .clip(let rect) = $0 { return rect == Rect(x: 0, y: 0, width: 300, height: 140) }
        return false
      })
    let initialRows = rowTexts(in: topOps)
    #expect(initialRows.contains { $0.0 == "Row 0 count=0" && $0.1 == 0 })
    #expect(initialRows.contains { $0.0 == "Row 4 count=0" && $0.1 == 112 })

    // Tap Row 0 to mutate its @State counter to 1.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: 50, y: 14), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: Point(x: 50, y: 14), timestamp: 0.1))
    let afterTapOps = graph.render(surface: surface, in: viewport)
    #expect(rowTexts(in: afterTapOps).contains { $0.0 == "Row 0 count=1" && $0.1 == 0 })

    // Scroll to row 500,000.
    #expect(
      graph.sendScroll(
        surface: surface, deltaX: 0, deltaY: 500_000 * 28, at: Point(x: 100, y: 70)))
    let middleOps = graph.render(surface: surface, in: viewport)
    #expect(graph.mountedNodeCount(for: surface) <= 20)
    let middleRows = rowTexts(in: middleOps)
    #expect(middleRows.contains { $0.0 == "Row 500000 count=0" && $0.1 == 0 })
    #expect(middleRows.contains { $0.0 == "Row 500004 count=0" && $0.1 == 112 })

    // Scroll to bottom (clamped to 999,995 * 28).
    #expect(
      graph.sendScroll(
        surface: surface, deltaX: 0, deltaY: 1_000_000 * 28, at: Point(x: 100, y: 70)))
    let bottomOps = graph.render(surface: surface, in: viewport)
    #expect(graph.mountedNodeCount(for: surface) <= 20)
    let bottomRows = rowTexts(in: bottomOps)
    #expect(bottomRows.contains { $0.0 == "Row 999999 count=0" && $0.1 == 112 })

    // Scroll all the way back to top: Row 0's @State must have been discarded and reset to 0.
    #expect(
      graph.sendScroll(
        surface: surface, deltaX: 0, deltaY: -1_000_000 * 28, at: Point(x: 100, y: 70)))
    let returnedTopOps = graph.render(surface: surface, in: viewport)
    #expect(graph.mountedNodeCount(for: surface) <= 20)
    #expect(rowTexts(in: returnedTopOps).contains { $0.0 == "Row 0 count=0" && $0.1 == 0 })

    // Shrinking viewport height immediately unmounts rows outside the new visible + overscan range.
    let smallOps = graph.render(surface: surface, in: Size(width: 300, height: 56))
    let smallCount = graph.mountedNodeCount(for: surface)
    #expect(smallCount == 1 + 4 * 2)  // List + (2 visible + 2 overscan) * 2 nodes per row.
    #expect(rowTexts(in: smallOps).contains { $0.0 == "Row 0 count=0" })
  }

  @Test func `list supports identifiable and key path initializers`() throws {
    let items = (0..<10).map { IdentifiableItem(id: "id-\($0)", title: "Item \($0)") }
    let graph = ViewGraph()
    let identifiableSurface = graph.addSurface(
      VirtualizedList(items, rowHeight: 20, spacing: 4, overscanRows: 1) { item in
        Text(item.title)
      }
    )
    let idOps = graph.render(surface: identifiableSurface, in: Size(width: 200, height: 48))
    let idRows = rowTexts(in: idOps)
    let item0 = try #require(idRows.first { $0.0 == "Item 0" })
    let item1 = try #require(idRows.first { $0.0 == "Item 1" })
    #expect(item0.1 >= 0)
    #expect(item0.1 < 20)
    #expect(item1.1 - item0.1 == 24)
    #expect(graph.mountedNodeCount(for: identifiableSurface) <= 10)

    let keyPathSurface = graph.addSurface(
      VirtualizedList(items, id: \.id, rowHeight: 20, overscanRows: 0) { item in
        Text(item.title)
      }
    )
    let kpOps = graph.render(surface: keyPathSurface, in: Size(width: 200, height: 40))
    #expect(rowTexts(in: kpOps).count == 2)
    #expect(graph.mountedNodeCount(for: keyPathSurface) == 3)
  }
}
