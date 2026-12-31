/// Keyboard modifier, IME text input, clipboard, and active caret-rect routing on `ViewGraph`.
extension ViewGraph {
  /// Dispatches a keyboard key with `modifiers` to `surfaceID`. `Tab` advances focus around the
  /// surface's `FocusManager` ring (backward when `.shift` is present); other keys route to the
  /// focused `CustomPrimitiveView.handleKey(_:modifiers:)`.
  @discardableResult
  public func sendKey(
    surface id: SurfaceID,
    _ key: PrimitiveKey,
    modifiers: PrimitiveKeyModifiers
  ) -> Bool {
    guard let entry = surfaces[id] else { return false }
    if key == .tab {
      let direction: FocusDirection = modifiers.contains(.shift) ? .backward : .forward
      guard entry.focusManager.moveFocus(direction) != nil else { return false }
      entry.needsLayout = true
      wakeHost()
      return true
    }
    guard let node = focusedPrimitiveNode(in: entry), let spec = node.primitiveSpec else {
      return false
    }
    return spec.handleKey(key, modifiers)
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

  /// Returns the active text-input caret rect in surface content coordinates, or `nil` unless the
  /// surface appears active and its focused enabled primitive accepts text input.
  public func activeTextInputCaretRect(for surfaceID: SurfaceID) -> Rect? {
    guard let entry = surfaces[surfaceID],
      entry.environment.appearsActive,
      let node = focusedPrimitiveNode(in: entry),
      node.lastEnvironment.appearsActive,
      let spec = node.primitiveSpec,
      spec.acceptsTextInput
    else {
      return nil
    }
    var effectiveEnvironment = node.lastEnvironment
    effectiveEnvironment.appearsActive =
      entry.environment.appearsActive && node.lastEnvironment.appearsActive
    return spec.textInputCaretRect(node.frame, effectiveEnvironment, textMeasurer)
  }

  // MARK: - Internal Helpers

  private func focusedPrimitiveNode(in entry: SurfaceEntry) -> Node? {
    guard let root = entry.rootNode,
      let focused = entry.focusManager.focusedID,
      let node = findNode(withPrimitiveID: focused, in: root),
      node.isMounted,
      node.lastEnvironment.isEnabled,
      node.primitiveSpec != nil
    else {
      return nil
    }
    return node
  }
}
