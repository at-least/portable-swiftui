import Foundation
import Impeller
import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

private let black = PortableSwiftUI.Color(red: 0, green: 0, blue: 0)

/// P0-5.
@MainActor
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
      of: frame, size: PortableSwiftUI.Size(width: 400, height: 60))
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
