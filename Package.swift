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
let windows = TargetDependencyCondition.when(platforms: [.windows])

// SwiftPM has no platform for Linux or Windows, and nothing of this package is built for macOS: the line names the
// deployment target alone, which OneGate's standard asks of every Swift package.

// The name is what a consumer sees. SwiftPM identifies the package as portable-swiftui, from the repository's address: that
// is what a consumer writes in .product(name:package:) and what names the checkout's folder.
let package = Package(
  name: "PortableSwiftUI",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "SwiftUI", targets: ["SwiftUI"]),
    .library(name: "CoreGraphics", targets: ["CoreGraphics"]),
    .library(name: "Impeller", targets: ["Impeller"]),
    .library(name: "PortableSwiftUI", targets: ["PortableSwiftUI"]),
    .library(name: "PortableSwiftUIComponents", targets: ["PortableSwiftUIComponents"]),
    .library(name: "PortableSwiftUIImpeller", targets: ["PortableSwiftUIImpeller"]),
    .library(name: "PortableSwiftUIPlatform", targets: ["PortableSwiftUIPlatform"]),
    .executable(name: "PortableSwiftUIGallery", targets: ["PortableSwiftUIGallery"]),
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
    // The input method of the wire-level IME probes, which scripts/protocols/input-method-unstable-v2.xml generates.
    .target(
      name: "CTestInputMethodV2",
      dependencies: [.target(name: "CWayland", condition: linux)]),
    .target(name: "CDispatchMainQueue"),
    .target(
      name: "CWin32Support",
      linkerSettings: [
        .linkedLibrary("dwrite", .when(platforms: [.windows])),
        .linkedLibrary("ole32", .when(platforms: [.windows])),
        .linkedLibrary("shell32", .when(platforms: [.windows])),
        .linkedLibrary("uuid", .when(platforms: [.windows])),
      ]),
    .target(
      name: "Impeller",
      dependencies: ["CImpeller", "CVulkan"],
      swiftSettings: library),
    .target(name: "CoreGraphics", swiftSettings: library),
    .target(name: "PortableSwiftUI", swiftSettings: library),
    .target(
      name: "PortableSwiftUIComponents",
      dependencies: ["PortableSwiftUI"],
      swiftSettings: library),
    .target(
      name: "PortableSwiftUIImpeller",
      dependencies: [
        "PortableSwiftUI", "Impeller",
        .target(name: "CFontconfig", condition: linux),
        .target(name: "CWin32Support", condition: windows),
      ],
      resources: [.copy("Fonts")],
      swiftSettings: library),
    .target(
      name: "PortableSwiftUIPlatform",
      dependencies: [
        "PortableSwiftUI", "PortableSwiftUIImpeller", "Impeller", "CVulkan", "CDispatchMainQueue",
        .target(name: "CWayland", condition: linux),
        .target(name: "CWaylandProtocols", condition: linux),
        .target(name: "CXKBCommon", condition: linux),
        .target(name: "CWin32Support", condition: windows),
      ],
      swiftSettings: library,
      linkerSettings: [
        .linkedLibrary("user32", .when(platforms: [.windows])),
        .linkedLibrary("gdi32", .when(platforms: [.windows])),
        .linkedLibrary("dwmapi", .when(platforms: [.windows])),
        .linkedLibrary("imm32", .when(platforms: [.windows])),
        .linkedLibrary("kernel32", .when(platforms: [.windows])),
      ]),
    .target(
      name: "SwiftUI",
      dependencies: [
        "PortableSwiftUI", "PortableSwiftUIComponents", "PortableSwiftUIImpeller",
        "PortableSwiftUIPlatform", "CoreGraphics",
      ],
      swiftSettings: library),
    .executableTarget(
      name: "PortableSwiftUIGallery",
      dependencies: [
        "PortableSwiftUI", "PortableSwiftUIComponents", "PortableSwiftUIImpeller",
        "PortableSwiftUIPlatform",
      ],
      swiftSettings: strict),
    .executableTarget(
      name: "Stage0ProbeApp",
      dependencies: [
        "PortableSwiftUI", "PortableSwiftUIComponents", "PortableSwiftUIImpeller",
        "PortableSwiftUIPlatform",
        "Impeller", "SwiftUI", "TestWaylandInputMethod",
      ],
      swiftSettings: strict,
      linkerSettings: [
        .linkedLibrary("psapi", .when(platforms: [.windows])),
        .linkedLibrary("kernel32", .when(platforms: [.windows])),
      ]),
    .target(
      name: "TestSupport", dependencies: ["PortableSwiftUIImpeller"], resources: [.copy("Fonts")],
      swiftSettings: library),
    // The probes' own input method, over the real Wayland socket.
    .target(
      name: "TestWaylandInputMethod",
      dependencies: [
        .target(name: "CWayland", condition: linux),
        .target(name: "CTestInputMethodV2", condition: linux),
      ],
      swiftSettings: library),
    .testTarget(
      name: "PortableSwiftUITests", dependencies: ["PortableSwiftUI"], swiftSettings: strict),
    .testTarget(
      name: "PortableSwiftUIComponentsTests",
      dependencies: ["PortableSwiftUIComponents", "PortableSwiftUI", "PortableSwiftUIGallery"],
      swiftSettings: strict),
    .testTarget(
      name: "SwiftUITests",
      dependencies: ["SwiftUI", "CoreGraphics", "PortableSwiftUI", "PortableSwiftUIPlatform"],
      swiftSettings: strict),
    .testTarget(name: "ConsumerTests", dependencies: ["TestSupport"], swiftSettings: strict),
    .testTarget(
      name: "Stage0ProbeTests",
      dependencies: [
        "PortableSwiftUI", "PortableSwiftUIComponents", "PortableSwiftUIImpeller",
        "PortableSwiftUIPlatform",
        "PortableSwiftUIGallery", "Impeller", "TestSupport", "Stage0ProbeApp",
      ],
      resources: [.copy("Snapshots")],
      swiftSettings: strict),
  ]
)
