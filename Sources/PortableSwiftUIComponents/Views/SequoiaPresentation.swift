public import PortableSwiftUI

/// One blur shadow a presented surface throws on macOS 15 Sequoia: how far below the surface it lies, how widely it
/// is blurred, and how much of `SequoiaColors.shadowColor` it shows.
public struct SequoiaPresentationShadowLayer: Hashable, Sendable {
  public var offsetY: Double
  /// The Gaussian's standard deviation in points, which `DrawOp.blurShadow` is drawn with.
  public var blurSigma: Double
  /// The fraction of the theme's `shadowColor` opacity this layer is drawn with, from 0 to 1.
  public var opacity: Double

  public init(offsetY: Double, blurSigma: Double, opacity: Double) {
    self.offsetY = offsetY
    self.blurSigma = blurSigma
    self.opacity = opacity
  }
}

/// The corner radius of the Sequoia presentation surfaces, 12 pt: the value the design gives them, not one
/// measured in the macOS 15 Tart VM.
public let sequoiaPresentationCornerRadius: Double = 12

/// The shadow layers the Sequoia presentation surfaces throw, from the one lying closest to the surface to the widest.
public enum SequoiaPresentationShadow: Sendable {
  /// What a `.sheet` presents: a close shadow under the surface's edge and a wide one under the whole card.
  public static let sheet: [SequoiaPresentationShadowLayer] = [
    SequoiaPresentationShadowLayer(offsetY: 2, blurSigma: 6, opacity: 0.6),
    SequoiaPresentationShadowLayer(offsetY: 14, blurSigma: 30, opacity: 1),
  ]
  /// What a `.popover` presents: lighter, as it floats over the surface rather than sitting on it.
  public static let popover: [SequoiaPresentationShadowLayer] = [
    SequoiaPresentationShadowLayer(offsetY: 1, blurSigma: 4, opacity: 0.5),
    SequoiaPresentationShadowLayer(offsetY: 6, blurSigma: 16, opacity: 0.8),
  ]
}

/// The chrome of a sheet's content on macOS 15 Sequoia: `SequoiaPresentationChrome` over the shadow layers of
/// `SequoiaPresentationShadow.sheet`, in the Light or Dark theme of the environment.
///
/// A `.sheet` presenting it draws its scrim and no card of its own, as it is a `PresentationChromeView`.
@MainActor
public struct SequoiaSheetSurface<Content: View>: View {
  public var content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    SequoiaPresentationChrome(shadowLayers: SequoiaPresentationShadow.sheet) { content }
  }
}

/// The chrome of a popover's content on macOS 15 Sequoia: `SequoiaPresentationChrome` over the shadow layers of
/// `SequoiaPresentationShadow.popover`, in the Light or Dark theme of the environment.
///
/// A `.popover` presenting it draws no card of its own, as it is a `PresentationChromeView`.
@MainActor
public struct SequoiaPopoverSurface<Content: View>: View {
  public var content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    SequoiaPresentationChrome(shadowLayers: SequoiaPresentationShadow.popover) { content }
  }
}

extension SequoiaSheetSurface: PresentationChromeView {}
extension SequoiaPopoverSurface: PresentationChromeView {}

/// What everything a presentation shows a card of is made of, on macOS 15 Sequoia: the sheet surfaces, the popover
/// surface and the card of an alert or of a confirmation dialog (`DialogCard`). `MaterialPanel(.popover)` with the
/// presentation's corner radius and no shadow of its own, the shadow layers behind it, and the content in
/// `SequoiaColors.labelPrimary`; content of several views stacks them from the leading edge, a stack's spacing apart.
@MainActor
struct SequoiaPresentationChrome<Content: View>: View {
  var shadowLayers: [SequoiaPresentationShadowLayer]
  @ViewBuilder var content: () -> Content
  @Environment(\.sequoiaTheme) private var theme

  var body: some View {
    MaterialPanel(.popover, cornerRadius: sequoiaPresentationCornerRadius, hasShadow: false) {
      VStack(alignment: .leading, spacing: defaultStackSpacing) {
        content()
      }
      .foregroundStyle(theme.colors.labelPrimary)
    }
    .background {
      SequoiaPresentationShadows(
        layers: shadowLayers,
        cornerRadius: sequoiaPresentationCornerRadius,
        color: theme.colors.shadowColor)
    }
  }
}

/// The blur shadows a presentation surface throws, drawn behind it over its own frame.
@MainActor
private struct SequoiaPresentationShadows: CustomPrimitiveView {
  var layers: [SequoiaPresentationShadowLayer]
  var cornerRadius: Double
  var color: Color

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    layers.map { layer in
      let layerColor = Color(
        red: color.red,
        green: color.green,
        blue: color.blue,
        opacity: color.alpha * layer.opacity)
      return .blurShadow(
        frame,
        cornerRadius: cornerRadius,
        continuous: true,
        offset: Point(x: 0, y: layer.offsetY),
        blurSigma: layer.blurSigma,
        spread: 0,
        layerColor)
    }
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    // A shadow is nothing to a screen reader: a group with no name, over nothing of its own.
    AccessibilityInfo(role: .group, label: "", value: nil, bounds: frame, actions: [])
  }
}
