import PortableSwiftUI
import Testing

/// The `TextMetrics` of the Tier 1 measurer.
@MainActor
struct TextMeasurementTests {
  @Test
  func
    `FixedWidthTextMeasurer measures Inter's cap height and a baseline that centers the capitals`()
  {
    let measurer = FixedWidthTextMeasurer(characterWidthFactor: 0.5)
    let style = TextStyle(families: ["Test Sans"], size: 13, color: .black)

    // One line of 13 pt: 17 pt high, of which the capital letters take 13 * 1490 / 2048 = 9.458.
    let metrics = measurer.measureMetrics("Sample", style: style, proposedWidth: nil)
    #expect(
      metrics
        == TextMetrics(
          size: Size(width: 32.5, height: 17), firstBaseline: 13.22900390625,
          capHeight: 9.4580078125))
    #expect(metrics.size == measurer.measure("Sample", style: style, proposedWidth: nil))
    #expect(metrics.firstBaseline == (17 + metrics.capHeight) / 2)
    #expect(metrics.capHeight == 13 * FixedWidthTextMeasurer.capHeightRatio)
    #expect(FixedWidthTextMeasurer.capHeightRatio == 1490.0 / 2048.0)

    // Two lines keep the first baseline where it is.
    let wrapped = measurer.measureMetrics("Sample\nWorld", style: style, proposedWidth: nil)
    #expect(wrapped.size == Size(width: 32.5, height: 34))
    #expect(wrapped.firstBaseline == metrics.firstBaseline)
    #expect(wrapped.capHeight == metrics.capHeight)
  }
}
