import Foundation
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
  print("graphics-threads-left=\(try runningImpellerThreads())")
  print("state-after-run=\(leftOpen.map { "\($0.state)" } ?? "none")")
}

@MainActor
private func drawn(_ application: Application, _ configuration: LayerShellConfiguration)
  async throws -> LayerSurface
{
  let surface = try application.makeLayerSurface(configuration)
  let (draws, drawing) = AsyncStream.makeStream(of: Void.self)
  let ops: [DrawOp] = [.fill(Color(red: 0, green: 0, blue: 0, opacity: 0.5))]
  // The task that waits runs on a later turn of the loop, by which the frame of these ops is presented. A surface that
  // is never configured fails at the test's bound.
  surface.onDraw = {
    drawing.yield()
    return ops
  }
  for await _ in draws where surface.frameCount > 0 {
    break
  }
  return surface
}

/// Impeller's threads that still run. `pthread_join` returns before the kernel has taken the thread off
/// `/proc/self/task`, so right after the context is released a joined thread may still be listed there, with
/// `PF_EXITING` set since before the join could return. `threadNames()` lists it; this leaves it out.
func runningImpellerThreads() throws -> [String] {
  #if os(Linux)
    let exiting: UInt = 0x4  // PF_EXITING, in the flags of /proc/<pid>/task/<tid>/stat.
    return try FileManager.default.contentsOfDirectory(atPath: "/proc/self/task").sorted()
      .compactMap { thread in
        let path = "/proc/self/task/\(thread)/stat"
        let stat: String
        do {
          stat = try String(contentsOfFile: path, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
          return nil
        } catch let error as POSIXError where error.code == .ENOENT || error.code == .ESRCH {
          return nil
        }
        // "<tid> (<name>) <state> <ppid> <pgrp> <session> <tty> <tpgid> <flags> ...", where the name may hold spaces.
        guard let open = stat.firstIndex(of: "("), let close = stat.lastIndex(of: ")") else {
          throw ProbeError(description: "\(path) names no thread: \(stat)")
        }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        guard fields.count > 6, let flags = UInt(fields[6]) else {
          throw ProbeError(description: "\(path) has no flags: \(stat)")
        }
        let name = String(stat[stat.index(after: open)..<close])
        return isImpellers(name) && flags & exiting == 0 ? name : nil
      }
  #else
    return try threadNames().filter(isImpellers)
  #endif
}
