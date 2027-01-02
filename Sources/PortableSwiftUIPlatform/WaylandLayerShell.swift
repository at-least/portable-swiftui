public import PortableSwiftUI

#if os(Linux)
  import CWayland
  import CWaylandProtocols
  import Impeller
  import PortableSwiftUIImpeller
#endif

// MARK: - Values and state machine (every system)

/// The layer of an output a layer surface is drawn in, bottom-most first.
public enum LayerShellLayer: UInt32, Hashable, Sendable {
  case background = 0
  case bottom = 1
  case top = 2
  case overlay = 3
}

/// The edges of the output a layer surface is anchored to.
public struct LayerShellAnchor: OptionSet, Hashable, Sendable {
  public let rawValue: UInt32

  public init(rawValue: UInt32) {
    self.rawValue = rawValue
  }

  public static let top = LayerShellAnchor(rawValue: 1)
  public static let bottom = LayerShellAnchor(rawValue: 2)
  public static let left = LayerShellAnchor(rawValue: 4)
  public static let right = LayerShellAnchor(rawValue: 8)
}

/// Whether the compositor may give a layer surface the keyboard focus. `onDemand` needs version 4 of the protocol.
public enum LayerShellKeyboardInteractivity: UInt32, Hashable, Sendable {
  case none = 0
  case exclusive = 1
  case onDemand = 2
}

/// The distance in points from each anchored edge; that of an edge not anchored to has no effect.
public struct LayerShellMargins: Hashable, Sendable {
  public var top: Int32
  public var right: Int32
  public var bottom: Int32
  public var left: Int32

  public init(top: Int32 = 0, right: Int32 = 0, bottom: Int32 = 0, left: Int32 = 0) {
    self.top = top
    self.right = right
    self.bottom = bottom
    self.left = left
  }
}

/// What a layer surface asks of the compositor.
public struct LayerShellConfiguration: Hashable, Sendable {
  public var layer: LayerShellLayer
  public var anchor: LayerShellAnchor
  /// In whole points. A side of 0 is chosen by the compositor, and needs both edges of that direction anchored.
  public var size: Size
  /// The points from the anchored edge that other surfaces are to keep clear of; -1 asks to reach under the exclusive
  /// zones of others.
  public var exclusiveZone: Int32
  public var margins: LayerShellMargins
  public var keyboardInteractivity: LayerShellKeyboardInteractivity
  /// What the surface is for, by which a compositor may treat it.
  public var namespace: String
  /// Whether the swapchain asks the compositor to blend what is behind the surface by the alpha drawn there.
  public var isTransparent: Bool

  public init(
    layer: LayerShellLayer,
    anchor: LayerShellAnchor = [],
    size: Size,
    exclusiveZone: Int32 = 0,
    margins: LayerShellMargins = LayerShellMargins(),
    keyboardInteractivity: LayerShellKeyboardInteractivity = .none,
    namespace: String,
    isTransparent: Bool = false
  ) {
    self.layer = layer
    self.anchor = anchor
    self.size = size
    self.exclusiveZone = exclusiveZone
    self.margins = margins
    self.keyboardInteractivity = keyboardInteractivity
    self.namespace = namespace
    self.isTransparent = isTransparent
  }

  /// Throws for what the compositor would answer with a protocol error, which ends the connection, and for what cannot
  /// be sent as it is.
  public func validate() throws(LayerShellError) {
    for side in [size.width, size.height] {
      guard side >= 0, side <= Double(Int32.max), side == side.rounded() else {
        throw .invalidSize(size)
      }
    }
    if size.width == 0 && !anchor.isSuperset(of: [.left, .right]) {
      throw .unanchoredZeroWidth(anchor)
    }
    if size.height == 0 && !anchor.isSuperset(of: [.top, .bottom]) {
      throw .unanchoredZeroHeight(anchor)
    }
    let edges: LayerShellAnchor = [.top, .bottom, .left, .right]
    guard edges.isSuperset(of: anchor) else { throw .unknownAnchor(anchor) }
    guard !namespace.utf8.contains(0) else { throw .namespaceWithNul }
  }
}

/// What a `configure` event asks of a layer surface, in surface coordinates. A side of 0 leaves it to the client.
public struct LayerShellConfigure: Hashable, Sendable {
  public let serial: UInt32
  public let width: UInt32
  public let height: UInt32

  public init(serial: UInt32, width: UInt32, height: UInt32) {
    self.serial = serial
    self.width = width
    self.height = height
  }
}

/// Where a layer surface stands.
public enum LayerShellState: Hashable, Sendable {
  /// No `configure` has arrived: nothing may be attached to the surface yet.
  case unconfigured
  case configured
  /// The compositor sent `closed`, or the surface was closed by its owner.
  case closed
}

