import Foundation
import Impeller
import SwiftOneUI
import SwiftOneUIImpeller
import SwiftOneUIPlatform

/// A measurement of the Wayland event loop, window swapchain, IME, clipboard, or memory, each in its own process.
/// Prints `name=value` lines whose budgets are checked by `Stage0ProbeTests`.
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
  case clipboard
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
    case .clipboard: try verifyClipboardSelfRoundtrip()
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
  let window = try application.makeWindow(
    title: "probe", size: SwiftOneUI.Size(width: 320, height: 200))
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

/// From a detached task that slept to `@MainActor`, and with a window on to the drawing of what was changed there.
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
        try await Task.sleep(for: .milliseconds(25))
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

/// Work for `@MainActor` that arrives while Wayland events are dispatched. No timer is running that would hide a lost
/// wake: the loop would block forever if `poll()` missed the libdispatch eventfd.
@MainActor
private func giveWorkAsEventsAreTaken() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  try run(application) {
    try await waitForFirstFrame(window)
    try await Task.sleep(for: .milliseconds(200))
    let (works, work) = AsyncStream.makeStream(of: Void.self)
    try window.setTitle("Stage 1W, with updated title")
    application.beforeNextWaylandDispatch {
      Task { @MainActor in work.finish() }
      holdTheMainThread()
    }
    holdTheMainThread()
    for await _ in works {}
    print("work=done")
  }
}

/// Blocks, where a suspended task would let the loop go on.
@MainActor
private func holdTheMainThread() { Thread.sleep(forTimeInterval: 0.05) }

/// How often the main thread is woken while a Wayland window is open and idle.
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

/// A timer on `@MainActor` requesting a frame on each tick while the window is seen, suspended, hidden, and shown
/// again.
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
    try application.simulate(.suspended(true), in: window)
    try await waitUntil(visible: false)
    try await tick("suspended")
    try application.simulate(.suspended(false), in: window)
    try await waitUntil(visible: true)
    try window.hide()
    try await waitUntil(visible: false)
    try await tick("hidden")
    try window.show()
    try await waitUntil(visible: true)
    try await tick("shown-again")
  }
}

/// 32 resizes in a row plus fractional scale transitions (1.25x, 1.5x, 2.0x) on real headless Wayland (`weston`).
@MainActor
private func measureResize() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  try run(application) {
    try await waitForFirstFrame(window)
    let sizes =
      (1...30).map { SwiftOneUI.Size(width: 320 + 7 * Double($0), height: 200 + 3 * Double($0)) }
      + [
        SwiftOneUI.Size(width: 260, height: 410), SwiftOneUI.Size(width: 640, height: 480),
      ]
    var wrong: [String] = []
    for size in sizes {
      var changedAt: Int?
      window.onEvent = { if $0 == .geometryChanged { changedAt = window.frameCount } }
      try window.requestSize(size)
      for _ in 0..<200 {
        if let changedAt, window.frameCount > changedAt { break }
        try await Task.sleep(for: .milliseconds(2))
      }
      guard changedAt != nil else {
        throw ProbeError(description: "the window did not become \(size)")
      }
      if window.imageSize != window.geometry.pixels || window.geometry.size != size {
        wrong.append(
          "\(size): geometry \(window.geometry), images \(String(describing: window.imageSize))")
      }
    }

    // Verify wp_fractional_scale_v1 + wp_viewport physical pixel backing sizes at 1.25x, 1.5x, and 2.0x.
    let fractionalCases: [(name: String, numerator: UInt32, expected: SwiftOneUI.PixelSize)] = [
      ("scale-125", 150, SwiftOneUI.PixelSize(width: 800, height: 600)),
      ("scale-150", 180, SwiftOneUI.PixelSize(width: 960, height: 720)),
      ("scale-200", 240, SwiftOneUI.PixelSize(width: 1280, height: 960)),
    ]
    for scaleCase in fractionalCases {
      let beforeFrames = window.frameCount
      try application.simulate(.fractionalScale(scaleCase.numerator), in: window)
      for _ in 0..<200 where window.frameCount == beforeFrames {
        try await Task.sleep(for: .milliseconds(2))
      }
      let actual = window.imageSize.map { "\($0.width)x\($0.height)" } ?? "none"
      print("\(scaleCase.name)=\(actual)")
      if window.imageSize != scaleCase.expected || window.geometry.pixels != scaleCase.expected {
        wrong.append(
          "\(scaleCase.name): expected \(scaleCase.expected), got geometry \(window.geometry.pixels), images \(actual)"
        )
      }
    }

    print("driver=\(application.videoDriver)")
    print("sizes=\(sizes.count)")
    print("wrong=\(wrong)")
  }
}

