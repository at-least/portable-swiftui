public import PortableSwiftUI

/// Semantic translucent surface roles for macOS 15 Sequoia in-window materials.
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
  public var borderColor: Color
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
    borderColor: Color,
    borderWidth: Double,
    shadowOffset: Point,
    shadowBlurSigma: Double,
    shadowSpread: Double,
    shadowColor: Color,
    defaultCornerRadius: Double
  ) {
    self.sigma = sigma
    self.tint = tint
    self.borderColor = borderColor
    self.borderWidth = borderWidth
    self.shadowOffset = shadowOffset
    self.shadowBlurSigma = shadowBlurSigma
    self.shadowSpread = shadowSpread
    self.shadowColor = shadowColor
    self.defaultCornerRadius = defaultCornerRadius
  }
}

/// Pure-Swift renderer for macOS 15 Sequoia in-window translucent panels using `.backdropBlur`,
/// continuous `.strokeSquircle` hairline borders, and optional `.blurShadow`.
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
        borderColor: theme.colors.separator,
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 0),
        shadowBlurSigma: 4,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.08),
        defaultCornerRadius: theme.radii.panel)
    case (.sidebar, .dark):
      SequoiaMaterialStyle(
        sigma: 20,
        tint: Color(red: 0.14, green: 0.14, blue: 0.15, opacity: 0.76),
        borderColor: theme.colors.separator,
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 0),
        shadowBlurSigma: 4,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.24),
        defaultCornerRadius: theme.radii.panel)

    case (.popover, .light):
      SequoiaMaterialStyle(
        sigma: 16,
        tint: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.84),
        borderColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.14),
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 6),
        shadowBlurSigma: 14,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.18),
        defaultCornerRadius: theme.radii.panel)
    case (.popover, .dark):
      SequoiaMaterialStyle(
        sigma: 16,
        tint: Color(red: 0.18, green: 0.18, blue: 0.19, opacity: 0.82),
        borderColor: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.16),
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 6),
        shadowBlurSigma: 14,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.42),
        defaultCornerRadius: theme.radii.panel)

    case (.hud, .light):
      SequoiaMaterialStyle(
        sigma: 24,
        tint: Color(red: 0.95, green: 0.95, blue: 0.96, opacity: 0.78),
        borderColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.12),
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 8),
        shadowBlurSigma: 18,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.22),
        defaultCornerRadius: theme.radii.window)
    case (.hud, .dark):
      SequoiaMaterialStyle(
        sigma: 24,
        tint: Color(red: 0.10, green: 0.10, blue: 0.11, opacity: 0.74),
        borderColor: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.18),
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 8),
        shadowBlurSigma: 18,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.48),
        defaultCornerRadius: theme.radii.window)

    case (.sheet, .light):
      SequoiaMaterialStyle(
        sigma: 22,
        tint: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.90),
        borderColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.16),
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 12),
        shadowBlurSigma: 24,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.24),
        defaultCornerRadius: theme.radii.window)
    case (.sheet, .dark):
      SequoiaMaterialStyle(
        sigma: 22,
        tint: Color(red: 0.16, green: 0.16, blue: 0.17, opacity: 0.88),
        borderColor: Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.18),
        borderWidth: 0.5,
        shadowOffset: Point(x: 0, y: 12),
        shadowBlurSigma: 24,
        shadowSpread: 0,
        shadowColor: Color(red: 0.0, green: 0.0, blue: 0.0, opacity: 0.50),
        defaultCornerRadius: theme.radii.window)
    }
  }

  /// Emits draw commands for a translucent panel at `frame`.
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
      .strokeSquircle(frame, cornerRadius: radius, lineWidth: spec.borderWidth, spec.borderColor))

    return ops
  }
}
