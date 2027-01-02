import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

// Under `FixedWidthTextMeasurer` a 13 pt character is 7.8 pt wide and a line 17 pt high. A 200x60 pt frame at (10, 20)
// has its viewport at (15, 25), 190x50 pt, which shows three lines.
private let charWidth = 13.0 * 0.6
private let lineHeight = 17.0
private let frame = Rect(x: 10, y: 20, width: 200, height: 60)
private let viewport = Rect(x: 15, y: 25, width: 190, height: 50)
private let theme = SequoiaTheme.light
private let focused = ControlState(isFocused: true, appearsActive: true)
private let style = TextStyle(families: theme.typography.families, size: 13, color: .black)
private let red = Color(red: 1, green: 0, blue: 0)
private let blue = Color(red: 0, green: 0, blue: 1)

private struct TextRun: Equatable {
  var string: String
  var x: Double
  var y: Double
  var color: Color
  var weight: FontWeight
}

private func textRuns(in ops: [DrawOp]) -> [TextRun] {
  ops.compactMap { op in
    guard case .text(let string, let style, let point, _) = op else { return nil }
    return TextRun(string: string, x: point.x, y: point.y, color: style.color, weight: style.weight)
  }
}

private func fillRects(in ops: [DrawOp], color: Color) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, let fill) = op, fill == color else { return nil }
    return rect
  }
}

private func position(_ utf8: Int, in text: String) throws -> TextPosition {
  try TextPosition(UTF8Offset(utf8), in: text)
}

@MainActor
private func render(
  _ text: String, highlighter: TextSyntaxHighlighter? = nil, showsLineNumbers: Bool = false,
  caret: TextPosition = .start, selection: TextRange? = nil, preedit: TextRange? = nil,
  scrollOffsetY: Double = 0, scrollOffsetX: Double = 0, state: ControlState = focused,
  in rect: Rect = frame, measurer: any TextMeasurer = FixedWidthTextMeasurer()
) -> RenderedTextEditor {
  SequoiaTextEditorRenderer().render(
    text: text, placeholder: "", selection: selection ?? TextRange(caret, caret), preedit: preedit,
    caret: caret, scrollOffsetY: scrollOffsetY, state: state, frame: rect, theme: theme,
    textMeasurer: measurer, scrollOffsetX: scrollOffsetX, highlighter: highlighter,
    showsLineNumbers: showsLineNumbers)
}

private func spans(_ spans: [TextHighlightSpan]) -> TextSyntaxHighlighter {
  { _ in spans }
}

/// A measurer whose bold characters are twice as wide as its others.
private struct WideBoldMeasurer: TextMeasurer {
  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
    var metrics = FixedWidthTextMeasurer().measureMetrics(
      text, style: style, proposedWidth: proposedWidth)
    if style.weight == .bold { metrics.size.width *= 2 }
    return metrics
  }
}

/// A measurer that leaves the spaces at a text's end out of its width, as Impeller's does.
private struct TrailingSpaceDroppingMeasurer: TextMeasurer {
  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
    var trimmed = Substring(text)
    while trimmed.last == " " { trimmed = trimmed.dropLast() }
    return FixedWidthTextMeasurer().measureMetrics(
      String(trimmed), style: style, proposedWidth: proposedWidth)
  }
}

@MainActor
private final class CallLog {
  var lines: [String] = []

  var highlighter: TextSyntaxHighlighter {
    { [self] line in
      MainActor.assumeIsolated { lines.append(line) }
      return [TextHighlightSpan(range: 0..<1, color: red)]
    }
  }
}

