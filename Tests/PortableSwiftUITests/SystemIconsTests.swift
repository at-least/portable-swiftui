import Foundation
import PortableSwiftUI
import Testing

/// The rectangle each drawing command names, or `nil` for a command that names none: a transform, a `fill` over
/// the clips before it, a layer or a `save` or `restore`.
private func drawnRect(_ op: DrawOp) -> Rect? {
  switch op {
  case .fillRect(let rect, _), .fillRoundedRect(let rect, _, _),
    .strokeRoundedRect(let rect, _, _, _),
    .shadow(let rect, _, _, _), .fillSquircle(let rect, _, _), .strokeSquircle(let rect, _, _, _),
    .clipRoundedRect(let rect, _, _), .fillLinearGradient(let rect, _, _, _, _, _),
    .innerBorder(let rect, _, _, _, _), .backdropBlur(let rect, _, _, _),
    .blurShadow(let rect, _, _, _, _, _, _),
    .image(_, let rect):
    return rect
  case .text(_, _, let point, _):
    return Rect(x: point.x, y: point.y, width: 0, height: 0)
  case .clip, .save, .restore, .translate, .scale, .rotate, .saveLayer, .fill:
    return nil
  }
}

/// The numbers a command carries that are not in its rectangle or its color: a radius, a width, an angle, a
/// translation, an opacity or a gradient stop.
private func scalars(_ op: DrawOp) -> [Double] {
  switch op {
  case .fillRect, .save, .restore, .clip, .fill, .image:
    return []
  case .translate(let x, let y): return [x, y]
  case .fillRoundedRect(_, let radius, _): return [radius]
  case .strokeRoundedRect(_, let radius, let lineWidth, _): return [radius, lineWidth]
  case .shadow(_, let radius, let elevation, _): return [radius, elevation]
  case .scale(let x, let y): return [x, y]
  case .rotate(let degrees): return [degrees]
  case .saveLayer(_, let opacity): return [opacity]
  case .backdropBlur(_, let radius, let sigma, _): return [radius, sigma]
  case .clipRoundedRect(_, let radius, _): return [radius]
  case .fillSquircle(_, let radius, _), .strokeSquircle(_, let radius, _, _): return [radius]
  case .fillLinearGradient(_, let radius, _, let start, let end, let stops):
    return [radius, start.x, start.y, end.x, end.y] + stops.map(\.location)
  case .blurShadow(_, let radius, _, let offset, let sigma, let spread, _):
    return [radius, offset.x, offset.y, sigma, spread]
  case .innerBorder(_, let radius, _, let width, let stops):
    return [radius, width] + stops.map(\.location)
  case .text(_, let style, _, let width):
    return [style.size, style.letterSpacing, width]
  }
}

private func colorComponents(_ color: Color) -> [Double] {
  [color.red, color.green, color.blue, color.alpha]
}

/// Every color a command draws with.
private func colors(_ op: DrawOp) -> [Color] {
  switch op {
  case .fillRect(_, let color), .fillRoundedRect(_, _, let color),
    .strokeRoundedRect(_, _, _, let color),
    .shadow(_, _, _, let color), .fillSquircle(_, _, let color),
    .strokeSquircle(_, _, _, let color),
    .fill(let color), .backdropBlur(_, _, _, let color), .blurShadow(_, _, _, _, _, _, let color):
    return [color]
  case .fillLinearGradient(_, _, _, _, _, let stops): return stops.map(\.color)
  case .innerBorder(_, _, _, _, let stops): return stops.map(\.color)
  case .text(_, let style, _, _): return [style.color]
  case .clip, .save, .restore, .translate, .scale, .rotate, .saveLayer, .clipRoundedRect, .image:
    return []
  }
}

private func isBalanced(_ ops: [DrawOp]) -> Bool {
  var depth = 0
  for op in ops {
    switch op {
    case .save, .saveLayer: depth += 1
    case .restore:
      depth -= 1
      if depth < 0 { return false }
    default: break
    }
  }
  return depth == 0
}

