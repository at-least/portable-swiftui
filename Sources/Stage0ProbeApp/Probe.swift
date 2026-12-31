import Foundation
import OneUI
import OneUIImpeller
import OneUISDL

#if os(Linux)
  import Impeller
#endif

/// A measurement of the event loop, the window or the memory, each in a process of its own. It prints `name=value`
/// lines, and the tests hold the budgets.
enum Probe: String, CaseIterable {
  case latency
  case latencyWithWindow = "latency-with-window"
  case wakeAmongEvents = "wake-among-events"
  case idle
  case obscured
  case resize
  case shutdown
  case nestedRun = "nested-run"
  case inputMethod = "input-method"
  case undefinedExtent = "undefined-extent"
  case fontMemory = "font-memory"
  case offscreenMemory = "offscreen-memory"

  @MainActor
  func run() throws {
    switch self {
    case .latency: try measureLatency(hasWindow: false)
    case .latencyWithWindow: try measureLatency(hasWindow: true)
    case .wakeAmongEvents: try giveWorkAsEventsAreTaken()
    case .idle: try measureIdle()
    case .obscured: try measureObscured()
    case .resize: try measureResize()
    case .shutdown: try endWithinTheFirstFrames()
    case .nestedRun: try runInsideTask()
    case .inputMethod: try driveInputMethod()
    case .undefinedExtent: try drawWithUndefinedExtent()
    case .fontMemory: try measureFontMemory()
    case .offscreenMemory: try measureOffscreenMemory()
    }
  }
}

struct ProbeError: Error, CustomStringConvertible {
  let description: String
}

private func milliseconds(_ duration: Duration) -> Double { duration / .milliseconds(1) }

/// Runs `body` beside the loop, ends the loop with it, and throws what either threw.
@MainActor
private func run(_ application: Application, _ body: @escaping @MainActor () async throws -> Void)
  throws
{
  var result: Result<Void, any Error>?
  Task { @MainActor in
    do {
      try await body()
      result = .success(())
    } catch {
      result = .failure(error)
    }
    application.stop()
  }
  try application.run()
  guard let result else {
    throw ProbeError(description: "the event loop ended before the probe did")
  }
  try result.get()
}

@MainActor
private func plainWindow(_ application: Application) throws -> Window {
  let window = try application.makeWindow(title: "probe", size: OneUI.Size(width: 320, height: 200))
  window.onDraw = { [.fill(Color(red: 1, green: 1, blue: 1))] }
  return window
}

@MainActor
private func waitForFirstFrame(_ window: Window) async throws {
  // Bounded: a window that is never drawn fails here and not at the test's bound.
  for _ in 0..<200 where window.frameCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
  guard window.frameCount > 0 else {
    throw ProbeError(description: "the window showed no frame within 2 seconds")
  }
}

/// From a detached task that slept to the main actor, and with a window on to the drawing of what was changed there.
@MainActor
private func measureLatency(hasWindow: Bool) throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = hasWindow ? try plainWindow(application) : nil
  let clock = ContinuousClock()
  var (value, drawn) = (0, 0)
  var drawnAt = clock.now
  let (changesDrawn, changeDrawn) = AsyncStream.makeStream(of: Int.self)
  window?.onDraw = {
    if drawn != value {
      (drawn, drawnAt) = (value, clock.now)
      changeDrawn.yield(value)
    }
    return [.fill(Color(red: 1, green: 1, blue: 1))]
  }
  var (hops, frames): ([Double], [Double]) = ([], [])
  try run(application) {
    print("driver=\(application.videoDriver)")
    if let window { try await waitForFirstFrame(window) }
    var draws = changesDrawn.makeAsyncIterator()
    let apply: @MainActor @Sendable (Int, ContinuousClock.Instant) -> Void = { change, before in
      hops.append(milliseconds(clock.now - before))
      value = change
      window?.setNeedsDisplay()
    }
    for change in 1...25 {
      let hopped = try await Task.detached {
        try await Task.sleep(for: .milliseconds(20))
        let before = clock.now
        await apply(change, before)
        return before
      }.value
      guard window != nil else { continue }
      // With no timer here, which would end the loop's wait and draw a change that did not end it by itself.
      guard await draws.next() == change else {
        throw ProbeError(description: "another change than \(change) was drawn")
      }
      frames.append(milliseconds(drawnAt - hopped))
    }
  }
  print("changes=\(hops.count)")
  print("hop-max-ms=\(hops.max() ?? .infinity)")
  if window != nil { print("frame-max-ms=\(frames.max() ?? .infinity)") }
}