@MainActor
struct SyntaxTextEditorRendererTests {
  @Test func `a highlighted line is drawn as runs with their colors, weights and x positions`() {
    let highlighter = spans([
      TextHighlightSpan(range: 0..<3, color: red, weight: .bold),
      TextHighlightSpan(range: 8..<9, color: blue),
    ])
    let ink = theme.colors.labelPrimary
    let rendered = render("let x = 1\nlet y = 2", highlighter: highlighter)
    let second = 25 + lineHeight
    #expect(
      textRuns(in: rendered.drawOps) == [
        TextRun(string: "let", x: 15, y: 25, color: red, weight: .bold),
        TextRun(string: " x = ", x: 15 + charWidth * 3, y: 25, color: ink, weight: .regular),
        TextRun(string: "1", x: 15 + charWidth * 8, y: 25, color: blue, weight: .regular),
        TextRun(string: "let", x: 15, y: second, color: red, weight: .bold),
        TextRun(string: " y = ", x: 15 + charWidth * 3, y: second, color: ink, weight: .regular),
        TextRun(string: "2", x: 15 + charWidth * 8, y: second, color: blue, weight: .regular),
      ])
  }

  @Test func `a heavier run moves what follows it, the caret, the selection and the pointer`()
    throws
  {
    let highlighter = spans([TextHighlightSpan(range: 0..<2, color: red, weight: .bold)])
    let text = "abcd"
    let rendered = render(
      text, highlighter: highlighter, caret: try position(3, in: text),
      selection: TextRange(try position(1, in: text), try position(3, in: text)),
      preedit: TextRange(try position(2, in: text), try position(3, in: text)),
      measurer: WideBoldMeasurer())
    #expect(textRuns(in: rendered.drawOps).map(\.x) == [15, 15 + charWidth * 4])
    #expect(rendered.caretRect.x == 15 + charWidth * 5)
    let selected = fillRects(
      in: rendered.drawOps, color: scaleAlpha(theme.colors.accent, by: 0.25))
    #expect(
      selected == [Rect(x: 15 + charWidth * 2, y: 25, width: charWidth * 3, height: lineHeight)])
    let underline = fillRects(in: rendered.drawOps, color: theme.colors.labelPrimary)
    #expect(underline.map(\.x) == [15 + charWidth * 4])
    #expect(underline.count == 1)
    #expect(abs((underline.first?.width ?? 0) - charWidth) < 1e-9)

    func pressed(_ columns: Double) -> TextPosition {
      SequoiaTextEditorRenderer().position(
        forPointer: Point(x: 15 + charWidth * columns, y: 30), in: text, viewport: viewport,
        scrollOffsetY: 0, style: style, textMeasurer: WideBoldMeasurer(), highlighter: highlighter)
    }
    #expect(pressed(1.9) == (try position(1, in: text)))
    #expect(pressed(4.1) == (try position(2, in: text)))
  }

  @Test func `a run after a space stands past it where the measurer drops trailing spaces`() throws
  {
    let highlighter = spans([TextHighlightSpan(range: 0..<4, color: red)])
    let text = "let x  \ny"
    let rendered = render(
      text, highlighter: highlighter, caret: try position(7, in: text),
      selection: TextRange(try position(4, in: text), try position(8, in: text)),
      measurer: TrailingSpaceDroppingMeasurer())
    #expect(textRuns(in: rendered.drawOps).prefix(2).map(\.x) == [15, 15 + charWidth * 4])
    #expect(rendered.caretRect.x == 15 + charWidth * 7)
    // The selected line break is one space wide, which that measurer alone would give no width.
    let selected = fillRects(
      in: rendered.drawOps, color: scaleAlpha(theme.colors.accent, by: 0.25))
    #expect(abs((selected.first?.width ?? 0) - charWidth * 4) < 1e-9)
  }

  @Test func `no highlighter and a highlighter of no spans draw what the editor always drew`() {
    let text = "alpha beta\ngamma"
    let plain = SequoiaTextEditorRenderer().render(
      text: text, placeholder: "", selection: TextRange(.start, .start), preedit: nil,
      caret: .start, scrollOffsetY: 0, state: focused, frame: frame, theme: theme,
      textMeasurer: FixedWidthTextMeasurer())
    #expect(render(text, highlighter: spans([])).drawOps == plain.drawOps)
    let lines = plain.drawOps.compactMap { op -> [Double]? in
      guard case .text(_, _, let point, let width) = op else { return nil }
      return [point.x, point.y, width]
    }
    #expect(lines == [[15, 25, 190], [15, 25 + lineHeight, 190]])
  }

  @Test func `a disabled editor is not highlighted`() {
    let highlighter = spans([TextHighlightSpan(range: 0..<2, color: red)])
    let rendered = render("abcd", highlighter: highlighter, state: .disabled)
    #expect(textRuns(in: rendered.drawOps).map(\.string) == ["abcd"])
    #expect(textRuns(in: rendered.drawOps).map(\.color) == [theme.colors.labelDisabled])
  }

  /// The strings and colors of the runs `line` is drawn as.
  private func runs(_ line: String, _ highlights: [TextHighlightSpan]) -> [String] {
    textRuns(in: render(line, highlighter: spans(highlights)).drawOps).map { run in
      let name = run.color == red ? "red" : run.color == blue ? "blue" : "plain"
      return "\(run.string):\(name)"
    }
  }

  @Test func `spans outside the line are cut to it and empty and inverted ones color nothing`() {
    func span(_ range: Range<Int>) -> TextHighlightSpan {
      TextHighlightSpan(range: range, color: red)
    }
    #expect(runs("abcd", [span(-5..<2)]) == ["ab:red", "cd:plain"])
    #expect(runs("abcd", [span(2..<100)]) == ["ab:plain", "cd:red"])
    #expect(runs("abcd", [span(Int.min..<Int.max)]) == ["abcd:red"])
    #expect(runs("abcd", [span(-9 ..< -3), span(4..<9), span(2..<2)]) == ["abcd:plain"])
    // `Range`'s initializers trap on inverted bounds, `uncheckedBounds` too in a debug build, and a highlighter built
    // without those checks can still hand one over: the bounds are written here bit by bit.
    let inverted = unsafe unsafeBitCast((3, 1), to: Range<Int>.self)
    #expect(runs("abcd", [span(inverted)]) == ["abcd:plain"])
  }

  @Test func `of overlapping spans the later one wins and no character is drawn twice`() {
    func inRed(_ range: Range<Int>) -> TextHighlightSpan {
      TextHighlightSpan(range: range, color: red)
    }
    func inBlue(_ range: Range<Int>) -> TextHighlightSpan {
      TextHighlightSpan(range: range, color: blue)
    }
    let line = "abcdefgh"
    #expect(
      runs(line, [inRed(1..<5), inBlue(3..<7)]) == ["a:plain", "bc:red", "defg:blue", "h:plain"])
    #expect(
      runs(line, [inBlue(3..<7), inRed(1..<5)]) == ["a:plain", "bcde:red", "fg:blue", "h:plain"])
    #expect(runs(line, [inRed(0..<8), inBlue(2..<4)]) == ["ab:red", "cd:blue", "efgh:red"])
    #expect(runs(line, [inBlue(2..<4), inRed(0..<8)]) == ["abcdefgh:red"])
    #expect(
      runs(line, [inRed(0..<2), inRed(4..<6), inRed(6..<8), inBlue(1..<7)])
        == ["a:red", "bcdefg:blue", "h:red"])
  }

  @Test func `an offset inside a character takes the whole character into the span`() {
    func span(_ range: Range<Int>) -> TextHighlightSpan {
      TextHighlightSpan(range: range, color: red)
    }
    // "a" is byte 0, "😀" bytes 1 to 4, "中" bytes 5 to 7, "b" byte 8.
    let line = "a😀中b"
    #expect(runs(line, [span(0..<2)]) == ["a😀:red", "中b:plain"])
    #expect(runs(line, [span(3..<5)]) == ["a:plain", "😀:red", "中b:plain"])
    #expect(runs(line, [span(6..<7)]) == ["a😀:plain", "中:red", "b:plain"])
    #expect(runs(line, [span(4..<6)]) == ["a:plain", "😀中:red", "b:plain"])
    // A combining mark stays with its letter.
    #expect(runs("e\u{301}x", [span(0..<1)]) == ["e\u{301}:red", "x:plain"])
  }

  @Test(arguments: [(1, 2), (9, 2), (99, 2), (100, 3), (999, 3), (1000, 4)])
  func `the gutter is as wide as the digits of the line count, two at least`(
    count: Int, digits: Int
  ) {
    let text = Array(repeating: "x", count: count).joined(separator: "\n")
    let rendered = render(text, showsLineNumbers: true)
    let gutter = charWidth * Double(digits) + SequoiaTextEditorRenderer.gutterPadding * 2
    let first = textRuns(in: rendered.drawOps).first { $0.string == "x" }
    #expect(first?.x == 15 + gutter + SequoiaTextEditorRenderer.gutterTextGap)
  }

  @Test func `the numbers of the lines in view are right-aligned beside a hairline`() throws {
    let text = (0..<12).map { "line \($0)" }.joined(separator: "\n")
    let rendered = render(text, showsLineNumbers: true, scrollOffsetY: lineHeight * 8)
    let gutter = charWidth * 2 + 8
    let numbers = textRuns(in: rendered.drawOps).filter { !$0.string.hasPrefix("line") }
    #expect(numbers.map(\.string) == ["9", "10", "11"])
    #expect(numbers.allSatisfy { $0.color == theme.colors.labelTertiary })
    for number in numbers {
      let end = number.x + charWidth * Double(number.string.count)
      #expect(abs(end - (15 + gutter - 4)) < 1e-9)
    }
    #expect(numbers.map(\.y) == [25, 25 + lineHeight, 25 + lineHeight * 2])
    #expect(
      fillRects(in: rendered.drawOps, color: theme.colors.separator)
        == [Rect(x: 15 + gutter - 0.5, y: 25, width: 0.5, height: 50)])
    // The text is clipped to what the gutter leaves.
    let clips = rendered.drawOps.compactMap { op -> Rect? in
      guard case .clip(let rect) = op else { return nil }
      return rect
    }
    let textStart = 15 + gutter + 5
    #expect(clips == [viewport, Rect(x: textStart, y: 25, width: 205 - textStart, height: 50)])
  }

  @Test func `a pointer beside the gutter lands on the character under it`() throws {
    let text = "abcdef\nghij"
    let textX = 15 + charWidth * 2 + 8 + 5
    func pressed(x: Double, y: Double) -> TextPosition {
      SequoiaTextEditorRenderer().position(
        forPointer: Point(x: x, y: y), in: text, viewport: viewport, scrollOffsetY: 0, style: style,
        textMeasurer: FixedWidthTextMeasurer(), showsLineNumbers: true)
    }
    #expect(pressed(x: textX + charWidth * 3.1, y: 30) == (try position(3, in: text)))
    #expect(pressed(x: textX + charWidth * 1.9, y: 30 + lineHeight) == (try position(9, in: text)))
    // On the numbers is the start of the line.
    #expect(pressed(x: 18, y: 30 + lineHeight) == (try position(7, in: text)))
  }

  @Test func `the horizontal scroll keeps the caret inside the text area by its margin`() throws {
    let text = String(repeating: "a", count: 60)
    let margin = SequoiaTextEditorRenderer.horizontalCaretMargin
    func offset(_ column: Int, current: Double) throws -> Double {
      SequoiaTextEditorRenderer().scrollOffsetX(
        keepingCaretVisible: try position(column, in: text), in: text, current: current,
        scrollOffsetY: 0, viewport: viewport, style: style, textMeasurer: FixedWidthTextMeasurer())
    }
    let most = charWidth * 60 + SequoiaTextEditorRenderer.caretWidth - viewport.width
    #expect(try offset(0, current: 0) == 0)
    #expect(try offset(10, current: 0) == 0)
    #expect(try offset(30, current: 0) == charWidth * 30 + 1.5 + margin - 190)
    #expect(try offset(30, current: 200) == 200)
    #expect(try offset(30, current: 230) == charWidth * 30 - margin)
    #expect(try offset(60, current: 0) == most)
    #expect(try offset(0, current: most) == 0)
    #expect(try offset(60, current: 10_000) == most)
    // A drawing is held to the same bound, as a text set from outside may have become shorter than its scroll.
    let short = render("abc", scrollOffsetX: 100)
    #expect(textRuns(in: short.drawOps).map(\.x) == [15])
  }

  @Test func `a press on a number of a line scrolled sideways lands at its start`() throws {
    let text = "ab\n" + String(repeating: "a", count: 60)
    let pressed = SequoiaTextEditorRenderer().position(
      forPointer: Point(x: 30, y: 30 + lineHeight), in: text, viewport: viewport, scrollOffsetY: 0,
      style: style, textMeasurer: FixedWidthTextMeasurer(), scrollOffsetX: 100,
      showsLineNumbers: true)
    #expect(pressed == (try position(3, in: text)))
  }

  @Test func `the sideways scroll counts the gutter, the weights and the caret's own line`() throws
  {
    let text = String(repeating: "a", count: 40) + "\nb\nc\nd\ne"
    let renderer = SequoiaTextEditorRenderer()
    func offset(
      scrollOffsetY: Double = 0, showsLineNumbers: Bool = false,
      highlighter: TextSyntaxHighlighter? = nil
    ) throws -> Double {
      renderer.scrollOffsetX(
        keepingCaretVisible: try position(40, in: text), in: text, current: 0,
        scrollOffsetY: scrollOffsetY, viewport: viewport, style: style,
        textMeasurer: WideBoldMeasurer(), highlighter: highlighter,
        showsLineNumbers: showsLineNumbers)
    }
    let plain = charWidth * 40 + 1.5 - 190
    #expect(abs(try offset() - plain) < 1e-9)
    // The line of the caret, scrolled out of view, still bounds the scroll.
    #expect(abs(try offset(scrollOffsetY: lineHeight * 3) - plain) < 1e-9)
    // A gutter of two digits and its gap take 28.6 pt from the text.
    #expect(abs(try offset(showsLineNumbers: true) - (plain + charWidth * 2 + 13)) < 1e-9)
    let bold = spans([TextHighlightSpan(range: 0..<10, color: red, weight: .bold)])
    #expect(abs(try offset(highlighter: bold) - (plain + charWidth * 10)) < 1e-9)
  }

  @Test func `of a long highlighted line the runs in view are drawn`() {
    let line = String(repeating: "ab ", count: 2000)
    let highlighter = spans(
      (0..<2000).map { TextHighlightSpan(range: $0 * 3..<$0 * 3 + 2, color: red) })
    let rendered = render(line, highlighter: highlighter, scrollOffsetX: charWidth * 300)
    let runs = textRuns(in: rendered.drawOps)
    // 190 pt show 24.4 characters: sixteen words and the spaces between them, and a run cut at the side.
    #expect(runs.count <= 18)
    #expect(runs.first?.string == "ab")
    #expect(abs((runs.first?.x ?? 0) - 15) < 1e-9)
  }

  @Test func `a frame of any height and a font of no size draw without a trap`() {
    let endless = render(
      "a\nb", in: Rect(x: 0, y: 0, width: 100, height: .infinity))
    #expect(textRuns(in: endless.drawOps).map(\.string) == ["a", "b"])
    _ = SequoiaTextEditorRenderer().position(
      forPointer: Point(x: 0, y: 0), in: "a", viewport: viewport, scrollOffsetY: 0,
      style: TextStyle(families: [], size: 0, color: .black),
      textMeasurer: FixedWidthTextMeasurer(lineHeightFactor: 0))
  }

  @Test func `the numbers of a disabled editor are drawn in the disabled ink`() {
    let rendered = render("a", showsLineNumbers: true, state: .disabled)
    #expect(textRuns(in: rendered.drawOps).first?.color == theme.colors.labelDisabled)
  }

  @Test func `five thousand lines are highlighted and drawn for the lines in view alone`() {
    let text = Array(repeating: "value", count: 5000).joined(separator: "\n")
    let log = CallLog()
    let rendered = render(
      text, highlighter: log.highlighter, showsLineNumbers: true,
      caret: TextPosition(endOf: "va"),
      selection: TextRange(.start, TextPosition(endOf: text)),
      preedit: TextRange(.start, TextPosition(endOf: text)), scrollOffsetY: lineHeight * 2500)
    // Three lines show, and the caret's, on the first line, is asked for its caret rect.
    #expect(log.lines.count == 4)
    // Of each of the three: a number, two runs, a selection and an underline; then the container and the like.
    #expect(rendered.drawOps.count <= 3 * 5 + 12)
    #expect(textRuns(in: rendered.drawOps).map(\.string).contains("2501"))
  }
}

