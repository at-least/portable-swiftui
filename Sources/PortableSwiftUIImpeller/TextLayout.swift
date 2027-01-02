import Impeller
public import PortableSwiftUI

/// A text shaped and wrapped, and the questions an editor asks of it. Everything is in points from the text's own top
/// left corner.
///
/// Of the `TextStyle`:
/// - `lineLimit` keeps that many lines, none for 0 or less. A text that it cuts shows an ellipsis on the last line
///   kept, where `truncationMode` says. For `.tail` that line ends with it, at a line break of the text at the latest; for
///   `.head` and `.middle` the line holds the end, or both ends, of all that is left, its line breaks drawn as spaces.
/// - `design` draws the system font, which is a style whose first family is `FontRegistry.interFamily`, in the
///   machine's monospaced or serif family, which is registered in the `FontRegistry` when first asked for. The machine
///   has no rounded family, so `.rounded` draws as `.default` does, and so does any design of another first family.
///
/// The caret and the selection rects are computed here from grapheme cluster bounds and line metrics, each line's box
/// placed by where Impeller draws that line's baseline, which is not the `baseline` of its metrics (`LineMetrics`).
@MainActor
public final class TextLayout {
  /// The text that is laid out, which positions count in: the one given, or what is drawn of it, ellipsis and all, where
  /// a line limit cut it.
  public let text: String
  let paragraph: Paragraph
  private let lines: [LineMetrics]
  /// The top of each line in the paragraph: the heights of the lines before it, summed.
  private let lineTops: [Double]
  /// The points between two lines that the paragraph knows nothing of, as each line is drawn on its own.
  private let lineSpacing: Double
  public let height: Double

  public init(_ text: String, style: TextStyle, width: Double, fonts: FontRegistry) throws {
    var style = style
    style.families = try Self.families(of: style, fonts: fonts)
    let limit = style.lineLimit.map { max(0, $0) }
    var shown = text
    var paragraph = try Self.paragraph(text, style: style, width: width, fonts: fonts)
    // Not by Impeller's own limit and ellipsis, which it leaves out where the cut falls at a line break, and which it
    // puts at the end alone.
    if let limit, limit > 0, paragraph.lineCount > limit {
      shown = try Self.truncated(
        text, to: limit, of: paragraph, style: style, width: width, fonts: fonts)
      paragraph = try Self.paragraph(
        shown, style: style, maxLines: limit, width: width, fonts: fonts)
    }
    self.text = shown
    self.paragraph = paragraph
    let metrics = limit == 0 ? [] : try paragraph.lineMetrics()
    lines = metrics
    var tops: [Double] = []
    tops.reserveCapacity(metrics.count)
    var top = 0.0
    for line in metrics {
      tops.append(top)
      top += line.height
    }
    lineTops = tops
    let spacing = max(0, style.lineSpacing)
    lineSpacing = spacing
    var height = limit == 0 ? 0 : Double(paragraph.height)
    height += spacing * Double(max(0, metrics.count - 1))
    if let limit, style.reservesLineLimitSpace {
      // A text of no line has the height of one.
      let missing = max(0, limit - max(1, metrics.count))
      height += Double(missing) * ((metrics.last?.height ?? Double(paragraph.height)) + spacing)
    }
    self.height = height
  }

  /// Draws the text with its top left corner at `point`.
  func draw(into builder: DisplayListBuilder, at point: Impeller.Point) {
    guard !lines.isEmpty else { return }
    guard lineSpacing > 0, lines.count > 1 else {
      builder.draw(paragraph, at: point)
      return
    }
    // The paragraph once for each line, moved down by the spacing above it and clipped to the line's own band. The
    // first and the last band reach far out, for what a glyph draws past its line.
    let far: Float = 100_000
    for (index, top) in lineTops.enumerated() {
      let from = index == 0 ? -far : Float(top)
      let to = index == lines.count - 1 ? far : Float(top + lines[index].height)
      builder.save()
      builder.translate(x: point.x, y: point.y + Float(Double(index) * lineSpacing))
      builder.clip(to: Impeller.Rect(x: -far, y: from, width: 2 * far, height: to - from))
      builder.draw(paragraph, at: Impeller.Point(x: 0, y: 0))
      builder.restore()
    }
  }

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
      // Past the lines kept, as in a text that a line limit cut, on the last.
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
    // Taken back from where the lines are drawn to where the paragraph has them; between two lines, the upper one's.
    var inParagraph = point
    if let index = lineTops.indices.last(where: {
      lineTops[$0] + Double($0) * lineSpacing <= point.y
    }) {
      let shift = Double(index) * lineSpacing
      inParagraph.y -= shift
      if index < lines.count - 1 {
        inParagraph.y = min(inParagraph.y, lineTops[index] + lines[index].height - 0.5)
      }
    }
    guard !lines.isEmpty, let glyph = paragraph.glyph(nearest: Impeller.Point(inParagraph)) else {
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
    return lineTops[index] + Double(index) * lineSpacing + ascent.rounded() - ascent
  }

  // MARK: - Layout

