import Observation
import PortableSwiftUI
import Testing

@Suite struct ViewGraphLifecycleAndScopeTests {
  @Observable
  @MainActor
  fileprivate final class ScopeModel {
    var factor = 1
  }

  @MainActor
  private final class Counters {
    var rebuilds = 0
  }

  private struct EquatableChild: View, Equatable {
    let title: String
    let counters: Counters
    let model: ScopeModel
    let onBinding: @MainActor (Binding<Int>) -> Void
    @State private var localCount = 0
    @Environment(\.appearsActive) private var appearsActive

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.title == rhs.title
    }

    var body: some View {
      counters.rebuilds += 1
      onBinding($localCount)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(title)
        .accessibilityValue("\(localCount)|\(model.factor)|\(appearsActive)")
    }
  }

  private struct NonEquatableChild: View {
    let title: String
    let counters: Counters
    let onBinding: @MainActor (Binding<Int>) -> Void
    @State private var localCount = 0

    var body: some View {
      counters.rebuilds += 1
      onBinding($localCount)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(title)
        .accessibilityValue("\(localCount)")
    }
  }

  private struct ScopeParent: View {
    let tick: Int
    let childTitle: String
    let active: Bool
    let equatableCounters: Counters
    let nonEquatableCounters: Counters
    let model: ScopeModel
    let onEquatableBinding: @MainActor (Binding<Int>) -> Void
    let onNonEquatableBinding: @MainActor (Binding<Int>) -> Void

    var body: some View {
      EquatableChild(
        title: childTitle,
        counters: equatableCounters,
        model: model,
        onBinding: onEquatableBinding
      )
      .equatable()
      .environment(\.appearsActive, active)

      NonEquatableChild(
        title: childTitle,
        counters: nonEquatableCounters,
        onBinding: onNonEquatableBinding
      )
    }
  }

  private struct BranchLifecycleView: View {
    let showFirst: Bool
    let onEvent: @MainActor (String) -> Void

    var body: some View {
      if showFirst {
        EmptyView()
          .onAppear { onEvent("first-appear") }
          .onDisappear { onEvent("first-disappear") }
      } else {
        EmptyView()
          .onAppear { onEvent("second-appear") }
          .onDisappear { onEvent("second-disappear") }
      }
    }
  }

  private struct SurfaceCounterView: View {
    let name: String
    let onRebuild: @MainActor () -> Void
    let onBinding: @MainActor (Binding<Int>) -> Void
    let onDisappear: @MainActor () -> Void
    @State private var value = 0

    var body: some View {
      onRebuild()
      onBinding($value)
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(name)
        .accessibilityValue("\(value)")
        .onDisappear(perform: onDisappear)
    }
  }

  @Test @MainActor
  func
    `onAppear and onDisappear fire exact counts across mount, update, branch flip, id reset, and removeSurface`()
  {
    let graph = ViewGraph()
    var events: [String] = []

    let surface = graph.addSurface(BranchLifecycleView(showFirst: true) { events.append($0) })
    #expect(events == ["first-appear"])

    // Updating the same branch does not re-fire onAppear.
    graph.updateSurface(surface, with: BranchLifecycleView(showFirst: true) { events.append($0) })
    #expect(events == ["first-appear"])

    // Flipping branch unmounts first and mounts second.
    graph.updateSurface(surface, with: BranchLifecycleView(showFirst: false) { events.append($0) })
    #expect(events == ["first-appear", "first-disappear", "second-appear"])

    // Removing the surface fires onDisappear on the mounted branch.
    graph.removeSurface(surface)
    #expect(events == ["first-appear", "first-disappear", "second-appear", "second-disappear"])

    // .id(...) reset fires disappear then appear.
    events.removeAll()
    let idSurface = graph.addSurface(
      EmptyView()
        .onAppear { events.append("id-appear-1") }
        .onDisappear { events.append("id-disappear-1") }
        .id(1))
    #expect(events == ["id-appear-1"])

    graph.updateSurface(
      idSurface,
      with: EmptyView()
        .onAppear { events.append("id-appear-2") }
        .onDisappear { events.append("id-disappear-2") }
        .id(2))
    #expect(events == ["id-appear-1", "id-disappear-1", "id-appear-2"])

    graph.removeSurface(idSurface)
    #expect(events == ["id-appear-1", "id-disappear-1", "id-appear-2", "id-disappear-2"])
  }

  @Test @MainActor
  func `onChange fires with old and new values, honors initial flag, and skips equal updates`() {
    let graph = ViewGraph()
    var transitions: [String] = []
    var zeroArgCount = 0

    let surface = graph.addSurface(
      EmptyView()
        .onChange(of: 1, initial: false) { old, new in
          transitions.append("\(old)->\(new)")
        }
        .onChange(of: "a", initial: true) { old, new in
          transitions.append("init:\(old)->\(new)")
        }
        .onChange(of: 10, initial: false) {
          zeroArgCount += 1
        })
    #expect(transitions == ["init:a->a"])
    #expect(zeroArgCount == 0)

    // Equal values produce no callbacks.
    graph.updateSurface(
      surface,
      with: EmptyView()
        .onChange(of: 1, initial: false) { old, new in
          transitions.append("\(old)->\(new)")
        }
        .onChange(of: "a", initial: true) { old, new in
          transitions.append("init:\(old)->\(new)")
        }
        .onChange(of: 10, initial: false) {
          zeroArgCount += 1
        })
    #expect(transitions == ["init:a->a"])
    #expect(zeroArgCount == 0)

    // Changed values fire exact transitions.
    graph.updateSurface(
      surface,
      with: EmptyView()
        .onChange(of: 2, initial: false) { old, new in
          transitions.append("\(old)->\(new)")
        }
        .onChange(of: "b", initial: true) { old, new in
          transitions.append("init:\(old)->\(new)")
        }
        .onChange(of: 11, initial: false) {
          zeroArgCount += 1
        })
    #expect(transitions == ["init:a->a", "1->2", "init:a->b"])
    #expect(zeroArgCount == 1)
  }

  @Test @MainActor func `onChange takes nil for a value as any other`() {
    let graph = ViewGraph()
    var transitions: [String] = []
    func name(_ value: Int?) -> String { value.map { "\($0)" } ?? "nil" }
    func view(_ value: Int?, initial: Bool) -> some View {
      EmptyView().onChange(of: value, initial: initial) { old, new in
        transitions.append("\(name(old))->\(name(new))")
      }
    }

    let silent = graph.addSurface(view(1, initial: false))
    #expect(transitions == [])
    graph.updateSurface(silent, with: view(nil, initial: false))
    graph.updateSurface(silent, with: view(2, initial: false))
    #expect(transitions == ["1->nil", "nil->2"])

    transitions = []
    _ = graph.addSurface(view(nil, initial: true))
    #expect(transitions == ["nil->nil"])
  }

  @Test @MainActor func `task starts on mount with nil for an id`() async {
    let graph = ViewGraph()
    await confirmation { started in
      let (starts, start) = AsyncStream.makeStream(of: Void.self)
      let surface = graph.addSurface(
        EmptyView().task(id: Int?.none) {
          started()
          start.finish()
        })
      let deadline = Task {
        try? await Task.sleep(for: .seconds(5))
        start.finish()
      }
      for await _ in starts {}
      deadline.cancel()
      graph.removeSurface(surface)
    }
  }

  @Test @MainActor func `task starts on mount, restarts on id change, and cancels on unmount`()
    async
  {
    let graph = ViewGraph()
    var startedIDs: [Int] = []
    var cancelledIDs: [Int] = []

    let makeView: @MainActor (Int) -> TaskView<EmptyView, Int> = { taskID in
      EmptyView().task(id: taskID) {
        startedIDs.append(taskID)
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(5))
        }
        cancelledIDs.append(taskID)
      }
    }

    let surface = graph.addSurface(makeView(1))
    await Task.yield()
    try? await Task.sleep(for: .milliseconds(15))
    #expect(startedIDs == [1])
    #expect(cancelledIDs.isEmpty)

    // Same task ID does not cancel or restart.
    graph.updateSurface(surface, with: makeView(1))
    try? await Task.sleep(for: .milliseconds(15))
    #expect(startedIDs == [1])
    #expect(cancelledIDs.isEmpty)

    // New task ID cancels task 1 and starts task 2.
    graph.updateSurface(surface, with: makeView(2))
    try? await Task.sleep(for: .milliseconds(25))
    #expect(startedIDs == [1, 2])
    #expect(cancelledIDs == [1])

    // Unmounting cancels task 2.
    graph.removeSurface(surface)
    try? await Task.sleep(for: .milliseconds(25))
    #expect(cancelledIDs == [1, 2])
  }

  @Test @MainActor func `multi-surface ViewGraph updates and tears down surfaces independently`()
    throws
  {
    let graph = ViewGraph()
    var rebuildA = 0
    var rebuildB = 0
    var bindingA: Binding<Int>?
    var bindingB: Binding<Int>?
    var disappeared: [String] = []

    let surfaceA = graph.addSurface(
      SurfaceCounterView(
        name: "A",
        onRebuild: { rebuildA += 1 },
        onBinding: { bindingA = $0 },
        onDisappear: { disappeared.append("A") }))
    let surfaceB = graph.addSurface(
      SurfaceCounterView(
        name: "B",
        onRebuild: { rebuildB += 1 },
        onBinding: { bindingB = $0 },
        onDisappear: { disappeared.append("B") }))

    #expect(graph.surfaceIDs == [surfaceA, surfaceB])
    #expect(rebuildA == 1)
    #expect(rebuildB == 1)

    try #require(bindingA).wrappedValue = 5
    #expect(graph.update() == [surfaceA])
    #expect(rebuildA == 2)
    #expect(rebuildB == 1)

    graph.removeSurface(surfaceA)
    #expect(disappeared == ["A"])
    #expect(graph.accessibilityTree(for: surfaceA) == nil)
    #expect(graph.surfaceIDs == [surfaceB])

    try #require(bindingB).wrappedValue = 8
    #expect(graph.update() == [surfaceB])
    #expect(rebuildB == 2)
    #expect(try #require(graph.accessibilityTree(for: surfaceB)).children[0].info.value == "8")
  }

  @Test @MainActor
  func
    `Equatable child skips equal parent rebuilds but rebuilds on own State, Observable, or Environment change`()
    throws
  {
    let graph = ViewGraph()
    let eqCounters = Counters()
    let nonEqCounters = Counters()
    let model = ScopeModel()
    var eqBinding: Binding<Int>?
    var nonEqBinding: Binding<Int>?

    let makeParent: @MainActor (Int, String, Bool) -> ScopeParent = { tick, title, active in
      ScopeParent(
        tick: tick,
        childTitle: title,
        active: active,
        equatableCounters: eqCounters,
        nonEquatableCounters: nonEqCounters,
        model: model,
        onEquatableBinding: { eqBinding = $0 },
        onNonEquatableBinding: { nonEqBinding = $0 })
    }

    let surface = graph.addSurface(makeParent(0, "same", true))
    #expect(eqCounters.rebuilds == 1)
    #expect(nonEqCounters.rebuilds == 1)

    // Mutate non-Equatable child's state so we verify parent rebuild preserves it.
    try #require(nonEqBinding).wrappedValue = 33
    #expect(graph.update() == [surface])
    #expect(nonEqCounters.rebuilds == 2)
    #expect(eqCounters.rebuilds == 1)

    // Parent rebuilds with identical childTitle & active: Equatable skips, non-Equatable rebuilds & keeps State.
    graph.updateSurface(surface, with: makeParent(1, "same", true))
    #expect(eqCounters.rebuilds == 1)
    #expect(nonEqCounters.rebuilds == 3)
    #expect(try #require(graph.accessibilityTree(for: surface)).children[1].info.value == "33")

    // Own @State change rebuilds Equatable child.
    try #require(eqBinding).wrappedValue = 4
    #expect(graph.update() == [surface])
    #expect(eqCounters.rebuilds == 2)
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "4|1|true")

    // Tracked @Observable model change rebuilds Equatable child.
    model.factor = 9
    #expect(graph.update() == [surface])
    #expect(eqCounters.rebuilds == 3)
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "4|9|true")

    // Inherited Environment change rebuilds Equatable child even with equal title!
    graph.updateSurface(surface, with: makeParent(2, "same", false))
    #expect(eqCounters.rebuilds == 4)
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "4|9|false")

    // Prop inequality rebuilds Equatable child.
    graph.updateSurface(surface, with: makeParent(3, "changed", false))
    #expect(eqCounters.rebuilds == 5)
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.label == "changed")
  }

  @Test @MainActor
  func `accessibilityTree merges chained modifiers and represents nested containers`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Group {
        EmptyView()
          .accessibilityRole(.button)
          .accessibilityLabel("Save")
          .accessibilityValue("Ready")
          .accessibilityActions([.press, .focus])
        Group {
          EmptyView()
            .accessibilityRole(.textField)
            .accessibilityLabel("Filename")
            .accessibilityValue("notes.txt")
            .accessibilityActions([.focus, .setValue])
        }
        .accessibilityRole(.group)
        .accessibilityLabel("Form")
      })

    let expected = AccessibilityNode(
      info: AccessibilityInfo(
        role: .window,
        label: "",
        value: nil,
        bounds: Rect(x: 0, y: 0, width: 0, height: 0),
        actions: []),
      children: [
        AccessibilityNode(
          info: AccessibilityInfo(
            role: .button,
            label: "Save",
            value: "Ready",
            bounds: Rect(x: 0, y: 0, width: 0, height: 0),
            actions: [.press, .focus])),
        AccessibilityNode(
          info: AccessibilityInfo(
            role: .group,
            label: "Form",
            value: nil,
            bounds: Rect(x: 0, y: 0, width: 0, height: 0),
            actions: []),
          children: [
            AccessibilityNode(
              info: AccessibilityInfo(
                role: .textField,
                label: "Filename",
                value: "notes.txt",
                bounds: Rect(x: 0, y: 0, width: 0, height: 0),
                actions: [.focus, .setValue]))
          ]),
      ])

    #expect(try #require(graph.accessibilityTree(for: surface)) == expected)
  }
}
