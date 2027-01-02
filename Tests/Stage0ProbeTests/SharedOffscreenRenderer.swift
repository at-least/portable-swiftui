import PortableSwiftUIImpeller
import TestSupport

/// One `OffscreenRenderer`, and so one `lavapipe` device, for each standard font registry of the process, made when a
/// test first asks for it: a renderer made and dropped by every case churns devices and threads until a thread fails to
/// join. The main actor owns them, so tests draw with them one at a time. A test registers no font in a shared
/// registry: one that needs other fonts makes a registry of its own.
@MainActor
enum SharedOffscreenRenderer {
  enum Configuration {
    /// `TestFonts.registry()`.
    case noto
    /// `TestFonts.registry(missingGlyphs: .drawnAsBoxes)`.
    case notoDrawnAsBoxes
    /// `TestFonts.registryWithInter()`.
    case inter
  }

  private static var made: [Configuration: (fonts: FontRegistry, renderer: OffscreenRenderer)] = [:]

  static func fonts(_ configuration: Configuration) throws -> FontRegistry {
    try shared(configuration).fonts
  }

  static func renderer(_ configuration: Configuration) throws -> OffscreenRenderer {
    try shared(configuration).renderer
  }

  /// The shared renderer where `fonts` is a shared registry, else a new one that the caller alone holds.
  static func renderer(for fonts: FontRegistry) throws -> OffscreenRenderer {
    try made.values.first { $0.fonts === fonts }?.renderer ?? OffscreenRenderer(fonts: fonts)
  }

  private static func shared(_ configuration: Configuration) throws -> (
    fonts: FontRegistry, renderer: OffscreenRenderer
  ) {
    if let shared = made[configuration] { return shared }
    let fonts =
      switch configuration {
      case .noto: try TestFonts.registry()
      case .notoDrawnAsBoxes: try TestFonts.registry(missingGlyphs: .drawnAsBoxes)
      case .inter: try TestFonts.registryWithInter()
      }
    let shared = (fonts: fonts, renderer: try OffscreenRenderer(fonts: fonts))
    made[configuration] = shared
    return shared
  }
}