public enum LayerShellError: Error, Equatable, Sendable, CustomStringConvertible {
  case invalidSize(Size)
  case unanchoredZeroWidth(LayerShellAnchor)
  case unanchoredZeroHeight(LayerShellAnchor)
  case unknownAnchor(LayerShellAnchor)
  case namespaceWithNul
  case emptyConfigure(width: UInt32, height: UInt32)
  case illegalTransition(operation: String, state: LayerShellState)

  public var description: String {
    switch self {
    case .invalidSize(let size):
      "A layer surface was asked for at \(size.width) x \(size.height) points; each side must be a whole number from "
        + "0 to \(Int32.max)"
    case .unanchoredZeroWidth(let anchor):
      "A layer surface of width 0 has the anchor \(anchor.rawValue); anchor it to .left and .right, or give a width"
    case .unanchoredZeroHeight(let anchor):
      "A layer surface of height 0 has the anchor \(anchor.rawValue); anchor it to .top and .bottom, or give a height"
    case .unknownAnchor(let anchor):
      "A layer surface has the anchor \(anchor.rawValue); use .top, .bottom, .left and .right alone"
    case .namespaceWithNul:
      "The namespace of a layer surface holds a NUL character, which would cut it short; take it out"
    case .emptyConfigure(let width, let height):
      "A layer surface was configured \(width) x \(height) for a side it did not ask a size of"
    case .illegalTransition(let operation, let state):
      "LayerShellTracker.\(operation) is not allowed in the state \(state)"
    }
  }
}

/// The states of one layer surface and the moves between them. A move that is not allowed throws and changes nothing.
public struct LayerShellTracker: Hashable, Sendable {
  public let configuration: LayerShellConfiguration
  public private(set) var state: LayerShellState = .unconfigured
  /// The newest `configure`.
  public private(set) var lastConfigure: LayerShellConfigure?
  /// The size to draw at by the newest `configure`: its sides, each one it leaves at 0 taken from the configuration.
  public private(set) var size: Size?

  public init(configuration: LayerShellConfiguration) throws(LayerShellError) {
    try configuration.validate()
    self.configuration = configuration
  }

  /// Takes a `configure` and returns the size to draw at.
  @discardableResult
  public mutating func configure(serial: UInt32, width: UInt32, height: UInt32)
    throws(LayerShellError) -> Size
  {
    guard state != .closed else {
      throw .illegalTransition(operation: "configure", state: state)
    }
    let resolved = Size(
      width: width > 0 ? Double(width) : configuration.size.width,
      height: height > 0 ? Double(height) : configuration.size.height)
    guard resolved.width > 0, resolved.height > 0 else {
      throw .emptyConfigure(width: width, height: height)
    }
    state = .configured
    lastConfigure = LayerShellConfigure(serial: serial, width: width, height: height)
    size = resolved
    return resolved
  }

  public mutating func closed() throws(LayerShellError) {
    guard state != .closed else {
      throw .illegalTransition(operation: "closed()", state: state)
    }
    state = .closed
  }
}

