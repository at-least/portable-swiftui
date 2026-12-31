import OneUI
import OneUIImpeller

/// The fonts of the machine that the app's text is drawn with.
@MainActor
func systemFonts() throws -> (registry: FontRegistry, families: [String]) {
  #if os(Linux)
    let (text, emoji) = ([("Noto Sans CJK TC", [FontWeight.regular, .bold])], "Noto Color Emoji")
  #else
    let (text, emoji) = (
      // PingFang has no bold.
      [
        ("Helvetica Neue", [FontWeight.regular, .bold]), ("PingFang TC", [.regular, .semibold]),
      ], "Apple Color Emoji"
    )
  #endif
  let registry = try FontRegistry(missingGlyphs: .drawnAsBoxes)
  for (family, weights) in text { try registry.registerSystemFamily(family, weights: weights) }
  try registry.registerSystemFamily(emoji, weights: [.regular])
  return (registry, text.map(\.0) + [emoji])
}
