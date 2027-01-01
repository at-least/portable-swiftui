import PortableSwiftUI
import Testing

@MainActor
private struct ChildTextPair: View {
  let first: String
  let second: String

  var body: some View {
    Text(first)
    Text(second)
  }
}

@MainActor
private struct NestedAlternatingStack: View {
  let depth: Int
  let vertical: Bool

  var body: some View {
    if depth <= 0 {
      Rectangle().fill(Color.blue).frame(width: 24, height: 16)
    } else if vertical {
      VStack(spacing: 2) {
        NestedAlternatingStack(depth: depth - 1, vertical: false)
        NestedAlternatingStack(depth: depth - 1, vertical: false)
      }
    } else {
      HStack(spacing: 2) {
        NestedAlternatingStack(depth: depth - 1, vertical: true)
        NestedAlternatingStack(depth: depth - 1, vertical: true)
      }
    }
  }
}

@MainActor
private struct CounterTapView: View {
  @State private var count = 0

  var body: some View {
    VStack(spacing: 0) {
      Text("Count \(count)")
        .font(.system(size: 10))
        .padding(10)
        .background(Color.blue)
        .onTapGesture {
          count += 1
        }
        .accessibilityLabel("Counter")
        .accessibilityValue("\(count)")
    }
  }
}

private func findNode(label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label: label, in: child) { return found }
  }
  return nil
}

@MainActor
struct ViewGraphRenderingTests {
  @Test func `structural containers flatten transparently inside stacks`() {
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer(characterWidthFactor: 0.5))
    let surface = graph.addSurface(
      VStack(alignment: .leading, spacing: 4) {
        Group {
          Text("A")
        }
        ForEach(["B", "C"], id: \.self) { label in
          Text(label)
        }
        ChildTextPair(first: "D", second: "E")
      }
      .font(.system(size: 10))
    )

