// MARK: - Dismiss

/// Dismisses the sheet or popover that presents the content reading it from `EnvironmentValues.dismiss`. Outside a
/// presentation it does nothing, as SwiftUI's does.
///
/// Two actions are equal when they dismiss the same presentation of the same graph, so a content whose environment
/// holds the action is not rebuilt each time the node presenting it is reconciled again.
public struct DismissAction: Sendable, Equatable {
  private let presentationID: ObjectIdentifier?
  private let action: @MainActor @Sendable () -> Void

  /// An action that dismisses nothing: the one a view that no presentation presents reads.
  init() {
    presentationID = nil
    action = {}
  }

  /// The action that dismisses what `presentation` presents in `graph`.
  @MainActor
  init(presentation: Node, in graph: ViewGraph) {
    presentationID = ObjectIdentifier(presentation)
    action = { [weak graph, weak presentation] in
      guard let graph, let presentation else { return }
      graph.dismissPresentation(presentation)
    }
  }

  /// Dismisses the presentation: its `isPresented` is set to false and its content is unmounted; the `onDismiss`
  /// of a sheet runs, as a popover has none.
  @MainActor
  public func callAsFunction() {
    action()
  }

  public static func == (lhs: DismissAction, rhs: DismissAction) -> Bool {
    lhs.presentationID == rhs.presentationID
  }
}

private struct DismissKey: EnvironmentKey {
  static let defaultValue = DismissAction()
}

extension EnvironmentValues {
  /// Dismisses the sheet or popover presenting the content that reads it. A view no presentation presents reads an
  /// action that does nothing.
  public var dismiss: DismissAction {
    get { self[DismissKey.self] }
    set { self[DismissKey.self] = newValue }
  }
}

private struct PresentationDepthKey: EnvironmentKey {
  static let defaultValue = 0
}

extension EnvironmentValues {
  /// How many presentations deep the content reading it is: 0 in the surface's own content, 1 in the content a
  /// `.sheet` or a `.popover` presents, one more in a presentation that content presents.
  package var presentationDepth: Int {
    get { self[PresentationDepthKey.self] }
    set { self[PresentationDepthKey.self] = newValue }
  }
}

// MARK: - Kinds and metrics

/// Where a popover is attached to the view presenting it: a rectangle of the view, or a point of it.
public enum PopoverAttachmentAnchor: Hashable, Sendable {
  /// A rectangle in the coordinate space of the view presenting the popover.
  public enum RectSource: Hashable, Sendable {
    /// The bounds of the view.
    case bounds

    /// The rectangle `rect` of the view, in its coordinate space.
    case rect(Rect)
  }

  /// The rectangle of the view, `source`, that the popover is attached to.
  case rect(RectSource)

  /// The point of the view, in its unit coordinate space.
  case point(UnitPoint)

  /// The rectangle the popover is attached to, in the coordinates of the presenting view's `frame`.
  func resolvedRect(in frame: Rect) -> Rect {
    switch self {
    case .rect(.bounds):
      return frame
    case .rect(.rect(let rect)):
      return Rect(x: frame.x + rect.x, y: frame.y + rect.y, width: rect.width, height: rect.height)
    case .point(let point):
      return Rect(
        x: frame.x + frame.width * point.x,
        y: frame.y + frame.height * point.y,
        width: 0,
        height: 0)
    }
  }
}

/// What a presentation shows its content as: a modal sheet over the surface, or a popover attached to the view.
///
/// A popover's `arrowEdge` is the edge of the popover its arrow is on, which says where it goes in relation to the
/// view it is attached to: an arrow on the popover's top edge points up, so the popover lies below the view.
public enum PresentationKind: Hashable, Sendable {
  case sheet
  case popover(attachmentAnchor: PopoverAttachmentAnchor, arrowEdge: Edge)
}

/// A view that draws the chrome of the sheet or popover presenting it: the presentation then draws none of its own
/// plain card around it, only what is its own, as the sheet's scrim.
@MainActor
public protocol PresentationChromeView: View {}

