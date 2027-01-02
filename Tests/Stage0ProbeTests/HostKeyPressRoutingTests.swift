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

/// One rendered surface, driven by window events alone, as `ViewWindowHost.handleEvent` drives its own.
@MainActor
private struct Host {
  let log: Log
  let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
  let surface: SurfaceID

  init<Content: View>(_ log: Log, _ root: Content) {
    self.log = log
    self.surface = graph.addSurface(root)
    render()
  }

  func render() {
    _ = graph.render(surface: surface, in: Size(width: 240, height: 200))
  }

  @discardableResult
  func send(_ event: WindowEvent) -> Bool {
    let handled = ViewWindowHost.dispatchEvent(
      event, to: graph, surfaceID: surface, timestamp: 0.0,
      readClipboard: { log.clipboard }, writeClipboard: { log.clipboard = $0 })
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
