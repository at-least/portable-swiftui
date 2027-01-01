import Impeller
public import PortableSwiftUI

public enum FontError: Error, Equatable, Sendable, CustomStringConvertible {
  case unregisteredFamily(String, registered: [String])
  /// `scalars` are the code points of the character, as "U+54C8".
  case missingGlyph(scalars: [String], families: [String])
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

  let missingGlyphs: MissingGlyphs
  let context: TypographyContext
  private var coverage: [String: [CharacterCoverage]] = [:]
  /// One of each face, as a `FontFile` stays mapped for ever.
  private var files: [Face: FontFile] = [:]

  private struct Face: Hashable {
    var path: String
    var index: Int
  }

  public init(missingGlyphs: MissingGlyphs) throws {
    self.missingGlyphs = missingGlyphs
    context = try TypographyContext()
  }

  /// Adds one face to `family`. Its weight is the one its own tables name; the faces of other weights are added to the
  /// same family by further calls. `faceIndex` is for a collection (.ttc).
  public func register(path: String, faceIndex: Int = 0, family: String) throws {
    let face = Face(path: path, index: faceIndex)
    let file = try files[face] ?? FontFile(path: path, faceIndex: faceIndex)
    files[face] = file
    let covered = try CharacterCoverage(file)
    try context.register(file, family: family)
    coverage[family, default: []].append(covered)
  }

  /// Finds the family among the machine's fonts and registers a face for each weight, under the family's own name.
  public func registerSystemFamily(_ family: String, weights: [PortableSwiftUI.FontWeight]) throws {
    for weight in weights {
      let face = try SystemFonts.face(family: family, weight: weight)
      try register(path: face.path, faceIndex: face.index, family: family)
    }
  }

  struct Run: Equatable {
    var family: String
    var text: String
  }

  /// `text` divided where the family changes. A grapheme cluster is never divided.
  func runs(_ text: String, families: [String]) throws(FontError) -> [Run] {
    let choices = try families.map { family throws(FontError) in
      guard let faces = coverage[family] else {
        throw .unregisteredFamily(family, registered: coverage.keys.sorted())
      }
      return (family: family, faces: faces)
    }
    guard let first = choices.first else {
      throw .unregisteredFamily("", registered: coverage.keys.sorted())
    }
    var runs: [Run] = []
    for character in text {
      let needed = character.unicodeScalars.filter {
        !$0.properties.isDefaultIgnorableCodePoint && !isControl($0)
      }
      let choice = choices.first { choice in
        choice.faces.allSatisfy { face in needed.allSatisfy(face.contains) }
      }
      if choice == nil, missingGlyphs == .refused {
        let scalars = needed.map { "U+" + String($0.value, radix: 16, uppercase: true) }
        throw .missingGlyph(scalars: scalars, families: families)
      }
      // What has no glyph of its own, as a line break, stays with the run before it.
      let family = needed.isEmpty ? runs.last?.family ?? first.family : (choice ?? first).family
      if runs.last?.family == family {
        runs[runs.count - 1].text.append(character)
      } else {
        runs.append(Run(family: family, text: String(character)))
      }
    }
    return runs.isEmpty ? [Run(family: first.family, text: "")] : runs
  }

  private func isControl(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control
  }
}
