public import Foundation
public import PortableSwiftUI

/// Why `ImageLoader` refused a file, its bytes or a size.
public enum ImageLoaderError: Error, Hashable, Sendable, CustomStringConvertible {
  case invalidSignature
  /// A chunk that is cut off, out of place or of a wrong length, or a critical chunk nothing here knows.
  case invalidChunk(reason: String)
  case crcMismatch(chunk: String)
  case unsupportedColorType(Int)
  case unsupportedBitDepth(bitDepth: Int, colorType: Int)
  case unsupportedInterlaceMethod(Int)
  case invalidZlibHeader(reason: String)
  case adler32Mismatch(expected: UInt32, actual: UInt32)
  case invalidDeflateStream(reason: String)
  /// The decompressed scanlines do not make the image that `IHDR` declares.
  case invalidImageData(reason: String)
  case missingPalette
  case invalidPalette(reason: String)
  case invalidTransparency(reason: String)
  case dimensionLimitExceeded(width: Int, height: Int, maxDimension: Int)
  /// `bytes` is what was about to be held when it went past `limit`.
  case outputLimitExceeded(bytes: Int, limit: Int)
  case invalidResizeDimensions(width: Int, height: Int)
  case fileTooLarge(path: String, limit: Int)
  case fileReadFailed(path: String, reason: String)

  public var description: String {
    switch self {
    case .invalidSignature:
      "not a PNG: the first 8 bytes are not the PNG signature; pass a PNG file"
    case .invalidChunk(let reason):
      "invalid PNG chunk: \(reason); write the file again with a PNG encoder"
    case .crcMismatch(let chunk):
      "CRC mismatch in PNG chunk \(chunk): the file is damaged; fetch or write it again"
    case .unsupportedColorType(let colorType):
      "unsupported PNG color type \(colorType); use 0, 2, 3, 4 or 6"
    case .unsupportedBitDepth(let bitDepth, let colorType):
      "unsupported PNG bit depth \(bitDepth) for color type \(colorType); types 0 takes 1, 2, 4, 8 or 16, "
        + "type 3 takes 1, 2, 4 or 8, and types 2, 4 and 6 take 8 or 16"
    case .unsupportedInterlaceMethod(let method):
      "unsupported PNG interlace method \(method); use 0 (none) or 1 (Adam7)"
    case .invalidZlibHeader(let reason):
      "invalid zlib header in the PNG image data: \(reason); write the file again with a PNG encoder"
    case .adler32Mismatch(let expected, let actual):
      "Adler-32 mismatch in the PNG image data: the stream says \(expected), its bytes give \(actual); "
        + "fetch or write the file again"
    case .invalidDeflateStream(let reason):
      "invalid deflate stream in the PNG image data: \(reason); write the file again with a PNG encoder"
    case .invalidImageData(let reason):
      "invalid PNG image data: \(reason); write the file again with a PNG encoder"
    case .missingPalette:
      "indexed PNG without a PLTE chunk before its image data; write the file again with its palette"
    case .invalidPalette(let reason):
      "invalid PNG palette: \(reason); write the file again with a PNG encoder"
    case .invalidTransparency(let reason):
      "invalid PNG tRNS chunk: \(reason); write the file again with a PNG encoder"
    case .dimensionLimitExceeded(let width, let height, let maxDimension):
      "image of \(width)x\(height) exceeds the dimension limit \(maxDimension); "
        + "use a smaller image or pass a larger maxDimension"
    case .outputLimitExceeded(let bytes, let limit):
      "image needs at least \(bytes) bytes, over the limit of \(limit); "
        + "use a smaller image or, where the image itself is too large, pass a larger maxOutputBytes"
    case .invalidResizeDimensions(let width, let height):
      "resize target must be positive, found \(width)x\(height); pass width > 0 and height > 0"
    case .fileTooLarge(let path, let limit):
      "\(path) is larger than \(limit) bytes; use a smaller file or pass a larger maxFileBytes"
    case .fileReadFailed(let path, let reason):
      "cannot read \(path): \(reason); pass the URL of a readable regular file"
    }
  }
}

