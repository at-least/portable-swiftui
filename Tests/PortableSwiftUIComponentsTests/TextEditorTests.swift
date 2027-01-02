import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private let editorCharWidth = 13.0 * 0.6

/// The line height of a 13 pt editor under the fixed-width measurer: the taller of Sequoia's calibrated 16 and the
/// measurer's 17.
@MainActor
private var editorLineHeight: Double {
  SequoiaTextEditorRenderer.lineHeight(
    for: TextStyle(families: SequoiaTheme.light.typography.families, size: 13, color: .black),
    textMeasurer: FixedWidthTextMeasurer())
}

/// The one text field of `root`, which a `TextEditor` is: the editor names itself by nothing, so its role finds it.
private func textFieldNode(in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.role == .textField { return root }
  for child in root.children {
    if let found = textFieldNode(in: child) { return found }
  }
  return nil
}

private func renderedStrings(in ops: [DrawOp]) -> [String] {
  ops.compactMap { op in
    guard case .text(let value, _, _, _) = op else { return nil }
    return value
  }
}

private func fillRects(in ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    guard case .fillRect(let rect, _) = op else { return nil }
    return rect
  }
}

private func hasFocusRing(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    guard case .strokeSquircle(_, _, let lineWidth, let strokeColor) = op else { return false }
    return lineWidth == SequoiaTheme.light.radii.focusRingLineWidth && strokeColor == color
  }
}

private func hasSquircleFill(in ops: [DrawOp], rect: Rect, color: Color) -> Bool {
  ops.contains { op in
    guard case .fillSquircle(let filled, _, let fillColor) = op else { return false }
    return filled == rect && fillColor == color
  }
}

private func hasCaret(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    guard case .fillRect(let rect, let caretColor) = op else { return false }
    return rect.width == SequoiaTextEditorRenderer.caretWidth && caretColor == color
  }
}

private func textOps(in ops: [DrawOp]) -> [(
  string: String, point: Point, width: Double, color: Color
)] {
  ops.compactMap { op in
    guard case .text(let string, let style, let point, let width) = op else { return nil }
    return (string, point, width, style.color)
  }
}

/// A point on line `row` (from 0) of the editor at `node`, `columns` characters from the text's left edge: a press
/// there places the caret at the character boundary nearest to it.
@MainActor
private func editorPoint(_ node: AccessibilityNode, row: Int, columns: Double) -> Point {
  let bounds = node.info.bounds
  return Point(
    x: bounds.x + SequoiaTextEditorRenderer.textPadding + editorCharWidth * columns,
    y: bounds.y + SequoiaTextEditorRenderer.textPadding + editorLineHeight * Double(row)
      + editorLineHeight * 0.5)
}

@MainActor
private func press(
  _ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double
) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.05))
}

