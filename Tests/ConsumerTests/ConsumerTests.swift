import Foundation
import TestSupport
import Testing

/// Packages of somebody else's that name a version of this one and do what README.md says, no more. One builds after the
/// other, as each build takes the whole machine.
@Suite(.serialized)
struct ConsumerTests {
  /// P1-3. SwiftPM 6.4 takes a dependency with unsafe flags without a word, which older ones refuse: that there are
  /// none is held by the gate's check one-manifest-for-everybody, not by this.
  @Test func anotherPackageBuildsAndRunsWithNoFlags() async throws {
    try await withConsumer(
      products: ["Impeller", "PortableSwiftUI"],
      sources: [
        "main.swift": """
        import Impeller
        import PortableSwiftUI

        let builder = try DisplayListBuilder()
        builder.draw(try Paint(Impeller.Color(red: 1, green: 0, blue: 0)))
        _ = try builder.build()
        print([DrawOp.save, .restore].snapshot)
        """
      ]
    ) { consumer in
      let printed = try await consumer.swift("run", "--quiet", "Consumer")
      #expect(printed.contains("save\nrestore\n"))
    }
  }

  /// The app is an ordinary SwiftUI one: `import SwiftUI` is all it says of this library.
  @Test func aSwiftUIAppBuildsFromTheSwiftUIAndCoreGraphicsProductsAlone() async throws {
    try await withConsumer(
      products: ["SwiftUI", "CoreGraphics"], sources: ["DemoApp.swift": demoApp]
    ) { consumer in
      _ = try await consumer.swift("build")
      // `main()` got as far as the display, which is not there.
      let refusal = try await #require(throws: CommandError.self) {
        try await consumer.swift(
          "run", "--quiet", "--skip-build", "Consumer",
          environment: ["WAYLAND_DISPLAY": "no-such-display"])
      }
      #expect(
        refusal.description.contains("Consumer: Could not connect to default Wayland display"))

      // The windows of the platform are not the app's to see.
      try consumer.write(
        """
        import SwiftUI

        let application: Application? = nil
        let host: ViewWindowHost? = nil
        """, to: "Leak.swift")
      let leak = try await #require(throws: CommandError.self) {
        try await consumer.swift("build")
      }
      #expect(leak.description.contains("cannot find type 'Application' in scope"))
      #expect(leak.description.contains("cannot find type 'ViewWindowHost' in scope"))
    }
  }
}

private let demoApp = #"""
  import CoreGraphics
  import Foundation
  import SwiftUI

  @Observable
  final class Document {
    var title = "Untitled"
    var created = Date(timeIntervalSince1970: 0)
  }

  enum Flavor: String, CaseIterable, Identifiable {
    case vanilla, chocolate
    var id: Self { self }
  }

  struct Library: View {
    @State private var chosen: Flavor?
    @State private var several: Set<Flavor> = []

    var body: some View {
      VStack {
        List(Flavor.allCases, selection: $chosen) { Text($0.rawValue) }
        List(Flavor.allCases, selection: $several) { Text($0.rawValue) }
        List {
          Section("A") { Text("1") }
        }
        .listStyle(.sidebar)
        List(selection: $chosen) {
          Section("B") {
            ForEach(Flavor.allCases) { Text($0.rawValue).badge(1) }
          }
          Text("None").selectionDisabled()
        }
        Table(Flavor.allCases) {
          TableColumn("Flavor") { Text($0.rawValue) }
        }
      }
    }
  }

  struct ContentView: View {
    @Bindable var document: Document
    @State private var flavor = Flavor.vanilla
    @State private var size = CGSize(width: 100, height: 24)
    private let spacing: CGFloat = 6

    var body: some View {
      VStack(alignment: .leading, spacing: spacing) {
        Text("\(document.title), \(document.created.timeIntervalSince1970)")
          .font(.system(size: CGFloat(14)))
        TextField("Title", text: $document.title)
          .frame(width: size.width, height: size.height)
        Picker("Flavor", selection: $flavor) {
          ForEach(Flavor.allCases) { Text($0.rawValue).tag($0) }
        }
        Menu("Size") {
          Button("Wider") { size.width += 10 }
          Button("Reset") { size = CGSize(width: 100, height: 24) }
        }
        Button("Clear") { document.title = "" }
        Library()
      }
      .padding(CGFloat(8))
    }
  }

  @main
  struct DemoApp: App {
    @State private var document = Document()

    var body: some Scene {
      WindowGroup("Demo") {
        ContentView(document: document)
      }
      .defaultSize(CGSize(width: 640, height: 480))
      WindowGroup("About", id: "about") {
        Text("Demo")
      }
      .defaultSize(width: 240, height: 120)
    }
  }
  """#

/// A package named Consumer that depends on this library by a version.
private struct Consumer {
  let root: URL

  func write(_ text: String, to name: String) throws {
    try text.write(
      to: root.appending(path: "Sources/Consumer/\(name)"), atomically: true, encoding: .utf8)
  }

  /// Runs SwiftPM in the package by the script that comes with the library, and returns what it printed.
  func swift(_ arguments: String..., environment: [String: String] = [:]) async throws -> String {
    let script = root.appending(path: ".build/checkouts/portable-swiftui/scripts/with-impeller.sh")
    return try await Command(
      "/usr/bin/env", withoutTheGatesImpeller + [script.path, "swift"] + arguments,
      environment: environment, in: root
    )
    .output(within: .seconds(300))
  }
}

/// Leaves out the gate's own way to Impeller, which a stranger has not.
private let withoutTheGatesImpeller = ["-u", "PKG_CONFIG_PATH"]

/// Makes the package, resolved, for as long as `body` takes. The library's checkout in it holds only what git does.
private func withConsumer(
  products: [String], sources: [String: String], _ body: (Consumer) async throws -> Void
) async throws {
  let root = FileManager.default.temporaryDirectory.appending(
    path: "consumer-\(UUID().uuidString)")
  do {
    try await body(makeConsumer(at: root, products: products, sources: sources))
  } catch {
    // What failed is the test's to tell; that the folder stays too is said beside it.
    do { try FileManager.default.removeItem(at: root) } catch {
      print("\(root.path) was left behind: \(error)")
    }
    throw error
  }
  try FileManager.default.removeItem(at: root)
}

private func makeConsumer(
  at root: URL, products: [String], sources: [String: String]
) async throws -> Consumer {
  let files = FileManager.default
  try files.createDirectory(
    at: root.appending(path: "Sources/Consumer"), withIntermediateDirectories: true)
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
  let dependencies = products.map { ".product(name: \"\($0)\", package: \"portable-swiftui\")" }
  let manifest = """
    // swift-tools-version: 6.2
    import PackageDescription

    let package = Package(
      name: "consumer",
      dependencies: [.package(url: "\(library.absoluteString)", exact: "1.0.0")],
      targets: [
        .executableTarget(
          name: "Consumer", dependencies: [\(dependencies.joined(separator: ", "))])
      ])
    """
  try manifest.write(to: root.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
  let consumer = Consumer(root: root)
  for (name, text) in sources { try consumer.write(text, to: name) }
  _ = try await Command(
    "/usr/bin/env", withoutTheGatesImpeller + ["swift", "package", "resolve"], in: root
  )
  .output(within: .seconds(120))
  // What this checkout has fetched already, so that a run of the tests needs no network; the script checks its stamp.
  let fetched = repository.appending(path: ".impeller")
  if files.fileExists(atPath: fetched.path) {
    try files.copyItem(
      at: fetched, to: root.appending(path: ".build/checkouts/portable-swiftui/.impeller"))
  }
  return consumer
}
