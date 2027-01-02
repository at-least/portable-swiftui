import Foundation
import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIImpeller

struct ImageLoaderTests {
  @Test func aPixelImagesPNGDecodesToThePixelsItWasWrittenFrom() throws {
    // Large enough for more than one stored block of 65,535 bytes.
    let (width, height) = (200, 100)
    var premultiplied: [UInt8] = []
    for index in 0..<(width * height) {
      let alpha = [0, 255, 128, 51, 1][index % 5]
      let colors = [index % 256, (index / 3) % 256, 255].map { $0 * alpha / 255 }
      premultiplied += colors.map { UInt8($0) } + [UInt8(alpha)]
    }
    let png = PixelImage(width: width, height: height, bytes: premultiplied).pngData()
    let decoded = try ImageLoader.decodePNG(png)
    #expect(decoded.width == width)
    #expect(decoded.height == height)
    #expect(decoded.rgbaBytes == premultiplied)
  }

  @Test func theGoldenPNGsDecodeToThePixelsThatWriteThemAgain() throws {
    var count = 0
    for directory in [SnapshotBaselines.sharedDirectory, SnapshotBaselines.platformDirectory] {
      let files = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil)
      for file in files where file.pathExtension == "png" {
        let decoded = try ImageLoader.loadPNG(contentsOf: file)
        let written = PixelImage(
          width: decoded.width, height: decoded.height, bytes: decoded.rgbaBytes
        ).pngData()
        #expect(try written == Data(contentsOf: file), "\(file.lastPathComponent)")
        count += 1
      }
    }
    #expect(count == 12)
  }

  @Test func theColorsOfADecodedPixelAreMultipliedByItsAlpha() throws {
    let png = PNG.file(idat: PNG.stored([0, 200, 100, 50, 128]))
    #expect(try ImageLoader.decodePNG(png).rgbaBytes == [100, 50, 25, 128])
    let clear = PNG.file(idat: PNG.stored([0, 200, 100, 50, 0]))
    #expect(try ImageLoader.decodePNG(clear).rgbaBytes == [0, 0, 0, 0])
  }

  @MainActor
  @Test func aDecodedTranslucentPixelIsDrawnOverWhatLiesUnderItByItsAlpha() throws {
    // White at an alpha of a half over black is half white, not white.
    let buffer = try ImageLoader.decodePNG(PNG.file(idat: PNG.stored([0, 255, 255, 255, 128])))
    let rect = Rect(x: 0, y: 0, width: 8, height: 8)
    let image = try SharedOffscreenRenderer.renderer(.noto).image(
      of: [
        .fillRect(rect, Color(red: 0, green: 0, blue: 0)), .image(buffer, in: rect),
      ], size: Size(width: 8, height: 8), scale: 1)
    let pixel = image[4, 4]
    #expect((127...129).contains(pixel.red), "\(pixel)")
    #expect(pixel.alpha == 255)
  }

  /// A header may declare far more than its image data holds, so the room for the scanlines grows with what the
  /// stream gives.
  @Test func theInflatedBytesTakeNoRoomBeforeTheStreamGivesThem() throws {
    let stream = PNG.stored([0, 1, 2, 3, 4])
    var inflater = Inflater(input: stream, position: 2, maxBytes: 128 << 20)
    #expect(inflater.output.capacity < 1 << 20)
    try inflater.run()
    #expect(inflater.output == [0, 1, 2, 3, 4])
    #expect(inflater.output.capacity < 1 << 20)
  }

  @Test func theRoomForInflatedBytesNeverPassesTheCap() throws {
    var bits = BitWriter()
    bits.write(1, count: 1)
    bits.write(1, count: 2)
    bits.writeCode(0b0011_0000, count: 8)
    // 400 copies of 258 bytes from one byte back: 103,201 bytes in all.
    for _ in 0..<400 {
      bits.writeCode(0b1100_0101, count: 8)
      bits.writeCode(0, count: 5)
    }
    bits.writeCode(0, count: 7)
    var inflater = Inflater(input: bits.bytes, position: 0, maxBytes: 103_201)
    try inflater.run()
    #expect(inflater.output.count == 103_201)
    // The allocator may round a request up, by far less than a doubling past the cap would.
    #expect(inflater.output.capacity < 103_201 + 8_192)
  }

  /// PNG's specification has a decoder ignore the bits of a tRNS sample above the image's bit depth.
  @Test func theBitsOfATRNSSampleAboveTheBitDepthAreIgnored() throws {
    let png = PNG.assemble([
      PNG.header(width: 1, height: 1, colorType: 0), PNG.chunk("tRNS", [1, 7]),
      PNG.chunk("IDAT", PNG.stored([0, 7])), PNG.chunk("IEND", []),
    ])
    #expect(try ImageLoader.decodePNG(png).rgbaBytes == [0, 0, 0, 0])
  }

  @Test func aBaselineThatAnotherEncoderCompressedIsRead() throws {
    let data = try pngBytes(Fixture.rgb)
    let decoded = try ImageLoader.decodePNG(data)
    try withTemporaryDirectory { directory in
      try data.write(to: directory.appending(path: "rgb.png", directoryHint: .notDirectory))
      let status = try PixelSnapshot.verify(
        PixelImage(width: decoded.width, height: decoded.height, bytes: decoded.rgbaBytes),
        named: "rgb", in: directory, tolerance: .exact, environment: [:])
      #expect(status == .matched(maxChannelDelta: 0, differingPixels: 0, totalPixels: 130))
    }
  }

  @Test func fixedHuffmanBlocksWithAllFiveScanlineFiltersDecode() throws {
    #expect(try firstBlockType(Fixture.rgbaFixed) == 1)
    #expect(try decoded(Fixture.rgbaFixed) == picture(width: 13, height: 10, Pattern.rgba))
  }

  @Test func dynamicHuffmanBlocksDecode() throws {
    #expect(try firstBlockType(Fixture.rgbaDynamic) == 2)
    #expect(try decoded(Fixture.rgbaDynamic) == picture(width: 40, height: 30, Pattern.rgba))
  }

  @Test func rgbDecodesOpaque() throws {
    #expect(
      try decoded(Fixture.rgb)
        == picture(width: 13, height: 10) { x, y in
          Array(Pattern.rgba(x, y)[0..<3]) + [255]
        })
  }

  @Test func theColorThatTRNSNamesIsTransparentInRGB() throws {
    let key = Array(Pattern.rgba(3, 2)[0..<3])
    #expect(
      try decoded(Fixture.rgbKeyed)
        == picture(width: 13, height: 10) { x, y in
          let color = Array(Pattern.rgba(x, y)[0..<3])
          return color + [color == key ? 0 : 255]
        })
  }

  @Test func grayscaleDecodes() throws {
    #expect(
      try decoded(Fixture.gray)
        == picture(width: 13, height: 10) { x, y in
          Pattern.level(Pattern.gray(x, y), alpha: 255)
        })
  }

  @Test func theLevelThatTRNSNamesIsTransparentInGrayscale() throws {
    #expect(
      try decoded(Fixture.grayKeyed)
        == picture(width: 13, height: 10) { x, y in
          let level = Pattern.gray(x, y)
          return Pattern.level(level, alpha: level == Pattern.gray(3, 2) ? 0 : 255)
        })
  }

  @Test func grayscaleWithAlphaDecodes() throws {
    #expect(
      try decoded(Fixture.grayAlpha)
        == picture(width: 13, height: 10) { x, y in
          Pattern.level(Pattern.gray(x, y), alpha: Pattern.rgba(x, y)[3])
        })
  }

  @Test(arguments: [Fixture.palette8, Fixture.palette4])
  func anIndexedImageTakesItsColorsAndAlphasFromPLTEAndTRNS(png: String) throws {
    #expect(
      try decoded(png)
        == picture(width: 13, height: 10) { x, y in
          let entry = (x + 3 * y) % 16
          let alphas: [UInt8] = [0, 64, 128, 192, 250]
          return [
            UInt8(entry * 16), UInt8(255 - entry * 16), UInt8(entry * 37 % 256),
            entry < alphas.count ? alphas[entry] : 255,
          ]
        })
  }

  @Test func oneAndTwoBitGrayscaleSpreadsOverTheWholeRange() throws {
    #expect(
      try decoded(Fixture.gray1)
        == picture(width: 13, height: 10) { x, y in
          Pattern.level(UInt8((x + y) % 2 * 255), alpha: 255)
        })
    #expect(
      try decoded(Fixture.gray2)
        == picture(width: 13, height: 10) { x, y in
          Pattern.level(UInt8((x + y) % 4 * 85), alpha: 255)
        })
  }

  @Test func sixteenBitSamplesAreRoundedToEight() throws {
    #expect(
      try decoded(Fixture.rgba16)
        == picture(width: 13, height: 10) { x, y in
          (0..<4).map { channel in
            let sample = (x * 5003 + y * 911 + channel * 16_411) & 0xFFFF
            return UInt8((Double(sample) * 255 / 65_535).rounded())
          }
        })
  }

  @Test func adam7InterlacedImagesDecode() throws {
    #expect(try decoded(Fixture.rgbaAdam7) == picture(width: 13, height: 10, Pattern.rgba))
    // Too narrow and low for several of the seven passes to hold a pixel.
    #expect(try decoded(Fixture.rgbaAdam7Narrow) == picture(width: 3, height: 2, Pattern.rgba))
    #expect(
      try decoded(Fixture.gray2Adam7)
        == picture(width: 9, height: 9) { x, y in
          Pattern.level(UInt8((x + y) % 4 * 85), alpha: 255)
        })
  }

  @Test func bytesThatAreNoPNGAreRefused() {
    #expect(failure(Data()) == .invalidSignature)
    #expect(failure(Data("not a picture at all".utf8)) == .invalidSignature)
  }

  @Test func aDamagedChunkIsRefusedByItsCRC() {
    var bytes = Array(PNG.file(idat: PNG.stored([0, 1, 2, 3, 4])))
    // The first byte of IDAT's body: 8 of signature, 25 of IHDR, 8 of IDAT's length and type.
    bytes[41] ^= 1
    #expect(failure(Data(bytes)) == .crcMismatch(chunk: "IDAT"))
  }

  @Test func chunksCutOffOrOutOfPlaceAreRefused() {
    let good = PNG.file(idat: PNG.stored([0, 1, 2, 3, 4]))
    #expect(failure(good) == nil)
    expectInvalidChunk(good.dropLast(12))
    expectInvalidChunk(good.dropLast(3))
    let header = PNG.header(width: 1, height: 1)
    let data = PNG.chunk("IDAT", PNG.stored([0, 1, 2, 3, 4]))
    let end = PNG.chunk("IEND", [])
    expectInvalidChunk(PNG.assemble([data, header, end]))
    expectInvalidChunk(PNG.assemble([header, header, data, end]))
    expectInvalidChunk(PNG.assemble([header, end]))
    expectInvalidChunk(PNG.assemble([header, PNG.chunk("ABCD", []), data, end]))
    expectInvalidChunk(PNG.assemble([header, data, PNG.chunk("teXt", []), data, end]))
  }

  @Test func formatsThatPNGDoesNotDefineAreRefused() {
    #expect(failure(PNG.file(colorType: 5, idat: [])) == .unsupportedColorType(5))
    #expect(
      failure(PNG.file(bitDepth: 4, colorType: 6, idat: []))
        == .unsupportedBitDepth(bitDepth: 4, colorType: 6))
    #expect(failure(PNG.file(interlace: 2, idat: [])) == .unsupportedInterlaceMethod(2))
  }

  @Test func aMissingPaletteAndAWrongTRNSAreRefused() {
    #expect(failure(PNG.file(colorType: 3, idat: PNG.stored([0, 0]))) == .missingPalette)
    let outOfRange = PNG.assemble([
      PNG.header(width: 1, height: 1, colorType: 3), PNG.chunk("PLTE", [1, 2, 3]),
      PNG.chunk("IDAT", PNG.stored([0, 1])), PNG.chunk("IEND", []),
    ])
    guard case .invalidPalette = failure(outOfRange) else {
      Issue.record("an entry past the palette gave \(String(describing: failure(outOfRange)))")
      return
    }
    let tooMany = PNG.assemble([
      PNG.header(width: 1, height: 1, colorType: 3), PNG.chunk("PLTE", [1, 2, 3]),
      PNG.chunk("tRNS", [1, 2]),
    ])
    let besideAlpha = PNG.assemble([
      PNG.header(width: 1, height: 1), PNG.chunk("tRNS", [0, 0]),
    ])
    for png in [tooMany, besideAlpha] {
      guard case .invalidTransparency = failure(png) else {
        Issue.record("a wrong tRNS gave \(String(describing: failure(png)))")
        continue
      }
    }
  }

  @Test func aWrongAdler32IsRefused() {
    var stream = PNG.stored([0, 1, 2, 3, 4])
    stream[stream.count - 1] ^= 1
    guard case .adler32Mismatch = failure(PNG.file(idat: stream)) else {
      Issue.record("a wrong Adler-32 gave \(String(describing: failure(PNG.file(idat: stream))))")
      return
    }
  }

  @Test func aCutOffImageStreamIsRefused() {
    let stream = PNG.stored([0, 1, 2, 3, 4])
    for length in [4, stream.count - 5] {
      expectInvalidDeflate(PNG.file(idat: Array(stream.prefix(length))))
    }
    // A whole stream with fewer scanline bytes than IHDR asks for.
    guard case .invalidImageData = failure(PNG.file(idat: PNG.stored([0, 1]))) else {
      Issue.record("too few scanline bytes were not refused as image data")
      return
    }
  }

  @Test(
    arguments: [
      [0x79, 0x01], [0x88, 0x1C], [0x78, 0x02], [0x78, 0x20],
    ] as [[UInt8]])
  func anInvalidZlibHeaderIsRefused(header: [UInt8]) {
    guard case .invalidZlibHeader = failure(PNG.file(idat: header + [0, 0, 0, 0])) else {
      Issue.record("zlib header \(header) was not refused as one")
      return
    }
  }

  /// Dynamic blocks whose code-length code has 19 codes of one bit (too many), one code of two bits (too few), and
  /// none at all.
  @Test(arguments: [(count: 19, length: 1), (count: 1, length: 2), (count: 0, length: 0)])
  func aDynamicBlockWithAnInvalidHuffmanTreeIsRefused(tree: (count: Int, length: Int)) {
    var bits = BitWriter()
    bits.write(1, count: 1)
    bits.write(2, count: 2)
    bits.write(0, count: 5)
    bits.write(0, count: 5)
    bits.write(15, count: 4)
    for symbol in 0..<19 { bits.write(symbol < tree.count ? tree.length : 0, count: 3) }
    expectInvalidDeflate(PNG.file(idat: [0x78, 0x01] + bits.bytes + [0, 0, 0, 1]))
  }

  @Test func hugeDeclaredDimensionsAreRefusedBeforeTheImageData() {
    #expect(
      failure(PNG.file(width: 100_000, height: 100_000, idat: []))
        == .dimensionLimitExceeded(width: 100_000, height: 100_000, maxDimension: 16_384))
    #expect(
      failure(PNG.file(width: 16_384, height: 16_384, idat: []))
        == .outputLimitExceeded(bytes: 1 << 30, limit: 64 << 20))
    let widest = PNG.file(width: 0xFFFF_FFFF, height: 0xFFFF_FFFF, idat: [])
    #expect(throws: ImageLoaderError.outputLimitExceeded(bytes: Int.max, limit: Int.max)) {
      try ImageLoader.decodePNG(widest, maxDimension: Int.max, maxOutputBytes: Int.max)
    }
    let small = PNG.file(width: 16, height: 16, idat: [])
    #expect(throws: ImageLoaderError.outputLimitExceeded(bytes: 1024, limit: 100)) {
      try ImageLoader.decodePNG(small, maxOutputBytes: 100)
    }
  }

  /// A stream of some 160 kB that gives 25 MB stops at the first copy past what its `IHDR` asks for.
  @Test func aDecompressionBombStopsAtTheSizeItsHeaderDeclares() {
    var bits = BitWriter()
    bits.write(1, count: 1)
    bits.write(1, count: 2)
    // A literal zero, then 100,000 copies of 258 bytes from one byte back.
    bits.writeCode(0b0011_0000, count: 8)
    for _ in 0..<100_000 {
      bits.writeCode(0b1100_0101, count: 8)
      bits.writeCode(0, count: 5)
    }
    bits.writeCode(0, count: 7)
    let bomb = PNG.file(idat: [0x78, 0x01] + bits.bytes + [0, 0, 0, 0])
    #expect(failure(bomb) == .outputLimitExceeded(bytes: 259, limit: 5))
    // A stored block past the cap is refused before it is copied.
    let stored = PNG.file(idat: PNG.stored([UInt8](repeating: 0, count: 60_000)))
    #expect(failure(stored) == .outputLimitExceeded(bytes: 60_000, limit: 5))
  }

  @Test func aFileLargerThanTheLimitIsRefused() throws {
    let png = PNG.file(idat: PNG.stored([0, 1, 2, 3, 255]))
    try withTemporaryDirectory { directory in
      let file = directory.appending(path: "one.png", directoryHint: .notDirectory)
      try png.write(to: file)
      let loaded = try ImageLoader.loadPNG(contentsOf: file, maxFileBytes: png.count)
      #expect(loaded.rgbaBytes == [1, 2, 3, 255])
      #expect {
        try ImageLoader.loadPNG(contentsOf: file, maxFileBytes: png.count - 1)
      } throws: { error in
        guard case ImageLoaderError.fileTooLarge(_, let limit) = error else { return false }
        return limit == png.count - 1
      }
    }
  }

  @Test func aMissingFileADirectoryAndAWebAddressAreRefused() throws {
    try withTemporaryDirectory { directory in
      let missing = directory.appending(path: "none.png", directoryHint: .notDirectory)
      let web = try #require(URL(string: "https://example.invalid/one.png"))
      for url in [missing, directory, web] {
        #expect("\(url)") {
          try ImageLoader.loadPNG(contentsOf: url)
        } throws: { error in
          guard case ImageLoaderError.fileReadFailed = error else { return false }
          return true
        }
      }
    }
  }

  @Test(
    .enabled(if: Machine.isLinux, "Windows lets only a privileged process make a symbolic link"))
  func aSymbolicLinkIsFollowedToItsTargetsSize() throws {
    let png = PNG.file(idat: PNG.stored([0, 1, 2, 3, 255]))
    try withTemporaryDirectory { directory in
      let file = directory.appending(path: "one.png", directoryHint: .notDirectory)
      let link = directory.appending(path: "link.png", directoryHint: .notDirectory)
      try png.write(to: file)
      try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
      #expect(try ImageLoader.loadPNG(contentsOf: link).rgbaBytes == [1, 2, 3, 255])
      #expect(throws: ImageLoaderError.self) {
        try ImageLoader.loadPNG(contentsOf: link, maxFileBytes: png.count - 1)
      }
    }
  }

  @Test(
    .enabled(if: Machine.isLinux, "/dev/zero is a Linux device"))
  func aDeviceThatNeverEndsIsRefused() {
    expectNotARegularFile(URL(filePath: "/dev/zero"))
  }

  @Test(.enabled(if: Machine.isLinux, "a named pipe made by mkfifo is Linux's"))
  func aNamedPipeIsRefusedWithoutWaitingForAWriter() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let pipe = directory.appending(path: "pipe.png", directoryHint: .notDirectory)
    _ = try await Command("/usr/bin/mkfifo", [pipe.path]).output(within: .seconds(10))
    expectNotARegularFile(pipe)
  }

  @Test(.enabled(if: Machine.isLinux, "POSIX permissions do not keep a file from Windows"))
  func aFileThatMayNotBeReadIsRefused() throws {
    try withTemporaryDirectory { directory in
      let file = directory.appending(path: "locked.png", directoryHint: .notDirectory)
      try PNG.file(idat: PNG.stored([0, 1, 2, 3, 4])).write(to: file)
      try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
      #expect {
        try ImageLoader.loadPNG(contentsOf: file)
      } throws: { error in
        guard case ImageLoaderError.fileReadFailed = error else { return false }
        return true
      }
    }
  }

  @Test func resizingToTheSameSizeChangesNothing() throws {
    // The color of a transparent pixel stays too.
    let buffer = try ImageBuffer(width: 2, height: 1, rgbaBytes: [9, 8, 7, 0, 200, 100, 50, 3])
    #expect(try ImageLoader.resize(buffer, toWidth: 2, height: 1) == buffer)
  }

  @Test func doublingSamplesBetweenThePixelCenters() throws {
    let buffer = try grays([0, 100, 200, 40], width: 2)
    let doubled = try ImageLoader.resize(buffer, toWidth: 4, height: 4)
    #expect(
      try doubled
        == grays(
          [0, 25, 75, 100, 50, 59, 76, 85, 150, 126, 79, 55, 200, 160, 80, 40], width: 4))
  }

  @Test func halvingAveragesEachFourPixels() throws {
    let buffer = try grays([10, 20, 100, 100, 30, 40, 104, 104], width: 4)
    let halved = try ImageLoader.resize(buffer, toWidth: 2, height: 1)
    #expect(try halved == grays([25, 102], width: 2))
  }

  @Test func aTransparentNeighborDoesNotDarkenTheColor() throws {
    let buffer = try ImageBuffer(width: 2, height: 1, rgbaBytes: [255, 0, 0, 255, 0, 0, 0, 0])
    let mixed = try ImageLoader.resize(buffer, toWidth: 1, height: 1)
    #expect(mixed.rgbaBytes == [128, 0, 0, 128])
    let wider = try ImageLoader.resize(buffer, toWidth: 4, height: 1)
    #expect(wider.rgbaBytes == [255, 0, 0, 255, 191, 0, 0, 191, 64, 0, 0, 64, 0, 0, 0, 0])
  }

  @Test func invalidResizeSizesAreRefused() throws {
    let buffer = try grays([1], width: 1)
    for (width, height) in [(0, 1), (1, 0), (-1, 1)] {
      #expect(throws: ImageLoaderError.invalidResizeDimensions(width: width, height: height)) {
        try ImageLoader.resize(buffer, toWidth: width, height: height)
      }
    }
    #expect(
      throws: ImageLoaderError.dimensionLimitExceeded(width: 11, height: 1, maxDimension: 10)
    ) {
      try ImageLoader.resize(buffer, toWidth: 11, height: 1, maxDimension: 10)
    }
    #expect(throws: ImageLoaderError.outputLimitExceeded(bytes: 400, limit: 399)) {
      try ImageLoader.resize(buffer, toWidth: 10, height: 10, maxOutputBytes: 399)
    }
    #expect(throws: ImageLoaderError.outputLimitExceeded(bytes: Int.max, limit: 399)) {
      try ImageLoader.resize(
        buffer, toWidth: Int.max, height: 2, maxDimension: Int.max, maxOutputBytes: 399)
    }
  }
}