@MainActor
struct TextEditorTests {
  @Test func `typing and enter insert line breaks, and enter never submits`() {
    var value = ""
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 80)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 100))
    #expect(graph.sendKey(surface: surface, .tab))

    #expect(graph.sendTextCommitted(surface: surface, "alpha beta"))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(value == "alpha beta\n")
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(value == "alpha beta\n\n")
    // Line breaks of either spelling become "\n" in a multi-line editor.
    #expect(graph.sendTextCommitted(surface: surface, "gamma\r\ndelta\repsilon"))
    #expect(value == "alpha beta\n\ngamma\ndelta\nepsilon")

    // Enter replaces the selection, as any other insertion does.
    #expect(graph.sendKey(surface: surface, .a, modifiers: .command))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(value == "\n")

    // Word deletion with Option, deletion to the line start with Command, and of the line break with Delete.
    value = "keep alpha beta\nsecond line"
    #expect(graph.sendKey(surface: surface, .down, modifiers: .command))
    #expect(graph.sendKey(surface: surface, .backspace, modifiers: .option))
    #expect(value == "keep alpha beta\nsecond ")
    #expect(graph.sendKey(surface: surface, .backspace, modifiers: .command))
    #expect(value == "keep alpha beta\n")
    #expect(graph.sendKey(surface: surface, .up))
    #expect(graph.sendKey(surface: surface, .end))
    #expect(graph.sendKey(surface: surface, .delete))
    #expect(value == "keep alpha beta")
    #expect(graph.sendKey(surface: surface, .left, modifiers: .option))
    #expect(graph.sendKey(surface: surface, .delete, modifiers: .option))
    #expect(value == "keep alpha ")

    // Keys that are not the editor's are left to the host.
    #expect(!graph.sendKey(surface: surface, .escape))
    #expect(!graph.sendKey(surface: surface, .c))
  }

  @Test func `up and down keep the column the caret left, and shift selects to the line ends`() {
    var value = "abcdef\nab\nabcdef"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 80)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 100))
    #expect(graph.sendKey(surface: surface, .tab))

    // From the end of line 3: up lands at the end of the short line 2, and up again on line 1 at the column left.
    #expect(graph.sendKey(surface: surface, .up))
    #expect(graph.sendKey(surface: surface, .up))
    #expect(graph.sendTextCommitted(surface: surface, "X"))
    #expect(value == "abcdefX\nab\nabcdef")
    // Down twice keeps the column of line 1, where the caret left off: line 2 caps it at its end, and line 3 gets
    // column 7 capped at 6, its end, and not the column the caret landed on in line 2.
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendKey(surface: surface, .down))
    #expect(graph.sendTextCommitted(surface: surface, "Y"))
    #expect(value == "abcdefX\nab\nabcdefY")

    // Shift selects from the caret to the line start, and from the line start to the line end.
    #expect(graph.sendKey(surface: surface, .home, modifiers: .shift))
    #expect(graph.performClipboardCopy(surface: surface) == "abcdefY")
    #expect(graph.sendKey(surface: surface, .home))
    #expect(graph.sendKey(surface: surface, .end, modifiers: .shift))
    #expect(graph.performClipboardCopy(surface: surface) == "abcdefY")

    // Command with up and down goes to the start and the end of the document.
    #expect(graph.sendKey(surface: surface, .up, modifiers: .command))
    #expect(graph.sendKey(surface: surface, .delete))
    #expect(value == "bcdefX\nab\nabcdefY")
    #expect(graph.sendKey(surface: surface, .down, modifiers: .command))
    #expect(graph.sendTextCommitted(surface: surface, "!"))
    #expect(value == "bcdefX\nab\nabcdefY!")
  }

  @Test func `selection across lines copies, cuts and pastes with its line breaks`() {
    var value = "alpha beta\ngamma delta\nepsilon"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 80)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 100))
    #expect(graph.sendKey(surface: surface, .tab))

    #expect(graph.sendKey(surface: surface, .a, modifiers: .control))
    #expect(graph.performClipboardCopy(surface: surface) == "alpha beta\ngamma delta\nepsilon")
    #expect(graph.sendKey(surface: surface, .left))
    #expect(graph.sendKey(surface: surface, .down, modifiers: .shift))
    #expect(graph.sendKey(surface: surface, .down, modifiers: .shift))
    #expect(graph.performClipboardCopy(surface: surface) == "alpha beta\ngamma delta\n")

    // Cut removes the two lines with their line break; paste keeps the line breaks of what is pasted.
    #expect(graph.performClipboardCut(surface: surface) == "alpha beta\ngamma delta\n")
    #expect(value == "epsilon")
    #expect(graph.performClipboardPaste(surface: surface, text: "x\r\ny"))
    #expect(value == "x\nyepsilon")
    // Cut with nothing selected cuts nothing.
    #expect(graph.performClipboardCopy(surface: surface) == nil)
    #expect(graph.performClipboardCut(surface: surface) == nil)
    #expect(value == "x\nyepsilon")

    // The paste is one undo entry, undone and redone whole.
    #expect(graph.sendKey(surface: surface, .z, modifiers: .command))
    #expect(value == "epsilon")
    #expect(graph.sendKey(surface: surface, .z, modifiers: [.command, .shift]))
    #expect(value == "x\nyepsilon")
  }

  @Test func `the caret stays inside the viewport across thirty-five lines`() throws {
    var value = (0..<35).map { "L\($0)" }.joined(separator: "\n")
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 60)
    )
    let size = Size(width: 260, height: 80)
    _ = graph.render(surface: surface, in: size)
    let node = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { textFieldNode(in: $0) })
    let bounds = node.info.bounds
    let padding = SequoiaTextEditorRenderer.textPadding
    #expect(graph.sendKey(surface: surface, .tab))

    // The caret of the last line, at the document's end, shows at the bottom of the viewport: a key that moves the
    // caret scrolls it into view, as the binding that set the text did not.
    #expect(graph.sendKey(surface: surface, .down, modifiers: .command))
    let endCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(endCaret.y >= bounds.y + padding)
    #expect(endCaret.maxY <= bounds.maxY - padding)
    #expect(abs(endCaret.maxY - (bounds.maxY - padding)) < 1e-9)
    var ops = graph.render(surface: surface, in: size)
    #expect(renderedStrings(in: ops).contains("L34"))
    #expect(!renderedStrings(in: ops).contains("L0"))

    // Forty lines up reach the first line, which is scrolled into view; the lines out of view are not drawn.
    for _ in 0..<40 {
      #expect(graph.sendKey(surface: surface, .up))
    }
    let startCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(startCaret.y >= bounds.y + padding)
    #expect(startCaret.maxY <= bounds.maxY - padding)
    #expect(abs(startCaret.y - (bounds.y + padding)) < 1e-9)
    ops = graph.render(surface: surface, in: size)
    #expect(renderedStrings(in: ops).contains("L0"))
    #expect(!renderedStrings(in: ops).contains("L34"))

    // Forty lines down reach the end again.
    for _ in 0..<40 {
      #expect(graph.sendKey(surface: surface, .down))
    }
    let backCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(backCaret.maxY <= bounds.maxY - padding)
    #expect(graph.sendTextCommitted(surface: surface, "X"))
    #expect(value.hasSuffix("L34X"))

    // Backspace removes the "X"; from the start of the last line, it removes the line break before the caret and joins
    // the two lines.
    #expect(graph.sendKey(surface: surface, .backspace))
    #expect(value.hasSuffix("L34"))
    #expect(graph.sendKey(surface: surface, .home))
    #expect(graph.sendKey(surface: surface, .backspace))
    #expect(value.hasSuffix("L33L34"))
  }

  @Test func `page up and page down move the caret by the rows a viewport holds less one`() {
    var value = (0..<35).map { "L\($0)" }.joined(separator: "\n")
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 100)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 120))
    #expect(graph.sendKey(surface: surface, .tab))
    // The viewport of a 100 pt editor holds 90 pt, five lines of 17: a page is four.
    #expect(graph.sendKey(surface: surface, .pageUp))
    #expect(graph.sendTextCommitted(surface: surface, "X"))
    var expected = (0..<35).map { "L\($0)" }
    expected[30] = "L30X"
    #expect(value == expected.joined(separator: "\n"))

    // Down again from column 4 lands on line 34, whose three characters cap the column at its end.
    #expect(graph.sendKey(surface: surface, .pageDown))
    #expect(graph.sendTextCommitted(surface: surface, "Y"))
    expected[34] = "L34Y"
    #expect(value == expected.joined(separator: "\n"))

    // A page with shift extends the selection from the caret: from the end of line 30 to the end of the document.
    #expect(graph.sendKey(surface: surface, .pageUp, modifiers: .shift))
    #expect(graph.performClipboardCopy(surface: surface) == "\nL31\nL32\nL33\nL34Y")
  }

  @Test
  func
    `pointer presses place the caret on any line, drag selects across lines, and double and triple clicks select a word and a line`()
    throws
  {
    var value = "alpha beta\ngamma delta\nepsilon"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 80)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 100))
    let node = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { textFieldNode(in: $0) })

    // Press before "beta" on line 1 and drag to the same column on line 2.
    let start = editorPoint(node, row: 0, columns: 6.25)
    let end = editorPoint(node, row: 1, columns: 6.25)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: start, timestamp: 0))
    #expect(graph.focusedID(for: surface) != nil)
    _ = graph.sendPointerEvent(surface: surface, .move(position: end, timestamp: 0.05))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: end, timestamp: 0.1))
    #expect(graph.performClipboardCopy(surface: surface) == "beta\ngamma ")

    // A double-click selects the word under the pointer, on the line it is on.
    let delta = editorPoint(node, row: 1, columns: 8)
    press(graph, surface: surface, at: delta, timestamp: 1.0)
    press(graph, surface: surface, at: delta, timestamp: 1.1)
    #expect(graph.performClipboardCopy(surface: surface) == "delta")

    // A triple-click selects the whole line with its line break.
    press(graph, surface: surface, at: delta, timestamp: 1.2)
    #expect(graph.performClipboardCopy(surface: surface) == "gamma delta\n")

    // A single press past the end of a line places the caret at that line's end, where typing goes.
    let pastEnd = editorPoint(node, row: 2, columns: 25)
    press(graph, surface: surface, at: pastEnd, timestamp: 2.0)
    #expect(graph.performClipboardCopy(surface: surface) == nil)
    #expect(graph.sendTextCommitted(surface: surface, "!"))
    #expect(value == "alpha beta\ngamma delta\nepsilon!")
  }

  @Test
  func
    `the editor gives the input method its purpose, surrounding text, deletion and composition end`()
    throws
  {
    var value = "alpha\nbeta"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 80)
    )
    let size = Size(width: 260, height: 100)
    _ = graph.render(surface: surface, in: size)
    let node = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { textFieldNode(in: $0) })

    // Unfocused: no session, and no deletion.
    #expect(graph.activeTextInputSession(for: surface) == nil)
    #expect(!graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 1, afterUTF8: 1))
    #expect(value == "alpha\nbeta")

    #expect(graph.sendKey(surface: surface, .tab))
    let session = try #require(graph.activeTextInputSession(for: surface))
    #expect(session.purpose == .normal)
    #expect(session.resetToken == 0)
    // The surrounding text is the whole text, the caret and anchor at its end: 10 UTF-8 bytes.
    #expect(
      session.surroundingText
        == TextInputSurroundingText(text: "alpha\nbeta", cursorUTF8: 10, anchorUTF8: 10))
    // The caret rect stands on the second line, one line height below the first, and is one line high.
    let padding = SequoiaTextEditorRenderer.textPadding
    #expect(abs(session.caretRect.y - (node.info.bounds.y + padding + editorLineHeight)) < 1e-9)
    #expect(abs(session.caretRect.height - editorLineHeight) < 1e-9)

    // A selection reports its anchor and its caret; with the caret left at the line's start, the input method deletes
    // the line break before it, and the surrounding text follows.
    #expect(graph.sendKey(surface: surface, .home, modifiers: .shift))
    let selected = try #require(graph.activeTextInputSession(for: surface)?.surroundingText)
    #expect(selected.anchorUTF8 == 10)
    #expect(selected.cursorUTF8 == 6)
    #expect(graph.sendKey(surface: surface, .left))
    #expect(graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 1, afterUTF8: 0))
    #expect(value == "alphabeta")
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText?.text == "alphabeta")

    // A composition shows spliced over the caret and is no part of the surrounding text; focus leaving drops it.
    #expect(graph.sendKey(surface: surface, .down, modifiers: .command))
    #expect(graph.sendTextComposing(surface: surface, "ㄋㄧˇ", selection: nil))
    #expect(value == "alphabeta")
    let composingOps = graph.render(surface: surface, in: size)
    #expect(renderedStrings(in: composingOps).contains("alphabetaㄋㄧˇ"))
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText?.text == "alphabeta")
    graph.clearFocus(surface: surface)
    let clearedOps = graph.render(surface: surface, in: size)
    #expect(renderedStrings(in: clearedOps).contains("alphabeta"))
    #expect(!renderedStrings(in: clearedOps).contains(where: { $0.contains("ㄋ") }))
    #expect(value == "alphabeta")
    #expect(graph.activeTextInputSession(for: surface) == nil)
  }

  @Test func `the editor counts the compositions its own keys and pointer presses end`() throws {
    var value = "alphabeta"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextEditor(text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 80)
    )
    let size = Size(width: 260, height: 100)
    _ = graph.render(surface: surface, in: size)
    let node = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { textFieldNode(in: $0) })
    #expect(graph.sendKey(surface: surface, .tab))

    func token() throws -> UInt64 {
      try #require(graph.activeTextInputSession(for: surface)?.resetToken)
    }

    // Keys without a composition behind them change nothing.
    #expect(graph.sendKey(surface: surface, .escape) == false)
    #expect(try token() == 0)

    // Escape ends the composition: counted, and the committed text stays.
    #expect(graph.sendTextComposing(surface: surface, "ㄋ", selection: nil))
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(try token() == 1)
    #expect(value == "alphabeta")

    // Navigation, deletion, select-all, undo and Enter keys end it too: each is counted once.
    let endingKeys: [(PrimitiveKey, PrimitiveKeyModifiers)] = [
      (.left, []), (.right, []), (.home, []), (.end, []), (.up, []), (.down, []),
      (.pageUp, []), (.pageDown, []), (.backspace, []), (.delete, []), (.a, [.command]),
      (.z, [.command]), (.enter, []),
    ]
    var expected: UInt64 = 1
    for (key, modifiers) in endingKeys {
      #expect(graph.sendTextComposing(surface: surface, "ㄋㄧ", selection: nil))
      #expect(graph.sendKey(surface: surface, key, modifiers: modifiers))
      expected += 1
      #expect(try token() == expected, "\(key) ended the composition")
    }
    // The keys acted on the committed text as they do without a composition, undo alone holding back: Backspace
    // removed an "a", and Enter over the selection select-all had made replaced the text with a line break.
    #expect(value == "\n")

    // A pointer press on the editor ends the composition: counted, and nothing shows of it.
    #expect(graph.sendTextComposing(surface: surface, "ㄋㄧˇ", selection: nil))
    let point = editorPoint(node, row: 0, columns: 0.5)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    #expect(try token() == expected + 1)
    let ops = graph.render(surface: surface, in: size)
    #expect(!renderedStrings(in: ops).contains(where: { $0.contains("ㄋ") }))
    // A press with no composition behind it is not counted.
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.05))
    press(graph, surface: surface, at: point, timestamp: 1.0)
    #expect(try token() == expected + 1)
  }

  @Test
  func `light and dark editors draw the Sequoia container and expose their text to accessibility`()
    throws
  {
    let graph = ViewGraph()
    var value = "alpha\ngamma"
    let binding = Binding(get: { value }, set: { value = $0 })
    let lightSurface = graph.addSurface(
      TextEditor(text: binding).frame(width: 240, height: 80))
    let darkSurface = graph.addSurface(
      TextEditor(text: binding).sequoiaTheme(.dark).frame(
        width: 240, height: 80))
    let emptySurface = graph.addSurface(
      TextEditor(text: .constant("")).frame(width: 240, height: 80))
    let size = Size(width: 260, height: 100)

    let lightOps = graph.render(surface: lightSurface, in: size)
    let darkOps = graph.render(surface: darkSurface, in: size)
    #expect(lightOps.snapshot != darkOps.snapshot)
    let lightNode = try #require(
      graph.accessibilityTree(for: lightSurface)
        .flatMap { textFieldNode(in: $0) })
    let darkNode = try #require(
      graph.accessibilityTree(for: darkSurface)
        .flatMap { textFieldNode(in: $0) })
    let bounds = lightNode.info.bounds
    #expect(bounds == darkNode.info.bounds)
    #expect(lightNode.info.role == .textField)
    #expect(lightNode.info.value == "alpha\ngamma")
    #expect(lightNode.info.actions == [.focus, .setValue])

    // The container is the control background under a hairline border, in the colors of each theme.
    let radius = SequoiaTheme.light.radii.control(for: .regular)
    #expect(
      hasSquircleFill(
        in: lightOps, rect: bounds, color: SequoiaTheme.light.colors.controlBackground))
    #expect(
      hasSquircleFill(in: darkOps, rect: bounds, color: SequoiaTheme.dark.colors.controlBackground))
    #expect(
      lightOps.contains {
        if case .strokeSquircle(let rect, let r, let lineWidth, let color) = $0 {
          return rect == bounds && r == radius && lineWidth == 1
            && color == SequoiaTheme.light.colors.controlBorder
        }
        return false
      })

    // Each logical line is one text command at its line height, in the label color of its theme, too wide to wrap.
    let padding = SequoiaTextEditorRenderer.textPadding
    let lightTexts = textOps(in: lightOps)
    #expect(lightTexts.map(\.string) == ["alpha", "gamma"])
    #expect(lightTexts[0].point == Point(x: bounds.x + padding, y: bounds.y + padding))
    #expect(lightTexts[1].point.y == bounds.y + padding + editorLineHeight)
    #expect(lightTexts.allSatisfy { $0.width >= bounds.width - padding * 2 })
    #expect(lightTexts.allSatisfy { $0.color == SequoiaTheme.light.colors.labelPrimary })
    #expect(textOps(in: darkOps).allSatisfy { $0.color == SequoiaTheme.dark.colors.labelPrimary })

    // Unfocused: no caret and no focus ring; focused and active: both, in the accent and focus-ring colors.
    #expect(!hasCaret(in: lightOps, color: SequoiaTheme.light.colors.accent))
    #expect(!hasFocusRing(in: lightOps, color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.sendKey(surface: lightSurface, .tab))
    let focusedOps = graph.render(surface: lightSurface, in: size)
    #expect(hasCaret(in: focusedOps, color: SequoiaTheme.light.colors.accent))
    #expect(hasFocusRing(in: focusedOps, color: SequoiaTheme.light.colors.focusRing))
    // The caret stands at the end of the last line, on its line.
    let caret = try #require(graph.activeTextInputCaretRect(for: lightSurface))
    #expect(
      caret
        == Rect(
          x: bounds.x + padding + editorCharWidth * 5, y: bounds.y + padding + editorLineHeight,
          width: SequoiaTextEditorRenderer.caretWidth, height: editorLineHeight))

    // An inactive window shows neither.
    graph.updateSurfaceEnvironment(lightSurface) { $0.appearsActive = false }
    let inactiveOps = graph.render(surface: lightSurface, in: size)
    #expect(!hasCaret(in: inactiveOps, color: SequoiaTheme.light.colors.accent))
    #expect(!hasFocusRing(in: inactiveOps, color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.activeTextInputCaretRect(for: lightSurface) == nil)

    // Empty, the editor draws its container and no text.
    let emptyOps = graph.render(surface: emptySurface, in: size)
    #expect(textOps(in: emptyOps).isEmpty)
    #expect(
      hasSquircleFill(
        in: emptyOps, rect: Rect(x: 10, y: 10, width: 240, height: 80),
        color: SequoiaTheme.light.colors.controlBackground))

    // A disabled editor takes no focus and no paste, exposes no actions and draws its text in the disabled color.
    var locked = "locked"
    let disabledSurface = graph.addSurface(
      TextEditor(text: Binding(get: { locked }, set: { locked = $0 }))
        .disabled(true)
        .frame(width: 240, height: 80)
    )
    let disabledOps = graph.render(surface: disabledSurface, in: size)
    let disabledNode = try #require(
      graph.accessibilityTree(for: disabledSurface)
        .flatMap { textFieldNode(in: $0) })
    #expect(disabledNode.info.actions.isEmpty)
    #expect(!graph.sendKey(surface: disabledSurface, .tab))
    #expect(!graph.performClipboardPaste(surface: disabledSurface, text: "X"))
    #expect(locked == "locked")
    #expect(textOps(in: disabledOps).map(\.color) == [SequoiaTheme.light.colors.labelDisabled])
  }
}

