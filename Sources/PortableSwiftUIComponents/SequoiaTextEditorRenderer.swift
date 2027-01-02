public import PortableSwiftUI

/// Pure-Swift rendering output for a multi-line text editor: its draw commands, its accessibility, the caret in frame
/// coordinates, the height of its lines and the viewport they are clipped to.
public struct RenderedTextEditor: Hashable, Sendable {
  public var drawOps: [DrawOp]
  public var accessibility: AccessibilityInfo
  /// The caret, in frame coordinates: on the line that holds `caret`, moved up and aside by the scroll offsets. It is
  /// drawn only when its line is in view; the rect is given whatever is in view.
  public var caretRect: Rect
  /// Every logical line stacked at the line height, from the first to the last: what scrolls behind the viewport.
  public var contentHeight: Double
  /// The frame inset by the text padding, in frame coordinates: the lines scroll up inside it, clipped to it, or, where
  /// there is a gutter of line numbers, to what the gutter leaves of it.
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
/// The text is laid out as its logical lines, split at line breaks, each one line high and none wrapped. The lines
/// scroll vertically behind the viewport by `scrollOffsetY` and horizontally by `scrollOffsetX`, and only the lines in
/// view are highlighted, measured and drawn. A gutter of line numbers, where asked for, stands at the viewport's leading
/// side and does not scroll horizontally. The selection, the composition and the caret are places in the text: one of
/// another text ends the program, naming it.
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
  /// The space on each side of the line numbers within their gutter, and from the gutter to the text.
  public static let gutterPadding: Double = 4
  public static let gutterTextGap: Double = 5
  /// The fewest digits the gutter is wide enough for.
  public static let minimumGutterDigits = 2
  /// The room kept between the caret and either side of the text area as the caret moves by a key or an edit.
  public static let horizontalCaretMargin: Double = 12