/// Where in the frame the corners of each drawn rectangle lie that no clip bounds, with the `save`, `restore`,
/// `translate` and `rotate` before it carried out: a bar is drawn in a frame moved and turned to lie along it. A
/// rectangle drawn under a clip, and a `fill`, lie within what the clips since the last `save` leave, and are not
/// listed.
/// The rectangles clipped by the commands that move the frame to `at`, turn it by `turned` degrees and clip:
/// the half-planes a joint or a crossing is cut along.
private func clips(at: Point, turned: Double, in ops: [DrawOp]) -> [Rect] {
  clipCommands(at: at, in: ops).filter { abs($0.turn - turned) < 1e-9 }.map(\.rect)
}

/// The angles the commands turn the frame at `at` by before a clip.
private func clipTurns(at: Point, in ops: [DrawOp]) -> [Double] {
  clipCommands(at: at, in: ops).map(\.turn)
}

private func clipCommands(at: Point, in ops: [DrawOp]) -> [(turn: Double, rect: Rect)] {
  var commands: [(turn: Double, rect: Rect)] = []
  var index = 0
  while index + 3 < ops.count {
    if case .translate(let x, let y) = ops[index + 1], case .rotate(let degrees) = ops[index + 2],
      case .clip(let rect) = ops[index + 3], abs(x - at.x) < 1e-9, abs(y - at.y) < 1e-9
    {
      commands.append((degrees, rect))
      index += 4
    } else {
      index += 1
    }
  }
  return commands
}

private func drawnCorners(_ ops: [DrawOp]) -> [Point] {
  var saved: [(origin: Point, angle: Double, clipped: Bool)] = []
  var origin = Point(x: 0, y: 0)
  var angle = 0.0
  var clipped = false
  var corners: [Point] = []
  func placed(_ x: Double, _ y: Double) -> Point {
    let radians = angle * .pi / 180
    return Point(
      x: origin.x + cos(radians) * x - sin(radians) * y,
      y: origin.y + sin(radians) * x + cos(radians) * y)
  }
  for op in ops {
    switch op {
    case .save, .saveLayer:
      saved.append((origin, angle, clipped))
      clipped = false
    case .restore:
      if let top = saved.popLast() {
        origin = top.origin
        angle = top.angle
        clipped = top.clipped
      }
    case .translate(let x, let y):
      origin = placed(x, y)
    case .rotate(let degrees):
      angle += degrees
    case .clip, .clipRoundedRect:
      clipped = true
    case .scale, .fill:
      break
    default:
      if let rect = drawnRect(op), !clipped {
        corners.append(contentsOf: [
          placed(rect.x, rect.y), placed(rect.maxX, rect.y), placed(rect.x, rect.maxY),
          placed(rect.maxX, rect.maxY),
        ])
      }
    }
  }
  return corners
}

private func rectsAndNumbers(of ops: [DrawOp]) -> (rects: [Rect], numbers: [Double]) {
  var rects: [Rect] = []
  var numbers: [Double] = []
  for op in ops {
    if let rect = drawnRect(op) { rects.append(rect) }
    numbers.append(contentsOf: scalars(op))
    for color in colors(op) { numbers.append(contentsOf: colorComponents(color)) }
    if case .clip(let rect) = op {
      numbers.append(contentsOf: [rect.x, rect.y, rect.width, rect.height])
    }
  }
  return (rects, numbers)
}

/// Whether `point` is inside the rectangle `rect` with corners rounded to `radius`, grown by `outset`.
private func isInside(_ point: Point, _ rect: Rect, radius: Double, outset: Double = 0) -> Bool {
  let dx = max(rect.x + radius - point.x, point.x - (rect.maxX - radius), 0)
  let dy = max(rect.y + radius - point.y, point.y - (rect.maxY - radius), 0)
  if dx > 0 && dy > 0 { return (dx * dx + dy * dy).squareRoot() <= radius + outset }
  return point.x >= rect.x - outset && point.x <= rect.maxX + outset && point.y >= rect.y - outset
    && point.y <= rect.maxY + outset
}

