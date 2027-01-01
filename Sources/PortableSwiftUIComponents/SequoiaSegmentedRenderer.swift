public import PortableSwiftUI

/// Pure-Swift rendering output for a segmented control, including per-segment bounds and accessibility metadata.
public struct RenderedSegmentedControl: Hashable, Sendable {
  public var drawOps: [DrawOp]
  public var accessibility: AccessibilityInfo
  public var segmentAccessibility: [AccessibilityInfo]
  public var segmentRects: [Rect]

  public init(
    drawOps: [DrawOp],
    accessibility: AccessibilityInfo,
    segmentAccessibility: [AccessibilityInfo],
    segmentRects: [Rect]
  ) {
    self.drawOps = drawOps
    self.accessibility = accessibility
    self.segmentAccessibility = segmentAccessibility
    self.segmentRects = segmentRects
  }
}

/// The recessed track's and the selected pill's colors, as macOS 15.7.7 draws them, in sRGB: each
/// gray is its byte over 255, and each gradient runs from the top of its shape to its bottom.
private struct SegmentedColors: Sendable {
  var trackFill: [GradientStop]
  var trackBorder: [GradientStop]
  var pillFill: Color
  var pillFillPressed: Color
  var pillFillInactive: Color
  var pillFillDisabled: Color
  var pillBorder: [GradientStop]
  var pillBorderDisabled: [GradientStop]
  var pillShadow: Color

  static let light = SegmentedColors(
    trackFill: grayStops((0xE2, 0), (0xE8, 0.15), (0xE8, 1)),
    trackBorder: grayStops((0xDC, 0), (0xDF, 1)),
    pillFill: gray(0xFF),
    pillFillPressed: gray(0xEA),
    pillFillInactive: Color(red: 1, green: 1, blue: 1, opacity: 0.70),
    pillFillDisabled: gray(0xF6),
    pillBorder: grayStops((0xD5, 0), (0xAD, 1)),
    pillBorderDisabled: grayStops((0xE2, 0), (0xD0, 1)),
    pillShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.12))

  static let dark = SegmentedColors(
    trackFill: grayStops((0x38, 0), (0x3C, 0.15), (0x3C, 1)),
    trackBorder: grayStops((0x4C, 0), (0x55, 1)),
    pillFill: gray(0x67),
    pillFillPressed: gray(0x74),
    pillFillInactive: gray(0x4A),
    pillFillDisabled: gray(0x4C),
    pillBorder: grayStops((0x83, 0), (0x55, 1)),
    pillBorderDisabled: grayStops((0x5B, 0), (0x44, 1)),
    pillShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.35))

  static func of(_ colorScheme: ColorScheme) -> SegmentedColors {
    colorScheme == .light ? light : dark
  }
}

/// The gradient that puts the gray of each byte at its location.
private func grayStops(_ byteAndLocation: (byte: UInt8, location: Double)...) -> [GradientStop] {
  byteAndLocation.map { GradientStop(color: gray($0.byte), location: $0.location) }
}

/// The sRGB gray of `byte`: each of its components is `byte / 255.0`.
private func gray(_ byte: UInt8) -> Color {
  let component = Double(byte) / 255.0
  return Color(red: component, green: component, blue: component)
}

/// Pure-Swift renderer and hit-tester for macOS 15 Sequoia N-segment controls.
public struct SequoiaSegmentedRenderer: Sendable {
  public init() {}

  /// Divides `frame` into `count` equal-width segment rectangles.
  public func segmentRects(count: Int, in frame: Rect) -> [Rect] {
    guard count > 0 else { return [] }
    let segmentWidth = frame.width / Double(count)
    return (0..<count).map { index in
      Rect(
        x: frame.x + Double(index) * segmentWidth,
        y: frame.y,
        width: segmentWidth,
        height: frame.height)
    }
  }

  /// Returns the zero-based segment index containing `point`, or `nil` when outside `frame` or when `count <= 0`.
  public func segmentIndex(at point: Point, count: Int, in frame: Rect) -> Int? {
    guard count > 0, frame.contains(point), frame.width > 0 else { return nil }
    let relativeX = point.x - frame.x
    let rawIndex = Int((relativeX / frame.width) * Double(count))
    return min(count - 1, max(0, rawIndex))
  }