  /// The height of one line in `style`: what the measurer gives a line of an M, and at least the font size, so that
  /// the glyphs of a line never reach into the next.
  @MainActor
  public static func lineHeight(for style: TextStyle, textMeasurer: any TextMeasurer) -> Double {
    max(style.size, textMeasurer.measure("M", style: style, proposedWidth: nil).height)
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
    textMeasurer: any TextMeasurer,
    scrollOffsetX: Double = 0,
    highlighter: TextSyntaxHighlighter? = nil,
    showsLineNumbers: Bool = false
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
    let gutterWidth =
      showsLineNumbers
      ? gutterWidth(lineCount: lines.count, style: style, textMeasurer: textMeasurer) : 0
    let textViewport = Self.textViewport(viewport, gutterWidth: gutterWidth)
    let shown = ShownLines(
      lines: lines, style: style,
      highlighter: showsPlaceholder || state.isDisabled ? nil : highlighter,
      textMeasurer: textMeasurer)
    let visible = Self.visibleLines(
      count: lines.count, lineHeight: lineHeight, scroll: scroll, viewport: viewport)
    let scrollX = clampedScrollOffsetX(
      scrollOffsetX, shown: shown, indices: visible, viewport: textViewport)
    let textX = textViewport.x - scrollX
    let layout = LineLayout(
      textX: textX, viewport: textViewport, lineHeight: lineHeight, scroll: scroll, visible: visible
    )

    var ops: [DrawOp] = []
    drawContainer(cornerRadius: cornerRadius, state: state, frame: frame, theme: theme, into: &ops)

    ops.append(.save)
    ops.append(.clip(viewport))

    if showsLineNumbers {
      drawGutter(
        width: gutterWidth, viewport: viewport, layout: layout, state: state, style: style,
        theme: theme, textMeasurer: textMeasurer, into: &ops)
      // The text is clipped to its own area, so that a line scrolled sideways does not run over the numbers.
      ops.append(.restore)
      ops.append(.save)
      ops.append(.clip(textViewport))
    }

    if !showsPlaceholder, !selection.isEmpty {
      drawSelection(
        selection, text: text, shown: shown, layout: layout, state: state, theme: theme,
        into: &ops)
    }

    if !showsPlaceholder, let preedit, !preedit.isEmpty {
      drawPreedit(
        preedit, text: text, shown: shown, layout: layout, state: state, theme: theme, into: &ops)
    }

    if showsPlaceholder {
      if !placeholder.isEmpty, textViewport.width > 0 {
        ops.append(
          .text(
            placeholder, style, at: Point(x: textX, y: layout.top(0)), width: textViewport.width))
      }
    } else {
      drawLines(shown: shown, layout: layout, into: &ops)
    }

    let caretIndex = Self.lineIndex(of: caret, in: lines)
    let caretRect = Rect(
      x: textX + xOffset(of: caret, on: caretIndex, text: text, shown: shown),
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
  /// line; a point past the end of a line lands before its line break, and one on the gutter at its line's start.
  /// `viewport` is the frame inset by the text padding, the gutter included where `showsLineNumbers` asks for one, and
  /// the other arguments are those the text was drawn with.
  @MainActor
  public func position(
    forPointer point: Point,
    in text: String,
    viewport: Rect,
    scrollOffsetY: Double,
    style: TextStyle,
    textMeasurer: any TextMeasurer,
    scrollOffsetX: Double = 0,
    highlighter: TextSyntaxHighlighter? = nil,
    showsLineNumbers: Bool = false
  ) -> TextPosition {
    guard !text.isEmpty else { return .start }
    let lines = Self.lines(of: text)
    let lineHeight = Self.lineHeight(for: style, textMeasurer: textMeasurer)
    let contentHeight = Double(lines.count) * lineHeight
    let scroll = Self.clampedScrollOffset(
      scrollOffsetY, contentHeight: contentHeight, viewport: viewport)
    let row = (point.y - viewport.y + scroll) / lineHeight
    let lineIndex = Int(min(max(0, row), Double(lines.count - 1)))
    let line = lines[lineIndex]
    guard !line.content.isEmpty else { return line.start }

    let textViewport = Self.textViewport(
      viewport,
      gutterWidth: showsLineNumbers
        ? gutterWidth(lineCount: lines.count, style: style, textMeasurer: textMeasurer) : 0)
    // What a sideways scroll has put under the gutter is hidden, and a press on a number is no press on it.
    if showsLineNumbers && point.x < textViewport.x { return line.start }
    let shown = ShownLines(
      lines: lines, style: style, highlighter: highlighter, textMeasurer: textMeasurer)
    let scrollX = clampedScrollOffsetX(
      scrollOffsetX, shown: shown,
      indices: Self.visibleLines(
        count: lines.count, lineHeight: lineHeight, scroll: scroll, viewport: viewport),
      viewport: textViewport)
    let localX = point.x - textViewport.x + scrollX
    if localX <= 0 {
      return line.start
    }

    let styled = shown.line(lineIndex)
    // The caret stop is the boundary between two characters that lies nearest to the press, the later one of two as
    // far from it: the first boundary where the press is left of the middle between its width and the next one's. The
    // width of a prefix of a line never shrinks as the prefix grows, so the boundaries are searched by halving: a
    // press on a long line measures some log₂n of its prefixes, not one per character. The byte offsets of the
    // boundaries are collected first, as a string is walked to its n-th character.
    var boundaries: [Int] = [0]
    var byte = 0
    for character in line.content {
      byte += character.utf8.count
      boundaries.append(byte)
    }
    let last = boundaries.count - 1
    var low = 0
    var high = last
    while low < high {
      let middle = (low + high) / 2
      if localX < (styled.x(ofUTF8: boundaries[middle]) + styled.x(ofUTF8: boundaries[middle + 1]))
        * 0.5
      {
        high = middle
      } else {
        low = middle + 1
      }
    }
    guard low < last else { return TextPosition(line.content.endIndex, in: text) }
    return TextPosition(
      line.content.utf8.index(line.content.startIndex, offsetBy: boundaries[low]), in: text)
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

  /// The horizontal scroll offset that keeps `caret` inside the text area of `viewport`, nearest to `current`: `current`
  /// itself while the caret is `margin` or more from both sides, else the offset that puts it `margin` from the side it
  /// passed. It is from 0 to where the end of the widest of the lines in view and the caret's line, with the caret after
  /// it, meets the trailing side, so it is 0 once those all fit. `scrollOffsetY` says which lines are in view.
  @MainActor
  public func scrollOffsetX(
    keepingCaretVisible caret: TextPosition,
    in text: String,
    current: Double,
    scrollOffsetY: Double,
    viewport: Rect,
    style: TextStyle,
    textMeasurer: any TextMeasurer,
    highlighter: TextSyntaxHighlighter? = nil,
    showsLineNumbers: Bool = false,
    margin: Double = SequoiaTextEditorRenderer.horizontalCaretMargin
  ) -> Double {
    let lines = Self.lines(of: text)
    let lineHeight = Self.lineHeight(for: style, textMeasurer: textMeasurer)
    let scroll = Self.clampedScrollOffset(
      scrollOffsetY, contentHeight: Double(lines.count) * lineHeight, viewport: viewport)
    let textViewport = Self.textViewport(
      viewport,
      gutterWidth: showsLineNumbers
        ? gutterWidth(lineCount: lines.count, style: style, textMeasurer: textMeasurer) : 0)
    let shown = ShownLines(
      lines: lines, style: style, highlighter: highlighter, textMeasurer: textMeasurer)
    let caretIndex = Self.lineIndex(of: caret, in: lines)
    let caretX = xOffset(of: caret, on: caretIndex, text: text, shown: shown)
    var indices = Array(
      Self.visibleLines(
        count: lines.count, lineHeight: lineHeight, scroll: scroll, viewport: viewport))
    indices.append(caretIndex)
    let most = mostScrollOffsetX(shown: shown, indices: indices, viewport: textViewport)
    let kept = min(max(0, margin), max(0, (textViewport.width - Self.caretWidth) * 0.5))
    var offset = min(max(0, current), most)
    if caretX - kept < offset {
      offset = max(0, caretX - kept)
    } else if caretX + Self.caretWidth + kept > offset + textViewport.width {
      offset = min(most, caretX + Self.caretWidth + kept - textViewport.width)
    }
    return offset
  }

  // MARK: - Private Layout

  /// The part of `viewport` that the text is drawn in: what a gutter of `gutterWidth` leaves of it.
  private static func textViewport(_ viewport: Rect, gutterWidth: Double) -> Rect {
    guard gutterWidth > 0 else { return viewport }
    let taken = min(viewport.width, gutterWidth + gutterTextGap)
    return Rect(
      x: viewport.x + taken, y: viewport.y, width: viewport.width - taken, height: viewport.height)
  }

  /// The indices of the lines any part of which shows inside `viewport`.
  private static func visibleLines(
    count: Int, lineHeight: Double, scroll: Double, viewport: Rect
  ) -> Range<Int> {
    guard lineHeight > 0 else { return 0..<0 }
    // Bounded before it is made an `Int`, as a frame may be of any height.
    func index(_ row: Double) -> Int { Int(min(Double(count), max(0, row))) }
    let first = index((scroll / lineHeight).rounded(.down))
    return first..<max(first, index(((scroll + viewport.height) / lineHeight).rounded(.up)))
  }

  /// The width of the gutter of a text of `lineCount` lines: its widest number, as wide as its digits all being 0, and
  /// the padding on both sides.
  @MainActor
  private func gutterWidth(lineCount: Int, style: TextStyle, textMeasurer: any TextMeasurer)
    -> Double
  {
    let digits = max(Self.minimumGutterDigits, String(lineCount).count)
    return measureWidth(
      String(repeating: "0", count: digits), style: numberStyle(style), textMeasurer: textMeasurer)
      + Self.gutterPadding * 2
  }

  private func numberStyle(_ style: TextStyle) -> TextStyle {
    var numbers = style
    numbers.monospacedDigit = true
    return numbers
  }

  /// The most the lines of `indices` scroll sideways: until the widest of them, with the caret after it, ends at the
  /// trailing side of `viewport`.
  @MainActor
  private func mostScrollOffsetX(
    shown: ShownLines, indices: some Sequence<Int>, viewport: Rect
  ) -> Double {
    var widest = 0.0
    for index in indices {
      widest = max(widest, shown.line(index).width)
    }
    return max(0, widest + Self.caretWidth - viewport.width)
  }

  /// `offset` from 0 to the most the lines of `indices` scroll sideways. No line is measured for an offset of 0.
  @MainActor
  private func clampedScrollOffsetX(
    _ offset: Double, shown: ShownLines, indices: Range<Int>, viewport: Rect
  ) -> Double {
    guard offset > 0 else { return 0 }
    return min(offset, mostScrollOffsetX(shown: shown, indices: indices, viewport: viewport))
  }

  // MARK: - Private Drawing

  /// Where the lines of one rendering stand: the x they begin at, the viewport they are clipped to, their height and how
  /// far they are scrolled up behind it.
  private struct LineLayout {
    let textX: Double
    let viewport: Rect
    let lineHeight: Double
    let scroll: Double
    /// The lines any part of which shows inside the viewport.
    let visible: Range<Int>

    /// The top of line `index`, in frame coordinates.
    func top(_ index: Int) -> Double { viewport.y + Double(index) * lineHeight - scroll }

    /// Whether any part of line `index` shows inside the viewport.
    func isVisible(_ index: Int) -> Bool { visible.contains(index) }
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

  /// The numbers of the lines in view, right-aligned, and the hairline at the gutter's trailing edge.
  @MainActor
  private func drawGutter(
    width: Double,
    viewport: Rect,
    layout: LineLayout,
    state: ControlState,
    style: TextStyle,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer,
    into ops: inout [DrawOp]
  ) {
    var numbers = numberStyle(style)
    numbers.color = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelTertiary
    let trailing = viewport.x + width - Self.gutterPadding
    for index in layout.visible {
      let label = String(index + 1)
      let labelWidth = measureWidth(label, style: numbers, textMeasurer: textMeasurer)
      ops.append(
        .text(
          label, numbers, at: Point(x: trailing - labelWidth, y: layout.top(index)),
          width: labelWidth + 1))
    }
    ops.append(
      .fillRect(
        Rect(
          x: viewport.x + width - sequoiaHairlineWidth, y: viewport.y,
          width: sequoiaHairlineWidth, height: viewport.height),
        theme.colors.separator))
  }

  /// One highlight per line the selection touches, from where the selection begins on that line to where it ends there.
  /// A line whose line break is selected is highlighted one space past its last character, as a line break has no
  /// glyphs of its own.
  @MainActor
  private func drawSelection(
    _ selection: TextRange,
    text: String,
    shown: ShownLines,
    layout: LineLayout,
    state: ControlState,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) {
    let color: Color =
      state.isFocused && state.appearsActive && !state.isDisabled
      ? scaleAlpha(theme.colors.accent, by: theme.colorScheme == .dark ? 0.42 : 0.25)
      : theme.colors.trackInactive
    let lineBreakWidth = shown.lineBreakWidth

    for index in layout.visible {
      let line = shown.lines[index]
      guard selection.start <= line.end, selection.end >= line.start else { continue }
      let startX = xOffset(of: selection.start, on: index, text: text, shown: shown)
      let endX = xOffset(of: selection.end, on: index, text: text, shown: shown)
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
    shown: ShownLines,
    layout: LineLayout,
    state: ControlState,
    theme: SequoiaTheme,
    into ops: inout [DrawOp]
  ) {
    let color = state.isDisabled ? theme.colors.labelDisabled : theme.colors.labelPrimary
    for index in layout.visible {
      let line = shown.lines[index]
      guard preedit.start <= line.end, preedit.end >= line.start else { continue }
      let startX = xOffset(of: preedit.start, on: index, text: text, shown: shown)
      let endX = xOffset(of: preedit.end, on: index, text: text, shown: shown)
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

  /// The lines that show inside the viewport, each run of one that shows in it as a text command wide enough not to
  /// wrap. A line of one run is drawn whole.
  @MainActor
  private func drawLines(shown: ShownLines, layout: LineLayout, into ops: inout [DrawOp]) {
    for index in layout.visible {
      let line = shown.line(index)
      let scrollX = layout.viewport.x - layout.textX
      // The runs left of the viewport are passed by halving, so that a long line is not measured up to each of them.
      var first = 0
      var past = line.runs.count > 1 ? line.runs.count : 0
      while first < past {
        let middle = (first + past) / 2
        if line.x(ofUTF8: line.runs[middle].range.upperBound) <= scrollX {
          first = middle + 1
        } else {
          past = middle
        }
      }
      for run in line.runs[first...] {
        let x = line.x(ofUTF8: run.range.lowerBound)
        if line.runs.count > 1 && x >= scrollX + layout.viewport.width { break }
        var style = line.style(weight: run.weight)
        style.color = run.color ?? style.color
        let width = line.width(of: run)
        ops.append(
          .text(
            line.string(run.range), style,
            at: Point(x: layout.textX + x, y: layout.top(index)),
            width: line.runs.count == 1 ? max(layout.viewport.width, width + 1) : width + 1))
      }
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

  /// The width of the characters of line `index` before `position`, which is clamped to the line: nothing when it stands
  /// at the line's start or before it. `position` has to be a place in `text`, as the caret, the selection and the
  /// composition of an editor are places in its text; one of another text ends the program, naming it.
  @MainActor
  private func xOffset(
    of position: TextPosition,
    on index: Int,
    text: String,
    shown: ShownLines
  ) -> Double {
    let line = shown.lines[index]
    guard position > line.start else { return 0 }
    let clamped = min(position, line.end)
    let stringIndex: String.Index
    do {
      stringIndex = try clamped.index(in: text)
    } catch {
      fatalError(
        "SequoiaTextEditorRenderer: the caret, the selection or the composition stands at UTF-8 byte "
          + "\(clamped.utf8.value) of the text, which is not a place in it: \(error). Pass the positions of the text "
          + "that is drawn, as TextPosition(_:in:) makes them of it.")
    }
    return shown.line(index).x(
      ofUTF8: line.content.utf8.distance(from: line.content.startIndex, to: stringIndex))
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

/// The lines of one rendering or pointer press, each highlighted and measured once, when first asked for.
@MainActor
private final class ShownLines {
  let lines: [EditorLine]
  let style: TextStyle
  private let highlighter: TextSyntaxHighlighter?
  private let textMeasurer: any TextMeasurer
  private var styled: [Int: StyledLine] = [:]

  init(
    lines: [EditorLine], style: TextStyle, highlighter: TextSyntaxHighlighter?,
    textMeasurer: any TextMeasurer
  ) {
    self.lines = lines
    self.style = style
    self.highlighter = highlighter
    self.textMeasurer = textMeasurer
  }

  /// The width of the highlight past a line whose line break is selected: a space's.
  var lineBreakWidth: Double {
    advanceWidth(
      " ", style: style, countingTrailingSpace: highlighter != nil, textMeasurer: textMeasurer)
  }

  func line(_ index: Int) -> StyledLine {
    if let line = styled[index] { return line }
    let content = lines[index].content
    let spans = highlighter.map { content.isEmpty ? [] : $0(String(content)) } ?? []
    let line = StyledLine(
      content: content, runs: styledRuns(of: content, spans: spans), style: style,
      countsTrailingSpace: highlighter != nil, textMeasurer: textMeasurer)
    styled[index] = line
    return line
  }
}

/// One line cut into its styled runs, and where each byte of it stands.
///
/// Characters of one weight are measured together, whatever their colors: a width is that of a prefix of such a stretch,
/// so the rounding of a measured width adds up only where the weight changes.
@MainActor
private struct StyledLine {
  private struct Stretch {
    var start: Int
    var weight: FontWeight?
    var x: Double
  }

  let content: Substring
  let runs: [StyledRun]
  private let baseStyle: TextStyle
  private let countsTrailingSpace: Bool
  private let textMeasurer: any TextMeasurer
  private var stretches: [Stretch] = []
  /// The width of the whole line.
  private(set) var width = 0.0

  init(
    content: Substring, runs: [StyledRun], style: TextStyle, countsTrailingSpace: Bool,
    textMeasurer: any TextMeasurer
  ) {
    self.content = content
    self.runs = runs
    self.baseStyle = style
    self.countsTrailingSpace = countsTrailingSpace
    self.textMeasurer = textMeasurer
    for run in runs {
      let weight = run.weight ?? style.weight
      if let last = stretches.last, (last.weight ?? style.weight) == weight { continue }
      let x = stretches.last.map { $0.x + measure($0.start..<run.range.lowerBound, $0.weight) }
      stretches.append(Stretch(start: run.range.lowerBound, weight: run.weight, x: x ?? 0))
    }
    if let last = stretches.last {
      width = last.x + measure(last.start..<content.utf8.count, last.weight)
    }
  }

  func style(weight: FontWeight?) -> TextStyle {
    var style = baseStyle
    style.weight = weight ?? style.weight
    return style
  }

  /// The characters of the byte offsets `range`, each end of which stands between two Unicode scalars.
  func string(_ range: Range<Int>) -> String {
    let utf8 = content.utf8
    let from = utf8.index(utf8.startIndex, offsetBy: range.lowerBound)
    let to = utf8.index(from, offsetBy: range.count)
    return String(content[from..<to])
  }

  /// The width of the characters before byte `offset` of the line.
  func x(ofUTF8 offset: Int) -> Double {
    guard let stretch = stretches.last(where: { $0.start < offset }) else { return 0 }
    return stretch.x + measure(stretch.start..<offset, stretch.weight)
  }

  func width(of run: StyledRun) -> Double { measure(run.range, run.weight) }

  private func measure(_ range: Range<Int>, _ weight: FontWeight?) -> Double {
    advanceWidth(
      string(range), style: style(weight: weight), countingTrailingSpace: countsTrailingSpace,
      textMeasurer: textMeasurer)
  }
}

/// The width of `string` in `style`. A measurer may leave the spaces at a string's end out of its width, as Impeller's
/// does, which would put a run that follows a space on top of it: `countingTrailingSpace` measures such a string with a
/// digit after it and takes the digit's width back off. A highlighted editor counts them; a plain one measures as it
/// always has.
@MainActor
private func advanceWidth(
  _ string: String, style: TextStyle, countingTrailingSpace: Bool, textMeasurer: any TextMeasurer
) -> Double {
  func width(_ measured: String) -> Double {
    max(0, textMeasurer.measure(measured, style: style, proposedWidth: nil).width)
  }
  guard !string.isEmpty else { return 0 }
  guard countingTrailingSpace, string.last?.isWhitespace == true else { return width(string) }
  return max(0, width(string + "0") - width("0"))
}
