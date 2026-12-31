import CSDL3
import SwiftOneUI

extension Window {
  func handle(_ event: SDL_Event) throws {
    switch unsafe SDL_EventType(event.type) {
    case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED, SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED,
      SDL_EVENT_WINDOW_RESIZED:
      try updateGeometry()
    case SDL_EVENT_WINDOW_EXPOSED:
      setObstacle(.occluded, false)
    case SDL_EVENT_WINDOW_OCCLUDED: setObstacle(.occluded, true)
    case SDL_EVENT_WINDOW_MINIMIZED: setObstacle(.minimized, true)
    case SDL_EVENT_WINDOW_RESTORED, SDL_EVENT_WINDOW_MAXIMIZED: setObstacle(.minimized, false)
    case SDL_EVENT_WINDOW_HIDDEN: setObstacle(.hidden, true)
    case SDL_EVENT_WINDOW_SHOWN: setObstacle(.hidden, false)
    case SDL_EVENT_WINDOW_FOCUS_GAINED: try onEvent(.focusChanged(true))
    case SDL_EVENT_WINDOW_FOCUS_LOST: try onEvent(.focusChanged(false))
    case SDL_EVENT_WINDOW_CLOSE_REQUESTED: try onEvent(.closeRequested)
    case SDL_EVENT_KEY_DOWN:
      if let key = unsafe Key(event.key.key) {
        try onEvent(.keyDown(key, unsafe KeyModifiers(event.key.mod)))
      }
    case SDL_EVENT_TEXT_INPUT:
      if let text = unsafe event.text.text {
        try onEvent(.textCommitted(unsafe String(cString: text)))
      }
    case SDL_EVENT_TEXT_EDITING:
      let edit = unsafe event.edit
      let text = unsafe edit.text.map { unsafe String(cString: $0) } ?? ""
      let selection = unsafe composingSelection(
        start: Int(edit.start), length: Int(edit.length), in: text)
      try onEvent(.textComposing(text, selection: selection))
    case SDL_EVENT_MOUSE_BUTTON_DOWN:
      try onEvent(.pointerDown(unsafe point(event.button.x, event.button.y)))
    case SDL_EVENT_MOUSE_BUTTON_UP:
      try onEvent(.pointerUp(unsafe point(event.button.x, event.button.y)))
    case SDL_EVENT_MOUSE_MOTION:
      if unsafe event.motion.state != 0 {
        try onEvent(.pointerDragged(unsafe point(event.motion.x, event.motion.y)))
      }
    default: break
    }
  }

  private func point(_ x: Float, _ y: Float) -> Point {
    geometry.point(unitsX: Double(x), unitsY: Double(y))
  }

  private func composingSelection(start: Int, length: Int, in text: String) -> TextRange? {
    // SDL's -1 is for an input method that gives none.
    guard start >= 0 else { return nil }
    do {
      let end = start + max(0, length)
      return TextRange(
        try TextPosition(ScalarOffset(start), in: text),
        try TextPosition(ScalarOffset(end), in: text))
    } catch {
      // Another program's mistake, which a user's text must not be lost for.
      printNote("the input method's selection is not used: \(error)")
      return nil
    }
  }
}

extension Key {
  fileprivate init?(_ code: SDL_Keycode) {
    switch code {
    case SDLK_LEFT: self = .left
    case SDLK_RIGHT: self = .right
    case SDLK_HOME: self = .home
    case SDLK_END: self = .end
    case SDLK_BACKSPACE: self = .backspace
    case SDLK_DELETE: self = .delete
    case SDLK_RETURN, SDLK_KP_ENTER: self = .enter
    case SDLK_ESCAPE: self = .escape
    case SDLK_A: self = .a
    case SDLK_C: self = .c
    case SDLK_V: self = .v
    case SDLK_X: self = .x
    default: return nil
    }
  }
}

extension KeyModifiers {
  fileprivate init(_ state: SDL_Keymod) {
    self = []
    if UInt32(state) & UInt32(SDL_KMOD_SHIFT) != 0 { insert(.shift) }
    if UInt32(state) & UInt32(SDL_KMOD_CTRL) != 0 { insert(.control) }
    if UInt32(state) & UInt32(SDL_KMOD_ALT) != 0 { insert(.option) }
    if UInt32(state) & UInt32(SDL_KMOD_GUI) != 0 { insert(.command) }
  }
}
