/// How an animated value moves from where it is to its target: a timing curve or a spring, held back by `delay(_:)` and
/// run faster or slower by `speed(_:)`, which nest in the order they are applied.
public struct Animation: Hashable, Sendable {
  private indirect enum Curve: Hashable, Sendable {
    case linear(duration: Double)
    case easeIn(duration: Double)
    case easeOut(duration: Double)
    case easeInOut(duration: Double)
    case spring(duration: Double, bounce: Double)
    case delayed(Animation, by: Double)
    case sped(Animation, by: Double)
    /// `animation` played once more at the end of each leg, `count` legs in all where that is not `nil`, each leg after
    /// the first backward where `autoreverses`.
    case repeated(Animation, count: Int?, autoreverses: Bool)
  }

  private let curve: Curve

  /// The animation `withAnimation(_:_:)` runs where the caller names none.
  public static let `default` = spring(duration: 0.35, bounce: 0)
  public static let linear = linear(duration: 0.35)
  public static let easeIn = easeIn(duration: 0.35)
  public static let easeOut = easeOut(duration: 0.35)
  public static let easeInOut = easeInOut(duration: 0.35)

  public static func linear(duration: Double) -> Animation {
    Animation(curve: .linear(duration: duration))
  }

  public static func easeIn(duration: Double) -> Animation {
    Animation(curve: .easeIn(duration: duration))
  }

  public static func easeOut(duration: Double) -> Animation {
    Animation(curve: .easeOut(duration: duration))
  }

  public static func easeInOut(duration: Double) -> Animation {
    Animation(curve: .easeInOut(duration: duration))
  }

  /// Perceptual spring parameterized by `duration` in seconds and `bounce` in `-0.99...0.99`
  /// (`0` is critically damped, positive bounces/overshoots, negative is overdamped).
  public static func spring(duration: Double = 0.5, bounce: Double = 0.0) -> Animation {
    Animation(curve: .spring(duration: duration, bounce: bounce))
  }

  /// A spring that does not bounce, with `extraBounce` added to its bounce of 0.
  public static func smooth(duration: Double = 0.5, extraBounce: Double = 0.0) -> Animation {
    spring(duration: duration, bounce: extraBounce)
  }

  /// A spring with a small bounce, `extraBounce` added to it.
  public static func snappy(duration: Double = 0.5, extraBounce: Double = 0.0) -> Animation {
    spring(duration: duration, bounce: 0.15 + extraBounce)
  }

