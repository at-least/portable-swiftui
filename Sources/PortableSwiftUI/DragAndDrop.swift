// MARK: - Drag and drop

/// What a drag carries within the program, as `.onDrag(_:)` gives it and `.onDrop(of:isTargeted:perform:)` takes it:
/// one type identifier, with text or with bytes. Nothing crosses a process: a drag of the platform's own is not made.
public struct DragItem: Hashable, Sendable {
  /// What the item is, by its uniform type identifier: `public.plain-text`, `public.file-url`, or one of the app's own.
  /// A drop target takes the item where the identifier is one of those it names; identifiers are matched as they are
  /// written, with no hierarchy of types.
  public var typeIdentifier: String
  public var text: String?
  public var data: [UInt8]?

  public init(typeIdentifier: String, text: String? = nil, data: [UInt8]? = nil) {
    self.typeIdentifier = typeIdentifier
    self.text = text
    self.data = data
  }

  /// An item of `public.plain-text` carrying `value`.
  public static func plainText(_ value: String) -> DragItem {
    DragItem(typeIdentifier: "public.plain-text", text: value)
  }
}

extension Array where Element == DragItem {
  /// Whether any of the items has a `typeIdentifier` among `types`.
  func hasItemsConforming(to types: [String]) -> Bool {
    contains { types.contains($0.typeIdentifier) }
  }
}

/// Where a drop lands and what it carries: what `.onDrop(of:isTargeted:perform:)` gives its action, as one value.
public struct DropInfo: Hashable, Sendable {
  /// Where the pointer is released, in the coordinate space of the drop target.
  public var location: Point
  public var items: [DragItem]

  public init(location: Point, items: [DragItem]) {
    self.location = location
    self.items = items
  }

  /// Whether any of the items has a `typeIdentifier` among `types`.
  public func hasItemsConforming(to types: [String]) -> Bool {
    items.hasItemsConforming(to: types)
  }
}

/// What `.onDrop` on a node's view takes: the types it names, the binding it tells whether the drag over the view
/// would drop there, and what runs with the items and the place of the drop.
internal struct DropTarget {
  var supportedTypes: [String]
  var isTargeted: Binding<Bool>?
  var action: @MainActor ([DragItem], Point) -> Bool
}

/// The drag-and-drop in progress on a surface, as `ViewGraph.sendPointerEvent(surface:_:)` began it at a press on a
/// view with `.onDrag`: what that view gives once the pointer has moved `ViewGraph.dragThreshold` points, and the drop
/// target it tells targeted, if any.
internal struct DragAndDropSession {
  /// The node of the `.onDrag`, and what it gives.
  let source: Node
  let giveItem: @MainActor () -> DragItem
  /// Where the press was made, on the surface.
  let startLocation: Point
  /// Whether the pointer moved past the threshold; the item is asked of the source then, and once.
  var isActive = false
  var items: [DragItem] = []
  /// The node whose `isTargeted` is true now, the innermost matching drop target under the pointer.
  var targeted: Node?
}

// MARK: - Drag and drop views

/// A view that gives what a drag of the pointer starting on it carries, as `.onDrag(_:)` says. It lays its `content`
/// out, draws it and reads it to assistive technology as without it.
@MainActor
struct DragSourceView<Content: View>: View {
  var content: Content
  var data: @MainActor () -> DragItem

  var body: Never {
    fatalError("PortableSwiftUI: DragSourceView is reconciled directly by ViewGraph.")
  }
}

extension DragSourceView: ContentWrappingView {}

extension DragSourceView: GraphReconcilable {
  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.dragSourceAction = data
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// A view that takes a drop on what it stands aside for, as `.onDrop(of:isTargeted:perform:)` says. It lays its
/// `content` out, draws it and reads it to assistive technology as without it.
@MainActor
struct DropTargetView<Content: View>: View {
  var content: Content
  var target: DropTarget

  var body: Never {
    fatalError("PortableSwiftUI: DropTargetView is reconciled directly by ViewGraph.")
  }
}

extension DropTargetView: ContentWrappingView {}

extension DropTargetView: GraphReconcilable {
  func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.dropTarget = target
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

// MARK: - Drag and drop modifiers

extension View {
  /// Has a drag of the pointer that starts on this view carry what `data` gives, for a view with `.onDrop(of:)` under
  /// the pointer to take as the primary button is released. The drag begins once the pointer has moved
  /// `ViewGraph.dragThreshold` points from the press, and `data` is asked once, then. The press reaches this view
  /// wherever a view with `onTapGesture` inside takes the click, so a row is clicked and dragged alike; a control, or a
  /// view with a gesture that is not simultaneous, inside takes the press and no drag begins.
  public func onDrag(_ data: @escaping @MainActor () -> DragItem) -> some View {
    DragSourceView(content: self, data: data)
  }

  /// Takes a drop on this view of items one of whose `typeIdentifier` is among `supportedTypes`, running `action` with
  /// the items and the place of the release in the view's own coordinate space; the drag ends there where it returns
  /// `true`, and goes on to the next view with `.onDrop` around this one where it returns `false`. While the drag is
  /// over this view and its items conform, `isTargeted` is set to `true`, and to `false` as the drag leaves, is
  /// released or cancelled, or the view goes away. Of the views with `.onDrop` under the pointer, the innermost is
  /// told targeted, and a view in front of one that is no target hides nothing from it.
  public func onDrop(
    of supportedTypes: [String],
    isTargeted: Binding<Bool>? = nil,
    perform action: @escaping @MainActor ([DragItem], Point) -> Bool
  ) -> some View {
    DropTargetView(
      content: self,
      target: DropTarget(supportedTypes: supportedTypes, isTargeted: isTargeted, action: action))
  }

