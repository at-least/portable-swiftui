import SwiftOneUI
import Testing

@MainActor
private final class TextRoutingLog {
  var keys: [(PrimitiveKey, PrimitiveKeyModifiers)] = []
  var committedTexts: [String] = []
  var composingUpdates: [(String, TextRange?)] = []
  var pastedTexts: [String] = []
  var copyPayload: String? = "copied"
  var cutPayload: String? = "cut"
  var caretOffset = Point(x: 12, y: 4)
  var caretSize = Size(width: 2, height: 16)
}

@MainActor
private struct TestTextInputPrimitive: CustomPrimitiveView {
  let label: String
  let width: Double
  let height: Double
  let log: TextRoutingLog

  var isFocusable: Bool { true }
  var acceptsTextInput: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: width, height: height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, interaction.isFocused ? .blue : .secondary)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .textField,
      label: label,
      value: interaction.isFocused ? "focused" : "idle",
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.focus])
  }

  func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    log.keys.append((key, modifiers))
    return true
  }

  func handleTextCommitted(_ text: String) -> Bool {
    log.committedTexts.append(text)
    return true
  }

  func handleTextComposing(_ text: String, selection: TextRange?) -> Bool {
    log.composingUpdates.append((text, selection))
    return true
  }

  func handleClipboardCopy() -> String? {
    log.copyPayload
  }

  func handleClipboardCut() -> String? {
    let payload = log.cutPayload
    log.cutPayload = nil
    return payload
  }

  func handleClipboardPaste(_ text: String) -> Bool {
    log.pastedTexts.append(text)
    return true
  }

  func textInputCaretRect(
    in frame: Rect,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Rect? {
    Rect(
      x: frame.x + log.caretOffset.x,
      y: frame.y + log.caretOffset.y,
      width: log.caretSize.width,
      height: log.caretSize.height)
  }
}

@MainActor
private struct TestLegacyButtonPrimitive: CustomPrimitiveView {
  let label: String
  var legacyKeys: ((PrimitiveKey, Bool) -> Void)?

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 80, height: 28)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .secondary)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .button, label: label, value: nil, bounds: frame, actions: [.press])
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    legacyKeys?(key, shift)
    return key == .space || key == .enter
  }
}

@MainActor
private struct TestClipboardOnlyPrimitive: CustomPrimitiveView {
  let label: String
  let copiedText: String

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 80, height: 28)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .white)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .staticText, label: label, value: nil, bounds: frame, actions: [.focus])
  }

  func handleClipboardCopy() -> String? { copiedText }
}

private func findNode(label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label: label, in: child) { return found }
  }
  return nil
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

