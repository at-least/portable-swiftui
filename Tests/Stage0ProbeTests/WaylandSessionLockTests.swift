import TestSupport
import Testing

@testable import PortableSwiftUIPlatform

struct SessionLockTrackerTests {
  /// A tracker brought to `state`, by way of `locked` where `afterLocked`.
  private func tracker(_ state: SessionLockState, afterLocked: Bool = false) throws
    -> SessionLockTracker
  {
    var tracker = SessionLockTracker()
    if state == .unlocked { return tracker }
    try tracker.beginLock()
    if state == .locked || afterLocked { try tracker.didLock() }
    if state == .finished { try tracker.didFinish() }
    return tracker
  }

  @Test func aLockIsAskedForGrantedAndUnlocked() throws {
    var tracker = SessionLockTracker()
    #expect(tracker.state == .unlocked)
    try tracker.beginLock()
    #expect(tracker.state == .locking)
    try tracker.didLock()
    #expect(tracker.state == .locked)
    #expect(tracker.wasLocked)
    #expect(try tracker.unlock() == .unlockAndDestroy)
    #expect(tracker == SessionLockTracker())
  }

  @Test func aRefusedLockIsDestroyedAndNotUnlocked() throws {
    var tracker = try tracker(.finished)
    #expect(!tracker.wasLocked)
    #expect(try tracker.unlock() == .destroy)
    #expect(tracker.state == .unlocked)
  }

  /// The protocol refuses `destroy` once `locked` was sent, `finished` or not.
  @Test func aLockFinishedAfterItWasGrantedIsStillUnlocked() throws {
    var tracker = try tracker(.finished, afterLocked: true)
    #expect(tracker.state == .finished)
    #expect(try tracker.unlock() == .unlockAndDestroy)
  }

  @Test(arguments: [SessionLockState.unlocked, .locking])
  func nothingIsReleasedBeforeTheCompositorAnswers(state: SessionLockState) throws {
    var tracker = try tracker(state)
    let before = tracker
    #expect(throws: SessionLockError.illegalTransition(operation: "unlock()", state: state)) {
      try tracker.unlock()
    }
    #expect(tracker == before)
  }

  @Test(arguments: [SessionLockState.locking, .locked, .finished])
  func aLockHeldIsNotAskedForAgain(state: SessionLockState) throws {
    var tracker = try tracker(state)
    #expect(throws: SessionLockError.illegalTransition(operation: "beginLock()", state: state)) {
      try tracker.beginLock()
    }
    #expect(tracker.state == state)
  }

  @Test(arguments: [SessionLockState.unlocked, .locked, .finished])
  func lockedAnswersARequestAlone(state: SessionLockState) throws {
    var tracker = try tracker(state)
    #expect(throws: SessionLockError.illegalTransition(operation: "didLock()", state: state)) {
      try tracker.didLock()
    }
    #expect(tracker.state == state)
  }

  @Test(arguments: [SessionLockState.unlocked, .finished])
  func finishedArrivesOnceAndOnlyForALockHeld(state: SessionLockState) throws {
    var tracker = try tracker(state)
    #expect(throws: SessionLockError.illegalTransition(operation: "didFinish()", state: state)) {
      try tracker.didFinish()
    }
    #expect(tracker.state == state)
  }

  @Test(arguments: [SessionLockState.locking, .locked])
  func aSurfaceIsConfiguredWhileTheLockIsAskedForOrHeld(state: SessionLockState) throws {
    var tracker = try tracker(state)
    try tracker.surfaceConfigured(serial: 7, width: 1280, height: 800)
    #expect(tracker.lastConfigure == SessionLockConfigure(serial: 7, width: 1280, height: 800))
    #expect(tracker.state == state)
  }

  @Test(arguments: [SessionLockState.unlocked, .finished])
  func noSurfaceIsConfiguredWithoutALock(state: SessionLockState) throws {
    var tracker = try tracker(state)
    #expect(
      throws: SessionLockError.illegalTransition(operation: "surfaceConfigured", state: state)
    ) {
      try tracker.surfaceConfigured(serial: 1, width: 1, height: 1)
    }
    #expect(tracker.lastConfigure == nil)
  }

  @Test(arguments: [(UInt32(0), UInt32(800)), (1280, 0)])
  func aConfigureWithoutASizeIsRefused(width: UInt32, height: UInt32) throws {
    var tracker = try tracker(.locking)
    #expect(throws: SessionLockError.emptyConfigure(width: width, height: height)) {
      try tracker.surfaceConfigured(serial: 1, width: width, height: height)
    }
    #expect(tracker.lastConfigure == nil)
  }
}

@Suite(.enabled(if: Machine.isLinux, "headless labwc runs on Linux"))
struct WaylandSessionLockTests {
  @Test func aSessionIsLockedDrawnAndUnlockedUnderLabwc() async throws {
    let report = try await ProbeApp.run("session-lock", on: .labwc)
    #expect(try report.text("supports-session-lock") == "true")
    #expect(try report.text("state-at-first") == "locking")
    #expect(try report.number("surfaces") >= 1)
    #expect(try report.text("state-while-held") == "locked")
    #expect(try report.text("configured") == "true")
    #expect(try report.number("frames") >= 1)
    #expect(try report.number("graphics-threads") >= 1)
    #expect(try report.text("state-after-unlock") == "unlocked")
    #expect(try report.text("surfaces-after-unlock") == "0")
    #expect(try report.text("state-of-second-lock") == "locked")
    #expect(try report.text("another-while-held") == "alreadyHeld")
    #expect(try report.text("unlock-after-run") == "connectionEnded")
    #expect(try report.text("state-after-run") == "locked")
    #expect(try report.text("graphics-threads-left") == "[]")

    // On the wire, the first lock alone was unlocked: ending the loop with the second one held sends neither request
    // that would release it.
    let sent = report.description.split(separator: "\n").filter {
      $0.contains(" -> ext_session_lock_v1")
    }
    #expect(sent.count { $0.contains(".get_lock_surface(") } >= 2)
    #expect(sent.count { $0.contains(".unlock_and_destroy()") } == 1)
    #expect(sent.count { $0.contains(".destroy()") } == 0)

    // labwc 0.8.3 focuses a lock surface from an idle callback after its first frame, and the unlock frees what that
    // callback reads: a roundtrip has to stand between the last frame and the unlock.
    let lines = report.description.split(separator: "\n")
    let unlock = try #require(lines.firstIndex { $0.contains(".unlock_and_destroy()") })
    let lastCommit = lines[..<unlock].lastIndex {
      $0.contains(" -> wl_surface#") && $0.contains(".commit()")
    }
    let commit = try #require(lastCommit)
    #expect(lines[commit..<unlock].contains { $0.contains(" -> wl_display#1.sync(") })
  }

  @Test func aCallbackReleasesALockOfTwoOutputsAndDropsIt() async throws {
    let report = try await ProbeApp.run("session-lock-callbacks", on: .labwcWithTwoOutputs)
    #expect(try report.text("surfaces") == "2")
    #expect(try report.text("released-from-on-draw") == "true")
    #expect(try report.text("released-from-on-locked") == "true")
    #expect(try report.text("graphics-threads-left") == "[]")
  }
}
