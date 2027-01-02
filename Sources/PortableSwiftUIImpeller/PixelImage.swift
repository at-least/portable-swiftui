public import Foundation

public struct Pixel: Hashable, Sendable, CustomStringConvertible {
  public var red: UInt8
  public var green: UInt8
  public var blue: UInt8
  public var alpha: UInt8

  public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8) {
    (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
  }

  public var description: String { "(\(red), \(green), \(blue), \(alpha))" }
}

/// Pixels read back from the graphics device: the top row first, the colors multiplied by the alpha.
public struct PixelImage: Hashable, Sendable {
  public let width: Int
  public let height: Int
  /// Four bytes for each pixel: red, green, blue, alpha.
  public let bytes: [UInt8]

  public init(width: Int, height: Int, bytes: [UInt8]) {
    self.width = width
    self.height = height
    self.bytes = bytes
  }

  public subscript(x: Int, y: Int) -> Pixel {
    let start = (y * width + x) * 4
    return Pixel(bytes[start], bytes[start + 1], bytes[start + 2], bytes[start + 3])
  }

  /// `bytes` with the colors divided by the alpha, and no color where the alpha is nothing.
  func straightBytes() -> [UInt8] {
    var straight = bytes
    for start in stride(from: 0, to: width * height * 4, by: 4) {
      let alpha = Int(straight[start + 3])
      for channel in start..<(start + 3) {
        straight[channel] =
          alpha == 0 ? 0 : UInt8(min(255, (Int(straight[channel]) * 255 + alpha / 2) / alpha))
      }
    }
    return straight
  }

  /// The image as a PNG file, for a person or an agent that looks at what a test drew. Not compressed.
  public func pngData() -> Data {
    var rows: [UInt8] = []
    rows.reserveCapacity(height * (width * 4 + 1))
    // PNG's colors are not multiplied by the alpha.
    let straight = straightBytes()
    for y in 0..<height {
      rows.append(0)  // The row's filter: none.
      rows += straight[(y * width * 4)..<((y + 1) * width * 4)]
    }
    var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    // 8 bits a channel, red green blue alpha, and the only compression, filter method and interlace of a plain file.
    data.appendChunk(
      "IHDR", bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + [8, 6, 0, 0, 0])
    data.appendChunk("IDAT", storedZlibStream(rows))
    data.appendChunk("IEND", [])
    return data
  }
}

private func bigEndian(_ value: UInt32) -> [UInt8] {
  [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
}

/// RFC 1950 with RFC 1951's stored blocks, of 65,535 bytes at most.
private func storedZlibStream(_ bytes: [UInt8]) -> [UInt8] {
  var stream: [UInt8] = [0x78, 0x01]
  var start = 0
  repeat {
    let end = min(start + 65_535, bytes.count)
    let count = UInt16(end - start)
    stream.append(end == bytes.count ? 1 : 0)
    stream += [UInt8(count & 0xFF), UInt8(count >> 8), UInt8(~count & 0xFF), UInt8(~count >> 8)]
    stream += bytes[start..<end]
    start = end
  } while start < bytes.count
  return stream + bigEndian(adler32(bytes))
}

extension Data {
  fileprivate mutating func appendChunk(_ type: String, _ content: [UInt8]) {
    let body = Array(type.utf8) + content
    append(
      contentsOf: bigEndian(UInt32(content.count)) + body + bigEndian(pngCRC32(body[...])))
  }
}
