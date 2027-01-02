import Observation
import PortableSwiftUI
import Testing

/// Which blocks drew and where, and the proxy of the reader around them.
@MainActor
private final class Drawn {
  var frames: [Int: Rect] = [:]
  var proxy: ScrollViewProxy?
  var appeared = 0

  func keep(_ proxy: ScrollViewProxy) {
    self.proxy = proxy
  }
}

@Observable
@MainActor
private final class ScrollModel {
  var disabled = false
  var unrelated = 0
  var count = 10
}

/// A block that records where it draws; as wide or as tall as proposed where it has no size there.
@MainActor
private struct Box: CustomPrimitiveView {
  let id: Int
  var drawn: Drawn
  var width: Double? = nil
  var height: Double? = 20

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: width ?? proposal.width ?? 10, height: height ?? proposal.height ?? 10)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    drawn.frames[id] = frame
    return [.fillRect(frame, .blue)]
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "box", value: "", bounds: frame, actions: [])
  }
}

private let surfaceSize = Size(width: 100, height: 100)

@MainActor
private func draw(
  _ graph: ViewGraph, _ surface: SurfaceID, _ drawn: Drawn, in size: Size = surfaceSize
) {
  drawn.frames = [:]
  _ = graph.render(surface: surface, in: size)
}

@MainActor
private func grid(
  _ columns: [GridItem], width: Double, count: Int = 2, spacing: Double? = nil,
  boxWidth: Double? = nil
) -> [Rect] {
  let drawn = Drawn()
  let graph = ViewGraph()
  let surface = graph.addSurface(
    LazyVGrid(columns: columns, spacing: spacing) {
      ForEach(0..<count) { Box(id: $0, drawn: drawn, width: boxWidth, height: 10) }
    })
  draw(graph, surface, drawn, in: Size(width: width, height: 100))
  return (0..<count).compactMap { drawn.frames[$0] }
}

@Suite
@MainActor
struct LazyVGridTests {
  @Test func `fixed columns take their widths and spacing, centered, and rows theirs`() {
    let frames = grid(
      [GridItem(.fixed(30)), GridItem(.fixed(50))], width: 200, count: 3, spacing: 4)
    #expect(
      frames == [
        Rect(x: 56, y: 38, width: 30, height: 10),
        Rect(x: 94, y: 38, width: 50, height: 10),
        Rect(x: 56, y: 52, width: 30, height: 10),
      ])
  }

  @Test func `flexible columns share what is left, within their bounds`() {
    let even = grid([GridItem(spacing: 10), GridItem()], width: 200)
    #expect(even.map(\.x) == [0, 105])
    #expect(even.map(\.width) == [95, 95])

    let bounded = grid([GridItem(.flexible(maximum: 40)), GridItem()], width: 200)
    #expect(bounded.map(\.width) == [40, 152])

    let afterFixed = grid([GridItem(.fixed(80)), GridItem()], width: 200)
    #expect(afterFixed.map(\.width) == [80, 112])
  }

  @Test func `an adaptive item makes as many columns as fit, and one at least`() {
    let frames = grid([GridItem(.adaptive(minimum: 50))], width: 200, count: 4)
    #expect(frames.count == 4)
    #expect(frames[0].width == (200.0 - 16) / 3)
    #expect(frames[2].y == frames[0].y)
    #expect(frames[3].y == frames[0].y + 18)
    #expect(frames[3].x == frames[0].x)

    let narrow = grid([GridItem(.adaptive(minimum: 50))], width: 30)
    #expect(narrow.map(\.width) == [50, 50])
    #expect(narrow[1].y == narrow[0].y + 18)
  }

  @Test func `a view narrower than its cell sits by the item's alignment`() {
    let centered = grid([GridItem(.fixed(40))], width: 40, count: 1, boxWidth: 10)
    #expect(centered.map(\.x) == [15])
    let leading = grid(
      [GridItem(.fixed(40), alignment: .leading)], width: 40, count: 1, boxWidth: 10)
    #expect(leading.map(\.x) == [0])
  }

  @Test func `a grid whose columns were emptied or given an endless spacing says so as it traps`()
    async
  {
    let emptied = await #expect(
      processExitsWith: .failure, observing: [\.standardErrorContent]
    ) {
      await MainActor.run {
        var grid = LazyVGrid(columns: [GridItem()]) { Color.red }
        grid.columns = []
        let graph = ViewGraph()
        _ = graph.render(surface: graph.addSurface(grid), in: Size(width: 100, height: 100))
      }
    }
    let emptiedMessage = String(decoding: emptied?.standardErrorContent ?? [], as: UTF8.self)
    #expect(emptiedMessage.contains("was given no GridItem"))

    let endless = await #expect(
      processExitsWith: .failure, observing: [\.standardErrorContent]
    ) {
      await MainActor.run {
        let grid = LazyVGrid(columns: [GridItem(.adaptive(minimum: 50), spacing: .infinity)]) {
          Color.red
        }
        let graph = ViewGraph()
        _ = graph.render(surface: graph.addSurface(grid), in: Size(width: 100, height: 100))
      }
    }
    let endlessMessage = String(decoding: endless?.standardErrorContent ?? [], as: UTF8.self)
    #expect(endlessMessage.contains("wanted a finite spacing"))
  }

  @Test func `a grid with no column traps`() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        _ = LazyVGrid(columns: []) { EmptyView() }
      }
    }
  }

  @Test func `an adaptive minimum under one point traps`() async {
    await #expect(processExitsWith: .failure) {
      await MainActor.run {
        let graph = ViewGraph()
        let surface = graph.addSurface(
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 0))]) { Rectangle() })
        _ = graph.render(surface: surface, in: Size(width: 100, height: 100))
      }
    }
  }
}

