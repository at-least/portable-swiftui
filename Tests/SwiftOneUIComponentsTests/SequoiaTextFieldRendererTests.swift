import SwiftOneUI
import SwiftOneUIComponents
import Testing

@Suite struct SequoiaTextFieldRendererTests {
  @Test
  @MainActor
  func `light and dark roundedBorder fields emit distinct DrawOps and expected accessibility`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 10, y: 20, width: 200, height: 22)
    let caret = TextPosition(endOf: "Sequoia")
    let emptySelection = TextRange(caret, caret)

    let light = renderer.render(
      label: "Display Name",
      text: "Sequoia",
      placeholder: "Enter name",
      selection: emptySelection,
      preedit: nil,
      caret: caret,
      style: .roundedBorder,
      state: .normal,
      frame: frame,
      theme: .light,
      textMeasurer: measurer)

    let dark = renderer.render(
      label: "Display Name",
      text: "Sequoia",
      placeholder: "Enter name",
      selection: emptySelection,
      preedit: nil,
      caret: caret,
      style: .roundedBorder,
      state: .normal,
      frame: frame,
      theme: .dark,
      textMeasurer: measurer)

    #expect(light.drawOps.snapshot != dark.drawOps.snapshot)
    #expect(light.accessibility.role == .textField)
    #expect(light.accessibility.label == "Display Name")
    #expect(light.accessibility.value == "Sequoia")
    #expect(light.accessibility.bounds == frame)
    #expect(light.accessibility.actions == [.focus, .setValue])
    #expect(light.clearButtonRect == nil)

    // Rounded border draws container fill & stroke squircles and clips text viewport.
    #expect(
      light.drawOps.contains {
        if case .fillSquircle(let rect, let radius, _) = $0 {
          return rect == frame && radius == SequoiaTheme.light.radii.control(for: .regular)
        }
        return false
      })
    #expect(
      light.drawOps.contains {
        if case .strokeSquircle(let rect, _, _, _) = $0 { return rect == frame }
        return false
      })
    #expect(
      light.drawOps.contains {
        if case .clip(let rect) = $0 { return rect == light.textViewport }
        return false
      })
  }

  @Test
  @MainActor
  func `placeholder renders when empty and accessibility label falls back to placeholder`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 0, y: 0, width: 180, height: 22)
    let emptySelection = TextRange(.start, .start)

    let rendered = renderer.render(
      label: "",
      text: "",
      placeholder: "Filter items",
      selection: emptySelection,
      preedit: nil,
      caret: .start,
      style: .plain,
      frame: frame,
      theme: .light,
      textMeasurer: measurer)

    #expect(rendered.accessibility.label == "Filter items")
    #expect(rendered.accessibility.value == "")
    // Plain style has no container fill or border squircles.
    #expect(
      !rendered.drawOps.contains {
        if case .fillSquircle = $0 { return true }
        if case .strokeSquircle = $0 { return true }
        return false
      })
    #expect(
      rendered.drawOps.contains {
        if case .text(let string, let style, _, _) = $0 {
          return string == "Filter items" && style.color == SequoiaTheme.light.colors.labelSecondary
        }
        return false
      })
    #expect(rendered.textViewport == frame)
  }

  @Test
  @MainActor
  func `selection highlight and preedit underline render at measured positions inside viewport`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 0, y: 0, width: 240, height: 22)
    let text = "SwiftUI"
    let selStart = TextPosition(text.index(text.startIndex, offsetBy: 1), in: text)
    let selEnd = TextPosition(text.index(text.startIndex, offsetBy: 5), in: text)
    let selection = TextRange(selStart, selEnd)
    let preStart = TextPosition(text.index(text.startIndex, offsetBy: 5), in: text)
    let preEnd = TextPosition(endOf: text)
    let preedit = TextRange(preStart, preEnd)

    let rendered = renderer.render(
      label: "Framework",
      text: text,
      placeholder: "",
      selection: selection,
      preedit: preedit,
      caret: preEnd,
      style: .roundedBorder,
      state: ControlState(isFocused: true, appearsActive: true),
      frame: frame,
      theme: .light,
      textMeasurer: measurer)

    let style = TextStyle(
      families: SequoiaTheme.light.typography.families,
      size: 13,
      weight: .regular,
      color: SequoiaTheme.light.colors.labelPrimary)
    let expectedSelX =
      rendered.textViewport.x + measurer.measure("S", style: style, proposedWidth: nil).width
    let expectedSelW = measurer.measure("wift", style: style, proposedWidth: nil).width
    let expectedPreX =
      rendered.textViewport.x + measurer.measure("Swift", style: style, proposedWidth: nil).width
    let expectedPreW = measurer.measure("UI", style: style, proposedWidth: nil).width

    let fillRects = rendered.drawOps.compactMap { op -> (Rect, Color)? in
      if case .fillRect(let rect, let color) = op { return (rect, color) }
      return nil
    }
    // Selection highlight, preedit underline, and caret bar.
    #expect(fillRects.count == 3)

    let hasSelection = fillRects.contains { rect, _ in
      abs(rect.x - expectedSelX) < 1e-6 && abs(rect.width - expectedSelW) < 1e-6
        && rect.height == rendered.caretRect.height
    }
    let hasPreeditUnderline = fillRects.contains { rect, _ in
      abs(rect.x - expectedPreX) < 1e-6 && abs(rect.width - expectedPreW) < 1e-6
        && abs(rect.height - 1.5) < 1e-6
    }
    let hasCaret = fillRects.contains { rect, color in
      rect == rendered.caretRect && abs(rect.width - 1.5) < 1e-6
        && color == SequoiaTheme.light.colors.accent
    }
    #expect(hasSelection)
    #expect(hasPreeditUnderline)
    #expect(hasCaret)
  }

  @Test
  @MainActor
  func `horizontal scrolling keeps caret inside viewport when text exceeds viewport width`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 10, y: 0, width: 80, height: 22)
    let longText = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    let caret = TextPosition(endOf: longText)

    let rendered = renderer.render(
      label: "Token",
      text: longText,
      placeholder: "",
      selection: TextRange(caret, caret),
      preedit: nil,
      caret: caret,
      style: .roundedBorder,
      state: ControlState(isFocused: true, appearsActive: true),
      frame: frame,
      theme: .light,
      textMeasurer: measurer)

    #expect(rendered.caretRect.x >= rendered.textViewport.x)
    #expect(abs(rendered.caretRect.maxX - rendered.textViewport.maxX) < 1e-6)

    // Drawn text origin is shifted left by the horizontal scroll offset.
    let drawnTextX = rendered.drawOps.compactMap { op -> Double? in
      if case .text(let string, _, let point, _) = op, string == longText { return point.x }
      return nil
    }.first
    #expect((drawnTextX ?? rendered.textViewport.x) < rendered.textViewport.x)
  }

  @Test
  @MainActor
  func `secure field masks rendered text and redacts accessibility value`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 0, y: 0, width: 200, height: 22)
    let secret = "S3cr3t!"
    let caret = TextPosition(endOf: secret)

    let rendered = renderer.render(
      label: "Password",
      text: secret,
      placeholder: "Required",
      selection: TextRange(caret, caret),
      preedit: nil,
      caret: caret,
      isSecure: true,
      state: ControlState(isFocused: true, appearsActive: true),
      frame: frame,
      theme: .dark,
      textMeasurer: measurer)

    #expect(rendered.accessibility.value == nil)
    #expect(rendered.accessibility.label == "Password")
    #expect(!rendered.drawOps.snapshot.contains(secret))
    #expect(
      rendered.drawOps.contains {
        if case .text(let string, _, _, _) = $0 {
          return string == String(repeating: "•", count: secret.count)
        }
        return false
      })
  }

  @Test
  @MainActor
  func `search style renders vector magnifying glass, pill radius, and conditional clear button`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 0, y: 0, width: 220, height: 22)
    let caret = TextPosition(endOf: "Query")

    let withQuery = renderer.render(
      label: "Search",
      text: "Query",
      placeholder: "Search",
      selection: TextRange(caret, caret),
      preedit: nil,
      caret: caret,
      style: .search,
      showsClearButton: true,
      frame: frame,
      theme: .light,
      textMeasurer: measurer)

    guard let clearRect = withQuery.clearButtonRect else {
      Issue.record("Expected clearButtonRect when search field has text and showsClearButton")
      return
    }
    #expect(
      frame.contains(
        Point(x: clearRect.x + clearRect.width * 0.5, y: clearRect.y + clearRect.height * 0.5)))
    #expect(withQuery.textViewport.maxX <= clearRect.x)

    // Pill corner radius equals half the frame height.
    #expect(
      withQuery.drawOps.contains {
        if case .fillSquircle(let rect, let radius, _) = $0 {
          return rect == frame && radius == frame.height * 0.5
        }
        return false
      })

    // Vector magnifying glass and clear cross use rotation transforms (zero glyph dependency).
    let rotations = withQuery.drawOps.compactMap { op -> Double? in
      if case .rotate(let degrees) = op { return degrees }
      return nil
    }
    #expect(rotations.filter { $0 == 45 }.count == 2)
    #expect(rotations.filter { $0 == -45 }.count == 1)

    // Empty query hides clear button.
    let emptySearch = renderer.render(
      label: "Search",
      text: "",
      placeholder: "Search",
      selection: TextRange(.start, .start),
      preedit: nil,
      caret: .start,
      style: .search,
      showsClearButton: true,
      frame: frame,
      theme: .light,
      textMeasurer: measurer)
    #expect(emptySearch.clearButtonRect == nil)

    // Disabled query hides clear button and clears accessibility actions.
    let disabledSearch = renderer.render(
      label: "Search",
      text: "Query",
      placeholder: "Search",
      selection: TextRange(caret, caret),
      preedit: nil,
      caret: caret,
      style: .search,
      showsClearButton: true,
      state: .disabled,
      frame: frame,
      theme: .light,
      textMeasurer: measurer)
    #expect(disabledSearch.clearButtonRect == nil)
    #expect(disabledSearch.accessibility.actions.isEmpty)
  }

  @Test
  @MainActor
  func `focus ring and caret visibility obey focus, window activation, showsCaret, and disabled`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let frame = Rect(x: 0, y: 0, width: 160, height: 22)
    let caret = TextPosition(endOf: "Text")

    let renderWith: (ControlState, Bool) -> RenderedTextField = { state, showsCaret in
      renderer.render(
        label: "Field",
        text: "Text",
        placeholder: "",
        selection: TextRange(caret, caret),
        preedit: nil,
        caret: caret,
        showsCaret: showsCaret,
        state: state,
        frame: frame,
        theme: .light,
        textMeasurer: measurer)
    }

    let countFocusRings: (RenderedTextField) -> Int = { rendered in
      rendered.drawOps.filter {
        if case .strokeSquircle(_, _, let lineWidth, _) = $0 {
          return lineWidth == SequoiaTheme.light.radii.focusRingLineWidth
        }
        return false
      }.count
    }
    let hasCaret: (RenderedTextField) -> Bool = { rendered in
      rendered.drawOps.contains {
        if case .fillRect(let rect, _) = $0 { return rect == rendered.caretRect }
        return false
      }
    }

    let focusedActive = renderWith(ControlState(isFocused: true, appearsActive: true), true)
    let caretHidden = renderWith(ControlState(isFocused: true, appearsActive: true), false)
    let focusedInactive = renderWith(ControlState(isFocused: true, appearsActive: false), true)
    let focusedDisabled = renderWith(
      ControlState(isFocused: true, isDisabled: true, appearsActive: true), true)

    #expect(countFocusRings(focusedActive) == 1)
    #expect(hasCaret(focusedActive))

    #expect(countFocusRings(caretHidden) == 1)
    #expect(!hasCaret(caretHidden))

    #expect(countFocusRings(focusedInactive) == 0)
    #expect(!hasCaret(focusedInactive))

    #expect(countFocusRings(focusedDisabled) == 0)
    #expect(!hasCaret(focusedDisabled))
  }

  @Test
  @MainActor
  func `position for pointer x snaps cleanly across ASCII and multi-scalar graphemes`() {
    let renderer = SequoiaTextFieldRenderer()
    let measurer = FixedWidthTextMeasurer()
    let viewport = Rect(x: 20, y: 0, width: 200, height: 22)
    let style = TextStyle(families: ["Inter"], size: 13, color: .black)
    let charWidth = 13.0 * 0.6

    // Empty text always returns .start.
    #expect(
      renderer.position(
        forPointerX: 50,
        in: "",
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer) == .start)

    // ASCII clicks snap to nearest character boundary.
    let ascii = "ABCD"
    #expect(
      renderer.position(
        forPointerX: 10,
        in: ascii,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer) == .start)
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 1.4,
        in: ascii,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer)
        == TextPosition(ascii.index(ascii.startIndex, offsetBy: 1), in: ascii))
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 1.6,
        in: ascii,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer)
        == TextPosition(ascii.index(ascii.startIndex, offsetBy: 2), in: ascii))
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 20,
        in: ascii,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer) == TextPosition(endOf: ascii))

    // Non-zero scroll offset shifts the pointer lookup accordingly.
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 0.4,
        in: ascii,
        textViewport: viewport,
        scrollOffsetX: charWidth * 2.0,
        style: style,
        textMeasurer: measurer)
        == TextPosition(ascii.index(ascii.startIndex, offsetBy: 2), in: ascii))

    // Multi-scalar graphemes (combining acute accent + family ZWJ sequence) stay atomic caret stops.
    let graphemeText = "e\u{0301}\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}z"
    let stop1 = graphemeText.index(after: graphemeText.startIndex)
    let stop2 = graphemeText.index(after: stop1)
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 0.8,
        in: graphemeText,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer) == TextPosition(stop1, in: graphemeText))
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 1.7,
        in: graphemeText,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer) == TextPosition(stop2, in: graphemeText))
    #expect(
      renderer.position(
        forPointerX: viewport.x + charWidth * 3.0,
        in: graphemeText,
        textViewport: viewport,
        scrollOffsetX: 0,
        style: style,
        textMeasurer: measurer) == TextPosition(endOf: graphemeText))
  }
}