/// Whether `ops` put ink on `point`, by the commands the symbols are drawn with: fills, rounded rectangles filled
/// and stroked, and the clips, moves and turns around them.
private func isInked(_ point: Point, by ops: [DrawOp]) -> Bool {
  var saved: [(local: Point, clipped: Bool)] = []
  var local = point
  var clippedAway = false
  for op in ops {
    switch op {
    case .save:
      saved.append((local, clippedAway))
    case .restore:
      if let top = saved.popLast() { (local, clippedAway) = top }
    case .translate(let x, let y):
      local = Point(x: local.x - x, y: local.y - y)
    case .rotate(let degrees):
      let radians = -degrees * .pi / 180
      local = Point(
        x: cos(radians) * local.x - sin(radians) * local.y,
        y: sin(radians) * local.x + cos(radians) * local.y)
    case .clip(let rect):
      if !isInside(local, rect, radius: 0) { clippedAway = true }
    case .clipRoundedRect(let rect, let radius, _):
      if !isInside(local, rect, radius: radius) { clippedAway = true }
    case .fill:
      if !clippedAway { return true }
    case .fillRect(let rect, _):
      if !clippedAway && isInside(local, rect, radius: 0) { return true }
    case .fillRoundedRect(let rect, let radius, _):
      if !clippedAway && isInside(local, rect, radius: radius) { return true }
    case .strokeRoundedRect(let rect, let radius, let width, _):
      let inner = Rect(
        x: rect.x + width / 2, y: rect.y + width / 2, width: rect.width - width,
        height: rect.height - width)
      if !clippedAway && isInside(local, rect, radius: radius, outset: width / 2)
        && !isInside(local, inner, radius: max(0, radius - width / 2))
      {
        return true
      }
    default:
      Issue.record("isInked does not read \(op)")
    }
  }
  return false
}

@MainActor
struct SystemIconsTests {
  private let ink = Color(red: 0.1, green: 0.2, blue: 0.3, opacity: 0.85)
  private let frame = Rect(x: 3, y: 5, width: 20, height: 20)

  @Test func `every supported name draws a balanced frame of finite commands within its frame`()
    throws
  {
    let names = SystemIcons.supportedNames.sorted()
    try #require(names.count == 47, "the 47 symbols of the task, \(names.count) found")
    for name in names {
      let ops = SystemIcons.drawOps(for: name, in: frame, color: ink)
      try #require(!ops.isEmpty, "\(name) draws something")
      #expect(isBalanced(ops), "\(name): every save has its restore")
      let (rects, numbers) = rectsAndNumbers(of: ops)
      let allFinite = numbers.allSatisfy { $0.isFinite }
      #expect(allFinite, "\(name): every number is finite")
      let allRectsFinite = rects.allSatisfy { rect in
        [rect.x, rect.y, rect.width, rect.height].allSatisfy { $0.isFinite }
      }
      #expect(allRectsFinite, "\(name): every rectangle is finite")
      let corners = drawnCorners(ops)
      let fills = ops.contains { op in
        if case .fill = op { return true }
        return false
      }
      let drawsShape = fills || !rects.isEmpty
      try #require(drawsShape, "\(name) draws a shape")
      // Every drawn rectangle no clip bounds, where its transforms place it, lies within the frame.
      let outside = corners.filter { corner in
        corner.x < frame.x - 1e-9 || corner.x > frame.maxX + 1e-9 || corner.y < frame.y - 1e-9
          || corner.y > frame.maxY + 1e-9
      }
      #expect(outside.isEmpty, "\(name): every drawn corner within the frame, found \(outside)")
    }
  }

  @Test func `every supported name draws its own picture, none of them the placeholder`() throws {
    let names = SystemIcons.supportedNames.sorted()
    let placeholder = SystemIcons.drawOps(for: "no.such.symbol", in: frame, color: ink)
    var pictures: [String: String] = [:]
    for name in names {
      #expect(SystemIcons.isSupported(name))
      let picture = SystemIcons.drawOps(for: name, in: frame, color: ink).snapshot
      #expect(picture != placeholder.snapshot, "\(name) is drawn, not the placeholder")
      if let other = pictures[picture] {
        Issue.record("\(name) draws what \(other) draws")
      }
      pictures[picture] = name
    }
    // The names of the task are all there.
    for wanted in [
      "magnifyingglass", "plus", "minus", "xmark", "xmark.circle.fill", "checkmark",
      "checkmark.circle.fill", "chevron.left", "chevron.right", "chevron.up", "chevron.down",
      "ellipsis",
      "sidebar.left", "trash", "folder", "doc", "doc.text", "gear", "gearshape", "arrow.clockwise",
      "arrow.counterclockwise", "square.and.arrow.up", "square.and.arrow.down", "externaldrive",
      "clock",
      "tablecells", "terminal", "hammer", "wrench", "info.circle", "exclamationmark.triangle",
      "person", "lock",
      "key", "eye", "eye.slash", "star", "star.fill", "line.3.horizontal.decrease.circle",
      "slider.horizontal.3", "play.fill", "pause.fill", "stop.fill", "backward.fill",
      "forward.fill",
      "speaker.wave.2.fill", "speaker.slash.fill",
    ] {
      #expect(SystemIcons.supportedNames.contains(wanted), "\(wanted)")
    }
  }

