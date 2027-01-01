import PortableSwiftUI
import Testing

@Suite struct PointerDispatcherTests {
  private let buttonA = InteractionID("button-a")
  private let buttonB = InteractionID("button-b")

  private func twoButtonTree() -> HitTestTree {
    HitTestTree(roots: [
      HitTarget(id: buttonA, bounds: Rect(x: 0, y: 0, width: 80, height: 30)),
      HitTarget(id: buttonB, bounds: Rect(x: 100, y: 0, width: 80, height: 30)),
    ])
  }

  @Test func `hover maintains a single owner across enter, transition, and exit`() {
    let tree = twoButtonTree()
    var dispatcher = PointerDispatcher()

    let enterA = dispatcher.dispatch(.move(position: Point(x: 10, y: 10), timestamp: 1.0), in: tree)
    #expect(enterA == [.hoverEntered(buttonA)])
    #expect(dispatcher.hoveredTarget == buttonA)

    let stayA = dispatcher.dispatch(.move(position: Point(x: 20, y: 10), timestamp: 1.1), in: tree)
    #expect(stayA.isEmpty)

    let switchToB = dispatcher.dispatch(
      .move(position: Point(x: 120, y: 10), timestamp: 1.2), in: tree)
    #expect(switchToB == [.hoverExited(buttonA), .hoverEntered(buttonB)])
    #expect(dispatcher.hoveredTarget == buttonB)

    let toEmpty = dispatcher.dispatch(
      .move(position: Point(x: 90, y: 10), timestamp: 1.3), in: tree)
    #expect(toEmpty == [.hoverExited(buttonB)])
    #expect(dispatcher.hoveredTarget == nil)
  }

  @Test
  func
    `pointer capture persists across out-of-bounds drag and cancels click when released outside`()
  {
    let tree = twoButtonTree()
    var dispatcher = PointerDispatcher()

    let down = dispatcher.dispatch(
      .down(button: .primary, position: Point(x: 20, y: 15), timestamp: 1.0), in: tree)
    #expect(
      down == [
        .hoverEntered(buttonA),
        .pressed(buttonA, button: .primary, position: Point(x: 20, y: 15), clickCount: 1),
      ])
    #expect(dispatcher.capturedTarget == buttonA)

