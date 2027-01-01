import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private func findAccessibilityNode(
  label: String,
  in root: AccessibilityNode
) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width * 0.5, y: rect.y + rect.height * 0.5)
}

private func renderedStrings(in ops: [DrawOp]) -> [String] {
  ops.compactMap { op in
    guard case .text(let value, _, _, _) = op else { return nil }
    return value
  }
}

private func secureDotCount(in ops: [DrawOp]) -> Int {
  let dotDiameter =
    SequoiaTextFieldRenderer.secureDotMetrics(
      fontSize: SequoiaTheme.light.metrics(for: .regular).fontSize
    ).radius * 2
  return ops.filter { op in
    guard case .fillRoundedRect(let rect, let radius, _) = op else { return false }
    return abs(rect.width - dotDiameter) < 1e-6 && abs(rect.height - dotDiameter) < 1e-6
      && abs(radius - dotDiameter * 0.5) < 1e-6
  }.count
}

private func hasFocusRing(in ops: [DrawOp], color: Color) -> Bool {
  ops.contains { op in
    guard case .strokeSquircle(_, _, let lineWidth, let strokeColor) = op else { return false }
    return lineWidth == SequoiaTheme.light.radii.focusRingLineWidth && strokeColor == color
  }
}

@MainActor
struct TextFieldViewsTests {
  @Test func `text field typing, navigation, selection, deletion, and submit`() throws {
    var value = ""
    var submitCount = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextField(
        "Display Name",
        text: Binding(get: { value }, set: { value = $0 })
      )
      .onSubmit { submitCount += 1 }
      .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))

    // Focus by Tab and type characters.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      hasFocusRing(in: graph.drawOps(for: surface), color: SequoiaTheme.light.colors.focusRing))
    #expect(graph.sendTextCommitted(surface: surface, "SwiftUI Sequoia"))
    #expect(value == "SwiftUI Sequoia")

    // Caret/selection navigation: command line start, shift word right, copy.
    #expect(graph.sendKey(surface: surface, .left, modifiers: .command))
    #expect(graph.sendKey(surface: surface, .right, modifiers: [.option, .shift]))
    #expect(graph.performClipboardCopy(surface: surface) == "SwiftUI")

    // Control word jump and shift arrow extension.
    #expect(graph.sendKey(surface: surface, .right, modifiers: .control))
    #expect(graph.sendKey(surface: surface, .left, modifiers: [.shift]))
    #expect(graph.performClipboardCopy(surface: surface) == "a")

    // Home / End with shift selection.
    #expect(graph.sendKey(surface: surface, .home))
    #expect(graph.sendKey(surface: surface, .end, modifiers: .shift))
    #expect(graph.performClipboardCopy(surface: surface) == "SwiftUI Sequoia")

    // Backspace deletes selection; word backward delete via Option and Control.
    #expect(graph.sendKey(surface: surface, .backspace))
    #expect(value == "")
    #expect(graph.sendTextCommitted(surface: surface, "alpha beta gamma"))
    #expect(graph.sendKey(surface: surface, .backspace, modifiers: .option))
    #expect(value == "alpha beta ")
    #expect(graph.sendKey(surface: surface, .backspace, modifiers: .control))
    #expect(value == "alpha ")

    // Forward delete and word forward delete from line start.
    #expect(graph.sendKey(surface: surface, .home))
    #expect(graph.sendKey(surface: surface, .delete))
    #expect(value == "lpha ")
    #expect(graph.sendKey(surface: surface, .delete, modifiers: .option))
    #expect(value == " ")

    // Enter invokes onSubmit; Escape without preedit returns false.
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(submitCount == 1)
    #expect(!graph.sendKey(surface: surface, .escape))

    // Accessibility exposes committed value.
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))
    let node = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Display Name", in: $0) })
    #expect(node.info.role == .textField)
    #expect(node.info.value == " ")
    #expect(node.info.actions == [.focus, .setValue])
  }

  @Test func `text field supports command and control A C V X Z and Shift+Z`() {
    var value = "Sequoia"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextField(
        "Title",
        text: Binding(get: { value }, set: { value = $0 })
      )
      .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(graph.sendKey(surface: surface, .tab))

    // Cmd+A and Cut.
    #expect(graph.sendKey(surface: surface, .a, modifiers: .command))
    #expect(graph.performClipboardCopy(surface: surface) == "Sequoia")
    #expect(graph.performClipboardCut(surface: surface) == "Sequoia")
    #expect(value == "")

    // Cmd+Z undo and Cmd+Shift+Z redo.
    #expect(graph.sendKey(surface: surface, .z, modifiers: .command))
    #expect(value == "Sequoia")
    #expect(graph.sendKey(surface: surface, .z, modifiers: [.command, .shift]))
    #expect(value == "")

    // Paste normalizes newlines to spaces in single-line mode.
    #expect(graph.performClipboardPaste(surface: surface, text: "First\nSecond"))
    #expect(value == "First Second")

    // Ctrl+A, Ctrl+Z, and Ctrl+Shift+Z work equivalently.
    #expect(graph.sendKey(surface: surface, .a, modifiers: .control))
    #expect(graph.performClipboardCopy(surface: surface) == "First Second")
    #expect(graph.sendKey(surface: surface, .z, modifiers: .control))
    #expect(value == "")
    #expect(graph.sendKey(surface: surface, .z, modifiers: [.control, .shift]))
    #expect(value == "First Second")
  }

  @Test func `text field pointer placement, drag selection, multi-click, and external sync`()
    throws
  {
    var value = "Swift Sequoia"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextField(
        "Notes",
        text: Binding(get: { value }, set: { value = $0 })
      )
      .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))
    let bounds = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Notes", in: $0) }?.info.bounds)
    let y = bounds.y + bounds.height * 0.5
    let charWidth = 13.0 * 0.6
    let padding = SequoiaTheme.light.metrics(for: .regular).horizontalPadding
    let originX = bounds.x + padding

    // Single click focuses and places caret at character boundary; drag extends selection.
    _ = graph.sendPointerEvent(
      surface: surface,
      .down(button: .primary, position: Point(x: originX, y: y), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface,
      .move(position: Point(x: originX + charWidth * 5, y: y), timestamp: 0.05))
    _ = graph.sendPointerEvent(
      surface: surface,
      .up(button: .primary, position: Point(x: originX + charWidth * 5, y: y), timestamp: 0.1))
    #expect(graph.performClipboardCopy(surface: surface) == "Swift")

    // Double-click selects word under pointer.
    let wordPoint = Point(x: originX + charWidth * 8, y: y)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: wordPoint, timestamp: 1.0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: wordPoint, timestamp: 1.05))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: wordPoint, timestamp: 1.15))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: wordPoint, timestamp: 1.2))
    #expect(graph.performClipboardCopy(surface: surface) == "Sequoia")

    // Triple-click selects whole line.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: wordPoint, timestamp: 1.3))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: wordPoint, timestamp: 1.35))
    #expect(graph.performClipboardCopy(surface: surface) == "Swift Sequoia")

    // External binding update syncs when no preedit is active.
    value = "Updated"
    let ops = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(renderedStrings(in: ops).contains("Updated"))
    #expect(graph.sendKey(surface: surface, .a, modifiers: .command))
    #expect(graph.performClipboardCopy(surface: surface) == "Updated")
  }

  @Test func `text field handles IME preedit, underline, escape cancel, commit, and caret rect`()
    throws
  {
    var value = "Base"
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TextField(
        "Composer",
        text: Binding(get: { value }, set: { value = $0 })
      )
      .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))

    // Unfocused caret rect is nil.
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)

    #expect(graph.sendKey(surface: surface, .tab))
    let initialCaret = try #require(graph.activeTextInputCaretRect(for: surface))

    // Active preedit renders spliced text without mutating committed binding.
    #expect(graph.sendTextComposing(surface: surface, "kana", selection: nil))
    #expect(value == "Base")
    let composingOps = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(renderedStrings(in: composingOps).contains("Basekana"))
    let composingCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(composingCaret.x > initialCaret.x)

    // External binding mutation does not discard active preedit.
    value = "External"
    let preservedOps = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(renderedStrings(in: preservedOps).contains("Basekana"))

    // Escape cancels preedit without losing committed text.
    #expect(graph.sendKey(surface: surface, .escape))
    value = "Base"
    let cancelledOps = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(renderedStrings(in: cancelledOps).contains("Base"))

    // Preedit followed by commit replaces preedit and updates binding.
    #expect(graph.sendTextComposing(surface: surface, "kan", selection: nil))
    #expect(graph.sendTextCommitted(surface: surface, "漢字"))
    #expect(value == "Base漢字")
    let committedCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(committedCaret.x > initialCaret.x)

    // Inactive window hides activeTextInputCaretRect.
    graph.updateSurfaceEnvironment(surface) { $0.appearsActive = false }
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)
  }

  @Test func `secure field masks output, redacts accessibility, and refuses copy and cut`() throws {
    var secret = ""
    var submitted = false
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SecureField(
        "Password",
        text: Binding(get: { secret }, set: { secret = $0 })
      )
      .onSubmit { submitted = true }
      .frame(width: 240, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendTextCommitted(surface: surface, "TopS3cr3t"))
    #expect(secret == "TopS3cr3t")

    // Masked vector dots in DrawOps (zero bullet glyphs) and redacted accessibility value.
    let ops = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(!ops.snapshot.contains("TopS3cr3t"))
    #expect(!ops.snapshot.contains("•"))
    #expect(secureDotCount(in: ops) == 9)
    let node = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Password", in: $0) })
    #expect(node.info.role == .textField)
    #expect(node.info.label == "Password")
    #expect(node.info.value == nil)

    // Copy and cut are always refused even with selectAll.
    #expect(graph.sendKey(surface: surface, .a, modifiers: .command))
    #expect(graph.performClipboardCopy(surface: surface) == nil)
    #expect(graph.performClipboardCut(surface: surface) == nil)
    #expect(secret == "TopS3cr3t")

    // Paste replaces selection, undo/redo work, and IME preedit stays masked.
    #expect(graph.performClipboardPaste(surface: surface, text: "NewPass"))
    #expect(secret == "NewPass")
    #expect(graph.sendKey(surface: surface, .z, modifiers: .command))
    #expect(secret == "TopS3cr3t")
    #expect(graph.sendKey(surface: surface, .z, modifiers: [.command, .shift]))
    #expect(secret == "NewPass")

    #expect(graph.sendTextComposing(surface: surface, "xyz", selection: nil))
    let composingOps = graph.render(surface: surface, in: Size(width: 280, height: 60))
    #expect(!composingOps.snapshot.contains("xyz"))
    #expect(!composingOps.snapshot.contains("NewPass"))
    #expect(!composingOps.snapshot.contains("•"))
    #expect(secureDotCount(in: composingOps) == 10)
    #expect(graph.sendKey(surface: surface, .escape))

    // Pointer caret placement and activeTextInputCaretRect align to vector dot pitch.
    let bounds = node.info.bounds
    let metrics = SequoiaTheme.light.metrics(for: .regular)
    let dotAdvance = SequoiaTextFieldRenderer.secureDotMetrics(fontSize: metrics.fontSize).advance
    let clickPoint = Point(
      x: bounds.x + metrics.horizontalPadding + dotAdvance * 2,
      y: bounds.y + bounds.height * 0.5)
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: clickPoint, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: clickPoint, timestamp: 0.05))
    #expect(graph.sendTextCommitted(surface: surface, "!"))
    #expect(secret == "Ne!wPass")
    #expect(graph.activeTextInputCaretRect(for: surface) != nil)

    // Enter invokes onSubmit.
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(submitted)

    // Scrolled live SecureField aligns click hit-testing with dot pitch at the scrolled tail.
    var longSecret = "abcdefghij0123456789"
    let narrowGraph = ViewGraph()
    let narrowSurface = narrowGraph.addSurface(
      SecureField(
        "LongPassword",
        text: Binding(get: { longSecret }, set: { longSecret = $0 })
      )
      .frame(width: 80, height: 22)
    )
    _ = narrowGraph.render(surface: narrowSurface, in: Size(width: 120, height: 60))
    let narrowNode = try #require(
      narrowGraph.accessibilityTree(for: narrowSurface)
        .flatMap { findAccessibilityNode(label: "LongPassword", in: $0) })
    #expect(narrowGraph.sendKey(surface: narrowSurface, .tab))
    #expect(narrowGraph.sendKey(surface: narrowSurface, .end))
    let narrowBounds = narrowNode.info.bounds
    let viewportMaxX = narrowBounds.maxX - metrics.horizontalPadding
    let caretWidth = 1.5
    // Click one full dot left of the right-edge caret to insert before the last character ("9").
    let scrolledClick = Point(
      x: viewportMaxX - caretWidth - dotAdvance,
      y: narrowBounds.y + narrowBounds.height * 0.5)
    _ = narrowGraph.sendPointerEvent(
      surface: narrowSurface, .down(button: .primary, position: scrolledClick, timestamp: 1.0))
    _ = narrowGraph.sendPointerEvent(
      surface: narrowSurface, .up(button: .primary, position: scrolledClick, timestamp: 1.05))
    #expect(narrowGraph.sendTextCommitted(surface: narrowSurface, "!"))
    #expect(longSecret == "abcdefghij012345678!9")
  }

  @Test func `search field clear button click, escape cascade, and enter submit`() throws {
    var query = "Sequoia"
    var submittedQuery: String?
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SearchField(
        "Filter",
        text: Binding(get: { query }, set: { query = $0 })
      )
      .onSubmit(of: .search) { submittedQuery = query }
      .frame(width: 220, height: 22)
    )
    _ = graph.render(surface: surface, in: Size(width: 260, height: 60))
    let bounds = try #require(
      graph.accessibilityTree(for: surface)
        .flatMap { findAccessibilityNode(label: "Filter", in: $0) }?.info.bounds)

    let rendered = SequoiaTextFieldRenderer().render(
      label: "Filter",
      text: query,
      placeholder: "Filter",
      selection: TextRange(TextPosition(endOf: query), TextPosition(endOf: query)),
      preedit: nil,
      caret: TextPosition(endOf: query),
      style: .search,
      showsClearButton: true,
      frame: bounds,
      theme: .light,
      textMeasurer: FixedWidthTextMeasurer())
    let clearRect = try #require(rendered.clearButtonRect)
    let clearCenter = center(of: clearRect)

    // Pressing clear button and dragging outside cancels clear.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: clearCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface,
      .move(position: Point(x: bounds.x + 10, y: clearCenter.y), timestamp: 0.05))
    _ = graph.sendPointerEvent(
      surface: surface,
      .up(button: .primary, position: Point(x: bounds.x + 10, y: clearCenter.y), timestamp: 0.1))
    #expect(query == "Sequoia")

    // Clicking inside clear button clears text and syncs binding.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: clearCenter, timestamp: 1.0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: clearCenter, timestamp: 1.05))
    #expect(query == "")

    // Escape cancels preedit first, then clears non-empty text, then returns false when empty.
    #expect(graph.sendTextCommitted(surface: surface, "query"))
    #expect(query == "query")
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(submittedQuery == "query")

    #expect(graph.sendTextComposing(surface: surface, "pre", selection: nil))
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(query == "query")
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(query == "")
    #expect(!graph.sendKey(surface: surface, .escape))
  }

  @Test
  func
    `Enter runs, the innermost first, the onSubmit handlers around a field that take its trigger`()
    throws
  {
    var runs: [String] = []
    var text = ""
    var secret = ""
    var query = ""
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 6) {
        TextField("Name", text: Binding(get: { text }, set: { text = $0 }))
          .onSubmit { runs.append("name inner") }
          .onSubmit(of: .search) { runs.append("name search-only") }
        SecureField("Passcode", text: Binding(get: { secret }, set: { secret = $0 }))
          .onSubmit(of: [.text, .search]) { runs.append("passcode both") }
        SearchField("Find", text: Binding(get: { query }, set: { query = $0 }))
          .onSubmit { runs.append("find text-only") }
          .onSubmit(of: .search) { runs.append("find search") }
      }
      .onSubmit { runs.append("outer") }
      .onSubmit(of: .search) { runs.append("outer search") }
      .frame(width: 240, height: 90)
    )
    _ = graph.render(surface: surface, in: Size(width: 280, height: 120))

    // A text field submits with .text: the handlers on .search alone around it do not run.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(runs == ["name inner", "outer"])

    // A secure field submits with .text too, through a handler taking both triggers.
    runs = []
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(runs == ["passcode both", "outer"])

    // A search field submits with .search alone: the handler on .text alone around it does not run.
    runs = []
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(runs == ["find search", "outer search"])
  }

  @Test func `text field style modifier, light and dark mode, and disabled state`() throws {
    let graph = ViewGraph()
    var bound = "Value"
    let binding = Binding(get: { bound }, set: { bound = $0 })

    let roundedSurface = graph.addSurface(
      TextField("Styled", text: binding)
        .textFieldStyle(.roundedBorder)
        .frame(width: 200, height: 22)
    )
    let plainSurface = graph.addSurface(
      TextField("Styled", text: binding)
        .textFieldStyle(.plain)
        .frame(width: 200, height: 22)
    )
    let darkSurface = graph.addSurface(
      TextField("Styled", text: binding)
        .textFieldStyle(.roundedBorder)
        .sequoiaTheme(.dark)
        .frame(width: 200, height: 22)
    )

    let roundedOps = graph.render(surface: roundedSurface, in: Size(width: 240, height: 60))
    let plainOps = graph.render(surface: plainSurface, in: Size(width: 240, height: 60))
    let darkOps = graph.render(surface: darkSurface, in: Size(width: 240, height: 60))
    #expect(roundedOps.snapshot != plainOps.snapshot)
    #expect(roundedOps.snapshot != darkOps.snapshot)
    #expect(
      !plainOps.contains {
        if case .fillSquircle = $0 { return true }
        return false
      })

    // Disabled fields block focus, text input, clipboard, caret rect, and clear actions.
    var disabledText = "Locked"
    var disabledSecret = "Hidden"
    var disabledSearch = "Query"
    let disabledSurface = graph.addSurface(
      VStack(spacing: 6) {
        TextField(
          "DisabledText",
          text: Binding(get: { disabledText }, set: { disabledText = $0 })
        )
        .disabled(true)
        SecureField(
          "DisabledSecret",
          text: Binding(get: { disabledSecret }, set: { disabledSecret = $0 })
        )
        .disabled(true)
        SearchField(
          "DisabledSearch",
          text: Binding(get: { disabledSearch }, set: { disabledSearch = $0 })
        )
        .disabled(true)
      }
      .frame(width: 220, height: 100)
    )
    _ = graph.render(surface: disabledSurface, in: Size(width: 240, height: 120))
    #expect(!graph.sendKey(surface: disabledSurface, .tab))
    #expect(!graph.sendTextCommitted(surface: disabledSurface, "X"))
    #expect(!graph.sendTextComposing(surface: disabledSurface, "Y", selection: nil))
    #expect(graph.performClipboardCopy(surface: disabledSurface) == nil)
    #expect(graph.performClipboardCut(surface: disabledSurface) == nil)
    #expect(!graph.performClipboardPaste(surface: disabledSurface, text: "Z"))
    #expect(graph.activeTextInputCaretRect(for: disabledSurface) == nil)

    let tree = try #require(graph.accessibilityTree(for: disabledSurface))
    for label in ["DisabledText", "DisabledSecret", "DisabledSearch"] {
      let node = try #require(findAccessibilityNode(label: label, in: tree))
      #expect(node.info.actions.isEmpty)
      let pt = center(of: node.info.bounds)
      _ = graph.sendPointerEvent(
        surface: disabledSurface, .down(button: .primary, position: pt, timestamp: 0))
      _ = graph.sendPointerEvent(
        surface: disabledSurface, .up(button: .primary, position: pt, timestamp: 0.05))
    }
    #expect(graph.focusedID(for: disabledSurface) == nil)
    #expect(disabledText == "Locked")
    #expect(disabledSecret == "Hidden")
    #expect(disabledSearch == "Query")
  }
}