    let ops = graph.render(surface: surface, in: Size(width: 100, height: 200))
    let textYs = ops.compactMap { op -> Double? in
      guard case .text(_, _, let point, _) = op else { return nil }
      return point.y
    }
    #expect(textYs.count == 5)
    // Five sequential lines inside a single VStack must strictly advance downward with equal step.
    for index in 1..<textYs.count {
      #expect(textYs[index] > textYs[index - 1])
    }
    let step = textYs[1] - textYs[0]
    for index in 2..<textYs.count {
      #expect((textYs[index] - textYs[index - 1]) == step)
    }
  }

  @Test func `background paints behind primary and overlay paints above primary`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.green
        .frame(width: 40, height: 20)
        .background(Color.red)
        .overlay { Color.blue.frame(width: 10, height: 10) }
    )

    let ops = graph.render(surface: surface, in: Size(width: 100, height: 100))
    let colors = ops.compactMap { op -> Color? in
      guard case .fillRect(_, let color) = op else { return nil }
      return color
    }
    #expect(colors == [Color.red, Color.green, Color.blue])
  }

  @Test func `shapes emit expected continuous circular and capsule draw ops`() throws {
    let buffer = try ImageBuffer(
      width: 2, height: 2,
      rgbaBytes: Array(repeating: 255, count: 16))
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 4) {
        Rectangle().fill(Color.red).frame(width: 20, height: 10)
        RoundedRectangle(cornerRadius: 6).fill(Color.green).frame(width: 20, height: 10)
        RoundedRectangle(cornerRadius: 6, style: .circular).stroke(Color.blue, lineWidth: 2)
          .frame(width: 20, height: 10)
        Capsule().fill(Color.black).frame(width: 30, height: 12)
        Circle().fill(Color.white).frame(width: 20, height: 10)
        Image(buffer)
      }
    )

    let ops = graph.render(surface: surface, in: Size(width: 100, height: 200))
    #expect(
      ops.contains {
        if case .fillRect(let rect, Color.red) = $0 { return rect.width == 20 && rect.height == 10 }
        return false
      })
    #expect(
      ops.contains {
        if case .fillSquircle(_, let radius, Color.green) = $0 { return radius == 6 }
        return false
      })
    #expect(
      ops.contains {
        if case .strokeRoundedRect(_, let radius, let width, Color.blue) = $0 {
          return radius == 6 && width == 2
        }
        return false
      })
    #expect(
      ops.contains {
        if case .fillSquircle(_, let radius, Color.black) = $0 { return radius == 6 }
        return false
      })
    #expect(
      ops.contains {
        if case .fillRoundedRect(let rect, let radius, Color.white) = $0 {
          return rect.width == 10 && rect.height == 10 && radius == 5
        }
        return false
      })
    #expect(
      ops.contains {
        if case .image(let img, let rect) = $0 {
          return img == buffer && rect.width == 2 && rect.height == 2
        }
        return false
      })
  }

  @Test func `visual modifiers emit saveLayer clip clipShape and blurShadow`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.red
        .frame(width: 30, height: 20)
        .opacity(0.5)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(radius: 8, x: 0, y: 2)
    )

    let ops = graph.render(surface: surface, in: Size(width: 100, height: 100))
    #expect(
      ops.contains {
        if case .blurShadow(_, _, _, let offset, let blur, _, _) = $0 {
          return offset == Point(x: 0, y: 2) && blur == 8
        }
        return false
      })
    #expect(
      ops.contains {
        if case .clipRoundedRect(_, let radius, let continuous) = $0 {
          return radius == 4 && continuous
        }
        return false
      })
    #expect(
      ops.contains {
        if case .clip = $0 { return true }
        return false
      })
    #expect(
      ops.contains {
        if case .saveLayer(_, let opacity) = $0 { return opacity == 0.5 }
        return false
      })
    #expect(ops.filter { $0 == .save }.count == 2)
    #expect(ops.filter { $0 == .restore }.count == 3)
  }

  @Test func `accessibility tree carries laid out bounds and static text labels`() {
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(
      VStack {
        Text("Greeting")
          .font(.system(size: 14))
      }
      .padding(10)
    )
    graph.layout(surface: surface, in: Size(width: 200, height: 100))
    let tree = graph.accessibilityTree(for: surface)
    let staticText = tree.flatMap { findNode(label: "Greeting", in: $0) }
    #expect(staticText?.info.role == .staticText)
    #expect((staticText?.info.bounds.width ?? 0) > 0)
    #expect((staticText?.info.bounds.height ?? 0) > 0)
  }

  @Test func `twelve level nested declarative stacks stay bounded by proposal cache`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(NestedAlternatingStack(depth: 10, vertical: true))
    graph.layout(surface: surface, in: Size(width: 400, height: 400))
    #expect(graph.lastLayoutMeasurementCount > 0)
    #expect(graph.lastLayoutMeasurementCount <= 12_000)

    // Verify 6-level alternating stack stays very tightly bounded by proposal caching.
    let smallGraph = ViewGraph()
    let smallSurface = smallGraph.addSurface(NestedAlternatingStack(depth: 6, vertical: true))
    smallGraph.layout(surface: smallSurface, in: Size(width: 400, height: 400))
    #expect(smallGraph.lastLayoutMeasurementCount <= 1_500)
  }

  @Test func `tap gesture respects disabled and clipRect and mutates state`() {
    let graph = ViewGraph(textMeasurer: FixedWidthTextMeasurer())
    let surface = graph.addSurface(CounterTapView())
    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))

    let tree = graph.accessibilityTree(for: surface)
    let counterNode = tree.flatMap { findNode(label: "Counter", in: $0) }
    let bounds = counterNode?.info.bounds ?? Rect(x: 0, y: 0, width: 0, height: 0)
    #expect(bounds.width > 0)
    #expect(bounds.height > 0)

    let center = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
    #expect(graph.sendPointerClick(surface: surface, at: center))
    let afterOps = graph.render(surface: surface, in: Size(width: 200, height: 100))
    #expect(
      afterOps.contains {
        if case .text(let string, _, _, _) = $0 { return string == "Count 1" }
        return false
      })

    // Disabled tap target ignores pointer clicks.
    var disabledFired = false
    let disabledSurface = graph.addSurface(
      Color.red.frame(width: 50, height: 50)
        .onTapGesture { disabledFired = true }
        .disabled(true)
    )
    _ = graph.render(surface: disabledSurface, in: Size(width: 100, height: 100))
    #expect(!graph.sendPointerClick(surface: disabledSurface, at: Point(x: 50, y: 50)))
    #expect(!disabledFired)

    // Clipped tap target ignores clicks outside the clip rect.
    var clippedFired = false
    let clippedSurface = graph.addSurface(
      Color.red.frame(width: 100, height: 100)
        .onTapGesture { clippedFired = true }
        .frame(width: 20, height: 20, alignment: .topLeading)
        .clipped()
    )
    _ = graph.render(surface: clippedSurface, in: Size(width: 100, height: 100))
    #expect(!graph.sendPointerClick(surface: clippedSurface, at: Point(x: 90, y: 90)))
    #expect(!clippedFired)
  }

  @Test func `scroll view clamps scroll offsets and emits viewport clip`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ScrollView(.vertical) {
        Color.blue.frame(width: 100, height: 300)
      }
      .frame(width: 100, height: 100)
    )
    let initialOps = graph.render(surface: surface, in: Size(width: 100, height: 100))
    #expect(
      initialOps.contains {
        if case .clip(let rect) = $0 { return rect == Rect(x: 0, y: 0, width: 100, height: 100) }
        return false
      })

    // Scroll beyond content end (300 - 100 = 200) must clamp to offset y = 200 -> child y = -200.
    #expect(graph.sendScroll(surface: surface, deltaX: 0, deltaY: 500, at: Point(x: 50, y: 50)))
    let scrolledOps = graph.render(surface: surface, in: Size(width: 100, height: 100))
    #expect(
      scrolledOps.contains {
        if case .fillRect(let rect, Color.blue) = $0 {
          return rect.y == -200 && rect.height == 300
        }
        return false
      })

    // Scrolling further past maxOffset reports false (no change).
    #expect(!graph.sendScroll(surface: surface, deltaX: 0, deltaY: 20, at: Point(x: 50, y: 50)))
  }
}
