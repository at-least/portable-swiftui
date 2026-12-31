import SwiftOneUI
import SwiftOneUIComponents
import Testing

@Suite struct SequoiaControlsTests {
  @Test
  func `button renderer produces distinct DrawOps for all five styles, states, and accessibility`()
  {
    let renderer = SequoiaButtonRenderer()
    let frame = Rect(x: 10, y: 20, width: 96, height: 22)

    var snapshots: Set<String> = []
    for style in SequoiaButtonStyle.allCases {
      let result = renderer.render(
        title: "Confirm",
        style: style,
        size: .regular,
        state: .normal,
        frame: frame,
        theme: .light)
      snapshots.insert(result.drawOps.snapshot)
      #expect(result.accessibility.role == .button)
      #expect(result.accessibility.label == "Confirm")
      #expect(result.accessibility.bounds == frame)
      #expect(result.accessibility.actions == [.press, .focus])
    }
    #expect(snapshots.count == SequoiaButtonStyle.allCases.count)

    // Plain button in normal state emits only its text op (no background bezel).
    let plainNormal = renderer.render(title: "Close", style: .plain, frame: frame)
    #expect(plainNormal.drawOps.count == 1)

    // Focused active button adds focus ring stroke; inactive window suppresses focus ring.
    let focusedActive = renderer.render(
      title: "Save",
      style: .bordered,
      state: ControlState(isFocused: true, appearsActive: true),
      frame: frame)
    let focusedInactive = renderer.render(
      title: "Save",
      style: .bordered,
      state: ControlState(isFocused: true, appearsActive: false),
      frame: frame)
    #expect(focusedActive.drawOps.count == focusedInactive.drawOps.count + 1)

    // Disabled button exposes no interactive accessibility actions.
    let disabled = renderer.render(
      title: "Delete", style: .destructive, state: .disabled, frame: frame)
    #expect(disabled.accessibility.actions.isEmpty)
  }

  @Test
  func
    `toggle renderer smoothly interpolates switch knob position and checkbox checkmark across progress`()
  {
    let renderer = SequoiaToggleRenderer()
    let frame = Rect(x: 0, y: 0, width: 120, height: 22)

    let switchOff = renderer.render(
      label: "Sync", isOn: false, style: .switch, thumbProgress: 0.0, frame: frame, theme: .light)
    let switchMid = renderer.render(
      label: "Sync", isOn: true, style: .switch, thumbProgress: 0.5, frame: frame, theme: .light)
    let switchOn = renderer.render(
      label: "Sync", isOn: true, style: .switch, thumbProgress: 1.0, frame: frame, theme: .light)

    #expect(switchOff.accessibility.value == "off")
    #expect(switchOn.accessibility.value == "on")
    #expect(switchOff.drawOps.snapshot != switchMid.drawOps.snapshot)
    #expect(switchMid.drawOps.snapshot != switchOn.drawOps.snapshot)

    // Verify knob moves strictly left -> middle -> right across progress 0 -> 0.5 -> 1.
    let knobX: ([DrawOp]) -> Double? = { ops in
      ops.compactMap { op -> Double? in
        if case .fillRoundedRect(let rect, _, _) = op, rect.width == 14 && rect.height == 14 {
          return rect.x
        }
        return nil
      }.first
    }
    let x0 = knobX(switchOff.drawOps) ?? -1
    let xMid = knobX(switchMid.drawOps) ?? -1
    let x1 = knobX(switchOn.drawOps) ?? -1
    #expect(x0 < xMid)
    #expect(xMid < x1)
    #expect(abs(xMid - (x0 + x1) * 0.5) < 1e-9)

    // Checkbox emits checkmark text op only when thumbProgress > 0.
    let unchecked = renderer.render(
      label: "Auto", isOn: false, style: .checkbox, thumbProgress: 0.0, frame: frame, theme: .dark)
    let checked = renderer.render(
      label: "Auto", isOn: true, style: .checkbox, thumbProgress: 1.0, frame: frame, theme: .dark)
    let hasCheckmark: ([DrawOp]) -> Bool = { ops in
      ops.contains { op in
        if case .text(let glyph, _, _, _) = op { return glyph == "✓" }
        return false
      }
    }
    #expect(!hasCheckmark(unchecked.drawOps))
    #expect(hasCheckmark(checked.drawOps))
  }

