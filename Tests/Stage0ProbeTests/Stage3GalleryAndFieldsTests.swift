import Foundation
import SwiftOneUI
import SwiftOneUIComponents
import SwiftOneUIGallery
import SwiftOneUIImpeller
import TestSupport
import Testing

private let snapshotsDirectory = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .appending(path: "Snapshots", directoryHint: .isDirectory)

/// Tier 3 verification of `SwiftOneUIGallery` (Light/Dark golden PNGs) and Stage 3 Wayland text fields/IME probe.
@MainActor
@Suite(.serialized)
struct Stage3GalleryAndFieldsTests {
  private func renderAndVerify(colorScheme: ColorScheme, snapshotName: String) throws {
    let fonts = try TestFonts.registry()
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.families
    let surface = graph.addSurface(
      GalleryRootView(initialColorScheme: colorScheme),
      environment: environment)

    let size = Size(width: 640, height: 520)
    let ops = graph.render(surface: surface, in: size)
    try measurer.takeError()

    let renderer = try OffscreenRenderer(fonts: fonts)
    let image = try renderer.image(of: ops, size: size)
    try #require(image.width == 640)
    try #require(image.height == 520)
    // Text rasterization differs between Linux and Windows backends; keep Linux baselines Linux-only.
    guard Machine.isLinux else { return }
    let status = try PixelSnapshot.verify(
      image, named: snapshotName, in: snapshotsDirectory, tolerance: .tight)
    switch status {
    case .matched(let maxDelta, let differing, let total):
      print(
        "Snapshot '\(snapshotName)': matched (maxDelta=\(maxDelta), differing=\(differing)/\(total))"
      )
    case .updated(let path):
      print("Snapshot '\(snapshotName)': updated baseline at \(path)")
    }
  }

  @Test func `gallery renders bit exact golden PNG in light mode`() throws {
    try renderAndVerify(colorScheme: .light, snapshotName: "stage3-gallery-light")
  }

  @Test func `gallery renders bit exact golden PNG in dark mode`() throws {
    try renderAndVerify(colorScheme: .dark, snapshotName: "stage3-gallery-dark")
  }

  @Test(
    .enabled(
      if: Machine.isLinux,
      "the native Wayland Stage 3 text fields probe runs on Linux under headless weston"))
  func `stage3 text fields and IME probe runs end to end under headless weston`() async throws {
    let report = try await ProbeApp.run("stage3-fields", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.text("note_after_ime") == "Swift你好")
    #expect(try report.text("clipboard_roundtrip") == "true")
    #expect(try report.text("undo_worked") == "true")
    #expect(try report.text("secure_redacted") == "true")
    #expect(try report.text("secure_copy_refused") == "true")
    #expect(try report.text("search_cleared") == "true")
    #expect(try report.text("ime_stopped_on_blur") == "true")
    #expect(try report.text("graphics_threads_left") == "[]")
  }
}
