import PortableSwiftUI
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

/// Hides and shows the cursor of a transparent window and an opaque one, and reports what their swapchains blend by and
/// which of Impeller's threads outlive the loop. Headless `weston` has no pointer, so nothing here sees a cursor.
@MainActor
func driveCursorAndAlpha() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let size = PortableSwiftUI.Size(width: 320, height: 200)
  let transparent = try application.makeWindow(title: "probe", size: size, isTransparent: true)
  let opaque = try application.makeWindow(title: "probe", size: size)
  try run(application) {
    try await waitForFirstFrame(transparent)
    try await waitForFirstFrame(opaque)
    for (name, window) in [("transparent", transparent), ("opaque", opaque)] {
      print("\(name)-is-transparent=\(window.isTransparent)")
      print("\(name)-frames=\(window.frameCount)")
      print("\(name)-composite-alpha=\(window.swapchainCompositeAlpha.map { "\($0)" } ?? "none")")
    }
    print("graphics-threads=\(try threadNames().count(where: isImpellers))")
    print("hidden-at-first=\(transparent.isCursorHidden)")
    transparent.setCursor(.crosshair)
    transparent.setCursorHidden(true)
    transparent.setCursorHidden(true)
    transparent.setCursor(.columnResize)
    print("hidden=\(transparent.isCursorHidden)")
    print("shape-while-hidden=\(transparent.currentCursorShape)")
    print("other-window-hidden=\(opaque.isCursorHidden)")
    transparent.setCursorHidden(false)
    print("hidden-after-showing=\(transparent.isCursorHidden)")
    print("shape-after-showing=\(transparent.currentCursorShape)")
    application.close(transparent)
    application.close(opaque)
  }
  print("graphics-threads-left=\(try threadNames().filter(isImpellers))")
}
