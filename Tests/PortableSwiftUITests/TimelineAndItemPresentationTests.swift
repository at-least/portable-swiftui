import Observation
import PortableSwiftUI
import Testing

/// What the views of a test showed and were told.
@MainActor
private final class Log {
  var dates: [Double] = []
  var drawn: [String] = []
  var dismissals = 0
  var dismiss: DismissAction?

  func keep(_ dismiss: DismissAction) {
    self.dismiss = dismiss
  }
}

private struct Entry: Identifiable {
  let id: Int
  var name: String
}

@Observable
@MainActor
private final class Model {
  var paused = false
  var shown = true
  var item: Entry?
}

/// A block that records its name when it draws.
@MainActor
private struct Box: CustomPrimitiveView {
  let name: String
  let log: Log

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 20, height: 20)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    log.drawn.append(name)
    return [.fillRect(frame, .blue)]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "box", value: "", bounds: frame, actions: [])
  }
}

private let surfaceSize = Size(width: 200, height: 200)

@MainActor
private struct TimelineScene<Schedule: TimelineSchedule>: View {
  let model: Model
  let log: Log
  let schedule: @MainActor (_ paused: Bool) -> Schedule

  var body: some View {
    if model.shown {
      TimelineView(schedule(model.paused)) { context in
        let _ = log.dates.append(context.date)
        Box(name: "clock", log: log)
      }
    }
  }
}

@MainActor
private func timeline<Schedule: TimelineSchedule>(
  _ model: Model, _ log: Log, _ schedule: @escaping @MainActor (_ paused: Bool) -> Schedule
) -> (graph: ViewGraph, surface: SurfaceID) {
  let graph = ViewGraph()
  let surface = graph.addSurface(TimelineScene(model: model, log: log, schedule: schedule))
  _ = graph.render(surface: surface, in: surfaceSize)
  return (graph, surface)
}

@Suite
@MainActor
struct TimelineViewTests {
  @Test
  func `a periodic timeline rebuilds when the clock reaches each date, once for several passed`() {
    let log = Log()
    let (graph, surface) = timeline(Model(), log) { _ in .periodic(from: 0, by: 1) }
    #expect(log.dates == [0])
    #expect(graph.hasActiveAnimations(for: surface))

    #expect(!graph.tickAnimations(surface: surface, at: 0.5))
    #expect(graph.tickAnimations(surface: surface, at: 1))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.dates == [0, 1])

    #expect(graph.tickAnimations(surface: surface, at: 3.5))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.dates == [0, 1, 3.5])
    #expect(!graph.tickAnimations(surface: surface, at: 3.9))
    #expect(graph.tickAnimations(surface: surface, at: 4))
  }

  @Test func `an animation timeline keeps its minimum interval`() {
    let log = Log()
    let (graph, surface) = timeline(Model(), log) { _ in .animation(minimumInterval: 0.5) }
    #expect(!graph.tickAnimations(surface: surface, at: 0.25))
    #expect(graph.tickAnimations(surface: surface, at: 0.5))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.tickAnimations(surface: surface, at: 0.75))
    #expect(graph.tickAnimations(surface: surface, at: 1))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.dates == [0, 0.5, 1])
  }

  @Test func `a paused animation timeline asks for no tick until it is resumed`() {
    let model = Model()
    model.paused = true
    let log = Log()
    let (graph, surface) = timeline(model, log) { .animation(paused: $0) }
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 10))

    model.paused = false
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(graph.tickAnimations(surface: surface, at: 11))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.dates.last == 11)

    model.paused = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.hasActiveAnimations(for: surface))
  }

  @Test
  func
    `a timeline that left the tree asks for no tick, and one mounted later starts at the clock's date`()
  {
    let model = Model()
    let log = Log()
    let (graph, surface) = timeline(model, log) { _ in .animation }
    model.shown = false
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 5))

    model.shown = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.dates == [0, 5])
  }

  @Test func `everyMinute rebuilds at each whole minute`() {
    let log = Log()
    let (graph, surface) = timeline(Model(), log) { _ in .everyMinute }
    #expect(!graph.tickAnimations(surface: surface, at: 59))
    #expect(graph.tickAnimations(surface: surface, at: 61))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.tickAnimations(surface: surface, at: 119))
    #expect(graph.tickAnimations(surface: surface, at: 120))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(log.dates == [0, 61, 120])
  }

  @Test func `the context says how far apart the dates are`() {
    var cadences: [String] = []
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        TimelineView(.periodic(from: 0, by: 0.5)) { context in
          let _ = cadences.append("\(context.cadence)")
          EmptyView()
        }
        TimelineView(.periodic(from: 0, by: 1)) { context in
          let _ = cadences.append("\(context.cadence)")
          EmptyView()
        }
        TimelineView(.everyMinute) { context in
          let _ = cadences.append("\(context.cadence)")
          EmptyView()
        }
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(cadences == ["live", "seconds", "minutes"])
  }

  @Test func `a schedule gives the first date after the one it is asked about`() {
    let periodic = PeriodicTimelineSchedule(from: 10, by: 4)
    #expect(periodic.nextDate(after: 0, mode: .normal) == 10)
    #expect(periodic.nextDate(after: 10, mode: .normal) == 14)
    #expect(periodic.nextDate(after: 21, mode: .lowFrequency) == 22)
    #expect(EveryMinuteTimelineSchedule().nextDate(after: 60, mode: .normal) == 120)
    #expect(AnimationTimelineSchedule(paused: true).nextDate(after: 1, mode: .normal) == nil)
  }

  @Test func `a negative minimum interval traps`() async {
    await #expect(processExitsWith: .failure) {
      _ = AnimationTimelineSchedule(minimumInterval: -1)
    }
  }

  @Test func `a periodic interval of zero traps`() async {
    await #expect(processExitsWith: .failure) {
      _ = PeriodicTimelineSchedule(from: 0, by: 0)
    }
  }
}

