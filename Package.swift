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
    .library(name: "SwiftOneUIPlatform", targets: ["SwiftOneUIPlatform"]),
    .executable(name: "SwiftOneUIGallery", targets: ["SwiftOneUIGallery"]),
    .executable(name: "Stage0ProbeApp", targets: ["Stage0ProbeApp"]),
  ],
  targets: [
    .systemLibrary(name: "CImpeller", pkgConfig: "impeller"),
    .systemLibrary(name: "CVulkan", pkgConfig: "vulkan"),
    .systemLibrary(name: "CFontconfig", pkgConfig: "fontconfig"),
    .systemLibrary(name: "CWayland", pkgConfig: "wayland-client"),
    .systemLibrary(name: "CXKBCommon", pkgConfig: "xkbcommon"),
    .target(
      name: "CWaylandProtocols",
      dependencies: [.target(name: "CWayland", condition: linux)]),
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
      name: "SwiftOneUIPlatform",
      dependencies: [
        "SwiftOneUI", "SwiftOneUIImpeller", "Impeller", "CVulkan",
        .target(name: "CWayland", condition: linux),
        .target(name: "CWaylandProtocols", condition: linux),
        .target(name: "CXKBCommon", condition: linux),
        .target(name: "CDispatchMainQueue", condition: linux),
      ],
      swiftSettings: library),
    .executableTarget(
      name: "SwiftOneUIGallery",
      dependencies: [
        "SwiftOneUI", "SwiftOneUIComponents", "SwiftOneUIImpeller", "SwiftOneUIPlatform",
      ],
      swiftSettings: strict),
    .executableTarget(
      name: "Stage0ProbeApp",
      dependencies: [
        "SwiftOneUI", "SwiftOneUIComponents", "SwiftOneUIImpeller", "SwiftOneUIPlatform",
        "Impeller",
      ],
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
        "SwiftOneUI", "SwiftOneUIComponents", "SwiftOneUIImpeller", "SwiftOneUIPlatform",
        "SwiftOneUIGallery", "Impeller", "TestSupport", "Stage0ProbeApp",
      ],
      resources: [.copy("Snapshots")],
      swiftSettings: strict),
  ]
)
