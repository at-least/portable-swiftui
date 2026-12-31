public import SwiftOneUI
import SwiftOneUIImpeller

/// Hosts a single `ViewGraph` surface inside a platform `Window`, wiring `@Observable` wakes,
/// two-pass layout, `DrawOp` rendering, focus/environment updates, pointer clicks, scroll events,
/// and window close teardown.
@MainActor
public final class ViewWindowHost {
  public let graph: ViewGraph
  public let surfaceID: SurfaceID
  public let window: Window
  public var stopOnClose: Bool

  private let textMeasurer: ImpellerTextMeasurer
  private unowned let application: Application

  init<Content: View>(
    application: Application,
    window: Window,
    fonts: FontRegistry,
    fontFamilies: [String],
    stopOnClose: Bool,
    rootView: Content
  ) {
    self.application = application
    self.window = window
    self.stopOnClose = stopOnClose
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    self.textMeasurer = measurer
    self.graph = ViewGraph(textMeasurer: measurer) { [weak window] in
      Task { @MainActor in
        window?.setNeedsDisplay()
      }
    }

    var environment = EnvironmentValues()
    environment.defaultFontFamilies = fontFamilies
    environment.appearsActive = window.chromeState.isFocused
    self.surfaceID = graph.addSurface(rootView, environment: environment)

    window.onDraw = { [weak self] in
      guard let self else { return [] }
      let ops = self.graph.render(
        surface: self.surfaceID,
        in: self.window.chromeLayout.contentRect.size)
      try self.textMeasurer.takeError()
      return ops
    }

    window.onEvent = { [weak self] event in
      guard let self else { return }
      self.handleEvent(event)
    }
  }

  /// Processes a platform `WindowEvent` in content coordinates (`Window` converts surface points
  /// before invoking `onEvent`).
  public func handleEvent(_ event: WindowEvent) {
    switch event {
    case .focusChanged(let focused):
      graph.updateSurfaceEnvironment(surfaceID) { $0.appearsActive = focused }
      window.setNeedsDisplay()

    case .geometryChanged:
      window.setNeedsDisplay()

    case .pointerUp(let point, button: .primary):
      if graph.sendPointerClick(surface: surfaceID, at: point) {
        window.setNeedsDisplay()
      }

    case .pointerUp:
      break

    case .scroll(let deltaX, let deltaY, at: let point):
      if graph.sendScroll(surface: surfaceID, deltaX: deltaX, deltaY: deltaY, at: point) {
        window.setNeedsDisplay()
      }

    case .closeRequested:
      graph.removeSurface(surfaceID)
      application.close(window)
      if stopOnClose {
        application.stop()
      }

    case .keyDown, .keyUp, .textCommitted, .textComposing, .pointerMoved, .pointerDown,
      .pointerDragged, .pointerExited, .chromeChanged:
      break
    }
  }
}

extension Application {
  /// Creates a top-level window hosting a declarative `SwiftOneUI` root view inside a `ViewGraph`.
  public func makeWindow<Content: View>(
    title: String,
    size: Size,
    fontFamilies: [String] = [],
    stopOnClose: Bool = true,
    rootView: Content
  ) throws -> ViewWindowHost {
    let window = try makeWindow(title: title, size: size)
    window.titleFontFamilies = fontFamilies
    return ViewWindowHost(
      application: self,
      window: window,
      fonts: fonts,
      fontFamilies: fontFamilies,
      stopOnClose: stopOnClose,
      rootView: rootView)
  }
}
