import SwiftOneUI
import Testing

@Suite struct ViewBuilderAndStructureTests {
  private struct LabelLeaf: View {
    let text: String
    var body: some View {
      EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(text)
    }
  }

  private struct RowItem: Identifiable, Hashable, Sendable {
    let id: Int
    var title: String
  }

  private struct StatefulRow: View {
    let title: String
    let register: @MainActor (String, Binding<Int>) -> Void
    @State private var count = 0

    var body: some View {
      register(title, $count)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(title)
        .accessibilityValue("\(count)")
    }
  }

  private struct EmptyBuilderView: View {
    var body: some View {}
  }

  private struct TwelveChildrenView: View {
    var body: some View {
      LabelLeaf(text: "01")
      LabelLeaf(text: "02")
      LabelLeaf(text: "03")
      LabelLeaf(text: "04")
      LabelLeaf(text: "05")
      LabelLeaf(text: "06")
      LabelLeaf(text: "07")
      LabelLeaf(text: "08")
      LabelLeaf(text: "09")
      LabelLeaf(text: "10")
      LabelLeaf(text: "11")
      LabelLeaf(text: "12")
    }
  }

  private struct ConditionalSwitchView: View {
    enum Mode { case first, second, third }
    let mode: Mode
    let showOptional: Bool

    var body: some View {
      switch mode {
      case .first:
        LabelLeaf(text: "branch-first")
      case .second:
        LabelLeaf(text: "branch-second")
      case .third:
        LabelLeaf(text: "branch-third")
      }
      if showOptional {
        LabelLeaf(text: "optional-present")
      }
    }
  }

  private struct GroupedView: View {
    var body: some View {
      Group {
        LabelLeaf(text: "alpha")
        Group {
          LabelLeaf(text: "beta")
          LabelLeaf(text: "gamma")
        }
      }
    }
  }

  private struct PrefixModifier: ViewModifier {
    let prefix: String
    @State private var revision = 1
    let captureBump: @MainActor (@MainActor @escaping () -> Void) -> Void

    func body(content: Content) -> some View {
      captureBump { revision += 1 }
      return
        content
        .accessibilityLabel("\(prefix)-\(revision)")
    }
  }

