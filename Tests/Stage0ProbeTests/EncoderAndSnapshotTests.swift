import Foundation
import Impeller
import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

/// Tier 3 lavapipe rendering, golden PNG snapshot harness, and P2 Sequoia composite frame-time budget tests.
@MainActor
@Suite(.serialized)
struct EncoderAndSnapshotTests {
  @Test
  func `squircle fills and strokes cleanly and differs from circular rounded rect at shoulder`()
    throws
  {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 120, height: 120)
    let rect = PortableSwiftUI.Rect(x: 12, y: 12, width: 96, height: 96)
    let fill = PortableSwiftUI.Color(red: 0.12, green: 0.48, blue: 0.96)
    let stroke = PortableSwiftUI.Color(red: 0.05, green: 0.22, blue: 0.65)

    let squircleImage = try renderer.image(
      of: [
        .fill(PortableSwiftUI.Color(red: 1, green: 1, blue: 1)),
        .fillSquircle(rect, cornerRadius: 24, fill),
        .strokeSquircle(rect, cornerRadius: 24, lineWidth: 2, stroke),
      ], size: size, scale: 1)
    let squircleOnly = try renderer.image(
      of: [.fillSquircle(rect, cornerRadius: 24, fill)], size: size, scale: 1)
    let circularOnly = try renderer.image(
      of: [.fillRoundedRect(rect, cornerRadius: 24, fill)], size: size, scale: 1)

    // Exterior corner of bounding box is empty; center is filled.
    #expect(squircleOnly[12, 12] == Pixel(0, 0, 0, 0))
    #expect(squircleOnly[107, 107] == Pixel(0, 0, 0, 0))
    #expect(squircleOnly[60, 60].blue > 230)

    // Continuous squircle extends its curvature shoulder further along all four corners than a circular arc.
    var shoulderDiffPixels = 0
    for y in 0..<120 {
      for x in 0..<120 where squircleOnly[x, y] != circularOnly[x, y] {
        shoulderDiffPixels += 1
      }
    }
    #expect(shoulderDiffPixels >= 20)

