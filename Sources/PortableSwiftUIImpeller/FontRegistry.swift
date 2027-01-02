import Foundation
import Impeller
public import PortableSwiftUI

public enum FontError: Error, Equatable, Sendable, CustomStringConvertible {
  case unregisteredFamily(String, registered: [String])
  /// `scalars` are the code points of the character, as "U+54C8".
  case missingGlyph(scalars: [String], families: [String])
  /// The system font was asked for in a design that the registry was given no family for.
  case unregisteredDesign(Font.Design)
  /// The system answered with another family or with none.
  case notOnThisSystem(family: String, weight: PortableSwiftUI.FontWeight, found: String?)

  public var description: String {
    switch self {
    case .unregisteredFamily(let family, let registered):
      "no font is registered as \"\(family)\", only as \(registered); register it with FontRegistry.register first, as "
        + "Impeller would draw the text with the machine's own default font"
    case .missingGlyph(let scalars, let families):
      "none of the font families \(families) has a glyph for \(scalars.joined(separator: " ")); name a family that has "
        + "it, or for a test add the character to scripts/make-test-fonts.sh and run it"
    case .unregisteredDesign(let design):
      "no family is registered for the \(design) design of the system font; call registerSystemDesignFamilies() on "
        + "this FontRegistry before laying out text"
    case .notOnThisSystem(let family, let weight, let found):
      "the system has no font family \"\(family)\" of weight \(weight.rawValue); it offered \(found ?? "nothing")"
    }
  }
}

/// The fonts that text is drawn with, and which of them draws each character.
///
/// Impeller takes one family for each run of text, and where that family is not registered it silently takes a font of
/// the machine; a character that a registered family lacks becomes a box, also silently. So a text is divided here into
/// runs, each of a family that was registered and has the run's characters.
@MainActor
public final class FontRegistry {
  public enum MissingGlyphs: Sendable {
    /// Text with a character that no family of its style has throws `FontError.missingGlyph`, as a test wants.
    case refused
    /// Such a character is drawn as the first family's box, as an app wants for what a stranger typed.
    case drawnAsBoxes
  }

  /// The family the static Inter 4.1 faces bundled with `PortableSwiftUIImpeller` are registered under by
  /// `registerBundledInter()`.
  public nonisolated static let interFamily = "Inter"

  /// The cap height as a fraction of the font size, for a family whose faces say none in `OS/2`.
  public nonisolated static let defaultCapHeightRatio = 0.72

  let missingGlyphs: MissingGlyphs
  let context: TypographyContext
  /// The faces of each family in the order they were registered, each with the weight its tables name.
  private var coverage: [String: [Face]] = [:]
  /// The cap height of each family as a fraction of the font size, from the first of its faces that says one in `OS/2`.
  private var capHeightRatios: [String: Double] = [:]
  /// The families that the system font is drawn in for the designs that have their own, once they are registered.
  private var designFamilies: (monospaced: String, serif: String)?
  /// One of each face, as a `FontFile` stays mapped for ever.
  private var files: [FaceKey: FontFile] = [:]

  private struct FaceKey: Hashable {
    var path: String
    var index: Int
  }

  private struct Face {
    /// `OS/2` `usWeightClass`: 400 regular, 700 bold.
    var weight: Int
    var characters: CharacterCoverage
  }

  public init(missingGlyphs: MissingGlyphs) throws {
    self.missingGlyphs = missingGlyphs
    context = try TypographyContext()
  }

  /// Adds one face to `family`. Its weight is the one its own tables name; the faces of other weights are added to the
  /// same family by further calls. `faceIndex` is for a collection (.ttc).
  public func register(path: String, faceIndex: Int = 0, family: String) throws {
    let key = FaceKey(path: path, index: faceIndex)
    let file = try files[key] ?? FontFile(path: path, faceIndex: faceIndex)
    files[key] = file
    guard let weight = try file.weightClass() else {
      throw ImpellerError.unusableFont(
        path: path,
        reason: "it has no OS/2 table naming its weight, so no weight of text can choose it")
    }
    let characters = try CharacterCoverage(file)
    try context.register(file, family: family)
    coverage[family, default: []].append(Face(weight: Int(weight), characters: characters))
    if capHeightRatios[family] == nil, let ratio = try file.capHeightRatio() {
      capHeightRatios[family] = ratio
    }
  }

  /// Finds the family among the machine's fonts and registers a face for each weight, under the family's own name.
  public func registerSystemFamily(_ family: String, weights: [PortableSwiftUI.FontWeight]) throws {
    for weight in weights {
      let face = try SystemFonts.face(family: family, weight: weight)
      try register(path: face.path, faceIndex: face.index, family: family)
    }
  }

  /// Registers the static Inter 4.1 faces bundled with `PortableSwiftUIImpeller` (Regular, Medium, SemiBold and Bold)
  /// under `interFamily`.
  public func registerBundledInter() throws {
    for file in ["Inter-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf", "Inter-Bold.ttf"] {
      try register(path: Self.bundledFontPath(file), family: Self.interFamily)
    }
  }

