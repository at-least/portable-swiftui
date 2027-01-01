import PortableSwiftUI
import Testing

@Suite struct HitTestingTests {
  @Test func `later sibling wins tie in z-order while higher zIndex wins over later sibling`() {
    let first = HitTarget(
      id: InteractionID("first"),
      bounds: Rect(x: 0, y: 0, width: 100, height: 100))
    let second = HitTarget(
      id: InteractionID("second"),
      bounds: Rect(x: 20, y: 20, width: 100, height: 100))
    let tiedTree = HitTestTree(roots: [first, second])
    #expect(tiedTree.hitTest(Point(x: 50, y: 50)) == InteractionID("second"))
    #expect(
      tiedTree.hitTargets(at: Point(x: 50, y: 50))
        == [InteractionID("second"), InteractionID("first")])

    let raisedFirst = HitTarget(
      id: InteractionID("first"),
      bounds: Rect(x: 0, y: 0, width: 100, height: 100),
      zIndex: 10)
    let orderedTree = HitTestTree(roots: [raisedFirst, second])
    #expect(orderedTree.hitTest(Point(x: 50, y: 50)) == InteractionID("first"))
    #expect(
      orderedTree.hitTargets(at: Point(x: 50, y: 50))
        == [InteractionID("first"), InteractionID("second")])
  }

  @Test func `ancestor clip rect blocks hits on overflowing descendants`() {
    let child = HitTarget(
      id: InteractionID("child"),
      bounds: Rect(x: 0, y: 0, width: 200, height: 60),
      zIndex: 5)
    let scrollContainer = HitTarget(
      id: InteractionID("viewport"),
      bounds: Rect(x: 0, y: 0, width: 100, height: 60),
      acceptsHit: false,
      clipRect: Rect(x: 0, y: 0, width: 100, height: 60),
      children: [child])
    let background = HitTarget(
      id: InteractionID("background"),
      bounds: Rect(x: 0, y: 0, width: 300, height: 100),
      zIndex: -1)
    let tree = HitTestTree(roots: [background, scrollContainer])

    #expect(tree.hitTest(Point(x: 50, y: 30)) == InteractionID("child"))
    #expect(tree.hitTest(Point(x: 150, y: 30)) == InteractionID("background"))
  }

  @Test func `nested clip rects intersect rather than replace ancestor clip`() {
    let leaf = HitTarget(
      id: InteractionID("leaf"),
      bounds: Rect(x: 0, y: 0, width: 200, height: 200))
    let inner = HitTarget(
      id: InteractionID("inner"),
      bounds: Rect(x: 0, y: 0, width: 200, height: 200),
      acceptsHit: false,
      clipRect: Rect(x: 50, y: 0, width: 100, height: 200),
      children: [leaf])
    let outer = HitTarget(
      id: InteractionID("outer"),
      bounds: Rect(x: 0, y: 0, width: 200, height: 200),
      acceptsHit: false,
      clipRect: Rect(x: 0, y: 0, width: 80, height: 200),
      children: [inner])
    let tree = HitTestTree(roots: [outer])

    // Intersection is x in [50, 80).
    #expect(tree.hitTest(Point(x: 49, y: 10)) == nil)
    #expect(tree.hitTest(Point(x: 50, y: 10)) == InteractionID("leaf"))
    #expect(tree.hitTest(Point(x: 79, y: 10)) == InteractionID("leaf"))
    #expect(tree.hitTest(Point(x: 80, y: 10)) == nil)
  }

  @Test func `disabled parent skips itself and its entire subtree`() {
    let enabledChild = HitTarget(
      id: InteractionID("child"),
      bounds: Rect(x: 10, y: 10, width: 80, height: 40),
      zIndex: 100,
      isEnabled: true)
    let disabledParent = HitTarget(
      id: InteractionID("group"),
      bounds: Rect(x: 0, y: 0, width: 100, height: 100),
      isEnabled: false,
      children: [enabledChild])
    let underlying = HitTarget(
      id: InteractionID("under"),
      bounds: Rect(x: 0, y: 0, width: 100, height: 100),
      zIndex: -5)
    let tree = HitTestTree(roots: [underlying, disabledParent])

    #expect(tree.hitTest(Point(x: 30, y: 25)) == InteractionID("under"))
    #expect(!tree.containsEnabledTarget(InteractionID("child")))
    #expect(!tree.containsEnabledTarget(InteractionID("group")))
    #expect(tree.containsEnabledTarget(InteractionID("under")))
  }

  @Test func `unclipped child overflowing parent bounds still receives hits`() {
    let badge = HitTarget(
      id: InteractionID("badge"),
      bounds: Rect(x: 90, y: 10, width: 30, height: 30))
    let card = HitTarget(
      id: InteractionID("card"),
      bounds: Rect(x: 0, y: 0, width: 100, height: 100),
      clipRect: nil,
      children: [badge])
    let tree = HitTestTree(roots: [card])

    #expect(tree.hitTest(Point(x: 110, y: 20)) == InteractionID("badge"))
    #expect(tree.hitTest(Point(x: 50, y: 50)) == InteractionID("card"))
  }
}
