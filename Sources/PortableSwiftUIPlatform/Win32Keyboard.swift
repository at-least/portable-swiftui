/// The Win32 modifier keys and the `KeyModifiers` they make, in pure Swift so that both systems test them.
public enum Win32ModifierKeys: Sendable {
  /// `VK_SHIFT`: either Shift key, which `GetKeyState` reports as one.
  public static let vkShift: UInt32 = 0x10
  /// `VK_CONTROL`: either Control key, which `GetKeyState` reports as one.
  public static let vkControl: UInt32 = 0x11
  /// `VK_MENU`: Alt.
  public static let vkMenu: UInt32 = 0x12
  /// `VK_LWIN` and `VK_RWIN`: the two Windows keys.
  public static let vkLeftWindows: UInt32 = 0x5B
  public static let vkRightWindows: UInt32 = 0x5C

  /// The modifiers for the keys `isKeyDown` says are down: Shift, Control, Alt as Option, and either Windows key as
  /// Command.
  public static func modifiers(isKeyDown: (UInt32) -> Bool) -> KeyModifiers {
    var modifiers: KeyModifiers = []
    if isKeyDown(vkShift) { modifiers.insert(.shift) }
    if isKeyDown(vkControl) { modifiers.insert(.control) }
    if isKeyDown(vkMenu) { modifiers.insert(.option) }
    if isKeyDown(vkLeftWindows) || isKeyDown(vkRightWindows) { modifiers.insert(.command) }
    return modifiers
  }
}

/// What a Win32 window's keyboard keeps between its key messages, in pure Swift so that both systems test it.
/// `WM_KEYDOWN`, `WM_KEYUP`, `WM_SYSKEYDOWN` and `WM_SYSKEYUP` each read the modifier keys again, as `GetKeyState` sees
/// them at the message: the modifier a key message changed is in its own event, so `.modifiersChanged` goes before that
/// event, once for the change and not again for a repeat of the message while the key is held down.
public struct Win32KeyboardState: Hashable, Sendable {
  private var tracker = ModifierKeyTracker()

  public init() {}

  /// The modifiers last reported in a `.modifiersChanged`: `nil` until the first report and after `deactivate()`.
  public var reportedModifiers: KeyModifiers? { tracker.lastReported }

  /// The events of `WM_KEYDOWN` or `WM_SYSKEYDOWN` for `virtualKey`: `.modifiersChanged` where the modifiers down differ
  /// from the last report, then `.keyDown` where `virtualKey` is one of the `Key`s, with the modifiers down.
  public mutating func keyDown(virtualKey: UInt32, isKeyDown: (UInt32) -> Bool) -> [WindowEvent] {
    events(virtualKey: virtualKey, pressed: true, isKeyDown: isKeyDown)
  }

  /// The events of `WM_KEYUP` or `WM_SYSKEYUP` for `virtualKey`, as `keyDown(virtualKey:isKeyDown:)` makes them, with
  /// `.keyUp` in place of `.keyDown`.
  public mutating func keyUp(virtualKey: UInt32, isKeyDown: (UInt32) -> Bool) -> [WindowEvent] {
    events(virtualKey: virtualKey, pressed: false, isKeyDown: isKeyDown)
  }

  /// The window was deactivated: the keys held are no longer its to see, so the last report is forgotten and the next
  /// key message reports the modifiers anew. Returns the `.modifiersChanged` with none down that the window is due where
  /// the last report had some down.
  public mutating func deactivate() -> WindowEvent? {
    tracker.release().map { .modifiersChanged($0) }
  }

  private mutating func events(
    virtualKey: UInt32, pressed: Bool, isKeyDown: (UInt32) -> Bool
  ) -> [WindowEvent] {
    let down = Win32ModifierKeys.modifiers(isKeyDown: isKeyDown)
    var events: [WindowEvent] = []
    if let changed = tracker.report(down) {
      events.append(.modifiersChanged(changed))
    }
    if let key = Win32KeyMapping.key(forVirtualKey: virtualKey) {
      events.append(pressed ? .keyDown(key, down) : .keyUp(key, down))
    }
    return events
  }
}