  @Test func `slider renderer clamps, snaps to steps, maps pointer x cleanly, and emits DrawOps`() {
    let renderer = SequoiaSliderRenderer()
    let frame = Rect(x: 10, y: 0, width: 216, height: 22)
    let range = 10.0...110.0

    #expect(renderer.clamp(-50, in: range) == 10.0)
    #expect(renderer.clamp(500, in: range) == 110.0)
    #expect(renderer.clamp(.nan, in: range) == 10.0)
    #expect(renderer.clamp(37.4, in: range, step: 25) == 35.0)
    #expect(renderer.clamp(49.0, in: range, step: 25) == 60.0)

    // Regular knob diameter is 16 -> usable center range is [18, 218] (width 200).
    #expect(renderer.value(forPointerX: 0, in: frame, range: range) == 10.0)
    #expect(renderer.value(forPointerX: 18, in: frame, range: range) == 10.0)
    #expect(abs(renderer.value(forPointerX: 118, in: frame, range: range) - 60.0) < 1e-9)
    #expect(renderer.value(forPointerX: 218, in: frame, range: range) == 110.0)
    #expect(renderer.value(forPointerX: 400, in: frame, range: range) == 110.0)
    #expect(renderer.value(forPointerX: 105, in: frame, range: range, step: 20) == 50.0)

    let rendered = renderer.render(
      label: "Volume", value: 60, in: range, state: ControlState(isFocused: true), frame: frame,
      theme: .dark)
    #expect(rendered.accessibility.label == "Volume")
    #expect(rendered.accessibility.value == "60")
    #expect(rendered.accessibility.actions == [.setValue, .focus])
    #expect(!rendered.drawOps.isEmpty)
  }

  @Test
  func `progress renderer supports clamped determinate fractions and wrapped indeterminate phases`()
  {
    let renderer = SequoiaProgressRenderer()
    let frame = Rect(x: 0, y: 0, width: 200, height: 12)

    let zero = renderer.render(label: "Download", value: .determinate(-0.5), frame: frame)
    #expect(zero.accessibility.value == "0%")
    #expect(zero.accessibility.actions.isEmpty)
    // At 0%, only the background track is drawn.
    #expect(zero.drawOps.count == 1)

    let half = renderer.render(label: "Download", value: .determinate(0.5), frame: frame)
    #expect(half.accessibility.value == "50%")
    #expect(half.drawOps.count > 1)

    let over = renderer.render(label: "Download", value: .determinate(1.8), frame: frame)
    #expect(over.accessibility.value == "100%")

    // Indeterminate phase wraps modulo 1.0 cleanly, including negative phases.
    let phaseA = renderer.render(label: "Loading", value: .indeterminate(phase: 0.25), frame: frame)
    let phaseB = renderer.render(label: "Loading", value: .indeterminate(phase: 1.25), frame: frame)
    let phaseC = renderer.render(
      label: "Loading", value: .indeterminate(phase: -0.75), frame: frame)
    let phaseD = renderer.render(label: "Loading", value: .indeterminate(phase: 0.75), frame: frame)
    #expect(phaseA.accessibility.value == "indeterminate")
    #expect(phaseA.drawOps == phaseB.drawOps)
    #expect(phaseA.drawOps == phaseC.drawOps)
    #expect(phaseA.drawOps != phaseD.drawOps)
  }

  @Test
  func
    `segmented renderer lays out N segments, hit-tests cleanly, and hides dividers adjacent to selection`()
  {
    let renderer = SequoiaSegmentedRenderer()
    let frame = Rect(x: 10, y: 20, width: 240, height: 22)
    let labels = ["List", "Grid", "Column", "Gallery"]

    let rects = renderer.segmentRects(count: labels.count, in: frame)
    #expect(rects.count == 4)
    #expect(rects[0] == Rect(x: 10, y: 20, width: 60, height: 22))
    #expect(rects[3] == Rect(x: 190, y: 20, width: 60, height: 22))

    #expect(renderer.segmentIndex(at: Point(x: 9, y: 25), count: 4, in: frame) == nil)
    #expect(renderer.segmentIndex(at: Point(x: 10, y: 25), count: 4, in: frame) == 0)
    #expect(renderer.segmentIndex(at: Point(x: 75, y: 25), count: 4, in: frame) == 1)
    #expect(renderer.segmentIndex(at: Point(x: 140, y: 25), count: 4, in: frame) == 2)
    #expect(renderer.segmentIndex(at: Point(x: 249, y: 25), count: 4, in: frame) == 3)
    #expect(renderer.segmentIndex(at: Point(x: 250, y: 25), count: 4, in: frame) == nil)
    #expect(renderer.segmentIndex(at: Point(x: 50, y: 25), count: 0, in: frame) == nil)

    // With index 1 selected in 4 segments (boundaries 1, 2, 3), boundaries 1 and 2 touch index 1, leaving only boundary 3.
    let rendered = renderer.render(
      label: "View Mode",
      segments: labels,
      selectedIndex: 1,
      hoveredIndex: 3,
      size: .regular,
      state: .normal,
      frame: frame,
      theme: .light)

    let dividerCount = rendered.drawOps.filter { op in
      if case .fillRect = op { return true }
      return false
    }.count
    #expect(dividerCount == 1)

    #expect(rendered.accessibility.role == .group)
    #expect(rendered.accessibility.value == "Grid")
    #expect(rendered.segmentAccessibility.count == 4)
    #expect(rendered.segmentAccessibility[0].value == nil)
    #expect(rendered.segmentAccessibility[1].value == "selected")
    #expect(rendered.segmentAccessibility[2].value == nil)
    #expect(rendered.segmentAccessibility[3].bounds == rects[3])
  }
}
