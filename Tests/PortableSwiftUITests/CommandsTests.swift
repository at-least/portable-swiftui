import PortableSwiftUI
import Testing

private struct Item: View {
  let name: String
  var body: some View {
    EmptyView().accessibilityRole(.staticText).accessibilityLabel(name)
  }
}

@MainActor
private func shown(_ descriptor: CommandMenuDescriptor) -> [String] {
  func collect(_ node: AccessibilityNode) -> [String] {
    [node.info.label].filter { !$0.isEmpty } + node.children.flatMap(collect)
  }
  let graph = ViewGraph()
  let content = descriptor.content
  let surface = graph.addSurface(content)
  return graph.accessibilityTree(for: surface).map(collect) ?? []
}

private struct ViewMenu: Commands {
  var body: some Commands {
    CommandMenu("View") { Item(name: "zoom") }
    SidebarCommands()
  }
}

private struct Conditions: Commands {
  var hasFirst: Bool
  var other: Bool

  var body: some Commands {
    if hasFirst {
      CommandMenu("First") {}
    }
    if other {
      CommandMenu("Other") {}
    } else {
      CommandMenu("Else") {}
    }
  }
}

private struct CommandsApp: App {
  var body: some Scene {
    WindowGroup("Main") { Item(name: "main") }
      .commands { CommandMenu("Inner") {} }
      .commands { CommandMenu("Outer") {} }
    Settings { Item(name: "settings") }
      .commands { CommandMenu("Settings") {} }
  }
}

@MainActor
struct CommandsTests {
  @Test func anEmptyBlockDeclaresNothing() {
    @CommandsBuilder func commands() -> some Commands {}
    #expect(resolveCommands(from: commands()).isEmpty)
    #expect(resolveCommands(from: EmptyCommands()).isEmpty)
  }

  @Test func aSingleMenuKeepsItsNameAndContent() throws {
    @CommandsBuilder func commands() -> some Commands {
      CommandMenu("Tools") { Item(name: "run") }
    }
    let menus = resolveCommands(from: commands())
    #expect(menus.map(\.target) == [.menu("Tools")])
    #expect(shown(try #require(menus.first)) == ["run"])
  }

  @Test func eachGroupSaysWhereItGoesInDeclarationOrder() {
    @CommandsBuilder func commands() -> some Commands {
      CommandGroup(replacing: .newItem) { Item(name: "new") }
      CommandGroup(before: .help) { Item(name: "before") }
      CommandGroup(after: .pasteboard) { Item(name: "after") }
    }
    let groups = resolveCommands(from: commands())
    #expect(groups.map(\.target) == [.replacing(.newItem), .before(.help), .after(.pasteboard)])
    #expect(groups.flatMap(shown) == ["new", "before", "after"])
  }

  @Test func commandsOfOnesOwnResolveThroughTheirBodyWithSidebarCommands() {
    let resolved = resolveCommands(from: ViewMenu())
    #expect(resolved.map(\.target) == [.menu("View"), .after(.sidebar)])
    #expect(resolved.flatMap(shown) == ["zoom"])
  }

  @Test(arguments: [
    (true, true, ["First", "Other"]), (false, false, ["Else"]),
  ])
  func aConditionDeclaresTheCommandsOfItsBranch(hasFirst: Bool, other: Bool, names: [String]) {
    let resolved = resolveCommands(from: Conditions(hasFirst: hasFirst, other: other))
    #expect(resolved.map(\.target) == names.map { .menu($0) })
  }

  @Test func theCommandsOfScenesResolveInDeclarationOrderAndOpenNoWindowOfTheirOwn() {
    let app = CommandsApp()
    #expect(
      resolveCommands(from: app).map(\.target)
        == [.menu("Inner"), .menu("Outer"), .menu("Settings")])
    #expect(resolveWindowScenes(from: app).map(\.title) == ["Main"])
  }
}