@MainActor
struct SyntaxTextEditorViewTests {
  private let size = Size(width: 260, height: 100)
  private let keyword: TextSyntaxHighlighter = { line in
    line.hasPrefix("let") ? [TextHighlightSpan(range: 0..<3, color: red, weight: .bold)] : []
  }

  private func field(in node: AccessibilityNode) -> AccessibilityNode? {
    if node.info.role == .textField { return node }
    return node.children.lazy.compactMap { field(in: $0) }.first
  }

  @Test func `the modifiers color the lines and number them`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: .constant("let a"))
        .textEditorSyntaxHighlighter(keyword)
        .textEditorLineNumbers()
        .frame(width: 240, height: 80))
    let runs = textRuns(in: graph.render(surface: surface, in: size))
    #expect(runs.map(\.string) == ["1", "let", " a"])
    #expect(runs[1].color == red)
    #expect(runs[1].weight == .bold)

    let plain = graph.addSurface(
      TextEditor(text: .constant("let a"))
        .textEditorSyntaxHighlighter(nil)
        .textEditorLineNumbers(false)
        .frame(width: 240, height: 80))
    #expect(textRuns(in: graph.render(surface: plain, in: size)).map(\.string) == ["let a"])
  }

  @Test func `a press beside the gutter types where it was pressed`() throws {
    var value = "alpha\nbeta"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .textEditorLineNumbers()
        .frame(width: 240, height: 80))
    _ = graph.render(surface: surface, in: size)
    let node = try #require(graph.accessibilityTree(for: surface).flatMap { field(in: $0) })
    let textX = node.info.bounds.x + 5 + charWidth * 2 + 8 + 5
    let point = Point(x: textX + charWidth * 2, y: node.info.bounds.y + 5 + lineHeight * 1.5)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.05))
    #expect(graph.sendTextCommitted(surface: surface, "X"))
    #expect(value == "alpha\nbeXta")
  }

  @Test func `the caret scrolls a long line sideways and back`() throws {
    var value = ""
    let graph = ViewGraph()
    // A viewport 90 pt wide.
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 100, height: 80))
    _ = graph.render(surface: surface, in: size)
    let node = try #require(graph.accessibilityTree(for: surface).flatMap { field(in: $0) })
    let left = node.info.bounds.x + 5
    #expect(graph.sendKey(surface: surface, .tab))
    func textX() -> Double? { textRuns(in: graph.render(surface: surface, in: size)).first?.x }

    #expect(graph.sendTextCommitted(surface: surface, String(repeating: "a", count: 40)))
    let scrolled = left - (charWidth * 40 + 1.5 - 90)
    #expect(abs(try #require(textX()) - scrolled) < 1e-9)
    let caret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(abs(caret.maxX - (left + 90)) < 1e-9)

    // A press at a side of the view moves no text, and types at the character under it.
    let point = Point(x: left + 1, y: node.info.bounds.y + 10)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.05))
    #expect(abs(try #require(textX()) - scrolled) < 1e-9)
    #expect(graph.sendTextCommitted(surface: surface, "X"))
    let column = Int(((left + 1 - scrolled) / charWidth).rounded())
    #expect(value.prefix(column + 1) == String(repeating: "a", count: column) + "X")

    #expect(graph.sendKey(surface: surface, .home))
    #expect(textX() == left)
    #expect(graph.sendKey(surface: surface, .end))
    #expect(try #require(textX()) < left)
    #expect(graph.sendKey(surface: surface, .a, modifiers: .command))
    #expect(graph.sendKey(surface: surface, .backspace))
    #expect(value == "")
    #expect(graph.sendTextCommitted(surface: surface, "ab"))
    #expect(textX() == left)
  }

  @Test func `a composition scrolls its line and a cancelled one scrolls back`() throws {
    var value = "ab"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 100, height: 80))
    _ = graph.render(surface: surface, in: size)
    #expect(graph.sendKey(surface: surface, .tab))
    func textX() -> Double? { textRuns(in: graph.render(surface: surface, in: size)).first?.x }
    let left = try #require(textX())
    let composition = String(repeating: "ㄋ", count: 30)

    #expect(graph.sendTextComposing(surface: surface, composition, selection: nil))
    #expect(try #require(textX()) < left)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(textX() == left)

    // A long line before the caret keeps the scroll in bounds and out of the caret's sight as the composition goes.
    #expect(graph.sendTextCommitted(surface: surface, String(repeating: "a", count: 40) + "\n"))
    #expect(graph.sendTextComposing(surface: surface, composition, selection: nil))
    #expect(try #require(textX()) < left)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(textX() == left)
    #expect(graph.sendTextComposing(surface: surface, composition, selection: nil))
    #expect(try #require(textX()) < left)
    graph.clearFocus(surface: surface)
    #expect(textX() == left)
  }

  @Test func `a word or a line selected by clicks, and a drag, do not add the caret margin`() throws
  {
    var value = String(repeating: "a", count: 40)
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 100, height: 80))
    _ = graph.render(surface: surface, in: size)
    let node = try #require(graph.accessibilityTree(for: surface).flatMap { field(in: $0) })
    let left = node.info.bounds.x + 5
    let y = node.info.bounds.y + 10
    func textX() -> Double? { textRuns(in: graph.render(surface: surface, in: size)).first?.x }
    func click(_ x: Double, at time: Double) {
      let point = Point(x: x, y: y)
      _ = graph.sendPointerEvent(
        surface: surface, .down(button: .primary, position: point, timestamp: time))
      _ = graph.sendPointerEvent(
        surface: surface, .up(button: .primary, position: point, timestamp: time + 0.02))
    }

    // The word runs far past the right side: a double and a triple click leave it where it is.
    click(left + 40, at: 0)
    click(left + 40, at: 0.1)
    #expect(textX() == left)
    click(left + 40, at: 0.2)
    #expect(textX() == left)

    // A drag past the right side scrolls until the caret shows at that side, and no further.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: left + 1, y: y), timestamp: 2))
    _ = graph.sendPointerEvent(
      surface: surface, .move(position: Point(x: left + charWidth * 20, y: y), timestamp: 2.05))
    #expect(abs(try #require(textX()) - (left - (charWidth * 20 + 1.5 - 90))) < 1e-9)
  }

  @Test func `typing in five thousand lines highlights the lines in view alone`() {
    var value = Array(repeating: "value", count: 5000).joined(separator: "\n")
    let log = CallLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .textEditorSyntaxHighlighter(log.highlighter)
        .frame(width: 240, height: 80))
    _ = graph.render(surface: surface, in: size)
    #expect(graph.sendKey(surface: surface, .tab))
    _ = graph.render(surface: surface, in: size)
    log.lines = []
    #expect(graph.sendTextCommitted(surface: surface, "X"))
    let ops = graph.render(surface: surface, in: size)
    // A viewport of 70 pt shows five lines; the key, the draw and the reading of the view each ask for those at most.
    #expect(!log.lines.isEmpty)
    #expect(log.lines.count <= 40)
    #expect(ops.count <= 25)
  }
}
