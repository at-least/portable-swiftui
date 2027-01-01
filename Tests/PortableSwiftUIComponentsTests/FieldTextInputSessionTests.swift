import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

@MainActor
private func fieldNode(label: String, in graph: ViewGraph, surface: SurfaceID) throws
  -> AccessibilityNode
{
  func find(_ node: AccessibilityNode) -> AccessibilityNode? {
    if node.info.label == label { return node }
    for child in node.children {
      if let found = find(child) { return found }
    }
    return nil
  }
  return try #require(graph.accessibilityTree(for: surface).flatMap { find($0) })
}

private func renderedStrings(in ops: [DrawOp]) -> [String] {
  ops.compactMap { op in
    guard case .text(let value, _, _, _) = op else { return nil }
    return value
  }
}

/// A point just inside the text of the field at `node`: a press there places the caret at its start.
private func textStart(in node: AccessibilityNode) -> Point {
  let padding = SequoiaTheme.light.metrics(for: .regular).horizontalPadding
  let bounds = node.info.bounds
  return Point(x: bounds.x + padding + 1, y: bounds.y + bounds.height / 2)
}

@MainActor
struct FieldTextInputSessionTests {
  @Test
  func
    `text field gives its purpose, surrounding text, deletion and composition end to the input method`()
    throws
  {
    var value = "Greet 你好"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextField("Name", text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))

    // Unfocused: no session, and no deletion.
    #expect(graph.activeTextInputSession(for: surface) == nil)
    #expect(!graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 3, afterUTF8: 0))
    #expect(value == "Greet 你好")

