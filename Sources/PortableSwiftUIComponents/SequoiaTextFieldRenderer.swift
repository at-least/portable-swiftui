public import PortableSwiftUI

/// Visual styles for macOS 15 Sequoia single-line text fields.
public enum SequoiaTextFieldStyle: String, CaseIterable, Hashable, Sendable {
  case roundedBorder
  case plain
  case search
}

/// Pure-Swift rendering output for a single-line text field, including hit-testing geometry and accessibility data.
public struct RenderedTextField: Hashable, Sendable {
  public var drawOps: [DrawOp]
  public var accessibility: AccessibilityInfo
  public var caretRect: Rect
  public var clearButtonRect: Rect?
  public var textViewport: Rect

  public init(
    drawOps: [DrawOp],
    accessibility: AccessibilityInfo,
    caretRect: Rect,
    clearButtonRect: Rect?,
    textViewport: Rect
  ) {
    self.drawOps = drawOps
    self.accessibility = accessibility
    self.caretRect = caretRect
    self.clearButtonRect = clearButtonRect
    self.textViewport = textViewport
  }
}

/// Pure-Swift renderer for macOS 15 Sequoia text fields, emitting `[DrawOp]` and `AccessibilityInfo` without GPU or
/// glyph dependencies for chrome icons.
public struct SequoiaTextFieldRenderer: Sendable {
  public init() {}

  /// Deterministic vector dot geometry for secure fields, derived from font size so masking never depends on glyphs.
  public static func secureDotMetrics(fontSize: Double) -> (radius: Double, advance: Double) {
    let dotRadius = max(2.2, fontSize * 0.21)
    let dotAdvance = dotRadius * 2 + max(3.5, fontSize * 0.3)
    return (radius: dotRadius, advance: dotAdvance)
  }

  @MainActor
  public func render(
    label: String,
    text: String,
    placeholder: String,
    selection: TextRange,
    preedit: TextRange?,
    caret: TextPosition,
    style: SequoiaTextFieldStyle = .roundedBorder,
    isSecure: Bool = false,
    showsCaret: Bool = true,
    showsClearButton: Bool = false,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    let metrics = theme.metrics(for: size)
    // Every style but a plain one draws the control's rounded rectangle, a search field no less than a bordered one.
    let cornerRadius = theme.radii.control(for: size)
    let showsClear = style == .search && showsClearButton && !text.isEmpty && !state.isDisabled
    let clearButtonRect: Rect? = showsClear ? makeClearButtonRect(in: frame) : nil

    let iconSize = min(metrics.fontSize, max(8, frame.height - 8))
    let iconLeading = max(6, frame.height * 0.32)
    let leftInset: Double
    let rightInset: Double
    switch style {
    case .roundedBorder:
      leftInset = metrics.horizontalPadding
      rightInset = metrics.horizontalPadding
    case .plain:
      leftInset = 0
      rightInset = 0
    case .search:
      leftInset = iconLeading + iconSize + 5
      if let clearButtonRect {
        rightInset = (frame.maxX - clearButtonRect.x) + 4
      } else {
        rightInset = max(8, frame.height * 0.45)
      }
    }

    let viewportX = min(frame.maxX, frame.x + leftInset)
    let viewportWidth = max(0, frame.maxX - rightInset - viewportX)
    let textViewport = Rect(
      x: viewportX,
      y: frame.y,
      width: viewportWidth,
      height: frame.height)

    var ops: [DrawOp] = []
    drawContainer(
      style: style,
      cornerRadius: cornerRadius,
      state: state,
      frame: frame,
      theme: theme,
      into: &ops)

    if style == .search {
      drawMagnifyingGlass(
        iconX: frame.x + iconLeading,
        iconSize: iconSize,
        frame: frame,
        state: state,
        theme: theme,
        into: &ops)
    }

    if let clearButtonRect {
      drawClearButton(in: clearButtonRect, theme: theme, into: &ops)
    }

    let showPlaceholder = text.isEmpty
    let textColor = resolveTextColor(
      showPlaceholder: showPlaceholder,
      state: state,
      theme: theme)
    let textStyle = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: textColor)
    let dotMetrics = Self.secureDotMetrics(fontSize: metrics.fontSize)

