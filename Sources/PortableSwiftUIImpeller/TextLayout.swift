import Impeller
public import PortableSwiftUI

/// A text shaped and wrapped, and the questions an editor asks of it. Everything is in points from the text's own top
/// left corner.
///
/// Caret placement and line-spanning selection rects are computed here from grapheme cluster bounds and line metrics;
/// `Impeller.Paragraph.rects(forRange:)` is also available directly via the pinned `at-least/impeller-natives` release.
@MainActor
public final class TextLayout {
  public let text: String
  let paragraph: Paragraph
  private let lines: [LineMetrics]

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
    lines = try paragraph.lineMetrics()
  }

  public var height: Double { Double(paragraph.height) }

  /// Of the longest line; 0 for an empty text.
  public var width: Double { lines.map(\.width).max() ?? 0 }

  public var lineCount: Int { lines.count }

  /// Where a caret before the position stands, with no width. A position where a line is wrapped is on the later line.
  public func caretRect(at position: TextPosition) -> PortableSwiftUI.Rect {
    let offset = position.utf16.value
    guard let last = lines.last else {
      return PortableSwiftUI.Rect(x: 0, y: 0, width: 0, height: height)
    }
    if let glyph = paragraph.glyph(at: offset) {
      let line = lines.first { offset < $0.endIncludingNewline } ?? last
      let atRight = glyph.direction == .rightToLeft
      return caret(
        x: Double(atRight ? glyph.bounds.x + glyph.bounds.width : glyph.bounds.x), on: line)
    }
    // At the end of the text: on the empty line after a line break, or behind the last character.
    guard text.last?.isNewline == false, let glyph = paragraph.glyph(at: offset - 1) else {
      return caret(x: last.left, on: last)
    }
    let atLeft = glyph.direction == .rightToLeft
    return caret(x: Double(atLeft ? glyph.bounds.x : glyph.bounds.x + glyph.bounds.width), on: last)
  }

  /// The rectangles that a selection is painted with, from the first line down and from left to right. Text of both
  /// writing directions gives several on one line. A line break alone gives none.
  public func selectionRects(for range: TextRange) -> [PortableSwiftUI.Rect] {
    lines.flatMap { line -> [PortableSwiftUI.Rect] in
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
          x: $0.lowerBound, y: line.top, width: $0.upperBound - $0.lowerBound, height: line.height)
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

  private func caret(x: Double, on line: LineMetrics) -> PortableSwiftUI.Rect {
    PortableSwiftUI.Rect(x: x, y: line.top, width: 0, height: line.height)
  }
}
