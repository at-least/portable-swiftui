public import PortableSwiftUI

/// Semantic surface roles for macOS 15 Sequoia in-window materials.
public enum SequoiaMaterialRole: String, CaseIterable, Hashable, Sendable {
  case sidebar
  case popover
  case hud
  case sheet
}

/// Resolved blur, tint, hairline border, shadow, and corner radius tokens for one material surface.
public struct SequoiaMaterialStyle: Hashable, Sendable {
  public var sigma: Double
  public var tint: Color
  /// The hairline inside the surface's edge, from its top to its bottom.
  public var borderStops: [GradientStop]
  public var borderWidth: Double
  public var shadowOffset: Point
  /// The Gaussian's standard deviation in points, which `DrawOp.blurShadow` is drawn with.
  public var shadowBlurSigma: Double
  public var shadowSpread: Double
  public var shadowColor: Color
  public var defaultCornerRadius: Double

  public init(
    sigma: Double,
    tint: Color,
    borderStops: [GradientStop],
    borderWidth: Double,
    shadowOffset: Point,
    shadowBlurSigma: Double,
    shadowSpread: Double,
    shadowColor: Color,
    defaultCornerRadius: Double
  ) {
    self.sigma = sigma
    self.tint = tint
    self.borderStops = borderStops
    self.borderWidth = borderWidth
    self.shadowOffset = shadowOffset
    self.shadowBlurSigma = shadowBlurSigma
    self.shadowSpread = shadowSpread
    self.shadowColor = shadowColor
    self.defaultCornerRadius = defaultCornerRadius
  }
}

/// Pure-Swift renderer for macOS 15 Sequoia in-window panels using `.backdropBlur`, continuous `.innerBorder`
/// hairlines, and optional `.blurShadow`. The sidebar, HUD and sheet are translucent. The popover is the one opaque
/// fill macOS 15.7.7 shows of a card: a translucent one lets the panel's own shadow through, in uneven bands.
public struct SequoiaMaterialSurface: Sendable {
  public init() {}

  /// Returns the calibrated Light or Dark material parameters for `role`.
  public func style(for role: SequoiaMaterialRole, theme: SequoiaTheme = .light)
    -> SequoiaMaterialStyle
  {
    switch (role, theme.colorScheme) {
    case (.sidebar, .light):
      SequoiaMaterialStyle(
        sigma: 20,
        tint: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.72),
        borderStops: VerticalGradient(theme.colors.separator).stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 0),
        shadowBlurSigma: 4,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.08),
        defaultCornerRadius: theme.radii.panel)
    case (.sidebar, .dark):
      SequoiaMaterialStyle(
        sigma: 20,
        tint: Color(red: 0.14, green: 0.14, blue: 0.15, opacity: 0.76),
        borderStops: VerticalGradient(theme.colors.separator).stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 0),
        shadowBlurSigma: 4,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.24),
        defaultCornerRadius: theme.radii.panel)

    case (.popover, .light):
      SequoiaMaterialStyle(
        sigma: 0,
        tint: sequoiaSRGB(0xF4F4F4),
        borderStops: VerticalGradient(top: sequoiaSRGB(0xE9E9E9), bottom: sequoiaSRGB(0xD5D5D5))
          .stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 6),
        shadowBlurSigma: 14,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.18),
        defaultCornerRadius: theme.radii.panel)
    case (.popover, .dark):
      SequoiaMaterialStyle(
        sigma: 0,
        tint: sequoiaSRGB(0x292929),
        borderStops: VerticalGradient(top: sequoiaSRGB(0x383838), bottom: sequoiaSRGB(0x242424))
          .stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 6),
        shadowBlurSigma: 14,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.42),
        defaultCornerRadius: theme.radii.panel)

    case (.hud, .light):
      SequoiaMaterialStyle(
        sigma: 24,
        tint: Color(red: 0.95, green: 0.95, blue: 0.96, opacity: 0.78),
        borderStops: VerticalGradient(Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.12)).stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 8),
        shadowBlurSigma: 18,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.22),
        defaultCornerRadius: theme.radii.window)
    case (.hud, .dark):
      SequoiaMaterialStyle(
        sigma: 24,
        tint: Color(red: 0.10, green: 0.10, blue: 0.11, opacity: 0.74),
        borderStops: VerticalGradient(Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.18)).stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 8),
        shadowBlurSigma: 18,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.48),
        defaultCornerRadius: theme.radii.window)

    case (.sheet, .light):
      SequoiaMaterialStyle(
        sigma: 22,
        tint: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.90),
        borderStops: VerticalGradient(Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.16)).stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 12),
        shadowBlurSigma: 24,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.24),
        defaultCornerRadius: theme.radii.window)
    case (.sheet, .dark):
      SequoiaMaterialStyle(
        sigma: 22,
        tint: Color(red: 0.16, green: 0.16, blue: 0.17, opacity: 0.88),
        borderStops: VerticalGradient(Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.18)).stops,
        borderWidth: sequoiaHairlineWidth,
        shadowOffset: Point(x: 0, y: 12),
        shadowBlurSigma: 24,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.50),
        defaultCornerRadius: theme.radii.window)
    }
  }

  /// Emits draw commands for a panel at `frame`.
  public func drawOps(
    role: SequoiaMaterialRole,
    frame: Rect,
    cornerRadius: Double? = nil,
    showsShadow: Bool = true,
    theme: SequoiaTheme = .light
  ) -> [DrawOp] {
    let spec = style(for: role, theme: theme)
    let radius = cornerRadius ?? spec.defaultCornerRadius
    var ops: [DrawOp] = []

    if showsShadow {
      ops.append(
        .blurShadow(
          frame,
          cornerRadius: radius,
          continuous: true,
          offset: spec.shadowOffset,
          blurSigma: spec.shadowBlurSigma,
          spread: spec.shadowSpread,
          spec.shadowColor))
    }

    ops.append(.backdropBlur(frame, cornerRadius: radius, sigma: spec.sigma, tint: spec.tint))
    ops.append(
      .innerBorder(
        frame, cornerRadius: radius, continuous: true, width: spec.borderWidth,
        stops: spec.borderStops))

    return ops
  }
}
