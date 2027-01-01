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
      of: options, axis: .vertical, spacing: 6, in: verticalFrame,
      textMeasurer: FixedWidthTextMeasurer())
    #expect(
      vRects == [
        Rect(x: 10, y: 20, width: 160, height: 22),
        Rect(x: 10, y: 48, width: 160, height: 22),
        Rect(x: 10, y: 76, width: 160, height: 22),
      ])
    #expect(
      group.optionRects(
        of: [], axis: .vertical, in: verticalFrame, textMeasurer: FixedWidthTextMeasurer()
      ).isEmpty)

    // Each horizontal option is a 14 pt circle, a 6 pt gap and its own label, at 7.8 pt a character: "Fast" 31.2 pt,
    // "Balanced" 62.4 pt and "Quality" 54.6 pt, and not a third of the group's frame.
    let hRects = group.optionRects(
      of: options, axis: .horizontal, spacing: 6, in: Rect(x: 5, y: 7, width: 300, height: 16),
      textMeasurer: FixedWidthTextMeasurer())
    let expected: [(x: Double, width: Double)] = [(5, 51.2), (62.2, 82.4), (150.6, 74.6)]
    #expect(hRects.count == expected.count)
    for (rect, (x, width)) in zip(hRects, expected) {
      #expect(abs(rect.x - x) < 1e-9)
      #expect(abs(rect.width - width) < 1e-9)
      #expect(rect.y == 7)
      #expect(rect.height == 16)
    }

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
        Issue.record("expected blurShadow first for \(role), found: \(lightOps.snapshot)")
        return
      }
      #expect(sRect == frame)
      #expect(continuous)
      #expect(blur > 0)

      guard case .backdropBlur(let bRect, let bRadius, let sigma, let tint) = lightOps[1] else {
        Issue.record("expected backdropBlur second for \(role), found: \(lightOps.snapshot)")
        return
      }
      #expect(bRect == frame)
      #expect(bRadius > 0)
      // The popover is the one opaque surface, so it has nothing behind it to blur.
      #expect((sigma == 0) == (role == .popover))
      #expect(tint.opacity > 0)
      #expect((tint.opacity == 1) == (role == .popover))

      guard case .innerBorder(let kRect, let kRadius, true, let lineWidth, _) = lightOps[2] else {
        Issue.record(
          "expected a continuous innerBorder third for \(role), found: \(lightOps.snapshot)")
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
