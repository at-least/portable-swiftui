import PortableSwiftUI
import PortableSwiftUIComponents
import TestSupport
import Testing

@testable import PortableSwiftUIPlatform

@MainActor
private final class Log {
  var events: [String] = []
  var name = ""
  var clipboard = ""
  /// Runs inside the next `onKeyPress` of `ReentrantField`, as an event that reaches the host during one does.
  var duringPress: (() -> Void)?
}

private struct ReentrantField: View {
  var log: Log

  var body: some View {
    TextField("Name", text: Binding(get: { log.name }, set: { log.name = $0 }))
      .onKeyPress("a") {
        runDuringPress()
        return .handled
      }
      .onKeyPress("b") {
        runDuringPress()
        return .ignored
      }
  }

  private func runDuringPress() {
    let action = log.duringPress
    log.duringPress = nil
    action?()
  }
}

private struct Commands: View {
  var log: Log

  var body: some View {
    VStack(spacing: 0) {
      Button("Save") { log.events.append("save") }
        .keyboardShortcut("s", modifiers: .command)
      Button("Nine") { log.events.append("nine") }
        .keyboardShortcut("9", modifiers: [.command, .shift])
      Button("Done") { log.events.append("done") }
        .keyboardShortcut(.defaultAction)
      Button("Cancel") { log.events.append("cancel") }
        .keyboardShortcut(.cancelAction)
    }
  }
}

private struct Presses: View {
  var log: Log
  var result: KeyPress.Result

  var body: some View {
    Button("Row") { log.events.append("row") }
      .onKeyPress(phases: [.down, .up]) { press in
        let phase = press.phase == .up ? "up" : "down"
        log.events.append("\(phase) \(press.characters) \(press.modifiers.rawValue)")
        return result
      }
  }
}

private struct ExitAndDelete: View {
  var log: Log

  var body: some View {
    Button("Row") { log.events.append("row") }
      .onExitCommand { log.events.append("exit") }
      .onDeleteCommand { log.events.append("delete") }
  }
}

private struct InterceptedField: View {
  var log: Log

  var body: some View {
    TextField("Name", text: Binding(get: { log.name }, set: { log.name = $0 }))
      .onKeyPress("a") {
        log.events.append("kept a")
        return .handled
      }
  }
}

private struct EditingForm: View {
  var log: Log

  var body: some View {
    VStack(spacing: 0) {
      TextField("Name", text: Binding(get: { log.name }, set: { log.name = $0 }))
      Button("Letter") { log.events.append("letter") }
        .keyboardShortcut("n", modifiers: [])
      Button("Select") { log.events.append("shortcut a") }
        .keyboardShortcut("a")
      Button("Copy") { log.events.append("shortcut c") }
        .keyboardShortcut("c")
      Button("Done") { log.events.append("done") }
        .keyboardShortcut(.defaultAction)
    }
    .onDeleteCommand { log.events.append("delete command") }
  }
}

private struct ClipboardShortcuts: View {
  var log: Log

  var body: some View {
    VStack(spacing: 0) {
      Button("Copy") { log.events.append("shortcut c") }
        .keyboardShortcut("c")
      Button("Cut") { log.events.append("shortcut x") }
        .keyboardShortcut("x")
      Button("Paste") { log.events.append("shortcut v") }
        .keyboardShortcut("v")
      Button("Control Copy") { log.events.append("control c") }
        .keyboardShortcut("c", modifiers: .control)
      Button("Control Cut") { log.events.append("control x") }
        .keyboardShortcut("x", modifiers: .control)
      Button("Control Paste") { log.events.append("control v") }
        .keyboardShortcut("v", modifiers: .control)
    }
  }
}

private struct ClipboardForm: View {
  var log: Log

  var body: some View {
    VStack(spacing: 0) {
      TextField("Name", text: Binding(get: { log.name }, set: { log.name = $0 }))
      SecureField("Password", text: Binding(get: { log.name }, set: { log.name = $0 }))
      ClipboardShortcuts(log: log)
    }
  }
}

