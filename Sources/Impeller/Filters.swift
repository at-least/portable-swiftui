import CImpeller

@MainActor
public final class ImageFilter {
  let handle: MainThreadHandle

  private init(_ handle: MainThreadHandle) { self.handle = handle }

  public static func blur(
    sigmaX: Float,
    sigmaY: Float,
    tileMode: TileMode = .clamp
  ) throws(ImpellerError) -> ImageFilter {
    let pointer = unsafe ImpellerImageFilterCreateBlurNew(sigmaX, sigmaY, tileMode.c)
    return unsafe ImageFilter(
      MainThreadHandle(try created(pointer, by: "ImpellerImageFilterCreateBlurNew")) {
        unsafe ImpellerImageFilterRelease($0)
      })
  }

  public static func blur(sigma: Float, tileMode: TileMode = .clamp) throws(ImpellerError)
    -> ImageFilter
  {
    try blur(sigmaX: sigma, sigmaY: sigma, tileMode: tileMode)
  }

  public static func dilate(radiusX: Float, radiusY: Float) throws(ImpellerError) -> ImageFilter {
    let pointer = unsafe ImpellerImageFilterCreateDilateNew(radiusX, radiusY)
    return unsafe ImageFilter(
      MainThreadHandle(try created(pointer, by: "ImpellerImageFilterCreateDilateNew")) {
        unsafe ImpellerImageFilterRelease($0)
      })
  }

  public static func erode(radiusX: Float, radiusY: Float) throws(ImpellerError) -> ImageFilter {
    let pointer = unsafe ImpellerImageFilterCreateErodeNew(radiusX, radiusY)
    return unsafe ImageFilter(
      MainThreadHandle(try created(pointer, by: "ImpellerImageFilterCreateErodeNew")) {
        unsafe ImpellerImageFilterRelease($0)
      })
  }

  public static func compose(outer: ImageFilter, inner: ImageFilter) throws(ImpellerError)
    -> ImageFilter
  {
    let pointer = unsafe ImpellerImageFilterCreateComposeNew(
      outer.handle.pointer, inner.handle.pointer)
    return unsafe ImageFilter(
      MainThreadHandle(try created(pointer, by: "ImpellerImageFilterCreateComposeNew")) {
        unsafe ImpellerImageFilterRelease($0)
      })
  }
}

@MainActor
public final class MaskFilter {
  let handle: MainThreadHandle

  private init(_ handle: MainThreadHandle) { self.handle = handle }

  public static func blur(style: BlurStyle = .normal, sigma: Float) throws(ImpellerError)
    -> MaskFilter
  {
    let pointer = unsafe ImpellerMaskFilterCreateBlurNew(style.c, sigma)
    return unsafe MaskFilter(
      MainThreadHandle(try created(pointer, by: "ImpellerMaskFilterCreateBlurNew")) {
        unsafe ImpellerMaskFilterRelease($0)
      })
  }
}
