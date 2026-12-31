/// Measures wrapped text bounds in logical points for `ViewGraph` layout without depending on GPU or host fonts.
@MainActor
public protocol TextMeasurer {
  func measure(_ text: String, style: TextStyle, proposedWidth: Double?) -> Size
}

/// Deterministic, pure-Swift monospaced text measurer for Tier 1 layout tests and Tier 2 `DrawOp` snapshots.
@MainActor
public struct FixedWidthTextMeasurer: TextMeasurer, Hashable, Sendable {
  /// Fraction of `style.size` used as each character's horizontal advance.
  public var characterWidthFactor: Double
  /// Multiplier of `style.size` rounded up to produce each line's height.
  public var lineHeightFactor: Double

  public init(characterWidthFactor: Double = 0.6, lineHeightFactor: Double = 1.25) {
    self.characterWidthFactor = characterWidthFactor
    self.lineHeightFactor = lineHeightFactor
  }

  public func measure(_ text: String, style: TextStyle, proposedWidth: Double?) -> Size {
    let charWidth = max(0, style.size * characterWidthFactor)
    let lineHeight = max(1, (style.size * lineHeightFactor).rounded(.up))
    let maxLineWidth: Double? = proposedWidth.flatMap { width in
      (width.isFinite && width > 0) ? width : nil
    }

    let rawLines = text.split(separator: "\n", omittingEmptySubsequences: false)
    var totalLineCount = 0
    var widestLine = 0.0

    for rawLine in rawLines {
      if rawLine.isEmpty {
        totalLineCount += 1
        continue
      }

      guard let maxLineWidth else {
        totalLineCount += 1
        widestLine = max(widestLine, Double(rawLine.count) * charWidth)
        continue
      }

      let wrapped = wrapLine(rawLine, charWidth: charWidth, maxWidth: maxLineWidth)
      for segmentWidth in wrapped {
        totalLineCount += 1
        widestLine = max(widestLine, segmentWidth)
      }
    }

    let finalLines = max(1, totalLineCount)
    return Size(width: widestLine, height: Double(finalLines) * lineHeight)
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
