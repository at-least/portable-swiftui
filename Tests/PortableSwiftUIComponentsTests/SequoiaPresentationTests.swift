import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private func isBlurShadow(_ op: DrawOp) -> Bool {
  if case .blurShadow = op { return true }
  return false
}

private func isBackdropBlur(_ op: DrawOp) -> Bool {
  if case .backdropBlur = op { return true }
  return false
}

private func isInnerBorder(_ op: DrawOp) -> Bool {
  if case .innerBorder = op { return true }
  return false
}

private func isPlainCardFill(_ op: DrawOp) -> Bool {
  if case .fillSquircle(_, let radius, .white) = op {
    return radius == PresentationMetrics.plainCardCornerRadius
  }
  return false
}

private func isScrim(_ op: DrawOp) -> Bool {
  if case .fillRect(_, let color) = op { return color == PresentationMetrics.sheetScrim }
  return false
}

private func isText(_ op: DrawOp) -> Bool {
  if case .text = op { return true }
  return false
}

/// One blur shadow as drawn: where it is offset, how widely it is blurred and in what color.
private struct ShadowSpec: Equatable {
  var offset: Point
  var blurSigma: Double
  var color: Color
}

/// The shadow layers of `ops` in order, those of the presentation's corner radius.
private func shadows(in ops: [DrawOp]) -> [ShadowSpec] {
  ops.compactMap { op in
    guard
      case .blurShadow(_, let radius, let continuous, let offset, let blurSigma, _, let color) = op,
      radius == sequoiaPresentationCornerRadius, continuous
    else {
      return nil
    }
    return ShadowSpec(offset: offset, blurSigma: blurSigma, color: color)
  }
}

/// Renders `view` alone on a 200 x 100 surface in `theme`, and returns the frame's commands and the accessibility tree.
@MainActor
private func render<Content: View>(
  _ view: Content, theme: SequoiaTheme, size: Size = Size(width: 200, height: 100)
) -> (ops: [DrawOp], tree: AccessibilityNode?) {
  let graph = ViewGraph()
  var environment = EnvironmentValues()
  environment.sequoiaTheme = theme
  let surface = graph.addSurface(view, environment: environment)
  return (graph.render(surface: surface, in: size), graph.accessibilityTree(for: surface))
}

