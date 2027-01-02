/// A key of the keyboard, by the character it stands for.
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
  public var character: Character

  public init(_ character: Character) {
    self.character = character
  }

  public init(extendedGraphemeClusterLiteral: Character) {
    self.character = extendedGraphemeClusterLiteral
  }

  public static let `return` = KeyEquivalent("\r")
  public static let escape = KeyEquivalent("\u{1B}")
  public static let delete = KeyEquivalent("\u{8}")
  public static let deleteForward = KeyEquivalent("\u{F728}")
  public static let tab = KeyEquivalent("\t")
  public static let space = KeyEquivalent(" ")
  public static let upArrow = KeyEquivalent("\u{F700}")
  public static let downArrow = KeyEquivalent("\u{F701}")
  public static let leftArrow = KeyEquivalent("\u{F702}")
  public static let rightArrow = KeyEquivalent("\u{F703}")
  public static let home = KeyEquivalent("\u{F729}")
  public static let end = KeyEquivalent("\u{F72B}")
  public static let pageUp = KeyEquivalent("\u{F72C}")
  public static let pageDown = KeyEquivalent("\u{F72D}")
  public static let clear = KeyEquivalent("\u{F739}")

  /// Whether the two name one key: a letter is the same key with Shift and without.
  fileprivate func isSameKey(as other: KeyEquivalent) -> Bool {
    character.lowercased() == other.character.lowercased()
  }
}

/// The modifier keys held with a key.
public struct EventModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: Int

  public init(rawValue: Int) {
    self.rawValue = rawValue
  }

  public static let capsLock = EventModifiers(rawValue: 1 << 0)
  public static let shift = EventModifiers(rawValue: 1 << 1)
  public static let control = EventModifiers(rawValue: 1 << 2)
  public static let option = EventModifiers(rawValue: 1 << 3)
  public static let command = EventModifiers(rawValue: 1 << 4)
  public static let numericPad = EventModifiers(rawValue: 1 << 5)
  public static let all: EventModifiers = [
    .capsLock, .shift, .control, .option, .command, .numericPad,
  ]
}

/// A key and the modifiers that are to be held with it.
public struct KeyboardShortcut: Hashable, Sendable {
  public var key: KeyEquivalent
  public var modifiers: EventModifiers

  public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {
    self.key = key
    self.modifiers = modifiers
  }

  public static let defaultAction = KeyboardShortcut(.return, modifiers: [])
  public static let cancelAction = KeyboardShortcut(.escape, modifiers: [])

  /// Caps Lock and the numeric pad make no difference to a shortcut.
  fileprivate func matches(_ press: KeyPress) -> Bool {
    let ignored: EventModifiers = [.capsLock, .numericPad]
    return key.isSameKey(as: press.key)
      && modifiers.subtracting(ignored) == press.modifiers.subtracting(ignored)
  }
}

/// One press, repeat or release of a key, as `onKeyPress` is told of it.
public struct KeyPress: Hashable, Sendable {
  public enum Result: Hashable, Sendable {
    case handled
    case ignored
  }

  public struct Phases: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
      self.rawValue = rawValue
    }

    public static let down = Phases(rawValue: 1 << 0)
    public static let `repeat` = Phases(rawValue: 1 << 1)
    public static let up = Phases(rawValue: 1 << 2)
    public static let all: Phases = [.down, .repeat, .up]
  }

  public var key: KeyEquivalent
  public var characters: String
  public var modifiers: EventModifiers
  public var phase: Phases

  public init(
    key: KeyEquivalent, characters: String, modifiers: EventModifiers = [], phase: Phases = .down
  ) {
    self.key = key
    self.characters = characters
    self.modifiers = modifiers
    self.phase = phase
  }
}

/// What a key modifier makes of the view it is on.
@MainActor
internal enum KeyCommandSpec {
  /// `onKeyPress`; of one key, or of every key where `key` is `nil`.
  case press(
    key: KeyEquivalent?, phases: KeyPress.Phases,
    action: @MainActor (KeyPress) -> KeyPress.Result)
  case exit(@MainActor () -> Void)
  case delete(@MainActor () -> Void)
  case shortcut(KeyboardShortcut)
}

private struct KeyCommandView<Content: View>: View, GraphReconcilable, ContentWrappingView {
  var content: Content
  var command: KeyCommandSpec?

  var body: Never {
    fatalError("PortableSwiftUI: a key modifier is a primitive view and has no body.")
  }

  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.keyCommand = command
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  /// Gives the first control or tap view inside this view a shortcut, which runs it wherever focus is in the surface,
  /// where the focused control does not take the key itself.
  public func keyboardShortcut(_ shortcut: KeyboardShortcut) -> some View {
    KeyCommandView(content: self, command: .shortcut(shortcut))
  }

