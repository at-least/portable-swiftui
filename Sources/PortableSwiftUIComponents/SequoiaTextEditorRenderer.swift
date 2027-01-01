public import PortableSwiftUI

/// Pure-Swift rendering output for a multi-line text editor: its draw commands, its accessibility, the caret in frame
/// coordinates, the height of its lines and the viewport they are clipped to.
public struct RenderedTextEditor: Hashable, Sendable {
  public var drawOps: [DrawOp]
  public var accessibility: AccessibilityInfo
  /// The caret, in frame coordinates: on the line that holds `caret`, moved up by the scroll offset. It is drawn only
  /// when its line is in view; the rect is given whatever is in view.
  public var caretRect: Rect
  /// Every logical line stacked at the line height, from the first to the last: what scrolls behind the viewport.
  public var contentHeight: Double
  /// The frame inset by the text padding, in frame coordinates: the lines are clipped to it and scroll up inside it.
  public var viewportRect: Rect

  public init(
    drawOps: [DrawOp],
    accessibility: AccessibilityInfo,
    caretRect: Rect,
    contentHeight: Double,
    viewportRect: Rect
  ) {
    self.drawOps = drawOps
    self.accessibility = accessibility
    self.caretRect = caretRect
    self.contentHeight = contentHeight
    self.viewportRect = viewportRect
  }
}

/// One logical line of a text: its characters without the line break after them, and where it begins in the whole text.
struct EditorLine {
  let start: TextPosition
  let content: Substring

  /// The position after the last character, before the line break.
  var end: TextPosition { start.shifted(by: TextPosition(endOf: content)) }
}

/// Pure-Swift renderer for a macOS 15 Sequoia multi-line text editor, emitting `[DrawOp]` and `AccessibilityInfo` from
/// the text, its selection, its composition and a vertical scroll offset, without GPU or glyph dependencies.
///
/// The text is laid out as its logical lines, split at line breaks, each one line high and none wrapped: a line longer
/// than the viewport is clipped at its right edge. The lines scroll vertically behind the viewport by `scrollOffsetY`.
public struct SequoiaTextEditorRenderer: Sendable {
  public init() {}

  /// The space between the frame's edge and the viewport on every side.
  public static let textPadding: Double = 5
  /// The width of the caret.
  public static let caretWidth: Double = 1.5
  /// The height of the line drawn under a composition.
  public static let underlineHeight: Double = 1.5
  /// The width of the scrollbar thumb across the trailing padding of the frame, and its inset from the frame's edge.
  public static let scrollbarWidth: Double = 4
  public static let scrollbarInset: Double = 2
  /// The shortest thumb the scrollbar shows, so that it stays a holdable pill however long the text grows.
  public static let minimumThumbHeight: Double = 16

  /// The height of one line in `style`: the calibrated Sequoia line height, or what the measurer gives a line when that
  /// is taller, so that the glyphs of a line never reach into the next.
  @MainActor
  public static func lineHeight(for style: TextStyle, textMeasurer: any TextMeasurer) -> Double {
    max(
      sequoiaControlLineHeight(for: style.size),
      textMeasurer.measure("M", style: style, proposedWidth: nil).height)
  }

  /// The viewport of an editor drawn in `frame`: the frame inset by the text padding, never of negative size.
  public func viewportRect(in frame: Rect) -> Rect {
    let padding = Self.textPadding
    return Rect(
      x: frame.x + padding,
      y: frame.y + padding,
      width: max(0, frame.width - padding * 2),
      height: max(0, frame.height - padding * 2))
  }

  /// The logical lines of `text`: its characters split at each line break, each with the position of its first character
  /// in `text`. An empty text has one empty line.
  static func lines(of text: String) -> [EditorLine] {
    let newline = TextPosition(endOf: "\n")
    var lines: [EditorLine] = []
    var start = TextPosition.start
    for content in text.split(separator: "\n", omittingEmptySubsequences: false) {
      lines.append(EditorLine(start: start, content: content))
      start = start.shifted(by: TextPosition(endOf: content)).shifted(by: newline)
    }
    return lines
  }

  /// The line that holds `position`: the last one that begins at or before it.
  static func lineIndex(of position: TextPosition, in lines: [EditorLine]) -> Int {
    lines.lastIndex { $0.start <= position } ?? 0
  }

