public import PortableSwiftUI

#if os(Linux)
  import CWayland
  import CWaylandProtocols
  import Impeller
  import PortableSwiftUIImpeller
#endif

// MARK: - State machine (every system)

/// Where an `ext_session_lock_v1` stands.
public enum SessionLockState: Hashable, Sendable {
  /// No lock was asked for, or the one that was has been released.
  case unlocked
  /// The lock was asked for; the compositor has answered neither `locked` nor `finished`.
  case locking
  /// The compositor sent `locked`: this client alone can unlock the session.
  case locked
  /// The compositor sent `finished`: the lock object is to be released.
  case finished
}

/// The request that releases a lock object. The protocol refuses the wrong one with an error that ends the connection.
public enum SessionLockRelease: Hashable, Sendable {
  /// `unlock_and_destroy`, for a lock whose `locked` event arrived, whether or not `finished` followed it.
  case unlockAndDestroy
  /// `destroy`, for a lock that was finished without ever being locked.
  case destroy
}

public enum SessionLockError: Error, Equatable, Sendable, CustomStringConvertible {
  case illegalTransition(operation: String, state: SessionLockState)
  case emptyConfigure(width: UInt32, height: UInt32)
  case alreadyHeld
  case connectionEnded

  public var description: String {
    switch self {
    case .illegalTransition("unlock()", let state):
      "A session lock cannot be released in the state \(state); call unlockAndDestroy() once, after onLocked or "
        + "onFinished was called"
    case .illegalTransition(let operation, let state):
      "SessionLockTracker.\(operation) is not allowed in the state \(state)"
    case .emptyConfigure(let width, let height):
      "A session lock surface was configured \(width) x \(height); both sides must be above zero"
    case .alreadyHeld:
      "This application already holds a session lock; release it with unlockAndDestroy() before asking for another"
    case .connectionEnded:
      "The connection this session lock was asked for on has ended with Application.run(), so it cannot be released "
        + "any more; a session it locked stays locked until the compositor unlocks it"
    }
  }
}

/// What a `configure` event asks of a lock surface, in surface coordinates.
public struct SessionLockConfigure: Hashable, Sendable {
  public let serial: UInt32
  public let width: UInt32
  public let height: UInt32

  public init(serial: UInt32, width: UInt32, height: UInt32) {
    self.serial = serial
    self.width = width
    self.height = height
  }
}

/// The states of one session lock and the moves between them. A move that is not allowed throws and changes nothing.
public struct SessionLockTracker: Hashable, Sendable {
  public private(set) var state: SessionLockState = .unlocked
  /// Whether `locked` arrived for the lock now held, which decides how it is released.
  public private(set) var wasLocked = false
  /// The newest `configure` of any surface of the lock now held.
  public private(set) var lastConfigure: SessionLockConfigure?

  public init() {}

  public mutating func beginLock() throws(SessionLockError) {
    guard state == .unlocked else { throw illegal("beginLock()") }
    state = .locking
  }

  public mutating func didLock() throws(SessionLockError) {
    guard state == .locking else { throw illegal("didLock()") }
    state = .locked
    wasLocked = true
  }

  public mutating func didFinish() throws(SessionLockError) {
    guard state == .locking || state == .locked else { throw illegal("didFinish()") }
    state = .finished
  }

  /// Releases the lock and names the request that does so. Refused while `locking`: `locked` may be on its way, after
  /// which `destroy` is a protocol error, and before which `unlock_and_destroy` is one.
  public mutating func unlock() throws(SessionLockError) -> SessionLockRelease {
    guard state == .locked || state == .finished else { throw illegal("unlock()") }
    let release: SessionLockRelease = wasLocked ? .unlockAndDestroy : .destroy
    state = .unlocked
    wasLocked = false
    lastConfigure = nil
    return release
  }

  public mutating func surfaceConfigured(serial: UInt32, width: UInt32, height: UInt32)
    throws(SessionLockError)
  {
    guard state == .locking || state == .locked else { throw illegal("surfaceConfigured") }
    guard width > 0, height > 0 else {
      throw .emptyConfigure(width: width, height: height)
    }
    lastConfigure = SessionLockConfigure(serial: serial, width: width, height: height)
  }

  private func illegal(_ operation: String) -> SessionLockError {
    .illegalTransition(operation: operation, state: state)
  }
}

