public import PortableSwiftUI

/// A translucent material: what is drawn behind it, blurred, under a tint that follows Light and Dark.
///
/// As a background (`background(_:ignoresSafeAreaEdges:)`, `background(_:in:)`) it blurs and tints. Where a
/// `ShapeStyle` asks for one color, as `foregroundStyle(_:)` does, it is its tint alone, with no blur.
///
/// The five thicknesses and `bar` take the tint's color and the blur of a `SequoiaMaterialSurface` role. The opacity of
/// each thickness is a design value, not one measured in the macOS 15 Tart VM.
public struct Material: Hashable, Sendable {
  private enum Kind: Hashable, Sendable {
    case ultraThin, thin, regular, thick, ultraThick, bar
  }

  private let kind: Kind

  public static let ultraThin = Material(kind: .ultraThin)
  public static let thin = Material(kind: .thin)
  public static let regular = Material(kind: .regular)
  public static let thick = Material(kind: .thick)
  public static let ultraThick = Material(kind: .ultraThick)

  public static let ultraThinMaterial = ultraThin
  public static let thinMaterial = thin
  public static let regularMaterial = regular
  public static let thickMaterial = thick
  public static let ultraThickMaterial = ultraThick
  /// The material of a toolbar or another bar: the HUD surface as it is.
  public static let bar = Material(kind: .bar)

  /// The role whose tint color and blur the material takes, and the tint's opacity where it is not the role's own.
  private var token: (role: SequoiaMaterialRole, opacity: Double?) {
    switch kind {
    case .ultraThin: (.sidebar, 0.36)
    case .thin: (.sidebar, 0.54)
    case .regular: (.sidebar, 0.72)
    case .thick: (.sheet, 0.84)
    case .ultraThick: (.sheet, 0.94)
    case .bar: (.hud, nil)
    }
  }

  /// The blur's standard deviation in points and the tint over it, in `theme`.
  func blur(in theme: SequoiaTheme) -> (sigma: Double, tint: Color) {
    let token = token
    let style = SequoiaMaterialSurface().style(for: token.role, theme: theme)
    var tint = style.tint
    if let opacity = token.opacity { tint.alpha = opacity }
    return (style.sigma, tint)
  }
}

extension Material: ShapeStyle {
  public func resolveColor(in environment: EnvironmentValues) -> Color {
    blur(in: resolvedSequoiaTheme(in: environment)).tint
  }
}

extension ShapeStyle where Self == Material {
  public static var ultraThin: Material { .ultraThin }
  public static var thin: Material { .thin }
  public static var regular: Material { .regular }
  public static var thick: Material { .thick }
  public static var ultraThick: Material { .ultraThick }

  public static var ultraThinMaterial: Material { .ultraThin }
  public static var thinMaterial: Material { .thin }
  public static var regularMaterial: Material { .regular }
  public static var thickMaterial: Material { .thick }
  public static var ultraThickMaterial: Material { .ultraThick }
  public static var bar: Material { .bar }
}

extension View {
  /// Blurs and tints what is behind this view's frame with `material`. `ignoresSafeAreaEdges` is accepted as SwiftUI
  /// spells it and changes nothing: a window here has no safe area.
  public func background(
    _ material: Material, ignoresSafeAreaEdges: Edge.Set = .all
  ) -> some View {
    background(material, in: Rectangle())
  }

  /// Blurs and tints what is behind `shape`, which is proposed this view's size, with `material`.
  public func background<Sh: Shape>(_ material: Material, in shape: Sh) -> some View {
    background {
      // Paint alone, as a `Color` is: a press goes to what the material is the background of.
      MaterialFill(material: material, shape: shape).allowsHitTesting(false).accessibilityHidden()
    }
  }
}

/// `material` over its frame, clipped to `shape`.
@MainActor
private struct MaterialFill<Sh: Shape>: CustomPrimitiveView {
  let material: Material
  let shape: Sh

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    shape.sizeThatFits(proposal)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    let blur = material.blur(in: resolvedSequoiaTheme(in: environment))
    // The shape clips, so the blur's own corners are square: `backdropBlur` rounds with a squircle alone, which is not
    // the outline of every shape.
    return [
      .save,
      shape.clipDrawOp(in: frame),
      .backdropBlur(frame, cornerRadius: 0, sigma: blur.sigma, tint: blur.tint),
      .restore,
    ]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "", value: nil, bounds: frame, actions: [])
  }
}
