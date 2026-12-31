/// Whether anything of a window can be seen. A window system takes no frame from a window that is not seen, and taking
/// the next image of one can wait for ever, which would stop the main actor.
struct Visibility: Equatable {
  enum Obstacle: Hashable {
    case hidden
    case minimized
    /// Covered or on another workspace, where the window system says so (Wayland's "suspended", macOS). X11 does not.
    case occluded
  }

  private(set) var obstacles: Set<Obstacle> = []

  var isVisible: Bool { obstacles.isEmpty }

  mutating func set(_ obstacle: Obstacle, _ isThere: Bool) {
    if isThere { obstacles.insert(obstacle) } else { obstacles.remove(obstacle) }
  }
}
