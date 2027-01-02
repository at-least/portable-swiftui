import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// A label's title that reads the environment, which traps where it is evaluated outside a `ViewGraph`.
@MainActor
private struct EnvironmentTitle: View {
  @Environment(\.isEnabled) private var isEnabled

  var body: some View { Text(isEnabled ? "Enabled title" : "Disabled title") }
}

/// A view among a picker's content that reads the environment.
@MainActor
private struct EnvironmentOptions: View {
  @Environment(\.isEnabled) private var isEnabled

  var body: some View { Text("Inside").tag(isEnabled ? 2 : 3) }
}

private func texts(in ops: [DrawOp]) -> [String] {
  ops.compactMap { if case .text(let string, _, _, _) = $0 { string } else { nil } }
}

private func allLabels(_ node: AccessibilityNode) -> [String] {
  [node.info.label] + node.children.flatMap(allLabels)
}

@MainActor
struct LabelTagFixTests {
  private let canvas = Size(width: 300, height: 200)

  @Test func `a Label whose title reads the environment mounts in each built-in style`() {
    let graph = ViewGraph()
    for style in [0, 1, 2, 3] {
      let label = Label {
        EnvironmentTitle()
      } icon: {
        Image(systemName: "clock")
      }
      let surface =
        switch style {
        case 0: graph.addSurface(label)
        case 1: graph.addSurface(label.labelStyle(.titleOnly))
        case 2: graph.addSurface(label.labelStyle(.titleAndIcon))
        default: graph.addSurface(label.labelStyle(.iconOnly))
        }
      let drawn = texts(in: graph.render(surface: surface, in: canvas))
      #expect(drawn == (style == 3 ? [] : ["Enabled title"]), "style \(style)")
    }
  }

  @Test func `a Label is named by its title as an option and in a button's label`() {
    let label = Label("Date", systemImage: "clock")
    #expect(label.optionTitle() == "Date")
    #expect(label.tag(1).taggedOptions().map(\.title) == ["Date"])
  }

  @Test func `a tagged Label is an option of a Picker, named by its title`() throws {
    var selection = 1
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Picker("Sort", selection: Binding(get: { selection }, set: { selection = $0 })) {
        Label("Date", systemImage: "clock").tag(1)
        Label("Name", systemImage: "doc").tag(2)
      }
      .pickerStyle(.segmented))
    let drawn = texts(in: graph.render(surface: surface, in: canvas))
    #expect(drawn.contains("Date"))
    #expect(drawn.contains("Name"))
  }

  @Test func `a Button labelled by a Label is a Menu item named by its title`() throws {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Menu("Actions") {
        Button {
        } label: {
          Label("Delete", systemImage: "trash")
        }
      })
    _ = graph.render(surface: surface, in: canvas)
    _ = graph.sendKey(surface: surface, .tab)
    _ = graph.sendKey(surface: surface, .space)
    _ = graph.render(surface: surface, in: canvas)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(allLabels(tree).contains("Delete"))
  }

  @Test func `a view reading the environment is not evaluated to look for options`() {
    #expect(EnvironmentOptions().taggedOptions().isEmpty)
    #expect(EnvironmentOptions().optionTitle() == "")
  }
}
