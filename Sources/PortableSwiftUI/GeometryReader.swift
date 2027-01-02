// MARK: - Coordinate spaces

/// The name `.coordinateSpace(name:)` gives a space, and `CoordinateSpace.named(_:)` asks for.
public struct CoordinateSpaceName: Hashable, Sendable {
  public let base: any Hashable & Sendable

  public init(_ base: any Hashable & Sendable) {
    self.base = base
  }

  public static func == (lhs: CoordinateSpaceName, rhs: CoordinateSpaceName) -> Bool {
    AnyHashable(lhs.base) == AnyHashable(rhs.base)
  }

  public func hash(into hasher: inout Hasher) {
    AnyHashable(base).hash(into: &hasher)
  }
}

/// The space a `GeometryProxy` gives a frame in.
public enum CoordinateSpace: Hashable, Sendable {
  /// The space of the surface.
  case global
  /// The space of the view itself, its origin at the view's.
  case local
  /// The space inside the nearest view around, named by `.coordinateSpace(name:)`.
  case namedSpace(CoordinateSpaceName)

  /// The space `.coordinateSpace(name: name)` names.
  public static func named<Name: Hashable & Sendable>(_ name: Name) -> CoordinateSpace {
    .namedSpace(CoordinateSpaceName(name))
  }
}

// MARK: - Geometry proxy

/// The size of a view and where the last layout put it.
public struct GeometryProxy: Equatable, Sendable {
  public var size: Size
  /// Zero: no surface this library draws to has an area content is kept out of.
  public var safeAreaInsets: EdgeInsets
  private let globalFrame: Rect
  /// The origin, on the surface, of each named space around the view, the nearest one of each name.
  private let namedOrigins: [CoordinateSpaceName: Point]

  init(size: Size, globalFrame: Rect, namedOrigins: [CoordinateSpaceName: Point]) {
    self.size = size
    self.safeAreaInsets = .zero
    self.globalFrame = globalFrame
    self.namedOrigins = namedOrigins
  }

  /// The frame of the view in `coordinateSpace`. A name no view around it carries gives the global frame.
  public func frame(in coordinateSpace: CoordinateSpace) -> Rect {
    switch coordinateSpace {
    case .local:
      return Rect(x: 0, y: 0, width: size.width, height: size.height)
    case .global:
      return globalFrame
    case .namedSpace(let name):
      guard let origin = namedOrigins[name] else { return globalFrame }
      return Rect(
        x: globalFrame.x - origin.x, y: globalFrame.y - origin.y,
        width: globalFrame.width, height: globalFrame.height)
    }
  }
}

extension ViewGraph {
  /// The geometry of `node` as the last layout left it.
  internal func geometryProxy(of node: Node) -> GeometryProxy {
    var namedOrigins: [CoordinateSpaceName: Point] = [:]
    var ancestor = node.parent
    while let current = ancestor {
      if let name = current.coordinateSpaceName, namedOrigins[name] == nil {
        let frame = current.surfaceFrame
        namedOrigins[name] = Point(x: frame.x, y: frame.y)
      }
      ancestor = current.parent
    }
    return GeometryProxy(
      size: Size(width: node.frame.width, height: node.frame.height),
      globalFrame: node.surfaceFrame,
      namedOrigins: namedOrigins)
  }
}

/// What the layout pass tells a node once the frames are written.
internal enum LayoutObserverSpec {
  /// A `GeometryReader`, rebuilt when its geometry changes.
  case geometryReader
  /// `.onGeometryChange`: returns the action to run where the value changed.
  case geometryChange(@MainActor (Node, GeometryProxy) -> (@MainActor () -> Void)?)
  /// `.onPreferenceChange`: returns the action to run where the value changed.
  case preference(@MainActor (Node) -> (@MainActor () -> Void)?)
}

// MARK: - GeometryReader