  @Test @MainActor
  func `empty and variadic parameter-pack ViewBuilder blocks compose beyond ten children`()
    throws
  {
    let graph = ViewGraph()
    let emptySurface = graph.addSurface(EmptyBuilderView())
    let emptyTree = try #require(graph.accessibilityTree(for: emptySurface))
    #expect(emptyTree.info.role == .window)
    #expect(emptyTree.children.isEmpty)

    let twelveSurface = graph.addSurface(TwelveChildrenView())
    let twelveTree = try #require(graph.accessibilityTree(for: twelveSurface))
    #expect(
      twelveTree.children.map(\.info.label) == [
        "01", "02", "03", "04", "05", "06", "07", "08", "09", "10", "11", "12",
      ])
  }

  @Test @MainActor
  func `conditional branches, optional views, and nested Groups reconcile cleanly`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ConditionalSwitchView(mode: .first, showOptional: false))
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.label) == [
        "branch-first"
      ])

    graph.updateSurface(surface, with: ConditionalSwitchView(mode: .second, showOptional: true))
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.label) == [
        "branch-second", "optional-present",
      ])

    graph.updateSurface(surface, with: ConditionalSwitchView(mode: .third, showOptional: false))
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.label) == [
        "branch-third"
      ])

    let groupSurface = graph.addSurface(GroupedView())
    #expect(
      try #require(graph.accessibilityTree(for: groupSurface)).children.map(\.info.label) == [
        "alpha", "beta", "gamma",
      ])
  }

  @Test @MainActor func `ForEach preserves state across reorder and resets state on removal`()
    throws
  {
    let graph = ViewGraph()
    var bindings: [String: Binding<Int>] = [:]
    let register: @MainActor (String, Binding<Int>) -> Void = { title, binding in
      bindings[title] = binding
    }

    let initial = [
      RowItem(id: 1, title: "A"),
      RowItem(id: 2, title: "B"),
      RowItem(id: 3, title: "C"),
    ]
    let surface = graph.addSurface(
      ForEach(initial) { item in
        StatefulRow(title: item.title, register: register)
      })

    try #require(bindings["A"]).wrappedValue = 10
    try #require(bindings["B"]).wrappedValue = 20
    try #require(bindings["C"]).wrappedValue = 30
    #expect(graph.update() == [surface])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.value) == [
        "10", "20", "30",
      ])

    // Reorder [C, A, B] and insert D: state follows each ID.
    let reordered = [
      RowItem(id: 3, title: "C"),
      RowItem(id: 1, title: "A"),
      RowItem(id: 4, title: "D"),
      RowItem(id: 2, title: "B"),
    ]
    graph.updateSurface(
      surface,
      with: ForEach(reordered) { item in
        StatefulRow(title: item.title, register: register)
      })
    let afterReorder = try #require(graph.accessibilityTree(for: surface)).children
    #expect(afterReorder.map(\.info.label) == ["C", "A", "D", "B"])
    #expect(afterReorder.map(\.info.value) == ["30", "10", "0", "20"])

    // Delete B and re-insert B: its state resets to 0.
    let withoutB = [RowItem(id: 3, title: "C"), RowItem(id: 1, title: "A")]
    graph.updateSurface(
      surface,
      with: ForEach(withoutB) { item in
        StatefulRow(title: item.title, register: register)
      })
    let withFreshB = [
      RowItem(id: 3, title: "C"),
      RowItem(id: 1, title: "A"),
      RowItem(id: 2, title: "B"),
    ]
    graph.updateSurface(
      surface,
      with: ForEach(withFreshB) { item in
        StatefulRow(title: item.title, register: register)
      })
    let afterReinsert = try #require(graph.accessibilityTree(for: surface)).children
    #expect(afterReinsert.map(\.info.value) == ["30", "10", "0"])
  }

  @Test @MainActor func `ForEach handles keypath IDs, ranges, and duplicate IDs deterministically`()
    throws
  {
    let graph = ViewGraph()
    var disappearLabels: [String] = []
    let duplicates = [
      RowItem(id: 7, title: "dup-first"),
      RowItem(id: 7, title: "dup-second"),
    ]
    let surface = graph.addSurface(
      ForEach(duplicates, id: \.id) { item in
        LabelLeaf(text: item.title)
          .onDisappear { disappearLabels.append(item.title) }
      })
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.label) == [
        "dup-first", "dup-second",
      ])

    // Removing the second duplicate unmounts only occurrence 1.
    graph.updateSurface(
      surface,
      with: ForEach([RowItem(id: 7, title: "dup-first")], id: \.id) { item in
        LabelLeaf(text: item.title)
          .onDisappear { disappearLabels.append(item.title) }
      })
    #expect(disappearLabels == ["dup-second"])

    let rangeSurface = graph.addSurface(
      ForEach(0..<3) { idx in
        LabelLeaf(text: "r-\(idx)")
      })
    #expect(
      try #require(graph.accessibilityTree(for: rangeSurface)).children.map(\.info.label) == [
        "r-0", "r-1", "r-2",
      ])
  }

  @Test @MainActor func `ViewModifier owns its own State and transforms its content`() throws {
    let graph = ViewGraph()
    var bump: (@MainActor () -> Void)?
    let surface = graph.addSurface(
      EmptyView()
        .accessibilityRole(.button)
        .modifier(PrefixModifier(prefix: "save") { bump = $0 }))

    let initial = try #require(graph.accessibilityTree(for: surface))
    #expect(initial.children.count == 1)
    #expect(initial.children[0].info.role == .button)
    #expect(initial.children[0].info.label == "save-1")

    let invokeBump = try #require(bump)
    invokeBump()
    #expect(graph.update() == [surface])
    let updated = try #require(graph.accessibilityTree(for: surface))
    #expect(updated.children[0].info.label == "save-2")
  }

  @Test func `Color supports SwiftUI opacity initializer, constants, and alpha compatibility`() {
    let byOpacity = Color(red: 0.2, green: 0.4, blue: 0.6, opacity: 0.5)
    let byAlpha = Color(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)
    #expect(byOpacity == byAlpha)
    #expect(byOpacity.opacity == 0.5)
    #expect(byOpacity.alpha == 0.5)

    let defaultOpaque = Color(red: 0.1, green: 0.2, blue: 0.3)
    #expect(defaultOpaque.opacity == 1)

    let halved = byOpacity.opacity(0.5)
    #expect(halved.opacity == 0.25)

    #expect(Color.clear.opacity == 0)
    #expect(Color.black == Color(red: 0, green: 0, blue: 0))
    #expect(Color.white == Color(red: 1, green: 1, blue: 1))
    #expect(Color.red != Color.green)
    #expect(Color.green != Color.blue)
    #expect(Color.primary.opacity > Color.secondary.opacity)
  }
}
