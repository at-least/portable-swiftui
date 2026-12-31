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

/// Modifier flags carried by a `PrimitiveKey` event dispatched to a `CustomPrimitiveView`.
public struct PrimitiveKeyModifiers: OptionSet, Hashable, Sendable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  public static let shift = PrimitiveKeyModifiers(rawValue: 1 << 0)
  public static let control = PrimitiveKeyModifiers(rawValue: 1 << 1)
  public static let option = PrimitiveKeyModifiers(rawValue: 1 << 2)
  public static let command = PrimitiveKeyModifiers(rawValue: 1 << 3)
}

/// Platform-neutral keyboard navigation, editing, and activation keys dispatched to focused
/// `CustomPrimitiveView` nodes.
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
  case backspace
  case delete
  case pageUp
  case pageDown
  case a
  case c
  case v
  case x
  case z
}

/// A primitive interactive view that measures, draws, exposes accessibility metadata, and handles
/// pointer, keyboard, text input, and clipboard events directly inside a `ViewGraph`.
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

  var acceptsTextInput: Bool { get }

  func handlePointer(_ action: PointerAction, in frame: Rect)

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool

  func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool

  func handleTextCommitted(_ text: String) -> Bool

  func handleTextComposing(_ text: String, selection: TextRange?) -> Bool

  func handleClipboardCopy() -> String?

  func handleClipboardCut() -> String?

  func handleClipboardPaste(_ text: String) -> Bool

  func textInputCaretRect(
    in frame: Rect,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Rect?
}

extension CustomPrimitiveView {
  public var isFocusable: Bool { false }

  public var acceptsTextInput: Bool { false }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {}

  public func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool { false }

  public func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    handleKey(key, shift: modifiers.contains(.shift))
  }

  public func handleTextCommitted(_ text: String) -> Bool { false }

  public func handleTextComposing(_ text: String, selection: TextRange?) -> Bool { false }

  public func handleClipboardCopy() -> String? { nil }

  public func handleClipboardCut() -> String? { nil }

  public func handleClipboardPaste(_ text: String) -> Bool { false }

  public func textInputCaretRect(
    in frame: Rect,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Rect? {
    nil
  }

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
      acceptsTextInput: primitive.acceptsTextInput,
      draw: { frame, env, interaction in
        primitive.draw(in: frame, environment: env, interaction: interaction)
      },
      accessibility: { frame, env, interaction in
        primitive.accessibility(in: frame, environment: env, interaction: interaction)
      },
      handlePointer: { action, frame in
        primitive.handlePointer(action, in: frame)
      },
      handleKey: { key, modifiers in
        primitive.handleKey(key, modifiers: modifiers)
      },
      handleTextCommitted: { text in
        primitive.handleTextCommitted(text)
      },
      handleTextComposing: { text, selection in
        primitive.handleTextComposing(text, selection: selection)
      },
      handleClipboardCopy: {
        primitive.handleClipboardCopy()
      },
      handleClipboardCut: {
        primitive.handleClipboardCut()
      },
      handleClipboardPaste: { text in
        primitive.handleClipboardPaste(text)
      },
      textInputCaretRect: { frame, env, textMeasurer in
        primitive.textInputCaretRect(in: frame, environment: env, textMeasurer: textMeasurer)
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
  var acceptsTextInput: Bool
  var draw: @MainActor (Rect, EnvironmentValues, PrimitiveInteractionState) -> [DrawOp]
  var accessibility:
    @MainActor (Rect, EnvironmentValues, PrimitiveInteractionState) -> AccessibilityInfo
  var handlePointer: @MainActor (PointerAction, Rect) -> Void
  var handleKey: @MainActor (PrimitiveKey, PrimitiveKeyModifiers) -> Bool
  var handleTextCommitted: @MainActor (String) -> Bool
  var handleTextComposing: @MainActor (String, TextRange?) -> Bool
  var handleClipboardCopy: @MainActor () -> String?
  var handleClipboardCut: @MainActor () -> String?
  var handleClipboardPaste: @MainActor (String) -> Bool
  var textInputCaretRect: @MainActor (Rect, EnvironmentValues, any TextMeasurer) -> Rect?
}
