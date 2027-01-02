import Foundation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

@Suite struct SequoiaControlsTests {
  @MainActor
  @Test
  func
    `button renderer produces distinct DrawOps for all five styles and both roles, and for accessibility`()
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
    // Each style looks its own at rest but a borderless one, which draws like a plain one until hovered or pressed; a
    // destructive bordered, plain or borderless button looks apart from the others of its style, a destructive prominent
    // and link one like any prominent and link one, and a cancel button like one of no role.
    #expect(snapshots.count == SequoiaButtonStyle.allCases.count + 1)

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

    // Buttons use continuous squircle fills, an innerBorder hairline, a continuous squircle focus ring and a soft
    // blurShadow (no flat .shadow).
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
    let innerBorderCount = focusedActive.drawOps.filter {
      if case .innerBorder = $0 { return true }
      return false
    }.count
    #expect(!hasFlatShadow)
    #expect(hasContinuousBlurShadow)
    #expect(hasFillSquircle)
    // The border is the innerBorder; the focus ring is the one stroke.
    #expect(innerBorderCount == 1)
    #expect(squircleStrokeCount == 1)

    // Disabled button exposes no interactive accessibility actions.
    let disabled = renderer.render(
      title: "Delete", style: .borderedProminent, role: .destructive, state: .disabled,
      frame: frame, textMeasurer: measurer
    )
    #expect(disabled.accessibility.actions.isEmpty)

