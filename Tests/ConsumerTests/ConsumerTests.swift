import Foundation
import TestSupport
import Testing

/// P1-3.
struct ConsumerTests {
  /// A package of somebody else's that names a version of this one and does what README.md says, no more. Its checkout
  /// holds only what git does. SwiftPM 6.4 takes a dependency with unsafe flags without a word, which older ones refuse:
  /// that there are none is held by the gate's check one-manifest-for-everybody, not by this.
  @Test func anotherPackageBuildsAndRunsWithNoFlags() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: "consumer-\(UUID().uuidString)")
    defer { #expect(throws: Never.self) { try files.removeItem(at: root) } }
    let sources = root.appending(path: "Sources/Consumer")
    try files.createDirectory(at: sources, withIntermediateDirectories: true)
    let repository = URL(filePath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let library = root.appending(path: "portable-swiftui")
    try files.createDirectory(at: library, withIntermediateDirectories: true)
    for name in ["Package.swift", "Sources", "Tests", "scripts"] {
      try files.copyItem(at: repository.appending(path: name), to: library.appending(path: name))
    }
    for arguments in [
      ["init", "--quiet"], ["add", "--all"], ["commit", "--quiet", "--message", "A version"],
      ["tag", "1.0.0"],
    ] {
      let identity = [
        "-c", "user.name=test", "-c", "user.email=test@example.invalid", "-c",
        "commit.gpgSign=false", "-c", "tag.gpgSign=false", "-c", "core.hooksPath=/dev/null",
      ]
      _ = try await Command("/usr/bin/env", ["git"] + identity + arguments, in: library).output(
        within: .seconds(30))
    }
    let manifest = """
      // swift-tools-version: 6.2
      import PackageDescription

      let package = Package(
        name: "consumer",
        dependencies: [.package(url: "\(library.absoluteString)", exact: "1.0.0")],
        targets: [
          .executableTarget(
            name: "Consumer",
            dependencies: [
              .product(name: "Impeller", package: "portable-swiftui"),
              .product(name: "PortableSwiftUI", package: "portable-swiftui"),
            ])
        ])
      """
    let program = """
      import Impeller
      import PortableSwiftUI

      let builder = try DisplayListBuilder()
      builder.draw(try Paint(Impeller.Color(red: 1, green: 0, blue: 0)))
      _ = try builder.build()
      print([DrawOp.save, .restore].snapshot)
      """
    try manifest.write(to: root.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
    try program.write(to: sources.appending(path: "main.swift"), atomically: true, encoding: .utf8)
    // Without the gate's own way to Impeller, which a stranger has not.
    let clean = ["-u", "PKG_CONFIG_PATH"]
    _ = try await Command("/usr/bin/env", clean + ["swift", "package", "resolve"], in: root)
      .output(within: .seconds(120))
    let checkout = root.appending(path: ".build/checkouts/portable-swiftui")
    // What this checkout has fetched already, so that a run of the tests needs no network; the script checks its stamp.
    let fetched = repository.appending(path: ".impeller")
    if files.fileExists(atPath: fetched.path) {
      try files.copyItem(at: fetched, to: checkout.appending(path: ".impeller"))
    }
    let script = checkout.appending(path: "scripts/with-impeller.sh").path
    let printed = try await Command(
      "/usr/bin/env", clean + [script, "swift", "run", "--quiet", "Consumer"], in: root
    )
    .output(within: .seconds(300))
    #expect(printed.contains("save\nrestore\n"))
  }
}
