/// The symbols `Image(systemName:)` draws, each composed of the `DrawOp` primitives alone: no font, no image asset.
///
/// A symbol is drawn in the unit square, `(0, 0)` its top-leading corner and `(1, 1)` its bottom-trailing one, which
/// `drawOps(for:in:color:)` maps onto the frame it is given. A stroke, a radius or a diameter is a fraction of the
/// frame's shorter side, so a symbol drawn in a frame that is not square keeps its strokes as wide as it is stretched.
/// Filled shapes with straight edges, a play triangle or the point of a star, are the frame filled between clips:
/// one clip per edge, each a rectangle turned to lie along it (`IconBrush.fill`). Pieces that meet along such a
/// clip cover every pixel once between them, as every sample of the renderer falls on one side or the other.
public enum SystemIcons: Sendable {
  /// The side of a symbol drawn where the environment's font is the default body font, in points.
  public static let defaultSize: Double = 14

  /// Every symbol `drawOps(for:in:color:)` draws, by the name of the SF Symbol it follows.
  public static let supportedNames: Set<String> = Set(Symbol.allCases.map(\.rawValue))

  /// Whether `name` is one of `supportedNames`.
  public static func isSupported(_ name: String) -> Bool {
    Symbol(rawValue: name) != nil
  }

  /// The commands that draw the symbol `name` in `rect`, in `color`, every shape within `rect`. A name that is no
  /// symbol draws what `unknownSymbol(in:color:)` does, so that nothing is left blank; a frame with no area, or one
  /// at a position or of a size that is not finite, draws nothing.
  public static func drawOps(for name: String, in rect: Rect, color: Color) -> [DrawOp] {
    let brush = IconBrush(rect: rect, color: color)
    guard brush.drawsAnything else { return [] }
    return Symbol(rawValue: name)?.drawOps(with: brush) ?? unknownSymbol(in: rect, color: color)
  }

  /// What a name that is no symbol draws: a rounded square outlined in `color` with a slash across it, in `rect`.
  public static func unknownSymbol(in rect: Rect, color: Color) -> [DrawOp] {
    let brush = IconBrush(rect: rect, color: color)
    guard brush.drawsAnything else { return [] }
    return [
      brush.strokeRoundRect(
        x: 0.1, y: 0.1, width: 0.8, height: 0.8, radius: 0.2, lineWidth: IconBrush.stroke)
    ] + brush.bar(from: u(0.3, 0.7), to: u(0.7, 0.3), width: IconBrush.stroke)
  }

  /// Every symbol, drawn by the function of its case.
  enum Symbol: String, CaseIterable, Sendable {
    case magnifyingglass
    case plus
    case minus
    case xmark
    case xmarkCircleFill = "xmark.circle.fill"
    case checkmark
    case checkmarkCircleFill = "checkmark.circle.fill"
    case chevronLeft = "chevron.left"
    case chevronRight = "chevron.right"
    case chevronUp = "chevron.up"
    case chevronDown = "chevron.down"
    case ellipsis
    case sidebarLeft = "sidebar.left"
    case trash
    case folder
    case doc
    case docText = "doc.text"
    case gear
    case gearshape
    case arrowClockwise = "arrow.clockwise"
    case arrowCounterclockwise = "arrow.counterclockwise"
    case squareAndArrowUp = "square.and.arrow.up"
    case squareAndArrowDown = "square.and.arrow.down"
    case externaldrive
    case clock
    case tablecells
    case terminal
    case hammer
    case wrench
    case infoCircle = "info.circle"
    case exclamationmarkTriangle = "exclamationmark.triangle"
    case person
    case lock
    case key
    case eye
    case eyeSlash = "eye.slash"
    case star
    case starFill = "star.fill"
    case line3HorizontalDecreaseCircle = "line.3.horizontal.decrease.circle"
    case sliderHorizontal3 = "slider.horizontal.3"
    case playFill = "play.fill"
    case pauseFill = "pause.fill"
    case stopFill = "stop.fill"
    case backwardFill = "backward.fill"
    case forwardFill = "forward.fill"
    case speakerWave2Fill = "speaker.wave.2.fill"
    case speakerSlashFill = "speaker.slash.fill"

