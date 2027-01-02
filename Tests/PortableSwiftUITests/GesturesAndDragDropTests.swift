import Observation
import PortableSwiftUI
import Testing

/// What the views, gestures and drop targets of these tests are told, in its order.
@MainActor
private final class Log {
  var taps: [Point] = []
  var changes: [DragGesture.Value] = []
  var ends: [DragGesture.Value] = []
  var hover: [HoverPhase] = []
  var singles = 0
  var doubles = 0
  var given = 0
  /// Each drop, as the name of the target and the place it was given.
  var drops: [String] = []
  /// What each `isTargeted` binding was set to, as the name of the target and the value.
  var targeted: [String] = []
  var controlActions: [PointerAction] = []

  /// A binding that records what it is set to under `name`.
  /// The surface a callback cancels the press of, set once it is added.
  var surface: SurfaceID?

  func binding(_ name: String) -> Binding<Bool> {
    Binding(
      get: { false },
      set: { [self] value in targeted.append("\(name)-\(value)") })
  }
}

/// A control as wide and tall as it is proposed, which records the pointer actions the graph gives it.
@MainActor
private struct PlainControl: CustomPrimitiveView {
  let log: Log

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
    AccessibilityInfo(role: .button, label: "Control", value: nil, bounds: frame, actions: [.press])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    log.controlActions.append(action)
  }
}

/// A view that shows a red square with a continuous hover at an offset, or nothing, as its parent chooses.
@MainActor
private struct HoverSquareHolder: View {
  var shows = true
  var offset: Double = 0
  let log: Log

  var body: some View {
    if shows {
      Color.red.frame(width: 50, height: 50).offset(x: offset).onContinuousHover {
        log.hover.append($0)
      }
    }
  }
}

/// A drag source at the bottom right, drawn 80 points to the right of where it is laid out, over nothing else.
@MainActor
private struct CornerSource: View {
  let log: Log

  var body: some View {
    Color.blue.frame(width: 20, height: 20).offset(x: 80).onDrag {
      log.given += 1
      return .plainText("payload")
    }
  }
}

/// A green drop target at the center with a drag source over it, the target shown as its parent chooses.
@MainActor
private struct TargetHolder: View {
  var showsTarget: Bool
  let log: Log

  var body: some View {
    ZStack {
      if showsTarget {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("target")) { _, point in
            log.drops.append("target \(place(point))")
            return true
          }
      }
      Color.red.frame(width: 20, height: 20).onDrag {
        log.given += 1
        return .plainText("payload")
      }
    }
    .frame(width: 200, height: 200)
  }
}

/// A green drop target at the center with a drag source over it, the source shown as its parent chooses.
@MainActor
private struct SourceHolder: View {
  var showsSource: Bool
  let log: Log

  var body: some View {
    ZStack {
      Color.green.frame(width: 100, height: 100)
        .onDrop(of: ["public.plain-text"], isTargeted: log.binding("target")) { _, point in
          log.drops.append("target \(place(point))")
          return true
        }
      if showsSource {
        Color.red.frame(width: 20, height: 20).onDrag {
          log.given += 1
          return .plainText("payload")
        }
      }
    }
    .frame(width: 200, height: 200)
  }
}

@Observable
@MainActor
private final class Cover {
  var hidden = false
}

/// A red square with a tap, a drag, a hover, a drag source and a drop target on it, hidden while its cover says.
@MainActor
private struct Covered: View {
  var cover: Cover
  let log: Log

  var body: some View {
    Color.red.frame(width: 50, height: 50)
      .onTapGesture(coordinateSpace: .global) { log.taps.append($0) }
      .simultaneousGesture(
        DragGesture(minimumDistance: 5)
          .onChanged { log.changes.append($0) }
          .onEnded { log.ends.append($0) }
      )
      .onContinuousHover(coordinateSpace: .local) { log.hover.append($0) }
      .onDrag {
        log.given += 1
        return .plainText("payload")
      }
      .onDrop(of: ["public.plain-text"], isTargeted: log.binding("front")) { _, point in
        log.drops.append("front \(place(point))")
        return true
      }
      .hiddenMounted(cover.hidden)
  }
}

@MainActor
private func press(
  _ graph: ViewGraph, _ surface: SurfaceID, at point: Point, time: Double = 0
) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: time))
}

@MainActor
private func move(
  _ graph: ViewGraph, _ surface: SurfaceID, to point: Point, time: Double = 0
) {
  _ = graph.sendPointerEvent(surface: surface, .move(position: point, timestamp: time))
}

@MainActor
private func release(
  _ graph: ViewGraph, _ surface: SurfaceID, at point: Point, time: Double = 0
) {
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: time))
}

/// A click of the primary button at `point`, pressed at `time` and released 0.1 seconds later.
@MainActor
private func click(_ graph: ViewGraph, _ surface: SurfaceID, at point: Point, time: Double) {
  press(graph, surface, at: point, time: time)
  release(graph, surface, at: point, time: time + 0.1)
}

@MainActor
private func cancel(_ graph: ViewGraph, _ surface: SurfaceID) {
  _ = graph.sendPointerEvent(surface: surface, .cancel)
}

@MainActor
private func leave(_ graph: ViewGraph, _ surface: SurfaceID) {
  _ = graph.sendPointerEvent(surface: surface, .leave)
}

/// The point as `x,y` in whole numbers, for the logs.
@MainActor
private func place(_ point: Point) -> String {
  "\(Int(point.x.rounded())),\(Int(point.y.rounded()))"
}

/// Renders until nothing is left to update.
@MainActor
private func settle(_ graph: ViewGraph, _ surface: SurfaceID, in size: Size) -> [DrawOp] {
  var ops = graph.render(surface: surface, in: size)
  for _ in 0..<3 { ops = graph.render(surface: surface, in: size) }
  return ops
}

@MainActor
struct GesturesAndDragDropTests {
  private let canvas = Size(width: 200, height: 200)

  // MARK: - Taps

