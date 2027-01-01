import PortableSwiftUI
import Testing

/// `HStackLayout` through a `ViewGraph`: a `Text` that wraps is less flexible than a `Spacer`, so it is sized before it.
@MainActor
struct HStackLayoutViewsTests {
  @Test func `HStack gives a Text its full width beside a Spacer in a wide container`() throws {
    let graph = ViewGraph(textMeasurer: WrappingTextMeasurer())
    let surface = graph.addSurface(
      HStack {
        Text("PortableSwiftUI")
        Spacer()
      }
      .frame(width: 150)
    )

    _ = graph.render(surface: surface, in: Size(width: 200, height: 100))
    let root = try #require(graph.accessibilityTree(for: surface))
    let text = try #require(findNode(label: "PortableSwiftUI", in: root))
    // 15 characters of 7.8 pt on one line: the Text is less flexible than the Spacer, so it is sized before it, to
    // the 142 pt left less the Spacer's minimum, and takes its ideal width; it used to be offered half of the 150 pt
    // and to wrap mid-word. The frame of 150 pt is centered in the 200 pt surface.
    #expect(text.info.bounds == Rect(x: 25, y: 40, width: 117, height: 20), "\(text.info.bounds)")
  }
}

/// A measurer of a text that wraps between its characters: a line is as wide as it is allowed, at least one character,
/// and every line is 20 pt high.
@MainActor
private struct WrappingTextMeasurer: TextMeasurer {
  func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?) -> TextMetrics {
    let natural = Double(text.count) * 7.8
    let width: Double =
      switch proposedWidth {
      case .some(let proposed) where proposed.isFinite: max(7.8, min(proposed, natural))
      default: natural
      }
    let lines = max(1, Int((natural / width).rounded(.up)))
    return TextMetrics(
      size: Size(width: width, height: Double(lines) * 20), firstBaseline: 16, capHeight: 9.458)
  }
}

private func findNode(label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label: label, in: child) { return found }
  }
  return nil
}
