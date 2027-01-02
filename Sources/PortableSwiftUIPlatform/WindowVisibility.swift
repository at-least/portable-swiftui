/// Whether anything of a window can be seen. A compositor stops presenting frames from a suspended or hidden window,
/// and waiting for the next swapchain image of one can block indefinitely, starving `@MainActor`.
///
/// Named apart from `PortableSwiftUIComponents.Visibility`, the visibility of a view's or a dialog's title, so that a
/// file importing both modules writes each name unqualified.
public struct WindowVisibility: Equatable, Sendable {
  public enum Obstacle: Hashable, Sendable {
    case hidden
    case minimized
    /// Wayland `XDG_TOPLEVEL_STATE_SUSPENDED` (covered, minimized by compositor, or on another workspace).
    case suspended
  }

  public private(set) var obstacles: Set<Obstacle> = []

  public init() {}

  public var isVisible: Bool { obstacles.isEmpty }

  public mutating func set(_ obstacle: Obstacle, _ isThere: Bool) {
    if isThere { obstacles.insert(obstacle) } else { obstacles.remove(obstacle) }
  }
}
