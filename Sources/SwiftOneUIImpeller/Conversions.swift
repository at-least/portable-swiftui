import Impeller
import SwiftOneUI

extension Impeller.Rect {
  init(_ rect: SwiftOneUI.Rect) {
    self.init(
      x: Float(rect.x), y: Float(rect.y), width: Float(rect.width), height: Float(rect.height))
  }
}

extension Impeller.Point {
  init(_ point: SwiftOneUI.Point) { self.init(x: Float(point.x), y: Float(point.y)) }
}

extension Impeller.Color {
  init(_ color: SwiftOneUI.Color) {
    self.init(
      red: Float(color.red), green: Float(color.green), blue: Float(color.blue),
      alpha: Float(color.alpha))
  }
}

extension Impeller.FontWeight {
  init(_ weight: SwiftOneUI.FontWeight) {
    self =
      switch weight {
      case .regular: .regular
      case .medium: .medium
      case .semibold: .semibold
      case .bold: .bold
      }
  }
}

extension Impeller.GradientStop {
  init(_ stop: SwiftOneUI.GradientStop) {
    self.init(color: Impeller.Color(stop.color), location: Float(stop.location))
  }
}
