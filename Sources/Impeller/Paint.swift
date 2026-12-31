import CImpeller

@MainActor
public final class Paint {
  let handle: MainThreadHandle

  public init() throws(ImpellerError) {
    unsafe handle = MainThreadHandle(try created(ImpellerPaintNew(), by: "ImpellerPaintNew")) {
      unsafe ImpellerPaintRelease($0)
    }
  }

  /// A paint that fills with `color`, or strokes with it where `strokeWidth` is given.
  public convenience init(_ color: Color, strokeWidth: Float? = nil) throws(ImpellerError) {
    try self.init()
    setColor(color)
    if let strokeWidth {
      setDrawStyle(.stroke)
      setStrokeWidth(strokeWidth)
    }
  }

  public func setColor(_ color: Color) {
    var c = color.c
    unsafe ImpellerPaintSetColor(handle.pointer, &c)
  }

  public func setBlendMode(_ mode: BlendMode) {
    unsafe ImpellerPaintSetBlendMode(handle.pointer, mode.c)
  }

  public func setDrawStyle(_ style: DrawStyle) {
    unsafe ImpellerPaintSetDrawStyle(handle.pointer, style.c)
  }

  public func setStrokeCap(_ cap: StrokeCap) {
    unsafe ImpellerPaintSetStrokeCap(handle.pointer, cap.c)
  }

  public func setStrokeJoin(_ join: StrokeJoin) {
    unsafe ImpellerPaintSetStrokeJoin(handle.pointer, join.c)
  }

  public func setStrokeWidth(_ width: Float) {
    unsafe ImpellerPaintSetStrokeWidth(handle.pointer, width)
  }

  public func setStrokeMiter(_ miter: Float) {
    unsafe ImpellerPaintSetStrokeMiter(handle.pointer, miter)
  }

  public func setColorSource(_ colorSource: ColorSource) {
    unsafe ImpellerPaintSetColorSource(handle.pointer, colorSource.handle.pointer)
  }

  public func setImageFilter(_ imageFilter: ImageFilter) {
    unsafe ImpellerPaintSetImageFilter(handle.pointer, imageFilter.handle.pointer)
  }

  public func setMaskFilter(_ maskFilter: MaskFilter) {
    unsafe ImpellerPaintSetMaskFilter(handle.pointer, maskFilter.handle.pointer)
  }
}
