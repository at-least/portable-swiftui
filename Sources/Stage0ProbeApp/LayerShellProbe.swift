import PortableSwiftUI
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

/// Draws a top panel as a layer surface and closes it, then ends the loop with a second one still open.
@MainActor
func driveLayerShell() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  var leftOpen: LayerSurface?
  try run(application) {
    print("supports-layer-shell=\(application.supportsLayerShell)")
    let configuration = LayerShellConfiguration(
      layer: .top, anchor: [.top, .left, .right], size: Size(width: 0, height: 28),
      exclusiveZone: 28, namespace: "panel-probe", isTransparent: true)
    let panel = try await drawn(application, configuration)
    print("state=\(panel.state)")
    print("width=\(panel.geometry?.size.width ?? 0)")
    print("height=\(panel.geometry?.size.height ?? 0)")
    print("frames=\(panel.frameCount)")
    print("graphics-threads=\(try threadNames().count(where: isImpellers))")
    panel.close()
    panel.close()
    print("state-after-close=\(panel.state)")
    leftOpen = try await drawn(application, configuration)
  }
  print("graphics-threads-left=\(try threadNames().filter(isImpellers))")
  print("state-after-run=\(leftOpen.map { "\($0.state)" } ?? "none")")
}

@MainActor
private func drawn(_ application: Application, _ configuration: LayerShellConfiguration)
  async throws -> LayerSurface
{
  let surface = try application.makeLayerSurface(configuration)
  surface.onDraw = { [.fill(Color(red: 0, green: 0, blue: 0, opacity: 0.5))] }
  // Bounded: a surface that is never configured fails here and not at the test's bound.
  for _ in 0..<200 where surface.frameCount == 0 {
    try await Task.sleep(for: .milliseconds(10))
  }
  return surface
}
