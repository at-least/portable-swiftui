public import PortableSwiftUI

/// One selectable option displayed by `SequoiaRadioGroupRenderer`.
public struct SequoiaRadioOption: Hashable, Sendable {
  public var id: String
  public var label: String
  public var isDisabled: Bool

  public init(id: String, label: String, isDisabled: Bool = false) {
    self.id = id
    self.label = label
    self.isDisabled = isDisabled
  }
}

/// Layout direction for `SequoiaRadioGroupRenderer`.
public enum SequoiaRadioAxis: String, CaseIterable, Hashable, Sendable {
  case vertical
  case horizontal
}

/// Pure-Swift rendering output for a radio group, including per-option bounds and accessibility metadata.
public struct RenderedRadioGroup: Hashable, Sendable {
  public var drawOps: [DrawOp]
  public var accessibility: AccessibilityInfo
  public var optionAccessibility: [AccessibilityInfo]
  public var optionRects: [Rect]

  public init(
    drawOps: [DrawOp],
    accessibility: AccessibilityInfo,
    optionAccessibility: [AccessibilityInfo],
    optionRects: [Rect]
  ) {
    self.drawOps = drawOps
    self.accessibility = accessibility
    self.optionAccessibility = optionAccessibility
    self.optionRects = optionRects
  }
}

/// Pure-Swift renderer for a single macOS 15 Sequoia radio button and its label, whose capital letters are centered
/// beside the button by what the `textMeasurer` given to `render` measures of them.
public struct SequoiaRadioRenderer: Sendable {
  public init() {}