@Suite struct TextEditorRendererTests {
  @MainActor
  private func makeRenderer() -> (SequoiaTextEditorRenderer, FixedWidthTextMeasurer, TextStyle) {
    let measurer = FixedWidthTextMeasurer()
    let style = TextStyle(families: SequoiaTheme.light.typography.families, size: 13, color: .black)
    return (SequoiaTextEditorRenderer(), measurer, style)
  }

  @Test
  @MainActor
  func
    `lines split at line breaks, the viewport insets the frame, and the caret follows the scroll`()
  {
    let (renderer, measurer, style) = makeRenderer()
    let theme = SequoiaTheme.light
    let lineHeight = SequoiaTextEditorRenderer.lineHeight(for: style, textMeasurer: measurer)
    #expect(lineHeight == 17)
    let frame = Rect(x: 10, y: 20, width: 200, height: 60)
    let viewport = Rect(x: 15, y: 25, width: 190, height: 50)
    let text = "a\nb\nc\nd\ne\nf"
    let end = TextPosition(endOf: text)
    let focused = ControlState(isFocused: true, appearsActive: true)

    let top = renderer.render(
      text: text, placeholder: "", selection: TextRange(.start, .start), preedit: nil,
      caret: .start,
      scrollOffsetY: 0, state: focused, frame: frame, theme: theme, textMeasurer: measurer)
    #expect(top.viewportRect == viewport)
    #expect(top.contentHeight == lineHeight * 6)
    #expect(top.caretRect == Rect(x: 15, y: 25, width: 1.5, height: lineHeight))
    #expect(renderedStrings(in: top.drawOps) == ["a", "b", "c"])
    // 102 pt of lines in a 50 pt viewport: the thumb is 24 pt high at the top of the track.
    #expect(
      hasThumb(
        in: top.drawOps, rect: Rect(x: 204, y: 25, width: 4, height: 24),
        color: theme.colors.labelTertiary))

