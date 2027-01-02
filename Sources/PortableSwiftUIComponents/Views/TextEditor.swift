public import PortableSwiftUI

/// A declarative macOS 15 Sequoia multi-line text editor backed by `TextEditEngine(mode: .multiLine)` and
/// `SequoiaTextEditorRenderer`.
///
/// Enter inserts a line break; nothing is submitted. The lines scroll, by the view's own `scrollOffsetY` and
/// `scrollOffsetX`, to keep the caret inside the viewport as the caret moves by a key, a pointer press or an edit; none
/// is wrapped. A wheel does not scroll them in v1. `textEditorSyntaxHighlighter(_:)` colors them and
/// `textEditorLineNumbers(_:)` numbers them.
@MainActor
public struct TextEditor: CustomPrimitiveView {
  public var text: Binding<String>

  @State private var engine = TextEditEngine(mode: .multiLine)
  @State private var scrollOffsetY: Double = 0
  @State private var scrollOffsetX: Double = 0
  @State private var imeResetToken: UInt64 = 0
  @State private var isSelectingByDrag = false
  @State private var measurerBox = TextMeasurerBox()
  /// The frame the view was last drawn in: `handleKey` is given none, and the scroll keeps the caret inside the viewport.
  @State private var frameBox = TextEditorFrameBox()

  @Environment(\.controlSize) private var controlSize
  @Environment(\.sequoiaTheme) private var sequoiaTheme
  @Environment(\.defaultFontFamilies) private var defaultFontFamilies
  @Environment(\.textEditorSyntaxHighlighter) private var syntaxHighlighter
  @Environment(\.textEditorShowsLineNumbers) private var showsLineNumbers

  /// Creates an editor of `text`. An empty editor shows nothing in place of its text.
  public init(text: Binding<String>) {
    self.text = text
  }

  public var isFocusable: Bool { true }
  public var acceptsTextInput: Bool { true }
  public var textInputPurpose: TextInputPurpose { .normal }

  public func textInputSurroundingText() -> TextInputSurroundingText? {
    syncedEngine().surroundingText()
  }

  public var textInputResetToken: UInt64 { imeResetToken }

  public func handleDeleteSurroundingText(beforeUTF8: Int, afterUTF8: Int) -> Bool {
    var updated = syncedEngine()
    let deleted = updated.deleteSurroundingText(beforeUTF8: beforeUTF8, afterUTF8: afterUTF8)
    commitEngine(updated)
    scrollToCaret()
    return deleted
  }

