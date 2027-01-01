import Foundation
import PortableSwiftUI
import PortableSwiftUIPlatform

let arguments = CommandLine.arguments.dropFirst()
do {
  if arguments.isEmpty {
    let (fonts, families) = try systemFonts()
    let application = try Application(fonts: fonts)
    let window = try application.makeWindow(
      title: "portable-swiftui Stage 1W", size: PortableSwiftUI.Size(width: 440, height: 248))
    window.titleFontFamilies = families
    let screen = ProbeScreen(
      application: application, window: window, fonts: fonts, families: families)
    try screen.open()
    try application.run()
  } else if arguments.count == 1, let probe = arguments.first.flatMap(Probe.init(rawValue:)) {
    try probe.run()
  } else {
    let known = Probe.allCases.map(\.rawValue).joined(separator: " | ")
    print(
      "Stage0ProbeApp: unknown arguments \(Array(arguments)); give none for the window, or one of: \(known)"
    )
    exit(2)
  }
} catch {
  FileHandle.standardError.write(Data("Stage0ProbeApp: \(error)\n".utf8))
  exit(1)
}