@MainActor
struct Stage3TextRoutingTests {
  @Test func `click focuses text input, non-text and disabled preserve focus, background blurs`()
    throws
  {
    let log = TextRoutingLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 12) {
        TestTextInputPrimitive(label: "Name", width: 120, height: 28, log: log)
        TestLegacyButtonPrimitive(label: "Apply")
        TestTextInputPrimitive(
          label: "DisabledField", width: 120, height: 28, log: TextRoutingLog()
        )
        .disabled(true)
      }
    )
    _ = graph.render(surface: surface, in: Size(width: 300, height: 200))

    let nameBounds = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Name", in: $0) }?.info.bounds
    )
    let applyBounds = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Apply", in: $0) }?.info
        .bounds)
    let disabledBounds = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "DisabledField", in: $0) }?
        .info.bounds)
    let emptyPoint = Point(x: 290, y: 190)

    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)

    // Primary click on enabled text input focuses it.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center(of: nameBounds), timestamp: 0))
    let nameID = try #require(graph.focusedID(for: surface))
    #expect(
      graph.activeTextInputCaretRect(for: surface)
        == Rect(x: nameBounds.x + 12, y: nameBounds.y + 4, width: 2, height: 16))

    // Clicking an enabled non-text-input control preserves current focus.
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: center(of: nameBounds), timestamp: 0.05))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center(of: applyBounds), timestamp: 0.1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: center(of: applyBounds), timestamp: 0.15))
    #expect(graph.focusedID(for: surface) == nameID)

    // Clicking a disabled control preserves current focus.
    _ = graph.sendPointerEvent(
      surface: surface,
      .down(button: .primary, position: center(of: disabledBounds), timestamp: 0.2))
    _ = graph.sendPointerEvent(
      surface: surface,
      .up(button: .primary, position: center(of: disabledBounds), timestamp: 0.25))
    #expect(graph.focusedID(for: surface) == nameID)

    // Clicking empty background clears focus and hides the active caret rect.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: emptyPoint, timestamp: 0.3))
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)
  }

  @Test func `secondary click does not focus or blur`() throws {
    let log = TextRoutingLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TestTextInputPrimitive(label: "Notes", width: 120, height: 28, log: log)
    )
    _ = graph.render(surface: surface, in: Size(width: 240, height: 120))
    let bounds = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Notes", in: $0) }?.info
        .bounds)

    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: center(of: bounds), timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .secondary, position: center(of: bounds), timestamp: 0.05))
    #expect(graph.focusedID(for: surface) == nil)

    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: center(of: bounds), timestamp: 0.1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: center(of: bounds), timestamp: 0.15))
    let focusedID = graph.focusedID(for: surface)
    #expect(focusedID != nil)

    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .secondary, position: Point(x: 230, y: 110), timestamp: 0.2))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .secondary, position: Point(x: 230, y: 110), timestamp: 0.25))
    #expect(graph.focusedID(for: surface) == focusedID)
  }

  @Test func `sendKey routes modifiers and keeps legacy shift forwarding intact`() {
    let fieldLog = TextRoutingLog()
    var legacyReceived: [(PrimitiveKey, Bool)] = []

    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 8) {
        TestTextInputPrimitive(label: "Field", width: 120, height: 28, log: fieldLog)
        TestLegacyButtonPrimitive(label: "Legacy") { key, shift in
          legacyReceived.append((key, shift))
        }
      }
    )
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))

    // Tab focuses Field.
    #expect(graph.sendKey(surface: surface, .tab, modifiers: []))
    #expect(graph.sendKey(surface: surface, .a, modifiers: [.command]))
    #expect(graph.sendKey(surface: surface, .c, modifiers: [.control]))
    #expect(graph.sendKey(surface: surface, .v, modifiers: [.control, .shift]))
    #expect(graph.sendKey(surface: surface, .x, modifiers: [.option]))
    #expect(graph.sendKey(surface: surface, .z, modifiers: [.command, .shift]))
    #expect(graph.sendKey(surface: surface, .backspace, modifiers: []))
    #expect(graph.sendKey(surface: surface, .delete, modifiers: [.option]))
    #expect(graph.sendKey(surface: surface, .pageUp, modifiers: [.shift]))
    #expect(graph.sendKey(surface: surface, .pageDown, modifiers: []))

    #expect(fieldLog.keys.count == 9)
    #expect(fieldLog.keys[0] == (.a, [.command]))
    #expect(fieldLog.keys[1] == (.c, [.control]))
    #expect(fieldLog.keys[2] == (.v, [.control, .shift]))
    #expect(fieldLog.keys[3] == (.x, [.option]))
    #expect(fieldLog.keys[4] == (.z, [.command, .shift]))
    #expect(fieldLog.keys[5] == (.backspace, []))
    #expect(fieldLog.keys[6] == (.delete, [.option]))
    #expect(fieldLog.keys[7] == (.pageUp, [.shift]))
    #expect(fieldLog.keys[8] == (.pageDown, []))

    // Tab moves to Legacy; modifiers forward shift flag to handleKey(_:shift:).
    #expect(graph.sendKey(surface: surface, .tab, modifiers: []))
    #expect(graph.sendKey(surface: surface, .enter, modifiers: [.control, .shift]))
    #expect(!graph.sendKey(surface: surface, .backspace, modifiers: [.option]))
    #expect(legacyReceived.count == 2)
    #expect(legacyReceived[0] == (.enter, true))
    #expect(legacyReceived[1] == (.backspace, false))

    // Shift-Tab wraps back to Field.
    #expect(graph.sendKey(surface: surface, .tab, modifiers: [.shift]))
    #expect(graph.sendKey(surface: surface, .left, shift: true))
    #expect(fieldLog.keys.last?.0 == .left)
    #expect(fieldLog.keys.last?.1 == [.shift])
  }

  @Test func `text committed, composing, and clipboard route only to eligible focused primitives`()
    throws
  {
    let log = TextRoutingLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 8) {
        TestTextInputPrimitive(label: "Editor", width: 120, height: 28, log: log)
        TestClipboardOnlyPrimitive(label: "ReadOnly", copiedText: "summary")
      }
    )
    _ = graph.render(surface: surface, in: Size(width: 240, height: 120))

    // Nothing focused: all routing returns false / nil.
    #expect(!graph.sendTextCommitted(surface: surface, "ignored"))
    #expect(!graph.sendTextComposing(surface: surface, "pre", selection: nil))
    #expect(graph.performClipboardCopy(surface: surface) == nil)
    #expect(graph.performClipboardCut(surface: surface) == nil)
    #expect(!graph.performClipboardPaste(surface: surface, text: "ignored"))

    // Focus Editor via Tab.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendTextCommitted(surface: surface, "abc"))

    let selection = TextRange(
      try TextPosition(UTF16Offset(1), in: "ni"),
      try TextPosition(UTF16Offset(2), in: "ni"))
    #expect(graph.sendTextComposing(surface: surface, "ni", selection: selection))
    #expect(graph.sendTextComposing(surface: surface, "", selection: nil))

    #expect(graph.performClipboardCopy(surface: surface) == "copied")
    #expect(graph.performClipboardCut(surface: surface) == "cut")
    #expect(graph.performClipboardCut(surface: surface) == nil)
    #expect(graph.performClipboardPaste(surface: surface, text: "pasted"))

    #expect(log.committedTexts == ["abc"])
    #expect(log.composingUpdates.count == 2)
    #expect(log.composingUpdates[0].0 == "ni")
    #expect(log.composingUpdates[0].1 == selection)
    #expect(log.composingUpdates[1].0 == "")
    #expect(log.composingUpdates[1].1 == nil)
    #expect(log.pastedTexts == ["pasted"])

    // Move focus to ReadOnly (acceptsTextInput == false, implements handleClipboardCopy).
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(!graph.sendTextCommitted(surface: surface, "blocked"))
    #expect(!graph.sendTextComposing(surface: surface, "blocked", selection: nil))
    #expect(graph.performClipboardCopy(surface: surface) == "summary")
    #expect(graph.performClipboardCut(surface: surface) == nil)
    #expect(!graph.performClipboardPaste(surface: surface, text: "blocked"))
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)
  }

  @Test func `activeTextInputCaretRect requires active surface and focused text input`() throws {
    let log = TextRoutingLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      TestTextInputPrimitive(label: "Input", width: 140, height: 30, log: log)
    )
    _ = graph.render(surface: surface, in: Size(width: 240, height: 100))
    let bounds = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Input", in: $0) }?.info
        .bounds)
    let expectedCaret = Rect(
      x: bounds.x + log.caretOffset.x,
      y: bounds.y + log.caretOffset.y,
      width: log.caretSize.width,
      height: log.caretSize.height)

    // Unfocused: nil.
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)

    // Focused & active: returns caret rect in surface content coordinates.
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.activeTextInputCaretRect(for: surface) == expectedCaret)

    // Inactive window suppresses caret rect while keeping logical focus.
    graph.updateSurfaceEnvironment(surface) { $0.appearsActive = false }
    #expect(graph.focusedID(for: surface) != nil)
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)

    // Reactivating restores caret rect.
    graph.updateSurfaceEnvironment(surface) { $0.appearsActive = true }
    #expect(graph.activeTextInputCaretRect(for: surface) == expectedCaret)

    // Removing the surface returns nil.
    graph.removeSurface(surface)
    #expect(graph.activeTextInputCaretRect(for: surface) == nil)
  }
}
