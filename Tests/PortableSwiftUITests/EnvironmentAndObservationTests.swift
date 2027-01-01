import Dispatch
import Observation
import PortableSwiftUI
import Synchronization
import Testing

private struct AccentNameKey: EnvironmentKey {
  static let defaultValue = "graphite"
}

extension EnvironmentValues {
  fileprivate var accentName: String {
    get { self[AccentNameKey.self] }
    set { self[AccentNameKey.self] = newValue }
  }
}

/// Runs `body` on a background thread and blocks until it is done. A suspension in its place would let another test run on
/// the main actor, whose `withAnimation` evaluates once more the views of every graph that wait for an update.
@MainActor
private func runInBackground(_ body: @escaping @Sendable () -> Void) {
  let done = DispatchSemaphore(value: 0)
  DispatchQueue.global().async {
    body()
    done.signal()
  }
  done.wait()
}

@Observable
private final class ThreadSafeModel: Sendable {
  private let storage = Mutex(0)

  var count: Int {
    get {
      access(keyPath: \.count)
      return storage.withLock { $0 }
    }
    set {
      withMutation(keyPath: \.count) {
        storage.withLock { $0 = newValue }
      }
    }
  }
}

@Suite struct EnvironmentAndObservationTests {
  private struct EnvironmentReaderView: View {
    let label: String
    @Environment(\.accentName) private var accentName
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
      EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel(label)
        .accessibilityValue("\(accentName)|active=\(appearsActive)|enabled=\(isEnabled)")
    }
  }

  private struct EnvironmentScopeHost: View {
    let innerAccent: String
    let active: Bool

    var body: some View {
      EnvironmentReaderView(label: "default-sibling")
      EnvironmentReaderView(label: "outer-override")
        .environment(\.accentName, "cobalt")
        .disabled(true)
      Group {
        EnvironmentReaderView(label: "nested-inner")
          .environment(\.accentName, innerAccent)
        EnvironmentReaderView(label: "nested-outer")
      }
      .environment(\.accentName, "amber")
      .environment(\.appearsActive, active)
    }
  }

  private struct ObservableEnvironmentReader: View {
    @Environment(ThreadSafeModel.self) private var model

    var body: some View {
      EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel("env-model")
        .accessibilityValue("\(model.count)")
    }
  }

  private struct ObservingChild: View {
    let model: ThreadSafeModel
    let recordRebuild: @MainActor () -> Void

    var body: some View {
      recordRebuild()
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel("observed")
        .accessibilityValue("\(model.count)")
    }
  }

  private struct UnrelatedSibling: View {
    let recordRebuild: @MainActor () -> Void

    var body: some View {
      recordRebuild()
      return EmptyView()
        .accessibilityRole(.staticText)
        .accessibilityLabel("sibling")
        .accessibilityValue("static")
    }
  }

  private struct RootActiveModifier: ViewModifier {
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
      content
        .accessibilityRole(.staticText)
        .accessibilityLabel("root-modifier")
        .accessibilityValue("active=\(appearsActive)")
    }
  }

  private struct ObservationSplitRoot: View {
    let model: ThreadSafeModel
    let onObservedRebuild: @MainActor () -> Void
    let onSiblingRebuild: @MainActor () -> Void

    var body: some View {
      ObservingChild(model: model, recordRebuild: onObservedRebuild)
      UnrelatedSibling(recordRebuild: onSiblingRebuild)
    }
  }

  @Test @MainActor
  func
    `Environment supports defaults, subtree overrides, nested scopes, sibling isolation, and dynamic updates`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(EnvironmentScopeHost(innerAccent: "crimson", active: true))

    let initialValues = try #require(graph.accessibilityTree(for: surface)).children.map {
      ($0.info.label, $0.info.value)
    }
    #expect(initialValues[0].0 == "default-sibling")
    #expect(initialValues[0].1 == "graphite|active=true|enabled=true")
    #expect(initialValues[1].0 == "outer-override")
    #expect(initialValues[1].1 == "cobalt|active=true|enabled=false")
    #expect(initialValues[2].0 == "nested-inner")
    #expect(initialValues[2].1 == "crimson|active=true|enabled=true")
    #expect(initialValues[3].0 == "nested-outer")
    #expect(initialValues[3].1 == "amber|active=true|enabled=true")

    graph.updateSurface(surface, with: EnvironmentScopeHost(innerAccent: "jade", active: false))
    let updatedValues = try #require(graph.accessibilityTree(for: surface)).children.map {
      ($0.info.label, $0.info.value)
    }
    #expect(updatedValues[0].1 == "graphite|active=true|enabled=true")
    #expect(updatedValues[2].1 == "jade|active=false|enabled=true")
    #expect(updatedValues[3].1 == "amber|active=false|enabled=true")

    // Surface root environment update flips appearsActive for the surface.
    graph.updateSurfaceEnvironment(surface) { env in
      env.appearsActive = false
    }
    #expect(graph.update() == [surface])
    let afterRootEnv = try #require(graph.accessibilityTree(for: surface)).children
    #expect(afterRootEnv[0].info.value == "graphite|active=false|enabled=true")
  }

  @Test @MainActor func `Observable objects propagate through Environment`() throws {
    let model = ThreadSafeModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ObservableEnvironmentReader()
        .environment(model))
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "0")

    model.count = 15
    #expect(graph.update() == [surface])
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "15")
  }

  @Test @MainActor
  func
    `background Observable mutation wakes without inline recomputation, rebuilds only observer, and re-arms`()
    throws
  {
    let wakes = Mutex(0)
    let graph = ViewGraph {
      wakes.withLock { $0 += 1 }
    }
    let model = ThreadSafeModel()
    var observedRebuilds = 0
    var siblingRebuilds = 0

    let surface = graph.addSurface(
      ObservationSplitRoot(
        model: model,
        onObservedRebuild: { observedRebuilds += 1 },
        onSiblingRebuild: { siblingRebuilds += 1 }))

    #expect(observedRebuilds == 1)
    #expect(siblingRebuilds == 1)
    #expect(wakes.withLock { $0 } == 0)

    // First mutation on a background thread.
    runInBackground { model.count = 42 }

    // Wake fired, but ZERO inline recomputation occurred before graph.update().
    #expect(wakes.withLock { $0 } == 1)
    #expect(observedRebuilds == 1)
    #expect(siblingRebuilds == 1)

    // graph.update() rebuilds ONLY the observing node, never the unrelated sibling.
    #expect(graph.update() == [surface])
    #expect(observedRebuilds == 2)
    #expect(siblingRebuilds == 1)
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "42")

    // Second mutation on a background thread verifies tracking was re-armed.
    runInBackground { model.count = 99 }

    #expect(wakes.withLock { $0 } == 2)
    #expect(observedRebuilds == 2)
    #expect(graph.update() == [surface])
    #expect(observedRebuilds == 3)
    #expect(siblingRebuilds == 1)
    #expect(try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "99")
  }

  @Test @MainActor func `root ViewModifier rebuild updates Environment and clears needsRebuild`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(EmptyView().modifier(RootActiveModifier()))
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "active=true")

    graph.updateSurfaceEnvironment(surface) { env in
      env.appearsActive = false
    }
    #expect(graph.update() == [surface])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "active=false")

    // A follow-up update with no further changes returns empty, confirming needsRebuild was cleared.
    #expect(graph.update().isEmpty)

    // Restoring appearsActive propagates again on the next update.
    graph.updateSurfaceEnvironment(surface) { env in
      env.appearsActive = true
    }
    #expect(graph.update() == [surface])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children[0].info.value == "active=true")
  }
}
