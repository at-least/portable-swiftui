import PortableSwiftUI
import Testing

/// A measurer of a graph that records what it is asked, so a test knows that a primitive was given it.
@MainActor
private final class ProbeMeasurer: TextMeasurer {
  var measured: [String] = []

  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
    measured.append(text)
    return TextMetrics(
      size: Size(width: Double(text.count) * 7, height: 14), firstBaseline: 11, capHeight: 10)
  }
}

/// A primitive that says, as it is read and as it draws, whether it was given the measurer it was made with.
@MainActor
private struct MeasuringPrimitive: CustomPrimitiveView {
  let measurer: ProbeMeasurer

  private let style = TextStyle(families: [], size: 10, weight: .regular, color: .primary)

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    _ = textMeasurer.measure("size", style: style, proposedWidth: nil)
    return Size(width: 28, height: 14)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .blue)]
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp] {
    [.fillRect(frame, (textMeasurer as AnyObject) === measurer ? .red : .blue)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .button, label: "no measurer", value: nil, bounds: frame, actions: [])
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .button,
      label: (textMeasurer as AnyObject) === measurer ? "measurer" : "another measurer",
      value: nil, bounds: frame, actions: [])
  }
}

@MainActor
struct CustomPrimitiveTests {
  @Test
  func
    `a primitive is given the graph's text measurer as it is read, before any layout, and as it draws`()
    throws
  {
    let measurer = ProbeMeasurer()
    let graph = ViewGraph(textMeasurer: measurer)
    let surface = graph.addSurface(
      MeasuringPrimitive(measurer: measurer).frame(width: 40, height: 20))
    // Before any layout, the accessibility of the reconcile and the one read from the tree.
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(tree.children.map(\.info.label) == ["measurer"])
    #expect(measurer.measured.isEmpty)
    // The primitive is 28 x 14, the size it measures, centered in its frame of 40 x 20, centered in the surface.
    let ops = graph.render(surface: surface, in: Size(width: 100, height: 100))
    #expect(ops == [.fillRect(Rect(x: 36, y: 43, width: 28, height: 14), .red)])
    #expect(Set(measurer.measured) == ["size"])
    let laidOut = try #require(graph.accessibilityTree(for: surface))
    #expect(laidOut.children.map(\.info.label) == ["measurer"])
  }
}