/// Work for the main actor that comes as the loop takes events, so that its wake is in SDL's queue among them. No timer
/// is on that would hide a wake lost there: the loop would wait for ever.
@MainActor
private func giveWorkAsEventsAreTaken() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  try run(application) {
    try await waitForFirstFrame(window)
    // The window system's events of a new window would end the wait too.
    try await Task.sleep(for: .milliseconds(300))
    let (works, work) = AsyncStream.makeStream(of: Void.self)
    // SDL_PollEvent reads the X11 server only in a round of the loop that follows one with no wait, as when a window
    // asks for its next frame while it is drawn.
    var asksForAnother = true
    window.onDraw = {
      if asksForAnother { window.setNeedsDisplay() }
      asksForAnother = false
      return []
    }
    window.setNeedsDisplay()
    // The X11 server's answer to the title is there, and not yet read, when the loop goes on from this task.
    try window.setTitle("Stage 0, with another title")
    application.beforeNextX11Event {
      Task { @MainActor in work.finish() }
      holdTheMainThread()  // Until the wake is in SDL's queue.
    }
    holdTheMainThread()
    for await _ in works {}
    print("work=done")
  }
}

/// Blocks, where a suspended task would let the loop go on.
@MainActor
private func holdTheMainThread() { Thread.sleep(forTimeInterval: 0.05) }

/// How often the main thread is woken while a window is open and nothing happens.
@MainActor
private func measureIdle() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  try run(application) {
    try await waitForFirstFrame(window)
    try await Task.sleep(for: .milliseconds(200))
    let (before, frames) = (try mainThreadWaits(), window.frameCount)
    try await Task.sleep(for: .seconds(1))
    print("driver=\(application.videoDriver)")
    print("wakes-in-a-second=\(try mainThreadWaits() - before)")
    print("frames-in-a-second=\(window.frameCount - frames)")
  }
}

/// A timer on the main actor that asks for a frame at each tick, with the window seen, occluded, hidden and seen again.
@MainActor
private func measureObscured() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  let clock = ContinuousClock()

  func tick(_ name: String) async throws {
    let frames = window.frameCount
    var (ticks, longest, last) = (0, Duration.zero, clock.now)
    let end = last + .milliseconds(400)
    while clock.now < end {
      try await Task.sleep(for: .milliseconds(20))
      let now = clock.now
      (ticks, longest, last) = (ticks + 1, max(longest, now - last), now)
      window.setNeedsDisplay()
    }
    print("\(name)-ticks=\(ticks)")
    print("\(name)-longest-gap-ms=\(milliseconds(longest))")
    print("\(name)-frames=\(window.frameCount - frames)")
  }

  func waitUntil(visible: Bool) async throws {
    for _ in 0..<100 where window.isVisible != visible {
      try await Task.sleep(for: .milliseconds(10))
    }
    guard window.isVisible == visible else {
      throw ProbeError(
        description: "the window did not become \(visible ? "visible" : "obscured") within a second"
      )
    }
  }

  try run(application) {
    try await waitForFirstFrame(window)
    try await tick("seen")
    try application.simulate(.occluded(true), in: window)
    try await waitUntil(visible: false)
    try await tick("occluded")
    try application.simulate(.occluded(false), in: window)
    try await waitUntil(visible: true)
    try window.hide()
    try await waitUntil(visible: false)
    try await tick("hidden")
    try window.show()
    try await waitUntil(visible: true)
    try await tick("shown-again")
  }
}

