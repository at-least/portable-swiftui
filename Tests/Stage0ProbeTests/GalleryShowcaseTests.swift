import PortableSwiftUI
import Testing

import struct Foundation.URL

@testable import PortableSwiftUIComponents
@testable import PortableSwiftUIGallery

private func findAccessibilityNode(label: String, in root: AccessibilityNode) -> AccessibilityNode?
{
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findAccessibilityNode(label: label, in: child) { return found }
  }
  return nil
}

private func hasNode(_ label: String, in tree: AccessibilityNode?) -> Bool {
  tree.flatMap { findAccessibilityNode(label: label, in: $0) } != nil
}

/// The node labeled `label` under `tree`, or the test ends saying that none is.
private func requireNode(_ label: String, tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    tree.flatMap { findAccessibilityNode(label: label, in: $0) },
    "no accessibility node is labeled \"\(label)\"")
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

/// Presses and releases the primary button at the center of `node`.
@MainActor
private func click(
  _ graph: ViewGraph, surface: SurfaceID, _ node: AccessibilityNode, timestamp: Double = 0
) {
  let point = center(of: node.info.bounds)
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.1))
}

private func drawnStrings(in ops: [DrawOp]) -> [String] {
  ops.compactMap { op in
    guard case .text(let string, _, _, _) = op else { return nil }
    return string
  }
}

/// What an `OpenURLAction` of a test was asked: the URLs, those it left to the system with the environment it was
/// given for each, and whether each was said to be opened.
private final class OpenedURLs {
  var urls: [URL] = []
  var environments: [[String: String]] = []

  /// An action that leaves every URL to a system that opens nothing and keeps what it is given.
  @MainActor
  var action: OpenURLAction {
    OpenURLAction(
      handler: { url in
        self.urls.append(url)
        return .systemAction
      },
      system: { _, environment, completion in
        self.environments.append(environment)
        completion(true)
      })
  }
}

/// The rects a `Color` view fills, as `background(_:)` draws one: the whole clip, or a rect.
private func fills(of color: Color, in ops: [DrawOp]) -> [Rect?] {
  ops.compactMap { op in
    switch op {
    case .fill(let fillColor) where fillColor == color: return .some(nil)
    case .fillRect(let rect, let fillColor) where fillColor == color: return rect
    default: return nil
    }
  }
}

/// Every number of `op`: the coordinates and sizes of its rects and points, its radii, widths, sigmas, opacities,
/// degrees, and the components of its colors, which a NaN or an infinity in any of makes a frame Impeller cannot
/// draw.
private func numbers(of op: DrawOp) -> [Double] {
  func rectNumbers(_ rect: Rect) -> [Double] { [rect.x, rect.y, rect.width, rect.height] }
  func pointNumbers(_ point: Point) -> [Double] { [point.x, point.y] }
  func colorNumbers(_ color: Color) -> [Double] {
    [color.red, color.green, color.blue, color.alpha]
  }
  func stopNumbers(_ stops: [GradientStop]) -> [Double] {
    stops.flatMap { [$0.location] + colorNumbers($0.color) }
  }
  func styleNumbers(_ style: TextStyle) -> [Double] {
    [style.size, style.letterSpacing] + colorNumbers(style.color)
  }
  return switch op {
  case .save, .restore: []
  case .translate(let x, let y): [x, y]
  case .clip(let rect): rectNumbers(rect)
  case .fill(let color): colorNumbers(color)
  case .fillRect(let rect, let color): rectNumbers(rect) + colorNumbers(color)
  case .fillRoundedRect(let rect, let radius, let color):
    rectNumbers(rect) + [radius] + colorNumbers(color)
  case .strokeRoundedRect(let rect, let radius, let width, let color):
    rectNumbers(rect) + [radius, width] + colorNumbers(color)
  case .shadow(let rect, let radius, let elevation, let color):
    rectNumbers(rect) + [radius, elevation] + colorNumbers(color)
  case .text(_, let style, let at, let width): styleNumbers(style) + pointNumbers(at) + [width]
  case .scale(let x, let y): [x, y]
  case .rotate(let degrees): [degrees]
  case .saveLayer(let bounds, let opacity): rectNumbers(bounds) + [opacity]
  case .backdropBlur(let rect, let radius, let sigma, let tint):
    rectNumbers(rect) + [radius, sigma] + colorNumbers(tint)
  case .clipRoundedRect(let rect, let radius, _): rectNumbers(rect) + [radius]
  case .fillSquircle(let rect, let radius, let color):
    rectNumbers(rect) + [radius] + colorNumbers(color)
  case .strokeSquircle(let rect, let radius, let width, let color):
    rectNumbers(rect) + [radius, width] + colorNumbers(color)
  case .fillLinearGradient(let rect, let radius, _, let start, let end, let stops):
    rectNumbers(rect) + [radius] + pointNumbers(start) + pointNumbers(end) + stopNumbers(stops)
  case .blurShadow(let rect, let radius, _, let offset, let sigma, let spread, let color):
    rectNumbers(rect) + [radius] + pointNumbers(offset) + [sigma, spread] + colorNumbers(color)
  case .innerBorder(let rect, let radius, _, let width, let stops):
    rectNumbers(rect) + [radius, width] + stopNumbers(stops)
  case .image(_, let rect): rectNumbers(rect)
  }
}