  /// A spring with a visible bounce, `extraBounce` added to it.
  public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0.0) -> Animation {
    spring(duration: duration, bounce: 0.3 + extraBounce)
  }

  /// This animation started `delay` seconds later, the value staying where it is until then. A negative delay starts it
  /// that far in, and one that is not finite settles at once, as a wait that never ends would keep the window drawing.
  public func delay(_ delay: Double) -> Animation {
    Animation(curve: .delayed(self, by: delay))
  }

  /// This animation run `speed` times as fast. A speed that is not finite and positive settles at once, as an animation
  /// that never advances would keep the window drawing.
  public func speed(_ speed: Double) -> Animation {
    Animation(curve: .sped(self, by: speed))
  }

  /// This animation played `repeatCount` times, the value going to its target and back in each where `autoreverses`,
  /// and to its target again from where it started in each where not. A count of 0 or less is over at once, at the
  /// target. Where `autoreverses`, the last leg ends where the value started, and the target is shown the moment the
  /// repeat is over.
  public func repeatCount(_ repeatCount: Int, autoreverses: Bool = true) -> Animation {
    Animation(curve: .repeated(self, count: repeatCount, autoreverses: autoreverses))
  }

  /// This animation played again at the end of each leg for as long as it runs, the value going to its target and back
  /// where `autoreverses`, and to its target again from where it started where not. It runs until it is cancelled or
  /// the view it moves is taken away.
  public func repeatForever(autoreverses: Bool = true) -> Animation {
    Animation(curve: .repeated(self, count: nil, autoreverses: autoreverses))
  }

  /// The time one leg of this animation takes, from where the value is to its target: the `duration` of a timing
  /// curve and of a spring, with a delay before it and a speed applied. An animation that settles at once takes no
  /// time, and one that never advances is not finite. A repeat takes the time of all its legs, and is not finite where
  /// it never ends.
  var duration: Double {
    switch curve {
    case .linear(let duration), .easeIn(let duration), .easeOut(let duration),
      .easeInOut(let duration), .spring(let duration, _):
      return duration
    case .delayed(let animation, let delay):
      guard delay.isFinite else { return delay }
      return max(0, delay) + animation.duration
    case .sped(let animation, let speed):
      guard speed.isFinite, speed > 0 else { return 0 }
      return animation.duration / speed
    case .repeated(let animation, let count, let autoreverses):
      guard let count else { return .infinity }
      return Double(max(0, count)) * (autoreverses ? 2 : 1) * animation.duration
    }
  }

  /// Evaluates normalized progress (`0` at start, `1` at target; springs may overshoot) and whether the animation has
  /// settled at `elapsed` seconds since start.
  public func evaluate(elapsed: Double) -> AnimationEvaluation {
    switch curve {
    case .linear(let duration):
      return evaluateTimed(elapsed: elapsed, duration: duration) { $0 }
    case .easeIn(let duration):
      return evaluateTimed(elapsed: elapsed, duration: duration) {
        cubicBezierY(t: $0, x1: 0.42, y1: 0.0, x2: 1.0, y2: 1.0)
      }
    case .easeOut(let duration):
      return evaluateTimed(elapsed: elapsed, duration: duration) {
        cubicBezierY(t: $0, x1: 0.0, y1: 0.0, x2: 0.58, y2: 1.0)
      }
    case .easeInOut(let duration):
      return evaluateTimed(elapsed: elapsed, duration: duration) {
        cubicBezierY(t: $0, x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0)
      }
    case .spring(let duration, let bounce):
      return evaluateSpring(elapsed: elapsed, duration: duration, bounce: bounce)
    case .delayed(let animation, let delay):
      guard delay.isFinite else {
        return AnimationEvaluation(progress: 1, isFinished: true)
      }
      // An inner animation that settles at once still waits for its delay.
      guard elapsed >= delay else {
        return AnimationEvaluation(progress: 0, isFinished: false)
      }
      return animation.evaluate(elapsed: elapsed - delay)
    case .sped(let animation, let speed):
      guard speed.isFinite, speed > 0 else {
        return AnimationEvaluation(progress: 1, isFinished: true)
      }
      return animation.evaluate(elapsed: elapsed * speed)
    case .repeated(let animation, let count, let autoreverses):
      return evaluateRepeated(animation, count: count, autoreverses: autoreverses, elapsed: elapsed)
    }
  }

  /// The animation `animation` in the leg of its repeat that `elapsed` is in. A backward leg plays it from where the
  /// leg before ended, the time run backward, so that no curve steps at the turn, a spring that has not settled
  /// included.
  private func evaluateRepeated(
    _ animation: Animation, count: Int?, autoreverses: Bool, elapsed: Double
  ) -> AnimationEvaluation {
    let leg = animation.duration
    // A repeat of no leg, a count of 0 or less, is over at once.
    if let count, count <= 0 {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }
    guard leg.isFinite, leg > 0 else {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }
    if elapsed <= 0 {
      return AnimationEvaluation(progress: 0, isFinished: false)
    }
    if let count {
      let total = Double(count) * (autoreverses ? 2 : 1) * leg
      if elapsed + max(leg, 1.0) * 1e-9 >= total {
        return AnimationEvaluation(progress: 1, isFinished: true)
      }
    }
    // How far into its leg it is, and whether that leg runs backward: the legs alternate, the first forward.
    let inLeg = elapsed.truncatingRemainder(dividingBy: leg)
    let legIndex = ((elapsed - inLeg) / leg).rounded()
    let backward = autoreverses && legIndex.truncatingRemainder(dividingBy: 2) == 1
    let progress = animation.evaluate(elapsed: backward ? leg - inLeg : inLeg).progress
    return AnimationEvaluation(progress: progress, isFinished: false)
  }

  private func evaluateTimed(
    elapsed: Double,
    duration: Double,
    curve: (Double) -> Double
  ) -> AnimationEvaluation {
    guard duration > 0 && duration.isFinite else {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }
    if elapsed <= 0 {
      return AnimationEvaluation(progress: 0, isFinished: false)
    }
    let finishEpsilon = max(duration, 1.0) * 1e-9
    if elapsed + finishEpsilon >= duration {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }
    return AnimationEvaluation(progress: curve(elapsed / duration), isFinished: false)
  }

  private func evaluateSpring(
    elapsed: Double,
    duration: Double,
    bounce: Double
  ) -> AnimationEvaluation {
    guard duration > 0 && duration.isFinite else {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }
    if elapsed <= 0 {
      return AnimationEvaluation(progress: 0, isFinished: false)
    }
    let clampedBounce = min(0.99, max(-0.99, bounce.isFinite ? bounce : 0))
    let omega0 = (2.0 * Double.pi) / duration
    let zeta = clampedBounce >= 0 ? (1.0 - clampedBounce) : (1.0 / (1.0 + clampedBounce))

    let maxSettlingTime = max(duration * 20.0, 10.0)
    if elapsed >= maxSettlingTime {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }

    let displacement: Double
    let velocity: Double
    let epsilon = 1e-6

    if abs(zeta - 1.0) < epsilon {
      // Critically damped.
      let decay = pureExp(-omega0 * elapsed)
      displacement = -(1.0 + omega0 * elapsed) * decay
      velocity = omega0 * omega0 * elapsed * decay
    } else if zeta < 1.0 {
      // Underdamped (bouncy).
      let omegaD = omega0 * (1.0 - zeta * zeta).squareRoot()
      let decay = pureExp(-zeta * omega0 * elapsed)
      let (sinVal, cosVal) = pureSinCos(omegaD * elapsed)
      displacement = -decay * (cosVal + (zeta * omega0 / omegaD) * sinVal)
      velocity = decay * (omega0 * omega0 / omegaD) * sinVal
    } else {
      // Overdamped.
      let root = omega0 * (zeta * zeta - 1.0).squareRoot()
      let r1 = -zeta * omega0 + root
      let r2 = -zeta * omega0 - root
      let diff = r1 - r2
      let c1 = r2 / diff
      let c2 = -r1 / diff
      let e1 = pureExp(r1 * elapsed)
      let e2 = pureExp(r2 * elapsed)
      displacement = c1 * e1 + c2 * e2
      velocity = c1 * r1 * e1 + c2 * r2 * e2
    }

    if abs(displacement) < 1e-4 && abs(velocity) < 1e-3 {
      return AnimationEvaluation(progress: 1, isFinished: true)
    }
    return AnimationEvaluation(progress: 1.0 + displacement, isFinished: false)
  }
}

