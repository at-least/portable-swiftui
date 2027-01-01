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

    func currentModifiers() -> KeyModifiers {
      var modifiers: KeyModifiers = []
      if isKeyDown(VK_SHIFT) { modifiers.insert(.shift) }
      if isKeyDown(VK_CONTROL) { modifiers.insert(.control) }
      if isKeyDown(VK_MENU) { modifiers.insert(.option) }
      if isKeyDown(VK_LWIN) || isKeyDown(VK_RWIN) { modifiers.insert(.command) }
      return modifiers
    }

    func handleKeyDown(wParam: WPARAM) -> [WindowEvent] {
      let virtualKey = UInt32(truncatingIfNeeded: wParam)
      guard let key = Win32KeyMapping.key(forVirtualKey: virtualKey) else { return [] }
      return [.keyDown(key, currentModifiers())]
    }

    func handleKeyUp(wParam: WPARAM) -> [WindowEvent] {
      let virtualKey = UInt32(truncatingIfNeeded: wParam)
      guard let key = Win32KeyMapping.key(forVirtualKey: virtualKey) else { return [] }
      return [.keyUp(key, currentModifiers())]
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

    func resetSurrogates() {
      surrogateAssembler.reset()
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

    private func isKeyDown(_ virtualKey: Int32) -> Bool {
      (GetKeyState(virtualKey) & Int16(bitPattern: 0x8000)) != 0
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
