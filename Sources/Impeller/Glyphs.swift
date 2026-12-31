import CImpeller

/// A face for glyphs that the caller shaped and placed itself; text that Impeller shapes goes through
/// `TypographyContext`.
@MainActor
public final class FontFace {
  let handle: MainThreadHandle

  /// The face that `file` was opened with.
  public init(_ file: FontFile) throws(ImpellerError) {
    var mapping = unsafe file.mapping
    let pointer = unsafe ImpellerFontFaceCreateWithContentsNew(&mapping, nil, 0)
    unsafe handle = MainThreadHandle(
      try created(pointer, by: "ImpellerFontFaceCreateWithContentsNew")
    ) {
      unsafe ImpellerFontFaceRelease($0)
    }
  }
}

public struct PlacedGlyph: Hashable, Sendable {
  public var glyph: UInt16
  public var position: Point

  public init(glyph: UInt16, position: Point) {
    self.glyph = glyph
    self.position = position
  }
}

@MainActor
public final class GlyphBlob {
  let handle: MainThreadHandle

  public init(_ glyphs: [PlacedGlyph], face: FontFace, size: Float) throws(ImpellerError) {
    var style = ImpellerGlyphBlobStyle(font_size: size, scale_x: 1, skew_x: 0, embolden: false)
    let pointer = unsafe ImpellerGlyphBlobCreateNew(
      face.handle.pointer, &style, glyphs.map(\.glyph), glyphs.map(\.position.c),
      UInt32(glyphs.count))
    unsafe handle = MainThreadHandle(try created(pointer, by: "ImpellerGlyphBlobCreateNew")) {
      unsafe ImpellerGlyphBlobRelease($0)
    }
  }

  public var bounds: Rect {
    var c = ImpellerRect()
    unsafe ImpellerGlyphBlobGetBounds(handle.pointer, &c)
    return Rect(c)
  }
}
