import Observation
import PortableSwiftUI
import Synchronization
import Testing

@Suite struct StateAndBindingTests {
  private struct Profile: Equatable {
    var name: String
    var age: Int
  }

  @Observable
  @MainActor
  fileprivate final class EditableModel {
    var title: String
    init(title: String) {
      self.title = title
    }
  }

  private struct CounterView: View {
    let tag: String
    let onMountBinding: @MainActor (Binding<Int>) -> Void
    @State private var count = 0

    var body: some View {
      onMountBinding($count)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(tag)
        .accessibilityValue("\(count)")
    }
  }

  private struct BranchHost: View {
    let useFirst: Bool
    let onMountBinding: @MainActor (Binding<Int>) -> Void

    var body: some View {
      if useFirst {
        CounterView(tag: "first", onMountBinding: onMountBinding)
      } else {
        CounterView(tag: "second", onMountBinding: onMountBinding)
      }
    }
  }

  private struct IDHost: View {
    let explicitID: Int
    let onMountBinding: @MainActor (Binding<Int>) -> Void

    var body: some View {
      CounterView(tag: "identified", onMountBinding: onMountBinding)
        .id(explicitID)
    }
  }

  private struct OptionalStateView: View {
    @State private var selected: Int?
    let onBinding: @MainActor (Binding<Int?>) -> Void

    var body: some View {
      onBinding($selected)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel("opt")
        .accessibilityValue(selected.map(String.init) ?? "none")
    }
  }

  private struct CustomCounterProperty: DynamicProperty {
    @State var value = 5
  }

  private struct DynamicPropertyHost: View {
    @State private var parentFlag = false
    var nested = CustomCounterProperty()
    let onBindings: @MainActor (Binding<Bool>, Binding<Int>) -> Void

    var body: some View {
      onBindings($parentFlag, nested.$value)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel("\(parentFlag)-\(nested.value)")
    }
  }

  private struct ChildWithState: View {
    let onBinding: @MainActor (Binding<Int>) -> Void
    @State private var childValue = 100

    var body: some View {
      onBinding($childValue)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel("child")
        .accessibilityValue("\(childValue)")
    }
  }

  private struct ParentHoldingChildViewProperty: View {
    @State private var parentValue = 1
    let child: ChildWithState
    let onParentBinding: @MainActor (Binding<Int>) -> Void

    var body: some View {
      onParentBinding($parentValue)
      return Group {
        EmptyView()
          .accessibilityRole(.staticText)
          .accessibilityLabel("parent")
          .accessibilityValue("\(parentValue)")
        child
      }
    }
  }

  private struct BindableEditorView: View {
    @Bindable var model: EditableModel
    let onTitleBinding: @MainActor (Binding<String>) -> Void

    var body: some View {
      onTitleBinding($model.title)
      return EmptyView()
        .accessibilityRole(.textField)
        .accessibilityLabel("title")
        .accessibilityValue(model.title)
    }
  }

  private struct UnmountedStateProbe: View {
    @State var count = 0
    var body: some View { EmptyView() }
  }

  private struct UnmountedEnvironmentProbe: View {
    @Environment(\.appearsActive) var appearsActive
    var body: some View { EmptyView() }
  }

  @Test @MainActor
  func `State persists across parent rebuilds and resets on branch flip or id change`()
    throws
  {
    let wakes = Mutex(0)
    let graph = ViewGraph {
      wakes.withLock { $0 += 1 }
    }
    var activeBinding: Binding<Int>?
    let surface = graph.addSurface(
      BranchHost(useFirst: true) { activeBinding = $0 })

    try #require(activeBinding).wrappedValue = 7
    #expect(wakes.withLock { $0 } == 1)
    #expect(graph.update() == [surface])
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "7")

