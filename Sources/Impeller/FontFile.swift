import CImpeller
import Foundation

#if os(Windows)
  import WinSDK
#endif

/// A font file mapped into memory, with one of its faces chosen.
///
/// The mapping is never removed: Impeller keeps pointers into it for as long as anything drawn with the font lives, and
/// tells only of a registration's end, not of the last glyph's. So whoever makes one keeps it and takes it again for the
/// same face, as `FontRegistry` does; its pages are the file's own, which the system may drop.
@safe
public struct FontFile: Sendable {
  public let path: String
  public let byteCount: Int
  nonisolated(unsafe) let base: UnsafePointer<UInt8>

  /// `faceIndex` chooses the face of a collection (.ttc); a file of one font has face 0 alone.
  ///
  /// ImpellerTypographyContextRegisterFont takes a collection's first face and has no argument for another, so the
  /// mapping is private and its header's first offset is overwritten with the chosen face's: the file stays as it is.
  public init(path: String, faceIndex: Int = 0) throws(ImpellerError) {
    func unusable(_ reason: String) -> ImpellerError { .unusableFont(path: path, reason: reason) }
    #if os(Linux)
      let descriptor = unsafe open(path, O_RDONLY | O_CLOEXEC)
      guard descriptor >= 0 else {
        throw unusable("opening it failed: \(unsafe String(cString: strerror(errno)))")
      }
      defer { close(descriptor) }
      var status = stat()
      guard unsafe fstat(descriptor, &status) == 0 else {
        throw unusable("reading its size failed: \(unsafe String(cString: strerror(errno)))")
      }
      let length = Int(status.st_size)
      guard length >= 12 else {
        throw unusable("it has \(length) bytes, less than a font's header")
      }
      guard
        let mapped = unsafe mmap(
          nil, length, PROT_READ | PROT_WRITE, MAP_PRIVATE, descriptor, 0),
        unsafe mapped != MAP_FAILED
      else { throw unusable("mapping it failed: \(unsafe String(cString: strerror(errno)))") }
      let bytes = unsafe mapped.assumingMemoryBound(to: UInt8.self)
      self.path = path
      self.byteCount = length
      unsafe self.base = UnsafePointer(bytes)

      do throws(ImpellerError) {
        try unsafe Self.selectFace(
          faceIndex: faceIndex, path: path, byteCount: length, bytes: bytes, unusable: unusable)
      } catch {
        unsafe munmap(mapped, length)
        throw error
      }
    #elseif os(Windows)
      let file = path.withCString(encodedAs: UTF16.self) { widePath in
        unsafe CreateFileW(
          widePath,
          DWORD(GENERIC_READ),
          DWORD(FILE_SHARE_READ),
          nil,
          DWORD(OPEN_EXISTING),
          DWORD(FILE_ATTRIBUTE_NORMAL),
          nil)
      }
      guard let file = unsafe file, unsafe file != INVALID_HANDLE_VALUE else {
        throw unusable("opening it failed (Win32 error \(GetLastError()))")
      }
      defer { unsafe CloseHandle(file) }
      var fileSize = LARGE_INTEGER()
      let sized = withUnsafeMutablePointer(to: &fileSize) { pointer in
        unsafe GetFileSizeEx(file, pointer)
      }
      guard sized != false else {
        throw unusable("reading its size failed (Win32 error \(GetLastError()))")
      }
      let length64 = unsafe fileSize.QuadPart
      guard length64 >= 12, length64 <= Int64(Int.max) else {
        throw unusable("it has \(length64) bytes, less than a font's header or out of range")
      }
      let length = Int(length64)
      guard
        let mapping = unsafe CreateFileMappingW(
          file, nil, DWORD(PAGE_WRITECOPY), 0, 0, nil)
      else {
        throw unusable("creating its file mapping failed (Win32 error \(GetLastError()))")
      }
      defer { unsafe CloseHandle(mapping) }
      guard let mapped = unsafe MapViewOfFile(mapping, DWORD(FILE_MAP_COPY), 0, 0, 0) else {
        throw unusable("mapping it failed (Win32 error \(GetLastError()))")
      }
      let bytes = unsafe mapped.assumingMemoryBound(to: UInt8.self)
      self.path = path
      self.byteCount = length
      unsafe self.base = UnsafePointer(bytes)

      do throws(ImpellerError) {
        try unsafe Self.selectFace(
          faceIndex: faceIndex, path: path, byteCount: length, bytes: bytes, unusable: unusable)
      } catch {
        unsafe UnmapViewOfFile(mapped)
        throw error
      }
    #else
      throw unusable("font file mapping is not implemented for this operating system")
    #endif
  }

