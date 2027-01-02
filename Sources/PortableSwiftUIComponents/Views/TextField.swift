public import PortableSwiftUI

/// A declarative macOS 15 Sequoia single-line text field backed by `TextEditEngine` and
/// `SequoiaTextFieldRenderer`.
///
/// `title` is shown in place of the text while it is empty, and names the field to accessibility. A `prompt:` given is
/// shown in place of the text instead, and `title` still names the field. Where `labelsHidden()` hides the labels of
/// the subtree, nothing is shown in place of the text.
///
/// Return submits the field: it runs the `onSubmit(of:_:)` handlers around it that take `.text`, as
/// `EnvironmentValues.invokeSubmit(for:)` says.
@MainActor
public struct TextField: CustomPrimitiveView {
  public var title: String
  public var text: Binding<String>
  /// What is shown in place of the text while it is empty, where one was given; `title` otherwise.
  public var prompt: Text?

  @State private var engine = TextEditEngine(mode: .singleLine)
  @State private var measurerBox = TextMeasurerBox()
  @State private var isSelectingByDrag = false
  @State private var imeResetToken: UInt64 = 0

  @Environment(\.self) private var environment
  @Environment(\.controlSize) private var controlSize
  @Environment(\.sequoiaTheme) private var sequoiaTheme
  @Environment(\.defaultFontFamilies) private var defaultFontFamilies
  @Environment(\.textFieldStyle) private var textFieldStyle

  /// Creates a field of `text`, showing `title` in place of the text while it is empty and naming it so to accessibility.
  public init(_ title: String, text: Binding<String>) {
    self.init(title, text: text, prompt: nil)
  }

  /// Creates a field of `text`, showing `prompt` in place of the text while it is empty, and `title` where no prompt is
  /// given, and naming it `title` to accessibility.
  public init(_ title: String, text: Binding<String>, prompt: Text?) {
    self.title = title
    self.text = text
    self.prompt = prompt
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
    return deleted
  }

  public func handleTextInputEnded() {
    var updated = engine
    guard updated.hasPreedit else { return }
    updated.cancelPreedit()
    engine = updated
  }

