import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIGallery
import PortableSwiftUIImpeller
import TestSupport
import Testing

/// Tier 3 verification of `PortableSwiftUIGallery` (Light/Dark golden PNGs) and Stage 3 Wayland text fields/IME probe.
@MainActor
@Suite(.serialized)
struct Stage3GalleryAndFieldsTests {
  /// The gallery as its program draws it on a 2x display: the bundled Inter first, the repo's Noto subsets for what
  /// it lacks, in 1280x1040 pixels for 640x520 points.
  private func renderAndVerify(colorScheme: ColorScheme, snapshotName: String) throws {
    let fonts = try TestFonts.registryWithInter()
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.interFamilies
    let surface = graph.addSurface(
      GalleryRootView(initialColorScheme: colorScheme),
      environment: environment)

    let size = Size(width: 640, height: 520)
    let ops = graph.render(surface: surface, in: size)
    try measurer.takeError()

    let renderer = try OffscreenRenderer(fonts: fonts)
    let image = try renderer.image(of: ops, size: size, scale: 2)
    try #require(image.width == 1280)
    try #require(image.height == 1040)
    try SnapshotBaselines.verifyPlatform(image, named: snapshotName)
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