@MainActor
struct SequoiaPresentationTests {
  @Test
  func
    `sheet surface draws two blur shadows, the popover material at radius 12 and the content in labelPrimary, Light and Dark`()
  {
    for theme in [SequoiaTheme.light, .dark] {
      let (ops, _) = render(SequoiaSheetSurface { Text("Alpha") }, theme: theme)
      // The surface hugs its content: "Alpha" is 39 x 17 at the default measurer, centered on the surface.
      let frame = Rect(x: 80.5, y: 41.5, width: 39, height: 17)
      let material = SequoiaMaterialSurface().style(for: .popover, theme: theme)
      let shadowColor = theme.colors.shadowColor

      // Shadows: blurShadow, then the material's backdropBlur and hairline, then the content.
      #expect(ops.count == 5, "\(theme.colorScheme)")
      #expect(
        shadows(in: ops) == [
          ShadowSpec(
            offset: Point(x: 0, y: 2), blurSigma: 6,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha * 0.6)),
          ShadowSpec(
            offset: Point(x: 0, y: 14), blurSigma: 30,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha)),
        ], "\(theme.colorScheme)")
      guard case .blurShadow(let shadowRect, _, _, _, _, _, _) = ops[0] else {
        Issue.record("expected a blurShadow first, found \(ops[0])")
        continue
      }
      #expect(shadowRect == frame)
      guard case .backdropBlur(let blurRect, let cornerRadius, let sigma, let tint) = ops[2] else {
        Issue.record("expected the material's backdropBlur third, found \(ops[2])")
        continue
      }
      #expect(blurRect == frame)
      #expect(cornerRadius == 12)
      #expect(sigma == material.sigma)
      #expect(tint == material.tint)
      guard
        case .innerBorder(let borderRect, let borderRadius, _, let lineWidth, let borderStops) =
          ops[3]
      else {
        Issue.record("expected the material's hairline fourth, found \(ops[3])")
        continue
      }
      #expect(borderRect == frame)
      #expect(borderRadius == 12)
      #expect(lineWidth == material.borderWidth)
      #expect(borderStops == material.borderStops)
      guard case .text(_, let style, _, _) = ops[4] else {
        Issue.record("expected the content's text last, found \(ops[4])")
        continue
      }
      #expect(style.color == theme.colors.labelPrimary)
    }

    let (light, _) = render(SequoiaSheetSurface { Text("Alpha") }, theme: .light)
    let (dark, _) = render(SequoiaSheetSurface { Text("Alpha") }, theme: .dark)
    #expect(light.snapshot != dark.snapshot)
  }

  @Test
  func `popover surface draws two lighter blur shadows under the same material, Light and Dark`() {
    for theme in [SequoiaTheme.light, .dark] {
      let (ops, _) = render(SequoiaPopoverSurface { Text("Alpha") }, theme: theme)
      let frame = Rect(x: 80.5, y: 41.5, width: 39, height: 17)
      let material = SequoiaMaterialSurface().style(for: .popover, theme: theme)
      let shadowColor = theme.colors.shadowColor

      #expect(ops.count == 5, "\(theme.colorScheme)")
      #expect(
        shadows(in: ops) == [
          ShadowSpec(
            offset: Point(x: 0, y: 1), blurSigma: 4,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha * 0.5)),
          ShadowSpec(
            offset: Point(x: 0, y: 6), blurSigma: 16,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha * 0.8)),
        ], "\(theme.colorScheme)")
      guard case .blurShadow(let shadowRect, _, _, _, _, _, _) = ops[0] else {
        Issue.record("expected a blurShadow first, found \(ops[0])")
        continue
      }
      #expect(shadowRect == frame)
      guard case .backdropBlur(let blurRect, let cornerRadius, _, let tint) = ops[2] else {
        Issue.record("expected the material's backdropBlur third, found \(ops[2])")
        continue
      }
      #expect(blurRect == frame)
      #expect(cornerRadius == 12)
      #expect(tint == material.tint)
      guard case .innerBorder(_, let borderRadius, _, let lineWidth, let borderStops) = ops[3]
      else {
        Issue.record("expected the material's hairline fourth, found \(ops[3])")
        continue
      }
      #expect(borderRadius == 12)
      #expect(lineWidth == material.borderWidth)
      #expect(borderStops == material.borderStops)
      guard case .text(_, let style, _, _) = ops[4] else {
        Issue.record("expected the content's text last, found \(ops[4])")
        continue
      }
      #expect(style.color == theme.colors.labelPrimary)
    }

    let (light, _) = render(SequoiaPopoverSurface { Text("Alpha") }, theme: .light)
    let (dark, _) = render(SequoiaPopoverSurface { Text("Alpha") }, theme: .dark)
    #expect(light.snapshot != dark.snapshot)
    // A sheet's shadow is the deeper one: the two surfaces differ in the Light theme too.
    let (sheet, _) = render(SequoiaSheetSurface { Text("Alpha") }, theme: .light)
    #expect(sheet.snapshot != light.snapshot)
    #expect(shadows(in: sheet).map(\.blurSigma) == [6, 30])
    #expect(shadows(in: light).map(\.blurSigma) == [4, 16])
  }

  @Test
  func
    `the Sequoia surfaces are presentation chrome, so a sheet or popover presenting one draws no plain card`()
    throws
  {
    let sheetChrome: any PresentationChromeView = SequoiaSheetSurface { EmptyView() }
    let popoverChrome: any PresentationChromeView = SequoiaPopoverSurface { EmptyView() }
    #expect(type(of: sheetChrome) == SequoiaSheetSurface<EmptyView>.self)
    #expect(type(of: popoverChrome) == SequoiaPopoverSurface<EmptyView>.self)

    @MainActor
    func presentedOps(presentSheet: Bool) -> [DrawOp] {
      let model = PresentationFlag()
      let graph = ViewGraph()
      var environment = EnvironmentValues()
      environment.sequoiaTheme = .dark
      let surface = graph.addSurface(
        Color.white.frame(width: 100, height: 40)
          .sheet(isPresented: model.showSheetBinding) {
            SequoiaSheetSurface { Text("Alpha") }
          }
          .popover(
            isPresented: model.showPopoverBinding, attachmentAnchor: .rect(.bounds), arrowEdge: .top
          ) {
            SequoiaPopoverSurface { Text("Beta") }
          },
        environment: environment)
      if presentSheet {
        model.showSheet = true
      } else {
        model.showPopover = true
      }
      return graph.render(surface: surface, in: Size(width: 300, height: 200))
    }

    let sheetOps = presentedOps(presentSheet: true)
    #expect(sheetOps.filter(isScrim).count == 1)
    #expect(!sheetOps.contains(where: isPlainCardFill))
    #expect(sheetOps.filter(isBlurShadow).count == 2)
    #expect(sheetOps.filter(isBackdropBlur).count == 1)
    #expect(sheetOps.filter(isInnerBorder).count == 1)
    #expect(sheetOps.filter(isText).map { text(of: $0) } == ["Alpha"])

    let popoverOps = presentedOps(presentSheet: false)
    #expect(!popoverOps.contains(where: isScrim))
    #expect(!popoverOps.contains(where: isPlainCardFill))
    #expect(popoverOps.filter(isBlurShadow).count == 2)
    #expect(popoverOps.filter(isBackdropBlur).count == 1)
    // No scrim over a popover, and the view it is attached to is still painted under it.
    #expect(popoverOps.first == .fillRect(Rect(x: 100, y: 80, width: 100, height: 40), .white))
    #expect(popoverOps.filter(isText).map { text(of: $0) } == ["Beta"])
    // The popover's shadows are cast around its surface: below the view it is attached to, 6 points under it where
    // an arrow at the top edge points up at the view, and centered on it.
    let surfaceFrames = popoverOps.filter(isBlurShadow).compactMap { frame(of: $0) }
    #expect(surfaceFrames.count == 2)
    let surfaceFrame = try #require(surfaceFrames.first)
    #expect(surfaceFrame.y == 80 + 40 + PresentationMetrics.popoverSpacing)
    #expect(surfaceFrame.x + surfaceFrame.width / 2 == 150)
  }

  @Test
  func
    `the surfaces group their content, the material panel's node and the shadows' as siblings over one frame`()
    throws
  {
    // What a surface is in the accessibility tree: childless siblings, the content's nodes from the leading edge, then
    // the material panel, a group named for the material's role, then the shadows, a group with no name, the panel
    // and the shadows over the frame of the whole content. The panel is the background of the content, so it comes
    // after the content's nodes, not around them: the surface groups them beside its own two.
    func expectSurface(
      _ tree: AccessibilityNode?, content: [String], material: String,
      where frameOf: (AccessibilityNode) -> Bool
    ) throws {
      let root = try #require(tree)
      #expect(root.children.map { $0.info.label } == content + [material, ""])
      for node in root.children {
        #expect(frameOf(node), "\(node.info.label.debugDescription) lies at \(node.info.bounds)")
        #expect(node.children.isEmpty, "\(node.info.label.debugDescription)")
      }
      let panel = try #require(root.children.dropFirst(content.count).first)
      #expect(panel.info.role == .group)
      #expect(panel.info.actions == [])
    }
    // "Alpha" is 39 x 17 at the default measurer, centered on the 200 x 100 surface: everything is over that frame.
    let frame = Rect(x: 80.5, y: 41.5, width: 39, height: 17)
    let (_, sheetTree) = render(SequoiaSheetSurface { Text("Alpha") }, theme: .light)
    try expectSurface(sheetTree, content: ["Alpha"], material: "popover") {
      $0.info.bounds == frame
    }
    let (_, popoverTree) = render(SequoiaPopoverSurface { Text("Alpha") }, theme: .light)
    try expectSurface(popoverTree, content: ["Alpha"], material: "popover") {
      $0.info.bounds == frame
    }

    // Two views of the content are two siblings before the panel's node, each over its own place, "Beta" a stack's
    // spacing under "Alpha", the two centered on the surface as one 39 x 42 content; the panel and the shadows are
    // over the frame of both.
    let (_, stackedTree) = render(
      SequoiaSheetSurface {
        Text("Alpha")
        Text("Beta")
      }, theme: .light)
    let both = Rect(x: 80.5, y: 29, width: 39, height: 42)
    try expectSurface(stackedTree, content: ["Alpha", "Beta"], material: "popover") { node in
      node.info.bounds == Rect(x: 80.5, y: 29, width: 39, height: 17)
        || node.info.bounds == Rect(x: 80.5, y: 54, width: 31.2, height: 17)
        || node.info.bounds == both
    }
  }

  @Test
  func `a surface of several views stacks them 8 pt apart from the leading edge, over one panel`()
    throws
  {
    // "Alpha" is 39 and "Beta" 31.2 wide, 17 tall; stacked a stack's spacing apart they are 39 x 42, centered.
    let surface = Rect(x: 80.5, y: 29, width: 39, height: 42)
    for theme in [SequoiaTheme.light, .dark] {
      let (sheetOps, sheetTree) = render(
        SequoiaSheetSurface {
          Text("Alpha")
          Text("Beta")
        }, theme: theme)
      let sheetRoot = try #require(sheetTree, "\(theme.colorScheme)")
      #expect(
        sheetRoot.children.map { $0.info.label } == ["Alpha", "Beta", "popover", ""],
        "\(theme.colorScheme)")
      #expect(
        sheetRoot.children.map { $0.info.bounds }
          == [
            Rect(x: 80.5, y: 29, width: 39, height: 17),
            Rect(x: 80.5, y: 54, width: 31.2, height: 17),
            surface, surface,
          ], "\(theme.colorScheme)")
      // The shadows, the material and the hairline are drawn over the one frame of both, the texts where their nodes are.
      #expect(shadows(in: sheetOps).map { $0.offset.y } == [2, 14], "\(theme.colorScheme)")
      #expect(
        sheetOps.filter(isBlurShadow).allSatisfy { frame(of: $0) == surface },
        "\(theme.colorScheme)")
      #expect(
        sheetOps.filter(isBackdropBlur).map { rect(of: $0) } == [surface], "\(theme.colorScheme)")
      #expect(
        sheetOps.filter(isInnerBorder).map { rect(of: $0) } == [surface], "\(theme.colorScheme)")

      let (popoverOps, popoverTree) = render(
        SequoiaPopoverSurface {
          Text("Alpha")
          Text("Beta")
        }, theme: theme)
      let popoverRoot = try #require(popoverTree, "\(theme.colorScheme)")
      #expect(
        popoverRoot.children.map { $0.info.bounds }
          == [
            Rect(x: 80.5, y: 29, width: 39, height: 17),
            Rect(x: 80.5, y: 54, width: 31.2, height: 17),
            surface, surface,
          ], "\(theme.colorScheme)")
      #expect(
        popoverOps.filter(isBlurShadow).allSatisfy { frame(of: $0) == surface },
        "\(theme.colorScheme)")
    }
  }

  @Test func `a sheet presenting a sheet surface of a fixed width draws no plain card around it`()
    throws
  {
    let model = PresentationFlag()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.white.frame(width: 100, height: 40)
        .sheet(isPresented: model.showSheetBinding) {
          SequoiaSheetSurface { Text("Alpha") }.frame(width: 240)
        })
    model.showSheet = true
    let ops = graph.render(surface: surface, in: Size(width: 300, height: 200))
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The sheet is 240 pt wide and as tall as the surface; the surface's own chrome is around the text in the middle
    // of it, its two shadows, its material and its hairline, and no plain white card of the sheet's anywhere.
    let sheet = try #require(tree.children.first)
    #expect(sheet.info.label == "Sheet")
    #expect(sheet.info.bounds == Rect(x: 30, y: 91.5, width: 240, height: 17))
    #expect(ops.filter(isScrim).count == 1)
    #expect(!ops.contains(where: isPlainCardFill))
    #expect(
      ops.filter(isBlurShadow).map { frame(of: $0) } == [
        Rect(x: 130.5, y: 91.5, width: 39, height: 17),
        Rect(x: 130.5, y: 91.5, width: 39, height: 17),
      ])
    #expect(
      ops.filter(isBackdropBlur).map { rect(of: $0) } == [
        Rect(x: 130.5, y: 91.5, width: 39, height: 17)
      ])
    #expect(
      ops.filter(isInnerBorder).map { rect(of: $0) } == [
        Rect(x: 130.5, y: 91.5, width: 39, height: 17)
      ])
    #expect(ops.filter(isText).map { text(of: $0) } == ["Alpha"])
  }
}

private func text(of op: DrawOp) -> String? {
  if case .text(let string, _, _, _) = op { return string }
  return nil
}

private func frame(of op: DrawOp) -> Rect? {
  if case .blurShadow(let rect, _, _, _, _, _, _) = op { return rect }
  return nil
}

private func rect(of op: DrawOp) -> Rect? {
  switch op {
  case .fillRect(let rect, _), .fillSquircle(let rect, _, _),
    .blurShadow(let rect, _, _, _, _, _, _), .backdropBlur(let rect, _, _, _),
    .innerBorder(let rect, _, _, _, _):
    return rect
  default:
    return nil
  }
}

/// What the chrome test presents: an `@Observable` model, read under observation by the node presenting.
@Observable
@MainActor
private final class PresentationFlag {
  var showSheet = false
  var showPopover = false

  var showSheetBinding: Binding<Bool> {
    Binding(get: { self.showSheet }, set: { self.showSheet = $0 })
  }

  var showPopoverBinding: Binding<Bool> {
    Binding(get: { self.showPopover }, set: { self.showPopover = $0 })
  }
}
