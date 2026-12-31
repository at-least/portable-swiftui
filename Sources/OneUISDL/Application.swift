import CSDL3
import Impeller
public import OneUI
public import OneUIImpeller

/// Owns SDL, the main thread's event loop, the graphics context and the windows. One is made in a process.
@MainActor
public final class Application {
  private let mainQueue: MainQueue
  private let encoder: SceneEncoder
  private var windows: [SDL_WindowID: Window] = [:]
  private var isStopped = false
  /// What a window threw where SDL called it and could not take an error; the loop throws it.
  private var failure: (any Error)?
  /// Made for the first window. A program with no window needs no graphics device.
  private var madeContext: Context?

  public init(fonts: FontRegistry) throws {
    encoder = SceneEncoder(fonts: fonts)
    // Else SDL follows the last window's close request with one to quit, and a program would ask its user twice.
    try unsafe sdl(SDL_SetHint(SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE, "0"), "SDL_SetHint")
    try sdl(SDL_Init(kSDLInitVideo), "SDL_Init")
    do {
      mainQueue = try MainQueue()
    } catch {
      SDL_Quit()
      throw error
    }
  }

  /// SDL's name for the window system in use: "wayland", "x11", "cocoa" or "dummy".
  public var videoDriver: String {
    unsafe SDL_GetCurrentVideoDriver().map { unsafe String(cString: $0) } ?? "none"
  }

  /// `size` is in points.
  public func makeWindow(title: String, size: Size) throws -> Window {
    let window = try Window(title: title, size: size, context: try context(), encoder: encoder) {
      [mainQueue] in
      mainQueue.wake()
    }
    windows[window.id] = window
    return window
  }

  public func close(_ window: Window) {
    windows[window.id] = nil
    window.close()
  }

  /// Ends `run()` after what the loop is doing now.
  public func stop() {
    isStopped = true
    mainQueue.wake()
  }

  /// Serves the windows and the main actor until `stop()` or an error, then closes the windows and SDL. It is called
  /// once, from synchronous code of main.swift: a `@MainActor` task that called it would keep every other from running.
  public func run() throws {
    // First, as a loop that is refused inside another one must not close the other one's windows.
    try mainQueue.checkIsServed()
    defer {
      for window in windows.values { window.close() }
      windows = [:]
      // The last reference, which ends Impeller's threads: one that still compiled a pipeline as the process ended
      // would do so in a driver that is being taken down.
      madeContext = nil
      SDL_Quit()
    }
    #if os(macOS)
      try drawDuringLiveResize()
    #endif
    while true {
      // In this order: work that comes to the main queue after it was run leaves its wake event for the wait below. Run
      // before the events are taken, that event would be taken with them and the work would wait for the next one.
      var event = unsafe SDL_Event()
      while unsafe SDL_PollEvent(&event) { try unsafe handle(event) }
      mainQueue.run()
      for window in windows.values { try window.drawIfNeeded() }
      if let failure { throw failure }
      if isStopped { return }
      if windows.values.contains(where: \.canDraw) { continue }
      try unsafe sdl(SDL_WaitEvent(&event), "SDL_WaitEvent")
      try unsafe handle(event)
    }
  }

  public var clipboard: String {
    get {
      // SDL gives an empty text both for an empty clipboard and for a failure, which only its error tells apart.
      SDL_ClearError()
      guard let text = unsafe SDL_GetClipboardText() else { return "" }
      defer { unsafe SDL_free(text) }
      let read = unsafe String(cString: text)
      if read.isEmpty, unsafe SDL_GetError().pointee != 0 {
        printNote("the clipboard was not read: \(SDLError("SDL_GetClipboardText"))")
      }
      return read
    }
    set {
      if unsafe !SDL_SetClipboardText(newValue) {
        printNote("the text was not copied: \(SDLError("SDL_SetClipboardText"))")
      }
    }
  }

  private func context() throws -> Context {
    if let madeContext { return madeContext }
    #if os(Linux)
      try sdl(SDL_Vulkan_LoadLibrary(nil), "SDL_Vulkan_LoadLibrary")
      let context = try Context.vulkan(instanceExtensions: try Window.vulkanInstanceExtensions())
    #else
      let context = try Context.metal()
    #endif
    madeContext = context
    return context
  }

  private func handle(_ event: SDL_Event) throws {
    if unsafe event.type == SDL_EVENT_QUIT.rawValue {
      for window in windows.values { try window.onEvent(.closeRequested) }
      return
    }
    var event = unsafe event
    guard let target = unsafe SDL_GetWindowFromEvent(&event) else { return }
    try unsafe windows[SDL_GetWindowID(target)]?.handle(event)
  }

  #if os(macOS)
    /// While the user drags a window's edge macOS keeps the thread in a loop of its own, inside SDL's wait. SDL calls an
    /// event watch from there.
    private func drawDuringLiveResize() throws {
      try unsafe sdl(
        SDL_AddEventWatch(drawExposedWindow, Unmanaged.passUnretained(self).toOpaque()),
        "SDL_AddEventWatch")
    }

    fileprivate func drawNow(_ id: SDL_WindowID) {
      guard let window = windows[id], failure == nil else { return }
      do {
        try window.updateGeometry()
        window.setNeedsDisplay()
        try window.drawIfNeeded()
      } catch {
        failure = error
      }
    }
  #endif
}

#if os(macOS)
  /// A function of the file, as SDL calls it on whichever thread sends an event, where a closure written in a method of
  /// `Application` would belong to the main actor and stop the program.
  private func drawExposedWindow(
    application: UnsafeMutableRawPointer?, event: UnsafeMutablePointer<SDL_Event>?
  ) -> Bool {
    guard SDL_IsMainThread(), let application = unsafe application,
      let event = unsafe event?.pointee,
      unsafe event.type == SDL_EVENT_WINDOW_EXPOSED.rawValue
    else { return true }
    nonisolated(unsafe) let address: UnsafeMutableRawPointer = unsafe application
    let window = unsafe event.window.windowID
    MainActor.assumeIsolated {
      unsafe Unmanaged<Application>.fromOpaque(address).takeUnretainedValue().drawNow(window)
    }
    return true
  }
#endif
