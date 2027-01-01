import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// The sRGB gray of `byte`: each of its components is `byte / 255.0`.
private func gray(_ byte: UInt8) -> Color {
  let component = Double(byte) / 255.0
  return Color(red: component, green: component, blue: component)
}

/// The gradient that puts the gray of each byte at its location.
private func grayStops(_ byteAndLocation: (byte: UInt8, location: Double)...) -> [GradientStop] {
  byteAndLocation.map { GradientStop(color: gray($0.byte), location: $0.location) }
}

/// The commands of `ops` that are not titles.
private func shapes(_ ops: [DrawOp]) -> [DrawOp] {
  ops.filter {
    if case .text = $0 { return false }
    return true
  }
}

/// The frame every render is drawn in: four segments of 60 pt, or two of 120 pt.
private let frame = Rect(x: 10, y: 20, width: 240, height: 22)

/// The pill of the segment at `index` among `count` equal segments of the frame: one point inside it on
/// every side.
private func pillRect(ofSegment index: Int, count: Int) -> Rect {
  let segment = SequoiaSegmentedRenderer().segmentRects(count: count, in: frame)[index]
  return Rect(
    x: segment.x + 1, y: segment.y + 1, width: segment.width - 2, height: segment.height - 2)
}

/// The shadow the pill of `pill` throws in `theme`: half a point down, with a sigma of one point.
private func pillShadow(_ pill: Rect, radius: Double, in theme: SequoiaTheme) -> DrawOp {
  .blurShadow(
    pill, cornerRadius: radius, continuous: true, offset: Point(x: 0, y: 0.5), blurSigma: 1.0,
    spread: 0,
    Color(red: 0, green: 0, blue: 0, opacity: theme.colorScheme == .light ? 0.12 : 0.35))
}

/// The half-point inner border of the pill of `pill` in `theme`: the disabled one where `disabled`.
private func pillBorder(
  _ pill: Rect, radius: Double, disabled: Bool, in theme: SequoiaTheme
) -> DrawOp {
  let stops: [GradientStop] =
    switch (theme.colorScheme, disabled) {
    case (.light, false): grayStops((0xD5, 0), (0xAD, 1))
    case (.light, true): grayStops((0xE2, 0), (0xD0, 1))
    case (.dark, false): grayStops((0x83, 0), (0x55, 1))
    case (.dark, true): grayStops((0x5B, 0), (0x44, 1))
    }
  return .innerBorder(pill, cornerRadius: radius, continuous: true, width: 0.5, stops: stops)
}

/// What `SequoiaSegmentedRenderer` draws for `segments` in the frame under `theme`, titled "Mode".
@MainActor
private func render(
  segments: [String],
  selectedIndex: Int?,
  hoveredIndex: Int? = nil,
  pressedIndex: Int? = nil,
  size: ControlSize = .regular,
  state: ControlState = .normal,
  theme: SequoiaTheme = .light
) -> RenderedSegmentedControl {
  SequoiaSegmentedRenderer().render(
    label: "Mode",
    segments: segments,
    selectedIndex: selectedIndex,
    hoveredIndex: hoveredIndex,
    pressedIndex: pressedIndex,
    size: size,
    state: state,
    frame: frame,
    theme: theme,
    textMeasurer: FixedWidthTextMeasurer())
}

