import PortableSwiftUI
import Testing

@MainActor
struct ShapeAndContentShapeTests {
  private let canvas = Size(width: 200, height: 200)

  private func ops(_ view: some View) -> [DrawOp] {
    let graph = ViewGraph()
    return graph.render(surface: graph.addSurface(view), in: canvas)
  }

  @Test func `a LinearGradient of one stop is a solid fill, as a gradient takes two`() {
    let gradient = LinearGradient(
      stops: [Gradient.Stop(color: .red, location: 0.25)], startPoint: .top, endPoint: .bottom)
    let solid: DrawOp = .fillRect(Rect(x: 80, y: 90, width: 40, height: 20), .red)
    #expect(ops(gradient.frame(width: 40, height: 20)) == [solid])
  }

  @Test func `a strokeBorder as wide as its shape or wider fills the shape and stays inside it`() {
    let frame = Rect(x: 95, y: 95, width: 10, height: 10)
    for lineWidth in [10.0, 20.0] {
      #expect(
        ops(Rectangle().strokeBorder(.red, lineWidth: lineWidth).frame(width: 10, height: 10))
          == [.fillRect(frame, .red)])
      #expect(
        ops(
          RoundedRectangle(cornerRadius: 3).strokeBorder(.red, lineWidth: lineWidth)
            .frame(width: 10, height: 10)) == [.fillSquircle(frame, cornerRadius: 3, .red)])
      #expect(
        ops(Circle().strokeBorder(.red, lineWidth: lineWidth).frame(width: 10, height: 10))
          == [.fillRoundedRect(frame, cornerRadius: 5, .red)])
    }
  }

  @Test func `a strokeBorder of a width that is not a positive finite number draws nothing`() {
    for lineWidth in [0, -4, Double.nan, Double.infinity] {
      #expect(
        ops(Rectangle().strokeBorder(.red, lineWidth: lineWidth).frame(width: 10, height: 10)) == []
      )
      #expect(
        ops(
          RoundedRectangle(cornerRadius: 3).strokeBorder(.red, lineWidth: lineWidth)
            .frame(width: 10, height: 10)) == [])
    }
  }

  @Test func `a shape is filled and stroked in a ShapeStyle as the view around it resolves it`() {
    let frame = Rect(x: 90, y: 90, width: 20, height: 20)
    let inset = Rect(x: 91, y: 91, width: 18, height: 18)
    let square = Rectangle()
    #expect(
      ops(square.fill(.tint).frame(width: 20, height: 20).tint(.purple))
        == [.fillRect(frame, .purple)])
    #expect(
      ops(square.stroke(TintShapeStyle(), lineWidth: 2).frame(width: 20, height: 20).tint(.purple))
        == [.strokeRoundedRect(frame, cornerRadius: 0, lineWidth: 2, .purple)])
    #expect(
      ops(square.strokeBorder(.tint, lineWidth: 2).frame(width: 20, height: 20).tint(.purple))
        == [.strokeRoundedRect(inset, cornerRadius: 0, lineWidth: 2, .purple)])
  }

  @Test func `a shape's primary and secondary are the ink around it`() {
    let frame = Rect(x: 90, y: 90, width: 20, height: 20)
    let inset = Rect(x: 91, y: 91, width: 18, height: 18)
    let square = Rectangle()
    let secondary = Color.red.opacity(0.5 / Color.primary.alpha)
    #expect(
      ops(square.fill(.primary).frame(width: 20, height: 20).foregroundStyle(.red))
        == [.fillRect(frame, .red)])
    #expect(
      ops(
        square.stroke(.secondary, lineWidth: 2).frame(width: 20, height: 20).foregroundStyle(.red))
        == [.strokeRoundedRect(frame, cornerRadius: 0, lineWidth: 2, secondary)])
    #expect(
      ops(
        square.strokeBorder(.secondary, lineWidth: 2).frame(width: 20, height: 20)
          .foregroundStyle(.red))
        == [.strokeRoundedRect(inset, cornerRadius: 0, lineWidth: 2, secondary)])
  }
}
