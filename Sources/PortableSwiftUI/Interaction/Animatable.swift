/// A value an animation computes the values between two of: added, subtracted and scaled, as a vector is.
public protocol VectorArithmetic: AdditiveArithmetic {
  /// Multiplies each component by `rhs`.
  mutating func scale(by rhs: Double)

  /// The sum of the squares of the components.
  var magnitudeSquared: Double { get }
}

extension VectorArithmetic {
  /// The value `progress` of the way from this one to `target`; a spring's progress may be past 1.
  internal func interpolated(towards target: Self, by progress: Double) -> Self {
    var step = target - self
    step.scale(by: progress)
    return self + step
  }
}

extension Double: VectorArithmetic {
  public mutating func scale(by rhs: Double) { self *= rhs }
  public var magnitudeSquared: Double { self * self }
}

extension Float: VectorArithmetic {
  public mutating func scale(by rhs: Double) { self = Float(Double(self) * rhs) }
  public var magnitudeSquared: Double { Double(self) * Double(self) }
}

/// The animatable data of what has nothing to animate.
public struct EmptyAnimatableData: VectorArithmetic, Hashable, Sendable {
  public init() {}

  public static let zero = EmptyAnimatableData()

  public static func + (lhs: EmptyAnimatableData, rhs: EmptyAnimatableData) -> EmptyAnimatableData {
    zero
  }

  public static func - (lhs: EmptyAnimatableData, rhs: EmptyAnimatableData) -> EmptyAnimatableData {
    zero
  }

  public mutating func scale(by rhs: Double) {}
  public var magnitudeSquared: Double { 0 }
}

/// Two values animated as one; a pair of pairs animates more.
public struct AnimatablePair<First: VectorArithmetic, Second: VectorArithmetic>: VectorArithmetic {
  public var first: First
  public var second: Second

  public init(_ first: First, _ second: Second) {
    self.first = first
    self.second = second
  }

  public static var zero: AnimatablePair { AnimatablePair(.zero, .zero) }

  public static func + (lhs: AnimatablePair, rhs: AnimatablePair) -> AnimatablePair {
    AnimatablePair(lhs.first + rhs.first, lhs.second + rhs.second)
  }

  public static func - (lhs: AnimatablePair, rhs: AnimatablePair) -> AnimatablePair {
    AnimatablePair(lhs.first - rhs.first, lhs.second - rhs.second)
  }

  public mutating func scale(by rhs: Double) {
    first.scale(by: rhs)
    second.scale(by: rhs)
  }

  public var magnitudeSquared: Double { first.magnitudeSquared + second.magnitudeSquared }
}

extension AnimatablePair: Sendable where First: Sendable, Second: Sendable {}
extension AnimatablePair: Hashable where First: Hashable, Second: Hashable {}

/// A view or a view modifier that draws itself at any value between two of its `animatableData`.
///
/// Where an update under an animation changes the data, `body` is evaluated at each tick with the data on its way from
/// the value on screen to the new one, and with the new one itself once it is there.
@MainActor
public protocol Animatable {
  associatedtype AnimatableData: VectorArithmetic

  /// What the animation moves. Set on a copy of the view before its `body` is evaluated.
  var animatableData: AnimatableData { get set }
}

extension Animatable where AnimatableData == EmptyAnimatableData {
  public var animatableData: EmptyAnimatableData {
    get { EmptyAnimatableData() }
    set {}
  }
}

/// A view modifier whose `animatableData` an animation moves.
@MainActor
public protocol AnimatableModifier: ViewModifier, Animatable {}

/// The values the animation of a node's `animatableData` runs between, both the data itself where none has run.
private struct AnimatableSpan<Value: VectorArithmetic> {
  var start: Value
  var target: Value
}

extension ViewGraph {
  /// `value`, the view of `node` or the modifier in it, as it is to be drawn now: with its `animatableData` on the way
  /// to the one it has, where an animation moves it there, and as it is where none does or it is not `Animatable`.
  internal func animated<Value>(_ value: Value, on node: Node) -> Value {
    guard let animatable = value as? any Animatable else { return value }
    guard let shown = interpolated(animatable, on: node) as? Value else {
      fatalError(
        "PortableSwiftUI: a copy of \(Value.self) with other animatableData is no \(Value.self).")
    }
    return shown
  }

  private func interpolated<Value: Animatable>(_ value: Value, on node: Node) -> Value {
    typealias Span = AnimatableSpan<Value.AnimatableData>
    let target = value.animatableData
    guard let entry = surfaces[node.surfaceID],
      var span = lastValue(node.animatableSpan, as: Span.self)
    else {
      node.animatableSpan = Span(start: target, target: target)
      return value
    }
    let trackID = AnimationTrackID(
      "\(node.id.rawValue).\(AnimatedProperty.animatableData.rawValue)")
    if span.target != target {
      let progress = entry.modifierTicker.currentValue(for: trackID)
      let origin =
        progress.map { span.start.interpolated(towards: span.target, by: $0) } ?? span.target
      span = Span(start: origin, target: target)
      node.animatableSpan = span
      if let animation = Transaction.current.effectiveAnimation,
        origin.magnitudeSquared.isFinite, target.magnitudeSquared.isFinite
      {
        node.animatedValues[.animatableData] = AnimatedValue(target: 1, trackID: trackID)
        startModifierTrack(trackID, from: 0, to: 1, animation: animation, in: entry)
        // An animation over at once leaves no track to have the node updated for.
        entry.animatingNodes[trackID] =
          entry.modifierTicker.currentValue(for: trackID) == nil ? nil : node
      } else {
        entry.modifierTicker.cancel(id: trackID)
        entry.animatingNodes[trackID] = nil
      }
    }
    guard let progress = entry.modifierTicker.currentValue(for: trackID) else { return value }
    var shown = value
    shown.animatableData = span.start.interpolated(towards: span.target, by: progress)
    return shown
  }

  /// Has the body of each node whose `animatableData` is moving evaluated again in the next update, and once more where
  /// the track has ended, one that the ticker dropped for want of room included.
  internal func updateAnimatingNodes(in entry: SurfaceEntry) {
    for (trackID, node) in entry.animatingNodes {
      if entry.modifierTicker.currentValue(for: trackID) == nil {
        entry.animatingNodes[trackID] = nil
      }
      markMoved(node)
    }
  }

  /// As `updateAnimatingNodes(in:)`, for the nodes whose track has ended alone.
  internal func updateNodesDoneAnimating(in entry: SurfaceEntry) {
    for (trackID, node) in entry.animatingNodes
    where entry.modifierTicker.currentValue(for: trackID) == nil {
      entry.animatingNodes[trackID] = nil
      markMoved(node)
    }
  }

  /// Marks `node` dirty for the step its `animatableData` has made alone, where nothing else has.
  private func markMoved(_ node: Node) {
    let hasOnlyMoved = !node.needsRebuild || node.hasOnlyMoved
    markDirty(node)
    node.hasOnlyMoved = hasOnlyMoved
  }
}
