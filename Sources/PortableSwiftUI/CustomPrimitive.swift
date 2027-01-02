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

  /// What the input method is told this input is for. A `.password` input has its surrounding text kept from the
  /// input method whatever `textInputSurroundingText()` returns.
  var textInputPurpose: TextInputPurpose { get }

  /// Draws as `draw(in:environment:interaction:)` does, with `textMeasurer`, the one of the graph, for a primitive that
  /// lays text out as it draws. One that does overrides this alone; the other is then not called.
  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp]

  /// Is read as `accessibility(in:environment:interaction:)` is, with `textMeasurer`, the one of the graph, for a
  /// primitive that lays text out as it is read. One that does overrides this alone; the other is then not called.
  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo

  /// The text around the caret for the input method, or `nil` to give it none. Read each time the session is synced.
  func textInputSurroundingText() -> TextInputSurroundingText?

  /// Counts the times this input ended the input method's composition itself; a change makes the platform reset the
  /// input method. Read each time the session is synced.
  var textInputResetToken: UInt64 { get }

  /// Deletes what the input method asks for around the selection: `beforeUTF8` bytes before it and `afterUTF8` bytes
  /// after it. Returns whether anything was deleted.
  func handleDeleteSurroundingText(beforeUTF8: Int, afterUTF8: Int) -> Bool

  /// Tells this input that it is no longer the one the input method is attached to: focus moved elsewhere, or the window
  /// went inactive. A composition it was showing is one the input method has dropped.
  func handleTextInputEnded()

  /// Starts, keeps and cancels the animation tracks this primitive owns, as a spinner's phase or a pulse, which `draw`
  /// and `accessibility` read from `PrimitiveInteractionState.animationValues`. Called each time the graph reconciles
  /// this primitive, and in no other case. A track runs until it ends, until it is cancelled, or until the node is
  /// unmounted, which cancels every track the primitive started.
  func reconcileAnimations(in context: PrimitiveAnimationContext)
}

extension CustomPrimitiveView {
  public var isFocusable: Bool { false }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp] {
    draw(in: frame, environment: environment, interaction: interaction)
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo {
    accessibility(in: frame, environment: environment, interaction: interaction)
  }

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

  public var textInputPurpose: TextInputPurpose { .normal }

  public func textInputSurroundingText() -> TextInputSurroundingText? { nil }

  public var textInputResetToken: UInt64 { 0 }

  public func handleDeleteSurroundingText(beforeUTF8: Int, afterUTF8: Int) -> Bool { false }

  public func handleTextInputEnded() {}

  public func reconcileAnimations(in context: PrimitiveAnimationContext) {}

  public var body: Never {
    fatalError("PortableSwiftUI: CustomPrimitiveView is a primitive view and has no body.")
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
      draw: { frame, env, interaction, textMeasurer in
        primitive.draw(
          in: frame, environment: env, interaction: interaction, textMeasurer: textMeasurer)
      },
      accessibility: { frame, env, interaction, textMeasurer in
        primitive.accessibility(
          in: frame, environment: env, interaction: interaction, textMeasurer: textMeasurer)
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
      },
      textInputPurpose: primitive.textInputPurpose,
      textInputSurroundingText: {
        primitive.textInputSurroundingText()
      },
      textInputResetToken: {
        // Read through the view's @State, as handleKey and handlePointer do: the count is taken between two reconciles
        // of this node, and the host syncs the session before the next one.
        primitive.textInputResetToken
      },
      handleDeleteSurroundingText: { beforeUTF8, afterUTF8 in
        primitive.handleDeleteSurroundingText(beforeUTF8: beforeUTF8, afterUTF8: afterUTF8)
      },
      handleTextInputEnded: {
        primitive.handleTextInputEnded()
      })
    node.paintSpec = .primitive
    primitive.reconcileAnimations(in: PrimitiveAnimationContext(node: node, graph: graph))
    node.intrinsicAccessibility = primitive.accessibility(
      in: node.frame,
      environment: environment,
      interaction: PrimitiveInteractionState(
        isDisabled: !environment.isEnabled,
        appearsActive: environment.appearsActive),
      textMeasurer: measurer)
    graph.finalizeChildren(of: node, activeKeys: [])
  }
}

/// What a `CustomPrimitiveView` starts, reads and cancels the animation tracks of its own node by, in
/// `reconcileAnimations(in:)`: as the phase of a spinner, or a pulse a control gives. The tracks are the surface's, ticked
/// by `ViewGraph.tickAnimations(surface:at:)` with every other, and belong to the primitive's node alone. `draw` and
/// `accessibility` read each value from `PrimitiveInteractionState.animationValues` under `AnimationTrackID(key)`, over
/// a track of the surface of the same ID. The unmount of the node cancels them.
@MainActor
public struct PrimitiveAnimationContext {
  let node: Node
  let graph: ViewGraph

  /// Starts the track `key` from `from` to `to` with `animation`, in place of one the node has for `key`, at the time of
  /// the last tick and at the next one where the surface is at rest. A track of `key` that runs from `from` to `to` with
  /// `animation` already is left to go on, so that a `reconcileAnimations(in:)` that starts the same track at each
  /// reconcile does not start it over; one to start over is cancelled first.
  public func start(key: String, from: Double, to: Double, animation: Animation) {
    graph.startPrimitiveAnimation(key, of: node, from: from, to: to, animation: animation)
  }

  /// Ends the track `key` wherever it is and takes its value away: `value(for:)` is `nil` after.
  public func cancel(key: String) {
    graph.cancelPrimitiveAnimation(key, of: node)
  }

  /// The value of the track `key` at its last tick: the one it starts from before its first, and its target where it has
  /// ended. `nil` where the node has none, as before the first start and after a cancel.
  public func value(for key: String) -> Double? {
    graph.surfaces[node.surfaceID]?.animationValues[
      graph.primitiveAnimationTrackID(key, of: node)]
  }
}

@MainActor
internal struct PrimitiveNodeSpec {
  var isFocusable: Bool
  var acceptsTextInput: Bool
  /// Draws the primitive, given the graph's text measurer.
  var draw:
    @MainActor (Rect, EnvironmentValues, PrimitiveInteractionState, any TextMeasurer) -> [DrawOp]
  /// Reads the primitive's accessibility, given the graph's text measurer.
  var accessibility:
    @MainActor (Rect, EnvironmentValues, PrimitiveInteractionState, any TextMeasurer) ->
      AccessibilityInfo
  var handlePointer: @MainActor (PointerAction, Rect) -> Void
  var handleKey: @MainActor (PrimitiveKey, PrimitiveKeyModifiers) -> Bool
  var handleTextCommitted: @MainActor (String) -> Bool
  var handleTextComposing: @MainActor (String, TextRange?) -> Bool
  var handleClipboardCopy: @MainActor () -> String?
  var handleClipboardCut: @MainActor () -> String?
  var handleClipboardPaste: @MainActor (String) -> Bool
  var textInputCaretRect: @MainActor (Rect, EnvironmentValues, any TextMeasurer) -> Rect?
  var textInputPurpose: TextInputPurpose
  var textInputSurroundingText: @MainActor () -> TextInputSurroundingText?
  var textInputResetToken: @MainActor () -> UInt64
  var handleDeleteSurroundingText: @MainActor (Int, Int) -> Bool
  var handleTextInputEnded: @MainActor () -> Void
}