/// The distances and the look the `.sheet` and `.popover` presentations are laid out and drawn with.
public enum PresentationMetrics: Sendable {
  /// How far a presented content is kept from each edge of the surface it is presented in.
  public static let surfaceInset: Double = 8
  /// How far a popover is kept from the view it is attached to.
  public static let popoverSpacing: Double = 6
  /// The corner radius of the plain card a presentation draws around content that brings no chrome of its own.
  public static let plainCardCornerRadius: Double = 10
  /// The dimming a sheet draws over everything behind it.
  public static let sheetScrim = Color(red: 0, green: 0, blue: 0, opacity: 0.28)
}

// MARK: - Frames

/// The frame of a popover of `popoverSize` attached to `anchorFrame`, `spacing` from it and centered on it along the
/// other axis, in the coordinates of `anchorFrame` and `surfaceBounds`.
///
/// `arrowEdge` is the edge of the popover its arrow is on, as SwiftUI's `popover(attachmentAnchor:arrowEdge:content:)`
/// takes it, and the popover lies on the side of the anchor that the arrow points away from: with the arrow on the
/// popover's top edge the popover lies below the anchor, with it on the bottom edge above, with it on the leading edge
/// after (to the right of) the anchor and with it on the trailing edge before it.
///
/// Where it would cross an edge of `surfaceBounds` on that side, it is attached to the opposite side of the anchor
/// when it fits there. Where it would cross along either axis after that, it is moved inside `surfaceBounds`,
/// `inset` from its edges, so that it covers its anchor rather than leaving the surface; a popover wider or taller
/// than that space starts at the inset edge.
public func computePopoverFrame(
  popoverSize: Size,
  anchorFrame: Rect,
  arrowEdge: Edge,
  surfaceBounds: Rect,
  spacing: Double,
  inset: Double
) -> Rect {
  let width = max(0, popoverSize.width)
  let height = max(0, popoverSize.height)
  let lowerX = surfaceBounds.x + inset
  let lowerY = surfaceBounds.y + inset
  let upperX = surfaceBounds.maxX - inset
  let upperY = surfaceBounds.maxY - inset

  var x: Double
  var y: Double
  switch arrowEdge {
  case .top, .bottom:
    let below = anchorFrame.maxY + spacing
    let above = anchorFrame.y - spacing - height
    y = attachmentOrigin(
      preferred: arrowEdge == .top ? below : above,
      opposite: arrowEdge == .top ? above : below,
      length: height,
      within: lowerY...upperY)
    x = anchorFrame.x + anchorFrame.width / 2 - width / 2
  case .leading, .trailing:
    let after = anchorFrame.maxX + spacing
    let before = anchorFrame.x - spacing - width
    x = attachmentOrigin(
      preferred: arrowEdge == .leading ? after : before,
      opposite: arrowEdge == .leading ? before : after,
      length: width,
      within: lowerX...upperX)
    y = anchorFrame.y + anchorFrame.height / 2 - height / 2
  }

  x = movedInside(x, length: width, lower: lowerX, upper: upperX)
  y = movedInside(y, length: height, lower: lowerY, upper: upperY)
  return Rect(x: x, y: y, width: width, height: height)
}

/// The frame of a sheet's card of `cardSize`, centered in `surfaceBounds` and moved inside them, `inset` from their
/// edges.
func computeSheetFrame(cardSize: Size, in surfaceBounds: Rect, inset: Double) -> Rect {
  let width = max(0, cardSize.width)
  let height = max(0, cardSize.height)
  let lowerX = surfaceBounds.x + inset
  let lowerY = surfaceBounds.y + inset
  return Rect(
    x: movedInside(
      surfaceBounds.x + surfaceBounds.width / 2 - width / 2,
      length: width,
      lower: lowerX,
      upper: surfaceBounds.maxX - inset),
    y: movedInside(
      surfaceBounds.y + surfaceBounds.height / 2 - height / 2,
      length: height,
      lower: lowerY,
      upper: surfaceBounds.maxY - inset),
    width: width,
    height: height)
}

