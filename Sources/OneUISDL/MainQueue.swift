import CSDL3
import Dispatch
import Foundation

#if os(Linux)
  import CDispatchMainQueue
  import Glibc
#endif

public enum EventLoopError: Error, Equatable, Sendable, CustomStringConvertible {
  case mainQueueNotServed

  public var description: String {
    "Application.run() cannot serve the main queue, so no @MainActor task would ever run; it was called from inside a "
      + "@MainActor task or the main queue. Call it from synchronous code of main.swift"
  }
}

/// Lets the main actor's work run while the loop waits in `SDL_WaitEvent`, with no timer and no polling.
///
/// On Linux libdispatch writes an eventfd when the main queue has work. A dispatch source on another thread turns that
/// into an SDL event, which ends the wait, and the loop then runs the queue. On macOS SDL waits in the application's own
/// run loop, which runs the main queue by itself.
@MainActor
final class MainQueue {
  /// The event that ends a wait and says nothing else.
  let wakeEvent: UInt32

  #if os(Linux)
    private let source: any DispatchSourceRead
  #endif

  init() throws {
    let wakeEvent = SDL_RegisterEvents(1)
    try sdl(wakeEvent != 0, "SDL_RegisterEvents")
    self.wakeEvent = wakeEvent
    #if os(Linux)
      let descriptor = _dispatch_get_main_queue_handle_4CF()
      source = DispatchSource.makeReadSource(
        fileDescriptor: descriptor, queue: .global(qos: .userInteractive))
      source.setEventHandler { @Sendable in
        // The count is emptied before the loop is woken, so that work which comes later writes it again.
        var count: UInt64 = 0
        _ = unsafe read(descriptor, &count, MemoryLayout<UInt64>.size)
        MainQueue.push(wakeEvent)
      }
      source.activate()
    #endif
  }

  #if os(Linux)
    isolated deinit { source.cancel() }
  #endif

  /// Runs what waits in the main queue.
  func run() {
    #if os(Linux)
      _dispatch_main_queue_callback_4CF(nil)
    #else
      CFRunLoopRunInMode(.defaultMode, 0, false)
    #endif
  }

  /// Throws where the main queue is already being run by a caller further out, inside which it does not run again.
  func checkIsServed() throws(EventLoopError) {
    let served = Served()
    DispatchQueue.main.async { served.value = true }
    run()
    guard served.value else { throw .mainQueueNotServed }
  }

  /// Ends the wait that is on or the next one.
  func wake() { MainQueue.push(wakeEvent) }

  /// A push fails only when SDL's queue is full or SDL has quit. With a full queue the loop does not wait.
  private nonisolated static func push(_ type: UInt32) {
    var event = unsafe SDL_Event()
    unsafe event.type = type
    unsafe SDL_PushEvent(&event)
  }

  private final class Served {
    var value = false
  }
}
