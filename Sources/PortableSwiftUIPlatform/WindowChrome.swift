public import PortableSwiftUI

public enum TrafficLightButton: Hashable, Sendable, CaseIterable {
  case close
  case minimize
  case zoom
}

/// Visual and interactive state of the macOS Sequoia client-side window chrome.
public struct WindowChromeState: Hashable, Sendable {
  public var title: String
  public var isFocused: Bool
  public var isMaximized: Bool
  public var isFullscreen: Bool
  public var isResizing: Bool
  public var isSuspended: Bool
  public var isHoveringTrafficLights: Bool
  public var hoveredButton: TrafficLightButton?
  public var pressedButton: TrafficLightButton?
  /// When true, draws the 28 pt macOS Sequoia CSD titlebar (hidden automatically in fullscreen).
  public var showsTitlebar: Bool

  public init(
    title: String = "",
    isFocused: Bool = true,
    isMaximized: Bool = false,
    isFullscreen: Bool = false,
    isResizing: Bool = false,
    isSuspended: Bool = false,
    isHoveringTrafficLights: Bool = false,
    hoveredButton: TrafficLightButton? = nil,
    pressedButton: TrafficLightButton? = nil,
    showsTitlebar: Bool = true
  ) {
    self.title = title
    self.isFocused = isFocused
    self.isMaximized = isMaximized
    self.isFullscreen = isFullscreen
    self.isResizing = isResizing
    self.isSuspended = isSuspended
    self.isHoveringTrafficLights = isHoveringTrafficLights
    self.hoveredButton = hoveredButton
    self.pressedButton = pressedButton
    self.showsTitlebar = showsTitlebar
  }

  /// True when the window uses square corners (maximized or fullscreen).
  public var hasSquareCorners: Bool { isMaximized || isFullscreen }

  /// True when 8-way interactive resize edges are active.
  public var allowsInteractiveResize: Bool { !isMaximized && !isFullscreen }

  /// True when the titlebar itself is visible.
  public var isTitlebarVisible: Bool { showsTitlebar && !isFullscreen }
}

public enum WindowChromeHit: Hashable, Sendable {
  case resize(WindowResizeEdge)
  case trafficLight(TrafficLightButton)
  case titlebar
  case content
}

/// Pure-Swift macOS Sequoia Client-Side Decoration (CSD) geometry, hit-testing, cursor mapping, and `DrawOp` encoder.
public struct WindowChromeLayout: Hashable, Sendable {
  public static let titlebarHeight: Double = 28
  public static let floatingCornerRadius: Double = 10
  public static let resizeBorderWidth: Double = 5
  public static let resizeCornerLength: Double = 12
  public static let trafficLightDiameter: Double = 12
  public static let trafficLightSpacing: Double = 20
  public static let trafficLightOriginX: Double = 8
  public static let trafficLightOriginY: Double = 8

  public let windowSize: Size
  public let state: WindowChromeState

  public init(windowSize: Size, state: WindowChromeState) {
    self.windowSize = windowSize
    self.state = state
  }

  public var cornerRadius: Double {
    state.hasSquareCorners ? 0 : Self.floatingCornerRadius
  }

  public var titlebarRect: Rect {
    guard state.isTitlebarVisible else {
      return Rect(x: 0, y: 0, width: windowSize.width, height: 0)
    }
    return Rect(
      x: 0, y: 0, width: max(0, windowSize.width),
      height: min(Self.titlebarHeight, max(0, windowSize.height)))
  }

  public var contentRect: Rect {
    let top = titlebarRect.height
    return Rect(
      x: 0, y: top, width: max(0, windowSize.width), height: max(0, windowSize.height - top))
  }

  public func buttonRect(for button: TrafficLightButton) -> Rect {
    let index: Double =
      switch button {
      case .close: 0
      case .minimize: 1
      case .zoom: 2
      }
    return Rect(
      x: Self.trafficLightOriginX + index * Self.trafficLightSpacing,
      y: Self.trafficLightOriginY,
      width: Self.trafficLightDiameter,
      height: Self.trafficLightDiameter)
  }

  public var trafficLightClusterRect: Rect {
    let first = buttonRect(for: .close)
    let last = buttonRect(for: .zoom)
    return Rect(
      x: first.x,
      y: first.y,
      width: last.maxX - first.x,
      height: Self.trafficLightDiameter)
  }

  public func hitTest(_ point: Point) -> WindowChromeHit {
    if state.allowsInteractiveResize, let edge = resizeEdge(at: point) {
      return .resize(edge)
    }
    if state.isTitlebarVisible {
      for button in TrafficLightButton.allCases {
        let rect = buttonRect(for: button)
        let centerX = rect.x + rect.width / 2
        let centerY = rect.y + rect.height / 2
        let dx = point.x - centerX
        let dy = point.y - centerY
        let radius = Self.trafficLightDiameter / 2
        if dx * dx + dy * dy <= radius * radius {
          return .trafficLight(button)
        }
      }
      if titlebarRect.contains(point) {
        return .titlebar
      }
    }
    return .content
  }

