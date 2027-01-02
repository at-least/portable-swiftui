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
/// gradient runs from the top of its shape to its bottom.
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
    trackFill: srgbStops((0xE2E2E2, 0), (0xE8E8E8, 0.15), (0xE8E8E8, 1)),
    trackBorder: srgbStops((0xDCDCDC, 0), (0xDFDFDF, 1)),
    pillFill: sequoiaSRGB(0xFFFFFF),
    pillFillPressed: sequoiaSRGB(0xEAEAEA),
    pillFillInactive: Color(red: 1, green: 1, blue: 1, opacity: 0.70),
    pillFillDisabled: sequoiaSRGB(0xF6F6F6),
    pillBorder: srgbStops((0xD5D5D5, 0), (0xADADAD, 1)),
    pillBorderDisabled: srgbStops((0xE2E2E2, 0), (0xD0D0D0, 1)),
    pillShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.12))

  static let dark = SegmentedColors(
    trackFill: srgbStops((0x383838, 0), (0x3C3C3C, 0.15), (0x3C3C3C, 1)),
    trackBorder: srgbStops((0x4C4C4C, 0), (0x555555, 1)),
    pillFill: sequoiaSRGB(0x676767),
    pillFillPressed: sequoiaSRGB(0x747474),
    pillFillInactive: sequoiaSRGB(0x4A4A4A),
    pillFillDisabled: sequoiaSRGB(0x4C4C4C),
    pillBorder: srgbStops((0x838383, 0), (0x555555, 1)),
    pillBorderDisabled: srgbStops((0x5B5B5B, 0), (0x444444, 1)),
    pillShadow: Color(red: 0, green: 0, blue: 0, opacity: 0.35))

  static func of(_ colorScheme: ColorScheme) -> SegmentedColors {
    colorScheme == .light ? light : dark
  }
}

/// The gradient that puts each sRGB color at its location.
private func srgbStops(_ hexAndLocation: (hex: UInt32, location: Double)...) -> [GradientStop] {
  hexAndLocation.map { GradientStop(color: sequoiaSRGB($0.hex), location: $0.location) }
}

/// Pure-Swift renderer and hit-tester for macOS 15 Sequoia N-segment controls.
public struct SequoiaSegmentedRenderer: Sendable {
  public init() {}

  /// The points between a segment's edge and its title, at most: two segments titled `Light` and `Dark` are 89 pt
  /// wide at the regular size. A size whose own padding is smaller keeps it.
  private static let maximumTitlePadding = 6.75

  /// The points kept clear at each side of a segment's title, which `SegmentedControl` sizes its segments by.
  static func titlePadding(for metrics: SequoiaControlMetrics) -> Double {
    min(metrics.horizontalPadding, maximumTitlePadding)
  }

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

  /// Each segment's title is centered in the segment by what `textMeasurer` measures of it: across by its width, and
  /// down by its capital letters. A segment of `disabledSegments` is titled in the disabled label color and names no
  /// action, and is not highlighted while hovered or pressed; the control disabled, every segment is titled so.
  @MainActor
  public func render(
    label: String,
    segments: [String],
    selectedIndex: Int?,
    hoveredIndex: Int? = nil,
    pressedIndex: Int? = nil,
    disabledSegments: Set<Int> = [],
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
    // A disabled segment, by its own or by the control's.
    func isDisabled(_ index: Int) -> Bool {
      state.isDisabled || disabledSegments.contains(index)
    }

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
        frame, cornerRadius: outerRadius, continuous: true, width: sequoiaHairlineWidth,
        stops: colors.trackBorder),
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

    // Subtle hover/press highlight on an unselected segment that can be picked.
    for index in segments.indices where index != validSelected && !isDisabled(index) {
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
          width: sequoiaHairlineWidth,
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
    let horizontalPad = Self.titlePadding(for: metrics)

    for (index, title) in segments.enumerated() {
      let seg = rects[index]
      let isSelected = index == validSelected
      let weight: FontWeight = isSelected ? .medium : .regular
      let color = isDisabled(index) ? theme.colors.labelDisabled : theme.colors.labelPrimary
      if !title.isEmpty {
        let textStyle = TextStyle(
          families: theme.typography.families,
          size: metrics.fontSize,
          weight: weight,
          color: color)
        let textMetrics = textMeasurer.measureMetrics(title, style: textStyle, proposedWidth: nil)
        // Centered by its own width; a title too wide for the segment starts at the padding.
        let textX =
          seg.x + max(horizontalPad, (seg.width - textMetrics.size.width) * 0.5)
        let textWidth = max(0, seg.maxX - horizontalPad - textX)
        let textY = seg.y + sequoiaVerticallyCenteredTextY(in: seg.height, metrics: textMetrics)
        ops.append(.text(title, textStyle, at: Point(x: textX, y: textY), width: textWidth))
      }

      segmentA11y.append(
        AccessibilityInfo(
          role: .button,
          label: title,
          value: isSelected ? "selected" : nil,
          bounds: seg,
          actions: isDisabled(index) ? [] : [.press]))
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
