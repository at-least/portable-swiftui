// MARK: - Proxy and reader

/// What a `scrollTo` asked for, until a layout takes it.
internal struct ScrollRequest {
  var id: AnyHashable
  var anchor: UnitPoint?
}

/// Scrolls the scroll views inside a `ScrollViewReader` to the views they hold.
@MainActor
public struct ScrollViewProxy {
  private weak var graph: ViewGraph?
  private weak var reader: Node?

  init(graph: ViewGraph, reader: Node) {
    self.graph = graph
    self.reader = reader
  }

  /// Has the next layout scroll the `ScrollView` around the view identified by `id`, by `.id(_:)` or else as the element
  /// of a `ForEach`, so that the view's `anchor` point is at the same point of what the scroll view shows, as far as its
  /// content lets it. With no `anchor` it scrolls the least that shows the view: to its top or leading edge where that
  /// is before what is shown, or the view is longer than that. A later call before that layout takes this one's place;
  /// an `id` no mounted view has is passed over, as a row a `VirtualizedList` has not mounted is, and a proxy kept
  /// past its reader does nothing.
  public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
    guard let graph, let reader, reader.isMounted,
      let entry = graph.surfaces[reader.surfaceID]
    else { return }
    reader.pendingScroll = ScrollRequest(id: AnyHashable(id), anchor: anchor)
    entry.needsLayout = true
    graph.wakeHost()
  }
}

@available(*, unavailable)
extension ScrollViewProxy: Sendable {}

/// A view that gives its content a `ScrollViewProxy` for the scroll views in it.
@MainActor
public struct ScrollViewReader<Content: View>: View {
  public var content: (ScrollViewProxy) -> Content

  public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ScrollViewReader is reconciled directly by ViewGraph.")
  }
}

extension ScrollViewReader: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let proxy = ScrollViewProxy(graph: graph, reader: node)
    let build = content
    let built = graph.evaluateObserved(for: node) { build(proxy) }
    graph.reconcileOnlyChild(built, of: node, environment: environment)
  }
}

// MARK: - Offsets

extension ViewGraph {
  /// Scrolls to what `request` names under `reader`; returns whether an offset moved.
  internal func performScroll(_ request: ScrollRequest, in reader: Node) -> Bool {
    let tagged = scrolledDescendant(of: reader) { $0 == .explicitID(request.id) }
    let element = { [self] in
      scrolledDescendant(of: reader) {
        if case .forEach(let id, _) = $0 { id == request.id } else { false }
      }
    }
    guard let target = tagged ?? element() else { return false }
    var ancestor = target.parent
    while let scroll = ancestor, scroll !== reader {
      if let axes = scroll.scrollAxes {
        let frame = scroll.frame
        var offset = scroll.scrollOffset
        if axes.contains(.horizontal) {
          offset.x += scrollDelta(
            target: (target.frame.x, target.frame.width), viewport: (frame.x, frame.width),
            anchor: request.anchor?.x)
        }
        if axes.contains(.vertical) {
          offset.y += scrollDelta(
            target: (target.frame.y, target.frame.height), viewport: (frame.y, frame.height),
            anchor: request.anchor?.y)
        }
        return setScrollOffset(offset, of: scroll, axes: axes)
      }
      ancestor = scroll.parent
    }
    return false
  }

  /// Sets the first offset of the scroll view `node` is from its `.defaultScrollAnchor`, once its content has a size;
  /// returns whether that moved it.
  internal func applyDefaultScrollAnchor(to node: Node) -> Bool {
    guard !node.hasAppliedScrollAnchor, case .scroll(let axes) = node.layoutSpec,
      let anchor = node.lastEnvironment.defaultScrollAnchor
    else { return false }
    let content = node.lastScrollContentSize
    // Content may have no size across the axis it scrolls, as a lone `Spacer` has none.
    let hasContent =
      (axes.contains(.horizontal) && content.width > 0)
      || (axes.contains(.vertical) && content.height > 0)
    guard hasContent else { return false }
    node.hasAppliedScrollAnchor = true
    let offset = Point(
      x: anchor.x * max(0, content.width - node.frame.width),
      y: anchor.y * max(0, content.height - node.frame.height))
    return setScrollOffset(offset, of: node, axes: axes)
  }

  private func setScrollOffset(_ offset: Point, of node: Node, axes: Axis.Set) -> Bool {
    let clamped = ScrollLayout(axes: axes, offset: offset).clampedOffset(
      contentSize: node.lastScrollContentSize,
      viewportSize: Size(width: node.frame.width, height: node.frame.height))
    guard clamped != node.scrollOffset else { return false }
    node.scrollOffset = clamped
    return true
  }

  /// The first node under `node`, each before those under it, that a scroll view under `node` holds and whose place
  /// among its parent's children `matches`.
  private func scrolledDescendant(
    of node: Node, isScrolled: Bool = false, where matches: (ChildSlotKey) -> Bool
  ) -> Node? {
    for key in node.childOrder {
      guard let child = node.childrenByKey[key], !child.isHiddenMounted else { continue }
      if isScrolled, matches(key) { return child }
      let scrolls = isScrolled || child.scrollAxes != nil
      if let found = scrolledDescendant(of: child, isScrolled: scrolls, where: matches) {
        return found
      }
    }
    return nil
  }
}

/// How far along one axis the content is to move for the target, at `target.origin` for `target.length`, to sit where
/// `anchor` says in the viewport, or for the least move that shows it where `anchor` is `nil`.
private func scrollDelta(
  target: (origin: Double, length: Double),
  viewport: (origin: Double, length: Double),
  anchor: Double?
) -> Double {
  if let anchor {
    return (target.origin + anchor * target.length) - (viewport.origin + anchor * viewport.length)
  }
  let leading = target.origin - viewport.origin
  if leading < 0 { return leading }
  let trailing = (target.origin + target.length) - (viewport.origin + viewport.length)
  return trailing > 0 ? min(trailing, leading) : 0
}

// MARK: - Modifiers

private struct DefaultScrollAnchorKey: EnvironmentKey {
  static let defaultValue: UnitPoint? = nil
}

private struct ScrollDisabledKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// Where the scroll views of this subtree start.
  var defaultScrollAnchor: UnitPoint? {
    get { self[DefaultScrollAnchorKey.self] }
    set { self[DefaultScrollAnchorKey.self] = newValue }
  }

  /// Whether the scroll views of this subtree pass over scroll events.
  var isScrollDisabled: Bool {
    get { self[ScrollDisabledKey.self] }
    set { self[ScrollDisabledKey.self] = newValue }
  }
}

extension View {
  /// Starts each `ScrollView` of this view at `anchor` of its content, at its first layout with content; `.bottom`
  /// starts at the end.
  public func defaultScrollAnchor(_ anchor: UnitPoint?) -> EnvironmentModifierView<Self> {
    environment(\.defaultScrollAnchor, anchor)
  }

  /// Keeps the scroll events of this view's `ScrollView`s and `VirtualizedList`s from scrolling them while
  /// `disabled`; a scroll view around this view takes them, and `ScrollViewProxy.scrollTo` still scrolls.
  public func scrollDisabled(_ disabled: Bool) -> EnvironmentModifierView<Self> {
    environment(\.isScrollDisabled, disabled)
  }
}
