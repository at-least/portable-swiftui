/// Keyboard modifier, IME text input, clipboard, and active caret-rect routing on `ViewGraph`.
extension ViewGraph {
  /// Dispatches a keyboard key with `modifiers` to `surfaceID`. `Tab` advances focus around the
  /// surface's `FocusManager` ring (backward when `.shift` is present); other keys route to the
  /// focused `CustomPrimitiveView.handleKey(_:modifiers:)`. The text input that loses focus on `Tab`
  /// is told so by `handleTextInputEnded()`.
  ///
  /// While a sheet or popover is presented, the ring holds its controls alone. Escape that the focused control does
  /// not handle dismisses the presentation on top, and returns `true` where one was.
  @discardableResult
  public func sendKey(
    surface id: SurfaceID,
    _ key: PrimitiveKey,
    modifiers: PrimitiveKeyModifiers
  ) -> Bool {
    guard let entry = surfaces[id] else { return false }
    if key == .tab {
      let direction: FocusDirection = modifiers.contains(.shift) ? .backward : .forward
      let previousFocused = entry.focusManager.focusedID
      guard entry.focusManager.moveFocus(direction) != nil else { return false }
      notifyTextInputFocusEnded(for: previousFocused, in: entry)
      entry.needsLayout = true
      wakeHost()
      return true
    }
    guard let node = focusedPrimitiveNode(in: entry), let spec = node.primitiveSpec else {
      return key == .escape && dismissTopmostPresentation(in: entry)
    }
    if spec.handleKey(key, modifiers) {
      return true
    }
    return key == .escape && dismissTopmostPresentation(in: entry)
  }

  /// Dismisses the presentation on top of `entry`, where one is presented; returns whether one was.
  private func dismissTopmostPresentation(in entry: SurfaceEntry) -> Bool {
    guard let root = entry.rootNode, let topmost = activePresentations(in: root).last else {
      return false
    }
    dismissPresentation(topmost.node)
    return true
  }

  /// Delivers committed text (from typing or IME commit) to the focused text-input primitive.
  @discardableResult
  public func sendTextCommitted(surface id: SurfaceID, _ text: String) -> Bool {
    guard let entry = surfaces[id],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec,
      spec.acceptsTextInput
    else {
      return false
    }
    return spec.handleTextCommitted(text)
  }

  /// Delivers active IME preedit/composition text and optional selection range to the focused
  /// text-input primitive.
  @discardableResult
  public func sendTextComposing(
    surface id: SurfaceID,
    _ text: String,
    selection: TextRange?
  ) -> Bool {
    guard let entry = surfaces[id],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec,
      spec.acceptsTextInput
    else {
      return false
    }
    return spec.handleTextComposing(text, selection)
  }

  /// Requests copied text from the focused primitive on `surfaceID`, or `nil` if unsupported.
  public func performClipboardCopy(surface id: SurfaceID) -> String? {
    guard let entry = surfaces[id],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec
    else {
      return nil
    }
    return spec.handleClipboardCopy()
  }

  /// Requests cut text from the focused primitive on `surfaceID`, or `nil` if unsupported.
  public func performClipboardCut(surface id: SurfaceID) -> String? {
    guard let entry = surfaces[id],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec
    else {
      return nil
    }
    return spec.handleClipboardCut()
  }

  /// Delivers pasted clipboard text to the focused primitive on `surfaceID`.
  @discardableResult
  public func performClipboardPaste(surface id: SurfaceID, text: String) -> Bool {
    guard let entry = surfaces[id],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec
    else {
      return false
    }
    return spec.handleClipboardPaste(text)
  }

  /// Returns the session of the focused text input of `surfaceID` for the platform's input method, or `nil` unless
  /// the surface appears active and its focused enabled primitive accepts text input and gives a caret rect. A
  /// `.password` input's surrounding text is never in it.
  public func activeTextInputSession(for surfaceID: SurfaceID) -> TextInputSession? {
    guard let entry = surfaces[surfaceID],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec,
      spec.acceptsTextInput,
      entry.environment.appearsActive,
      node.lastEnvironment.appearsActive
    else {
      return nil
    }
    var effectiveEnvironment = node.lastEnvironment
    effectiveEnvironment.appearsActive =
      entry.environment.appearsActive && node.lastEnvironment.appearsActive
    guard
      let caretRect = spec.textInputCaretRect(node.frame, effectiveEnvironment, textMeasurer)
    else {
      return nil
    }
    return TextInputSession(
      focusID: primitiveInteractionID(for: node),
      caretRect: node.surfaceTransform.applied(to: caretRect),
      purpose: spec.textInputPurpose,
      surroundingText: spec.textInputPurpose == .password ? nil : spec.textInputSurroundingText(),
      resetToken: spec.textInputResetToken())
  }

  /// Returns the active text-input caret rect in surface content coordinates, or `nil` unless the
  /// surface appears active and its focused enabled primitive accepts text input: the caret rect of
  /// `activeTextInputSession(for:)`.
  public func activeTextInputCaretRect(for surfaceID: SurfaceID) -> Rect? {
    activeTextInputSession(for: surfaceID)?.caretRect
  }

  /// Delivers an input method's request to delete `beforeUTF8` bytes before the selection of the focused text input of
  /// `surfaceID` and `afterUTF8` bytes after it. Returns whether anything was deleted.
  @discardableResult
  public func sendDeleteSurroundingText(
    surface id: SurfaceID, beforeUTF8: Int, afterUTF8: Int
  ) -> Bool {
    guard let entry = surfaces[id],
      let node = focusedPrimitiveNode(in: entry),
      let spec = node.primitiveSpec,
      spec.acceptsTextInput
    else {
      return false
    }
    return spec.handleDeleteSurroundingText(beforeUTF8, afterUTF8)
  }

  // MARK: - Internal Helpers

  /// Tells the text input that held `previousID`, when it is a mounted text input of `entry`, that the input method is
  /// no longer its own: `handleTextInputEnded()` discards the composition it was showing.
  internal func notifyTextInputFocusEnded(for previousID: InteractionID?, in entry: SurfaceEntry) {
    guard let previousID, let root = entry.rootNode,
      let node = findNode(withPrimitiveID: previousID, in: root)
        ?? exitingPrimitives(in: entry).first(where: {
          primitiveInteractionID(for: $0) == previousID
        }),
      let spec = node.primitiveSpec,
      spec.acceptsTextInput
    else {
      return
    }
    spec.handleTextInputEnded()
  }

  /// The focused primitive of `entry`: an enabled, mounted one that is among the controls of the topmost
  /// presentation's content while one is presented, so that no key, text or clipboard event reaches a control the
  /// presentation covers; `nil` otherwise.
  private func focusedPrimitiveNode(in entry: SurfaceEntry) -> Node? {
    guard let root = entry.rootNode,
      let focused = entry.focusManager.focusedID
    else {
      return nil
    }
    let searchRoot = activePresentations(in: root).last?.content ?? root
    guard let node = findNode(withPrimitiveID: focused, in: searchRoot),
      node.isMounted,
      node.lastEnvironment.isEnabled,
      node.primitiveSpec != nil
    else {
      return nil
    }
    return node
  }
}