/// Result of sampling an `Animation` at an elapsed duration.
public struct AnimationEvaluation: Hashable, Sendable {
  public var progress: Double
  public var isFinished: Bool

  public init(progress: Double, isFinished: Bool) {
    self.progress = progress
    self.isFinished = isFinished
  }
}

/// Identifier for one animated scalar track inside an `AnimationTicker`.
public struct AnimationTrackID: Hashable, Sendable, CustomStringConvertible {
  public let rawValue: String

  public init(_ rawValue: String) {
    self.rawValue = rawValue
  }

  public var description: String { rawValue }
}

/// Deterministic scheduler of active property animations.
///
/// Never reads wall-clock time: callers advance it via explicit `timestamp` values (seconds). When no tracks remain
/// active, `isAnimating` becomes `false` so idle windows draw zero frames. Memory is bounded by `maxActiveTracks`:
/// starting a new track at capacity evicts the oldest active track.
public struct AnimationTicker: Hashable, Sendable {
  /// Maximum number of concurrent active tracks retained in memory.
  public let maxActiveTracks: Int

  private var tracks: [Track]

  public init(maxActiveTracks: Int = 256) {
    self.maxActiveTracks = max(1, maxActiveTracks)
    self.tracks = []
  }

  /// Whether at least one animation is currently active and requires frame ticks.
  public var isAnimating: Bool { !tracks.isEmpty }