/// The size of the images right after the first frame of each new size.
@MainActor
private func measureResize() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  try run(application) {
    try await waitForFirstFrame(window)
    // Wider step by step as an edge is dragged, then jumps.
    let sizes =
      (1...30).map { OneUI.Size(width: 320 + 7 * Double($0), height: 200 + 3 * Double($0)) } + [
        OneUI.Size(width: 260, height: 410), OneUI.Size(width: 640, height: 480),
      ]
    var wrong: [String] = []
    for size in sizes {
      var changedAt: Int?
      window.onEvent = { if $0 == .geometryChanged { changedAt = window.frameCount } }
      try window.requestSize(size)
      for _ in 0..<100 {
        if let changedAt, window.frameCount > changedAt { break }
        try await Task.sleep(for: .milliseconds(1))
      }
      guard changedAt != nil else {
        throw ProbeError(description: "the window did not become \(size)")
      }
      if window.imageSize != window.geometry.pixels || window.geometry.size != size {
        wrong.append(
          "\(size): geometry \(window.geometry), images \(String(describing: window.imageSize))")
      }
    }
    print("driver=\(application.videoDriver)")
    print("sizes=\(sizes.count)")
    print("wrong=\(wrong)")
  }
}

/// Which of the graphics' threads outlive the loop. One that still compiled a pipeline as the process ended would do so
/// in a driver that is being taken down.
@MainActor
private func endWithinTheFirstFrames() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  // The usual handler, which holds its own window.
  window.onEvent = { if $0 == .closeRequested { application.close(window) } }
  try run(application) {
    try await waitForFirstFrame(window)
    print("graphics-threads=\(try threadNames().count(where: isImpellers))")
  }
  print("graphics-threads-left=\(try threadNames().filter(isImpellers))")
}

private func isImpellers(_ thread: String) -> Bool {
  thread.hasPrefix("io.worker") || thread.hasPrefix("Iplr")
}

/// `run()` where it could not serve the main actor. It has to say so and not to wait for ever.
@MainActor
private func runInsideTask() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  try run(application) {
    do {
      try application.run()
      print("error=none")
    } catch let error as EventLoopError {
      print("error=\(error)")
    }
    print("driver-after=\(application.videoDriver)")
  }
}

/// What an input method for Chinese sends, through SDL's queue into the editor.
@MainActor
private func driveInputMethod() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let window = try application.makeWindow(title: "probe", size: OneUI.Size(width: 440, height: 220))
  let screen = ProbeScreen(
    application: application, window: window, fonts: fonts, families: families)
  try screen.open()

  func report(_ step: String) async throws {
    let frames = window.frameCount
    for _ in 0..<100 where window.frameCount == frames {
      try await Task.sleep(for: .milliseconds(5))
    }
    let (area, caret) = (
      try window.textInputArea(), window.geometry.units(try screen.caretInWindow())
    )
    print("\(step)-text=\(screen.editor.text)")
    print("\(step)-shown=\(try screen.editor.displayedText)")
    print("\(step)-caret=\(screen.editor.displayedCaret.scalar.value)")
    print("\(step)-area-x=\(area.x)")
    print(
      "\(step)-area-off-by=\(max(abs(area.x - caret.x), abs(area.y - caret.y), abs(area.height - caret.height)))"
    )
  }

  try run(application) {
    try await waitForFirstFrame(window)
    print("driver=\(application.videoDriver)")
    // The committed text ends in an emoji of 7 scalars and 11 UTF-16 code units, and the character that is converted is
    // 1 scalar and 2 code units: a wrong unit shows at once.
    try application.simulate(.textEditing("ㄋㄧˇ", start: 3, length: 0), in: window)
    try await report("composing")
    try application.simulate(.textEditing("𠮷好", start: 0, length: 1), in: window)
    try await report("converting")
    try application.simulate(.textEditing("", start: -1, length: -1), in: window)
    try application.simulate(.textInput("你好"), in: window)
    try await report("committed")
  }
}

