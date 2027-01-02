/// What fills a shape or draws the foreground of a view: a `Color`, a level of the ink around the view, or its tint.
@MainActor
public protocol ShapeStyle {
  /// The one color this style draws with under `environment`.
  func resolveColor(in environment: EnvironmentValues) -> Color
}

extension Color: ShapeStyle {
  public func resolveColor(in environment: EnvironmentValues) -> Color { self }
}

/// The named colors where a `ShapeStyle` is asked for, as in `foregroundStyle(_:)` and `background(_:in:)`. There
/// `.primary` and `.secondary` are `HierarchicalShapeStyle`'s, the ink of the view at its level; `Color.primary` and
/// `Color.secondary` are what a `Color` is asked for.
extension ShapeStyle where Self == Color {
  public static var clear: Color { .clear }
  public static var black: Color { .black }
  public static var white: Color { .white }
  public static var red: Color { .red }
  public static var green: Color { .green }
  public static var blue: Color { .blue }
  public static var accentColor: Color { .accentColor }
  public static var orange: Color { .orange }
  public static var yellow: Color { .yellow }
  public static var pink: Color { .pink }
  public static var purple: Color { .purple }
  public static var indigo: Color { .indigo }
  public static var teal: Color { .teal }
  public static var mint: Color { .mint }
  public static var cyan: Color { .cyan }
  public static var brown: Color { .brown }
  public static var gray: Color { .gray }
}

/// The foreground ink of the view at one of its levels: all of it for `.primary`, and a share of its opacity for the
/// others, the share macOS 15's label of that level has of its primary label.
public struct HierarchicalShapeStyle: ShapeStyle, Hashable, Sendable {
  public enum Level: Hashable, Sendable {
    case primary
    case secondary
    case tertiary
    case quaternary
  }

  public var level: Level

  public init(_ level: Level) {
    self.level = level
  }

  public static let primary = HierarchicalShapeStyle(.primary)
  public static let secondary = HierarchicalShapeStyle(.secondary)
  public static let tertiary = HierarchicalShapeStyle(.tertiary)
  public static let quaternary = HierarchicalShapeStyle(.quaternary)

  /// The opacity of macOS 15's label of the level in Light, as `SequoiaColors` holds them: 0.85, 0.5, 0.26 and 0.1.
  private var labelOpacity: Double {
    switch level {
    case .primary: 0.85
    case .secondary: 0.5
    case .tertiary: 0.26
    case .quaternary: 0.1
    }
  }

  public func resolveColor(in environment: EnvironmentValues) -> Color {
    environment.foregroundStyle.opacity(labelOpacity / Color.primary.alpha)
  }
}

extension ShapeStyle where Self == HierarchicalShapeStyle {
  public static var primary: HierarchicalShapeStyle { .primary }
  public static var secondary: HierarchicalShapeStyle { .secondary }
  public static var tertiary: HierarchicalShapeStyle { .tertiary }
  public static var quaternary: HierarchicalShapeStyle { .quaternary }
}

/// The tint of the view: what `tint(_:)` sets where it is set, and the accent color where none is.
public struct TintShapeStyle: ShapeStyle, Hashable, Sendable {
  public init() {}

  public func resolveColor(in environment: EnvironmentValues) -> Color {
    environment.tintColor
  }
}

extension ShapeStyle where Self == TintShapeStyle {
  public static var tint: TintShapeStyle { TintShapeStyle() }
}

private struct TintKey: EnvironmentKey {
  static let defaultValue = Color.accentColor
}

extension EnvironmentValues {
  /// The color a control in this subtree shows it is the one selected or pressed, as `tint(_:)` sets it: the accent
  /// color where none is set, which `TintShapeStyle` draws with.
  public var tintColor: Color {
    get { self[TintKey.self] }
    set { self[TintKey.self] = newValue }
  }
}

extension View {
  /// Sets the tint, the color the controls in this view show it is the one selected or pressed, and what
  /// `TintShapeStyle` draws with. `nil` is the accent color, the default.
  public func tint(_ color: Color?) -> EnvironmentModifierView<Self> {
    environment(\.tintColor, color ?? .accentColor)
  }
}