    #expect(graph.sendKey(surface: surface, .tab))
    let session = try #require(graph.activeTextInputSession(for: surface))
    #expect(session.purpose == .normal)
    #expect(session.resetToken == 0)
    // The surrounding text is the committed text with the caret and anchor at its end, in UTF-8 bytes (12 for it).
    #expect(
      session.surroundingText
        == TextInputSurroundingText(text: "Greet 你好", cursorUTF8: 12, anchorUTF8: 12))

    // A selection reports its anchor and its caret.
    #expect(graph.sendKey(surface: surface, .left, modifiers: .command))
    #expect(graph.sendKey(surface: surface, .right, modifiers: [.option, .shift]))
    let selected = try #require(graph.activeTextInputSession(for: surface)?.surroundingText)
    #expect(selected.text == "Greet 你好")
    #expect(selected.anchorUTF8 == 0)
    #expect(selected.cursorUTF8 == 5)

    // The input method deletes the selection and what it asked for beside it, whole characters, and the binding follows:
    // "Greet " selected, 2 bytes after it reach into "你", which goes whole with "好" left.
    #expect(graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 0, afterUTF8: 2))
    #expect(value == "好")
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText?.text == "好")
    #expect(graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 100, afterUTF8: 100))
    #expect(value == "")
    #expect(!graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 1, afterUTF8: 1))
    #expect(value == "")

    // The surrounding text follows the committed text; a composition over it is no part of it.
    #expect(graph.sendTextCommitted(surface: surface, "ab"))
    #expect(
      graph.activeTextInputSession(for: surface)?.surroundingText
        == TextInputSurroundingText(text: "ab", cursorUTF8: 2, anchorUTF8: 2))
    #expect(graph.sendTextComposing(surface: surface, "ㄋㄧˇ", selection: nil))
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText?.text == "ab")

    // Focus leaving the field ends its composition; the committed text stays.
    graph.clearFocus(surface: surface)
    let ops = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(renderedStrings(in: ops).contains("ab"))
    #expect(!renderedStrings(in: ops).contains(where: { $0.contains("ㄋㄧˇ") }))
    #expect(value == "ab")
    #expect(graph.activeTextInputSession(for: surface) == nil)
  }

  @Test func `text field counts the compositions its own keys and pointer presses end`() throws {
    var value = "abc"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextField("Notes", text: Binding(get: { value }, set: { value = $0 }))
        .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))
    let node = try fieldNode(label: "Notes", in: graph, surface: surface)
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
    #expect(value == "abc")

    // Navigation, deletion, select-all, undo and Enter keys end it too: each is counted once.
    let endingKeys: [(PrimitiveKey, PrimitiveKeyModifiers)] = [
      (.left, []), (.right, []), (.home, []), (.end, []), (.up, []), (.down, []),
      (.backspace, []), (.delete, []), (.a, [.command]), (.z, [.command]), (.enter, []),
    ]
    var expected: UInt64 = 1
    for (key, modifiers) in endingKeys {
      #expect(graph.sendTextComposing(surface: surface, "ㄋㄧ", selection: nil))
      #expect(graph.sendKey(surface: surface, key, modifiers: modifiers))
      expected += 1
      #expect(try token() == expected, "\(key) ended the composition")
    }
    // Undo with a composition ended the composition alone: the "c" Backspace deleted before it stays deleted.
    #expect(value == "ab")

    // Enter without a composition submits and is not counted.
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(try token() == expected)

    // A pointer press on the field ends the composition: counted, and nothing shows of it.
    #expect(graph.sendTextComposing(surface: surface, "ㄋㄧˇ", selection: nil))
    let point = textStart(in: node)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    #expect(try token() == expected + 1)
    let ops = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(!renderedStrings(in: ops).contains(where: { $0.contains("ㄋ") }))
    // A press with no composition behind it is not counted.
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.05))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0.1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.15))
    #expect(try token() == expected + 1)
  }

  @Test
  func
    `search field gives its purpose and surrounding text, deletes around its selection, and counts its compositions`()
    throws
  {
    var query = "Swift Sequoia"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SearchField("Filter", text: Binding(get: { query }, set: { query = $0 }))
        .frame(width: 220, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 60))
    let node = try fieldNode(label: "Filter", in: graph, surface: surface)

    #expect(graph.sendKey(surface: surface, .tab))
    let session = try #require(graph.activeTextInputSession(for: surface))
    #expect(session.purpose == .search)
    #expect(
      session.surroundingText
        == TextInputSurroundingText(text: "Swift Sequoia", cursorUTF8: 13, anchorUTF8: 13))

    // Deletion of the word before the caret, as the input method asked, and of everything then.
    #expect(graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 7, afterUTF8: 0))
    #expect(query == "Swift ")
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText?.text == "Swift ")
    #expect(graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 100, afterUTF8: 100))
    #expect(query == "")

    // Focus leaving drops the composition and keeps the committed text.
    #expect(graph.sendTextCommitted(surface: surface, "term"))
    #expect(graph.sendTextComposing(surface: surface, "ㄋㄧˇ", selection: nil))
    graph.clearFocus(surface: surface)
    let ops = graph.render(surface: surface, in: Size(width: 260, height: 60))
    #expect(renderedStrings(in: ops).contains("term"))
    #expect(!renderedStrings(in: ops).contains(where: { $0.contains("ㄋㄧˇ") }))
    #expect(query == "term")

    // Back in the field: Escape ends a composition and is counted once.
    #expect(graph.sendKey(surface: surface, .tab))
    var token = try #require(graph.activeTextInputSession(for: surface)?.resetToken)
    #expect(token == 0)
    #expect(graph.sendTextComposing(surface: surface, "pre", selection: nil))
    #expect(graph.sendKey(surface: surface, .escape))
    token = try #require(graph.activeTextInputSession(for: surface)?.resetToken)
    #expect(token == 1)
    #expect(query == "term")

    // The clear button ends a composition and is counted once.
    #expect(graph.sendTextComposing(surface: surface, "pre", selection: nil))
    let rendered = SequoiaTextFieldRenderer().render(
      label: "Filter", text: "term", placeholder: "Filter",
      selection: TextRange(TextPosition(endOf: "term"), TextPosition(endOf: "term")),
      preedit: nil, caret: TextPosition(endOf: "term"), style: .search, showsClearButton: true,
      frame: node.info.bounds, theme: .light, textMeasurer: FixedWidthTextMeasurer())
    let clearRect = try #require(rendered.clearButtonRect)
    let clear = Point(x: clearRect.x + clearRect.width / 2, y: clearRect.y + clearRect.height / 2)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: clear, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: clear, timestamp: 0.05))
    #expect(query == "")
    token = try #require(graph.activeTextInputSession(for: surface)?.resetToken)
    #expect(token == 2)
  }

  @Test func `secure field asks for a password and never gives its text to the input method`()
    throws
  {
    var secret = "TopS3cr3t"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SecureField("Password", text: Binding(get: { secret }, set: { secret = $0 }))
        .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))
    let node = try fieldNode(label: "Password", in: graph, surface: surface)

    #expect(graph.sendKey(surface: surface, .tab))
    let session = try #require(graph.activeTextInputSession(for: surface))
    #expect(session.purpose == .password)
    #expect(session.surroundingText == nil)
    #expect(session.caretRect.width > 0)

    // Typing and composing keep the surrounding text nil; the input method cannot delete around the caret either.
    #expect(graph.sendTextCommitted(surface: surface, "!"))
    #expect(secret == "TopS3cr3t!")
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText == nil)
    #expect(graph.sendTextComposing(surface: surface, "xyz", selection: nil))
    #expect(graph.activeTextInputSession(for: surface)?.surroundingText == nil)
    #expect(!graph.sendDeleteSurroundingText(surface: surface, beforeUTF8: 3, afterUTF8: 3))
    #expect(secret == "TopS3cr3t!")

    // Escape ends the composition and is counted; the committed secret stays.
    #expect(graph.activeTextInputSession(for: surface)?.resetToken == 0)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(graph.activeTextInputSession(for: surface)?.resetToken == 1)
    #expect(secret == "TopS3cr3t!")

    // A pointer press ends the composition and is counted.
    #expect(graph.sendTextComposing(surface: surface, "xyz", selection: nil))
    let point = textStart(in: node)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: point, timestamp: 0))
    #expect(graph.activeTextInputSession(for: surface)?.resetToken == 2)
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: point, timestamp: 0.05))

    // Focus leaving ends the composition without a count: the session goes with the focus, and nothing shows of it.
    #expect(graph.sendTextComposing(surface: surface, "xyz", selection: nil))
    graph.clearFocus(surface: surface)
    #expect(graph.activeTextInputSession(for: surface) == nil)
    let ops = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(!ops.snapshot.contains("xyz"))
    #expect(!ops.snapshot.contains("TopS3cr3t"))
  }
}
