import Foundation
import Impeller
import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIImpeller

private let black = PortableSwiftUI.Color(red: 0, green: 0, blue: 0)

/// P0-5.
// Serialized: each test makes its own `OffscreenRenderer`, and many `lavapipe` devices and LLVM JIT contexts at
// once exhaust the memory of `windows-2022`.
@MainActor
@Suite(.serialized)
struct FontTests {
  private func frame(
    _ text: String, _ families: [String], weight: PortableSwiftUI.FontWeight = .regular
  )
    -> [DrawOp]
  {
    let style = TextStyle(families: families, size: 40, weight: weight, color: black)
    return [.text(text, style, at: PortableSwiftUI.Point(x: 0, y: 0), width: 400)]
  }

  private func image(_ frame: [DrawOp], _ fonts: FontRegistry) throws -> PixelImage {
    try OffscreenRenderer(fonts: fonts).image(
      of: frame, size: PortableSwiftUI.Size(width: 400, height: 60), scale: 1)
  }

  /// The sum of the alpha: how much of the page is covered.
  private func ink(_ image: PixelImage) -> Int {
    stride(from: 3, to: image.bytes.count, by: 4).reduce(0) { $0 + Int(image.bytes[$1]) }
  }

  @Test func aFamilyThatIsNotRegisteredIsRefused() throws {
    let fonts = try TestFonts.registry(missingGlyphs: .drawnAsBoxes)
    #expect(
      throws: FontError.unregisteredFamily(
        "Noto Sans CJK TC", registered: TestFonts.families.sorted())
    ) {
      try image(frame("你", ["Noto Sans CJK TC"]), fonts)
    }
  }

  @Test func aMissingGlyphIsRefusedInATest() throws {
    #expect(throws: FontError.missingGlyph(scalars: ["U+99AC"], families: TestFonts.families)) {
      try image(frame("你馬", TestFonts.families), try TestFonts.registry())
    }
  }

  @Test func aMissingGlyphIsDrawnAsABoxWhereThatIsAsked() throws {
    let fonts = try TestFonts.registry(missingGlyphs: .drawnAsBoxes)
    #expect(ink(try image(frame("馬", TestFonts.families), fonts)) > 0)
  }

  @Test func eachCharacterIsDrawnWithTheFirstFamilyThatHasIt() throws {
    let fonts = try TestFonts.registry()
    let mixed = try image(frame("A你", TestFonts.families), fonts)
    let latin = try image(frame("A", [TestFonts.latin]), fonts)
    #expect(ink(mixed) > ink(latin))
    let weights = try FontRegistry(missingGlyphs: .refused)
    try weights.register(path: TestFonts.path("NotoSansTC-Regular.otf"), family: "thin")
    try weights.register(path: TestFonts.path("NotoSansTC-Bold.otf"), family: "thick")
    let (thin, thick) = (
      try image(frame("你", ["thin"]), weights), try image(frame("你", ["thick"]), weights)
    )
    #expect(thin != thick)
    #expect(try image(frame("你", ["thin", "thick"]), weights) == thin)
    #expect(try image(frame("你", ["thick", "thin"]), weights) == thick)
    #expect(throws: FontError.missingGlyph(scalars: ["U+4F60"], families: [TestFonts.latin])) {
      try image(frame("A你", [TestFonts.latin]), fonts)
    }
  }

  @Test func theWeightChoosesTheFace() throws {
    let fonts = try TestFonts.registry()
    let regular = ink(try image(frame("測試字型粗細", [TestFonts.chinese]), fonts))
    let bold = ink(try image(frame("測試字型粗細", [TestFonts.chinese], weight: .bold), fonts))
    print("P0-5 weights: ink \(regular) regular, \(bold) bold")
    #expect(Double(bold) > 1.15 * Double(regular))
  }

  /// U+9AA8 is written with its inner corner on the left in Japan and on the right in Taiwan.
  @Test(.enabled(if: Machine.isLinux, "Noto's collection is where debian/packages.txt installs it"))
  func theFaceIndexChoosesTheFaceOfACollection() throws {
    let path = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
    let fonts = try FontRegistry(missingGlyphs: .refused)
    for index in [0, 3] {
      try fonts.register(path: path, faceIndex: index, family: "face \(index)")
    }
    try fonts.registerSystemFamily("Noto Sans CJK TC", weights: [.regular])
    let first = try image(frame("骨", ["face 0"]), fonts)
    let taiwanese = try image(frame("骨", ["face 3"]), fonts)
    #expect(first != taiwanese)
    #expect(try image(frame("骨", ["Noto Sans CJK TC"]), fonts) == taiwanese)
  }

  /// The machine has a color emoji font, of one weight.
  @Test(.enabled(if: Machine.isLinux, "Noto Color Emoji is installed on Linux"))
  func aWeightThatTheMachineLacksIsRefused() throws {
    let fonts = try FontRegistry(missingGlyphs: .refused)
    let family = "Noto Color Emoji"
    try fonts.registerSystemFamily(family, weights: [.regular])
    // Each by itself, as Fontconfig answers a bold one with a face to be thickened and a medium one with the regular.
    #expect(throws: FontError.self) { try fonts.registerSystemFamily(family, weights: [.medium]) }
    #expect(throws: FontError.self) { try fonts.registerSystemFamily(family, weights: [.bold]) }
  }

  @Test(.enabled(if: Machine.isWindows, "DirectWrite resolves Segoe UI on Windows"))
  func directWriteFindsSegoeUIAndRefusesMissingWeight() throws {
    let fonts = try FontRegistry(missingGlyphs: .refused)
    try fonts.registerSystemFamily("Segoe UI", weights: [.regular, .bold])
    try fonts.registerSystemFamily("Segoe UI Emoji", weights: [.regular])
    #expect(throws: FontError.self) {
      try fonts.registerSystemFamily("Segoe UI Emoji", weights: [.medium])
    }
    #expect(throws: FontError.self) {
      try fonts.registerSystemFamily("Segoe UI Emoji", weights: [.bold])
    }
  }

  @Test func aFamilyThatTheMachineLacksIsRefused() throws {
    let fonts = try FontRegistry(missingGlyphs: .refused)
    #expect {
      try fonts.registerSystemFamily("No Such Family", weights: [.regular])
    } throws: { error in
      guard
        case FontError.notOnThisSystem(family: "No Such Family", weight: .regular, found: _) = error
      else {
        return false
      }
      return true
    }
  }

  /// The cap height of a face is `OS/2` `sCapHeight` over `head` `unitsPerEm`, which is what a control centers a title by.
  @Test func theCapHeightIsReadFromOS2OverTheHeadUnitsPerEm() throws {
    func ratio(_ file: String) throws -> Double? {
      try FontFile(path: TestFonts.path(file)).capHeightRatio()
    }
    #expect(try ratio("NotoSans-Regular.ttf") == 714.0 / 1000.0)
    #expect(try ratio("NotoSansTC-Regular.otf") == 733.0 / 1000.0)
    #expect(try ratio("NotoColorEmoji.ttf") == 1900.0 / 2048.0)
    let inter = try FontFile(path: FontRegistry.bundledFontPath("Inter-Regular.ttf"))
    #expect(try inter.capHeightRatio() == 1490.0 / 2048.0)
    for weight in ["Medium", "SemiBold", "Bold"] {
      #expect(
        try FontFile(path: FontRegistry.bundledFontPath("Inter-\(weight).ttf")).capHeightRatio()
          == 1490.0 / 2048.0)
    }
  }

  /// The bundled Inter 4.1 faces: four weights under one family, each drawing its own ink, and the family's cap height.
  @Test func theBundledInterIsRegisteredUnderItsFamilyWithItsCapHeight() throws {
    let fonts = try TestFonts.registryWithInter()
    #expect(fonts.capHeightRatio(of: TestFonts.inter) == 1490.0 / 2048.0)
    #expect(fonts.capHeightRatio(of: TestFonts.latin) == 714.0 / 1000.0)
    #expect(fonts.capHeightRatio(of: "No Such Family") == FontRegistry.defaultCapHeightRatio)

    // Inter has the Latin characters and not the Chinese ones, which the test font answers for.
    #expect(
      try fonts.runs("A你", families: TestFonts.interFamilies, weight: .regular)
        == [
          FontRegistry.Run(family: TestFonts.inter, text: "A"),
          FontRegistry.Run(family: TestFonts.chinese, text: "你"),
        ])
    #expect(
      try fonts.runs("SwiftUI", families: [TestFonts.inter], weight: .semibold)
        == [FontRegistry.Run(family: TestFonts.inter, text: "SwiftUI")])

    // The four faces are each their own, and of the four the weight chooses its own: each weight's ink is its face's.
    let text = "Hamburgefonstiv"
    let weights: [PortableSwiftUI.FontWeight] = [.regular, .medium, .semibold, .bold]
    let alone = try ["Regular", "Medium", "SemiBold", "Bold"].map { file in
      let registry = try FontRegistry(missingGlyphs: .refused)
      try registry.register(path: FontRegistry.bundledFontPath("Inter-\(file).ttf"), family: "one")
      return ink(try image(frame(text, ["one"]), registry))
    }
    #expect(zip(alone, alone.dropFirst()).allSatisfy { $0 < $1 })
    for (weight, faceInk) in zip(weights, alone) {
      #expect(ink(try image(frame(text, [TestFonts.inter], weight: weight), fonts)) == faceInk)
    }
  }

  /// A family of faces of different coverage answers for a character with the face that the weight chooses, the one
  /// whose own weight is nearest. Every face used to be asked, so a character that one of them lacked was refused for
  /// the whole family.
  @Test func aFamilyAnswersWithTheFaceOfTheRequestedWeight() throws {
    let fonts = try FontRegistry(missingGlyphs: .refused)
    // Noto Sans Regular has the Latin characters and weighs 400; Noto Sans TC Bold has the Chinese ones and weighs 700.
    let family = "two weights"
    try fonts.register(path: TestFonts.path("NotoSans-Regular.ttf"), family: family)
    try fonts.register(path: TestFonts.path("NotoSansTC-Bold.otf"), family: family)

    func runs(_ text: String, _ weight: PortableSwiftUI.FontWeight) throws(FontError)
      -> [FontRegistry.Run]
    {
      try fonts.runs(text, families: [family], weight: weight)
    }
    let latin = [FontRegistry.Run(family: family, text: "A")]
    let chinese = [FontRegistry.Run(family: family, text: "你")]
    // The regular face has A; the bold one, the only face with 你, is chosen for 600 and 700, the nearer weights.
    #expect(try runs("A", .regular) == latin)
    #expect(try runs("A", .medium) == latin)
    #expect(try runs("你", .semibold) == chinese)
    #expect(try runs("你", .bold) == chinese)
    // 500 is as near 400 as 700, and Impeller takes the lighter face there: the one without 你.
    #expect(throws: FontError.missingGlyph(scalars: ["U+4F60"], families: [family])) {
      try runs("你", .medium)
    }
    // The chosen face lacks the character: refused, as the box Impeller would draw tells nobody.
    #expect(throws: FontError.missingGlyph(scalars: ["U+4F60"], families: [family])) {
      try runs("A你", .regular)
    }
    #expect(throws: FontError.missingGlyph(scalars: ["U+41"], families: [family])) {
      try runs("A你", .semibold)
    }
    // A family after it takes what the first cannot draw.
    try fonts.register(path: TestFonts.path("NotoSansTC-Regular.otf"), family: TestFonts.chinese)
    #expect(
      try fonts.runs("A你", families: [family, TestFonts.chinese], weight: .regular)
        == [
          FontRegistry.Run(family: family, text: "A"),
          FontRegistry.Run(family: TestFonts.chinese, text: "你"),
        ])
  }

  @Test func aFileThatIsNoFontIsRefused() throws {
    let fonts = try FontRegistry(missingGlyphs: .refused)
    #expect(throws: ImpellerError.self) {
      try fonts.register(path: TestFonts.path("OFL.txt"), family: "x")
    }
    #expect(throws: ImpellerError.self) {
      try fonts.register(path: TestFonts.path("NotoSans-Regular.ttf"), faceIndex: 1, family: "x")
    }
  }
}
