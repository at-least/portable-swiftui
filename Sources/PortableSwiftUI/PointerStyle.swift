/// The look of the pointer over a view, as `pointerStyle(_:)` gives it.
public struct PointerStyle: Hashable, Sendable {
  /// Which style this is, for the host that shows it to switch over.
  package enum Kind: Hashable, Sendable, CaseIterable {
    case `default`
    case link
    case horizontalText
    case grabIdle
    case grabActive
    case columnResize
    case rowResize
    case crosshair
    case notAllowed
  }

  package let kind: Kind

  package init(_ kind: Kind) {
    self.kind = kind
  }

  /// The arrow.
  public static let `default` = PointerStyle(.default)
  /// Over what a click follows, as a link.
  public static let link = PointerStyle(.link)
  /// Over text laid out in lines across, which a drag selects.
  public static let horizontalText = PointerStyle(.horizontalText)
  /// Over what a drag can take hold of.
  public static let grabIdle = PointerStyle(.grabIdle)
  /// While a drag holds what it took.
  public static let grabActive = PointerStyle(.grabActive)
  /// Over the divider of two columns.
  public static let columnResize = PointerStyle(.columnResize)
  /// Over the divider of two rows.
  public static let rowResize = PointerStyle(.rowResize)
  /// Where a point is picked exactly.
  public static let crosshair = PointerStyle(.crosshair)
  /// Where what the pointer would do is refused.
  public static let notAllowed = PointerStyle(.notAllowed)
}

/// A view that gives the pointer `style` while it is over what the view stands aside for, as `pointerStyle(_:)` does.
/// It lays its `content` out and draws it as the content is, and is nothing to assistive technology.
@MainActor
public struct PointerStyleView<Content: View>: View {
  public var content: Content
  public var style: PointerStyle?

  public init(content: Content, style: PointerStyle?) {
    self.content = content
    self.style = style
  }

  public var body: Never {
    fatalError("PortableSwiftUI: PointerStyleView is a primitive view and has no body.")
  }
}

extension PointerStyleView: ContentWrappingView {}

extension PointerStyleView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.pointerStyle = style
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  /// Gives the pointer `style` while it is over this view. Of views one inside another, the innermost with a style
  /// wins; `nil` gives none of its own and leaves that of a view around it. A disabled view, one that takes no hit
  /// testing, and the part of a view a clip takes off give no style.
  public func pointerStyle(_ style: PointerStyle?) -> PointerStyleView<Self> {
    PointerStyleView(content: self, style: style)
  }
}