/// What `SequoiaSegmentedVisualTests` holds: the recessed track, the selected pill and the rest of a
/// segmented control, as macOS 15.7.7 draws them.
@Suite struct SequoiaSegmentedVisualTests {
  @MainActor
  @Test
  func
    `the recessed track is an opaque vertical gray gradient under a half-point inner border, by scheme`()
  {
    let top = Point(x: frame.x, y: frame.y)
    let bottom = Point(x: frame.x, y: frame.maxY)
    let lightFill = grayStops((0xE2, 0), (0xE8, 0.15), (0xE8, 1))
    let lightBorder = grayStops((0xDC, 0), (0xDF, 1))
    let darkFill = grayStops((0x38, 0), (0x3C, 0.15), (0x3C, 1))
    let darkBorder = grayStops((0x4C, 0), (0x55, 1))
    func track(fill: [GradientStop], border: [GradientStop], radius: Double) -> [DrawOp] {
      [
        .fillLinearGradient(
          frame, cornerRadius: radius, continuous: true, start: top, end: bottom, stops: fill),
        .innerBorder(frame, cornerRadius: radius, continuous: true, width: 0.5, stops: border),
      ]
    }

    // The track's two commands open the frame, and no state or selection changes them.
    let states: [ControlState] = [.normal, .disabled, ControlState(appearsActive: false)]
    for (theme, fill, border) in [
      (SequoiaTheme.light, lightFill, lightBorder), (.dark, darkFill, darkBorder),
    ] {
      for state in states {
        for selectedIndex in [Int?.none, 0] {
          let ops = render(
            segments: ["Day", "Night"], selectedIndex: selectedIndex, state: state, theme: theme
          ).drawOps
          #expect(Array(ops.prefix(2)) == track(fill: fill, border: border, radius: 5))
        }
      }
    }

    // The track's corners are the control's radius, for each control size.
    for size in ControlSize.allCases {
      let radius = SequoiaTheme.light.radii.control(for: size)
      let ops = render(segments: ["A", "B"], selectedIndex: 0, size: size).drawOps
      #expect(Array(ops.prefix(2)) == track(fill: lightFill, border: lightBorder, radius: radius))
    }
    #expect(
      ControlSize.allCases.map { SequoiaTheme.light.radii.control(for: $0) } == [3.5, 4, 5, 6])
  }

  @MainActor
  @Test
  func `the selected pill lies one point inside its segment, with the control's radius less one`() {
    // Segment 1 of four in the frame is 60 pt wide from x = 70, so its pill is (71, 21, 58, 20).
    #expect(pillRect(ofSegment: 1, count: 4) == Rect(x: 71, y: 21, width: 58, height: 20))

    for size in ControlSize.allCases {
      let pillRadius = max(1, SequoiaTheme.light.radii.control(for: size) - 1)
      for selected in 0..<4 {
        let pill = pillRect(ofSegment: selected, count: 4)
        let ops = render(segments: ["A", "B", "C", "D"], selectedIndex: selected, size: size)
          .drawOps
        #expect(
          ops.contains {
            if case .fillSquircle(pill, let cornerRadius, gray(0xFF)) = $0 {
              return cornerRadius == pillRadius
            }
            return false
          })
        #expect(ops.contains(pillShadow(pill, radius: pillRadius, in: .light)))
        #expect(ops.contains(pillBorder(pill, radius: pillRadius, disabled: false, in: .light)))
      }
    }
  }

  @MainActor
  @Test
  func `the light selected pill is white under its shadow and inner border, and changes by state`()
  {
    let pill = pillRect(ofSegment: 0, count: 2)
    let shadow = pillShadow(pill, radius: 4, in: .light)
    let border = pillBorder(pill, radius: 4, disabled: false, in: .light)
    let disabledBorder = pillBorder(pill, radius: 4, disabled: true, in: .light)
    let otherSegmentPill = pillRect(ofSegment: 1, count: 2)

    /// The commands after the track's two.
    func afterTrack(_ ops: [DrawOp]) -> [DrawOp] {
      Array(shapes(ops).dropFirst(2))
    }

    // Normal: the shadow, then the fill, then the border.
    #expect(
      afterTrack(render(segments: ["Day", "Night"], selectedIndex: 0).drawOps)
        == [shadow, .fillSquircle(pill, cornerRadius: 4, gray(0xFF)), border])
    // Pressed on the selected segment: the same shadow and border over a gray fill.
    #expect(
      afterTrack(render(segments: ["Day", "Night"], selectedIndex: 0, pressedIndex: 0).drawOps)
        == [shadow, .fillSquircle(pill, cornerRadius: 4, gray(0xEA)), border])
    // A pressed unselected segment: a half-alpha highlight, and the pill unchanged.
    #expect(
      afterTrack(render(segments: ["Day", "Night"], selectedIndex: 0, pressedIndex: 1).drawOps)
        == [
          .fillSquircle(
            otherSegmentPill, cornerRadius: 4,
            scaleAlpha(SequoiaTheme.light.colors.controlFillPressed, by: 0.5)),
          shadow, .fillSquircle(pill, cornerRadius: 4, gray(0xFF)), border,
        ])
    // An inactive window keeps the shadow and the border over a fill of 70 percent alpha.
    #expect(
      afterTrack(
        render(
          segments: ["Day", "Night"], selectedIndex: 0, state: ControlState(appearsActive: false)
        )
        .drawOps
      ) == [
        shadow,
        .fillSquircle(pill, cornerRadius: 4, Color(red: 1, green: 1, blue: 1, opacity: 0.70)),
        border,
      ])
    // Disabled: no shadow, its own fill and border, whatever else the state says.
    let disabledStates: [ControlState] = [
      .disabled, ControlState(isDisabled: true, appearsActive: false),
      ControlState(isPressed: true, isDisabled: true),
    ]
    for state in disabledStates {
      #expect(
        afterTrack(render(segments: ["Day", "Night"], selectedIndex: 0, state: state).drawOps)
          == [.fillSquircle(pill, cornerRadius: 4, gray(0xF6)), disabledBorder])
    }
    #expect(
      afterTrack(
        render(segments: ["Day", "Night"], selectedIndex: 0, pressedIndex: 0, state: .disabled)
          .drawOps) == [.fillSquircle(pill, cornerRadius: 4, gray(0xF6)), disabledBorder])
  }

  @MainActor
  @Test
  func
    `the dark selected pill is opaque gray under its shadow and inner border, and changes by state`()
  {
    let pill = pillRect(ofSegment: 0, count: 2)
    let shadow = pillShadow(pill, radius: 4, in: .dark)
    let border = pillBorder(pill, radius: 4, disabled: false, in: .dark)
    let disabledBorder = pillBorder(pill, radius: 4, disabled: true, in: .dark)

    func afterTrack(pressedIndex: Int? = nil, state: ControlState = .normal) -> [DrawOp] {
      Array(
        shapes(
          render(
            segments: ["Day", "Night"], selectedIndex: 0, pressedIndex: pressedIndex, state: state,
            theme: .dark
          ).drawOps
        ).dropFirst(2))
    }

    #expect(afterTrack() == [shadow, .fillSquircle(pill, cornerRadius: 4, gray(0x67)), border])
    #expect(
      afterTrack(pressedIndex: 0)
        == [shadow, .fillSquircle(pill, cornerRadius: 4, gray(0x74)), border])
    #expect(
      afterTrack(state: ControlState(appearsActive: false))
        == [shadow, .fillSquircle(pill, cornerRadius: 4, gray(0x4A)), border])
    let disabledStates: [ControlState] = [
      .disabled, ControlState(isDisabled: true, appearsActive: false),
    ]
    for state in disabledStates {
      #expect(
        afterTrack(state: state)
          == [.fillSquircle(pill, cornerRadius: 4, gray(0x4C)), disabledBorder])
    }
    #expect(
      afterTrack(pressedIndex: 0, state: .disabled)
        == [.fillSquircle(pill, cornerRadius: 4, gray(0x4C)), disabledBorder])
  }

  @MainActor
  @Test func `the focus ring alone is stroked, outside the frame, when the control has the focus`()
  {
    let ring = DrawOp.strokeSquircle(
      Rect(x: 8, y: 18, width: 244, height: 26), cornerRadius: 7, lineWidth: 3,
      SequoiaTheme.light.colors.focusRing)

    func stroked(_ ops: [DrawOp]) -> [DrawOp] {
      ops.filter {
        if case .strokeSquircle = $0 { return true }
        return false
      }
    }

    #expect(stroked(render(segments: ["A", "B"], selectedIndex: 0).drawOps).isEmpty)
    let focused = ControlState(isFocused: true)
    let focusedWithPill = render(segments: ["A", "B"], selectedIndex: 0, state: focused).drawOps
    #expect(stroked(focusedWithPill) == [ring])
    #expect(shapes(focusedWithPill).last == ring)
    #expect(
      stroked(render(segments: ["A", "B"], selectedIndex: nil, state: focused).drawOps) == [ring])
    // An inactive window shows no focus ring.
    #expect(
      stroked(
        render(
          segments: ["A", "B"], selectedIndex: 0,
          state: ControlState(isFocused: true, appearsActive: false)
        ).drawOps
      ).isEmpty)
  }

  @MainActor
  @Test
  func
    `the dividers, the hover and press highlights and the accessibility records stand apart from the pill`()
  {
    let theme = SequoiaTheme.light
    let firstPill = pillRect(ofSegment: 0, count: 2)
    let pressedPill = pillRect(ofSegment: 2, count: 4)
    let hoveredPill = pillRect(ofSegment: 3, count: 4)
    let selectedPill = pillRect(ofSegment: 1, count: 4)
    let dividerInset = max(3.0, frame.height * 0.22)
    let divider = DrawOp.fillRect(
      Rect(x: 189.5, y: 20 + dividerInset, width: 1, height: frame.height - dividerInset * 2),
      theme.colors.separator)
    let segments = ["List", "Grid", "Column", "Gallery"]

    // Segment 1 selected, 2 pressed, 3 hovered: boundaries 1 and 2 lose their dividers to the pill,
    // and boundary 3 keeps its; a highlighted segment draws a half-alpha squircle at the pill's
    // inset.
    let rendered = render(
      segments: segments, selectedIndex: 1, hoveredIndex: 3, pressedIndex: 2)
    #expect(
      Array(shapes(rendered.drawOps).dropFirst(2)) == [
        divider,
        .fillSquircle(
          pressedPill, cornerRadius: 4, scaleAlpha(theme.colors.controlFillPressed, by: 0.5)),
        .fillSquircle(hoveredPill, cornerRadius: 4, scaleAlpha(theme.colors.trackOff, by: 0.5)),
        pillShadow(selectedPill, radius: 4, in: theme),
        .fillSquircle(selectedPill, cornerRadius: 4, gray(0xFF)),
        pillBorder(selectedPill, radius: 4, disabled: false, in: theme),
      ])
    #expect(rendered.accessibility.role == .group)
    #expect(rendered.accessibility.label == "Mode")
    #expect(rendered.accessibility.value == "Grid")
    #expect(rendered.accessibility.bounds == frame)
    #expect(rendered.accessibility.actions == [.focus])
    #expect(rendered.segmentAccessibility.map(\.role) == Array(repeating: .button, count: 4))
    #expect(rendered.segmentAccessibility.map(\.label) == segments)
    #expect(rendered.segmentAccessibility.map(\.value) == [nil, "selected", nil, nil])
    #expect(rendered.segmentAccessibility.map(\.bounds) == rendered.segmentRects)
    #expect(rendered.segmentAccessibility.map(\.actions) == Array(repeating: [.press], count: 4))

    // A hovered selected segment draws no highlight: a pressed one takes the pill's pressed fill.
    #expect(
      Array(
        shapes(render(segments: ["A", "B"], selectedIndex: 0, hoveredIndex: 0).drawOps)
          .dropFirst(2)
      ) == [
        pillShadow(firstPill, radius: 4, in: theme),
        .fillSquircle(firstPill, cornerRadius: 4, gray(0xFF)),
        pillBorder(firstPill, radius: 4, disabled: false, in: theme),
      ])
    // A disabled control keeps the divider and the pill, draws no highlight, and offers no action.
    let disabled = render(
      segments: segments, selectedIndex: 1, hoveredIndex: 3, pressedIndex: 2, state: .disabled)
    #expect(
      Array(shapes(disabled.drawOps).dropFirst(2)) == [
        divider,
        .fillSquircle(selectedPill, cornerRadius: 4, gray(0xF6)),
        pillBorder(selectedPill, radius: 4, disabled: true, in: theme),
      ])
    #expect(disabled.accessibility.actions.isEmpty)
    #expect(disabled.segmentAccessibility.map(\.actions) == Array(repeating: [], count: 4))
    #expect(disabled.segmentAccessibility[1].value == "selected")
  }
}
