import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIPlatform

/// A keymap of the acute dead key and E.
private let deadKeyKeymap = """
  xkb_keymap {
    xkb_keycodes "(unnamed)" {
      minimum = 8;
      maximum = 255;
      <E> = 26;
      <DEAD> = 100;
    };
    xkb_types "(unnamed)" {
      type "ONE_LEVEL" { modifiers = none; map[none] = 1; level_name[1] = "Any"; };
    };
    xkb_compatibility "(unnamed)" {
      interpret Any+AnyOf(all) { action = SetMods(modifiers=modMapMods,clearLocks); };
    };
    xkb_symbols "(unnamed)" {
      key <E> { [ e ] };
      key <DEAD> { [ dead_acute ] };
    };
  };
  """

/// A keymap of the ten digits and S, whose second levels are those of a US layout, and of a key that has its digit
/// on the second level, as `<AE01>` of a French one.
private let letterAndDigitKeymap = """
  xkb_keymap {
    xkb_keycodes "(unnamed)" {
      minimum = 8;
      maximum = 255;
      <AE01> = 10;
      <AE02> = 11;
      <AE03> = 12;
      <AE04> = 13;
      <AE05> = 14;
      <AE06> = 15;
      <AE07> = 16;
      <AE08> = 17;
      <AE09> = 18;
      <AE10> = 19;
      <AE12> = 20;
      <S> = 39;
    };
    xkb_types "(unnamed)" {
      type "ONE_LEVEL" { modifiers = none; map[none] = 1; level_name[1] = "Any"; };
      type "TWO_LEVEL" {
        modifiers = Shift;
        map[Shift] = 2;
        level_name[1] = "Base";
        level_name[2] = "Shift";
      };
    };
    xkb_compatibility "(unnamed)" {
      interpret Any+AnyOf(all) { action = SetMods(modifiers=modMapMods,clearLocks); };
    };
    xkb_symbols "(unnamed)" {
      key <AE01> { type = "TWO_LEVEL", [ 1, exclam ] };
      key <AE02> { type = "TWO_LEVEL", [ 2, at ] };
      key <AE03> { type = "TWO_LEVEL", [ 3, numbersign ] };
      key <AE04> { type = "TWO_LEVEL", [ 4, dollar ] };
      key <AE05> { type = "TWO_LEVEL", [ 5, percent ] };
      key <AE06> { type = "TWO_LEVEL", [ 6, asciicircum ] };
      key <AE07> { type = "TWO_LEVEL", [ 7, ampersand ] };
      key <AE08> { type = "TWO_LEVEL", [ 8, asterisk ] };
      key <AE09> { type = "TWO_LEVEL", [ 9, parenleft ] };
      key <AE10> { type = "TWO_LEVEL", [ 0, parenright ] };
      key <AE12> { type = "TWO_LEVEL", [ ampersand, 1 ] };
      key <S> { type = "TWO_LEVEL", [ s, S ] };
    };
  };
  """

/// A keymap of the Shift key alone.
private let shiftKeymap = """
  xkb_keymap {
    xkb_keycodes "(unnamed)" {
      minimum = 8;
      maximum = 255;
      <LFSH> = 50;
    };
    xkb_types "(unnamed)" {
      type "ONE_LEVEL" { modifiers = none; map[none] = 1; level_name[1] = "Any"; };
    };
    xkb_compatibility "(unnamed)" {
      interpret Any+AnyOf(all) { action = SetMods(modifiers=modMapMods,clearLocks); };
    };
    xkb_symbols "(unnamed)" {
      key <LFSH> { [ Shift_L ] };
      modifier_map Shift { <LFSH> };
    };
  };
  """

/// The modifier keys a window is told of, on both systems: the tracker that reports a change once, the Win32 key
/// messages that read the keys again at each message, what `ViewWindowHost` keeps of them, and what either keyboard says
/// as its window loses it. The Wayland keyboard reads the modifiers through libxkbcommon, on Linux alone, as
/// `Stage2PlatformInteractionTests` covers.
@MainActor
struct WindowModifiersTests {
  @Test func aTrackerReportsAModifierChangeOnceAndANewReportAfterForgetting() {
    var tracker = ModifierKeyTracker()
    #expect(tracker.lastReported == nil)
    // The first report is a change, even of none down.
    #expect(tracker.report([]) == [])
    #expect(tracker.lastReported == [])
    #expect(tracker.report([]) == nil)
    #expect(tracker.report([.shift]) == [.shift])
    #expect(tracker.report([.shift]) == nil)
    #expect(tracker.report([.shift, .control]) == [.shift, .control])
    #expect(tracker.report([.control]) == [.control])
    #expect(tracker.report([]) == [])
    // Forgotten, as when the keyboard leaves: the next report is a change whatever it says.
    tracker.forget()
    #expect(tracker.lastReported == nil)
    #expect(tracker.report([]) == [])
    #expect(tracker.report([]) == nil)
  }

