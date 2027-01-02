/// Sine, cosine, tangent and arc tangent, of an angle in degrees except where radians are named, in Swift alone:
/// PortableSwiftUI imports no C mathematics. Each is exact to a unit in the last place of what the libm functions
/// give for the angles a symbol uses, and exact for the quarter turns.
enum Trigonometry {
  /// The tangent of 22.5 degrees, past which the arc tangent series is given a smaller argument.
  private static let tangentOfEighthTurn = 0.41421356237309503
  /// The tangent of 67.5 degrees, past which the arc tangent is taken from that of the reciprocal.
  private static let tangentOfThreeQuarterTurns = 2.414213562373095

  /// Reduces `angle` in radians to `radians` in `[-pi / 4, pi / 4]` and the quarter turns `quarters` beyond it.
  private static func reduce(_ angle: Double) -> (radians: Double, quarters: Int) {
    let radians = angle.truncatingRemainder(dividingBy: 2 * Double.pi)
    let quarters = Int((radians * 2 / Double.pi).rounded(.toNearestOrAwayFromZero))
    return (radians - Double(quarters) * Double.pi / 2, ((quarters % 4) + 4) % 4)
  }

  /// The sine and cosine of `radians` in `[-pi / 4, pi / 4]`, by their series through the seventeenth power, each
  /// evaluated from its highest term down.
  private static func series(of radians: Double) -> (sine: Double, cosine: Double) {
    let square = radians * radians
    var sineSeries = 1 / Double(factorial(17))
    var cosineSeries = 1 / Double(factorial(16))
    for order in stride(from: 8, through: 1, by: -1) {
      sineSeries = 1 / Double(factorial(2 * order - 1)) - square * sineSeries
      cosineSeries = 1 / Double(factorial(2 * order - 2)) - square * cosineSeries
    }
    return (radians * sineSeries, cosineSeries)
  }

  static func sine(_ degrees: Double) -> Double {
    let (sine, _) = sineCosine(degrees)
    return sine + 0
  }

  static func cosine(_ degrees: Double) -> Double {
    let (_, cosine) = sineCosine(degrees)
    return cosine + 0
  }

  /// The tangent of `degrees`, which lies strictly between -90 and 90.
  static func tangent(_ degrees: Double) -> Double {
    let (sine, cosine) = sineCosine(degrees)
    return sine / cosine
  }

  private static func sineCosine(_ degrees: Double) -> (sine: Double, cosine: Double) {
    sineCosine(radians: degrees * Double.pi / 180)
  }

  /// The sine and cosine of a finite `angle` in radians.
  static func sineCosine(radians angle: Double) -> (sine: Double, cosine: Double) {
    let (radians, quarters) = reduce(angle)
    let (sine, cosine) = series(of: radians)
    switch quarters {
    case 1: return (cosine, -sine)
    case 2: return (-sine, -cosine)
    case 3: return (-cosine, sine)
    default: return (sine, cosine)
    }
  }

  /// The arc tangent of `y` over `x` in degrees, from -180 to 180, in the frame where y grows downwards: the angle
  /// of the vector `(x, y)` clockwise from the right. The vector `(0, 0)` has the angle 0.
  static func arcTangentDegrees(y: Double, x: Double) -> Double {
    if x == 0 {
      if y == 0 { return 0 }
      return y > 0 ? 90 : -90
    }
    let ratio = y / x
    let magnitude = arcTangentDegrees(ofMagnitude: abs(ratio))
    let degrees = ratio < 0 ? -magnitude : magnitude
    if x > 0 { return degrees }
    return y >= 0 ? degrees + 180 : degrees - 180
  }

  /// The arc tangent of `magnitude` in degrees, from 0 to 90, its series given an argument no further from 0
  /// than the tangent of an eighth of a turn.
  private static func arcTangentDegrees(ofMagnitude magnitude: Double) -> Double {
    if magnitude > tangentOfThreeQuarterTurns {
      return 90 - arcTangentSeries(1 / magnitude)
    }
    if magnitude > tangentOfEighthTurn {
      return 45 + arcTangentSeries((magnitude - 1) / (magnitude + 1))
    }
    return arcTangentSeries(magnitude)
  }

  /// The arc tangent of `argument` in degrees by its alternating series, for an argument within the tangent of an
  /// eighth of a turn of 0, where its terms fall by a factor of six at least.
  private static func arcTangentSeries(_ argument: Double) -> Double {
    let square = argument * argument
    var series = 0.0
    var power = argument
    for term in 0..<40 {
      let next = power / Double(2 * term + 1)
      series += term.isMultiple(of: 2) ? next : -next
      if abs(next) < 1e-18 { break }
      power *= square
    }
    return series * 180 / Double.pi
  }
}

private func factorial(_ n: Int) -> Int {
  (1...max(1, n)).reduce(1, *)
}