/// PNG decoding and resizing of `ImageBuffer`s, in Swift alone.
///
/// The colors of the buffers made here are multiplied by their alpha, which is how `SceneEncoder` draws a buffer's.
public enum ImageLoader: Sendable {
  /// Decodes a PNG of any standard color type and bit depth; 16-bit samples are rounded to 8 bits.
  ///
  /// Beside `data` and a copy of it and of its image data, this holds the image's `width * height * 4` bytes, at most
  /// `maxOutputBytes`, and while decoding its scanlines, about twice that at most. Bytes after `IEND` are not read.
  public static func decodePNG(
    _ data: Data, maxDimension: Int = 16_384, maxOutputBytes: Int = 64 * 1024 * 1024
  ) throws(ImageLoaderError) -> ImageBuffer {
    var image = try decodeStraightPNG(
      data, maxDimension: maxDimension, maxOutputBytes: maxOutputBytes)
    // In place, so that no second copy of the pixels is held.
    for start in stride(from: 0, to: image.rgba.count, by: 4) {
      let alpha = Int(image.rgba[start + 3])
      for channel in start..<(start + 3) {
        image.rgba[channel] = UInt8((Int(image.rgba[channel]) * alpha + 127) / 255)
      }
    }
    return imageBuffer(width: image.width, height: image.height, bytes: image.rgba)
  }

  /// `decodePNG` with the colors as the file holds them, not multiplied by their alpha.
  static func decodeStraightPNG(
    _ data: Data, maxDimension: Int = 16_384, maxOutputBytes: Int = 64 * 1024 * 1024
  ) throws(ImageLoaderError) -> StraightRGBAImage {
    let file = try PNGFile(
      [UInt8](data), maxDimension: maxDimension, maxOutputBytes: maxOutputBytes)
    return try file.image()
  }

  /// Decodes the PNG file at `url`, or at the target of the symbolic link there, reading `maxFileBytes` at most.
  public static func loadPNG(
    contentsOf url: URL, maxFileBytes: Int = 64 * 1024 * 1024, maxDimension: Int = 16_384,
    maxOutputBytes: Int = 64 * 1024 * 1024
  ) throws(ImageLoaderError) -> ImageBuffer {
    let data = try boundedContents(of: url, maxFileBytes: maxFileBytes)
    return try decodePNG(data, maxDimension: maxDimension, maxOutputBytes: maxOutputBytes)
  }

  /// Samples `buffer` bilinearly at the pixel centers. Its colors are taken as multiplied by their alpha, as `decodePNG`
  /// makes them, so that a transparent pixel, which then has no color, does not darken or tint its neighbors. A buffer
  /// already of the target size is returned as it is.
  ///
  /// The samples are mixed as stored, not in linear light. Shrinking to less than half skips source pixels.
  public static func resize(
    _ buffer: ImageBuffer, toWidth targetWidth: Int, height targetHeight: Int,
    maxDimension: Int = 16_384, maxOutputBytes: Int = 64 * 1024 * 1024
  ) throws(ImageLoaderError) -> ImageBuffer {
    guard targetWidth > 0, targetHeight > 0 else {
      throw .invalidResizeDimensions(width: targetWidth, height: targetHeight)
    }
    let byteCount = try boundedByteCount(
      width: targetWidth, height: targetHeight, maxDimension: maxDimension,
      maxOutputBytes: maxOutputBytes)
    if targetWidth == buffer.width, targetHeight == buffer.height { return buffer }

    let columns = samplePositions(from: buffer.width, to: targetWidth)
    let rows = samplePositions(from: buffer.height, to: targetHeight)
    var output: [UInt8] = []
    output.reserveCapacity(byteCount)
    let source = buffer.rgbaBytes
    for row in rows {
      for column in columns {
        var sums = (0.0, 0.0, 0.0, 0.0)
        func add(_ x: Int, _ y: Int, weight: Double) {
          let start = (y * buffer.width + x) * 4
          sums.0 += Double(source[start]) * weight
          sums.1 += Double(source[start + 1]) * weight
          sums.2 += Double(source[start + 2]) * weight
          sums.3 += Double(source[start + 3]) * weight
        }
        add(column.low, row.low, weight: (1 - column.fraction) * (1 - row.fraction))
        add(column.high, row.low, weight: column.fraction * (1 - row.fraction))
        add(column.low, row.high, weight: (1 - column.fraction) * row.fraction)
        add(column.high, row.high, weight: column.fraction * row.fraction)
        output.append(contentsOf: [
          roundedByte(sums.0), roundedByte(sums.1), roundedByte(sums.2), roundedByte(sums.3),
        ])
      }
    }
    return imageBuffer(width: targetWidth, height: targetHeight, bytes: output)
  }
}

private func roundedByte(_ value: Double) -> UInt8 {
  UInt8(min(255, max(0, value.rounded())))
}

/// For each target pixel along one axis, the two source pixels around its center and how far it lies to the second.
private func samplePositions(from source: Int, to target: Int) -> [(
  low: Int, high: Int, fraction: Double
)] {
  (0..<target).map { index in
    let center = (Double(index) + 0.5) * Double(source) / Double(target) - 0.5
    let position = min(max(center, 0), Double(source - 1))
    let low = Int(position)
    return (low, min(low + 1, source - 1), position - Double(low))
  }
}

