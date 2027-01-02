public import PortableSwiftUI
import PortableSwiftUIImpeller

@MainActor
private final class WeakHostBox {
  weak var host: ViewWindowHost?
}

/// Hosts a single `ViewGraph` surface inside a platform `Window`, wiring `@Observable` wakes,
/// two-pass layout, `DrawOp` rendering, focus/environment updates, pointer events, keyboard
/// navigation and editing shortcuts, IME text input and candidate-caret sync, clipboard routing,
/// animation driving, scroll events, and window close teardown.
@MainActor
public final class ViewWindowHost {
  public let graph: ViewGraph
  public let surfaceID: SurfaceID
  public let window: Window
  public var stopOnClose: Bool

  private let textMeasurer: ImpellerTextMeasurer
  private unowned let application: Application
  private let clockOrigin = ContinuousClock.now
  private var animationTask: Task<Void, Never>?
  private var isClosed = false
  private var keptPress = KeptKeyPress()
  /// Where the pointer last was over the content; `nil` before it arrives and once it has left.
  private var pointerLocation: Point?
  /// The session last sent to the window, or `nil` when none is started.
  private var lastTextInputSession: TextInputSession?
  /// The modifier keys down in the window, as its last `.modifiersChanged` event said them; none once the window is
  /// deactivated, until the platform reports again.
  public private(set) var currentModifiers: KeyModifiers = []
  /// Called with `currentModifiers` each time an event changes it, before that event is dispatched.
  public var onModifiersChanged: (@MainActor (KeyModifiers) -> Void)?

  init<Content: View>(
    application: Application,
    window: Window,
    fonts: FontRegistry,
    fontFamilies: [String],
    stopOnClose: Bool,
    rootView: Content
  ) {
    self.application = application
    self.window = window
    self.stopOnClose = stopOnClose
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    self.textMeasurer = measurer
    let hostBox = WeakHostBox()
    self.graph = ViewGraph(textMeasurer: measurer) { [weak window] in
      Task { @MainActor in
        guard hostBox.host?.isClosed != true else { return }
        window?.setNeedsDisplay()
        hostBox.host?.syncTextInput()
        hostBox.host?.driveAnimationsIfNeeded()
      }
    }

    var environment = EnvironmentValues()
    environment.defaultFontFamilies = fontFamilies
    environment.appearsActive = window.chromeState.isFocused
    self.surfaceID = graph.addSurface(rootView, environment: environment)

    hostBox.host = self

    window.onDraw = { [weak self] in
      guard let self else { return [] }
      let ops = Self.render(
        self.graph, surfaceID: self.surfaceID, in: self.window.chromeLayout.contentRect.size,
        pointerAt: self.pointerLocation, setCursor: { self.window.setCursor($0) })
      try self.textMeasurer.takeError()
      self.syncTextInput()
      return ops
    }

    window.onEvent = { [weak self] event in
      guard let self else { return }
      self.handleEvent(event)
    }
  }

  /// Processes a platform `WindowEvent` in content coordinates (`Window` converts surface points
  /// before invoking `onEvent`).
  public func handleEvent(_ event: WindowEvent) {
    guard !isClosed else { return }

    if case .closeRequested = event {
      isClosed = true
      animationTask?.cancel()
      animationTask = nil
      applyTextInputSync(session: nil)
      graph.removeSurface(surfaceID)
      application.close(window)
      if stopOnClose {
        application.stop()
      }
      return
    }

    let modifiers = Self.currentModifiers(after: event, held: currentModifiers)
    if modifiers != currentModifiers {
      currentModifiers = modifiers
      onModifiersChanged?(modifiers)
    }
    pointerLocation = Self.pointerLocation(after: event, held: pointerLocation)
    // A copy, as a call an action makes into a window can hand this host another event before this returns, as Win32
    // delivers sent messages: two `inout` accesses of the property would trap. That event finds no press kept, and
    // what it keeps is dropped.
    var press = keptPress
    keptPress = KeptKeyPress()
    let needsDisplay = Self.dispatchEvent(
      event,
      to: graph,
      surfaceID: surfaceID,
      timestamp: monotonicSeconds(),
      readClipboard: { [weak self] in self?.application.clipboard ?? "" },
      writeClipboard: { [weak self] text in self?.application.clipboard = text },
      setCursor: { [weak self] shape in self?.window.setCursor(shape) },
      keptPress: &press)
    keptPress = press
    if needsDisplay {
      window.setNeedsDisplay()
    }
    syncTextInput()
    driveAnimationsIfNeeded()
  }