  public func handleTextInputEnded() {
    var updated = engine
    guard updated.hasPreedit else { return }
    updated.cancelPreedit()
    engine = updated
    scrollToCaret()
  }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let theme = resolvedSequoiaTheme(in: environment)
    let metrics = theme.metrics(for: environment.controlSize)
    let lineHeight = SequoiaTextEditorRenderer.lineHeight(
      for: TextStyle(families: theme.typography.families, size: metrics.fontSize, color: .black),
      textMeasurer: textMeasurer)
    let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 180.0
    // Five lines and the padding where the parent leaves the height unspecified.
    let height =
      proposal.height.flatMap { $0.isFinite ? max(0, $0) : nil }
      ?? (lineHeight * 5 + SequoiaTextEditorRenderer.textPadding * 2)
    return Size(width: width, height: height)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    frameBox.frame = frame
    return renderEditor(
      in: frame,
      environment: environment,
      interaction: interaction,
      textMeasurer: measurerBox.measurer
    ).drawOps
  }

  public func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    frameBox.frame = frame
    return renderEditor(
      in: frame,
      environment: environment,
      interaction: interaction,
      textMeasurer: measurerBox.measurer
    ).accessibility
  }

  public func textInputCaretRect(
    in frame: Rect,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Rect? {
    measurerBox.measurer = textMeasurer
    frameBox.frame = frame
    return renderEditor(
      in: frame,
      environment: environment,
      interaction: PrimitiveInteractionState(
        isFocused: true,
        isDisabled: !environment.isEnabled,
        appearsActive: environment.appearsActive),
      textMeasurer: textMeasurer
    ).caretRect
  }

  public func handlePointer(_ action: PointerAction, in frame: Rect) {
    frameBox.frame = frame
    switch action {
    case .pressed(_, .primary, let position, let clickCount):
      var updated = syncedEngine()
      if updated.hasPreedit {
        updated.cancelPreedit()
        imeResetToken &+= 1
      }
      let textPosition = pointerPosition(position, of: updated, in: frame)
      if clickCount == 2 {
        try? updated.selectWord(at: textPosition)
        isSelectingByDrag = false
      } else if clickCount >= 3 {
        // As on macOS, a triple-click selects the line with its line break, so that cutting it removes the line whole.
        try? updated.selectLine(at: textPosition, includingLineBreak: true)
        isSelectingByDrag = false
      } else {
        try? updated.moveCaret(to: textPosition, extendingSelection: false)
        isSelectingByDrag = true
      }
      engine = updated
      // No margin for a pointer: a line that moved under it would put the next press or drag on another character. Nor
      // does a word or a line selected whole move it sideways, whose end, the caret, may be far from the pointer.
      scrollToCaret(margin: 0, sideways: clickCount == 1)

    case .dragged(_, .primary, let position, _):
      guard isSelectingByDrag else { return }
      var updated = syncedEngine()
      let textPosition = pointerPosition(position, of: updated, in: frame)
      try? updated.moveCaret(to: textPosition, extendingSelection: true)
      engine = updated
      scrollToCaret(margin: 0)

    case .released(_, .primary, _, _), .cancelled(_, .primary):
      isSelectingByDrag = false

    default:
      break
    }
  }

  public func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    var updated = syncedEngine()
    let hasPrimaryShortcut = modifiers.contains(.command) || modifiers.contains(.control)
    let hasWordModifier = modifiers.contains(.option) || modifiers.contains(.control)
    let hasShift = modifiers.contains(.shift)
    // Every key handled below that touches the engine ends a composition; the input method is told to reset then.
    let hadPreedit = updated.hasPreedit
    func endedComposition() {
      if hadPreedit { imeResetToken &+= 1 }
    }
    func moved(_ movement: TextMovement) {
      updated.move(movement, extendingSelection: hasShift)
      engine = updated
      scrollToCaret()
      endedComposition()
    }
    func deleted(_ deletion: TextDeletion) {
      updated.delete(deletion)
      commitEngine(updated)
      scrollToCaret()
      endedComposition()
    }

    switch key {
    case .left:
      moved(modifiers.contains(.command) ? .lineStart : (hasWordModifier ? .wordLeft : .left))
      return true

    case .right:
      moved(modifiers.contains(.command) ? .lineEnd : (hasWordModifier ? .wordRight : .right))
      return true

    case .up:
      moved(modifiers.contains(.command) ? .documentStart : .up)
      return true

    case .down:
      moved(modifiers.contains(.command) ? .documentEnd : .down)
      return true

    case .home:
      moved(modifiers.contains(.command) ? .documentStart : .lineStart)
      return true

    case .end:
      moved(modifiers.contains(.command) ? .documentEnd : .lineEnd)
      return true

    case .pageUp:
      movedByPage(.up, extendingSelection: hasShift, engine: &updated)
      endedComposition()
      return true

    case .pageDown:
      movedByPage(.down, extendingSelection: hasShift, engine: &updated)
      endedComposition()
      return true

    case .backspace:
      deleted(
        modifiers.contains(.command) ? .toLineStart : (hasWordModifier ? .wordBackward : .backward))
      return true

    case .delete:
      deleted(
        modifiers.contains(.command) ? .toLineEnd : (hasWordModifier ? .wordForward : .forward))
      return true

    case .a where hasPrimaryShortcut:
      // The caret goes to the end of the document without scrolling to it: the selection, not the caret, is what moves.
      updated.selectAll()
      engine = updated
      endedComposition()
      return true

    case .z where hasPrimaryShortcut:
      // Undo during a composition ends the composition alone: the committed text under it is not undone.
      if updated.hasPreedit {
        updated.cancelPreedit()
      } else if hasShift {
        updated.redo()
      } else {
        updated.undo()
      }
      commitEngine(updated)
      scrollToCaret()
      endedComposition()
      return true

    case .enter:
      // A line break replaces the selection; a composition shown over it is dropped, as nothing commits it.
      updated.insertNewline()
      commitEngine(updated)
      scrollToCaret()
      endedComposition()
      return true

    case .escape:
      guard updated.hasPreedit else { return false }
      updated.cancelPreedit()
      engine = updated
      scrollToCaret()
      endedComposition()
      return true

    default:
      return false
    }
  }

  public func handleTextCommitted(_ committed: String) -> Bool {
    var updated = syncedEngine()
    if updated.hasPreedit {
      updated.commitText(committed)
    } else {
      updated.insertText(committed)
    }
    commitEngine(updated)
    scrollToCaret()
    return true
  }

  public func handleTextComposing(_ composing: String, selection: TextRange?) -> Bool {
    var updated = syncedEngine()
    guard (try? updated.setPreedit(composing, selection: selection)) != nil else {
      return false
    }
    engine = updated
    scrollToCaret()
    return true
  }

  public func handleClipboardCopy() -> String? {
    syncedEngine().copy()
  }

  public func handleClipboardCut() -> String? {
    var updated = syncedEngine()
    guard let removed = updated.cut() else { return nil }
    commitEngine(updated)
    scrollToCaret()
    return removed
  }

  public func handleClipboardPaste(_ pasted: String) -> Bool {
    var updated = syncedEngine()
    updated.paste(pasted)
    commitEngine(updated)
    scrollToCaret()
    return true
  }

  // MARK: - Private Helpers

  private func syncedEngine() -> TextEditEngine {
    var current = engine
    if !current.hasPreedit && text.wrappedValue != current.text {
      current.replaceAll(with: text.wrappedValue, recordUndo: false)
    }
    return current
  }

  private func commitEngine(_ updated: TextEditEngine) {
    engine = updated
    if updated.text != text.wrappedValue {
      text.wrappedValue = updated.text
    }
  }

  private func renderEngine(
    _ current: TextEditEngine,
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextEditor {
    SequoiaTextEditorRenderer().render(
      text: current.displayedText,
      placeholder: "",
      selection: current.displayedSelection,
      preedit: current.displayedPreedit,
      caret: current.displayedCaret,
      scrollOffsetY: scrollOffsetY,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: textMeasurer,
      scrollOffsetX: scrollOffsetX,
      highlighter: environment.textEditorSyntaxHighlighter,
      showsLineNumbers: environment.textEditorShowsLineNumbers)
  }

  private func renderEditor(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextEditor {
    renderEngine(
      syncedEngine(), in: frame, environment: environment, interaction: interaction,
      textMeasurer: textMeasurer)
  }

  /// The style the lines are measured in, outside a draw that brings its environment: the color is no part of measuring.
  private func editorStyle() -> TextStyle {
    let theme = currentFieldTheme(theme: sequoiaTheme, defaultFontFamilies: defaultFontFamilies)
    let metrics = theme.metrics(for: controlSize)
    return TextStyle(
      families: theme.typography.families, size: metrics.fontSize, weight: .regular, color: .black)
  }

  /// The caret stop nearest to `position`, in frame coordinates, on the text the engine shows.
  private func pointerPosition(_ position: Point, of current: TextEditEngine, in frame: Rect)
    -> TextPosition
  {
    SequoiaTextEditorRenderer().position(
      forPointer: position,
      in: current.text,
      viewport: SequoiaTextEditorRenderer().viewportRect(in: frame),
      scrollOffsetY: scrollOffsetY,
      style: editorStyle(),
      textMeasurer: measurerBox.measurer,
      scrollOffsetX: scrollOffsetX,
      highlighter: syntaxHighlighter,
      showsLineNumbers: showsLineNumbers)
  }

  /// Keeps the caret inside the viewport of the last frame: sets `scrollOffsetY` and `scrollOffsetX` where that moves
  /// them, the latter leaving `margin` beside the caret and left alone where `sideways` is false.
  private func scrollToCaret(
    margin: Double = SequoiaTextEditorRenderer.horizontalCaretMargin, sideways: Bool = true
  ) {
    guard let frame = frameBox.frame else { return }
    let renderer = SequoiaTextEditorRenderer()
    let offset = renderer.scrollOffsetY(
      keepingCaretVisible: engine.displayedCaret,
      in: engine.displayedText,
      current: scrollOffsetY,
      viewport: renderer.viewportRect(in: frame),
      style: editorStyle(),
      textMeasurer: measurerBox.measurer)
    if offset != scrollOffsetY {
      scrollOffsetY = offset
    }
    guard sideways else { return }
    let offsetX = renderer.scrollOffsetX(
      keepingCaretVisible: engine.displayedCaret,
      in: engine.displayedText,
      current: scrollOffsetX,
      scrollOffsetY: offset,
      viewport: renderer.viewportRect(in: frame),
      style: editorStyle(),
      textMeasurer: measurerBox.measurer,
      highlighter: syntaxHighlighter,
      showsLineNumbers: showsLineNumbers,
      margin: margin)
    if offsetX != scrollOffsetX {
      scrollOffsetX = offsetX
    }
  }

  /// Moves the caret a page up or down over `updated`, then stores it: the rows the viewport holds less one, so that one
  /// line stays in view from one page to the next, and one row where the view has no frame yet. Each vertical move of
  /// the engine keeps the column the caret left.
  private func movedByPage(
    _ direction: PageDirection, extendingSelection: Bool, engine updated: inout TextEditEngine
  ) {
    for _ in 0..<pageRows() {
      updated.move(direction.movement, extendingSelection: extendingSelection)
    }
    engine = updated
    scrollToCaret()
  }

  private func pageRows() -> Int {
    guard let frame = frameBox.frame else { return 1 }
    let viewport = SequoiaTextEditorRenderer().viewportRect(in: frame)
    let lineHeight = SequoiaTextEditorRenderer.lineHeight(
      for: editorStyle(), textMeasurer: measurerBox.measurer)
    return max(1, Int((viewport.height / lineHeight).rounded(.down)) - 1)
  }

  private enum PageDirection {
    case up
    case down

    var movement: TextMovement {
      switch self {
      case .up: .up
      case .down: .down
      }
    }
  }
}

/// The frame a `TextEditor` was last drawn in, kept apart from `@State` as a draw writes it on every frame and nothing
/// depends on a change of it: the scroll and the page keys read it between two draws.
@MainActor
internal final class TextEditorFrameBox {
  var frame: Rect?
}
