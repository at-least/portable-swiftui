/// Measures wrapped text in logical points for `ViewGraph` layout without depending on GPU or host fonts.
@MainActor
public protocol TextMeasurer {
  /// What `text` comes to when laid out in `style` within `proposedWidth` (`nil` for a single unwrapped line).
  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics
}

extension TextMeasurer {
  /// The size of `measureMetrics(_:style:proposedWidth:)`.
  public func measure(_ text: String, style: TextStyle, proposedWidth: Double?) -> Size {
    measureMetrics(text, style: style, proposedWidth: proposedWidth).size
  }
}

/// What a `TextMeasurer` knows of a text laid out in a style: how much room it takes, and where in it its first line's
/// letters stand. A control centers a title by its capital letters: `textY = (frame.height + capHeight) / 2 - firstBaseline`
/// puts the middle of the capitals at the middle of the frame.
public struct TextMetrics: Hashable, Sendable {
  /// The size of the laid-out text.
  public var size: Size
  /// From the top of the laid-out text down to the baseline of its first line, where the letters stand.
  public var firstBaseline: Double
  /// The height of a capital letter of the style's first family at the style's size.
  public var capHeight: Double

  public init(size: Size, firstBaseline: Double, capHeight: Double) {
    self.size = size
    self.firstBaseline = firstBaseline
    self.capHeight = capHeight
  }
}

/// Deterministic, pure-Swift monospaced text measurer for Tier 1 layout tests and Tier 2 `DrawOp` snapshots.
@MainActor
public struct FixedWidthTextMeasurer: TextMeasurer, Hashable, Sendable {
  /// The cap height as a fraction of the font size: Inter's, `OS/2` `sCapHeight` 1490 over `unitsPerEm` 2048, so that a
  /// test centers a capital as the bundled Inter does.
  public static let capHeightRatio = 1490.0 / 2048.0

  /// Fraction of `style.size` used as each character's horizontal advance.
  public var characterWidthFactor: Double
  /// Multiplier of `style.size` rounded up to produce each line's height.
  public var lineHeightFactor: Double

  public init(characterWidthFactor: Double = 0.6, lineHeightFactor: Double = 1.25) {
    self.characterWidthFactor = characterWidthFactor
    self.lineHeightFactor = lineHeightFactor
  }

  public func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?)
    -> TextMetrics
  {
    let lineHeight = max(1, (style.size * lineHeightFactor).rounded(.up))
    let capHeight = style.size * Self.capHeightRatio
    return TextMetrics(
      size: size(of: text, style: style, proposedWidth: proposedWidth, lineHeight: lineHeight),
      firstBaseline: (lineHeight + capHeight) * 0.5, capHeight: capHeight)
  }

  private func size(
    of text: String, style: TextStyle, proposedWidth: Double?, lineHeight: Double
  ) -> Size {
    let charWidth = max(0, style.size * characterWidthFactor)
    let maxLineWidth: Double? = proposedWidth.flatMap { width in
      (width.isFinite && width > 0) ? width : nil
    }

    let rawLines = text.split(separator: "\n", omittingEmptySubsequences: false)
    var totalLineCount = 0
    var widestLine = 0.0
    // A line past the `lineLimit` is not shown, and gives the text no width.
    let shownLineCount = style.lineLimit ?? .max

    for rawLine in rawLines {
      if rawLine.isEmpty {
        totalLineCount += 1
        continue
      }

      guard let maxLineWidth else {
        totalLineCount += 1
        if totalLineCount <= shownLineCount {
          widestLine = max(widestLine, Double(rawLine.count) * charWidth)
        }
        continue
      }

      let wrapped = wrapLine(rawLine, charWidth: charWidth, maxWidth: maxLineWidth)
      for segmentWidth in wrapped {
        totalLineCount += 1
        if totalLineCount <= shownLineCount { widestLine = max(widestLine, segmentWidth) }
      }
    }

    let wrappedLines = max(1, totalLineCount)
    // A `lineLimit` cuts the text to that many lines, and `reservesLineLimitSpace` gives it that many where it has
    // fewer; a limit below one leaves no line.
    var lines = wrappedLines
    if let limit = style.lineLimit {
      lines = min(lines, max(0, limit))
      if style.reservesLineLimitSpace { lines = max(lines, limit) }
    }
    guard lines > 0 else { return Size(width: 0, height: 0) }
    return Size(
      width: widestLine,
      height: Double(lines) * lineHeight + Double(lines - 1) * max(0, style.lineSpacing))
  }

  private func wrapLine(_ line: Substring, charWidth: Double, maxWidth: Double) -> [Double] {
    guard charWidth > 0 else {
      return [0]
    }
    let charsPerLine = max(1, Int((maxWidth / charWidth).rounded(.down)))
    var widths: [Double] = []
    var currentStart = line.startIndex

    while currentStart < line.endIndex {
      let remaining = line.distance(from: currentStart, to: line.endIndex)
      if remaining <= charsPerLine {
        widths.append(Double(remaining) * charWidth)
        break
      }

      let hardEnd = line.index(currentStart, offsetBy: charsPerLine)
      var breakIndex = hardEnd
      var scan = hardEnd
      while scan > currentStart {
        let prev = line.index(before: scan)
        if line[prev].isWhitespace {
          breakIndex = scan
          break
        }
        scan = prev
      }

      if breakIndex == currentStart {
        breakIndex = hardEnd
      }

      // Trim trailing whitespace on wrapped segment while keeping at least one character on the line.
      var visibleEnd = breakIndex
      while visibleEnd > currentStart, line[line.index(before: visibleEnd)].isWhitespace {
        visibleEnd = line.index(before: visibleEnd)
      }
      if visibleEnd == currentStart {
        visibleEnd = breakIndex
      }

      let segmentCount = line.distance(from: currentStart, to: visibleEnd)
      widths.append(Double(segmentCount) * charWidth)

      var nextStart = breakIndex
      while nextStart < line.endIndex, line[nextStart].isWhitespace {
        nextStart = line.index(after: nextStart)
      }
      currentStart = nextStart
    }

    return widths.isEmpty ? [0] : widths
  }
}
