import Observation
import PortableSwiftUI
import Testing

@Observable @MainActor private final class Switches {
  var hidden = false
  var disabled = false
  var presented = false
}

private struct Shortcuts: View {
  var switches: Switches
  var log: KeyLog

  var body: some View {
    VStack(spacing: 0) {
      Text("save").onTapGesture { log.events.append("save") }
        .keyboardShortcut("s")
      Text("off").onTapGesture { log.events.append("disabled outside") }
        .keyboardShortcut("d").disabled(true)
      Text("off").onTapGesture { log.events.append("disabled inside") }
        .disabled(true).keyboardShortcut("d")
      KeyPad(name: "enabled", log: log)
        .keyboardShortcut("d")
        .disabled(switches.disabled)
      KeyPad(name: "default", log: log).keyboardShortcut(.defaultAction)
      KeyPad(name: "cancel", log: log).keyboardShortcut(.cancelAction)
      Text("aside").onTapGesture { log.events.append("aside") }
        .keyboardShortcut("h", modifiers: [.command, .shift])
        .hiddenMounted(switches.hidden)
    }
    .sheet(isPresented: Bindable(switches).presented) {
      Text("in sheet").onTapGesture { log.events.append("sheet") }
        .keyboardShortcut("k")
    }
  }
}

private struct Presses: View {
  var log: KeyLog
  var innerResult: KeyPress.Result

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "pad", log: log)
        .onKeyPress(phases: [.down, .up]) { press in
          log.events.append("inner \(press.characters) \(press.phase.rawValue)")
          return innerResult
        }
    }
    .onKeyPress { press in
      log.events.append("outer \(press.characters)")
      return .ignored
    }
    .onKeyPress("q") {
      log.events.append("q")
      return .handled
    }
    .keyboardShortcut("x", modifiers: [])
  }
}

private struct Commanded: View {
  var log: KeyLog
  var isInput: Bool
  var hasActions = true

  private func action(_ name: String) -> (@MainActor () -> Void)? {
    guard hasActions else { return nil }
    return { [log] in log.events.append(name) }
  }

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "row", log: log, isInput: isInput)
        .onExitCommand(perform: action("exit inner"))
        .onDeleteCommand(perform: action("delete"))
      Text("cancel").onTapGesture { log.events.append("cancel") }
        .keyboardShortcut(.cancelAction)
      Text("letter").onTapGesture { log.events.append("letter") }
        .keyboardShortcut("n", modifiers: [])
      Text("chord").onTapGesture { log.events.append("chord") }
        .keyboardShortcut("n")
    }
    .onExitCommand { log.events.append("exit outer") }
  }
}

private struct Nested: View {
  var log: KeyLog
  var isDisabled = false
  @State private var popover = false

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        KeyPad(name: "inner pad", log: log).keyboardShortcut("i")
        KeyPad(name: "outer pad", log: log)
      }
      .keyboardShortcut("o")
      KeyPad(name: "tabbed", log: log).keyboardShortcut(.tab, modifiers: .control)
      Text("first").onTapGesture { log.events.append("first") }.keyboardShortcut("f")
      Text("second").onTapGesture { log.events.append("second") }.keyboardShortcut("f")
      TextInput(log: log)
        .keyboardShortcut("t")
      KeyPad(name: "pad", log: log)
        .onKeyPress("z") {
          log.events.append("z")
          return .handled
        }
        .onExitCommand { log.events.append("exit") }
        .onDeleteCommand { log.events.append("delete") }
        .disabled(isDisabled)
    }
  }
}

private struct TextInput: View {
  var log: KeyLog

  var body: some View {
    KeyPad(name: "input", log: log, isInput: true)
  }
}

private struct PopoverHost: View {
  var switches: Switches
  var log: KeyLog

  var body: some View {
    Text("behind").onTapGesture { log.events.append("behind") }
      .keyboardShortcut("b")
      .onKeyPress("p") {
        log.events.append("presenter")
        return .handled
      }
      .popover(isPresented: Bindable(switches).presented) {
        KeyPad(name: "in popover", log: log)
      }
  }
}

@MainActor
struct KeyboardShortcutsAndKeyPressTests {
  private func press(
    _ graph: ViewGraph, _ surface: SurfaceID, _ key: KeyEquivalent,
    _ modifiers: EventModifiers = .command, phase: KeyPress.Phases = .down
  ) -> Bool {
    graph.sendKeyPress(
      surface: surface, key: key, characters: String(key.character), modifiers: modifiers,
      phase: phase)
  }

