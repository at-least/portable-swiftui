import CSDL3
import Foundation

/// What a check puts into SDL's own queue in the place of a window system or an input method, for what cannot be made to
/// happen on a machine with neither.
package enum SimulatedEvent: Sendable {
  /// `start` and `length` count Unicode scalars, as SDL's do; `start` is -1 where the input method gives none.
  case textEditing(String, start: Int, length: Int)
  case textInput(String)
  case occluded(Bool)
}

extension Application {
  /// It reaches the window in its turn, through SDL's queue and the event loop.
  package func simulate(_ simulated: SimulatedEvent, in window: Window) throws {
    var event = unsafe SDL_Event()
    // SDL reads the text when the loop takes the event, so the copy is never freed.
    switch simulated {
    case .textEditing(let text, let start, let length):
      unsafe event.edit.type = SDL_EVENT_TEXT_EDITING
      unsafe event.edit.windowID = window.id
      unsafe event.edit.text = unsafe UnsafePointer(strdup(text))
      unsafe event.edit.start = Int32(start)
      unsafe event.edit.length = Int32(length)
    case .textInput(let text):
      unsafe event.text.type = SDL_EVENT_TEXT_INPUT
      unsafe event.text.windowID = window.id
      unsafe event.text.text = unsafe UnsafePointer(strdup(text))
    case .occluded(let isOccluded):
      unsafe event.window.type = isOccluded ? SDL_EVENT_WINDOW_OCCLUDED : SDL_EVENT_WINDOW_EXPOSED
      unsafe event.window.windowID = window.id
    }
    try unsafe sdl(SDL_PushEvent(&event), "SDL_PushEvent")
  }
}

extension Application {
  /// Calls `body` once, on the main thread, as SDL reads the next event of the X11 server and before that event is in
  /// its queue: the one place between two steps of the loop that a check can reach. SDL holds no lock there, where it
  /// holds one around an event watch and so would keep the wake that `body` causes out of its queue.
  package func beforeNextX11Event(_ body: @escaping @MainActor () -> Void) {
    // Kept to the end of the process, as SDL keeps the hook.
    let box = unsafe Unmanaged.passRetained(Watcher(body))
    unsafe SDL_SetX11EventHook(
      { address, _ in
        guard let address = unsafe address else { return true }
        nonisolated(unsafe) let box: UnsafeMutableRawPointer = unsafe address
        MainActor.assumeIsolated {
          let watcher = unsafe Unmanaged<Watcher>.fromOpaque(box).takeUnretainedValue()
          watcher.body?()
          watcher.body = nil
        }
        return true
      }, box.toOpaque())
  }

  private final class Watcher {
    var body: (@MainActor () -> Void)?
    init(_ body: @escaping @MainActor () -> Void) { self.body = body }
  }
}
