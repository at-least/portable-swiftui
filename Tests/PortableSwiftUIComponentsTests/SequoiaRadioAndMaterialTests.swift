import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

@Suite struct SequoiaRadioAndMaterialTests {
  @MainActor
  @Test func `radio renderer covers light and dark modes, selection, active, focus, and disabled`()
  {
    let renderer = SequoiaRadioRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 10, y: 20, width: 140, height: 22)

    let unselectedLight = renderer.render(
      label: "Automatic", isSelected: false, state: .normal, frame: frame, theme: .light,
      textMeasurer: measurer)
    let selectedLight = renderer.render(
      label: "Automatic", isSelected: true, state: .normal, frame: frame, theme: .light,
      textMeasurer: measurer)
    let selectedDark = renderer.render(
      label: "Automatic", isSelected: true, state: .normal, frame: frame, theme: .dark,
      textMeasurer: measurer)
    let inactiveSelected = renderer.render(
      label: "Automatic", isSelected: true,
      state: ControlState(isFocused: true, appearsActive: false), frame: frame, theme: .light,
      textMeasurer: measurer)
    let focusedSelected = renderer.render(
      label: "Automatic", isSelected: true,
      state: ControlState(isFocused: true, appearsActive: true), frame: frame, theme: .light,
      textMeasurer: measurer)
    let disabledSelected = renderer.render(
      label: "Automatic", isSelected: true, state: .disabled, frame: frame, theme: .light,
      textMeasurer: measurer)
    let hoveredUnselected = renderer.render(
      label: "Automatic", isSelected: false,
      state: ControlState(isHovered: true), frame: frame, theme: .light, textMeasurer: measurer)
    let pressedSelected = renderer.render(
      label: "Automatic", isSelected: true,
      state: ControlState(isPressed: true), frame: frame, theme: .light, textMeasurer: measurer)

    // Accessibility metadata matches button role and selected/unselected value.
    #expect(unselectedLight.accessibility.role == .button)
    #expect(unselectedLight.accessibility.value == "unselected")
    #expect(unselectedLight.accessibility.actions == [.press, .focus])
    #expect(selectedLight.accessibility.value == "selected")
    #expect(disabledSelected.accessibility.actions.isEmpty)