  /// `offset` from 0 to the most that content of `contentHeight` can scroll behind `viewport`.
  static func clampedScrollOffset(_ offset: Double, contentHeight: Double, viewport: Rect) -> Double
  {
    min(max(0, offset), max(0, contentHeight - viewport.height))
  }

  @MainActor
  public func render(
    text: String,
    placeholder: String,
    selection: TextRange,
    preedit: TextRange?,
    caret: TextPosition,
    scrollOffsetY: Double,
    size: ControlSize = .regular,
    state: ControlState = .normal,
    frame: Rect,
    theme: SequoiaTheme = .light,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextEditor {
    let metrics = theme.metrics(for: size)
    let cornerRadius = theme.radii.control(for: size)
    let viewport = viewportRect(in: frame)
    let lines = Self.lines(of: text)
    let showsPlaceholder = text.isEmpty
    let style = TextStyle(
      families: theme.typography.families,
      size: metrics.fontSize,
      weight: .regular,
      color: resolveTextColor(showPlaceholder: showsPlaceholder, state: state, theme: theme))
    let lineHeight = Self.lineHeight(for: style, textMeasurer: textMeasurer)
    let contentHeight = Double(lines.count) * lineHeight
    let scroll = Self.clampedScrollOffset(
      scrollOffsetY, contentHeight: contentHeight, viewport: viewport)
    let textX = viewport.x
    let layout = LineLayout(
      textX: textX, viewport: viewport, lineHeight: lineHeight, scroll: scroll)

    var ops: [DrawOp] = []
    drawContainer(cornerRadius: cornerRadius, state: state, frame: frame, theme: theme, into: &ops)

    ops.append(.save)
    ops.append(.clip(viewport))

    if !showsPlaceholder, !selection.isEmpty {
      drawSelection(
        selection, text: text, lines: lines, layout: layout, state: state, style: style,
        theme: theme,
        textMeasurer: textMeasurer, into: &ops)
    }

    if !showsPlaceholder, let preedit, !preedit.isEmpty {
      drawPreedit(
        preedit, text: text, lines: lines, layout: layout, state: state, style: style, theme: theme,
        textMeasurer: textMeasurer, into: &ops)
    }

    if showsPlaceholder {
      if !placeholder.isEmpty, viewport.width > 0 {
        ops.append(
          .text(placeholder, style, at: Point(x: textX, y: layout.top(0)), width: viewport.width))
      }
    } else {
      drawLines(lines, layout: layout, style: style, textMeasurer: textMeasurer, into: &ops)
    }

    let caretIndex = Self.lineIndex(of: caret, in: lines)
    let caretRect = Rect(
      x: textX
        + xOffset(
          of: caret, in: lines[caretIndex], text: text, style: style, textMeasurer: textMeasurer),
      y: layout.top(caretIndex),
      width: Self.caretWidth,
      height: lineHeight)
    if state.isFocused && state.appearsActive && !state.isDisabled && layout.isVisible(caretIndex) {
      ops.append(.fillRect(caretRect, theme.colors.accent))
    }

    ops.append(.restore)

    if let thumb = scrollbarThumb(
      frame: frame, contentHeight: contentHeight, scroll: scroll, viewport: viewport)
    {
      ops.append(
        .fillRoundedRect(thumb, cornerRadius: Self.scrollbarWidth * 0.5, theme.colors.labelTertiary)
      )
    }

    let accessibility = AccessibilityInfo(
      role: .textField,
      label: placeholder,
      value: text,
      bounds: frame,
      actions: state.isDisabled ? [] : [.focus, .setValue])

    return RenderedTextEditor(
      drawOps: ops,
      accessibility: accessibility,
      caretRect: caretRect,
      contentHeight: contentHeight,
      viewportRect: viewport)
  }

  /// Resolves the grapheme-cluster caret stop nearest to `point`, in frame coordinates: the line under its y, the
  /// character boundary under its x on that line. A point above or below the viewport lands on the first or the last
  /// line; a point past the end of a line lands before its line break.
  @MainActor
  public func position(
    forPointer point: Point,
    in text: String,
    viewport: Rect,
    scrollOffsetY: Double,
    style: TextStyle,
    textMeasurer: any TextMeasurer
  ) -> TextPosition {
    guard !text.isEmpty else { return .start }
    let lines = Self.lines(of: text)
    let lineHeight = Self.lineHeight(for: style, textMeasurer: textMeasurer)
    let contentHeight = Double(lines.count) * lineHeight
    let scroll = Self.clampedScrollOffset(
      scrollOffsetY, contentHeight: contentHeight, viewport: viewport)
    let row = (point.y - viewport.y + scroll) / lineHeight
    let line = lines[Int(min(max(0, row), Double(lines.count - 1)))]
    guard !line.content.isEmpty else { return line.start }

    let localX = point.x - viewport.x
    if localX <= 0 {
      return line.start
    }

    var previousIndex = line.content.startIndex
    var previousWidth = 0.0
    var index = line.content.startIndex
    while index < line.content.endIndex {
      let nextIndex = line.content.index(after: index)
      let nextWidth = measureWidth(
        line.content[..<nextIndex], style: style, textMeasurer: textMeasurer)
      if localX < (previousWidth + nextWidth) * 0.5 {
        return TextPosition(previousIndex, in: text)
      }
      previousIndex = nextIndex
      previousWidth = nextWidth
      index = nextIndex
    }

    return TextPosition(line.content.endIndex, in: text)
  }

  /// The scroll offset that keeps the line holding `caret` inside `viewport`, nearest to `current`: `current` itself
  /// when the line is in view, the line's top when it lies above, its bottom less the viewport's height when it lies
  /// below; in every case from 0 to the most the content can scroll.
  @MainActor
  public func scrollOffsetY(
    keepingCaretVisible caret: TextPosition,
    in text: String,
    current: Double,
    viewport: Rect,
    style: TextStyle,
    textMeasurer: any TextMeasurer
  ) -> Double {
    let lines = Self.lines(of: text)
    let lineHeight = Self.lineHeight(for: style, textMeasurer: textMeasurer)
    let contentHeight = Double(lines.count) * lineHeight
    let clamped = Self.clampedScrollOffset(
      current, contentHeight: contentHeight, viewport: viewport)
    let top = Double(Self.lineIndex(of: caret, in: lines)) * lineHeight
    let bottom = top + lineHeight
    if top < clamped {
      return Self.clampedScrollOffset(top, contentHeight: contentHeight, viewport: viewport)
    }
    if bottom > clamped + viewport.height {
      return Self.clampedScrollOffset(
        bottom - viewport.height, contentHeight: contentHeight, viewport: viewport)
    }
    return clamped
  }

  // MARK: - Private Drawing

  /// Where the lines of one rendering stand: the x they begin at, the viewport they are clipped to, their height and how
  /// far they are scrolled up behind it.
  private struct LineLayout {
    let textX: Double
    let viewport: Rect
    let lineHeight: Double
    let scroll: Double

    /// The top of line `index`, in frame coordinates.
    func top(_ index: Int) -> Double { viewport.y + Double(index) * lineHeight - scroll }

    /// Whether any part of line `index` shows inside the viewport.
    func isVisible(_ index: Int) -> Bool {
      let top = top(index)
      return top + lineHeight > viewport.y && top < viewport.maxY
    }
  }

  private func drawContainer(
    cornerRadius: Double,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) {
    let fill =
      state.isDisabled ? theme.colors.controlFillDisabled : theme.colors.controlBackground
    let border =
      state.isDisabled ? theme.colors.controlBorderDisabled : theme.colors.controlBorder
    ops.append(.fillSquircle(frame, cornerRadius: cornerRadius, fill))
    ops.append(.strokeSquircle(frame, cornerRadius: cornerRadius, lineWidth: 1, border))

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      ops.append(
        .strokeSquircle(
          Rect(
            x: frame.x - outset,
            y: frame.y - outset,
            width: frame.width + outset * 2,
            height: frame.height + outset * 2),
          cornerRadius: cornerRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }
  }

  /// One highlight per line the selection touches, from where the selection begins on that line to where it ends there.
  /// A line whose line break is selected is highlighted one space past its last character, as a line break has no
  /// glyphs of its own.
  @MainActor
  private func drawSelection(
    _ selection: TextRange,
    text: String,
    lines: [EditorLine],
    layout: LineLayout,
    state: ControlState,
    style: TextStyle,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer,
    into ops: inout [DrawOp]
  ) {
    let color: Color =
      state.isFocused && state.appearsActive && !state.isDisabled
      ? scaleAlpha(theme.colors.accent, by: theme.colorScheme == .dark ? 0.42 : 0.25)
      : theme.colors.trackInactive
    let lineBreakWidth = measureWidth(" ", style: style, textMeasurer: textMeasurer)

    for (index, line) in lines.enumerated() where layout.isVisible(index) {
      guard selection.start <= line.end, selection.end >= line.start else { continue }
      let startX = xOffset(
        of: selection.start, in: line, text: text, style: style, textMeasurer: textMeasurer)
      let endX = xOffset(
        of: selection.end, in: line, text: text, style: style, textMeasurer: textMeasurer)
      let width = endX - startX + (selection.end > line.end ? lineBreakWidth : 0)
      if width > 0 {
        ops.append(
          .fillRect(
            Rect(
              x: layout.textX + startX, y: layout.top(index), width: width,
              height: layout.lineHeight),
            color))
      }
    }
  }

  /// One underline per line the composition spans, under its characters on that line.
  @MainActor
  private func drawPreedit(
    _ preedit: TextRange,
    text: String,
    lines: [EditorLine],
    layout: LineLayout,
    state: ControlState,
    style: TextStyle,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer,
    into ops: inout [DrawOp]
  ) {
    let color = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
    for (index, line) in lines.enumerated() where layout.isVisible(index) {
      guard preedit.start <= line.end, preedit.end >= line.start else { continue }
      let startX = xOffset(
        of: preedit.start, in: line, text: text, style: style, textMeasurer: textMeasurer)
      let endX = xOffset(
        of: preedit.end, in: line, text: text, style: style, textMeasurer: textMeasurer)
      let width = endX - startX
      if width > 0 {
        ops.append(
          .fillRect(
            Rect(
              x: layout.textX + startX,
              y: layout.top(index) + layout.lineHeight - Self.underlineHeight,
              width: width,
              height: Self.underlineHeight),
            color))
      }
    }
  }

  /// The lines that show inside the viewport, each as one text command wide enough not to wrap.
  @MainActor
  private func drawLines(
    _ lines: [EditorLine],
    layout: LineLayout,
    style: TextStyle,
    textMeasurer: any TextMeasurer,
    into ops: inout [DrawOp]
  ) {
    for (index, line) in lines.enumerated() {
      guard layout.isVisible(index), !line.content.isEmpty else { continue }
      let lineWidth = measureWidth(line.content, style: style, textMeasurer: textMeasurer)
      ops.append(
        .text(
          String(line.content), style, at: Point(x: layout.textX, y: layout.top(index)),
          width: max(layout.viewport.width, lineWidth + 1)))
    }
  }

  private func scrollbarThumb(
    frame: Rect,
    contentHeight: Double,
    scroll: Double,
    viewport: Rect
  ) -> Rect? {
    guard contentHeight > viewport.height, viewport.height > 0, viewport.width > 0 else {
      return nil
    }
    let trackHeight = viewport.height
    let thumbHeight = min(
      trackHeight,
      max(Self.minimumThumbHeight, (trackHeight * viewport.height / contentHeight).rounded(.down)))
    let travel = trackHeight - thumbHeight
    let progress = min(max(0, scroll / (contentHeight - viewport.height)), 1)
    return Rect(
      x: frame.maxX - Self.scrollbarInset - Self.scrollbarWidth,
      y: viewport.y + travel * progress,
      width: Self.scrollbarWidth,
      height: thumbHeight)
  }

  private func resolveTextColor(showPlaceholder: Bool, state: ControlState, theme: SequoiaTheme)
    -> Color
  {
    if state.isDisabled {
      return theme.colors.labelDisabled
    }
    return showPlaceholder ? theme.colors.labelSecondary : theme.colors.labelPrimary
  }

  /// The width of the characters of `line` before `position`, which is clamped to the line: nothing when it stands at
  /// the line's start or before it.
  @MainActor
  private func xOffset(
    of position: TextPosition,
    in line: EditorLine,
    text: String,
    style: TextStyle,
    textMeasurer: any TextMeasurer
  ) -> Double {
    guard position > line.start else { return 0 }
    let clamped = min(position, line.end)
    guard let index = try? clamped.index(in: text) else {
      fatalError(
        "SequoiaTextEditorRenderer: UTF-8 byte \(clamped.utf8.value) is not a place between two Unicode scalars of the text"
      )
    }
    return measureWidth(line.content[..<index], style: style, textMeasurer: textMeasurer)
  }

  @MainActor
  private func measureWidth(
    _ string: some StringProtocol, style: TextStyle, textMeasurer: any TextMeasurer
  )
    -> Double
  {
    guard !string.isEmpty else { return 0 }
    return max(0, textMeasurer.measure(String(string), style: style, proposedWidth: nil).width)
  }
}
