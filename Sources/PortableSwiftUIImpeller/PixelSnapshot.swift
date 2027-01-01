public import Foundation

public struct PixelSnapshotTolerance: Hashable, Sendable {
  /// Maximum allowed per-channel absolute difference (`0...255`) before a pixel counts as differing.
  public var maxChannelDelta: Int
  /// Maximum allowed fraction of pixels (`0.0...1.0`) exceeding `maxChannelDelta`.
  public var maxDifferingPixelFraction: Double

  /// Tight default baseline tolerance for deterministic `lavapipe` rendering.
  public static let tight = PixelSnapshotTolerance(
    maxChannelDelta: 2, maxDifferingPixelFraction: 0.001)

  public static let exact = PixelSnapshotTolerance(
    maxChannelDelta: 0, maxDifferingPixelFraction: 0)

  public init(maxChannelDelta: Int, maxDifferingPixelFraction: Double) {
    self.maxChannelDelta = max(0, maxChannelDelta)
    self.maxDifferingPixelFraction = max(0, maxDifferingPixelFraction)
  }
}

public enum PixelSnapshotStatus: Equatable, Sendable {
  case matched(maxChannelDelta: Int, differingPixels: Int, totalPixels: Int)
  case updated(path: String)
}

public enum PixelSnapshotError: Error, Equatable, Sendable, CustomStringConvertible {
  case missingBaseline(name: String, expectedPath: String, actualPath: String)
  case invalidPNG(path: String, reason: String)
  case sizeMismatch(
    name: String, expectedWidth: Int, expectedHeight: Int, actualWidth: Int, actualHeight: Int,
    artifactDirectory: String)
  case pixelMismatch(
    name: String, maxChannelDelta: Int, differingPixels: Int, totalPixels: Int,
    tolerance: PixelSnapshotTolerance, artifactDirectory: String)

  public var description: String {
    switch self {
    case .missingBaseline(let name, let expectedPath, let actualPath):
      return
        "missing PNG baseline '\(name)' at \(expectedPath); actual image written to \(actualPath); "
        + "re-run with \(PixelSnapshot.updateEnvironmentKey)=1 to record it"
    case .invalidPNG(let path, let reason):
      return "cannot decode PNG baseline at \(path): \(reason)"
    case .sizeMismatch(
      let name, let expectedWidth, let expectedHeight, let actualWidth, let actualHeight,
      let artifactDirectory):
      return "PNG baseline '\(name)' size mismatch: expected \(expectedWidth)x\(expectedHeight), "
        + "got \(actualWidth)x\(actualHeight); inspect actual.png and expected.png in \(artifactDirectory)"
    case .pixelMismatch(
      let name, let maxChannelDelta, let differingPixels, let totalPixels, let tolerance,
      let artifactDirectory):
      let fraction = totalPixels > 0 ? Double(differingPixels) / Double(totalPixels) : 0
      return "PNG baseline '\(name)' mismatch: \(differingPixels)/\(totalPixels) pixels "
        + "(\(String(format: "%.4f%%", fraction * 100))) exceeded channel delta \(tolerance.maxChannelDelta) "
        + "(max observed delta=\(maxChannelDelta), allowed fraction=\(String(format: "%.4f%%", tolerance.maxDifferingPixelFraction * 100))); "
        + "inspect actual.png, expected.png, and diff.png in \(artifactDirectory)"
    }
  }
}

/// Tier 3 PNG baseline comparison harness for offscreen `lavapipe` renders.
public enum PixelSnapshot: Sendable {
  public static let updateEnvironmentKey = "PORTABLE_SWIFTUI_UPDATE_SNAPSHOTS"

