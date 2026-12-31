import Foundation
import SwiftOneUI
import SwiftOneUIComponents
import SwiftOneUIImpeller
import SwiftOneUIPlatform

@MainActor
private func loadGalleryFonts() throws -> (registry: FontRegistry, families: [String]) {
  let registry = try FontRegistry(missingGlyphs: .drawnAsBoxes)
  #if os(Windows)
    try registry.registerSystemFamily("Segoe UI", weights: [.regular, .bold])
    try registry.registerSystemFamily("Segoe UI Emoji", weights: [.regular])
    return (registry, ["Segoe UI", "Segoe UI Emoji"])
  #else
    try registry.registerSystemFamily("Noto Sans CJK TC", weights: [.regular, .bold])
    try registry.registerSystemFamily("Noto Color Emoji", weights: [.regular])
    return (registry, ["Noto Sans CJK TC", "Noto Color Emoji"])
  #endif
}

do {
  let (fonts, families) = try loadGalleryFonts()
  let application = try Application(fonts: fonts)
  let _ = try application.makeWindow(
    title: "SwiftOneUI Gallery",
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
              print("SwiftOneUIGallery: selected \(paths)")
            case .cancelled:
              print("SwiftOneUIGallery: file dialog cancelled")
            }
          } catch {
            print("SwiftOneUIGallery: file dialog error: \(error)")
          }
        }
      }))
  try application.run()
} catch {
  FileHandle.standardError.write(Data("SwiftOneUIGallery: \(error)\n".utf8))
  exit(1)
}
