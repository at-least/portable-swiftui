import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIPlatform

@MainActor
private final class InteractionLog {
  var pointerActions: [PointerAction] = []
  var keys: [(PrimitiveKey, Bool)] = []
  var activations = 0
}

@MainActor
private struct HostTestControl: CustomPrimitiveView {
  let label: String
  let size: Size
  let log: InteractionLog

  init(label: String, size: Size = Size(width: 80, height: 28), log: InteractionLog) {
    self.label = label
    self.size = size
    self.log = log
  }

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    size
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
    var flags: [String] = []
    if interaction.isHovered { flags.append("hovered") }
    if interaction.isPressed { flags.append("pressed") }
    if interaction.isFocused { flags.append("focused") }
    return AccessibilityInfo(
      role: .button,
      label: label,
      value: flags.joined(separator: ","),
      bounds: frame,
      actions: [.press, .focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    log.pointerActions.append(action)
    if case .clicked(_, .primary, _, _) = action {
      log.activations += 1
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    log.keys.append((key, shift))
    if key == .space || key == .enter {
      log.activations += 1
      return true
    }
    return false
  }
}

private let minimalSpaceKeymap = """
  xkb_keymap {
    xkb_keycodes "(unnamed)" {
      minimum = 8;
      maximum = 255;
      <ESC>  = 9;
      <TAB>  = 23;
      <RTRN> = 36;
      <LCTL> = 37;
      <LFSH> = 50;
      <SPCE> = 65;
    };
    xkb_types "(unnamed)" {
      virtual_modifiers NumLock;
      type "ONE_LEVEL" {
        modifiers = none;
        level_name[Level1] = "Any";
      };
      type "TWO_LEVEL" {
        modifiers = Shift;
        map[Shift] = Level2;
        level_name[Level1] = "Base";
        level_name[Level2] = "Shift";
      };
    };
    xkb_compatibility "(unnamed)" {
      interpret Any+AnyOf(all) { action = SetMods(modifiers=modMapMods,clearLocks); };
    };
    xkb_symbols "(unnamed)" {
      key <ESC>  { [ Escape ] };
      key <TAB>  { [ Tab, ISO_Left_Tab ] };
      key <RTRN> { [ Return ] };
      key <SPCE> { [ space ] };
      key <LFSH> { [ Shift_L ] };
      key <LCTL> { [ Control_L ] };
      modifier_map Shift { <LFSH> };
      modifier_map Control { <LCTL> };
    };
  };
  """

/// A keymap with the acute dead key, which only the locale's compose table turns into a character.
private let deadKeyKeymap = """
  xkb_keymap {
    xkb_keycodes "(unnamed)" {
      minimum = 8;
      maximum = 255;
      <ESC>  = 9;
      <E>    = 26;
      <LCTL> = 37;
      <DEAD> = 100;
    };
    xkb_types "(unnamed)" {
      type "ONE_LEVEL" {
        modifiers = none;
        level_name[Level1] = "Any";
      };
      type "TWO_LEVEL" {
        modifiers = Shift;
        map[Shift] = Level2;
        level_name[Level1] = "Base";
        level_name[Level2] = "Shift";
      };
    };
    xkb_compatibility "(unnamed)" {
      interpret Any+AnyOf(all) { action = SetMods(modifiers=modMapMods,clearLocks); };
    };
    xkb_symbols "(unnamed)" {
      key <ESC>  { [ Escape ] };
      key <E>    { type = "TWO_LEVEL", [ e, E ] };
      key <DEAD> { [ dead_acute ] };
      key <LCTL> { [ Control_L ] };
      modifier_map Control { <LCTL> };
    };
  };
  """

@MainActor
@Suite(.serialized)
struct Stage2PlatformInteractionTests {
  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func waylandKeyboardMapsSpaceKeyAndPreservesTextCommit() throws {
    let keyboard = try WaylandKeyboard()
    #expect(keyboard.loadKeymap(string: minimalSpaceKeymap))

    // Linux evdev KEY_SPACE is 57 (xkb keycode 65).
    let pressEvents = keyboard.handleKey(evdevKeycode: 57, pressed: true)
    #expect(pressEvents == [.keyDown(.space, []), .textCommitted(" ")])

    let releaseEvents = keyboard.handleKey(evdevKeycode: 57, pressed: false)
    #expect(releaseEvents == [.keyUp(.space, [])])

    // With Control active (XKB mod mask bit 2 = 0x04), textCommitted is suppressed while keyDown stays.
    keyboard.applyModifiers(depressed: 0x04, latched: 0, locked: 0, group: 0)
    let ctrlPressEvents = keyboard.handleKey(evdevKeycode: 57, pressed: true)
    #expect(ctrlPressEvents == [.keyDown(.space, [.control])])
  }

  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func waylandKeyboardReportsAModifierChangeOncePerChangeAndNoneDownOnLeave() throws {
    let keyboard = try WaylandKeyboard()
    #expect(keyboard.loadKeymap(string: minimalSpaceKeymap))
    // XKB mod mask bits: Shift is bit 0, Control bit 2. Latched and locked Shift count as effective too.
    #expect(
      keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0) == [
        .modifiersChanged([.shift])
      ])
    // The same mask again is no change.
    #expect(keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0).isEmpty)
    #expect(
      keyboard.applyModifiers(depressed: 0x05, latched: 0, locked: 0, group: 0)
        == [.modifiersChanged([.shift, .control])])
    #expect(
      keyboard.applyModifiers(depressed: 0x04, latched: 0, locked: 0, group: 0) == [
        .modifiersChanged([.control])
      ])
    #expect(
      keyboard.applyModifiers(depressed: 0, latched: 0x01, locked: 0, group: 0) == [
        .modifiersChanged([.shift])
      ])
    #expect(keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0x01, group: 0).isEmpty)
    #expect(
      keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0) == [
        .modifiersChanged([])
      ])
    #expect(keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0).isEmpty)

    // The keys report the modifiers down, as before.
    #expect(
      keyboard.handleKey(evdevKeycode: 57, pressed: true) == [
        .keyDown(.space, []), .textCommitted(" "),
      ])
    _ = keyboard.applyModifiers(depressed: 0x04, latched: 0, locked: 0, group: 0)
    #expect(keyboard.handleKey(evdevKeycode: 57, pressed: true) == [.keyDown(.space, [.control])])

    // The keyboard leaves the window: none is down, and the next mask is reported anew, whatever it was.
    #expect(keyboard.leave() == [.modifiersChanged([])])
    #expect(
      keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0) == [
        .modifiersChanged([])
      ])
    #expect(keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0).isEmpty)
    // Leaving with none reported down says nothing.
    #expect(keyboard.leave().isEmpty)
    // The state was cleared on leaving: a key under a modifier pressed before reports none.
    _ = keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0)
    _ = keyboard.leave()
    #expect(
      keyboard.handleKey(evdevKeycode: 57, pressed: true) == [
        .keyDown(.space, []), .textCommitted(" "),
      ])
  }

  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func waylandKeyboardComposesADeadKeyWithTheLocaleComposeTable() throws {
    let keyboard = try WaylandKeyboard()
    // Debian's libx11-data holds the Compose files under /usr/share/X11/locale, which weston and labwc pull in.
    #expect(
      keyboard.hasComposeTable,
      "xkbcommon found no compose table for the locale; the Compose files of /usr/share/X11/locale are missing"
    )
    #expect(keyboard.loadKeymap(string: deadKeyKeymap))
    // Linux evdev codes: <DEAD> is xkb keycode 100 (evdev 92), <E> is xkb keycode 26 (evdev 18).
    let deadKey: UInt32 = 92
    let eKey: UInt32 = 18

    // The dead key alone commits nothing: it waits for the key it composes with.
    #expect(keyboard.handleKey(evdevKeycode: deadKey, pressed: true).isEmpty)
    #expect(keyboard.handleKey(evdevKeycode: deadKey, pressed: false).isEmpty)

    // The key it was waiting for: "é" is committed, and the key after it is itself again.
    #expect(
      keyboard.handleKey(evdevKeycode: eKey, pressed: true) == [
        .keyDown(.e, []), .textCommitted("é"),
      ])
    _ = keyboard.handleKey(evdevKeycode: eKey, pressed: false)
    #expect(
      keyboard.handleKey(evdevKeycode: eKey, pressed: true) == [
        .keyDown(.e, []), .textCommitted("e"),
      ])
    _ = keyboard.handleKey(evdevKeycode: eKey, pressed: false)

    // Shift pressed while the dead key waits keeps it waiting: the shifted key composes "É".
    _ = keyboard.handleKey(evdevKeycode: deadKey, pressed: true)
    _ = keyboard.handleKey(evdevKeycode: deadKey, pressed: false)
    keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0)  // Shift_L
    #expect(
      keyboard.handleKey(evdevKeycode: eKey, pressed: true) == [
        .keyDown(.e, [.shift]), .textCommitted("É"),
      ])
    _ = keyboard.handleKey(evdevKeycode: eKey, pressed: false)
    keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0)

    // A key that composes nothing with the dead key cancels the sequence, and commits nothing itself.
    _ = keyboard.handleKey(evdevKeycode: deadKey, pressed: true)
    _ = keyboard.handleKey(evdevKeycode: deadKey, pressed: false)
    // <ESC> is xkb keycode 9, evdev 1.
    #expect(keyboard.handleKey(evdevKeycode: 1, pressed: true) == [.keyDown(.escape, [])])
    #expect(
      keyboard.handleKey(evdevKeycode: eKey, pressed: true) == [
        .keyDown(.e, []), .textCommitted("e"),
      ])
    _ = keyboard.handleKey(evdevKeycode: eKey, pressed: false)

    // Control pressed while the dead key waits drops it: the key under Control is not composed, nor is the next one.
    _ = keyboard.handleKey(evdevKeycode: deadKey, pressed: true)
    _ = keyboard.handleKey(evdevKeycode: deadKey, pressed: false)
    keyboard.applyModifiers(depressed: 0x04, latched: 0, locked: 0, group: 0)  // Control_L
    #expect(keyboard.handleKey(evdevKeycode: eKey, pressed: true) == [.keyDown(.e, [.control])])
    _ = keyboard.handleKey(evdevKeycode: eKey, pressed: false)
    keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0)
    #expect(
      keyboard.handleKey(evdevKeycode: eKey, pressed: true) == [
        .keyDown(.e, []), .textCommitted("e"),
      ])
  }

  @Test func viewWindowHostForwardsPointerHoverPressDragReleaseAndLeave() throws {
    let log = InteractionLog()
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(HostTestControl(label: "Primary", log: log))
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))

    let tree = try #require(graph.accessibilityTree(for: surface))
    let bounds = try #require(tree.children.first?.info.bounds)
    let inside = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
    let outside = Point(x: 2, y: 2)

    #expect(
      ViewWindowHost.dispatchEvent(
        .pointerMoved(inside), to: graph, surfaceID: surface, timestamp: 0.0))
    #expect(
      ViewWindowHost.dispatchEvent(
        .pointerDown(inside, button: .primary, clickCount: 1),
        to: graph,
        surfaceID: surface,
        timestamp: 0.1))
    #expect(
      ViewWindowHost.dispatchEvent(
        .pointerDragged(outside), to: graph, surfaceID: surface, timestamp: 0.2))
    #expect(
      ViewWindowHost.dispatchEvent(
        .pointerDragged(inside), to: graph, surfaceID: surface, timestamp: 0.3))
    #expect(
      ViewWindowHost.dispatchEvent(
        .pointerUp(inside, button: .primary), to: graph, surfaceID: surface, timestamp: 0.4))
    #expect(
      ViewWindowHost.dispatchEvent(
        .pointerExited, to: graph, surfaceID: surface, timestamp: 0.5))

    // Uncaptured pointerUp must not trigger a click.
    #expect(
      !ViewWindowHost.dispatchEvent(
        .pointerUp(inside, button: .primary), to: graph, surfaceID: surface, timestamp: 0.6))

    #expect(log.activations == 1)
    let hasHoverEnter = log.pointerActions.contains {
      if case .hoverEntered = $0 { return true }
      return false
    }
    let hasPressed = log.pointerActions.contains {
      if case .pressed(_, .primary, _, 1) = $0 { return true }
      return false
    }
    let hasDraggedOut = log.pointerActions.contains {
      if case .dragged(_, .primary, _, false) = $0 { return true }
      return false
    }
    let hasDraggedBack = log.pointerActions.contains {
      if case .dragged(_, .primary, _, true) = $0 { return true }
      return false
    }
    let hasReleased = log.pointerActions.contains {
      if case .released(_, .primary, _, true) = $0 { return true }
      return false
    }
    let hasHoverExit = log.pointerActions.contains {
      if case .hoverExited = $0 { return true }
      return false
    }
    #expect(hasHoverEnter)
    #expect(hasPressed)
    #expect(hasDraggedOut)
    #expect(hasDraggedBack)
    #expect(hasReleased)
    #expect(hasHoverExit)
  }

  @Test func viewWindowHostRoutesTabFocusTraversalAndSpaceEnterActivation() {
    let firstLog = InteractionLog()
    let secondLog = InteractionLog()
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let root = HStack(spacing: 10) {
      HostTestControl(label: "First", log: firstLog)
      HostTestControl(label: "Second", log: secondLog)
    }
    let surface = graph.addSurface(root)
    _ = graph.render(surface: surface, in: Size(width: 240, height: 60))

    // Space before any control is focused is unhandled.
    #expect(
      !ViewWindowHost.dispatchEvent(
        .keyDown(.space, []), to: graph, surfaceID: surface, timestamp: 0.0))

    // Tab focuses First, Space activates First.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.1))
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.space, []), to: graph, surfaceID: surface, timestamp: 0.2))
    #expect(firstLog.activations == 1)
    #expect(secondLog.activations == 0)

    // Tab moves focus to Second, Enter activates Second.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, []), to: graph, surfaceID: surface, timestamp: 0.3))
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.enter, []), to: graph, surfaceID: surface, timestamp: 0.4))
    #expect(firstLog.activations == 1)
    #expect(secondLog.activations == 1)

    // Shift-Tab moves focus back to First; unhandled navigation key returns false.
    #expect(
      ViewWindowHost.dispatchEvent(
        .keyDown(.tab, [.shift]), to: graph, surfaceID: surface, timestamp: 0.5))
    #expect(
      !ViewWindowHost.dispatchEvent(
        .keyDown(.escape, []), to: graph, surfaceID: surface, timestamp: 0.6))
    #expect(
      firstLog.keys.contains { $0.0 == .space && $0.1 == false })
    #expect(
      firstLog.keys.contains { $0.0 == .escape && $0.1 == false })
    #expect(
      secondLog.keys.contains { $0.0 == .enter && $0.1 == false })
  }

  @Test func animationDriverSettlesWithZeroIdleTicks() async {
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let log = InteractionLog()
    let surface = graph.addSurface(HostTestControl(label: "Animated", log: log))
    _ = graph.render(surface: surface, in: Size(width: 100, height: 40))

    // No active animation -> zero ticks, zero display requests.
    var displayRequests = 0
    let idleTicks = await ViewWindowHost.runAnimationLoop(
      graph: graph,
      surfaceID: surface,
      elapsedSeconds: { 0 },
      interval: .milliseconds(1),
      requestDisplay: { displayRequests += 1 })
    #expect(idleTicks == 0)
    #expect(displayRequests == 0)

    // Start a 0.05 s linear animation with synthetic 0.02 s steps.
    let track = AnimationTrackID("opacity")
    graph.startAnimation(
      surface: surface,
      id: track,
      from: 0,
      to: 1,
      animation: .linear(duration: 0.05),
      at: 0)
    #expect(graph.hasActiveAnimations(for: surface))

    var syntheticTime = 0.0
    let activeTicks = await ViewWindowHost.runAnimationLoop(
      graph: graph,
      surfaceID: surface,
      elapsedSeconds: {
        syntheticTime += 0.02
        return syntheticTime
      },
      interval: .milliseconds(1),
      requestDisplay: { displayRequests += 1 })
    #expect(activeTicks == 3)
    #expect(displayRequests == 3)
    #expect(!graph.hasActiveAnimations(for: surface))

    // Once settled, subsequent runs perform zero ticks and zero display requests.
    let postSettleTicks = await ViewWindowHost.runAnimationLoop(
      graph: graph,
      surfaceID: surface,
      elapsedSeconds: {
        syntheticTime += 0.02
        return syntheticTime
      },
      interval: .milliseconds(1),
      requestDisplay: { displayRequests += 1 })
    #expect(postSettleTicks == 0)
    #expect(displayRequests == 3)
  }

  @Test func animationDriverStopsImmediatelyWhenCancelled() async {
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let log = InteractionLog()
    let surface = graph.addSurface(HostTestControl(label: "Cancelable", log: log))
    _ = graph.render(surface: surface, in: Size(width: 100, height: 40))

    graph.startAnimation(
      surface: surface,
      id: AnimationTrackID("long"),
      from: 0,
      to: 1,
      animation: .linear(duration: 10.0),
      at: 0)

    var cancelled = false
    var displayRequests = 0
    let ticks = await ViewWindowHost.runAnimationLoop(
      graph: graph,
      surfaceID: surface,
      elapsedSeconds: {
        cancelled = true
        return 0.016
      },
      interval: .milliseconds(1),
      isCancelled: { cancelled },
      requestDisplay: { displayRequests += 1 })
    #expect(ticks == 1)
    #expect(displayRequests == 1)
    #expect(graph.hasActiveAnimations(for: surface))
  }
}