    // The text is centered by its capital letters. The caret and the selection stand on the bottom of the text's line,
    // as high as that line and no higher than the frame lets.
    let textMetrics = textMeasurer.measureMetrics(
      (showPlaceholder || isSecure) ? "M" : text, style: textStyle, proposedWidth: nil)
    let baselineY = frame.y + (frame.height + textMetrics.capHeight) / 2
    let textY = baselineY - textMetrics.firstBaseline
    let lineHeight = max(metrics.fontSize, textMetrics.size.height)
    let caretWidth = 1.5
    let caretHeight = min(max(0, frame.height - 6), max(metrics.fontSize + 2, lineHeight))
    let caretY = baselineY + (textMetrics.size.height - textMetrics.firstBaseline) - caretHeight

    let caretOffsetX =
      showPlaceholder
      ? 0
      : offsetX(
        for: caret,
        in: text,
        isSecure: isSecure,
        dotAdvance: dotMetrics.advance,
        style: textStyle,
        textMeasurer: textMeasurer)
    let fullTextWidth =
      if showPlaceholder {
        0.0
      } else if isSecure {
        Double(text.count) * dotMetrics.advance
      } else {
        measureWidth(text, style: textStyle, textMeasurer: textMeasurer)
      }

    let availableForCaret = max(0, textViewport.width - caretWidth)
    let scrollOffsetX: Double =
      if !showPlaceholder && caretOffsetX > availableForCaret {
        caretOffsetX - availableForCaret
      } else {
        0
      }

    let textX = textViewport.x - scrollOffsetX
    let caretRect = Rect(
      x: textViewport.x + caretOffsetX - scrollOffsetX,
      y: caretY,
      width: caretWidth,
      height: caretHeight)

    ops.append(.save)
    ops.append(.clip(textViewport))

    if !showPlaceholder && !selection.isEmpty {
      let startX = offsetX(
        for: selection.start,
        in: text,
        isSecure: isSecure,
        dotAdvance: dotMetrics.advance,
        style: textStyle,
        textMeasurer: textMeasurer)
      let endX = offsetX(
        for: selection.end,
        in: text,
        isSecure: isSecure,
        dotAdvance: dotMetrics.advance,
        style: textStyle,
        textMeasurer: textMeasurer)
      let selectionWidth = max(0, endX - startX)
      if selectionWidth > 0 {
        let selectionColor = resolveSelectionColor(state: state, theme: theme)
        ops.append(
          .fillRect(
            Rect(x: textX + startX, y: caretY, width: selectionWidth, height: caretHeight),
            selectionColor))
      }
    }

    if !showPlaceholder, let preedit, !preedit.isEmpty {
      let startX = offsetX(
        for: preedit.start,
        in: text,
        isSecure: isSecure,
        dotAdvance: dotMetrics.advance,
        style: textStyle,
        textMeasurer: textMeasurer)
      let endX = offsetX(
        for: preedit.end,
        in: text,
        isSecure: isSecure,
        dotAdvance: dotMetrics.advance,
        style: textStyle,
        textMeasurer: textMeasurer)
      let underlineWidth = max(0, endX - startX)
      if underlineWidth > 0 {
        let underlineHeight = 1.5
        let underlineY = min(
          textViewport.maxY - underlineHeight,
          caretY + caretHeight - underlineHeight)
        let underlineColor =
          state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
        ops.append(
          .fillRect(
            Rect(
              x: textX + startX,
              y: underlineY,
              width: underlineWidth,
              height: underlineHeight),
            underlineColor))
      }
    }