    // Subtle non-continuous blurShadow is emitted for enabled radios and omitted when disabled.
    let radioDiameter = SequoiaTheme.light.metrics(for: .regular).checkboxSize
    let hasRadioBlurShadow: ([DrawOp]) -> Bool = { ops in
      ops.contains {
        if case .blurShadow(let rect, let radius, let continuous, _, _, _, _) = $0 {
          return !continuous && radius == rect.width * 0.5 && rect.width == radioDiameter
        }
        return false
      }
    }
    #expect(hasRadioBlurShadow(selectedLight.drawOps))
    #expect(!hasRadioBlurShadow(disabledSelected.drawOps))
    #expect(
      !selectedLight.drawOps.contains {
        if case .shadow = $0 { return true }
        return false
      })

    // Selected radio adds an inner circular dot of 5.5 pt in the regular 14 pt circle.
    let dotDiameter = 5.5
    let hasInnerDot: ([DrawOp]) -> Bool = { ops in
      ops.contains {
        if case .fillRoundedRect(let rect, let radius, _) = $0 {
          return rect.width == dotDiameter && rect.height == dotDiameter
            && radius == dotDiameter * 0.5
        }
        return false
      }
    }
    #expect(!hasInnerDot(unselectedLight.drawOps))
    #expect(hasInnerDot(selectedLight.drawOps))
    #expect(hasInnerDot(selectedDark.drawOps))

    // The focus ring and the dot's shadow appear only when active: two ops more than in an inactive window.
    #expect(focusedSelected.drawOps.count == inactiveSelected.drawOps.count + 2)

    // All visual variants emit distinct snapshots.
    #expect(selectedLight.drawOps.snapshot != selectedDark.drawOps.snapshot)
    #expect(selectedLight.drawOps.snapshot != inactiveSelected.drawOps.snapshot)
    #expect(unselectedLight.drawOps.snapshot != hoveredUnselected.drawOps.snapshot)
    #expect(selectedLight.drawOps.snapshot != pressedSelected.drawOps.snapshot)
    #expect(selectedLight.drawOps.snapshot != disabledSelected.drawOps.snapshot)
  }

  @MainActor
  @Test
  func
    `radio group lays out vertical and horizontal stacks with accurate hit rects and per-option states`()
  {
    let group = SequoiaRadioGroupRenderer()
    let options = [
      SequoiaRadioOption(id: "fast", label: "Fast"),
      SequoiaRadioOption(id: "balanced", label: "Balanced"),
      SequoiaRadioOption(id: "quality", label: "Quality", isDisabled: true),
    ]

    let verticalFrame = Rect(x: 10, y: 20, width: 160, height: 78)
    let vRects = group.optionRects(
      count: options.count, axis: .vertical, spacing: 6, in: verticalFrame)
    #expect(vRects.count == 3)
    #expect(vRects[0] == Rect(x: 10, y: 20, width: 160, height: 22))
    #expect(vRects[1] == Rect(x: 10, y: 48, width: 160, height: 22))
    #expect(vRects[2] == Rect(x: 10, y: 76, width: 160, height: 22))

    #expect(
      group.optionIndex(
        at: Point(x: 20, y: 25), count: 3, axis: .vertical, spacing: 6, in: verticalFrame) == 0)
    // Gap between row 0 [20, 42) and row 1 [48, 70) returns nil.
    #expect(
      group.optionIndex(
        at: Point(x: 20, y: 44), count: 3, axis: .vertical, spacing: 6, in: verticalFrame) == nil)
    #expect(
      group.optionIndex(
        at: Point(x: 20, y: 80), count: 3, axis: .vertical, spacing: 6, in: verticalFrame) == 2)

    let horizontalFrame = Rect(x: 0, y: 0, width: 312, height: 22)
    let hRects = group.optionRects(
      count: options.count, axis: .horizontal, spacing: 6, in: horizontalFrame)
    #expect(hRects[0] == Rect(x: 0, y: 0, width: 100, height: 22))
    #expect(hRects[1] == Rect(x: 106, y: 0, width: 100, height: 22))
    #expect(hRects[2] == Rect(x: 212, y: 0, width: 100, height: 22))
    #expect(
      group.optionIndex(
        at: Point(x: 102, y: 10), count: 3, axis: .horizontal, spacing: 6, in: horizontalFrame)
        == nil)
    #expect(
      group.optionIndex(
        at: Point(x: 120, y: 10), count: 3, axis: .horizontal, spacing: 6, in: horizontalFrame)
        == 1)

    let rendered = group.render(
      label: "Mode",
      options: options,
      selectedID: "balanced",
      hoveredID: "fast",
      axis: .vertical,
      spacing: 6,
      state: ControlState(isFocused: true),
      frame: verticalFrame,
      theme: .light,
      textMeasurer: FixedWidthTextMeasurer())

    #expect(rendered.accessibility.role == .group)
    #expect(rendered.accessibility.label == "Mode")
    #expect(rendered.accessibility.value == "Balanced")
    #expect(rendered.optionRects == vRects)
    #expect(rendered.optionAccessibility.count == 3)
    #expect(rendered.optionAccessibility[0].value == "unselected")
    #expect(rendered.optionAccessibility[1].value == "selected")
    #expect(rendered.optionAccessibility[2].value == "unselected")
    #expect(rendered.optionAccessibility[0].actions == [.press, .focus])
    #expect(rendered.optionAccessibility[2].actions.isEmpty)
  }

  @Test
  func `material surface emits backdropBlur, inner hairline, and optional blurShadow`() {
    let surface = SequoiaMaterialSurface()
    let frame = Rect(x: 12, y: 16, width: 220, height: 140)

    var lightSnapshots: Set<String> = []
    var darkSnapshots: Set<String> = []

    for role in SequoiaMaterialRole.allCases {
      let lightOps = surface.drawOps(role: role, frame: frame, theme: .light)
      let darkOps = surface.drawOps(role: role, frame: frame, theme: .dark)
      let noShadowOps = surface.drawOps(
        role: role, frame: frame, showsShadow: false, theme: .light)

      lightSnapshots.insert(lightOps.snapshot)
      darkSnapshots.insert(darkOps.snapshot)
      #expect(lightOps.snapshot != darkOps.snapshot)

      // With shadow: blurShadow -> backdropBlur -> innerBorder.
      #expect(lightOps.count == 3)
      guard case .blurShadow(let sRect, _, let continuous, _, let blur, _, _) = lightOps[0] else {
        Issue.record("expected blurShadow first for \(role)")
        return
      }
      #expect(sRect == frame)
      #expect(continuous)
      #expect(blur > 0)

      guard case .backdropBlur(let bRect, let bRadius, let sigma, let tint) = lightOps[1] else {
        Issue.record("expected backdropBlur second for \(role)")
        return
      }
      #expect(bRect == frame)
      #expect(bRadius > 0)
      // The popover is the one opaque surface, so it has nothing behind it to blur.
      #expect((sigma == 0) == (role == .popover))
      #expect(tint.opacity > 0)
      #expect((tint.opacity == 1) == (role == .popover))

      guard case .innerBorder(let kRect, let kRadius, true, let lineWidth, _) = lightOps[2] else {
        Issue.record("expected a continuous innerBorder third for \(role)")
        return
      }
      #expect(kRect == frame)
      #expect(kRadius == bRadius)
      #expect(lineWidth == 0.5)

      // Without shadow: backdropBlur -> innerBorder only.
      #expect(noShadowOps.count == 2)
      #expect(
        !noShadowOps.contains {
          if case .blurShadow = $0 { return true }
          return false
        })
    }

    #expect(lightSnapshots.count == SequoiaMaterialRole.allCases.count)
    #expect(darkSnapshots.count == SequoiaMaterialRole.allCases.count)
  }
}