  /// The families of `style` with the one its `design` asks for before them.
  private static func families(of style: TextStyle, fonts: FontRegistry) throws -> [String] {
    #if os(Windows)
      let (monospaced, serif) = ("Consolas", "Georgia")
    #else
      let (monospaced, serif) = ("Noto Sans Mono CJK TC", "Noto Serif CJK TC")
    #endif
    let family: String
    switch style.design {
    case .monospaced: family = monospaced
    case .serif: family = serif
    case .default, .rounded: return style.families
    }
    guard style.families.first == FontRegistry.interFamily else { return style.families }
    let weights: [PortableSwiftUI.FontWeight] = [.regular, .bold]
    do {
      _ = try fonts.runs("", families: [family], weight: .regular)
    } catch .unregisteredFamily {
      // Both faces are found before either is registered, so that a machine without one is refused every time.
      for weight in weights { _ = try SystemFonts.face(family: family, weight: weight) }
      try fonts.registerSystemFamily(family, weights: weights)
    }
    return [family] + style.families
  }

  /// `text` shaped and wrapped in `width`, in `maxLines` at most.
  private static func paragraph(
    _ text: String, style: TextStyle, maxLines: Int? = nil, width: Double, fonts: FontRegistry
  ) throws -> Paragraph {
    let builder = try ParagraphBuilder(fonts.context)
    let paint = try Paint(Impeller.Color(style.color))
    let digitSpacing =
      style.monospacedDigit && text.utf8.contains(where: isDigit)
      ? try digitSpacing(style: style, fonts: fonts) : [:]
    func add(_ part: Substring, family: String, extraSpacing: Double) throws {
      let runStyle = try ParagraphStyle()
      runStyle.setForeground(paint)
      runStyle.setFontFamily(family)
      runStyle.setFontSize(Float(style.size))
      runStyle.setFontWeight(Impeller.FontWeight(style.weight))
      let spacing = style.letterSpacing + extraSpacing
      if spacing != 0 {
        runStyle.setLetterSpacing(spacing)
      }
      switch style.alignment {
      case .leading: break
      case .center: runStyle.setAlignment(.center)
      case .trailing: runStyle.setAlignment(.end)
      }
      if let maxLines {
        runStyle.setMaxLines(maxLines)
      }
      builder.pushStyle(runStyle)
      builder.addText(String(part))
      builder.popStyle()
    }
    for run in try fonts.runs(text, families: style.families, weight: style.weight) {
      var start = run.text.startIndex
      if !digitSpacing.isEmpty {
        // Each digit that is narrower than the widest is a run of its own, spaced out to that width.
        for index in run.text.indices {
          guard let ascii = run.text[index].asciiValue, let extra = digitSpacing[ascii] else {
            continue
          }
          if start < index { try add(run.text[start..<index], family: run.family, extraSpacing: 0) }
          start = run.text.index(after: index)
          try add(run.text[index..<start], family: run.family, extraSpacing: extra)
        }
      }
      if start < run.text.endIndex || run.text.isEmpty {
        try add(run.text[start...], family: run.family, extraSpacing: 0)
      }
    }
    return try builder.build(width: Float(width))
  }

  private static func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }

  /// For each ASCII digit that is narrower than the widest in the style's font, by how much.
  private static func digitSpacing(style: TextStyle, fonts: FontRegistry) throws -> [UInt8: Double]
  {
    var plain = style
    plain.monospacedDigit = false
    plain.alignment = .leading
    // One digit on each line, so that each line's width is that digit's advance.
    let digits = try paragraph(
      "0\n1\n2\n3\n4\n5\n6\n7\n8\n9", style: plain, width: 1_000_000, fonts: fonts)
    let widths = try digits.lineMetrics().map(\.width)
    let widest = widths.max() ?? 0
    var spacing: [UInt8: Double] = [:]
    for (digit, width) in zip(UInt8(0x30)...UInt8(0x39), widths) where widest - width > 0.001 {
      spacing[digit] = widest - width
    }
    return spacing
  }

  /// `text`, which `full` lays out in more than `limit` lines, as it is shown: the lines of `full` before the last
  /// kept, and on that one the ellipsis with as much of what is left as fits beside it.
  private static func truncated(
    _ text: String, to limit: Int, of full: Paragraph, style: TextStyle, width: Double,
    fonts: FontRegistry
  ) throws -> String {
    let start = String.Index(utf16Offset: try full.lineMetrics()[limit - 1].start, in: text)
    var above = String(text[..<start])
    if !above.isEmpty, above.last?.isNewline != true { above += "\n" }
    let left = text[start...]
    let rest =
      style.truncationMode == .tail
      ? String(left.prefix { !$0.isNewline }) : String(left.map { $0.isNewline ? " " : $0 })
    func line(keeping kept: Int) -> String {
      switch style.truncationMode {
      case .head: "…" + rest.suffix(kept)
      case .middle: rest.prefix((kept + 1) / 2) + "…" + rest.suffix(kept / 2)
      case .tail: rest.prefix(kept) + "…"
      }
    }
    func fits(_ kept: Int) throws -> Bool {
      try paragraph(line(keeping: kept), style: style, width: width, fonts: fonts).lineCount <= 1
    }
    // All of it may stand before the ellipsis of `.tail`, as lines after it are cut too; the others leave out at least
    // one character.
    let most = style.truncationMode == .tail ? rest.count : max(0, rest.count - 1)
    // The most characters that fit. Doubling first lays out no line much longer than what fits, however long the rest
    // is.
    var (fitting, tooMany) = (0, 1)
    while tooMany <= most, try fits(tooMany) {
      (fitting, tooMany) = (tooMany, tooMany * 2)
    }
    tooMany = min(tooMany, most + 1)
    while tooMany - fitting > 1 {
      let middle = (fitting + tooMany) / 2
      if try fits(middle) { fitting = middle } else { tooMany = middle }
    }
    return above + line(keeping: fitting)
  }
}