  public func keyboardShortcut(
    _ key: KeyEquivalent, modifiers: EventModifiers = .command
  ) -> some View {
    keyboardShortcut(KeyboardShortcut(key, modifiers: modifiers))
  }

  /// Runs `action` for a key of one of `phases` while focus is inside this view, before the focused control has the
  /// key; `.handled` keeps it from the control and from the views around this one.
  public func onKeyPress(
    phases: KeyPress.Phases = .down,
    action: @escaping @MainActor (KeyPress) -> KeyPress.Result
  ) -> some View {
    KeyCommandView(content: self, command: .press(key: nil, phases: phases, action: action))
  }

  /// Runs `action` when `key` goes down while focus is inside this view.
  public func onKeyPress(
    _ key: KeyEquivalent, action: @escaping @MainActor () -> KeyPress.Result
  ) -> some View {
    KeyCommandView(
      content: self, command: .press(key: key, phases: .down, action: { _ in action() }))
  }

  /// Runs `action` on Escape while focus is inside this view and the focused control does not take it.
  public func onExitCommand(perform action: (@MainActor () -> Void)?) -> some View {
    KeyCommandView(content: self, command: action.map(KeyCommandSpec.exit))
  }

  /// Runs `action` on Delete or Forward Delete while focus is inside this view and the focused control does not take
  /// the key.
  public func onDeleteCommand(perform action: (@MainActor () -> Void)?) -> some View {
    KeyCommandView(content: self, command: action.map(KeyCommandSpec.delete))
  }
}

// MARK: - Routing

extension ViewGraph {
  /// Dispatches one key event to `surfaceID`, to each of these in turn until one takes it:
  ///
  /// 1. the `onKeyPress` actions on the focused control and the views around it, innermost first;
  /// 2. the focused control;
  /// 3. `Tab` without Command or Control, which moves focus; with either held it moves none, and runs the shortcut that
  ///    matches it or is not taken;
  /// 4. `onExitCommand` for Escape and `onDeleteCommand` for Delete, around the focus, innermost first;
  /// 5. the first enabled `keyboardShortcut` on screen that matches, of the topmost presentation alone while one is
  ///    presented;
  /// 6. for Escape, the topmost presentation, which it dismisses.
  ///
  /// A release reaches `onKeyPress` alone, and a repeat `onKeyPress`, the control and `Tab`. While a text input has
  /// focus, neither a key that types a character nor C, X or V with Command or Control alone runs a shortcut. Returns
  /// whether the event was taken.
  @discardableResult
  public func sendKeyPress(
    surface id: SurfaceID,
    key: KeyEquivalent,
    characters: String,
    modifiers: EventModifiers = [],
    phase: KeyPress.Phases = .down
  ) -> Bool {
    var primitiveModifiers: PrimitiveKeyModifiers = []
    if modifiers.contains(.shift) { primitiveModifiers.insert(.shift) }
    if modifiers.contains(.control) { primitiveModifiers.insert(.control) }
    if modifiers.contains(.option) { primitiveModifiers.insert(.option) }
    if modifiers.contains(.command) { primitiveModifiers.insert(.command) }
    return route(
      KeyPress(key: key, characters: characters, modifiers: modifiers, phase: phase),
      primitive: primitiveKey(for: key).map { ($0, primitiveModifiers) },
      surface: id)
  }

  internal func route(
    _ press: KeyPress,
    primitive: (key: PrimitiveKey, modifiers: PrimitiveKeyModifiers)?,
    surface id: SurfaceID
  ) -> Bool {
    guard let entry = surfaces[id] else { return false }
    let chain = focusedScopeChain(in: entry)
    for node in chain {
      guard case .press(let key, let phases, let action) = node.keyCommand,
        node.lastEnvironment.isEnabled,
        !phases.isDisjoint(with: press.phase),
        key?.isSameKey(as: press.key) ?? true
      else { continue }
      if action(press) == .handled { return true }
    }
    guard press.phase != .up else { return false }
    let focused = chain.first.flatMap { node in
      node.isMounted && node.lastEnvironment.isEnabled ? node.primitiveSpec : nil
    }
    let isCommandChord = !press.modifiers.isDisjoint(with: [.command, .control])
    if press.key == .tab {
      if isCommandChord { return press.phase == .down && performShortcut(press, in: entry) }
      return moveFocus(press.modifiers.contains(.shift) ? .backward : .forward, in: entry)
    }
    if let focused, let primitive, focused.handleKey(primitive.key, primitive.modifiers) {
      return true
    }
    guard press.phase == .down else { return false }
    if performCommand(press.key, along: chain) { return true }
    let types = focused?.acceptsTextInput == true && !isCommandChord && isPrintable(press.key)
    // A text input keeps its clipboard chords also where there is nothing to copy, cut or paste.
    let clipboardChord =
      focused?.acceptsTextInput == true && isCommandChord && !press.modifiers.contains(.shift)
      && !press.modifiers.contains(.option)
      && (["c", "x", "v"] as [KeyEquivalent]).contains { $0.isSameKey(as: press.key) }
    if !types, !clipboardChord, performShortcut(press, in: entry) { return true }
    return press.key == .escape && dismissTopmostPresentation(in: entry)
  }

