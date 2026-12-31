#if os(Windows)
  import SwiftOneUI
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

    /// Extracts committed and preedit text events from `WM_IME_COMPOSITION`.
    @unsafe
    func imeCompositionEvents(himc: HIMC?, lParam: LPARAM) -> [WindowEvent] {
      guard let himc = unsafe himc else { return [] }
      let flags = UInt32(truncatingIfNeeded: lParam)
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
          let selection: TextRange?
          if (flags & UInt32(GCS_CURSORPOS)) != 0 {
            let cursorPos = unsafe ImmGetCompositionStringW(himc, DWORD(GCS_CURSORPOS), nil, 0)
            selection = Self.selectionRange(utf16Cursor: cursorPos, in: composition)
          } else {
            selection = nil
          }
          events.append(.textComposing(composition, selection: selection))
        } else {
          events.append(.textComposing("", selection: nil))
        }
      }

      return events
    }

    /// Converts an IMM32 `GCS_CURSORPOS` UTF-16 code-unit offset into a collapsed `TextRange`.
    static func selectionRange(utf16Cursor: Int32, in text: String) -> TextRange? {
      guard utf16Cursor >= 0 else { return nil }
      do {
        let position = try TextPosition(UTF16Offset(Int(utf16Cursor)), in: text)
        return TextRange(position, position)
      } catch {
        printNote("ignoring invalid IMM32 composition cursor offset: \(error)")
        return nil
      }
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
  }
#endif
