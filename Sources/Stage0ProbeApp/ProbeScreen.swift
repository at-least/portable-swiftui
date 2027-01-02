import PortableSwiftUI
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform

/// The window of the probe app: a card with a single-line editor and window geometry readout beneath the Sequoia CSD
/// titlebar.
@MainActor
final class ProbeScreen {
  private(set) var editor = LineEditor(text: "Greet 你好 👨‍👩‍👧‍👦")
  private let application: Application
  private let window: PortableSwiftUIPlatform.Window
  private let fonts: FontRegistry
  private let families: [String]

  private let field = Rect(x: 44, y: 64, width: 352, height: 28)
  private let inset = 7.0
  /// Wider than any line, so that none is wrapped.
  private let unwrapped = 100_000.0

  init(
    application: Application, window: PortableSwiftUIPlatform.Window, fonts: FontRegistry,
    families: [String]
  ) {
    self.application = application
    self.window = window
    self.fonts = fonts
    self.families = families
  }

  /// Connects the screen to its window and begins accepting text input.
  func open() throws {
    window.onDraw = { [unowned self] in try frame() }
    window.onEvent = { [unowned self] in try handle($0) }
    try window.startTextInput(caret: try caretInContent())
  }

  func caretInContent() throws -> Rect {
    let layout = try layout()
    return layout.caretRect(at: editor.displayedCaret).offset(by: textOrigin(layout))
  }

  private func handle(_ event: WindowEvent) throws {
    switch event {
    case .closeRequested: application.stop()
    case .geometryChanged, .focusChanged, .chromeChanged, .pointerMoved, .pointerExited, .scroll,
      .keyUp, .modifiersChanged:
      break
    case .textCommitted(let text): try editor.insert(text)
    case .textComposing(let text, let selection): try editor.setPreedit(text, selection: selection)
    // `LineEditor`, the Stage 0 probe's editor, cannot delete around its selection, and no input method asks it to.
    case .textDeleteSurrounding: break
    case .pointerDown(let point, button: .primary, clickCount: _):
      try moveCaret(to: point, extendingSelection: false)
    case .pointerDown: break
    case .pointerDragged(let point): try moveCaret(to: point, extendingSelection: true)
    case .pointerUp: break
    case .keyDown(let key, let modifiers): try press(key, modifiers)
    }
    try window.setTextInputCaret(try caretInContent())
    window.setNeedsDisplay()
  }

  private func press(_ key: Key, _ modifiers: KeyModifiers) throws {
    // While an input method composes, its keys are its own.
    guard editor.preedit == nil else { return }
    let isShortcut = modifiers.contains(.control) || modifiers.contains(.command)
    let extending = modifiers.contains(.shift)
    switch key {
    case .left: try editor.move(isShortcut ? .start : .left, extendingSelection: extending)
    case .right: try editor.move(isShortcut ? .end : .right, extendingSelection: extending)
    case .home: try editor.move(.start, extendingSelection: extending)
    case .end: try editor.move(.end, extendingSelection: extending)
    case .backspace: try editor.delete(.left)
    case .delete: try editor.delete(.right)
    case .a where isShortcut: editor.selectAll()
    case .c where isShortcut && !editor.selection.isEmpty:
      application.clipboard = String(try editor.selection.text(in: editor.text))
    case .x where isShortcut && !editor.selection.isEmpty:
      application.clipboard = String(try editor.selection.text(in: editor.text))
      try editor.insert("")
    case .v where isShortcut: try editor.insert(application.clipboard)
    case .a, .c, .x, .v, .z, .enter, .escape, .tab, .space, .up, .down, .pageUp, .pageDown: break
    }
  }

  private func moveCaret(to point: Point, extendingSelection: Bool) throws {
    guard editor.preedit == nil else { return }
    let layout = try layout()
    let origin = textOrigin(layout)
    let position = try layout.position(nearest: Point(x: point.x - origin.x, y: point.y - origin.y))
    try editor.moveCaret(to: position, extendingSelection: extendingSelection)
  }