  private func moveFocus(_ direction: FocusDirection, in entry: SurfaceEntry) -> Bool {
    let previous = entry.focusManager.focusedID
    guard entry.focusManager.moveFocus(direction) != nil else { return false }
    notifyTextInputFocusEnded(for: previous, in: entry)
    focusDidChange(in: entry)
    entry.needsLayout = true
    wakeHost()
    return true
  }

  /// Runs the innermost `onExitCommand` or `onDeleteCommand` along `chain` that `key` calls for.
  private func performCommand(_ key: KeyEquivalent, along chain: [Node]) -> Bool {
    for node in chain where node.lastEnvironment.isEnabled {
      switch node.keyCommand {
      case .exit(let action) where key == .escape:
        action()
        return true
      case .delete(let action) where key == .delete || key == .deleteForward:
        action()
        return true
      default:
        continue
      }
    }
    return false
  }

  private func performShortcut(_ press: KeyPress, in entry: SurfaceEntry) -> Bool {
    guard let root = entry.rootNode else { return false }
    return performShortcut(press, at: activePresentations(in: root).last?.content ?? root)
  }

  private func performShortcut(_ press: KeyPress, at node: Node) -> Bool {
    guard !node.isHiddenMounted else { return false }
    if case .shortcut(let shortcut) = node.keyCommand, shortcut.matches(press),
      activate(node)
    {
      return true
    }
    return node.shownChildren.contains { performShortcut(press, at: $0) }
  }

  /// Runs the first enabled tap view, tap gesture of one click or control at or under `node`; returns whether there was
  /// one to run. A view that has a shortcut of its own inside keeps what is in it.
  private func activate(_ node: Node) -> Bool {
    if node.lastEnvironment.isEnabled {
      if let tap = node.tapAction {
        tap()
        return true
      }
      // A gesture is given the place of a click, which a key has none of: the middle of the view stands for it.
      if case .tap(let tap) = node.gestureRecognizer, tap.count == 1, !node.isSimultaneousGesture {
        let bounds = node.drawnBounds
        let middle = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
        tap.onEnded(surfacePoint(middle, in: tap.coordinateSpace, of: node))
        return true
      }
      // Space and Return are typing to a text input, which a shortcut is not to do.
      if let spec = node.primitiveSpec, !spec.acceptsTextInput,
        spec.handleKey(.space, []) || spec.handleKey(.enter, [])
      {
        return true
      }
    }
    return node.shownChildren.contains { child in
      if case .shortcut = child.keyCommand { return false }
      return activate(child)
    }
  }

  /// Whether `key` types a character into a text input: neither a control character nor one of the private-use ones
  /// the keys without a character stand for.
  private func isPrintable(_ key: KeyEquivalent) -> Bool {
    key.character.unicodeScalars.allSatisfy { scalar in
      scalar.value >= 0x20 && !(0xF700...0xF8FF).contains(scalar.value)
    }
  }

  private func primitiveKey(for key: KeyEquivalent) -> PrimitiveKey? {
    Self.primitiveKeys.first { Self.equivalent(of: $0).isSameKey(as: key) }
  }

  /// Every `PrimitiveKey`, one for each case of `equivalent(of:)`.
  private static let primitiveKeys: [PrimitiveKey] = [
    .space, .enter, .escape, .tab, .left, .right, .up, .down, .home, .end, .backspace, .delete,
    .pageUp, .pageDown, .a, .c, .v, .x, .z,
  ]

  internal static func equivalent(of key: PrimitiveKey) -> KeyEquivalent {
    switch key {
    case .space: .space
    case .enter: .return
    case .escape: .escape
    case .tab: .tab
    case .left: .leftArrow
    case .right: .rightArrow
    case .up: .upArrow
    case .down: .downArrow
    case .home: .home
    case .end: .end
    case .backspace: .delete
    case .delete: .deleteForward
    case .pageUp: .pageUp
    case .pageDown: .pageDown
    case .a: "a"
    case .c: "c"
    case .v: "v"
    case .x: "x"
    case .z: "z"
    }
  }
}