    // Parent rebuild with same branch preserves State.
    graph.updateSurface(surface, with: BranchHost(useFirst: true) { activeBinding = $0 })
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "7")

    // Branch flip resets State.
    graph.updateSurface(surface, with: BranchHost(useFirst: false) { activeBinding = $0 })
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "0")

    // Explicit .id(...) preserves State while equal and resets when changed.
    let idSurface = graph.addSurface(IDHost(explicitID: 1) { activeBinding = $0 })
    try #require(activeBinding).wrappedValue = 42
    #expect(graph.update() == [idSurface])
    #expect(try #require(graph.accessibilityTree(for: idSurface)).children[0].info.value == "42")

    graph.updateSurface(idSurface, with: IDHost(explicitID: 1) { activeBinding = $0 })
    #expect(try #require(graph.accessibilityTree(for: idSurface)).children[0].info.value == "42")

    graph.updateSurface(idSurface, with: IDHost(explicitID: 2) { activeBinding = $0 })
    #expect(try #require(graph.accessibilityTree(for: idSurface)).children[0].info.value == "0")
  }

  @Test @MainActor
  func `State nil-literal init, custom DynamicProperty, and child View isolation work`()
    throws
  {
    let graph = ViewGraph()
    var optBinding: Binding<Int?>?
    let optSurface = graph.addSurface(OptionalStateView { optBinding = $0 })
    #expect(try #require(graph.accessibilityTree(for: optSurface)).children[0].info.value == "none")
    try #require(optBinding).wrappedValue = 9
    #expect(graph.update() == [optSurface])
    #expect(try #require(graph.accessibilityTree(for: optSurface)).children[0].info.value == "9")

    var flagBinding: Binding<Bool>?
    var customBinding: Binding<Int>?
    let customSurface = graph.addSurface(
      DynamicPropertyHost { flag, nested in
        flagBinding = flag
        customBinding = nested
      })
    #expect(
      try #require(graph.accessibilityTree(for: customSurface)).children[0].info.label == "false-5")
    try #require(flagBinding).wrappedValue = true
    try #require(customBinding).wrappedValue = 12
    #expect(graph.update() == [customSurface])
    #expect(
      try #require(graph.accessibilityTree(for: customSurface)).children[0].info.label == "true-12")

    // Parent holding a child View struct does not steal the child's State slot.
    var parentBinding: Binding<Int>?
    var childBinding: Binding<Int>?
    let nestedSurface = graph.addSurface(
      ParentHoldingChildViewProperty(
        child: ChildWithState { childBinding = $0 },
        onParentBinding: { parentBinding = $0 }))
    try #require(parentBinding).wrappedValue = 2
    try #require(childBinding).wrappedValue = 200
    #expect(graph.update() == [nestedSurface])
    let children = try #require(graph.accessibilityTree(for: nestedSurface)).children
    #expect(children.map(\.info.value) == ["2", "200"])
  }

  @Test @MainActor
  func `Binding dynamicMemberLookup, constant, and Bindable project and propagate updates`()
    throws
  {
    var profile = Profile(name: "Ada", age: 30)
    let profileBinding = Binding(get: { profile }, set: { profile = $0 })
    let nameBinding = profileBinding.name
    #expect(nameBinding.wrappedValue == "Ada")
    nameBinding.wrappedValue = "Grace"
    #expect(profile.name == "Grace")
    #expect(profile.age == 30)

    let constant = Binding.constant(123)
    constant.wrappedValue = 999
    #expect(constant.wrappedValue == 123)

    let wakes = Mutex(0)
    let graph = ViewGraph { wakes.withLock { $0 += 1 } }
    let model = EditableModel(title: "Draft")
    var titleBinding: Binding<String>?
    let surface = graph.addSurface(BindableEditorView(model: model) { titleBinding = $0 })
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "Draft")

    try #require(titleBinding).wrappedValue = "Published"
    #expect(model.title == "Published")
    #expect(wakes.withLock { $0 } >= 1)
    #expect(graph.update() == [surface])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "Published")
  }

  @Test func `reading State before mount traps loudly`() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let probe = UnmountedStateProbe()
        _ = probe.count
      }
    }
  }

  @Test func `writing State before mount traps loudly`() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let probe = UnmountedStateProbe()
        probe.count = 1
      }
    }
  }

  @Test func `projecting State binding before mount traps loudly`() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let probe = UnmountedStateProbe()
        _ = probe.$count
      }
    }
  }

  @Test func `reading Environment before mount traps loudly`() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let probe = UnmountedEnvironmentProbe()
        _ = probe.appearsActive
      }
    }
  }
}
