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

  @Test func aTransformIsCodedAsAnArrayInTheOrderOfItsInitializer() throws {
    let transform = CGAffineTransform(a: 1, b: 2, c: 3, d: 4, tx: 5, ty: 6)
    let data = try JSONEncoder().encode(transform)
    #expect(String(decoding: data, as: UTF8.self) == "[1,2,3,4,5,6]")
    #expect(try JSONDecoder().decode(CGAffineTransform.self, from: data) == transform)
  }
}