@Suite
@MainActor
struct LazyStackLayoutTests {
  @Test func `a lazy stack aligns its views and puts 8 points between them, none beside a Spacer`()
  {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      LazyVStack(alignment: .trailing) {
        Box(id: 0, drawn: drawn, width: 10)
        Box(id: 1, drawn: drawn, width: 30)
        Spacer(minLength: 5)
        Box(id: 2, drawn: drawn, width: 10)
      })
    draw(graph, surface, drawn)
    let first = drawn.frames[0]?.y ?? .nan
    #expect(drawn.frames[0]?.x == 90)
    #expect(drawn.frames[1]?.x == 70)
    #expect(drawn.frames[1]?.y == first + 28)
    #expect(drawn.frames[2]?.y == first + 53)
  }

  @Test
  func `a grid proposed no width takes the least widths of its columns, and aligns as it says`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        ScrollView(.horizontal) {
          LazyVGrid(columns: [GridItem(), GridItem(.adaptive(minimum: 25))]) {
            Box(id: 0, drawn: drawn, width: nil)
            Box(id: 1, drawn: drawn, width: nil)
          }
        }
        .frame(height: 20)
        LazyVGrid(columns: [GridItem(.fixed(20))], alignment: .leading) {
          Box(id: 2, drawn: drawn, width: nil)
        }
      })
    draw(graph, surface, drawn)
    #expect(drawn.frames[0]?.width == 10)
    #expect(drawn.frames[1]?.width == 25)
    #expect(drawn.frames[2]?.x == 0)
  }
}

@Suite
@MainActor
struct LazyContainerCullingTests {
  @Test func `a LazyVStack in a ScrollView draws only the rows near what it shows`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(0..<200) { Box(id: $0, drawn: drawn) }
        }
      })
    draw(graph, surface, drawn)
    #expect(drawn.frames.keys.sorted() == Array(0...8))
    #expect(drawn.frames[1] == Rect(x: 0, y: 20, width: 100, height: 20))

    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 1000, at: Point(x: 50, y: 50)))
    draw(graph, surface, drawn)
    #expect(drawn.frames.keys.sorted() == Array(46...58))
    #expect(drawn.frames[50]?.y == 0)
  }

  @Test func `a LazyHStack in a ScrollView lays 200 views in a row and draws the near ones`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollView(.horizontal) {
        LazyHStack(spacing: 0) {
          ForEach(0..<200) { Box(id: $0, drawn: drawn, width: 20, height: nil) }
        }
      })
    draw(graph, surface, drawn)
    #expect(drawn.frames.keys.sorted() == Array(0...8))
    #expect(drawn.frames[2] == Rect(x: 40, y: 0, width: 20, height: 100))
  }

  @Test func `a LazyVGrid in a ScrollView draws only the rows near what it shows`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollView {
        LazyVGrid(columns: [GridItem(), GridItem()], spacing: 0) {
          ForEach(0..<200) { Box(id: $0, drawn: drawn) }
        }
      })
    draw(graph, surface, drawn)
    #expect(drawn.frames.keys.sorted() == Array(0...17))
  }

  @Test func `every view of a lazy stack is mounted and appears, those not drawn too`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollView {
        LazyVStack {
          ForEach(0..<200) { Box(id: $0, drawn: drawn).onAppear { drawn.appeared += 1 } }
        }
      })
    draw(graph, surface, drawn)
    #expect(drawn.appeared == 200)
    #expect(drawn.frames.count < 10)
  }

  @Test func `outside a ScrollView every view of a lazy stack is drawn`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      LazyVStack {
        ForEach(0..<200) { Box(id: $0, drawn: drawn) }
      })
    draw(graph, surface, drawn)
    #expect(drawn.frames.count == 200)
  }
}

