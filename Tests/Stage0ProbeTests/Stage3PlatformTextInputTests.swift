import SwiftOneUI
import TestSupport
import Testing

@testable import SwiftOneUIPlatform

@MainActor
private final class TextInputSpy {
  var keys: [(PrimitiveKey, PrimitiveKeyModifiers)] = []
  var committed: [String] = []
  var composing: [(String, TextRange?)] = []
  var copyPayload: String?
  var cutPayload: String?
  var pasted: [String] = []
  var text = ""
  var preedit = ""
  var handleKeyResult = true
  var handlePasteResult = true
  var copyCalls = 0
  var cutCalls = 0

  var caretOffset: Double {
    Double((text.count + preedit.count) * 8)
  }
}

@MainActor
private struct SpyTextInputControl: CustomPrimitiveView {
  let label: String
  let spy: TextInputSpy

  var isFocusable: Bool { true }
  var acceptsTextInput: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 160, height: 24)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, Color.white)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .textField,
      label: label,
      value: spy.text + spy.preedit,
      bounds: frame,
      actions: [.focus])
  }

  func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    spy.keys.append((key, modifiers))
    return spy.handleKeyResult
  }

  func handleTextCommitted(_ text: String) -> Bool {
    spy.committed.append(text)
    spy.text.append(text)
    spy.preedit = ""
    return true
  }

  func handleTextComposing(_ text: String, selection: TextRange?) -> Bool {
    spy.composing.append((text, selection))
    spy.preedit = text
    return true
  }

  func handleClipboardCopy() -> String? {
    spy.copyCalls += 1
    return spy.copyPayload
  }

  func handleClipboardCut() -> String? {
    spy.cutCalls += 1
    let value = spy.cutPayload
    spy.cutPayload = nil
    return value
  }

  func handleClipboardPaste(_ text: String) -> Bool {
    spy.pasted.append(text)
    if spy.handlePasteResult {
      spy.text.append(text)
    }
    return spy.handlePasteResult
  }

  func textInputCaretRect(
    in frame: Rect,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Rect? {
    Rect(x: frame.x + 4 + spy.caretOffset, y: frame.y + 3, width: 1, height: 18)
  }
}

@MainActor
private struct SpyButtonControl: CustomPrimitiveView {
  let label: String
  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 60, height: 24)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, Color.white)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .button, label: label, value: "", bounds: frame, actions: [.press])
  }
}

private enum SessionCall: Equatable {
  case start(Rect)
  case update(Rect)
  case stop
}

