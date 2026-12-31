import SwiftOneUI

// Fontconfig on Linux, DirectWrite on Windows.
#if os(Linux)
  import CFontconfig
#elseif os(Windows)
  import CWin32Support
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
  #elseif os(Windows)
    /// DirectWrite matches exact family name, normal style, exact weight, and no synthetic simulations.
    static func face(family: String, weight: FontWeight) throws(FontError) -> Face {
      let pathCapacity = 32_768
      let foundCapacity = 1_024
      var pathBuffer = [CChar](repeating: 0, count: pathCapacity)
      var foundBuffer = [CChar](repeating: 0, count: foundCapacity)
      var faceIndex: Int32 = 0
      let status = unsafe family.withCString { familyPtr in
        unsafe pathBuffer.withUnsafeMutableBufferPointer { pathPtr in
          unsafe foundBuffer.withUnsafeMutableBufferPointer { foundPtr in
            guard let pathBase = unsafe pathPtr.baseAddress,
              let foundBase = unsafe foundPtr.baseAddress
            else { return Int32(1) }
            return unsafe swiftoneui_dwrite_find_font(
              familyPtr,
              Int32(weight.rawValue),
              pathBase,
              pathPtr.count,
              &faceIndex,
              foundBase,
              foundPtr.count)
          }
        }
      }
      if status != 0 {
        let found = unsafe foundBuffer.withUnsafeBufferPointer { ptr -> String? in
          guard let base = unsafe ptr.baseAddress else { return nil }
          let text = unsafe String(cString: base)
          return text.isEmpty ? nil : text
        }
        throw .notOnThisSystem(family: family, weight: weight, found: found)
      }
      let path = unsafe pathBuffer.withUnsafeBufferPointer { ptr in
        guard let base = unsafe ptr.baseAddress else { return "" }
        return unsafe String(cString: base)
      }
      return Face(path: path, index: Int(faceIndex))
    }
  #endif
}