/// One rendered surface, driven by window events alone, as `ViewWindowHost.handleEvent` drives its own.
@MainActor
private struct Host {
  let log: Log
  let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
  let surface: SurfaceID
  private let keptPress = ViewWindowHost.KeptKeyPress()

  init<Content: View>(_ log: Log, _ root: Content) {
    self.log = log
    self.surface = graph.addSurface(root)
    render()
  }

  func render() {
    _ = graph.render(surface: surface, in: Size(width: 240, height: 200))
  }

  @discardableResult
  func send(_ event: WindowEvent, setCursor: (CursorShape) -> Void = { _ in }) -> Bool {
    let handled = ViewWindowHost.dispatchEvent(
      event, to: graph, surfaceID: surface, timestamp: 0.0,
      readClipboard: { log.clipboard }, writeClipboard: { log.clipboard = $0 },
      setCursor: setCursor, keptPress: keptPress)
    render()
    return handled
  }

  @discardableResult
  func down(_ key: Key, _ modifiers: KeyModifiers = []) -> Bool {
    send(.keyDown(key, modifiers))
  }

  @discardableResult
  func up(_ key: Key, _ modifiers: KeyModifiers = []) -> Bool {
    send(.keyUp(key, modifiers))
  }
}

@MainActor
@Suite struct HostKeyPressRoutingTests {
  @Test func aCommandShortcutRunsOnceOnTheKeyGoingDownAndNotOnItsRelease() {
    let log = Log()
    let host = Host(log, Commands(log: log))

    #expect(!host.down(.s))
    #expect(host.down(.s, [.command]))
    #expect(!host.up(.s, [.command]))
    #expect(host.down(.digit9, [.command, .shift]))
    #expect(log.events == ["save", "nine"])
  }

  @Test func returnRunsTheDefaultActionAndEscapeTheCancelAction() {
    let log = Log()
    let host = Host(log, Commands(log: log))

    #expect(host.down(.enter))
    #expect(!host.up(.enter))
    #expect(host.down(.escape))
    #expect(!host.up(.escape))
    #expect(log.events == ["done", "cancel"])
  }

  @Test func onKeyPressIsToldOfTheKeyGoingDownAndComingUp() {
    let log = Log()
    let host = Host(log, Presses(log: log, result: .handled))
    host.down(.tab)
    host.up(.tab)
    log.events = []

    #expect(host.down(.k))
    #expect(host.up(.k))
    #expect(host.down(.k, [.shift]))
    #expect(host.down(.space))
    let shift = EventModifiers.shift.rawValue
    #expect(log.events == ["down k 0", "up k 0", "down K \(shift)", "down   0"])
  }

  @Test func anIgnoredPressReachesTheFocusedControlOnceAndItsReleaseDoesNot() {
    let log = Log()
    let host = Host(log, Presses(log: log, result: .ignored))
    host.down(.tab)
    log.events = []

    #expect(host.down(.space))
    #expect(!host.up(.space))
    #expect(log.events == ["down   0", "row", "up   0"])
  }

  @Test func escapeRunsTheExitCommandAndBothDeleteKeysTheDeleteCommandOnce() {
    let log = Log()
    let host = Host(log, ExitAndDelete(log: log))
    host.down(.tab)

    for key in [Key.escape, .backspace, .delete] {
      #expect(host.down(key))
      #expect(!host.up(key))
    }
    #expect(log.events == ["exit", "delete", "delete"])
  }