private func boundedByteCount(
  width: Int, height: Int, maxDimension: Int, maxOutputBytes: Int
) throws(ImageLoaderError) -> Int {
  guard width <= maxDimension, height <= maxDimension else {
    throw .dimensionLimitExceeded(width: width, height: height, maxDimension: maxDimension)
  }
  let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
  let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
  guard !pixelOverflow, !byteOverflow, bytes <= maxOutputBytes else {
    throw .outputLimitExceeded(
      bytes: pixelOverflow || byteOverflow ? Int.max : bytes, limit: maxOutputBytes)
  }
  return bytes
}

private func imageBuffer(width: Int, height: Int, bytes: [UInt8]) -> ImageBuffer {
  do {
    return try ImageBuffer(width: width, height: height, rgbaBytes: bytes)
  } catch {
    fatalError("ImageLoader made a buffer of the wrong size: \(error)")
  }
}

private func boundedContents(of url: URL, maxFileBytes: Int) throws(ImageLoaderError) -> Data {
  guard url.isFileURL else {
    throw .fileReadFailed(path: url.absoluteString, reason: "not a file URL")
  }
  let resolved = url.resolvingSymlinksInPath()
  let path = resolved.path
  do {
    // A pipe or a device has no size to check and may never end.
    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    guard attributes[.type] as? FileAttributeType == .typeRegular else {
      throw ImageLoaderError.fileReadFailed(path: path, reason: "not a regular file")
    }
    guard let size = attributes[.size] as? Int else {
      throw ImageLoaderError.fileReadFailed(path: path, reason: "the file system gives no size")
    }
    guard size <= maxFileBytes else {
      throw ImageLoaderError.fileTooLarge(path: path, limit: maxFileBytes)
    }
    let handle = try FileHandle(forReadingFrom: resolved)
    defer { try? handle.close() }
    var contents = Data()
    while let part = try handle.read(upToCount: 64 * 1024), !part.isEmpty {
      // The file may have grown since its size was asked.
      guard part.count <= maxFileBytes - contents.count else {
        throw ImageLoaderError.fileTooLarge(path: path, limit: maxFileBytes)
      }
      contents.append(part)
    }
    return contents
  } catch let error as ImageLoaderError {
    throw error
  } catch {
    throw .fileReadFailed(path: path, reason: error.localizedDescription)
  }
}

// MARK: - PNG

/// A decoded image whose colors are not multiplied by their alpha, as a PNG holds them.
struct StraightRGBAImage {
  let width: Int
  let height: Int
  var rgba: [UInt8]
}

private enum PNGColorType: Int {
  case gray = 0
  case rgb = 2
  case indexed = 3
  case grayAlpha = 4
  case rgba = 6

  var channels: Int {
    switch self {
    case .gray, .indexed: 1
    case .grayAlpha: 2
    case .rgb: 3
    case .rgba: 4
    }
  }

  var bitDepths: [Int] {
    switch self {
    case .gray: [1, 2, 4, 8, 16]
    case .indexed: [1, 2, 4, 8]
    case .rgb, .grayAlpha, .rgba: [8, 16]
    }
  }
}

/// One reduced image of the file: the whole of it, or one of Adam7's seven.
private struct PNGPass {
  let startX: Int
  let startY: Int
  let stepX: Int
  let stepY: Int
  let width: Int
  let height: Int
  let rowBytes: Int
}

private struct PNGHeader {
  let width: Int
  let height: Int
  let bitDepth: Int
  let colorType: PNGColorType
  let isInterlaced: Bool

  init(_ body: ArraySlice<UInt8>, maxDimension: Int, maxOutputBytes: Int) throws(ImageLoaderError) {
    guard body.count == 13 else {
      throw .invalidChunk(reason: "IHDR holds \(body.count) bytes, not 13")
    }
    let fields = Array(body)
    width = Int(bigEndian32(fields, at: 0))
    height = Int(bigEndian32(fields, at: 4))
    guard width > 0, height > 0 else {
      throw .invalidChunk(reason: "IHDR declares \(width)x\(height), and neither side may be zero")
    }
    _ = try boundedByteCount(
      width: width, height: height, maxDimension: maxDimension, maxOutputBytes: maxOutputBytes)
    bitDepth = Int(fields[8])
    guard let colorType = PNGColorType(rawValue: Int(fields[9])) else {
      throw .unsupportedColorType(Int(fields[9]))
    }
    self.colorType = colorType
    guard colorType.bitDepths.contains(bitDepth) else {
      throw .unsupportedBitDepth(bitDepth: bitDepth, colorType: colorType.rawValue)
    }
    guard fields[10] == 0, fields[11] == 0 else {
      throw .invalidChunk(
        reason: "IHDR names compression \(fields[10]) and filter method \(fields[11]), not 0 and 0")
    }
    guard fields[12] <= 1 else { throw .unsupportedInterlaceMethod(Int(fields[12])) }
    isInterlaced = fields[12] == 1
  }