    try SnapshotBaselines.verifyShared(squircleImage, named: "squircle-card")
  }

  @Test func `linear gradient blends smoothly across squircle`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 160, height: 96)
    let rect = PortableSwiftUI.Rect(x: 12, y: 12, width: 136, height: 72)

    let image = try renderer.image(
      of: [
        .fill(PortableSwiftUI.Color(red: 0.96, green: 0.96, blue: 0.98)),
        .fillLinearGradient(
          rect, cornerRadius: 18, continuous: true,
          start: PortableSwiftUI.Point(x: 12, y: 48),
          end: PortableSwiftUI.Point(x: 148, y: 48),
          stops: [
            PortableSwiftUI.GradientStop(
              color: PortableSwiftUI.Color(red: 0.95, green: 0.15, blue: 0.2), location: 0),
            PortableSwiftUI.GradientStop(
              color: PortableSwiftUI.Color(red: 0.15, green: 0.4, blue: 0.95), location: 1),
          ]),
      ], size: size, scale: 1)

    let left = image[24, 48]
    let mid = image[80, 48]
    let right = image[136, 48]
    #expect(left.red > 190)
    #expect(left.blue < 90)
    #expect(mid.red > 90)
    #expect(mid.blue > 90)
    #expect(right.blue > 190)
    #expect(right.red < 90)

    try SnapshotBaselines.verifyShared(image, named: "linear-gradient")
  }

  @Test func `multi-layer Sequoia blur shadow creates smooth falloff outside card`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 200, height: 150)
    let card = PortableSwiftUI.Rect(x: 40, y: 24, width: 120, height: 80)

    let image = try renderer.image(
      of: [
        .fill(PortableSwiftUI.Color(red: 0.97, green: 0.97, blue: 0.98)),
        // Wide ambient Sequoia shadow.
        .blurShadow(
          card, cornerRadius: 16, continuous: true,
          offset: PortableSwiftUI.Point(x: 0, y: 12), blurSigma: 14, spread: 0,
          PortableSwiftUI.Color(red: 0, green: 0, blue: 0, opacity: 0.22)),
        // Tight contact shadow.
        .blurShadow(
          card, cornerRadius: 16, continuous: true,
          offset: PortableSwiftUI.Point(x: 0, y: 2), blurSigma: 3, spread: 0,
          PortableSwiftUI.Color(red: 0, green: 0, blue: 0, opacity: 0.16)),
        .fillSquircle(card, cornerRadius: 16, PortableSwiftUI.Color(red: 1, green: 1, blue: 1)),
        .strokeSquircle(
          card, cornerRadius: 16, lineWidth: 1,
          PortableSwiftUI.Color(red: 0, green: 0, blue: 0, opacity: 0.08)),
      ], size: size, scale: 1)

    // White card interior, darkened soft shadow just beneath bottom edge, lighter farther down.
    #expect(image[100, 64].red >= 250)
    let nearBottom = Int(image[100, 108].red)
    let midShadow = Int(image[100, 122].red)
    let farEdge = Int(image[100, 146].red)
    #expect(nearBottom < 230)
    #expect(midShadow > nearBottom)
    #expect(farEdge >= midShadow)

    try SnapshotBaselines.verifyPlatform(image, named: "sequoia-blur-shadow")
  }

  @Test func `in-window backdrop blur mixes underlying colors across boundary`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 160, height: 120)
    let panel = PortableSwiftUI.Rect(x: 24, y: 20, width: 112, height: 80)

    let image = try renderer.image(
      of: [
        .fillRect(
          PortableSwiftUI.Rect(x: 0, y: 0, width: 80, height: 120),
          PortableSwiftUI.Color(red: 0.92, green: 0.16, blue: 0.18)),
        .fillRect(
          PortableSwiftUI.Rect(x: 80, y: 0, width: 80, height: 120),
          PortableSwiftUI.Color(red: 0.14, green: 0.36, blue: 0.94)),
        .backdropBlur(
          panel, cornerRadius: 16, sigma: 10,
          tint: PortableSwiftUI.Color(red: 1, green: 1, blue: 1, opacity: 0.3)),
        .strokeSquircle(
          panel, cornerRadius: 16, lineWidth: 1,
          PortableSwiftUI.Color(red: 1, green: 1, blue: 1, opacity: 0.55)),
      ], size: size, scale: 1)

    // Outside the backdrop panel the red/blue seam stays crisp.
    let outsideLeft = image[76, 6]
    let outsideRight = image[84, 6]
    #expect(outsideLeft.red > 210)
    #expect(outsideLeft.blue < 60)
    #expect(outsideRight.blue > 210)
    #expect(outsideRight.red < 55)

    // Inside the blurred panel near the seam, both red and blue channels mix together.
    let blurredLeftOfSeam = image[77, 60]
    let blurredRightOfSeam = image[83, 60]
    #expect(blurredLeftOfSeam.blue > outsideLeft.blue + 40)
    #expect(blurredRightOfSeam.red > outsideRight.red + 40)

    try SnapshotBaselines.verifyPlatform(image, named: "backdrop-blur")
  }

  @Test func `saveLayer applies group opacity without interior bleed-through`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 120, height: 96)
    let layerBounds = PortableSwiftUI.Rect(x: 0, y: 0, width: 120, height: 96)

    let image = try renderer.image(
      of: [
        .fill(PortableSwiftUI.Color(red: 1, green: 1, blue: 1)),
        .saveLayer(bounds: layerBounds, opacity: 0.5),
        .fillRect(
          PortableSwiftUI.Rect(x: 16, y: 16, width: 64, height: 64),
          PortableSwiftUI.Color(red: 1, green: 0, blue: 0)),
        .fillRect(
          PortableSwiftUI.Rect(x: 40, y: 16, width: 64, height: 64),
          PortableSwiftUI.Color(red: 0, green: 1, blue: 0)),
        .restore,
      ], size: size, scale: 1)

    // Pure red at 50% over white -> (255, 128, 128).
    let leftOnly = image[24, 48]
    #expect(leftOnly.red == 255)
    #expect(abs(Int(leftOnly.green) - 128) <= 3)
    #expect(abs(Int(leftOnly.blue) - 128) <= 3)

    // Overlap region: opaque green replaced red inside the layer before 50% composite over white -> (128, 255, 128).
    let overlap = image[60, 48]
    #expect(abs(Int(overlap.red) - 128) <= 3)
    #expect(overlap.green == 255)
    #expect(abs(Int(overlap.blue) - 128) <= 3)

    try SnapshotBaselines.verifyShared(image, named: "opacity-layer")
  }

  @Test func `transforms and continuous rounded clip apply in order`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 96, height: 96)

    let image = try renderer.image(
      of: [
        .fill(PortableSwiftUI.Color(red: 0, green: 0, blue: 0, opacity: 0)),
        .save,
        .clipRoundedRect(
          PortableSwiftUI.Rect(x: 16, y: 16, width: 64, height: 64), cornerRadius: 16,
          continuous: true),
        .translate(x: 48, y: 48),
        .rotate(degrees: 45),
        .scale(x: 1.5, y: 1.5),
        .fillRect(
          PortableSwiftUI.Rect(x: -40, y: -40, width: 80, height: 80),
          PortableSwiftUI.Color(red: 0.2, green: 0.7, blue: 0.3)),
        .restore,
      ], size: size, scale: 1)

    // Clipped corner stays transparent; center is filled green.
    #expect(image[16, 16] == Pixel(0, 0, 0, 0))
    #expect(image[79, 79] == Pixel(0, 0, 0, 0))
    #expect(image[48, 48].green > 170)
    #expect(image[48, 48].alpha == 255)
  }

  @Test func `texture draw uploads RGBA8888 ImageBuffer with non-null release callback`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let size = PortableSwiftUI.Size(width: 96, height: 96)

    // 2x2 RGBA8888 quadrants: red, green, blue, yellow.
    let buffer = try ImageBuffer(
      width: 2, height: 2,
      rgbaBytes: [
        255, 0, 0, 255, 0, 255, 0, 255,
        0, 0, 255, 255, 255, 255, 0, 255,
      ])

    let image = try renderer.image(
      of: [
        .fill(PortableSwiftUI.Color(red: 0.94, green: 0.94, blue: 0.96)),
        .save,
        .clipRoundedRect(
          PortableSwiftUI.Rect(x: 16, y: 16, width: 64, height: 64), cornerRadius: 12,
          continuous: true),
        .image(buffer, in: PortableSwiftUI.Rect(x: 16, y: 16, width: 64, height: 64)),
        .restore,
      ], size: size, scale: 1)

    // Sample near each quadrant corner well away from the linear-filtered center seam.
    let topLeft = image[24, 24]
    let topRight = image[72, 24]
    let bottomLeft = image[24, 72]
    let bottomRight = image[72, 72]
    #expect(topLeft.red > 220)
    #expect(topLeft.green < 30)
    #expect(topLeft.blue < 30)
    #expect(topRight.green > 220)
    #expect(topRight.red < 30)
    #expect(topRight.blue < 30)
    #expect(bottomLeft.blue > 220)
    #expect(bottomLeft.red < 30)
    #expect(bottomLeft.green < 30)
    #expect(bottomRight.red > 220)
    #expect(bottomRight.green > 220)
    #expect(bottomRight.blue < 30)

    // SceneEncoder without an Impeller Context fails loudly when asked to encode an image.
    let noContextEncoder = SceneEncoder(fonts: try TestFonts.registry())
    #expect(throws: SceneEncoderError.missingContextForImage) {
      _ = try noContextEncoder.displayList(
        for: [.image(buffer, in: PortableSwiftUI.Rect(x: 0, y: 0, width: 16, height: 16))], scale: 1
      )
    }

    try SnapshotBaselines.verifyShared(image, named: "texture-draw")
  }

  @Test func `composite macOS Sequoia card matches Tier 3 golden baseline`() throws {
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let (frame, size) = sequoiaCompositeCardScene()
    let image = try renderer.image(of: frame, size: size, scale: 2)
    #expect(image.width == 640)
    #expect(image.height == 440)
    try SnapshotBaselines.verifyPlatform(image, named: "sequoia-composite-card")
  }

  /// Each system keeps its own copy of the same eight baselines: the six with text in them, which the system's
  /// own font engine rasterizes, and the two with a Gaussian blur in them, which the system's Mesa `lavapipe`
  /// filters differently on Debian 13 and on the Windows VM. One that a system lacks fails there alone, on
  /// that system's run only, so both sets are held to the same names here, on both systems.
  @Test func `per-system baselines cover the same set of eight on Linux and Windows`() throws {
    #expect(Machine.platformName == (Machine.isLinux ? "linux" : "windows"))
    #expect(SnapshotBaselines.platformDirectory.lastPathComponent == Machine.platformName)
    #expect(
      SnapshotBaselines.platformDirectory.deletingLastPathComponent()
        == SnapshotBaselines.sharedDirectory)

    let platformBaselineNames = [
      "backdrop-blur",
      "sequoia-blur-shadow",
      "sequoia-composite-card",
      "stage1-declarative-card",
      "stage2-sequoia-dark",
      "stage2-sequoia-light",
      "stage3-gallery-dark",
      "stage3-gallery-light",
    ]
    let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    for system in ["linux", "windows"] {
      let directory = SnapshotBaselines.sharedDirectory.appending(
        path: system, directoryHint: .isDirectory)
      let present = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil
      )
      .filter { $0.pathExtension == "png" }
      .map { $0.deletingPathExtension().lastPathComponent }
      .sorted()
      #expect(
        present == platformBaselineNames,
        "Snapshots/\(system)/ holds the eight per-system baselines, six text and two MSAA Gaussian-blur, and only them"
      )
      for name in present {
        let url = directory.appending(path: "\(name).png")
        let bytes = try Data(contentsOf: url)
        #expect(!bytes.isEmpty, "\(url.path) is not empty")
        #expect(
          Array(bytes.prefix(pngSignature.count)) == pngSignature,
          "\(url.path) begins with the PNG signature")
      }
    }
  }

  @Test
  func `PixelSnapshot writes actual expected and diff PNGs on failure and supports refresh mode`()
    throws
  {
    let tempRoot = FileManager.default.temporaryDirectory.appending(
      path: "portable-swiftui-harness-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    defer { #expect(throws: Never.self) { try FileManager.default.removeItem(at: tempRoot) } }

    let redImage = PixelImage(
      width: 4, height: 4,
      bytes: Array(repeating: [UInt8(255), 0, 0, 255], count: 16).flatMap { $0 })
    let blueImage = PixelImage(
      width: 4, height: 4,
      bytes: Array(repeating: [UInt8(0), 0, 255, 255], count: 16).flatMap { $0 })

    // Missing baseline writes actual.png into a unique temp directory.
    do {
      _ = try PixelSnapshot.verify(redImage, named: "patch", in: tempRoot, environment: [:])
      Issue.record("expected missingBaseline error")
    } catch let error as PixelSnapshotError {
      guard case .missingBaseline(let name, _, let actualPath) = error else {
        Issue.record("unexpected error \(error)")
        return
      }
      #expect(name == "patch")
      #expect(FileManager.default.fileExists(atPath: actualPath))
      let artifactDir = URL(fileURLWithPath: actualPath).deletingLastPathComponent()
      try FileManager.default.removeItem(at: artifactDir)
    }

    // Update mode records baseline PNG.
    let updated = try PixelSnapshot.verify(
      redImage, named: "patch", in: tempRoot,
      environment: [PixelSnapshot.updateEnvironmentKey: "1"])
    guard case .updated(let baselinePath) = updated else {
      Issue.record("expected updated status")
      return
    }
    #expect(FileManager.default.fileExists(atPath: baselinePath))

    // Exact match passes with zero channel delta.
    let matched = try PixelSnapshot.verify(
      redImage, named: "patch", in: tempRoot, tolerance: .exact, environment: [:])
    #expect(matched == .matched(maxChannelDelta: 0, differingPixels: 0, totalPixels: 16))

    // Mismatch writes actual.png, expected.png, and diff.png into a unique temp directory.
    do {
      _ = try PixelSnapshot.verify(
        blueImage, named: "patch", in: tempRoot, tolerance: .tight, environment: [:])
      Issue.record("expected pixelMismatch error")
    } catch let error as PixelSnapshotError {
      guard
        case .pixelMismatch(
          let name, let maxDelta, let differing, let total, _, let artifactDir) = error
      else {
        Issue.record("unexpected error \(error)")
        return
      }
      #expect(name == "patch")
      #expect(maxDelta == 255)
      #expect(differing == 16)
      #expect(total == 16)
      for file in ["actual.png", "expected.png", "diff.png"] {
        #expect(FileManager.default.fileExists(atPath: "\(artifactDir)/\(file)"))
      }
      try FileManager.default.removeItem(atPath: artifactDir)
    }
  }

  @Test func `PixelSnapshot refuses a baseline that is no PNG it can decode`() throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "portable-swiftui-corrupt-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let image = PixelImage(width: 2, height: 2, bytes: [UInt8](repeating: 255, count: 16))
    let baseline = root.appending(path: "patch.png", directoryHint: .notDirectory)
    // Cut off in the middle of its header.
    try Data(image.pngData().prefix(20)).write(to: baseline)

    let error = #expect(throws: PixelSnapshotError.self) {
      try PixelSnapshot.verify(image, named: "patch", in: root, environment: [:])
    }
    guard case .invalidPNG(let path, _) = error else {
      Issue.record("verify gave \(String(describing: error)), not invalidPNG")
      return
    }
    #expect(path == baseline.path)
  }

  /// P2: Sequoia composite card frame-time budget on software Vulkan (`lavapipe`).
  ///
  /// Upfront budget (written before measurement): median warm frame <= 200.0 ms at 320x220 @ 1x on CPU `lavapipe`
  /// for a full macOS Sequoia composite card (continuous squircle paths, 2-layer Gaussian blur shadow, in-window
  /// backdrop blur, linear gradient, and repo-bundled typography).
  @Test func `P2 Sequoia composite card stays within frame-time budget`() throws {
    let medianBudgetMs = 200.0
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let (frame, size) = sequoiaCompositeCardScene()
    let clock = ContinuousClock()

    // Warmup frame compiles pipelines and caches glyphs.
    let warmupStart = clock.now
    _ = try renderer.image(of: frame, size: size, scale: 1)
    let warmupMs = durationMilliseconds(warmupStart.duration(to: clock.now))

    let sampleCount = 8
    var samplesMs: [Double] = []
    samplesMs.reserveCapacity(sampleCount)
    for _ in 0..<sampleCount {
      let start = clock.now
      _ = try renderer.image(of: frame, size: size, scale: 1)
      samplesMs.append(durationMilliseconds(start.duration(to: clock.now)))
    }

    let sorted = samplesMs.sorted()
    let medianMs = (sorted[sampleCount / 2 - 1] + sorted[sampleCount / 2]) * 0.5
    let meanMs = samplesMs.reduce(0, +) / Double(sampleCount)
    let minMs = sorted.first ?? 0
    let maxMs = sorted.last ?? 0
    print(
      String(
        format:
          "P2 Sequoia composite card (320x220 @1x lavapipe): warmup=%.2f ms, min=%.2f ms, median=%.2f ms, mean=%.2f ms, max=%.2f ms (budget=%.1f ms)",
        warmupMs, minMs, medianMs, meanMs, maxMs, medianBudgetMs))
    #expect(medianMs <= medianBudgetMs)
  }
}

