import CoreGraphics
import Foundation
import SwiftUI
import Testing

/// Where `transform` puts the point.
private func apply(_ transform: CGAffineTransform, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
  CGPoint(
    x: transform.a * x + transform.c * y + transform.tx,
    y: transform.b * x + transform.d * y + transform.ty)
}

private func isClose(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool {
  abs(lhs.x - rhs.x) < 1e-12 && abs(lhs.y - rhs.y) < 1e-12
}

struct CoreGraphicsTests {
  @Test func theGeometryNamesAreFoundationsOwnTypesUnderAllThreeImports() {
    let length: CGFloat = 3
    let point: CGPoint = Foundation.CGPoint(x: length, y: 4)
    let size: CGSize = Foundation.CGSize(width: 5, height: 6)
    let rect: CGRect = Foundation.CGRect(origin: point, size: size)
    #expect(rect.maxX == 8)
    #expect(CoreGraphics.CGFloat.self == Foundation.CGFloat.self)
    #expect(CoreGraphics.CGRect.self == Foundation.CGRect.self)
  }

  @Test func aVectorStartsAtZeroAndIsCodedAsAnArray() throws {
    #expect(CGVector() == .zero)
    #expect(CGVector.zero == CGVector(dx: 0, dy: 0))
    let data = try JSONEncoder().encode(CGVector(dx: 1.5, dy: -2))
    #expect(String(decoding: data, as: UTF8.self) == "[1.5,-2]")
    #expect(try JSONDecoder().decode(CGVector.self, from: data) == CGVector(dx: 1.5, dy: -2))
  }

  @Test func theIdentityLeavesAPointAndTheEmptyTransformIsNotIt() {
    #expect(CGAffineTransform.identity.isIdentity)
    #expect(!CGAffineTransform().isIdentity)
    #expect(CGAffineTransform(a: 1, b: 2, c: 3, d: 4, tx: 5, ty: 6).concatenating(.identity).b == 2)
    #expect(apply(.identity, 7, 8) == CGPoint(x: 7, y: 8))
  }

  @Test func eachKindOfTransformMovesAPoint() {
    #expect(apply(CGAffineTransform(translationX: 10, y: 20), 1, 2) == CGPoint(x: 11, y: 22))
    #expect(apply(CGAffineTransform(scaleX: 2, y: 3), 1, 2) == CGPoint(x: 2, y: 6))
    let quarter = CGAffineTransform(rotationAngle: .pi / 2)
    #expect(isClose(apply(quarter, 1, 0), CGPoint(x: 0, y: 1)))
  }

  @Test func whatIsAddedToATransformAppliesBeforeItAndWhatItIsConcatenatedWithAfter() {
    let double = CGAffineTransform(scaleX: 2, y: 2)
    #expect(apply(double.translatedBy(x: 10, y: 0), 1, 1) == CGPoint(x: 22, y: 2))
    let move = CGAffineTransform(translationX: 10, y: 0)
    #expect(apply(double.concatenating(move), 1, 1) == CGPoint(x: 12, y: 2))
    #expect(apply(move.scaledBy(x: 2, y: 3), 1, 1) == CGPoint(x: 12, y: 3))
    #expect(isClose(apply(move.rotated(by: .pi / 2), 1, 0), CGPoint(x: 10, y: 1)))
  }

  @Test func theInverseUndoesATransformAndOneWithNoneStaysAsItIs() {
    let transform = CGAffineTransform(translationX: 3, y: -4).rotated(by: 0.7).scaledBy(x: 2, y: 5)
    let there = apply(transform, 6, 7)
    #expect(isClose(apply(transform.inverted(), there.x, there.y), CGPoint(x: 6, y: 7)))
    let flat = CGAffineTransform(scaleX: 0, y: 1)
    #expect(flat.inverted() == flat)
  }

  @Test func theIdentityLeavesAPointASizeAndARectAsTheyAre() {
    let point = CGPoint(x: 3, y: -4)
    let size = CGSize(width: 5, height: 6)
    let rect = CGRect(x: 7, y: 8, width: 9, height: 10)
    #expect(point.applying(.identity) == point)
    #expect(size.applying(.identity) == size)
    #expect(rect.applying(.identity) == rect)
  }

  @Test func aTranslationMovesAPointAndARectAndLeavesASize() {
    let move = CGAffineTransform(translationX: 10, y: 20)
    #expect(CGPoint(x: 1, y: 2).applying(move) == CGPoint(x: 11, y: 22))
    #expect(CGSize(width: 3, height: 4).applying(move) == CGSize(width: 3, height: 4))
    #expect(
      CGRect(x: 1, y: 2, width: 3, height: 4).applying(move)
        == CGRect(x: 11, y: 22, width: 3, height: 4))
  }

  @Test func aScaleScalesAPointASizeAndARect() {
    let scale = CGAffineTransform(scaleX: 2, y: 3)
    #expect(CGPoint(x: 1, y: 2).applying(scale) == CGPoint(x: 2, y: 6))
    #expect(CGSize(width: 3, height: 4).applying(scale) == CGSize(width: 6, height: 12))
    #expect(
      CGRect(x: 1, y: 2, width: 3, height: 4).applying(scale)
        == CGRect(x: 2, y: 6, width: 6, height: 12))
    // A rectangle of a negative size has the same corners as the one of the positive size, and gives the same rectangle.
    #expect(
      CGRect(x: 4, y: 6, width: -3, height: -4).applying(scale)
        == CGRect(x: 2, y: 6, width: 6, height: 12))
  }

  @Test func aNegativeScaleMirrorsAPointAndAGivesARectThatOfThePositiveOne() {
    let mirror = CGAffineTransform(scaleX: -2, y: -3)
    #expect(CGPoint(x: 1, y: 2).applying(mirror) == CGPoint(x: -2, y: -6))
    #expect(CGSize(width: 3, height: 4).applying(mirror) == CGSize(width: -6, height: -12))
    // The corners (1...4, 2...6) go to (-8...-2, -18...-6): as wide and as tall as by the positive scale, mirrored about
    // the origin.
    #expect(
      CGRect(x: 1, y: 2, width: 3, height: 4).applying(mirror)
        == CGRect(x: -8, y: -18, width: 6, height: 12))
  }

  @Test func aRotationGivesTheRectThatHoldsTheTurnedOne() {
    let quarter = CGAffineTransform(rotationAngle: .pi / 2)
    #expect(isClose(CGPoint(x: 1, y: 0).applying(quarter), CGPoint(x: 0, y: 1)))
    // The corners (2...12, 3...7) turn to (-7...-3, 2...12): the rectangle is as wide as it was tall.
    let turned = CGRect(x: 2, y: 3, width: 10, height: 4).applying(quarter)
    #expect(isClose(CGPoint(x: turned.minX, y: turned.minY), CGPoint(x: -7, y: 2)))
    #expect(isClose(CGPoint(x: turned.width, y: turned.height), CGPoint(x: 4, y: 10)))
    // A size is turned by the same matrix, with no translation to leave out.
    let (sine, cosine) = (sin(CGFloat.pi / 2), cos(CGFloat.pi / 2))
    let turnedSize = CGSize(width: 10, height: 4).applying(quarter)
    #expect(abs(turnedSize.width - (cosine * 10 - sine * 4)) < 1e-12)
    #expect(abs(turnedSize.height - (sine * 10 + cosine * 4)) < 1e-12)
  }

  @Test func aTransformOfAllSixNumbersMovesAPointASizeAndTheCornersByTheWholeFormula() {
    let transform = CGAffineTransform(a: 2, b: 1, c: -1, d: 3, tx: 10, ty: 20)
    // (x, y) goes to (2x - y + 10, x + 3y + 20), and a size to (2w - h, w + 3h).
    #expect(CGPoint(x: 6, y: 7).applying(transform) == CGPoint(x: 15, y: 47))
    #expect(CGSize(width: 2, height: 3).applying(transform) == CGSize(width: 1, height: 11))
    // The corners (1, 2), (1, 6), (4, 2) and (4, 6) go to (10, 27), (6, 39), (16, 30) and (12, 42), which the
    // rectangle (6, 27, 10, 15) holds, each of its sides touching one of them.
    let moved = CGRect(x: 1, y: 2, width: 3, height: 4).applying(transform)
    #expect(moved == CGRect(x: 6, y: 27, width: 10, height: 15))
    #expect(apply(transform, 1, 6).x == moved.minX)
    #expect(apply(transform, 4, 2).x == moved.maxX)
    #expect(apply(transform, 1, 2).y == moved.minY)
    #expect(apply(transform, 4, 6).y == moved.maxY)
    #expect(isClose(apply(transform.inverted(), 10, 27), CGPoint(x: 1, y: 2)))
    #expect(isClose(apply(transform.inverted(), 12, 42), CGPoint(x: 4, y: 6)))
  }

  @Test func aCombinedTransformAgreesWithTheFormulaOnAPointASizeAndTheSidesOfARect() {
    let transform = CGAffineTransform(translationX: 10, y: 20).rotated(by: 0.7).scaledBy(x: 2, y: 5)
    #expect(isClose(CGPoint(x: 6, y: 7).applying(transform), apply(transform, 6, 7)))
    let size = CGSize(width: 2, height: 3).applying(transform)
    #expect(abs(size.width - (transform.a * 2 + transform.c * 3)) < 1e-12)
    #expect(abs(size.height - (transform.b * 2 + transform.d * 3)) < 1e-12)
    // Of the corners of (0, 0, 6, 7), (0, 7) has the least x, (6, 0) the greatest, (0, 0) the least y and (6, 7) the
    // greatest: they are the four sides of the rectangle that comes back.
    let moved = CGRect(x: 0, y: 0, width: 6, height: 7).applying(transform)
    #expect(
      isClose(
        CGPoint(x: moved.minX, y: moved.minY),
        CGPoint(x: apply(transform, 0, 7).x, y: apply(transform, 0, 0).y)))
    #expect(
      isClose(
        CGPoint(x: moved.maxX, y: moved.maxY),
        CGPoint(x: apply(transform, 6, 0).x, y: apply(transform, 6, 7).y)))
    #expect(
      isClose(
        CGPoint(x: moved.width, y: moved.height),
        CGPoint(
          x: apply(transform, 6, 0).x - apply(transform, 0, 7).x,
          y: apply(transform, 6, 7).y - apply(transform, 0, 0).y)))
  }

  @Test func aNullRectangleAndTheInfiniteOneStayAsTheyAre() {
    let transform = CGAffineTransform(translationX: 1, y: 2).scaledBy(x: 3, y: 4)
    #expect(CGRect.null.applying(transform) == .null)
    #expect(CGRect.null.applying(transform).isNull)
    #expect(CGRect.infinite.applying(transform) == .infinite)
    #expect(CGRect.infinite.applying(transform).isInfinite)
    #expect(CGRect.null.applying(.identity) == .null)
    #expect(CGRect.infinite.applying(.identity) == .infinite)
  }

  @Test func aTransformIsCodedAsAnArrayInTheOrderOfItsInitializer() throws {
    let transform = CGAffineTransform(a: 1, b: 2, c: 3, d: 4, tx: 5, ty: 6)
    let data = try JSONEncoder().encode(transform)
    #expect(String(decoding: data, as: UTF8.self) == "[1,2,3,4,5,6]")
    #expect(try JSONDecoder().decode(CGAffineTransform.self, from: data) == transform)
  }
}