  @Test func aFocusedTextFieldKeepsItsEditingKeysAndClipboardShortcuts() {
    let log = Log()
    let host = Host(log, EditingForm(log: log))
    host.down(.tab)
    host.send(.textCommitted("note"))
    #expect(log.name == "note")

    // A key that types, and the field's own editing keys, run no shortcut and no delete command.
    #expect(!host.down(.n))
    #expect(host.down(.backspace))
    #expect(log.name == "not")

    for modifier in [KeyModifiers.command, .control] {
      log.clipboard = ""
      #expect(host.down(.a, modifier))
      #expect(host.down(.c, modifier))
      #expect(log.clipboard == "not")
      #expect(host.down(.x, modifier))
      #expect(log.name == "")
      #expect(host.down(.v, modifier))
      #expect(log.name == "not")
      #expect(!host.up(.v, modifier))
      #expect(log.name == "not")
    }
    #expect(log.events == [])

    #expect(host.down(.enter))
    #expect(log.events == [])
  }

  @Test func aClipboardShortcutWithNothingToCopyOrPasteStaysWithTheFocusedField() {
    let log = Log()
    let host = Host(log, ClipboardForm(log: log))

    // The text field, and then the secure field, both empty, as the clipboard is.
    for _ in 0..<2 {
      host.down(.tab)
      for modifier in [KeyModifiers.command, .control] {
        for key in [Key.c, .x, .v] {
          host.down(key, modifier)
          host.up(key, modifier)
        }
      }
    }
    #expect(log.events == [])
    #expect(log.name == "")
  }

