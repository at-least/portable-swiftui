// MARK: - Layout Containers

/// A view that arranges its subviews in a vertical line.
@MainActor
public struct VStack<Content: View>: View {
  public var alignment: HorizontalAlignment
  public var spacing: Double?
  public var content: Content

  public init(
    alignment: HorizontalAlignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: VStack is a primitive view and has no body.")
  }
}

extension VStack: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = VStackLayout(alignment: alignment, spacing: spacing)
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: layout, children: children, priority: priority)
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// A view that arranges its subviews in a horizontal line.
@MainActor
public struct HStack<Content: View>: View {
  public var alignment: VerticalAlignment
  public var spacing: Double?
  public var content: Content

  public init(
    alignment: VerticalAlignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.alignment = alignment
    self.spacing = spacing
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: HStack is a primitive view and has no body.")
  }
}

extension HStack: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = HStackLayout(alignment: alignment, spacing: spacing)
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: layout, children: children, priority: priority)
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// A view that overlays its subviews, aligning them in both axes.
@MainActor
public struct ZStack<Content: View>: View {
  public var alignment: Alignment
  public var content: Content

  public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
    self.alignment = alignment
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ZStack is a primitive view and has no body.")
  }
}

extension ZStack: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = ZStackLayout(alignment: alignment)
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: layout, children: children, priority: priority)
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// A flexible space that expands along the major axis of its containing stack, or both axes otherwise.
@MainActor
public struct Spacer: View, Equatable {
  public var minLength: Double?

  public init(minLength: Double? = nil) {
    self.minLength = minLength
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Spacer is a primitive view and has no body.")
  }
}

extension Spacer: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let minLen = minLength
    node.layoutSpec = .layout { _, priority in
      LayoutNode.spacer(minLength: minLen, priority: priority)
    }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A scrollable viewport container clipping its content to its placed bounds.
@MainActor
public struct ScrollView<Content: View>: View {
  public var axes: Axis.Set
  public var content: Content

  public init(_ axes: Axis.Set = .vertical, @ViewBuilder content: () -> Content) {
    self.axes = axes
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ScrollView is a primitive view and has no body.")
  }
}

extension ScrollView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.scrollAxes = axes
    node.layoutSpec = .scroll(axes: axes)
    node.paintSpec = .scrollClip
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

// MARK: - Shapes

/// Corner curve style used by `RoundedRectangle` and `Capsule`.
public enum RoundedCornerStyle: Hashable, Sendable {
  case circular
  case continuous
}

/// A 2D shape that can be laid out, filled, stroked, or used as a clip region.
@MainActor
public protocol Shape: View {
  func sizeThatFits(_ proposal: ProposedViewSize) -> Size
  func fillDrawOps(in rect: Rect, color: Color) -> [DrawOp]
  func strokeDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp]
  /// The ops of a stroke of `lineWidth` lying inside `rect`, as `strokeBorder(_:lineWidth:)` draws it: the shape inset
  /// by half the width and stroked with it, so that the stroke's outer edge is the shape's own. A width that takes all of
  /// `rect` or more fills the shape, and one that is not a positive finite number draws nothing.
  func strokeBorderDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp]
  func clipDrawOp(in rect: Rect) -> DrawOp
}

extension Shape {
  public func sizeThatFits(_ proposal: ProposedViewSize) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 10, height: 10))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Shape is a primitive view and has no body.")
  }

  public func fill(_ color: Color) -> FilledShape<Self> {
    FilledShape(shape: self, color: color)
  }

  public func stroke(_ color: Color, lineWidth: Double = 1) -> StrokedShape<Self> {
    StrokedShape(shape: self, color: color, lineWidth: lineWidth)
  }

  public func strokeBorderDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    guard lineWidth > 0, lineWidth.isFinite else { return [] }
    // A stroke this wide covers the whole shape, and inset by half of it would leave the frame.
    guard lineWidth < min(rect.width, rect.height) else {
      return fillDrawOps(in: rect, color: color)
    }
    return strokeDrawOps(
      in: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), color: color, lineWidth: lineWidth)
  }

  /// A view that strokes this shape with `lineWidth` points of `color` lying inside its frame, the stroke's outer edge
  /// being the shape's own; a `RoundedRectangle`'s corners keep their radius on the outside. The view takes the size the
  /// shape does.
  public func strokeBorder(_ color: Color, lineWidth: Double = 1) -> StrokedShape<Self> {
    StrokedShape(shape: self, color: color, lineWidth: lineWidth, isBorder: true)
  }

  /// A view that fills this shape with what `style` resolves to around the view. A `Color` takes `fill(_:)` above.
  public func fill<S: ShapeStyle>(_ style: S) -> some View {
    ShapeStyleFill(shape: self, style: style)
  }

  /// A view that strokes this shape as `stroke(_:lineWidth:)` does, in what `style` resolves to around the view.
  public func stroke<S: ShapeStyle>(_ style: S, lineWidth: Double = 1) -> some View {
    ShapeStyleStroke(shape: self, style: style, lineWidth: lineWidth, isBorder: false)
  }

  /// A view that strokes this shape as `strokeBorder(_:lineWidth:)` does, in what `style` resolves to around the view.
  public func strokeBorder<S: ShapeStyle>(_ style: S, lineWidth: Double = 1) -> some View {
    ShapeStyleStroke(shape: self, style: style, lineWidth: lineWidth, isBorder: true)
  }
}

