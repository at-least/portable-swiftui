import Impeller
import OneUI

extension Impeller.Rect {
  init(_ rect: OneUI.Rect) {
    self.init(
      x: Float(rect.x), y: Float(rect.y), width: Float(rect.width), height: Float(rect.height))
  }
}

extension Impeller.Point {
  init(_ point: OneUI.Point) { self.init(x: Float(point.x), y: Float(point.y)) }
}

extension Impeller.Color {
  init(_ color: OneUI.Color) {
    self.init(
      red: Float(color.red), green: Float(color.green), blue: Float(color.blue),
      alpha: Float(color.alpha))
  }
}

extension Impeller.FontWeight {
  init(_ weight: OneUI.FontWeight) {
    self =
      switch weight {
      case .regular: .regular
      case .medium: .medium
      case .semibold: .semibold
      case .bold: .bold
      }
  }
}
