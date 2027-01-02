import PortableSwiftUI
import Testing

/// What the views of these tests report as the graph mounts, updates and unmounts them.
@MainActor
private final class Log {
  var events: [String] = []
  var counts: [String: Binding<Int>] = [:]
}

/// A view with a `@State` count, which gives its binding out by its name and reports its coming and going.
@MainActor
private struct Counter: View {
  let name: String
  let log: Log
  let tick: Int
  @State private var count = 0

  var body: some View {
    log.counts[name] = $count
    return EmptyView()
      .accessibilityRole(.staticText)
      .accessibilityLabel(name)
      .accessibilityValue("\(count)|\(tick)")
      .onAppear { log.events.append("\(name)-appear") }
      .onDisappear { log.events.append("\(name)-disappear") }
  }
}

/// Another view with a `@State` count, of another type than `Counter`.
@MainActor
private struct Tally: View {
  let name: String
  let log: Log
  @State private var count = 0

  var body: some View {
    log.counts[name] = $count
    return EmptyView()
      .accessibilityRole(.staticText)
      .accessibilityLabel(name)
      .accessibilityValue("\(count)")
      .onAppear { log.events.append("\(name)-appear") }
      .onDisappear { log.events.append("\(name)-disappear") }
  }
}

/// A view that holds a `Counter` in an `AnyView`, with the `tick` its parent changes.
@MainActor
private struct CounterHolder: View {
  let tick: Int
  let log: Log

  var body: some View {
    AnyView(Counter(name: "counter", log: log, tick: tick))
  }
}

/// A view that holds a `Counter` or a `Tally` in an `AnyView`, as its parent chooses.
@MainActor
private struct EitherHolder: View {
  let showsCounter: Bool
  let log: Log

  var body: some View {
    if showsCounter {
      AnyView(Counter(name: "counter", log: log, tick: 0))
    } else {
      AnyView(Tally(name: "tally", log: log))
    }
  }
}

@MainActor
struct AnyViewTests {
  private let canvas = Size(width: 100, height: 100)

  @Test func `An AnyView draws, lays out and is read as the view it holds`() {
    let graph = ViewGraph()
    let square = Color.red.frame(width: 20, height: 20).accessibilityLabel("Square")
    let plain = graph.addSurface(square)
    let wrapped = graph.addSurface(AnyView(square))
    let erased = graph.addSurface(AnyView(erasing: square))
    #expect(graph.render(surface: wrapped, in: canvas) == graph.render(surface: plain, in: canvas))
    #expect(graph.render(surface: erased, in: canvas) == graph.render(surface: plain, in: canvas))
    #expect(graph.accessibilityTree(for: wrapped) == graph.accessibilityTree(for: plain))
    #expect(graph.accessibilityTree(for: erased) == graph.accessibilityTree(for: plain))
    #expect(graph.accessibilityTree(for: wrapped)?.children.map(\.info.label) == ["Square"])
    // The AnyView is a node of its own, aside from the view it holds, and adds nothing to assistive technology.
    #expect(graph.mountedNodeCount(for: wrapped) == graph.mountedNodeCount(for: plain) + 1)

    let stack = VStack(spacing: 4) {
      Text("Upper")
      Color.blue.frame(width: 30, height: 10)
      Text("Lower")
    }
    let plainStack = graph.addSurface(stack)
    let wrappedStack = graph.addSurface(AnyView(stack))
    #expect(
      graph.render(surface: wrappedStack, in: canvas)
        == graph.render(surface: plainStack, in: canvas))
    #expect(graph.accessibilityTree(for: wrappedStack) == graph.accessibilityTree(for: plainStack))
    // A modifier around an AnyView lays the view it holds out as it would the view: centered in the frame given.
    let framed = graph.addSurface(
      AnyView(Color.red.frame(width: 20, height: 20)).frame(width: 60, height: 40))
    #expect(
      graph.render(surface: framed, in: canvas) == [
        .fillRect(Rect(x: 40, y: 40, width: 20, height: 20), .red)
      ])
  }

  @Test
  func
    `An AnyView keeps the State of the view it holds across updates that hold a view of the same type`()
    throws
  {
    let graph = ViewGraph()
    let log = Log()
    let surface = graph.addSurface(CounterHolder(tick: 0, log: log))
    #expect(log.events == ["counter-appear"])
    try #require(log.counts["counter"]).wrappedValue = 5
    #expect(graph.update() == [surface])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.value) == ["5|0"])

    graph.updateSurface(surface, with: CounterHolder(tick: 1, log: log))
    #expect(log.events == ["counter-appear"])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.value) == ["5|1"])
    try #require(log.counts["counter"]).wrappedValue = 6
    #expect(graph.update() == [surface])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.value) == ["6|1"])
  }

  @Test func `An update holding a view of another type unmounts the old one and mounts the new`()
    throws
  {
    let graph = ViewGraph()
    let log = Log()
    let surface = graph.addSurface(EitherHolder(showsCounter: true, log: log))
    #expect(log.events == ["counter-appear"])
    try #require(log.counts["counter"]).wrappedValue = 7
    #expect(graph.update() == [surface])

    graph.updateSurface(surface, with: EitherHolder(showsCounter: false, log: log))
    #expect(log.events == ["counter-appear", "counter-disappear", "tally-appear"])
    #expect(log.counts["tally"] != nil)
    #expect(try #require(graph.accessibilityTree(for: surface)).children.map(\.info.value) == ["0"])
    try #require(log.counts["tally"]).wrappedValue = 3

    // Back to the first type: a new mount, with its State where it started.
    graph.updateSurface(surface, with: EitherHolder(showsCounter: true, log: log))
    #expect(
      log.events == [
        "counter-appear", "counter-disappear", "tally-appear", "tally-disappear", "counter-appear",
      ])
    #expect(
      try #require(graph.accessibilityTree(for: surface)).children.map(\.info.value) == ["0|0"])
    graph.removeSurface(surface)
    #expect(log.events.last == "counter-disappear")
  }

  @Test func `taggedOptions and optionTitle read through an AnyView`() {
    let tagged = AnyView(Text("A").tag(1)).taggedOptions()
    #expect(tagged.map { $0.tag.base as? Int } == [1])
    #expect(tagged.map(\.title) == ["A"])
    #expect(AnyView(Text("B")).optionTitle() == "B")
    // Among other options, through a stack the AnyView holds, and through a tag and a disabled modifier around it.
    let options = Group {
      AnyView(Text("One").tag(1))
      Text("Two").tag(2)
      AnyView(HStack(spacing: 2) { Text("Three") }).tag(3)
      AnyView(Text("Off")).disabled(true).tag(4)
    }
    .taggedOptions()
    #expect(options.map(\.title) == ["One", "Two", "Three", "Off"])
    #expect(options.map(\.isDisabled) == [false, false, false, true])
    // What holds no Text is titled by the accessibility label around its tag, read through the AnyView.
    #expect(
      AnyView(Circle().fill(.red)).tag(5).accessibilityLabel("Red").taggedOptions().map(\.title)
        == ["Red"])
  }
}
