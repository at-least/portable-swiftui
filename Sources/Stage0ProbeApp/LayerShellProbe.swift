import Foundation
import PortableSwiftUI
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

/// Draws a top panel as a layer surface through several frames and a change of scale and has it closed as by the
/// compositor, then ends the loop with a second one still open. Where the compositor has no layer surfaces it prints the
/// refusal alone.
@MainActor
func driveLayerShell() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  var leftOpen: LayerSurface?
  try run(application) {
    print("supports-layer-shell=\(application.supportsLayerShell)")
    let configuration = LayerShellConfiguration(
      layer: .top, anchor: [.top, .left, .right], size: Size(width: 0, height: 28),
      exclusiveZone: 28, margins: LayerShellMargins(top: 1, right: 2, bottom: 3, left: 4),
      namespace: "panel-probe", isTransparent: true)
    guard application.supportsLayerShell else {
      do {
        _ = try application.makeLayerSurface(configuration)
      } catch let error as PlatformError {
        print("refusal=\(error)")
        return
      }
      throw ProbeError(description: "a compositor without layer surfaces made one")
    }
    let panel = try await drawn(application, configuration)
    print("state=\(panel.state)")
    print("width=\(panel.geometry?.size.width ?? 0)")
    print("height=\(panel.geometry?.size.height ?? 0)")
    print("frames=\(panel.frameCount)")
    print("graphics-threads=\(try threadNames().count(where: isImpellers))")
    await draw(panel, upTo: 3)
    print("frames-paced=\(panel.frameCount)")
    #if os(Linux)
      // The events are handed over here, as no request makes `labwc` send them for a surface already shown.
      panel.onFractionalScale(numerator: 180)
      await draw(panel, upTo: panel.frameCount + 1)
      print("frames-at-180=\(panel.frameCount)")
      var closedCalls = 0
      panel.onClosed = { closedCalls += 1 }
      panel.onClosedEvent()
      print("state-after-closed-event=\(panel.state)")
      print("on-closed-calls=\(closedCalls)")
    #endif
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
  await draw(surface, upTo: 1)
  return surface
}

/// Asks `surface` for one frame after another until it has presented `count`. A surface that is never configured, or
/// whose frame callback is never taken, waits here until the test's bound.
@MainActor
private func draw(_ surface: LayerSurface, upTo count: Int) async {
  let (draws, drawing) = AsyncStream.makeStream(of: Void.self)
  let ops: [DrawOp] = [.fill(Color(red: 0, green: 0, blue: 0, opacity: 0.5))]
  surface.onDraw = {
    drawing.yield()
    return ops
  }
  // The task that waits runs on a later turn of the loop, by which the frame of these ops is presented.
  for await _ in draws {
    if surface.frameCount >= count { break }
    surface.setNeedsDisplay()
  }
}
