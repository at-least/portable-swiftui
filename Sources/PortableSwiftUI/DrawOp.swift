public enum FontWeight: Int, CaseIterable, Sendable {
  case regular = 400
  case medium = 500
  case semibold = 600
  case bold = 700
}

public struct TextStyle: Hashable, Sendable {
  /// Each character is drawn with the first of these that has it.
  public var families: [String]
  public var size: Double
  public var weight: FontWeight
  public var color: Color
  /// Extra horizontal spacing (in points; may be negative) between adjacent glyphs.
  public var letterSpacing: Double
  /// The most lines the text is laid out in; `nil` for as many as it takes. A line cut off by it ends as
  /// `truncationMode` says.
  public var lineLimit: Int?
  /// Whether the text takes the height of `lineLimit` lines where it has fewer.
  public var reservesLineLimitSpace: Bool
  /// Extra space, in points, between two lines it is wrapped into.
  public var lineSpacing: Double
  /// Where the ellipsis stands on a line cut off by `lineLimit`.
  public var truncationMode: Text.TruncationMode
  /// How each line is placed across the width the text is laid out in.
  public var alignment: TextAlignment
  /// The design of the font, as `Font.monospaced()` sets it, for the renderer to draw.
  public var design: Font.Design
  /// Whether the digits are drawn each as wide as the others, as `Font.monospacedDigit()` sets it, for the renderer to
  /// draw.
  public var monospacedDigit: Bool

  public init(
    families: [String], size: Double, weight: FontWeight = .regular, color: Color,
    letterSpacing: Double = 0, lineLimit: Int? = nil, reservesLineLimitSpace: Bool = false,
    lineSpacing: Double = 0, truncationMode: Text.TruncationMode = .tail,
    alignment: TextAlignment = .leading, design: Font.Design = .default,
    monospacedDigit: Bool = false
  ) {
    self.families = families
    self.size = size
    self.weight = weight
    self.color = color
    self.letterSpacing = letterSpacing
    self.lineLimit = lineLimit
    self.reservesLineLimitSpace = reservesLineLimitSpace
    self.lineSpacing = lineSpacing
    self.truncationMode = truncationMode
    self.alignment = alignment
    self.design = design
    self.monospacedDigit = monospacedDigit
  }
}

public struct GradientStop: Hashable, Sendable {
  public var color: Color
  /// Position along the gradient, typically in `0...1`.
  public var location: Double

  public init(color: Color, location: Double) {
    self.color = color
    self.location = location
  }
}

public enum ImageBufferError: Error, Hashable, Sendable, CustomStringConvertible {
  case nonPositiveDimensions(width: Int, height: Int)
  case byteCountMismatch(width: Int, height: Int, actualBytes: Int)

  public var description: String {
    switch self {
    case .nonPositiveDimensions(let width, let height):
      "ImageBuffer dimensions must be positive, found width=\(width) height=\(height); pass width > 0 and height > 0"
    case .byteCountMismatch(let width, let height, let actualBytes):
      "ImageBuffer byte count mismatch for \(width)x\(height): found \(actualBytes) bytes, expected \(width * height * 4) bytes (width * height * 4 RGBA8888)"
    }
  }
}

/// Tightly packed RGBA8888 pixel data, top row first, four bytes per pixel, its alpha premultiplied: the renderer draws
/// the bytes as that.
public struct ImageBuffer: Hashable, Sendable {
  public let width: Int
  public let height: Int
  /// Premultiplied RGBA: `red`, `green` and `blue` of a pixel are already scaled by its `alpha`, so none is above it.
  /// The initializer checks the count of the bytes alone, so straight-alpha pixels are to be premultiplied before.
  public let rgbaBytes: [UInt8]

