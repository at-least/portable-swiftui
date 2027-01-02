import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform
import TestSupport
import Testing

/// What a frame drawn with no window looks like on `lavapipe` at the four scales a window has: the multisampling of the
/// pinned Impeller, the hairline of `innerBorder`, the device pixels `SceneEncoder` puts edges on, and the pixels a
/// window and an offscreen frame of one size agree on.
@MainActor
struct PixelSnappingTests {
  private static let scales = [1.0, 1.25, 1.5, 2.0]
  private static let black = Color(red: 0, green: 0, blue: 0)
  private static let white = Color(red: 1, green: 1, blue: 1)
  private static let clear = Pixel(0, 0, 0, 0)
  private static let ink = Pixel(0, 0, 0, 255)
  private static let paper = Pixel(255, 255, 255, 255)
  private static let page = Size(width: 64, height: 56)

  /// One scale of the four, as a test's argument, with the pixels that the fill shows through the border of
  /// `aFillAndTheInnerBorderOverItShareTheirOuterEdges`: the area of the hole, a squircle of the rect inset by the
  /// border's width and of its corner radius less that width, as `lavapipe` draws it.
  struct Scale: Sendable, CustomTestStringConvertible {
    var scale: Double
    var pixelsOfTheHole: Int
    static let all = [
      Scale(scale: 1, pixelsOfTheHole: 1036), Scale(scale: 1.25, pixelsOfTheHole: 1684),
      Scale(scale: 1.5, pixelsOfTheHole: 2460), Scale(scale: 2, pixelsOfTheHole: 4192),
    ]
    var testDescription: String { "\(scale)x" }
  }

  /// One scale, one width of a border and one shape of its corner: the 16 a hairline comes in.
  struct Border: Sendable, CustomTestStringConvertible {
    var scale: Double
    var width: Double
    var continuous: Bool
    static let all =
      Scale.all.flatMap { scale in
        [0.5, 1.0].flatMap { width in
          [false, true].map { Border(scale: scale.scale, width: width, continuous: $0) }
        }
      }
    var testDescription: String {
      "\(width) pt, \(continuous ? "squircle" : "straight") corners, at \(scale)x"
    }
  }

  /// A `scale` that collapses a space: along both axes or along one of them, by which a width in device pixels is
  /// not to be taken.
  struct CollapsedScale: Sendable, CustomTestStringConvertible {
    var x: Double
    var y: Double
    static let all = [
      CollapsedScale(x: 0, y: 0), CollapsedScale(x: 0, y: 2), CollapsedScale(x: 2, y: 0),
    ]
    var testDescription: String { "scale(\(x), \(y))" }
  }

  /// The pixel column or row that an edge of points lies in at `scale`: `SceneEncoder` puts it on the nearest one.
  private func pixel(_ point: Double, _ scale: Double) -> Int { Int((point * scale).rounded()) }

  /// A rect at fractional points, so that nothing of it lies on a pixel by itself.
  private var fractionalRect: Rect { Rect(x: 10.3, y: 10.6, width: 40.4, height: 30.7) }

  private func blackStops() -> [GradientStop] {
    [GradientStop(color: Self.black, location: 0), GradientStop(color: Self.black, location: 1)]
  }

  /// The alpha of every pixel, as a set: the coverages a frame drew with.
  private func alphas(_ image: PixelImage) -> (all: Set<UInt8>, partlyCovered: Int) {
    var all = Set<UInt8>()
    var partlyCovered = 0
    for y in 0..<image.height {
      for x in 0..<image.width {
        let alpha = image[x, y].alpha
        all.insert(alpha)
        if alpha > 0 && alpha < 255 { partlyCovered += 1 }
      }
    }
    return (all, partlyCovered)
  }

  /// What is wrong with `image` along the middle row and the middle column of `rect` in the window, where the pixels
  /// outside it should be `outside` and the pixels inside it `ink`, each at its snapped place: nothing where all are.
  /// `ink` tells a pixel of the fill: of one color throughout, or opaque whatever its color, as a gradient's is.
  private func solidRectProblems(
    _ image: PixelImage, rect: Rect, scale: Double, outside: Pixel = Self.clear,
    ink: (Pixel) -> Bool = { $0 == Self.ink }
  ) -> [String] {
    let (left, top) = (pixel(rect.x, scale), pixel(rect.y, scale))
    let (right, bottom) = (pixel(rect.maxX, scale), pixel(rect.maxY, scale))
    let row = Int(((rect.y + rect.height / 2) * scale).rounded())
    let column = Int(((rect.x + rect.width / 2) * scale).rounded())
    var problems: [String] = []
    for x in 0..<left where image[x, row] != outside {
      problems.append("column \(x), before the rect, is \(image[x, row])")
    }
    for x in left..<right where !ink(image[x, row]) {
      problems.append("column \(x), in the rect, is \(image[x, row])")
    }
    for x in right..<image.width where image[x, row] != outside {
      problems.append("column \(x), after the rect, is \(image[x, row])")
    }
    for y in 0..<top where image[column, y] != outside {
      problems.append("row \(y), before the rect, is \(image[column, y])")
    }
    for y in top..<bottom where !ink(image[column, y]) {
      problems.append("row \(y), in the rect, is \(image[column, y])")
    }
    for y in bottom..<image.height where image[column, y] != outside {
      problems.append("row \(y), after the rect, is \(image[column, y])")
    }
    return problems
  }