    /// The commands that draw this symbol in the frame of `brush`.
    func drawOps(with b: IconBrush) -> [DrawOp] {
      let s = IconBrush.stroke
      switch self {
      case .magnifyingglass:
        return b.magnifyingGlass()
      case .plus:
        return b.cross(
          first: (u(0.5, 0.1), u(0.5, 0.9)), second: (u(0.1, 0.5), u(0.9, 0.5)), width: s)
      case .minus:
        return b.bar(from: u(0.1, 0.5), to: u(0.9, 0.5), width: s)
      case .xmark:
        return b.cross(
          first: (u(0.16, 0.16), u(0.84, 0.84)), second: (u(0.84, 0.16), u(0.16, 0.84)), width: s)
      case .xmarkCircleFill:
        return b.diskKnockedOutByCross(
          center: u(0.5, 0.5), diameter: 0.94, halfLength: 0.28, bandWidth: 0.13)
      case .checkmark:
        return b.polyline([u(0.12, 0.53), u(0.38, 0.79), u(0.88, 0.24)], width: s)
      case .checkmarkCircleFill:
        return b.diskKnockedOutByCheckmark(
          center: u(0.5, 0.5), diameter: 0.94, start: u(0.27, 0.51), vertex: u(0.43, 0.68),
          end: u(0.74, 0.31), bandWidth: 0.13)
      case .chevronLeft:
        return b.polyline([u(0.63, 0.16), u(0.3, 0.5), u(0.63, 0.84)], width: s)
      case .chevronRight:
        return b.polyline([u(0.37, 0.16), u(0.7, 0.5), u(0.37, 0.84)], width: s)
      case .chevronUp:
        return b.polyline([u(0.16, 0.63), u(0.5, 0.3), u(0.84, 0.63)], width: s)
      case .chevronDown:
        return b.polyline([u(0.16, 0.37), u(0.5, 0.7), u(0.84, 0.37)], width: s)
      case .ellipsis:
        return [u(0.17, 0.5), u(0.5, 0.5), u(0.83, 0.5)].map { b.dot(at: $0, diameter: 0.17) }
      case .sidebarLeft:
        return [
          b.strokeRoundRect(x: 0.08, y: 0.14, width: 0.84, height: 0.72, radius: 0.14, lineWidth: s)
        ] + b.squareBar(from: u(0.38, 0.14 + s), to: u(0.38, 0.86 - s), width: s)
      case .trash:
        return b.trash()
      case .folder:
        return b.strokedPath(
          [
            u(0.49, 0.26), u(0.92, 0.26), u(0.92, 0.84), u(0.08, 0.84), u(0.08, 0.14),
            u(0.42, 0.14),
          ],
          width: s, closed: true)
      case .doc, .docText:
        var ops = b.strokedPath(
          [u(0.24, 0.08), u(0.58, 0.08), u(0.76, 0.26), u(0.76, 0.92), u(0.24, 0.92)], width: s,
          closed: true)
        ops += b.squareBar(from: u(0.58, 0.08 + s), to: u(0.58, 0.26 - s), width: s)
        ops += b.squareBar(from: u(0.58 - s / 2, 0.26), to: u(0.76 - s, 0.26), width: s)
        if self == .docText {
          ops += b.bar(from: u(0.34, 0.44), to: u(0.66, 0.44), width: s)
          ops += b.bar(from: u(0.34, 0.56), to: u(0.66, 0.56), width: s)
          ops += b.bar(from: u(0.34, 0.68), to: u(0.6, 0.68), width: s)
        }
        return ops
      case .gear, .gearshape:
        // Eight teeth from the rim of a thick ring: square ones for `gear`, round ones for `gearshape`.
        let teeth = (0..<8).map { k in
          let angle = Double(k) * 45
          let direction = u(cosine(angle), sine(angle))
          let root = u(0.5 + 0.32 * direction.x, 0.5 + 0.32 * direction.y)
          if self == .gear {
            return b.squareBar(
              from: root, to: u(0.5 + 0.5 * direction.x, 0.5 + 0.5 * direction.y), width: 0.13)
          }
          // A round tooth runs into the ring and is cut at the ring's rim.
          return b.clipped(
            [
              b.halfPlane(
                at: root, perpendicularTo: direction,
                keeping: u(0.5 + 0.6 * direction.x, 0.5 + 0.6 * direction.y))
            ],
            b.bar(
              from: u(0.5 + 0.29 * direction.x, 0.5 + 0.29 * direction.y),
              to: u(0.5 + 0.48 * direction.x, 0.5 + 0.48 * direction.y), width: 0.18))
        }
        return teeth.flatMap { $0 } + [b.ring(at: u(0.5, 0.5), diameter: 0.64, width: 0.2)]
      case .arrowClockwise:
        return b.circularArrow()
      case .arrowCounterclockwise:
        return b.mirroredHorizontally().circularArrow()
      case .squareAndArrowUp, .squareAndArrowDown:
        var ops = b.squareWithOpenTop()
        if self == .squareAndArrowUp {
          ops += b.arrow(through: u(0.5, 0.12), from: u(0.5, 0.64), width: s)
        } else {
          ops += b.arrow(through: u(0.5, 0.62), from: u(0.5, 0.1), width: s)
        }
        return ops
      case .externaldrive:
        return [
          b.strokeRoundRect(x: 0.04, y: 0.3, width: 0.92, height: 0.44, radius: 0.14, lineWidth: s)
        ] + b.bar(from: u(0.7, 0.6), to: u(0.86, 0.6), width: s)
      case .clock:
        return [b.ring(at: u(0.5, 0.5), diameter: 0.92, width: s)]
          + b.bar(from: u(0.5, 0.5), to: u(0.5, 0.24), width: s)
          + b.clipped(
            [b.halfPlane(at: u(0.5 + s / 2, 0.5), perpendicularTo: u(1, 0), keeping: u(0.9, 0.5))],
            b.bar(from: u(0.5, 0.5), to: u(0.7, 0.5), width: s))
      case .tablecells:
        let row = 0.68 / 3
        return [
          b.strokeRoundRect(x: 0.08, y: 0.16, width: 0.84, height: 0.68, radius: 0.1, lineWidth: s)
        ] + b.squareBar(from: u(0.5, 0.16 + s), to: u(0.5, 0.84 - s), width: s)
          + [0.16 + row, 0.16 + row * 2].flatMap { y in
            b.squareBar(from: u(0.08 + s, y), to: u(0.92 - s, y), width: s)
          }
      case .terminal:
        return [
          b.strokeRoundRect(x: 0.06, y: 0.16, width: 0.88, height: 0.68, radius: 0.1, lineWidth: s)
        ] + b.polyline([u(0.24, 0.34), u(0.4, 0.5), u(0.24, 0.66)], width: s)
          + b.bar(from: u(0.5, 0.66), to: u(0.74, 0.66), width: s)
      case .hammer:
        return b.hammer()
      case .wrench:
        return b.wrench()
      case .infoCircle:
        return [
          b.ring(at: u(0.5, 0.5), diameter: 0.92, width: s),
          b.dot(at: u(0.5, 0.29), diameter: 0.13),
        ] + b.bar(from: u(0.5, 0.43), to: u(0.5, 0.72), width: s)
      case .exclamationmarkTriangle:
        return b.roundedOutline(
          [u(0.5, 0.08), u(0.94, 0.88), u(0.06, 0.88)], radius: 0.1, width: s)
          + [b.dot(at: u(0.5, 0.44), diameter: 0.13)]
          + b.bar(from: u(0.5, 0.56), to: u(0.5, 0.76), width: s)
      case .person:
        return [b.dot(at: u(0.5, 0.26), diameter: 0.3)]
          + b.clipped(
            x: 0, y: 0, width: 1, height: 0.92,
            [b.fillRoundRect(x: 0.16, y: 0.58, width: 0.68, height: 0.68, radius: 0.34)])
      case .lock:
        return b.lock()
      case .key:
        return [b.ring(at: u(0.26, 0.5), diameter: 0.42, width: 0.13)]
          + b.squareBar(from: u(0.47, 0.5), to: u(0.92, 0.5), width: 0.1)
          + b.squareBar(from: u(0.76, 0.55), to: u(0.76, 0.68), width: 0.1)
          + b.squareBar(from: u(0.88, 0.55), to: u(0.88, 0.68), width: 0.1)
      case .eye:
        return b.eye()
      case .eyeSlash:
        return b.eye() + b.bar(from: u(0.1, 0.9), to: u(0.9, 0.1), width: s)
      case .star:
        return b.roundedOutline(Self.starVertices(outer: 0.48, inner: 0.2), radius: 0.03, width: s)
      case .starFill:
        // The star is the pentagon of its notches and a triangle on each of the pentagon's sides.
        let points = Self.starVertices(outer: 0.48, inner: 0.2)
        return b.polygon(stride(from: 1, to: 10, by: 2).map { points[$0] })
          + (0..<5).flatMap { k in
            b.polygon([points[2 * k + 1], points[(2 * k + 2) % 10], points[(2 * k + 3) % 10]])
          }
      case .line3HorizontalDecreaseCircle:
        return [b.ring(at: u(0.5, 0.5), diameter: 0.92, width: s)]
          + b.bar(from: u(0.28, 0.37), to: u(0.72, 0.37), width: s)
          + b.bar(from: u(0.34, 0.5), to: u(0.66, 0.5), width: s)
          + b.bar(from: u(0.4, 0.63), to: u(0.6, 0.63), width: s)
      case .sliderHorizontal3:
        return [(0.25, 0.6), (0.5, 0.4), (0.75, 0.65)].flatMap { y, knob in
          b.sliderRow(at: y, knobAt: knob, width: s)
        }
      case .playFill:
        return b.polygon([u(0.2, 0.08), u(0.9, 0.5), u(0.2, 0.92)])
      case .pauseFill:
        return [
          b.fillRoundRect(x: 0.2, y: 0.1, width: 0.24, height: 0.8, radius: 0.06),
          b.fillRoundRect(x: 0.56, y: 0.1, width: 0.24, height: 0.8, radius: 0.06),
        ]
      case .stopFill:
        return [b.fillRoundRect(x: 0.14, y: 0.14, width: 0.72, height: 0.72, radius: 0.1)]
      case .backwardFill, .forwardFill:
        let brush = self == .forwardFill ? b.mirroredHorizontally() : b
        return brush.polygon([u(0.48, 0.1), u(0.48, 0.9), u(0.06, 0.5)])
          + brush.polygon([u(0.94, 0.1), u(0.94, 0.9), u(0.52, 0.5)])
      case .speakerWave2Fill, .speakerSlashFill:
        var ops = [b.fillRoundRect(x: 0.08, y: 0.36, width: 0.24, height: 0.28, radius: 0)]
        ops += b.polygon([u(0.32, 0.36), u(0.58, 0.12), u(0.58, 0.88), u(0.32, 0.64)])
        if self == .speakerWave2Fill {
          ops += b.arc(at: u(0.6, 0.5), diameter: 0.4, width: s, from: -50, span: 100)
          ops += b.arc(at: u(0.6, 0.5), diameter: 0.72, width: s, from: -45, span: 90)
        } else {
          ops += b.bar(from: u(0.62, 0.84), to: u(0.94, 0.16), width: s)
        }
        return ops
      }
    }

