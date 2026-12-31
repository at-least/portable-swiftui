import CSDL3
import Impeller
public import SwiftOneUI
import SwiftOneUIImpeller

@MainActor
@safe
public final class Window {
  let id: SDL_WindowID
  /// Nil once the window is closed, as is the context.
  private var handle: OpaquePointer?
  private var context: Context?
  private let encoder: SceneEncoder
  private let wake: () -> Void
  private var visibility = Visibility()
  private var needsDisplay = true
  private var swapchain: VulkanSwapchain?

  public private(set) var geometry: WindowGeometry
  /// How many frames were shown.
  public private(set) var frameCount = 0

  public var onEvent: (WindowEvent) throws -> Void = { _ in }
  /// Gives the whole frame, in points, each time the window is drawn.
  public var onDraw: () throws -> [DrawOp] = { [] }

  public var isVisible: Bool { visibility.isVisible }

  init(
    title: String, size: SwiftOneUI.Size, context: Context, encoder: SceneEncoder,
    wake: @escaping () -> Void
  ) throws {
    // SDL counts the size in its own units, of which X11 with a scale of 2 has two in a point.
    let unitsPerPoint = Double(SDL_GetDisplayContentScale(SDL_GetPrimaryDisplay()))
    try sdl(unitsPerPoint > 0, "SDL_GetDisplayContentScale")
    let graphics = kSDLWindowVulkan
    let created = unsafe SDL_CreateWindow(
      title, Int32((size.width * unitsPerPoint).rounded()),
      Int32((size.height * unitsPerPoint).rounded()),
      graphics | kSDLWindowResizable | kSDLWindowHighPixelDensity)
    guard let created = unsafe created else { throw SDLError("SDL_CreateWindow") }
    unsafe handle = unsafe created
    id = unsafe SDL_GetWindowID(created)
    self.context = context
    self.encoder = encoder
    self.wake = wake
    geometry = unsafe try Window.geometry(of: created)
    do {
      try unsafe attach(to: created, by: context)
    } catch {
      close()
      throw error
    }
  }

  public func setNeedsDisplay() {
    needsDisplay = true
    wake()
  }

  /// Gives the window's keys to the input method. `caret` is where its list of candidates belongs.
  public func startTextInput(caret: SwiftOneUI.Rect) throws {
    guard let handle = unsafe handle else { return }
    try setTextInputCaret(caret)
    try unsafe sdl(SDL_StartTextInput(handle), "SDL_StartTextInput")
  }

  public func setTextInputCaret(_ caret: SwiftOneUI.Rect) throws {
    guard let handle = unsafe handle else { return }
    let units = geometry.units(caret)
    var area = SDL_Rect(
      x: Int32(units.x.rounded(.down)), y: Int32(units.y.rounded(.down)),
      w: Int32(max(1, units.width.rounded(.up))),
      h: Int32(max(1, units.height.rounded(.up))))
    try unsafe sdl(SDL_SetTextInputArea(handle, &area, 0), "SDL_SetTextInputArea")
  }

  /// The caret's rectangle that SDL was last given, in SDL's units.
  public func textInputArea() throws -> SwiftOneUI.Rect {
    var area = SDL_Rect()
    var cursor: Int32 = 0
    try unsafe sdl(SDL_GetTextInputArea(handle, &area, &cursor), "SDL_GetTextInputArea")
    return SwiftOneUI.Rect(
      x: Double(area.x), y: Double(area.y), width: Double(area.w), height: Double(area.h))
  }

  public func stopTextInput() throws {
    guard let handle = unsafe handle else { return }
    try unsafe sdl(SDL_StopTextInput(handle), "SDL_StopTextInput")
  }

  public func setTitle(_ title: String) throws {
    try unsafe sdl(SDL_SetWindowTitle(handle, title), "SDL_SetWindowTitle")
  }