/// A shape filled with a solid `Color`.
@MainActor
public struct FilledShape<S: Shape>: View {
  public var shape: S
  public var color: Color

  public init(shape: S, color: Color) {
    self.shape = shape
    self.color = color
  }

  public var body: Never {
    fatalError("PortableSwiftUI: FilledShape is a primitive view and has no body.")
  }
}

extension FilledShape: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self.shape
    let fillColor = self.color
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in shape.fillDrawOps(in: frame, color: fillColor) }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A shape stroked with a solid `Color` and `lineWidth`: centered on the shape's edge, or inside its frame where
/// `isBorder` is true, as `strokeBorder(_:lineWidth:)` draws it.
@MainActor
public struct StrokedShape<S: Shape>: View {
  public var shape: S
  public var color: Color
  public var lineWidth: Double
  public var isBorder: Bool

  public init(shape: S, color: Color, lineWidth: Double, isBorder: Bool = false) {
    self.shape = shape
    self.color = color
    self.lineWidth = lineWidth
    self.isBorder = isBorder
  }

  public var body: Never {
    fatalError("PortableSwiftUI: StrokedShape is a primitive view and has no body.")
  }
}

extension StrokedShape: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self.shape
    let strokeColor = self.color
    let width = self.lineWidth
    let isBorder = self.isBorder
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in
      if isBorder {
        return shape.strokeBorderDrawOps(in: frame, color: strokeColor, lineWidth: width)
      }
      return shape.strokeDrawOps(in: frame, color: strokeColor, lineWidth: width)
    }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A rectangular shape aligned to the frame of the view containing it.
@MainActor
public struct Rectangle: Shape, Hashable, Sendable {
  public init() {}

  public func fillDrawOps(in rect: Rect, color: Color) -> [DrawOp] {
    [.fillRect(rect, color)]
  }

  public func strokeDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    [.strokeRoundedRect(rect, cornerRadius: 0, lineWidth: lineWidth, color)]
  }

  public func clipDrawOp(in rect: Rect) -> DrawOp {
    .clip(rect)
  }
}

extension Rectangle: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self
    let color = environment.foregroundStyle
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in shape.fillDrawOps(in: frame, color: color) }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A rectangular shape with rounded corners (continuous macOS Sequoia squircle by default).
@MainActor
public struct RoundedRectangle: Shape, Hashable, Sendable {
  public var cornerRadius: Double
  public var style: RoundedCornerStyle

  public init(cornerRadius: Double, style: RoundedCornerStyle = .continuous) {
    self.cornerRadius = cornerRadius
    self.style = style
  }

  public func fillDrawOps(in rect: Rect, color: Color) -> [DrawOp] {
    switch style {
    case .continuous: [.fillSquircle(rect, cornerRadius: cornerRadius, color)]
    case .circular: [.fillRoundedRect(rect, cornerRadius: cornerRadius, color)]
    }
  }

  public func strokeDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    switch style {
    case .continuous:
      [.strokeSquircle(rect, cornerRadius: cornerRadius, lineWidth: lineWidth, color)]
    case .circular:
      [.strokeRoundedRect(rect, cornerRadius: cornerRadius, lineWidth: lineWidth, color)]
    }
  }

  /// The inset rectangle keeps its corners' radius on the outside: the inset one's are smaller by the inset.
  public func strokeBorderDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    guard lineWidth > 0, lineWidth.isFinite else { return [] }
    guard lineWidth < min(rect.width, rect.height) else {
      return fillDrawOps(in: rect, color: color)
    }
    let inset = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
    let radius = max(0, cornerRadius - lineWidth / 2)
    switch style {
    case .continuous:
      return [.strokeSquircle(inset, cornerRadius: radius, lineWidth: lineWidth, color)]
    case .circular:
      return [.strokeRoundedRect(inset, cornerRadius: radius, lineWidth: lineWidth, color)]
    }
  }

  public func clipDrawOp(in rect: Rect) -> DrawOp {
    .clipRoundedRect(rect, cornerRadius: cornerRadius, continuous: style == .continuous)
  }
}

extension RoundedRectangle: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self
    let color = environment.foregroundStyle
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in shape.fillDrawOps(in: frame, color: color) }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A pill shape whose corner radius equals half the shorter side of its bounding rectangle.
@MainActor
public struct Capsule: Shape, Hashable, Sendable {
  public var style: RoundedCornerStyle

  public init(style: RoundedCornerStyle = .continuous) {
    self.style = style
  }

  public func fillDrawOps(in rect: Rect, color: Color) -> [DrawOp] {
    let radius = min(rect.width, rect.height) / 2
    switch style {
    case .continuous: return [.fillSquircle(rect, cornerRadius: radius, color)]
    case .circular: return [.fillRoundedRect(rect, cornerRadius: radius, color)]
    }
  }