  /// Takes a drop on this view as `onDrop(of:isTargeted:perform:)` does, with `action` told the items alone.
  public func onDrop(
    of supportedTypes: [String],
    isTargeted: Binding<Bool>? = nil,
    perform action: @escaping @MainActor ([DragItem]) -> Bool
  ) -> some View {
    DropTargetView(
      content: self,
      target: DropTarget(
        supportedTypes: supportedTypes, isTargeted: isTargeted,
        action: { items, _ in action(items) }))
  }
}

// MARK: - The drag-and-drop pass

extension ViewGraph {
  /// How far, in points on the surface, the pointer moves from the press before `.onDrag` begins a drag.
  static let dragThreshold: Double = 4

  /// The `.onDrag` on the frontmost path under the press: the innermost one with nothing inside it that takes the drag
  /// for its own, a control or a view with a drag gesture that is not simultaneous. A view with a tap inside, by
  /// `onTapGesture` or a `TapGesture`, takes none, so that a view is clicked and dragged alike.
  func dragSource(in path: [Node]) -> (node: Node, giveItem: @MainActor () -> DragItem)? {
    for (index, node) in path.enumerated() {
      guard let giveItem = node.dragSourceAction else { continue }
      let takesDrag = path[..<index].contains {
        if $0.primitiveSpec != nil { return true }
        guard case .drag = $0.gestureRecognizer else { return false }
        return !$0.isSimultaneousGesture
      }
      return takesDrag ? nil : (node, giveItem)
    }
    return nil
  }

  /// Moves the drag-and-drop of the press `identity` of `entry` to the pointer at `position`: it begins where the pointer
  /// has moved past the threshold, asking the source for its item, and tells targeted the matching drop target under the
  /// pointer. The source and the targets may cancel or change the press as they are called, so the press is read anew
  /// after each and written before each.
  func moveDragAndDrop(
    to position: Point, of identity: GesturePress.Identity, in entry: SurfaceEntry, hitRoot: Node
  ) {
    guard let press = entry.gesturePress(identity), let begun = press.dragAndDrop else { return }
    if !begun.isActive {
      let threshold = Self.dragThreshold
      guard press.squaredDistance(fromPressAt: position) >= threshold * threshold else { return }
      entry.gesturePress?.dragAndDrop?.isActive = true
      let item = begun.giveItem()
      guard entry.gesturePress(identity) != nil else { return }
      entry.gesturePress?.dragAndDrop?.items = [item]
    }
    guard let items = entry.gesturePress(identity)?.dragAndDrop?.items else { return }
    retarget(identity, in: entry, to: dropTarget(at: position, in: hitRoot, for: items))
  }

  /// Ends the drag-and-drop at the release of the pointer at `position`: the target told targeted is told it is no
  /// more, then the views with `.onDrop` whose content draws the point, the innermost first, take the items until one
  /// returns `true`. One that has not begun drops nothing.
  func endDragAndDrop(_ dragAndDrop: DragAndDropSession, at position: Point, hitRoot: Node) {
    untarget(dragAndDrop)
    guard dragAndDrop.isActive else { return }
    for node in dropTargets(at: position, in: hitRoot) {
      guard let target = node.dropTarget,
        dragAndDrop.items.hasItemsConforming(to: target.supportedTypes)
      else { continue }
      let location = surfacePoint(position, in: .local, of: node)
      if target.action(dragAndDrop.items, location) { return }
    }
  }

  /// The nodes at or under `hitRoot` with `.onDrop` whose content draws the point `position`, the innermost and the
  /// frontmost first: the first of them that takes the items is told targeted, and a drop goes to them in turn.
  func dropTargets(at position: Point, in hitRoot: Node) -> [Node] {
    nodes(at: position, in: hitRoot) { $0.dropTarget != nil }.reversed()
  }

  /// The innermost view with `.onDrop` under `position` that takes one of `items`.
  func dropTarget(at position: Point, in hitRoot: Node, for items: [DragItem]) -> Node? {
    dropTargets(at: position, in: hitRoot).first { node in
      node.dropTarget.map { items.hasItemsConforming(to: $0.supportedTypes) } ?? false
    }
  }

  /// Has the drag-and-drop of the press `identity` of `entry` tell `target` it is targeted, and the node it told before
  /// that it is no more.
  func retarget(_ identity: GesturePress.Identity, in entry: SurfaceEntry, to target: Node?) {
    guard let session = entry.gesturePress(identity)?.dragAndDrop, session.targeted !== target
    else {
      return
    }
    untarget(identity, in: entry)
    guard let target, target.isShown, entry.gesturePress(identity)?.dragAndDrop != nil else {
      return
    }
    entry.gesturePress?.dragAndDrop?.targeted = target
    target.dropTarget?.isTargeted?.wrappedValue = true
  }

  /// Has the drag-and-drop of the press `identity` of `entry` tell the node it told targeted that it is no more.
  func untarget(_ identity: GesturePress.Identity, in entry: SurfaceEntry) {
    guard let targeted = entry.gesturePress(identity)?.dragAndDrop?.targeted else { return }
    entry.gesturePress?.dragAndDrop?.targeted = nil
    targeted.dropTarget?.isTargeted?.wrappedValue = false
  }

  /// Has a drag-and-drop that the surface no longer holds tell the node it told targeted that it is no more.
  func untarget(_ dragAndDrop: DragAndDropSession) {
    dragAndDrop.targeted?.dropTarget?.isTargeted?.wrappedValue = false
  }
}

extension SurfaceEntry {
  /// The press in progress, where it is still the one `identity` names: a callback may have cancelled it.
  func gesturePress(_ identity: GesturePress.Identity) -> GesturePress? {
    gesturePress?.identity === identity ? gesturePress : nil
  }
}