  /// Number of currently active animation tracks.
  public var activeCount: Int { tracks.count }

  /// Starts or replaces an animation track from `from` to `to` starting at `timestamp`, or at the next tick where that
  /// is `nil`.
  ///
  /// If `from == to` or the animation settles immediately at `elapsed == 0`, any existing track for `id` is removed
  /// and no active animation is scheduled.
  public mutating func start(
    id: AnimationTrackID,
    from: Double,
    to: Double,
    animation: Animation,
    at timestamp: Double?
  ) {
    removeTrack(id)
    if from == to || animation.evaluate(elapsed: 0).isFinished {
      return
    }
    if tracks.count >= maxActiveTracks {
      tracks.removeFirst()
    }
    tracks.append(
      Track(
        id: id,
        from: from,
        to: to,
        animation: animation,
        startTime: timestamp,
        currentValue: from))
  }

  /// Retargets `id` smoothly from its current value at `timestamp` (or `defaultFrom` if not active) toward `to`.
  public mutating func retarget(
    id: AnimationTrackID,
    to: Double,
    defaultFrom: Double = 0,
    animation: Animation,
    at timestamp: Double
  ) {
    let origin = value(for: id, at: timestamp) ?? defaultFrom
    start(id: id, from: origin, to: to, animation: animation, at: timestamp)
  }

  /// Cancels an active track if present.
  public mutating func cancel(id: AnimationTrackID) {
    removeTrack(id)
  }

  /// Whether a track `id` is active from `from` to `to` with `animation`: the track `start(id:from:to:animation:at:)`
  /// takes away and starts over.
  func isRunning(
    _ id: AnimationTrackID, from: Double, to: Double, animation: Animation
  ) -> Bool {
    guard let track = tracks.first(where: { $0.id == id }) else { return false }
    return track.from == from && track.to == to && track.animation == animation
  }

  /// Cancels all active tracks so `isAnimating` becomes `false`.
  public mutating func cancelAll() {
    tracks.removeAll()
  }

  /// Returns the current interpolated value of an active track at `timestamp`, or `nil` if `id` is not active.
  public func value(for id: AnimationTrackID, at timestamp: Double) -> Double? {
    guard let track = tracks.first(where: { $0.id == id }) else { return nil }
    let elapsed = max(0, timestamp - (track.startTime ?? timestamp))
    let eval = track.animation.evaluate(elapsed: elapsed)
    return eval.isFinished ? track.to : track.from + (track.to - track.from) * eval.progress
  }

  /// The value an active track had at the last tick, the one it starts from before its first, or `nil` if `id` is not
  /// active.
  func currentValue(for id: AnimationTrackID) -> Double? {
    tracks.first { $0.id == id }?.currentValue
  }

  /// Advances all active tracks to `timestamp`, returns their updated scalar values, and removes finished tracks.
  ///
  /// When all tracks finish on this tick, their final target values are returned in the dictionary and `isAnimating`
  /// transitions to `false` immediately so subsequent ticks do no work.
  @discardableResult
  public mutating func tick(at timestamp: Double) -> [AnimationTrackID: Double] {
    guard !tracks.isEmpty else { return [:] }
    var updates: [AnimationTrackID: Double] = [:]
    updates.reserveCapacity(tracks.count)

    var remaining: [Track] = []
    remaining.reserveCapacity(tracks.count)

    for var track in tracks {
      let startTime = track.startTime ?? timestamp
      track.startTime = startTime
      let elapsed = max(0, timestamp - startTime)
      let eval = track.animation.evaluate(elapsed: elapsed)
      if eval.isFinished {
        updates[track.id] = track.to
      } else {
        let value = track.from + (track.to - track.from) * eval.progress
        track.currentValue = value
        updates[track.id] = value
        remaining.append(track)
      }
    }

    tracks = remaining
    return updates
  }