  /// The modifiers a host holds after `event`: what `.modifiersChanged` reports; none when the window is deactivated,
  /// as the keys held are then another window's to see; and what it held (`held`) for every other event.
  static func currentModifiers(after event: WindowEvent, held: KeyModifiers) -> KeyModifiers {
    switch event {
    case .modifiersChanged(let modifiers): modifiers
    case .focusChanged(false): []
    default: held
    }
  }

  /// Where a host holds the pointer after `event`: at the place a pointer or scroll event names; nowhere once it has
  /// left; and where it held it (`held`) for every other event.
  static func pointerLocation(after event: WindowEvent, held: Point?) -> Point? {
    switch event {
    case .pointerMoved(let point), .pointerDragged(let point): point
    case .pointerDown(let point, _, clickCount: _), .pointerUp(let point, _): point
    case .scroll(deltaX: _, deltaY: _, at: let point): point
    case .pointerExited: nil
    default: held
    }
  }

  /// Renders `surfaceID`, and then gives `setCursor` the shape at `location` as `syncCursor` does: the views have the
  /// pointer styles of the state only once they are rendered.
  static func render(
    _ graph: ViewGraph, surfaceID: SurfaceID, in size: Size, pointerAt location: Point?,
    setCursor: (CursorShape) -> Void
  ) -> [DrawOp] {
    let ops = graph.render(surface: surfaceID, in: size)
    syncCursor(at: location, in: graph, surfaceID: surfaceID, setCursor: setCursor)
    return ops
  }

  /// Gives `setCursor` the shape of the pointer style of the view at `location`, the arrow where there is none; nothing
  /// where `location` is `nil`. The styles are those of the last render of `graph`.
  static func syncCursor(
    at location: Point?, in graph: ViewGraph, surfaceID: SurfaceID,
    setCursor: (CursorShape) -> Void
  ) {
    guard let location else { return }
    setCursor(cursorShape(for: graph.activePointerStyle(surface: surfaceID, at: location)))
  }

  /// Synchronizes the platform IME session and candidate-window caret rectangle with the focused text input of
  /// `graph`.
  public func syncTextInput() {
    guard !isClosed else { return }
    applyTextInputSync(session: graph.activeTextInputSession(for: surfaceID))
  }