/// A surface that leaves the size to the program, as every one of Wayland's does.
@MainActor
private func drawWithUndefinedExtent() throws {
  #if os(Linux)
    let context = try Context.vulkan(instanceExtensions: ["VK_EXT_headless_surface"])
    print("device=\(try context.vulkanDeviceName())")
    print(
      "extensions-of-impeller=\(Context.instanceExtensionsOfImpeller.sorted().joined(separator: " "))"
    )
    let sizes = [Impeller.PixelSize(width: 640, height: 480), PixelSize(width: 801, height: 333)]
    let swapchain = try VulkanSwapchain.headless(context: context, size: sizes[0])
    for size in sizes {
      swapchain.size = size
      let builder = try DisplayListBuilder()
      builder.draw(try Paint(Impeller.Color(red: 1, green: 0, blue: 0)))
      let surface = try swapchain.nextSurface()
      try surface.draw(try builder.build())
      try surface.present()
      let images = swapchain.imageSize.map { "\($0.width)x\($0.height)" } ?? "none"
      print("wanted-\(size.width)x\(size.height)=\(images)")
    }
  #else
    throw ProbeError(
      description: "undefined-extent is about Vulkan's surfaces, which Linux alone uses here")
  #endif
}

/// The memory of the process as fonts are registered and characters drawn, then the same ones over and over, through a
/// swapchain as a window's frames are.
@MainActor
private func measureFontMemory() throws {
  #if os(Linux)
    let registry = try FontRegistry(missingGlyphs: .refused)
    print("start-bytes=\(try residentBytes())")
    let family = "Noto Sans CJK TC"
    try registry.registerSystemFamily(family, weights: [.regular, .bold])
    print("registered-bytes=\(try residentBytes())")
    // Only now, as the graphics driver's own threads go on taking memory for a while after its first frame.
    let context = try Context.vulkan(instanceExtensions: ["VK_EXT_headless_surface"])
    let swapchain = try VulkanSwapchain.headless(
      context: context, size: PixelSize(width: 800, height: 800))
    let encoder = SceneEncoder(fonts: registry)
    let style = TextStyle(
      families: [family], size: 20, color: OneUI.Color(red: 0, green: 0, blue: 0))
    func draw(_ text: String) throws {
      let list = try encoder.displayList(
        for: [.text(text, style, at: OneUI.Point(x: 0, y: 0), width: 800)], scale: 1)
      let surface = try swapchain.nextSurface()
      try surface.draw(list)
      try surface.present()
    }
    for _ in 0..<20 { try draw("一") }
    print("one-character-bytes=\(try residentBytes())")
    let characters = (0..<1_200).compactMap { Unicode.Scalar(0x4E00 + $0).map(Character.init) }
    func drawAll() throws {
      for start in stride(from: 0, to: characters.count, by: 300) {
        try draw(String(characters[start..<min(start + 300, characters.count)]))
      }
    }
    try drawAll()
    print("first-pass-bytes=\(try residentBytes())")
    for _ in 0..<250 { try drawAll() }
    print("thousand-more-frames-bytes=\(try residentBytes())")
    print("characters=\(Set(characters).count)")
  #else
    throw ProbeError(description: "font-memory draws through Vulkan's headless surface")
  #endif
}

/// What the process keeps of each image drawn with no window.
@MainActor
private func measureOffscreenMemory() throws {
  let renderer = try OffscreenRenderer(fonts: try FontRegistry(missingGlyphs: .refused))
  func draw(_ count: Int) throws {
    for _ in 0..<count {
      _ = try renderer.image(
        of: [.fill(Color(red: 1, green: 0, blue: 0))], size: OneUI.Size(width: 80, height: 80))
    }
  }
  try draw(200)
  let before = try residentBytes()
  try draw(1_000)
  print("bytes-kept-of-an-image=\((try residentBytes() - before) / 1_000)")
}