/// 200 rows of 20 points in a scroll view 100 points high; the rows carry `.id` where `tagged`.
@MainActor
private struct ReaderScene: View {
  let drawn: Drawn
  var tagged = true
  var scrollsTo: Int? = nil

  var body: some View {
    ScrollViewReader { proxy in
      let _ = drawn.keep(proxy)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(0..<200) { index in
            if tagged {
              Box(id: index, drawn: drawn).id("row \(index)")
            } else {
              Box(id: index, drawn: drawn)
            }
          }
        }
      }
      .onAppear {
        if let scrollsTo { proxy.scrollTo("row \(scrollsTo)", anchor: .top) }
      }
    }
  }
}

@MainActor
private struct GrowingScene: View {
  let model: ScrollModel
  let drawn: Drawn

  var body: some View {
    ScrollViewReader { proxy in
      let _ = drawn.keep(proxy)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(0..<model.count, id: \.self) { Box(id: $0, drawn: drawn) }
        }
      }
    }
  }
}

@Suite
@MainActor
struct ScrollViewReaderTests {
  @Test
  func `scrollTo puts the view's anchor at the same point of the scroll view, within the content`()
    throws
  {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(ReaderScene(drawn: drawn))
    draw(graph, surface, drawn)
    let proxy = try #require(drawn.proxy)

    proxy.scrollTo("row 100", anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[100]?.y == 0)

    proxy.scrollTo("row 100", anchor: .center)
    draw(graph, surface, drawn)
    #expect(drawn.frames[100]?.y == 40)

    proxy.scrollTo("row 100", anchor: .bottom)
    draw(graph, surface, drawn)
    #expect(drawn.frames[100]?.y == 80)

    proxy.scrollTo("row 0", anchor: .bottom)
    draw(graph, surface, drawn)
    #expect(drawn.frames[0]?.y == 0)

    proxy.scrollTo("row 199", anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[199]?.y == 80)

    proxy.scrollTo("no such row", anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[199]?.y == 80)
  }

  @Test func `scrollTo with no anchor moves the least that shows the view`() throws {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(ReaderScene(drawn: drawn))
    draw(graph, surface, drawn)
    let proxy = try #require(drawn.proxy)

    proxy.scrollTo("row 50")
    draw(graph, surface, drawn)
    #expect(drawn.frames[50]?.y == 80)

    proxy.scrollTo("row 48")
    draw(graph, surface, drawn)
    #expect(drawn.frames[50]?.y == 80)

    proxy.scrollTo("row 10")
    draw(graph, surface, drawn)
    #expect(drawn.frames[10]?.y == 0)
  }

  @Test func `scrollTo finds the element of a ForEach that has no id modifier`() throws {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(ReaderScene(drawn: drawn, tagged: false))
    draw(graph, surface, drawn)
    let proxy = try #require(drawn.proxy)
    proxy.scrollTo(150, anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[150]?.y == 0)
  }

  @Test func `scrollTo passes over a view of the same id that no scroll view holds`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollViewReader { proxy in
        let _ = drawn.keep(proxy)
        VStack(spacing: 0) {
          Box(id: 1000, drawn: drawn).id(7)
          ScrollView {
            VStack(spacing: 0) {
              ForEach(0..<20) { Box(id: $0, drawn: drawn) }
            }
          }
        }
      })
    draw(graph, surface, drawn)
    drawn.proxy?.scrollTo(7, anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[7]?.y == 20)
  }

  @Test func `scrollTo scrolls a horizontal scroll view along, and the innermost one alone`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollViewReader { proxy in
        let _ = drawn.keep(proxy)
        ScrollView {
          VStack(spacing: 0) {
            Box(id: 1000, drawn: drawn, height: 30)
            ScrollView(.horizontal) {
              HStack(spacing: 0) {
                ForEach(0..<20) { Box(id: $0, drawn: drawn, width: 20) }
              }
            }
            .frame(height: 20)
            Box(id: 1001, drawn: drawn, height: 200)
          }
        }
      })
    draw(graph, surface, drawn)
    drawn.proxy?.scrollTo(10, anchor: .leading)
    draw(graph, surface, drawn)
    #expect(drawn.frames[10]?.x == 0)
    #expect(drawn.frames[10]?.y == 30)
  }

  @Test func `the latest scrollTo before a layout wins, and reaches a row added in the same turn`()
  {
    let model = ScrollModel()
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(GrowingScene(model: model, drawn: drawn))
    draw(graph, surface, drawn)
    model.count = 100
    drawn.proxy?.scrollTo(3, anchor: .top)
    drawn.proxy?.scrollTo(50, anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[50]?.y == 0)
  }

  @Test func `a scrollTo made before the first layout is taken by it`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(ReaderScene(drawn: drawn, scrollsTo: 150))
    draw(graph, surface, drawn)
    #expect(drawn.frames[150]?.y == 0)
  }
}