  /// Starts a single `@MainActor` animation tick task (~60 Hz) while `surfaceID` has active tracks.
  /// Stops immediately with zero idle wakeups once animations settle or when the window closes.
  public func driveAnimationsIfNeeded() {
    guard !isClosed, animationTask == nil, graph.hasActiveAnimations(for: surfaceID) else {
      return
    }
    animationTask = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.animationTask = nil }
      await Self.runAnimationLoop(
        graph: self.graph,
        surfaceID: self.surfaceID,
        elapsedSeconds: { [weak self] in self?.monotonicSeconds() ?? 0 },
        isCancelled: { [weak self] in Task.isCancelled || self?.isClosed != false },
        requestDisplay: { [weak self] in self?.window.setNeedsDisplay() })
    }
  }

  /// What `dispatchEvent` keeps from one event of a surface to the next.
  struct KeptKeyPress {
    /// Whether the last key going down was one whose text both keyboards report after it (it types a character, and
    /// neither Control nor Command is held) and was taken, so that this text is to reach no control.
    var dropsText = false
  }

  /// Dispatches a non-closing `WindowEvent` to `graph` on `surfaceID` using monotonic `timestamp`
  /// seconds. Clipboard shortcuts (`.c`/`.x`/`.v` with `.control` or `.command`) that the focused control
  /// takes interact with `readClipboard` / `writeClipboard`; every other key going down, and every release,
  /// is routed by `ViewGraph.sendKeyPress`. The text of a key press that was taken is dropped, by `keptPress`. Returns
  /// `true` when actions were produced or graph state changed and a redraw is needed. A move, a drag, a press and a
  /// release of the pointer give `setCursor` the shape of the pointer style of the view under it, by the last render,
  /// the arrow where there is none; a leave gives the arrow. `ViewWindowHost` syncs it again after each render.
  @discardableResult
  static func dispatchEvent(
    _ event: WindowEvent,
    to graph: ViewGraph,
    surfaceID: SurfaceID,
    timestamp: Double,
    readClipboard: () -> String = { "" },
    writeClipboard: (String) -> Void = { _ in },
    setCursor: (CursorShape) -> Void = { _ in },
    keptPress: inout KeptKeyPress
  ) -> Bool {
    let dropsText = keptPress.dropsText
    switch event {
    case .keyDown, .keyUp, .textCommitted, .textComposing, .pointerDown, .focusChanged(false):
      keptPress.dropsText = false
    default:
      break
    }
    switch event {
    case .focusChanged(let focused):
      graph.updateSurfaceEnvironment(surfaceID) { $0.appearsActive = focused }
      return true

    case .geometryChanged:
      return true

    case .pointerMoved(let point), .pointerDragged(let point):
      let actions = graph.sendPointerEvent(
        surface: surfaceID,
        .move(position: point, timestamp: timestamp))
      syncCursor(at: point, in: graph, surfaceID: surfaceID, setCursor: setCursor)
      return !actions.isEmpty

    case .pointerDown(let point, let button, clickCount: _):
      let actions = graph.sendPointerEvent(
        surface: surfaceID,
        .down(button: pointerButton(button), position: point, timestamp: timestamp))
      syncCursor(at: point, in: graph, surfaceID: surfaceID, setCursor: setCursor)
      return !actions.isEmpty

    case .pointerUp(let point, let button):
      let actions = graph.sendPointerEvent(
        surface: surfaceID,
        .up(button: pointerButton(button), position: point, timestamp: timestamp))
      syncCursor(at: point, in: graph, surfaceID: surfaceID, setCursor: setCursor)
      return !actions.isEmpty

    case .pointerExited:
      let actions = graph.sendPointerEvent(surface: surfaceID, .leave)
      setCursor(cursorShape(for: nil))
      return !actions.isEmpty

    case .keyDown(let key, let modifiers):
      let isClipboardShortcut =
        (modifiers.contains(.control) || modifiers.contains(.command))
        && !modifiers.contains(.option)
        && !modifiers.contains(.shift)
      if isClipboardShortcut {
        switch key {
        case .c:
          if let text = graph.performClipboardCopy(surface: surfaceID) {
            writeClipboard(text)
            return true
          }
        case .x:
          if let text = graph.performClipboardCut(surface: surfaceID) {
            writeClipboard(text)
            return true
          }
        case .v:
          let text = readClipboard()
          if !text.isEmpty, graph.performClipboardPaste(surface: surfaceID, text: text) {
            return true
          }
        default:
          break
        }
      }
      let taken = sendKeyPress(key, modifiers, phase: .down, to: graph, surfaceID: surfaceID)
      // A key that types nothing, and any key with Control or Command, is followed by no text of its own: the next text
      // is another key's.
      let types =
        !modifiers.contains(.control) && !modifiers.contains(.command)
        && keyPressCharacters(for: key, modifiers: modifiers).0.character.unicodeScalars
          .allSatisfy { $0.value >= 0x20 && !(0xF700...0xF8FF).contains($0.value) }
      keptPress.dropsText = taken && types
      return taken

    case .keyUp(let key, let modifiers):
      return sendKeyPress(key, modifiers, phase: .up, to: graph, surfaceID: surfaceID)

    case .textCommitted(let text):
      guard !dropsText else { return false }
      return graph.sendTextCommitted(surface: surfaceID, text)

    case .textComposing(let text, let selection):
      return graph.sendTextComposing(surface: surfaceID, text, selection: selection)

    case .textDeleteSurrounding(let beforeUTF8, let afterUTF8):
      return graph.sendDeleteSurroundingText(
        surface: surfaceID, beforeUTF8: beforeUTF8, afterUTF8: afterUTF8)

    case .scroll(let deltaX, let deltaY, at: let point):
      return graph.sendScroll(surface: surfaceID, deltaX: deltaX, deltaY: deltaY, at: point)

    case .modifiersChanged, .chromeChanged, .closeRequested:
      return false
    }
  }

  /// `dispatchEvent` for an event on its own, with no key press kept from an earlier one.
  @discardableResult
  static func dispatchEvent(
    _ event: WindowEvent,
    to graph: ViewGraph,
    surfaceID: SurfaceID,
    timestamp: Double,
    readClipboard: () -> String = { "" },
    writeClipboard: (String) -> Void = { _ in },
    setCursor: (CursorShape) -> Void = { _ in }
  ) -> Bool {
    var keptPress = KeptKeyPress()
    return dispatchEvent(
      event, to: graph, surfaceID: surfaceID, timestamp: timestamp, readClipboard: readClipboard,
      writeClipboard: writeClipboard, setCursor: setCursor, keptPress: &keptPress)
  }

  /// The shape of the system's pointer that shows `style`; the arrow for `nil`.
  static func cursorShape(for style: PointerStyle?) -> CursorShape {
    switch style?.kind {
    case nil, .default?: .default
    case .link?: .pointer
    case .horizontalText?: .text
    case .grabIdle?: .grab
    case .grabActive?: .grabbing
    case .columnResize?: .columnResize
    case .rowResize?: .rowResize
    case .crosshair?: .crosshair
    case .notAllowed?: .notAllowed
    }
  }

  /// Brings the platform's input method in step with `nextSession`, the session of the focused text input, against
  /// `lastSession`, the one last sent: a session that appeared is started; one that vanished is stopped; one whose
  /// field, purpose or reset count changed replaces the last, so the input method drops what it held; one that merely
  /// moved its caret or changed its surrounding text is updated; an unchanged one sends nothing.
  static func syncTextInput(
    session nextSession: TextInputSession?,
    lastSession: inout TextInputSession?,
    start: (TextInputSession) throws -> Void,
    update: (TextInputSession) throws -> Void,
    reset: (TextInputSession) throws -> Void,
    stop: () throws -> Void
  ) rethrows {
    guard let next = nextSession else {
      if lastSession != nil {
        try stop()
        lastSession = nil
      }
      return
    }
    guard let previous = lastSession else {
      try start(next)
      lastSession = next
      return
    }
    if previous.focusID != next.focusID || previous.purpose != next.purpose
      || previous.resetToken != next.resetToken
    {
      try reset(next)
      lastSession = next
    } else if previous != next {
      try update(next)
      lastSession = next
    }
  }

  /// Ticks active animations on `surfaceID` until none remain or `isCancelled()` returns `true`.
  /// Returns the number of ticks performed.
  @discardableResult
  static func runAnimationLoop(
    graph: ViewGraph,
    surfaceID: SurfaceID,
    elapsedSeconds: @escaping @MainActor () -> Double,
    interval: Duration = .milliseconds(16),
    isCancelled: @escaping @MainActor () -> Bool = { false },
    requestDisplay: @escaping @MainActor () -> Void
  ) async -> Int {
    var ticks = 0
    while !isCancelled(), graph.hasActiveAnimations(for: surfaceID) {
      try? await Task.sleep(for: interval)
      guard !isCancelled() else { break }
      ticks += 1
      if graph.tickAnimations(surface: surfaceID, at: elapsedSeconds()) {
        requestDisplay()
      }
      if !graph.hasActiveAnimations(for: surfaceID) {
        break
      }
    }
    return ticks
  }

  /// Sends `nextSession` to the window through `syncTextInput(session:lastSession:start:update:reset:stop:)`,
  /// recording a failure for the event loop in its place: a failure on Linux stops the application there.
  private func applyTextInputSync(session nextSession: TextInputSession?) {
    do {
      try Self.syncTextInput(
        session: nextSession,
        lastSession: &lastTextInputSession,
        start: { try window.startTextInput(session: $0) },
        update: { try window.updateTextInput(session: $0) },
        reset: { try window.resetTextInput(session: $0) },
        stop: { try window.stopTextInput() })
    } catch {
      #if os(Linux)
        application.recordFailure(error)
      #else
        printNote("text input session sync failed: \(error)")
      #endif
    }
  }

  private func monotonicSeconds() -> Double {
    let elapsed = ContinuousClock.now - clockOrigin
    let components = elapsed.components
    return Double(components.seconds) + Double(components.attoseconds) * 1e-18
  }

  private static func pointerButton(_ button: PointerButton) -> PortableSwiftUI.PointerButton {
    switch button {
    case .primary: .primary
    case .secondary: .secondary
    case .middle: .middle
    }
  }

  private static func sendKeyPress(
    _ key: Key,
    _ modifiers: KeyModifiers,
    phase: KeyPress.Phases,
    to graph: ViewGraph,
    surfaceID: SurfaceID
  ) -> Bool {
    let (equivalent, characters) = keyPressCharacters(for: key, modifiers: modifiers)
    return graph.sendKeyPress(
      surface: surfaceID,
      key: equivalent,
      characters: characters,
      modifiers: eventModifiers(for: modifiers),
      phase: phase)
  }

  /// The key equivalent of `key`, and the characters `onKeyPress` is told it typed: the equivalent's own, upper-case
  /// where Shift is held.
  static func keyPressCharacters(
    for key: Key, modifiers: KeyModifiers
  ) -> (KeyEquivalent, characters: String) {
    let equivalent: KeyEquivalent =
      switch key {
      case .left: .leftArrow
      case .right: .rightArrow
      case .up: .upArrow
      case .down: .downArrow
      case .home: .home
      case .end: .end
      case .pageUp: .pageUp
      case .pageDown: .pageDown
      case .backspace: .delete
      case .delete: .deleteForward
      case .enter: .return
      case .escape: .escape
      case .tab: .tab
      case .space: .space
      case .a: "a"
      case .b: "b"
      case .c: "c"
      case .d: "d"
      case .e: "e"
      case .f: "f"
      case .g: "g"
      case .h: "h"
      case .i: "i"
      case .j: "j"
      case .k: "k"
      case .l: "l"
      case .m: "m"
      case .n: "n"
      case .o: "o"
      case .p: "p"
      case .q: "q"
      case .r: "r"
      case .s: "s"
      case .t: "t"
      case .u: "u"
      case .v: "v"
      case .w: "w"
      case .x: "x"
      case .y: "y"
      case .z: "z"
      case .digit0: "0"
      case .digit1: "1"
      case .digit2: "2"
      case .digit3: "3"
      case .digit4: "4"
      case .digit5: "5"
      case .digit6: "6"
      case .digit7: "7"
      case .digit8: "8"
      case .digit9: "9"
      }
    let characters = String(equivalent.character)
    return (equivalent, modifiers.contains(.shift) ? characters.uppercased() : characters)
  }

  static func eventModifiers(for modifiers: KeyModifiers) -> EventModifiers {
    var result: EventModifiers = []
    if modifiers.contains(.shift) { result.insert(.shift) }
    if modifiers.contains(.control) { result.insert(.control) }
    if modifiers.contains(.option) { result.insert(.option) }
    if modifiers.contains(.command) { result.insert(.command) }
    return result
  }
}

extension Application {
  /// Creates a top-level window hosting a declarative `PortableSwiftUI` root view inside a `ViewGraph`.
  @discardableResult
  public func makeWindow<Content: View>(
    title: String,
    size: Size,
    fontFamilies: [String] = [],
    stopOnClose: Bool = true,
    isTransparent: Bool = false,
    rootView: Content
  ) throws -> ViewWindowHost {
    let window = try makeWindow(title: title, size: size, isTransparent: isTransparent)
    window.titleFontFamilies = fontFamilies
    let host = ViewWindowHost(
      application: self,
      window: window,
      fonts: fonts,
      fontFamilies: fontFamilies,
      stopOnClose: stopOnClose,
      rootView: rootView)
    retainHost(host, for: window)
    return host
  }
}
