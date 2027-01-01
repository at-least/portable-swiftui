import PortableSwiftUI
import Testing

@Suite struct DrawOpTests {
  private let red = Color(red: 1, green: 0, blue: 0)
  private let rect = Rect(x: 1, y: 2.5, width: 30, height: 40)

  @Test func `the snapshot has a line for each command`() {
    let style = TextStyle(families: ["Latin", "CJK"], size: 13, weight: .bold, color: red)
    let frame: [DrawOp] = [
      .fill(red), .save, .clip(rect), .translate(x: 0.1, y: -2), .fillRect(rect, red),
      .fillRoundedRect(rect, cornerRadius: 6, Color(red: 0, green: 0.5, blue: 0, opacity: 0.25)),
      .strokeRoundedRect(rect, cornerRadius: 6, lineWidth: 1, red),
      .shadow(rect, cornerRadius: 6, elevation: 4, red),
      .text("a\n\"哈\"", style, at: Point(x: 3, y: 4), width: 100), .restore,
    ]
    #expect(
      frame.snapshot == """
        fill rgba(1, 0, 0, 1)
        save
        clip (1, 2.5, 30, 40)
        translate x=0.1 y=-2
        fillRect (1, 2.5, 30, 40) rgba(1, 0, 0, 1)
        fillRoundedRect (1, 2.5, 30, 40) radius=6 rgba(0, 0.5, 0, 0.25)
        strokeRoundedRect (1, 2.5, 30, 40) radius=6 line=1 rgba(1, 0, 0, 1)
        shadow (1, 2.5, 30, 40) radius=6 elevation=4 rgba(1, 0, 0, 1)
        text "a\\n\\"哈\\"" at=(3, 4) width=100 font=["Latin", "CJK"] size=13 weight=bold rgba(1, 0, 0, 1)
        restore

        """)
  }

  @Test func `commands are equal by value and differ by any part`() {
    #expect(DrawOp.fillRect(rect, red) == DrawOp.fillRect(rect, red))
    var moved = rect
    moved.x += 0.000_001
    #expect(DrawOp.fillRect(rect, red) != DrawOp.fillRect(moved, red))
    #expect([DrawOp.fillRect(rect, red)].snapshot != [DrawOp.fillRect(moved, red)].snapshot)
    #expect(DrawOp.fillRect(rect, red) != DrawOp.fillRoundedRect(rect, cornerRadius: 0, red))
  }
}

@Suite struct AccessibilityInfoTests {
  @Test func `an element is equal by all that a reader is told of it`() {
    let field = AccessibilityInfo(
      role: .textField, label: "Name", value: "哈囉", bounds: Rect(x: 0, y: 0, width: 10, height: 10),
      actions: [.focus, .setValue])
    var other = field
    #expect(field == other)
    other.value = "哈"
    #expect(field != other)
    other = field
    other.actions = [.focus]
    #expect(field != other)
  }
}
