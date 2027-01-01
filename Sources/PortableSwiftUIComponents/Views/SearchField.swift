public import PortableSwiftUI

/// A declarative macOS 15 Sequoia pill-shaped search field backed by `SearchFieldModel` and
/// `SequoiaTextFieldRenderer`.
///
/// Return submits the search: it ends the debounce of the query, then runs the `onSubmit(of:_:)` handlers around the
/// field that take `.search`, as `EnvironmentValues.invokeSubmit(for:)` says.
@MainActor
public struct SearchField: CustomPrimitiveView {
  public var placeholder: String
  public var text: Binding<String>

  @State private var model = SearchFieldModel()
  @State private var measurerBox = TextMeasurerBox()
  @State private var isSelectingByDrag = false
  @State private var isPressingClearButton = false
  @State private var imeResetToken: UInt64 = 0

  @Environment(\.self) private var environment
  @Environment(\.controlSize) private var controlSize
  @Environment(\.sequoiaTheme) private var sequoiaTheme
  @Environment(\.defaultFontFamilies) private var defaultFontFamilies

  /// Creates a field of the query `text`, showing `placeholder` in place of the query while it is empty and naming it
  /// so to accessibility.
  public init(_ placeholder: String = "Search", text: Binding<String>) {
    self.placeholder = placeholder
    self.text = text
  }

  public var isFocusable: Bool { true }
  public var acceptsTextInput: Bool { true }
  public var textInputPurpose: TextInputPurpose { .search }

  public func textInputSurroundingText() -> TextInputSurroundingText? {
    syncedModel().surroundingText()
  }

  public var textInputResetToken: UInt64 { imeResetToken }

  public func handleDeleteSurroundingText(beforeUTF8: Int, afterUTF8: Int) -> Bool {
    var updated = syncedModel()
    let deleted = updated.deleteSurroundingText(beforeUTF8: beforeUTF8, afterUTF8: afterUTF8)
    commitModel(updated)
    return deleted
  }