/// Where a popover of `length` starts along the axis it is attached on: at `preferred` where it lies within `range`
/// there, else at `opposite` where it lies within it, else at `preferred`, for the caller to move inside.
private func attachmentOrigin(
  preferred: Double, opposite: Double, length: Double, within range: ClosedRange<Double>
) -> Double {
  if range.contains(preferred), range.contains(preferred + length) {
    return preferred
  }
  if range.contains(opposite), range.contains(opposite + length) {
    return opposite
  }
  return preferred
}

/// `origin` moved so that the `length` starting there ends no further than `upper`, and starts no earlier than
/// `lower` where both can hold.
private func movedInside(_ origin: Double, length: Double, lower: Double, upper: Double) -> Double {
  min(max(origin, lower), max(lower, upper - length))
}

// MARK: - The plain card

/// The card a presentation draws around content that brings no chrome of its own: a shadow and a white squircle
/// behind the content, the content clipped to the squircle, and a hairline border over it.
enum PlainPresentationCard {
  static func drawOpsBehindContent(in frame: Rect) -> [DrawOp] {
    let radius = PresentationMetrics.plainCardCornerRadius
    return [
      .blurShadow(
        frame,
        cornerRadius: radius,
        continuous: true,
        offset: Point(x: 0, y: 10),
        blurSigma: 20,
        spread: 0,
        Color(red: 0, green: 0, blue: 0, opacity: 0.25)),
      .fillSquircle(frame, cornerRadius: radius, .white),
      .save,
      .clipRoundedRect(frame, cornerRadius: radius, continuous: true),
    ]
  }

  static func drawOpsOverContent(in frame: Rect) -> [DrawOp] {
    [
      .restore,
      .strokeSquircle(
        frame,
        cornerRadius: PresentationMetrics.plainCardCornerRadius,
        lineWidth: 1,
        Color(red: 0, green: 0, blue: 0, opacity: 0.12)),
    ]
  }
}

// MARK: - Presentation view

/// A view that presents `presentedContent` while `isPresented` is true, as a sheet over the surface or as a popover
/// attached to `content`, and lays `content` out as if nothing were attached to it.
///
/// The presented content is mounted in a node of its own beside `content`, laid out over the whole surface and
/// painted after everything else presented before it. It reads `EnvironmentValues.dismiss`, which dismisses it.
/// The `.sheet(isPresented:onDismiss:content:)` and `.popover(isPresented:attachmentAnchor:arrowEdge:content:)`
/// modifiers make one.
@MainActor
public struct PresentationView<Content: View, PresentedContent: View>: View {
  public var content: Content
  public var isPresented: Binding<Bool>
  public var kind: PresentationKind
  public var onDismiss: (@MainActor () -> Void)?
  public var presentedContent: () -> PresentedContent

  public init(
    content: Content,
    isPresented: Binding<Bool>,
    kind: PresentationKind,
    onDismiss: (@MainActor () -> Void)? = nil,
    @ViewBuilder presentedContent: @escaping () -> PresentedContent
  ) {
    self.content = content
    self.isPresented = isPresented
    self.kind = kind
    self.onDismiss = onDismiss
    self.presentedContent = presentedContent
  }

  public var body: Never {
    fatalError("PortableSwiftUI: PresentationView is reconciled directly by ViewGraph.")
  }
}

extension PresentationView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)

    // Read under observation, so that a binding to an @Observable model marks this node when the model changes.
    let isPresentedNow = graph.evaluateObserved(for: node) { isPresented.wrappedValue }
    if isPresentedNow {
      let presented = presentedContent()
      node.presentationSpec = PresentationNodeSpec(
        kind: kind,
        drawsPlainCard: !bringsPresentationChrome(presented),
        isPresented: isPresented,
        onDismiss: onDismiss)
      var presentedEnvironment = environment
      presentedEnvironment.dismiss = DismissAction(presentation: node, in: graph)
      presentedEnvironment.presentationDepth += 1
      graph.reconcilePresented(presented, of: node, environment: presentedEnvironment)
    } else if let previous = node.presentationSpec {
      // `isPresented` turned false outside the presentation: the content goes as a dismissal takes it.
      node.presentationSpec = nil
      graph.unmountPresented(of: node)
      previous.onDismiss?()
    }
  }
}

