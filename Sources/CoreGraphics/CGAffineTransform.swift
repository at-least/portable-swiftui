public import Foundation

/// The matrix `[a b 0; c d 0; tx ty 1]`, by which a point as a row vector is multiplied from the left:
/// `x' = a * x + c * y + tx` and `y' = b * x + d * y + ty`.
public struct CGAffineTransform: Hashable, Sendable {
  public var a: CGFloat
  public var b: CGFloat
  public var c: CGFloat
  public var d: CGFloat
  public var tx: CGFloat
  public var ty: CGFloat

  public static let identity = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

  /// All six numbers zero, which is not `identity`.
  public init() {
    self.init(a: 0, b: 0, c: 0, d: 0, tx: 0, ty: 0)
  }

  public init(a: CGFloat, b: CGFloat, c: CGFloat, d: CGFloat, tx: CGFloat, ty: CGFloat) {
    self.a = a
    self.b = b
    self.c = c
    self.d = d
    self.tx = tx
    self.ty = ty
  }

  public init(translationX tx: CGFloat, y ty: CGFloat) {
    self.init(a: 1, b: 0, c: 0, d: 1, tx: tx, ty: ty)
  }

  public init(scaleX sx: CGFloat, y sy: CGFloat) {
    self.init(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: 0)
  }

  /// Turns by `angle` radians, from the x axis towards the y axis.
  public init(rotationAngle angle: CGFloat) {
    let (sine, cosine) = (sin(angle), cos(angle))
    self.init(a: cosine, b: sine, c: -sine, d: cosine, tx: 0, ty: 0)
  }

  public var isIdentity: Bool { self == .identity }

  /// This transform with a translation applied before it.
  public func translatedBy(x tx: CGFloat, y ty: CGFloat) -> CGAffineTransform {
    CGAffineTransform(translationX: tx, y: ty).concatenating(self)
  }

  /// This transform with a scaling applied before it.
  public func scaledBy(x sx: CGFloat, y sy: CGFloat) -> CGAffineTransform {
    CGAffineTransform(scaleX: sx, y: sy).concatenating(self)
  }

  /// This transform with a rotation by `angle` radians applied before it.
  public func rotated(by angle: CGFloat) -> CGAffineTransform {
    CGAffineTransform(rotationAngle: angle).concatenating(self)
  }

  /// This transform and then `other`: the matrix product `self * other`.
  public func concatenating(_ other: CGAffineTransform) -> CGAffineTransform {
    CGAffineTransform(
      a: a * other.a + b * other.c,
      b: a * other.b + b * other.d,
      c: c * other.a + d * other.c,
      d: c * other.b + d * other.d,
      tx: tx * other.a + ty * other.c + other.tx,
      ty: tx * other.b + ty * other.d + other.ty)
  }

  /// The transform that undoes this one, or this one unchanged where its determinant is zero and none does.
  public func inverted() -> CGAffineTransform {
    let determinant = a * d - b * c
    guard determinant != 0 else { return self }
    return CGAffineTransform(
      a: d / determinant,
      b: -b / determinant,
      c: -c / determinant,
      d: a / determinant,
      tx: (c * ty - d * tx) / determinant,
      ty: (b * tx - a * ty) / determinant)
  }
}

/// Coded as the array `[a, b, c, d, tx, ty]`, as Apple's systems code it.
extension CGAffineTransform: Codable {
  public init(from decoder: any Decoder) throws {
    var values = try decoder.unkeyedContainer()
    self.init(
      a: try values.decode(CGFloat.self),
      b: try values.decode(CGFloat.self),
      c: try values.decode(CGFloat.self),
      d: try values.decode(CGFloat.self),
      tx: try values.decode(CGFloat.self),
      ty: try values.decode(CGFloat.self))
  }

  public func encode(to encoder: any Encoder) throws {
    var values = encoder.unkeyedContainer()
    for value in [a, b, c, d, tx, ty] { try values.encode(value) }
  }
}

extension CGPoint {
  /// The point `t` moves this one to: `(a * x + c * y + tx, b * x + d * y + ty)`.
  public func applying(_ t: CGAffineTransform) -> CGPoint {
    CGPoint(x: t.a * x + t.c * y + t.tx, y: t.b * x + t.d * y + t.ty)
  }
}

extension CGSize {
  /// The size `t` scales this one to: `(a * width + c * height, b * width + d * height)`. A translation leaves it as
  /// it is.
  public func applying(_ t: CGAffineTransform) -> CGSize {
    CGSize(width: t.a * width + t.c * height, height: t.b * width + t.d * height)
  }
}

extension CGRect {
  /// The smallest rectangle, sides along the axes, that holds the four corners of this one once `t` moved each of
  /// them, whatever the signs of `size`: a negative scale gives the rectangle of the positive one, and a rotation the
  /// one that holds the turned rectangle. A null rectangle and the infinite one stay as they are.
  public func applying(_ t: CGAffineTransform) -> CGRect {
    if isNull || isInfinite { return self }
    let (x0, y0) = (origin.x, origin.y)
    let (x1, y1) = (x0 + size.width, y0 + size.height)
    let topLeft = CGPoint(x: x0, y: y0).applying(t)
    let bottomLeft = CGPoint(x: x0, y: y1).applying(t)
    let topRight = CGPoint(x: x1, y: y0).applying(t)
    let bottomRight = CGPoint(x: x1, y: y1).applying(t)
    let minX = min(topLeft.x, bottomLeft.x, topRight.x, bottomRight.x)
    let maxX = max(topLeft.x, bottomLeft.x, topRight.x, bottomRight.x)
    let minY = min(topLeft.y, bottomLeft.y, topRight.y, bottomRight.y)
    let maxY = max(topLeft.y, bottomLeft.y, topRight.y, bottomRight.y)
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }
}
