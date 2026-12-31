#if os(Windows)
  import CDispatchMainQueue
  import Dispatch
  import WinSDK

  /// Connects libdispatch's main queue (`@MainActor`) directly to `MsgWaitForMultipleObjectsEx` on Windows.
  @MainActor
  @safe
  final class Win32MainQueue {
    /// libdispatch's own wait handle (owned by libdispatch; never closed by us).
    let dispatchHandle: HANDLE
    /// Explicit auto-reset event handle for same-process wakeups (e.g. `setNeedsDisplay` or `stop`).
    let wakeHandle: HANDLE

    init() throws {
      guard let dispatchPtr = unsafe _dispatch_get_main_queue_handle_4CF() else {
        let code = GetLastError()
        throw PlatformError.systemCallFailed(
          function: "_dispatch_get_main_queue_handle_4CF",
          code: Int32(bitPattern: code),
          reason: win32ErrorMessage(code))
      }
      guard let wakeEvent = unsafe CreateEventW(nil, false, false, nil) else {
        let code = GetLastError()
        throw PlatformError.systemCallFailed(
          function: "CreateEventW",
          code: Int32(bitPattern: code),
          reason: win32ErrorMessage(code))
      }
      unsafe dispatchHandle = unsafe dispatchPtr
      unsafe wakeHandle = unsafe wakeEvent
    }

    isolated deinit {
      _ = unsafe CloseHandle(wakeHandle)
    }

    /// Runs all work queued on libdispatch's main queue.
    func drainAndRun() {
      unsafe _dispatch_main_queue_callback_4CF(nil)
    }

    /// Throws when the main queue is already being served by an outer caller, inside which it cannot run recursively.
    func checkIsServed() throws(EventLoopError) {
      let served = Served()
      DispatchQueue.main.async { served.value = true }
      drainAndRun()
      guard served.value else { throw .mainQueueNotServed }
    }

    /// Signals `wakeHandle` so `MsgWaitForMultipleObjectsEx` returns immediately.
    func wake() {
      _ = unsafe SetEvent(wakeHandle)
    }

    func drainWake() {
      _ = unsafe ResetEvent(wakeHandle)
    }

    private final class Served {
      var value = false
    }
  }
#endif