    /// The ten points of a five-point star about the middle of the unit square, `outer` and `inner` its radii: its
    /// points first, clockwise from the one at the top, each followed by the notch after it.
    static func starVertices(outer: Double, inner: Double) -> [UnitPoint] {
      (0..<10).map { index in
        let radius = index.isMultiple(of: 2) ? outer : inner
        let angle = Double(index) * 36 - 90
        return u(0.5 + radius * cosine(angle), 0.52 + radius * sine(angle))
      }
    }
  }
}

// MARK: - Trigonometry

/// Sine, cosine, tangent and arc tangent of an angle in degrees, in Swift alone: PortableSwiftUI imports no C
/// mathematics. Each is exact to a unit in the last place of what the libm functions give for the angles a symbol
/// uses, and exact for the quarter turns.
private enum Trigonometry {
  /// The tangent of 22.5 degrees, past which the arc tangent series is given a smaller argument.
  private static let tangentOfEighthTurn = 0.41421356237309503
  /// The tangent of 67.5 degrees, past which the arc tangent is taken from that of the reciprocal.
  private static let tangentOfThreeQuarterTurns = 2.414213562373095

  /// Reduces `degrees` to `radians` in `[-pi / 4, pi / 4]` and the quarter turns `quarters` beyond it.
  private static func reduce(_ degrees: Double) -> (radians: Double, quarters: Int) {
    let radians = degrees * Double.pi / 180
    let quarters = Int((radians * 2 / Double.pi).rounded(.toNearestOrAwayFromZero))
    return (radians - Double(quarters) * Double.pi / 2, ((quarters % 4) + 4) % 4)
  }