  public func strokeDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    let radius = min(rect.width, rect.height) / 2
    switch style {
    case .continuous:
      return [.strokeSquircle(rect, cornerRadius: radius, lineWidth: lineWidth, color)]
    case .circular:
      return [.strokeRoundedRect(rect, cornerRadius: radius, lineWidth: lineWidth, color)]
    }
  }

  public func clipDrawOp(in rect: Rect) -> DrawOp {
    let radius = min(rect.width, rect.height) / 2
    return .clipRoundedRect(rect, cornerRadius: radius, continuous: style == .continuous)
  }
}

extension Capsule: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self
    let color = environment.foregroundStyle
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in shape.fillDrawOps(in: frame, color: color) }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// A circle centered on the frame of the view containing it.
@MainActor
public struct Circle: Shape, Hashable, Sendable {
  public init() {}

  public func sizeThatFits(_ proposal: ProposedViewSize) -> Size {
    let w = proposal.width.flatMap { $0.isNaN ? nil : max(0, $0) }
    let h = proposal.height.flatMap { $0.isNaN ? nil : max(0, $0) }
    let side: Double
    switch (w, h) {
    case (let pw?, let ph?):
      if pw.isFinite && ph.isFinite {
        side = min(pw, ph)
      } else if pw.isFinite {
        side = pw
      } else if ph.isFinite {
        side = ph
      } else {
        side = 10
      }
    case (let pw?, nil):
      side = pw.isFinite ? pw : 10
    case (nil, let ph?):
      side = ph.isFinite ? ph : 10
    case (nil, nil):
      side = 10
    }
    return Size(width: side, height: side)
  }

  public func fillDrawOps(in rect: Rect, color: Color) -> [DrawOp] {
    let radius = min(rect.width, rect.height) / 2
    return [.fillRoundedRect(rect, cornerRadius: radius, color)]
  }

  public func strokeDrawOps(in rect: Rect, color: Color, lineWidth: Double) -> [DrawOp] {
    let radius = min(rect.width, rect.height) / 2
    return [.strokeRoundedRect(rect, cornerRadius: radius, lineWidth: lineWidth, color)]
  }

  public func clipDrawOp(in rect: Rect) -> DrawOp {
    let radius = min(rect.width, rect.height) / 2
    return .clipRoundedRect(rect, cornerRadius: radius, continuous: false)
  }
}

extension Circle: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self
    let color = environment.foregroundStyle
    node.layoutSpec = .leaf { proposal in shape.sizeThatFits(proposal) }
    node.paintSpec = .leaf { frame in shape.fillDrawOps(in: frame, color: color) }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

// MARK: - Text & Image

/// A view that displays one or more lines of read-only text styled by `EnvironmentValues`.
@MainActor
public struct Text: View, Equatable {
  public var content: String

  public init(_ content: String) {
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Text is a primitive view and has no body.")
  }
}

extension Text: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let text = content
    let style = environment.font.resolvedTextStyle(
      defaultFamilies: environment.defaultFontFamilies,
      color: environment.foregroundStyle,
      tracking: environment.tracking,
      layout: environment.textLayoutOptions)
    let measurer = graph.textMeasurer
    node.layoutSpec = .leaf { proposal in
      measurer.measure(text, style: style, proposedWidth: proposal.width)
    }
    node.paintSpec = .leaf { frame in
      [.text(text, style, at: Point(x: frame.x, y: frame.y), width: max(frame.width, 1))]
    }
    node.intrinsicAccessibility = AccessibilityInfo(
      role: .staticText,
      label: text,
      value: nil,
      bounds: node.frame,
      actions: [])
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// What an `Image` shows: the pixels of an `ImageBuffer`, or a symbol `SystemIcons` draws.
public enum ImageSource: Hashable, Sendable {
  /// The pixels, `scale` of them in a point.
  case buffer(ImageBuffer, scale: Double)
  /// The symbol of that name, as `Image(systemName:)` names it.
  case systemSymbol(name: String)
}

/// A view that displays an RGBA8888 `ImageBuffer` at its size, or one of the `SystemIcons` symbols.
///
/// A symbol is a square `SystemIcons.defaultSize` (14 pt) on a side under the default body font, and the size of
/// `EnvironmentValues.font` otherwise, drawn in `EnvironmentValues.foregroundStyle`; one of a name that is no symbol
/// draws `SystemIcons.unknownSymbol(in:color:)`. `resizable()` lets either fill the size the view is proposed.
@MainActor
public struct Image: View, Equatable {
  public var source: ImageSource
  public var isResizable: Bool

  public init(_ buffer: ImageBuffer, scale: Double = 1) {
    self.source = .buffer(buffer, scale: max(scale, 0.0001))
    self.isResizable = false
  }