  var passes: [PNGPass] {
    let grids =
      isInterlaced
      ? [
        (0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2),
        (0, 1, 1, 2),
      ]
      : [(0, 0, 1, 1)]
    return grids.compactMap { startX, startY, stepX, stepY in
      let passWidth = (width - startX + stepX - 1) / stepX
      let passHeight = (height - startY + stepY - 1) / stepY
      guard passWidth > 0, passHeight > 0 else { return nil }
      return PNGPass(
        startX: startX, startY: startY, stepX: stepX, stepY: stepY, width: passWidth,
        height: passHeight, rowBytes: (passWidth * colorType.channels * bitDepth + 7) / 8)
    }
  }
}

private struct PNGFile {
  let header: PNGHeader
  /// Three bytes for each entry.
  var palette: [UInt8] = []
  /// The alphas of the first palette entries.
  var paletteAlphas: [UInt8] = []
  /// The samples, at the file's bit depth, of the one color that is transparent.
  var transparentColor: [Int]?
  var compressed: [UInt8] = []

  init(_ bytes: [UInt8], maxDimension: Int, maxOutputBytes: Int) throws(ImageLoaderError) {
    guard bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else {
      throw .invalidSignature
    }
    var offset = 8
    let first = try nextChunk(of: bytes, at: &offset)
    guard first.type == "IHDR" else {
      throw .invalidChunk(reason: "the first chunk is \(first.type), not IHDR")
    }
    header = try PNGHeader(
      first.body, maxDimension: maxDimension, maxOutputBytes: maxOutputBytes)

    var hasTransparency = false
    var hasData = false
    var dataEnded = false
    while true {
      let chunk = try nextChunk(of: bytes, at: &offset)
      if chunk.type != "IDAT", hasData { dataEnded = true }
      switch chunk.type {
      case "IHDR":
        throw .invalidChunk(reason: "a second IHDR")
      case "PLTE":
        try readPalette(chunk.body, isLate: hasData || hasTransparency)
      case "tRNS":
        guard !hasData, !hasTransparency else {
          throw .invalidTransparency(reason: "tRNS is repeated or follows IDAT")
        }
        hasTransparency = true
        try readTransparency(chunk.body)
      case "IDAT":
        guard !dataEnded else {
          throw .invalidChunk(reason: "another chunk splits the IDAT chunks")
        }
        guard header.colorType != .indexed || !palette.isEmpty else { throw .missingPalette }
        hasData = true
        compressed.append(contentsOf: chunk.body)
      case "IEND":
        guard chunk.body.isEmpty else { throw .invalidChunk(reason: "IEND is not empty") }
        guard hasData else { throw .invalidChunk(reason: "no IDAT before IEND") }
        return
      default:
        // A capital first letter marks a chunk that no reader may skip.
        guard chunk.type.first?.isLowercase == true else {
          throw .invalidChunk(reason: "unknown critical chunk \(chunk.type)")
        }
      }
    }
  }

  private mutating func readPalette(
    _ body: ArraySlice<UInt8>, isLate: Bool
  ) throws(ImageLoaderError) {
    guard header.colorType != .gray, header.colorType != .grayAlpha else {
      throw .invalidPalette(reason: "a grayscale image may not have PLTE")
    }
    guard !isLate, palette.isEmpty else {
      throw .invalidPalette(reason: "PLTE is repeated or follows tRNS or IDAT")
    }
    let limit = header.colorType == .indexed ? 1 << header.bitDepth : 256
    guard !body.isEmpty, body.count % 3 == 0, body.count / 3 <= limit else {
      throw .invalidPalette(
        reason: "PLTE holds \(body.count) bytes, not 3 for each of 1 to \(limit) entries")
    }
    palette = Array(body)
  }

