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

  /// The gap between the button and its label.
  public static let labelGap: Double = 6

  /// How wide the button and its label are: the button alone where `label` is empty.
  @MainActor
  public func width(
    of label: String,
    size: ControlSize = .regular,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> Double {
    let metrics = theme.metrics(for: size)
    guard !label.isEmpty else { return metrics.checkboxSize }
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: theme.colors.labelPrimary)
    return metrics.checkboxSize + Self.labelGap
      + textMeasurer.measure(label, style: textStyle, proposedWidth: nil).width
  }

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
          blurSigma: 1.0,
          spread: 0,
          scaleAlpha(theme.colors.shadowColor, by: 0.7)))
    }

    let palette = RadioPalette.of(theme)
    let fill = resolveFill(isSelected: isSelected, state: state, palette: palette, theme: theme)
    let border = resolveBorder(isSelected: isSelected, state: state, palette: palette, theme: theme)

    ops.append(
      .fillLinearGradient(
        circleRect, cornerRadius: circleRadius, continuous: false,
        start: Point(x: circleRect.x, y: circleRect.y),
        end: Point(x: circleRect.x, y: circleRect.maxY),
        stops: fill.stops))
    ops.append(
      .innerBorder(
        circleRect, cornerRadius: circleRadius, continuous: false, width: sequoiaHairlineWidth,
        stops: border.stops))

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
      let dotDiameter = diameter * (5.5 / 14.0)
      let dotRadius = dotDiameter * 0.5
      let dotRect = Rect(
        x: circleRect.x + (diameter - dotDiameter) * 0.5,
        y: circleRect.y + (diameter - dotDiameter) * 0.5,
        width: dotDiameter,
        height: dotDiameter)
      let baseDotColor = state.appearsActive ? palette.dot : theme.colors.labelPrimary
      if state.appearsActive && !state.isDisabled {
        ops.append(
          .blurShadow(
            dotRect,
            cornerRadius: dotRadius,
            continuous: false,
            offset: Point(x: 0, y: 0.5),
            blurSigma: 0.75,
            spread: 0,
            theme.colors.shadowColor))
      }
      let dotColor = state.isDisabled ? scaleAlpha(baseDotColor, by: 0.5) : baseDotColor
      ops.append(.fillRoundedRect(dotRect, cornerRadius: dotRadius, dotColor))
    }

    if !label.isEmpty {
      let textX = circleRect.maxX + Self.labelGap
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

  private func resolveFill(
    isSelected: Bool,
    state: ControlState,
    palette: RadioPalette,
    theme: SequoiaTheme
  ) -> VerticalGradient {
    if isSelected {
      if state.isDisabled {
        return palette.selectedFill.scaledAlpha(by: 0.4)
      }
      if !state.appearsActive {
        return VerticalGradient(theme.colors.trackInactive)
      }
      if state.isPressed {
        return palette.selectedFill.pressed(in: theme.colorScheme)
      }
      if state.isHovered {
        return palette.selectedFill.blended(with: VerticalGradient(.white), t: 0.08)
      }
      return palette.selectedFill
    }

    if state.isDisabled {
      return VerticalGradient(theme.colors.controlFillDisabled)
    }
    if state.isPressed {
      return VerticalGradient(theme.colors.controlFillPressed)
    }
    if state.isHovered {
      return VerticalGradient(theme.colors.controlFillHover)
    }
    return VerticalGradient(palette.unselectedFill)
  }

  private func resolveBorder(
    isSelected: Bool,
    state: ControlState,
    palette: RadioPalette,
    theme: SequoiaTheme
  ) -> VerticalGradient {
    if state.isDisabled {
      return VerticalGradient(theme.colors.controlBorderDisabled)
    }
    return isSelected && state.appearsActive ? palette.selectedBorder : palette.unselectedBorder
  }
}

/// The fills and hairlines of a radio button and the fill of its dot, as macOS 15.7.7 draws them with the blue accent.
/// Of any other accent nothing is measured: the button is the theme's accent, within a hairline that shades it.
private struct RadioPalette: Hashable, Sendable {
  var unselectedFill: Color
  var unselectedBorder: VerticalGradient
  var selectedFill: VerticalGradient
  var selectedBorder: VerticalGradient
  var dot: Color

  static let light = RadioPalette(
    unselectedFill: sequoiaSRGB(0xFFFFFF),
    unselectedBorder: VerticalGradient(top: sequoiaSRGB(0xDCDCDC), bottom: sequoiaSRGB(0xBBBBBB)),
    selectedFill: VerticalGradient(top: sequoiaSRGB(0x258FFF), bottom: sequoiaSRGB(0x047CFF)),
    selectedBorder: accentShading,
    dot: sequoiaSRGB(0xFFFFFF))

  static let dark = RadioPalette(
    unselectedFill: sequoiaSRGB(0x5F5F5F),
    unselectedBorder: VerticalGradient(top: sequoiaSRGB(0x7F7F7F), bottom: sequoiaSRGB(0x555555)),
    selectedFill: VerticalGradient(top: sequoiaSRGB(0x1769E5), bottom: sequoiaSRGB(0x155FD0)),
    selectedBorder: VerticalGradient(top: sequoiaSRGB(0x4A8CEB), bottom: sequoiaSRGB(0x1049A6)),
    dot: sequoiaSRGB(0xF0F5FD))

  private static let accentShading = VerticalGradient(
    top: Color.white.opacity(0.18), bottom: Color.black.opacity(0.12))

  static func of(_ theme: SequoiaTheme) -> RadioPalette {
    var palette = theme.colorScheme == .light ? light : dark
    if theme.accentColor != .blue {
      palette.selectedFill = VerticalGradient(theme.colors.accent)
      palette.selectedBorder = accentShading
    }
    return palette
  }
}

/// Pure-Swift layout and renderer for vertical or horizontal macOS 15 Sequoia radio groups, each option
/// drawn by `SequoiaRadioRenderer` with the `textMeasurer` given to `render`.
public struct SequoiaRadioGroupRenderer: Sendable {
  public init() {}

  /// The rect of each of `options` in `frame`, `spacing` apart along `axis`. Of a vertical group each is as wide as
  /// `frame` and they share its height equally. Of a horizontal one each is as tall as `frame` and as wide as its own
  /// button and label, from the left edge of `frame` on, so an option follows the end of the label before it.
  @MainActor
  public func optionRects(
    of options: [SequoiaRadioOption],
    axis: SequoiaRadioAxis = .vertical,
    spacing: Double = 6,
    size: ControlSize = .regular,
    in frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> [Rect] {
    guard !options.isEmpty else { return [] }
    let gap = max(0, spacing)

    switch axis {
    case .vertical:
      let totalGap = gap * Double(options.count - 1)
      let itemHeight = max(0, (frame.height - totalGap) / Double(options.count))
      return options.indices.map { index in
        Rect(
          x: frame.x,
          y: frame.y + Double(index) * (itemHeight + gap),
          width: frame.width,
          height: itemHeight)
      }
    case .horizontal:
      var x = frame.x
      return options.map { option in
        let width = SequoiaRadioRenderer().width(
          of: option.label, size: size, theme: theme, textMeasurer: textMeasurer)
        defer { x += width + gap }
        return Rect(x: x, y: frame.y, width: width, height: frame.height)
      }
    }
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
    let rects = optionRects(
      of: options, axis: axis, spacing: spacing, size: size, in: frame, theme: theme,
      textMeasurer: textMeasurer)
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