/// Every color `ops` draw with: a fill, a stroke, a text, a shadow, a layer, a blur's tint and a gradient's stops.
private func colors(in ops: [DrawOp]) -> [Color] {
  ops.flatMap { op -> [Color] in
    switch op {
    case .fill(let color): [color]
    case .fillRect(_, let color), .fillRoundedRect(_, _, let color), .fillSquircle(_, _, let color):
      [color]
    case .strokeRoundedRect(_, _, _, let color), .strokeSquircle(_, _, _, let color): [color]
    case .shadow(_, _, _, let color), .backdropBlur(_, _, _, let color),
      .blurShadow(_, _, _, _, _, _, let color):
      [color]
    case .text(_, let style, _, _): [style.color]
    case .fillLinearGradient(_, _, _, _, _, let stops): stops.map(\.color)
    case .innerBorder(_, _, _, _, let stops): stops.map(\.color)
    case .save, .restore, .translate, .clip, .scale, .rotate, .saveLayer, .clipRoundedRect, .image:
      []
    }
  }
}

/// The size `main.swift` gives the showcase's window.
private let showcaseSize = Size(width: 840, height: 640)

/// The window as tall as the page it scrolls, so that every control of the page lies in the viewport and a click on
/// it reaches it: in the 640 pt window the page is about 1,250 pt long, and what lies below the fold takes no pointer.
private let wholePageSize = Size(width: 840, height: 1_300)

/// What the root page shows, whoever lays it out: the header's link, appearance and menu, the table and its
/// headers, the search field, the form's controls, the editor and its buttons, the status and the grid's controls.
private let rootLabels = [
  "About this showcase", "Appearance", "Actions",
  "Filter components", "Table", "Component", "Year", "Layer",
  "Font", "Line height", "Fallback", "Accent", "Blue", "Purple", "Orange", "Advanced",
  "Showcase editor", "Focus the editor", "Blur the editor", "Editor focus",
  "Picker", "Menu", "Label", "Link", "ContentUnavailableView",
]

/// `GalleryShowcaseRootView`, the `--showcase` page of `PortableSwiftUIGallery`, in a `ViewGraph` over `FixedWidthTextMeasurer`,
/// which asks nothing of a renderer: that it mounts, lays out, draws and is reachable in both themes, and that its
/// controls do what they say.
@MainActor
struct GalleryShowcaseTests {
  private func mounted(_ scheme: ColorScheme) -> (graph: ViewGraph, surface: SurfaceID) {
    let graph = ViewGraph()
    let surface = graph.addSurface(GalleryShowcaseRootView(initialColorScheme: scheme))
    return (graph, surface)
  }