  public init(width: Int, height: Int, rgbaBytes: [UInt8]) throws(ImageBufferError) {
    guard width > 0, height > 0 else {
      throw .nonPositiveDimensions(width: width, height: height)
    }
    let (pixelCount, pixelOverflow) = width.multipliedReportingOverflow(by: height)
    let (expectedBytes, byteOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
    guard !pixelOverflow, !byteOverflow, rgbaBytes.count == expectedBytes else {
      throw .byteCountMismatch(width: width, height: height, actualBytes: rgbaBytes.count)
    }
    self.width = width
    self.height = height
    self.rgbaBytes = rgbaBytes
  }

  /// A copy of the pixels that `rect`, in pixels from the top left, touches: a fraction of a pixel takes the whole of it,
  /// and what is outside the image is left off. `nil` where `rect` has a part that is not finite, no positive width or
  /// height, or touches no pixel of the image.
  public func cropping(to rect: Rect) -> ImageBuffer? {
    guard rect.x.isFinite, rect.y.isFinite, rect.width.isFinite, rect.height.isFinite,
      rect.width > 0, rect.height > 0
    else {
      return nil
    }
    // Clamped before they are made integers, as one beyond `Int` traps.
    let minX = max(0, rect.x.rounded(.down))
    let minY = max(0, rect.y.rounded(.down))
    let maxX = min(Double(width), (rect.x + rect.width).rounded(.up))
    let maxY = min(Double(height), (rect.y + rect.height).rounded(.up))
    guard minX < maxX, minY < maxY else { return nil }
    let (left, right) = (Int(minX), Int(maxX))
    var bytes: [UInt8] = []
    bytes.reserveCapacity((right - left) * Int(maxY - minY) * 4)
    for row in Int(minY)..<Int(maxY) {
      let rowStart = row * width
      bytes += rgbaBytes[(rowStart + left) * 4..<(rowStart + right) * 4]
    }
    do {
      return try ImageBuffer(width: right - left, height: Int(maxY - minY), rgbaBytes: bytes)
    } catch {
      fatalError("PortableSwiftUI: cropping(to:) made an image that is not one: \(error)")
    }
  }
}

/// One drawing command of a frame. A frame is the list of all its commands, in points, the later ones over the earlier.
public enum DrawOp: Hashable, Sendable {
  /// Keeps the clip and the translation, for the `restore` that belongs to it.
  case save
  case restore
  case translate(x: Double, y: Double)
  case clip(Rect)
  /// Fills all that the clip lets through.
  case fill(Color)
  case fillRect(Rect, Color)
  case fillRoundedRect(Rect, cornerRadius: Double, Color)
  case strokeRoundedRect(Rect, cornerRadius: Double, lineWidth: Double, Color)
  /// The shadow that an opaque rounded rectangle at this height above the page throws.
  case shadow(Rect, cornerRadius: Double, elevation: Double, Color)
  /// Text wrapped at `width`, its top left corner at the point.
  case text(String, TextStyle, at: Point, width: Double)
  case scale(x: Double, y: Double)
  /// Clockwise rotation in degrees around the current origin.
  case rotate(degrees: Double)
  /// Starts an offscreen layer composited at `opacity` on the matching `restore`.
  case saveLayer(bounds: Rect, opacity: Double)
  /// Blurs what was already drawn behind the rounded region and overlays `tint`.
  case backdropBlur(Rect, cornerRadius: Double, sigma: Double, tint: Color)
  /// Clips to a rounded rectangle; `continuous` selects a macOS-style squircle curve.
  case clipRoundedRect(Rect, cornerRadius: Double, continuous: Bool)
  case fillSquircle(Rect, cornerRadius: Double, Color)
  case strokeSquircle(Rect, cornerRadius: Double, lineWidth: Double, Color)
  case fillLinearGradient(
    Rect, cornerRadius: Double, continuous: Bool, start: Point, end: Point, stops: [GradientStop])
  /// Soft Gaussian-blurred shadow cast by a rounded rectangle or squircle. `blurSigma` is the Gaussian's standard
  /// deviation in points, which `SceneEncoder` hands to Impeller's mask filter as it is.
  case blurShadow(
    Rect, cornerRadius: Double, continuous: Bool, offset: Point, blurSigma: Double, spread: Double,
    Color)
  /// A hairline border of `width` points lying strictly inside `rect`, drawn along the rounded rectangle or squircle
  /// of `cornerRadius`, filled with the vertical gradient `stops` from the top of `rect` to its bottom.
  case innerBorder(
    Rect, cornerRadius: Double, continuous: Bool, width: Double, stops: [GradientStop])
  case image(ImageBuffer, in: Rect)
}

extension DrawOp: CustomStringConvertible {
  /// One line of a snapshot: equal commands have equal lines, and different ones different lines.
  public var description: String {
    switch self {
    case .save: "save"
    case .restore: "restore"
    case .translate(let x, let y): "translate x=\(short(x)) y=\(short(y))"
    case .clip(let rect): "clip \(words(rect))"
    case .fill(let color): "fill \(words(color))"
    case .fillRect(let rect, let color): "fillRect \(words(rect)) \(words(color))"
    case .fillRoundedRect(let rect, let radius, let color):
      "fillRoundedRect \(words(rect)) radius=\(short(radius)) \(words(color))"
    case .strokeRoundedRect(let rect, let radius, let lineWidth, let color):
      "strokeRoundedRect \(words(rect)) radius=\(short(radius)) line=\(short(lineWidth)) \(words(color))"
    case .shadow(let rect, let radius, let elevation, let color):
      "shadow \(words(rect)) radius=\(short(radius)) elevation=\(short(elevation)) \(words(color))"
    case .text(let string, let style, let point, let width):
      "text \(string.debugDescription) at=(\(short(point.x)), \(short(point.y))) "
        + "width=\(short(width)) font=\(style.families) size=\(short(style.size)) "
        + "weight=\(style.weight)"
        + "\(style.letterSpacing == 0 ? "" : " tracking=\(short(style.letterSpacing))")"
        + "\(style.lineLimit.map { " lineLimit=\($0)" } ?? "")"
        + "\(style.reservesLineLimitSpace ? " reservesSpace" : "")"
        + "\(style.lineSpacing == 0 ? "" : " lineSpacing=\(short(style.lineSpacing))")"
        + "\(style.truncationMode == .tail ? "" : " truncation=\(style.truncationMode)")"
        + "\(style.alignment == .leading ? "" : " alignment=\(style.alignment)")"
        + "\(style.design == .default ? "" : " design=\(style.design)")"
        + "\(style.monospacedDigit ? " monospacedDigit" : "") "
        + "\(words(style.color))"
    case .scale(let x, let y): "scale x=\(short(x)) y=\(short(y))"
    case .rotate(let degrees): "rotate degrees=\(short(degrees))"
    case .saveLayer(let bounds, let opacity):
      "saveLayer \(words(bounds)) opacity=\(short(opacity))"
    case .backdropBlur(let rect, let radius, let sigma, let tint):
      "backdropBlur \(words(rect)) radius=\(short(radius)) sigma=\(short(sigma)) tint=\(words(tint))"
    case .clipRoundedRect(let rect, let radius, let continuous):
      "clipRoundedRect \(words(rect)) radius=\(short(radius)) continuous=\(continuous)"
    case .fillSquircle(let rect, let radius, let color):
      "fillSquircle \(words(rect)) radius=\(short(radius)) \(words(color))"
    case .strokeSquircle(let rect, let radius, let lineWidth, let color):
      "strokeSquircle \(words(rect)) radius=\(short(radius)) line=\(short(lineWidth)) \(words(color))"
    case .fillLinearGradient(let rect, let radius, let continuous, let start, let end, let stops):
      "fillLinearGradient \(words(rect)) radius=\(short(radius)) continuous=\(continuous) "
        + "from=(\(short(start.x)), \(short(start.y))) to=(\(short(end.x)), \(short(end.y))) "
        + "stops=[\(stops.map { "\(short($0.location)):\(words($0.color))" }.joined(separator: ", "))]"
    case .blurShadow(
      let rect, let radius, let continuous, let offset, let blurSigma, let spread, let color):
      "blurShadow \(words(rect)) radius=\(short(radius)) continuous=\(continuous) "
        + "offset=(\(short(offset.x)), \(short(offset.y))) sigma=\(short(blurSigma)) "
        + "spread=\(short(spread)) \(words(color))"
    case .innerBorder(let rect, let radius, let continuous, let width, let stops):
      "innerBorder \(words(rect)) radius=\(short(radius)) continuous=\(continuous) width=\(short(width)) "
        + "stops=[\(stops.map { "\(short($0.location)):\(words($0.color))" }.joined(separator: ", "))]"
    case .image(let buffer, let rect):
      "image \(buffer.width)x\(buffer.height) hash=\(fnv1a64(buffer.rgbaBytes)) in=\(words(rect))"
    }
  }
}

extension Sequence<DrawOp> {
  /// The frame as text, a line for each command, for a snapshot that a test compares.
  public var snapshot: String { map { "\($0.description)\n" }.joined() }
}

private func words(_ rect: Rect) -> String {
  "(\(short(rect.x)), \(short(rect.y)), \(short(rect.width)), \(short(rect.height)))"
}

private func words(_ color: Color) -> String {
  "rgba(\(short(color.red)), \(short(color.green)), \(short(color.blue)), \(short(color.alpha)))"
}

/// The shortest digits that tell this value from every other, with no ".0" after a whole one.
private func short(_ value: Double) -> String {
  let digits = value.description
  return digits.hasSuffix(".0") ? String(digits.dropLast(2)) : digits
}

/// Deterministic 64-bit FNV-1a digest so image snapshots distinguish pixel contents across runs.
private func fnv1a64(_ bytes: [UInt8]) -> String {
  var hash: UInt64 = 0xcbf2_9ce4_8422_2325
  for byte in bytes {
    hash ^= UInt64(byte)
    hash &*= 0x0000_0100_0000_01b3
  }
  let hex = String(hash, radix: 16)
  return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
}