  /// Asks the window system for another size, in points. It comes with `geometryChanged`, if at all.
  public func requestSize(_ size: SwiftOneUI.Size) throws {
    let units = geometry.units(SwiftOneUI.Rect(x: 0, y: 0, width: size.width, height: size.height))
    let done = unsafe SDL_SetWindowSize(
      handle, Int32(units.width.rounded()), Int32(units.height.rounded()))
    try sdl(done, "SDL_SetWindowSize")
  }

  public func hide() throws { try unsafe sdl(SDL_HideWindow(handle), "SDL_HideWindow") }

  public func show() throws { try unsafe sdl(SDL_ShowWindow(handle), "SDL_ShowWindow") }

  /// What the images the window is shown from measure. It is `geometry.pixels` once the frame after a resize is shown.
  public var imageSize: SwiftOneUI.PixelSize? {
    swapchain?.imageSize.map { SwiftOneUI.PixelSize(width: $0.width, height: $0.height) }
  }

  var canDraw: Bool {
    needsDisplay && visibility.isVisible && geometry.pixels.width > 0 && geometry.pixels.height > 0
  }

  func drawIfNeeded() throws {
    guard canDraw else { return }
    needsDisplay = false
    let frame = try encoder.displayList(for: try onDraw(), scale: geometry.pixelsPerPoint)
    guard let swapchain else { return }
    swapchain.size = Impeller.PixelSize(geometry.pixels)
    let surface = try swapchain.nextSurface()
    try surface.draw(frame)
    try surface.present()
    frameCount += 1
  }

  func setObstacle(_ obstacle: Visibility.Obstacle, _ isThere: Bool) {
    visibility.set(obstacle, isThere)
    // What was on the screen may be gone once the window is seen again.
    needsDisplay = true
  }

  func updateGeometry() throws {
    guard let handle = unsafe handle else { return }
    let now = unsafe try Window.geometry(of: handle)
    guard now != geometry else { return }
    geometry = now
    needsDisplay = true
    try onEvent(.geometryChanged)
  }

  func close() {
    guard let window = unsafe handle else { return }
    unsafe handle = nil
    // What draws into the window goes before the window.
    swapchain = nil
    unsafe SDL_DestroyWindow(window)
    context = nil
    // The program's closures usually hold the window that holds them.
    onEvent = { _ in }
    onDraw = { [] }
  }

  private static func geometry(of window: OpaquePointer) throws -> WindowGeometry {
    var (width, height): (Int32, Int32) = (0, 0)
    try unsafe sdl(SDL_GetWindowSizeInPixels(window, &width, &height), "SDL_GetWindowSizeInPixels")
    let scale = unsafe SDL_GetWindowDisplayScale(window)
    try sdl(scale > 0, "SDL_GetWindowDisplayScale")
    let density = unsafe SDL_GetWindowPixelDensity(window)
    try sdl(density > 0, "SDL_GetWindowPixelDensity")
    return WindowGeometry(
      pixels: SwiftOneUI.PixelSize(width: Int(width), height: Int(height)),
      pixelsPerPoint: Double(scale),
      pixelsPerUnit: Double(density))
  }

  static func vulkanInstanceExtensions() throws -> [String] {
    var count: UInt32 = 0
    guard let names = unsafe SDL_Vulkan_GetInstanceExtensions(&count) else {
      throw SDLError("SDL_Vulkan_GetInstanceExtensions")
    }
    return (0..<Int(count)).compactMap { index in
      unsafe names[index].map { unsafe String(cString: $0) }
    }
  }

  private func attach(to window: OpaquePointer, by context: Context) throws {
    var surface: VkSurfaceKHR?
    let made = unsafe SDL_Vulkan_CreateSurface(
      window, try context.vulkanInstance(), nil, &surface)
    guard made, let surface = unsafe surface else { throw SDLError("SDL_Vulkan_CreateSurface") }
    swapchain = unsafe try VulkanSwapchain(
      context: context, surface: surface, size: Impeller.PixelSize(geometry.pixels))
  }
}

extension Impeller.PixelSize {
  fileprivate init(_ size: SwiftOneUI.PixelSize) {
    self.init(width: size.width, height: size.height)
  }
}
