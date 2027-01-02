/// How each line of a text laid out in a width is placed across it, as `multilineTextAlignment(_:)` sets it.
public enum TextAlignment: Hashable, Sendable {
  case leading
  case center
  case trailing
}

extension Text {
  /// Where the ellipsis stands on a line a `lineLimit(_:)` cut off.
  public enum TruncationMode: Hashable, Sendable {
    case head
    case middle
    case tail
  }
}

/// Whether the `Text` views in a view may be selected, as `textSelection(_:)` sets it.
public enum TextSelectionAbility: Hashable, Sendable {
  case enabled
  case disabled
}

/// What the text modifiers of `EnvironmentValues` say of how a `Text` is laid out and drawn, read together where a
/// `Text` is.
internal struct TextLayoutOptions: Hashable, Sendable {
  var lineLimit: Int?
  var reservesLineLimitSpace: Bool
  var lineSpacing: Double
  var truncationMode: Text.TruncationMode
  var alignment: TextAlignment
  var design: Font.Design
  var monospacedDigit: Bool
}

private struct LineLimitKey: EnvironmentKey {
  static let defaultValue: Int? = nil
}

private struct ReservesLineLimitSpaceKey: EnvironmentKey {
  static let defaultValue = false
}

private struct LineSpacingKey: EnvironmentKey {
  static let defaultValue: Double = 0
}

private struct TruncationModeKey: EnvironmentKey {
  static let defaultValue = Text.TruncationMode.tail
}

private struct MultilineTextAlignmentKey: EnvironmentKey {
  static let defaultValue = TextAlignment.leading
}

private struct TextSelectionKey: EnvironmentKey {
  static let defaultValue = TextSelectionAbility.disabled
}

private struct FontDesignKey: EnvironmentKey {
  static let defaultValue = Font.Design.default
}

private struct MonospacedDigitKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// The most lines a `Text` in this subtree is laid out in, as `lineLimit(_:)` sets it; `nil` for as many as it takes.
  public var lineLimit: Int? {
    get { self[LineLimitKey.self] }
    set { self[LineLimitKey.self] = newValue }
  }

  /// Whether a `Text` in this subtree takes the height of `lineLimit` lines where it has fewer, as
  /// `lineLimit(_:reservesSpace:)` sets it.
  public var reservesLineLimitSpace: Bool {
    get { self[ReservesLineLimitSpaceKey.self] }
    set { self[ReservesLineLimitSpaceKey.self] = newValue }
  }

  /// The extra space, in points, between two lines a `Text` in this subtree is wrapped into, as `lineSpacing(_:)` sets it.
  public var lineSpacing: Double {
    get { self[LineSpacingKey.self] }
    set { self[LineSpacingKey.self] = newValue }
  }

  /// Where the ellipsis stands on a line cut off by `lineLimit`, as `truncationMode(_:)` sets it.
  public var truncationMode: Text.TruncationMode {
    get { self[TruncationModeKey.self] }
    set { self[TruncationModeKey.self] = newValue }
  }

  /// How each line of a `Text` in this subtree is placed across its width, as `multilineTextAlignment(_:)` sets it.
  public var multilineTextAlignment: TextAlignment {
    get { self[MultilineTextAlignmentKey.self] }
    set { self[MultilineTextAlignmentKey.self] = newValue }
  }

  /// Whether the `Text` views in this subtree may be selected, as `textSelection(_:)` sets it. No view or renderer reads
  /// it yet, so no `Text` can be selected whatever it says.
  public var textSelection: TextSelectionAbility {
    get { self[TextSelectionKey.self] }
    set { self[TextSelectionKey.self] = newValue }
  }

  /// The design the `font` of this subtree is drawn in where `monospaced(_:)` set it, `.default` where none did; the
  /// size, the weight and the family of the font stay its own.
  public var fontDesign: Font.Design {
    get { self[FontDesignKey.self] }
    set { self[FontDesignKey.self] = newValue }
  }

  /// Whether the `Text` views in this subtree draw their digits each as wide as the others, as `monospacedDigit()` set
  /// it.
  public var monospacedDigit: Bool {
    get { self[MonospacedDigitKey.self] }
    set { self[MonospacedDigitKey.self] = newValue }
  }

  /// How a `Text` under these values is laid out and drawn.
  internal var textLayoutOptions: TextLayoutOptions {
    TextLayoutOptions(
      lineLimit: lineLimit,
      reservesLineLimitSpace: reservesLineLimitSpace,
      lineSpacing: lineSpacing,
      truncationMode: truncationMode,
      alignment: multilineTextAlignment,
      design: fontDesign,
      monospacedDigit: monospacedDigit)
  }
}

extension View {
  /// Lays the `Text` views in this view out in `number` lines at most, a line cut off ending in an ellipsis where
  /// `truncationMode(_:)` says; `nil` is as many lines as it takes. `reservesSpace` has a text take the height of
  /// `number` lines where it has fewer, so that the views around it stay put as its lines come and go.
  public func lineLimit(_ number: Int?, reservesSpace: Bool = false)
    -> EnvironmentModifierView<Self>
  {
    EnvironmentModifierView(content: self) { values in
      values.lineLimit = number
      values.reservesLineLimitSpace = reservesSpace
    }
  }

  /// Says where the ellipsis stands on a line a `lineLimit(_:)` cut off.
  public func truncationMode(_ mode: Text.TruncationMode) -> EnvironmentModifierView<Self> {
    environment(\.truncationMode, mode)
  }

  /// Says how each line of a `Text` laid out in a width is placed across it.
  public func multilineTextAlignment(_ alignment: TextAlignment) -> EnvironmentModifierView<Self> {
    environment(\.multilineTextAlignment, alignment)
  }

  /// Adds `lineSpacing` points between two lines a `Text` in this view is wrapped into.
  public func lineSpacing(_ lineSpacing: Double) -> EnvironmentModifierView<Self> {
    environment(\.lineSpacing, lineSpacing)
  }

  /// Draws the digits of the `Text` views in this view each as wide as the others, under the size, weight and family of
  /// the font they otherwise have, while `isActive` is true; `false` draws them as the font does, whatever a
  /// `monospacedDigit()` around sets. `TextStyle.monospacedDigit` carries it to the renderer.
  public func monospacedDigit(_ isActive: Bool = true) -> EnvironmentModifierView<Self> {
    environment(\.monospacedDigit, isActive)
  }

  /// Draws the `Text` views in this view in the system's monospaced design, under the size, weight and family of the
  /// font they otherwise have, while `isActive` is true; `false` is the default design, whatever a `monospaced(_:)`
  /// around sets. Either is the design of a font of the default design alone: a `Text` inside whose font names another,
  /// `.serif`, `.rounded` or `.monospaced`, keeps it. `TextStyle.design` carries it to the renderer.
  public func monospaced(_ isActive: Bool = true) -> EnvironmentModifierView<Self> {
    environment(\.fontDesign, isActive ? .monospaced : .default)
  }

  /// Says whether the `Text` views in this view may be selected. `EnvironmentValues.textSelection` carries it to
  /// the views inside; no view of this module draws a selection yet.
  public func textSelection(_ selectability: TextSelectionAbility)
    -> EnvironmentModifierView<Self>
  {
    environment(\.textSelection, selectability)
  }
}