  /// Creates an image of the symbol `systemName`, one of `SystemIcons.supportedNames`, drawn as
  /// `SystemIcons.drawOps(for:in:color:)` draws it; any other name draws its placeholder.
  public init(systemName: String) {
    self.source = .systemSymbol(name: systemName)
    self.isResizable = false
  }

  private init(source: ImageSource, isResizable: Bool) {
    self.source = source
    self.isResizable = isResizable
  }

  /// The pixels the image shows, or `nil` for a symbol.
  public var buffer: ImageBuffer? {
    if case .buffer(let buffer, _) = source { return buffer }
    return nil
  }

  /// How many pixels of the buffer make a point, or 1 for a symbol.
  public var scale: Double {
    if case .buffer(_, let scale) = source { return scale }
    return 1
  }

  /// The name of the symbol the image shows, or `nil` for pixels.
  public var systemName: String? {
    if case .systemSymbol(let name) = source { return name }
    return nil
  }

  public func resizable() -> Image {
    Image(source: source, isResizable: true)
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Image is a primitive view and has no body.")
  }
}

extension Image: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let resizable = isResizable
    let intrinsic: Size
    switch source {
    case .buffer(let buffer, let scale):
      intrinsic = Size(width: Double(buffer.width) / scale, height: Double(buffer.height) / scale)
      node.paintSpec = .leaf { frame in [.image(buffer, in: frame)] }
    case .systemSymbol(let name):
      let side = environment.font == Font.body ? SystemIcons.defaultSize : environment.font.size
      let bounded = side.isFinite ? max(0, side) : 0
      intrinsic = Size(width: bounded, height: bounded)
      let color = environment.foregroundStyle
      node.paintSpec = .leaf { frame in
        SystemIcons.drawOps(for: name, in: frame, color: color)
      }
      node.intrinsicAccessibility = AccessibilityInfo(
        role: .group, label: name, value: nil, bounds: node.frame, actions: [])
    }
    node.layoutSpec = .leaf { proposal in
      guard resizable else { return intrinsic }
      let resolved = proposal.replacingUnspecifiedDimensions(by: intrinsic)
      return Size(width: max(0, resolved.width), height: max(0, resolved.height))
    }
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

// MARK: - Layout, Paint & Interaction Modifier Views

@MainActor
public struct LayoutModifierView<Content: View, L: Layout>: View {
  public var content: Content
  public var layout: L

  public init(content: Content, layout: L) {
    self.content = content
    self.layout = layout
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LayoutModifierView is a primitive view and has no body.")
  }
}

extension LayoutModifierView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = self.layout
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: layout, children: children, priority: priority)
    }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct LayoutPriorityView<Content: View>: View {
  public var content: Content
  public var value: Double

  public init(content: Content, value: Double) {
    self.content = content
    self.value = value
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LayoutPriorityView is a primitive view and has no body.")
  }
}

extension LayoutPriorityView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.layoutPriorityOverride = value
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// A view that sets the layout value `value` for `key` on the layout node its `content` is laid out in, for the
/// layout that lays that node out to read through `LayoutSubview`. It is laid out as its content is: a `Group` or a
/// modifier between the two changes nothing, and the value reaches no layout inside the content.
///
/// Where two set a value for one key, the one applied outermost wins.
@MainActor
public struct LayoutValueView<Content: View, Key: LayoutValueKey>: View {
  public var content: Content
  public var key: Key.Type
  public var value: Key.Value

  public init(content: Content, key: Key.Type, value: Key.Value) {
    self.content = content
    self.key = key
    self.value = value
  }

  public var body: Never {
    fatalError("PortableSwiftUI: LayoutValueView is a primitive view and has no body.")
  }
}

extension LayoutValueView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var values = LayoutValues()
    values[key] = value
    node.layoutValuesOverride = values
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct BackgroundView<Content: View, Background: View>: View {
  public var content: Content
  public var background: Background
  public var alignment: Alignment

  public init(content: Content, background: Background, alignment: Alignment) {
    self.content = content
    self.background = background
    self.alignment = alignment
  }

  public var body: Never {
    fatalError("PortableSwiftUI: BackgroundView is a primitive view and has no body.")
  }
}

