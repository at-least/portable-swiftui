import CImpeller

/// Drawing commands, recorded once and drawn any number of times; impeller.h documents display lists as thread-safe.
@safe
public final class DisplayList: Sendable {
  nonisolated(unsafe) let pointer: OpaquePointer

  init(owning pointer: OpaquePointer) { unsafe self.pointer = unsafe pointer }

  deinit { unsafe ImpellerDisplayListRelease(pointer) }
}

@MainActor
public final class DisplayListBuilder {
  private let handle: MainThreadHandle

  public init() throws(ImpellerError) {
    unsafe handle = MainThreadHandle(
      try created(ImpellerDisplayListBuilderNew(nil), by: "ImpellerDisplayListBuilderNew")
    ) {
      unsafe ImpellerDisplayListBuilderRelease($0)
    }
  }

  public func save() { unsafe ImpellerDisplayListBuilderSave(handle.pointer) }

  public func saveLayer(bounds: Rect, paint: Paint? = nil, backdrop: ImageFilter? = nil) {
    var c = bounds.c
    unsafe ImpellerDisplayListBuilderSaveLayer(
      handle.pointer, &c, paint?.handle.pointer, backdrop?.handle.pointer)
  }

  public func restore() { unsafe ImpellerDisplayListBuilderRestore(handle.pointer) }

  public func scale(x: Float, y: Float) {
    unsafe ImpellerDisplayListBuilderScale(handle.pointer, x, y)
  }

  public func rotate(degrees: Float) {
    unsafe ImpellerDisplayListBuilderRotate(handle.pointer, degrees)
  }

  public func translate(x: Float, y: Float) {
    unsafe ImpellerDisplayListBuilderTranslate(handle.pointer, x, y)
  }

  public func clip(to rect: Rect) {
    var c = rect.c
    unsafe ImpellerDisplayListBuilderClipRect(handle.pointer, &c, kImpellerClipOperationIntersect)
  }

  public func clipRoundedRect(
    _ rect: Rect, cornerRadius: Float, operation: ClipOperation = .intersect
  ) {
    var (c, radii) = (rect.c, ImpellerRoundingRadii(cornerRadius))
    unsafe ImpellerDisplayListBuilderClipRoundedRect(handle.pointer, &c, &radii, operation.c)
  }

  public func clipPath(_ path: Path, operation: ClipOperation = .intersect) {
    unsafe ImpellerDisplayListBuilderClipPath(handle.pointer, path.handle.pointer, operation.c)
  }

  /// Fills everything the clip lets through.
  public func draw(_ paint: Paint) {
    unsafe ImpellerDisplayListBuilderDrawPaint(handle.pointer, paint.handle.pointer)
  }

  public func draw(_ rect: Rect, with paint: Paint) {
    var c = rect.c
    unsafe ImpellerDisplayListBuilderDrawRect(handle.pointer, &c, paint.handle.pointer)
  }

  public func drawRoundedRect(_ rect: Rect, cornerRadius: Float, with paint: Paint) {
    var (c, radii) = (rect.c, ImpellerRoundingRadii(cornerRadius))
    unsafe ImpellerDisplayListBuilderDrawRoundedRect(
      handle.pointer, &c, &radii, paint.handle.pointer)
  }

  public func draw(_ path: Path, with paint: Paint) {
    unsafe ImpellerDisplayListBuilderDrawPath(
      handle.pointer, path.handle.pointer, paint.handle.pointer)
  }

  public func drawTexture(
    _ texture: Texture,
    at point: Point,
    sampling: TextureSampling = .linear,
    paint: Paint? = nil
  ) {
    var c = point.c
    unsafe ImpellerDisplayListBuilderDrawTexture(
      handle.pointer, texture.pointer, &c, sampling.c, paint?.handle.pointer)
  }

  public func drawTexture(
    _ texture: Texture,
    source: Rect,
    destination: Rect,
    sampling: TextureSampling = .linear,
    paint: Paint? = nil
  ) {
    var (src, dst) = (source.c, destination.c)
    unsafe ImpellerDisplayListBuilderDrawTextureRect(
      handle.pointer, texture.pointer, &src, &dst, sampling.c, paint?.handle.pointer)
  }

  /// The shadow of a path whose own filling is opaque.
  public func drawShadow(of path: Path, color: Color, elevation: Float, pixelRatio: Float) {
    var c = color.c
    unsafe ImpellerDisplayListBuilderDrawShadow(
      handle.pointer, path.handle.pointer, &c, elevation, false, pixelRatio)
  }

  public func draw(_ paragraph: Paragraph, at point: Point) {
    var c = point.c
    unsafe ImpellerDisplayListBuilderDrawParagraph(handle.pointer, paragraph.handle.pointer, &c)
  }

  public func draw(_ blob: GlyphBlob, at point: Point, with paint: Paint) {
    var c = point.c
    unsafe ImpellerDisplayListBuilderDrawGlyphBlob(
      handle.pointer, blob.handle.pointer, &c, paint.handle.pointer)
  }

  /// What was recorded so far; the builder is empty after it.
  public func build() throws(ImpellerError) -> DisplayList {
    let pointer = unsafe ImpellerDisplayListBuilderCreateDisplayListNew(handle.pointer)
    return unsafe DisplayList(
      owning: try created(pointer, by: "ImpellerDisplayListBuilderCreateDisplayListNew"))
  }
}
