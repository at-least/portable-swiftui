import PortableSwiftUI
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

/// Locks the session of the compositor it runs under, draws on its lock surfaces, unlocks it, and ends the loop with a
/// second lock still held. Run under a compositor of its own only, as that one stays locked.
@MainActor
func driveSessionLock() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  var leftHeld: SessionLock?
  try run(application) {
    print("supports-session-lock=\(application.supportsSessionLock)")
    let lock = try application.makeSessionLock()
    var configures = 0
    lock.onSurfaceConfigured = { surface in
      configures += 1
      surface.onDraw = { [.fill(Color(red: 0, green: 0, blue: 0))] }
    }
    print("state-at-first=\(lock.state)")
    print("surfaces=\(lock.surfaces.count)")
    // Bounded: a lock that is never answered fails here and not at the test's bound.
    for _ in 0..<200 where lock.state != .locked || !lock.surfaces.contains(where: isDrawn) {
      try await Task.sleep(for: .milliseconds(10))
    }
    print("state-while-held=\(lock.state)")
    print("configured=\(configures > 0)")
    print("frames=\(lock.surfaces.map(\.frameCount).max() ?? 0)")
    print("graphics-threads=\(try threadNames().count(where: isImpellers))")
    try lock.unlockAndDestroy()
    print("state-after-unlock=\(lock.state)")
    print("surfaces-after-unlock=\(lock.surfaces.count)")
    // A second lock is granted only where the first one was released. It is left held, for the loop to abandon.
    let again = try application.makeSessionLock()
    leftHeld = again
    print("another-while-held=\(refusal { _ = try application.makeSessionLock() })")
    for _ in 0..<200 where again.state == .locking {
      try await Task.sleep(for: .milliseconds(10))
    }
    print("state-of-second-lock=\(again.state)")
  }
  print("graphics-threads-left=\(try threadNames().filter(isImpellers))")
  print("unlock-after-run=\(refusal { try leftHeld?.unlockAndDestroy() })")
  print("state-after-run=\(leftHeld.map { "\($0.state)" } ?? "none")")
}

@MainActor
private func refusal(_ body: () throws -> Void) -> String {
  do {
    try body()
    return "none"
  } catch {
    return (error as? SessionLockError).map(caseName) ?? "\(error)"
  }
}

private func caseName(_ error: SessionLockError) -> String {
  switch error {
  case .illegalTransition: "illegalTransition"
  case .emptyConfigure: "emptyConfigure"
  case .alreadyHeld: "alreadyHeld"
  case .connectionEnded: "connectionEnded"
  }
}

/// Releases one lock from the first `onDraw` of its surfaces and another from `onLocked`, dropping the only reference
/// of the program each time, while the loop still holds the surfaces it was about to draw.
@MainActor
func driveSessionLockReleasedByCallbacks() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  var held: SessionLock?
  let release: @MainActor () throws -> Void = {
    try held?.unlockAndDestroy()
    held = nil
  }
  try run(application) {
    held = try application.makeSessionLock()
    print("surfaces=\(held?.surfaces.count ?? 0)")
    held?.onSurfaceConfigured = { surface in
      surface.onDraw = {
        try release()
        return []
      }
    }
    for _ in 0..<200 where held != nil { try await Task.sleep(for: .milliseconds(10)) }
    print("released-from-on-draw=\(held == nil)")
    held = try application.makeSessionLock()
    held?.onLocked = release
    for _ in 0..<200 where held != nil { try await Task.sleep(for: .milliseconds(10)) }
    print("released-from-on-locked=\(held == nil)")
  }
  print("graphics-threads-left=\(try threadNames().filter(isImpellers))")
}

@MainActor
private func isDrawn(_ surface: SessionLockSurface) -> Bool { surface.frameCount > 0 }
