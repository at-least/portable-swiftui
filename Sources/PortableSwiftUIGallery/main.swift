import Foundation
import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

do {
  let (fonts, families) = try FontRegistry.withSystemFallbacks()
  let application = try Application(fonts: fonts)
  // `--showcase` among the arguments opens the expanded showcase; none, or any other, the gallery.
  if CommandLine.arguments.dropFirst().contains("--showcase") {
    try application.makeWindow(
      title: "PortableSwiftUI Showcase",
      size: Size(width: 840, height: 640),
      fontFamilies: families,
      rootView: GalleryShowcaseRootView.windowRootView(
        environment: ProcessInfo.processInfo.environment))
  } else {
    try application.makeWindow(
      title: "PortableSwiftUI Gallery",
      size: Size(width: 640, height: 512),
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
  }
  try application.run()
} catch {
  FileHandle.standardError.write(Data("PortableSwiftUIGallery: \(error)\n".utf8))
  exit(1)
}