  /// Each segment's title has its capital letters centered in the segment by what `textMeasurer` measures of them.
  @MainActor
  public func render(
    label: String,
    segments: [String],
    selectedIndex: Int?,
    hoveredIndex: Int? = nil,
    pressedIndex: Int? = nil,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedSegmentedControl {
    let metrics = theme.metrics(for: size)
    let outerRadius = theme.radii.control(for: size)
    let colors = SegmentedColors.of(theme.colorScheme)
    let validSelected: Int? =
      if let selectedIndex, segments.indices.contains(selectedIndex) { selectedIndex } else { nil }
    let rects = segmentRects(count: segments.count, in: frame)

    // The recessed track: its fill, then the hairline inside its edge.
    var ops: [DrawOp] = [
      .fillLinearGradient(
        frame,
        cornerRadius: outerRadius,
        continuous: true,
        start: Point(x: frame.x, y: frame.y),
        end: Point(x: frame.x, y: frame.maxY),
        stops: colors.trackFill),
      .innerBorder(
        frame, cornerRadius: outerRadius, continuous: true, width: 0.5, stops: colors.trackBorder),
    ]

    // Dividers between adjacent unselected segments (Sequoia hides dividers touching the selected pill).
    if segments.count > 1 {
      let dividerInset = max(3.0, frame.height * 0.22)
      let dividerHeight = max(0, frame.height - dividerInset * 2)
      for boundary in 1..<segments.count {
        let touchesSelected = validSelected == boundary - 1 || validSelected == boundary
        if touchesSelected { continue }
        let dividerRect = Rect(
          x: rects[boundary].x - 0.5,
          y: frame.y + dividerInset,
          width: 1,
          height: dividerHeight)
        ops.append(.fillRect(dividerRect, theme.colors.separator))
      }
    }

    let pillInset = 1.0
    let innerRadius = max(1, outerRadius - pillInset)

    // Subtle hover/press highlight on an unselected segment.
    if !state.isDisabled {
      for index in segments.indices where index != validSelected {
        let isPressed = pressedIndex == index
        let isHovered = hoveredIndex == index
        guard isPressed || isHovered else { continue }
        let seg = rects[index]
        let pillRect = Rect(
          x: seg.x + pillInset,
          y: seg.y + pillInset,
          width: max(0, seg.width - pillInset * 2),
          height: max(0, seg.height - pillInset * 2))
        let highlight = isPressed ? theme.colors.controlFillPressed : theme.colors.trackOff
        ops.append(
          .fillSquircle(pillRect, cornerRadius: innerRadius, scaleAlpha(highlight, by: 0.5)))
      }
    }

    // Selected segment elevated pill: its shadow, its fill, then its hairline.
    if let selected = validSelected {
      let seg = rects[selected]
      let pillRect = Rect(
        x: seg.x + pillInset,
        y: seg.y + pillInset,
        width: max(0, seg.width - pillInset * 2),
        height: max(0, seg.height - pillInset * 2))
      if !state.isDisabled {
        ops.append(
          .blurShadow(
            pillRect,
            cornerRadius: innerRadius,
            continuous: true,
            offset: Point(x: 0, y: 0.5),
            blurSigma: 1.0,
            spread: 0,
            colors.pillShadow))
      }
      let pillFill: Color
      if state.isDisabled {
        pillFill = colors.pillFillDisabled
      } else if !state.appearsActive {
        pillFill = colors.pillFillInactive
      } else if pressedIndex == selected {
        pillFill = colors.pillFillPressed
      } else {
        pillFill = colors.pillFill
      }
      ops.append(.fillSquircle(pillRect, cornerRadius: innerRadius, pillFill))
      ops.append(
        .innerBorder(
          pillRect,
          cornerRadius: innerRadius,
          continuous: true,
          width: 0.5,
          stops: state.isDisabled ? colors.pillBorderDisabled : colors.pillBorder))
    }

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: frame.x - outset,
        y: frame.y - outset,
        width: frame.width + outset * 2,
        height: frame.height + outset * 2)
      ops.append(
        .strokeSquircle(
          ringRect,
          cornerRadius: outerRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    // Segment titles and per-segment accessibility records.
    var segmentA11y: [AccessibilityInfo] = []
    segmentA11y.reserveCapacity(segments.count)
    let segmentActions: Set<AccessibilityAction> = state.isDisabled ? [] : [.press]
    let horizontalPad = min(metrics.horizontalPadding, 6.0)

    for (index, title) in segments.enumerated() {
      let seg = rects[index]
      let isSelected = index == validSelected
      let weight: FontWeight = isSelected ? .medium : .regular
      let color = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
      if !title.isEmpty {
        let textStyle = TextStyle(
          families: theme.typography.families,
          size: metrics.fontSize,
          weight: weight,
          color: color)
        let textX = seg.x + horizontalPad
        let textWidth = max(0, seg.width - horizontalPad * 2)
        let textMetrics = textMeasurer.measureMetrics(title, style: textStyle, proposedWidth: nil)
        let textY = seg.y + (seg.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
        ops.append(.text(title, textStyle, at: Point(x: textX, y: textY), width: textWidth))
      }

      segmentA11y.append(
        AccessibilityInfo(
          role: .button,
          label: title,
          value: isSelected ? "selected" : nil,
          bounds: seg,
          actions: segmentActions))
    }

    let containerAccessibility = AccessibilityInfo(
      role: .group,
      label: label,
      value: validSelected.map { segments[$0] },
      bounds: frame,
      actions: state.isDisabled ? [] : [.focus])

    return RenderedSegmentedControl(
      drawOps: ops,
      accessibility: containerAccessibility,
      segmentAccessibility: segmentA11y,
      segmentRects: rects)
  }
}
