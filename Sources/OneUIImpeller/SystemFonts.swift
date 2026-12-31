import OneUI

#if os(Linux)
  import CFontconfig
#else
  import CoreText
  import Foundation
#endif

/// Finds a font family's file among those installed on the machine.
enum SystemFonts {
  struct Face: Equatable, Sendable {
    var path: String
    var index: Int
  }

  #if os(Linux)
    /// Fontconfig always answers with some font, so its family and weight are compared with those asked for.
    static func face(family: String, weight: FontWeight) throws(FontError) -> Face {
      func notFound(_ found: String?) -> FontError {
        .notOnThisSystem(family: family, weight: weight, found: found)
      }
      guard let pattern = unsafe FcPatternCreate() else { throw notFound(nil) }
      defer { unsafe FcPatternDestroy(pattern) }
      unsafe FcPatternAddString(pattern, FC_FAMILY, family)
      unsafe FcPatternAddDouble(
        pattern, FC_WEIGHT, FcWeightFromOpenTypeDouble(Double(weight.rawValue)))
      unsafe FcPatternAddInteger(pattern, FC_SLANT, FC_SLANT_ROMAN)
      unsafe FcPatternAddBool(pattern, FC_VARIABLE, FcFalse)
      unsafe FcConfigSubstitute(nil, pattern, FcMatchPattern)
      unsafe FcDefaultSubstitute(pattern)
      var result = FcResultNoMatch
      guard let match = unsafe FcFontMatch(nil, pattern, &result) else { throw notFound(nil) }
      defer { unsafe FcPatternDestroy(match) }

      var (index, position) = (Int32(0), Int32(0))
      var names: [String] = []
      var name: UnsafeMutablePointer<FcChar8>?
      while unsafe FcPatternGetString(match, FC_FAMILY, position, &name) == FcResultMatch,
        let found = unsafe name
      {
        names.append(unsafe String(cString: found))
        position += 1
      }
      guard names.contains(family) else { throw notFound(names.first) }
      var fontconfigs = 0.0
      guard unsafe FcPatternGetDouble(match, FC_WEIGHT, 0, &fontconfigs) == FcResultMatch else {
        throw notFound(names.first)
      }
      // Fontconfig calls a lighter face bold where it wants it thickened as it is drawn, which Impeller would not do.
      var isThickened = FcFalse
      if unsafe FcPatternGetBool(match, FC_EMBOLDEN, 0, &isThickened) == FcResultMatch,
        isThickened == FcTrue
      {
        throw notFound("a lighter face of \(family), to be thickened")
      }
      let found = FcWeightToOpenTypeDouble(fontconfigs).rounded()
      guard found == Double(weight.rawValue) else {
        throw notFound("\(family) of weight \(Int(found))")
      }
      var path: UnsafeMutablePointer<FcChar8>?
      guard unsafe FcPatternGetString(match, FC_FILE, 0, &path) == FcResultMatch,
        let path = unsafe path,
        unsafe FcPatternGetInteger(match, FC_INDEX, 0, &index) == FcResultMatch
      else { throw notFound(names.first) }
      return Face(path: unsafe String(cString: path), index: Int(index))
    }
  #else
    static func face(family: String, weight: FontWeight) throws(FontError) -> Face {
      func notFound(_ found: String?) -> FontError {
        .notOnThisSystem(family: family, weight: weight, found: found)
      }
      // CoreText's weights run from -1 to 1; these are those of NSFont.Weight.
      let trait: Double =
        switch weight {
        case .regular: 0
        case .medium: 0.23
        case .semibold: 0.3
        case .bold: 0.4
        }
      let traits = [kCTFontWeightTrait as String: trait]
      let attributes: [String: Any] = [
        kCTFontFamilyNameAttribute as String: family, kCTFontTraitsAttribute as String: traits,
      ]
      let font = CTFontCreateWithFontDescriptor(
        CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), 0, nil)
      let found = CTFontCopyFamilyName(font) as String
      guard found == family, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else {
        throw notFound(found)
      }
      let traitsFound = CTFontCopyTraits(font) as? [String: Any]
      let traitFound = traitsFound?[kCTFontWeightTrait as String] as? Double
      guard let traitFound, abs(traitFound - trait) < 0.03 else {
        throw notFound(
          "\(family) of CoreText's weight \(traitFound.map { "\($0)" } ?? "unknown"), wanted \(trait)"
        )
      }
      // A collection's descriptors come in the order of its faces.
      let name = CTFontCopyPostScriptName(font) as String
      let faces =
        CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
      let index = faces.firstIndex {
        CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String == name
      }
      guard let index else { throw notFound("\(found), but no face \(name) in \(url.path)") }
      return Face(path: url.path, index: index)
    }
  #endif
}
