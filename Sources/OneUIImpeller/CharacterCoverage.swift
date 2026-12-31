import Impeller

/// Which characters a font face has a glyph for, read from its `cmap` table. Impeller has no call that says so: it draws
/// the box for a missing glyph and tells nobody.
struct CharacterCoverage: Sendable {
  /// Sorted, and none touches the next.
  private var ranges: [ClosedRange<UInt32>] = []

  init(_ file: FontFile) throws(ImpellerError) {
    func unusable(_ reason: String) -> ImpellerError {
      .unusableFont(path: file.path, reason: reason)
    }
    let face = try file.faceOffset()
    let tables = Int(try file.uint16(at: face + 4))
    let cmapTag: UInt32 = 0x636D_6170  // "cmap"
    var cmap: Int?
    for table in 0..<tables where try file.uint32(at: face + 12 + 16 * table) == cmapTag {
      cmap = Int(try file.uint32(at: face + 12 + 16 * table + 8))
    }
    guard let cmap else { throw unusable("it has no cmap table") }

    // Format 12 holds all of Unicode and format 4 its first 65,536 characters; a font with both repeats those in 12.
    var (all, basic): (Int?, Int?)
    for record in 0..<Int(try file.uint16(at: cmap + 2)) {
      let subtable = cmap + Int(try file.uint32(at: cmap + 4 + 8 * record + 4))
      switch try file.uint16(at: subtable) {
      case 12: all = subtable
      case 4: basic = subtable
      default: break
      }
    }
    if let all {
      try readFormat12(file, at: all)
    } else if let basic {
      try readFormat4(file, at: basic)
    } else {
      throw unusable("its cmap table has no subtable of format 4 or 12")
    }
    merge()
  }

  func contains(_ scalar: Unicode.Scalar) -> Bool {
    var (low, high) = (0, ranges.count)
    while low < high {
      let middle = (low + high) / 2
      if ranges[middle].upperBound < scalar.value { low = middle + 1 } else { high = middle }
    }
    return low < ranges.count && ranges[low].contains(scalar.value)
  }

  private mutating func readFormat12(_ file: FontFile, at subtable: Int) throws(ImpellerError) {
    for group in 0..<Int(try file.uint32(at: subtable + 12)) {
      let record = subtable + 16 + 12 * group
      let (first, last) = (try file.uint32(at: record), try file.uint32(at: record + 4))
      if first <= last { ranges.append(first...last) }
    }
  }

  private mutating func readFormat4(_ file: FontFile, at subtable: Int) throws(ImpellerError) {
    let segments = Int(try file.uint16(at: subtable + 6)) / 2
    let ends = subtable + 14
    let starts = ends + 2 * segments + 2
    let deltas = starts + 2 * segments
    let rangeOffsets = deltas + 2 * segments
    for segment in 0..<segments {
      let last = try file.uint16(at: ends + 2 * segment)
      let first = try file.uint16(at: starts + 2 * segment)
      let delta = try file.uint16(at: deltas + 2 * segment)
      let rangeOffset = Int(try file.uint16(at: rangeOffsets + 2 * segment))
      guard first <= last, first != 0xFFFF else { continue }
      for character in first...last {
        var glyph = character
        if rangeOffset != 0 {
          glyph = try file.uint16(
            at: rangeOffsets + 2 * segment + rangeOffset + 2 * Int(character - first))
        }
        if rangeOffset == 0 || glyph != 0 { glyph &+= delta }
        if glyph != 0 { ranges.append(UInt32(character)...UInt32(character)) }
      }
    }
  }

  private mutating func merge() {
    var merged: [ClosedRange<UInt32>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      if let last = merged.last, range.lowerBound <= last.upperBound &+ 1 {
        merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
      } else {
        merged.append(range)
      }
    }
    ranges = merged
  }
}