  /// Whether `pixel` is `color`: opaque, and each channel within the two two-hundred-and-fifty-fifths that Impeller
  /// dithers a gradient by, as the fill of a track is drawn from a gradient of one color.
  private func isFill(_ pixel: Pixel, _ color: Pixel) -> Bool {
    guard pixel.alpha == 255 else { return false }
    return abs(Int(pixel.red) - Int(color.red)) <= 2
      && abs(Int(pixel.green) - Int(color.green)) <= 2
      && abs(Int(pixel.blue) - Int(color.blue)) <= 2
  }

  /// Opaque, and black to within the two two-hundred-and-fifty-fifths that Impeller dithers a gradient by: what is
  /// wrong with `pixel` as a border's, nothing where it is one.
  private func borderProblems(_ pixel: Pixel) -> [String] {
    var problems: [String] = []
    if pixel.alpha != 255 { problems.append("\(pixel) is not opaque") }
    if pixel.red > 2 { problems.append("\(pixel) is not black: red \(pixel.red)") }
    if pixel.green > 2 { problems.append("\(pixel) is not black: green \(pixel.green)") }
    if pixel.blue > 2 { problems.append("\(pixel) is not black: blue \(pixel.blue)") }
    return problems
  }

  /// The pinned Impeller draws its offscreen surfaces with 4x MSAA: the edge of a squircle takes the coverages of four
  /// samples a pixel, a quarter, a half and three quarters of the ink, where a surface without multisampling takes
  /// whole pixels only.
  @Test func anOffscreenSquircleEdgeTakesTheCoveragesOfFourSamples() throws {
    let image = try OffscreenRenderer(fonts: try TestFonts.registry()).image(
      of: [.fillSquircle(Rect(x: 12, y: 12, width: 96, height: 96), cornerRadius: 24, Self.black)],
      size: Size(width: 120, height: 120), scale: 1)
    let (all, partlyCovered) = alphas(image)
    let coverages = all.subtracting([0, 255]).sorted()
    print("MSAA: \(partlyCovered) partly covered pixels along the squircle, coverages \(coverages)")
    #expect(partlyCovered >= 20)
    // The resolve of four samples: a quarter, a half and three quarters of 255, each rounded.
    #expect(coverages == [64, 128, 191])
  }