#if os(Linux)
  // MARK: - Wayland

  /// A `zwlr_layer_surface_v1` on the output the compositor picks. `Application.makeLayerSurface(_:)` makes it,
  /// `Application.run()` delivers the compositor's `configure` and draws it once it has an `onDraw`, and the application
  /// holds it until `close()`, which the compositor's `closed` event and the end of `run()` call too.
  ///
  /// It receives no pointer, keyboard or text input events.
  @MainActor
  @safe
  public final class LayerSurface {
    private var wlSurface: OpaquePointer?
    private var layerSurface: OpaquePointer?
    private var fractionalScale: OpaquePointer?
    private var viewport: OpaquePointer?
    private var frameCallback: OpaquePointer?
    private var swapchain: VulkanSwapchain?
    private var encoder: SceneEncoder?
    private var pixelsPerPoint = 1.0
    private var needsDisplay = true
    private var tracker: LayerShellTracker
    private unowned let application: Application

    public var configuration: LayerShellConfiguration { tracker.configuration }
    public var state: LayerShellState { tracker.state }
    /// The size the surface is drawn at and the pixels drawn for it; nil before the first `configure`.
    public private(set) var geometry: WindowGeometry?
    /// How many frames have been presented.
    public private(set) var frameCount = 0

    /// Returns the `DrawOp`s of the whole surface in points. Until it is set nothing is presented, and the compositor
    /// shows nothing of the surface.
    public var onDraw: (() throws -> [DrawOp])? {
      didSet { setNeedsDisplay() }
    }
    /// Called when the compositor closes the surface, after it was released.
    public var onClosed: (() throws -> Void)?

    fileprivate init(
      application: Application, shell: OpaquePointer, tracker: LayerShellTracker
    ) throws {
      self.application = application
      self.tracker = tracker
      let configuration = tracker.configuration
      if configuration.keyboardInteractivity == .onDemand,
        unsafe zwlr_layer_shell_v1_get_version(shell)
          < UInt32(ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_ON_DEMAND_SINCE_VERSION)
      {
        throw PlatformError.protocolMissing(name: "zwlr_layer_shell_v1 version 4 (onDemand)")
      }
      guard let compositor = unsafe application.wlCompositor else {
        throw PlatformError.protocolMissing(name: "wl_compositor")
      }
      encoder = SceneEncoder(fonts: application.fonts, context: try application.context())
      guard let surface = unsafe wl_compositor_create_surface(compositor) else {
        throw PlatformError.compositorError(
          function: "wl_compositor_create_surface", code: 0, reason: "returned null")
      }
      unsafe wlSurface = unsafe surface
      let created = configuration.namespace.withCString { namespace in
        unsafe zwlr_layer_shell_v1_get_layer_surface(
          shell, surface, nil, configuration.layer.rawValue, namespace)
      }
      guard let role = unsafe created else {
        release()
        throw PlatformError.compositorError(
          function: "zwlr_layer_shell_v1.get_layer_surface", code: 0, reason: "returned null")
      }
      unsafe layerSurface = unsafe role
      let data = unsafe Unmanaged.passUnretained(self).toOpaque()
      _ = unsafe zwlr_layer_surface_v1_add_listener(role, &WaylandListeners.layerSurface, data)

      // A scale other than 1 needs the viewport too, which keeps the surface at its size in points.
      if let viewporter = unsafe application.viewporter,
        let vp = unsafe wp_viewporter_get_viewport(viewporter, surface)
      {
        unsafe viewport = unsafe vp
        if let manager = unsafe application.fractionalScaleManager,
          let scale = unsafe wp_fractional_scale_manager_v1_get_fractional_scale(manager, surface)
        {
          unsafe fractionalScale = unsafe scale
          _ = unsafe wp_fractional_scale_v1_add_listener(
            scale, &WaylandListeners.layerSurfaceFractionalScale, data)
        }
      }

      unsafe zwlr_layer_surface_v1_set_size(
        role, UInt32(configuration.size.width), UInt32(configuration.size.height))
      unsafe zwlr_layer_surface_v1_set_anchor(role, configuration.anchor.rawValue)
      unsafe zwlr_layer_surface_v1_set_exclusive_zone(role, configuration.exclusiveZone)
      let margins = configuration.margins
      unsafe zwlr_layer_surface_v1_set_margin(
        role, margins.top, margins.right, margins.bottom, margins.left)
      unsafe zwlr_layer_surface_v1_set_keyboard_interactivity(
        role, configuration.keyboardInteractivity.rawValue)
      // The commit with no buffer, which the compositor answers with the first `configure`.
      unsafe wl_surface_commit(surface)
    }

    public func setNeedsDisplay() {
      needsDisplay = true
      // A closed surface has nothing to draw and may have outlived the application.
      if unsafe wlSurface != nil { application.wake() }
    }

    /// Releases the swapchain and its Vulkan surface, then the role object, then the `wl_surface`, and drops the
    /// callbacks. A second call does nothing.
    public func close() {
      guard unsafe wlSurface != nil else { return }
      if tracker.state != .closed {
        do {
          try tracker.closed()
        } catch {
          application.recordFailure(error)
        }
      }
      release()
      application.layerSurfaces[ObjectIdentifier(self)] = nil
      application.wake()
    }

    var canDraw: Bool {
      guard unsafe wlSurface != nil else { return false }
      let isAwaitingFrame = unsafe frameCallback != nil
      return needsDisplay && onDraw != nil && swapchain != nil && !isAwaitingFrame
    }

    func drawIfNeeded() throws {
      guard canDraw, let onDraw else { return }
      needsDisplay = false
      let ops = try onDraw()
      // `onDraw` may have closed this surface.
      guard let surface = unsafe wlSurface, let swapchain, let encoder, let geometry else { return }
      let frame = try encoder.displayList(for: ops, scale: geometry.pixelsPerPoint)
      if let vp = unsafe viewport {
        unsafe wp_viewport_set_destination(
          vp, Int32(geometry.size.width), Int32(geometry.size.height))
      }
      if let callback = unsafe wl_surface_frame(surface) {
        unsafe frameCallback = unsafe callback
        _ = unsafe wl_callback_add_listener(
          callback, &WaylandListeners.layerSurfaceFrameCallback,
          Unmanaged.passUnretained(self).toOpaque())
      }
      swapchain.size = Impeller.PixelSize(geometry.pixels)
      let target = try swapchain.nextSurface()
      try target.draw(frame)
      try target.present()
      frameCount += 1
    }

    func onFrameCallbackDone() {
      unsafe frameCallback = nil
      if needsDisplay { application.wake() }
    }

    func onConfigure(serial: UInt32, width: UInt32, height: UInt32) {
      guard let role = unsafe layerSurface else { return }
      do {
        let size = try tracker.configure(serial: serial, width: width, height: height)
        unsafe zwlr_layer_surface_v1_ack_configure(role, serial)
        let updated = WindowGeometry(size: size, pixelsPerPoint: pixelsPerPoint)
        geometry = updated
        if swapchain == nil { try attachSwapchain(size: updated.pixels) }
        needsDisplay = true
      } catch {
        application.recordFailure(error)
      }
    }

    func onClosedEvent() {
      let handler = onClosed
      close()
      do {
        try handler?()
      } catch {
        application.recordFailure(error)
      }
    }

    func onFractionalScale(numerator: UInt32) {
      guard numerator > 0 else { return }
      pixelsPerPoint = WindowGeometry.scale(fromFractionalNumerator: numerator)
      guard let current = geometry else { return }
      geometry = WindowGeometry(size: current.size, pixelsPerPoint: pixelsPerPoint)
      setNeedsDisplay()
    }

    private func attachSwapchain(size: PortableSwiftUI.PixelSize) throws {
      guard let display = unsafe application.wlDisplay, let surface = unsafe wlSurface else {
        throw PlatformError.vulkanSurfaceFailed(reason: "the layer surface has no Wayland objects")
      }
      let context = try application.context()
      let vkSurface = unsafe try Window.createVulkanWaylandSurface(
        context: context, display: display, surface: surface)
      swapchain = unsafe try VulkanSwapchain(
        context: context, surface: vkSurface, size: Impeller.PixelSize(size),
        isTransparent: configuration.isTransparent)
    }

    private func release() {
      if let callback = unsafe frameCallback {
        unsafe wl_callback_destroy(callback)
        unsafe frameCallback = nil
      }
      swapchain = nil
      encoder = nil
      onDraw = nil
      onClosed = nil
      if let scale = unsafe fractionalScale {
        unsafe wp_fractional_scale_v1_destroy(scale)
        unsafe fractionalScale = nil
      }
      if let vp = unsafe viewport {
        unsafe wp_viewport_destroy(vp)
        unsafe viewport = nil
      }
      if let role = unsafe layerSurface {
        unsafe zwlr_layer_surface_v1_destroy(role)
        unsafe layerSurface = nil
      }
      if let surface = unsafe wlSurface {
        unsafe wl_surface_destroy(surface)
        unsafe wlSurface = nil
      }
    }
  }

  extension Application {
    /// Makes a layer surface. Throws `PlatformError` where the compositor has no `zwlr_layer_shell_v1`, or not the
    /// version `onDemand` needs, and `LayerShellError` for a configuration `validate()` refuses.
    public func makeLayerSurface(_ configuration: LayerShellConfiguration) throws -> LayerSurface {
      guard let shell = unsafe layerShell else {
        throw PlatformError.protocolMissing(name: "zwlr_layer_shell_v1")
      }
      let tracker = try LayerShellTracker(configuration: configuration)
      let surface = unsafe try LayerSurface(application: self, shell: shell, tracker: tracker)
      layerSurfaces[ObjectIdentifier(surface)] = surface
      wake()
      return surface
    }
  }
#else
  // MARK: - Systems without Wayland

  /// A layer surface. No system but Linux makes one: `Application.makeLayerSurface(_:)` throws.
  @MainActor
  public final class LayerSurface {
    public let configuration: LayerShellConfiguration
    public private(set) var state: LayerShellState = .unconfigured
    public private(set) var geometry: WindowGeometry?
    public private(set) var frameCount = 0
    public var onDraw: (() throws -> [DrawOp])?
    public var onClosed: (() throws -> Void)?

    private init(configuration: LayerShellConfiguration) {
      self.configuration = configuration
    }

    public func setNeedsDisplay() {}

    public func close() {}
  }

  extension Application {
    /// Layer surfaces are Wayland's `wlr-layer-shell`: this system has none.
    public func makeLayerSurface(_ configuration: LayerShellConfiguration) throws -> LayerSurface {
      throw PlatformError.protocolMissing(name: "zwlr_layer_shell_v1")
    }
  }
#endif
