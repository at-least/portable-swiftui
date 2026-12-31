import SwiftOneUI
import SwiftOneUIImpeller

/// The fonts of the machine that the app's text is drawn with.
@MainActor
func systemFonts() throws -> (registry: FontRegistry, families: [String]) {
  let (text, emoji) = ([("Noto Sans CJK TC", [FontWeight.regular, .bold])], "Noto Color Emoji")
  let registry = try FontRegistry(missingGlyphs: .drawnAsBoxes)
  for (family, weights) in text { try registry.registerSystemFamily(family, weights: weights) }
  try registry.registerSystemFamily(emoji, weights: [.regular])
  return (registry, text.map(\.0) + [emoji])
}