  /// The showcase mounted in the whole-page window and drawn once, so that its tree is laid out.
  private func mountedWholePage(_ scheme: ColorScheme) throws -> (
    graph: ViewGraph, surface: SurfaceID
  ) {
    let (graph, surface) = mounted(scheme)
    _ = graph.render(surface: surface, in: wholePageSize)
    return (graph, surface)
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func `the showcase mounts, lays out and draws finite ops in Light and Dark`(scheme: ColorScheme)
    throws
  {
    let (graph, surface) = mounted(scheme)
    let ops = graph.render(surface: surface, in: showcaseSize)

    // It draws a page of ops, every number of every one finite.
    #expect(ops.count > 200)
    for op in ops {
      for number in numbers(of: op) {
        #expect(number.isFinite, "\(op) holds \(number)")
      }
    }
    // The theme the page was given colors it: the window background is the scheme's, and the two materials blur.
    let theme: SequoiaTheme = scheme == .light ? .light : .dark
    #expect(!fills(of: theme.colors.windowBackground, in: ops).isEmpty)
    #expect(ops.filter { if case .backdropBlur = $0 { true } else { false } }.count >= 2)
    // Every control of the page is in the tree, laid out with a place and a size.
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(!tree.children.isEmpty)
    for label in rootLabels {
      let bounds = try requireNode(label, tree: tree).info.bounds
      #expect(bounds.width > 0, "\(label) is laid out with no width")
      #expect(bounds.height > 0, "\(label) is laid out with no height")
      #expect(bounds.x >= 0, "\(label) lies at \(bounds)")
      #expect(bounds.y >= 0, "\(label) lies at \(bounds)")
      #expect(bounds.maxX <= showcaseSize.width, "\(label) lies at \(bounds)")
    }
    // The navigation bar shows the page's title and subtitle, and the status bar what it is sorted by.
    let strings = drawnStrings(in: ops)
    #expect(strings.contains("Showcase"))
    #expect(strings.contains("macOS Sequoia controls, Wave 4 and Wave 5"))
    #expect(strings.contains("Sorted by Component"))
    #expect(strings.contains(scheme == .light ? "Light" : "Dark"))
  }

  @Test func `the page draws a different frame in Dark than in Light`() throws {
    let light = mounted(.light)
    let dark = mounted(.dark)
    let lightOps = light.graph.render(surface: light.surface, in: showcaseSize)
    let darkOps = dark.graph.render(surface: dark.surface, in: showcaseSize)
    #expect(lightOps != darkOps)
  }

  @Test
  func `a click on the about link pushes the about page under its own title, and Back pops it`()
    throws
  {
    let (graph, surface) = mounted(.light)
    _ = graph.render(surface: surface, in: showcaseSize)
    let link = try requireNode("About this showcase", tree: graph.accessibilityTree(for: surface))
    #expect(link.info.role == .button)

    click(graph, surface: surface, link)
    let pushedOps = graph.render(surface: surface, in: showcaseSize)
    let pushed = try #require(graph.accessibilityTree(for: surface))
    // The about page replaces the root page whole: its own title, subtitle and link, and none of the table.
    let strings = drawnStrings(in: pushedOps)
    #expect(strings.contains("About"))
    #expect(strings.contains("What this window shows"))
    #expect(hasNode("Back", in: pushed))
    #expect(hasNode("The Swift Programming Language", in: pushed))
    #expect(hasNode("Renderer", in: pushed))
    #expect(!hasNode("Table", in: pushed))
    #expect(!hasNode("About this showcase", in: pushed))

    click(graph, surface: surface, try requireNode("Back", tree: pushed))
    _ = graph.render(surface: surface, in: showcaseSize)
    let popped = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Table", in: popped))
    #expect(!hasNode("Back", in: popped))
  }

  @Test
  func
    `the about page's link hands the system the window's environment variables, as Windows needs SystemRoot`()
    throws
  {
    let opened = OpenedURLs()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      GalleryShowcaseRootView.windowRootView(environment: ["SystemRoot": "C:\\Windows"])
        .environment(\.openURL, opened.action))
    _ = graph.render(surface: surface, in: showcaseSize)
    click(
      graph, surface: surface,
      try requireNode("About this showcase", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: showcaseSize)
    click(
      graph, surface: surface,
      try requireNode("The Swift Programming Language", tree: graph.accessibilityTree(for: surface))
    )
    // The link opens the Swift site, and the system is given the window's environment with it, not none.
    let site = try #require(URL(string: "https://www.swift.org"))
    #expect(opened.urls == [site])
    #expect(opened.environments == [["SystemRoot": "C:\\Windows"]])
  }

  @Test
  func `a click on the Year header sorts the table by year, and the status bar names the column`()
    throws
  {
    let (graph, surface) = mounted(.light)
    _ = graph.render(surface: surface, in: showcaseSize)
    // Sorted by name at first: the first row is ContentUnavailableView.
    #expect(
      try requireNode("Row 0", tree: graph.accessibilityTree(for: surface)).children.map(
        \.info.label)
        == ["ContentUnavailableView", "2023", "Feedback"])

    click(
      graph, surface: surface, try requireNode("Year", tree: graph.accessibilityTree(for: surface)))
    let ops = graph.render(surface: surface, in: showcaseSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The least year first, the header's value says forward, and the status bar follows the sort order.
    #expect(
      try requireNode("Row 0", tree: tree).children.map(\.info.label) == ["Form", "2019", "Layout"])
    #expect(try requireNode("Year", tree: tree).info.value == "forward")
    #expect(drawnStrings(in: ops).contains("Sorted by Year"))
  }

