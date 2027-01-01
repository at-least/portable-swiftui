import PortableSwiftUI
import PortableSwiftUIPlatform
import Testing

struct WindowChromeTests {
  private let windowSize = Size(width: 600, height: 400)

  @Test func trafficLightButtonsHitTestAccuratelyWithoutResizeOverlap() {
    let layout = WindowChromeLayout(
      windowSize: windowSize, state: WindowChromeState(title: "Sequoia", isFocused: true))
    #expect(layout.titlebarRect == Rect(x: 0, y: 0, width: 600, height: 28))
    #expect(layout.contentRect == Rect(x: 0, y: 28, width: 600, height: 372))

    #expect(layout.hitTest(Point(x: 14, y: 14)) == .trafficLight(.close))
    #expect(layout.hitTest(Point(x: 34, y: 14)) == .trafficLight(.minimize))
    #expect(layout.hitTest(Point(x: 54, y: 14)) == .trafficLight(.zoom))
    #expect(layout.hitTest(Point(x: 24, y: 14)) == .titlebar)
    #expect(layout.hitTest(Point(x: 300, y: 14)) == .titlebar)
    #expect(layout.hitTest(Point(x: 300, y: 100)) == .content)
  }

  @Test func eightWayResizeEdgesAndCursorShapesMatchWhenFloating() {
    let layout = WindowChromeLayout(
      windowSize: windowSize, state: WindowChromeState(title: "Floating", isFocused: true))

    let cases: [(Point, WindowResizeEdge, CursorShape)] = [
      (Point(x: 2, y: 2), .topLeft, .resizeNW),
      (Point(x: 598, y: 2), .topRight, .resizeNE),
      (Point(x: 2, y: 398), .bottomLeft, .resizeSW),
      (Point(x: 598, y: 398), .bottomRight, .resizeSE),
      (Point(x: 300, y: 2), .top, .resizeN),
      (Point(x: 300, y: 398), .bottom, .resizeS),
      (Point(x: 2, y: 200), .left, .resizeW),
      (Point(x: 598, y: 200), .right, .resizeE),
    ]

    for (point, expectedEdge, expectedCursor) in cases {
      #expect(layout.hitTest(point) == .resize(expectedEdge))
      #expect(layout.cursor(at: point) == expectedCursor)
    }
  }

  @Test func maximizedAndFullscreenDropResizeBordersAndCornerRounding() {
    let maximized = WindowChromeLayout(
      windowSize: windowSize,
      state: WindowChromeState(title: "Max", isFocused: true, isMaximized: true))
    #expect(maximized.cornerRadius == 0)
    #expect(maximized.hitTest(Point(x: 2, y: 2)) == .titlebar)
    #expect(maximized.hitTest(Point(x: 2, y: 200)) == .content)
    #expect(maximized.cursor(at: Point(x: 598, y: 398)) == .default)

    let fullscreen = WindowChromeLayout(
      windowSize: windowSize,
      state: WindowChromeState(title: "Full", isFocused: true, isFullscreen: true))
    #expect(fullscreen.cornerRadius == 0)
    #expect(fullscreen.titlebarRect.height == 0)
    #expect(fullscreen.contentRect == Rect(x: 0, y: 0, width: 600, height: 400))
    #expect(fullscreen.hitTest(Point(x: 14, y: 14)) == .content)
    #expect(fullscreen.drawOps().isEmpty)
  }

  @Test func drawOpsDistinguishActiveInactiveHoveredAndMaximizedStates() {
    let active = WindowChromeLayout(
      windowSize: windowSize,
      state: WindowChromeState(title: "Editor", isFocused: true)
    ).drawOps()
    let inactive = WindowChromeLayout(
      windowSize: windowSize,
      state: WindowChromeState(title: "Editor", isFocused: false)
    ).drawOps()
    let hovered = WindowChromeLayout(
      windowSize: windowSize,
      state: WindowChromeState(
        title: "Editor", isFocused: false, isHoveringTrafficLights: true, hoveredButton: .close)
    ).drawOps()
    let maximized = WindowChromeLayout(
      windowSize: windowSize,
      state: WindowChromeState(title: "Editor", isFocused: true, isMaximized: true)
    ).drawOps()

    // Active window uses Sequoia close red (#FF5F57); inactive uses muted neutral gray (0.80).
    let activeCloseColor = Color(red: 1.0, green: 0.373, blue: 0.341)
    let mutedColor = Color(red: 0.80, green: 0.80, blue: 0.80)
    #expect(
      active.contains {
        if case .fillRoundedRect(_, cornerRadius: 6, activeCloseColor) = $0 { return true }
        return false
      })
    #expect(
      inactive.contains {
        if case .fillRoundedRect(_, cornerRadius: 6, mutedColor) = $0 { return true }
        return false
      })
    // Hovering traffic lights on an inactive window restores active colors and adds hover symbol ops.
    #expect(hovered.count > inactive.count)
    #expect(
      hovered.contains {
        if case .fillRoundedRect(_, cornerRadius: 6, activeCloseColor) = $0 { return true }
        return false
      })
    // Maximized window draws a square titlebar fillRect instead of rounded top corners and omits the floating border.
    #expect(
      maximized.contains {
        if case .fillRect(Rect(x: 0, y: 0, width: 600, height: 28), _) = $0 { return true }
        return false
      })
    #expect(
      !maximized.contains {
        if case .strokeRoundedRect(_, cornerRadius: 10, lineWidth: 1, _) = $0 { return true }
        return false
      })
  }

  @Test func titlebarDoubleClickTrackerDetectsDoubleClickWithoutTripleClickFalsePositive() {
    var tracker = TitlebarClickTracker()
    let first = tracker.registerClick(at: Point(x: 200, y: 14), timeMilliseconds: 1000)
    #expect(!first)
    let second = tracker.registerClick(at: Point(x: 201, y: 14), timeMilliseconds: 1250)
    #expect(second)
    // Third click right after a double-click starts a fresh sequence rather than triggering again.
    let third = tracker.registerClick(at: Point(x: 201, y: 14), timeMilliseconds: 1400)
    #expect(!third)
    // Far-apart clicks do not count as a double-click.
    let far = tracker.registerClick(at: Point(x: 350, y: 14), timeMilliseconds: 1500)
    #expect(!far)
  }
}
