import CImpeller

@MainActor
public final class Paint {
  let handle: MainThreadHandle

  /// A paint that fills with `color`, or strokes with it where `strokeWidth` is given.
  public init(_ color: Color, strokeWidth: Float? = nil) throws(ImpellerError) {
    unsafe handle = MainThreadHandle(try created(ImpellerPaintNew(), by: "ImpellerPaintNew")) {
      unsafe ImpellerPaintRelease($0)
    }
    var c = color.c
    unsafe ImpellerPaintSetColor(handle.pointer, &c)
    if let strokeWidth {
      unsafe ImpellerPaintSetDrawStyle(handle.pointer, kImpellerDrawStyleStroke)
      unsafe ImpellerPaintSetStrokeWidth(handle.pointer, strokeWidth)
    }
  }
}
