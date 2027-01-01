#if os(Linux)
  import CDispatchMainQueue
  import Dispatch
  import Glibc

  /// Connects libdispatch's main queue (`@MainActor`) directly to the single-owner `poll()` loop on Linux.
  ///
  /// libdispatch writes to its internal `eventfd` (`_dispatch_get_main_queue_handle_4CF`) whenever work is enqueued
  /// onto `DispatchQueue.main`. Waiting on that descriptor directly in `poll()` requires no background thread and no
  /// polling timer.
  @MainActor
  final class MainQueue {
    /// libdispatch's own eventfd (owned by libdispatch; never closed by us).
    let dispatchDescriptor: Int32
    /// Explicit wake eventfd for same-process wakeups (e.g. `setNeedsDisplay` or `stop`).
    let wakeDescriptor: Int32

    init() throws {
      dispatchDescriptor = _dispatch_get_main_queue_handle_4CF()
      let fd = eventfd(0, Int32(EFD_NONBLOCK | EFD_CLOEXEC))
      guard fd >= 0 else {
        let code = errno
        throw PlatformError.systemCallFailed(
          function: "eventfd", code: code, reason: unsafe String(cString: strerror(code)))
      }
      wakeDescriptor = fd
    }

    isolated deinit {
      _ = close(wakeDescriptor)
    }

    /// Drains libdispatch's eventfd before executing pending main-queue callbacks so work enqueued concurrently after
    /// the drain re-arms the descriptor for the next `poll()`.
    func drainAndRun() {
      drainEventFd(dispatchDescriptor)
      _dispatch_main_queue_callback_4CF(nil)
    }

    /// Throws when the main queue is already being served by an outer caller, inside which it cannot run recursively.
    func checkIsServed() throws(EventLoopError) {
      let served = Served()
      DispatchQueue.main.async { served.value = true }
      drainAndRun()
      guard served.value else { throw .mainQueueNotServed }
    }

    /// Wakes `poll()` immediately (or ensures the next `poll()` returns immediately).
    func wake() {
      var value: UInt64 = 1
      _ = unsafe write(wakeDescriptor, &value, MemoryLayout<UInt64>.size)
    }

    func drainWake() {
      drainEventFd(wakeDescriptor)
    }

    private func drainEventFd(_ fd: Int32) {
      var count: UInt64 = 0
      while unsafe read(fd, &count, MemoryLayout<UInt64>.size) > 0 {}
    }

    private final class Served {
      var value = false
    }
  }
#endif
