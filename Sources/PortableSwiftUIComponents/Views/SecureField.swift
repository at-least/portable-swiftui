public import PortableSwiftUI

/// A declarative macOS 15 Sequoia masked password field backed by `SecureFieldModel` and
/// `SequoiaTextFieldRenderer`.
///
/// `title` is shown in place of the text while it is empty, and names the field to accessibility. A `prompt:` given is
/// shown in place of the text instead, and `title` still names the field. Where `labelsHidden()` hides the labels of
/// the subtree, nothing is shown in place of the text.
///
/// Raw secret text is never emitted into `DrawOp`s or `AccessibilityInfo.value`, and copy/cut
/// commands always return `nil`. Return submits the field: it runs the `onSubmit(of:_:)` handlers around it that take
/// `.text`, as `EnvironmentValues.invokeSubmit(for:)` says.
@MainActor
public struct SecureField: CustomPrimitiveView {
  public var title: String
  public var text: Binding<String>
  /// What is shown in place of the text while it is empty, where one was given; `title` otherwise.
  public var prompt: Text?

  @State private var model = SecureFieldModel()
  @State private var measurerBox = TextMeasurerBox()
  @State private var isSelectingByDrag = false
  @State private var imeResetToken: UInt64 = 0

  @Environment(\.self) private var environment
  @Environment(\.controlSize) private var controlSize
  @Environment(\.sequoiaTheme) private var sequoiaTheme
  @Environment(\.defaultFontFamilies) private var defaultFontFamilies
  @Environment(\.textFieldStyle) private var textFieldStyle

  /// Creates a field of the secret `text`, showing `title` in place of the text while it is empty and naming it so to
  /// accessibility.
  public init(_ title: String, text: Binding<String>) {
    self.init(title, text: text, prompt: nil)
  }

  /// Creates a field of the secret `text`, showing `prompt` in place of the text while it is empty, and `title` where
  /// no prompt is given, and naming it `title` to accessibility.
  public init(_ title: String, text: Binding<String>, prompt: Text?) {
    self.title = title
    self.text = text
    self.prompt = prompt
  }

  public var isFocusable: Bool { true }
  public var acceptsTextInput: Bool { true }

  /// The input method is told to hide and never learn what is typed, and is given no surrounding text: a password
  /// never leaves this field before it is submitted.
  public var textInputPurpose: TextInputPurpose { .password }

  public func textInputSurroundingText() -> TextInputSurroundingText? { nil }

  public var textInputResetToken: UInt64 { imeResetToken }

  public func handleTextInputEnded() {
    var updated = model
    guard updated.hasPreedit else { return }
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
    case .pressed(_, .primary, let position, _):
      var updated = syncedModel()
      if updated.hasPreedit {
        updated.cancelPreedit()
        imeResetToken &+= 1
      }
      let rendered = renderModel(
        updated,
        style: textFieldStyle,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      let maskedPosition = textFieldPointerPosition(
        x: position.x,
        displayedText: updated.maskedText,
        caret: updated.maskedCaret,
        rendered: rendered,
        isSecure: true,
        theme: theme,
        size: controlSize,
        textMeasurer: measurerBox.measurer)
      try? updated.moveCaret(toMaskedPosition: maskedPosition, extendingSelection: false)
      model = updated
      isSelectingByDrag = true

    case .dragged(_, .primary, let position, _):
      guard isSelectingByDrag else { return }
      var updated = syncedModel()
      let rendered = renderModel(
        updated,
        style: textFieldStyle,
        size: controlSize,
        state: ControlState(isFocused: true, appearsActive: true),
        frame: frame,
        theme: theme,
        textMeasurer: measurerBox.measurer)
      let maskedPosition = textFieldPointerPosition(
        x: position.x,
        displayedText: updated.maskedText,
        caret: updated.maskedCaret,
        rendered: rendered,
        isSecure: true,
        theme: theme,
        size: controlSize,
        textMeasurer: measurerBox.measurer)
      try? updated.moveCaret(toMaskedPosition: maskedPosition, extendingSelection: true)
      model = updated

    case .released(_, .primary, _, _), .cancelled(_, .primary):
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
    let hadPreedit = updated.hasPreedit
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
      if updated.hasPreedit {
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
      if updated.hasPreedit {
        updated.cancelPreedit()
        model = updated
      }
      endedComposition()
      environment.invokeSubmit(for: .text)
      return true

    case .escape:
      guard updated.hasPreedit else { return false }
      updated.cancelPreedit()
      model = updated
      endedComposition()
      return true

    default:
      return false
    }
  }

  public func handleTextCommitted(_ committed: String) -> Bool {
    var updated = syncedModel()
    if updated.hasPreedit {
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

  /// Refuses copying secret content; always returns `nil`.
  public func handleClipboardCopy() -> String? {
    model.copy()
  }

  /// Refuses cutting secret content; leaves text untouched and always returns `nil`.
  public func handleClipboardCut() -> String? {
    var current = model
    return current.cut()
  }

  public func handleClipboardPaste(_ pasted: String) -> Bool {
    var updated = syncedModel()
    updated.paste(pasted)
    commitModel(updated)
    return true
  }

  private func syncedModel() -> SecureFieldModel {
    var current = model
    if !current.hasPreedit && text.wrappedValue != current.secretText {
      current.replaceAll(with: text.wrappedValue, recordUndo: false)
    }
    return current
  }

  private func commitModel(_ updated: SecureFieldModel) {
    model = updated
    if updated.secretText != text.wrappedValue {
      text.wrappedValue = updated.secretText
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
      style: environment.textFieldStyle,
      size: environment.controlSize,
      state: controlState(from: interaction),
      frame: frame,
      theme: resolvedSequoiaTheme(in: environment),
      placeholder: environment.labelsHidden ? "" : (prompt?.content ?? title),
      textMeasurer: textMeasurer)
  }

  private func renderModel(
    _ current: SecureFieldModel,
    style: SequoiaTextFieldStyle,
    size: ControlSize,
    state: ControlState,
    frame: Rect,
    theme: SequoiaTheme,
    textMeasurer: any TextMeasurer
  ) -> RenderedTextField {
    renderModel(
      current, style: style, size: size, state: state, frame: frame, theme: theme,
      placeholder: prompt?.content ?? title, textMeasurer: textMeasurer)
  }

  /// Draws `current` in `frame`, showing `placeholder` in place of the text while it is empty.
  private func renderModel(
    _ current: SecureFieldModel,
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
      text: current.maskedDisplayedText,
      placeholder: placeholder,
      selection: current.maskedSelection,
      preedit: nil,
      caret: current.maskedCaret,
      style: style,
      isSecure: true,
      showsCaret: true,
      showsClearButton: false,
      size: size,
      state: state,
      frame: frame,
      theme: theme,
      textMeasurer: textMeasurer)
  }
}
