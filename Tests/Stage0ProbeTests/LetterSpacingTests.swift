import Impeller
import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

/// Verifies the patched `at-least/impeller-natives` C interop additions: letter spacing,
/// `Paragraph.rects(forRange:)`, and bounded `VulkanSwapchain.nextSurface(timeoutNanoseconds:)`.
@MainActor
struct LetterSpacingTests {
  private func makeLayout(_ text: String, letterSpacing: Double, width: Double = 1_000) throws
    -> TextLayout
  {
    let fonts = try TestFonts.registry()
    let style = TextStyle(
      families: TestFonts.families,
      size: 20,
      color: PortableSwiftUI.Color(red: 0, green: 0, blue: 0),
      letterSpacing: letterSpacing)
    return try TextLayout(text, style: style, width: width, fonts: fonts)
  }

  @Test func positiveLetterSpacingWidensAndNegativeNarrows() throws {
    let tight = try makeLayout("PortableSwiftUI", letterSpacing: -0.5)
    let normal = try makeLayout("PortableSwiftUI", letterSpacing: 0)
    let wide = try makeLayout("PortableSwiftUI", letterSpacing: 4.0)
    #expect(tight.width < normal.width)
    #expect(wide.width > normal.width + 20)
  }

  @Test func rectsForRangeCoversSingleLineMultiLineAndCJK() throws {
    let context = try TypographyContext()
    try context.register(
      try FontFile(path: TestFonts.path("NotoSans-Regular.ttf")), family: TestFonts.latin)
    try context.register(
      try FontFile(path: TestFonts.path("NotoSansTC-Regular.otf")), family: TestFonts.chinese)

    let builder = try ParagraphBuilder(context)
    let latinStyle = try ParagraphStyle()
    latinStyle.setFontFamily(TestFonts.latin)
    latinStyle.setFontSize(20)
    builder.pushStyle(latinStyle)
    builder.addText("Greet world")
    builder.popStyle()
    let single = try builder.build(width: 1_000)

    let emptyBoxes = single.rects(forRange: UTF16Range(start: 2, end: 2))
    #expect(emptyBoxes.isEmpty)

    let wordBoxes = single.rects(forRange: UTF16Range(start: 0, end: 5))
    #expect(wordBoxes.count == 1)
    let firstBox = try #require(wordBoxes.first)
    #expect(firstBox.rect.width > 20)
    #expect(firstBox.rect.height > 10)
    #expect(firstBox.direction == .leftToRight)

    let cjkBuilder = try ParagraphBuilder(context)
    let cjkStyle = try ParagraphStyle()
    cjkStyle.setFontFamily(TestFonts.chinese)
    cjkStyle.setFontSize(20)
    cjkBuilder.pushStyle(cjkStyle)
    cjkBuilder.addText("哈囉世界\n第二行")
    cjkBuilder.popStyle()
    let multi = try cjkBuilder.build(width: 50)
    let spanBoxes = multi.rects(forRange: UTF16Range(start: 0, end: 8))
    #expect(spanBoxes.count >= 2)
    #expect(spanBoxes.allSatisfy { $0.rect.width > 0 })
    #expect(spanBoxes.allSatisfy { $0.rect.height > 0 })
  }

  @Test(
    .enabled(
      if: Machine.isLinux,
      "VK_EXT_headless_surface swapchain acquisition is verified on Linux lavapipe"))
  func headlessSwapchainSupportsBoundedAcquireTimeout() throws {
    let context = try Context.vulkan(instanceExtensions: ["VK_EXT_headless_surface"])
    let swapchain = try VulkanSwapchain.headless(
      context: context, size: PixelSize(width: 64, height: 64))
    let surface = swapchain.nextSurface(timeoutNanoseconds: 5_000_000_000)
    #expect(surface != nil)
    swapchain.size = PixelSize(width: 96, height: 48)
    let resized = swapchain.nextSurface(timeoutNanoseconds: 5_000_000_000)
    #expect(resized != nil)
    #expect(swapchain.imageSize == PixelSize(width: 96, height: 48))
  }
}
