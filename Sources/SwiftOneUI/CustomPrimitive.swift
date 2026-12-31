/// Live interaction and animation snapshot passed to a `CustomPrimitiveView` when emitting `DrawOp`s
/// or computing accessibility metadata.
public struct PrimitiveInteractionState: Hashable, Sendable {
  public var isHovered: Bool
  public var isPressed: Bool
  public var isFocused: Bool
  public var isDisabled: Bool
  public var appearsActive: Bool
  public var animationValues: [AnimationTrackID: Double]

  public init(
    isHovered: Bool = false,
    isPressed: Bool = false,
    isFocused: Bool = false,
    isDisabled: Bool = false,
    appearsActive: Bool = true,
    animationValues: [AnimationTrackID: Double] = [:]
  ) {
    self.isHovered = isHovered
    self.isPressed = isPressed
    self.isFocused = isFocused
    self.isDisabled = isDisabled
    self.appearsActive = appearsActive
    self.animationValues = animationValues
  }
}

/// Platform-neutral keyboard navigation and activation keys dispatched to focused `CustomPrimitiveView` nodes.
public enum PrimitiveKey: Hashable, Sendable {
  case space
  case enter
  case escape
  case tab
  case left
  case right
  case up
  case down
  case home
  case end
}

/// A primitive interactive view that measures, draws, exposes accessibility metadata, and handles
/// pointer and keyboard events directly inside a `ViewGraph`.
@MainActor
public protocol CustomPrimitiveView: View {
  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp]

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo

  var isFocusable: Bool { get }

  func handlePointer(_ action: PointerAction, in frame: Rect)

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool
}

extension CustomPrimitiveView {
  public var isFocusable: Bool { false }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {}

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool { false }

  public var body: Never {
    fatalError("SwiftOneUI: CustomPrimitiveView is a primitive view and has no body.")
  }

  internal func reconcilePrimitive(node: Node, in graph: ViewGraph, environment: EnvironmentValues)
  {
    var slotIndex = 0
    graph.bindDynamicProperties(of: self, to: node, slotIndex: &slotIndex)

    let primitive = self
    let measurer = graph.textMeasurer
    node.layoutSpec = .leaf { proposal in
      primitive.sizeThatFits(proposal, environment: environment, textMeasurer: measurer)
    }
    node.primitiveSpec = PrimitiveNodeSpec(
      isFocusable: primitive.isFocusable,
      draw: { frame, env, interaction in
        primitive.draw(in: frame, environment: env, interaction: interaction)
      },
      accessibility: { frame, env, interaction in
        primitive.accessibility(in: frame, environment: env, interaction: interaction)
      },
      handlePointer: { action, frame in
        primitive.handlePointer(action, in: frame)
      },
      handleKey: { key, shift in
        primitive.handleKey(key, shift: shift)
      })
    node.paintSpec = .primitive
    node.intrinsicAccessibility = primitive.accessibility(
      in: node.frame,
      environment: environment,
      interaction: PrimitiveInteractionState(
        isDisabled: !environment.isEnabled,
        appearsActive: environment.appearsActive))
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

@MainActor
internal struct PrimitiveNodeSpec {
  var isFocusable: Bool
  var draw: @MainActor (Rect, EnvironmentValues, PrimitiveInteractionState) -> [DrawOp]
  var accessibility:
    @MainActor (Rect, EnvironmentValues, PrimitiveInteractionState) -> AccessibilityInfo
  var handlePointer: @MainActor (PointerAction, Rect) -> Void
  var handleKey: @MainActor (PrimitiveKey, Bool) -> Bool
}