/// Whether the content a presentation shows brings the chrome of it, as a `PresentationChromeView` does: itself, or
/// through the views that stand aside for it, as the modifier `.frame(width:)` does, a `Group`, an `if` or an `if let`.
/// The `body` of a view of its own is not read, as it reads no `@State` and no `@Environment` outside the graph.
@MainActor
private func bringsPresentationChrome(_ view: any View) -> Bool {
  if view is any PresentationChromeView { return true }
  for child in wrappingChildren(of: view) where bringsPresentationChrome(child) {
    return true
  }
  return false
}

/// What a node presenting content holds while it presents it, read by the layout, paint, hit-testing, focus and
/// accessibility passes of `ViewGraph`.
@MainActor
internal struct PresentationNodeSpec {
  var kind: PresentationKind
  /// Whether the presentation draws `PlainPresentationCard` around its content, which brings no chrome of its own.
  var drawsPlainCard: Bool
  var isPresented: Binding<Bool>
  var onDismiss: (@MainActor () -> Void)?

  /// The node the presented content is grouped under in the accessibility tree.
  func containerAccessibilityInfo(bounds: Rect) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .group,
      label: kind == .sheet ? "Sheet" : "Popover",
      value: nil,
      bounds: bounds,
      actions: [])
  }
}

/// A presentation that is showing its content: the node presenting it, what it presents, and the root of the content's
/// subtree, whose frame is where the content is laid out over the surface.
@MainActor
internal struct ActivePresentation {
  let node: Node
  let spec: PresentationNodeSpec
  let content: Node

  /// Whether a press at `point` is outside a popover, where it dismisses the popover and nothing else sees it.
  func isPressOutsidePopover(at point: Point) -> Bool {
    if case .popover = spec.kind {
      return !content.frame.contains(point)
    }
    return false
  }

  /// Whether `point` is on the scrim of a sheet, outside its card, where nothing is reached and focus stays as it is.
  func isOnScrim(at point: Point) -> Bool {
    if case .sheet = spec.kind {
      return !content.frame.contains(point)
    }
    return false
  }
}

// MARK: - Item presentations

/// The content a presentation of an item shows, its identity that of the item: another item's content starts anew.
@MainActor
public struct ItemPresentedView<Content: View>: View {
  public var content: Content
  let id: AnyHashable

  public var body: Never {
    fatalError("PortableSwiftUI: ItemPresentedView is reconciled directly by ViewGraph.")
  }
}

extension ItemPresentedView: GraphReconcilable, ContentWrappingView {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .explicitID(id), of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// A presentation that shows `content` for `item` while it is not `nil`, and sets it to `nil` when dismissed.
@MainActor
private func itemPresentation<Base: View, Item: Identifiable, Presented: View>(
  _ base: Base,
  item: Binding<Item?>,
  kind: PresentationKind,
  onDismiss: (@MainActor () -> Void)?,
  content: @escaping (Item) -> Presented
) -> PresentationView<Base, ItemPresentedView<Presented>?> {
  PresentationView(
    content: base,
    isPresented: Binding(
      get: { item.wrappedValue != nil },
      set: { isPresented in
        if !isPresented { item.wrappedValue = nil }
      }),
    kind: kind,
    onDismiss: onDismiss
  ) {
    if let value = item.wrappedValue {
      ItemPresentedView(content: content(value), id: AnyHashable(value.id))
    }
  }
}

// MARK: - Modifiers

extension View {
  /// Presents `content` for `item` as a modal sheet while `item` is not `nil`, as `sheet(isPresented:)` presents its
  /// content; dismissing it sets `item` to `nil`. A change to an item of another `id` shows that item's content, new,
  /// in the sheet that is up, and `onDismiss` does not run.
  public func sheet<Item: Identifiable, SheetContent: View>(
    item: Binding<Item?>,
    onDismiss: (@MainActor () -> Void)? = nil,
    @ViewBuilder content: @escaping (Item) -> SheetContent
  ) -> PresentationView<Self, ItemPresentedView<SheetContent>?> {
    itemPresentation(self, item: item, kind: .sheet, onDismiss: onDismiss, content: content)
  }