  @Test
  func
    `a second click on the Year header reverses the order and the status bar still names Year, and the Layer header names Layer`()
    throws
  {
    let (graph, surface) = mounted(.light)
    _ = graph.render(surface: surface, in: showcaseSize)
    click(
      graph, surface: surface, try requireNode("Year", tree: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: showcaseSize)
    click(
      graph, surface: surface, try requireNode("Year", tree: graph.accessibilityTree(for: surface)))
    let reversedOps = graph.render(surface: surface, in: showcaseSize)
    let reversed = try #require(graph.accessibilityTree(for: surface))
    // The greatest year first, the header's value says reverse, and the status bar names the column whatever the
    // order it is sorted in.
    #expect(
      try requireNode("Row 0", tree: reversed).children.map(\.info.label)
        == ["ContentUnavailableView", "2023", "Feedback"])
    #expect(try requireNode("Year", tree: reversed).info.value == "reverse")
    #expect(drawnStrings(in: reversedOps).contains("Sorted by Year"))

    click(
      graph, surface: surface, try requireNode("Layer", tree: graph.accessibilityTree(for: surface))
    )
    let layerOps = graph.render(surface: surface, in: showcaseSize)
    let byLayer = try #require(graph.accessibilityTree(for: surface))
    // Sorted by layer, the least first; its header says forward, Year's sorts nothing more, and the status bar
    // names Layer.
    #expect(
      try requireNode("Row 0", tree: byLayer).children.map(\.info.label)
        == ["Material", "2021", "Appearance"])
    #expect(try requireNode("Layer", tree: byLayer).info.value == "forward")
    #expect(try requireNode("Year", tree: byLayer).info.value == nil)
    #expect(drawnStrings(in: layerOps).contains("Sorted by Layer"))
    #expect(!drawnStrings(in: layerOps).contains("Sorted by Component"))
  }

  @Test
  func `Command-E gives the editor the focus and Shift-Command-E takes it, as the status bar says`()
    throws
  {
    let (graph, surface) = mounted(.dark)
    _ = graph.render(surface: surface, in: showcaseSize)
    let focus = "Editor focus"
    #expect(
      try requireNode(focus, tree: graph.accessibilityTree(for: surface)).info.value
        == "not focused")
    #expect(graph.focusedID(for: surface) == nil)

    #expect(graph.sendKeyPress(surface: surface, key: "e", characters: "e", modifiers: [.command]))
    _ = graph.render(surface: surface, in: showcaseSize)
    #expect(
      try requireNode(focus, tree: graph.accessibilityTree(for: surface)).info.value == "focused")
    #expect(graph.focusedID(for: surface) != nil)
    #expect(
      try requireNode("Showcase editor", tree: graph.accessibilityTree(for: surface)).info.actions
        .contains(.focus))

    #expect(
      graph.sendKeyPress(
        surface: surface, key: "e", characters: "e", modifiers: [.command, .shift]))
    _ = graph.render(surface: surface, in: showcaseSize)
    #expect(
      try requireNode(focus, tree: graph.accessibilityTree(for: surface)).info.value
        == "not focused")
    #expect(graph.focusedID(for: surface) == nil)
  }

  @Test func `a search that finds nothing shows the unavailable view in the table's place`() throws
  {
    let (graph, surface) = try mountedWholePage(.light)
    click(
      graph, surface: surface,
      try requireNode("Filter components", tree: graph.accessibilityTree(for: surface)))
    #expect(graph.sendTextCommitted(surface: surface, "zzz"))
    _ = graph.render(surface: surface, in: wholePageSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("No Results", in: tree))
    #expect(!hasNode("Table", in: tree))

    // Escape clears the field, and the filter reads either way: "TABLE" finds the one row whose name holds it.
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(graph.sendTextCommitted(surface: surface, "TABLE"))
    _ = graph.render(surface: surface, in: wholePageSize)
    let filtered = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Table", in: filtered))
    #expect(!hasNode("No Results", in: filtered))
    #expect(
      try requireNode("Row 0", tree: filtered).children.map(\.info.label) == [
        "Table", "2022", "Data",
      ])
    #expect(!hasNode("Row 1", in: filtered))
    #expect(drawnStrings(in: graph.render(surface: surface, in: wholePageSize)).contains("TABLE"))
  }

  @Test func `the accent picker recolors the page, as the grid's symbols are drawn in it`() throws {
    let (graph, surface) = try mountedWholePage(.light)
    let before = colors(in: graph.render(surface: surface, in: wholePageSize))
    click(
      graph, surface: surface,
      try requireNode("Purple", tree: graph.accessibilityTree(for: surface)))
    let after = colors(in: graph.render(surface: surface, in: wholePageSize))
    // The page draws the blue accent at first and no purple; the purple one after the pick, and less blue, as the
    // link, the segmented control, the checkmark and the grid's symbols take the theme's accent. What stays blue is
    // the highlighter's color of a number, which is the highlighter's own.
    let blue = AccentColor.blue.color(for: .light)
    let purple = AccentColor.purple.color(for: .light)
    #expect(before.contains(blue))
    #expect(!before.contains(purple))
    #expect(after.contains(purple))
    #expect(after.filter { $0 == blue }.count < before.filter { $0 == blue }.count)
    #expect(
      try requireNode("Accent", tree: graph.accessibilityTree(for: surface)).info.value == "Purple")
  }

  // MARK: - Highlighter

  @Test
  func
    `the highlighter ends a string at the quote after an escaped backslash, and starts a word at an underscore`()
  {
    // `let s = "\\" + "x"`: the first string ends at the quote after its two backslashes, and the second is a span
    // of its own.
    let strings = SwiftHighlighter.spans(of: #"let s = "\\" + "x""#, in: SwiftHighlighter.light)
      .filter {
        $0.color == SwiftHighlighter.light.string
      }
    #expect(strings.map(\.range) == [8..<12, 15..<18])
    // A backslash escapes the quote after it, and two backslashes escape nothing: the first string holds its escaped
    // quote, the second ends at the quote after its escaped backslash, and the third is its own.
    let escaped = SwiftHighlighter.spans(of: #""a\"b" "c\\" "d""#, in: SwiftHighlighter.light)
      .filter {
        $0.color == SwiftHighlighter.light.string
      }
    #expect(escaped.map(\.range) == [0..<6, 7..<12, 13..<16])
    // A word starts at an underscore, as Swift lets one: `_if` is no keyword, and `let` is.
    let keywords = SwiftHighlighter.spans(of: "let _if = 1", in: SwiftHighlighter.light).filter {
      $0.color == SwiftHighlighter.light.keyword
    }
    #expect(keywords.map(\.range) == [0..<3])
  }

  @Test func `the highlighter knows associatedtype, and no word assoc`() {
    let keywords = { (line: String) in
      SwiftHighlighter.spans(of: line, in: SwiftHighlighter.light)
        .filter { $0.color == SwiftHighlighter.light.keyword }
        .map(\.range)
    }
    #expect(keywords("associatedtype Item: Hashable") == [0..<14])
    #expect(keywords("assoc x") == [])
    // The comment and the string are colored, and the keyword in neither.
    let sample = SwiftHighlighter.spans(of: "let x = \"let\" // let", in: SwiftHighlighter.dark)
    #expect(sample.map(\.range) == [0..<3, 8..<13, 14..<20])
    #expect(
      sample.map(\.color)
        == [
          SwiftHighlighter.dark.keyword, SwiftHighlighter.dark.string,
          SwiftHighlighter.dark.comment,
        ])
  }
}