private func pngBytes(_ base64: String) throws -> Data {
  try #require(Data(base64Encoded: base64, options: .ignoreUnknownCharacters))
}

private func decoded(_ base64: String) throws -> ImageBuffer {
  try ImageLoader.decodePNG(pngBytes(base64))
}

/// The type of the file's first deflate block: after the two bytes of the first `IDAT`'s zlib header, its bits 1 and 2.
private func firstBlockType(_ base64: String) throws -> UInt8 {
  let data = try pngBytes(base64)
  let idat = try #require(data.range(of: Data("IDAT".utf8)))
  return data[idat.upperBound + 2] >> 1 & 3
}

private func picture(
  width: Int, height: Int, _ pixel: (Int, Int) -> [UInt8]
) throws -> ImageBuffer {
  var bytes: [UInt8] = []
  for y in 0..<height {
    for x in 0..<width {
      // The patterns hold straight colors, as the files do, and the loader's are premultiplied.
      let straight = pixel(x, y)
      let alpha = Int(straight[3])
      bytes += straight[0..<3].map { UInt8((Int($0) * alpha + 127) / 255) } + [straight[3]]
    }
  }
  return try ImageBuffer(width: width, height: height, rgbaBytes: bytes)
}

private func failure(_ data: Data) -> ImageLoaderError? {
  do {
    _ = try ImageLoader.decodePNG(data)
    return nil
  } catch {
    return error
  }
}

