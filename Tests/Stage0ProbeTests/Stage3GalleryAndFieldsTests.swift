import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIGallery
import PortableSwiftUIImpeller
import TestSupport
import Testing

/// Tier 3 verification of `PortableSwiftUIGallery` (Light/Dark golden PNGs) and Stage 3 Wayland text fields/IME probe.
@MainActor
@Suite(.serialized)
struct Stage3GalleryAndFieldsTests {
  /// The gallery as its program draws it on a 2x display: the bundled Inter first, the repo's Noto subsets for what
  /// it lacks, in 1280x1024 pixels for 640x512 points.
  private func renderAndVerify(colorScheme: ColorScheme, snapshotName: String) throws {
    let fonts = try SharedOffscreenRenderer.fonts(.inter)
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.interFamilies
    let surface = graph.addSurface(
      GalleryRootView(initialColorScheme: colorScheme),
      environment: environment)

    let size = Size(width: 640, height: 512)
    let ops = graph.render(surface: surface, in: size)
    try measurer.takeError()

    let renderer = try SharedOffscreenRenderer.renderer(.inter)
    let image = try renderer.image(of: ops, size: size, scale: 2)
    try #require(image.width == 1280)
    try #require(image.height == 1024)
    try SnapshotBaselines.verifyPlatform(image, named: snapshotName)
  }

  @Test func `gallery renders bit exact golden PNG in light mode`() throws {
    try renderAndVerify(colorScheme: .light, snapshotName: "stage3-gallery-light")
  }

  @Test func `gallery renders bit exact golden PNG in dark mode`() throws {
    try renderAndVerify(colorScheme: .dark, snapshotName: "stage3-gallery-dark")
  }

  /// The gallery's accessibility tree, laid out as its program lays it out.
  private func galleryTree() throws -> AccessibilityNode {
    let measurer = ImpellerTextMeasurer(fonts: try TestFonts.registryWithInter())
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.interFamilies
    let surface = graph.addSurface(
      GalleryRootView(initialColorScheme: .light),
      environment: environment)
    _ = graph.render(surface: surface, in: Size(width: 640, height: 512))
    try measurer.takeError()
    return try #require(graph.accessibilityTree(for: surface))
  }

  /// The Gallery's card is 600x472 pt in the middle of the 640x512 pt window, 20 pt from each of its edges, and its
  /// content starts 20 pt below the card's top edge: the 600x472 pt frame is the padded content's, inside the
  /// `MaterialPanel`, so the material is as tall as the card, and not only as tall as what it holds, placed in the
  /// middle of the card.
  @Test func `the gallery's card fills its 600x472 pt with its content from its top edge`() throws {
    let tree = try galleryTree()
    let card = try #require(node(labelled: SequoiaMaterialRole.popover.rawValue, in: tree))
    #expect(card.info.bounds == Rect(x: 20, y: 20, width: 600, height: 472))
    let title = try #require(node(labelled: "PortableSwiftUI Gallery", in: tree))
    #expect(title.info.bounds.y == card.info.bounds.y + 20)
  }

  /// Where macOS 15.7.7 puts a control of the same window, from the card's top left corner: its middle from top to
  /// bottom, and how wide it is where that was measured.
  struct Placed: Sendable, CustomTestStringConvertible {
    var label: String
    var x: Double
    var width: Double?
    var centerY: Double

    static let all = [
      Placed(label: "Increment", x: 20, width: 79, centerY: 123),
      Placed(label: "Reset", x: 107, width: 52, centerY: 123),
      Placed(label: "Delete", x: 167, width: 57, centerY: 123),
      Placed(label: "Auto Sync", x: 20, width: nil, centerY: 156),
      Placed(label: "Update Mode", x: 20, width: nil, centerY: 188),
      Placed(label: "Level", x: 20, width: 260, centerY: 237),
      Placed(label: "Sync Progress", x: 20, width: 260, centerY: 262),
      Placed(label: "Open File...", x: 20, width: 87, centerY: 293),
      Placed(label: "Username", x: 314, width: 260, centerY: 122.5),
      Placed(label: "Password", x: 314, width: 260, centerY: 154.5),
      Placed(label: "Search items", x: 314, width: 260, centerY: 186.5),
    ]

    var testDescription: String { label }
  }

  /// The columns fill the card's 560 pt between its paddings and no more, so the left one begins at the padding and
  /// the header's segmented control ends at it; a control's middle is at most a point from the measured one.
  @Test(arguments: Placed.all)
  func `the gallery's controls lie where macOS puts them`(placed: Placed) throws {
    let tree = try galleryTree()
    let card = try #require(node(labelled: SequoiaMaterialRole.popover.rawValue, in: tree))
    let bounds = try #require(node(labelled: placed.label, in: tree)).info.bounds
    #expect(bounds.x - card.info.bounds.x == placed.x)
    if let width = placed.width { #expect(bounds.width == width) }
    #expect(abs(bounds.y + bounds.height / 2 - card.info.bounds.y - placed.centerY) <= 1)

    let segmented = try #require(node(labelled: "Appearance", in: tree))
    #expect(segmented.info.bounds.maxX == card.info.bounds.maxX - 20)
  }

  /// The radio buttons stand 12 pt apart, each as wide as its own label asks.
  @Test func `the gallery's radio buttons are 12 pt apart`() throws {
    let measurer = ImpellerTextMeasurer(fonts: try TestFonts.registryWithInter())
    var theme = SequoiaTheme.light
    theme.typography.families = TestFonts.interFamilies
    let widths = ["Automatic", "Manual"].map {
      SequoiaRadioRenderer().width(of: $0, theme: theme, textMeasurer: measurer)
    }
    try measurer.takeError()
    let group = try #require(node(labelled: "Update Mode", in: try galleryTree()))
    #expect(group.info.bounds.width == widths[0] + 12 + widths[1])
  }

  private func node(labelled label: String, in root: AccessibilityNode) -> AccessibilityNode? {
    if root.info.label == label { return root }
    for child in root.children {
      if let found = node(labelled: label, in: child) { return found }
    }
    return nil
  }

  @Test(
    .enabled(
      if: Machine.isLinux,
      "the native Wayland Stage 3 text fields probe runs on Linux under headless weston"))
  func `stage3 text fields and IME probe runs end to end under headless weston`() async throws {
    let report = try await ProbeApp.run("stage3-fields", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.text("note_after_ime") == "Swift你好")
    #expect(try report.text("clipboard_roundtrip") == "true")
    #expect(try report.text("undo_worked") == "true")
    #expect(try report.text("secure_redacted") == "true")
    #expect(try report.text("secure_copy_refused") == "true")
    #expect(try report.text("search_cleared") == "true")
    #expect(try report.text("ime_stopped_on_blur") == "true")
    #expect(try report.text("graphics_threads_left") == "[]")
  }
}