  private mutating func removeTrack(_ id: AnimationTrackID) {
    if let index = tracks.firstIndex(where: { $0.id == id }) {
      tracks.remove(at: index)
    }
  }
}

private struct Track: Hashable, Sendable {
  let id: AnimationTrackID
  let from: Double
  let to: Double
  let animation: Animation
  /// `nil` until the first tick, for a track to start at that.
  var startTime: Double?
  var currentValue: Double
}

// MARK: - Pure Swift stdlib math helpers (zero C/Foundation imports)

private func cubicBezierY(t: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
  // Solve B_x(u) = t for u in [0, 1] using Newton-Raphson with bisection fallback.
  var low = 0.0
  var high = 1.0
  var u = t
  for _ in 0..<12 {
    let x = cubicBezierSample(u: u, p1: x1, p2: x2)
    let err = x - t
    if abs(err) < 1e-12 { break }
    if err < 0 {
      low = u
    } else {
      high = u
    }
    let dx = cubicBezierDerivative(u: u, p1: x1, p2: x2)
    if abs(dx) > 1e-9 {
      let candidate = u - err / dx
      if candidate > low && candidate < high {
        u = candidate
        continue
      }
    }
    u = 0.5 * (low + high)
  }
  return cubicBezierSample(u: u, p1: y1, p2: y2)
}

private func cubicBezierSample(u: Double, p1: Double, p2: Double) -> Double {
  let inv = 1.0 - u
  return 3.0 * inv * inv * u * p1 + 3.0 * inv * u * u * p2 + u * u * u
}

private func cubicBezierDerivative(u: Double, p1: Double, p2: Double) -> Double {
  let inv = 1.0 - u
  return 3.0 * inv * inv * p1 + 6.0 * inv * u * (p2 - p1) + 3.0 * u * u * (1.0 - p2)
}

private func pureExp(_ x: Double) -> Double {
  if x <= -700.0 { return 0.0 }
  if x >= 700.0 { return Double.infinity }
  let ln2 = 0.693147180559945309417232121458176568
  let k = Int((x / ln2).rounded())
  let r = x - Double(k) * ln2
  // Taylor series for exp(r) on |r| <= ln(2)/2 (~0.347), 15 terms reach Double precision.
  var sum = 1.0
  var term = 1.0
  for n in 1...15 {
    term *= r / Double(n)
    sum += term
  }
  return sum * Double(sign: .plus, exponent: k, significand: 1.0)
}

private func pureSinCos(_ x: Double) -> (sin: Double, cos: Double) {
  let twoPi = Double.pi * 2.0
  let reduced = x.truncatingRemainder(dividingBy: twoPi)
  let halfPi = Double.pi * 0.5
  let k = Int((reduced / halfPi).rounded())
  let r = reduced - Double(k) * halfPi
  let r2 = r * r

  // sin(r) = r - r^3/3! + ... - r^15/15! on |r| <= pi/4.
  var sinSum = r
  var sinTerm = r
  for n in 1...7 {
    sinTerm *= -r2 / Double((2 * n) * (2 * n + 1))
    sinSum += sinTerm
  }

  // cos(r) = 1 - r^2/2! + ... + r^14/14! on |r| <= pi/4.
  var cosSum = 1.0
  var cosTerm = 1.0
  for n in 1...7 {
    cosTerm *= -r2 / Double((2 * n - 1) * (2 * n))
    cosSum += cosTerm
  }

  switch ((k % 4) + 4) % 4 {
  case 0: return (sinSum, cosSum)
  case 1: return (cosSum, -sinSum)
  case 2: return (-sinSum, -cosSum)
  default: return (-cosSum, sinSum)
  }
}
