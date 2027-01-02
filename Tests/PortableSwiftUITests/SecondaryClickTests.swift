import PortableSwiftUI
import Testing

/// What a control of these tests is told by the graph.
@MainActor
private final class ControlLog {
  var actions: [PointerAction] = []
}

/// A control as wide and tall as it is proposed, which records the pointer actions the graph gives it.
@MainActor
private struct PlainControl: CustomPrimitiveView {
  let label: String
  var log = ControlLog()

  var isFocusable: Bool { true }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    proposal.replacingUnspecifiedDimensions(by: Size(width: 20, height: 20))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .blue)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .button, label: label, value: nil, bounds: frame, actions: [.press, .focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    log.actions.append(action)
  }
}

/// A press and a release of the secondary button at `point`.
@MainActor
private func secondaryClick(_ graph: ViewGraph, surface: SurfaceID, at point: Point) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .secondary, position: point, timestamp: 0))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .secondary, position: point, timestamp: 0.1))
}

@MainActor
struct SecondaryClickTests {
  private let canvas = Size(width: 200, height: 200)

  @Test
  func `onSecondaryClick fires through an onTapGesture, which a secondary press does not run`() {
    var taps = 0
    var presses: [Point] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture { taps += 1 }.onSecondaryClick {
        presses.append($0.layoutPoint)
      })
    _ = graph.render(surface: surface, in: canvas)
    // The view is centered in the surface, at 75...125 on both axes; the press is in the space it is laid out in.
    secondaryClick(graph, surface: surface, at: Point(x: 100, y: 100))
    #expect(presses == [Point(x: 100, y: 100)])
    #expect(taps == 0)
    // Outside the view: nothing.
    secondaryClick(graph, surface: surface, at: Point(x: 10, y: 10))
    #expect(presses.count == 1)
    // A press of the primary button runs the tap, and not the secondary action.
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: Point(x: 100, y: 100), timestamp: 1))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: Point(x: 100, y: 100), timestamp: 1.1))
    #expect(taps == 1)
    #expect(presses.count == 1)
  }

  @Test func `onSecondaryClick fires over a control, which is given the press as before`() {
    let log = ControlLog()
    var presses: [Point] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PlainControl(label: "Control", log: log).frame(width: 50, height: 50).onSecondaryClick {
        presses.append($0.layoutPoint)
      })
    _ = graph.render(surface: surface, in: canvas)
    secondaryClick(graph, surface: surface, at: Point(x: 100, y: 100))
    #expect(presses == [Point(x: 100, y: 100)])
    // The control, the frontmost view taking presses, has the hover, the press, the release and the click from the
    // dispatcher, as it has them for a press of the primary button.
    #expect(log.actions.count == 4)
  }

  @Test func `onSecondaryClick gets the press where an offset and a scale inside draw the view`() {
    var presses: [Point] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 20, height: 20).scaleEffect(2).offset(x: 50).onSecondaryClick {
        presses.append($0.layoutPoint)
      })
    _ = graph.render(surface: surface, in: canvas)
    // The view is laid out at 90...110 on both axes and drawn at 130...170 across and 80...120 down.
    secondaryClick(graph, surface: surface, at: Point(x: 134, y: 90))
    #expect(presses == [Point(x: 92, y: 95)])
    // Where it is laid out, and no longer drawn, nothing is pressed.
    secondaryClick(graph, surface: surface, at: Point(x: 100, y: 100))
    #expect(presses.count == 1)
  }

  @Test
  func `onSecondaryClick gives the press in the surface and in the view's own space`() {
    var presses: [(surface: Point, local: Point)] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Color.red.frame(width: 40, height: 40)
          .onSecondaryClick { places in
            presses.append((places.surfacePoint, places.viewLocalPoint))
          }
        Color.blue.frame(width: 10, height: 10)
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: surface, in: canvas)
    // The red view is laid out at 80...120 across and 75...115 down; a press at (90, 85) is 10 points in from its
    // corner, wherever the surface places it.
    secondaryClick(graph, surface: surface, at: Point(x: 90, y: 85))
    #expect(presses.map(\.surface) == [Point(x: 90, y: 85)])
    #expect(presses.map(\.local) == [Point(x: 10, y: 10)])
    secondaryClick(graph, surface: surface, at: Point(x: 119, y: 76))
    #expect(presses.map(\.local) == [Point(x: 10, y: 10), Point(x: 39, y: 1)])
    // Over the blue view, which has no action of its own: nothing.
    secondaryClick(graph, surface: surface, at: Point(x: 100, y: 120))
    #expect(presses.count == 2)
  }

  @Test
  func
    `onSecondaryClick gives the view's own point under an offset and a scale inside it`()
  {
    var presses: [(surface: Point, local: Point)] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 20, height: 20).scaleEffect(2).offset(x: 50)
        .onSecondaryClick { places in
          presses.append((places.surfacePoint, places.viewLocalPoint))
        })
    _ = graph.render(surface: surface, in: canvas)
    // The view is laid out at 90...110 and drawn at 130...170 across and 80...120 down: a press at (134, 90) is at
    // (92, 95) in the space it is laid out in, 2 points in and 5 down in its own, 20 by 20.
    secondaryClick(graph, surface: surface, at: Point(x: 134, y: 90))
    #expect(presses.map(\.surface) == [Point(x: 134, y: 90)])
    #expect(presses.map(\.local) == [Point(x: 2, y: 5)])
    secondaryClick(graph, surface: surface, at: Point(x: 165, y: 118))
    #expect(presses.map(\.local) == [Point(x: 2, y: 5), Point(x: 17.5, y: 19)])
  }

  @Test func `of the views around a press with onSecondaryClick the frontmost one takes it alone`()
  {
    var inner = 0
    var outer = 0
    var behind = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 200, height: 200).onSecondaryClick { _ in behind += 1 }
        VStack {
          Color.red.frame(width: 40, height: 40).onSecondaryClick { _ in inner += 1 }
        }
        .frame(width: 100, height: 100)
        .onSecondaryClick { _ in outer += 1 }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: surface, in: canvas)
    // The red view is at 80...120 on both axes, inside the 100 x 100 stack over the green one filling the surface.
    secondaryClick(graph, surface: surface, at: Point(x: 100, y: 100))
    #expect(inner == 1)
    #expect(outer == 0)
    #expect(behind == 0)
    // In the stack, outside the red view: the stack's own action.
    secondaryClick(graph, surface: surface, at: Point(x: 60, y: 100))
    #expect(inner == 1)
    #expect(outer == 1)
    #expect(behind == 0)
    // Outside the stack: the green view's.
    secondaryClick(graph, surface: surface, at: Point(x: 20, y: 20))
    #expect(outer == 1)
    #expect(behind == 1)
  }

  @Test func `a disabled view takes no secondary press, nor a clipped one outside its clip`() {
    var disabled = 0
    var clipped = 0
    var around = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.red.frame(width: 100, height: 100).onSecondaryClick { _ in disabled += 1 }.disabled(
          true)
        // Laid out at 70...130, drawn 30 points to the right of that, and clipped to where it is laid out, so that it
        // is seen at 100...130.
        Color.blue.frame(width: 60, height: 100).onSecondaryClick { _ in clipped += 1 }
          .offset(x: 30).clipShape(Rectangle())
      }
      .frame(width: 200, height: 200)
      .onSecondaryClick { _ in around += 1 })
    _ = graph.render(surface: surface, in: canvas)
    // Inside the clip: the view clipped takes the press, over the disabled one behind it.
    secondaryClick(graph, surface: surface, at: Point(x: 115, y: 100))
    #expect(clipped == 1)
    #expect(disabled == 0)
    // Over the disabled view alone: it takes nothing, and the view around the two does.
    secondaryClick(graph, surface: surface, at: Point(x: 60, y: 100))
    #expect(disabled == 0)
    #expect(around == 1)
    // Where the offset would draw the clipped view: outside its clip, so the view around takes it.
    secondaryClick(graph, surface: surface, at: Point(x: 145, y: 100))
    #expect(clipped == 1)
    #expect(around == 2)
  }

  @Test func `onSecondaryClick adds no accessibility node`() throws {
    let graph = ViewGraph()
    let labelled = graph.addSurface(
      Color.red.frame(width: 20, height: 20).accessibilityLabel("Square").onSecondaryClick { _ in })
    _ = graph.render(surface: labelled, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: labelled))
    #expect(tree.children.map(\.info.label) == ["Square"])
    #expect(tree.children.map(\.info.bounds) == [Rect(x: 90, y: 90, width: 20, height: 20)])
    #expect(tree.children.flatMap(\.children).isEmpty)

    // Alone around a view that is nothing to assistive technology, it is nothing either.
    let bare = graph.addSurface(Color.red.frame(width: 20, height: 20).onSecondaryClick { _ in })
    _ = graph.render(surface: bare, in: canvas)
    let bareTree = try #require(graph.accessibilityTree(for: bare))
    #expect(bareTree.children.isEmpty)
  }
}