/// The content of a presented entry: it keeps the name it was first built with.
@MainActor
private struct EntryContent: View {
  @Environment(\.dismiss) private var dismiss
  @State private var first = ""
  let entry: Entry
  let log: Log

  init(entry: Entry, log: Log) {
    _first = State(initialValue: entry.name)
    self.entry = entry
    self.log = log
  }

  var body: some View {
    let _ = log.keep(dismiss)
    Box(name: "\(first)/\(entry.name)", log: log)
  }
}

@MainActor
private struct SheetScene: View {
  @Bindable var model: Model
  let log: Log

  var body: some View {
    Box(name: "base", log: log)
      .sheet(
        item: $model.item, onDismiss: { log.dismissals += 1 },
        content: { entry in EntryContent(entry: entry, log: log) })
  }
}

@MainActor
private struct PopoverScene: View {
  @Bindable var model: Model
  let log: Log

  var body: some View {
    Box(name: "base", log: log)
      .popover(item: $model.item) { entry in
        EntryContent(entry: entry, log: log)
      }
  }
}

@MainActor
private func show(_ graph: ViewGraph, _ surface: SurfaceID, _ log: Log) -> [String] {
  log.drawn = []
  _ = graph.render(surface: surface, in: surfaceSize)
  return log.drawn
}

@Suite
@MainActor
struct ItemPresentationTests {
  @Test
  func `a sheet of an item shows its content, and another item starts anew without onDismiss`() {
    let model = Model()
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(SheetScene(model: model, log: log))
    #expect(show(graph, surface, log) == ["base"])

    model.item = Entry(id: 1, name: "a")
    #expect(show(graph, surface, log) == ["base", "a/a"])

    model.item = Entry(id: 1, name: "renamed")
    #expect(show(graph, surface, log) == ["base", "a/renamed"])

    model.item = Entry(id: 2, name: "b")
    #expect(show(graph, surface, log) == ["base", "b/b"])
    #expect(log.dismissals == 0)

    model.item = nil
    #expect(show(graph, surface, log) == ["base"])
    #expect(log.dismissals == 1)
  }

  @Test
  func
    `dismiss and Escape set the item of a sheet to nil and run onDismiss, a click on the scrim does not`()
    throws
  {
    let model = Model()
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(SheetScene(model: model, log: log))

    model.item = Entry(id: 1, name: "a")
    _ = show(graph, surface, log)
    #expect(!graph.sendPointerClick(surface: surface, at: Point(x: 1, y: 1)))
    #expect(model.item != nil)

    let dismiss = try #require(log.dismiss)
    dismiss()
    #expect(model.item == nil)
    #expect(show(graph, surface, log) == ["base"])
    #expect(log.dismissals == 1)

    model.item = Entry(id: 2, name: "b")
    _ = show(graph, surface, log)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(model.item == nil)
    #expect(show(graph, surface, log) == ["base"])
    #expect(log.dismissals == 2)
  }

  @Test func `a popover of an item is dismissed by dismiss, Escape and a click outside`() throws {
    let model = Model()
    let log = Log()
    let graph = ViewGraph()
    let surface = graph.addSurface(PopoverScene(model: model, log: log))

    model.item = Entry(id: 1, name: "a")
    #expect(show(graph, surface, log) == ["base", "a/a"])
    model.item = Entry(id: 2, name: "b")
    #expect(show(graph, surface, log) == ["base", "b/b"])

    let dismiss = try #require(log.dismiss)
    dismiss()
    #expect(model.item == nil)
    #expect(show(graph, surface, log) == ["base"])

    model.item = Entry(id: 3, name: "c")
    _ = show(graph, surface, log)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(model.item == nil)
    _ = show(graph, surface, log)

    model.item = Entry(id: 4, name: "d")
    _ = show(graph, surface, log)
    #expect(!graph.sendPointerClick(surface: surface, at: Point(x: 1, y: 1)))
    #expect(model.item == nil)
    #expect(show(graph, surface, log) == ["base"])
  }
}
