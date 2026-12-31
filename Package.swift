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

// The name is what a consumer sees. SwiftPM identifies the package as swift-one-ui, from the repository's address: that
// is what a consumer writes in .product(name:package:) and what names the checkout's folder.
let package = Package(
  name: "SwiftOneUI",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "Impeller", targets: ["Impeller"]),
    .library(name: "SwiftOneUI", targets: ["SwiftOneUI"]),
    .library(name: "SwiftOneUIComponents", targets: ["SwiftOneUIComponents"]),
    .library(name: "SwiftOneUIImpeller", targets: ["SwiftOneUIImpeller"]),
    .library(name: "SwiftOneUISDL", targets: ["SwiftOneUISDL"]),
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
    .target(name: "SwiftOneUI", swiftSettings: library),
    .target(
      name: "SwiftOneUIComponents",
      dependencies: ["SwiftOneUI"],
      swiftSettings: library),
    .target(
      name: "SwiftOneUIImpeller",
      dependencies: ["SwiftOneUI", "Impeller", .target(name: "CFontconfig", condition: linux)],
      swiftSettings: library),
    .target(
      name: "SwiftOneUISDL",
      dependencies: [
        "SwiftOneUI", "SwiftOneUIImpeller", "Impeller", "CSDL3",
        .target(name: "CDispatchMainQueue", condition: linux),
      ],
      swiftSettings: library),
    .executableTarget(
      name: "Stage0ProbeApp",
      dependencies: ["SwiftOneUI", "SwiftOneUIImpeller", "SwiftOneUISDL", "Impeller"],
      swiftSettings: strict),
    .target(
      name: "TestSupport", dependencies: ["SwiftOneUIImpeller"], resources: [.copy("Fonts")],
      swiftSettings: library),
    .testTarget(name: "SwiftOneUITests", dependencies: ["SwiftOneUI"], swiftSettings: strict),
    .testTarget(
      name: "SwiftOneUIComponentsTests",
      dependencies: ["SwiftOneUIComponents", "SwiftOneUI"],
      swiftSettings: strict),
    .testTarget(name: "ConsumerTests", dependencies: ["TestSupport"], swiftSettings: strict),
    .testTarget(
      name: "Stage0ProbeTests",
      dependencies: [
        "SwiftOneUI", "SwiftOneUIImpeller", "SwiftOneUISDL", "Impeller", "TestSupport",
        "Stage0ProbeApp",
      ],
      swiftSettings: strict),
  ]
)