private func expectInvalidChunk(_ data: Data, sourceLocation: SourceLocation = #_sourceLocation) {
  let got = failure(data)
  guard case .invalidChunk = got else {
    Issue.record(
      "decodePNG gave \(String(describing: got)), not invalidChunk", sourceLocation: sourceLocation)
    return
  }
}

private func expectInvalidDeflate(_ data: Data, sourceLocation: SourceLocation = #_sourceLocation) {
  let got = failure(data)
  guard case .invalidDeflateStream = got else {
    Issue.record(
      "decodePNG gave \(String(describing: got)), not invalidDeflateStream",
      sourceLocation: sourceLocation)
    return
  }
}

private func expectNotARegularFile(_ url: URL, sourceLocation: SourceLocation = #_sourceLocation) {
  do {
    _ = try ImageLoader.loadPNG(contentsOf: url)
    Issue.record(
      "loadPNG(contentsOf: \(url.path)) gave an image, not fileReadFailed(_, \"not a regular file\")",
      sourceLocation: sourceLocation)
  } catch {
    guard case .fileReadFailed(_, "not a regular file") = error else {
      Issue.record(
        "loadPNG(contentsOf: \(url.path)) gave \(error), not fileReadFailed(_, \"not a regular file\")",
        sourceLocation: sourceLocation)
      return
    }
  }
}

