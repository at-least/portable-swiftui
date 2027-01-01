import Foundation
import TestSupport
import Testing

@Suite struct TypeCheckBudgetTests {
  /// Pre-set type-check time budget for a realistic multi-level `@ViewBuilder` hierarchy using
  /// parameter-pack `TupleView`, `ForEach`, `ConditionalView`, `Group`, `@State`, `@Binding`,
  /// `@Bindable`, `@Environment`, `ViewModifier`, and lifecycle/accessibility modifiers.
  private static let typeCheckBudget: Duration = .seconds(5)

  private struct MissingModuleError: Error, CustomStringConvertible {
    let description: String
  }

  /// Locates the directory holding `PortableSwiftUI.swiftmodule` built by this test run.
  private func portableSwiftUIModulesDirectory() throws -> URL {
    let binary = URL(filePath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let binaryDir = binary.deletingLastPathComponent()
    let parentDir = binaryDir.deletingLastPathComponent()
    let candidates = [
      binaryDir,
      binaryDir.appending(path: "Modules"),
      parentDir,
      parentDir.appending(path: "Modules"),
    ]
    for candidate in candidates
    where FileManager.default.fileExists(
      atPath: candidate.appending(path: "PortableSwiftUI.swiftmodule").path)
    {
      return candidate
    }
    throw MissingModuleError(
      description:
        "PortableSwiftUI.swiftmodule not found near test binary \(binary.path) (checked \(candidates.map(\.path)))"
    )
  }

  @Test func `multi-level ViewBuilder hierarchy type-checks within budget`() async throws {
    let modules = try portableSwiftUIModulesDirectory()
    let files = FileManager.default
    let dir = files.temporaryDirectory.appending(path: "typecheck-budget-\(UUID().uuidString)")
    try files.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { #expect(throws: Never.self) { try files.removeItem(at: dir) } }

    let fixture = dir.appending(path: "RealisticHierarchy.swift")
    let source = """
      import Observation
      import PortableSwiftUI

      private struct AccentKey: EnvironmentKey {
        static let defaultValue = Color.blue
      }

      extension EnvironmentValues {
        var accent: Color {
          get { self[AccentKey.self] }
          set { self[AccentKey.self] = newValue }
        }
      }

      @Observable
      @MainActor
      final class DocumentModel {
        var title = "Untitled"
        var filter = ""
        var selectedIndex = 0
        var items: [Item] = []

        struct Item: Identifiable, Hashable, Sendable {
          let id: Int
          var name: String
          var isPinned: Bool
        }
      }

      struct CardModifier: ViewModifier {
        let label: String
        @Environment(\\.appearsActive) private var appearsActive

        func body(content: Content) -> some View {
          content
            .accessibilityRole(.group)
            .accessibilityLabel(appearsActive ? label : "\\(label) (inactive)")
        }
      }

      struct RowView: View, Equatable {
        let item: DocumentModel.Item
        let isSelected: Bool
        @State private var expanded = false

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
          lhs.item == rhs.item && lhs.isSelected == rhs.isSelected
        }

        var body: some View {
          Group {
            EmptyView()
              .accessibilityRole(.button)
              .accessibilityLabel(item.name)
              .accessibilityValue(isSelected ? "selected" : "idle")
              .accessibilityActions([.press, .focus])
            if expanded {
              EmptyView()
                .accessibilityRole(.staticText)
                .accessibilityLabel("details")
            }
          }
          .id(item.id)
          .onAppear {}
          .onDisappear {}
        }
      }

      struct DetailPanel: View {
        @Bindable var model: DocumentModel
        @Binding var showInspector: Bool
        @Environment(\\.accent) private var accent

        var body: some View {
          Group {
            EmptyView()
              .accessibilityRole(.textField)
              .accessibilityLabel("title")
              .accessibilityValue(model.title)
            if showInspector {
              EmptyView()
                .accessibilityRole(.staticText)
                .accessibilityLabel("inspector")
                .accessibilityValue("\\(accent.opacity)")
            } else {
              EmptyView()
            }
            ForEach(0..<4) { index in
              EmptyView()
                .accessibilityRole(.staticText)
                .accessibilityLabel("metric-\\(index)")
            }
          }
          .onChange(of: model.title, initial: false) { _, _ in }
          .task(id: model.selectedIndex) {}
        }
      }

      struct WorkspaceView: View {
        @State private var showInspector = true
        @State private var mode = 0
        let model: DocumentModel

        var body: some View {
          Group {
            EmptyView().accessibilityLabel("toolbar-1")
            EmptyView().accessibilityLabel("toolbar-2")
            EmptyView().accessibilityLabel("toolbar-3")
            EmptyView().accessibilityLabel("toolbar-4")
            EmptyView().accessibilityLabel("toolbar-5")
            EmptyView().accessibilityLabel("toolbar-6")
            EmptyView().accessibilityLabel("toolbar-7")
            EmptyView().accessibilityLabel("toolbar-8")
            switch mode {
            case 0:
              ForEach(model.items) { item in
                RowView(item: item, isSelected: item.id == model.selectedIndex)
                  .equatable()
              }
            case 1:
              DetailPanel(model: model, showInspector: $showInspector)
            default:
              EmptyView()
            }
            DetailPanel(model: model, showInspector: $showInspector)
              .modifier(CardModifier(label: "Detail"))
              .environment(\\.accent, Color(red: 0.1, green: 0.5, blue: 0.9, opacity: 0.8))
              .disabled(false)
          }
          .environment(\\.appearsActive, true)
        }
      }
      """
    try source.write(to: fixture, atomically: true, encoding: .utf8)

    let clock = ContinuousClock()
    let start = clock.now
    _ = try await Command(
      "/usr/bin/env",
      ["swiftc", "-typecheck", "-swift-version", "6", "-I", modules.path, fixture.path],
      in: dir
    ).output(within: .seconds(30))
    let elapsed = start.duration(to: clock.now)

    let ms =
      Double(elapsed.components.seconds) * 1_000
      + Double(elapsed.components.attoseconds) / 1e15
    print("TypeCheckBudgetTests: swiftc -typecheck elapsed = \(ms) ms (budget = 5000 ms)")
    #expect(elapsed < Self.typeCheckBudget)
  }

  @Test func `unavailable legacy SwiftUI declarations fail type-checking with migration guidance`()
    async throws
  {
    let modules = try portableSwiftUIModulesDirectory()
    let files = FileManager.default
    let dir = files.temporaryDirectory.appending(
      path: "unavailable-guardrails-\(UUID().uuidString)")
    try files.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { #expect(throws: Never.self) { try files.removeItem(at: dir) } }

    let cases: [(name: String, snippet: String, expectedFragment: String)] = [
      (
        "ObservableObject",
        "import PortableSwiftUI\nfinal class M: ObservableObject {}",
        "@Observable"
      ),
      (
        "StateObject",
        "import PortableSwiftUI\nfinal class M {}\n@MainActor struct V: View { @StateObject var m = M(); var body: some View { EmptyView() } }",
        "@State"
      ),
      (
        "ObservedObject",
        "import PortableSwiftUI\nfinal class M {}\n@MainActor struct V: View { @ObservedObject var m: M; var body: some View { EmptyView() } }",
        "@Bindable"
      ),
      (
        "Published",
        "import PortableSwiftUI\nfinal class M { @Published var x = 0 }",
        "@Observable"
      ),
      (
        "EnvironmentObject",
        "import PortableSwiftUI\nfinal class M {}\n@MainActor struct V: View { @EnvironmentObject var m: M; var body: some View { EmptyView() } }",
        "@Environment"
      ),
      (
        "NavigationView",
        "import PortableSwiftUI\n@MainActor func f() -> some View { NavigationView { EmptyView() } }",
        "NavigationView"
      ),
      (
        "foregroundColor",
        "import PortableSwiftUI\n@MainActor func f() -> some View { EmptyView().foregroundColor(.red) }",
        "foregroundStyle"
      ),
      (
        "cornerRadius",
        "import PortableSwiftUI\n@MainActor func f() -> some View { EmptyView().cornerRadius(8) }",
        "clipShape"
      ),
      (
        "glassEffect",
        "import PortableSwiftUI\n@MainActor func f() -> some View { EmptyView().glassEffect() }",
        "Sequoia"
      ),
      (
        "environmentObject",
        "import PortableSwiftUI\nfinal class M {}\n@MainActor func f(_ m: M) -> some View { EmptyView().environmentObject(m) }",
        ".environment(_:)"
      ),
    ]

    for entry in cases {
      let file = dir.appending(path: "\(entry.name).swift")
      try entry.snippet.write(to: file, atomically: true, encoding: .utf8)
      do {
        _ = try await Command(
          "/usr/bin/env",
          ["swiftc", "-typecheck", "-swift-version", "6", "-I", modules.path, file.path],
          in: dir
        ).output(within: .seconds(30))
        Issue.record("\(entry.name) unexpectedly passed type-checking")
      } catch let error as CommandError {
        #expect(
          error.description.contains(entry.expectedFragment),
          "\(entry.name) error did not contain \(entry.expectedFragment): \(error.description)")
      }
    }
  }
}
