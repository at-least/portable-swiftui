#if os(Windows)
  import WinSDK

  /// Win32 clipboard wrapper using `CF_UNICODETEXT` with bounded reads.
  @MainActor
  @safe
  final class Win32Clipboard {
    /// Hard memory bound when reading external clipboard payloads (8M UTF-16 units = 16 MiB).
    private static let maxClipboardUTF16Units = 8 * 1024 * 1024

    @unsafe
    func getText(hwnd: HWND?) -> String {
      guard unsafe OpenClipboard(hwnd) else { return "" }
      defer { _ = CloseClipboard() }
      guard let handle = unsafe GetClipboardData(UINT(CF_UNICODETEXT)) else { return "" }
      guard let rawPointer = unsafe GlobalLock(handle) else { return "" }
      defer { _ = unsafe GlobalUnlock(handle) }

      let units = unsafe rawPointer.assumingMemoryBound(to: WCHAR.self)
      var count = 0
      while count < Self.maxClipboardUTF16Units, unsafe units[count] != 0 {
        count += 1
      }
      let buffer = unsafe UnsafeBufferPointer(start: units, count: count)
      return String(decoding: buffer, as: UTF16.self)
    }

    @unsafe
    func setText(_ text: String, hwnd: HWND?) {
      guard unsafe OpenClipboard(hwnd) else { return }
      defer { _ = CloseClipboard() }
      guard EmptyClipboard() else { return }

      var utf16 = Array(text.utf16)
      utf16.append(0)
      let byteCount = utf16.count * MemoryLayout<WCHAR>.size
      guard let memory = unsafe GlobalAlloc(UINT(GMEM_MOVEABLE), SIZE_T(byteCount)) else {
        return
      }
      guard let locked = unsafe GlobalLock(memory) else {
        _ = unsafe GlobalFree(memory)
        return
      }
      utf16.withUnsafeBytes { source in
        if let base = unsafe source.baseAddress {
          unsafe locked.copyMemory(from: base, byteCount: byteCount)
        }
      }
      _ = unsafe GlobalUnlock(memory)

      if unsafe SetClipboardData(UINT(CF_UNICODETEXT), memory) == nil {
        _ = unsafe GlobalFree(memory)
      }
    }
  }
#endif
