import CImpeller
import Foundation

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
    guard length >= 12 else { throw unusable("it has \(length) bytes, less than a font's header") }
    guard let mapped = unsafe mmap(nil, length, PROT_READ | PROT_WRITE, MAP_PRIVATE, descriptor, 0),
      unsafe mapped != MAP_FAILED
    else { throw unusable("mapping it failed: \(unsafe String(cString: strerror(errno)))") }
    let bytes = unsafe mapped.assumingMemoryBound(to: UInt8.self)
    self.path = path
    self.byteCount = length
    unsafe self.base = UnsafePointer(bytes)

    do throws(ImpellerError) {
      let isCollection = try uint32(at: 0) == 0x7474_6366  // "ttcf"
      let faceCount = isCollection ? Int(try uint32(at: 8)) : 1
      guard faceIndex >= 0, faceIndex < faceCount else {
        throw unusable("it has \(faceCount) faces, so face \(faceIndex) is not in it")
      }
      if isCollection, faceIndex > 0 {
        _ = try uint32(at: 12 + 4 * faceIndex)
        for byte in 0..<4 { unsafe bytes[12 + byte] = unsafe bytes[12 + 4 * faceIndex + byte] }
      }
    } catch {
      unsafe munmap(mapped, length)
      throw error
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

  private func requireBytes(_ count: Int, at offset: Int) throws(ImpellerError) {
    guard offset >= 0, offset <= byteCount - count else {
      throw .unusableFont(
        path: path, reason: "it points at byte \(offset), and has \(byteCount) bytes")
    }
  }

  /// impeller.h calls `on_release` nullable, but Impeller calls it unasked and a NULL one crashes the process.
  var mapping: ImpellerMapping {
    unsafe ImpellerMapping(data: base, length: UInt64(byteCount), on_release: { _ in })
  }
}