  /// A hairline of half a point or one point, straight or round-cornered, is a solid line of pixels at every scale:
  /// one pixel wide where both widths are under two pixels, two where a point is two, and no pixel beside it partly
  /// covered.
  @Test(arguments: Border.all)
  func aStraightInnerBorderIsASolidLineOfWholePixels(border: Border) throws {
    let (scale, width, continuous) = (border.scale, border.width, border.continuous)
    let rect = fractionalRect
    let image = try OffscreenRenderer(fonts: try TestFonts.registry()).image(
      of: [
        .innerBorder(
          rect, cornerRadius: continuous ? 8 : 0, continuous: continuous, width: width,
          stops: blackStops())
      ], size: Self.page, scale: scale)
    let thick = max(1, Int((width * scale).rounded(.down)))
    let (left, top) = (pixel(rect.x, scale), pixel(rect.y, scale))
    let (right, bottom) = (pixel(rect.maxX, scale), pixel(rect.maxY, scale))
    let row = Int(25 * scale)
    let column = Int(30 * scale)

    // The middle row from the left: clear, the line, clear inside, the line, clear. The border is drawn from a gradient
    // source, which Impeller dithers by a two-hundred-and-fifty-fifth, so its ink is told by its alpha.
    for x in 0..<left { #expect(image[x, row].alpha == 0, "column \(x), before the left line") }
    for x in left..<(left + thick) {
      #expect(image[x, row].alpha == 255, "column \(x), of the left line")
    }
    for x in (left + thick)..<(right - thick) {
      #expect(image[x, row].alpha == 0, "column \(x), inside")
    }
    for x in (right - thick)..<right {
      #expect(image[x, row].alpha == 255, "column \(x), of the right line")
    }
    for x in right..<image.width {
      #expect(image[x, row].alpha == 0, "column \(x), after the right line")
    }
    // The middle column from the top, the same.
    for y in 0..<top { #expect(image[column, y].alpha == 0, "row \(y), before the top line") }
    for y in top..<(top + thick) {
      #expect(image[column, y].alpha == 255, "row \(y), of the top line")
    }
    for y in (top + thick)..<(bottom - thick) {
      #expect(image[column, y].alpha == 0, "row \(y), inside")
    }
    for y in (bottom - thick)..<bottom {
      #expect(image[column, y].alpha == 255, "row \(y), of the bottom line")
    }
    for y in bottom..<image.height {
      #expect(image[column, y].alpha == 0, "row \(y), after the bottom line")
    }
  }

  /// A fill and the inner border drawn over it have the same outer edge at every scale: the pixel the fill begins at
  /// is the pixel the border begins at, and the border covers every pixel the fill covers and no other.
  @Test(arguments: Scale.all)
  func aFillAndTheInnerBorderOverItShareTheirOuterEdges(scale example: Scale) throws {
    let scale = example.scale
    let rect = fractionalRect
    let thick = max(1, Int((1 * scale).rounded(.down)))
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let fill = try renderer.image(
      of: [.fillSquircle(rect, cornerRadius: 8, Self.white)], size: Self.page, scale: scale)
    let bordered = try renderer.image(
      of: [
        .fillSquircle(rect, cornerRadius: 8, Self.white),
        .innerBorder(rect, cornerRadius: 8, continuous: true, width: 1, stops: blackStops()),
      ], size: Self.page, scale: scale)

    var coverageDiffers = 0
    var paper = 0
    for y in 0..<fill.height {
      for x in 0..<fill.width {
        if (fill[x, y].alpha > 0) != (bordered[x, y].alpha > 0) { coverageDiffers += 1 }
        if bordered[x, y] == Self.paper { paper += 1 }
      }
    }
    #expect(coverageDiffers == 0)
    // The hole is the rect inset by the border's whole pixels, with its corner radius less the width: no more of the
    // fill shows, and no less.
    #expect(paper == example.pixelsOfTheHole)

    // Along the middle row: the fill's first pixel is the border's ink; the one inside it, the fill's paper.
    let row = Int(25 * scale)
    let left = pixel(rect.x, scale)
    let right = pixel(rect.maxX, scale)
    #expect(fill[left - 1, row] == Self.clear)
    #expect(fill[left, row] == Self.paper)
    #expect(borderProblems(bordered[left, row]) == [])
    #expect(bordered[left + thick, row] == Self.paper)
    #expect(fill[right - 1, row] == Self.paper)
    #expect(borderProblems(bordered[right - 1, row]) == [])
    #expect(bordered[right, row] == Self.clear)
    // The middle column from the top, the same.
    let column = Int(30 * scale)
    let top = pixel(rect.y, scale)
    let bottom = pixel(rect.maxY, scale)
    #expect(bordered[column, top - 1] == Self.clear)
    #expect(borderProblems(bordered[column, top]) == [])
    #expect(bordered[column, top + thick] == Self.paper)
    #expect(borderProblems(bordered[column, bottom - 1]) == [])
    #expect(bordered[column, bottom] == Self.clear)
  }

  /// A fill moved by a `translate`, inside a saved space and inside one saved within it, has its edges on the pixels
  /// of its place in the window at every scale, as has one drawn after the restore.
  @Test(arguments: Scale.all)
  func aFillInsideATranslatedSpaceIsSnappedToThePixelsOfItsPlace(scale: Scale) throws {
    let scale = scale.scale
    let image = try OffscreenRenderer(fonts: try TestFonts.registry()).image(
      of: [
        .save, .translate(x: 5.3, y: 7.25),
        .fillSquircle(Rect(x: 10.3, y: 10.6, width: 10, height: 8), cornerRadius: 0, Self.black),
        .save, .translate(x: 20.4, y: -10.4),
        .fillSquircle(Rect(x: 10.3, y: 10.6, width: 10, height: 8), cornerRadius: 0, Self.black),
        .restore,
        .restore,
        .fillSquircle(Rect(x: 50.3, y: 30.6, width: 8, height: 10), cornerRadius: 0, Self.black),
      ], size: Self.page, scale: scale)
    // The first at (15.6, 17.85) of the window, the second at (36, 7.45), the third at (50.3, 30.6): in rows and
    // columns of their own, so that each is seen alone along the middle of its row and of its column.
    var problems: [String] = []
    for rect in [
      Rect(x: 15.6, y: 17.85, width: 10, height: 8), Rect(x: 36, y: 7.45, width: 10, height: 8),
      Rect(x: 50.3, y: 30.6, width: 8, height: 10),
    ] {
      problems += solidRectProblems(image, rect: rect, scale: scale)
    }
    #expect(problems == [])
  }

  /// A saved layer takes nothing from the space around it: its `restore` closes the layer, as the display list
  /// builder's does, and the `save` and `scale` it was opened inside stay in their own right, so a fill after it has
  /// its edges on the pixels of its place in the window, exactly as in a frame with no layer in it.
  @Test(arguments: Scale.all)
  func aSavedLayerInsideAScaledSpaceLeavesTheSpaceAroundItAlone(scale example: Scale) throws {
    let scale = example.scale
    // In the space of scale 2: the fill lies at (20.6, 21.2) of the window, 20 by 16 points. The layer's content lies at
    // the top left of the page, away from the fill's middle row and column.
    let fill = Rect(x: 10.3, y: 10.6, width: 10, height: 8)
    let content = Rect(x: 0.3, y: 0.4, width: 4, height: 4)
    let around: [DrawOp] = [.save, .scale(x: 2, y: 2)]
    let after: [DrawOp] = [.fillSquircle(fill, cornerRadius: 0, Self.black), .restore]
    let layer: [DrawOp] = [
      .saveLayer(bounds: content, opacity: 0.5), .fillRect(content, Self.white), .restore,
    ]
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let withLayer = try renderer.image(of: around + layer + after, size: Self.page, scale: scale)
    let withoutLayer = try renderer.image(of: around + after, size: Self.page, scale: scale)

    let place = Rect(x: 20.6, y: 21.2, width: 20, height: 16)
    var problems = solidRectProblems(withLayer, rect: place, scale: scale)
    problems += solidRectProblems(withoutLayer, rect: place, scale: scale)
    #expect(problems == [])
    // Outside the layer's content, at (0.6, 0.8) of the window and 8 points square, the two frames draw the same
    // pixels. The content reaches every pixel its edges lie in, partly covered as the multisampling resolves them.
    let contentInWindow = Rect(x: 0.6, y: 0.8, width: 8, height: 8)
    let (columns, rows) = (
      Int((contentInWindow.maxX * scale).rounded(.up)),
      Int((contentInWindow.maxY * scale).rounded(.up))
    )
    var differing = 0
    for y in 0..<withLayer.height {
      for x in 0..<withLayer.width where x >= columns || y >= rows {
        if withLayer[x, y] != withoutLayer[x, y] { differing += 1 }
      }
    }
    #expect(differing == 0)
  }

  /// An inner border of no width, of a negative one or of one that is not a finite number draws nothing: no hairline
  /// comes of a width that asks for none, and no whole rect of an infinite one.
  @Test(arguments: [0.0, -1.0, Double.infinity, Double.nan])
  func anInnerBorderOfNoWidthDrawsNothing(width: Double) throws {
    let image = try OffscreenRenderer(fonts: try TestFonts.registry()).image(
      of: [
        .innerBorder(
          fractionalRect, cornerRadius: 8, continuous: true, width: width, stops: blackStops())
      ], size: Self.page, scale: 1)
    #expect(alphas(image).all.subtracting([0]).isEmpty, "width \(width)")
  }

  /// An inner border in a space that a `scale` has collapsed, along both axes or along one, draws nothing and ends
  /// well, and what is drawn after it, in the space around, is what is drawn without it: its width in device pixels
  /// is not taken by dividing by the scale that collapsed the space.
  @Test(arguments: CollapsedScale.all)
  func anInnerBorderInACollapsedSpaceDrawsNothing(collapsed: CollapsedScale) throws {
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let border = DrawOp.innerBorder(
      fractionalRect, cornerRadius: 8, continuous: true, width: 1, stops: blackStops())
    let after: [DrawOp] = [.fillSquircle(fractionalRect, cornerRadius: 8, Self.black)]
    let withBorder = try renderer.image(
      of: [.save, .scale(x: collapsed.x, y: collapsed.y), border, .restore] + after,
      size: Self.page, scale: 1)
    let withoutBorder = try renderer.image(
      of: [.save, .scale(x: collapsed.x, y: collapsed.y), .restore] + after, size: Self.page,
      scale: 1)
    #expect(withBorder == withoutBorder)
    let empty = try renderer.image(
      of: [.save, .scale(x: collapsed.x, y: collapsed.y), border, .restore], size: Self.page,
      scale: 1)
    #expect(alphas(empty).all.subtracting([0]).isEmpty)
  }

  /// A rotation by no degrees, or by whole turns, turns nothing: a fill after it, in a space moved to where it is drawn,
  /// has its edges on the pixels of its place, the same pixels as the fill drawn in no such space at every scale.
  @Test(arguments: Scale.all)
  func aFillAfterARotationByWholeTurnsIsSnappedToThePixelsOfItsPlace(scale example: Scale) throws {
    let scale = example.scale
    let fill = Rect(x: 15.6, y: 17.85, width: 10, height: 8)
    let local = Rect(x: 0, y: 0, width: fill.width, height: fill.height)
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let plain = try renderer.image(
      of: [.fillSquircle(fill, cornerRadius: 0, Self.black)], size: Self.page, scale: scale)
    #expect(alphas(plain).partlyCovered == 0)
    for degrees in [0.0, 360.0, -720.0] {
      let turned = try renderer.image(
        of: [
          .save, .translate(x: fill.x, y: fill.y), .rotate(degrees: degrees),
          .fillSquircle(local, cornerRadius: 0, Self.black),
          .restore,
        ], size: Self.page, scale: scale)
      #expect(alphas(turned).partlyCovered == 0, "after a rotation by \(degrees) degrees")
      #expect(turned == plain, "after a rotation by \(degrees) degrees")
    }
  }

  /// A gradient fill in a scaled space, moved or not, has the edges of its rect on the pixels of its place in the window
  /// at every scale, as a fill of one color has; its gradient runs on from its own points.
  @Test(arguments: Scale.all)
  func aGradientFillInsideAScaledSpaceIsSnappedToThePixelsOfItsPlace(scale example: Scale) throws {
    let scale = example.scale
    let stops = blackStops()
    func gradient(_ rect: Rect) -> DrawOp {
      .fillLinearGradient(
        rect, cornerRadius: 0, continuous: false,
        start: Point(x: rect.x, y: rect.y), end: Point(x: rect.maxX, y: rect.maxY), stops: stops)
    }
    // Each fill alone on its page: in a space of scale 2, in one moved to (5.3, 7.25) and of scale 1.5, and in one of
    // scale a half, with where its rect lies in the window.
    let cases: [(space: [DrawOp], rect: Rect, place: Rect)] = [
      (
        [.save, .scale(x: 2, y: 2)], Rect(x: 10.3, y: 10.6, width: 10, height: 8),
        Rect(x: 20.6, y: 21.2, width: 20, height: 16)
      ),
      (
        [.save, .translate(x: 5.3, y: 7.25), .scale(x: 1.5, y: 1.5)],
        Rect(x: 10.3, y: 20.6, width: 10, height: 8),
        Rect(x: 20.75, y: 38.15, width: 15, height: 12)
      ),
      (
        [.save, .scale(x: 0.5, y: 0.5)], Rect(x: 10.3, y: 10.6, width: 20, height: 16),
        Rect(x: 5.15, y: 5.3, width: 10, height: 8)
      ),
    ]
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    var problems: [String] = []
    for example in cases {
      let image = try renderer.image(
        of: example.space + [gradient(example.rect), .restore], size: Self.page, scale: scale)
      #expect(alphas(image).partlyCovered == 0, "in \(example.space)")
      // A gradient's color is dithered by a two-hundred-and-fifty-fifth, so its ink is told by its alpha.
      problems += solidRectProblems(
        image, rect: example.place, scale: scale, ink: { $0.alpha == 255 })
    }
    #expect(problems == [])
  }

  /// A rounded clip in a space moved to a fractional place has the edges of what it lets through on the pixels of its
  /// place in the window at every scale, as a fill has: along the middle row and the middle column of the rect the
  /// pixels outside are clear and those inside are ink, for round corners, straight or squircle. A clip of no corner
  /// radius, Impeller's rectangular clip, has its right and bottom edges there too, at a quarter of a point off a pixel
  /// in the frame; beyond its left and top edges it lets half a device pixel of what is drawn through, wherever the
  /// rect lies, which is the clip's own and not its place's.
  @Test(arguments: Scale.all)
  func aRoundedClipIsSnappedToThePixelsOfItsPlace(scale example: Scale) throws {
    let scale = example.scale
    let local = Rect(x: 10.3, y: 10.6, width: 40.65, height: 30.4)
    let place = Rect(x: 15.6, y: 17.85, width: 40.65, height: 30.4)
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let corners: [(cornerRadius: Double, continuous: Bool)] = [(0, false), (8, false), (8, true)]
    for corner in corners {
      let name =
        "a clip of corner radius \(corner.cornerRadius), \(corner.continuous ? "squircle" : "straight")"
      let image = try renderer.image(
        of: [
          .save, .translate(x: 5.3, y: 7.25),
          .clipRoundedRect(
            local, cornerRadius: corner.cornerRadius, continuous: corner.continuous),
          .fill(Self.black),
          .restore,
        ], size: Self.page, scale: scale)
      let row = Int(((place.y + place.height / 2) * scale).rounded())
      let column = Int(((place.x + place.width / 2) * scale).rounded())
      let right = pixel(place.maxX, scale)
      let bottom = pixel(place.maxY, scale)
      #expect(image[right - 1, row] == Self.ink, "\(name)")
      #expect(image[right, row] == Self.clear, "\(name)")
      #expect(image[column, bottom - 1] == Self.ink, "\(name)")
      #expect(image[column, bottom] == Self.clear, "\(name)")
      if corner.cornerRadius > 0 {
        #expect(solidRectProblems(image, rect: place, scale: scale) == [], "\(name)")
      }
    }
  }

  /// A clip in a space turned by a rotation stays at its points, as a fill does: its edges lie between pixels, which
  /// the multisampling covers in part.
  @Test(arguments: Scale.all)
  func aClipInARotatedSpaceKeepsItsPoints(scale example: Scale) throws {
    let scale = example.scale
    let image = try OffscreenRenderer(fonts: try TestFonts.registry()).image(
      of: [
        .save, .translate(x: 48, y: 0), .rotate(degrees: 90),
        .clipRoundedRect(
          Rect(x: 10.3, y: 10.6, width: 20, height: 20), cornerRadius: 0, continuous: false),
        .fill(Self.black),
        .restore,
      ], size: Self.page, scale: scale)
    #expect(alphas(image).partlyCovered > 0)
  }

  /// A backdrop blur in a space moved to a fractional place has the edges of its material on the pixels of its place in
  /// the window at every scale, as a fill has: its clip, its layer and its tint are the one snapped rect. Over a white
  /// page and tinted black, along the middle row and the middle column of the rect the pixels outside are the page's
  /// paper and those inside the tint's color, for a material of no corner radius and of one of 8; of no corner radius,
  /// no pixel of the page is a blend of the two. With no tint, over a page holding a black line of a point across the
  /// rect's left and right edges and one down its top and bottom edges, the blur smears each line inside the rect and
  /// leaves it sharp outside: the smear begins in the column and the row of the rect's left and top edges and ends
  /// before those of its right and bottom edges.
  @Test(arguments: Scale.all)
  func aBackdropBlurIsSnappedToThePixelsOfItsPlace(scale example: Scale) throws {
    let scale = example.scale
    let local = Rect(x: 10.3, y: 10.6, width: 40.4, height: 30.7)
    let place = Rect(x: 15.6, y: 17.85, width: 40.4, height: 30.7)
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    for cornerRadius in [0.0, 8.0] {
      let name = "a material of corner radius \(cornerRadius)"
      let image = try renderer.image(
        of: [
          .fill(Self.white),
          .save, .translate(x: 5.3, y: 7.25),
          .backdropBlur(local, cornerRadius: cornerRadius, sigma: 3, tint: Self.black),
          .restore,
        ], size: Self.page, scale: scale)
      #expect(
        solidRectProblems(image, rect: place, scale: scale, outside: Self.paper) == [], "\(name)")
      if cornerRadius == 0 {
        var colors = Set<Pixel>()
        for y in 0..<image.height {
          for x in 0..<image.width { colors.insert(image[x, y]) }
        }
        #expect(colors == [Self.paper, Self.ink], "\(name)")
      }
    }

    // No tint, a line of a point under each pair of edges, and a look beside a line, where the page is paper outside
    // the rect and the line's smear inside it: the row two points above the one across, and a column a point and a half
    // beyond the one down, which is in no scale the line's own.
    let noTint = Color(red: 0, green: 0, blue: 0, opacity: 0)
    let (left, top) = (pixel(place.x, scale), pixel(place.y, scale))
    let (right, bottom) = (pixel(place.maxX, scale), pixel(place.maxY, scale))
    let beside = Int((2 * scale).rounded())
    let across = try renderer.image(
      of: [
        .fill(Self.white),
        .fillRect(Rect(x: 0, y: 30, width: 64, height: 1), Self.black),
        .save, .translate(x: 5.3, y: 7.25),
        .backdropBlur(local, cornerRadius: 0, sigma: 3, tint: noTint),
        .restore,
      ], size: Self.page, scale: scale)
    let aboveTheLine = Int((30 * scale).rounded()) - beside
    #expect(across[left - 1, aboveTheLine] == Self.paper)
    #expect(across[left, aboveTheLine] != Self.paper)
    #expect(across[right - 1, aboveTheLine] != Self.paper)
    #expect(across[right, aboveTheLine] == Self.paper)
    let down = try renderer.image(
      of: [
        .fill(Self.white),
        .fillRect(Rect(x: 35, y: 0, width: 1, height: 56), Self.black),
        .save, .translate(x: 5.3, y: 7.25),
        .backdropBlur(local, cornerRadius: 0, sigma: 3, tint: noTint),
        .restore,
      ], size: Self.page, scale: scale)
    let besideTheLine = Int((36.6 * scale).rounded())
    #expect(down[besideTheLine, top - beside] == Self.paper)
    #expect(down[besideTheLine, top] != Self.paper)
    #expect(down[besideTheLine, bottom - 1] != Self.paper)
    #expect(down[besideTheLine, bottom] == Self.paper)
  }

  /// The filled part of a slider's track and of a progress bar fills every row of the track, from the track's top pixel
  /// to the one before its bottom, in a frame at a fractional place, at every scale and of either size: the track, the
  /// filled part and the rounded clip the bar draws it in are each drawn as `SceneEncoder` snaps them, on the same
  /// whole device pixels as the hairline inside the track, so no row of the filled part is a blend of the fill and of
  /// what is under it, as its last row was where the clip stayed at its points while the fill was on pixels. The bar is
  /// drawn in four frames a quarter of a point apart, as the edges of one frame's clip, left at its points, miss the
  /// snapped fill at some scale; the four together are cut at every scale. The unfilled part of the bar, beyond the
  /// filled part's rounded end, is the track between its hairlines.
  @Test(arguments: Scale.all)
  func aFilledTrackFillsEveryRowOfItsTrack(scale example: Scale) throws {
    let scale = example.scale
    let theme = SequoiaTheme.light
    let fill = Pixel(0x0A, 0x82, 0xFF, 255)
    let unfilled = Pixel(0xE8, 0xE8, 0xE8, 255)
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    var problems: [String] = []
    for size in ControlSize.allCases {
      let metrics = theme.metrics(for: size)
      let name = "\(size)"

      // A slider 100 pt wide, its knob at the middle: a column 8 pt from the left end of its filled part is in the
      // straight part of the track and far from the knob's shadow.
      let sliderFrame = Rect(x: 10.3, y: 10.6, width: 100, height: metrics.sliderHeight)
      let sliderOps = SequoiaSliderRenderer().render(
        label: "Volume", value: 0.5, size: size, frame: sliderFrame, theme: theme
      ).drawOps
      let sliderImage = try renderer.image(
        of: sliderOps, size: Size(width: 120, height: 56), scale: scale)
      let sliderTrack = Rect(
        x: sliderFrame.x, y: sliderFrame.y + (sliderFrame.height - metrics.sliderTrackHeight) * 0.5,
        width: sliderFrame.width, height: metrics.sliderTrackHeight)
      let sliderLeft = pixel(sliderTrack.x, scale)
      let filledColumn = sliderLeft + Int((8 * scale).rounded())
      for row in rowsOf(sliderTrack, scale: scale) {
        let pixel = sliderImage[filledColumn, row.number]
        if !isFill(pixel, fill) { problems.append("\(name) slider: row \(row.number) is \(pixel)") }
      }

      // A progress bar 40.4 pt wide, half filled: a column 8 pt from its left end is in the straight part of the filled
      // part, and one 8 pt beyond its rounded end in the unfilled track.
      for frameY in [10.6, 10.85, 11.1, 11.35] {
        let barFrame = Rect(x: 10.3, y: frameY, width: 40.4, height: metrics.progressHeight)
        let barOps = SequoiaProgressRenderer().render(
          label: "Download", value: .determinate(0.5), size: size, frame: barFrame, theme: theme
        ).drawOps
        let barImage = try renderer.image(of: barOps, size: Self.page, scale: scale)
        let barTrack = Rect(
          x: barFrame.x, y: barFrame.y + (barFrame.height - metrics.progressTrackHeight) * 0.5,
          width: barFrame.width, height: metrics.progressTrackHeight)
        let left = pixel(barTrack.x, scale)
        let end = pixel(barTrack.x + barTrack.width * 0.5, scale)
        let place = "\(name) bar at y \(frameY)"
        let filledColumn = left + Int((8 * scale).rounded())
        let unfilledColumn = end + Int((8 * scale).rounded())
        for row in rowsOf(barTrack, scale: scale) {
          let y = row.number
          if !isFill(barImage[filledColumn, y], fill) {
            problems.append("\(place): row \(y) of the filled part is \(barImage[filledColumn, y])")
          }
          // The filled part covers the hairline; the unfilled track shows it along its top and bottom.
          if row.isOnHairline == false {
            let trackPixel = barImage[unfilledColumn, y]
            if !isFill(trackPixel, unfilled) {
              problems.append("\(place): row \(y) of the unfilled part is \(trackPixel)")
            }
          }
        }
      }
    }
    #expect(problems == [])
  }

  /// The rows of a track of whole device pixels, from its top pixel to the one before its bottom, each with whether it
  /// is one of the hairline's rows along the top or the bottom of the track, a pixel wide.
  private func rowsOf(_ track: Rect, scale: Double) -> [(number: Int, isOnHairline: Bool)] {
    let top = pixel(track.y, scale)
    let bottom = pixel(track.maxY, scale)
    let hairline = max(1, Int((0.5 * scale).rounded(.down)))
    var rows: [(number: Int, isOnHairline: Bool)] = []
    for y in top..<bottom {
      rows.append((y, y < top + hairline || y >= bottom - hairline))
    }
    return rows
  }

  /// A fill in a space turned by a rotation is drawn at its points, its edges between pixels with the multisampling's
  /// partial coverages; the same fill in the unturned space is snapped to whole pixels.
  @Test(arguments: Scale.all)
  func aFillInARotatedSpaceKeepsItsPoints(scale: Scale) throws {
    let scale = scale.scale
    let square = Rect(x: 10.3, y: 10.6, width: 20, height: 20)
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    // A quarter turn about the origin, then into the page: its edges stay at fractional points, whichever way it
    // turns.
    let turned = try renderer.image(
      of: [
        .save, .translate(x: 48, y: 0), .rotate(degrees: 90),
        .fillSquircle(square, cornerRadius: 0, Self.black),
        .restore,
      ], size: Self.page, scale: scale)
    let unturned = try renderer.image(
      of: [.fillSquircle(square, cornerRadius: 0, Self.black)], size: Self.page, scale: scale)
    #expect(alphas(unturned).partlyCovered == 0)
    let partial = alphas(turned).partlyCovered
    print("rotated at \(scale)x: \(partial) partly covered pixels along the edges")
    #expect(partial > 0)
  }

  /// An inner border is filled from the stop at the top of its rect to the one at the bottom.
  @Test func anInnerBorderIsFilledFromItsTopStopToItsBottomStop() throws {
    let rect = Rect(x: 10, y: 10, width: 40, height: 30)
    let image = try OffscreenRenderer(fonts: try TestFonts.registry()).image(
      of: [
        .innerBorder(
          rect, cornerRadius: 0, continuous: false, width: 1,
          stops: [
            GradientStop(color: Self.black, location: 0),
            GradientStop(color: Self.white, location: 1),
          ])
      ], size: Self.page, scale: 1)
    // The gradient runs from the rect's top to its bottom, 30 points: the line's pixels are sampled at their centers,
    // 0.5 and 29.5 points down, and Impeller dithers a gradient by a two-hundred-and-fifty-fifth.
    #expect(image[30, 10].alpha == 255)
    #expect(image[30, 10].red <= 5)
    let bottom = image[30, 39]
    #expect(bottom == Pixel(bottom.red, bottom.red, bottom.red, 255))
    #expect(Int(bottom.red) >= 249)
    // Half way down the left line, about half as much ink; the right line, at the same height, is the same.
    let middle = image[10, 25]
    #expect(middle == Pixel(middle.red, middle.red, middle.red, 255))
    #expect(abs(Int(middle.red) - 132) <= 3)
    #expect(abs(Int(image[49, 25].red) - Int(middle.red)) <= 2)
    #expect(Int(image[10, 20].red) < Int(middle.red))
    #expect(Int(middle.red) < Int(image[10, 30].red))
  }

  /// An inner border with fewer than two stops is refused, as a gradient fill is.
  @Test func anInnerBorderNeedsTwoStops() throws {
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    let oneStop = [GradientStop(color: Self.black, location: 0)]
    #expect(throws: SceneEncoderError.invalidGradientStops(count: 1)) {
      try renderer.image(
        of: [
          .innerBorder(fractionalRect, cornerRadius: 0, continuous: false, width: 1, stops: oneStop)
        ],
        size: Self.page, scale: 1)
    }
  }

  /// A window and an offscreen frame of one logical size draw to as many pixels at every scale, each edge rounded to
  /// the nearest pixel, fractional sizes included: `Size.pixels(_:)` is the one rule of both.
  @Test func aWindowAndAnOffscreenFrameOfOneSizeDrawToAsManyPixels() throws {
    let sizes = [
      Size(width: 320.5, height: 199.7), Size(width: 327, height: 203),
      Size(width: 640, height: 512),
      Size(width: 1.4, height: 0.6),
    ]
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    for scale in Self.scales {
      for size in sizes {
        let window = WindowGeometry(size: size, pixelsPerPoint: scale).pixels
        let frame = try renderer.image(of: [], size: size, scale: scale)
        #expect(
          PixelSize(width: frame.width, height: frame.height) == window,
          "\(size) at \(scale)x: the frame is \(frame.width)x\(frame.height), the window \(window)")
      }
    }
  }
}
