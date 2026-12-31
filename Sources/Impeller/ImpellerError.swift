/// What a call into Impeller, or into the graphics driver on its behalf, refused.
public enum ImpellerError: Error, Equatable, Sendable, CustomStringConvertible {
  /// Impeller's C function returned NULL or false. Impeller prints its own reason to standard error.
  case refused(function: String)
  case unusableFont(path: String, reason: String)

  public var description: String {
    switch self {
    case .refused(let function):
      "\(function) failed; its reason, where Impeller gave one, is the line it printed to standard error"
    case .unusableFont(let path, let reason):
      "the font file \(path) cannot be used: \(reason)"
    }
  }
}

func created(_ pointer: OpaquePointer?, by function: String) throws(ImpellerError) -> OpaquePointer
{
  guard let pointer = unsafe pointer else { throw .refused(function: function) }
  return unsafe pointer
}

func succeeded(_ result: Bool, in function: String) throws(ImpellerError) {
  guard result else { throw .refused(function: function) }
}