extension BackgroundView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = BackgroundLayout(alignment: alignment)
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: layout, children: children, priority: priority)
    }
    node.paintSpec = .backgroundContainer
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .tupleIndex(0), of: node, environment: environment, activeKeys: &activeKeys)
    graph.reconcileChild(
      background, at: .tupleIndex(1), of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct OverlayView<Content: View, Overlay: View>: View {
  public var content: Content
  public var overlay: Overlay
  public var alignment: Alignment

  public init(content: Content, overlay: Overlay, alignment: Alignment) {
    self.content = content
    self.overlay = overlay
    self.alignment = alignment
  }

  public var body: Never {
    fatalError("PortableSwiftUI: OverlayView is a primitive view and has no body.")
  }
}

extension OverlayView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let layout = OverlayLayout(alignment: alignment)
    node.layoutSpec = .layout { children, priority in
      LayoutNode(layout: layout, children: children, priority: priority)
    }
    node.paintSpec = .overlayContainer
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .tupleIndex(0), of: node, environment: environment, activeKeys: &activeKeys)
    graph.reconcileChild(
      overlay, at: .tupleIndex(1), of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct OpacityView<Content: View>: View {
  public var content: Content
  public var opacity: Double

  public init(content: Content, opacity: Double) {
    self.content = content
    self.opacity = opacity
  }

  public var body: Never {
    fatalError("PortableSwiftUI: OpacityView is a primitive view and has no body.")
  }
}

extension OpacityView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.setAnimatedValue(.opacity, to: opacity, of: node)
    node.paintSpec = .opacity
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct ClipRectView<Content: View>: View {
  public var content: Content

  public init(content: Content) {
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ClipRectView is a primitive view and has no body.")
  }
}

extension ClipRectView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.paintSpec = .clipRect
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct ClipShapeView<Content: View, S: Shape>: View {
  public var content: Content
  public var shape: S

  public init(content: Content, shape: S) {
    self.content = content
    self.shape = shape
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ClipShapeView is a primitive view and has no body.")
  }
}

extension ClipShapeView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    let shape = self.shape
    node.paintSpec = .clipShape { frame in shape.clipDrawOp(in: frame) }
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct ShadowView<Content: View>: View {
  public var content: Content
  public var color: Color
  /// The Gaussian's standard deviation in points, which `DrawOp.blurShadow` is drawn with: the `radius` of
  /// `View.shadow(color:radius:x:y:)` is taken as the sigma itself, not halved.
  public var radius: Double
  public var x: Double
  public var y: Double

  public init(content: Content, color: Color, radius: Double, x: Double, y: Double) {
    self.content = content
    self.color = color
    self.radius = radius
    self.x = x
    self.y = y
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ShadowView is a primitive view and has no body.")
  }
}

extension ShadowView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.paintSpec = .shadow(color: color, radius: radius, x: x, y: y)
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

@MainActor
public struct TapGestureView<Content: View>: View {
  public var content: Content
  public var action: @MainActor () -> Void

  public init(content: Content, action: @escaping @MainActor () -> Void) {
    self.content = content
    self.action = action
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TapGestureView is a primitive view and has no body.")
  }
}

extension TapGestureView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.tapAction = action
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: environment, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

/// Where a view with `onSecondaryClick` is pressed with the secondary pointer button: the one
/// place in the three coordinate spaces a view may want it in.
public struct SecondaryClickPlaces: Hashable, Sendable {
  /// In the coordinate space of the surface, as the pointer event gives it.
  public var surfacePoint: Point
  /// In the coordinate space the view is laid out in: the one a control is given the places it is pressed at.
  public var layoutPoint: Point
  /// In the view's own space, from the origin of its frame, whatever `.offset` and `.scaleEffect` inside draw the view
  /// elsewhere.
  public var viewLocalPoint: Point

  public init(surfacePoint: Point, layoutPoint: Point, viewLocalPoint: Point) {
    self.surfacePoint = surfacePoint
    self.layoutPoint = layoutPoint
    self.viewLocalPoint = viewLocalPoint
  }
}

/// A view that runs `action` with the places at which the secondary pointer button is pressed on what it stands aside
/// for, wherever a view inside takes the press as its own: a control, or a view with `.onTapGesture`. It lays its
/// `content` out as the content is, draws nothing, and is nothing to assistive technology.
@MainActor
public struct SecondaryClickView<Content: View>: View {
  public var content: Content
  public var action: @MainActor (SecondaryClickPlaces) -> Void

  public init(
    content: Content, action: @escaping @MainActor (SecondaryClickPlaces) -> Void
  ) {
    self.content = content
    self.action = action
  }

  public var body: Never {
    fatalError("PortableSwiftUI: SecondaryClickView is a primitive view and has no body.")
  }
}

extension SecondaryClickView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.secondaryClickAction = action
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// A view that runs `action` with whether the pointer is over what it stands aside for: `true` as it comes over it and
/// `false` as it leaves, in a move, a press or a release elsewhere, on leaving the surface, and when the view goes away
/// or is no longer under the pointer. A control or a view with `.onTapGesture` inside, the frontmost view taking the
/// press, hides nothing from it, and `.onHover` modifiers nested one in another each report the pointer over their own
/// view. It lays its `content` out as the content is, draws nothing, and is nothing to assistive technology.
@MainActor
public struct HoverView<Content: View>: View {
  public var content: Content
  public var action: @MainActor (Bool) -> Void

  public init(content: Content, action: @escaping @MainActor (Bool) -> Void) {
    self.content = content
    self.action = action
  }

  public var body: Never {
    fatalError("PortableSwiftUI: HoverView is a primitive view and has no body.")
  }
}

extension HoverView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.hoverAction = action
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// A view that says whether what it stands aside for, and all that is inside it, takes pointer presses and hover, as
/// `allowsHitTesting(_:)` does. It lays its `content` out and draws it as the content is, and is nothing to assistive
/// technology.
@MainActor
public struct HitTestingView<Content: View>: View {
  public var content: Content
  public var isEnabled: Bool

  public init(content: Content, isEnabled: Bool) {
    self.content = content
    self.isEnabled = isEnabled
  }

  public var body: Never {
    fatalError("PortableSwiftUI: HitTestingView is a primitive view and has no body.")
  }
}

extension HitTestingView: ContentWrappingView {}

extension HitTestingView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    node.allowsHitTesting = isEnabled
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

/// A view that says `shape` is where what it stands aside for is pressed and hovered, as `contentShape(_:)` does. The
/// region a view is pressed and hovered in is its frame, whatever is drawn in it, so the shape changes nothing: it is
/// taken so that SwiftUI code reads alike, and a shape other than its frame's rectangle, as a circle's corners, is not
/// told apart. It lays its `content` out and draws it as the content is.
@MainActor
public struct ContentShapeView<Content: View, S: Shape>: View {
  public var content: Content
  public var shape: S

  public init(content: Content, shape: S) {
    self.content = content
    self.shape = shape
  }

  public var body: Never {
    fatalError("PortableSwiftUI: ContentShapeView is a primitive view and has no body.")
  }
}

extension ContentShapeView: ContentWrappingView {}

extension ContentShapeView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    graph.reconcileOnlyChild(content, of: node, environment: environment)
  }
}