  private static func selectFace(
    faceIndex: Int, path: String, byteCount: Int, bytes: UnsafeMutablePointer<UInt8>,
    unusable: (String) -> ImpellerError
  ) throws(ImpellerError) {
    func require(_ count: Int, at offset: Int) throws(ImpellerError) {
      guard offset >= 0, offset <= byteCount - count else {
        throw .unusableFont(
          path: path, reason: "it points at byte \(offset), and has \(byteCount) bytes")
      }
    }
    func readUInt32(at offset: Int) throws(ImpellerError) -> UInt32 {
      try require(4, at: offset)
      return unsafe UInt32(bytes[offset]) << 24
        | UInt32(bytes[offset + 1]) << 16
        | UInt32(bytes[offset + 2]) << 8
        | UInt32(bytes[offset + 3])
    }
    let isCollection = try readUInt32(at: 0) == 0x7474_6366  // "ttcf"
    let faceCount = isCollection ? Int(try readUInt32(at: 8)) : 1
    guard faceIndex >= 0, faceIndex < faceCount else {
      throw unusable("it has \(faceCount) faces, so face \(faceIndex) is not in it")
    }
    if isCollection, faceIndex > 0 {
      _ = try readUInt32(at: 12 + 4 * faceIndex)
      for byte in 0..<4 { unsafe bytes[12 + byte] = unsafe bytes[12 + 4 * faceIndex + byte] }
    }
  }

  /// Where the chosen face's table directory begins.
  public func faceOffset() throws(ImpellerError) -> Int {
    try uint32(at: 0) == 0x7474_6366 ? Int(try uint32(at: 12)) : 0
  }

  public func uint16(at offset: Int) throws(ImpellerError) -> UInt16 {
    try requireBytes(2, at: offset)
    return unsafe UInt16(base[offset]) << 8 | UInt16(base[offset + 1])
  }

  public func uint32(at offset: Int) throws(ImpellerError) -> UInt32 {
    UInt32(try uint16(at: offset)) << 16 | UInt32(try uint16(at: offset + 2))
  }

  /// Where the table of `tag` begins in the chosen face, or `nil` where the face has no such table. A table that the
  /// directory puts outside the file makes the font unusable, as `tableRange(_:)` says.
  public func tableOffset(_ tag: UInt32) throws(ImpellerError) -> Int? {
    try tableRange(tag)?.offset
  }

  /// Where the table of `tag` lies in the chosen face and how many bytes it holds, or `nil` where the face has no such
  /// table.
  ///
  /// The face's table directory lies at its offset: 4 bytes of the version, `numTables`, 6 bytes of search data, then
  /// `numTables` entries of 16 bytes, each the tag, a checksum, the offset and the length. A table that the directory
  /// puts outside the file, by where it lies or by its length, makes the font unusable: nothing that lies past the
  /// table is read for its own.
  public func tableRange(_ tag: UInt32) throws(ImpellerError) -> (offset: Int, length: Int)? {
    let face = try faceOffset()
    let tables = Int(try uint16(at: face + 4))
    for table in 0..<tables {
      let entry = face + 12 + 16 * table
      guard try uint32(at: entry) == tag else { continue }
      let (offset, length) = (Int(try uint32(at: entry + 8)), Int(try uint32(at: entry + 12)))
      guard offset >= 0, length >= 0, offset <= byteCount, length <= byteCount - offset else {
        throw .unusableFont(
          path: path,
          reason:
            "its \(Self.name(of: tag)) table lies at byte \(offset) and holds \(length) bytes, and it has \(byteCount)"
        )
      }
      return (offset, length)
    }
    return nil
  }

