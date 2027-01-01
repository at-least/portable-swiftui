import Foundation
import PortableSwiftUIImpeller
import TestSupport

/// The one place a Tier 3 test names where its golden PNG baseline lives, and prints how the comparison ended.
///
/// A baseline with neither text nor a Gaussian blur in it is the same on every system's `lavapipe`, so it is shared in
/// `Snapshots/`. Text is rasterized by the system's own font engine (FreeType, DirectWrite), and a Gaussian blur is
/// filtered by the system's Mesa `lavapipe`, whose version differs between Debian 13 and the Windows VM, so each of the
/// eight baselines with text or a Gaussian blur in it (six text, two MSAA blur) is kept in
/// `Snapshots/<Machine.platformName>/` and compared on that system alone.
enum SnapshotBaselines {
  static let sharedDirectory: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "Snapshots", directoryHint: .isDirectory)

  static let platformDirectory: URL = sharedDirectory.appending(
    path: Machine.platformName, directoryHint: .isDirectory)

  static func verifyShared(
    _ image: PixelImage,
    named name: String,
    tolerance: PixelSnapshotTolerance = .tight
  ) throws {
    try verify(image, named: name, in: sharedDirectory, scope: "shared", tolerance: tolerance)
  }

  static func verifyPlatform(
    _ image: PixelImage,
    named name: String,
    tolerance: PixelSnapshotTolerance = .tight
  ) throws {
    try verify(
      image, named: name, in: platformDirectory, scope: Machine.platformName,
      tolerance: tolerance)
  }

  private static func verify(
    _ image: PixelImage,
    named name: String,
    in directory: URL,
    scope: String,
    tolerance: PixelSnapshotTolerance
  ) throws {
    let status = try PixelSnapshot.verify(
      image, named: name, in: directory, tolerance: tolerance)
    switch status {
    case .matched(let maxDelta, let differing, let total):
      print(
        "Snapshot '\(name)' (\(scope)): matched (maxDelta=\(maxDelta), differing=\(differing)/\(total))"
      )
    case .updated(let path):
      print("Snapshot '\(name)' (\(scope)): updated baseline at \(path)")
    }
  }
}