// MARK: - Button Role & Submission

/// What a `Button` is for, beyond its label: a destructive one is one the user may regret pressing, and a cancel one
/// closes what it is in with no change. The role tells a button's look apart from its label's; what it does stays
/// with its action.
public struct ButtonRole: Equatable, Hashable, Sendable {
  private let kind: Kind

  private enum Kind: Hashable, Sendable {
    case destructive
    case cancel
  }

  /// A button whose action the user may regret: it deletes or otherwise changes something for good.
  public static let destructive = ButtonRole(kind: .destructive)

  /// A button that closes what it is in with no change.
  public static let cancel = ButtonRole(kind: .cancel)
}

/// The kinds of user input that submit the content of a view, which `onSubmit(of:_:)` names to run its action on.
public struct SubmitTriggers: OptionSet, Hashable, Sendable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  /// The user pressed Return while editing a text field or a secure field.
  public static let text = SubmitTriggers(rawValue: 1)

  /// The user pressed Return while editing a search field.
  public static let search = SubmitTriggers(rawValue: 1 << 1)
}

/// The `onSubmit` handlers that enclose the view reading it from `EnvironmentValues.submitAction`, which a control
/// runs by `EnvironmentValues.invokeSubmit(for:)` when the user submits it: the handler of the innermost modifier
/// that takes the trigger first, then each one around it that takes it.
///
/// Two actions are equal when they hold the handlers of the same nodes, so a content whose environment holds the
/// action is not rebuilt each time a node around it is reconciled again.
@MainActor
public struct SubmitAction: Equatable {
  private struct Handler {
    let triggers: SubmitTriggers
    let action: @MainActor () -> Void
  }

  /// The node of the `onSubmit(of:_:)` whose handler each of `handlers` holds, which is all `==` reads.
  private nonisolated let nodeIDs: [ObjectIdentifier]

  /// Innermost first.
  private let handlers: [Handler]

  /// The action that runs nothing: the one a view that no `onSubmit(of:_:)` encloses reads.
  init() {
    nodeIDs = []
    handlers = []
  }

  /// The action of the `onSubmit(of:_:)` on `node`, whose handler runs before the ones of `outer` that take the
  /// trigger.
  init(
    node: Node,
    triggers: SubmitTriggers,
    action: @escaping @MainActor () -> Void,
    over outer: SubmitAction
  ) {
    nodeIDs = [ObjectIdentifier(node)] + outer.nodeIDs
    handlers = [Handler(triggers: triggers, action: action)] + outer.handlers
  }

  /// Runs the handlers that take `trigger`, the innermost first.
  func invoke(for trigger: SubmitTriggers) {
    for handler in handlers where handler.triggers.contains(trigger) {
      handler.action()
    }
  }

  public nonisolated static func == (lhs: SubmitAction, rhs: SubmitAction) -> Bool {
    lhs.nodeIDs == rhs.nodeIDs
  }
}

private struct SubmitKey: EnvironmentKey {
  static let defaultValue = SubmitAction()
}

extension EnvironmentValues {
  /// The `onSubmit(of:_:)` handlers enclosing the view that reads it, innermost first; the innermost is the one the
  /// view is placed straight into. A control inside the view runs them by `invokeSubmit(for:)`.
  public var submitAction: SubmitAction {
    get { self[SubmitKey.self] }
    set { self[SubmitKey.self] = newValue }
  }

  /// Runs the `onSubmit(of:_:)` handlers enclosing the view, the innermost first, that take `trigger`. A text field
  /// and a secure field submit with `.text`; a search field with `.search`. Outside any `onSubmit(of:_:)` it runs
  /// nothing.
  public func invokeSubmit(for trigger: SubmitTriggers) {
    submitAction.invoke(for: trigger)
  }
}

