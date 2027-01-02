#if os(Linux)
  import CDispatchMainQueue
  import CXKBCommon
  import Glibc
  import PortableSwiftUI

  /// Handles `wl_keyboard` keymap translation via `libxkbcommon`, dead-key composition via its compose table, the
  /// modifiers down, and key repeat via a Linux `timerfd`.
  @MainActor
  @safe
  final class WaylandKeyboard {
    private var context: OpaquePointer?
    private var keymap: OpaquePointer?
    private var state: OpaquePointer?
    /// The compose table of the locale, and the state machine that dead keys and compose sequences go through. Both
    /// `nil` where the system has no compose table for the locale: a dead key then commits nothing and the next key its
    /// own character.
    private var composeTable: OpaquePointer?
    private var composeState: OpaquePointer?

    /// Non-blocking `CLOCK_MONOTONIC` timerfd monitored directly in the main `poll()` loop.
    let repeatTimerFd: Int32
    private var repeatRatePerSecond: Int32 = 25
    private var repeatDelayMilliseconds: Int32 = 400
    private var repeatingKeycode: UInt32?

    /// The modifiers down, as the last `wl_keyboard.modifiers` made them.
    private(set) var modifiers: KeyModifiers = []
    /// What was last reported to the window in a `.modifiersChanged`, so that the same mask again reports none.
    private var reportedModifiers = ModifierKeyTracker()

    /// Whether the locale's compose table was loaded, so that dead keys compose.
    var hasComposeTable: Bool {
      unsafe composeState != nil
    }

    init() throws {
      let fd = timerfd_create(CLOCK_MONOTONIC, Int32(TFD_NONBLOCK | TFD_CLOEXEC))
      guard fd >= 0 else {
        let code = errno
        throw PlatformError.systemCallFailed(
          function: "timerfd_create", code: code, reason: unsafe String(cString: strerror(code)))
      }
      repeatTimerFd = fd
      unsafe context = unsafe xkb_context_new(XKB_CONTEXT_NO_FLAGS)
      guard unsafe context != nil else {
        _ = close(fd)
        throw PlatformError.systemCallFailed(
          function: "xkb_context_new", code: 0, reason: "could not create xkbcommon context")
      }
      loadComposeTable()
    }

    isolated deinit {
      disarmRepeat()
      _ = close(repeatTimerFd)
      if let compose = unsafe composeState { unsafe xkb_compose_state_unref(compose) }
      if let table = unsafe composeTable { unsafe xkb_compose_table_unref(table) }
      if let state = unsafe state { unsafe xkb_state_unref(state) }
      if let keymap = unsafe keymap { unsafe xkb_keymap_unref(keymap) }
      if let context = unsafe context { unsafe xkb_context_unref(context) }
    }

    func setRepeatInfo(rate: Int32, delay: Int32) {
      repeatRatePerSecond = max(0, rate)
      repeatDelayMilliseconds = max(0, delay)
      if repeatRatePerSecond == 0 {
        disarmRepeat()
      }
    }

    func applyKeymap(format: UInt32, fd: Int32, size: UInt32) {
      defer { _ = close(fd) }
      guard format == 1, size > 0, let context = unsafe context else { return }
      let mapped = unsafe mmap(nil, Int(size), PROT_READ, MAP_PRIVATE, fd, 0)
      guard unsafe mapped != MAP_FAILED, let mapped = unsafe mapped else {
        printNote("mmap failed while loading Wayland keymap")
        return
      }
      defer { _ = unsafe munmap(mapped, Int(size)) }
      let chars = unsafe mapped.assumingMemoryBound(to: CChar.self)
      _ = unsafe compileKeymap(context: context, chars: chars)
    }

    func loadKeymap(string: String) -> Bool {
      guard let context = unsafe context else { return false }
      return string.withCString { chars in
        unsafe compileKeymap(context: context, chars: chars)
      }
    }

    @unsafe
    private func compileKeymap(context: OpaquePointer, chars: UnsafePointer<CChar>) -> Bool {
      guard
        let newKeymap = unsafe xkb_keymap_new_from_string(
          context, chars, XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS),
        let newState = unsafe xkb_state_new(newKeymap)
      else {
        printNote("xkbcommon could not compile compositor keymap")
        return false
      }
      if let oldState = unsafe state { unsafe xkb_state_unref(oldState) }
      if let oldKeymap = unsafe keymap { unsafe xkb_keymap_unref(oldKeymap) }
      unsafe keymap = unsafe newKeymap
      unsafe state = unsafe newState
      return true
    }

    /// Applies a `wl_keyboard.modifiers` mask. Returns the `.modifiersChanged` event it makes, where the modifiers differ
    /// from the ones last reported to the window, and none where they are the same.
    @discardableResult
    func applyModifiers(depressed: UInt32, latched: UInt32, locked: UInt32, group: UInt32)
      -> [WindowEvent]
    {
      guard let state = unsafe state else { return [] }
      _ = unsafe xkb_state_update_mask(state, depressed, latched, locked, 0, 0, group)
      let updated = unsafe Self.activeModifiers(of: state)
      modifiers = updated
      if updated.contains(.control) || updated.contains(.command) {
        resetCompose()
      }
      let events: [WindowEvent] =
        reportedModifiers.report(updated).map { [.modifiersChanged($0)] } ?? []
      return events
    }

    /// The keyboard left the window: no key of it is down in the window any more, so the state is cleared, the window is
    /// told that no modifier is down where it was told some were, and the next mask is reported anew.
    func leave() -> [WindowEvent] {
      if let state = unsafe state {
        _ = unsafe xkb_state_update_mask(state, 0, 0, 0, 0, 0, 0)
      }
      modifiers = []
      return reportedModifiers.release().map { [.modifiersChanged($0)] } ?? []
    }

    /// The keyboard is gone from its window, by `wl_keyboard.leave` or with the seat's keyboard: repeating and any
    /// compose sequence stop, and the events are those of `leave()`, cleared whether or not a window is left to get them.
    func release() -> [WindowEvent] {
      disarmRepeat()
      resetCompose()
      return leave()
    }

    /// The `KeyModifiers` of the modifiers that `xkb_state_mod_name_is_active` finds effective in `state`.
    @unsafe
    private static func activeModifiers(of state: OpaquePointer) -> KeyModifiers {
      var updated: KeyModifiers = []
      if unsafe xkb_state_mod_name_is_active(state, XKB_MOD_NAME_SHIFT, XKB_STATE_MODS_EFFECTIVE)
        > 0
      {
        updated.insert(.shift)
      }
      if unsafe xkb_state_mod_name_is_active(state, XKB_MOD_NAME_CTRL, XKB_STATE_MODS_EFFECTIVE) > 0
      {
        updated.insert(.control)
      }
      if unsafe xkb_state_mod_name_is_active(state, XKB_MOD_NAME_ALT, XKB_STATE_MODS_EFFECTIVE) > 0
      {
        updated.insert(.option)
      }
      if unsafe xkb_state_mod_name_is_active(state, XKB_MOD_NAME_LOGO, XKB_STATE_MODS_EFFECTIVE) > 0
      {
        updated.insert(.command)
      }
      return updated
    }

    func handleKey(evdevKeycode: UInt32, pressed: Bool) -> [WindowEvent] {
      let xkbKeycode = evdevKeycode &+ 8
      if !pressed {
        if repeatingKeycode == xkbKeycode { disarmRepeat() }
        if let key = translateKey(xkbKeycode: xkbKeycode) {
          return [.keyUp(key, modifiers)]
        }
        return []
      }

      if shouldRepeat(xkbKeycode: xkbKeycode) {
        armRepeat(xkbKeycode: xkbKeycode)
      } else {
        disarmRepeat()
      }
      return eventsForPress(xkbKeycode: xkbKeycode)
    }

    func handleRepeatTimer() -> [WindowEvent] {
      var expirations: UInt64 = 0
      let bytes = unsafe read(repeatTimerFd, &expirations, MemoryLayout<UInt64>.size)
      guard bytes == MemoryLayout<UInt64>.size, expirations > 0, let keycode = repeatingKeycode
      else {
        return []
      }
      // Emit one repeat per wake to prevent unbounded backlog on a paused frame.
      return eventsForPress(xkbKeycode: keycode)
    }

    func disarmRepeat() {
      repeatingKeycode = nil
      var spec = itimerspec(
        it_interval: timespec(tv_sec: 0, tv_nsec: 0),
        it_value: timespec(tv_sec: 0, tv_nsec: 0))
      _ = unsafe timerfd_settime(repeatTimerFd, 0, &spec, nil)
    }

    /// Drops a dead key that waits for the key it composes with: the keyboard focus left, or Control or Command was
    /// pressed, under which no key is fed to the compose state. The keys of every other kind take care of themselves:
    /// `xkb_compose_state_feed` cancels a sequence a key does not advance, and ignores modifier keysyms, so Shift
    /// during a dead key keeps it waiting.
    func resetCompose() {
      guard let compose = unsafe composeState else { return }
      unsafe xkb_compose_state_reset(compose)
    }

    /// Loads the compose table of the process's locale (`platformComposeLocale()`).
    private func loadComposeTable() {
      let locale = platformComposeLocale()
      guard let context = unsafe context,
        let table = unsafe xkb_compose_table_new_from_locale(
          context, locale, XKB_COMPOSE_COMPILE_NO_FLAGS)
      else {
        printNote("xkbcommon has no compose table for locale \(locale); dead keys do not compose")
        return
      }
      unsafe composeTable = unsafe table
      unsafe composeState = unsafe xkb_compose_state_new(table, XKB_COMPOSE_STATE_NO_FLAGS)
    }

    private func shouldRepeat(xkbKeycode: UInt32) -> Bool {
      guard repeatRatePerSecond > 0, let keymap = unsafe keymap else { return false }
      return unsafe xkb_keymap_key_repeats(keymap, xkbKeycode) != 0
    }

    private func armRepeat(xkbKeycode: UInt32) {
      repeatingKeycode = xkbKeycode
      let delayNs = Int64(repeatDelayMilliseconds) * 1_000_000
      let intervalNs = Int64(1_000_000_000) / Int64(max(1, repeatRatePerSecond))
      var spec = itimerspec(
        it_interval: timespec(
          tv_sec: Int(intervalNs / 1_000_000_000), tv_nsec: Int(intervalNs % 1_000_000_000)),
        it_value: timespec(
          tv_sec: Int(delayNs / 1_000_000_000), tv_nsec: Int(delayNs % 1_000_000_000)))
      _ = unsafe timerfd_settime(repeatTimerFd, 0, &spec, nil)
    }

    private func eventsForPress(xkbKeycode: UInt32) -> [WindowEvent] {
      var events: [WindowEvent] = []
      if let key = translateKey(xkbKeycode: xkbKeycode) {
        events.append(.keyDown(key, modifiers))
      }
      if !modifiers.contains(.control), !modifiers.contains(.command) {
        switch composedText(xkbKeycode: xkbKeycode) {
        case .suppressed:
          break
        case .none:
          if let text = translateUTF8(xkbKeycode: xkbKeycode) {
            events.append(.textCommitted(text))
          }
        case .composed(let text):
          events.append(.textCommitted(text))
        }
      }
      return events
    }

    /// What the compose state made of the key, when there is one.
    private enum Composition {
      /// The key began or is part of a compose sequence, or ended one that composes nothing: nothing is committed.
      case suppressed
      /// The key takes no part in one: its own character is committed.
      case none
      /// The key ended a sequence that composes `text`.
      case composed(String)
    }

    private func composedText(xkbKeycode: UInt32) -> Composition {
      guard let state = unsafe state, let compose = unsafe composeState else { return .none }
      _ = unsafe xkb_compose_state_feed(
        compose, unsafe xkb_state_key_get_one_sym(state, xkbKeycode))
      switch unsafe xkb_compose_state_get_status(compose) {
      case XKB_COMPOSE_COMPOSING:
        return .suppressed
      case XKB_COMPOSE_CANCELLED:
        unsafe xkb_compose_state_reset(compose)
        return .suppressed
      case XKB_COMPOSE_COMPOSED:
        let needed = unsafe xkb_compose_state_get_utf8(compose, nil, 0)
        var buffer = [CChar](repeating: 0, count: Int(max(0, needed)) + 1)
        let written = buffer.withUnsafeMutableBufferPointer { ptr in
          unsafe xkb_compose_state_get_utf8(compose, ptr.baseAddress, ptr.count)
        }
        unsafe xkb_compose_state_reset(compose)
        guard written > 0 else { return .suppressed }
        let text = String(
          decoding: buffer.prefix(Int(written)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return text.isEmpty ? .suppressed : .composed(text)
      default:
        return .none
      }
    }

    private func translateKey(xkbKeycode: UInt32) -> Key? {
      guard let state = unsafe state else { return nil }
      let sym = unsafe xkb_state_key_get_one_sym(state, xkbKeycode)
      switch Int32(bitPattern: sym) {
      case XKB_KEY_a...XKB_KEY_z: return Key.letters[Int(Int32(bitPattern: sym) - XKB_KEY_a)]
      case XKB_KEY_A...XKB_KEY_Z: return Key.letters[Int(Int32(bitPattern: sym) - XKB_KEY_A)]
      case XKB_KEY_0...XKB_KEY_9: return Key.digits[Int(Int32(bitPattern: sym) - XKB_KEY_0)]
      case XKB_KEY_Left: return .left
      case XKB_KEY_Right: return .right
      case XKB_KEY_Up: return .up
      case XKB_KEY_Down: return .down
      case XKB_KEY_Home: return .home
      case XKB_KEY_End: return .end
      case XKB_KEY_Page_Up: return .pageUp
      case XKB_KEY_Page_Down: return .pageDown
      case XKB_KEY_BackSpace: return .backspace
      case XKB_KEY_Delete: return .delete
      case XKB_KEY_Return, XKB_KEY_KP_Enter: return .enter
      case XKB_KEY_Escape: return .escape
      case XKB_KEY_Tab, XKB_KEY_ISO_Left_Tab: return .tab
      case XKB_KEY_space: return .space
      default: return digitKey(xkbKeycode: xkbKeycode)
      }
    }

    /// The digit that the key carries on its first or second level, whichever the modifiers down select: Shift makes a
    /// digit of a US layout its punctuation, and a French layout has the digit under Shift alone. Windows reports such a
    /// key as its digit both ways.
    private func digitKey(xkbKeycode: UInt32) -> Key? {
      guard let state = unsafe state, let keymap = unsafe keymap else { return nil }
      let layout = unsafe xkb_state_key_get_layout(state, xkbKeycode)
      for level in UInt32(0)...1 {
        var syms: UnsafePointer<xkb_keysym_t>?
        let count = unsafe xkb_keymap_key_get_syms_by_level(
          keymap, xkbKeycode, layout, level, &syms)
        guard count == 1, let sym = unsafe syms?.pointee else { continue }
        if case XKB_KEY_0...XKB_KEY_9 = Int32(bitPattern: sym) {
          return Key.digits[Int(Int32(bitPattern: sym) - XKB_KEY_0)]
        }
      }
      return nil
    }

    private func translateUTF8(xkbKeycode: UInt32) -> String? {
      guard let state = unsafe state else { return nil }
      let needed = unsafe xkb_state_key_get_utf8(state, xkbKeycode, nil, 0)
      guard needed > 0 else { return nil }
      var buffer = [CChar](repeating: 0, count: Int(needed) + 1)
      let written = buffer.withUnsafeMutableBufferPointer { ptr in
        unsafe xkb_state_key_get_utf8(state, xkbKeycode, ptr.baseAddress, ptr.count)
      }
      guard written > 0 else { return nil }
      let text = String(
        decoding: buffer.prefix(Int(written)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
      // Filter ASCII control characters (Enter, Backspace, Escape, Tab are delivered as Key events).
      guard !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F })
      else {
        return nil
      }
      return text
    }
  }
#else
  /// Stub allowing the Linux-gated tests of `Stage2PlatformInteractionTests` and `WindowModifiersTests` to compile
  /// without `#if` in `Tests/`.
  @MainActor
  final class WaylandKeyboard {
    init() throws { throw PlatformError.unsupportedPlatform }
    var hasComposeTable: Bool { false }
    var modifiers: KeyModifiers { [] }
    func loadKeymap(string: String) -> Bool { false }
    @discardableResult
    func applyModifiers(depressed: UInt32, latched: UInt32, locked: UInt32, group: UInt32)
      -> [WindowEvent]
    { [] }
    func leave() -> [WindowEvent] { [] }
    func release() -> [WindowEvent] { [] }
    func handleKey(evdevKeycode: UInt32, pressed: Bool) -> [WindowEvent] { [] }
  }
#endif