  private mutating func readTransparency(_ body: ArraySlice<UInt8>) throws(ImageLoaderError) {
    switch header.colorType {
    case .indexed:
      guard !palette.isEmpty, body.count <= palette.count / 3 else {
        throw .invalidTransparency(
          reason: "\(body.count) alphas for a palette of \(palette.count / 3) entries before it")
      }
      paletteAlphas = Array(body)
    case .gray, .rgb:
      let channels = header.colorType.channels
      guard body.count == channels * 2 else {
        throw .invalidTransparency(reason: "holds \(body.count) bytes, not \(channels * 2)")
      }
      let samples = Array(body)
      let mask = (1 << header.bitDepth) - 1
      transparentColor = (0..<channels).map {
        (Int(samples[$0 * 2]) << 8 | Int(samples[$0 * 2 + 1])) & mask
      }
    case .grayAlpha, .rgba:
      throw .invalidTransparency(reason: "an image with an alpha channel may not have tRNS")
    }
  }

  func image() throws(ImageLoaderError) -> StraightRGBAImage {
    let passes = header.passes
    var expected = 0
    for pass in passes {
      let (size, sizeOverflow) = (pass.rowBytes + 1).multipliedReportingOverflow(by: pass.height)
      let (sum, sumOverflow) = expected.addingReportingOverflow(size)
      guard !sizeOverflow, !sumOverflow else {
        throw .outputLimitExceeded(bytes: Int.max, limit: Int.max)
      }
      expected = sum
    }
    var scanlines = try inflateZlib(compressed, maxBytes: expected)
    guard scanlines.count == expected else {
      throw .invalidImageData(
        reason: "the stream holds \(scanlines.count) bytes of scanlines, not \(expected)")
    }

    var pixels = [UInt8](repeating: 0, count: header.width * header.height * 4)
    let pixelBytes = max(1, header.colorType.channels * header.bitDepth / 8)
    var start = 0
    for pass in passes {
      for row in 0..<pass.height {
        try unfilter(
          &scanlines, rowAt: start, rowBytes: pass.rowBytes, pixelBytes: pixelBytes,
          isFirstRow: row == 0)
        let y = pass.startY + row * pass.stepY
        for column in 0..<pass.width {
          let target = (y * header.width + pass.startX + column * pass.stepX) * 4
          try writePixel(column, of: scanlines, rowAt: start + 1, into: &pixels, at: target)
        }
        start += pass.rowBytes + 1
      }
    }
    return StraightRGBAImage(width: header.width, height: header.height, rgba: pixels)
  }

  private func writePixel(
    _ column: Int, of scanlines: [UInt8], rowAt rowStart: Int, into pixels: inout [UInt8],
    at target: Int
  ) throws(ImageLoaderError) {
    let depth = header.bitDepth
    let first = column * header.colorType.channels
    func sample(_ channel: Int) -> Int {
      let index = first + channel
      switch depth {
      case 8:
        return Int(scanlines[rowStart + index])
      case 16:
        return Int(scanlines[rowStart + index * 2]) << 8
          | Int(scanlines[rowStart + index * 2 + 1])
      default:
        let bit = index * depth
        return Int(scanlines[rowStart + bit / 8]) >> (8 - depth - bit % 8) & ((1 << depth) - 1)
      }
    }
    func byte(_ value: Int) -> UInt8 {
      // The nearest of 0...255: 16 bits are divided by 257, and fewer than 8 are spread over the range.
      depth == 16
        ? UInt8((value * 255 + 32_895) >> 16) : UInt8(value * (255 / ((1 << depth) - 1)))
    }
    func write(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8) {
      pixels[target] = red
      pixels[target + 1] = green
      pixels[target + 2] = blue
      pixels[target + 3] = alpha
    }

    switch header.colorType {
    case .gray:
      let gray = sample(0)
      let level = byte(gray)
      write(level, level, level, transparentColor == [gray] ? 0 : 255)
    case .grayAlpha:
      let level = byte(sample(0))
      write(level, level, level, byte(sample(1)))
    case .rgb:
      let (red, green, blue) = (sample(0), sample(1), sample(2))
      let isTransparent =
        transparentColor.map { $0[0] == red && $0[1] == green && $0[2] == blue } ?? false
      write(byte(red), byte(green), byte(blue), isTransparent ? 0 : 255)
    case .rgba:
      write(byte(sample(0)), byte(sample(1)), byte(sample(2)), byte(sample(3)))
    case .indexed:
      let entry = sample(0)
      guard entry * 3 < palette.count else {
        throw .invalidPalette(
          reason: "a pixel names entry \(entry) of a palette of \(palette.count / 3)")
      }
      write(
        palette[entry * 3], palette[entry * 3 + 1], palette[entry * 3 + 2],
        entry < paletteAlphas.count ? paletteAlphas[entry] : 255)
    }
  }
}