/// A view that runs `action` when a control inside its `content` submits with one of `triggers`, as a text field does
/// when the user presses Return, and passes the handler on to the content's environment for the controls inside it
/// to run by `EnvironmentValues.invokeSubmit(for:)`.
///
/// Where `onSubmit(of:_:)` modifiers are nested, the handler of the innermost runs first, then the handler of each
/// one around it whose triggers hold the one the control submitted with. A view inside that is skipped, as equal
/// to what it was built as, keeps the handlers of its last build, as it keeps the rest of its environment.
@MainActor
public struct OnSubmitView<Content: View>: View {
  public var content: Content
  public var triggers: SubmitTriggers
  public var action: @MainActor () -> Void

  public init(
    content: Content,
    triggers: SubmitTriggers,
    action: @escaping @MainActor () -> Void
  ) {
    self.content = content
    self.triggers = triggers
    self.action = action
  }

  public var body: Never {
    fatalError("PortableSwiftUI: OnSubmitView is a primitive view and has no body.")
  }
}

extension OnSubmitView: GraphReconcilable {
  internal func reconcile(node: Node, in graph: ViewGraph, environment: EnvironmentValues) {
    var updated = environment
    updated.submitAction = SubmitAction(
      node: node, triggers: triggers, action: action, over: environment.submitAction)
    var activeKeys: [ChildSlotKey] = []
    graph.reconcileChild(
      content, at: .single, of: node, environment: updated, activeKeys: &activeKeys)
    graph.finalizeChildren(of: node, activeKeys: activeKeys)
  }
}

// MARK: - View Modifiers

extension View {
  public func padding(_ insets: EdgeInsets) -> LayoutModifierView<Self, PaddingLayout> {
    LayoutModifierView(content: self, layout: PaddingLayout(insets: insets))
  }

  public func padding(
    _ edges: Edge.Set = .all,
    _ length: Double = PaddingLayout.defaultPadding
  ) -> LayoutModifierView<Self, PaddingLayout> {
    LayoutModifierView(content: self, layout: PaddingLayout(edges, length))
  }

  public func padding(_ length: Double) -> LayoutModifierView<Self, PaddingLayout> {
    LayoutModifierView(content: self, layout: PaddingLayout(.all, length))
  }

  public func frame(
    width: Double? = nil,
    height: Double? = nil,
    alignment: Alignment = .center
  ) -> LayoutModifierView<Self, FrameLayout> {
    LayoutModifierView(
      content: self,
      layout: FrameLayout(width: width, height: height, alignment: alignment))
  }

  public func frame(
    minWidth: Double? = nil,
    idealWidth: Double? = nil,
    maxWidth: Double? = nil,
    minHeight: Double? = nil,
    idealHeight: Double? = nil,
    maxHeight: Double? = nil,
    alignment: Alignment = .center
  ) -> LayoutModifierView<Self, FrameLayout> {
    LayoutModifierView(
      content: self,
      layout: FrameLayout(
        minWidth: minWidth,
        idealWidth: idealWidth,
        maxWidth: maxWidth,
        minHeight: minHeight,
        idealHeight: idealHeight,
        maxHeight: maxHeight,
        alignment: alignment))
  }

  public func fixedSize(
    horizontal: Bool = true,
    vertical: Bool = true
  ) -> LayoutModifierView<Self, FixedSizeLayout> {
    LayoutModifierView(
      content: self,
      layout: FixedSizeLayout(horizontal: horizontal, vertical: vertical))
  }

  /// Scales this view to `aspectRatio`, its width over its height, within the size it is proposed: `.fit` makes the view
  /// as large as the proposal holds, leaving the rest to the views around it; `.fill` makes the view the proposal's size
  /// and the content cover it, overflowing evenly on both sides where it must, as `clipped()` cuts off. Where
  /// `aspectRatio` is `nil`, the content's own ideal width over height is taken.
  public func aspectRatio(
    _ aspectRatio: Double? = nil, contentMode: ContentMode
  ) -> LayoutModifierView<Self, AspectRatioLayout> {
    LayoutModifierView(
      content: self,
      layout: AspectRatioLayout(aspectRatio: aspectRatio, contentMode: contentMode))
  }

  /// Places this view's center at `(x, y)` of the space it is proposed, which the view takes all of: the view fills what
  /// it is proposed and its content is centered at the point, whatever size the content takes.
  public func position(x: Double, y: Double) -> LayoutModifierView<Self, PositionLayout> {
    LayoutModifierView(content: self, layout: PositionLayout(x: x, y: y))
  }

  public func layoutPriority(_ value: Double) -> LayoutPriorityView<Self> {
    LayoutPriorityView(content: self, value: value)
  }

  /// Sets `value` for `key` on this view, for the layout that lays this view out to read through `LayoutSubview`:
  /// as `HStack { Color.red.layoutValue(key: K.self, value: 3) }` is read by the `HStack`'s layout.
  ///
  /// The value reaches the layout node this view is laid out in through the groups and modifiers between them, and
  /// no layout inside this view. Where this view sets it and so does one around it, the one around it wins.
  public func layoutValue<K: LayoutValueKey>(key: K.Type, value: K.Value) -> some View {
    LayoutValueView(content: self, key: key, value: value)
  }

