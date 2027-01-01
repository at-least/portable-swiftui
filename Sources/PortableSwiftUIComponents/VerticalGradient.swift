internal import PortableSwiftUI

/// The colors at the top and the bottom of a fill that shades from one to the other down a shape.
internal struct VerticalGradient: Hashable, Sendable {
  var top: Color
  var bottom: Color

  /// A fill of one color.
  init(_ color: Color) {
    self.top = color
    self.bottom = color
  }

  init(top: Color, bottom: Color) {
    self.top = top
    self.bottom = bottom
  }

  var stops: [GradientStop] {
    [GradientStop(color: top, location: 0), GradientStop(color: bottom, location: 1)]
  }

  /// Each color the blend of this one's and `other`'s beside it at `t`.
  func blended(with other: VerticalGradient, t: Double) -> VerticalGradient {
    VerticalGradient(
      top: blendColors(top, other.top, t: t),
      bottom: blendColors(bottom, other.bottom, t: t))
  }

  /// Each color with its opacity times `factor`.
  func scaledAlpha(by factor: Double) -> VerticalGradient {
    VerticalGradient(
      top: scaleAlpha(top, by: factor), bottom: scaleAlpha(bottom, by: factor))
  }

  /// Each color as the theme makes its pressed accent of its accent: 16 % of the way to black in
  /// Light and to white in Dark (`AccentColor.pressedColor(for:)`).
  func pressed(in scheme: ColorScheme) -> VerticalGradient {
    let toward = scheme == .light ? Color.black : Color.white
    return VerticalGradient(
      top: blendColors(top, toward, t: 0.16),
      bottom: blendColors(bottom, toward, t: 0.16))
  }
}
