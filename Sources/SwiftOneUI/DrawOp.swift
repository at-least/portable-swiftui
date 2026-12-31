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

  public init(families: [String], size: Double, weight: FontWeight = .regular, color: Color) {
    self.families = families
    self.size = size
    self.weight = weight
    self.color = color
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
      "text \(string.debugDescription) at=(\(short(point.x)), \(short(point.y))) width=\(short(width)) "
        + "font=\(style.families) size=\(short(style.size)) weight=\(style.weight) \(words(style.color))"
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
