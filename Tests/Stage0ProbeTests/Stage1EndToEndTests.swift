import Foundation
import SwiftOneUI
import SwiftOneUIImpeller
import TestSupport
import Testing

private let snapshotsDirectory = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .appending(path: "Snapshots", directoryHint: .isDirectory)

@MainActor
private struct Stage1DeclarativeCard: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        Text("SwiftOneUI")
          .font(.system(size: 16, weight: .regular))
          .foregroundStyle(Color(red: 0.1, green: 0.1, blue: 0.12))
        Spacer()
        RoundedRectangle(cornerRadius: 5)
          .fill(Color.blue)
          .frame(width: 44, height: 18)
      }
      Text("Stage 1 end-to-end ViewGraph")
        .font(.body)
        .foregroundStyle(Color(red: 0.3, green: 0.3, blue: 0.35))
      Spacer()
      HStack(alignment: .center, spacing: 6) {
        Circle().fill(Color.red).frame(width: 12, height: 12)
        Circle().fill(Color.green).frame(width: 12, height: 12)
        Spacer()
        Text("OK")
          .font(.system(size: 12, weight: .regular))
          .foregroundStyle(Color.white)
          .padding(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
          .background {
            RoundedRectangle(cornerRadius: 6).fill(Color.blue)
          }
      }
    }
    .padding(16)
    .frame(width: 280, height: 140)
    .background {
      RoundedRectangle(cornerRadius: 12)
        .fill(Color(red: 0.98, green: 0.98, blue: 0.99))
    }
    .overlay {
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color(red: 0, green: 0, blue: 0, opacity: 0.12), lineWidth: 1)
    }
    .shadow(color: Color(red: 0, green: 0, blue: 0, opacity: 0.18), radius: 8, x: 0, y: 4)
    .padding(20)
    .background(Color(red: 0.92, green: 0.93, blue: 0.95))
  }
}

/// Tier 3 end-to-end verification of `ViewGraph` -> `Layout` -> `DrawOp` -> `Impeller` -> Wayland window.
@MainActor
@Suite(.serialized)
struct Stage1EndToEndTests {
  @Test func `declarative card renders bit exact golden PNG via ImpellerTextMeasurer`() throws {
    let fonts = try TestFonts.registry()
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.families
    let surface = graph.addSurface(Stage1DeclarativeCard(), environment: environment)

    let size = Size(width: 320, height: 180)
    let ops = graph.render(surface: surface, in: size)
    try measurer.takeError()

    let renderer = try OffscreenRenderer(fonts: fonts)
    let image = try renderer.image(of: ops, size: size)
    #expect(image.width == 320)
    #expect(image.height == 180)
    // Text rasterization differs between Linux and Windows backends; keep Linux baselines Linux-only.
    guard Machine.isLinux else { return }
    let status = try PixelSnapshot.verify(
      image, named: "stage1-declarative-card", in: snapshotsDirectory, tolerance: .tight)
    switch status {
    case .matched(let maxDelta, let differing, let total):
      print(
        "Snapshot 'stage1-declarative-card': matched (maxDelta=\(maxDelta), differing=\(differing)/\(total))"
      )
    case .updated(let path):
      print("Snapshot 'stage1-declarative-card': updated baseline at \(path)")
    }
  }

  @Test(
    .enabled(
      if: Machine.isLinux,
      "the native Wayland Stage 1 probe runs on Linux under headless weston"))
  func `stage1 viewgraph probe runs end to end under headless weston`() async throws {
    let report = try await ProbeApp.run("stage1-viewgraph", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.number("initial_frames") >= 1)
    #expect(try report.text("observable_updated") == "true")
    #expect(try report.text("resized_size") == "520x340")
    #expect(try report.text("appears_active_after_blur") == "false")
    #expect(try report.text("taps_after_click") == "1")
    #expect(try report.text("graphics_threads_left") == "[]")
  }
}
