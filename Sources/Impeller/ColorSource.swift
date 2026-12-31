import CImpeller

@MainActor
public final class ColorSource {
  let handle: MainThreadHandle

  private init(_ handle: MainThreadHandle) { self.handle = handle }

  public static func linearGradient(
    from start: Point,
    to end: Point,
    stops: [GradientStop],
    tileMode: TileMode = .clamp
  ) throws(ImpellerError) -> ColorSource {
    guard stops.count >= 2 else {
      throw .refused(function: "ImpellerColorSourceCreateLinearGradientNew")
    }
    var cStart = start.c
    var cEnd = end.c
    let colors = stops.map(\.color.c)
    let locations = stops.map(\.location)
    let pointer = unsafe ImpellerColorSourceCreateLinearGradientNew(
      &cStart, &cEnd, UInt32(stops.count), colors, locations, tileMode.c, nil)
    return unsafe ColorSource(
      MainThreadHandle(try created(pointer, by: "ImpellerColorSourceCreateLinearGradientNew")) {
        unsafe ImpellerColorSourceRelease($0)
      })
  }

  public static func radialGradient(
    center: Point,
    radius: Float,
    stops: [GradientStop],
    tileMode: TileMode = .clamp
  ) throws(ImpellerError) -> ColorSource {
    guard stops.count >= 2 else {
      throw .refused(function: "ImpellerColorSourceCreateRadialGradientNew")
    }
    var cCenter = center.c
    let colors = stops.map(\.color.c)
    let locations = stops.map(\.location)
    let pointer = unsafe ImpellerColorSourceCreateRadialGradientNew(
      &cCenter, radius, UInt32(stops.count), colors, locations, tileMode.c, nil)
    return unsafe ColorSource(
      MainThreadHandle(try created(pointer, by: "ImpellerColorSourceCreateRadialGradientNew")) {
        unsafe ImpellerColorSourceRelease($0)
      })
  }

  public static func image(
    _ texture: Texture,
    horizontalTileMode: TileMode = .clamp,
    verticalTileMode: TileMode = .clamp,
    sampling: TextureSampling = .linear
  ) throws(ImpellerError) -> ColorSource {
    let pointer = unsafe ImpellerColorSourceCreateImageNew(
      texture.pointer, horizontalTileMode.c, verticalTileMode.c, sampling.c, nil)
    return unsafe ColorSource(
      MainThreadHandle(try created(pointer, by: "ImpellerColorSourceCreateImageNew")) {
        unsafe ImpellerColorSourceRelease($0)
      })
  }
}