  @Test func win32ModifierKeysAreShiftControlAltAndEitherWindowsKey() {
    #expect(Win32ModifierKeys.modifiers { _ in false } == [])
    let keys = Win32ModifierKeys.self
    #expect(Win32ModifierKeys.modifiers { $0 == keys.vkShift } == [.shift])
    #expect(Win32ModifierKeys.modifiers { $0 == keys.vkControl } == [.control])
    #expect(Win32ModifierKeys.modifiers { $0 == keys.vkMenu } == [.option])
    #expect(Win32ModifierKeys.modifiers { $0 == keys.vkLeftWindows } == [.command])
    #expect(Win32ModifierKeys.modifiers { $0 == keys.vkRightWindows } == [.command])
    // Every modifier and a key that is none: the key takes no part.
    let down: Set<UInt32> = [
      keys.vkShift, keys.vkControl, keys.vkMenu, keys.vkLeftWindows, keys.vkRightWindows,
      Win32KeyMapping.vkA,
    ]
    #expect(
      Win32ModifierKeys.modifiers { down.contains($0) } == [.shift, .control, .option, .command])
    // The codes are the virtual keys Windows names them by.
    #expect(
      [
        keys.vkShift, keys.vkControl, keys.vkMenu, keys.vkLeftWindows, keys.vkRightWindows,
      ] == [0x10, 0x11, 0x12, 0x5B, 0x5C])
  }

  @Test func win32KeyMessagesReportAModifierOnceThenTheKeyWithTheModifiersDown() {
    var state = Win32KeyboardState()
    var down: Set<UInt32> = []
    func isKeyDown(_ key: UInt32) -> Bool { down.contains(key) }
    let (shift, menu, leftWindows, rightWindows, control) = (
      Win32ModifierKeys.vkShift, Win32ModifierKeys.vkMenu, Win32ModifierKeys.vkLeftWindows,
      Win32ModifierKeys.vkRightWindows, Win32ModifierKeys.vkControl
    )

    // Shift goes down: its message reports it, and the repeat of the message while it is held reports nothing.
    down.insert(shift)
    #expect(state.keyDown(virtualKey: shift, isKeyDown: isKeyDown) == [.modifiersChanged([.shift])])
    #expect(state.keyDown(virtualKey: shift, isKeyDown: isKeyDown).isEmpty)
    #expect(state.reportedModifiers == [.shift])
    // A key under it carries it; a key that is neither a `Key` nor a modifier, as F1, says nothing.
    #expect(
      state.keyDown(virtualKey: Win32KeyMapping.vkA, isKeyDown: isKeyDown) == [
        .keyDown(.a, [.shift])
      ])
    #expect(state.keyDown(virtualKey: 0x70, isKeyDown: isKeyDown).isEmpty)
    // Shift comes up: its message reports none down.
    down.remove(shift)
    #expect(state.keyUp(virtualKey: shift, isKeyDown: isKeyDown) == [.modifiersChanged([])])
    #expect(state.reportedModifiers == [])

    // Alt goes down and up by a system key message, and is Option.
    down.insert(menu)
    #expect(state.keyDown(virtualKey: menu, isKeyDown: isKeyDown) == [.modifiersChanged([.option])])
    #expect(
      state.keyUp(virtualKey: Win32KeyMapping.vkA, isKeyDown: isKeyDown) == [.keyUp(.a, [.option])])
    down.remove(menu)
    #expect(state.keyUp(virtualKey: menu, isKeyDown: isKeyDown) == [.modifiersChanged([])])

    // Either Windows key is one Command: the second going down changes nothing.
    down.formUnion([leftWindows, rightWindows])
    #expect(
      state.keyDown(virtualKey: leftWindows, isKeyDown: isKeyDown) == [
        .modifiersChanged([.command])
      ])
    #expect(state.keyDown(virtualKey: rightWindows, isKeyDown: isKeyDown).isEmpty)
    down.remove(leftWindows)
    #expect(state.keyUp(virtualKey: leftWindows, isKeyDown: isKeyDown).isEmpty)
    down.remove(rightWindows)
    #expect(state.keyUp(virtualKey: rightWindows, isKeyDown: isKeyDown) == [.modifiersChanged([])])

    // Keys down before a message reads them: the change goes before the key's own event, of the same message.
    down.formUnion([control, shift])
    #expect(
      state.keyDown(virtualKey: Win32KeyMapping.vkC, isKeyDown: isKeyDown)
        == [.modifiersChanged([.control, .shift]), .keyDown(.c, [.control, .shift])])
    down.subtract([control, shift])
    #expect(
      state.keyUp(virtualKey: Win32KeyMapping.vkC, isKeyDown: isKeyDown)
        == [.modifiersChanged([]), .keyUp(.c, [])])
    #expect(state.reportedModifiers == [])
  }

  @Test func afterADeactivationTheNextWin32KeyMessageReportsTheModifiersAnew() {
    var state = Win32KeyboardState()
    var down: Set<UInt32> = [Win32ModifierKeys.vkShift]
    func isKeyDown(_ key: UInt32) -> Bool { down.contains(key) }
    #expect(
      state.keyDown(virtualKey: Win32ModifierKeys.vkShift, isKeyDown: isKeyDown)
        == [.modifiersChanged([.shift])])
    #expect(state.deactivate() == .modifiersChanged([]))
    #expect(state.reportedModifiers == nil)
    // Held down through the deactivation: Shift is reported again, as the window was told none down when it lost focus.
    #expect(
      state.keyDown(virtualKey: Win32KeyMapping.vkA, isKeyDown: isKeyDown)
        == [.modifiersChanged([.shift]), .keyDown(.a, [.shift])])
    // Released while another window had the keys: none down is the change it is for this window.
    down = []
    #expect(state.deactivate() == .modifiersChanged([]))
    #expect(
      state.keyUp(virtualKey: Win32KeyMapping.vkA, isKeyDown: isKeyDown)
        == [.modifiersChanged([]), .keyUp(.a, [])])
    #expect(
      state.keyUp(virtualKey: Win32KeyMapping.vkA, isKeyDown: isKeyDown) == [.keyUp(.a, [])])
  }

  @Test func aWin32DeactivationSaysNoneDownOnlyWhereSomeWereReportedDown() {
    var state = Win32KeyboardState()
    // Nothing reported yet.
    #expect(state.deactivate() == nil)
    var down: Set<UInt32> = []
    func isKeyDown(_ key: UInt32) -> Bool { down.contains(key) }
    // None down reported.
    _ = state.keyDown(virtualKey: Win32KeyMapping.vkA, isKeyDown: isKeyDown)
    #expect(state.reportedModifiers == [])
    #expect(state.deactivate() == nil)
    down = [Win32ModifierKeys.vkControl]
    _ = state.keyDown(virtualKey: Win32ModifierKeys.vkControl, isKeyDown: isKeyDown)
    #expect(state.deactivate() == .modifiersChanged([]))
    // Once.
    #expect(state.deactivate() == nil)
  }

  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func aWaylandKeyboardThatNeverReportedAModifierLeavesInSilence() throws {
    let keyboard = try WaylandKeyboard()
    #expect(keyboard.leave() == [])
    #expect(keyboard.loadKeymap(string: shiftKeymap))
    #expect(keyboard.leave() == [])
  }

  /// A window that closed while a modifier was held leaves no window to tell; the keyboard is cleared all the same.
  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func aWaylandKeyboardReleasedWithNoWindowForgetsTheModifiers() throws {
    let keyboard = try WaylandKeyboard()
    #expect(keyboard.loadKeymap(string: shiftKeymap))
    // XKB mod mask bit 0 is Shift.
    #expect(
      keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0) == [
        .modifiersChanged([.shift])
      ])
    _ = keyboard.release()
    #expect(keyboard.modifiers == [])
    // The next window is told of the Shift still held.
    #expect(
      keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0) == [
        .modifiersChanged([.shift])
      ])
    #expect(keyboard.release() == [.modifiersChanged([])])
  }

  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func aReleasedWaylandKeyboardDropsADeadKeyThatWaits() throws {
    let keyboard = try WaylandKeyboard()
    #expect(keyboard.hasComposeTable)
    #expect(keyboard.loadKeymap(string: deadKeyKeymap))
    // Linux evdev codes, 8 below the keymap's: <DEAD> is 92 and <E> is 18.
    #expect(keyboard.handleKey(evdevKeycode: 92, pressed: true).isEmpty)
    _ = keyboard.release()
    #expect(
      keyboard.handleKey(evdevKeycode: 18, pressed: true) == [
        .keyDown(.e, []), .textCommitted("e"),
      ])
  }

  @Test(.enabled(if: Machine.isLinux, "WaylandKeyboard uses libxkbcommon and Linux timerfd"))
  func aWaylandKeyboardReportsLettersAndDigitsWithAndWithoutModifiers() throws {
    let keyboard = try WaylandKeyboard()
    #expect(keyboard.loadKeymap(string: letterAndDigitKeymap))
    // Linux evdev codes: the digits 1 to 9 and then 0 are 2 to 11, and S is 31.
    let digits: [(Key, String)] = [
      (.digit1, "1"), (.digit2, "2"), (.digit3, "3"), (.digit4, "4"), (.digit5, "5"),
      (.digit6, "6"), (.digit7, "7"), (.digit8, "8"), (.digit9, "9"), (.digit0, "0"),
    ]
    let cases = zip(UInt32(2)...11, digits).map { ($0, $1.0, $1.1) } + [(31, .s, "s")]
    for (code, key, text) in cases {
      #expect(
        keyboard.handleKey(evdevKeycode: code, pressed: true) == [
          .keyDown(key, []), .textCommitted(text),
        ])
      #expect(keyboard.handleKey(evdevKeycode: code, pressed: false) == [.keyUp(key, [])])
    }
    // XKB mod mask bits: Control is bit 2 and Logo, which is Command, bit 6. Neither types text.
    let chords: [(UInt32, KeyModifiers)] = [(0x04, .control), (0x40, .command)]
    for (mask, modifiers) in chords {
      keyboard.applyModifiers(depressed: mask, latched: 0, locked: 0, group: 0)
      for (code, key, _) in cases {
        #expect(
          keyboard.handleKey(evdevKeycode: code, pressed: true) == [.keyDown(key, modifiers)])
        #expect(keyboard.handleKey(evdevKeycode: code, pressed: false) == [.keyUp(key, modifiers)])
      }
    }
    // Shift (bit 0) makes the S its capital and a digit its punctuation, which are the same keys.
    keyboard.applyModifiers(depressed: 0x01, latched: 0, locked: 0, group: 0)
    let shifted = ["!", "@", "#", "$", "%", "^", "&", "*", "(", ")", "S"]
    for ((code, key, _), text) in zip(cases, shifted) {
      #expect(
        keyboard.handleKey(evdevKeycode: code, pressed: true) == [
          .keyDown(key, [.shift]), .textCommitted(text),
        ])
      #expect(keyboard.handleKey(evdevKeycode: code, pressed: false) == [.keyUp(key, [.shift])])
    }
    keyboard.applyModifiers(depressed: 0x41, latched: 0, locked: 0, group: 0)
    for (code, key, _) in cases {
      #expect(
        keyboard.handleKey(evdevKeycode: code, pressed: true) == [
          .keyDown(key, [.shift, .command])
        ])
      #expect(
        keyboard.handleKey(evdevKeycode: code, pressed: false) == [.keyUp(key, [.shift, .command])])
    }
    // <AE12> is evdev 12: its digit is the key's on both levels, as Windows reports the key.
    keyboard.applyModifiers(depressed: 0, latched: 0, locked: 0, group: 0)
    #expect(
      keyboard.handleKey(evdevKeycode: 12, pressed: true) == [
        .keyDown(.digit1, []), .textCommitted("&"),
      ])
  }

  @Test func aHostHoldsTheModifiersOfTheLastChangeAndNoneOnceDeactivated() throws {
    #expect(
      ViewWindowHost.currentModifiers(after: .modifiersChanged([.shift]), held: []) == [.shift])
    #expect(
      ViewWindowHost.currentModifiers(after: .modifiersChanged([.control]), held: [.shift])
        == [.control])
    #expect(ViewWindowHost.currentModifiers(after: .modifiersChanged([]), held: [.control]) == [])
    // Deactivation clears them: the keys held are another window's to see. Activation and every other event keep
    // what is held.
    #expect(ViewWindowHost.currentModifiers(after: .focusChanged(false), held: [.command]) == [])
    #expect(
      ViewWindowHost.currentModifiers(after: .focusChanged(true), held: [.option]) == [.option])
    #expect(ViewWindowHost.currentModifiers(after: .keyDown(.a, [.shift]), held: []) == [])
    #expect(
      ViewWindowHost.currentModifiers(after: .keyUp(.a, [.shift]), held: [.control]) == [.control])
    #expect(
      ViewWindowHost.currentModifiers(
        after: .chromeChanged(WindowChromeState()), held: [.control]) == [.control])
    #expect(ViewWindowHost.currentModifiers(after: .pointerExited, held: [.control]) == [.control])

    // A modifiers change is no input to the views: it asks for no redraw of its own.
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(Text("Modifiers"))
    #expect(
      !ViewWindowHost.dispatchEvent(
        .modifiersChanged([.shift]), to: graph, surfaceID: surface, timestamp: 0))
  }
}
