// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]
let library: [SwiftSetting] = strict + [.treatWarning("ExplicitSendable", as: .error)]
let linux = TargetDependencyCondition.when(platforms: [.linux])

// SwiftPM has no platform for Linux or Windows, and nothing of this package is built for macOS: the line names the
// deployment target alone, which OneGate's standard asks of every Swift package.
let package = Package(
  name: "swift-one-ui",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "Impeller", targets: ["Impeller"]),
    .library(name: "OneUI", targets: ["OneUI"]),
    .library(name: "OneUIImpeller", targets: ["OneUIImpeller"]),
    .library(name: "OneUISDL", targets: ["OneUISDL"]),
    .executable(name: "Stage0ProbeApp", targets: ["Stage0ProbeApp"]),
  ],
  targets: [
    .systemLibrary(name: "CImpeller", pkgConfig: "impeller"),
    .systemLibrary(name: "CVulkan", pkgConfig: "vulkan"),
    .systemLibrary(name: "CSDL3", pkgConfig: "sdl3"),
    .systemLibrary(name: "CFontconfig", pkgConfig: "fontconfig"),
    .target(name: "CDispatchMainQueue"),
    .target(
      name: "Impeller",
      dependencies: ["CImpeller", "CVulkan"],
      swiftSettings: library),
    .target(name: "OneUI", swiftSettings: library),
    .target(
      name: "OneUIImpeller",
      dependencies: ["OneUI", "Impeller", .target(name: "CFontconfig", condition: linux)],
      swiftSettings: library),
    .target(
      name: "OneUISDL",
      dependencies: [
        "OneUI", "OneUIImpeller", "Impeller", "CSDL3",
        .target(name: "CDispatchMainQueue", condition: linux),
      ],
      swiftSettings: library),
    .executableTarget(
      name: "Stage0ProbeApp",
      dependencies: ["OneUI", "OneUIImpeller", "OneUISDL", "Impeller"],
      swiftSettings: strict),
    .target(
      name: "TestSupport", dependencies: ["OneUIImpeller"], resources: [.copy("Fonts")],
      swiftSettings: library),
    .testTarget(name: "OneUITests", dependencies: ["OneUI"], swiftSettings: strict),
    .testTarget(name: "ConsumerTests", dependencies: ["TestSupport"], swiftSettings: strict),
    .testTarget(
      name: "Stage0ProbeTests",
      dependencies: [
        "OneUI", "OneUIImpeller", "OneUISDL", "Impeller", "TestSupport", "Stage0ProbeApp",
      ],
      swiftSettings: strict),
  ]
)