  public func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    return textFieldSizeThatFits(proposal: proposal, environment: environment)
  }

  public func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    renderField(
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
    renderField(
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
    return renderField(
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
    let theme = currentFieldTheme(theme: sequoiaTheme, defaultFontFamilies: defaultFontFamilies)
    switch action {
    case .pressed(_, .primary, let position, let clickCount):
      var updated = syncedEngine()
      if updated.hasPreedit {
        updated.cancelPreedit()
        imeResetToken &+= 1
      }
      let rendered = renderEngine(
        updated,
        style: textFieldStyle,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      let textPosition = textFieldPointerPosition(
        x: position.x,
        displayedText: updated.text,
        caret: updated.caret,
        rendered: rendered,
        isSecure: false,
        theme: theme,
        size: controlSize,
        textMeasurer: measurerBox.measurer)
      if clickCount == 2 {
        try? updated.selectWord(at: textPosition)
        isSelectingByDrag = false
      } else if clickCount >= 3 {
        try? updated.selectLine(at: textPosition, includingLineBreak: false)
        isSelectingByDrag = false
      } else {
        try? updated.moveCaret(to: textPosition, extendingSelection: false)
        isSelectingByDrag = true
      }
      engine = updated

    case .dragged(_, .primary, let position, _):
      guard isSelectingByDrag else { return }
      var updated = syncedEngine()
      let rendered = renderEngine(
        updated,
        style: textFieldStyle,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      let textPosition = textFieldPointerPosition(
        x: position.x,
        displayedText: updated.text,
        caret: updated.caret,
        rendered: rendered,
        isSecure: false,
        theme: theme,
        size: controlSize,
        textMeasurer: measurerBox.measurer)
      try? updated.moveCaret(to: textPosition, extendingSelection: true)
      engine = updated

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

    switch key {
    case .left:
      let movement: TextMovement =
        modifiers.contains(.command) ? .lineStart : (hasWordModifier ? .wordLeft : .left)
      updated.move(movement, extendingSelection: hasShift)
      engine = updated
      endedComposition()
      return true

    case .right:
      let movement: TextMovement =
        modifiers.contains(.command) ? .lineEnd : (hasWordModifier ? .wordRight : .right)
      updated.move(movement, extendingSelection: hasShift)
      engine = updated
      endedComposition()
      return true

    case .home:
      updated.move(.lineStart, extendingSelection: hasShift)
      engine = updated
      endedComposition()
      return true

    case .end:
      updated.move(.lineEnd, extendingSelection: hasShift)
      engine = updated
      endedComposition()
      return true

    case .up:
      updated.move(.up, extendingSelection: hasShift)
      engine = updated
      endedComposition()
      return true

    case .down:
      updated.move(.down, extendingSelection: hasShift)
      engine = updated
      endedComposition()
      return true

    case .backspace:
      let deletion: TextDeletion =
        modifiers.contains(.command) ? .toLineStart : (hasWordModifier ? .wordBackward : .backward)
      updated.delete(deletion)
      commitEngine(updated)
      endedComposition()
      return true

    case .delete:
      let deletion: TextDeletion =
        modifiers.contains(.command) ? .toLineEnd : (hasWordModifier ? .wordForward : .forward)
      updated.delete(deletion)
      commitEngine(updated)
      endedComposition()
      return true

    case .a where hasPrimaryShortcut:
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
      endedComposition()
      return true

    case .enter:
      if updated.hasPreedit {
        updated.cancelPreedit()
        engine = updated
      }
      endedComposition()
      environment.invokeSubmit(for: .text)
      return true

    case .escape:
      guard updated.hasPreedit else { return false }
      updated.cancelPreedit()
      engine = updated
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
    return true
  }

  public func handleTextComposing(_ composing: String, selection: TextRange?) -> Bool {
    var updated = syncedEngine()
    guard (try? updated.setPreedit(composing, selection: selection)) != nil else {
      return false
    }
    engine = updated
    return true
  }

  public func handleClipboardCopy() -> String? {
    syncedEngine().copy()
  }

  public func handleClipboardCut() -> String? {
    var updated = syncedEngine()
    guard let removed = updated.cut() else { return nil }
    commitEngine(updated)
    return removed
  }

  public func handleClipboardPaste(_ pasted: String) -> Bool {
    var updated = syncedEngine()
    updated.paste(pasted)
    commitEngine(updated)
    return true
  }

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

  private func renderField(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    renderEngine(
      syncedEngine(),
      style: environment.textFieldStyle,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      placeholder: environment.labelsHidden ? "" : (prompt?.content ?? title),
      textMeasurer: textMeasurer)
  }

  private func renderEngine(
    _ current: TextEditEngine,
    style: SequoiaTextFieldStyle,
    size: ControlSize,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    renderEngine(
      current, style: style, size: size, state: state, frame: frame, theme: theme,
      placeholder: prompt?.content ?? title, textMeasurer: textMeasurer)
  }

  /// Draws `current` in `frame`, showing `placeholder` in place of the text while it is empty.
  private func renderEngine(
    _ current: TextEditEngine,
    style: SequoiaTextFieldStyle,
    size: ControlSize,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    placeholder: String,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    SequoiaTextFieldRenderer().render(
      label: title,
      text: current.displayedText,
      placeholder: placeholder,
      selection: current.displayedSelection,
      preedit: current.displayedPreedit,
      caret: current.displayedCaret,
      style: style,
      isSecure: false,
      showsCaret: true,
      showsClearButton: false,
      size: size,
      state: state,
      frame: frame,
      theme: theme,
      textMeasurer: textMeasurer)
  }
}

// MARK: - Shared Field Helpers

@MainActor
internal final class TextMeasurerBox {
  var measurer: any TextMeasurer = FixedWidthTextMeasurer()
}

@MainActor
internal func textFieldSizeThatFits(
  proposal: ProposedViewSize,
  environment: EnvironmentValues
) -> Size {
  let theme = resolvedSequoiaTheme(in: environment)
  let metrics = theme.metrics(for: environment.controlSize)
  let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 180.0
  return Size(width: width, height: metrics.height)
}

@MainActor
internal func currentFieldTheme(
  theme: SequoiaTheme,
  defaultFontFamilies: [String]
) -> SequoiaTheme {
  var resolved = theme
  if !defaultFontFamilies.isEmpty {
    resolved.typography.families = defaultFontFamilies
  }
  return resolved
}

@MainActor
internal func textFieldPointerPosition(
  x: Double,
  displayedText: String,
  caret: TextPosition,
  rendered: RenderedTextField,
  isSecure: Bool,
  theme: SequoiaTheme,
  size: ControlSize,
  textMeasurer: any TextMeasurer
) -> TextPosition {
  guard !displayedText.isEmpty else { return .start }
  let metrics = theme.metrics(for: size)
  let style = TextStyle(
    families: theme.typography.families,
    size: metrics.fontSize,
    weight: .regular,
    color: theme.colors.labelPrimary)
  let scrollOffsetX = textFieldScrollOffsetX(
    text: displayedText,
    caret: caret,
    textViewport: rendered.textViewport,
    style: style,
    isSecure: isSecure,
    textMeasurer: textMeasurer)
  return SequoiaTextFieldRenderer().position(
    forPointerX: x,
    in: displayedText,
    textViewport: rendered.textViewport,
    scrollOffsetX: scrollOffsetX,
    isSecure: isSecure,
    style: style,
    textMeasurer: textMeasurer)
}

@MainActor
internal func textFieldScrollOffsetX(
  text: String,
  caret: TextPosition,
  textViewport: Rect,
  style: TextStyle,
  isSecure: Bool,
  textMeasurer: any TextMeasurer
) -> Double {
  guard !text.isEmpty else { return 0 }
  let caretWidth = 1.5
  let availableForCaret = max(0, textViewport.width - caretWidth)
  let prefixIndex = resolveClampedTextIndex(caret, in: text)
  let caretOffsetX: Double
  if isSecure {
    let graphemeCount = max(0, text.distance(from: text.startIndex, to: prefixIndex))
    let dotAdvance = SequoiaTextFieldRenderer.secureDotMetrics(fontSize: style.size).advance
    caretOffsetX = Double(graphemeCount) * dotAdvance
  } else {
    let caretPrefix = String(text[..<prefixIndex])
    caretOffsetX =
      caretPrefix.isEmpty
      ? 0
      : max(0, textMeasurer.measure(caretPrefix, style: style, proposedWidth: nil).width)
  }
  return caretOffsetX > availableForCaret ? caretOffsetX - availableForCaret : 0
}

private func resolveClampedTextIndex(_ position: TextPosition, in text: String) -> String.Index {
  if position.utf8.value <= 0 {
    return text.startIndex
  }
  if position.utf8.value >= text.utf8.count {
    return text.endIndex
  }
  do {
    return try position.index(in: text)
  } catch {
    return position.utf8.value >= text.utf8.count ? text.endIndex : text.startIndex
  }
}
