import PortableSwiftUI
import Testing

@MainActor
struct ImageBufferCropTests {
  /// A 4x3 image whose every byte is its own index, so that a crop says which bytes it took.
  private func numbered() throws -> ImageBuffer {
    try ImageBuffer(width: 4, height: 3, rgbaBytes: (0..<48).map { UInt8($0) })
  }

  /// The bytes of the pixels of `columns` in `rows` of `numbered()`.
  private func bytes(columns: Range<Int>, rows: Range<Int>) -> [UInt8] {
    rows.flatMap { row in
      columns.flatMap { column in (0..<4).map { UInt8((row * 4 + column) * 4 + $0) } }
    }
  }

  @Test func `a crop copies exactly the pixels of its rect`() throws {
    let crop = try #require(try numbered().cropping(to: Rect(x: 1, y: 1, width: 2, height: 2)))
    #expect(crop.width == 2)
    #expect(crop.height == 2)
    #expect(crop.rgbaBytes == bytes(columns: 1..<3, rows: 1..<3))
    let whole = try numbered().cropping(to: Rect(x: 0, y: 0, width: 4, height: 3))
    #expect(whole == (try numbered()))
  }

  @Test func `a crop that overlaps the edges is cut to the image`() throws {
    let topLeft = try #require(try numbered().cropping(to: Rect(x: -2, y: -1, width: 3, height: 2)))
    #expect((topLeft.width, topLeft.height) == (1, 1))
    #expect(topLeft.rgbaBytes == bytes(columns: 0..<1, rows: 0..<1))
    let bottomRight = try #require(
      try numbered().cropping(to: Rect(x: 2, y: 2, width: 1e300, height: 1e300)))
    #expect((bottomRight.width, bottomRight.height) == (2, 1))
    #expect(bottomRight.rgbaBytes == bytes(columns: 2..<4, rows: 2..<3))
  }

  @Test func `a crop takes every pixel a fractional rect touches`() throws {
    let crop = try #require(
      try numbered().cropping(to: Rect(x: 0.5, y: 1.25, width: 2, height: 0.5)))
    #expect((crop.width, crop.height) == (3, 1))
    #expect(crop.rgbaBytes == bytes(columns: 0..<3, rows: 1..<2))
  }

  @Test(arguments: [
    Rect(x: 0, y: 0, width: 0, height: 1), Rect(x: 0, y: 0, width: 1, height: 0),
    Rect(x: 0.5, y: 0, width: 0, height: 1), Rect(x: 0, y: 0.5, width: 1, height: 0),
    Rect(x: 1.75, y: 0, width: -0.5, height: 1), Rect(x: 0, y: 1.75, width: 1, height: -0.5),
    Rect(x: 2, y: 2, width: -1, height: 1), Rect(x: 2, y: 2, width: 1, height: -1),
    Rect(x: 4, y: 0, width: 1, height: 1), Rect(x: 0, y: 3, width: 1, height: 1),
    Rect(x: -1, y: 0, width: 1, height: 1), Rect(x: 1e300, y: 0, width: 1, height: 1),
    Rect(x: .nan, y: 0, width: 1, height: 1), Rect(x: 0, y: .infinity, width: 1, height: 1),
    Rect(x: 0, y: 0, width: .infinity, height: 1), Rect(x: 0, y: 0, width: 1, height: .nan),
  ])
  func `a crop of no pixel is nil`(rect: Rect) throws {
    #expect(try numbered().cropping(to: rect) == nil)
  }
}
