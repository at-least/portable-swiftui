import CImpeller

/// What Impeller measured of one line of a paragraph, copied out of its line metrics.
public struct LineMetrics: Hashable, Sendable {
  public var unscaledAscent: Double
  public var ascent: Double
  public var descent: Double
  /// From the paragraph's top down to the line's baseline.
  public var baseline: Double
  public var isHardBreak: Bool
  public var width: Double
  public var height: Double
  public var left: Double
  public var start: Int
  public var end: Int
  public var endExcludingWhitespace: Int
  public var endIncludingNewline: Int

  /// From the paragraph's top down to the line's.
  public var top: Double { baseline - ascent }
}

/// What Impeller knows of one grapheme cluster of a paragraph, copied out of its glyph info.
public struct GlyphInfo: Hashable, Sendable {
  public var cluster: UTF16Range
  public var bounds: Rect
  public var direction: WritingDirection
  public var isEllipsis: Bool
}

/// Shaped and wrapped text. Every index is in UTF-16 code units.
@MainActor
public final class Paragraph {
  let handle: MainThreadHandle

  init(_ handle: MainThreadHandle) { self.handle = handle }

  public var maxWidth: Float { unsafe ImpellerParagraphGetMaxWidth(handle.pointer) }
  public var height: Float { unsafe ImpellerParagraphGetHeight(handle.pointer) }
  /// Of a paragraph with no line, the most negative float.
  public var longestLineWidth: Float { unsafe ImpellerParagraphGetLongestLineWidth(handle.pointer) }
  public var minIntrinsicWidth: Float {
    unsafe ImpellerParagraphGetMinIntrinsicWidth(handle.pointer)
  }
  public var maxIntrinsicWidth: Float {
    unsafe ImpellerParagraphGetMaxIntrinsicWidth(handle.pointer)
  }
  public var ideographicBaseline: Float {
    unsafe ImpellerParagraphGetIdeographicBaseline(handle.pointer)
  }
  public var alphabeticBaseline: Float {
    unsafe ImpellerParagraphGetAlphabeticBaseline(handle.pointer)
  }
  public var lineCount: Int { unsafe Int(ImpellerParagraphGetLineCount(handle.pointer)) }

  public func wordBoundary(at codeUnit: Int) -> UTF16Range {
    var c = ImpellerRange()
    unsafe ImpellerParagraphGetWordBoundary(handle.pointer, codeUnit, &c)
    return UTF16Range(start: Int(c.start), end: Int(c.end))
  }

  public func lineMetrics() throws(ImpellerError) -> [LineMetrics] {
    // Borrowed from the paragraph: the function's name has no "New", so there is no reference to release.
    let metrics = unsafe try created(
      ImpellerParagraphGetLineMetrics(handle.pointer), by: "ImpellerParagraphGetLineMetrics")
    return (0..<lineCount).map { line in
      unsafe LineMetrics(
        unscaledAscent: ImpellerLineMetricsGetUnscaledAscent(metrics, line),
        ascent: ImpellerLineMetricsGetAscent(metrics, line),
        descent: ImpellerLineMetricsGetDescent(metrics, line),
        baseline: ImpellerLineMetricsGetBaseline(metrics, line),
        isHardBreak: ImpellerLineMetricsIsHardbreak(metrics, line),
        width: ImpellerLineMetricsGetWidth(metrics, line),
        height: ImpellerLineMetricsGetHeight(metrics, line),
        left: ImpellerLineMetricsGetLeft(metrics, line),
        start: ImpellerLineMetricsGetCodeUnitStartIndex(metrics, line),
        end: ImpellerLineMetricsGetCodeUnitEndIndex(metrics, line),
        endExcludingWhitespace: ImpellerLineMetricsGetCodeUnitEndIndexExcludingWhitespace(
          metrics, line),
        endIncludingNewline: ImpellerLineMetricsGetCodeUnitEndIndexIncludingNewline(metrics, line))
    }
  }

  /// The grapheme cluster that holds the code unit; nil past the end of the text, and in an empty one.
  public func glyph(at codeUnit: Int) -> GlyphInfo? {
    unsafe copied(ImpellerParagraphCreateGlyphInfoAtCodeUnitIndexNew(handle.pointer, codeUnit))
  }

  /// The grapheme cluster nearest to the point; nil in an empty text.
  public func glyph(nearest point: Point) -> GlyphInfo? {
    unsafe copied(
      ImpellerParagraphCreateGlyphInfoAtParagraphCoordinatesNew(
        handle.pointer, Double(point.x), Double(point.y)))
  }

  private func copied(_ glyph: OpaquePointer?) -> GlyphInfo? {
    guard let glyph = unsafe glyph else { return nil }
    defer { unsafe ImpellerGlyphInfoRelease(glyph) }
    var c = ImpellerRect()
    unsafe ImpellerGlyphInfoGetGraphemeClusterBounds(glyph, &c)
    return unsafe GlyphInfo(
      cluster: UTF16Range(
        start: ImpellerGlyphInfoGetGraphemeClusterCodeUnitRangeBegin(glyph),
        end: ImpellerGlyphInfoGetGraphemeClusterCodeUnitRangeEnd(glyph)),
      // The pinned release fills x with the top and y with the left (toolkit/interop/glyph_info.cc).
      bounds: Rect(x: c.y, y: c.x, width: c.width, height: c.height),
      direction: ImpellerGlyphInfoGetTextDirection(glyph) == kImpellerTextDirectionRTL
        ? .rightToLeft : .leftToRight,
      isEllipsis: ImpellerGlyphInfoIsEllipsis(glyph))
  }
}