  @Test func aClipboardShortcutWithNoFocusedTextInputRunsItsButton() {
    let log = Log()
    let host = Host(log, ClipboardShortcuts(log: log))

    for modifier in [KeyModifiers.command, .control] {
      for key in [Key.c, .x, .v] {
        #expect(host.down(key, modifier))
      }
    }
    #expect(
      log.events == [
        "shortcut c", "shortcut x", "shortcut v", "control c", "control x", "control v",
      ])
  }

  @Test func aPressThatOnKeyPressKeepsTypesNothingIntoTheFocusedField() {
    let log = Log()
    let host = Host(log, InterceptedField(log: log))
    host.down(.tab)

    // The events of one press that types, as both keyboards send them, and of its repeat.
    for _ in 0..<2 {
      #expect(host.down(.a))
      #expect(!host.send(.textCommitted("a")))
    }
    host.up(.a)
    #expect(log.name == "")
    #expect(log.events == ["kept a", "kept a"])

    #expect(!host.down(.b))
    #expect(host.send(.textCommitted("b")))
    #expect(log.name == "b")
  }

  @Test func onlyTheTextOfAKeptPressIsDropped() {
    let log = Log()
    let host = Host(log, InterceptedField(log: log))
    host.down(.tab)

    // A kept press whose text never came does not outlast its release.
    #expect(host.down(.a))
    host.up(.a)
    #expect(host.send(.textCommitted("ime")))
    // A kept press under Control or Command types nothing, so a text before its release is another key's.
    for modifier in [KeyModifiers.control, .command] {
      #expect(host.down(.a, [modifier]))
      #expect(host.send(.textCommitted(",")))
      host.up(.a, [modifier])
    }
    // A key the field takes types nothing, so a key typed before its release, one that is no `Key`, keeps its text.
    #expect(host.down(.backspace))
    #expect(host.send(.textCommitted(".")))
    #expect(log.name == "ime,.")
  }

  /// An event can reach a host while it handles another, as Win32 delivers sent messages: here from `setCursor`,
  /// which a move calls.
  @Test func anEventHandledInsideAnotherSharesTheKeptPress() {
    let log = Log()
    let host = Host(log, InterceptedField(log: log))
    host.down(.tab)
    let move = WindowEvent.pointerMoved(Point(x: 120, y: 100))

    // The kept press's own text arrives during the move, and the next text is another key's.
    #expect(host.down(.a))
    host.send(move, setCursor: { _ in host.send(.textCommitted("a")) })
    host.send(.textCommitted("b"))
    #expect(log.name == "b")

    // A press that is kept arrives during the move, and its text after it.
    host.send(move, setCursor: { _ in host.down(.a) })
    host.send(.textCommitted("a"))
    #expect(log.name == "b")
  }

  /// A handler that runs a modal loop: the focus leaves and comes back before it returns, so the text of its own press
  /// has been delivered by then.
  @Test func aFocusThatLeavesAndReturnsDuringAPressLeavesTheNextTextAlone() {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = {
      host.send(.focusChanged(false))
      host.send(.focusChanged(true))
    }
    #expect(host.down(.a))
    #expect(host.send(.textCommitted("x")))
    #expect(log.name == "x")
  }

  /// A handler that shows another window: the focus leaves, and the text of its own press is still queued.
  @Test func aFocusThatOnlyLeavesDuringAPressStillDropsItsText() {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = { host.send(.focusChanged(false)) }
    #expect(host.down(.a))
    #expect(!host.send(.textCommitted("a")))
    #expect(log.name == "")
  }

  /// A handler that shows another window, whose press never sends its text: the next text, once the focus is back, is
  /// another press's.
  @Test(arguments: [KeyModifiers(), .option])
  func aFocusReturningAfterADeactivatingPressLeavesTheNextTextAlone(modifiers: KeyModifiers) {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = { host.send(.focusChanged(false)) }
    #expect(host.down(.a, modifiers))
    host.send(.focusChanged(true))
    #expect(host.send(.textCommitted(".")))
    #expect(log.name == ".")
  }

  @Test func aKeptPressInsideAnIgnoredOneKeepsItsTextDropped() {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = { host.down(.a) }
    #expect(!host.down(.b))
    #expect(!host.send(.textCommitted("a")))
    #expect(log.name == "")
  }

  @Test func anIgnoredPressInsideAKeptOneKeepsItsTextTyped() {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = { host.down(.b) }
    #expect(host.down(.a))
    #expect(host.send(.textCommitted("b")))
    #expect(log.name == "b")
  }

  @Test func aTextCommittedDuringAKeptPressLeavesTheNextTextAlone() {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = { host.send(.textCommitted("1")) }
    #expect(host.down(.a))
    #expect(host.send(.textCommitted("2")))
    #expect(log.name == "12")
  }

  @Test(arguments: [
    WindowEvent.keyUp(.a, []), .textComposing("", selection: nil),
    .pointerDown(Point(x: 239, y: 199), button: .secondary, clickCount: 1),
  ])
  func aLaterInputDuringAKeptPressLeavesTheNextTextAlone(event: WindowEvent) {
    let log = Log()
    let host = Host(log, ReentrantField(log: log))
    host.down(.tab)

    log.duringPress = { host.send(event) }
    #expect(host.down(.a))
    #expect(host.send(.textCommitted("x")))
    #expect(log.name == "x")
  }

  @Test func textTypedBeforeASelectAllChordIsReleasedReachesTheField() {
    let log = Log()
    let host = Host(log, EditingForm(log: log))
    host.down(.tab)
    host.send(.textCommitted("note"))
    for modifier in [KeyModifiers.control, .command] {
      #expect(host.down(.a, [modifier]))
      // A key that is no `Key` sends its text alone, here over the selection.
      #expect(host.send(.textCommitted(".")))
      #expect(log.name == ".")
      host.up(.a, [modifier])
    }
  }

  @Test func everyKeyHasAKeyEquivalent() {
    let pairs: [(Key, KeyEquivalent)] = [
      (.left, .leftArrow), (.right, .rightArrow), (.up, .upArrow), (.down, .downArrow),
      (.home, .home), (.end, .end), (.pageUp, .pageUp), (.pageDown, .pageDown),
      (.backspace, .delete), (.delete, .deleteForward), (.enter, .return), (.escape, .escape),
      (.tab, .tab), (.space, .space), (.a, "a"), (.m, "m"), (.z, "z"), (.digit0, "0"),
      (.digit9, "9"),
    ]
    for (key, expected) in pairs {
      #expect(ViewWindowHost.keyPressCharacters(for: key, modifiers: []).0 == expected)
    }
    #expect(
      ViewWindowHost.eventModifiers(for: [.shift, .control, .option, .command])
        == [.shift, .control, .option, .command])
  }
}
