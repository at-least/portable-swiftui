import Impeller
public import PortableSwiftUI

/// A text shaped and wrapped, and the questions an editor asks of it. Everything is in points from the text's own top
/// left corner.
///
/// The caret and the selection rects are computed here from grapheme cluster bounds and line metrics, each line's box
/// placed by where Impeller draws that line's baseline, which is not the `baseline` of its metrics (`LineMetrics`).
@MainActor
public final class TextLayout {
  public let text: String
  let paragraph: Paragraph
  private let lines: [LineMetrics]
  /// The top of each line from the text's top: the heights of the lines before it, summed.
  private let lineTops: [Double]

  public init(_ text: String, style: TextStyle, width: Double, fonts: FontRegistry) throws {
    self.text = text
    let builder = try ParagraphBuilder(fonts.context)
    let paint = try Paint(Impeller.Color(style.color))
    for run in try fonts.runs(text, families: style.families, weight: style.weight) {
      let runStyle = try ParagraphStyle()
      runStyle.setForeground(paint)
      runStyle.setFontFamily(run.family)
      runStyle.setFontSize(Float(style.size))
      runStyle.setFontWeight(Impeller.FontWeight(style.weight))
      if style.letterSpacing != 0 {
        runStyle.setLetterSpacing(style.letterSpacing)
      }
      builder.pushStyle(runStyle)
      builder.addText(run.text)
      builder.popStyle()
    }
    paragraph = try builder.build(width: Float(width))
    let metrics = try paragraph.lineMetrics()
    lines = metrics
    var tops: [Double] = []
    tops.reserveCapacity(metrics.count)
    var top = 0.0
    for line in metrics {
      tops.append(top)
      top += line.height
    }
    lineTops = tops
  }

  public var height: Double { Double(paragraph.height) }

  /// Of the longest line; 0 for an empty text.
  public var width: Double { lines.map(\.width).max() ?? 0 }

  public var lineCount: Int { lines.count }

  /// From the text's top down to where the first line's baseline is drawn: its `ascent` rounded to whole points, as
  /// Impeller draws a line (`LineMetrics`). `nil` for a text of no line.
  public var firstBaseline: Double? { lines.first.map { $0.ascent.rounded() } }

  /// Where a caret before the position stands, with no width. A position where a line is wrapped is on the later line.
  public func caretRect(at position: TextPosition) -> PortableSwiftUI.Rect {
    let offset = position.utf16.value
    guard let last = lines.last, let lastIndex = lines.indices.last else {
      return PortableSwiftUI.Rect(x: 0, y: 0, width: 0, height: height)
    }
    if let glyph = paragraph.glyph(at: offset) {
      let lineIndex = lines.firstIndex { offset < $0.endIncludingNewline } ?? lastIndex
      let atRight = glyph.direction == .rightToLeft
      return caret(
        x: Double(atRight ? glyph.bounds.x + glyph.bounds.width : glyph.bounds.x), onLine: lineIndex
      )
    }
    // At the end of the text: on the empty line after a line break, or behind the last character.
    guard text.last?.isNewline == false, let glyph = paragraph.glyph(at: offset - 1) else {
      return caret(x: last.left, onLine: lastIndex)
    }
    let atLeft = glyph.direction == .rightToLeft
    return caret(
      x: Double(atLeft ? glyph.bounds.x : glyph.bounds.x + glyph.bounds.width), onLine: lastIndex)
  }

  /// The rectangles that a selection is painted with, from the first line down and from left to right. Text of both
  /// writing directions gives several on one line. A line break alone gives none.
  public func selectionRects(for range: TextRange) -> [PortableSwiftUI.Rect] {
    lines.indices.flatMap { lineIndex -> [PortableSwiftUI.Rect] in
      let line = lines[lineIndex]
      var spans: [ClosedRange<Double>] = []
      var offset = max(range.start.utf16.value, line.start)
      let end = min(range.end.utf16.value, line.endIncludingNewline)
      while offset < end, let glyph = paragraph.glyph(at: offset) {
        let left = Double(glyph.bounds.x)
        if glyph.bounds.width > 0 { spans.append(left...left + Double(glyph.bounds.width)) }
        offset = max(glyph.cluster.end, offset + 1)
      }
      var joined: [ClosedRange<Double>] = []
      for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
        // Impeller's floats leave gaps between neighbours far below a pixel.
        if let previous = joined.last, span.lowerBound - previous.upperBound < 0.01 {
          joined[joined.count - 1] = previous.lowerBound...max(previous.upperBound, span.upperBound)
        } else {
          joined.append(span)
        }
      }
      return joined.map {
        PortableSwiftUI.Rect(
          x: $0.lowerBound, y: caretTop(ofLine: lineIndex), width: $0.upperBound - $0.lowerBound,
          height: line.height)
      }
    }
  }

  /// The caret stop nearest to a point, as for a click.
  public func position(nearest point: PortableSwiftUI.Point) throws -> TextPosition {
    guard let glyph = paragraph.glyph(nearest: Impeller.Point(point)) else {
      return TextPosition(endOf: text)
    }
    let start = try TextPosition(UTF16Offset(glyph.cluster.start), in: text)
    let isInRightHalf = Float(point.x) > glyph.bounds.x + glyph.bounds.width / 2
    let isLineBreak = glyph.bounds.width == 0
    guard !isLineBreak, isInRightHalf == (glyph.direction == .leftToRight) else { return start }
    return try TextPosition(UTF16Offset(glyph.cluster.end), in: text)
  }

  private func caret(x: Double, onLine index: Int) -> PortableSwiftUI.Rect {
    PortableSwiftUI.Rect(x: x, y: caretTop(ofLine: index), width: 0, height: lines[index].height)
  }

  /// The top of the caret and of a selection on the line of `index`: the line's own top, `ascent` above where the line's
  /// baseline is drawn (`LineMetrics`). The line's `top` by its metrics, `baseline` less `ascent`, is another place: for
  /// Inter 0.65 pt above this at 11 pt, and 0.9 pt below it at 17 pt.
  private func caretTop(ofLine index: Int) -> Double {
    let ascent = lines[index].ascent
    return lineTops[index] + ascent.rounded() - ascent
  }
}