#if os(Linux)
  // MARK: - Wayland

  /// The lock surface of one output. It exists from the lock request (or the output's arrival) until the lock is
  /// released or the output is removed, and is drawn once it is configured and has an `onDraw`, which is dropped with
  /// the surface.
  @MainActor
  @safe
  public final class SessionLockSurface {
    private var wlSurface: OpaquePointer?
    private var lockSurface: OpaquePointer?
    private var fractionalScale: OpaquePointer?
    private var viewport: OpaquePointer?
    private var frameCallback: OpaquePointer?
    private var swapchain: VulkanSwapchain?
    private var encoder: SceneEncoder?
    private var pixelsPerPoint = 1.0
    private var needsDisplay = true
    private unowned let lock: SessionLock
    private unowned let application: Application

    /// The size the compositor asked for and the pixels drawn for it; nil before the first `configure`.
    public private(set) var geometry: WindowGeometry?
    /// How many frames have been presented.
    public private(set) var frameCount = 0

    /// Returns the `DrawOp`s of the whole surface in points. Until it is set nothing is presented, and the compositor
    /// shows its own solid color on the output.
    public var onDraw: (() throws -> [DrawOp])? {
      didSet { setNeedsDisplay() }
    }

    fileprivate init(
      lock: SessionLock, application: Application, output: OpaquePointer
    ) throws {
      self.lock = lock
      self.application = application
      guard let compositor = unsafe application.wlCompositor else {
        throw PlatformError.protocolMissing(name: "wl_compositor")
      }
      guard let lockProxy = unsafe lock.lockProxy else {
        throw PlatformError.compositorError(
          function: "ext_session_lock_v1.get_lock_surface", code: 0, reason: "the lock is released")
      }
      encoder = SceneEncoder(fonts: application.fonts, context: try application.context())
      guard let surface = unsafe wl_compositor_create_surface(compositor) else {
        throw PlatformError.compositorError(
          function: "wl_compositor_create_surface", code: 0, reason: "returned null")
      }
      unsafe wlSurface = unsafe surface
      guard
        let role = unsafe ext_session_lock_v1_get_lock_surface(lockProxy, surface, output)
      else {
        destroy()
        throw PlatformError.compositorError(
          function: "ext_session_lock_v1.get_lock_surface", code: 0, reason: "returned null")
      }
      unsafe lockSurface = unsafe role
      let data = unsafe Unmanaged.passUnretained(self).toOpaque()
      _ = unsafe ext_session_lock_surface_v1_add_listener(
        role, &WaylandListeners.sessionLockSurface, data)

      // A scale other than 1 needs the viewport too: it keeps the surface at the configured size, which the protocol
      // demands exactly, whatever the size of the buffer.
      if let viewporter = unsafe application.viewporter,
        let vp = unsafe wp_viewporter_get_viewport(viewporter, surface)
      {
        unsafe viewport = unsafe vp
        if let manager = unsafe application.fractionalScaleManager,
          let scale = unsafe wp_fractional_scale_manager_v1_get_fractional_scale(manager, surface)
        {
          unsafe fractionalScale = unsafe scale
          _ = unsafe wp_fractional_scale_v1_add_listener(
            scale, &WaylandListeners.sessionLockFractionalScale, data)
        }
      }
    }

    public func setNeedsDisplay() {
      needsDisplay = true
      // A destroyed surface has nothing to draw and may have outlived the application.
      if unsafe wlSurface != nil { application.wake() }
    }

    var canDraw: Bool {
      // A destroyed surface may have outlived its lock: `run()` asks every surface it listed before an `onDraw` of one
      // of them released the lock.
      guard unsafe wlSurface != nil else { return false }
      let isHeld = lock.state == .locking || lock.state == .locked
      let isAwaitingFrame = unsafe frameCallback != nil
      return isHeld && needsDisplay && onDraw != nil && swapchain != nil && !isAwaitingFrame
    }

    func drawIfNeeded() throws {
      guard canDraw, let onDraw else { return }
      needsDisplay = false
      let ops = try onDraw()
      // `onDraw` may have released the lock, which destroyed this surface.
      guard let surface = unsafe wlSurface, let swapchain, let encoder, let geometry else { return }
      let frame = try encoder.displayList(for: ops, scale: geometry.pixelsPerPoint)
      if let vp = unsafe viewport {
        unsafe wp_viewport_set_destination(
          vp, Int32(geometry.size.width), Int32(geometry.size.height))
      }
      if let callback = unsafe wl_surface_frame(surface) {
        unsafe frameCallback = unsafe callback
        _ = unsafe wl_callback_add_listener(
          callback, &WaylandListeners.sessionLockFrameCallback,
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
      // A finished lock shows nothing any more, so its surfaces answer no further `configure`.
      guard lock.state != .finished, let role = unsafe lockSurface else { return }
      do {
        try lock.tracker.surfaceConfigured(serial: serial, width: width, height: height)
        unsafe ext_session_lock_surface_v1_ack_configure(role, serial)
        let updated = WindowGeometry(
          size: PortableSwiftUI.Size(width: Double(width), height: Double(height)),
          pixelsPerPoint: pixelsPerPoint)
        geometry = updated
        if swapchain == nil { try attachSwapchain(size: updated.pixels) }
        needsDisplay = true
        try lock.onSurfaceConfigured?(self)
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
        throw PlatformError.vulkanSurfaceFailed(reason: "the lock surface has no Wayland objects")
      }
      let context = try application.context()
      let vkSurface = unsafe try Window.createVulkanWaylandSurface(
        context: context, display: display, surface: surface)
      swapchain = unsafe try VulkanSwapchain(
        context: context, surface: vkSurface, size: Impeller.PixelSize(size))
    }

    /// Releases the swapchain and its Vulkan surface, then the role object, then the `wl_surface`.
    fileprivate func destroy() {
      if let callback = unsafe frameCallback {
        unsafe wl_callback_destroy(callback)
        unsafe frameCallback = nil
      }
      swapchain = nil
      encoder = nil
      onDraw = nil
      if let scale = unsafe fractionalScale {
        unsafe wp_fractional_scale_v1_destroy(scale)
        unsafe fractionalScale = nil
      }
      if let vp = unsafe viewport {
        unsafe wp_viewport_destroy(vp)
        unsafe viewport = nil
      }
      if let role = unsafe lockSurface {
        unsafe ext_session_lock_surface_v1_destroy(role)
        unsafe lockSurface = nil
      }
      if let surface = unsafe wlSurface {
        unsafe wl_surface_destroy(surface)
        unsafe wlSurface = nil
      }
    }
  }

  /// One `ext_session_lock_v1` and a lock surface for every output. `Application.makeSessionLock()` asks for the lock;
  /// `Application.run()` delivers the answer and draws the surfaces, so callbacks set before control returns to the
  /// loop miss nothing.
  ///
  /// Only `unlockAndDestroy()` unlocks. Where `run()` ends or the process dies with the session locked, the compositor
  /// keeps it locked, as the protocol requires. The surfaces receive no pointer, keyboard or text input events.
  @MainActor
  @safe
  public final class SessionLock {
    fileprivate var lockProxy: OpaquePointer?
    fileprivate var tracker = SessionLockTracker()
    private var surfacesByOutput: [UInt32: SessionLockSurface] = [:]
    private unowned let application: Application

    public var state: SessionLockState { tracker.state }
    /// The lock surfaces, in the order the compositor advertised their outputs.
    public var surfaces: [SessionLockSurface] {
      surfacesByOutput.sorted { $0.key < $1.key }.map(\.value)
    }

    public var onLocked: (() throws -> Void)?
    public var onFinished: (() throws -> Void)?
    /// Called after each `configure` of a surface, the first one of an output that arrived later among them: the place
    /// to give a surface its `onDraw`.
    public var onSurfaceConfigured: ((SessionLockSurface) throws -> Void)?

    fileprivate init(application: Application, manager: OpaquePointer) throws {
      self.application = application
      // The device is made before the lock is asked for, so a machine without one never locks the session.
      _ = try application.context()
      try tracker.beginLock()
      guard let proxy = unsafe ext_session_lock_manager_v1_lock(manager) else {
        throw PlatformError.compositorError(
          function: "ext_session_lock_manager_v1.lock", code: 0, reason: "returned null")
      }
      unsafe lockProxy = unsafe proxy
      _ = unsafe ext_session_lock_v1_add_listener(
        proxy, &WaylandListeners.sessionLock, Unmanaged.passUnretained(self).toOpaque())
    }

    /// Unlocks a locked session, or releases a lock the compositor finished, destroys the surfaces, drops the callbacks,
    /// and returns once the compositor has processed it. Throws `SessionLockError` while the answer to the lock request
    /// is still open, on a lock already released, and once `run()` has ended.
    public func unlockAndDestroy() throws {
      if unsafe lockProxy == nil, tracker.state != .unlocked {
        throw SessionLockError.connectionEnded
      }
      // Refuses a lock that cannot be released before anything is sent for it.
      var asked = tracker
      _ = try asked.unlock()
      // labwc 0.8.3 focuses a lock surface from an idle callback after its first frame, through a pointer that the
      // unlock frees, and crashes where it reads that frame and the unlock in one batch. Once this roundtrip has
      // returned, the frames sent so far and what they left to idle are done.
      try application.syncWithCompositor()
      // An event of that roundtrip may have had a callback release the lock.
      guard tracker.state != .unlocked else { return }
      let release = try tracker.unlock()
      if let proxy = unsafe lockProxy {
        switch release {
        case .unlockAndDestroy: unsafe ext_session_lock_v1_unlock_and_destroy(proxy)
        case .destroy: unsafe ext_session_lock_v1_destroy(proxy)
        }
        unsafe lockProxy = nil
      }
      letGo()
      application.sessionLock = nil
      try application.syncWithCompositor()
    }

    /// Lets go of every object when the connection is about to close, without unlocking.
    func abandon() {
      letGo()
      guard let proxy = unsafe lockProxy else { return }
      if tracker.state == .finished && !tracker.wasLocked {
        unsafe ext_session_lock_v1_destroy(proxy)
      } else {
        // `destroy` is a protocol error once `locked` was sent, which may be on its way while `locking`: the proxy is
        // freed on this side alone.
        unsafe wl_proxy_destroy(proxy)
      }
      unsafe lockProxy = nil
    }

    func addSurface(outputName: UInt32, output: OpaquePointer) {
      guard tracker.state == .locking || tracker.state == .locked else { return }
      do {
        surfacesByOutput[outputName] = unsafe try SessionLockSurface(
          lock: self, application: application, output: output)
      } catch {
        application.recordFailure(error)
      }
    }

    func removeSurface(outputName: UInt32) {
      surfacesByOutput.removeValue(forKey: outputName)?.destroy()
    }

    func onLockedEvent() {
      do {
        try tracker.didLock()
        try onLocked?()
      } catch {
        application.recordFailure(error)
      }
    }

    func onFinishedEvent() {
      do {
        try tracker.didFinish()
        try onFinished?()
      } catch {
        application.recordFailure(error)
      }
    }

    /// Destroys the surfaces and drops the callbacks, which may hold this lock.
    private func letGo() {
      for surface in surfacesByOutput.values { surface.destroy() }
      surfacesByOutput = [:]
      onLocked = nil
      onFinished = nil
      onSurfaceConfigured = nil
    }
  }

  extension Application {
    /// Asks the compositor to lock the session and makes a lock surface for every output. Throws `PlatformError` where
    /// the compositor has no `ext_session_lock_manager_v1`, and `SessionLockError` where this application already holds a
    /// lock.
    public func makeSessionLock() throws -> SessionLock {
      guard let manager = unsafe sessionLockManager else {
        throw PlatformError.protocolMissing(name: "ext_session_lock_manager_v1")
      }
      guard sessionLock == nil else { throw SessionLockError.alreadyHeld }
      let lock = unsafe try SessionLock(application: self, manager: manager)
      sessionLock = lock
      for unsafe (name, output) in unsafe outputs.sorted(by: { unsafe $0.key < $1.key }) {
        unsafe lock.addSurface(outputName: name, output: output)
      }
      wake()
      return lock
    }
  }
#else
  // MARK: - Systems without Wayland

  /// A lock surface of one output. No system but Linux makes one.
  @MainActor
  public final class SessionLockSurface {
    public private(set) var geometry: WindowGeometry?
    public private(set) var frameCount = 0
    public var onDraw: (() throws -> [DrawOp])?

    private init() {}

    public func setNeedsDisplay() {}
  }

  /// A session lock. No system but Linux makes one: `Application.makeSessionLock()` throws.
  @MainActor
  public final class SessionLock {
    public private(set) var state: SessionLockState = .unlocked
    public private(set) var surfaces: [SessionLockSurface] = []
    public var onLocked: (() throws -> Void)?
    public var onFinished: (() throws -> Void)?
    public var onSurfaceConfigured: ((SessionLockSurface) throws -> Void)?

    private init() {}

    public func unlockAndDestroy() throws {
      throw PlatformError.protocolMissing(name: "ext_session_lock_manager_v1")
    }
  }

  extension Application {
    /// Session locks are Wayland's `ext-session-lock-v1`: this system has none.
    public func makeSessionLock() throws -> SessionLock {
      throw PlatformError.protocolMissing(name: "ext_session_lock_manager_v1")
    }
  }
#endif