  @MainActor
  public func render(
    label: String,
    isSelected: Bool,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let metrics = theme.metrics(for: size)
    let diameter = metrics.checkboxSize
    let circleRadius = diameter * 0.5
    let circleRect = Rect(
      x: frame.x,
      y: frame.y + (frame.height - diameter) * 0.5,
      width: diameter,
      height: diameter)

    var ops: [DrawOp] = []

    if !state.isDisabled {
      ops.append(
        .blurShadow(
          circleRect,
          cornerRadius: circleRadius,
          continuous: false,
          offset: Point(x: 0, y: 0.5),
          blurRadius: 1.0,
          spread: 0,
          scaleAlpha(theme.colors.shadowColor, by: 0.7)))
    }

    let fillColor = resolveFillColor(isSelected: isSelected, state: state, theme: theme)
    let borderColor = resolveBorderColor(isSelected: isSelected, state: state, theme: theme)

    ops.append(.fillRoundedRect(circleRect, cornerRadius: circleRadius, fillColor))
    ops.append(
      .strokeRoundedRect(circleRect, cornerRadius: circleRadius, lineWidth: 1, borderColor))

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      let ringRect = Rect(
        x: circleRect.x - outset,
        y: circleRect.y - outset,
        width: circleRect.width + outset * 2,
        height: circleRect.height + outset * 2)
      ops.append(
        .strokeRoundedRect(
          ringRect,
          cornerRadius: circleRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    if isSelected {
      let dotDiameter = diameter * 0.375
      let dotRadius = dotDiameter * 0.5
      let dotRect = Rect(
        x: circleRect.x + (diameter - dotDiameter) * 0.5,
        y: circleRect.y + (diameter - dotDiameter) * 0.5,
        width: dotDiameter,
        height: dotDiameter)
      let baseDotColor =
        state.appearsActive ? theme.colors.labelOnAccent : theme.colors.labelPrimary
      let dotColor = state.isDisabled ? scaleAlpha(baseDotColor, by: 0.5) : baseDotColor
      ops.append(.fillRoundedRect(dotRect, cornerRadius: dotRadius, dotColor))
    }

    if !label.isEmpty {
      let labelGap = 6.0
      let textX = circleRect.maxX + labelGap
      let textWidth = max(0, frame.maxX - textX)
      if textWidth > 0 {
        let textStyle = TextStyle(
          families: theme.typography.families,
          size: metrics.fontSize,
          weight: .regular,
          color: state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary)
        let textMetrics = textMeasurer.measureMetrics(label, style: textStyle, proposedWidth: nil)
        let textY = frame.y + (frame.height + textMetrics.capHeight) / 2 - textMetrics.firstBaseline
        ops.append(.text(label, textStyle, at: Point(x: textX, y: textY), width: textWidth))
      }
    }

    let actions: Set<AccessibilityAction> = state.isDisabled ? [] : [.press, .focus]
    let accessibility = AccessibilityInfo(
      role: .button,
      label: label,
      value: isSelected ? "selected" : "unselected",
      bounds: frame,
      actions: actions)

    return RenderedControl(drawOps: ops, accessibility: accessibility)
  }

  private func resolveFillColor(
    isSelected: Bool,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color {
    if isSelected {
      if state.isDisabled {
        return scaleAlpha(theme.colors.accent, by: 0.4)
      }
      if !state.appearsActive {
        return theme.colors.trackInactive
      }
      if state.isPressed {
        return theme.colors.accentPressed
      }
      if state.isHovered {
        return blendColors(theme.colors.accent, theme.colors.labelOnAccent, t: 0.08)
      }
      return theme.colors.accent
    }

    if state.isDisabled {
      return theme.colors.controlFillDisabled
    }
    if state.isPressed {
      return theme.colors.controlFillPressed
    }
    if state.isHovered {
      return theme.colors.controlFillHover
    }
    return theme.colors.controlFill
  }

  private func resolveBorderColor(
    isSelected: Bool,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color {
    if state.isDisabled {
      return theme.colors.controlBorderDisabled
    }
    if isSelected && state.appearsActive {
      return state.isPressed ? theme.colors.accentPressed : theme.colors.accent
    }
    return theme.colors.controlBorder
  }
}

/// Pure-Swift layout, hit-tester, and renderer for vertical or horizontal macOS 15 Sequoia radio groups, each option
/// drawn by `SequoiaRadioRenderer` with the `textMeasurer` given to `render`.
public struct SequoiaRadioGroupRenderer: Sendable {
  public init() {}

  /// Divides `frame` into `count` equal option rectangles arranged along `axis` with `spacing` between items.
  public func optionRects(
    count: Int,
    axis: SequoiaRadioAxis = .vertical,
    spacing: Double = 6,
    in frame: Rect
  ) -> [Rect] {
    guard count > 0 else { return [] }
    let gap = max(0, spacing)
    let totalGap = gap * Double(max(0, count - 1))

    switch axis {
    case .vertical:
      let itemHeight = max(0, (frame.height - totalGap) / Double(count))
      return (0..<count).map { index in
        Rect(
          x: frame.x,
          y: frame.y + Double(index) * (itemHeight + gap),
          width: frame.width,
          height: itemHeight)
      }
    case .horizontal:
      let itemWidth = max(0, (frame.width - totalGap) / Double(count))
      return (0..<count).map { index in
        Rect(
          x: frame.x + Double(index) * (itemWidth + gap),
          y: frame.y,
          width: itemWidth,
          height: frame.height)
      }
    }
  }

  /// Returns the zero-based option index containing `point`, or `nil` when outside every option rect.
  public func optionIndex(
    at point: Point,
    count: Int,
    axis: SequoiaRadioAxis = .vertical,
    spacing: Double = 6,
    in frame: Rect
  ) -> Int? {
    let rects = optionRects(count: count, axis: axis, spacing: spacing, in: frame)
    for (index, rect) in rects.enumerated() where rect.contains(point) {
      return index
    }
    return nil
  }

  @MainActor
  public func render(
    label: String,
    options: [SequoiaRadioOption],
    selectedID: String?,
    hoveredID: String? = nil,
    pressedID: String? = nil,
    focusedID: String? = nil,
    axis: SequoiaRadioAxis = .vertical,
    spacing: Double = 6,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedRadioGroup {
    let rects = optionRects(count: options.count, axis: axis, spacing: spacing, in: frame)
    let itemRenderer = SequoiaRadioRenderer()

    var ops: [DrawOp] = []
    var optionA11y: [AccessibilityInfo] = []
    optionA11y.reserveCapacity(options.count)

    for (option, rect) in zip(options, rects) {
      let isSelected = option.id == selectedID
      let isOptionDisabled = state.isDisabled || option.isDisabled
      let isOptionFocused =
        focusedID == option.id || (focusedID == nil && state.isFocused && isSelected)
      let optionState = ControlState(
        isHovered: hoveredID == option.id,
        isPressed: pressedID == option.id,
        isFocused: isOptionFocused,
        isDisabled: isOptionDisabled,
        appearsActive: state.appearsActive)
      let rendered = itemRenderer.render(
        label: option.label,
        isSelected: isSelected,
        size: size,
        state: optionState,
        frame: rect,
        theme: theme,
        textMeasurer: textMeasurer)
      ops.append(contentsOf: rendered.drawOps)
      optionA11y.append(rendered.accessibility)
    }

    let selectedLabel = options.first(where: { $0.id == selectedID })?.label
    let containerAccessibility = AccessibilityInfo(
      role: .group,
      label: label,
      value: selectedLabel,
      bounds: frame,
      actions: state.isDisabled ? [] : [.focus])

    return RenderedRadioGroup(
      drawOps: ops,
      accessibility: containerAccessibility,
      optionAccessibility: optionA11y,
      optionRects: rects)
  }
}