#if os(Windows)
  import PortableSwiftUI
  import WinSDK

  /// Translates Win32 keyboard messages, modifier state, UTF-16 `WM_CHAR` units, and IMM32 composition batches.
  @MainActor
  @safe
  final class Win32Keyboard {
    /// Hard memory bound when reading composition or result strings from IMM32 (1 MiB).
    private static let maxImmStringBytes = 1024 * 1024

    private var surrogateAssembler = Win32SurrogateAssembler()
    private var state = Win32KeyboardState()

    func currentModifiers() -> KeyModifiers {
      Win32ModifierKeys.modifiers { isKeyDown($0) }
    }

    func handleKeyDown(wParam: WPARAM) -> [WindowEvent] {
      state.keyDown(virtualKey: UInt32(truncatingIfNeeded: wParam)) { isKeyDown($0) }
    }

    func handleKeyUp(wParam: WPARAM) -> [WindowEvent] {
      state.keyUp(virtualKey: UInt32(truncatingIfNeeded: wParam)) { isKeyDown($0) }
    }

    func handleChar(wParam: WPARAM) -> [WindowEvent] {
      let unit = UInt16(truncatingIfNeeded: wParam)
      guard let text = surrogateAssembler.feed(unit) else { return [] }
      let modifiers = currentModifiers()
      guard !modifiers.contains(.control), !modifiers.contains(.command) else { return [] }
      // Control characters (Enter, Backspace, Escape, Tab) arrive as `Key` events via `WM_KEYDOWN`.
      guard text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else {
        return []
      }
      return [.textCommitted(text)]
    }

    /// The window was deactivated: a half-assembled surrogate pair is dropped, and the modifiers last reported are
    /// forgotten, so that the next key message reports them anew. Returns what `Win32KeyboardState.deactivate()` does.
    func deactivate() -> WindowEvent? {
      surrogateAssembler.reset()
      return state.deactivate()
    }

    /// Extracts committed and preedit text events from `WM_IME_COMPOSITION`. A `lParam` of no `GCS_*` flag is the
    /// input method ending its composition (Escape or a cancel): the preedit ends.
    @unsafe
    func imeCompositionEvents(himc: HIMC?, lParam: LPARAM) -> [WindowEvent] {
      let flags = UInt32(truncatingIfNeeded: lParam)
      if flags == 0 {
        return [.textComposing("", selection: nil)]
      }
      guard let himc = unsafe himc else { return [] }
      var events: [WindowEvent] = []

      if (flags & UInt32(GCS_RESULTSTR)) != 0,
        let committed = unsafe readImmString(himc: himc, index: DWORD(GCS_RESULTSTR)),
        !committed.isEmpty
      {
        events.append(.textCommitted(committed))
      }

      if (flags & UInt32(GCS_COMPSTR)) != 0 {
        if let composition = unsafe readImmString(himc: himc, index: DWORD(GCS_COMPSTR)),
          !composition.isEmpty
        {
          // The attributes say which characters the input method is converting, one per UTF-16 code unit.
          var attributes: [UInt8] = []
          if (flags & UInt32(GCS_COMPATTR)) != 0 {
            attributes = unsafe readImmBytes(himc: himc, index: DWORD(GCS_COMPATTR))
          }
          var cursorPosition: Int32?
          if (flags & UInt32(GCS_CURSORPOS)) != 0 {
            cursorPosition = unsafe ImmGetCompositionStringW(himc, DWORD(GCS_CURSORPOS), nil, 0)
          }
          let selection = Win32ImeMapping.compositionSelection(
            attributes: attributes, utf16Cursor: cursorPosition, in: composition)
          events.append(.textComposing(composition, selection: selection))
        } else {
          events.append(.textComposing("", selection: nil))
        }
      }

      return events
    }

    private func isKeyDown(_ virtualKey: UInt32) -> Bool {
      (GetKeyState(Int32(bitPattern: virtualKey)) & Int16(bitPattern: 0x8000)) != 0
    }

    @unsafe
    private func readImmString(himc: HIMC, index: DWORD) -> String? {
      let byteCount = unsafe ImmGetCompositionStringW(himc, index, nil, 0)
      guard byteCount >= 0 else { return nil }
      if byteCount == 0 { return "" }
      let clampedBytes = min(Int(byteCount), Self.maxImmStringBytes)
      let unitCount = clampedBytes / MemoryLayout<WCHAR>.size
      guard unitCount > 0 else { return "" }
      var units = [WCHAR](repeating: 0, count: unitCount)
      let copied = units.withUnsafeMutableBytes { raw -> LONG in
        unsafe ImmGetCompositionStringW(himc, index, raw.baseAddress, DWORD(raw.count))
      }
      guard copied >= 0 else { return nil }
      let copiedUnits = min(unitCount, Int(copied) / MemoryLayout<WCHAR>.size)
      return String(decoding: units.prefix(copiedUnits), as: UTF16.self)
    }

    /// Reads an IMM32 byte buffer, `GCS_COMPATTR`'s, bounded by `maxImmStringBytes`; empty when there is none.
    @unsafe
    private func readImmBytes(himc: HIMC, index: DWORD) -> [UInt8] {
      let byteCount = unsafe ImmGetCompositionStringW(himc, index, nil, 0)
      guard byteCount > 0 else { return [] }
      var bytes = [UInt8](repeating: 0, count: min(Int(byteCount), Self.maxImmStringBytes))
      let copied = bytes.withUnsafeMutableBytes { raw -> LONG in
        unsafe ImmGetCompositionStringW(himc, index, raw.baseAddress, DWORD(raw.count))
      }
      guard copied >= 0 else { return [] }
      return Array(bytes.prefix(Int(copied)))
    }
  }
#endif