private func temporaryDirectory() throws -> URL {
  let directory = FileManager.default.temporaryDirectory.appending(
    path: "portable-swiftui-image-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory
}

private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
  let directory = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  try body(directory)
}

private func grays(_ levels: [UInt8], width: Int) throws -> ImageBuffer {
  try ImageBuffer(
    width: width, height: levels.count / width,
    rgbaBytes: levels.flatMap { Pattern.level($0, alpha: 255) })
}

/// The pictures of the fixtures, as the program that wrote them computed them.
private enum Pattern {
  static func rgba(_ x: Int, _ y: Int) -> [UInt8] {
    [x * 7 + y * 3, y * 11, x * x + y, x * 13 + y * 29 + 40].map { UInt8($0 & 255) }
  }

  static func gray(_ x: Int, _ y: Int) -> UInt8 { UInt8((x * 19 + y * 23) & 255) }

  static func level(_ level: UInt8, alpha: UInt8) -> [UInt8] { [level, level, level, alpha] }
}

/// PNG files built byte by byte, mostly wrong ones.
private enum PNG {
  static func bigEndian(_ value: UInt32) -> [UInt8] {
    [24, 16, 8, 0].map { UInt8(value >> $0 & 0xFF) }
  }

  static func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
    let typed = Array(type.utf8) + body
    var crc = UInt32.max
    for byte in typed {
      crc ^= UInt32(byte)
      for _ in 0..<8 { crc = crc & 1 == 1 ? 0xEDB8_8320 ^ crc >> 1 : crc >> 1 }
    }
    return bigEndian(UInt32(body.count)) + typed + bigEndian(~crc)
  }

  static func header(
    width: UInt32, height: UInt32, bitDepth: UInt8 = 8, colorType: UInt8 = 6, interlace: UInt8 = 0
  ) -> [UInt8] {
    chunk(
      "IHDR", bigEndian(width) + bigEndian(height) + [bitDepth, colorType, 0, 0, interlace])
  }

  static func assemble(_ chunks: [[UInt8]]) -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + chunks.joined())
  }

  static func file(
    width: UInt32 = 1, height: UInt32 = 1, bitDepth: UInt8 = 8, colorType: UInt8 = 6,
    interlace: UInt8 = 0, idat: [UInt8]
  ) -> Data {
    assemble([
      header(
        width: width, height: height, bitDepth: bitDepth, colorType: colorType,
        interlace: interlace),
      chunk("IDAT", idat), chunk("IEND", []),
    ])
  }

  /// A zlib stream of one stored block.
  static func stored(_ bytes: [UInt8]) -> [UInt8] {
    var (low, high): (UInt32, UInt32) = (1, 0)
    for byte in bytes {
      low = (low + UInt32(byte)) % 65_521
      high = (high + low) % 65_521
    }
    let count = UInt16(bytes.count)
    let lengths = [count, ~count].flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    return [0x78, 0x01, 0x01] + lengths + bytes + bigEndian(high << 16 | low)
  }
}

