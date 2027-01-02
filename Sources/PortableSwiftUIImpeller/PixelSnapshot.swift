public import Foundation

public struct PixelSnapshotTolerance: Hashable, Sendable {
  /// Maximum allowed per-channel absolute difference (`0...255`) before a pixel counts as differing.
  public var maxChannelDelta: Int
  /// Maximum allowed fraction of pixels (`0.0...1.0`) exceeding `maxChannelDelta`.
  public var maxDifferingPixelFraction: Double

  /// Tight default baseline tolerance for deterministic `lavapipe` rendering.
  public static let tight = PixelSnapshotTolerance(
    maxChannelDelta: 2, maxDifferingPixelFraction: 0.001)

  public static let exact = PixelSnapshotTolerance(
    maxChannelDelta: 0, maxDifferingPixelFraction: 0)

  public init(maxChannelDelta: Int, maxDifferingPixelFraction: Double) {
    self.maxChannelDelta = max(0, maxChannelDelta)
    self.maxDifferingPixelFraction = max(0, maxDifferingPixelFraction)
  }
}

public enum PixelSnapshotStatus: Equatable, Sendable {
  case matched(maxChannelDelta: Int, differingPixels: Int, totalPixels: Int)
  case updated(path: String)
}

public enum PixelSnapshotError: Error, Equatable, Sendable, CustomStringConvertible {
  case missingBaseline(name: String, expectedPath: String, actualPath: String)
  case invalidPNG(path: String, reason: String)
  case sizeMismatch(
    name: String, expectedWidth: Int, expectedHeight: Int, actualWidth: Int, actualHeight: Int,
    artifactDirectory: String)
  case pixelMismatch(
    name: String, maxChannelDelta: Int, differingPixels: Int, totalPixels: Int,
    tolerance: PixelSnapshotTolerance, artifactDirectory: String)

  public var description: String {
    switch self {
    case .missingBaseline(let name, let expectedPath, let actualPath):
      return
        "missing PNG baseline '\(name)' at \(expectedPath); actual image written to \(actualPath); "
        + "re-run with \(PixelSnapshot.updateEnvironmentKey)=1 to record it"
    case .invalidPNG(let path, let reason):
      return "cannot decode PNG baseline at \(path): \(reason)"
    case .sizeMismatch(
      let name, let expectedWidth, let expectedHeight, let actualWidth, let actualHeight,
      let artifactDirectory):
      return "PNG baseline '\(name)' size mismatch: expected \(expectedWidth)x\(expectedHeight), "
        + "got \(actualWidth)x\(actualHeight); inspect actual.png and expected.png in \(artifactDirectory)"
    case .pixelMismatch(
      let name, let maxChannelDelta, let differingPixels, let totalPixels, let tolerance,
      let artifactDirectory):
      let fraction = totalPixels > 0 ? Double(differingPixels) / Double(totalPixels) : 0
      return "PNG baseline '\(name)' mismatch: \(differingPixels)/\(totalPixels) pixels "
        + "(\(String(format: "%.4f%%", fraction * 100))) exceeded channel delta \(tolerance.maxChannelDelta) "
        + "(max observed delta=\(maxChannelDelta), allowed fraction=\(String(format: "%.4f%%", tolerance.maxDifferingPixelFraction * 100))); "
        + "inspect actual.png, expected.png, and diff.png in \(artifactDirectory)"
    }
  }
}

/// Tier 3 PNG baseline comparison harness for offscreen `lavapipe` renders.
public enum PixelSnapshot: Sendable {
  public static let updateEnvironmentKey = "PORTABLE_SWIFTUI_UPDATE_SNAPSHOTS"