@MainActor
private struct AnchoredScene: View {
  let model: ScrollModel
  let drawn: Drawn
  var anchor: UnitPoint

  var body: some View {
    let _ = model.unrelated
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(0..<200) { Box(id: $0, drawn: drawn) }
      }
    }
    .defaultScrollAnchor(anchor)
  }
}

/// A scroll view of 50 points over an outer one, the inner disabled while the model says.
@MainActor
private struct NestedScene: View {
  let model: ScrollModel
  let drawn: Drawn

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        ScrollViewReader { proxy in
          let _ = drawn.keep(proxy)
          ScrollView {
            VStack(spacing: 0) {
              ForEach(0..<10) { Box(id: $0, drawn: drawn).id($0) }
            }
          }
          .frame(height: 50)
          .scrollDisabled(model.disabled)
        }
        Box(id: 100, drawn: drawn, height: 200)
      }
    }
  }
}

@Suite
@MainActor
struct ScrollModifierTests {
  @Test func `defaultScrollAnchor bottom starts at the end, once`() {
    let model = ScrollModel()
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(AnchoredScene(model: model, drawn: drawn, anchor: .bottom))
    draw(graph, surface, drawn)
    #expect(drawn.frames[199]?.y == 80)

    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: -20, at: Point(x: 50, y: 50)))
    model.unrelated += 1
    draw(graph, surface, drawn)
    #expect(drawn.frames[199]?.y == 100)
  }

  @Test func `defaultScrollAnchor top starts at the start`() {
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      AnchoredScene(model: ScrollModel(), drawn: drawn, anchor: .top))
    draw(graph, surface, drawn)
    #expect(drawn.frames[0]?.y == 0)
  }

  @Test func `defaultScrollAnchor reaches content that has no size across the scrolled axis`() {
    var origins: [Point] = []
    func content(width: Double? = nil, height: Double? = nil) -> some View {
      Spacer().frame(width: width, height: height)
        .onGeometryChange(for: Rect.self) {
          $0.frame(in: .global)
        } action: { frame in
          origins.append(Point(x: frame.x, y: frame.y))
        }
    }
    let graph = ViewGraph()
    let vertical = graph.addSurface(
      ScrollView { content(width: 0, height: 1000) }.defaultScrollAnchor(.bottom)
        .frame(width: 100, height: 100))
    let horizontal = graph.addSurface(
      ScrollView(.horizontal) { content(width: 1000, height: 0) }.defaultScrollAnchor(.trailing)
        .frame(width: 100, height: 100))
    _ = graph.render(surface: vertical, in: surfaceSize)
    #expect(origins.last?.y == -900)
    _ = graph.render(surface: horizontal, in: surfaceSize)
    #expect(origins.last?.x == -900)
  }

  @Test
  func
    `a disabled scroll view passes a scroll event to the one around it, and scrollTo still scrolls it`()
    throws
  {
    let model = ScrollModel()
    let drawn = Drawn()
    let graph = ViewGraph()
    let surface = graph.addSurface(NestedScene(model: model, drawn: drawn))
    let inside = Point(x: 50, y: 25)
    draw(graph, surface, drawn)
    let outerTop = try #require(drawn.frames[100]?.y)

    model.disabled = true
    draw(graph, surface, drawn)
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 20, at: inside))
    draw(graph, surface, drawn)
    #expect(drawn.frames[100]?.y == outerTop - 20)
    #expect(drawn.frames[0]?.y == -20)

    let proxy = try #require(drawn.proxy)
    proxy.scrollTo(5, anchor: .top)
    draw(graph, surface, drawn)
    #expect(drawn.frames[5]?.y == -20)

    model.disabled = false
    draw(graph, surface, drawn)
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: -20, at: Point(x: 50, y: 5)))
    draw(graph, surface, drawn)
    #expect(drawn.frames[5]?.y == 0)
    #expect(drawn.frames[100]?.y == outerTop - 20)
  }
}
