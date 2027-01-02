import Foundation
import Impeller
import Testing

/// What `FontFile` reads of a face's tables, from font files made for the test. A table that ends before the bytes read
/// from it is refused: reading on used to take the bytes of the table after it for the weight, the units per em or the
/// cap height, and say nothing.
struct FontFileTests {
  private static let os2Tag: UInt32 = 0x4F53_2F32  // "OS/2"
  private static let headTag: UInt32 = 0x6865_6164  // "head"
  private static let nameTag: UInt32 = 0x6E61_6D65  // "name"

  /// A font file of one face, as `FontFile` maps one: 12 bytes of header, a directory of 16 bytes a table, then the
  /// tables one after another, each brought to a multiple of four bytes.
  private struct SyntheticFont {
    struct Table {
      var tag: UInt32
      var bytes: [UInt8]
      /// What the directory says of the table in place of where it lies and of how many bytes it holds.
      var said: (offset: UInt32, length: UInt32)? = nil
    }

    var tables: [Table]

    var bytes: [UInt8] {
      var out =
        Self.uint32(0x0001_0000) + Self.uint16(UInt16(tables.count))
        + [UInt8](repeating: 0, count: 6)
      var body: [UInt8] = []
      var offset = 12 + 16 * tables.count
      for table in tables {
        let padded = (table.bytes.count + 3) / 4 * 4
        let said = table.said ?? (offset: UInt32(offset), length: UInt32(table.bytes.count))
        out +=
          Self.uint32(table.tag) + Self.uint32(0) + Self.uint32(said.offset)
          + Self.uint32(said.length)
        body += table.bytes + [UInt8](repeating: 0, count: padded - table.bytes.count)
        offset += padded
      }
      return out + body
    }

    static func uint16(_ value: UInt16) -> [UInt8] {
      [UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    static func uint32(_ value: UInt32) -> [UInt8] {
      [
        UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
        UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value),
      ]
    }
  }

  /// An `OS/2` table of version 4, whole: `usWeightClass` at 4 and `sCapHeight` at 88, the rest of it zero.
  private static func os2(weight: UInt16, capHeight: UInt16) -> [UInt8] {
    var bytes =
      SyntheticFont.uint16(4) + SyntheticFont.uint16(500) + SyntheticFont.uint16(weight)
      + SyntheticFont.uint16(5) + SyntheticFont.uint16(0)
    bytes += [UInt8](repeating: 0, count: 88 - bytes.count)
    bytes += SyntheticFont.uint16(capHeight)
    bytes += [UInt8](repeating: 0, count: 96 - bytes.count)
    return bytes
  }

  /// A `head` table, whole: `unitsPerEm` at 18, and before it its version, revision and magic number.
  private static func head(unitsPerEm: UInt16) -> [UInt8] {
    var bytes =
      SyntheticFont.uint32(0x0001_0000) + SyntheticFont.uint32(0x0001_0000)
      + SyntheticFont.uint32(0) + SyntheticFont.uint32(0x5F0F_3CF5) + SyntheticFont.uint16(0)
    bytes += SyntheticFont.uint16(unitsPerEm)
    bytes += [UInt8](repeating: 0, count: 54 - bytes.count)
    return bytes
  }

  /// A `name` table of 12 bytes, not zero at its 2nd, its 4th and its 10th byte: where a reader of a table cut short
  /// before it reads on to.
  private static let name: [UInt8] = [0x00, 0x03, 0x08, 0x00, 0, 0, 0, 0, 0x07, 0x00, 0, 0]

  /// The font written to a file of its own in the temporary folder. The file is removed after, where the system lets
  /// it go: `FontFile` maps it for ever, and Windows holds a mapped file.
  private func write(_ font: SyntheticFont) throws -> String {
    let url = FileManager.default.temporaryDirectory.appending(
      path: "font-file-\(UUID().uuidString).ttf")
    try Data(font.bytes).write(to: url)
    return url.path
  }

  /// Whether `error` is the refusal of the font at `path` for a reason that names `table`.
  private func isUnusable(_ error: any Error, path: String, table: String) -> Bool {
    guard case ImpellerError.unusableFont(let refused, let reason) = error else { return false }
    return refused == path && reason.contains(table)
  }

  /// The files this test made are gone.
  private func remove(_ paths: [String]) {
    for path in paths {
      // `FontFile` maps the file for ever, and Windows holds a mapped file: there the temporary folder keeps it.
      try? FileManager.default.removeItem(atPath: path)
    }
  }

  /// A font whole is read: the weight and the cap height in the order the tables lie in the directory, from the file
  /// as the test makes it; a face with no `OS/2` names no weight, one with no `head` no units per em.
  @Test func aFontWholeIsRead() throws {
    let whole = SyntheticFont(
      tables: [
        .init(tag: Self.os2Tag, bytes: Self.os2(weight: 700, capHeight: 1467)),
        .init(tag: Self.nameTag, bytes: Self.name),
        .init(tag: Self.headTag, bytes: Self.head(unitsPerEm: 1000)),
      ])
    let path = try write(whole)
    defer { remove([path]) }
    let file = try FontFile(path: path)
    #expect(try file.weightClass() == 700)
    #expect(try file.capHeightRatio() == 1467.0 / 1000.0)

    let noOS2 = try write(
      SyntheticFont(tables: [.init(tag: Self.headTag, bytes: Self.head(unitsPerEm: 1000))]))
    let noHead = try write(
      SyntheticFont(tables: [.init(tag: Self.os2Tag, bytes: Self.os2(weight: 400, capHeight: 700))])
    )
    defer { remove([noOS2, noHead]) }
    #expect(try FontFile(path: noOS2).weightClass() == nil)
    #expect(try FontFile(path: noOS2).capHeightRatio() == nil)
    #expect(try FontFile(path: noHead).capHeightRatio() == nil)
  }