private func nextChunk(
  of bytes: [UInt8], at offset: inout Int
) throws(ImageLoaderError) -> (type: String, body: ArraySlice<UInt8>) {
  // A chunk is its length, its type, its body and its CRC.
  guard bytes.count - offset >= 12 else {
    throw .invalidChunk(reason: "the file ends before IEND, at byte \(offset)")
  }
  let length = Int(bigEndian32(bytes, at: offset))
  guard length <= bytes.count - offset - 12 else {
    throw .invalidChunk(reason: "the chunk at byte \(offset) is cut off")
  }
  let typeBytes = bytes[(offset + 4)..<(offset + 8)]
  guard typeBytes.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else {
    throw .invalidChunk(reason: "the chunk type at byte \(offset) is not four letters")
  }
  let type = String(decoding: typeBytes, as: UTF8.self)
  let end = offset + 8 + length
  let crc = pngCRC32(bytes[(offset + 4)..<end])
  guard crc == bigEndian32(bytes, at: end) else { throw .crcMismatch(chunk: type) }
  let body = bytes[(offset + 8)..<end]
  offset = end + 4
  return (type, body)
}

private let crcTable: [UInt32] = (0..<256).map { (index: UInt32) in
  (0..<8).reduce(index) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ value >> 1 : value >> 1 }
}

/// The CRC-32 that closes a PNG chunk, of its type and body.
func pngCRC32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
  ~bytes.reduce(UInt32.max) { crc, byte in
    crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ crc >> 8
  }
}

private func bigEndian32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
  bytes[offset..<(offset + 4)].reduce(0) { $0 << 8 | UInt32($1) }
}

private func unfilter(
  _ scanlines: inout [UInt8], rowAt start: Int, rowBytes: Int, pixelBytes: Int, isFirstRow: Bool
) throws(ImageLoaderError) {
  let filter = scanlines[start]
  guard filter <= 4 else {
    throw .invalidImageData(reason: "unknown scanline filter \(filter)")
  }
  if filter == 0 { return }
  for index in 0..<rowBytes {
    let position = start + 1 + index
    // The row above lies one filter byte and one row before; each pass starts with none above.
    let above = position - rowBytes - 1
    let left = index >= pixelBytes ? Int(scanlines[position - pixelBytes]) : 0
    let up = isFirstRow ? 0 : Int(scanlines[above])
    let upLeft = !isFirstRow && index >= pixelBytes ? Int(scanlines[above - pixelBytes]) : 0
    let prediction =
      switch filter {
      case 1: left
      case 2: up
      case 3: (left + up) / 2
      default: paeth(left: left, up: up, upLeft: upLeft)
      }
    scanlines[position] &+= UInt8(prediction)
  }
}

private func paeth(left: Int, up: Int, upLeft: Int) -> Int {
  let estimate = left + up - upLeft
  let (toLeft, toUp, toUpLeft) = (
    abs(estimate - left), abs(estimate - up), abs(estimate - upLeft)
  )
  if toLeft <= toUp, toLeft <= toUpLeft { return left }
  return toUp <= toUpLeft ? up : upLeft
}

// MARK: - zlib (RFC 1950) and deflate (RFC 1951)

/// Decompresses a zlib stream of `maxBytes` at most, and stops before the first byte past them.
private func inflateZlib(
  _ stream: [UInt8], maxBytes: Int
) throws(ImageLoaderError) -> [UInt8] {
  guard stream.count >= 2 else {
    throw .invalidZlibHeader(reason: "the stream holds \(stream.count) bytes")
  }
  let (method, flags) = (stream[0], stream[1])
  guard method & 0x0F == 8, method >> 4 <= 7 else {
    throw .invalidZlibHeader(
      reason: "CMF is \(method), not deflate with a window of 32 KiB at most")
  }
  guard (Int(method) * 256 + Int(flags)) % 31 == 0 else {
    throw .invalidZlibHeader(reason: "the check bits of CMF \(method) and FLG \(flags) are wrong")
  }
  guard flags & 0x20 == 0 else {
    throw .invalidZlibHeader(reason: "the stream asks for a preset dictionary")
  }

  var inflater = Inflater(input: stream, position: 2, maxBytes: maxBytes)
  try inflater.run()

  let end = inflater.position
  guard stream.count - end == 4 else {
    throw .invalidDeflateStream(
      reason: "\(stream.count - end) bytes follow the last block, not the 4 of its Adler-32")
  }
  let expected = bigEndian32(stream, at: end)
  let actual = adler32(inflater.output)
  guard actual == expected else { throw .adler32Mismatch(expected: expected, actual: actual) }
  return inflater.output
}