    // Scrolled two lines: the lines and the caret move up by the offset, and only the lines in view are drawn.
    let scrolled = renderer.render(
      text: text, placeholder: "", selection: TextRange(end, end), preedit: nil, caret: end,
      scrollOffsetY: lineHeight * 2, state: focused, frame: frame, theme: theme,
      textMeasurer: measurer)
    #expect(
      scrolled.caretRect
        == Rect(
          x: 15 + editorCharWidth, y: 25 + lineHeight * 5 - lineHeight * 2, width: 1.5,
          height: lineHeight))
    #expect(renderedStrings(in: scrolled.drawOps) == ["c", "d", "e"])
    let thumbY = 25 + (50 - 24) * (lineHeight * 2) / (lineHeight * 6 - 50)
    #expect(
      hasThumb(
        in: scrolled.drawOps, rect: Rect(x: 204, y: thumbY, width: 4, height: 24),
        color: theme.colors.labelTertiary))
    // The caret is not in view, so no caret is drawn, though its rect is still given.
    #expect(!hasCaret(in: scrolled.drawOps, color: theme.colors.accent))

    // An offset past what the content allows is cut to the most it allows: the last line's bottom at the viewport's.
    let overScrolled = renderer.render(
      text: text, placeholder: "", selection: TextRange(end, end), preedit: nil, caret: end,
      scrollOffsetY: 1000, state: focused, frame: frame, theme: theme, textMeasurer: measurer)
    #expect(overScrolled.caretRect.maxY == viewport.maxY)
    #expect(hasCaret(in: overScrolled.drawOps, color: theme.colors.accent))
    #expect(renderedStrings(in: overScrolled.drawOps) == ["d", "e", "f"])
    let thumb = thumbRect(in: overScrolled.drawOps)
    #expect(abs((thumb?.maxY ?? 0) - viewport.maxY) < 1e-9)
  }

  @Test
  @MainActor
  func `selection and composition draw one rect per line they span`() {
    let (renderer, measurer, style) = makeRenderer()
    let theme = SequoiaTheme.light
    let lineHeight = SequoiaTextEditorRenderer.lineHeight(for: style, textMeasurer: measurer)
    let frame = Rect(x: 10, y: 20, width: 200, height: 60)
    let text = "ab\ncd\nef"
    let from = TextPosition(text.index(text.startIndex, offsetBy: 1), in: text)
    let to = TextPosition(text.index(text.startIndex, offsetBy: 7), in: text)
    let span = TextRange(from, to)
    let focused = ControlState(isFocused: true, appearsActive: true)

    let selected = renderer.render(
      text: text, placeholder: "", selection: span, preedit: nil, caret: to, scrollOffsetY: 0,
      state: focused, frame: frame, theme: theme, textMeasurer: measurer)
    let selectionColor = scaleAlpha(theme.colors.accent, by: 0.25)
    let selectionRects = rects(in: selected.drawOps, color: selectionColor)
    // Line 1 from "b" to past its line break, line 2 whole with its line break, line 3 up to "e".
    let cw = editorCharWidth
    #expect(
      selectionRects == [
        Rect(x: 15 + cw, y: 25, width: cw + cw, height: lineHeight),
        Rect(x: 15, y: 25 + lineHeight, width: cw * 2 + cw, height: lineHeight),
        Rect(x: 15, y: 25 + lineHeight * 2, width: cw, height: lineHeight),
      ])

    let composing = renderer.render(
      text: text, placeholder: "", selection: TextRange(to, to), preedit: span, caret: to,
      scrollOffsetY: 0, state: focused, frame: frame, theme: theme, textMeasurer: measurer)
    let underlineRects = rects(in: composing.drawOps, color: theme.colors.labelPrimary)
    #expect(
      underlineRects == [
        Rect(x: 15 + cw, y: 25 + lineHeight - 1.5, width: cw, height: 1.5),
        Rect(x: 15, y: 25 + lineHeight * 2 - 1.5, width: cw * 2, height: 1.5),
        Rect(x: 15, y: 25 + lineHeight * 3 - 1.5, width: cw, height: 1.5),
      ])
    // An unfocused editor draws its selection in the inactive track color.
    let unfocused = renderer.render(
      text: text, placeholder: "", selection: span, preedit: nil, caret: to, scrollOffsetY: 0,
      state: .normal, frame: frame, theme: theme, textMeasurer: measurer)
    #expect(rects(in: unfocused.drawOps, color: theme.colors.trackInactive).count == 3)
    #expect(rects(in: unfocused.drawOps, color: selectionColor).isEmpty)
  }

  @Test
  @MainActor
  func `pointer positions map to the line under y and the character boundary under x`() {
    let (renderer, measurer, style) = makeRenderer()
    let viewport = Rect(x: 15, y: 25, width: 190, height: 50)
    let text = "ab\ncd\nef"
    func position(_ index: Int) -> TextPosition {
      TextPosition(text.index(text.startIndex, offsetBy: index), in: text)
    }
    func at(_ columns: Double, _ y: Double, scroll: Double = 0) -> TextPosition {
      renderer.position(
        forPointer: Point(x: viewport.x + editorCharWidth * columns, y: y), in: text,
        viewport: viewport, scrollOffsetY: scroll, style: style, textMeasurer: measurer)
    }
    let middle = viewport.y + editorLineHeight * 0.5

    // Empty text is always its start.
    #expect(
      renderer.position(
        forPointer: Point(x: 100, y: 100), in: "", viewport: viewport, scrollOffsetY: 0,
        style: style,
        textMeasurer: measurer) == .start)
    // Each row of the viewport picks its line; x snaps to the nearest boundary; past the line's end is before its break.
    #expect(at(0.25, middle) == .start)
    #expect(at(1.25, middle) == position(1))
    #expect(at(9, middle) == position(2))
    #expect(at(0.25, middle + editorLineHeight) == position(3))
    #expect(at(1.4, middle + editorLineHeight) == position(4))
    #expect(at(3, middle + editorLineHeight * 2) == TextPosition(endOf: text))
    // Above the viewport is the first line, below it the last.
    #expect(at(0.25, viewport.y - 100) == .start)
    #expect(at(0.25, viewport.maxY + 100) == position(6))

    // With six lines to scroll behind the viewport, the scroll moves the lines under the pointer: two lines up put
    // line 3 under the middle, and the most the content scrolls (three lines up, as an offset past it is cut to)
    // line 4 there.
    let six = "a\nb\nc\nd\ne\nf"
    func positionInSix(_ index: Int) -> TextPosition {
      TextPosition(six.index(six.startIndex, offsetBy: index), in: six)
    }
    func atSix(_ columns: Double, _ y: Double, scroll: Double) -> TextPosition {
      renderer.position(
        forPointer: Point(x: viewport.x + editorCharWidth * columns, y: y), in: six,
        viewport: viewport, scrollOffsetY: scroll, style: style, textMeasurer: measurer)
    }
    #expect(atSix(0.25, middle, scroll: editorLineHeight * 2) == positionInSix(4))
    #expect(atSix(0.25, middle, scroll: 1000) == positionInSix(6))
  }

  @Test
  @MainActor
  func `the scroll keeps the caret's line in view between zero and the most the content scrolls`() {
    let (renderer, measurer, style) = makeRenderer()
    let viewport = Rect(x: 15, y: 25, width: 190, height: 50)
    let text = "a\nb\nc\nd\ne\nf"
    let lineHeight = editorLineHeight
    let most = lineHeight * 6 - viewport.height
    func offset(caretAt index: Int, current: Double) -> Double {
      let caret =
        index == 6
        ? TextPosition(endOf: text)
        : TextPosition(text.index(text.startIndex, offsetBy: index * 2), in: text)
      return renderer.scrollOffsetY(
        keepingCaretVisible: caret, in: text, current: current, viewport: viewport, style: style,
        textMeasurer: measurer)
    }
    // A line in view moves nothing.
    #expect(offset(caretAt: 0, current: 0) == 0)
    #expect(offset(caretAt: 2, current: 10) == 10)
    #expect(offset(caretAt: 3, current: 20) == 20)
    // A line above brings its top to the viewport's top; a line below brings its bottom to the viewport's bottom.
    #expect(offset(caretAt: 0, current: most) == 0)
    #expect(offset(caretAt: 3, current: 0) == lineHeight * 4 - viewport.height)
    #expect(offset(caretAt: 3, current: 10) == lineHeight * 4 - viewport.height)
    #expect(offset(caretAt: 6, current: 0) == most)
    // The offset stays from 0 to the most however far the current one is out.
    #expect(offset(caretAt: 6, current: 1000) == most)
    #expect(offset(caretAt: 0, current: -5) == 0)
  }

  @Test
  @MainActor
  func `light and dark themes, focus, activation and disability change what is drawn`() {
    let (renderer, measurer, _) = makeRenderer()
    let frame = Rect(x: 0, y: 0, width: 200, height: 60)
    let text = "alpha\nbeta"
    let caret = TextPosition(endOf: text)
    func render(_ theme: SequoiaTheme, _ state: ControlState) -> RenderedTextEditor {
      renderer.render(
        text: text, placeholder: "Notes", selection: TextRange(caret, caret), preedit: nil,
        caret: caret,
        scrollOffsetY: 0, state: state, frame: frame, theme: theme, textMeasurer: measurer)
    }
    let focused = ControlState(isFocused: true, appearsActive: true)
    let light = render(.light, focused)
    let dark = render(.dark, focused)
    #expect(light.drawOps.snapshot != dark.drawOps.snapshot)
    #expect(hasFocusRing(in: light.drawOps, color: SequoiaTheme.light.colors.focusRing))
    #expect(hasCaret(in: light.drawOps, color: SequoiaTheme.light.colors.accent))
    #expect(hasFocusRing(in: dark.drawOps, color: SequoiaTheme.dark.colors.focusRing))
    #expect(hasCaret(in: dark.drawOps, color: SequoiaTheme.dark.colors.accent))
    #expect(
      hasSquircleFill(
        in: light.drawOps, rect: frame, color: SequoiaTheme.light.colors.controlBackground))
    #expect(
      hasSquircleFill(
        in: dark.drawOps, rect: frame, color: SequoiaTheme.dark.colors.controlBackground))
    // Two lines of 17 pt in a 50 pt viewport: no scrollbar thumb.
    #expect(thumbRect(in: light.drawOps) == nil)

    // Inactive or disabled: no caret and no focus ring; disabled draws the disabled text color and no actions.
    let inactive = render(.light, ControlState(isFocused: true, appearsActive: false))
    #expect(!hasFocusRing(in: inactive.drawOps, color: SequoiaTheme.light.colors.focusRing))
    #expect(!hasCaret(in: inactive.drawOps, color: SequoiaTheme.light.colors.accent))
    let disabled = render(.light, .disabled)
    #expect(!hasFocusRing(in: disabled.drawOps, color: SequoiaTheme.light.colors.focusRing))
    #expect(!hasCaret(in: disabled.drawOps, color: SequoiaTheme.light.colors.accent))
    #expect(disabled.accessibility.actions.isEmpty)
    #expect(
      textOps(in: disabled.drawOps).allSatisfy {
        $0.color == SequoiaTheme.light.colors.labelDisabled
      })
    #expect(light.accessibility.actions == [.focus, .setValue])
    // The accessibility names the placeholder and holds the whole text with its line breaks.
    #expect(light.accessibility.role == .textField)
    #expect(light.accessibility.label == "Notes")
    #expect(light.accessibility.value == "alpha\nbeta")
    #expect(light.accessibility.bounds == frame)

    // A long text draws the thumb but the same lines in view.
    let long = (0..<20).map { "line \($0)" }.joined(separator: "\n")
    let longEnd = TextPosition(endOf: long)
    let longRendered = renderer.render(
      text: long, placeholder: "", selection: TextRange(longEnd, longEnd), preedit: nil,
      caret: longEnd,
      scrollOffsetY: 0, state: focused, frame: frame, theme: .light, textMeasurer: measurer)
    #expect(thumbRect(in: longRendered.drawOps) == Rect(x: 194, y: 5, width: 4, height: 16))
  }

  private func rects(in ops: [DrawOp], color: Color) -> [Rect] {
    ops.compactMap { op in
      guard case .fillRect(let rect, let fillColor) = op, fillColor == color else { return nil }
      return rect
    }
  }

  /// A measurer that counts the characters of every string it is asked to lay out.
  @MainActor
  private final class CountingMeasurer: TextMeasurer {
    var characters = 0

    func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
      characters += text.utf8.count
      return FixedWidthTextMeasurer().measureMetrics(
        text, style: style, proposedWidth: proposedWidth)
    }
  }

  @Test
  @MainActor
  func
    `a press on a long line measures a logarithmic number of prefixes of it, not one per character`()
    throws
  {
    let measurer = CountingMeasurer()
    let renderer = SequoiaTextEditorRenderer()
    let style = TextStyle(families: SequoiaTheme.light.typography.families, size: 13, color: .black)
    let viewport = Rect(x: 15, y: 25, width: 190, height: 50)
    let line = String(repeating: "a", count: 2_000)
    // The caret stop nearest to the press, at the start of the line, in its middle, near its end and past its end. Each
    // press halves the line's boundaries some eleven times, measuring two prefixes at each halving: under fifty times
    // the line's length, where one measurement per character is a thousand times it.
    let middle = viewport.y + editorLineHeight * 0.5
    let stops: [(columns: Double, stop: Int)] = [
      (0.4, 0), (999.6, 1_000), (1_500, 1_500), (1_999.4, 1_999), (2_400, 2_000),
    ]
    for press in stops {
      measurer.characters = 0
      let pressed = renderer.position(
        forPointer: Point(x: viewport.x + editorCharWidth * press.columns, y: middle), in: line,
        viewport: viewport, scrollOffsetY: 0, style: style, textMeasurer: measurer)
      let stop =
        press.stop == line.count
        ? TextPosition(endOf: line)
        : TextPosition(line.index(line.startIndex, offsetBy: press.stop), in: line)
      #expect(pressed == stop, "pressed at column \(press.columns)")
      #expect(measurer.characters < line.utf8.count * 50, "pressed at column \(press.columns)")
    }
  }

  @Test
  func
    `a caret that is not a place in the text ends the program, naming the byte and what to pass`()
    async
  {
    let result = await #expect(
      processExitsWith: .failure, observing: [\.standardErrorContent]
    ) {
      await MainActor.run {
        // A position of "a", at its end, against a text whose one character is three bytes wide: byte 1 is inside it.
        _ = SequoiaTextEditorRenderer().render(
          text: "中", placeholder: "", selection: TextRange(.start, .start), preedit: nil,
          caret: TextPosition(endOf: "a"), scrollOffsetY: 0, state: .normal,
          frame: Rect(x: 0, y: 0, width: 100, height: 50), theme: .light,
          textMeasurer: FixedWidthTextMeasurer())
      }
    }
    let message = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
    #expect(message.contains("UTF-8 byte 1 of the text, which is not a place in it"))
    #expect(message.contains("TextPosition(_:in:)"))
  }

  private func thumbRect(in ops: [DrawOp]) -> Rect? {
    ops.compactMap { op -> Rect? in
      guard case .fillRoundedRect(let rect, let radius, _) = op,
        radius == SequoiaTextEditorRenderer.scrollbarWidth * 0.5
      else { return nil }
      return rect
    }.first
  }

  /// Whether the scrollbar thumb is drawn as `rect` in `color`: its y is compared to within a rounding error, as its
  /// place on the track is a product of fractions.
  private func hasThumb(in ops: [DrawOp], rect: Rect, color: Color) -> Bool {
    guard let drawn = thumbRect(in: ops) else { return false }
    guard abs(drawn.y - rect.y) < 1e-9, drawn.x == rect.x, drawn.width == rect.width,
      drawn.height == rect.height
    else { return false }
    return ops.contains { op in
      guard case .fillRoundedRect(_, _, let fillColor) = op else { return false }
      return fillColor == color
    }
  }
}
