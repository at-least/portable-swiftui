import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

@Suite struct SequoiaControlsTests {
  @MainActor
  @Test
  func
    `button renderer produces distinct DrawOps for all three styles and both roles, and for accessibility`()
    throws
  {
    let renderer = SequoiaButtonRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 10, y: 20, width: 96, height: 22)

    var snapshots: Set<String> = []
    for style in SequoiaButtonStyle.allCases {
      for role in [ButtonRole?.none, .destructive, .cancel] {
        let result = renderer.render(
          title: "Confirm",
          style: style,
          role: role,
          size: .regular,
          state: .normal,
          frame: frame,
          theme: .light, textMeasurer: measurer)
        snapshots.insert(result.drawOps.snapshot)
        #expect(result.accessibility.role == .button)
        #expect(result.accessibility.label == "Confirm")
        #expect(result.accessibility.bounds == frame)
        #expect(result.accessibility.actions == [.press, .focus])
      }
    }
    // Each style looks its own, a destructive button looks apart from the others of its style, and a cancel button
    // looks like one of no role.
    #expect(snapshots.count == SequoiaButtonStyle.allCases.count * 2)

    // Plain button in normal state emits only its text op (no background bezel).
    let plainNormal = renderer.render(
      title: "Close", style: .plain, frame: frame, textMeasurer: measurer)
    #expect(plainNormal.drawOps.count == 1)

    // Focused active button adds continuous squircle focus ring; inactive window suppresses focus ring.
    let focusedActive = renderer.render(
      title: "Save",
      style: .bordered,
      state: ControlState(isFocused: true, appearsActive: true),
      frame: frame, textMeasurer: measurer)
    let focusedInactive = renderer.render(
      title: "Save",
      style: .bordered,
      state: ControlState(isFocused: true, appearsActive: false),
      frame: frame, textMeasurer: measurer)
    #expect(focusedActive.drawOps.count == focusedInactive.drawOps.count + 1)

    // Buttons use continuous squircle fills/strokes/focus rings and soft blurShadow (no flat .shadow).
    let hasFlatShadow = focusedActive.drawOps.contains {
      if case .shadow = $0 { return true }
      return false
    }
    let hasContinuousBlurShadow = focusedActive.drawOps.contains {
      if case .blurShadow(_, _, let continuous, _, _, _, _) = $0 { return continuous }
      return false
    }
    let hasFillSquircle = focusedActive.drawOps.contains {
      if case .fillSquircle = $0 { return true }
      return false
    }
    let squircleStrokeCount = focusedActive.drawOps.filter {
      if case .strokeSquircle = $0 { return true }
      return false
    }.count
    #expect(!hasFlatShadow)
    #expect(hasContinuousBlurShadow)
    #expect(hasFillSquircle)
    #expect(squircleStrokeCount == 2)

    // Disabled button exposes no interactive accessibility actions.
    let disabled = renderer.render(
      title: "Delete", style: .borderedProminent, role: .destructive, state: .disabled,
      frame: frame, textMeasurer: measurer
    )
    #expect(disabled.accessibility.actions.isEmpty)