private func durationMilliseconds(_ duration: Duration) -> Double {
  let parts = duration.components
  return Double(parts.seconds) * 1_000.0 + Double(parts.attoseconds) / 1e15
}

/// A macOS Sequoia composite card scene using continuous squircles, multi-layer blur shadow,
/// in-window backdrop blur, linear gradients, opacity layer, and repo-bundled test fonts only.
private func sequoiaCompositeCardScene() -> ([DrawOp], PortableSwiftUI.Size) {
  let size = PortableSwiftUI.Size(width: 320, height: 220)
  let backdropRect = PortableSwiftUI.Rect(x: 0, y: 0, width: 320, height: 220)
  let card = PortableSwiftUI.Rect(x: 32, y: 26, width: 256, height: 156)
  let button = PortableSwiftUI.Rect(x: 52, y: 128, width: 108, height: 32)
  let secondary = PortableSwiftUI.Rect(x: 170, y: 128, width: 98, height: 32)

  let titleStyle = TextStyle(
    families: [TestFonts.latin], size: 17, weight: .regular,
    color: PortableSwiftUI.Color(red: 0.1, green: 0.11, blue: 0.14))
  let cjkStyle = TextStyle(
    families: [TestFonts.chinese], size: 13, weight: .bold,
    color: PortableSwiftUI.Color(red: 0.24, green: 0.27, blue: 0.34))
  let subtitleStyle = TextStyle(
    families: [TestFonts.latin], size: 12, weight: .regular,
    color: PortableSwiftUI.Color(red: 0.34, green: 0.37, blue: 0.44))
  let buttonTextStyle = TextStyle(
    families: [TestFonts.latin], size: 13, weight: .regular,
    color: PortableSwiftUI.Color(red: 1, green: 1, blue: 1))
  let secondaryTextStyle = TextStyle(
    families: [TestFonts.latin], size: 13, weight: .regular,
    color: PortableSwiftUI.Color(red: 0.15, green: 0.17, blue: 0.22))

  let frame: [DrawOp] = [
    // Sequoia-inspired colorful desktop backdrop behind the translucent card.
    .fillLinearGradient(
      backdropRect, cornerRadius: 0, continuous: false,
      start: PortableSwiftUI.Point(x: 0, y: 0), end: PortableSwiftUI.Point(x: 320, y: 220),
      stops: [
        PortableSwiftUI.GradientStop(
          color: PortableSwiftUI.Color(red: 0.88, green: 0.92, blue: 0.98), location: 0),
        PortableSwiftUI.GradientStop(
          color: PortableSwiftUI.Color(red: 0.95, green: 0.86, blue: 0.92), location: 0.52),
        PortableSwiftUI.GradientStop(
          color: PortableSwiftUI.Color(red: 0.84, green: 0.91, blue: 0.96), location: 1),
      ]),
    // Vivid accent shapes behind the card so the backdrop blur visibly diffuses them.
    .fillSquircle(
      PortableSwiftUI.Rect(x: 18, y: 14, width: 124, height: 112), cornerRadius: 40,
      PortableSwiftUI.Color(red: 0.22, green: 0.54, blue: 0.98, opacity: 0.78)),
    .fillSquircle(
      PortableSwiftUI.Rect(x: 182, y: 86, width: 120, height: 114), cornerRadius: 42,
      PortableSwiftUI.Color(red: 0.96, green: 0.42, blue: 0.34, opacity: 0.75)),

    // Multi-layer macOS Sequoia shadow (ambient + contact).
    .blurShadow(
      card, cornerRadius: 18, continuous: true,
      offset: PortableSwiftUI.Point(x: 0, y: 14), blurSigma: 18, spread: -2,
      PortableSwiftUI.Color(red: 0.04, green: 0.06, blue: 0.14, opacity: 0.22)),
    .blurShadow(
      card, cornerRadius: 18, continuous: true,
      offset: PortableSwiftUI.Point(x: 0, y: 2), blurSigma: 3, spread: 0,
      PortableSwiftUI.Color(red: 0.04, green: 0.06, blue: 0.14, opacity: 0.14)),

    // Translucent frosted squircle surface with in-window backdrop blur.
    .backdropBlur(
      card, cornerRadius: 18, sigma: 14,
      tint: PortableSwiftUI.Color(red: 0.98, green: 0.98, blue: 0.99, opacity: 0.72)),
    .strokeSquircle(
      card, cornerRadius: 18, lineWidth: 1,
      PortableSwiftUI.Color(red: 1, green: 1, blue: 1, opacity: 0.75)),

    // Sequoia traffic light dots in the card header.
    .fillRoundedRect(
      PortableSwiftUI.Rect(x: 48, y: 40, width: 10, height: 10), cornerRadius: 5,
      PortableSwiftUI.Color(red: 1, green: 0.37, blue: 0.34)),
    .fillRoundedRect(
      PortableSwiftUI.Rect(x: 64, y: 40, width: 10, height: 10), cornerRadius: 5,
      PortableSwiftUI.Color(red: 1, green: 0.74, blue: 0.18)),
    .fillRoundedRect(
      PortableSwiftUI.Rect(x: 80, y: 40, width: 10, height: 10), cornerRadius: 5,
      PortableSwiftUI.Color(red: 0.16, green: 0.79, blue: 0.25)),

    // Card copy using repo-bundled test fonts exclusively.
    .text("Sequoia Window", titleStyle, at: PortableSwiftUI.Point(x: 52, y: 60), width: 216),
    .text("中文測試", cjkStyle, at: PortableSwiftUI.Point(x: 52, y: 84), width: 216),
    .text(
      "Continuous squircle + blur + shadow", subtitleStyle,
      at: PortableSwiftUI.Point(x: 52, y: 103), width: 216),

    // Prominent accent squircle button with gradient.
    .fillLinearGradient(
      button, cornerRadius: 8, continuous: true,
      start: PortableSwiftUI.Point(x: button.x, y: button.y),
      end: PortableSwiftUI.Point(x: button.x, y: button.maxY),
      stops: [
        PortableSwiftUI.GradientStop(
          color: PortableSwiftUI.Color(red: 0.12, green: 0.56, blue: 1), location: 0),
        PortableSwiftUI.GradientStop(
          color: PortableSwiftUI.Color(red: 0, green: 0.44, blue: 0.94), location: 1),
      ]),
    .text("Continue", buttonTextStyle, at: PortableSwiftUI.Point(x: 76, y: 136), width: 80),

    // Secondary translucent squircle button inside an opacity layer.
    .saveLayer(bounds: secondary, opacity: 0.88),
    .fillSquircle(secondary, cornerRadius: 8, PortableSwiftUI.Color(red: 1, green: 1, blue: 1)),
    .strokeSquircle(
      secondary, cornerRadius: 8, lineWidth: 1,
      PortableSwiftUI.Color(red: 0, green: 0, blue: 0, opacity: 0.12)),
    .text("Cancel", secondaryTextStyle, at: PortableSwiftUI.Point(x: 196, y: 136), width: 64),
    .restore,
  ]

  return (frame, size)
}
