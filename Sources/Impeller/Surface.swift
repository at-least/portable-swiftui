import CImpeller

/// What a display list is drawn onto.
@MainActor
public class Surface {
  let handle: MainThreadHandle

  init(_ handle: MainThreadHandle) { self.handle = handle }

  public func draw(_ displayList: DisplayList) throws(ImpellerError) {
    let drawn = unsafe ImpellerSurfaceDrawDisplayList(handle.pointer, displayList.pointer)
    try succeeded(drawn, in: "ImpellerSurfaceDrawDisplayList")
  }
}

/// A surface of a window, shown once by `present()`.
@MainActor
public final class WindowSurface: Surface {
  public func present() throws(ImpellerError) {
    let presented = unsafe ImpellerSurfacePresent(handle.pointer)
    try succeeded(presented, in: "ImpellerSurfacePresent")
  }

  #if os(macOS)
    /// Wraps the `CAMetalDrawable` at this address. Its layer's device has to be the context's.
    @unsafe
    public init(context: Context, metalDrawable: UnsafeMutableRawPointer) throws(ImpellerError) {
      let pointer = unsafe ImpellerSurfaceCreateWrappedMetalDrawableNew(
        context.pointer, metalDrawable)
      let created = unsafe try created(pointer, by: "ImpellerSurfaceCreateWrappedMetalDrawableNew")
      unsafe super.init(MainThreadHandle(created) { unsafe ImpellerSurfaceRelease($0) })
    }
  #endif

  override init(_ handle: MainThreadHandle) { super.init(handle) }
}

@MainActor
public final class OffscreenSurface: Surface {
  public let size: PixelSize

  public init(context: Context, size: PixelSize) throws(ImpellerError) {
    var c = size.c
    let pointer = unsafe ImpellerSurfaceCreateOffscreenNew(context.pointer, &c, false)
    let created = unsafe try created(pointer, by: "ImpellerSurfaceCreateOffscreenNew")
    self.size = size
    unsafe super.init(MainThreadHandle(created) { unsafe ImpellerSurfaceRelease($0) })
  }

  /// The pixels, four bytes each (red, green, blue, alpha; the colors multiplied by the alpha), the top row first.
  public func readPixels() throws(ImpellerError) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
    let count = UInt64(pixels.count)
    let read = unsafe ImpellerSurfaceReadPixels(handle.pointer, &pixels, count)
    try succeeded(read, in: "ImpellerSurfaceReadPixels")
    return pixels
  }
}
