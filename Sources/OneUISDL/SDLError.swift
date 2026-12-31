import CSDL3

public struct SDLError: Error, Equatable, Sendable, CustomStringConvertible {
  public let function: String
  /// SDL's own words.
  public let reason: String

  /// To be made right after `function` failed, as SDL keeps only its latest reason.
  init(_ function: String) {
    self.function = function
    reason = unsafe String(cString: SDL_GetError())
  }

  public var description: String { "\(function) failed: \(reason)" }
}

func sdl(_ succeeded: Bool, _ function: String) throws(SDLError) {
  guard succeeded else { throw SDLError(function) }
}