  @Test
  func `an unknown name draws the placeholder: a rounded square with a slash, the same every time`()
    throws
  {
    #expect(!SystemIcons.isSupported("no.such.symbol"))
    let first = SystemIcons.drawOps(for: "no.such.symbol", in: frame, color: ink)
    let second = SystemIcons.drawOps(for: "another.unknown", in: frame, color: ink)
    #expect(first == second)
    #expect(first == SystemIcons.unknownSymbol(in: frame, color: ink))
    // A square a tenth of the frame in from its edges, its outline lying within it, and a slash from the
    // bottom-leading to the top-trailing corner.
    let lineWidth = 20 * 0.09
    let outline: Rect? = first.compactMap { op in
      if case .strokeRoundedRect(let rect, _, _, _) = op { return rect }
      return nil
    }.first
    #expect(
      outline
        == Rect(
          x: 5 + lineWidth / 2, y: 7 + lineWidth / 2, width: 16 - lineWidth, height: 16 - lineWidth)
    )
    #expect(
      first.contains {
        if case .strokeRoundedRect(_, let radius, let width, let color) = $0 {
          return abs(radius - (4 - lineWidth / 2)) < 1e-9 && width == lineWidth && color == ink
        }
        return false
      })
    #expect(
      first.contains {
        if case .rotate(let degrees) = $0 { return abs(abs(degrees) - 45) < 1e-9 }
        return false
      })
    let corners = drawnCorners(first)
    let (_, numbers) = rectsAndNumbers(of: first)
    #expect(!corners.isEmpty)
    let allFinite = numbers.allSatisfy { $0.isFinite }
    #expect(allFinite)
    let balanced = isBalanced(first)
    #expect(balanced)
  }

  @Test func `a frame without area or at an infinite place draws nothing`() {
    for rect in [
      Rect(x: 0, y: 0, width: 0, height: 10), Rect(x: 0, y: 0, width: 10, height: -1),
      Rect(x: 0, y: 0, width: 0, height: 0), Rect(x: .nan, y: 0, width: 10, height: 10),
      Rect(x: 0, y: 0, width: .infinity, height: 10),
    ] {
      #expect(SystemIcons.drawOps(for: "plus", in: rect, color: ink).isEmpty, "\(rect)")
      #expect(SystemIcons.drawOps(for: "no.such.symbol", in: rect, color: ink).isEmpty, "\(rect)")
    }
  }

  @Test func `the same symbol in the same frame draws the same commands, scaled with the frame`() {
    let small = SystemIcons.drawOps(
      for: "trash", in: Rect(x: 0, y: 0, width: 14, height: 14), color: ink)
    #expect(
      small
        == SystemIcons.drawOps(
          for: "trash", in: Rect(x: 0, y: 0, width: 14, height: 14), color: ink))
    // Twice the frame, twice every position and size of a drawn rectangle.
    let big = SystemIcons.drawOps(
      for: "trash", in: Rect(x: 0, y: 0, width: 28, height: 28), color: ink)
    #expect(big.count == small.count)
    for (a, b) in zip(small, big) {
      if let ra = drawnRect(a), let rb = drawnRect(b) {
        #expect(abs(rb.x - ra.x * 2) < 1e-9)
        #expect(abs(rb.y - ra.y * 2) < 1e-9)
        #expect(abs(rb.width - ra.width * 2) < 1e-9)
        #expect(abs(rb.height - ra.height * 2) < 1e-9)
      }
    }
  }

  @Test func `angles are those of the lines they turn to`() {
    // A filled triangle is clipped once per side, each clip a rectangle turned to lie along the side: the turns
    // are the sides' directions, as atan2 gives them, the first from the frame and each next from the side before.
    let frame = Rect(x: 0, y: 0, width: 1, height: 1)
    let ops = SystemIcons.drawOps(for: "play.fill", in: frame, color: ink)
    let turns = ops.compactMap { op -> Double? in
      if case .rotate(let degrees) = op { return degrees }
      return nil
    }
    let vertices = [(0.2, 0.08), (0.9, 0.5), (0.2, 0.92)]
    var expected: [Double] = []
    for index in vertices.indices {
      let a = vertices[index]
      let b = vertices[(index + 1) % 3]
      expected.append(atan2(b.1 - a.1, b.0 - a.0) * 180 / .pi)
    }
    #expect(turns.count == 3)
    #expect(abs(turns[0] - expected[0]) < 1e-9)
    #expect(abs(turns[1] - (expected[1] - expected[0])) < 1e-9)
    #expect(abs(turns[2] - (expected[2] - expected[1])) < 1e-9)

    // The teeth of a gear stand every eighth of a turn: each starts at the ring's rim, 0.32 from the center along
    // the cosine and sine of its angle, exact at the quarter turns.
    let gear = SystemIcons.drawOps(for: "gear", in: frame, color: ink)
    let starts = gear.compactMap { op -> Point? in
      if case .translate(let x, let y) = op { return Point(x: x, y: y) }
      return nil
    }
    #expect(starts.count == 8)
    for (index, start) in starts.enumerated() {
      let angle = Double(index) * 45 * .pi / 180
      #expect(abs(start.x - (0.5 + 0.32 * cos(angle))) < 1e-12, "x of tooth \(index)")
      #expect(abs(start.y - (0.5 + 0.32 * sin(angle))) < 1e-12, "y of tooth \(index)")
    }
    #expect(
      abs(starts[1].x - starts[1].y) < 1e-12, "a diagonal tooth starts on the frame's diagonal")
    #expect(abs(starts[2].x - 0.5) < 1e-12, "the tooth at a quarter turn: x")
    #expect(abs(starts[2].y - 0.82) < 1e-12, "the tooth at a quarter turn: y")
    #expect(abs(starts[4].x - 0.18) < 1e-12, "the tooth at half a turn: x")
    #expect(abs(starts[4].y - 0.5) < 1e-12, "the tooth at half a turn: y")
    #expect(abs(starts[4].x - (0.5 - 0.32)) < 1e-15, "exact at the half turn")

    // The corner of a rounded triangle is an arc about the center the corner's geometry places: the tangent
    // point lies the radius times the tangent of half the corner's turn from the vertex along the side arriving
    // there, and the center the radius further into the polygon.
    let triangle = SystemIcons.drawOps(for: "exclamationmark.triangle", in: frame, color: ink)
    let centers = triangle.compactMap { op -> Point? in
      if case .translate(let x, let y) = op { return Point(x: x, y: y) }
      return nil
    }
    let apex = (x: 0.5, y: 0.08)
    let left = (x: 0.06, y: 0.88)
    let right = (x: 0.94, y: 0.88)
    let incoming = atan2(apex.y - left.y, apex.x - left.x)
    let outgoing = atan2(right.y - apex.y, right.x - apex.x)
    let turn = outgoing - incoming + 2 * .pi
    let radius = 0.1
    let along = radius * tan(turn / 2)
    let direction = (x: cos(incoming), y: sin(incoming))
    let tangent = (x: apex.x - direction.x * along, y: apex.y - direction.y * along)
    let inward = (x: -direction.y, y: direction.x)
    #expect(centers.count == 7, "three arcs, three sides and the bar of the exclamation mark")
    #expect(abs(centers[0].x - (tangent.x + inward.x * radius)) < 1e-9, "the apex's arc center x")
    #expect(abs(centers[0].y - (tangent.y + inward.y * radius)) < 1e-9, "the apex's arc center y")
    // The side from the apex to the right corner, the first of the three sides after the three arcs, begins at
    // that tangent point: the same distance from the apex along its own direction.
    let sideStart = (
      x: apex.x + cos(outgoing) * along, y: apex.y + sin(outgoing) * along
    )
    #expect(abs(centers[3].x - sideStart.x) < 1e-9)
    #expect(abs(centers[3].y - sideStart.y) < 1e-9)
  }

  @Test
  func `the bars of a joint are cut along one line through it, each keeping its own side`() {
    let frame = Rect(x: 0, y: 0, width: 20, height: 20)
    // The vertex of a chevron at (0.3, 0.5): both bars are cut there by a rectangle turned the same way, one
    // keeping the side its body lies on above the line and the other the side below, so that the half-disks of
    // the joint cover it once.
    let chevron = SystemIcons.drawOps(for: "chevron.left", in: frame, color: ink)
    let vertex = Point(x: 6, y: 10)
    let turns = clipTurns(at: vertex, in: chevron)
    #expect(turns.count == 2)
    #expect(turns[0] == turns[1], "one line for both bars")
    let cuts = clips(at: vertex, turned: turns[0], in: chevron)
    #expect(cuts.count == 2)
    #expect(cuts.allSatisfy { $0.width > 100 }, "each reaches past the frame")
    #expect(cuts[0].y == 0, "the first bar keeps one side")
    #expect(cuts[0].maxY > 0)
    #expect(cuts[1].maxY == 0, "the second bar the other")
    #expect(cuts[1].y < 0)
    // The arms of a cross are cut at the edges of the bar they cross: vertical lines through the middle, half
    // the width either side, the right arm keeping the right of its line and the left arm the left.
    let plus = SystemIcons.drawOps(for: "plus", in: frame, color: ink)
    let right = clips(at: Point(x: 10.9, y: 10), turned: 90, in: plus)
    let left = clips(at: Point(x: 9.1, y: 10), turned: 90, in: plus)
    #expect(right.count == 1)
    #expect(left.count == 1)
    #expect(
      right[0].maxY == 0,
      "turned 90 degrees, the frame's +y is the screen's left: the right arm keeps -y")
    #expect(left[0].y == 0)
  }

  @Test
  func
    `Image of a symbol is 14 pt by default, the font's size under a font, and fills a resizable frame`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      HStack(spacing: 10) {
        Image(systemName: "trash")
        Image(systemName: "trash").font(.system(size: 22))
        Image(systemName: "trash").resizable().frame(width: 40, height: 30)
        Image(systemName: "trash").resizable()
        Image(systemName: "trash").frame(width: 30, height: 30)
      }
      .padding(10)
    )
    _ = graph.render(surface: surface, in: Size(width: 200, height: 80))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let symbols = tree.children.filter { $0.info.label == "trash" }
    try #require(symbols.count == 5)
    #expect(symbols[0].info.bounds.size == Size(width: 14, height: 14), "the default size")
    #expect(symbols[1].info.bounds.size == Size(width: 22, height: 22), "the font's size")
    #expect(
      symbols[2].info.bounds.size == Size(width: 40, height: 30),
      "a resizable symbol fills its frame")
    // Resizable with no frame, the symbol takes the size it is proposed: the 34 pt the stack has left, 60 pt tall.
    #expect(
      symbols[3].info.bounds.size == Size(width: 34, height: 60),
      "a resizable symbol fills what it is offered")
    // Not resizable, it keeps its own 14 pt in the middle of a larger frame.
    #expect(
      symbols[4].info.bounds == Rect(x: 168, y: 33, width: 14, height: 14),
      "its own size inside a frame")
    #expect(symbols.allSatisfy { $0.info.role == .group })
  }

  @Test
  func `Image of a symbol draws in the foreground style, and reads its name to accessibility`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Image(systemName: "xmark.circle.fill").resizable().foregroundStyle(.red).frame(
        width: 30, height: 30)
    )
    let ops = graph.render(surface: surface, in: Size(width: 30, height: 30))
    #expect(!ops.isEmpty)
    for op in ops {
      for color in colors(op) {
        #expect(color == .red, "\(op)")
      }
    }
    // The symbol's own drawing, in its frame, with that color.
    #expect(
      ops
        == SystemIcons.drawOps(
          for: "xmark.circle.fill", in: Rect(x: 0, y: 0, width: 30, height: 30), color: .red))
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.label) == ["xmark.circle.fill"])

    // A name that is no symbol draws the placeholder, in the same way.
    let unknown = graph.addSurface(
      Image(systemName: "no.such.symbol").resizable().foregroundStyle(.blue).frame(
        width: 16, height: 16)
    )
    #expect(
      graph.render(surface: unknown, in: Size(width: 16, height: 16))
        == SystemIcons.drawOps(
          for: "no.such.symbol", in: Rect(x: 0, y: 0, width: 16, height: 16), color: .blue))
  }

  @Test func `Image of pixels is as it was, and tells pixels from a symbol`() throws {
    let buffer = try ImageBuffer(width: 2, height: 1, rgbaBytes: Array(repeating: 255, count: 8))
    let pixels = Image(buffer, scale: 2)
    #expect(pixels.buffer == buffer)
    #expect(pixels.scale == 2)
    #expect(pixels.systemName == nil)
    #expect(!pixels.isResizable)
    #expect(pixels.resizable().isResizable)
    #expect(pixels.resizable().buffer == buffer)

    let symbol = Image(systemName: "star.fill")
    #expect(symbol.buffer == nil)
    #expect(symbol.systemName == "star.fill")
    #expect(symbol.scale == 1)
    #expect(symbol.resizable().systemName == "star.fill")
    #expect(Image(systemName: "star.fill") == symbol, "two images of one symbol are equal")
    #expect(Image(systemName: "star.fill") != Image(systemName: "star"))
    #expect(Image(systemName: "star") != Image(systemName: "star").resizable())

    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack {
        pixels
        pixels.resizable().frame(width: 8, height: 4)
      })
    let ops = graph.render(surface: surface, in: Size(width: 20, height: 20))
    var imageRects: [Rect] = []
    for op in ops {
      if case .image(let drawn, let rect) = op {
        #expect(drawn == buffer)
        imageRects.append(rect)
      }
    }
    // Two pixels at two to a point are 1 x 0.5 pt; resizable, they fill the frame.
    #expect(imageRects.map(\.size) == [Size(width: 1, height: 0.5), Size(width: 8, height: 4)])
  }

  /// A frame of 100 points, so that a point of the symbol's unit square is that many hundredths.
  private let hundred = Rect(x: 0, y: 0, width: 100, height: 100)

  @Test func `the exclamation mark in the triangle has its bar above its dot`() {
    let ops = SystemIcons.drawOps(for: "exclamationmark.triangle", in: hundred, color: ink)
    // The dot is wider than the bar, so that 5.5 points off the middle are on the dot alone.
    #expect(isInked(Point(x: 55.5, y: 72), by: ops))
    #expect(!isInked(Point(x: 55.5, y: 44), by: ops))
    #expect(isInked(Point(x: 50, y: 48), by: ops))
    #expect(!isInked(Point(x: 50, y: 64), by: ops), "the gap between the bar and the dot")
  }

  @Test(arguments: ["arrow.clockwise", "arrow.counterclockwise"])
  func `the arrow's head points into the opening of its ring`(name: String) {
    let ops = SystemIcons.drawOps(for: name, in: hundred, color: ink)
    /// The point of the ring's middle line at `degrees` clockwise from the right of the clockwise arrow.
    func onRing(_ degrees: Double) -> Point {
      let radians = degrees * .pi / 180
      let x = 36.5 * cos(radians)
      return Point(x: 50 + (name == "arrow.clockwise" ? x : -x), y: 50 + 36.5 * sin(radians))
    }
    // The head is at -70 degrees and points clockwise, over an opening that reaches to -10 degrees.
    for degrees in [-25.0, -15] {
      #expect(!isInked(onRing(degrees), by: ops), "open at \(degrees) degrees")
    }
    for degrees in [-130.0, -100, -80, 0, 90, 180] {
      #expect(isInked(onRing(degrees), by: ops), "ring at \(degrees) degrees")
    }
  }

  @Test func `the check mark knocked out of the disk has a square outer corner at its vertex`() {
    let ops = SystemIcons.drawOps(for: "checkmark.circle.fill", in: hundred, color: ink)
    // A frame at the vertex of the check mark, `x` running up the longer leg and `y` across it, away from the
    // shorter one; the bands are 13 points wide.
    let (dx, dy) = (31.0, -37.0)
    let length = (dx * dx + dy * dy).squareRoot()
    func local(_ x: Double, _ y: Double) -> Point {
      Point(x: 43 + (dx * x - dy * y) / length, y: 68 + (dy * x + dx * y) / length)
    }
    for (x, y) in [(-1.0, 1.0), (-3.25, 3.25), (-5.5, 5.5)] {
      #expect(!isInked(local(x, y), by: ops), "knocked out at (\(x), \(y))")
    }
    for (x, y) in [(-8.0, 3.0), (-3.0, 8.0), (-8.0, 8.0)] {
      #expect(isInked(local(x, y), by: ops), "ink at (\(x), \(y))")
    }
  }
}