  public func cursor(at point: Point) -> CursorShape {
    switch hitTest(point) {
    case .resize(let edge): edge.cursorShape
    case .trafficLight, .titlebar, .content: .default
    }
  }

  private func resizeEdge(at point: Point) -> WindowResizeEdge? {
    let width = windowSize.width
    let height = windowSize.height
    guard width > 0, height > 0 else { return nil }
    guard point.x >= 0, point.x <= width, point.y >= 0, point.y <= height else { return nil }

    let border = Self.resizeBorderWidth
    let corner = Self.resizeCornerLength
    let nearLeft = point.x < border
    let nearRight = point.x >= width - border
    let nearTop = point.y < border
    let nearBottom = point.y >= height - border

    guard nearLeft || nearRight || nearTop || nearBottom else { return nil }

    if (nearTop && point.x < corner) || (nearLeft && point.y < corner) { return .topLeft }
    if (nearTop && point.x >= width - corner) || (nearRight && point.y < corner) {
      return .topRight
    }
    if (nearBottom && point.x < corner) || (nearLeft && point.y >= height - corner) {
      return .bottomLeft
    }
    if (nearBottom && point.x >= width - corner) || (nearRight && point.y >= height - corner) {
      return .bottomRight
    }
    if nearTop { return .top }
    if nearBottom { return .bottom }
    if nearLeft { return .left }
    if nearRight { return .right }
    return nil
  }

  /// Emits macOS Sequoia CSD titlebar & window-border `DrawOp`s.
  ///
  /// When `titleFontFamilies` is empty, title text is omitted so callers without registered fonts can still render
  /// chrome geometry safely.
  public func drawOps(titleFontFamilies: [String] = []) -> [DrawOp] {
    var ops: [DrawOp] = []
    let full = Rect(x: 0, y: 0, width: windowSize.width, height: windowSize.height)
    guard full.width > 0, full.height > 0 else { return ops }

    if state.isTitlebarVisible {
      let bar = titlebarRect
      let barBackground =
        state.isFocused
        ? Color(red: 0.949, green: 0.949, blue: 0.953)
        : Color(red: 0.969, green: 0.969, blue: 0.973)
      if cornerRadius > 0 {
        ops.append(.save)
        ops.append(.clip(bar))
        // Extend downward so only the top two corners are rounded inside the titlebar clip.
        ops.append(
          .fillRoundedRect(
            Rect(x: 0, y: 0, width: bar.width, height: bar.height + cornerRadius),
            cornerRadius: cornerRadius, barBackground))
        ops.append(.restore)
      } else {
        ops.append(.fillRect(bar, barBackground))
      }

      // Subtle hairline bottom divider.
      let dividerAlpha = state.isFocused ? 0.12 : 0.06
      ops.append(
        .fillRect(
          Rect(x: 0, y: max(0, bar.height - 1), width: bar.width, height: 1),
          Color(red: 0, green: 0, blue: 0, opacity: dividerAlpha)))

      // macOS Sequoia traffic-light buttons.
      let showActiveColors = state.isFocused || state.isHoveringTrafficLights
      for button in TrafficLightButton.allCases {
        let rect = buttonRect(for: button)
        let (fill, stroke) = trafficLightColors(
          for: button, active: showActiveColors, pressed: state.pressedButton == button)
        ops.append(.fillRoundedRect(rect, cornerRadius: Self.trafficLightDiameter / 2, fill))
        ops.append(
          .strokeRoundedRect(
            rect, cornerRadius: Self.trafficLightDiameter / 2, lineWidth: 0.5, stroke))
        if state.isHoveringTrafficLights {
          ops.append(contentsOf: hoverGlyphOps(for: button, in: rect))
        }
      }

      // Centered title when font families are available.
      if !state.title.isEmpty, !titleFontFamilies.isEmpty {
        let titleColor =
          state.isFocused
          ? Color(red: 0, green: 0, blue: 0, opacity: 0.85)
          : Color(red: 0, green: 0, blue: 0, opacity: 0.45)
        let availableWidth = max(0, bar.width - 140)
        if availableWidth > 0 {
          let estimatedTextWidth = min(availableWidth, Double(state.title.count) * 7.2)
          let titleX = max(72, (bar.width - estimatedTextWidth) / 2)
          ops.append(
            .text(
              state.title,
              TextStyle(
                families: titleFontFamilies, size: 13, weight: .semibold, color: titleColor),
              at: Point(x: titleX, y: 6),
              width: availableWidth))
        }
      }
    }

    if !state.hasSquareCorners {
      let borderAlpha = state.isFocused ? 0.16 : 0.08
      ops.append(
        .strokeRoundedRect(
          Rect(x: 0.5, y: 0.5, width: max(0, full.width - 1), height: max(0, full.height - 1)),
          cornerRadius: cornerRadius,
          lineWidth: 1,
          Color(red: 0, green: 0, blue: 0, opacity: borderAlpha)))
    }

    return ops
  }

