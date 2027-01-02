import Testing

@testable import PortableSwiftUI

private let canvas = Size(width: 200, height: 200)
private let center = Point(x: 100, y: 100)
private let corner = Point(x: 10, y: 10)

/// The style the pointer has at `point` over `view`, laid out in `canvas`.
@MainActor
private func style<Content: View>(_ view: Content, at point: Point = center) -> PointerStyle? {
  let graph = ViewGraph()
  let surface = graph.addSurface(view)
  _ = graph.render(surface: surface, in: canvas)
  return graph.activePointerStyle(surface: surface, at: point)
}

@MainActor
private func block(_ side: Double) -> some View {
  Color.red.frame(width: side, height: side)
}

@MainActor
struct PointerStyleTests {
  @Test func theInnermostStyleWins() {
    let view = block(40).pointerStyle(.link).frame(width: 100, height: 100)
      .pointerStyle(.crosshair)
    #expect(style(view) == .link)
    // Between the inner view and the outer one's edge, the outer one's alone.
    #expect(style(view, at: Point(x: 60, y: 100)) == .crosshair)
    #expect(style(view, at: corner) == nil)
  }

  @Test func aViewWithNoStyleGivesNone() {
    #expect(style(block(100)) == nil)
    #expect(style(block(100).pointerStyle(nil)) == nil)
    // `nil` inside leaves the style around it.
    #expect(style(block(100).pointerStyle(nil).pointerStyle(.link)) == .link)
  }

  @Test func theFrontmostViewWithAStyleWinsAndOneWithoutHidesNone() {
    let stacked = ZStack {
      block(100).pointerStyle(.link)
      block(100).pointerStyle(.grabIdle)
    }
    #expect(style(stacked) == .grabIdle)
    let covered = ZStack {
      block(100).pointerStyle(.link)
      block(100)
    }
    #expect(style(covered) == .link)
  }

  @Test func aViewThatTakesNoHitTestingOrIsDisabledGivesNoStyle() {
    let behind = ZStack {
      block(100).pointerStyle(.link)
      block(100).pointerStyle(.grabIdle).allowsHitTesting(false)
    }
    #expect(style(behind) == .link)
    #expect(style(block(100).pointerStyle(.link).allowsHitTesting(false)) == nil)
    #expect(style(block(100).pointerStyle(.link).disabled(true)) == nil)
  }

  @Test func thePartAClipTakesOffGivesNoStyle() {
    let view = block(100).pointerStyle(.link).frame(width: 40, height: 40).clipped()
    #expect(style(view) == .link)
    #expect(style(view, at: Point(x: 60, y: 100)) == nil)
  }

  @Test func theStyleFollowsWhereAnOffsetDrawsTheView() {
    let view = block(40).pointerStyle(.link).offset(x: 60, y: 0)
    #expect(style(view, at: Point(x: 160, y: 100)) == .link)
    #expect(style(view) == nil)
  }

  @Test func aSheetKeepsTheStylesUnderItOut() {
    let view = block(200).pointerStyle(.link)
      .sheet(isPresented: .constant(true)) { block(40).pointerStyle(.crosshair) }
    let graph = ViewGraph()
    let surface = graph.addSurface(view)
    for _ in 0..<3 { _ = graph.render(surface: surface, in: canvas) }
    let sheetCenter = graph.activePointerStyle(surface: surface, at: center)
    #expect(sheetCenter == .crosshair)
    #expect(graph.activePointerStyle(surface: surface, at: corner) == nil)
  }

  @Test func aHiddenMountedViewGivesNoStyle() {
    let view = ZStack {
      block(100).pointerStyle(.link)
      block(100).pointerStyle(.grabIdle).hiddenMounted(true)
    }
    #expect(style(view) == .link)
    #expect(style(block(100).pointerStyle(.link).hiddenMounted(true)) == nil)
  }

  @Test func aStyleTakenAwayIsGoneAndAnUnknownSurfaceHasNone() {
    let graph = ViewGraph()
    let surface = graph.addSurface(block(100).pointerStyle(.link))
    _ = graph.render(surface: surface, in: canvas)
    #expect(graph.activePointerStyle(surface: surface, at: center) == .link)
    for given: PointerStyle? in [nil, .crosshair, nil] {
      graph.updateSurface(surface, with: block(100).pointerStyle(given))
      _ = graph.render(surface: surface, in: canvas)
      #expect(graph.activePointerStyle(surface: surface, at: center) == given)
    }
    graph.updateSurface(surface, with: block(100).pointerStyle(.link))
    _ = graph.render(surface: surface, in: canvas)
    graph.updateSurface(surface, with: block(100))
    _ = graph.render(surface: surface, in: canvas)
    #expect(graph.activePointerStyle(surface: surface, at: center) == nil)
    graph.removeSurface(surface)
    #expect(graph.activePointerStyle(surface: surface, at: center) == nil)
  }
}
