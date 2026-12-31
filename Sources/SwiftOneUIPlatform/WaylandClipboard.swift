#if os(Linux)
  import CWayland
  import Foundation
  import Glibc

  /// Wayland `wl_data_device` clipboard implementation with self-deadlock avoidance and bounded non-blocking reads.
  @MainActor
  @safe
  final class WaylandClipboard {
    private static let utf8Mime = "text/plain;charset=utf-8"
    private static let plainMime = "text/plain"
    /// Hard memory bound when reading external clipboard payloads (16 MiB).
    private static let maxClipboardBytes = 16 * 1024 * 1024

    private var dataDeviceManager: OpaquePointer?
    private var dataDevice: OpaquePointer?
    private var ownedSource: OpaquePointer?
    private var currentOffer: OpaquePointer?
    private var offeredMimeTypes: [OpaquePointer: Set<String>] = unsafe [:]

    private var ownedText: String?
    private var ownsSelection = false

    @unsafe
    func attach(manager: OpaquePointer, seat: OpaquePointer) {
      unsafe dataDeviceManager = unsafe manager
      if let old = unsafe dataDevice { unsafe wl_data_device_destroy(old) }
      guard let device = unsafe wl_data_device_manager_get_data_device(manager, seat) else {
        return
      }
      unsafe dataDevice = unsafe device
      _ = unsafe wl_data_device_add_listener(
        device, &WaylandListeners.dataDevice, Unmanaged.passUnretained(self).toOpaque())
    }

    func destroy() {
      if let source = unsafe ownedSource {
        unsafe wl_data_source_destroy(source)
        unsafe ownedSource = nil
      }
      if let offer = unsafe currentOffer {
        unsafe offeredMimeTypes.removeValue(forKey: offer)
        unsafe wl_data_offer_destroy(offer)
        unsafe currentOffer = nil
      }
      for unsafe (offer, _) in unsafe offeredMimeTypes {
        unsafe wl_data_offer_destroy(offer)
      }
      unsafe offeredMimeTypes = [:]
      if let device = unsafe dataDevice {
        unsafe wl_data_device_destroy(device)
        unsafe dataDevice = nil
      }
      unsafe dataDeviceManager = nil
    }

    /// Sets the Wayland clipboard selection. Always stores `text` in memory so pasting our own selection never opens a
    /// pipe to ourselves or deadlocks the main thread.
    func setText(_ text: String, serial: UInt32) {
      ownedText = text
      ownsSelection = true
      guard let manager = unsafe dataDeviceManager, let device = unsafe dataDevice else { return }
      if let oldSource = unsafe ownedSource {
        unsafe wl_data_source_destroy(oldSource)
        unsafe ownedSource = nil
      }
      guard let source = unsafe wl_data_device_manager_create_data_source(manager) else { return }
      unsafe ownedSource = unsafe source
      _ = unsafe wl_data_source_add_listener(
        source, &WaylandListeners.dataSource, Unmanaged.passUnretained(self).toOpaque())
      unsafe wl_data_source_offer(source, Self.utf8Mime)
      unsafe wl_data_source_offer(source, Self.plainMime)
      unsafe wl_data_device_set_selection(device, source, serial)
    }

    /// Reads the clipboard text. Returns our in-memory buffer immediately when we own the selection; otherwise reads
    /// from the external `wl_data_offer` over a non-blocking bounded pipe.
    @unsafe
    func getText(display: OpaquePointer?) -> String {
      if ownsSelection {
        return ownedText ?? ""
      }
      guard let offer = unsafe currentOffer, let display = unsafe display else { return "" }
      let mimes = unsafe offeredMimeTypes[offer] ?? []
      let chosenMime: String
      if mimes.contains(Self.utf8Mime) {
        chosenMime = Self.utf8Mime
      } else if mimes.contains(Self.plainMime) {
        chosenMime = Self.plainMime
      } else {
        return ""
      }

      var fds: [Int32] = [-1, -1]
      guard unsafe pipe(&fds) == 0 else {
        printNote("pipe failed while reading clipboard")
        return ""
      }
      let readFd = fds[0]
      let writeFd = fds[1]
      _ = fcntl(readFd, F_SETFL, O_NONBLOCK)
      _ = fcntl(readFd, F_SETFD, FD_CLOEXEC)
      _ = fcntl(writeFd, F_SETFD, FD_CLOEXEC)
      defer { _ = close(readFd) }

      unsafe wl_data_offer_receive(offer, chosenMime, writeFd)
      _ = close(writeFd)
      _ = unsafe wl_display_flush(display)

      var data = Data()
      var buffer = [UInt8](repeating: 0, count: 4096)
      let deadline = ContinuousClock.now + .milliseconds(500)
      while data.count < Self.maxClipboardBytes {
        let remaining = deadline - ContinuousClock.now
        let timeoutMs = max(0, Int32(remaining / .milliseconds(1)))
        var pfd = pollfd(fd: readFd, events: Int16(POLLIN), revents: 0)
        let ready = unsafe poll(&pfd, 1, timeoutMs)
        if ready <= 0 { break }
        let count = buffer.withUnsafeMutableBytes { raw in
          unsafe read(readFd, raw.baseAddress, raw.count)
        }
        if count > 0 {
          let allowed = min(count, Self.maxClipboardBytes - data.count)
          data.append(contentsOf: buffer[0..<allowed])
        } else if count == 0 {
          break
        } else if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
          continue
        } else {
          break
        }
      }
      return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Wayland callbacks

    @unsafe
    func onDataOffer(_ offer: OpaquePointer) {
      unsafe offeredMimeTypes[offer] = []
      _ = unsafe wl_data_offer_add_listener(
        offer, &WaylandListeners.dataOffer, Unmanaged.passUnretained(self).toOpaque())
    }

    @unsafe
    func onOfferMime(_ offer: OpaquePointer, mimeType: String) {
      unsafe offeredMimeTypes[offer, default: []].insert(mimeType)
    }

    @unsafe
    func onSelection(_ offer: OpaquePointer?) {
      if let previous = unsafe currentOffer, unsafe previous != offer {
        unsafe offeredMimeTypes.removeValue(forKey: previous)
        unsafe wl_data_offer_destroy(previous)
      }
      unsafe currentOffer = unsafe offer
      // If another client replaced our selection, `source.cancelled` also fires; if `offer == nil` and we no longer
      // have an owned source, clear ownership.
      if unsafe offer == nil && ownedSource == nil {
        ownsSelection = false
      }
    }

    func onSourceSend(mimeType: String, fd: Int32) {
      defer { _ = close(fd) }
      guard mimeType == Self.utf8Mime || mimeType == Self.plainMime, let text = ownedText else {
        return
      }
      let bytes = Array(text.utf8)
      var offset = 0
      while offset < bytes.count {
        let written = bytes.withUnsafeBytes { raw -> Int in
          guard let base = raw.baseAddress else { return -1 }
          return unsafe write(fd, base.advanced(by: offset), bytes.count - offset)
        }
        if written > 0 {
          offset += written
        } else if written < 0 && errno == EINTR {
          continue
        } else {
          break
        }
      }
    }

    @unsafe
    func onSourceCancelled(_ source: OpaquePointer) {
      if unsafe ownedSource == source {
        unsafe wl_data_source_destroy(source)
        unsafe ownedSource = nil
        ownsSelection = false
      }
    }
  }
#endif
