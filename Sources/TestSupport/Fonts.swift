import Foundation
public import PortableSwiftUIImpeller

/// The fonts in this repository, which scripts/make-test-fonts.sh cut from the Noto fonts. A test that draws text with
/// them alone draws the same on every machine.
public enum TestFonts: Sendable {
  public static let latin = "Test Sans"
  public static let hebrew = "Test Sans Hebrew"
  public static let chinese = "Test Sans TC"
  public static let emoji = "Test Emoji"
  public static let families = [latin, chinese, hebrew, emoji]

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

  public static func path(_ file: String) -> String {
    // A Mac's bundle has its resources in a folder further in.
    let resources = Bundle.module.resourceURL ?? Bundle.module.bundleURL
    return resources.appending(path: "Fonts/\(file)", directoryHint: .notDirectory).path
  }
}