  public static func verify(
    _ actual: PixelImage,
    named name: String,
    in directory: URL,
    tolerance: PixelSnapshotTolerance = .tight,
    environment: [String: String]? = nil
  ) throws -> PixelSnapshotStatus {
    let resolvedEnvironment = environment ?? snapshotProcessEnvironment()
    let baselineURL = directory.appending(path: "\(name).png", directoryHint: .notDirectory)

    if resolvedEnvironment[updateEnvironmentKey] == "1" {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try actual.pngData().write(to: baselineURL, options: .atomic)
      return .updated(path: baselineURL.path)
    }

    guard FileManager.default.fileExists(atPath: baselineURL.path) else {
      let artifactDir = try makeArtifactDirectory(named: name)
      let actualURL = artifactDir.appending(path: "actual.png", directoryHint: .notDirectory)
      try actual.pngData().write(to: actualURL, options: .atomic)
      throw PixelSnapshotError.missingBaseline(
        name: name, expectedPath: baselineURL.path, actualPath: actualURL.path)
    }

    let baselineData = try Data(contentsOf: baselineURL)
    let expected = try decodeStoredRGBAPNG(baselineData, path: baselineURL.path)
    let actualStraight = unpremultipliedRGBA(of: actual)

    guard expected.width == actual.width, expected.height == actual.height else {
      let artifactDir = try makeArtifactDirectory(named: name)
      try actual.pngData().write(
        to: artifactDir.appending(path: "actual.png", directoryHint: .notDirectory),
        options: .atomic)
      try baselineData.write(
        to: artifactDir.appending(path: "expected.png", directoryHint: .notDirectory),
        options: .atomic)
      throw PixelSnapshotError.sizeMismatch(
        name: name, expectedWidth: expected.width, expectedHeight: expected.height,
        actualWidth: actual.width, actualHeight: actual.height, artifactDirectory: artifactDir.path)
    }

    let totalPixels = actual.width * actual.height
    var maxDelta = 0
    var differingPixels = 0
    var diffBytes = [UInt8](repeating: 0, count: totalPixels * 4)

    for pixelIndex in 0..<totalPixels {
      let offset = pixelIndex * 4
      let ar = Int(actualStraight[offset])
      let ag = Int(actualStraight[offset + 1])
      let ab = Int(actualStraight[offset + 2])
      let aa = Int(actualStraight[offset + 3])

      let er = Int(expected.rgba[offset])
      let eg = Int(expected.rgba[offset + 1])
      let eb = Int(expected.rgba[offset + 2])
      let ea = Int(expected.rgba[offset + 3])

      let pixelDelta: Int
      if aa == 0, ea == 0 {
        pixelDelta = 0
      } else {
        pixelDelta = max(abs(ar - er), abs(ag - eg), abs(ab - eb), abs(aa - ea))
      }

      if pixelDelta > maxDelta { maxDelta = pixelDelta }
      if pixelDelta > tolerance.maxChannelDelta {
        differingPixels += 1
        // Bright magenta highlights differing pixels in diff.png.
        diffBytes[offset] = 255
        diffBytes[offset + 1] = 0
        diffBytes[offset + 2] = 255
        diffBytes[offset + 3] = 255
      } else {
        // Dimmed grayscale context of the actual image where pixels match.
        let luma = UInt8(((ar * 3 + ag * 6 + ab) / 10) / 3)
        diffBytes[offset] = luma
        diffBytes[offset + 1] = luma
        diffBytes[offset + 2] = luma
        diffBytes[offset + 3] = 255
      }
    }

    let differingFraction =
      totalPixels > 0 ? Double(differingPixels) / Double(totalPixels) : 0
    if differingFraction > tolerance.maxDifferingPixelFraction {
      let artifactDir = try makeArtifactDirectory(named: name)
      try actual.pngData().write(
        to: artifactDir.appending(path: "actual.png", directoryHint: .notDirectory),
        options: .atomic)
      try baselineData.write(
        to: artifactDir.appending(path: "expected.png", directoryHint: .notDirectory),
        options: .atomic)
      let diffImage = PixelImage(width: actual.width, height: actual.height, bytes: diffBytes)
      try diffImage.pngData().write(
        to: artifactDir.appending(path: "diff.png", directoryHint: .notDirectory), options: .atomic)
      throw PixelSnapshotError.pixelMismatch(
        name: name, maxChannelDelta: maxDelta, differingPixels: differingPixels,
        totalPixels: totalPixels, tolerance: tolerance, artifactDirectory: artifactDir.path)
    }

    return .matched(
      maxChannelDelta: maxDelta, differingPixels: differingPixels, totalPixels: totalPixels)
  }