  /// Registers the machine's monospaced and serif families, which the system font, a style whose first family is
  /// `interFamily`, is drawn in for those designs. A machine without one of them is refused.
  public func registerSystemDesignFamilies() throws {
    #if os(Windows)
      let (monospaced, serif) = ("Consolas", "Georgia")
    #else
      let (monospaced, serif) = ("Noto Sans Mono CJK TC", "Noto Serif CJK TC")
    #endif
    try registerSystemFamily(monospaced, weights: [.regular, .bold])
    try registerSystemFamily(serif, weights: [.regular, .bold])
    designFamilies = (monospaced, serif)
  }

  /// The families of `style` with the one its `design` asks for before them. The machine has no rounded family, so
  /// `.rounded` adds none, and neither does any design of a first family other than `interFamily`.
  func families(for style: TextStyle) throws(FontError) -> [String] {
    switch style.design {
    case .monospaced, .serif: break
    case .default, .rounded: return style.families
    }
    guard style.families.first == Self.interFamily else { return style.families }
    guard let designFamilies else { throw .unregisteredDesign(style.design) }
    let family = style.design == .serif ? designFamilies.serif : designFamilies.monospaced
    return [family] + style.families
  }

  /// The fonts an app draws with, and their families in the order a character is looked up in: the bundled Inter for
  /// Latin text, then the machine's own for what it lacks; and those of the system font's designs
  /// (`registerSystemDesignFamilies()`). A machine without one of them is refused.
  package static func withSystemFallbacks() throws -> (registry: FontRegistry, families: [String]) {
    #if os(Windows)
      let (text, emoji) = ("Segoe UI", "Segoe UI Emoji")
    #else
      let (text, emoji) = ("Noto Sans CJK TC", "Noto Color Emoji")
    #endif
    let registry = try FontRegistry(missingGlyphs: .drawnAsBoxes)
    try registry.registerBundledInter()
    try registry.registerSystemFamily(text, weights: [.regular, .bold])
    try registry.registerSystemFamily(emoji, weights: [.regular])
    try registry.registerSystemDesignFamilies()
    return (registry, [interFamily, text, emoji])
  }

  /// Where the resource bundle of `PortableSwiftUIImpeller` holds `file` of its `Fonts` folder: a plain folder of the
  /// resources themselves on Linux and Windows, or the one its `resourceURL` names where the bundle has it further in.
  public static func bundledFontPath(_ file: String) -> String {
    (Bundle.module.resourceURL ?? Bundle.module.bundleURL)
      .appending(path: "Fonts/\(file)", directoryHint: .notDirectory).path
  }

  /// The height of a capital letter in `family` as a fraction of the font size: `OS/2` `sCapHeight` over `head`
  /// `unitsPerEm` of the first face registered under it that says both, or else `defaultCapHeightRatio`.
  public func capHeightRatio(of family: String) -> Double {
    capHeightRatios[family] ?? Self.defaultCapHeightRatio
  }

  struct Run: Equatable {
    var family: String
    var text: String
  }

  /// `text` divided where the family changes. A grapheme cluster is never divided. Each character takes the first family
  /// of `families` that has it in the face that `weight` chooses, as `nearestFace(in:weight:)` says.
  func runs(_ text: String, families: [String], weight: PortableSwiftUI.FontWeight)
    throws(FontError) -> [Run]
  {
    let characters = try families.map { family throws(FontError) in
      guard let faces = coverage[family], let face = nearestFace(in: faces, weight: weight) else {
        throw .unregisteredFamily(family, registered: coverage.keys.sorted())
      }
      return face.characters
    }
    guard let first = families.first else {
      throw .unregisteredFamily("", registered: coverage.keys.sorted())
    }
    var runs: [Run] = []
    for character in text {
      let needed = character.unicodeScalars.filter {
        !$0.properties.isDefaultIgnorableCodePoint && !isControl($0)
      }
      let choice = zip(families, characters).first { _, covered in
        needed.allSatisfy(covered.contains)
      }?.0
      if choice == nil, missingGlyphs == .refused {
        let scalars = needed.map { "U+" + String($0.value, radix: 16, uppercase: true) }
        throw .missingGlyph(scalars: scalars, families: families)
      }
      // What has no glyph of its own, as a line break, stays with the run before it.
      let family = needed.isEmpty ? runs.last?.family ?? first : (choice ?? first)
      if runs.last?.family == family {
        runs[runs.count - 1].text.append(character)
      } else {
        runs.append(Run(family: family, text: String(character)))
      }
    }
    return runs.isEmpty ? [Run(family: first, text: "")] : runs
  }

  /// The face of a family that draws text of `weight`: the one whose own weight is nearest, and of two as near the
  /// lighter for 500 and the heavier for 400, 600 and 700, which is how Impeller chooses among the faces registered
  /// under one family (`FontTests.aFamilyAnswersWithTheFaceOfTheRequestedWeight`). `nil` for a family of no face.
  private func nearestFace(in faces: [Face], weight: PortableSwiftUI.FontWeight) -> Face? {
    func distance(_ face: Face) -> Int { abs(face.weight - weight.rawValue) }
    return faces.min { lhs, rhs in
      let (left, right) = (distance(lhs), distance(rhs))
      if left != right { return left < right }
      return weight == .medium ? lhs.weight < rhs.weight : lhs.weight > rhs.weight
    }
  }

  private func isControl(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control
  }
}