  /// The sine and cosine of `radians` in `[-pi / 4, pi / 4]`, by their series through the seventeenth power, each
  /// evaluated from its highest term down.
  private static func sineCosine(of radians: Double) -> (sine: Double, cosine: Double) {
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
    let (radians, quarters) = reduce(degrees)
    let (sine, cosine) = sineCosine(of: radians)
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

/// A point of the unit square a symbol is drawn in.
private func u(_ x: Double, _ y: Double) -> UnitPoint {
  UnitPoint(x: x, y: y)
}

/// The cosine of `degrees`, clockwise from the right in a frame where y grows downwards: the angle
/// `DrawOp.rotate(degrees:)` turns by.
private func cosine(_ degrees: Double) -> Double {
  Trigonometry.cosine(degrees)
}

private func sine(_ degrees: Double) -> Double {
  Trigonometry.sine(degrees)
}

/// Maps the unit square of a symbol onto its frame and composes the `DrawOp`s a symbol is made of, in points.
struct IconBrush: Sendable {
  /// The width of a stroke in a symbol, in units of the frame: about 1.3 pt at 14 pt.
  static let stroke: Double = 0.09

  /// One side of a straight line: the half-plane bounded by the line through `a` and `b` that holds `reference`.
  struct HalfPlane: Sendable {
    var a: UnitPoint
    var b: UnitPoint
    var reference: UnitPoint
  }

  /// A straight line of the unit square, through `a` and `b`.
  struct Line: Sendable {
    var a: UnitPoint
    var b: UnitPoint
  }

  /// A disk: its center and diameter in the unit square.
  struct Disk: Sendable {
    var center: UnitPoint
    var diameter: Double
  }

  let rect: Rect
  let color: Color
  /// Whether the unit square is mapped mirrored: `(0, 0)` onto the frame's top-trailing corner.
  let mirrorsHorizontally: Bool

  init(rect: Rect, color: Color, mirrorsHorizontally: Bool = false) {
    self.rect = rect
    self.color = color
    self.mirrorsHorizontally = mirrorsHorizontally
  }

  /// The frame's shorter side: what a length in units is scaled by.
  var side: Double { min(rect.width, rect.height) }

  /// Whether the frame lies at a finite place and is of a finite size and has an area: one that does not draws
  /// nothing.
  var drawsAnything: Bool {
    rect.x.isFinite && rect.y.isFinite && rect.width.isFinite && rect.height.isFinite && side > 0
  }

  /// A frame drawing the mirror image of this one.
  func mirroredHorizontally() -> IconBrush {
    IconBrush(rect: rect, color: color, mirrorsHorizontally: !mirrorsHorizontally)
  }

  // MARK: - Units to points

  /// Where the point `unit` of the unit square lies in the frame.
  func point(_ unit: UnitPoint) -> Point {
    let x = mirrorsHorizontally ? 1 - unit.x : unit.x
    return Point(x: rect.x + x * rect.width, y: rect.y + unit.y * rect.height)
  }

  /// A length in units, in points.
  func length(_ units: Double) -> Double {
    max(0, units) * side
  }

  /// The rectangle `(x, y, width, height)` of the unit square, in points and of positive size.
  func unitRect(x: Double, y: Double, width: Double, height: Double) -> Rect {
    let a = point(u(x, y))
    let b = point(u(x + width, y + height))
    return Rect(
      x: Swift.min(a.x, b.x), y: Swift.min(a.y, b.y),
      width: Swift.abs(b.x - a.x), height: Swift.abs(b.y - a.y))
  }

  /// A length that reaches past the frame from any of its points: what a clip is made as wide as.
  var reach: Double {
    (rect.width * rect.width + rect.height * rect.height).squareRoot() * 2 + 1
  }

  // MARK: - Fills and strokes at once

  /// A filled circle of `diameter` centered on `center`.
  func dot(at center: UnitPoint, diameter: Double) -> DrawOp {
    let square = unitRect(
      x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    return .fillRoundedRect(square, cornerRadius: Swift.min(square.width, square.height) / 2, color)
  }

  /// A circle of outer `diameter` outlined `width` wide; the outline lies within the diameter.
  func ring(at center: UnitPoint, diameter: Double, width: Double) -> DrawOp {
    ringShape(
      in: unitRect(
        x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter),
      width: length(width))
  }

  /// The stroke of the circle inscribed in `square`, `width` points wide, lying within the square.
  private func ringShape(in square: Rect, width: Double) -> DrawOp {
    let d = max(0, Swift.min(square.width, square.height) - width)
    return .strokeRoundedRect(
      Rect(
        x: square.x + (square.width - d) / 2, y: square.y + (square.height - d) / 2,
        width: d, height: d),
      cornerRadius: d / 2, lineWidth: width, color)
  }

  func fillRoundRect(x: Double, y: Double, width: Double, height: Double, radius: Double) -> DrawOp
  {
    .fillRoundedRect(
      unitRect(x: x, y: y, width: width, height: height), cornerRadius: length(radius), color)
  }

  /// A rounded rectangle outlined `lineWidth` wide; the outline lies within the rectangle.
  func strokeRoundRect(
    x: Double, y: Double, width: Double, height: Double, radius: Double, lineWidth: Double
  ) -> DrawOp {
    let t = length(lineWidth)
    let r = unitRect(x: x, y: y, width: width, height: height)
    let inset = Rect(
      x: r.x + t / 2, y: r.y + t / 2, width: max(0, r.width - t), height: max(0, r.height - t))
    return .strokeRoundedRect(
      inset, cornerRadius: max(0, length(radius) - t / 2), lineWidth: t, color)
  }

  /// A bar with round ends from `start` to `end`, `width` wide.
  func bar(from start: UnitPoint, to end: UnitPoint, width: Double) -> [DrawOp] {
    barBody(from: point(start), to: point(end), width: length(width), rounded: true)
  }

  /// A bar with square ends from `start` to `end`, `width` wide: a tooth, a shaft flush with an edge.
  func squareBar(from start: UnitPoint, to end: UnitPoint, width: Double) -> [DrawOp] {
    barBody(from: point(start), to: point(end), width: length(width), rounded: false)
  }

  private func barBody(from start: Point, to end: Point, width: Double, rounded: Bool) -> [DrawOp] {
    let dx = end.x - start.x
    let dy = end.y - start.y
    let length = (dx * dx + dy * dy).squareRoot()
    guard length > 0, width > 0 else { return [] }
    let body = Rect(x: 0, y: -width / 2, width: length, height: width)
    return [
      .save,
      .translate(x: start.x, y: start.y),
      .rotate(degrees: Trigonometry.arcTangentDegrees(y: dy, x: dx)),
      rounded ? .fillRoundedRect(body, cornerRadius: width / 2, color) : .fillRect(body, color),
      .restore,
    ]
  }

  /// A line through `points`, `width` wide, with round ends and round joins. Each segment is a round-ended bar
  /// that runs half the width past each inner point, where its end is the half-disk of the joint, cut along the
  /// middle of the joint so that the two bars meeting there cover its disk once between them.
  func polyline(_ points: [UnitPoint], width: Double) -> [DrawOp] {
    let count = points.count
    let w = length(width)
    guard count >= 2, w > 0 else { return [] }
    let p = points.map { point($0) }
    // The unit vector along each segment, in points.
    let directions: [Point] = (0..<(count - 1)).map { segment in
      unitVector(from: p[segment], to: p[segment + 1])
    }
    let angles = directions.map { Trigonometry.arcTangentDegrees(y: $0.y, x: $0.x) }
    // The turn at each inner point, in degrees within (-180, 180]; the two ends have none.
    let turns: [Double?] = p.indices.map { vertex in
      guard vertex > 0, vertex < count - 1 else { return nil }
      var turn = angles[vertex] - angles[vertex - 1]
      while turn > 180 { turn -= 360 }
      while turn <= -180 { turn += 360 }
      return turn
    }
    var ops: [DrawOp] = []
    for segment in 0..<(count - 1) {
      let direction = directions[segment]
      guard direction.x != 0 || direction.y != 0 else { continue }
      let start =
        segment > 0
        ? Point(x: p[segment].x - direction.x * w / 2, y: p[segment].y - direction.y * w / 2)
        : p[segment]
      let end =
        segment < count - 2
        ? Point(
          x: p[segment + 1].x + direction.x * w / 2, y: p[segment + 1].y + direction.y * w / 2)
        : p[segment + 1]
      var cuts: [HalfPlane] = []
      // A joint is cut along the line through it that bisects the two bars' directions, turned a quarter turn;
      // each bar keeps the side its own body lies on.
      if let turn = turns[segment] {
        cuts.append(
          jointCut(
            at: p[segment], bisecting: angles[segment - 1] + turn / 2, keepingBodyTowards: direction
          ))
      }
      if let turn = turns[segment + 1] {
        cuts.append(
          jointCut(
            at: p[segment + 1], bisecting: angles[segment] + turn / 2,
            keepingBodyTowards: Point(x: -direction.x, y: -direction.y)))
      }
      ops += clipped(cuts, barBody(from: start, to: end, width: w, rounded: true))
    }
    return ops
  }

  /// The half-plane that halves a joint at `joint`, a point in the frame: bounded by the line through it in the
  /// direction `bisector` degrees turned a quarter turn, holding the side a bar's body lies on, `body` being the
  /// unit vector from the joint towards that body.
  private func jointCut(at joint: Point, bisecting bisector: Double, keepingBodyTowards body: Point)
    -> HalfPlane
  {
    let line = bisector + 90
    return halfPlane(
      through: joint, along: Point(x: cosine(line), y: sine(line)),
      keeping: Point(x: joint.x + body.x, y: joint.y + body.y))
  }

  /// Two bars crossing in the middle of the one from `second.0` to `second.1`, each `width` wide: the first whole,
  /// the second in two halves cut flush at the first's edges, so that the crossing is covered once.
  func cross(
    first: (UnitPoint, UnitPoint), second: (UnitPoint, UnitPoint), width: Double
  ) -> [DrawOp] {
    let a = point(first.0)
    let b = point(first.1)
    let c = point(second.0)
    let d = point(second.1)
    let w = length(width)
    guard w > 0 else { return [] }
    let alongFirst = unitVector(from: a, to: b)
    let alongSecond = unitVector(from: c, to: d)
    guard alongFirst.x != 0 || alongFirst.y != 0, alongSecond.x != 0 || alongSecond.y != 0 else {
      return bar(from: first.0, to: first.1, width: width)
        + bar(from: second.0, to: second.1, width: width)
    }
    let middle = Point(x: (c.x + d.x) / 2, y: (c.y + d.y) / 2)
    let near = Point(x: middle.x + alongSecond.x * w / 2, y: middle.y + alongSecond.y * w / 2)
    let far = Point(x: middle.x - alongSecond.x * w / 2, y: middle.y - alongSecond.y * w / 2)
    return barBody(from: a, to: b, width: w, rounded: true)
      + clipped(
        [halfPlane(through: near, along: alongFirst, keeping: d)],
        barBody(from: middle, to: d, width: w, rounded: true))
      + clipped(
        [halfPlane(through: far, along: alongFirst, keeping: c)],
        barBody(from: middle, to: c, width: w, rounded: true))
  }

  /// The half-plane bounded by the line through `boundary`, in points, that runs along `direction`, in points,
  /// holding `reference`, in points.
  private func halfPlane(through boundary: Point, along direction: Point, keeping reference: Point)
    -> HalfPlane
  {
    HalfPlane(
      a: unitPoint(boundary),
      b: unitPoint(Point(x: boundary.x + direction.x, y: boundary.y + direction.y)),
      reference: unitPoint(reference))
  }

  /// The half-plane bounded by the line through the point `boundary` of the unit square that runs across
  /// `direction`, a direction of the unit square, holding `keeping`.
  func halfPlane(at boundary: UnitPoint, perpendicularTo direction: UnitPoint, keeping: UnitPoint)
    -> HalfPlane
  {
    let a = point(boundary)
    let along = unitVector(
      from: a, to: point(u(boundary.x + direction.x, boundary.y + direction.y)))
    return halfPlane(
      through: a, along: Point(x: -along.y, y: along.x), keeping: point(keeping))
  }

  /// The unit vector from `start` to `end`, in points, or the zero vector where the two coincide.
  private func unitVector(from start: Point, to end: Point) -> Point {
    let dx = end.x - start.x
    let dy = end.y - start.y
    let length = (dx * dx + dy * dy).squareRoot()
    guard length > 0 else { return Point(x: 0, y: 0) }
    return Point(x: dx / length, y: dy / length)
  }

  /// The point of the unit square that `point(_:)` maps to `p`.
  private func unitPoint(_ p: Point) -> UnitPoint {
    let x = (p.x - rect.x) / rect.width
    return UnitPoint(x: mirrorsHorizontally ? 1 - x : x, y: (p.y - rect.y) / rect.height)
  }

  /// The arrow of `square.and.arrow.up` and `square.and.arrow.down`: a shaft from `from` to the head, whose point
  /// is `tip`, with the shaft's end cut to fit under the head, which is a chevron of two bars.
  func arrow(through tip: UnitPoint, from: UnitPoint, width: Double) -> [DrawOp] {
    let head = 0.2
    // From the tip towards the shaft: down for an arrow pointing up.
    let down = tip.y < from.y ? 1.0 : -1.0
    // The inner edges of the head's bars, which meet `width / sqrt(2)` from the tip, with the shaft's shoulders on them.
    let notch = tip.y + down * width / 2.squareRoot()
    let shoulder = notch + down * width / 2
    return polyline(
      [u(tip.x - head, tip.y + down * head), tip, u(tip.x + head, tip.y + down * head)],
      width: width)
      + polygon([
        u(tip.x - width / 2, from.y), u(tip.x + width / 2, from.y),
        u(tip.x + width / 2, shoulder), u(tip.x, notch), u(tip.x - width / 2, shoulder),
      ])
  }

  /// One line of `slider.horizontal.3`, at `y` and `width` wide, with its knob at `knobX`: the line in two parts
  /// ending at the knob's sides, and the knob.
  func sliderRow(at y: Double, knobAt knobX: Double, width: Double) -> [DrawOp] {
    let radius = 0.11
    let center = u(knobX, y)
    return clipped(
      [halfPlane(at: u(knobX + radius, y), perpendicularTo: u(1, 0), keeping: u(0.95, y))],
      bar(from: center, to: u(0.9, y), width: width)
    )
      + clipped(
        [halfPlane(at: u(knobX - radius, y), perpendicularTo: u(1, 0), keeping: u(0.05, y))],
        bar(from: center, to: u(0.1, y), width: width)
      ) + [dot(at: center, diameter: radius * 2)]
  }

  /// `magnifyingglass`: a ring with a handle from its rim to the bottom-trailing corner, cut at the rim.
  func magnifyingGlass() -> [DrawOp] {
    let s = Self.stroke
    let center = u(0.42, 0.42)
    let diameter = 0.72
    let direction = u(1 / 2.squareRoot(), 1 / 2.squareRoot())
    let root = u(center.x + diameter / 2 * direction.x, center.y + diameter / 2 * direction.y)
    return [ring(at: center, diameter: diameter, width: s)]
      + clipped(
        [halfPlane(at: root, perpendicularTo: direction, keeping: u(0.95, 0.95))],
        bar(from: u(0.6, 0.6), to: u(0.92, 0.92), width: s))
  }

  // MARK: - Fills between clips

  /// The part of the frame on the `reference` side of each line of `region`, and of `disk` where one is given,
  /// filled in `color`. The lines bound what is filled: `region` alone holds at least three lines around a point,
  /// and with a disk the disk closes what the lines leave open.
  func fill(_ region: [HalfPlane], disk: Disk? = nil) -> [DrawOp] {
    guard !region.isEmpty || disk != nil else { return [] }
    return [.save] + clipCommands(for: region, disk: disk).ops + [.fill(color), .restore]
  }

  /// What `ops` draws on the `reference` side of each line of `region`, and within `disk` where one is given.
  func clipped(_ region: [HalfPlane], disk: Disk? = nil, _ ops: @autoclosure () -> [DrawOp])
    -> [DrawOp]
  {
    guard !region.isEmpty || disk != nil else { return ops() }
    let clips = clipCommands(for: region, disk: disk)
    // The clips leave the frame turned to lie along the last line; `ops` is drawn in the frame of the icon.
    return [.save] + clips.ops + [
      .rotate(degrees: -clips.frame.angle),
      .translate(x: -clips.frame.origin.x, y: -clips.frame.origin.y),
    ] + ops() + [.restore]
  }

  /// What `ops` draws inside the rectangle `(x, y, width, height)` of the unit square, and nothing outside.
  func clipped(
    x: Double, y: Double, width: Double, height: Double, _ ops: @autoclosure () -> [DrawOp]
  ) -> [DrawOp] {
    [.save, .clip(unitRect(x: x, y: y, width: width, height: height))] + ops() + [.restore]
  }

  /// The frame a chain of clip commands leaves: where its origin lies and how far it is turned, in the frame of
  /// the icon.
  private struct ClipFrame: Sendable {
    var origin: Point
    var angle: Double
  }

  /// The clip commands: the disk first, then each line as a rectangle turned to lie along it. Each transform is
  /// made in the frame the one before left, so that a line is given where it lies and no frame is undone; the
  /// frame left at the end is returned for a caller that draws in the frame of the icon.
  private func clipCommands(for region: [HalfPlane], disk: Disk?) -> (
    ops: [DrawOp], frame: ClipFrame
  ) {
    let reach = reach
    var origin = Point(x: 0, y: 0)
    var angle = 0.0
    var ops: [DrawOp] = []
    if let disk {
      let c = point(disk.center)
      let d = length(disk.diameter)
      ops.append(.translate(x: c.x, y: c.y))
      ops.append(
        .clipRoundedRect(
          Rect(x: -d / 2, y: -d / 2, width: d, height: d), cornerRadius: d / 2, continuous: false))
      origin = c
    }
    for halfPlane in region {
      let a = point(halfPlane.a)
      let b = point(halfPlane.b)
      let reference = point(halfPlane.reference)
      let theta = Trigonometry.arcTangentDegrees(y: b.y - a.y, x: b.x - a.x)
      let dx = a.x - origin.x
      let dy = a.y - origin.y
      let cosine = Trigonometry.cosine(angle)
      let sine = Trigonometry.sine(angle)
      // Positive where `reference` lies 90 degrees clockwise from the line, which is the +y side of the frame
      // turned to lie along it.
      let cross = (b.x - a.x) * (reference.y - a.y) - (b.y - a.y) * (reference.x - a.x)
      ops.append(.translate(x: cosine * dx + sine * dy, y: -sine * dx + cosine * dy))
      ops.append(.rotate(degrees: theta - angle))
      ops.append(
        cross >= 0
          ? .clip(Rect(x: -reach, y: 0, width: 2 * reach, height: reach))
          : .clip(Rect(x: -reach, y: -reach, width: 2 * reach, height: reach)))
      origin = a
      angle = theta
    }
    return (ops, ClipFrame(origin: origin, angle: angle))
  }

  /// The convex polygon `vertices` filled: the frame clipped to the inside of each of its sides.
  func polygon(_ vertices: [UnitPoint]) -> [DrawOp] {
    guard vertices.count >= 3 else { return [] }
    let count = Double(vertices.count)
    let centroid = u(
      vertices.map(\.x).reduce(0, +) / count, vertices.map(\.y).reduce(0, +) / count)
    return fill(
      vertices.indices.map { index in
        HalfPlane(
          a: vertices[index], b: vertices[(index + 1) % vertices.count], reference: centroid)
      })
  }

  /// A piece of the ring around `center`, of outer `diameter` and `width`: from `start` degrees clockwise from
  /// the frame's right, through `span` degrees, a negative span going counter-clockwise.
  func arc(
    at center: UnitPoint, diameter: Double, width: Double, from start: Double, span: Double
  ) -> [DrawOp] {
    let (start, span) = mirrorsHorizontally ? (180 - start, -span) : (start, span)
    return arcBody(
      at: point(center), diameter: length(diameter), width: length(width), from: start, span: span)
  }

  private func arcBody(
    at center: Point, diameter: Double, width: Double, from start: Double, span: Double
  ) -> [DrawOp] {
    guard span != 0, diameter > 0, width > 0 else { return [] }
    if abs(span) >= 180 {
      return arcBody(at: center, diameter: diameter, width: width, from: start, span: span / 2)
        + arcBody(
          at: center, diameter: diameter, width: width, from: start + span / 2, span: span / 2)
    }
    let reach = reach
    let clockwise = Rect(x: -reach, y: 0, width: 2 * reach, height: reach)
    let counterClockwise = Rect(x: -reach, y: -reach, width: 2 * reach, height: reach)
    let square = Rect(x: -diameter / 2, y: -diameter / 2, width: diameter, height: diameter)
    return [
      .save,
      .translate(x: center.x, y: center.y),
      .rotate(degrees: start),
      .clip(span > 0 ? clockwise : counterClockwise),
      .rotate(degrees: span),
      .clip(span > 0 ? counterClockwise : clockwise),
      .rotate(degrees: -(start + span)),
      ringShape(in: square, width: width),
      .restore,
    ]
  }

  // MARK: - Outlines

  /// The path through `points` stroked `width` wide with sharp corners: each segment a bar whose ends are cut
  /// along the bisector of the corner at each of its ends, so that two neighboring bars meet along one line and
  /// cover every pixel once between them. A closed path joins its last point to its first; the ends of an open one
  /// are cut square.
  func strokedPath(_ points: [UnitPoint], width: Double, closed: Bool) -> [DrawOp] {
    let p = points.map { point($0) }
    let count = p.count
    let segments = closed ? count : count - 1
    let t = length(width)
    guard count >= 2, t > 0 else { return [] }
    let angles = (0..<segments).map { i in
      Trigonometry.arcTangentDegrees(
        y: p[(i + 1) % count].y - p[i].y, x: p[(i + 1) % count].x - p[i].x)
    }
    // The turn at each vertex that has one, in degrees within (-180, 180]: `nil` at the two ends of an open path.
    let turns: [Double?] = p.indices.map { vertex in
      guard closed || (vertex > 0 && vertex < count - 1) else { return nil }
      var turn = angles[vertex % segments] - angles[(vertex - 1 + segments) % segments]
      while turn > 180 { turn -= 360 }
      while turn <= -180 { turn += 360 }
      return turn
    }
    let reach = reach
    var ops: [DrawOp] = []
    for segment in 0..<segments {
      let start = p[segment]
      let end = p[(segment + 1) % count]
      let dx = end.x - start.x
      let dy = end.y - start.y
      let length = (dx * dx + dy * dy).squareRoot()
      guard length > 0 else { continue }
      ops.append(.save)
      ops.append(.translate(x: start.x, y: start.y))
      ops.append(.rotate(degrees: angles[segment]))
      if let turn = turns[segment] {
        ops.append(contentsOf: Self.bisectorClip(turn, atStart: true, reach: reach))
      }
      ops.append(.translate(x: length, y: 0))
      if let turn = turns[(segment + 1) % count] {
        ops.append(contentsOf: Self.bisectorClip(turn, atStart: false, reach: reach))
      }
      ops.append(.translate(x: -length, y: 0))
      ops.append(.fillRect(Rect(x: -reach, y: -t / 2, width: 2 * reach, height: t), color))
      ops.append(.restore)
    }
    return ops
  }

  /// The clip that cuts a bar at a corner where the path turns by `turn` degrees, as the bar leaves the corner
  /// (`atStart`) or arrives at it: the bar is kept on the side of the corner's bisector that holds it, which is the
  /// clockwise side of the bisector where the path turns clockwise and the other one where it turns back.
  private static func bisectorClip(_ turn: Double, atStart: Bool, reach: Double) -> [DrawOp] {
    guard abs(turn) > 1e-9 else { return [] }
    let half = turn / 2
    let clockwise = Rect(x: -reach, y: 0, width: 2 * reach, height: reach)
    let counterClockwise = Rect(x: -reach, y: -reach, width: 2 * reach, height: reach)
    let bisector = atStart ? -half : half
    return [
      .rotate(degrees: bisector),
      .clip(turn > 0 ? clockwise : counterClockwise),
      .rotate(degrees: -bisector),
    ]
  }

  /// The outline of the closed polygon `vertices`, clockwise or counter-clockwise, stroked `width` wide with its
  /// corners rounded to `radius`: each corner an arc of a ring, each side a bar ending where the arcs beside it
  /// begin, flush with them.
  func roundedOutline(_ vertices: [UnitPoint], radius: Double, width: Double) -> [DrawOp] {
    var p = vertices.map { point($0) }
    let count = p.count
    let t = length(width)
    let rho = length(radius)
    guard count >= 3, t > 0, rho > 0 else { return [] }
    // Clockwise in a frame where y grows downwards, which is the order the turns below are read in.
    let ring = Array(p.dropFirst()) + [p[0]]
    let area = zip(p, ring).reduce(0.0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
    if area < 0 { p.reverse() }
    let angles = (0..<count).map { i in
      Trigonometry.arcTangentDegrees(
        y: p[(i + 1) % count].y - p[i].y, x: p[(i + 1) % count].x - p[i].x)
    }
    let turns = (0..<count).map { vertex -> Double in
      var turn = angles[vertex] - angles[(vertex - 1 + count) % count]
      while turn > 180 { turn -= 360 }
      while turn <= -180 { turn += 360 }
      return turn
    }
    // How far along either side the corner's arc begins.
    let tangents = turns.map { rho * Trigonometry.tangent(abs($0) / 2) }
    var ops: [DrawOp] = []
    for vertex in 0..<count {
      let turn = turns[vertex]
      let incoming = angles[(vertex - 1 + count) % count]
      // The direction of the side arriving at the vertex, and the normal that points into the polygon from it.
      let direction = Point(x: cosine(incoming), y: sine(incoming))
      let inward = Point(x: -direction.y, y: direction.x)
      let tangent = Point(
        x: p[vertex].x - direction.x * tangents[vertex],
        y: p[vertex].y - direction.y * tangents[vertex])
      // A corner the path turns back at, a notch, is rounded away from the polygon.
      let side: Double = turn > 0 ? 1 : -1
      let center = Point(
        x: tangent.x + inward.x * rho * side, y: tangent.y + inward.y * rho * side)
      ops.append(
        contentsOf: arcBody(
          at: center, diameter: 2 * rho + t, width: t,
          from: incoming - side * 90, span: turn))
    }
    for edge in 0..<count {
      let direction = Point(x: cosine(angles[edge]), y: sine(angles[edge]))
      let start = Point(
        x: p[edge].x + direction.x * tangents[edge], y: p[edge].y + direction.y * tangents[edge])
      let end = Point(
        x: p[(edge + 1) % count].x - direction.x * tangents[(edge + 1) % count],
        y: p[(edge + 1) % count].y - direction.y * tangents[(edge + 1) % count])
      let dx = end.x - start.x
      let dy = end.y - start.y
      guard dx * dx + dy * dy > 1e-18 else { continue }
      ops.append(contentsOf: barBody(from: start, to: end, width: t, rounded: false))
    }
    return ops
  }

  // MARK: - Symbols made of several shapes

  /// `xmark.circle.fill`: a disk with a cross knocked out of its middle, each arm `halfLength` from the center
  /// and the bands `bandWidth` wide. The disk falls into the four sectors between the bands and the four caps
  /// beyond the arms' ends, each a disk piece bounded by the lines along the bands' edges and across their ends.
  func diskKnockedOutByCross(
    center: UnitPoint, diameter: Double, halfLength: Double, bandWidth: Double
  ) -> [DrawOp] {
    let disk = Disk(center: center, diameter: diameter)
    let offset = bandWidth / 2 / 2.squareRoot()
    let armEnd = halfLength / 2.squareRoot()

    /// The two edges of the band whose edges lie `offset` along `(dx, dy)` from its axis and `-offset` on the other
    /// side: `a` on the `(dx, dy)` side and `b` on the other, each a line running along the band.
    func band(_ dx: Double, _ dy: Double) -> (a: Line, b: Line) {
      func edge(_ sign: Double) -> Line {
        let a = u(center.x + sign * offset * dx, center.y + sign * offset * dy)
        return Line(a: a, b: u(a.x + dy, a.y - dx))
      }
      return (edge(1), edge(-1))
    }
    // One band runs from the top-leading to the bottom-trailing corner; `a` is its upper-right edge. The other
    // runs from the bottom-leading to the top-trailing corner; `a` is its upper-left edge.
    let downRight = band(1, -1)
    let upRight = band(-1, -1)
    let sectors: [(UnitPoint, [Line])] = [
      (u(center.x, center.y - 0.4), [downRight.a, upRight.a]),
      (u(center.x + 0.4, center.y), [downRight.a, upRight.b]),
      (u(center.x, center.y + 0.4), [downRight.b, upRight.b]),
      (u(center.x - 0.4, center.y), [downRight.b, upRight.a]),
    ]
    // Each cap lies beyond an arm's end at `(dx, dy) * armEnd` from the center, between the band's edges and
    // across the end.
    func cap(_ dx: Double, _ dy: Double, of band: (a: Line, b: Line)) -> (UnitPoint, [Line]) {
      let end = u(center.x + armEnd * dx, center.y + armEnd * dy)
      return (
        u(center.x + (armEnd + 0.1) * dx, center.y + (armEnd + 0.1) * dy),
        [band.a, band.b, Line(a: end, b: u(end.x + dy, end.y - dx))]
      )
    }
    let caps = [
      cap(1, 1, of: downRight), cap(-1, -1, of: downRight),
      cap(1, -1, of: upRight), cap(-1, 1, of: upRight),
    ]
    return (sectors + caps).flatMap { reference, lines in
      fill(lines.map { HalfPlane(a: $0.a, b: $0.b, reference: reference) }, disk: disk)
    }
  }

  /// `checkmark.circle.fill`: a disk with a check mark knocked out of it, a leg from `start` down to `vertex` and
  /// one from `vertex` up to `end`, the bands `bandWidth` wide. The disk falls into seven pieces, each bounded by
  /// the lines along the bands' edges and across their ends, given in a frame whose origin is `vertex`, whose x
  /// axis runs along the longer leg towards its end and whose y axis clockwise across it, away from the shorter leg.
  func diskKnockedOutByCheckmark(
    center: UnitPoint, diameter: Double, start: UnitPoint, vertex: UnitPoint, end: UnitPoint,
    bandWidth: Double
  ) -> [DrawOp] {
    let disk = Disk(center: center, diameter: diameter)
    let long = u(end.x - vertex.x, end.y - vertex.y)
    let longLength = (long.x * long.x + long.y * long.y).squareRoot()
    let short = u(start.x - vertex.x, start.y - vertex.y)
    let shortLength = (short.x * short.x + short.y * short.y).squareRoot()
    guard longLength > 0, shortLength > 0 else { return [] }
    let along = u(long.x / longLength, long.y / longLength)
    let across = u(-along.y, along.x)
    let h = bandWidth / 2

    func local(_ x: Double, _ y: Double) -> UnitPoint {
      u(vertex.x + along.x * x + across.x * y, vertex.y + along.y * x + across.y * y)
    }
    func xLine(_ x: Double) -> Line { Line(a: local(x, -1), b: local(x, 2)) }
    func yLine(_ y: Double) -> Line { Line(a: local(-1, y), b: local(2, y)) }
    // The shorter leg runs along -y from the vertex and the longer along +x; each piece is named for where it lies.
    let pieces: [(UnitPoint, [Line])] = [
      (local(1, -1), [xLine(h), yLine(-h)]),
      (local(longLength + 0.1, 0), [xLine(longLength), yLine(-h), yLine(h)]),
      (local(1, 1), [xLine(h), yLine(h)]),
      (local(-h / 2, h / 2), [xLine(-h), xLine(0), yLine(0), yLine(h)]),
      (local(-0.3, 0), [xLine(-h), yLine(-shortLength), yLine(h)]),
      (local(-1, 1), [xLine(h), yLine(h)]),
      (local(0, -1), [xLine(h), yLine(-shortLength)]),
    ]
    return pieces.flatMap { reference, lines in
      fill(lines.map { HalfPlane(a: $0.a, b: $0.b, reference: reference) }, disk: disk)
    }
  }

  /// `trash`: a lid wider than the can under it, a handle over the lid, and the can's sides straight down from
  /// the lid to its rounded bottom.
  func trash() -> [DrawOp] {
    let s = Self.stroke
    let lidY = 0.22
    let bodyX = 0.2
    let bodyWidth = 0.6
    let bottomY = 0.93
    let radius = 0.12
    // The can's bottom is the lower part of a rounded square of the body's width; its top corners end this far
    // down, where the sides take over.
    let cornerEnd = bottomY - bodyWidth + radius
    let sideX = bodyX + s / 2
    var ops =
      bar(from: u(0.38, 0.07), to: u(0.62, 0.07), width: s)
      + bar(from: u(0.1, lidY), to: u(0.9, lidY), width: s)
    ops += squareBar(from: u(sideX, lidY + s / 2), to: u(sideX, cornerEnd), width: s)
    ops += squareBar(from: u(1 - sideX, lidY + s / 2), to: u(1 - sideX, cornerEnd), width: s)
    ops += clipped(
      x: 0, y: cornerEnd, width: 1, height: 1,
      [
        strokeRoundRect(
          x: bodyX, y: bottomY - bodyWidth, width: bodyWidth, height: bodyWidth, radius: radius,
          lineWidth: s)
      ])
    return ops
  }

  /// `arrow.clockwise`: a ring open at its top-trailing quarter, with a filled head at its end there pointing the
  /// way the ring runs.
  func circularArrow() -> [DrawOp] {
    let s = Self.stroke
    let center = u(0.5, 0.5)
    let diameter = 0.82
    let headAngle = -70.0
    let radius = (diameter - s) / 2
    let base = u(center.x + radius * cosine(headAngle), center.y + radius * sine(headAngle))
    // The way the ring runs at its end, clockwise, and across it.
    let along = u(-sine(headAngle), cosine(headAngle))
    let across = u(-along.y, along.x)
    let tip = u(base.x + along.x * 0.24, base.y + along.y * 0.24)
    let cornerA = u(base.x + across.x * 0.14, base.y + across.y * 0.14)
    let cornerB = u(base.x - across.x * 0.14, base.y - across.y * 0.14)
    return arc(at: center, diameter: diameter, width: s, from: headAngle, span: 300)
      + polygon([tip, cornerA, cornerB])
  }

  /// A rounded square open in the middle of its top side, where the arrow of `square.and.arrow.up` and
  /// `square.and.arrow.down` passes through it: the square's stroke in three pieces around the opening.
  func squareWithOpenTop() -> [DrawOp] {
    let s = Self.stroke
    let square = strokeRoundRect(
      x: 0.14, y: 0.32, width: 0.72, height: 0.58, radius: 0.12, lineWidth: s)
    var ops = clipped(x: 0, y: 0, width: 0.4, height: 1, [square])
    ops += clipped(x: 0.6, y: 0, width: 0.4, height: 1, [square])
    ops += clipped(x: 0.4, y: 0.32 + s, width: 0.2, height: 0.68, [square])
    return ops
  }

  /// `hammer`: a head lying across the top-trailing corner with a handle from under it to the bottom-leading one.
  func hammer() -> [DrawOp] {
    let headCenter = u(0.62, 0.36)
    let headAngle = 42.0
    let along = u(cosine(headAngle), sine(headAngle))
    // Across the head, towards its handle.
    let inward = u(-along.y, along.x)
    // The middle of the head's edge on the handle's side, where the handle leaves the head.
    let handleStart = u(headCenter.x + inward.x * 0.12, headCenter.y + inward.y * 0.12)
    let headEdge = Line(a: handleStart, b: u(handleStart.x + along.x, handleStart.y + along.y))
    let handleSide = u(handleStart.x + inward.x * 0.1, handleStart.y + inward.y * 0.1)
    let c = point(headCenter)
    let headLength = length(0.46)
    let headWidth = length(0.24)
    // The handle runs into the head and is cut at the head's edge, so that it meets the head flush.
    let handleEnd = u(handleStart.x - inward.x * 0.1, handleStart.y - inward.y * 0.1)
    return [
      .save,
      .translate(x: c.x, y: c.y),
      .rotate(degrees: headAngle),
      .fillRoundedRect(
        Rect(x: -headLength / 2, y: -headWidth / 2, width: headLength, height: headWidth),
        cornerRadius: length(0.05), color),
      .restore,
    ]
      + clipped(
        [HalfPlane(a: headEdge.a, b: headEdge.b, reference: handleSide)],
        bar(from: u(0.14, 0.88), to: handleEnd, width: 0.14))
  }

  /// `wrench`: a head open towards the top-trailing corner, on a handle running down to the bottom-leading one.
  func wrench() -> [DrawOp] {
    let center = u(0.66, 0.34)
    let jawAngle = -45.0
    let along = u(cosine(jawAngle), sine(jawAngle))
    let across = u(-along.y, along.x)
    let half = 0.08
    func local(_ x: Double, _ y: Double) -> UnitPoint {
      u(center.x + along.x * x + across.x * y, center.y + along.y * x + across.y * y)
    }
    let disk = Disk(center: center, diameter: 0.38)
    // The mouth of the jaw is open from the center outwards, `half` either side of its axis.
    let mouth = Line(a: local(0, -1), b: local(0, 1))
    let sideA = Line(a: local(-1, half), b: local(1, half))
    let sideB = Line(a: local(-1, -half), b: local(1, -half))
    let head =
      fill([HalfPlane(a: mouth.a, b: mouth.b, reference: local(-0.3, 0))], disk: disk)
      + fill(
        [
          HalfPlane(a: mouth.a, b: mouth.b, reference: local(0.3, half + 0.05)),
          HalfPlane(a: sideA.a, b: sideA.b, reference: local(0.3, half + 0.05)),
        ], disk: disk)
      + fill(
        [
          HalfPlane(a: mouth.a, b: mouth.b, reference: local(0.3, -half - 0.05)),
          HalfPlane(a: sideB.a, b: sideB.b, reference: local(0.3, -half - 0.05)),
        ], disk: disk)
    // The handle runs into the head and is cut at the tangent to the rim, so that it meets the rim flush.
    let rim = u(center.x - 0.19 * along.x, center.y - 0.19 * along.y)
    return head
      + clipped(
        [halfPlane(at: rim, perpendicularTo: u(-along.x, -along.y), keeping: u(0.16, 0.9))],
        bar(
          from: u(0.16, 0.9), to: u(center.x - 0.1 * along.x, center.y - 0.1 * along.y), width: 0.16
        ))
  }

  /// `lock`: a shackle over a body with a keyhole slot knocked out of its middle.
  func lock() -> [DrawOp] {
    let s = Self.stroke
    let body = fillRoundRect(x: 0.16, y: 0.44, width: 0.68, height: 0.46, radius: 0.1)
    let slotX = 0.45
    let slotWidth = 0.1
    let slotTop = 0.56
    let slotBottom = 0.78
    var ops = arc(at: u(0.5, 0.44), diameter: 0.5, width: s, from: 180, span: 180)
    ops += clipped(x: 0.16, y: 0.44, width: slotX - 0.16, height: 0.46, [body])
    ops += clipped(
      x: slotX + slotWidth, y: 0.44, width: 0.84 - slotX - slotWidth, height: 0.46, [body])
    ops += clipped(x: slotX, y: 0.44, width: slotWidth, height: slotTop - 0.44, [body])
    ops += clipped(x: slotX, y: slotBottom, width: slotWidth, height: 0.9 - slotBottom, [body])
    return ops
  }

  /// `eye`: an almond of two arcs with the pupil filled.
  func eye() -> [DrawOp] {
    let s = Self.stroke
    let lidRadius: Double = 0.486
    return arc(
      at: u(0.5, 0.22 + lidRadius), diameter: 2 * lidRadius + s, width: s, from: 205, span: 130
    )
      + arc(
        at: u(0.5, 0.78 - lidRadius), diameter: 2 * lidRadius + s, width: s, from: 25, span: 130)
      + [dot(at: u(0.5, 0.5), diameter: 0.26)]
  }
}
