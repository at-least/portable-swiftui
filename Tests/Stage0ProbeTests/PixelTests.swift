import Foundation
import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

private let red = Color(red: 1, green: 0, blue: 0)
private let clear = Pixel(0, 0, 0, 0)

/// P1-2.
// Serialized: each test makes its own `OffscreenRenderer`, and many `lavapipe` devices and LLVM JIT contexts at
// once exhaust the memory of `windows-2022`.
@MainActor
@Suite(.serialized)
struct PixelTests {
  private func image(_ frame: [DrawOp], scale: Double = 1) throws -> PixelImage {
    let renderer = try OffscreenRenderer(fonts: try TestFonts.registry())
    return try renderer.image(
      of: frame, size: PortableSwiftUI.Size(width: 64, height: 64), scale: scale)
  }

  /// The pixels of these tests are lavapipe's on Linux: another driver may round otherwise.
  @Test(.enabled(if: Machine.isLinux, "lavapipe is Linux's software Vulkan driver"))
  func theDriverIsLavapipe() throws {
    let name = try OffscreenRenderer(fonts: try TestFonts.registry()).deviceName()
    #expect(
      name.hasPrefix("llvmpipe"), "set VK_LOADER_DRIVERS_SELECT='lvp_icd*' as one-gate.json does")
  }

  @Test func colorsAreExactAndMultipliedByTheAlphaWithTheTopRowFirst() throws {
    let image = try image([
      .fillRect(PortableSwiftUI.Rect(x: 0, y: 0, width: 32, height: 32), red),
      .fillRect(
        PortableSwiftUI.Rect(x: 32, y: 0, width: 32, height: 32),
        Color(red: 0, green: 1, blue: 0, opacity: 0.5)
      ),
      .fillRect(
        PortableSwiftUI.Rect(x: 0, y: 32, width: 32, height: 32), Color(red: 0, green: 0, blue: 1)),
    ])
    print(
      "P1-2: red \(image[8, 8]), half green \(image[40, 8]), blue \(image[8, 40]), nothing \(image[40, 40])"
    )
    #expect(image[8, 8] == Pixel(255, 0, 0, 255))
    #expect(image[40, 8] == Pixel(0, 128, 0, 128))
    #expect(image[8, 40] == Pixel(0, 0, 255, 255))
    #expect(image[40, 40] == clear)
  }

  @Test func aRoundedRectanglesCornersAreEmpty() throws {
    let image = try image([
      .fillRoundedRect(
        PortableSwiftUI.Rect(x: 8, y: 8, width: 48, height: 48), cornerRadius: 12, red)
    ])
    for (x, y) in [(8, 8), (55, 8), (8, 55), (55, 55)] { #expect(image[x, y] == clear) }
    for (x, y) in [(32, 32), (32, 8), (8, 32), (55, 32), (32, 55)] {
      #expect(image[x, y] == Pixel(255, 0, 0, 255))
    }
  }

  @Test func textIsDrawnAtItsPlaceAndNowhereElse() throws {
    let style = TextStyle(families: [TestFonts.chinese], size: 24, color: red)
    let image = try image([.text("你", style, at: PortableSwiftUI.Point(x: 30, y: 20), width: 34)])
    let inked = (0..<64 * 64).map { (x: $0 % 64, y: $0 / 64) }.filter {
      image[$0.x, $0.y].alpha > 0
    }
    #expect(inked.count > 100)
    #expect(inked.allSatisfy { $0.x >= 29 && $0.x <= 55 && $0.y >= 20 && $0.y <= 56 })
    #expect(inked.contains { image[$0.x, $0.y] == Pixel(255, 0, 0, 255) })
  }

  @Test func clipTranslationAndScaleApplyInTheirOrder() throws {
    let image = try image(
      [
        .save, .translate(x: 16, y: 16),
        .clip(PortableSwiftUI.Rect(x: 0, y: 0, width: 16, height: 16)),
        .fill(red),
        .restore,
        .fillRect(PortableSwiftUI.Rect(x: 0, y: 0, width: 4, height: 4), red),
      ], scale: 2)
    #expect(image.width == 128)
    // The rect clip of the pinned Impeller, on its 4x MSAA surfaces, keeps no sample right of its right edge
    // or below its bottom edge. Of the pixel column left of and the row above a rect clip's left/top edge,
    // Debian 13 Mesa lavapipe keeps 2/4 MSAA samples, and Windows Mesa 26.3.3 lavapipe clips cleanly to clear.
    if Machine.isWindows {
      #expect(image[31, 40] == clear)
    } else {
      #expect(image[31, 40] == Pixel(128, 0, 0, 128))
    }
    #expect(image[30, 40] == clear)
    #expect(image[32, 32] == Pixel(255, 0, 0, 255))
    #expect(image[63, 63] == Pixel(255, 0, 0, 255))
    #expect(image[64, 40] == clear)
    #expect(image[7, 7] == Pixel(255, 0, 0, 255))
  }

  /// Read back by another program's decoder.
  @Test(.enabled(if: Machine.isLinux, "python3 is asked, which only the Linux machines install"))
  func thePNGHoldsThePixels() async throws {
    let image = PixelImage(width: 2, height: 1, bytes: [255, 0, 0, 255, 0, 64, 0, 128])
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
    try image.pngData().write(to: file)
    defer { #expect(throws: Never.self) { try FileManager.default.removeItem(at: file) } }
    let decode = """
      import struct, sys, zlib
      data = open(sys.argv[1], "rb").read()
      assert data[:8] == b"\\x89PNG\\r\\n\\x1a\\n"
      at, pixels = 8, b""
      while at < len(data):
          size, kind = struct.unpack(">I4s", data[at:at + 8])
          body = data[at + 8:at + 8 + size]
          assert zlib.crc32(kind + body) == struct.unpack(">I", data[at + 8 + size:at + 12 + size])[0]
          pixels += body if kind == b"IDAT" else b""
          at += 12 + size
      print(zlib.decompress(pixels).hex())
      """
    let printed = try await Command("/usr/bin/python3", ["-I", "-c", decode, file.path]).output(
      within: .seconds(20))
    #expect(printed == "00ff0000ff00800080\n")
  }
}