  @Test func `a shortcut runs on its key and modifiers alone, wherever focus is`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Shortcuts(switches: Switches(), log: log))
    _ = settle(graph, surface)

    #expect(press(graph, surface, "s"))
    #expect(press(graph, surface, "S", [.command, .capsLock]))
    #expect(!press(graph, surface, "s", []))
    #expect(!press(graph, surface, "s", [.command, .option]))
    #expect(!press(graph, surface, "s", phase: .up))
    #expect(!press(graph, surface, "s", phase: .repeat))
    #expect(log.events == ["save", "save"])
  }

  @Test func `Return runs the default action and Escape the cancel action`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Shortcuts(switches: Switches(), log: log))
    _ = settle(graph, surface)

    #expect(graph.sendKey(surface: surface, .enter))
    #expect(graph.sendKey(surface: surface, .escape))
    // A control is run by Space, which both of these take.
    #expect(log.events == ["default space", "cancel space"])
  }

  @Test func `a disabled view's shortcut is passed over`() {
    let switches = Switches()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Shortcuts(switches: switches, log: log))
    _ = settle(graph, surface)
    #expect(press(graph, surface, "d"))
    #expect(log.events == ["enabled space"])

    switches.disabled = true
    _ = settle(graph, surface)
    #expect(!press(graph, surface, "d"))
    #expect(log.events == ["enabled space"])
  }

  @Test func `a hidden view's shortcut does not run`() {
    let switches = Switches()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Shortcuts(switches: switches, log: log))
    _ = settle(graph, surface)
    #expect(press(graph, surface, "h", [.command, .shift]))

    switches.hidden = true
    _ = settle(graph, surface)
    #expect(!press(graph, surface, "h", [.command, .shift]))
    #expect(log.events == ["aside"])
  }

  @Test func `a sheet keeps the shortcuts behind it from running, and Escape still dismisses it`() {
    let switches = Switches()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Shortcuts(switches: switches, log: log))
    _ = settle(graph, surface)
    #expect(!press(graph, surface, "k"))

    switches.presented = true
    _ = settle(graph, surface)
    #expect(!press(graph, surface, "s"))
    #expect(press(graph, surface, "k"))
    #expect(log.events == ["sheet"])
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!switches.presented)
    #expect(log.events == ["sheet"])
  }

  @Test func `onKeyPress runs for its phases before the control, and handled stops it there`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Presses(log: log, innerResult: .handled))
    _ = settle(graph, surface)
    #expect(!press(graph, surface, "a", []))
    #expect(log.events == [])

    graph.sendKey(surface: surface, .tab)
    log.events = []
    #expect(press(graph, surface, .space, []))
    #expect(press(graph, surface, "a", [], phase: .up))
    // Neither action takes a repeat, which the control then has.
    #expect(press(graph, surface, .space, [], phase: .repeat))
    #expect(log.events == ["inner   1", "inner a 4", "pad space"])
  }

  @Test func `an ignored key goes on to the views around, then the control and the shortcut`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Presses(log: log, innerResult: .ignored))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    log.events = []

    #expect(press(graph, surface, "q", []))
    #expect(log.events == ["inner q 1", "outer q", "q"])

    log.events = []
    #expect(press(graph, surface, .space, []))
    #expect(log.events == ["inner   1", "outer  ", "pad space"])

    log.events = []
    #expect(press(graph, surface, "x", []))
    #expect(log.events == ["inner x 1", "outer x", "pad space"])

    log.events = []
    #expect(!press(graph, surface, "a", [], phase: .up))
    #expect(log.events == ["inner a 4"])
  }

  @Test func `onExitCommand takes Escape before the cancel action, the innermost first`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Commanded(log: log, isInput: false))
    _ = settle(graph, surface)
    #expect(graph.sendKey(surface: surface, .escape))
    graph.sendKey(surface: surface, .tab)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(log.events == ["cancel", "exit inner"])
  }

  @Test func `onExitCommand of nil leaves Escape to the views around`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Commanded(log: log, isInput: false, hasActions: false))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!graph.sendKey(surface: surface, .backspace))
    #expect(log.events == ["exit outer"])
  }

  @Test func `onDeleteCommand takes Delete and Forward Delete that the control leaves`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Commanded(log: log, isInput: false))
    _ = settle(graph, surface)
    #expect(!graph.sendKey(surface: surface, .backspace))
    graph.sendKey(surface: surface, .tab)
    #expect(graph.sendKey(surface: surface, .backspace))
    #expect(graph.sendKey(surface: surface, .delete))
    #expect(log.events == ["delete", "delete"])
  }

  @Test func `the first shortcut in the tree runs, and an outer one leaves the inner view's alone`()
  {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Nested(log: log))
    _ = settle(graph, surface)
    #expect(press(graph, surface, "f"))
    #expect(press(graph, surface, "o"))
    #expect(press(graph, surface, "i"))
    #expect(log.events == ["first", "outer pad space", "inner pad space"])
  }

  @Test func `a shortcut neither types into a text input nor submits it`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Nested(log: log))
    _ = settle(graph, surface)
    #expect(!press(graph, surface, "t"))
    #expect(log.events == [])
  }

  @Test func `a shortcut on Control-Tab runs before focus moves`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Nested(log: log))
    _ = settle(graph, surface)
    #expect(graph.sendKey(surface: surface, .tab, modifiers: [.control]))
    #expect(log.events == ["tabbed space"])
    #expect(graph.focusedID(for: surface) == nil)
  }

  @Test func `sendKey holds Command for the shortcut it runs`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Commanded(log: log, isInput: false))
    _ = settle(graph, surface)
    #expect(!graph.sendKey(surface: surface, .a, modifiers: [.command]))
    let other = ViewGraph()
    let zed = other.addSurface(
      Text("z").onTapGesture { log.events.append("undo") }.keyboardShortcut("z"))
    _ = settle(other, zed)
    #expect(!other.sendKey(surface: zed, .z))
    #expect(other.sendKey(surface: zed, .z, modifiers: [.command]))
    #expect(log.events == ["undo"])
  }

  @Test func `a disabled view takes no key press or command`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Nested(log: log, isDisabled: false))
    _ = settle(graph, surface)
    for _ in 0..<5 { graph.sendKey(surface: surface, .tab) }
    #expect(press(graph, surface, "z", []))
    #expect(log.events == ["z"])

    // Before a layout takes focus away from the control, as one makes it do.
    graph.updateSurface(surface, with: Nested(log: log, isDisabled: true))
    log.events = []
    #expect(!press(graph, surface, "z", []))
    #expect(!press(graph, surface, .escape, []))
    #expect(!press(graph, surface, .delete, []))
    #expect(log.events == [])
  }

  @Test func `a popover keeps the presenter's shortcuts and handlers from running`() {
    let switches = Switches()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(PopoverHost(switches: switches, log: log))
    _ = settle(graph, surface)
    switches.presented = true
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    #expect(!press(graph, surface, "b"))
    #expect(!press(graph, surface, "p", []))
    #expect(log.events == [])
  }

  @Test func `a focused text input keeps its keys and typing runs no shortcut`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Commanded(log: log, isInput: true))
    _ = settle(graph, surface)
    #expect(press(graph, surface, "n", []))
    graph.sendKey(surface: surface, .tab)

    #expect(graph.sendKey(surface: surface, .backspace))
    #expect(!press(graph, surface, "n", []))
    #expect(press(graph, surface, "n"))
    #expect(log.events == ["letter", "row backspace", "chord"])
  }

  @Test func `Command-Tab and Control-Tab that no shortcut takes leave focus where it is`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        KeyPad(name: "one", log: log)
        KeyPad(name: "two", log: log)
      })
    _ = settle(graph, surface)
    for modifiers: EventModifiers in [.command, .control, [.control, .shift]] {
      #expect(!press(graph, surface, .tab, modifiers))
      #expect(graph.focusedID(for: surface) == nil)
    }
    graph.sendKey(surface: surface, .tab)
    let focused = graph.focusedID(for: surface)
    #expect(!press(graph, surface, .tab, .control))
    #expect(graph.focusedID(for: surface) == focused)
  }

  @Test func `a shortcut runs a tap gesture of one click on its view`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Text("place").onTapGesture(count: 1, coordinateSpace: .local) { _ in
          log.events.append("place")
        }
        .keyboardShortcut("p")
        Text("gesture").gesture(TapGesture().onEnded { _ in log.events.append("gesture") })
          .keyboardShortcut("g")
        Text("twice").onTapGesture(count: 2, coordinateSpace: .local) { _ in
          log.events.append("twice")
        }
        .keyboardShortcut("t")
      })
    _ = settle(graph, surface)
    #expect(press(graph, surface, "p"))
    #expect(press(graph, surface, "g"))
    #expect(!press(graph, surface, "t"))
    #expect(log.events == ["place", "gesture"])
  }
}
