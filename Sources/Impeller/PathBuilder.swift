import CImpeller

@MainActor
public final class Path {
  let handle: MainThreadHandle

  init(_ handle: MainThreadHandle) { self.handle = handle }

  public var bounds: Rect {
    var c = ImpellerRect()
    unsafe ImpellerPathGetBounds(handle.pointer, &c)
    return Rect(c)
  }
}

@MainActor
public final class PathBuilder {
  private let handle: MainThreadHandle

  public init() throws(ImpellerError) {
    unsafe handle = MainThreadHandle(
      try created(ImpellerPathBuilderNew(), by: "ImpellerPathBuilderNew")
    ) {
      unsafe ImpellerPathBuilderRelease($0)
    }
  }

  public func move(to point: Point) {
    var c = point.c
    unsafe ImpellerPathBuilderMoveTo(handle.pointer, &c)
  }

  public func addLine(to point: Point) {
    var c = point.c
    unsafe ImpellerPathBuilderLineTo(handle.pointer, &c)
  }

  public func addCubicCurve(to point: Point, control1: Point, control2: Point) {
    var (c1, c2, end) = (control1.c, control2.c, point.c)
    unsafe ImpellerPathBuilderCubicCurveTo(handle.pointer, &c1, &c2, &end)
  }

  public func addRoundedRect(_ rect: Rect, cornerRadius: Float) {
    var (c, radii) = (rect.c, ImpellerRoundingRadii(cornerRadius))
    unsafe ImpellerPathBuilderAddRoundedRect(handle.pointer, &c, &radii)
  }

  public func close() { unsafe ImpellerPathBuilderClose(handle.pointer) }

  /// The path built so far, filled by the non-zero winding rule; the builder is empty after it.
  public func takePath() throws(ImpellerError) -> Path {
    let pointer = unsafe ImpellerPathBuilderTakePathNew(handle.pointer, kImpellerFillTypeNonZero)
    return unsafe Path(
      MainThreadHandle(try created(pointer, by: "ImpellerPathBuilderTakePathNew")) {
        unsafe ImpellerPathRelease($0)
      })
  }
}

extension ImpellerRoundingRadii {
  init(_ radius: Float) {
    let corner = ImpellerPoint(x: radius, y: radius)
    self.init(top_left: corner, bottom_left: corner, top_right: corner, bottom_right: corner)
  }
}
