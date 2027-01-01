import Impeller
import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

/// Verifies the letter spacing the pinned `at-least/impeller-natives` release adds to Impeller.
@MainActor
struct LetterSpacingTests {
  private func makeLayout(_ text: String, letterSpacing: Double, width: Double = 1_000) throws
    -> TextLayout
  {
    let fonts = try TestFonts.registry()
    let style = TextStyle(
      families: TestFonts.families,
      size: 20,
      color: PortableSwiftUI.Color(red: 0, green: 0, blue: 0),
      letterSpacing: letterSpacing)
    return try TextLayout(text, style: style, width: width, fonts: fonts)
  }

  @Test func positiveLetterSpacingWidensAndNegativeNarrows() throws {
    let tight = try makeLayout("PortableSwiftUI", letterSpacing: -0.5)
    let normal = try makeLayout("PortableSwiftUI", letterSpacing: 0)
    let wide = try makeLayout("PortableSwiftUI", letterSpacing: 4.0)
    #expect(tight.width < normal.width)
    #expect(wide.width > normal.width + 20)
  }
}