    // An accent prominent button casts the deeper shadow and writes its title in semibold with a hairline of the
    // on-accent label color; a destructive prominent one is filled with the destructive color, writes its title in
    // medium weight and casts the shallower shadow; a bordered one writes in regular.
    let accentProminent = renderer.render(
      title: "OK", style: .borderedProminent, frame: frame, textMeasurer: measurer)
    let destructiveProminent = renderer.render(
      title: "OK", style: .borderedProminent, role: .destructive, frame: frame,
      textMeasurer: measurer)
    let accentText = try #require(
      accentProminent.drawOps.first { op in
        if case .text = op { return true }
        return false
      })
    let destructiveText = try #require(
      destructiveProminent.drawOps.first { op in
        if case .text = op { return true }
        return false
      })
    let borderedText = try #require(
      renderer.render(title: "OK", style: .bordered, frame: frame, textMeasurer: measurer).drawOps
        .first {
          if case .text = $0 { return true }
          return false
        })
    guard case .text(_, let accentStyle, _, _) = accentText,
      case .text(_, let destructiveStyle, _, _) = destructiveText,
      case .text(_, let borderedStyle, _, _) = borderedText
    else {
      Issue.record("expected each button's title as a .text DrawOp")
      return
    }
    #expect(accentStyle.weight == .semibold)
    #expect(destructiveStyle.weight == .medium)
    #expect(borderedStyle.weight == .regular)
    // Both write their title in the on-accent label color over their fill.
    #expect(destructiveStyle.color == SequoiaTheme.light.colors.labelOnAccent)
    #expect(accentStyle.color == SequoiaTheme.light.colors.labelOnAccent)

    let accentShadow = try #require(
      accentProminent.drawOps.first { op in
        if case .blurShadow = op { return true }
        return false
      })
    let destructiveShadow = try #require(
      destructiveProminent.drawOps.first { op in
        if case .blurShadow = op { return true }
        return false
      })
    guard case .blurShadow(_, _, _, let accentOffset, let accentRadius, _, _) = accentShadow,
      case .blurShadow(_, _, _, let destructiveOffset, let destructiveRadius, _, _) =
        destructiveShadow
    else {
      Issue.record("expected each enabled button's shadow as a .blurShadow DrawOp")
      return
    }
    #expect(accentOffset == Point(x: 0, y: 1.0))
    #expect(accentRadius == 2.5)
    #expect(destructiveOffset == Point(x: 0, y: 0.5))
    #expect(destructiveRadius == 1.5)

    // The prominent fills: the accent color for a button of no role, the destructive color for a destructive one.
    let accentFill = accentProminent.drawOps.first { op in
      if case .fillSquircle = op { return true }
      return false
    }
    let destructiveFill = destructiveProminent.drawOps.first {
      if case .fillSquircle = $0 { return true }
      return false
    }
    guard case .fillSquircle(_, _, let accentFillColor) = accentFill,
      case .fillSquircle(_, _, let destructiveFillColor) = destructiveFill
    else {
      Issue.record("expected each prominent button's fill as a .fillSquircle DrawOp")
      return
    }
    #expect(accentFillColor == SequoiaTheme.light.colors.accent)
    #expect(destructiveFillColor == SequoiaTheme.light.colors.destructive)

    // The border: a hairline of the on-accent label color on an accent prominent button, none on a destructive one.
    let accentStrokes = accentProminent.drawOps.filter { op in
      if case .strokeSquircle = op { return true }
      return false
    }
    let destructiveStrokes = destructiveProminent.drawOps.filter {
      if case .strokeSquircle = $0 { return true }
      return false
    }
    #expect(accentStrokes.count == 1)
    #expect(destructiveStrokes.isEmpty)
    guard case .strokeSquircle(_, _, let strokeWidth, let strokeColor) = accentStrokes.first else {
      Issue.record("expected the accent prominent button's border as a .strokeSquircle DrawOp")
      return
    }
    #expect(strokeWidth == 1)
    #expect(strokeColor == scaleAlpha(SequoiaTheme.light.colors.labelOnAccent, by: 0.22))

    // A destructive bordered or plain button writes its title in the destructive color, and keeps its style's fill.
    let destructiveBordered = renderer.render(
      title: "OK", style: .bordered, role: .destructive, frame: frame, textMeasurer: measurer)
    guard
      case .text(_, let destructiveBorderedStyle, _, _) = try #require(
        destructiveBordered.drawOps.first { op in
          if case .text = op { return true }
          return false
        })
    else {
      Issue.record("expected the destructive bordered button's title as a .text DrawOp")
      return
    }
    #expect(destructiveBorderedStyle.color == SequoiaTheme.light.colors.destructive)
    #expect(
      destructiveBordered.drawOps.contains { op in
        if case .fillSquircle = op { return true }
        return false
      })
  }

  @MainActor
  @Test
  func
    `toggle renderer smoothly interpolates switch knob position and checkbox checkmark across progress`()
  {
    let renderer = SequoiaToggleRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 0, y: 0, width: 120, height: 22)

    let switchOff = renderer.render(
      label: "Sync", isOn: false, style: .switch, thumbProgress: 0.0, frame: frame, theme: .light,
      textMeasurer: measurer)
    let switchMid = renderer.render(
      label: "Sync", isOn: true, style: .switch, thumbProgress: 0.5, frame: frame, theme: .light,
      textMeasurer: measurer)
    let switchOn = renderer.render(
      label: "Sync", isOn: true, style: .switch, thumbProgress: 1.0, frame: frame, theme: .light,
      textMeasurer: measurer)

    #expect(switchOff.accessibility.value == "off")
    #expect(switchOn.accessibility.value == "on")
    #expect(switchOff.drawOps.snapshot != switchMid.drawOps.snapshot)
    #expect(switchMid.drawOps.snapshot != switchOn.drawOps.snapshot)

    // Verify knob moves strictly left -> middle -> right across progress 0 -> 0.5 -> 1. The knob is
    // a circle filled with a flat gradient, so that its edges snap to device pixels with its
    // innerBorder.
    let knobDiameter = SequoiaTheme.light.metrics(for: .regular).switchKnobDiameter
    let knobX: ([DrawOp]) -> Double? = { ops in
      ops.compactMap { op -> Double? in
        if case .fillLinearGradient(let rect, _, let continuous, _, _, _) = op,
          !continuous, rect.width == knobDiameter && rect.height == knobDiameter
        {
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

    // Checkbox emits checkmark text op only when thumbProgress > 0 and uses squircle geometry.
    let unchecked = renderer.render(
      label: "Auto", isOn: false, style: .checkbox, thumbProgress: 0.0,
      state: ControlState(isFocused: true), frame: frame, theme: .dark, textMeasurer: measurer)
    let checked = renderer.render(
      label: "Auto", isOn: true, style: .checkbox, thumbProgress: 1.0, frame: frame, theme: .dark,
      textMeasurer: measurer)
    let hasCheckmark: ([DrawOp]) -> Bool = { ops in
      ops.contains { op in
        if case .rotate(let degrees) = op { return degrees == 45 }
        return false
      }
        && ops.contains { op in
          if case .rotate(let degrees) = op { return degrees == -45 }
          return false
        }
    }
    #expect(!hasCheckmark(unchecked.drawOps))
    #expect(hasCheckmark(checked.drawOps))

    let switchBlurShadow = switchOn.drawOps.contains { op in
      if case .blurShadow(let rect, let radius, let continuous, _, _, _, _) = op {
        return !continuous && radius == rect.width * 0.5 && rect.width == knobDiameter
      }
      return false
    }
    let switchHasFlatShadow = switchOn.drawOps.contains {
      if case .shadow = $0 { return true }
      return false
    }
    #expect(switchBlurShadow)
    #expect(!switchHasFlatShadow)

    let switchFocused = renderer.render(
      label: "Sync", isOn: true, style: .switch, state: ControlState(isFocused: true),
      frame: frame, theme: .light, textMeasurer: measurer)
    #expect(
      switchFocused.drawOps.contains {
        if case .strokeSquircle = $0 { return true }
        return false
      })
    #expect(
      unchecked.drawOps.contains {
        if case .fillLinearGradient(_, _, let continuous, _, _, _) = $0 { return continuous }
        return false
      })
    // The focused checkbox has one strokeSquircle, its focus ring: its box is a gradient fill
    // within an innerBorder.
    #expect(
      unchecked.drawOps.filter {
        if case .strokeSquircle = $0 { return true }
        return false
      }.count == 1)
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

    // Slider knob casts a circular (non-continuous) blurShadow with no flat .shadow op.
    #expect(
      !rendered.drawOps.contains {
        if case .shadow = $0 { return true }
        return false
      })
    #expect(
      rendered.drawOps.contains {
        if case .blurShadow(let rect, let radius, let continuous, _, _, _, _) = $0 {
          return !continuous && radius == rect.width * 0.5 && rect.width == 16
        }
        return false
      })
  }

  @Test
  func `progress renderer supports clamped determinate fractions and wrapped indeterminate phases`()
  {
    let renderer = SequoiaProgressRenderer()
    let frame = Rect(x: 0, y: 0, width: 200, height: 12)

    let zero = renderer.render(label: "Download", value: .determinate(-0.5), frame: frame)
    #expect(zero.accessibility.value == "0%")
    #expect(zero.accessibility.actions.isEmpty)
    // At 0%, only the unfilled track and the hairline inside it are drawn.
    #expect(zero.drawOps.count == 2)

    let half = renderer.render(label: "Download", value: .determinate(0.5), frame: frame)
    #expect(half.accessibility.value == "50%")
    #expect(half.drawOps.count > 1)
    // The regular track is 4 pt high, so its ends are half circles of radius 2.
    #expect(
      half.drawOps.contains {
        if case .clipRoundedRect(_, let radius, let continuous) = $0 {
          return !continuous && radius == 2
        }
        return false
      })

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
    #expect(
      phaseA.drawOps.contains {
        if case .clipRoundedRect(_, _, let continuous) = $0 { return !continuous }
        return false
      })
  }

  /// A title's capital letters are centered in the control by what the measurer says of them: the text's top is
  /// `(height + capHeight) / 2 - firstBaseline` below the frame's top, the same for every renderer of a one-line control.
  @MainActor
  @Test func `a title's capitals are centered in its control by the text metrics`() throws {
    let measurer = FixedWidthTextMeasurer()
    let theme = SequoiaTheme.light
    let fontSize = theme.metrics(for: .regular).fontSize
    let capHeight = fontSize * FixedWidthTextMeasurer.capHeightRatio
    let firstBaseline = (17 + capHeight) / 2
    let frame = Rect(x: 0, y: 3, width: 120, height: 22)
    let centeredY = frame.y + (frame.height + capHeight) / 2 - firstBaseline

    func textY(_ ops: [DrawOp], _ title: String) -> Double? {
      for op in ops {
        if case .text(let string, _, let point, _) = op, string == title { return point.y }
      }
      return nil
    }

    #expect(
      textY(
        SequoiaButtonRenderer().render(
          title: "OK", frame: frame, theme: theme, textMeasurer: measurer
        ).drawOps, "OK") == centeredY)
    #expect(
      textY(
        SequoiaToggleRenderer().render(
          label: "Sync", isOn: true, frame: frame, theme: theme, textMeasurer: measurer
        ).drawOps, "Sync") == centeredY)
    #expect(
      textY(
        SequoiaRadioRenderer().render(
          label: "Auto", isSelected: true, frame: frame, theme: theme, textMeasurer: measurer
        ).drawOps, "Auto") == centeredY)
    let segments = SequoiaSegmentedRenderer().render(
      label: "Mode", segments: ["Day", "Night"], selectedIndex: nil, frame: frame, theme: theme,
      textMeasurer: measurer)
    #expect(textY(segments.drawOps, "Day") == centeredY)
    #expect(textY(segments.drawOps, "Night") == centeredY)
    // 13 pt under the fixed-width measurer: the capitals are 9.458 pt high and the first baseline 13.229 pt down.
    #expect(capHeight == 9.4580078125)
    #expect(centeredY == 3 + 2.5)

    // A control too short for its text still centers the capitals on the frame's middle.
    let short = Rect(x: 0, y: 0, width: 60, height: 8)
    #expect(
      textY(
        SequoiaButtonRenderer().render(
          title: "OK", frame: short, theme: theme, textMeasurer: measurer
        ).drawOps, "OK") == (8 + capHeight) / 2 - firstBaseline)
  }

  @MainActor
  @Test
  func
    `segmented renderer lays out N segments, hit-tests cleanly, and hides dividers adjacent to selection`()
  {
    let renderer = SequoiaSegmentedRenderer()
    let measurer = FixedWidthTextMeasurer()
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
      state: ControlState(isFocused: true),
      frame: frame,
      theme: .light,
      textMeasurer: measurer)

    let dividerCount = rendered.drawOps.filter { op in
      if case .fillRect = op { return true }
      return false
    }.count
    #expect(dividerCount == 1)

    // The hover pill, the selected pill and the focus ring are squircles, the selected pill casts a continuous
    // blurShadow, and the track and the selected pill carry inner borders: the focus ring alone is stroked.
    #expect(
      !rendered.drawOps.contains {
        if case .shadow = $0 { return true }
        return false
      })
    #expect(
      rendered.drawOps.contains {
        if case .blurShadow(_, _, let continuous, _, _, _, _) = $0 { return continuous }
        return false
      })
    #expect(
      rendered.drawOps.filter {
        if case .fillSquircle = $0 { return true }
        return false
      }.count == 2)
    #expect(
      rendered.drawOps.filter {
        if case .strokeSquircle = $0 { return true }
        return false
      }.count == 1)
    #expect(
      rendered.drawOps.filter {
        if case .innerBorder = $0 { return true }
        return false
      }.count == 2)

    #expect(rendered.accessibility.role == .group)
    #expect(rendered.accessibility.value == "Grid")
    #expect(rendered.segmentAccessibility.count == 4)
    #expect(rendered.segmentAccessibility[0].value == nil)
    #expect(rendered.segmentAccessibility[1].value == "selected")
    #expect(rendered.segmentAccessibility[2].value == nil)
    #expect(rendered.segmentAccessibility[3].bounds == rects[3])
  }
}