  private var textStyle: TextStyle { TextStyle(families: families, size: 13, color: ink) }

  private func layout() throws -> TextLayout {
    try TextLayout(try editor.displayedText, style: textStyle, width: unwrapped, fonts: fonts)
  }

  /// The text begins left of the field once its caret would be past the right end.
  private func textOrigin(_ layout: TextLayout) -> Point {
    let caret = layout.caretRect(at: editor.displayedCaret)
    let overflow = max(0, caret.x - (field.width - 2 * inset))
    return Point(x: field.x + inset - overflow, y: field.y + (field.height - layout.height) / 2)
  }

  private func frame() throws -> [DrawOp] {
    let geometry = window.geometry
    let contentSize = window.chromeLayout.contentRect
    let card = Rect(
      x: 20, y: 16, width: max(0, contentSize.width - 40),
      height: max(0, contentSize.height - 32))
    let layout = try layout()
    let origin = textOrigin(layout)
    var frame: [DrawOp] = [
      .fill(Color(red: 0.925, green: 0.925, blue: 0.925)),
      .shadow(
        card, cornerRadius: 10, elevation: 6, Color(red: 0, green: 0, blue: 0, opacity: 0.35)),
      .fillRoundedRect(card, cornerRadius: 10, white),
      .strokeRoundedRect(
        card, cornerRadius: 10, lineWidth: 1, Color(red: 0, green: 0, blue: 0, opacity: 0.1)),
      text("portable-swiftui Wayland CSD", size: 17, weight: .bold, ink, x: 44, y: 28),
      .fillRoundedRect(field, cornerRadius: 6, white),
      .strokeRoundedRect(
        field, cornerRadius: 6, lineWidth: 1, Color(red: 0, green: 0, blue: 0, opacity: 0.25)),
      .save,
      .clip(Rect(x: field.x + 1, y: field.y + 1, width: field.width - 2, height: field.height - 2)),
    ]
    for rect in layout.selectionRects(for: editor.displayedSelection) {
      frame.append(.fillRect(rect.offset(by: origin), Color(red: 0.7, green: 0.843, blue: 1)))
    }
    frame.append(.text(try editor.displayedText, textStyle, at: origin, width: unwrapped))
    if let preedit = editor.displayedPreedit {
      for rect in layout.selectionRects(for: preedit) {
        let line = Rect(x: rect.x, y: rect.maxY - 1, width: rect.width, height: 1)
        frame.append(.fillRect(line.offset(by: origin), ink))
      }
    }
    var caret = layout.caretRect(at: editor.displayedCaret).offset(by: origin)
    caret.width = 1.5
    frame += [.fillRect(caret, Color(red: 0, green: 0.478, blue: 1)), .restore]
    let lines = [
      "driver \(application.videoDriver), frame \(window.frameCount + 1)",
      "\(geometry.size.width) x \(geometry.size.height) points, \(geometry.pixels.width) x \(geometry.pixels.height) pixels",
      "\(geometry.pixelsPerPoint) pixels per point (wp_fractional_scale_v1)",
    ]
    for (index, line) in lines.enumerated() {
      frame.append(
        text(
          line, size: 11, weight: .regular, Color(red: 0, green: 0, blue: 0, opacity: 0.5), x: 44,
          y: 108 + 18 * Double(index)))
    }
    return frame
  }

  private func text(
    _ string: String, size: Double, weight: FontWeight, _ color: Color, x: Double, y: Double
  ) -> DrawOp {
    .text(
      string, TextStyle(families: families, size: size, weight: weight, color: color),
      at: Point(x: x, y: y),
      width: unwrapped)
  }
}

private let ink = Color(red: 0, green: 0, blue: 0, opacity: 0.85)
private let white = Color(red: 1, green: 1, blue: 1)
