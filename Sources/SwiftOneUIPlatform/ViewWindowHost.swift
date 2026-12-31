public import SwiftOneUI
import SwiftOneUIImpeller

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
  private var isTextInputStarted = false
  private var lastReportedCaret: Rect?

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
      let ops = self.graph.render(
        surface: self.surfaceID,
        in: self.window.chromeLayout.contentRect.size)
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
      stopTextInputIfStarted()
      graph.removeSurface(surfaceID)
      application.close(window)
      if stopOnClose {
        application.stop()
      }
      return
    }

    if Self.dispatchEvent(
      event,
      to: graph,
      surfaceID: surfaceID,
      timestamp: monotonicSeconds(),
      readClipboard: { [weak self] in self?.application.clipboard ?? "" },
      writeClipboard: { [weak self] text in self?.application.clipboard = text })
    {
      window.setNeedsDisplay()
    }
    syncTextInput()
    driveAnimationsIfNeeded()
  }

  /// Synchronizes the platform IME session and candidate-window caret rectangle with `graph`.
  public func syncTextInput() {
    guard !isClosed else { return }
    applyTextInputSync(caret: graph.activeTextInputCaretRect(for: surfaceID))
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

  /// Dispatches a non-closing `WindowEvent` to `graph` on `surfaceID` using monotonic `timestamp`
  /// seconds. Clipboard shortcuts (`.c`/`.x`/`.v` with `.control` or `.command`) interact with
  /// `readClipboard` / `writeClipboard`. Returns `true` when actions were produced or graph state
  /// changed and a redraw is needed.
  @discardableResult
  static func dispatchEvent(
    _ event: WindowEvent,
    to graph: ViewGraph,
    surfaceID: SurfaceID,
    timestamp: Double,
    readClipboard: () -> String = { "" },
    writeClipboard: (String) -> Void = { _ in }
  ) -> Bool {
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
      return !actions.isEmpty

    case .pointerDown(let point, let button, clickCount: _):
      let actions = graph.sendPointerEvent(
        surface: surfaceID,
        .down(button: pointerButton(button), position: point, timestamp: timestamp))
      return !actions.isEmpty

    case .pointerUp(let point, let button):
      let actions = graph.sendPointerEvent(
        surface: surfaceID,
        .up(button: pointerButton(button), position: point, timestamp: timestamp))
      return !actions.isEmpty

    case .pointerExited:
      let actions = graph.sendPointerEvent(surface: surfaceID, .leave)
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
      return graph.sendKey(
        surface: surfaceID,
        primitiveKey(for: key),
        modifiers: primitiveModifiers(for: modifiers))

    case .textCommitted(let text):
      return graph.sendTextCommitted(surface: surfaceID, text)

    case .textComposing(let text, let selection):
      return graph.sendTextComposing(surface: surfaceID, text, selection: selection)

    case .scroll(let deltaX, let deltaY, at: let point):
      return graph.sendScroll(surface: surfaceID, deltaX: deltaX, deltaY: deltaY, at: point)

    case .keyUp, .chromeChanged, .closeRequested:
      return false
    }
  }

  /// Updates IME session state for `nextCaret`, invoking `start`, `updateCaret`, or `stop` only on
  /// state transitions.
  static func syncTextInput(
    caret nextCaret: Rect?,
    isStarted: inout Bool,
    lastReportedCaret: inout Rect?,
    start: (Rect) throws -> Void,
    updateCaret: (Rect) throws -> Void,
    stop: () throws -> Void
  ) rethrows {
    if let nextCaret {
      if !isStarted {
        try start(nextCaret)
        isStarted = true
        lastReportedCaret = nextCaret
      } else if lastReportedCaret != nextCaret {
        try updateCaret(nextCaret)
        lastReportedCaret = nextCaret
      }
    } else if isStarted {
      try stop()
      isStarted = false
      lastReportedCaret = nil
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

  private func stopTextInputIfStarted() {
    applyTextInputSync(caret: nil)
  }

  private func applyTextInputSync(caret nextCaret: Rect?) {
    do {
      try Self.syncTextInput(
        caret: nextCaret,
        isStarted: &isTextInputStarted,
        lastReportedCaret: &lastReportedCaret,
        start: { try window.startTextInput(caret: $0) },
        updateCaret: { try window.setTextInputCaret($0) },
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

  private static func pointerButton(_ button: PointerButton) -> SwiftOneUI.PointerButton {
    switch button {
    case .primary: .primary
    case .secondary: .secondary
    case .middle: .middle
    }
  }

  private static func primitiveKey(for key: Key) -> PrimitiveKey {
    switch key {
    case .tab: .tab
    case .space: .space
    case .enter: .enter
    case .escape: .escape
    case .left: .left
    case .right: .right
    case .up: .up
    case .down: .down
    case .home: .home
    case .end: .end
    case .pageUp: .pageUp
    case .pageDown: .pageDown
    case .backspace: .backspace
    case .delete: .delete
    case .a: .a
    case .c: .c
    case .v: .v
    case .x: .x
    case .z: .z
    }
  }

  private static func primitiveModifiers(for modifiers: KeyModifiers) -> PrimitiveKeyModifiers {
    var result: PrimitiveKeyModifiers = []
    if modifiers.contains(.shift) { result.insert(.shift) }
    if modifiers.contains(.control) { result.insert(.control) }
    if modifiers.contains(.option) { result.insert(.option) }
    if modifiers.contains(.command) { result.insert(.command) }
    return result
  }
}

extension Application {
  /// Creates a top-level window hosting a declarative `SwiftOneUI` root view inside a `ViewGraph`.
  @discardableResult
  public func makeWindow<Content: View>(
    title: String,
    size: Size,
    fontFamilies: [String] = [],
    stopOnClose: Bool = true,
    rootView: Content
  ) throws -> ViewWindowHost {
    let window = try makeWindow(title: title, size: size)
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
