// Dates here are seconds of the graph's clock, the timestamps `ViewGraph.tickAnimations(surface:at:)` is given: the host
// counts them from when it opened the window, not from a wall clock.

// MARK: - Schedules

/// How often a `TimelineView` wants to be updated. A `TimelineView` here always asks in `.normal`.
public enum TimelineScheduleMode: Hashable, Sendable {
  case normal
  case lowFrequency
}

/// The dates at which a `TimelineView` rebuilds, one at a time.
public protocol TimelineSchedule {
  /// The first date after `date`, or `nil` where there is none to come.
  func nextDate(after date: Double, mode: TimelineScheduleMode) -> Double?
}

/// Each `interval` seconds from `startDate`.
public struct PeriodicTimelineSchedule: TimelineSchedule, Hashable, Sendable {
  public let startDate: Double
  public let interval: Double

  public init(from startDate: Double, by interval: Double) {
    guard startDate.isFinite, interval.isFinite, interval > 0 else {
      fatalError(
        "PortableSwiftUI: PeriodicTimelineSchedule(from: \(startDate), by: \(interval)): wanted a finite start and a finite interval above 0."
      )
    }
    self.startDate = startDate
    self.interval = interval
  }

  public func nextDate(after date: Double, mode: TimelineScheduleMode) -> Double? {
    if date < startDate { return startDate }
    let next = startDate + (((date - startDate) / interval).rounded(.down) + 1) * interval
    // Rounding may give `date` itself back.
    return next > date ? next : max(next + interval, date.nextUp)
  }
}

/// Every tick of the clock, or `minimumInterval` seconds apart; none while `paused`.
public struct AnimationTimelineSchedule: TimelineSchedule, Hashable, Sendable {
  public let minimumInterval: Double?
  public let paused: Bool

  public init(minimumInterval: Double? = nil, paused: Bool = false) {
    if let minimumInterval, !(minimumInterval.isFinite && minimumInterval >= 0) {
      fatalError(
        "PortableSwiftUI: AnimationTimelineSchedule(minimumInterval: \(minimumInterval)): wanted nil or a finite interval of 0 or more."
      )
    }
    self.minimumInterval = minimumInterval
    self.paused = paused
  }

  public func nextDate(after date: Double, mode: TimelineScheduleMode) -> Double? {
    paused ? nil : max(date + (minimumInterval ?? 0), date.nextUp)
  }
}

/// Each whole minute of the graph's clock.
public struct EveryMinuteTimelineSchedule: TimelineSchedule, Hashable, Sendable {
  public init() {}

  public func nextDate(after date: Double, mode: TimelineScheduleMode) -> Double? {
    ((date / 60).rounded(.down) + 1) * 60
  }
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
  public static func periodic(from startDate: Double, by interval: Double) -> Self {
    PeriodicTimelineSchedule(from: startDate, by: interval)
  }
}

extension TimelineSchedule where Self == AnimationTimelineSchedule {
  public static var animation: Self { AnimationTimelineSchedule() }

  public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> Self {
    AnimationTimelineSchedule(minimumInterval: minimumInterval, paused: paused)
  }
}

extension TimelineSchedule where Self == EveryMinuteTimelineSchedule {
  public static var everyMinute: Self { EveryMinuteTimelineSchedule() }
}

// MARK: - TimelineView

/// What the content of a `TimelineView` is built from.
public struct TimelineViewDefaultContext: Hashable, Sendable {
  /// How finely the dates of the schedule are apart.
  public enum Cadence: Hashable, Sendable {
    case live
    case seconds
    case minutes
  }

  /// The time of the tick that reached the schedule's date. Until the first, the time of the graph's last tick before the
  /// view was mounted, which is behind where the host has been at rest, and 0 before any tick.
  public var date: Double
  public var cadence: Cadence
}

/// A view that rebuilds its content at the dates of `schedule`, as the clock of the graph reaches them. A tick past
/// several of them rebuilds once. The host ticks at its frame rate while a date is to come.
@MainActor
public struct TimelineView<Schedule: TimelineSchedule, Content: View>: View {
  public typealias Context = TimelineViewDefaultContext

  public var schedule: Schedule
  public var content: (Context) -> Content

  public init(_ schedule: Schedule, @ViewBuilder content: @escaping (Context) -> Content) {
    self.schedule = schedule
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TimelineView is reconciled directly by ViewGraph.")
  }

  private var cadence: Context.Cadence {
    if schedule is EveryMinuteTimelineSchedule { return .minutes }
    guard let periodic = schedule as? PeriodicTimelineSchedule else { return .live }
    if periodic.interval >= 60 { return .minutes }
    return periodic.interval >= 1 ? .seconds : .live
  }
}

/// Where the clock of a `TimelineView` stands.
internal struct TimelineState {
  /// The date its content is built with.
  var date: Double
  /// The date to come, and `nil` where the schedule has none.
  var next: Double?
  var nextDate: @MainActor (Double) -> Double?
}

extension TimelineView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    guard let entry = graph.surfaces[node.surfaceID] else {
      fatalError(
        "PortableSwiftUI: TimelineView reconciled on surface \(node.surfaceID), which the graph does not hold."
      )
    }
    let schedule = schedule
    let date = node.timeline?.date ?? entry.clockNow
    let wasTicking = graph.hasActiveAnimations(for: node.surfaceID)
    node.timeline = TimelineState(
      date: date,
      next: schedule.nextDate(after: date, mode: .normal),
      nextDate: { schedule.nextDate(after: $0, mode: .normal) })
    entry.timelineNodes[node.id] = node
    // A host at rest starts its ticks when it is woken.
    if !wasTicking, node.timeline?.next != nil { graph.wakeHost() }

    let context = Context(date: date, cadence: cadence)
    let build = content
    let built = graph.evaluateObserved(for: node) { build(context) }
    graph.reconcileOnlyChild(built, of: node, environment: environment)
  }
}

extension ViewGraph {
  /// Marks dirty each `TimelineView` of `entry` whose date has come by `timestamp`; returns whether one had.
  internal func advanceTimelines(in entry: SurfaceEntry, to timestamp: Double) -> Bool {
    var fired = false
    for node in entry.timelineNodes.values.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
      guard !node.isFrozen, var state = node.timeline, let next = state.next, timestamp >= next
      else { continue }
      state.date = timestamp
      state.next = state.nextDate(timestamp)
      node.timeline = state
      markDirty(node)
      fired = true
    }
    return fired
  }

  internal func hasScheduledTimeline(in entry: SurfaceEntry) -> Bool {
    entry.timelineNodes.values.contains { !$0.isFrozen && $0.timeline?.next != nil }
  }
}