    if showPlaceholder {
      if !placeholder.isEmpty && textViewport.width > 0 {
        ops.append(
          .text(placeholder, textStyle, at: Point(x: textX, y: textY), width: textViewport.width))
      }
    } else if isSecure {
      drawSecureDots(
        count: text.count,
        textX: textX,
        scrollOffsetX: scrollOffsetX,
        textViewport: textViewport,
        frame: frame,
        dotMetrics: dotMetrics,
        color: textColor,
        into: &ops)
    } else {
      let drawWidth = max(textViewport.width, fullTextWidth + 1)
      if !text.isEmpty && drawWidth > 0 {
        ops.append(.text(text, textStyle, at: Point(x: textX, y: textY), width: drawWidth))
      }
    }

    if state.isFocused && state.appearsActive && !state.isDisabled && showsCaret {
      ops.append(.fillRect(caretRect, theme.colors.accent))
    }

    ops.append(.restore)

    let actions: Set<AccessibilityAction> = state.isDisabled ? [] : [.focus, .setValue]
    let accessibility = AccessibilityInfo(
      role: .textField,
      label: label.isEmpty ? placeholder : label,
      value: isSecure ? nil : text,
      bounds: frame,
      actions: actions)

    return RenderedTextField(
      drawOps: ops,
      accessibility: accessibility,
      caretRect: caretRect,
      clearButtonRect: clearButtonRect,
      textViewport: textViewport)
  }

  /// Resolves the nearest grapheme-cluster caret stop for a pointer x coordinate inside a scrolled single-line field.
  @MainActor
  public func position(
    forPointerX x: Double,
    in text: String,
    textViewport: Rect,
    scrollOffsetX: Double,
    isSecure: Bool = false,
    style: TextStyle,
    textMeasurer: any TextMeasurer
  ) -> TextPosition {
    guard !text.isEmpty else { return .start }
    let localX = x - textViewport.x + scrollOffsetX
    if localX <= 0 {
      return .start
    }

    let dotMetrics = Self.secureDotMetrics(fontSize: style.size)
    var previousIndex = text.startIndex
    var previousWidth = 0.0
    var index = text.startIndex

    while index < text.endIndex {
      let nextIndex = text.index(after: index)
      let nextWidth =
        isSecure
        ? previousWidth + dotMetrics.advance
        : measureWidth(
          String(text[..<nextIndex]),
          style: style,
          textMeasurer: textMeasurer)
      let midpoint = (previousWidth + nextWidth) * 0.5
      if localX < midpoint {
        return TextPosition(previousIndex, in: text)
      }
      previousIndex = nextIndex
      previousWidth = nextWidth
      index = nextIndex
    }

    return TextPosition(endOf: text)
  }

  private func drawContainer(
    style: SequoiaTextFieldStyle,
    cornerRadius: Double,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) {
    // A plain field draws neither a fill nor a border.
    if style != .plain {
      ops.append(
        contentsOf: Self.containerOps(
          frame: frame, cornerRadius: cornerRadius, scheme: theme.colorScheme,
          isDisabled: state.isDisabled))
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
          cornerRadius: cornerRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }
  }

  /// The fill and then the hairline inner border of a `.roundedBorder` or a `.search` field's container: opaque sRGB
  /// colors named by their bytes, as measured on macOS 15. The enabled Dark field alone is filled with a vertical
  /// gradient from its top to its bottom; each of the others takes one color.
  private static func containerOps(
    frame: Rect,
    cornerRadius: Double,
    scheme: ColorScheme,
    isDisabled: Bool
  ) -> [DrawOp] {
    let fill: (Color) -> DrawOp = { .fillSquircle(frame, cornerRadius: cornerRadius, $0) }
    let innerBorder: ([GradientStop]) -> DrawOp = { stops in
      .innerBorder(frame, cornerRadius: cornerRadius, continuous: true, width: 0.5, stops: stops)
    }
    let verticalGradient: ([GradientStop]) -> DrawOp = { stops in
      .fillLinearGradient(
        frame,
        cornerRadius: cornerRadius,
        continuous: true,
        start: Point(x: frame.x + frame.width / 2, y: frame.y),
        end: Point(x: frame.x + frame.width / 2, y: frame.maxY),
        stops: stops)
    }

    switch (scheme, isDisabled) {
    case (.light, false):
      return [
        fill(srgb(0xFF, 0xFF, 0xFF)),
        innerBorder([srgbStop(0xE1, 0xE1, 0xE1, at: 0), srgbStop(0xBA, 0xBA, 0xBA, at: 1)]),
      ]
    case (.light, true):
      return [
        fill(srgb(0xF6, 0xF6, 0xF6)),
        innerBorder([srgbStop(0xE5, 0xE5, 0xE5, at: 0), srgbStop(0xD2, 0xD2, 0xD2, at: 1)]),
      ]
    case (.dark, false):
      return [
        verticalGradient([
          srgbStop(0x30, 0x30, 0x30, at: 0),
          srgbStop(0x33, 0x33, 0x33, at: 0.15),
          srgbStop(0x34, 0x34, 0x34, at: 1),
        ]),
        innerBorder([srgbStop(0x45, 0x45, 0x45, at: 0), srgbStop(0x60, 0x60, 0x60, at: 1)]),
      ]
    case (.dark, true):
      return [
        fill(srgb(0x2E, 0x2E, 0x2E)),
        innerBorder([srgbStop(0x3D, 0x3D, 0x3D, at: 0), srgbStop(0x4C, 0x4C, 0x4C, at: 1)]),
      ]
    }
  }

  private func drawMagnifyingGlass(
    iconX: Double,
    iconSize: Double,
    frame: Rect,
    state: ControlState,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) {
    let iconColor = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelSecondary
    let iconY = frame.y + (frame.height - iconSize) * 0.5
    let lensDiameter = iconSize * 0.68
    let strokeWidth = max(1.1, iconSize * 0.12)
    let lensRect = Rect(
      x: iconX,
      y: iconY + iconSize * 0.06,
      width: lensDiameter,
      height: lensDiameter)
    ops.append(
      .strokeRoundedRect(
        lensRect,
        cornerRadius: lensDiameter * 0.5,
        lineWidth: strokeWidth,
        iconColor))

    let centerX = lensRect.x + lensDiameter * 0.5
    let centerY = lensRect.y + lensDiameter * 0.5
    let startDistance = lensDiameter * 0.45
    let handleLength = iconSize * 0.40

    ops.append(.save)
    ops.append(.translate(x: centerX, y: centerY))
    ops.append(.rotate(degrees: 45))
    ops.append(
      .fillRoundedRect(
        Rect(
          x: startDistance,
          y: -strokeWidth * 0.5,
          width: handleLength,
          height: strokeWidth),
        cornerRadius: strokeWidth * 0.5,
        iconColor))
    ops.append(.restore)
  }

  private func makeClearButtonRect(in frame: Rect) -> Rect {
    let diameter = max(8, min(14, frame.height - 6))
    let trailingMargin = max(4, (frame.height - diameter) * 0.5)
    return Rect(
      x: frame.maxX - trailingMargin - diameter,
      y: frame.y + (frame.height - diameter) * 0.5,
      width: diameter,
      height: diameter)
  }

  private func drawClearButton(
    in rect: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) {
    let diameter = rect.width
    let radius = diameter * 0.5
    let badgeColor = scaleAlpha(theme.colors.labelSecondary, by: 0.75)
    ops.append(.fillRoundedRect(rect, cornerRadius: radius, badgeColor))

    let crossLength = diameter * 0.50
    let crossThickness = max(1.1, diameter * 0.12)
    let crossColor =
      theme.colorScheme == .dark
      ? Color(red: 0.12, green: 0.12, blue: 0.12)
      : theme.colors.labelOnAccent
    let centerX = rect.x + radius
    let centerY = rect.y + radius

    for angle in [45.0, -45.0] {
      ops.append(.save)
      ops.append(.translate(x: centerX, y: centerY))
      ops.append(.rotate(degrees: angle))
      ops.append(
        .fillRoundedRect(
          Rect(
            x: -crossLength * 0.5,
            y: -crossThickness * 0.5,
            width: crossLength,
            height: crossThickness),
          cornerRadius: crossThickness * 0.5,
          crossColor))
      ops.append(.restore)
    }
  }

  private func resolveTextColor(
    showPlaceholder: Bool,
    state: ControlState,
    theme: SequoiaTheme
  ) -> Color {
    if state.isDisabled {
      return theme.colors.labelDisabled
    }
    return showPlaceholder ? theme.colors.labelTertiary : theme.colors.labelPrimary
  }

  private func resolveSelectionColor(state: ControlState, theme: SequoiaTheme) -> Color {
    if state.isFocused && state.appearsActive && !state.isDisabled {
      return scaleAlpha(theme.colors.accent, by: theme.colorScheme == .dark ? 0.42 : 0.25)
    }
    return theme.colors.trackInactive
  }

  @MainActor
  private func measureWidth(
    _ string: String,
    style: TextStyle,
    textMeasurer: any TextMeasurer
  ) -> Double {
    guard !string.isEmpty else { return 0 }
    return max(0, textMeasurer.measure(string, style: style, proposedWidth: nil).width)
  }

  /// Draws visible circular password dots using `.fillRoundedRect` (the circle primitive across controls).
  private func drawSecureDots(
    count: Int,
    textX: Double,
    scrollOffsetX: Double,
    textViewport: Rect,
    frame: Rect,
    dotMetrics: (radius: Double, advance: Double),
    color: Color,
    into ops: inout [DrawOp]
  ) {
    guard count > 0 && textViewport.width > 0 else { return }
    let firstVisible = max(
      0,
      Int(((scrollOffsetX - dotMetrics.radius) / dotMetrics.advance).rounded(.down)))
    let lastVisibleExclusive = min(
      count,
      Int(
        ((scrollOffsetX + textViewport.width + dotMetrics.radius) / dotMetrics.advance)
          .rounded(.up)))
    guard firstVisible < lastVisibleExclusive else { return }

    let centerY = frame.y + frame.height * 0.5
    let diameter = dotMetrics.radius * 2
    for index in firstVisible..<lastVisibleExclusive {
      let centerX = textX + (Double(index) + 0.5) * dotMetrics.advance
      let dotRect = Rect(
        x: centerX - dotMetrics.radius,
        y: centerY - dotMetrics.radius,
        width: diameter,
        height: diameter)
      ops.append(.fillRoundedRect(dotRect, cornerRadius: dotMetrics.radius, color))
    }
  }

  @MainActor
  private func offsetX(
    for position: TextPosition,
    in text: String,
    isSecure: Bool,
    dotAdvance: Double,
    style: TextStyle,
    textMeasurer: any TextMeasurer
  ) -> Double {
    let clampedIndex = resolveClampedIndex(position, in: text)
    if isSecure {
      let graphemeCount = max(0, text.distance(from: text.startIndex, to: clampedIndex))
      return Double(graphemeCount) * dotAdvance
    }
    return measureWidth(String(text[..<clampedIndex]), style: style, textMeasurer: textMeasurer)
  }

  private func resolveClampedIndex(_ position: TextPosition, in text: String) -> String.Index {
    if position.utf8.value <= 0 {
      return text.startIndex
    }
    if position.utf8.value >= text.utf8.count {
      return text.endIndex
    }
    do {
      return try position.index(in: text)
    } catch {
      return position.utf8.value >= text.utf8.count ? text.endIndex : text.startIndex
    }
  }
}

/// An opaque sRGB color from its red, green and blue bytes, each `0...255`, as a measurement names them.
private func srgb(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Color {
  Color(red: Double(red) / 255.0, green: Double(green) / 255.0, blue: Double(blue) / 255.0)
}

/// A gradient stop of an opaque sRGB color, named by its bytes, at `location`.
private func srgbStop(
  _ red: UInt8, _ green: UInt8, _ blue: UInt8, at location: Double
) -> GradientStop {
  GradientStop(color: srgb(red, green, blue), location: location)
}