/// Deflate's bit order: a number from its lowest bit, a Huffman code from its highest.
private struct BitWriter {
  private(set) var bytes: [UInt8] = []
  private var used = 0

  mutating func write(_ value: Int, count: Int) {
    for bit in 0..<count {
      if used % 8 == 0 { bytes.append(0) }
      bytes[bytes.count - 1] |= UInt8(value >> bit & 1) << UInt8(used % 8)
      used += 1
    }
  }

  mutating func writeCode(_ code: Int, count: Int) {
    for bit in (0..<count).reversed() { write(code >> bit & 1, count: 1) }
  }
}

/// PNG files that Python's `zlib` compressed, each with its `IDAT` split in three, one part empty. Their scanlines take
/// the filters None, Sub, Up, Average and Paeth in turn. `rgbaFixed` was compressed with `Z_FIXED`.
private enum Fixture {
  static let rgbaFixed = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAYAAABv7tTEAAAAB0lEQVR4AWNgYGDQE8AeAAAAAABJREFUNa8GHgAAAN5J
    REFUYGdgNOVjYHESZeD0l2EQiFFmkMzUYlApM2QwbLZgcJhgzxA4140hZZUvQ+X2EIYJRxiZuRldgZp42RmYgZgViNmB
    mBOIuYGYF4j5gVgQiIWBWBSIxXmZgJpkScZsYkx+rGyMoqxsTEDMDMQsQMwKxGxAzA7EHEDMCcRcQMw9lZWNZyoLWCfQ
    eURguDoGfnPWnWLmbMdkzTkvq5jzPdA2F31rZC73y9Jck93B3EzE3dxV0c88TC/UPNM6xrzOI9l8aiijkBPbNfoEBJ8R
    63QSAgKIeURJCQg4BgC6rSp1W1g38AAAAABJRU5ErkJggg==
    """
  static let rgbaDynamic = """
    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
    """
  static let rgb = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAIAAADgjEOTAAAAB0lEQVR42q2Pvw7BpBvh7gAAAABJREFUNa8GHgAAAKNJ
    REFUYBRHf1/be69Paf1JKxIsutCpHVwmjQQTiQSTjcUjWDyDxfuqJ2BocnKmsxwAEJgAXgQ7QGuM/hRJhmyOYonDBrcd
    Hke8jOubshO4AhKIwAp8QVMQCtqCriAS9Jyy+wuOHWJDXNol9oiJmImFuEZsievEPnHD+7b4DUKlWHmoNtEg1SjX0UIn
    hc62ut7r+aT3iz6v+jadFVf6EeRU5ccHNzQTeBbohqkAAAAASUVORK5CYII=
    """
  static let rgbKeyed = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAIAAADgjEOTAAAABnRSTlMAGwAWAAv276dIAAAAB0lEQVR42q2Pvw7BpBvh
    7gAAAABJREFUNa8GHgAAAKNJREFUYBRHf1/be69Paf1JKxIsutCpHVwmjQQTiQSTjcUjWDyDxfuqJ2BocnKmsxwAEJgA
    XgQ7QGuM/hRJhmyOYonDBrcdHke8jOubshO4AhKIwAp8QVMQCtqCriAS9Jyy+wuOHWJDXNol9oiJmImFuEZsievEPnHD
    +7b4DUKlWHmoNtEg1SjX0UInhc62ut7r+aT3iz6v+jadFVf6EeRU5ccHNzQTeBbohqkAAAAASUVORK5CYII=
    """
  static let gray = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAAAAABKhYsYAAAAB0lEQVR42mNgEFazYm87KwAAAABJREFUNa8GHgAAAD5J
    REFU9Ikvap2xet/FJ4ziwkiASRwZMOuJwsFUURaESiCLobht5pr9l57+4JYzdAln7MJjSoYoEgCbAjcJAAwNFkseHr9A
    AAAAAElFTkSuQmCC
    """
  static let grayKeyed = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAAAAABKhYsYAAAAAnRSTlMAZ6VFOcMAAAAHSURBVHjaY2AQVrNibzsrAAAA
    AElEQVQ1rwYeAAAAPklEQVT0iS9qnbF638UnjOLCSIBJHBkw64nCwVRRFoRKIIuhuG3mmv2Xnv7gljN0CWfswmNKhigS
    AJsCNwkADA0WSx4ev0AAAAAASUVORK5CYII=
    """
  static let grayAlpha = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAQAAADF5xxPAAAAB0lEQVR42mNg0BA2yDEyRwAAAABJREFUNa8GHgAAAGZJ
    REFUVXOy9PeJic8sKmttnjFh9dx9qy5uf3KEUdxVmBc7ZBKXxQWZ9fxEsYCpU0WnsojLYhoFEWMo3tl2bOblNQ/2v730
    6yn7DxFuRTk9Q2sXj/BQxq5r5DgjY7ooDgB3hjiGgQDcIy1Im2TnbwAAAABJRU5ErkJggg==
    """
  static let palette8 = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAMAAABYMCT2AAAAMFBMVEUA/wAQ7yUg30owz29Av5RQr7lgn95wjwOAfyiQ
    b02gX3KwT5fAP7zQL+HgHwbwDysGwvM4AAAABXRSTlMAQIDA+i7YiUAAAAAHSURBVHjaY2BgZGIqOuVIAAAAAElEQVQ1
    rwYeAAAAPUlEQVRmYWVj5+Dk4uZhZGZEAkzMcPD582dmNiYw+PTrF5BkAan8yAjVwMCPbAwjEw5TmBGmQIwBmwI3BgBI
    wQ3NNORxyQAAAABJRU5ErkJggg==
    """
  static let palette4 = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKBAMAAACdwMn3AAAAMFBMVEUA/wAQ7yUg30owz29Av5RQr7lgn95wjwOAfyiQ
    b02gX3KwT5fAP7zQL+HgHwbwDysGwvM4AAAABXRSTlMAQIDA+i7YiUAAAAAHSURBVHjaY2BUdk3afeWOAAAAAElEQVQ1
    rwYeAAAAPElEQVTvXH2A0UQJBISYjEFA2YA5XVtbWllbjcVYSUjJWEmS4YOQSVjFrA2MymB1wnB1cdpAhavVoeqkAJM0
    D6Jd3YBMAAAAAElFTkSuQmCC
    """
  static let gray1 = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKAQAAAABHlelpAAAAB0lEQVR42mMIDWBcMaq6eAAAAABJREFUNa8GHgAAACBJ
    REFU9Y9p9QrmBm2W1b8ZVq1gDP3NFBrBzHCJJfQfAKzxC3ovOItdAAAAAElFTkSuQmCC
    """
  static let gray2 = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKAgAAAAAANZO5AAAAB0lEQVR42mOQlpZmPPK7qwAAAABJREFUNa8GHgAAADNJ
    REFUYMxhYLjC5Orq6sCcx80tyxLKwPCUIScnx4FxIwPDeSZRUVEH5h2rV09mCQSqAwD7mAvZebNQQgAAAABJRU5ErkJg
    gg==
    """
  static let rgba16 = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKEAYAAAA/fgiHAAAAB0lEQVR42mNgYHCQVyehLQAAAABJREFUNa8GHgAAAXJJ
    REFUbjA7ECjcHbxs8sHLd9TF0g2X+zxPt1pYtWfX9V+f/HT63M8l8dUmbl946eFbJY5Sp62xXytMJ3ecPfGCk9lTbk7E
    nWKZvpiV6x+//2cgWWByOI+503lJ8/5rP8VFwvWne71q0ZqftWvVVUbmfudVzUcPPxDphkBhKETlE8/DJcvE0g+BzFCI
    yiedh10WCNnnqa9x35l+nKcXArnBEMbrRuFxE+SB+D1ofAhkwXBHNwiSymOG8nDxWfoZBE8HPpvEeElGNSy1cGnP0+UW
    Dyv+7BT/aeST09N+ZhHP3vjvC4Qe6Cp4FDdtnvt5h/Hldt7jGuzO7nGzZtzaLHUu6uU65Xd2epF5JQfXMZ50fNL4/6ql
    aEho/tSuF0c07mf8Win6x98mq6Z1zwJG0ajQ0qkTrq4mNlLJlWXCjDb8kUp2ghBgMZgYML9gDSzSeHhBUdiNJZIR/G6s
    CaIHTSWqSSwYLiYQqSC2CAmJhUUKwgcAVthjTNyc2E0AAAAASUVORK5CYII=
    """
  static let rgbaAdam7 = """
    iVBORw0KGgoAAAANSUhEUgAAAA0AAAAKCAYAAAEY6eRSAAAAB0lEQVR42o3P3ytDXVxvHAAAAABJREFUNa8GHgAAAVtJ
    REFUYRgH8Oc9P3Z2zrMz22zHnFaGWWsdZWtqUcwapQhLWVIkNKXcSE2KUm7Nj7ihXLhaKVeUa6VcuZB75e+Qr2V3yMWn
    5+3p2/M+DxFRIku5qgiX3D48yhQh39w0VR9EphQuZGm3TB5HOU84weeCU1AWnJMseUnJJym2OUJLNWE77tsIRTMRymUk
    RDcayGVJi0HLtd1hBU57rPjNgJV/GrNW3metow8RyLteMcf2kgeCEIEYODZpJHpDpE90UutqilJ7gzR1MU6VO2Fa8rqX
    3Ej5IAxRSNgS/ur7iexz1AOD1aTBOpg1g/2ooaRST5BkQ6PWkcxi2GCp6Gd1PszGWhv7K3G297u56zjD6ct+HrrOc/F+
    lJcfJ3nrZYYP34TeLu9ga1MjGVTQQAcGE5rAD80Qghbz16X/InvT6pnGUkxj+UpjBVRwgYaeG3QwgMEDZuz7WPF1qPlf
    nzVcQ+hy9cOEAAAAAElFTkSuQmCC
    """
  static let rgbaAdam7Narrow = """
    iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAYAAAHqc1aMAAAAB0lEQVR42mNgYGDQazny7AAAAABJREFUNa8GHgAAAB1J
    REFUYOBjYHFiYGdgNGVg5mZ05eJmChLkZo0HABPXAfem033cAAAAAElFTkSuQmCC
    """
  static let gray2Adam7 = """
    iVBORw0KGgoAAAANSUhEUgAAAAkAAAAJAgAAAAH4TXH7AAAAB0lEQVR42mNgYGRgxDSEZAAAAABJREFUNa8GHgAAAC9J
    REFUAGOGBYwLmBgYOhoYO34wlDPeZZrFvIhlFkNOjgPjMYZfTMuWNTBP0LUFAOfWDKf8UXDrAAAAAElFTkSuQmCC
    """
}