  /// The weight the face names itself, `OS/2` `usWeightClass` (400 regular, 700 bold); `nil` where it has no `OS/2`
  /// table. An `OS/2` table that ends before the weight makes the font unusable.
  public func weightClass() throws(ImpellerError) -> UInt16? {
    guard let os2 = try tableRange(0x4F53_2F32) else { return nil }  // "OS/2"
    guard os2.length >= 6 else {
      throw .unusableFont(
        path: path,
        reason: "its OS/2 table holds \(os2.length) bytes, fewer than the 6 that name its weight")
    }
    return try uint16(at: os2.offset + 4)
  }

  /// The height of a capital letter as a fraction of the font size: `OS/2` `sCapHeight` over `head` `unitsPerEm`.
  ///
  /// `nil` where the face has no `head` table or its `unitsPerEm` is 0, and where it has no `OS/2` table of version 2
  /// or later whose `sCapHeight` is positive: nothing in it says how high a capital letter is. A `head` table that
  /// ends before the `unitsPerEm`, or an `OS/2` table of version 2 or later that ends before the `sCapHeight`, makes
  /// the font unusable.
  public func capHeightRatio() throws(ImpellerError) -> Double? {
    guard let head = try tableRange(0x6865_6164) else { return nil }  // "head"
    guard head.length >= 20 else {
      throw .unusableFont(
        path: path,
        reason:
          "its head table holds \(head.length) bytes, fewer than the 20 that name its units per em")
    }
    let unitsPerEm = try uint16(at: head.offset + 18)
    guard unitsPerEm > 0, let os2 = try tableRange(0x4F53_2F32) else { return nil }  // "OS/2"
    guard os2.length >= 2 else {
      throw .unusableFont(
        path: path,
        reason: "its OS/2 table holds \(os2.length) bytes, fewer than the 2 that name its version")
    }
    guard try uint16(at: os2.offset) >= 2 else { return nil }
    guard os2.length >= 90 else {
      throw .unusableFont(
        path: path,
        reason:
          "its OS/2 table holds \(os2.length) bytes, fewer than the 90 that name its cap height")
    }
    let capHeight = Int16(bitPattern: try uint16(at: os2.offset + 88))
    guard capHeight > 0 else { return nil }
    return Double(capHeight) / Double(unitsPerEm)
  }

  /// The four bytes of a table's tag as the word they spell, for a reason given to a person.
  private static func name(of tag: UInt32) -> String {
    String(
      decoding: [
        UInt8(truncatingIfNeeded: tag >> 24), UInt8(truncatingIfNeeded: tag >> 16),
        UInt8(truncatingIfNeeded: tag >> 8), UInt8(truncatingIfNeeded: tag),
      ], as: UTF8.self)
  }

  private func requireBytes(_ count: Int, at offset: Int) throws(ImpellerError) {
    guard offset >= 0, offset <= byteCount - count else {
      throw .unusableFont(
        path: path, reason: "it points at byte \(offset), and has \(byteCount) bytes")
    }
  }

  /// `on_release` is a no-op and not `nil`: the pages stay mapped for ever, as the type says, and upstream Impeller,
  /// which calls the callback only where it is not null, is not leaned on for that.
  var mapping: ImpellerMapping {
    unsafe ImpellerMapping(data: base, length: UInt64(byteCount), on_release: { _ in })
  }
}