  @Test
  func
    `onTapGesture(count:coordinateSpace:perform:) gives the click's place in the local, the global and a named space`()
  {
    // The red view is at 75...125 inside a 100 by 100 one named "outer" at 50...150, which fills the 200 by 200 surface.
    let places: [(space: CoordinateSpace, place: Point)] = [
      (.local, Point(x: 15, y: 5)),
      (.global, Point(x: 90, y: 80)),
      (.named("outer"), Point(x: 40, y: 30)),
    ]
    for (space, place) in places {
      let log = Log()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        Color.red.frame(width: 50, height: 50)
          .onTapGesture(count: 1, coordinateSpace: space) { log.taps.append($0) }
          .frame(width: 100, height: 100)
          .coordinateSpace(name: "outer")
          .frame(width: 200, height: 200))
      _ = graph.render(surface: surface, in: canvas)
      click(graph, surface, at: Point(x: 90, y: 80), time: 0)
      #expect(log.taps == [place], "\(space)")
      // A click outside the view, inside the one around it: nothing.
      click(graph, surface, at: Point(x: 60, y: 60), time: 1)
      #expect(log.taps == [place], "\(space)")
    }
  }

  @Test
  func
    `a tap of count 2 ends at the second click in a row, within the double-click interval and distance`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture(count: 2, coordinateSpace: .global) {
        log.taps.append($0)
      })
    _ = graph.render(surface: surface, in: canvas)
    let center = Point(x: 100, y: 100)
    click(graph, surface, at: center, time: 0)
    #expect(log.taps == [])
    click(graph, surface, at: Point(x: 101, y: 100), time: 0.3)
    #expect(log.taps == [Point(x: 101, y: 100)])
    // More than the interval after: a click of a new streak, and another one 0.2 seconds later ends it.
    click(graph, surface, at: center, time: 1.0)
    #expect(log.taps.count == 1)
    click(graph, surface, at: center, time: 1.2)
    #expect(log.taps == [Point(x: 101, y: 100), center])
    // Too far from the click before: a new streak.
    click(graph, surface, at: Point(x: 110, y: 100), time: 1.4)
    #expect(log.taps.count == 2)
    click(graph, surface, at: Point(x: 110, y: 100), time: 1.6)
    #expect(log.taps.count == 3)
    // A press released outside the view is no click, and ends the streak.
    press(graph, surface, at: center, time: 3)
    release(graph, surface, at: Point(x: 130, y: 100), time: 3.1)
    click(graph, surface, at: center, time: 3.2)
    #expect(log.taps.count == 3)
    click(graph, surface, at: center, time: 3.4)
    #expect(log.taps.count == 4)
  }

  @Test
  func `a tap of count 2 takes the press from the onTapGesture around it, which is never clicked`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50)
        .onTapGesture(count: 2, coordinateSpace: .global) { _ in log.doubles += 1 }
        .onTapGesture { log.singles += 1 })
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0.2)
    #expect(log.doubles == 1)
    #expect(log.singles == 0)
  }

  // MARK: - Drag gestures

  @Test
  func
    `DragGesture begins at minimumDistance, tells each change with the translation, and ends with the last place`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).gesture(
        DragGesture(minimumDistance: 10)
          .onChanged { log.changes.append($0) }
          .onEnded { log.ends.append($0) }))
    _ = graph.render(surface: surface, in: canvas)
    // The view is centered in the surface, at 75...125 on both axes.
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 105, y: 100), time: 0.1)
    move(graph, surface, to: Point(x: 109, y: 103), time: 0.2)
    #expect(log.changes == [])
    // Ten points from the press: the drag begins, with the pointer's place at that moment.
    move(graph, surface, to: Point(x: 110, y: 100), time: 0.3)
    let begun = DragGesture.Value(
      location: Point(x: 35, y: 25), startLocation: Point(x: 25, y: 25),
      predictedEndLocation: Point(x: 35, y: 25), time: 0.3)
    #expect(log.changes == [begun])
    #expect(log.changes[0].translation == Size(width: 10, height: 0))
    move(graph, surface, to: Point(x: 120, y: 130), time: 0.4)
    #expect(log.changes.count == 2)
    #expect(log.changes[1].location == Point(x: 45, y: 55))
    #expect(log.changes[1].startLocation == Point(x: 25, y: 25))
    #expect(log.changes[1].translation == Size(width: 20, height: 30))
    #expect(log.changes[1].time == 0.4)
    // Released outside the view: the drag followed the pointer there.
    release(graph, surface, at: Point(x: 125, y: 130), time: 0.5)
    #expect(log.changes.count == 2)
    #expect(log.ends.count == 1)
    #expect(log.ends[0].location == Point(x: 50, y: 55))
    #expect(log.ends[0].translation == Size(width: 25, height: 30))
    #expect(log.ends[0].predictedEndLocation == log.ends[0].location)
    #expect(log.ends[0].time == 0.5)
  }

  @Test func `a DragGesture tells nothing below minimumDistance, not on the release either`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).gesture(
        DragGesture(minimumDistance: 10)
          .onChanged { log.changes.append($0) }
          .onEnded { log.ends.append($0) }))
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 105, y: 105), time: 0.1)
    release(graph, surface, at: Point(x: 105, y: 105), time: 0.2)
    #expect(log.changes == [])
    #expect(log.ends == [])
    // The press left nothing behind: the next one, moved far enough, drags.
    press(graph, surface, at: Point(x: 100, y: 100), time: 1)
    move(graph, surface, to: Point(x: 100, y: 110), time: 1.1)
    #expect(log.changes.count == 1)
    release(graph, surface, at: Point(x: 100, y: 110), time: 1.2)
    #expect(log.ends.count == 1)
  }

  @Test func `a cancelled drag ends with the value of its last change`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).gesture(
        DragGesture(minimumDistance: 10)
          .onChanged { log.changes.append($0) }
          .onEnded { log.ends.append($0) }))
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 120, y: 100), time: 0.1)
    #expect(log.changes.map(\.translation) == [Size(width: 20, height: 0)])
    move(graph, surface, to: Point(x: 120, y: 110), time: 0.2)
    #expect(log.changes.count == 2)
    cancel(graph, surface)
    #expect(log.ends == [log.changes[1]])
    #expect(log.ends[0].translation == Size(width: 20, height: 10))
    // Cancelled before the distance: nothing.
    press(graph, surface, at: Point(x: 100, y: 100), time: 1)
    move(graph, surface, to: Point(x: 103, y: 100), time: 1.1)
    cancel(graph, surface)
    #expect(log.changes.count == 2)
    #expect(log.ends.count == 1)
  }

  @Test func `DragGesture gives its places in the local, the global and a named space`() {
    // The red view is at 75...125 inside a 100 by 100 one named "outer" at 50...150.
    let spaces: [(space: CoordinateSpace, start: Point, place: Point)] = [
      (.local, Point(x: 25, y: 25), Point(x: 35, y: 35)),
      (.global, Point(x: 100, y: 100), Point(x: 110, y: 110)),
      (.named("outer"), Point(x: 50, y: 50), Point(x: 60, y: 60)),
    ]
    for (space, start, place) in spaces {
      let log = Log()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        Color.red.frame(width: 50, height: 50)
          .gesture(
            DragGesture(minimumDistance: 5, coordinateSpace: space)
              .onChanged { log.changes.append($0) }
              .onEnded { log.ends.append($0) }
          )
          .frame(width: 100, height: 100)
          .coordinateSpace(name: "outer")
          .frame(width: 200, height: 200))
      _ = graph.render(surface: surface, in: canvas)
      press(graph, surface, at: Point(x: 100, y: 100), time: 0)
      move(graph, surface, to: Point(x: 110, y: 110), time: 0.1)
      #expect(log.changes.count == 1, "\(space)")
      #expect(log.changes[0].startLocation == start, "\(space)")
      #expect(log.changes[0].location == place, "\(space)")
      #expect(log.changes[0].translation == Size(width: 10, height: 10), "\(space)")
      release(graph, surface, at: Point(x: 110, y: 110), time: 0.2)
      #expect(log.ends.map(\.location) == [place], "\(space)")
      #expect(log.ends.map(\.startLocation) == [start], "\(space)")
    }
  }

  @Test func `a drag's local place is the view's own under an offset and a scale inside it`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 20, height: 20).scaleEffect(2).offset(x: 50).gesture(
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
          .onChanged { log.changes.append($0) }))
    _ = graph.render(surface: surface, in: canvas)
    // The view is laid out at 90...110 on both axes and drawn at 130...170 across and 80...120 down: a press at
    // (134, 90) is 2 points in and 5 down in its own, 20 by 20, and the pointer at (142, 100) is 6 in and 10 down.
    press(graph, surface, at: Point(x: 134, y: 90), time: 0)
    move(graph, surface, to: Point(x: 142, y: 100), time: 0.1)
    release(graph, surface, at: Point(x: 142, y: 100), time: 0.2)
    #expect(
      log.changes == [
        DragGesture.Value(
          location: Point(x: 6, y: 10), startLocation: Point(x: 2, y: 5),
          predictedEndLocation: Point(x: 6, y: 10), time: 0.1)
      ])
    #expect(log.changes[0].translation == Size(width: 4, height: 5))
  }

  // MARK: - Gestures against what takes the press

  @Test
  func
    `simultaneousGesture(TapGesture(count: 2)) ends at a double click without stealing the single click`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50)
        .onTapGesture { log.singles += 1 }
        .simultaneousGesture(TapGesture(count: 2).onEnded { _ in log.doubles += 1 }))
    _ = graph.render(surface: surface, in: canvas)
    let center = Point(x: 100, y: 100)
    click(graph, surface, at: center, time: 0)
    #expect(log.singles == 1)
    #expect(log.doubles == 0)
    click(graph, surface, at: center, time: 0.2)
    #expect(log.singles == 2)
    #expect(log.doubles == 1)
    // The third click of the streak is no double click, and the fourth wraps the streak back to one click.
    click(graph, surface, at: center, time: 0.4)
    click(graph, surface, at: center, time: 0.6)
    click(graph, surface, at: center, time: 0.8)
    #expect(log.singles == 5)
    #expect(log.doubles == 2)
  }

  @Test
  func
    `simultaneousGesture(TapGesture(count: 2)) ends at a double click on a control, which is clicked as before`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PlainControl(log: log).frame(width: 50, height: 50)
        .simultaneousGesture(TapGesture(count: 2).onEnded { _ in log.doubles += 1 }))
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    #expect(log.doubles == 0)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0.2)
    #expect(log.doubles == 1)
    let clicks = log.controlActions.filter {
      if case .clicked = $0 { return true }
      return false
    }
    #expect(clicks.count == 2)
  }

  @Test
  func
    `a TapGesture of count 2 by gesture yields to a tap inside, and one alone runs at each click`()
  {
    // The single tap inside takes the press: the double click around it never ends.
    let blocked = Log()
    let graph = ViewGraph()
    let blockedSurface = graph.addSurface(
      Color.red.frame(width: 50, height: 50)
        .onTapGesture { blocked.singles += 1 }
        .gesture(TapGesture(count: 2).onEnded { _ in blocked.doubles += 1 }))
    _ = graph.render(surface: blockedSurface, in: canvas)
    click(graph, blockedSurface, at: Point(x: 100, y: 100), time: 0)
    click(graph, blockedSurface, at: Point(x: 100, y: 100), time: 0.2)
    #expect(blocked.singles == 2)
    #expect(blocked.doubles == 0)

    // Alone on a view, a tap gesture by gesture takes the press and ends at each click.
    let alone = Log()
    let aloneSurface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).gesture(
        TapGesture().onEnded { _ in alone.doubles += 1 }))
    _ = graph.render(surface: aloneSurface, in: canvas)
    click(graph, aloneSurface, at: Point(x: 100, y: 100), time: 0)
    #expect(alone.doubles == 1)
  }

  @Test
  func
    `gesture yields to a control or a tap inside the view, takes the press from a tap around it, and simultaneousGesture runs alongside`()
  {
    let log = Log()
    let graph = ViewGraph()
    let center = Point(x: 100, y: 100)
    let beside = Point(x: 120, y: 100)

    // A drag gesture around a control does not begin; the control has the press, the drag and the click as before.
    let aroundControl = graph.addSurface(
      PlainControl(log: log).frame(width: 50, height: 50).gesture(
        DragGesture(minimumDistance: 5)
          .onChanged { log.changes.append($0) }
          .onEnded { log.ends.append($0) }))
    _ = graph.render(surface: aroundControl, in: canvas)
    press(graph, aroundControl, at: center, time: 0)
    move(graph, aroundControl, to: beside, time: 0.1)
    release(graph, aroundControl, at: center, time: 0.2)
    #expect(log.changes == [])
    #expect(log.ends == [])
    #expect(log.controlActions.count == 5)

    // Around the control, simultaneous: the drag follows the pointer as the control is pressed and clicked.
    log.changes = []
    let alongsideControl = graph.addSurface(
      PlainControl(log: log).frame(width: 50, height: 50).simultaneousGesture(
        DragGesture(minimumDistance: 5)
          .onChanged { log.changes.append($0) }
          .onEnded { log.ends.append($0) }))
    _ = graph.render(surface: alongsideControl, in: canvas)
    press(graph, alongsideControl, at: center, time: 1)
    move(graph, alongsideControl, to: beside, time: 1.1)
    release(graph, alongsideControl, at: center, time: 1.2)
    #expect(log.changes.count == 1)
    #expect(log.ends.count == 1)
    #expect(log.controlActions.count == 10)

    // A drag gesture on a view of its own takes the press: a view with onTapGesture around it is not clicked.
    log.changes = []
    let tapAround = graph.addSurface(
      Color.red.frame(width: 50, height: 50).gesture(DragGesture()).onTapGesture {
        log.singles += 1
      })
    _ = graph.render(surface: tapAround, in: canvas)
    click(graph, tapAround, at: center, time: 2)
    #expect(log.singles == 0)

    // Around a view with onTapGesture, the drag yields to the tap, which is clicked.
    let tapInside = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture { log.singles += 1 }.gesture(
        DragGesture(minimumDistance: 5).onChanged { log.changes.append($0) }))
    _ = graph.render(surface: tapInside, in: canvas)
    press(graph, tapInside, at: center, time: 3)
    move(graph, tapInside, to: beside, time: 3.1)
    release(graph, tapInside, at: center, time: 3.2)
    #expect(log.changes == [])
    #expect(log.singles == 1)
  }

  // MARK: - Continuous hover

  @Test
  func
    `onContinuousHover tells each place the pointer comes to over the view and ended as it leaves`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onContinuousHover(coordinateSpace: .local) {
        log.hover.append($0)
      })
    _ = graph.render(surface: surface, in: canvas)
    // The view is centered in the surface, at 75...125 on both axes.
    move(graph, surface, to: Point(x: 10, y: 10), time: 0)
    #expect(log.hover == [])
    move(graph, surface, to: Point(x: 100, y: 100), time: 0.1)
    move(graph, surface, to: Point(x: 110, y: 124), time: 0.2)
    #expect(log.hover == [.active(Point(x: 25, y: 25)), .active(Point(x: 35, y: 49))])
    // A press and a release are places too.
    press(graph, surface, at: Point(x: 110, y: 124), time: 1)
    release(graph, surface, at: Point(x: 110, y: 124), time: 1.1)
    #expect(log.hover.count == 4)
    // Out of the view: ended, once, and nothing more while the pointer stays out.
    move(graph, surface, to: Point(x: 125, y: 100), time: 1.2)
    move(graph, surface, to: Point(x: 150, y: 100), time: 1.3)
    #expect(log.hover.last == .ended)
    #expect(log.hover.count == 5)
    // Back in, then out of the surface, in again, and cancelled.
    move(graph, surface, to: Point(x: 120, y: 124), time: 1.4)
    leave(graph, surface)
    move(graph, surface, to: Point(x: 100, y: 100), time: 1.5)
    cancel(graph, surface)
    #expect(
      log.hover == [
        .active(Point(x: 25, y: 25)),
        .active(Point(x: 35, y: 49)),
        .active(Point(x: 35, y: 49)),
        .active(Point(x: 35, y: 49)),
        .ended,
        .active(Point(x: 45, y: 49)),
        .ended,
        .active(Point(x: 25, y: 25)),
        .ended,
      ])
  }

  @Test func `onContinuousHover gives the place in the global and a named space`() {
    // The red view is at 75...125 inside a 100 by 100 one named "outer" at 50...150.
    let spaces: [(space: CoordinateSpace, place: Point)] = [
      (.global, Point(x: 90, y: 80)),
      (.named("outer"), Point(x: 40, y: 30)),
    ]
    for (space, place) in spaces {
      let log = Log()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        Color.red.frame(width: 50, height: 50)
          .onContinuousHover(coordinateSpace: space) { log.hover.append($0) }
          .frame(width: 100, height: 100)
          .coordinateSpace(name: "outer")
          .frame(width: 200, height: 200))
      _ = graph.render(surface: surface, in: canvas)
      move(graph, surface, to: Point(x: 90, y: 80), time: 0)
      #expect(log.hover == [.active(place)], "\(space)")
    }
  }

  @Test
  func
    `a continuous hover view taken away or moved from under the pointer is told ended, and nothing more`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(HoverSquareHolder(log: log))
    _ = graph.render(surface: surface, in: canvas)
    let center = Point(x: 100, y: 100)
    move(graph, surface, to: center, time: 0)
    #expect(log.hover == [.active(Point(x: 25, y: 25))])
    // Unmounted while hovered: told at once, by the update that takes it away, and never again.
    graph.updateSurface(surface, with: HoverSquareHolder(shows: false, log: log))
    #expect(log.hover == [.active(Point(x: 25, y: 25)), .ended])
    move(graph, surface, to: Point(x: 100, y: 101), time: 1)
    #expect(log.hover.count == 2)
    // Back, hovered, and then moved from under the pointer by an update: told by the layout that moves it.
    graph.updateSurface(surface, with: HoverSquareHolder(log: log))
    _ = graph.render(surface: surface, in: canvas)
    move(graph, surface, to: Point(x: 100, y: 101), time: 2)
    #expect(log.hover.last == .active(Point(x: 25, y: 26)))
    graph.updateSurface(surface, with: HoverSquareHolder(offset: 200, log: log))
    _ = graph.render(surface: surface, in: canvas)
    #expect(log.hover.last == .ended)
    move(graph, surface, to: center, time: 3)
    #expect(log.hover.count == 4)
  }

  // MARK: - Drag and drop

  @Test
  func
    `onDrag carries what the source gives past its threshold, and a matching onDrop takes it with the place, told targeted`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("green")) { items, point in
            log.drops.append("green \(items.map(\.text)) \(place(point))")
            return true
          }
        Color.red.frame(width: 20, height: 20).onDrag {
          log.given += 1
          return .plainText("payload")
        }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: surface, in: canvas)
    // The source is at 90...110 over the target at 50...150.
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 103, y: 100), time: 0.1)
    // Three points: under the threshold, the source is not asked and nothing is targeted.
    #expect(log.given == 0)
    #expect(log.targeted == [])
    // Five points: the drag begins, the source is asked once, and the target under the pointer is told targeted.
    move(graph, surface, to: Point(x: 105, y: 100), time: 0.2)
    #expect(log.given == 1)
    #expect(log.targeted == ["green-true"])
    move(graph, surface, to: Point(x: 160, y: 100), time: 0.3)
    move(graph, surface, to: Point(x: 120, y: 100), time: 0.4)
    #expect(log.targeted == ["green-true", "green-false", "green-true"])
    // Released over the target: the items and the place in the target's own space, and targeted is cleared.
    release(graph, surface, at: Point(x: 120, y: 100), time: 0.5)
    #expect(log.drops == ["green [Optional(\"payload\")] 70,50"])
    #expect(log.targeted == ["green-true", "green-false", "green-true", "green-false"])
    #expect(log.given == 1)
    // The values the action is given are what `DropInfo` holds.
    let items = [DragItem.plainText("payload")]
    let info = DropInfo(location: Point(x: 70, y: 50), items: items)
    #expect(info.hasItemsConforming(to: ["public.plain-text"]))
    #expect(!info.hasItemsConforming(to: ["public.file-url"]))
  }

  @Test
  func
    `a drop the inner target refuses goes to the one around it, and a target naming other types is told nothing`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        // The green target is at 50...150, the blue one at 80...120, the red source at 90...110 over both.
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("outer")) { _, point in
            log.drops.append("outer \(place(point))")
            return true
          }
        Color.blue.frame(width: 40, height: 40)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("inner")) { _, point in
            log.drops.append("inner \(place(point))")
            return false
          }
        Color.red.frame(width: 20, height: 20).onDrag { .plainText("payload") }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 105, y: 100), time: 0.1)
    // Of the two targets under the pointer, the innermost alone is told targeted.
    #expect(log.targeted == ["inner-true"])
    release(graph, surface, at: Point(x: 105, y: 100), time: 0.2)
    #expect(log.targeted == ["inner-true", "inner-false"])
    // The inner target refuses the drop: the one around it takes it.
    #expect(log.drops == ["inner 25,20", "outer 55,50"])

    // A target naming types the item does not have is told nothing, and takes nothing.
    let other = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.file-url"], isTargeted: log.binding("files")) { items, _ in
            log.drops.append("files \(items.count)")
            return true
          }
        Color.red.frame(width: 20, height: 20).onDrag { .plainText("payload") }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: other, in: canvas)
    press(graph, other, at: Point(x: 100, y: 100), time: 1)
    move(graph, other, to: Point(x: 105, y: 100), time: 1.1)
    release(graph, other, at: Point(x: 105, y: 100), time: 1.2)
    #expect(log.targeted.count == 2)
    #expect(log.drops.count == 2)
    // An item of the type it names is taken, bytes included.
    graph.updateSurface(
      other,
      with: ZStack {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.file-url"], isTargeted: log.binding("files")) { items, _ in
            log.drops.append("files \(items.count) \(items.first?.data ?? [])")
            return true
          }
        Color.red.frame(width: 20, height: 20).onDrag {
          DragItem(typeIdentifier: "public.file-url", data: [1, 2, 3])
        }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: other, in: canvas)
    press(graph, other, at: Point(x: 100, y: 100), time: 2)
    move(graph, other, to: Point(x: 105, y: 100), time: 2.1)
    #expect(log.targeted.last == "files-true")
    release(graph, other, at: Point(x: 105, y: 100), time: 2.2)
    #expect(log.drops.last == "files 1 [1, 2, 3]")
    #expect(log.targeted.last == "files-false")
  }

  @Test
  func
    `a drag released under its threshold, cancelled, released over no target or leaving the surface drops nothing`()
  {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("green")) { _, point in
            log.drops.append("green \(place(point))")
            return true
          }
        Color.red.frame(width: 20, height: 20).onDrag {
          log.given += 1
          return .plainText("payload")
        }
      }
      .frame(width: 200, height: 200))
    _ = graph.render(surface: surface, in: canvas)
    let center = Point(x: 100, y: 100)

    // Released three points from the press: under the threshold, the source is not asked.
    press(graph, surface, at: center, time: 0)
    move(graph, surface, to: Point(x: 103, y: 100), time: 0.1)
    release(graph, surface, at: Point(x: 103, y: 100), time: 0.2)
    #expect(log.given == 0)
    #expect(log.targeted == [])
    #expect(log.drops == [])

    // Cancelled while over the target: targeted is cleared, and the release after it drops nothing.
    press(graph, surface, at: center, time: 1)
    move(graph, surface, to: Point(x: 110, y: 100), time: 1.1)
    #expect(log.given == 1)
    #expect(log.targeted == ["green-true"])
    cancel(graph, surface)
    #expect(log.targeted == ["green-true", "green-false"])
    release(graph, surface, at: Point(x: 110, y: 100), time: 1.2)
    move(graph, surface, to: Point(x: 120, y: 100), time: 1.3)
    #expect(log.drops == [])
    #expect(log.targeted.count == 2)

    // Released over no target: nothing is targeted and nothing dropped.
    press(graph, surface, at: center, time: 2)
    move(graph, surface, to: Point(x: 160, y: 100), time: 2.1)
    #expect(log.given == 2)
    #expect(log.targeted.count == 2)
    release(graph, surface, at: Point(x: 160, y: 100), time: 2.2)
    #expect(log.drops == [])

    // Leaving the surface takes the target away; the press goes on, and the release after coming back drops.
    press(graph, surface, at: center, time: 3)
    move(graph, surface, to: Point(x: 110, y: 100), time: 3.1)
    #expect(log.targeted.suffix(1) == ["green-true"])
    leave(graph, surface)
    #expect(log.targeted.suffix(1) == ["green-false"])
    move(graph, surface, to: Point(x: 120, y: 100), time: 3.2)
    #expect(log.targeted.suffix(1) == ["green-true"])
    release(graph, surface, at: Point(x: 120, y: 100), time: 3.3)
    #expect(log.drops == ["green 70,50"])
    #expect(log.targeted.suffix(1) == ["green-false"])
    #expect(log.given == 3)
  }

  @Test func `a target or a source taken away mid-drag is told no more, and the drag ends`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(TargetHolder(showsTarget: true, log: log))
    _ = graph.render(surface: surface, in: canvas)
    let center = Point(x: 100, y: 100)

    // The target is taken away while told targeted: told it is not at once, and the release drops nothing.
    press(graph, surface, at: center, time: 0)
    move(graph, surface, to: Point(x: 105, y: 100), time: 0.1)
    #expect(log.targeted == ["target-true"])
    graph.updateSurface(surface, with: TargetHolder(showsTarget: false, log: log))
    #expect(log.targeted == ["target-true", "target-false"])
    release(graph, surface, at: Point(x: 105, y: 100), time: 0.2)
    #expect(log.drops == [])
    // Back, it takes the next drag.
    graph.updateSurface(surface, with: TargetHolder(showsTarget: true, log: log))
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: center, time: 1)
    move(graph, surface, to: Point(x: 105, y: 100), time: 1.1)
    #expect(log.targeted.last == "target-true")
    release(graph, surface, at: Point(x: 105, y: 100), time: 1.2)
    #expect(log.drops == ["target 55,50"])

    // The source is taken away mid-drag: the drag ends there, and the release drops nothing.
    let source = graph.addSurface(SourceHolder(showsSource: true, log: log))
    _ = graph.render(surface: source, in: canvas)
    let given = log.given
    press(graph, source, at: center, time: 2)
    move(graph, source, to: Point(x: 105, y: 100), time: 2.1)
    #expect(log.given == given + 1)
    #expect(log.targeted.last == "target-true")
    graph.updateSurface(source, with: SourceHolder(showsSource: false, log: log))
    #expect(log.targeted.last == "target-false")
    release(graph, source, at: Point(x: 105, y: 100), time: 2.2)
    move(graph, source, to: Point(x: 106, y: 100), time: 2.3)
    #expect(log.drops.count == 1)
  }

  // MARK: - Hidden-mounted views

  @Test
  func
    `a hidden-mounted view takes no tap, drag, hover or drop, and what is behind it takes the drop`()
  {
    let cover = Cover()
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("behind")) { _, point in
            log.drops.append("behind \(place(point))")
            return true
          }
        Covered(cover: cover, log: log)
        CornerSource(log: log)
      }
      .frame(width: 200, height: 200))
    _ = settle(graph, surface, in: canvas)
    let center = Point(x: 100, y: 100)

    // Shown: the hover, a click and a drag of the red square are told, and its own source is dragged out of it and
    // dropped on the green target behind; a drag of the corner source, at 170...190 across, is dropped on the red target
    // over the green one.
    move(graph, surface, to: center, time: 0)
    #expect(log.hover == [.active(Point(x: 25, y: 25))])
    click(graph, surface, at: center, time: 1)
    #expect(log.taps == [center])
    #expect(log.hover.count == 3)
    press(graph, surface, at: center, time: 2)
    move(graph, surface, to: Point(x: 110, y: 100), time: 2.1)
    release(graph, surface, at: Point(x: 130, y: 100), time: 2.2)
    #expect(log.changes.map(\.translation) == [Size(width: 10, height: 0)])
    #expect(log.ends.count == 1)
    #expect(log.taps == [center])
    #expect(log.hover.last == .ended)
    #expect(log.given == 1)
    #expect(log.drops == ["behind 80,50"])
    #expect(log.targeted == ["front-true", "front-false"])
    let hoverCount = log.hover.count
    press(graph, surface, at: Point(x: 180, y: 100), time: 3)
    move(graph, surface, to: Point(x: 185, y: 100), time: 3.1)
    #expect(log.given == 2)
    #expect(log.targeted == ["front-true", "front-false"])
    move(graph, surface, to: Point(x: 120, y: 100), time: 3.2)
    #expect(log.targeted.suffix(1) == ["front-true"])
    release(graph, surface, at: Point(x: 120, y: 100), time: 3.3)
    #expect(log.drops == ["behind 80,50", "front 45,25"])
    #expect(log.targeted == ["front-true", "front-false", "front-true", "front-false"])
    #expect(log.hover.count == hoverCount + 2)

    // Hidden: the hover is told ended by the layout that hides it, and nothing on the square is told again.
    cover.hidden = true
    _ = settle(graph, surface, in: canvas)
    #expect(log.hover.last == .ended)
    let told = (log.hover.count, log.taps.count, log.changes.count, log.ends.count, log.given)
    move(graph, surface, to: Point(x: 100, y: 101), time: 4)
    click(graph, surface, at: center, time: 5)
    press(graph, surface, at: center, time: 6)
    move(graph, surface, to: Point(x: 110, y: 100), time: 6.1)
    release(graph, surface, at: Point(x: 110, y: 100), time: 6.2)
    // A drag of the hidden square's own source does not begin: three points ask nothing, five would.
    press(graph, surface, at: center, time: 7)
    move(graph, surface, to: Point(x: 105, y: 100), time: 7.1)
    release(graph, surface, at: Point(x: 105, y: 100), time: 7.2)
    #expect((log.hover.count, log.taps.count, log.changes.count, log.ends.count, log.given) == told)

    // The drag of the corner source over where the hidden square is goes to the green target behind it.
    press(graph, surface, at: Point(x: 180, y: 100), time: 8)
    move(graph, surface, to: Point(x: 185, y: 100), time: 8.1)
    move(graph, surface, to: Point(x: 120, y: 100), time: 8.2)
    #expect(log.targeted.suffix(1) == ["behind-true"])
    release(graph, surface, at: Point(x: 120, y: 100), time: 8.3)
    #expect(log.drops == ["behind 80,50", "front 45,25", "behind 70,50"])
    #expect(log.targeted.suffix(2) == ["behind-true", "behind-false"])
    #expect(log.given == told.4 + 1)
  }

  // MARK: - What the modifiers add

  @Test
  func
    `the gesture, hover, drag and drop modifiers add no accessibility node and draw as without them`()
    throws
  {
    let graph = ViewGraph()
    let bare = graph.addSurface(Color.red.frame(width: 20, height: 20).accessibilityLabel("Square"))
    let bareOps = graph.render(surface: bare, in: canvas)
    let surface = graph.addSurface(
      Color.red.frame(width: 20, height: 20).accessibilityLabel("Square")
        .onTapGesture(count: 1, coordinateSpace: .global) { _ in }
        .gesture(DragGesture().onChanged { _ in }.onEnded { _ in })
        .simultaneousGesture(TapGesture(count: 2).onEnded { _ in })
        .onContinuousHover { _ in }
        .onDrag { .plainText("payload") }
        .onDrop(of: ["public.plain-text"]) { _, _ in true })
    #expect(graph.render(surface: surface, in: canvas) == bareOps)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.label) == ["Square"])
    #expect(tree.children.map(\.info.bounds) == [Rect(x: 90, y: 90, width: 20, height: 20)])
    #expect(tree.children.flatMap(\.children).isEmpty)
  }

  // MARK: - Views drawn over a gesture or a drag source

  @Test func `a passive view drawn over a gesture or an onDrag leaves the press to it`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.red.frame(width: 50, height: 50)
          .gesture(TapGesture().onEnded { _ in log.singles += 1 })
          .onDrag {
            log.given += 1
            return .plainText("payload")
          }
        Color.white.frame(width: 50, height: 50)
        Text("badge")
      })
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    #expect(log.singles == 1)
    press(graph, surface, at: Point(x: 100, y: 100), time: 1)
    move(graph, surface, to: Point(x: 120, y: 100), time: 1.1)
    #expect(log.given == 1)
  }

  @Test func `a view with a gesture drawn over another takes the press from it`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.red.frame(width: 50, height: 50)
          .gesture(TapGesture().onEnded { _ in log.singles += 1 })
        Color.white.frame(width: 50, height: 50)
          .gesture(TapGesture().onEnded { _ in log.doubles += 1 })
      })
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    #expect(log.singles == 0)
    #expect(log.doubles == 1)
  }

  @Test func `an onDrop of the foreground takes a drop before the one in its background`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ZStack {
        Color.blue.frame(width: 60, height: 60)
          .onDrop(of: ["public.plain-text"], isTargeted: log.binding("front")) { _, _ in
            log.drops.append("front")
            return true
          }
          .background {
            Color.green.frame(width: 100, height: 100)
              .onDrop(of: ["public.plain-text"], isTargeted: log.binding("back")) { _, _ in
                log.drops.append("back")
                return true
              }
          }
        Color.red.frame(width: 20, height: 20).onDrag { .plainText("payload") }
      })
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 110, y: 100), time: 0.1)
    release(graph, surface, at: Point(x: 110, y: 100), time: 0.2)
    #expect(log.targeted == ["front-true", "front-false"])
    #expect(log.drops == ["front"])
  }

  // MARK: - Tap counts

  @Test func `a tap of count 4 ends at the fourth click in a row`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture(count: 4, coordinateSpace: .global) {
        _ in log.singles += 1
      })
    _ = graph.render(surface: surface, in: canvas)
    for index in 0..<4 {
      click(graph, surface, at: Point(x: 100, y: 100), time: Double(index) * 0.2)
    }
    #expect(log.singles == 1)
  }

  @Test func `onTapGesture(count:) with no place runs at that many clicks`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture(count: 2) { log.doubles += 1 })
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    #expect(log.doubles == 0)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0.2)
    #expect(log.doubles == 1)
  }

  @Test func `a click on a view with no tap gesture between two clicks ends the streak`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture(count: 2, coordinateSpace: .global) {
        _ in log.doubles += 1
      })
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    click(graph, surface, at: Point(x: 10, y: 10), time: 0.15)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0.3)
    #expect(log.doubles == 0)
  }

  // MARK: - A DragGesture of no distance

  @Test func `a DragGesture of no distance or less begins at the press`() {
    for distance in [0.0, -10.0] {
      let log = Log()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        Color.red.frame(width: 50, height: 50).gesture(
          DragGesture(minimumDistance: distance)
            .onChanged { log.changes.append($0) }
            .onEnded { log.ends.append($0) }))
      _ = graph.render(surface: surface, in: canvas)
      press(graph, surface, at: Point(x: 100, y: 100), time: 0)
      #expect(log.changes.map(\.translation) == [Size(width: 0, height: 0)], "\(distance)")
      release(graph, surface, at: Point(x: 100, y: 100), time: 0.1)
      #expect(log.changes.count == 1, "\(distance)")
      #expect(log.ends.map(\.translation) == [Size(width: 0, height: 0)], "\(distance)")
    }
  }

  // MARK: - A press cancelled by what it tells

  @Test func `a press cancelled by a drag's onChanged stays cancelled`() {
    let log = Log()
    let graph = ViewGraph()
    log.surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).gesture(
        DragGesture(minimumDistance: 5)
          .onChanged {
            log.changes.append($0)
            if let surface = log.surface { cancel(graph, surface) }
          }
          .onEnded { log.ends.append($0) }))
    guard let surface = log.surface else { return }
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 110, y: 100), time: 0.1)
    move(graph, surface, to: Point(x: 120, y: 100), time: 0.2)
    release(graph, surface, at: Point(x: 120, y: 100), time: 0.3)
    #expect(log.changes.count == 1)
    #expect(log.ends == log.changes)
  }

  @Test func `a press cancelled as a drop target is told targeted drops nothing`() {
    let log = Log()
    let graph = ViewGraph()
    let targeted = Binding<Bool>(
      get: { false },
      set: {
        log.targeted.append("\($0)")
        if $0, let surface = log.surface { cancel(graph, surface) }
      })
    log.surface = graph.addSurface(
      ZStack {
        Color.green.frame(width: 100, height: 100)
          .onDrop(of: ["public.plain-text"], isTargeted: targeted) { _, _ in
            log.drops.append("green")
            return true
          }
        Color.red.frame(width: 20, height: 20).onDrag { .plainText("payload") }
      })
    guard let surface = log.surface else { return }
    _ = graph.render(surface: surface, in: canvas)
    press(graph, surface, at: Point(x: 100, y: 100), time: 0)
    move(graph, surface, to: Point(x: 110, y: 100), time: 0.1)
    move(graph, surface, to: Point(x: 120, y: 100), time: 0.2)
    release(graph, surface, at: Point(x: 120, y: 100), time: 0.3)
    #expect(log.targeted == ["true", "false"])
    #expect(log.drops == [])
  }

  // MARK: - Tap gestures beside the taps of onTapGesture

  @Test func `a view with a tap gesture and an onDrag is clicked and dragged alike`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50)
        .gesture(TapGesture().onEnded { _ in log.singles += 1 })
        .onDrag {
          log.given += 1
          return .plainText("payload")
        })
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 100, y: 100), time: 0)
    #expect(log.singles == 1)
    press(graph, surface, at: Point(x: 100, y: 100), time: 1)
    move(graph, surface, to: Point(x: 110, y: 100), time: 1.1)
    #expect(log.given == 1)
  }

  @Test func `sendPointerClick runs a tap gesture of one click, with its place`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).onTapGesture(count: 1, coordinateSpace: .local) {
        log.taps.append($0)
      })
    _ = graph.render(surface: surface, in: canvas)
    #expect(graph.sendPointerClick(surface: surface, at: Point(x: 90, y: 80)))
    #expect(log.taps == [Point(x: 15, y: 5)])
  }

  // MARK: - Taps as assistive technology reads them

  @Test func `a view with a tap of one click is read as a button that can be pressed`() throws {
    let square = Color.red.frame(width: 50, height: 50)
    let clickable: [(name: String, view: AnyView)] = [
      ("onTapGesture", AnyView(square.onTapGesture {})),
      ("onTapGesture(count: 1)", AnyView(square.onTapGesture(count: 1) {})),
      ("coordinateSpace", AnyView(square.onTapGesture(coordinateSpace: .global) { _ in })),
      ("gesture", AnyView(square.gesture(TapGesture()))),
      ("simultaneousGesture", AnyView(square.simultaneousGesture(TapGesture()))),
    ]
    for (name, view) in clickable {
      let graph = ViewGraph()
      let surface = graph.addSurface(view)
      _ = graph.render(surface: surface, in: canvas)
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(tree.children.map(\.info.role) == [.button], "\(name)")
      #expect(tree.children.map(\.info.actions) == [[.press]], "\(name)")
    }
  }

  @Test func `a view with no tap of one click is not read as a button`() throws {
    let square = Color.red.frame(width: 50, height: 50)
    let others: [(name: String, view: AnyView)] = [
      ("count 2", AnyView(square.onTapGesture(count: 2) {})),
      ("TapGesture(count: 2)", AnyView(square.gesture(TapGesture(count: 2)))),
      ("drag", AnyView(square.gesture(DragGesture()))),
    ]
    for (name, view) in others {
      let graph = ViewGraph()
      let surface = graph.addSurface(view)
      _ = graph.render(surface: surface, in: canvas)
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(tree.children == [], "\(name)")
    }
  }

  @Test func `a press on a disabled view with a tap gesture leaves focus where it is`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        KeyPad(name: "pad", log: KeyLog(), isInput: true)
        Color.red.frame(width: 50, height: 50)
          .gesture(TapGesture().onEnded { _ in })
          .disabled(true)
      })
    _ = graph.render(surface: surface, in: canvas)
    graph.sendKey(surface: surface, .tab)
    let focused = graph.focusedID(for: surface)
    #expect(focused != nil)
    // The pad is 80 by 20 above the square, the two centered: the square is at 85...135 down.
    click(graph, surface, at: Point(x: 100, y: 110), time: 0)
    #expect(graph.focusedID(for: surface) == focused)
  }

  @Test func `an accessibility modifier inside a tap of one click leaves the view a button`() throws
  {
    let square = Color.red.frame(width: 50, height: 50)
    let clickable: [(name: String, view: AnyView)] = [
      ("onTapGesture", AnyView(square.accessibilityLabel("Play").onTapGesture {})),
      ("count 1", AnyView(square.accessibilityLabel("Play").onTapGesture(count: 1) {})),
      ("gesture", AnyView(square.accessibilityLabel("Play").gesture(TapGesture()))),
      (
        "text",
        AnyView(Text("x").accessibilityLabel("Play").onTapGesture(count: 1) {})
      ),
    ]
    for (name, view) in clickable {
      let graph = ViewGraph()
      let surface = graph.addSurface(view)
      _ = graph.render(surface: surface, in: canvas)
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(tree.children.map(\.info.label) == ["Play"], "\(name)")
      #expect(tree.children.map(\.info.role) == [.button], "\(name)")
      #expect(tree.children.map(\.info.actions) == [[.press]], "\(name)")
    }
  }

  @Test func `the actions a modifier names inside a tap of one click are not added to`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red.frame(width: 50, height: 50).accessibilityLabel("Row").accessibilityActions([])
        .onTapGesture {})
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.label) == ["Row"])
    #expect(tree.children.map(\.info.role) == [.button])
    #expect(tree.children.map(\.info.actions) == [[]])
  }

  @Test func `a role and no actions named inside a tap of one click stand as named`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      HStack {
        Text("a")
        Text("b")
      }
      .accessibilityRole(.group).accessibilityLabel("Row").accessibilityActions([])
      .onTapGesture {})
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.role) == [.group])
    #expect(tree.children.map(\.info.actions) == [[]])
    #expect(tree.children.map { $0.children.map(\.info.label) } == [["a", "b"]])
  }

  @Test func `combine and ignore inside a tap of one click make one button`() throws {
    let row = HStack {
      Text("a")
      Text("b")
    }
    let combined = row.accessibilityElement(children: .combine)
    let ignored = row.accessibilityElement(children: .ignore).accessibilityLabel("Row")
    let views: [(name: String, view: AnyView, label: String, actions: Set<AccessibilityAction>)] = [
      ("combine", AnyView(combined.onTapGesture {}), "a, b", [.press]),
      (
        "combine, no actions", AnyView(combined.accessibilityActions([]).onTapGesture {}), "a, b",
        []
      ),
      ("ignore", AnyView(ignored.onTapGesture {}), "Row", [.press]),
      ("ignore, no actions", AnyView(ignored.accessibilityActions([]).onTapGesture {}), "Row", []),
      (
        "tap inside the modifier",
        AnyView(row.onTapGesture {}.accessibilityElement(children: .combine)), "a, b", [.press]
      ),
    ]
    for (name, view, label, actions) in views {
      let graph = ViewGraph()
      let surface = graph.addSurface(view)
      _ = graph.render(surface: surface, in: canvas)
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(tree.children.map(\.info.label) == [label], "\(name)")
      #expect(tree.children.map(\.info.role) == [.button], "\(name)")
      #expect(tree.children.map(\.info.actions) == [actions], "\(name)")
      #expect(tree.children.map(\.children.count) == [0], "\(name)")
    }
  }

  @Test func `naming the press inside a tap of one click leaves the view a button`() throws {
    let views: [(name: String, view: AnyView)] = [
      (
        "color",
        AnyView(
          Color.red.frame(width: 50, height: 50).accessibilityLabel("Play")
            .accessibilityActions([.press]).onTapGesture {})
      ),
      (
        "text",
        AnyView(
          Text("x").accessibilityLabel("Play").accessibilityActions([.press]).onTapGesture {})
      ),
    ]
    for (name, view) in views {
      let graph = ViewGraph()
      let surface = graph.addSurface(view)
      _ = graph.render(surface: surface, in: canvas)
      let tree = try #require(graph.accessibilityTree(for: surface))
      #expect(tree.children.map(\.info.label) == ["Play"], "\(name)")
      #expect(tree.children.map(\.info.role) == [.button], "\(name)")
      #expect(tree.children.map(\.info.actions) == [[.press]], "\(name)")
    }
  }

  @Test func `a tap gesture around a view drawn outside its frame ends on it`() {
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        Color.red.frame(width: 40, height: 40).offset(x: 60, y: 0)
        Color.blue.frame(width: 40, height: 40)
      }
      .gesture(TapGesture().onEnded { _ in log.singles += 1 }))
    _ = graph.render(surface: surface, in: canvas)
    click(graph, surface, at: Point(x: 160, y: 80), time: 0)
    #expect(log.singles == 1)
    // Where nothing of the view is drawn, a release ends no tap.
    press(graph, surface, at: Point(x: 160, y: 80), time: 10)
    release(graph, surface, at: Point(x: 160, y: 120), time: 10.1)
    #expect(log.singles == 1)
  }
}