  /// Presents `content` for `item` as a popover while `item` is not `nil`, as `popover(isPresented:)` presents its
  /// content; dismissing it sets `item` to `nil`. A change to an item of another `id` shows that item's content, new,
  /// in the popover that is up.
  public func popover<Item: Identifiable, PopoverContent: View>(
    item: Binding<Item?>,
    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    arrowEdge: Edge = .top,
    @ViewBuilder content: @escaping (Item) -> PopoverContent
  ) -> PresentationView<Self, ItemPresentedView<PopoverContent>?> {
    itemPresentation(
      self, item: item,
      kind: .popover(attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge),
      onDismiss: nil, content: content)
  }

  /// Presents `content` as a modal sheet while `isPresented` is true: over a scrim that dims the surface, a card
  /// centered on the surface and held `PresentationMetrics.surfaceInset` inside its edges, as wide and tall as the
  /// content's ideal size where that fits there, else as large as the content measures when proposed that space. A
  /// press outside the card reaches nothing behind the sheet and leaves it presented; `Tab` and `Shift-Tab` move
  /// focus among the sheet's controls alone; Escape that the focused control does not handle, or `dismiss()` read
  /// from the environment, dismisses it.
  ///
  /// The sheet draws `PlainPresentationCard` around the content unless the content is a `PresentationChromeView`,
  /// which draws its own chrome. `onDismiss` runs when the sheet is dismissed, by any of these ways or by
  /// `isPresented` turning false.
  public func sheet<SheetContent: View>(
    isPresented: Binding<Bool>,
    onDismiss: (@MainActor () -> Void)? = nil,
    @ViewBuilder content: @escaping () -> SheetContent
  ) -> PresentationView<Self, SheetContent> {
    PresentationView(
      content: self,
      isPresented: isPresented,
      kind: .sheet,
      onDismiss: onDismiss,
      presentedContent: content)
  }

  /// Presents `content` as a popover while `isPresented` is true, with the arrow on its `arrowEdge`, the top edge by
  /// default: a popover lies on the side of its anchor that its arrow points away from, so one with its arrow on top
  /// lies below the anchor, one with it at the bottom above, one with it on the leading edge after the anchor and one
  /// with it on the trailing edge before it. Where it would leave the surface on that side, it is attached to the
  /// opposite side when it fits there, else moved inside the surface. The anchor is `attachmentAnchor` in the
  /// view's coordinate space: its bounds by default, a rectangle of them, or a point, on which the popover is centered
  /// along its other axis.
  ///
  /// The popover is `PresentationMetrics.popoverSpacing` from its anchor, where `computePopoverFrame` places it, as
  /// wide and tall as the content's ideal size where that fits the surface inset by `PresentationMetrics.surfaceInset`,
  /// else as large as the content measures when proposed that space. A press outside the popover dismisses it and
  /// nothing else sees it; `Tab` and `Shift-Tab` move focus among the popover's controls alone; Escape that the focused
  /// control does not handle, or `dismiss()` read from the environment, dismisses it. To know when it was dismissed,
  /// watch `isPresented` with `onChange(of:_:)`.
  ///
  /// The popover draws `PlainPresentationCard` around the content unless the content is a
  /// `PresentationChromeView`, which draws its own chrome.
  public func popover<PopoverContent: View>(
    isPresented: Binding<Bool>,
    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    arrowEdge: Edge = .top,
    @ViewBuilder content: @escaping () -> PopoverContent
  ) -> PresentationView<Self, PopoverContent> {
    PresentationView(
      content: self,
      isPresented: isPresented,
      kind: .popover(attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge),
      presentedContent: content)
  }
}