  public func background<Background: View>(
    alignment: Alignment = .center,
    @ViewBuilder content: () -> Background
  ) -> BackgroundView<Self, Background> {
    BackgroundView(content: self, background: content(), alignment: alignment)
  }

  public func background(_ color: Color) -> BackgroundView<Self, Color> {
    BackgroundView(content: self, background: color, alignment: .center)
  }

  /// Paints `shape` behind this view, filled with `style`, covering the view's frame as `background(_:)` does: the shape
  /// is proposed the view's size, and the color is the one `style` resolves to in the environment here, so that `.tint`
  /// is the tint set around the view.
  public func background<S: ShapeStyle, Sh: Shape>(
    _ style: S, in shape: Sh
  ) -> some View {
    BackgroundView(
      content: self, background: ShapeStyleFill(shape: shape, style: style), alignment: .center)
  }

  public func overlay<Overlay: View>(
    alignment: Alignment = .center,
    @ViewBuilder content: () -> Overlay
  ) -> OverlayView<Self, Overlay> {
    OverlayView(content: self, overlay: content(), alignment: alignment)
  }

  public func opacity(_ opacity: Double) -> OpacityView<Self> {
    OpacityView(content: self, opacity: opacity)
  }

  public func clipped() -> ClipRectView<Self> {
    ClipRectView(content: self)
  }

  public func clipShape<S: Shape>(_ shape: S) -> ClipShapeView<Self, S> {
    ClipShapeView(content: self, shape: shape)
  }

  /// A Gaussian blur shadow of `content`, offset by `(x, y)` points and drawn with a standard deviation of `radius`
  /// points: the radius is the sigma itself, as `DrawOp.blurShadow` says, not halved as a blur radius often is.
  public func shadow(
    color: Color = Color(red: 0, green: 0, blue: 0, opacity: 0.33),
    radius: Double,
    x: Double = 0,
    y: Double = 0
  ) -> ShadowView<Self> {
    ShadowView(content: self, color: color, radius: radius, x: x, y: y)
  }

  public func onTapGesture(
    perform action: @escaping @MainActor () -> Void
  ) -> TapGestureView<Self> {
    TapGestureView(content: self, action: action)
  }

  /// Runs `action` with the places at which the secondary pointer button is pressed on this view, in the coordinate
  /// spaces `SecondaryClickPlaces` names. The press reaches it wherever a control or a view with `.onTapGesture` inside
  /// takes the press as its own, and the frontmost of the views with one around a press takes it alone.
  public func onSecondaryClick(
    _ action: @escaping @MainActor (SecondaryClickPlaces) -> Void
  ) -> SecondaryClickView<Self> {
    SecondaryClickView(content: self, action: action)
  }

  /// Runs `action` with `true` as the pointer comes over this view and `false` as it leaves it: in a move, a press or a
  /// release, on leaving the surface, and when the view goes away or is no longer under the pointer. A control or a
  /// view with `.onTapGesture` inside, the frontmost view taking the press, hides nothing from it, and `.onHover`
  /// modifiers nested one in another each report the pointer over their own view, the outermost told first as it comes
  /// and last as it leaves. A disabled view, and the part of a view a clip takes off, are not hovered.
  public func onHover(perform action: @escaping @MainActor (Bool) -> Void) -> HoverView<Self> {
    HoverView(content: self, action: action)
  }

  /// Says whether this view and all that is inside it take pointer presses and hover: a tap gesture, a secondary click
  /// and a hover in a view that takes none are told nothing, and the press or the hover goes to what is behind it. It
  /// lays the view out, draws it and reads it to assistive technology as without it.
  public func allowsHitTesting(_ enabled: Bool) -> HitTestingView<Self> {
    HitTestingView(content: self, isEnabled: enabled)
  }

  /// Says `shape` is where this view is pressed and hovered, for `onTapGesture`, `onSecondaryClick` and `onHover`. The
  /// region is the view's frame, as it is without it, so a transparent container is pressed and hovered across its
  /// whole frame; the shape's own outline, a circle's corners apart from its frame, is not told apart.
  public func contentShape<S: Shape>(_ shape: S) -> ContentShapeView<Self, S> {
    ContentShapeView(content: self, shape: shape)
  }

  /// Runs `action` when a control inside this view submits with one of `triggers`: a text field, a secure field or a
  /// search field does when the user presses Return, a search field submitting on `.search` alone. `triggers` is
  /// `.text` by default.
  ///
  /// Where `onSubmit(of:_:)` modifiers are nested, the innermost handler runs first, then the handler of each one
  /// around it whose triggers hold the one the control submitted with.
  public func onSubmit(
    of triggers: SubmitTriggers = .text,
    _ action: @escaping @MainActor () -> Void
  ) -> OnSubmitView<Self> {
    OnSubmitView(content: self, triggers: triggers, action: action)
  }
}
