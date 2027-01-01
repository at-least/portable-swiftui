import Foundation
public import PortableSwiftUIImpeller

/// The fonts in this repository, which scripts/make-test-fonts.sh cut from the Noto fonts, and the bundled Inter 4.1. A
/// test that draws text with them alone draws the same on every machine.
public enum TestFonts: Sendable {
  public static let latin = "Test Sans"
  public static let hebrew = "Test Sans Hebrew"
  public static let chinese = "Test Sans TC"
  public static let emoji = "Test Emoji"
  public static let families = [latin, chinese, hebrew, emoji]

  /// The static Inter 4.1 faces bundled with `PortableSwiftUIImpeller` (`FontRegistry.interFamily`): Regular, Medium,
  /// SemiBold and Bold, each of the same 2,852 codepoints.
  public static let inter = FontRegistry.interFamily
  /// Inter, then the Noto subsets above for what Inter lacks, as the gallery names its families.
  public static let interFamilies = [inter, chinese, hebrew, emoji]

  /// Named otherwise than any font of a machine, so that a machine's own cannot stand in for one.
  @MainActor
  public static func registry(missingGlyphs: FontRegistry.MissingGlyphs = .refused) throws
    -> FontRegistry
  {
    let registry = try FontRegistry(missingGlyphs: missingGlyphs)
    try registry.register(path: path("NotoSans-Regular.ttf"), family: latin)
    try registry.register(path: path("NotoSansHebrew-Regular.ttf"), family: hebrew)
    try registry.register(path: path("NotoSansTC-Regular.otf"), family: chinese)
    try registry.register(path: path("NotoSansTC-Bold.otf"), family: chinese)
    try registry.register(path: path("NotoColorEmoji.ttf"), family: emoji)
    return registry
  }

  /// The Noto subsets of `registry()` and the bundled Inter 4.1 faces under `inter`, for a test that draws with Inter
  /// first and falls to the subsets.
  @MainActor
  public static func registryWithInter(missingGlyphs: FontRegistry.MissingGlyphs = .refused) throws
    -> FontRegistry
  {
    let registry = try registry(missingGlyphs: missingGlyphs)
    try registry.registerBundledInter()
    return registry
  }

  public static func path(_ file: String) -> String {
    // A Mac's bundle has its resources in a folder further in.
    let resources = Bundle.module.resourceURL ?? Bundle.module.bundleURL
    return resources.appending(path: "Fonts/\(file)", directoryHint: .notDirectory).path
  }
}