/// Which of Impeller's threads outlive the loop.
@MainActor
private func endWithinTheFirstFrames() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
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

/// `run()` where it could not serve `@MainActor`. It must throw cleanly without closing the outer Wayland connection.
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

/// Exercises Wayland `zwp_text_input_v3` double-buffered preedit, commit, done, and cursor rectangle updates through
/// `LineEditor`.
@MainActor
private func driveInputMethod() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let window = try application.makeWindow(
    title: "probe", size: SwiftOneUI.Size(width: 440, height: 248))
  window.titleFontFamilies = families
  let screen = ProbeScreen(
    application: application, window: window, fonts: fonts, families: families)
  try screen.open()

  func report(_ step: String) async throws {
    let frames = window.frameCount
    for _ in 0..<100 where window.frameCount == frames {
      try await Task.sleep(for: .milliseconds(5))
    }
    let area = window.textInputArea()
    let expected = window.surfaceRect(forContentRect: try screen.caretInContent())
    print("\(step)-text=\(screen.editor.text)")
    print("\(step)-shown=\(try screen.editor.displayedText)")
    print("\(step)-caret=\(screen.editor.displayedCaret.scalar.value)")
    print("\(step)-area-x=\(area.x)")
    print("\(step)-area-y=\(area.y)")
    print(
      "\(step)-area-off-by=\(max(abs(area.x - expected.x), abs(area.y - expected.y), abs(area.height - expected.height)))"
    )
  }

  try run(application) {
    try await waitForFirstFrame(window)
    print("driver=\(application.videoDriver)")
    // Wayland zwp_text_input_v3 preedit offsets are UTF-8 bytes:
    // "ㄋㄧˇ" is 8 UTF-8 bytes (3 scalars: 3+3+2); "𠮷好" has "𠮷" as 4 UTF-8 bytes (1 scalar, 2 UTF-16 units).
    try application.simulate(
      .textInputBatch(preedit: (text: "ㄋㄧˇ", cursorBegin: 8, cursorEnd: 8), commit: nil),
      in: window)
    try await report("composing")
    try application.simulate(
      .textInputBatch(preedit: (text: "𠮷好", cursorBegin: 0, cursorEnd: 4), commit: nil),
      in: window)
    try await report("converting")
    try application.simulate(
      .textInputBatch(preedit: nil, commit: "你好"),
      in: window)
    try await report("committed")
  }
}

/// Verifies `wl_data_device` copy and paste of our own selection returns immediately without self-deadlock.
@MainActor
private func verifyClipboardSelfRoundtrip() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  try run(application) {
    try await waitForFirstFrame(window)
    let sample = "Wayland CSD 剪貼簿 👨‍👩‍👧‍👦"
    application.clipboard = sample
    print("clipboard-readback=\(application.clipboard)")
  }
}

/// A surface that leaves the size to the program, as every one of Wayland's does.
@MainActor
private func drawWithUndefinedExtent() throws {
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
}

/// The memory of the process as fonts are registered and characters drawn, then the same ones over and over, through a
/// swapchain as a window's frames are.
@MainActor
private func measureFontMemory() throws {
  let registry = try FontRegistry(missingGlyphs: .refused)
  print("start-bytes=\(try residentBytes())")
  let family = "Noto Sans CJK TC"
  try registry.registerSystemFamily(family, weights: [.regular, .bold])
  print("registered-bytes=\(try residentBytes())")
  let context = try Context.vulkan(instanceExtensions: ["VK_EXT_headless_surface"])
  let swapchain = try VulkanSwapchain.headless(
    context: context, size: PixelSize(width: 800, height: 800))
  let encoder = SceneEncoder(fonts: registry)
  let style = TextStyle(
    families: [family], size: 20, color: SwiftOneUI.Color(red: 0, green: 0, blue: 0))
  func draw(_ text: String) throws {
    let list = try encoder.displayList(
      for: [.text(text, style, at: SwiftOneUI.Point(x: 0, y: 0), width: 800)], scale: 1)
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
}

/// What the process keeps of each image drawn with no window.
@MainActor
private func measureOffscreenMemory() throws {
  let renderer = try OffscreenRenderer(fonts: try FontRegistry(missingGlyphs: .refused))
  func draw(_ count: Int) throws {
    for _ in 0..<count {
      _ = try renderer.image(
        of: [.fill(Color(red: 1, green: 0, blue: 0))], size: SwiftOneUI.Size(width: 80, height: 80))
    }
  }
  try draw(200)
  let before = try residentBytes()
  try draw(1_000)
  print("bytes-kept-of-an-image=\((try residentBytes() - before) / 1_000)")
}