func adler32(_ bytes: [UInt8]) -> UInt32 {
  var (low, high): (UInt32, UInt32) = (1, 0)
  var start = 0
  while start < bytes.count {
    // The most bytes whose sums cannot overflow 32 bits before the remainder is taken.
    let end = min(start + 5_552, bytes.count)
    for byte in bytes[start..<end] {
      low += UInt32(byte)
      high += low
    }
    low %= 65_521
    high %= 65_521
    start = end
  }
  return high << 16 | low
}

/// A canonical Huffman code, given by the length of each symbol's code.
private struct HuffmanCode {
  /// How many codes have each length, 0 to 15.
  private var counts = [Int](repeating: 0, count: 16)
  /// The symbols that have a code, in the order of their codes.
  private var symbols: [Int] = []

  /// Refuses lengths that ask for more codes than there are, and ones that leave codes unused; `mayBeSingle` lets
  /// through no code at all and one code of one bit, which deflate uses for a block of one distance or none.
  init(lengths: [Int], mayBeSingle: Bool) throws(ImageLoaderError) {
    for length in lengths { counts[length] += 1 }
    var unused = 1
    for length in 1...15 {
      unused = unused * 2 - counts[length]
      guard unused >= 0 else {
        throw .invalidDeflateStream(reason: "an oversubscribed Huffman code")
      }
    }
    let used = lengths.count - counts[0]
    guard unused == 0 || mayBeSingle && (used == 0 || used == 1 && counts[1] == 1) else {
      throw .invalidDeflateStream(reason: "an incomplete Huffman code")
    }
    for length in 1...15 {
      symbols += lengths.indices.filter { lengths[$0] == length }
    }
  }

  func decode(from inflater: inout Inflater) throws(ImageLoaderError) -> Int {
    var (code, first, index) = (0, 0, 0)
    for length in 1...15 {
      code |= try inflater.bits(1)
      let count = counts[length]
      if code - first < count { return symbols[index + code - first] }
      index += count
      first = (first + count) * 2
      code *= 2
    }
    throw .invalidDeflateStream(reason: "bits that are no Huffman code of the block")
  }
}

private let lengthBases = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131,
  163, 195, 227, 258,
]
private let lengthExtraBits = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
]
private let distanceBases = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049,
  3073, 4097, 6145, 8193, 12289, 16385, 24577,
]
private let distanceExtraBits = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13,
  13,
]
/// The order in which a dynamic block gives the lengths of its code-length code.
private let codeLengthOrder = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

struct Inflater {
  let input: [UInt8]
  /// The first byte of `input` of which no bit has been taken.
  var position: Int
  let maxBytes: Int
  var output: [UInt8] = []
  private var pending: UInt32 = 0
  private var pendingCount = 0
  /// Built at the first fixed block and kept, as a stream may hold millions of empty ones.
  private var fixedCodes: (literals: HuffmanCode, distances: HuffmanCode)?

  init(input: [UInt8], position: Int, maxBytes: Int) {
    self.input = input
    self.position = position
    self.maxBytes = maxBytes
  }

  /// The next `count` bits, 16 at most, the first of them lowest.
  mutating func bits(_ count: Int) throws(ImageLoaderError) -> Int {
    while pendingCount < count {
      guard position < input.count else {
        throw .invalidDeflateStream(reason: "the stream is cut off")
      }
      pending |= UInt32(input[position]) << UInt32(pendingCount)
      position += 1
      pendingCount += 8
    }
    let value = Int(pending & ((1 << UInt32(count)) - 1))
    pending >>= UInt32(count)
    pendingCount -= count
    return value
  }

  mutating func run() throws(ImageLoaderError) {
    var isLast = false
    while !isLast {
      isLast = try bits(1) == 1
      switch try bits(2) {
      case 0:
        try copyStored()
      case 1:
        // Not `??`, whose autoclosure loses the error's type.
        let codes: (literals: HuffmanCode, distances: HuffmanCode)
        if let fixedCodes { codes = fixedCodes } else { codes = try makeFixedCodes() }
        fixedCodes = codes
        try decodeBlock(literals: codes.literals, distances: codes.distances)
      case 2:
        try decodeDynamicBlock()
      default:
        throw .invalidDeflateStream(reason: "block type 3 is reserved")
      }
    }
  }

  private func makeFixedCodes() throws(ImageLoaderError) -> (
    literals: HuffmanCode, distances: HuffmanCode
  ) {
    var lengths = [Int](repeating: 8, count: 288)
    lengths.replaceSubrange(144..<256, with: repeatElement(9, count: 112))
    lengths.replaceSubrange(256..<280, with: repeatElement(7, count: 24))
    return (
      try HuffmanCode(lengths: lengths, mayBeSingle: false),
      try HuffmanCode(lengths: Array(repeating: 5, count: 32), mayBeSingle: false)
    )
  }