@MainActor
@Suite(.serialized)
struct Stage3PlatformTextInputTests {
  @Test func viewWindowHostMapsAllEditingKeysAndModifiers() {
    let spy = TextInputSpy()
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(SpyTextInputControl(label: "Input", spy: spy))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 60))

    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.0))

    let expectedKeys: [(Key, PrimitiveKey)] = [
      (.space, .space),
      (.enter, .enter),
      (.escape, .escape),
      (.left, .left),
      (.right, .right),
      (.up, .up),
      (.down, .down),
      (.home, .home),
      (.end, .end),
      (.pageUp, .pageUp),
      (.pageDown, .pageDown),
      (.backspace, .backspace),
      (.delete, .delete),
      (.a, .a),
      (.c, .c),
      (.v, .v),
      (.x, .x),
      (.z, .z),
    ]

    for (index, pair) in expectedKeys.enumerated() {
      #expect(
        ViewWindowHost.dispatchEvent(
          .keyDown(pair.0, []),
          to: graph,
          surfaceID: surface,
          timestamp: Double(index + 1) * 0.01))
    }

    #expect(spy.keys.count == expectedKeys.count)
    for (received, expected) in zip(spy.keys, expectedKeys) {
      #expect(received.0 == expected.1)
      #expect(received.1 == [])
    }

    spy.keys.removeAll()
    let modifierCombos: [(KeyModifiers, PrimitiveKeyModifiers)] = [
      ([.shift], [.shift]),
      ([.control], [.control]),
      ([.option], [.option]),
      ([.command], [.command]),
      ([.control, .shift], [.control, .shift]),
      ([.option, .command, .shift], [.option, .command, .shift]),
    ]
    for combo in modifierCombos {
      #expect(
        ViewWindowHost.dispatchEvent(
          .keyDown(.a, combo.0), to: graph, surfaceID: surface, timestamp: 1.0))
    }
    #expect(spy.keys.map(\.0) == Array(repeating: .a, count: modifierCombos.count))
    #expect(spy.keys.map(\.1) == modifierCombos.map(\.1))
  }

  @Test func viewWindowHostForwardsTextCommittedAndTextComposing() throws {
    let spy = TextInputSpy()
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(SpyTextInputControl(label: "Editor", spy: spy))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 60))

    // Unfocused events are rejected.
    #expect(
      !ViewWindowHost.dispatchEvent(
        .textCommitted("draft"), to: graph, surfaceID: surface, timestamp: 0.0))
    #expect(
      !ViewWindowHost.dispatchEvent(
        .textComposing("ni", selection: nil), to: graph, surfaceID: surface, timestamp: 0.01))

    // Focus the text input and deliver composition + commit events.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.02))

    let preedit = "nihao"
    let start = try TextPosition(ScalarOffset(2), in: preedit)
    let end = try TextPosition(ScalarOffset(5), in: preedit)
    let selection = TextRange(start, end)

    #expect(
      ViewWindowHost.dispatchEvent(
        .textComposing(preedit, selection: selection),
        to: graph,
        surfaceID: surface,
        timestamp: 0.03))
    #expect(
      ViewWindowHost.dispatchEvent(
        .textComposing("", selection: nil), to: graph, surfaceID: surface, timestamp: 0.04))
    #expect(
      ViewWindowHost.dispatchEvent(
        .textCommitted("world"), to: graph, surfaceID: surface, timestamp: 0.05))

    #expect(spy.composing.count == 2)
    #expect(spy.composing[0].0 == preedit)
    #expect(spy.composing[0].1 == selection)
    #expect(spy.composing[1].0 == "")
    #expect(spy.composing[1].1 == nil)
    #expect(spy.committed == ["world"])
    #expect(spy.text == "world")
  }

  @Test func viewWindowHostRoutesClipboardShortcutsViaInjectableClosures() {
    let spy = TextInputSpy()
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(SpyTextInputControl(label: "Field", spy: spy))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 60))

    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.0))

    var clipboard = ""
    let read: () -> String = { clipboard }
    let write: (String) -> Void = { clipboard = $0 }

    // Ctrl+C copies when handleClipboardCopy returns text and does not invoke handleKey.
    spy.copyPayload = "copied-ctrl"
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.c, [.control]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.1,
        readClipboard: read,
        writeClipboard: write))
    #expect(clipboard == "copied-ctrl")
    #expect(spy.copyCalls == 1)
    #expect(spy.keys.isEmpty)

    // Command+C also triggers copy.
    spy.copyPayload = "copied-cmd"
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.c, [.command]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.2,
        readClipboard: read,
        writeClipboard: write))
    #expect(clipboard == "copied-cmd")
    #expect(spy.copyCalls == 2)

    // Ctrl+X cuts once, then falls back to handleKey when nothing remains to cut.
    spy.cutPayload = "cut-text"
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.x, [.control]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.3,
        readClipboard: read,
        writeClipboard: write))
    #expect(clipboard == "cut-text")
    #expect(spy.cutCalls == 1)
    #expect(spy.keys.isEmpty)

    spy.handleKeyResult = false
    #expect(
      !ViewWindowHost.dispatchEvent(
        .keyDown(.x, [.control]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.4,
        readClipboard: read,
        writeClipboard: write))
    #expect(spy.cutCalls == 2)
    #expect(spy.keys.count == 1)
    #expect(spy.keys[0].0 == .x)
    #expect(spy.keys[0].1 == [.control])

    // Empty clipboard does not invoke handleClipboardPaste.
    clipboard = ""
    #expect(
      !ViewWindowHost.dispatchEvent(
        .keyDown(.v, [.control]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.5,
        readClipboard: read,
        writeClipboard: write))
    #expect(spy.pasted.isEmpty)

    // Non-empty clipboard pastes for both Ctrl+V and Command+V.
    clipboard = "alpha"
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.v, [.control]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.6,
        readClipboard: read,
        writeClipboard: write))
    clipboard = "beta"
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.v, [.command]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.7,
        readClipboard: read,
        writeClipboard: write))
    #expect(spy.pasted == ["alpha", "beta"])

    // Ctrl+Shift+C and Ctrl+Option+V bypass clipboard interception and reach handleKey.
    spy.keys.removeAll()
    spy.handleKeyResult = true
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.c, [.control, .shift]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.8,
        readClipboard: read,
        writeClipboard: write))
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.v, [.control, .option]),
        to: graph,
        surfaceID: surface,
        timestamp: 0.9,
        readClipboard: read,
        writeClipboard: write))
    #expect(spy.copyCalls == 2)
    #expect(spy.pasted == ["alpha", "beta"])
    #expect(spy.keys.count == 2)
    #expect(spy.keys[0].0 == .c)
    #expect(spy.keys[0].1 == [.control, .shift])
    #expect(spy.keys[1].0 == .v)
    #expect(spy.keys[1].1 == [.control, .option])
  }

  @Test func syncTextInputTracksStartCaretUpdateAndStopTransitions() throws {
    let spy = TextInputSpy()
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let root = HStack(spacing: 8) {
      SpyTextInputControl(label: "Name", spy: spy)
      SpyButtonControl(label: "Next")
    }
    let surface = graph.addSurface(root)
    _ = graph.render(surface: surface, in: Size(width: 260, height: 60))

    var isStarted = false
    var lastCaret: Rect?
    var calls: [SessionCall] = []

    func sync(overrideCaret: Rect?? = nil) {
      let caret = overrideCaret ?? graph.activeTextInputCaretRect(for: surface)
      ViewWindowHost.syncTextInput(
        caret: caret,
        isStarted: &isStarted,
        lastReportedCaret: &lastCaret,
        start: { calls.append(.start($0)) },
        updateCaret: { calls.append(.update($0)) },
        stop: { calls.append(.stop) })
    }

    // Initially unfocused: no session started.
    sync()
    #expect(calls.isEmpty)
    #expect(!isStarted)
    #expect(lastCaret == nil)

    // Focus the text input via Tab -> starts IME session with initial caret.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.0))
    let initialCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    sync()
    #expect(calls == [.start(initialCaret)])
    #expect(isStarted)
    #expect(lastCaret == initialCaret)

    // Re-syncing with the same caret emits nothing.
    sync()
    #expect(calls.count == 1)

    // Editing committed text moves the caret -> emits update.
    #expect(
      ViewWindowHost.dispatchEvent(
        .textCommitted("ab"), to: graph, surfaceID: surface, timestamp: 0.1))
    let afterCommitCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(afterCommitCaret.x > initialCaret.x)
    sync()
    #expect(calls == [.start(initialCaret), .update(afterCommitCaret)])

    // Active composition also moves the caret -> emits update.
    #expect(
      ViewWindowHost.dispatchEvent(
        .textComposing("zu", selection: nil), to: graph, surfaceID: surface, timestamp: 0.2))
    let afterComposingCaret = try #require(graph.activeTextInputCaretRect(for: surface))
    #expect(afterComposingCaret.x > afterCommitCaret.x)
    sync()
    #expect(
      calls == [
        .start(initialCaret),
        .update(afterCommitCaret),
        .update(afterComposingCaret),
      ])

    // Losing window activation stops the IME session; duplicate syncs stay silent.
    #expect(
      ViewWindowHost.dispatchEvent(
        .focusChanged(false), to: graph, surfaceID: surface, timestamp: 0.3))
    sync()
    sync()
    #expect(calls.last == .stop)
    #expect(calls.count == 4)
    #expect(!isStarted)
    #expect(lastCaret == nil)

    // Regaining window activation restarts the session with the current caret.
    #expect(
      ViewWindowHost.dispatchEvent(
        .focusChanged(true), to: graph, surfaceID: surface, timestamp: 0.4))
    sync()
    #expect(calls.count == 5)
    #expect(calls.last == .start(afterComposingCaret))
    #expect(isStarted)

    // Moving focus to the non-text button stops the session.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.5))
    sync()
    #expect(calls.count == 6)
    #expect(calls.last == .stop)
    #expect(!isStarted)

    // Shift+Tab back to the text input restarts, then close (nil caret) stops.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, [.shift]), to: graph, surfaceID: surface, timestamp: 0.6))
    sync()
    #expect(calls.count == 7)
    #expect(calls.last == .start(afterComposingCaret))
    sync(overrideCaret: .some(nil))
    #expect(calls.count == 8)
    #expect(calls.last == .stop)
    #expect(!isStarted)
    #expect(lastCaret == nil)
  }
}