// MARK: - Gradients

/// A gradient from one color to others across its stops, from location 0 to 1.
public struct Gradient: Hashable, Sendable {
  public typealias Stop = GradientStop

  public var stops: [Stop]

  public init(stops: [Stop]) {
    self.stops = stops
  }

  /// A gradient through `colors`, each as far from the next as the others: the first at 0 and the last at 1. One color
  /// alone is that color from 0 to 1, as `DrawOp.fillLinearGradient` takes two stops at least; none is no stops.
  public init(colors: [Color]) {
    if colors.count == 1 {
      stops = [Stop(color: colors[0], location: 0), Stop(color: colors[0], location: 1)]
    } else if colors.count > 1 {
      stops = colors.enumerated().map {
        Stop(color: $0.element, location: Double($0.offset) / Double(colors.count - 1))
      }
    } else {
      stops = []
    }
  }
}

/// A view filled with `gradient` along the line from `startPoint` to `endPoint` of its own space, drawn with
/// `DrawOp.fillLinearGradient` over its frame, which fills what it is proposed as a `Color` does.
///
/// A gradient of no stop draws nothing.
@MainActor
public struct LinearGradient: View, Hashable, Sendable {
  public var gradient: Gradient
  /// In the view's own space: `(0, 0)` its top leading corner and `(1, 1)` its bottom trailing one.
  public var startPoint: UnitPoint
  public var endPoint: UnitPoint

  public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
    self.gradient = gradient
    self.startPoint = startPoint
    self.endPoint = endPoint
  }

  public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
    self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint)
  }

  public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {
    self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint)
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LinearGradient is a primitive view and has no body.")
  }
}

extension LinearGradient: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.layoutSpec = .leaf { proposal in
      let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 10, height: 10))
      return Size(width: max(0, size.width), height: max(0, size.height))
    }
    node.paintSpec = .leaf { frame in
      guard let first = gradient.stops.first else { return [] }
      // `DrawOp.fillLinearGradient` takes two stops at least, and a gradient of one is that color throughout.
      guard gradient.stops.count > 1 else { return [.fillRect(frame, first.color)] }
      return [
        .fillLinearGradient(
          frame,
          cornerRadius: 0,
          continuous: false,
          start: startPoint.point(in: frame),
          end: endPoint.point(in: frame),
          stops: gradient.stops)
      ]
    }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A shape filled with the color a `ShapeStyle` resolves to in the environment of the view, as `background(_:in:)`
/// paints a background.
@MainActor
struct ShapeStyleFill<Sh: Shape, S: ShapeStyle>: View {
  var shape: Sh
  var style: S

  init(shape: Sh, style: S) {
    self.shape = shape
    self.style = style
  }

  var body: Never {
    fatalError("PortableSwiftUI: ShapeStyleFill is reconciled directly by ViewGraph.")
  }
}

extension ShapeStyleFill: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self.shape
    let color = style.resolveColor(in: environment)
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in shape.fillDrawOps(in: frame, color: color) }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A shape stroked with the color a `ShapeStyle` resolves to in the environment of the view: centered on the shape's
/// edge, or inside its frame where `isBorder` is true.
@MainActor
struct ShapeStyleStroke<Sh: Shape, S: ShapeStyle>: View {
  var shape: Sh
  var style: S
  var lineWidth: Double
  var isBorder: Bool

  var body: Never {
    fatalError("PortableSwiftUI: ShapeStyleStroke is reconciled directly by ViewGraph.")
  }
}

extension ShapeStyleStroke: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self.shape
    let color = style.resolveColor(in: environment)
    let width = lineWidth
    let isBorder = self.isBorder
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in
      if isBorder {
        return shape.strokeBorderDrawOps(in: frame, color: color, lineWidth: width)
      }
      return shape.strokeDrawOps(in: frame, color: color, lineWidth: width)
    }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}