    // A prominent button, of the destructive role or of none, casts the same shadow, is filled with the accent
    // gradient under an innerBorder hairline, and writes its title in regular on the accent; a bordered one writes
    // in regular in the primary color. SequoiaButtonVisualTests holds the exact colors of each.
    let accentProminent = renderer.render(
      title: "OK", style: .borderedProminent, frame: frame, textMeasurer: measurer)
    let destructiveProminent = renderer.render(
      title: "OK", style: .borderedProminent, role: .destructive, frame: frame,
      textMeasurer: measurer)
    #expect(destructiveProminent.drawOps == accentProminent.drawOps)
    let accentText = try #require(
      accentProminent.drawOps.first { op in
        if case .text = op { return true }
        return false
      })
    let borderedOps = renderer.render(
      title: "OK", style: .bordered, frame: frame, textMeasurer: measurer
    ).drawOps
    let borderedText = try #require(
      borderedOps.first {
        if case .text = $0 { return true }
        return false
      })
    guard case .text(_, let accentStyle, _, _) = accentText,
      case .text(_, let borderedStyle, _, _) = borderedText
    else {
      Issue.record(
        "expected each button's title as a .text DrawOp, found the prominent button's ops: \n\(accentProminent.drawOps.snapshot)and the bordered button's ops: \n\(borderedOps.snapshot)"
      )
      return
    }
    #expect(accentStyle.weight == .regular)
    #expect(accentStyle.color == SequoiaTheme.light.colors.labelOnAccent)
    #expect(borderedStyle.weight == .regular)
    #expect(borderedStyle.color == SequoiaTheme.light.colors.labelPrimary)

    let accentShadow = try #require(
      accentProminent.drawOps.first { op in
        if case .blurShadow = op { return true }
        return false
      })
    guard
      case .blurShadow(_, _, let continuous, let accentOffset, let accentSigma, _, _) = accentShadow
    else {
      Issue.record(
        "expected a prominent button's shadow as a .blurShadow DrawOp, found the prominent button's ops: \n\(accentProminent.drawOps.snapshot)"
      )
      return
    }
    #expect(continuous)
    #expect(accentOffset == Point(x: 0, y: 0.5))
    #expect(accentSigma == 1.5)

    // The prominent fill is a gradient from the bezel's top to its bottom, under a hairline inside the bezel.
    #expect(
      accentProminent.drawOps.contains { op in
        if case .fillLinearGradient = op { return true }
        return false
      })
    #expect(
      accentProminent.drawOps.contains { op in
        if case .innerBorder = op { return true }
        return false
      })
    #expect(
      !accentProminent.drawOps.contains { op in
        if case .strokeSquircle = op { return true }
        return false
      })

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
      Issue.record(
        "expected the destructive bordered button's title as a .text DrawOp, found its ops: \n\(destructiveBordered.drawOps.snapshot)"
      )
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

    // Regular knob diameter is 20 -> usable center range is [20, 216] (width 196).
    #expect(renderer.value(forPointerX: 0, in: frame, range: range) == 10.0)
    #expect(renderer.value(forPointerX: 20, in: frame, range: range) == 10.0)
    #expect(abs(renderer.value(forPointerX: 118, in: frame, range: range) - 60.0) < 1e-9)
    #expect(renderer.value(forPointerX: 216, in: frame, range: range) == 110.0)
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
          return !continuous && radius == rect.width * 0.5 && rect.width == 20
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
    // The regular track is 6 pt high, so its ends are half circles of radius 3.
    #expect(
      half.drawOps.contains {
        if case .clipRoundedRect(_, let radius, let continuous) = $0 {
          return !continuous && radius == 3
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
  /// `(height + capHeight) / 2 - firstBaseline` below the frame's top, `sequoiaVerticallyCenteredTextY`, the same for
  /// every renderer of a one-line control.
  @MainActor
  @Test func `a title's capitals are centered in its control by the text metrics`() throws {
    let measurer = FixedWidthTextMeasurer()
    let theme = SequoiaTheme.light
    let fontSize = theme.metrics(for: .regular).fontSize
    let metrics = measurer.measureMetrics(
      "OK", style: TextStyle(families: theme.typography.families, size: fontSize, color: .black),
      proposedWidth: nil)
    let capHeight = metrics.capHeight
    let firstBaseline = metrics.firstBaseline
    let frame = Rect(x: 0, y: 3, width: 120, height: 22)
    let centeredY = frame.y + sequoiaVerticallyCenteredTextY(in: frame.height, metrics: metrics)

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
    // 13 pt under the fixed-width measurer: the capitals are 9.458 pt high and the first baseline 13.229 pt down, so
    // the text of a 22 pt control starts 2.5 pt below its top.
    #expect(capHeight == 9.4580078125)
    #expect(firstBaseline == (17 + capHeight) / 2)
    #expect(sequoiaVerticallyCenteredTextY(in: 22, metrics: metrics) == 2.5)
    #expect(centeredY == 3 + 2.5)

    // A control too short for its text still centers the capitals on the frame's middle.
    let short = Rect(x: 0, y: 0, width: 60, height: 8)
    #expect(
      sequoiaVerticallyCenteredTextY(in: 8, metrics: metrics) == (8 + capHeight) / 2 - firstBaseline
    )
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

/// The glyphs the Sequoia controls share, as `SequoiaGlyphs` draws them from `DrawOp` primitives: the checkmark of a
/// checkbox, and a chevron whose two legs meet in one rounded cap.
@MainActor
@Suite struct SequoiaGlyphsTests {
  private let color = Color(red: 0.2, green: 0.4, blue: 0.6)

  /// One bar of a glyph: the rounded rectangle it fills, in a space moved to `origin` and turned `degrees`.
  private struct Bar: Hashable {
    var origin: Point
    var degrees: Double
    var rect: Rect
    var radius: Double
    var color: Color
  }

  /// The bars of `ops`: each `fillRoundedRect`, in the space the `translate` and the `rotate` before it made.
  private func bars(_ ops: [DrawOp]) -> [Bar] {
    var bars: [Bar] = []
    var origin = Point(x: 0, y: 0)
    var degrees = 0.0
    for op in ops {
      switch op {
      case .translate(let x, let y): origin = Point(x: x, y: y)
      case .rotate(let angle): degrees = angle
      case .fillRoundedRect(let rect, let radius, let color):
        bars.append(Bar(origin: origin, degrees: degrees, rect: rect, radius: radius, color: color))
      default: break
      }
    }
    return bars
  }

  /// `point` of a bar's own space, in the window's: turned clockwise by the bar's degrees about its origin, y
  /// growing downwards as `DrawOp.rotate` does.
  private func placed(_ point: Point, in bar: Bar) -> Point {
    let radians = bar.degrees * Double.pi / 180
    return Point(
      x: bar.origin.x + point.x * cos(radians) - point.y * sin(radians),
      y: bar.origin.y + point.x * sin(radians) + point.y * cos(radians))
  }

  private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

  private func near(_ a: Point, _ b: Point) -> Bool { near(a.x, b.x) && near(a.y, b.y) }

  /// The checkmark of a checkbox's box: two bars `lineWidth` wide from a vertex at (0.42, 0.67) of the box, the short
  /// one 0.28 of the box's width up to the left at 45 degrees and the long one 0.50 of it up to the right at -45
  /// degrees, each ending in a cap centered on the vertex. A checked checkbox of the regular size ends with exactly
  /// this checkmark, white on the accent: the geometry the toggle drew itself before the glyph was shared.
  @Test func `a checkmark is two rounded bars meeting at a vertex, as a checkbox draws it`() {
    let box = Rect(x: 10, y: 20, width: 14, height: 14)
    let lineWidth = max(1.3, box.width * 0.13)
    let radius = lineWidth / 2
    let vertex = Point(x: box.x + box.width * 0.42, y: box.y + box.height * 0.67)
    let checkmark = SequoiaGlyphs.checkmark(in: box, color: color, lineWidth: lineWidth)
    #expect(
      checkmark
        == [
          .save,
          .translate(x: vertex.x, y: vertex.y),
          .rotate(degrees: 45),
          .fillRoundedRect(
            Rect(
              x: -box.width * 0.28 + radius, y: -radius, width: box.width * 0.28, height: lineWidth
            ),
            cornerRadius: radius,
            color),
          .restore,
          .save,
          .translate(x: vertex.x, y: vertex.y),
          .rotate(degrees: -45),
          .fillRoundedRect(
            Rect(x: -radius, y: -radius, width: box.width * 0.50, height: lineWidth),
            cornerRadius: radius,
            color),
          .restore,
        ])

    // Where the bars lie: the short one from up-left of the vertex down to it, the long one from the vertex up-right.
    let legs = bars(checkmark)
    #expect(legs.count == 2)
    #expect(legs.allSatisfy { $0.origin == vertex && $0.radius == radius && $0.color == color })
    let shortEnd = placed(Point(x: legs[0].rect.maxX - radius, y: 0), in: legs[0])
    #expect(near(shortEnd, vertex))
    let longStart = placed(Point(x: legs[1].rect.x + radius, y: 0), in: legs[1])
    #expect(near(longStart, vertex))
    #expect(placed(Point(x: legs[0].rect.x + radius, y: 0), in: legs[0]).x < vertex.x)
    #expect(placed(Point(x: legs[0].rect.x + radius, y: 0), in: legs[0]).y < vertex.y)
    let longEnd = placed(Point(x: legs[1].rect.maxX - radius, y: 0), in: legs[1])
    #expect(longEnd.x > vertex.x)
    #expect(longEnd.y < vertex.y)

    // A checked checkbox of the regular size: its box, the hairline, then exactly this checkmark.
    let theme = SequoiaTheme.light
    let metrics = theme.metrics(for: .regular)
    let frame = Rect(x: 0, y: 0, width: metrics.checkboxSize, height: metrics.height)
    let checked = SequoiaToggleRenderer().render(
      label: "", isOn: true, style: .checkbox, thumbProgress: 1, frame: frame, theme: theme,
      textMeasurer: FixedWidthTextMeasurer()
    ).drawOps
    let boxRect = Rect(
      x: frame.x, y: frame.y + (frame.height - metrics.checkboxSize) * 0.5,
      width: metrics.checkboxSize, height: metrics.checkboxSize)
    let drawn = SequoiaGlyphs.checkmark(
      in: boxRect, color: theme.colors.labelOnAccent,
      lineWidth: max(1.3, metrics.checkboxSize * 0.13))
    #expect(checked.count == drawn.count + 2)
    #expect(Array(checked.suffix(drawn.count)) == drawn)
  }

  /// A chevron to draw: its direction, its box and the width of its legs. `thickness` is no more than the box's
  /// shorter side, as `SequoiaGlyphs.chevron` takes it.
  struct Chevron: CustomTestStringConvertible {
    var direction: SequoiaChevronDirection
    var box: Rect
    var thickness: Double

    var testDescription: String {
      "\(direction) in (\(box.width) x \(box.height)), legs \(thickness)"
    }
  }

  /// The vertex of a chevron, half of its thickness inside the edge it points to and across the middle of the box, and
  /// the centers of the far caps of its legs, each half of the thickness inside the two edges of the box it reaches.
  private func points(of chevron: Chevron) -> (vertex: Point, farCaps: [Point]) {
    let box = chevron.box
    let radius = chevron.thickness / 2
    let middleX = box.x + box.width / 2
    let middleY = box.y + box.height / 2
    let left = box.x + radius
    let right = box.maxX - radius
    let top = box.y + radius
    let bottom = box.maxY - radius
    return switch chevron.direction {
    case .right:
      (Point(x: right, y: middleY), [Point(x: left, y: top), Point(x: left, y: bottom)])
    case .down:
      (Point(x: middleX, y: bottom), [Point(x: left, y: top), Point(x: right, y: top)])
    case .left:
      (Point(x: left, y: middleY), [Point(x: right, y: top), Point(x: right, y: bottom)])
    case .up:
      (Point(x: middleX, y: top), [Point(x: left, y: bottom), Point(x: right, y: bottom)])
    }
  }

  /// A chevron pointing right, down, left or up, in a square box and in one shaped for 45-degree legs, with legs a
  /// `thickness` wide, and one whose legs are as wide as its box: ten ops, five per leg, each leg a rounded rectangle
  /// `thickness` wide and as long as the distance from the vertex to its far cap plus the thickness, starting half of
  /// the thickness before its origin, in a space turned about the vertex, so that both near caps are centered on the
  /// vertex, one cap with no cleft, and each far cap where the box's edges meet.
  @Test(arguments: [
    Chevron(direction: .right, box: Rect(x: 3, y: 5, width: 8, height: 8), thickness: 2),
    Chevron(direction: .right, box: Rect(x: 0, y: 0, width: 4.75, height: 8), thickness: 1.5),
    Chevron(direction: .right, box: Rect(x: 0, y: 0, width: 2, height: 8), thickness: 3),
    Chevron(direction: .down, box: Rect(x: 3, y: 5, width: 8, height: 8), thickness: 2),
    Chevron(direction: .down, box: Rect(x: 3, y: 5, width: 8, height: 4.75), thickness: 1.5),
    Chevron(direction: .down, box: Rect(x: 0, y: 0, width: 8, height: 2), thickness: 3),
    Chevron(direction: .left, box: Rect(x: 3, y: 5, width: 8, height: 8), thickness: 2),
    Chevron(direction: .left, box: Rect(x: 3, y: 5, width: 4.75, height: 8), thickness: 1.5),
    Chevron(direction: .left, box: Rect(x: 0, y: 0, width: 2, height: 8), thickness: 3),
    Chevron(direction: .up, box: Rect(x: 3, y: 5, width: 8, height: 8), thickness: 2),
    Chevron(direction: .up, box: Rect(x: 3, y: 5, width: 8, height: 4.75), thickness: 1.5),
    Chevron(direction: .up, box: Rect(x: 0, y: 0, width: 8, height: 2), thickness: 3),
  ])
  func `a chevron's legs meet in one cap at the vertex and reach the edges of its box`(
    chevron: Chevron
  ) {
    var chevron = chevron
    chevron.thickness = min(chevron.thickness, min(chevron.box.width, chevron.box.height))
    let radius = chevron.thickness / 2
    let box = chevron.box
    let (vertex, farCaps) = points(of: chevron)
    let ops = SequoiaGlyphs.chevron(
      in: box, direction: chevron.direction, color: color, thickness: chevron.thickness)

    // Each leg: a space of its own at the vertex, turned the way of its far cap, with the bar in it.
    #expect(ops.count == 10)
    #expect(ops.prefix(5).last == .restore)
    #expect(ops.suffix(5).first == .save)
    let legs = bars(ops)
    #expect(legs.count == 2)
    #expect(Set(legs.map(\.degrees)).count == 2, "the legs are turned apart from the vertex")
    for (leg, farCap) in zip(legs, farCaps) {
      let legLength = hypot(farCap.x - vertex.x, farCap.y - vertex.y)
      #expect(leg.origin == vertex, "\(leg)")
      #expect(leg.radius == radius, "\(leg)")
      #expect(leg.color == color, "\(leg)")
      #expect(near(leg.rect.x, -radius), "\(leg)")
      #expect(near(leg.rect.y, -radius), "\(leg)")
      #expect(near(leg.rect.width, legLength + chevron.thickness), "\(leg)")
      #expect(near(leg.rect.height, chevron.thickness), "\(leg)")
      // The near cap, centered where the leg's space begins, is on the vertex; the far cap, where the leg ends
      // less half of the thickness, is where the box's edges meet.
      #expect(near(placed(Point(x: 0, y: 0), in: leg), vertex), "\(leg)")
      #expect(
        near(placed(Point(x: leg.rect.maxX - radius, y: 0), in: leg), farCap), "\(leg)")
    }

    // The caps touch the edges of the box exactly: the vertex's cap the edge the chevron points to, each far cap the
    // two edges its leg runs to.
    switch chevron.direction {
    case .right:
      #expect(near(vertex.x + radius, box.maxX))
      #expect(farCaps.allSatisfy { near($0.x - radius, box.x) })
      #expect(near(farCaps[0].y - radius, box.y))
      #expect(near(farCaps[1].y + radius, box.maxY))
    case .down:
      #expect(near(vertex.y + radius, box.maxY))
      #expect(farCaps.allSatisfy { near($0.y - radius, box.y) })
      #expect(near(farCaps[0].x - radius, box.x))
      #expect(near(farCaps[1].x + radius, box.maxX))
    case .left:
      #expect(near(vertex.x - radius, box.x))
      #expect(farCaps.allSatisfy { near($0.x + radius, box.maxX) })
      #expect(near(farCaps[0].y - radius, box.y))
      #expect(near(farCaps[1].y + radius, box.maxY))
    case .up:
      #expect(near(vertex.y - radius, box.y))
      #expect(farCaps.allSatisfy { near($0.y + radius, box.maxY) })
      #expect(near(farCaps[0].x - radius, box.x))
      #expect(near(farCaps[1].x + radius, box.maxX))
    }
    // The body of each leg lies within the box: each of its four corners, from one cap's center to the other's, a
    // half of the thickness to each side of the leg.
    for leg in legs {
      for x in [0.0, leg.rect.maxX - radius] {
        for y in [-radius, radius] {
          let corner = placed(Point(x: x, y: y), in: leg)
          #expect((box.x - 1e-9...box.maxX + 1e-9).contains(corner.x), "\(corner) of \(leg)")
          #expect((box.y - 1e-9...box.maxY + 1e-9).contains(corner.y), "\(corner) of \(leg)")
        }
      }
    }
  }
}