  public func handleTextInputEnded() {
    var updated = model
    guard updated.engine.hasPreedit else { return }
    updated.cancelPreedit()
    model = updated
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
      var updated = syncedModel()
      let rendered = renderModel(
        updated,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      if let clearButtonRect = rendered.clearButtonRect, clearButtonRect.contains(position) {
        isPressingClearButton = true
        isSelectingByDrag = false
        return
      }
      isPressingClearButton = false
      if updated.engine.hasPreedit {
        updated.cancelPreedit()
        imeResetToken &+= 1
      }
      let committedRendered = renderModel(
        updated,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      let textPosition = textFieldPointerPosition(
        x: position.x,
        displayedText: updated.query,
        caret: updated.caret,
        rendered: committedRendered,
        isSecure: false,
        theme: theme,
        size: controlSize,
        textMeasurer: measurerBox.measurer)
      if clickCount == 2 {
        try? updated.selectWord(at: textPosition)
        isSelectingByDrag = false
      } else if clickCount >= 3 {
        try? updated.selectLine(at: textPosition)
        isSelectingByDrag = false
      } else {
        try? updated.moveCaret(to: textPosition, extendingSelection: false)
        isSelectingByDrag = true
      }
      model = updated

    case .dragged(_, .primary, let position, _):
      guard isSelectingByDrag && !isPressingClearButton else { return }
      var updated = syncedModel()
      let rendered = renderModel(
        updated,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      let textPosition = textFieldPointerPosition(
        x: position.x,
        displayedText: updated.query,
        caret: updated.caret,
        rendered: rendered,
        isSecure: false,
        theme: theme,
        size: controlSize,
        textMeasurer: measurerBox.measurer)
      try? updated.moveCaret(to: textPosition, extendingSelection: true)
      model = updated

    case .clicked(_, .primary, let position, _):
      let wasClearPress = isPressingClearButton
      isPressingClearButton = false
      isSelectingByDrag = false
      guard wasClearPress else { return }
      var updated = syncedModel()
      let hadPreedit = updated.engine.hasPreedit
      let rendered = renderModel(
        updated,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      if let clearButtonRect = rendered.clearButtonRect, clearButtonRect.contains(position) {
        _ = updated.clear()
        commitModel(updated)
        if hadPreedit { imeResetToken &+= 1 }
      }

    case .released(_, .primary, _, _):
      isSelectingByDrag = false

    case .cancelled(_, .primary):
      isPressingClearButton = false
      isSelectingByDrag = false

    default:
      break
    }
  }

  public func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    var updated = syncedModel()
    let hasPrimaryShortcut = modifiers.contains(.command) || modifiers.contains(.control)
    let hasWordModifier = modifiers.contains(.option) || modifiers.contains(.control)
    let hasShift = modifiers.contains(.shift)
    // Every key handled below that touches the model ends a composition; the input method is told to reset then.
    let hadPreedit = updated.engine.hasPreedit
    func endedComposition() {
      if hadPreedit { imeResetToken &+= 1 }
    }

    switch key {
    case .left:
      let movement: TextMovement =
        modifiers.contains(.command) ? .lineStart : (hasWordModifier ? .wordLeft : .left)
      updated.move(movement, extendingSelection: hasShift)
      model = updated
      endedComposition()
      return true

    case .right:
      let movement: TextMovement =
        modifiers.contains(.command) ? .lineEnd : (hasWordModifier ? .wordRight : .right)
      updated.move(movement, extendingSelection: hasShift)
      model = updated
      endedComposition()
      return true

    case .home:
      updated.move(.lineStart, extendingSelection: hasShift)
      model = updated
      endedComposition()
      return true

    case .end:
      updated.move(.lineEnd, extendingSelection: hasShift)
      model = updated
      endedComposition()
      return true

    case .up:
      updated.move(.up, extendingSelection: hasShift)
      model = updated
      endedComposition()
      return true

    case .down:
      updated.move(.down, extendingSelection: hasShift)
      model = updated
      endedComposition()
      return true

    case .backspace:
      let deletion: TextDeletion =
        modifiers.contains(.command) ? .toLineStart : (hasWordModifier ? .wordBackward : .backward)
      updated.delete(deletion)
      commitModel(updated)
      endedComposition()
      return true

    case .delete:
      let deletion: TextDeletion =
        modifiers.contains(.command) ? .toLineEnd : (hasWordModifier ? .wordForward : .forward)
      updated.delete(deletion)
      commitModel(updated)
      endedComposition()
      return true

    case .a where hasPrimaryShortcut:
      updated.selectAll()
      model = updated
      endedComposition()
      return true

    case .z where hasPrimaryShortcut:
      // Undo during a composition ends the composition alone: the committed text under it is not undone.
      if updated.engine.hasPreedit {
        updated.cancelPreedit()
      } else if hasShift {
        updated.redo()
      } else {
        updated.undo()
      }
      commitModel(updated)
      endedComposition()
      return true

    case .enter:
      _ = updated.submit()
      model = updated
      endedComposition()
      environment.invokeSubmit(for: .search)
      return true

    case .escape:
      let action = updated.cancel()
      switch action {
      case .cancelled:
        return false
      case .cleared, .none, .submitted:
        commitModel(updated)
        endedComposition()
        return true
      }

    default:
      return false
    }
  }

  public func handleTextCommitted(_ committed: String) -> Bool {
    var updated = syncedModel()
    if updated.engine.hasPreedit {
      updated.commitText(committed)
    } else {
      updated.insertText(committed)
    }
    commitModel(updated)
    return true
  }

  public func handleTextComposing(_ composing: String, selection: TextRange?) -> Bool {
    var updated = syncedModel()
    guard (try? updated.setPreedit(composing, selection: selection)) != nil else {
      return false
    }
    model = updated
    return true
  }

  public func handleClipboardCopy() -> String? {
    syncedModel().copy()
  }

  public func handleClipboardCut() -> String? {
    var updated = syncedModel()
    guard let removed = updated.cut() else { return nil }
    commitModel(updated)
    return removed
  }

  public func handleClipboardPaste(_ pasted: String) -> Bool {
    var updated = syncedModel()
    updated.paste(pasted)
    commitModel(updated)
    return true
  }

  private func syncedModel() -> SearchFieldModel {
    let current = model
    if !current.engine.hasPreedit && text.wrappedValue != current.query {
      return SearchFieldModel(
        text: text.wrappedValue,
        debounceInterval: current.debounceInterval)
    }
    return current
  }

  private func commitModel(_ updated: SearchFieldModel) {
    model = updated
    if updated.query != text.wrappedValue {
      text.wrappedValue = updated.query
    }
  }

  private func renderField(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    renderModel(
      syncedModel(),
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      textMeasurer: textMeasurer)
  }

  private func renderModel(
    _ current: SearchFieldModel,
    size: ControlSize,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    SequoiaTextFieldRenderer().render(
      label: placeholder,
      text: current.displayedText,
      placeholder: placeholder,
      selection: current.engine.displayedSelection,
      preedit: current.engine.displayedPreedit,
      caret: current.engine.displayedCaret,
      style: .search,
      isSecure: false,
      showsCaret: true,
      showsClearButton: true,
      size: size,
      state: state,
      frame: frame,
      theme: theme,
      textMeasurer: textMeasurer)
  }
}