    // Drag across buttonB: buttonA keeps capture and buttonB does not steal hover.
    let dragOverB = dispatcher.dispatch(
      .move(position: Point(x: 120, y: 15), timestamp: 1.05), in: tree)
    #expect(
      dragOverB == [
        .hoverExited(buttonA),
        .dragged(buttonA, button: .primary, position: Point(x: 120, y: 15), isInsideTarget: false),
      ])
    #expect(dispatcher.capturedTarget == buttonA)
    #expect(dispatcher.hoveredTarget == nil)
    #expect(!dispatcher.isPointerInsideCapturedTarget)

    // Release over buttonB: no click emitted for buttonA, and hover transfers to buttonB.
    let upOutside = dispatcher.dispatch(
      .up(button: .primary, position: Point(x: 120, y: 15), timestamp: 1.1), in: tree)
    #expect(
      upOutside == [
        .released(buttonA, button: .primary, position: Point(x: 120, y: 15), isInsideTarget: false),
        .hoverEntered(buttonB),
      ])
    #expect(dispatcher.capturedTarget == nil)
    #expect(dispatcher.hoveredTarget == buttonB)
  }

  @Test func `drag out then back inside before release still produces a click`() {
    let tree = twoButtonTree()
    var dispatcher = PointerDispatcher()

    _ = dispatcher.dispatch(
      .down(button: .primary, position: Point(x: 20, y: 15), timestamp: 1.0), in: tree)
    _ = dispatcher.dispatch(.move(position: Point(x: 95, y: 15), timestamp: 1.05), in: tree)
    let dragBack = dispatcher.dispatch(
      .move(position: Point(x: 30, y: 15), timestamp: 1.1), in: tree)
    #expect(
      dragBack == [
        .hoverEntered(buttonA),
        .dragged(buttonA, button: .primary, position: Point(x: 30, y: 15), isInsideTarget: true),
      ])

    let releaseInside = dispatcher.dispatch(
      .up(button: .primary, position: Point(x: 30, y: 15), timestamp: 1.15), in: tree)
    #expect(
      releaseInside == [
        .released(buttonA, button: .primary, position: Point(x: 30, y: 15), isInsideTarget: true),
        .clicked(buttonA, button: .primary, position: Point(x: 30, y: 15), clickCount: 1),
      ])
  }

  @Test
  func
    `deterministic double and triple click timing depends solely on supplied timestamps and distance`()
  {
    let tree = twoButtonTree()
    var dispatcher = PointerDispatcher(
      configuration: PointerConfiguration(
        doubleClickInterval: 0.4,
        doubleClickMaxDistance: 4.0,
        maxClickCount: 3))
    let pt = Point(x: 25, y: 15)

    // First click at t=10.0.
    _ = dispatcher.dispatch(.down(button: .primary, position: pt, timestamp: 10.0), in: tree)
    let firstUp = dispatcher.dispatch(
      .up(button: .primary, position: pt, timestamp: 10.05), in: tree)
    #expect(firstUp.contains(.clicked(buttonA, button: .primary, position: pt, clickCount: 1)))

    // Second click at t=10.35 (within 0.4s and within 4pt) -> clickCount == 2.
    let near = Point(x: 27, y: 16)
    let secondDown = dispatcher.dispatch(
      .down(button: .primary, position: near, timestamp: 10.35), in: tree)
    #expect(secondDown == [.pressed(buttonA, button: .primary, position: near, clickCount: 2)])
    let secondUp = dispatcher.dispatch(
      .up(button: .primary, position: near, timestamp: 10.38), in: tree)
    #expect(secondUp.contains(.clicked(buttonA, button: .primary, position: near, clickCount: 2)))

    // Third click at t=10.6 -> clickCount == 3.
    let thirdDown = dispatcher.dispatch(
      .down(button: .primary, position: pt, timestamp: 10.6), in: tree)
    #expect(thirdDown == [.pressed(buttonA, button: .primary, position: pt, clickCount: 3)])
    _ = dispatcher.dispatch(.up(button: .primary, position: pt, timestamp: 10.62), in: tree)

    // Fourth rapid click wraps back to 1 because maxClickCount == 3.
    let fourthDown = dispatcher.dispatch(
      .down(button: .primary, position: pt, timestamp: 10.7), in: tree)
    #expect(fourthDown == [.pressed(buttonA, button: .primary, position: pt, clickCount: 1)])
    _ = dispatcher.dispatch(.up(button: .primary, position: pt, timestamp: 10.72), in: tree)

    // Exceeding interval resets to 1.
    let lateDown = dispatcher.dispatch(
      .down(button: .primary, position: pt, timestamp: 11.2), in: tree)
    #expect(lateDown == [.pressed(buttonA, button: .primary, position: pt, clickCount: 1)])
    _ = dispatcher.dispatch(.up(button: .primary, position: pt, timestamp: 11.22), in: tree)

    // Exceeding distance resets to 1.
    let far = Point(x: 40, y: 15)
    let farDown = dispatcher.dispatch(
      .down(button: .primary, position: far, timestamp: 11.3), in: tree)
    #expect(farDown == [.pressed(buttonA, button: .primary, position: far, clickCount: 1)])
  }

  @Test func `cancel and reconcile clear dangling capture and hover cleanly`() {
    let tree = twoButtonTree()
    var dispatcher = PointerDispatcher()

    _ = dispatcher.dispatch(
      .down(button: .primary, position: Point(x: 15, y: 15), timestamp: 1.0), in: tree)
    let cancelled = dispatcher.dispatch(.cancel, in: tree)
    #expect(cancelled == [.cancelled(buttonA, button: .primary), .hoverExited(buttonA)])
    #expect(dispatcher.capturedTarget == nil)
    #expect(dispatcher.hoveredTarget == nil)

    // Reconcile when captured target becomes disabled.
    _ = dispatcher.dispatch(
      .down(button: .secondary, position: Point(x: 15, y: 15), timestamp: 2.0), in: tree)
    let disabledTree = HitTestTree(roots: [
      HitTarget(id: buttonA, bounds: Rect(x: 0, y: 0, width: 80, height: 30), isEnabled: false)
    ])
    let reconciled = dispatcher.reconcile(with: disabledTree)
    #expect(reconciled == [.cancelled(buttonA, button: .secondary), .hoverExited(buttonA)])
    #expect(dispatcher.capturedTarget == nil)
    #expect(dispatcher.hoveredTarget == nil)
  }
}
