import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

/// What a control does with `TextMetrics`: it places a title so that the middle of its capital letters is the middle
/// of the control, with the bundled Inter at every text size, control height and scale. That holds where the measurer's
/// `firstBaseline` is where Impeller draws a line's baseline and its `capHeight` is the font's own, to the pixel that
/// the rasterizer's hinting moves.
// Serialized: each case makes its own `OffscreenRenderer`, and many `lavapipe` devices and LLVM JIT contexts at once
// exhaust the memory of `windows-2022`.
@MainActor
@Suite(.serialized)
struct VerticalCenteringTests {
  private let black = Color(red: 0, green: 0, blue: 0)

  /// One text size in one control height at one scale: the 120 of them that a Sequoia control comes in.
  struct Example: Sendable, CustomTestStringConvertible {
    var size: Double
    var height: Double
    var scale: Double

    static let all: [Example] =
      [9.0, 10, 11, 13, 15, 17].flatMap { size in
        [16.0, 20, 22, 28, 32].flatMap { height in
          [1.0, 1.25, 1.5, 2].map { Example(size: size, height: height, scale: $0) }
        }
      }

    var testDescription: String { "\(size) pt in \(height) pt at \(scale)x" }
  }

  /// The top and the bottom edges of the ink of "H", in pixels: where its first and its last rows begin and end, from
  /// how much of each the glyph covers. The stems of an H cover whole pixels across, so a row's alpha says how much of
  /// the row it covers vertically, beside a full row of stems next to it.
  private func inkEdges(of image: PixelImage) -> (top: Double, bottom: Double)? {
    let alphas = (0..<image.height).map { row in
      (0..<image.width).reduce(0) { $0 + Int(image[$1, row].alpha) }
    }
    let rows = alphas.indices.filter { alphas[$0] > 0 }
    guard let first = rows.first, let last = rows.last, rows.count >= 3 else { return nil }
    func share(_ row: Int, beside neighbor: Int) -> Double {
      Double(alphas[row]) / Double(max(1, alphas[neighbor]))
    }
    return (
      Double(first) + 1 - share(first, beside: rows[1]),
      Double(last) + share(last, beside: rows[rows.count - 2])
    )
  }

  @Test(arguments: Example.all)
  func aCapitalLetterIsCenteredInItsControl(example: Example) throws {
    let (size, height, scale) = (example.size, example.height, example.scale)
    let fonts = try TestFonts.registryWithInter()
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let style = TextStyle(families: [TestFonts.inter], size: size, weight: .regular, color: black)
    let metrics = measurer.measureMetrics("H", style: style, proposedWidth: nil)
    try measurer.takeError()
    // Inter's own: OS/2 sCapHeight 1490 over head unitsPerEm 2048, at the size asked.
    #expect(metrics.capHeight == size * 1490.0 / 2048.0)

    // What a control does with them: the title's capitals in the middle of the frame.
    let frame = Rect(x: 0, y: 4, width: 40, height: height)
    let textY = frame.y + (frame.height + metrics.capHeight) / 2 - metrics.firstBaseline
    let image = try OffscreenRenderer(fonts: fonts).image(
      of: [.text("H", style, at: Point(x: 8, y: textY), width: 24)],
      size: Size(width: 40, height: frame.maxY + 4), scale: scale)

    let (inkTop, inkBottom) = try #require(inkEdges(of: image))
    let baseline = (textY + metrics.firstBaseline) * scale
    let offset = (inkTop + inkBottom) / 2 - (frame.y + frame.height / 2) * scale
    print(
      "centering: \(example.testDescription): baseline \(metrics.firstBaseline), cap height \(metrics.capHeight), "
        + "ink \(inkTop)...\(inkBottom) px against the baseline \(baseline), capitals \(offset) px off the middle"
    )

    // The baseline of the metrics is where the H stands: its bottom edge is the baseline's pixel, to half a pixel, as
    // FreeType's hinting, which fontconfig asks for on Linux, fits a glyph's baseline to whole pixels.
    #expect(abs(inkBottom - baseline) <= 0.5)
    // The middle of the capitals is the middle of the control. The hinting fits the cap height to whole pixels as
    // well, which moves the top edge by up to a pixel and a half and the middle by up to half of that on top of the
    // baseline's half: one pixel, where the unhinted outline has no error at all. Measured: 112 of the 120 within
    // half a pixel, the other 8 at 0.75 and 1 (13 pt at 2x, whose cap comes out 20 px for 18.9).
    #expect(abs(offset) <= 1)
  }

  /// The measurer's first baseline is the line's `ascent` rounded, where Impeller draws the glyphs, and not the
  /// `baseline` of its line metrics, which lies 0.65 and 0.9 pt off for Inter at 11 and 17 pt.
  @Test(arguments: [11.0, 13, 17])
  func theFirstBaselineIsTheRoundedAscentWhereTheGlyphsAreDrawn(size: Double) throws {
    let measurer = ImpellerTextMeasurer(fonts: try TestFonts.registryWithInter())
    let style = TextStyle(families: [TestFonts.inter], size: size, weight: .regular, color: black)
    // Inter's ascent is 0.96875 em.
    #expect(
      measurer.measureMetrics("H", style: style, proposedWidth: nil).firstBaseline
        == (size * 0.96875).rounded())
    // A text of no line has the baseline of a line of its size.
    #expect(
      measurer.measureMetrics("", style: style, proposedWidth: nil).firstBaseline
        == (size * 0.8).rounded())
  }
}