  /// Refuses bytes past the cap, and makes room for the others as they come: the cap is what a header declares, which
  /// its image data may never give.
  private mutating func requireRoom(for count: Int) throws(ImageLoaderError) {
    guard count <= maxBytes - output.count else {
      throw .outputLimitExceeded(bytes: output.count + count, limit: maxBytes)
    }
    let needed = output.count + count
    if needed > output.capacity {
      // Doubled, so that appending stays linear, and never asked past the cap.
      output.reserveCapacity(min(maxBytes, max(needed, output.capacity * 2, 4_096)))
    }
  }

  private mutating func copyStored() throws(ImageLoaderError) {
    // A stored block starts on a byte boundary, and fewer than 8 bits are ever pending.
    (pending, pendingCount) = (0, 0)
    let count = try bits(16)
    let complement = try bits(16)
    guard count == complement ^ 0xFFFF else {
      throw .invalidDeflateStream(reason: "a stored block's length and its complement differ")
    }
    guard count <= input.count - position else {
      throw .invalidDeflateStream(reason: "a stored block is cut off")
    }
    try requireRoom(for: count)
    output.append(contentsOf: input[position..<(position + count)])
    position += count
  }

  private mutating func decodeDynamicBlock() throws(ImageLoaderError) {
    let literalCount = try bits(5) + 257
    let distanceCount = try bits(5) + 1
    let codeLengthCount = try bits(4) + 4
    guard literalCount <= 286, distanceCount <= 30 else {
      throw .invalidDeflateStream(
        reason: "a block of \(literalCount) literal and \(distanceCount) distance codes")
    }
    var codeLengthLengths = [Int](repeating: 0, count: 19)
    for symbol in codeLengthOrder.prefix(codeLengthCount) {
      codeLengthLengths[symbol] = try bits(3)
    }
    let codeLengthCode = try HuffmanCode(lengths: codeLengthLengths, mayBeSingle: false)

    let total = literalCount + distanceCount
    var lengths: [Int] = []
    while lengths.count < total {
      let symbol = try codeLengthCode.decode(from: &self)
      if symbol < 16 {
        lengths.append(symbol)
        continue
      }
      var repeated = 0
      let times: Int
      switch symbol {
      case 16:
        guard let previous = lengths.last else {
          throw .invalidDeflateStream(reason: "a repeat with no code length before it")
        }
        repeated = previous
        times = try bits(2) + 3
      case 17:
        times = try bits(3) + 3
      default:
        times = try bits(7) + 11
      }
      guard times <= total - lengths.count else {
        throw .invalidDeflateStream(reason: "repeated code lengths run past the last code")
      }
      lengths.append(contentsOf: repeatElement(repeated, count: times))
    }
    guard lengths[256] != 0 else {
      throw .invalidDeflateStream(reason: "a block without an end-of-block code")
    }
    try decodeBlock(
      literals: HuffmanCode(lengths: Array(lengths[..<literalCount]), mayBeSingle: true),
      distances: HuffmanCode(lengths: Array(lengths[literalCount...]), mayBeSingle: true))
  }

  private mutating func decodeBlock(
    literals: HuffmanCode, distances: HuffmanCode
  ) throws(ImageLoaderError) {
    while true {
      let symbol = try literals.decode(from: &self)
      if symbol < 256 {
        try requireRoom(for: 1)
        output.append(UInt8(symbol))
        continue
      }
      if symbol == 256 { return }
      let lengthIndex = symbol - 257
      guard lengthIndex < lengthBases.count else {
        throw .invalidDeflateStream(reason: "length code \(symbol) is reserved")
      }
      let length = try lengthBases[lengthIndex] + bits(lengthExtraBits[lengthIndex])
      let distanceSymbol = try distances.decode(from: &self)
      guard distanceSymbol < distanceBases.count else {
        throw .invalidDeflateStream(reason: "distance code \(distanceSymbol) is reserved")
      }
      let distance = try distanceBases[distanceSymbol] + bits(distanceExtraBits[distanceSymbol])
      guard distance <= output.count else {
        throw .invalidDeflateStream(
          reason: "a copy from \(distance) bytes back of \(output.count) written")
      }
      try requireRoom(for: length)
      // Byte by byte, as a copy may overlap what it writes.
      for _ in 0..<length { output.append(output[output.count - distance]) }
    }
  }
}
