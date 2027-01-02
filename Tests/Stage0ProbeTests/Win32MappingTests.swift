import PortableSwiftUI
import Testing

@testable import Impeller
@testable import PortableSwiftUIPlatform

struct Win32MappingTests {
  @Test func keyMappingTranslatesAllSupportedVirtualKeys() {
    let cases: [(UInt32, Key)] = [
      (Win32KeyMapping.vkLeft, .left),
      (Win32KeyMapping.vkRight, .right),
      (Win32KeyMapping.vkUp, .up),
      (Win32KeyMapping.vkDown, .down),
      (Win32KeyMapping.vkHome, .home),
      (Win32KeyMapping.vkEnd, .end),
      (Win32KeyMapping.vkPrior, .pageUp),
      (Win32KeyMapping.vkNext, .pageDown),
      (Win32KeyMapping.vkBack, .backspace),
      (Win32KeyMapping.vkDelete, .delete),
      (Win32KeyMapping.vkReturn, .enter),
      (Win32KeyMapping.vkEscape, .escape),
      (Win32KeyMapping.vkTab, .tab),
      (Win32KeyMapping.vkSpace, .space),
      (0x41, .a),
      (0x43, .c),
      (0x56, .v),
      (0x58, .x),
      (0x5A, .z),
    ]
    for (virtualKey, expected) in cases {
      #expect(Win32KeyMapping.key(forVirtualKey: virtualKey) == expected)
    }
    #expect(Win32KeyMapping.key(forVirtualKey: 0x00) == nil)
    // The number pad's 0 and F1.
    #expect(Win32KeyMapping.key(forVirtualKey: 0x60) == nil)
    #expect(Win32KeyMapping.key(forVirtualKey: 0x70) == nil)
  }