  private static func makeArtifactDirectory(named name: String) throws -> URL {
    let safeName = name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
    let dir = FileManager.default.temporaryDirectory.appending(
      path: "portable-swiftui-snapshot-\(String(safeName))-\(UUID().uuidString)",
      directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
}

private struct StraightRGBAImage {
  let width: Int
  let height: Int
  let rgba: [UInt8]
}

private func unpremultipliedRGBA(of image: PixelImage) -> [UInt8] {
  var straight: [UInt8] = []
  straight.reserveCapacity(image.width * image.height * 4)
  for y in 0..<image.height {
    for x in 0..<image.width {
      let pixel = image[x, y]
      let alpha = Int(pixel.alpha)
      if alpha == 0 {
        straight += [0, 0, 0, 0]
      } else {
        straight.append(UInt8(min(255, (Int(pixel.red) * 255 + alpha / 2) / alpha)))
        straight.append(UInt8(min(255, (Int(pixel.green) * 255 + alpha / 2) / alpha)))
        straight.append(UInt8(min(255, (Int(pixel.blue) * 255 + alpha / 2) / alpha)))
        straight.append(pixel.alpha)
      }
    }
  }
  return straight
}

/// Decodes 8-bit RGBA PNG files written with RFC 1951 stored zlib blocks (as produced by `PixelImage.pngData()`).
private func decodeStoredRGBAPNG(_ data: Data, path: String) throws(PixelSnapshotError)
  -> StraightRGBAImage
{
  let bytes = Array(data)
  let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  guard bytes.count >= 8, Array(bytes[0..<8]) == signature else {
    throw .invalidPNG(path: path, reason: "missing PNG file signature")
  }

  var offset = 8
  var width: Int?
  var height: Int?
  var compressed: [UInt8] = []
  var sawEnd = false

  while offset + 12 <= bytes.count {
    let length = Int(readBigEndianUInt32(bytes, at: offset))
    let chunkStart = offset + 4
    let dataStart = offset + 8
    let crcStart = dataStart + length
    guard length >= 0, crcStart + 4 <= bytes.count else {
      throw .invalidPNG(path: path, reason: "truncated chunk at byte \(offset)")
    }

    let expectedCRC = readBigEndianUInt32(bytes, at: crcStart)
    let actualCRC = crc32(bytes[chunkStart..<crcStart])
    guard actualCRC == expectedCRC else {
      throw .invalidPNG(path: path, reason: "CRC mismatch in chunk at byte \(offset)")
    }

    let chunkType = String(decoding: bytes[chunkStart..<dataStart], as: UTF8.self)
    switch chunkType {
    case "IHDR":
      guard length == 13 else {
        throw .invalidPNG(path: path, reason: "IHDR length must be 13, found \(length)")
      }
      let w = Int(readBigEndianUInt32(bytes, at: dataStart))
      let h = Int(readBigEndianUInt32(bytes, at: dataStart + 4))
      let bitDepth = bytes[dataStart + 8]
      let colorType = bytes[dataStart + 9]
      let compression = bytes[dataStart + 10]
      let filter = bytes[dataStart + 11]
      let interlace = bytes[dataStart + 12]
      guard w > 0, h > 0, bitDepth == 8, colorType == 6, compression == 0, filter == 0,
        interlace == 0
      else {
        throw .invalidPNG(
          path: path,
          reason:
            "unsupported IHDR format (\(w)x\(h) depth=\(bitDepth) color=\(colorType) interlace=\(interlace))"
        )
      }
      width = w
      height = h
    case "IDAT":
      compressed.append(contentsOf: bytes[dataStart..<crcStart])
    case "IEND":
      sawEnd = true
    default:
      break
    }

    offset = crcStart + 4
    if sawEnd { break }
  }

  guard let width, let height, sawEnd else {
    throw .invalidPNG(path: path, reason: "missing IHDR or IEND chunk")
  }

  let rawRows = try inflateStoredZlib(compressed, path: path)
  let stride = width * 4
  let expectedRowBytes = height * (stride + 1)
  guard rawRows.count == expectedRowBytes else {
    throw .invalidPNG(
      path: path,
      reason: "decoded byte count \(rawRows.count) does not match expected \(expectedRowBytes)")
  }

  var rgba = [UInt8](repeating: 0, count: height * stride)
  for y in 0..<height {
    let rowBase = y * (stride + 1)
    let filterType = rawRows[rowBase]
    let dstBase = y * stride
    for i in 0..<stride {
      let raw = rawRows[rowBase + 1 + i]
      let left: UInt8 = i >= 4 ? rgba[dstBase + i - 4] : 0
      let up: UInt8 = y > 0 ? rgba[dstBase - stride + i] : 0
      let upLeft: UInt8 = (y > 0 && i >= 4) ? rgba[dstBase - stride + i - 4] : 0
      switch filterType {
      case 0:
        rgba[dstBase + i] = raw
      case 1:
        rgba[dstBase + i] = raw &+ left
      case 2:
        rgba[dstBase + i] = raw &+ up
      case 3:
        rgba[dstBase + i] = raw &+ UInt8((Int(left) + Int(up)) >> 1)
      case 4:
        rgba[dstBase + i] = raw &+ paethPredictor(left, up, upLeft)
      default:
        throw .invalidPNG(path: path, reason: "unknown PNG row filter \(filterType) at row \(y)")
      }
    }
  }

  return StraightRGBAImage(width: width, height: height, rgba: rgba)
}

private func inflateStoredZlib(_ stream: [UInt8], path: String) throws(PixelSnapshotError)
  -> [UInt8]
{
  guard stream.count >= 6 else {
    throw .invalidPNG(path: path, reason: "zlib stream too short (\(stream.count) bytes)")
  }
  let cmf = stream[0]
  let flg = stream[1]
  guard (cmf & 0x0F) == 8, ((Int(cmf) << 8) + Int(flg)) % 31 == 0, (flg & 0x20) == 0 else {
    throw .invalidPNG(path: path, reason: "invalid zlib header")
  }

  var index = 2
  var output: [UInt8] = []
  var isFinal = false

  while !isFinal {
    guard index + 5 <= stream.count - 4 else {
      throw .invalidPNG(path: path, reason: "truncated deflate block header")
    }
    let header = stream[index]
    isFinal = (header & 0x01) != 0
    let blockType = (header >> 1) & 0x03
    guard blockType == 0 else {
      throw .invalidPNG(
        path: path,
        reason:
          "only uncompressed stored-block PNGs written by PixelImage.pngData() are supported (found deflate block type \(blockType))"
      )
    }
    let len = Int(stream[index + 1]) | (Int(stream[index + 2]) << 8)
    let nlen = Int(stream[index + 3]) | (Int(stream[index + 4]) << 8)
    guard (len ^ nlen) == 0xFFFF else {
      throw .invalidPNG(path: path, reason: "corrupt stored deflate block length")
    }
    index += 5
    guard index + len <= stream.count - 4 else {
      throw .invalidPNG(path: path, reason: "truncated stored deflate block payload")
    }
    output.append(contentsOf: stream[index..<(index + len)])
    index += len
  }

  guard index + 4 == stream.count else {
    throw .invalidPNG(path: path, reason: "unexpected trailing bytes after zlib stream")
  }

  let expectedAdler = readBigEndianUInt32(stream, at: index)
  var low: UInt32 = 1
  var high: UInt32 = 0
  for byte in output {
    low = (low + UInt32(byte)) % 65_521
    high = (high + low) % 65_521
  }
  let actualAdler = (high << 16) | low
  guard actualAdler == expectedAdler else {
    throw .invalidPNG(path: path, reason: "zlib Adler-32 checksum mismatch")
  }

  return output
}

private func paethPredictor(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> UInt8 {
  let ia = Int(a)
  let ib = Int(b)
  let ic = Int(c)
  let p = ia + ib - ic
  let pa = abs(p - ia)
  let pb = abs(p - ib)
  let pc = abs(p - ic)
  if pa <= pb, pa <= pc { return a }
  if pb <= pc { return b }
  return c
}

private func readBigEndianUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
  (UInt32(bytes[offset]) << 24)
    | (UInt32(bytes[offset + 1]) << 16)
    | (UInt32(bytes[offset + 2]) << 8)
    | UInt32(bytes[offset + 3])
}

private let snapshotCRCTable: [UInt32] = (0..<256).map { (index: UInt32) in
  (0..<8).reduce(index) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ value >> 1 : value >> 1 }
}

private func crc32(_ slice: ArraySlice<UInt8>) -> UInt32 {
  ~slice.reduce(UInt32.max) { crc, byte in
    snapshotCRCTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ crc >> 8
  }
}