  /// An `OS/2` table of version 1, whole at 78 bytes, says no cap height and is refused for nothing; its weight, at
  /// 4, is read.
  @Test func anOS2TableOfVersion1SaysNoCapHeightAndIsRefusedForNothing() throws {
    let version1 = SyntheticFont(
      tables: [
        .init(tag: Self.headTag, bytes: Self.head(unitsPerEm: 2048)),
        .init(
          tag: Self.os2Tag, bytes: SyntheticFont.uint16(1) + [UInt8](repeating: 0, count: 76)),
        .init(tag: Self.nameTag, bytes: Self.name),
      ])
    let path = try write(version1)
    defer { remove([path]) }
    let file = try FontFile(path: path)
    #expect(try file.capHeightRatio() == nil)
    #expect(try file.weightClass() == 0)
  }

  /// An `OS/2` table cut short before its weight, with the bytes of the next table after it, is refused: the weight is
  /// not read from the next table.
  @Test func anOS2TableTooShortForTheWeightIsRefused() throws {
    let cut = SyntheticFont(
      tables: [
        .init(tag: Self.os2Tag, bytes: Array(Self.os2(weight: 700, capHeight: 1467).prefix(4))),
        .init(tag: Self.nameTag, bytes: Self.name),
        .init(tag: Self.headTag, bytes: Self.head(unitsPerEm: 1000)),
      ])
    let path = try write(cut)
    defer { remove([path]) }
    #expect { try FontFile(path: path).weightClass() } throws: {
      isUnusable($0, path: path, table: "OS/2")
    }
  }

  /// An `OS/2` table of version 4 cut short before its cap height, with the bytes of the next table after it, is
  /// refused: the cap height is not read from the next table. Its weight, at 4, is still read.
  @Test func anOS2TableTooShortForTheCapHeightIsRefused() throws {
    let cut = SyntheticFont(
      tables: [
        .init(tag: Self.headTag, bytes: Self.head(unitsPerEm: 1000)),
        .init(tag: Self.os2Tag, bytes: Array(Self.os2(weight: 700, capHeight: 1467).prefix(80))),
        .init(tag: Self.nameTag, bytes: Self.name),
      ])
    let path = try write(cut)
    defer { remove([path]) }
    let file = try FontFile(path: path)
    #expect(try file.weightClass() == 700)
    #expect { try file.capHeightRatio() } throws: { isUnusable($0, path: path, table: "OS/2") }
  }

  /// A `head` table cut short before its units per em, with the bytes of the next table after it, is refused: the
  /// units per em are not read from the next table.
  @Test func aHeadTableTooShortForTheUnitsPerEmIsRefused() throws {
    let cut = SyntheticFont(
      tables: [
        .init(tag: Self.headTag, bytes: Array(Self.head(unitsPerEm: 1000).prefix(16))),
        .init(tag: Self.nameTag, bytes: Self.name),
        .init(tag: Self.os2Tag, bytes: Self.os2(weight: 700, capHeight: 1467)),
      ])
    let path = try write(cut)
    defer { remove([path]) }
    #expect { try FontFile(path: path).capHeightRatio() } throws: {
      isUnusable($0, path: path, table: "head")
    }
  }

  /// A table whose directory entry puts it outside the file is refused before any byte of it is read: one that says it
  /// holds more bytes than the file has after it, and one that says it lies past the file's end. Each is refused of
  /// the weight, which reads it alone, and of the cap height, which reads it after a `head` table that is whole.
  @Test(arguments: [
    (offset: UInt32(116), length: UInt32(300), what: "holds more bytes than the file has after it"),
    (offset: 0xFFFF_FFF0, length: UInt32(16), what: "lies past the file's end"),
  ])
  func aTablePutOutsideTheFileIsRefused(said: (offset: UInt32, length: UInt32, what: String)) throws
  {
    // Three tables after a directory of three, each brought to four bytes: `head` at byte 60, 54 bytes in 56; `OS/2`
    // at 116, 96 bytes; `name` at 212, 12 bytes. The file has 224 bytes.
    let font = SyntheticFont(
      tables: [
        .init(tag: Self.headTag, bytes: Self.head(unitsPerEm: 1000)),
        .init(
          tag: Self.os2Tag, bytes: Self.os2(weight: 700, capHeight: 1467),
          said: (said.offset, said.length)),
        .init(tag: Self.nameTag, bytes: Self.name),
      ])
    #expect(font.bytes.count == 224)
    let path = try write(font)
    defer { remove([path]) }
    let file = try FontFile(path: path)
    #expect { try file.weightClass() } throws: { isUnusable($0, path: path, table: "OS/2") }
    #expect { try file.capHeightRatio() } throws: { isUnusable($0, path: path, table: "OS/2") }
  }
}