  public static func verify(
    _ actual: PixelImage,
    named name: String,
    in directory: URL,
    tolerance: PixelSnapshotTolerance = .tight,
    environment: [String: String]? = nil
  ) throws -> PixelSnapshotStatus {
    let resolvedEnvironment = environment ?? snapshotProcessEnvironment()
    let baselineURL = directory.appending(path: "\(name).png", directoryHint: .notDirectory)

    if resolvedEnvironment[updateEnvironmentKey] == "1" {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try actual.pngData().write(to: baselineURL, options: .atomic)
      return .updated(path: baselineURL.path)
    }

    guard FileManager.default.fileExists(atPath: baselineURL.path) else {
      let artifactDir = try makeArtifactDirectory(named: name)
      let actualURL = artifactDir.appending(path: "actual.png", directoryHint: .notDirectory)
      try actual.pngData().write(to: actualURL, options: .atomic)
      throw PixelSnapshotError.missingBaseline(
        name: name, expectedPath: baselineURL.path, actualPath: actualURL.path)
    }

    let baselineData = try Data(contentsOf: baselineURL)
    let expected: StraightRGBAImage
    do {
      expected = try ImageLoader.decodeStraightPNG(baselineData)
    } catch {
      throw PixelSnapshotError.invalidPNG(path: baselineURL.path, reason: "\(error)")
    }
    let actualStraight = actual.straightBytes()

    guard expected.width == actual.width, expected.height == actual.height else {
      let artifactDir = try makeArtifactDirectory(named: name)
      try actual.pngData().write(
        to: artifactDir.appending(path: "actual.png", directoryHint: .notDirectory),
        options: .atomic)
      try baselineData.write(
        to: artifactDir.appending(path: "expected.png", directoryHint: .notDirectory),
        options: .atomic)
      throw PixelSnapshotError.sizeMismatch(
        name: name, expectedWidth: expected.width, expectedHeight: expected.height,
        actualWidth: actual.width, actualHeight: actual.height, artifactDirectory: artifactDir.path)
    }

    let totalPixels = actual.width * actual.height
    var maxDelta = 0
    var differingPixels = 0
    var diffBytes = [UInt8](repeating: 0, count: totalPixels * 4)

    for pixelIndex in 0..<totalPixels {
      let offset = pixelIndex * 4
      let ar = Int(actualStraight[offset])
      let ag = Int(actualStraight[offset + 1])
      let ab = Int(actualStraight[offset + 2])
      let aa = Int(actualStraight[offset + 3])

      let er = Int(expected.rgba[offset])
      let eg = Int(expected.rgba[offset + 1])
      let eb = Int(expected.rgba[offset + 2])
      let ea = Int(expected.rgba[offset + 3])

      let pixelDelta: Int
      if aa == 0, ea == 0 {
        pixelDelta = 0
      } else {
        pixelDelta = max(abs(ar - er), abs(ag - eg), abs(ab - eb), abs(aa - ea))
      }

      if pixelDelta > maxDelta { maxDelta = pixelDelta }
      if pixelDelta > tolerance.maxChannelDelta {
        differingPixels += 1
        // Bright magenta highlights differing pixels in diff.png.
        diffBytes[offset] = 255
        diffBytes[offset + 1] = 0
        diffBytes[offset + 2] = 255
        diffBytes[offset + 3] = 255
      } else {
        // Dimmed grayscale context of the actual image where pixels match.
        let luma = UInt8(((ar * 3 + ag * 6 + ab) / 10) / 3)
        diffBytes[offset] = luma
        diffBytes[offset + 1] = luma
        diffBytes[offset + 2] = luma
        diffBytes[offset + 3] = 255
      }
    }

    let differingFraction =
      totalPixels > 0 ? Double(differingPixels) / Double(totalPixels) : 0
    if differingFraction > tolerance.maxDifferingPixelFraction {
      let artifactDir = try makeArtifactDirectory(named: name)
      try actual.pngData().write(
        to: artifactDir.appending(path: "actual.png", directoryHint: .notDirectory),
        options: .atomic)
      try baselineData.write(
        to: artifactDir.appending(path: "expected.png", directoryHint: .notDirectory),
        options: .atomic)
      let diffImage = PixelImage(width: actual.width, height: actual.height, bytes: diffBytes)
      try diffImage.pngData().write(
        to: artifactDir.appending(path: "diff.png", directoryHint: .notDirectory), options: .atomic)
      throw PixelSnapshotError.pixelMismatch(
        name: name, maxChannelDelta: maxDelta, differingPixels: differingPixels,
        totalPixels: totalPixels, tolerance: tolerance, artifactDirectory: artifactDir.path)
    }

    return .matched(
      maxChannelDelta: maxDelta, differingPixels: differingPixels, totalPixels: totalPixels)
  }

  private static func makeArtifactDirectory(named name: String) throws -> URL {
    let safeName = name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
    let dir = FileManager.default.temporaryDirectory.appending(
      path: "portable-swiftui-snapshot-\(String(safeName))-\(UUID().uuidString)",
      directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
}
