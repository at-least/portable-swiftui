public import CoreGraphics
public import Foundation
public import PortableSwiftUI

extension Point {
  public init(_ point: CGPoint) {
    self.init(x: Double(point.x), y: Double(point.y))
  }
}

extension Size {
  public init(_ size: CGSize) {
    self.init(width: Double(size.width), height: Double(size.height))
  }
}

extension Rect {
  /// The same origin and size, a negative width or height too: nothing is standardized.
  public init(_ rect: CGRect) {
    self.init(
      x: Double(rect.origin.x), y: Double(rect.origin.y),
      width: Double(rect.size.width), height: Double(rect.size.height))
  }
}

extension CGPoint {
  public init(_ point: Point) {
    self.init(x: point.x, y: point.y)
  }
}

extension CGSize {
  public init(_ size: Size) {
    self.init(width: size.width, height: size.height)
  }
}

extension CGRect {
  public init(_ rect: Rect) {
    self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
  }
}

extension Scene {
  /// Opens the windows of this scene at `size` points, except those a `.defaultSize` inside it gives another.
  public func defaultSize(_ size: CGSize) -> some Scene {
    defaultSize(Size(size))
  }
}
