import Foundation
import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

@MainActor
private func loadGalleryFonts() throws -> (registry: FontRegistry, families: [String]) {
  let registry = try FontRegistry(missingGlyphs: .drawnAsBoxes)
  // The bundled Inter draws Latin text first; the machine's fonts answer for what it lacks.
  try registry.registerBundledInter()
  #if os(Windows)
    try registry.registerSystemFamily("Segoe UI", weights: [.regular, .bold])
    try registry.registerSystemFamily("Segoe UI Emoji", weights: [.regular])
    return (registry, [FontRegistry.interFamily, "Segoe UI", "Segoe UI Emoji"])
  #else
    try registry.registerSystemFamily("Noto Sans CJK TC", weights: [.regular, .bold])
    try registry.registerSystemFamily("Noto Color Emoji", weights: [.regular])
    return (registry, [FontRegistry.interFamily, "Noto Sans CJK TC", "Noto Color Emoji"])
  #endif
}

do {
  let (fonts, families) = try loadGalleryFonts()
  let application = try Application(fonts: fonts)
  try application.makeWindow(
    title: "PortableSwiftUI Gallery",
    size: Size(width: 640, height: 520),
    fontFamilies: families,
    rootView: GalleryRootView(
      initialColorScheme: .light,
      onChooseFile: {
        Task { @MainActor in
          do {
            let result = try await FileDialog.open(
              OpenPanelOptions(title: "Choose a file"))
            switch result {
            case .selected(let paths):
              print("PortableSwiftUIGallery: selected \(paths)")
            case .cancelled:
              print("PortableSwiftUIGallery: file dialog cancelled")
            }
          } catch {
            print("PortableSwiftUIGallery: file dialog error: \(error)")
          }
        }
      }))
  try application.run()
} catch {
  FileHandle.standardError.write(Data("PortableSwiftUIGallery: \(error)\n".utf8))
  exit(1)
}
