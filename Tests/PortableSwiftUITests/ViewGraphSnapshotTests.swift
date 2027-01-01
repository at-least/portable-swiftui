import PortableSwiftUI
import Testing

@MainActor
struct ViewGraphSnapshotTests {
  @Test func `declarative card matches exact DrawOp snapshot`() {
    let graph = ViewGraph(
      textMeasurer: FixedWidthTextMeasurer(characterWidthFactor: 0.6, lineHeightFactor: 1.25))
    let surface = graph.addSurface(
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .center, spacing: 6) {
          Text("Card")
            .font(.headline)
            .foregroundStyle(Color(red: 0.1, green: 0.1, blue: 0.12))
          Spacer()
          RoundedRectangle(cornerRadius: 4)
            .fill(Color.blue)
            .frame(width: 24, height: 12)
        }
        Text("Detail")
          .font(.body)
          .foregroundStyle(Color(red: 0.4, green: 0.4, blue: 0.45))
          .opacity(0.8)
      }
      .padding(12)
      .frame(width: 160)
      .background {
        RoundedRectangle(cornerRadius: 10)
          .fill(Color.white)
      }
      .overlay {
        RoundedRectangle(cornerRadius: 10)
          .stroke(Color(red: 0, green: 0, blue: 0, opacity: 0.15), lineWidth: 1)
      }
      .shadow(color: Color(red: 0, green: 0, blue: 0, opacity: 0.2), radius: 6, x: 0, y: 3)
    )

    let snapshot = graph.render(surface: surface, in: Size(width: 200, height: 120)).snapshot
    let expected = """
      blurShadow (20, 27, 160, 66) radius=0 continuous=false offset=(0, 3) sigma=6 spread=0 rgba(0, 0, 0, 0.2)
      fillSquircle (20, 27, 160, 66) radius=10 rgba(1, 1, 1, 1)
      text "Card" at=(32, 39) width=31.2 font=[] size=13 weight=bold rgba(0.1, 0.1, 0.12, 1)
      fillSquircle (144, 41.5, 24, 12) radius=4 rgba(0, 0.478, 1, 1)
      saveLayer (32, 64, 46.8, 17) opacity=0.8
      text "Detail" at=(32, 64) width=46.8 font=[] size=13 weight=regular rgba(0.4, 0.4, 0.45, 1)
      restore
      strokeSquircle (20, 27, 160, 66) radius=10 line=1 rgba(0, 0, 0, 0.15)

      """
    #expect(snapshot == expected)
  }
}
