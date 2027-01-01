public enum EventLoopError: Error, Equatable, Sendable, CustomStringConvertible {
  case mainQueueNotServed

  public var description: String {
    "Application.run() cannot serve the main queue, so no @MainActor task would ever run; it was called from inside a "
      + "@MainActor task or the main queue. Call it from synchronous code of main.swift"
  }
}

public enum PlatformError: Error, Equatable, Sendable, CustomStringConvertible {
  case connectionFailed(display: String?, reason: String)
  case protocolMissing(name: String)
  case systemCallFailed(function: String, code: Int32, reason: String)
  case vulkanSurfaceFailed(reason: String)
  case compositorError(function: String, code: Int32, reason: String)
  case unsupportedPlatform

  public var description: String {
    switch self {
    case .connectionFailed(let display, let reason):
      let target = display ?? "default Wayland display"
      return
        "Could not connect to \(target): \(reason). Set WAYLAND_DISPLAY and XDG_RUNTIME_DIR to an active Wayland compositor."
    case .protocolMissing(let name):
      return "Wayland compositor does not advertise required global '\(name)'."
    case .systemCallFailed(let function, let code, let reason):
      return "\(function) failed (errno \(code)): \(reason)"
    case .vulkanSurfaceFailed(let reason):
      return "Vulkan surface creation failed: \(reason)"
    case .compositorError(let function, let code, let reason):
      return "\(function) failed (Wayland error \(code)): \(reason)"
    case .unsupportedPlatform:
      return "PortableSwiftUIPlatform is not yet implemented for this operating system."
    }
  }
}
