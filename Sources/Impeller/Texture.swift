import CImpeller

/// A GPU-resident texture. impeller.h documents textures as thread-safe.
@safe
public final class Texture: Sendable {
  nonisolated(unsafe) let pointer: OpaquePointer
  public let size: PixelSize

  private init(owning pointer: OpaquePointer, size: PixelSize) {
    unsafe self.pointer = unsafe pointer
    self.size = size
  }

  deinit { unsafe ImpellerTextureRelease(pointer) }

  /// Uploads tightly packed RGBA8888 pixels (width * height * 4 bytes, top row first).
  ///
  /// Uses a real non-null `on_release` callback on `ImpellerMapping` because Impeller invokes it unconditionally
  /// (possibly on a background thread once upload completes) and crashes if `on_release` is NULL.
  public static func makeRGBA8888(
    context: Context,
    size: PixelSize,
    bytes: [UInt8]
  ) throws(ImpellerError) -> Texture {
    guard size.width > 0, size.height > 0 else {
      throw .refused(function: "ImpellerTextureCreateWithContentsNew")
    }
    let (pixelCount, pixelOverflow) = size.width.multipliedReportingOverflow(by: size.height)
    let (expectedBytes, byteOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
    guard !pixelOverflow, !byteOverflow, bytes.count == expectedBytes else {
      throw .refused(function: "ImpellerTextureCreateWithContentsNew")
    }

    let buffer = TexturePixelBuffer(bytes: bytes)
    let baton = unsafe Unmanaged.passRetained(buffer).toOpaque()
    var descriptor = ImpellerTextureDescriptor(
      pixel_format: kImpellerPixelFormatRGBA8888,
      size: size.c,
      mip_count: 1)
    var mapping = unsafe ImpellerMapping(
      data: UnsafePointer(buffer.pointer),
      length: UInt64(expectedBytes),
      on_release: releaseTexturePixelBuffer)
    let pointer = unsafe ImpellerTextureCreateWithContentsNew(
      context.pointer, &descriptor, &mapping, baton)
    return unsafe Texture(
      owning: try created(pointer, by: "ImpellerTextureCreateWithContentsNew"),
      size: size)
  }
}

/// Owns a stable heap copy of uploaded pixel bytes until Impeller's `on_release` callback fires.
@safe
private final class TexturePixelBuffer: Sendable {
  nonisolated(unsafe) let pointer: UnsafeMutablePointer<UInt8>

  init(bytes: [UInt8]) {
    let allocated = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
    bytes.withUnsafeBufferPointer { source in
      if let base = source.baseAddress {
        unsafe allocated.initialize(from: base, count: bytes.count)
      }
    }
    unsafe self.pointer = unsafe allocated
  }

  deinit {
    unsafe pointer.deallocate()
  }
}

private func releaseTexturePixelBuffer(_ userData: UnsafeMutableRawPointer?) {
  guard let userData = unsafe userData else { return }
  unsafe Unmanaged<TexturePixelBuffer>.fromOpaque(userData).release()
}