  @Test func win32ReportsEveryLetterAndDigitWithAndWithoutModifiers() {
    let letters: [Key] = [
      .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w,
      .x,
      .y, .z,
    ]
    let digits: [Key] = [
      .digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
    ]
    let cases =
      Array(zip(UInt32(0x41)...0x5A, letters)) + Array(zip(UInt32(0x30)...0x39, digits))
    let held: [(Set<UInt32>, KeyModifiers)] = [
      ([], []),
      ([Win32ModifierKeys.vkShift], [.shift]),
      ([Win32ModifierKeys.vkControl], [.control]),
      ([Win32ModifierKeys.vkLeftWindows], [.command]),
    ]
    for (down, modifiers) in held {
      var state = Win32KeyboardState()
      // The first message reports the modifiers, so that the ones below are the key's alone.
      _ = state.keyDown(virtualKey: 0) { down.contains($0) }
      for (virtualKey, key) in cases {
        #expect(
          state.keyDown(virtualKey: virtualKey) { down.contains($0) } == [.keyDown(key, modifiers)])
        #expect(
          state.keyUp(virtualKey: virtualKey) { down.contains($0) } == [.keyUp(key, modifiers)])
      }
    }
  }

  @Test func hitTestMappingCoversEightWayResizeTrafficLightsTitlebarAndContent() {
    let size = Size(width: 600, height: 400)
    let floating = WindowChromeState(title: "Sequoia", isFocused: true)

    let resizeCases: [(PortableSwiftUI.Point, Int32)] = [
      (PortableSwiftUI.Point(x: 2, y: 2), Win32HitTestMapping.htTopLeft),
      (PortableSwiftUI.Point(x: 598, y: 2), Win32HitTestMapping.htTopRight),
      (PortableSwiftUI.Point(x: 2, y: 398), Win32HitTestMapping.htBottomLeft),
      (PortableSwiftUI.Point(x: 598, y: 398), Win32HitTestMapping.htBottomRight),
      (PortableSwiftUI.Point(x: 300, y: 2), Win32HitTestMapping.htTop),
      (PortableSwiftUI.Point(x: 300, y: 398), Win32HitTestMapping.htBottom),
      (PortableSwiftUI.Point(x: 2, y: 200), Win32HitTestMapping.htLeft),
      (PortableSwiftUI.Point(x: 598, y: 200), Win32HitTestMapping.htRight),
    ]
    for (point, expectedCode) in resizeCases {
      #expect(
        Win32HitTestMapping.hitTestCode(at: point, windowSize: size, state: floating)
          == expectedCode)
    }

    // Traffic lights return HTCLIENT so clicks reach the custom close/minimize/zoom handlers.
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 14, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 34, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 54, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)

    // Draggable titlebar returns HTCAPTION; content returns HTCLIENT.
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 300, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htCaption)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 300, y: 120), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)
  }

  @Test func hitTestMappingDisablesResizeEdgesWhenMaximizedOrFullscreen() {
    let size = Size(width: 600, height: 400)
    let maximized = WindowChromeState(title: "Max", isFocused: true, isMaximized: true)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 2, y: 2), windowSize: size, state: maximized)
        == Win32HitTestMapping.htCaption)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 2, y: 200), windowSize: size, state: maximized)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 598, y: 398), windowSize: size, state: maximized)
        == Win32HitTestMapping.htClient)

    let fullscreen = WindowChromeState(title: "Full", isFocused: true, isFullscreen: true)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 2, y: 2), windowSize: size, state: fullscreen)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: PortableSwiftUI.Point(x: 300, y: 14), windowSize: size, state: fullscreen)
        == Win32HitTestMapping.htClient)
  }

  @Test func surrogateAssemblerDecodesBmpAndSupplementaryScalars() {
    var assembler = Win32SurrogateAssembler()
    #expect(assembler.feed(0x0041) == "A")
    #expect(assembler.feed(0x4E2D) == "中")
    #expect(!assembler.hasPendingHighSurrogate)

    // Emoji 😀 (U+1F600): high 0xD83D, low 0xDE00.
    #expect(assembler.feed(0xD83D) == nil)
    #expect(assembler.hasPendingHighSurrogate)
    #expect(assembler.feed(0xDE00) == "😀")
    #expect(!assembler.hasPendingHighSurrogate)

    // CJK Extension B 𠮷 (U+20BB7): high 0xD842, low 0xDFB7.
    #expect(assembler.feed(0xD842) == nil)
    #expect(assembler.feed(0xDFB7) == "𠮷")
    #expect(!assembler.hasPendingHighSurrogate)
  }

  @Test func surrogateAssemblerDiscardsOrphanedSurrogatesSafely() {
    var assembler = Win32SurrogateAssembler()

    // Orphaned low surrogate is ignored.
    #expect(assembler.feed(0xDE00) == nil)
    #expect(!assembler.hasPendingHighSurrogate)
    #expect(assembler.feed(0x0061) == "a")

    // Orphaned high surrogate followed by BMP scalar discards the high surrogate and emits the BMP scalar.
    #expect(assembler.feed(0xD83D) == nil)
    #expect(assembler.feed(0x0042) == "B")
    #expect(!assembler.hasPendingHighSurrogate)

    // Two consecutive high surrogates discard the first and pair the second with the following low surrogate.
    #expect(assembler.feed(0xD83D) == nil)
    #expect(assembler.feed(0xD842) == nil)
    #expect(assembler.feed(0xDFB7) == "𠮷")
    #expect(!assembler.hasPendingHighSurrogate)

    // Explicit reset clears any pending high surrogate.
    #expect(assembler.feed(0xD83D) == nil)
    assembler.reset()
    #expect(!assembler.hasPendingHighSurrogate)
    #expect(assembler.feed(0xDE00) == nil)
  }

  @Test func preferredWin32SurfaceFormatsFiltersRgbaWhenBgraIsAvailable() {
    let bgra = VulkanInterposer.SurfaceFormat(format: 44, colorSpace: 0)
    let rgba = VulkanInterposer.SurfaceFormat(format: 37, colorSpace: 0)
    let bgraSrgb = VulkanInterposer.SurfaceFormat(format: 50, colorSpace: 0)

    #expect(
      VulkanInterposer.preferredWin32SurfaceFormats([bgra, rgba, bgraSrgb]) == [bgra, bgraSrgb])
    #expect(VulkanInterposer.preferredWin32SurfaceFormats([rgba, bgraSrgb]) == [rgba, bgraSrgb])
    #expect(VulkanInterposer.preferredWin32SurfaceFormats([rgba]) == [rgba])
  }

  @Test func strippedSetContextLParamClearsOnlyTheShowUICompositionWindowFlag() {
    let show = Win32ImeMapping.iscShowUICompositionWindow
    #expect(show == 0x8000_0000)

    // The flag alone, set or not.
    #expect(Win32ImeMapping.strippedSetContextLParam(show) == 0)
    #expect(Win32ImeMapping.strippedSetContextLParam(0) == 0)

    // The other ISC_* bits of the high word and the low word stay: they say which parts of the UI to show.
    let otherFlags: Int64 = 0x0001_0000 | 0x0002_0000 | 0x0004_0000 | 0x0008_0000
    #expect(Win32ImeMapping.strippedSetContextLParam(show | otherFlags) == otherFlags)
    #expect(Win32ImeMapping.strippedSetContextLParam(otherFlags) == otherFlags)
    let lowWord: Int64 = 0x0000_0005
    #expect(
      Win32ImeMapping.strippedSetContextLParam(show | otherFlags | lowWord)
        == (otherFlags | lowWord))

    // Bits above the flag's are kept too: the flag is bit 31, not the sign.
    let upper: Int64 = 0x0000_0100_0000_0000
    #expect(Win32ImeMapping.strippedSetContextLParam(upper | show) == upper)
  }

  @Test func candidateExcludeRectScalesTheCaretToPixels() {
    let caret = PortableSwiftUI.Rect(x: 40, y: 100, width: 2, height: 18)

    // 1x: the points as pixels.
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: caret, scale: 1)
        == (left: 40, top: 100, right: 42, bottom: 118))
    // 1.5x.
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: caret, scale: 1.5)
        == (left: 60, top: 150, right: 63, bottom: 177))
    // 2x.
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: caret, scale: 2)
        == (left: 80, top: 200, right: 84, bottom: 236))

    // Half a pixel rounds away from zero, on each edge by itself.
    let half = PortableSwiftUI.Rect(x: 40.5, y: 100.25, width: 1.5, height: 18.5)
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: half, scale: 1.5)
        == (left: 61, top: 150, right: 63, bottom: 178))

    // A caret with no width or height still excludes one pixel.
    let empty = PortableSwiftUI.Rect(x: 10, y: 20, width: 0, height: 0)
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: empty, scale: 2)
        == (left: 20, top: 40, right: 21, bottom: 41))

    // A scale below a quarter is taken as a quarter, so a pixel never rounds to nothing.
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: empty, scale: 0)
        == (left: 3, top: 5, right: 4, bottom: 6))
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: empty, scale: -1)
        == (left: 3, top: 5, right: 4, bottom: 6))

    // The rectangle is as wide and tall as the scaled caret.
    let wide = PortableSwiftUI.Rect(x: 0, y: 0, width: 100.4, height: 30.6)
    #expect(
      Win32ImeMapping.candidateExcludeRect(caretInSurface: wide, scale: 1.25)
        == (left: 0, top: 0, right: 126, bottom: 38))
  }

  @Test func compositionSelectionTakesTheFirstRunOfTargetCharacters() throws {
    // "你好世界": one UTF-16 unit each. The attribute bytes are 0x00 ATTR_INPUT, 0x02 ATTR_CONVERTED, and the two
    // the selection is made of: 0x01 ATTR_TARGET_CONVERTED and 0x03 ATTR_TARGET_NOTCONVERTED.
    let text = "你好世界"
    let converted = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x02, 0x02, 0x01, 0x00], utf16Cursor: 3, in: text))
    let expected = TextRange(
      try TextPosition(UTF16Offset(2), in: text), try TextPosition(UTF16Offset(3), in: text))
    #expect(converted == expected)

    // ATTR_TARGET_NOTCONVERTED marks the characters whose reading is still being chosen.
    let notConverted = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x00, 0x03, 0x03], utf16Cursor: 3, in: text))
    #expect(
      notConverted
        == TextRange(
          try TextPosition(UTF16Offset(1), in: text), try TextPosition(UTF16Offset(3), in: text)))

    // A run of mixed target bytes, and one that does not start at the beginning.
    let mixed = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x02, 0x01, 0x03, 0x00, 0x01], utf16Cursor: 0, in: text))
    #expect(
      mixed
        == TextRange(
          try TextPosition(UTF16Offset(1), in: text), try TextPosition(UTF16Offset(3), in: text)))

    // No target byte: the collapsed caret at the cursor position.
    let fallback = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x02, 0x02, 0x02, 0x02], utf16Cursor: 2, in: text))
    let caret = try TextPosition(UTF16Offset(2), in: text)
    #expect(fallback == TextRange(caret, caret))
    let noAttributes = try #require(
      Win32ImeMapping.compositionSelection(attributes: [], utf16Cursor: 4, in: text))
    #expect(noAttributes == TextRange(TextPosition(endOf: text), TextPosition(endOf: text)))

    // No target byte and no usable cursor: nothing.
    #expect(
      Win32ImeMapping.compositionSelection(attributes: [0x02], utf16Cursor: nil, in: text) == nil)
    #expect(
      Win32ImeMapping.compositionSelection(attributes: [0x02], utf16Cursor: -1, in: text) == nil)
  }

  @Test func compositionSelectionRoundsSurrogatePairsAndOffcutsToWholeCharacters() throws {
    // "𠮷好": "𠮷" is two UTF-16 units; the attributes have one byte per unit.
    let text = "𠮷好"
    let whole = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x01, 0x01, 0x02], utf16Cursor: 2, in: text))
    #expect(
      whole
        == TextRange(
          try TextPosition(UTF16Offset(0), in: text), try TextPosition(UTF16Offset(2), in: text)))

    // A run that ends inside the surrogate pair takes the whole character.
    let insidePair = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x01, 0x02, 0x02], utf16Cursor: 0, in: text))
    #expect(
      insidePair
        == TextRange(
          try TextPosition(UTF16Offset(0), in: text), try TextPosition(UTF16Offset(2), in: text)))

    // A cursor inside the pair rounds up to after it; one past the end stops at the end.
    let cursorInPair = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x02, 0x02, 0x02], utf16Cursor: 1, in: text))
    let afterPair = try TextPosition(UTF16Offset(2), in: text)
    #expect(cursorInPair == TextRange(afterPair, afterPair))
    let pastEnd = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x02, 0x02, 0x02], utf16Cursor: 99, in: text))
    let end = TextPosition(endOf: text)
    #expect(pastEnd == TextRange(end, end))

    // Attributes longer than the text are read only as far as the text; a target run past its end is empty.
    #expect(
      Win32ImeMapping.compositionSelection(
        attributes: [0x02, 0x02, 0x02, 0x01, 0x01], utf16Cursor: nil, in: text) == nil)

    // A combining sequence is one character: a run that ends between its scalars takes the whole character.
    let combining = "e\u{301}f"
    let combined = try #require(
      Win32ImeMapping.compositionSelection(
        attributes: [0x01, 0x02, 0x02], utf16Cursor: 3, in: combining))
    let afterE = try TextPosition(UTF16Offset(2), in: combining)
    #expect(combined == TextRange(.start, afterE))
  }
}