  /// Combines content operations inside `contentRect` with the CSD titlebar and window frame.
  public func compose(content: [DrawOp], titleFontFamilies: [String] = []) -> [DrawOp] {
    var ops: [DrawOp] = []
    if state.isTitlebarVisible {
      ops.append(.save)
      ops.append(.clip(contentRect))
      ops.append(.translate(x: 0, y: contentRect.y))
      ops.append(contentsOf: content)
      ops.append(.restore)
    } else {
      ops.append(contentsOf: content)
    }
    ops.append(contentsOf: drawOps(titleFontFamilies: titleFontFamilies))
    return ops
  }

  private func trafficLightColors(for button: TrafficLightButton, active: Bool, pressed: Bool) -> (
    fill: Color, stroke: Color
  ) {
    guard active else {
      return (
        fill: Color(red: 0.80, green: 0.80, blue: 0.80),
        stroke: Color(red: 0.72, green: 0.72, blue: 0.72)
      )
    }
    let scale = pressed ? 0.82 : 1.0
    switch button {
    case .close:
      return (
        fill: Color(red: 1.0 * scale, green: 0.373 * scale, blue: 0.341 * scale),
        stroke: Color(red: 0.878, green: 0.267, blue: 0.243)
      )
    case .minimize:
      return (
        fill: Color(red: 0.996 * scale, green: 0.737 * scale, blue: 0.180 * scale),
        stroke: Color(red: 0.847, green: 0.620, blue: 0.141)
      )
    case .zoom:
      return (
        fill: Color(red: 0.157 * scale, green: 0.784 * scale, blue: 0.251 * scale),
        stroke: Color(red: 0.102, green: 0.671, blue: 0.161)
      )
    }
  }

  private func hoverGlyphOps(for button: TrafficLightButton, in rect: Rect) -> [DrawOp] {
    let cx = rect.x + rect.width / 2
    let cy = rect.y + rect.height / 2
    switch button {
    case .close:
      let glyph = Color(red: 0.30, green: 0.0, blue: 0.0, opacity: 0.70)
      return [
        .fillRect(Rect(x: cx - 2.5, y: cy - 2.5, width: 1.5, height: 1.5), glyph),
        .fillRect(Rect(x: cx + 1.0, y: cy - 2.5, width: 1.5, height: 1.5), glyph),
        .fillRect(Rect(x: cx - 0.75, y: cy - 0.75, width: 1.5, height: 1.5), glyph),
        .fillRect(Rect(x: cx - 2.5, y: cy + 1.0, width: 1.5, height: 1.5), glyph),
        .fillRect(Rect(x: cx + 1.0, y: cy + 1.0, width: 1.5, height: 1.5), glyph),
      ]
    case .minimize:
      let glyph = Color(red: 0.55, green: 0.33, blue: 0.0, opacity: 0.70)
      return [.fillRect(Rect(x: cx - 3.5, y: cy - 0.6, width: 7.0, height: 1.2), glyph)]
    case .zoom:
      let glyph = Color(red: 0.0, green: 0.38, blue: 0.0, opacity: 0.70)
      return [
        .fillRect(Rect(x: cx - 3.0, y: cy - 0.6, width: 6.0, height: 1.2), glyph),
        .fillRect(Rect(x: cx - 0.6, y: cy - 3.0, width: 1.2, height: 6.0), glyph),
      ]
    }
  }
}

/// Detects primary-button double-clicks in the CSD titlebar for maximize/restore toggling.
public struct TitlebarClickTracker: Hashable, Sendable {
  public static let maxIntervalMilliseconds: UInt32 = 400
  public static let maxDistance: Double = 4

  private var lastTime: UInt32?
  private var lastPoint: Point?

  public init() {}

  /// Records a titlebar primary click and returns `true` when it completes a double-click.
  public mutating func registerClick(at point: Point, timeMilliseconds: UInt32) -> Bool {
    if let prevTime = lastTime, let prevPoint = lastPoint {
      let elapsed = timeMilliseconds &- prevTime
      let dx = point.x - prevPoint.x
      let dy = point.y - prevPoint.y
      if elapsed <= Self.maxIntervalMilliseconds
        && (dx * dx + dy * dy) <= Self.maxDistance * Self.maxDistance
      {
        lastTime = nil
        lastPoint = nil
        return true
      }
    }
    lastTime = timeMilliseconds
    lastPoint = point
    return false
  }
}
