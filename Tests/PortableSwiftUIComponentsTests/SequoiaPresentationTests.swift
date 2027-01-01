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

private func isStrokeSquircle(_ op: DrawOp) -> Bool {
  if case .strokeSquircle = op { return true }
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
  var blurRadius: Double
  var color: Color
}

/// The shadow layers of `ops` in order, those of the presentation's corner radius.
private func shadows(in ops: [DrawOp]) -> [ShadowSpec] {
  ops.compactMap { op in
    guard
      case .blurShadow(_, let radius, let continuous, let offset, let blurRadius, _, let color) = op,
      radius == sequoiaPresentationCornerRadius, continuous
    else {
      return nil
    }
    return ShadowSpec(offset: offset, blurRadius: blurRadius, color: color)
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
            offset: Point(x: 0, y: 2), blurRadius: 6,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha * 0.6)),
          ShadowSpec(
            offset: Point(x: 0, y: 14), blurRadius: 30,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha)),
        ], "\(theme.colorScheme)")
      guard case .blurShadow(let shadowRect, _, _, _, _, _, _) = ops[0] else {
        Issue.record("expected a blurShadow first, found \(ops[0])")
        continue
      }
      #expect(shadowRect == frame)
      guard case .backdropBlur(let blurRect, let blurRadius, let sigma, let tint) = ops[2] else {
        Issue.record("expected the material's backdropBlur third, found \(ops[2])")
        continue
      }
      #expect(blurRect == frame)
      #expect(blurRadius == 12)
      #expect(sigma == material.sigma)
      #expect(tint == material.tint)
      guard
        case .strokeSquircle(let borderRect, let borderRadius, let lineWidth, let borderColor) =
          ops[3]
      else {
        Issue.record("expected the material's hairline fourth, found \(ops[3])")
        continue
      }
      #expect(borderRect == frame)
      #expect(borderRadius == 12)
      #expect(lineWidth == material.borderWidth)
      #expect(borderColor == material.borderColor)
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
            offset: Point(x: 0, y: 1), blurRadius: 4,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha * 0.5)),
          ShadowSpec(
            offset: Point(x: 0, y: 6), blurRadius: 16,
            color: Color(red: 0, green: 0, blue: 0, opacity: shadowColor.alpha * 0.8)),
        ], "\(theme.colorScheme)")
      guard case .blurShadow(let shadowRect, _, _, _, _, _, _) = ops[0] else {
        Issue.record("expected a blurShadow first, found \(ops[0])")
        continue
      }
      #expect(shadowRect == frame)
      guard case .backdropBlur(let blurRect, let blurRadius, _, let tint) = ops[2] else {
        Issue.record("expected the material's backdropBlur third, found \(ops[2])")
        continue
      }
      #expect(blurRect == frame)
      #expect(blurRadius == 12)
      #expect(tint == material.tint)
      guard case .strokeSquircle(_, let borderRadius, let lineWidth, let borderColor) = ops[3]
      else {
        Issue.record("expected the material's hairline fourth, found \(ops[3])")
        continue
      }
      #expect(borderRadius == 12)
      #expect(lineWidth == material.borderWidth)
      #expect(borderColor == material.borderColor)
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
    #expect(shadows(in: sheet).map(\.blurRadius) == [6, 30])
    #expect(shadows(in: light).map(\.blurRadius) == [4, 16])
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
    #expect(sheetOps.filter(isStrokeSquircle).count == 1)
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

  @Test func `the surfaces group their content under the material panel's node`() throws {
    let (_, tree) = render(SequoiaSheetSurface { Text("Alpha") }, theme: .light)
    let root = try #require(tree)
    #expect(root.children.map { $0.info.label } == ["Alpha", "popover", ""])
    let (_, popoverTree) = render(SequoiaPopoverSurface { Text("Alpha") }, theme: .light)
    let popoverRoot = try #require(popoverTree)
    #expect(popoverRoot.children.map { $0.info.label } == ["Alpha", "popover", ""])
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