/// A view that fills the space proposed to it and builds its content from its own size and position, the content at its
/// top leading corner, several views over each other.
///
/// An axis proposed no size, as the scrolling one of a `ScrollView`, takes 10 points, as a `Color` or a shape does. The
/// content is built once a layout has given the geometry, and again in the same layout whenever the geometry changes,
/// `ViewGraph.maxLayoutPasses` at most.
@MainActor
public struct GeometryReader<Content: View>: View {
  public var content: (GeometryProxy) -> Content

  public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) {
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: GeometryReader is reconciled directly by ViewGraph.")
  }
}

private struct GeometryReaderLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 10, height: 10))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func placeSubviews(
    in bounds: Rect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout Void
  ) {
    let childProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
    for subview in subviews {
      subview.place(
        at: Point(x: bounds.x, y: bounds.y), anchor: .topLeading, proposal: childProposal)
    }
  }
}

extension GeometryReader: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.layoutObserver = .geometryReader
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: GeometryReaderLayout(), children: children, priority: priority)
    }
    var activeKeys: [ChildSlotKey] = []
    if let proxy = node.geometryProxy {
      let build = content
      let built = graph.evaluateObserved(for: node) { build(proxy) }
      graph.reconcileChild(
        built, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    }
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

// MARK: - coordinateSpace

/// A view whose inside is the coordinate space `name`.
@MainActor
public struct CoordinateSpaceView<Content: View>: View {
  public var content: Content
  public var name: CoordinateSpaceName

  public var body: Never {
    fatalError("PortableSwiftUI: CoordinateSpaceView is reconciled directly by ViewGraph.")
  }
}

extension CoordinateSpaceView: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.coordinateSpaceName = name
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

// MARK: - onGeometryChange

/// A view that tells its action each new value read from its geometry.
@MainActor
public struct GeometryChangeView<Content: View, Value: Equatable>: View {
  public var content: Content
  public var transform: @MainActor (GeometryProxy) -> Value
  public var action: @MainActor (_ oldValue: Value, _ newValue: Value) -> Void

  public var body: Never {
    fatalError("PortableSwiftUI: GeometryChangeView is reconciled directly by ViewGraph.")
  }
}

extension GeometryChangeView: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let transform = transform
    let action = action
    node.layoutObserver = .geometryChange { [weak graph] node, proxy in
      guard let graph else { return nil }
      // A change of what the transform reads beside the proxy is to lay the surface out again. It is observed at the
      // first layout after each reconcile alone: a registration lasts until what it read changes, so one for each
      // layout would pile up.
      let value =
        node.isGeometryTransformObserved
        ? transform(proxy) : graph.evaluateObserved(for: node) { transform(proxy) }
      node.isGeometryTransformObserved = true
      let previous = lastValue(node.observedValue, as: Value.self)
      if let previous, !(previous != value) { return nil }
      node.observedValue = value
      return { action(previous ?? value, value) }
    }
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

extension View {
  /// Names the space inside this view, for `GeometryProxy.frame(in: .named(name))`.
  public func coordinateSpace<Name: Hashable & Sendable>(name: Name) -> CoordinateSpaceView<Self> {
    CoordinateSpaceView(content: self, name: CoordinateSpaceName(name))
  }

  /// Runs `action` with the value `transform` reads from this view's geometry, at its first layout and after each layout
  /// that changes it.
  public func onGeometryChange<Value: Equatable>(
    for type: Value.Type,
    of transform: @escaping @MainActor (GeometryProxy) -> Value,
    action: @escaping @MainActor (_ newValue: Value) -> Void
  ) -> GeometryChangeView<Self, Value> {
    GeometryChangeView(content: self, transform: transform) { _, newValue in action(newValue) }
  }

  /// Runs `action` with the old and new values `transform` reads from this view's geometry, at its first layout, where
  /// both are the first value, and after each layout that changes it.
  public func onGeometryChange<Value: Equatable>(
    for type: Value.Type,
    of transform: @escaping @MainActor (GeometryProxy) -> Value,
    action: @escaping @MainActor (_ oldValue: Value, _ newValue: Value) -> Void
  ) -> GeometryChangeView<Self, Value> {
    GeometryChangeView(content: self, transform: transform, action: action)
  }
}
