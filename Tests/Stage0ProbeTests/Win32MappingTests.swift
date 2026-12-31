import SwiftOneUI
import Testing

@testable import Impeller
@testable import SwiftOneUIPlatform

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
    #expect(Win32KeyMapping.key(forVirtualKey: 0x42) == nil)
    #expect(Win32KeyMapping.key(forVirtualKey: 0x70) == nil)
  }

  @Test func hitTestMappingCoversEightWayResizeTrafficLightsTitlebarAndContent() {
    let size = Size(width: 600, height: 400)
    let floating = WindowChromeState(title: "Sequoia", isFocused: true)

    let resizeCases: [(SwiftOneUI.Point, Int32)] = [
      (SwiftOneUI.Point(x: 2, y: 2), Win32HitTestMapping.htTopLeft),
      (SwiftOneUI.Point(x: 598, y: 2), Win32HitTestMapping.htTopRight),
      (SwiftOneUI.Point(x: 2, y: 398), Win32HitTestMapping.htBottomLeft),
      (SwiftOneUI.Point(x: 598, y: 398), Win32HitTestMapping.htBottomRight),
      (SwiftOneUI.Point(x: 300, y: 2), Win32HitTestMapping.htTop),
      (SwiftOneUI.Point(x: 300, y: 398), Win32HitTestMapping.htBottom),
      (SwiftOneUI.Point(x: 2, y: 200), Win32HitTestMapping.htLeft),
      (SwiftOneUI.Point(x: 598, y: 200), Win32HitTestMapping.htRight),
    ]
    for (point, expectedCode) in resizeCases {
      #expect(
        Win32HitTestMapping.hitTestCode(at: point, windowSize: size, state: floating)
          == expectedCode)
    }

    // Traffic lights return HTCLIENT so clicks reach the custom close/minimize/zoom handlers.
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 14, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 34, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 54, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)

    // Draggable titlebar returns HTCAPTION; content returns HTCLIENT.
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 300, y: 14), windowSize: size, state: floating)
        == Win32HitTestMapping.htCaption)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 300, y: 120), windowSize: size, state: floating)
        == Win32HitTestMapping.htClient)
  }

  @Test func hitTestMappingDisablesResizeEdgesWhenMaximizedOrFullscreen() {
    let size = Size(width: 600, height: 400)
    let maximized = WindowChromeState(title: "Max", isFocused: true, isMaximized: true)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 2, y: 2), windowSize: size, state: maximized)
        == Win32HitTestMapping.htCaption)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 2, y: 200), windowSize: size, state: maximized)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 598, y: 398), windowSize: size, state: maximized)
        == Win32HitTestMapping.htClient)

    let fullscreen = WindowChromeState(title: "Full", isFocused: true, isFullscreen: true)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 2, y: 2), windowSize: size, state: fullscreen)
        == Win32HitTestMapping.htClient)
    #expect(
      Win32HitTestMapping.hitTestCode(
        at: SwiftOneUI.Point(x: 300, y: 14), windowSize: size, state: fullscreen)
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
}
