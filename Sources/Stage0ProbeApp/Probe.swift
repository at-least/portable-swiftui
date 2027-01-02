import Foundation
import Impeller
import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIImpeller
import PortableSwiftUIPlatform
import TestWaylandInputMethod

/// A measurement of the Wayland event loop, window swapchain, IME, clipboard, or memory, each in its own process.
/// Prints `name=value` lines whose budgets are checked by `Stage0ProbeTests`.
enum Probe: String, CaseIterable {
  case latency
  case latencyWithWindow = "latency-with-window"
  case wakeAmongEvents = "wake-among-events"
  case idle
  case obscured
  case resize
  case fullscreen
  case shutdown
  case nestedRun = "nested-run"
  case inputMethod = "input-method"
  case wireIme = "wire-ime"
  case clipboard
  case undefinedExtent = "undefined-extent"
  case fontMemory = "font-memory"
  case offscreenMemory = "offscreen-memory"
  case stage1ViewGraph = "stage1-viewgraph"
  case stage2Controls = "stage2-controls"
  case stage3Fields = "stage3-fields"
  case swiftUIApp = "swiftui-app"
  case win32Ime = "win32-ime"
  case cursorAndAlpha = "cursor-and-alpha"
  case sessionLock = "session-lock"
  case sessionLockCallbacks = "session-lock-callbacks"
  case layerShell = "layer-shell"

  @MainActor
  func run() throws {
    switch self {
    case .latency: try measureLatency(hasWindow: false)
    case .latencyWithWindow: try measureLatency(hasWindow: true)
    case .wakeAmongEvents: try giveWorkAsEventsAreTaken()
    case .idle: try measureIdle()
    case .obscured: try measureObscured()
    case .resize: try measureResize()
    case .fullscreen: try driveFullscreen()
    case .shutdown: try endWithinTheFirstFrames()
    case .nestedRun: try runInsideTask()
    case .inputMethod: try driveInputMethod()
    case .wireIme: try driveInputMethodOverTheWire()
    case .clipboard: try verifyClipboardSelfRoundtrip()
    case .undefinedExtent: try drawWithUndefinedExtent()
    case .fontMemory: try measureFontMemory()
    case .offscreenMemory: try measureOffscreenMemory()
    case .stage1ViewGraph: try runStage1ViewGraphProbe()
    case .stage2Controls: try runStage2ControlsProbe()
    case .stage3Fields: try runStage3FieldsProbe()
    case .swiftUIApp: try runSwiftUIAppProbe()
    case .win32Ime: try runWin32ImeProbe()
    case .cursorAndAlpha: try driveCursorAndAlpha()
    case .sessionLock: try driveSessionLock()
    case .sessionLockCallbacks: try driveSessionLockReleasedByCallbacks()
    case .layerShell: try driveLayerShell()
    }
  }
}

struct ProbeError: Error, CustomStringConvertible {
  let description: String
}

private func milliseconds(_ duration: Duration) -> Double { duration / .milliseconds(1) }

/// Runs `body` beside the loop, ends the loop with it, and throws what either threw.
@MainActor
func run(_ application: Application, _ body: @escaping @MainActor () async throws -> Void)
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
private func plainWindow(_ application: Application) throws -> PortableSwiftUIPlatform.Window {
  let window = try application.makeWindow(
    title: "probe", size: PortableSwiftUI.Size(width: 320, height: 200))
  window.onDraw = { [.fill(Color(red: 1, green: 1, blue: 1))] }
  return window
}

@MainActor
func waitForFirstFrame(_ window: PortableSwiftUIPlatform.Window) async throws {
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
      (1...30).map {
        PortableSwiftUI.Size(width: 320 + 7 * Double($0), height: 200 + 3 * Double($0))
      }
      + [
        PortableSwiftUI.Size(width: 260, height: 410),
        PortableSwiftUI.Size(width: 640, height: 480),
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
    let fractionalCases: [(name: String, numerator: UInt32, expected: PortableSwiftUI.PixelSize)] =
      [
        ("scale-125", 150, PortableSwiftUI.PixelSize(width: 800, height: 600)),
        ("scale-150", 180, PortableSwiftUI.PixelSize(width: 960, height: 720)),
        ("scale-200", 240, PortableSwiftUI.PixelSize(width: 1280, height: 960)),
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

/// `Window.setFullscreen(_:)` on a real compositor: a request to go fullscreen is answered by a configure of the
/// output's size with the fullscreen state, which `isFullscreen`, the window's size and the chrome follow, and a request
/// to leave by one that leaves the size to the window, which takes back the one it had before.
@MainActor
private func driveFullscreen() throws {
  let application = try Application(fonts: try FontRegistry(missingGlyphs: .refused))
  let window = try plainWindow(application)
  var (fullscreenChanges, restoredChanges) = (0, 0)
  // The frames presented when the chrome last went into or out of fullscreen. A frame presented between the request and
  // the compositor's answer shows the window as it was, so the count at the request says nothing.
  var framesAtChange: Int?
  var wasFullscreen = false
  window.onEvent = { event in
    if case .chromeChanged(let state) = event {
      if state.isFullscreen { fullscreenChanges += 1 } else { restoredChanges += 1 }
      if state.isFullscreen != wasFullscreen {
        wasFullscreen = state.isFullscreen
        framesAtChange = window.frameCount
      }
    }
  }

  /// Waits until the window is or is not fullscreen, as the compositor answered, then for a frame drawn since the chrome
  /// said so.
  func settle(fullscreen: Bool) async throws {
    func isDrawn() -> Bool {
      window.isFullscreen == fullscreen && framesAtChange.map { window.frameCount > $0 } == true
    }
    for _ in 0..<200 where !isDrawn() {
      try await Task.sleep(for: .milliseconds(10))
    }
    guard window.isFullscreen == fullscreen else {
      throw ProbeError(
        description:
          "the window did not become \(fullscreen ? "fullscreen" : "a window again") within 2 seconds"
      )
    }
    guard isDrawn() else {
      throw ProbeError(description: "no frame was drawn after the window changed")
    }
  }

  func report(_ step: String) {
    let size = window.geometry.size
    print("\(step)=\(window.isFullscreen)")
    print("\(step)-size=\(Int(size.width))x\(Int(size.height))")
    print("\(step)-pixels=\(window.imageSize.map { "\($0.width)x\($0.height)" } ?? "none")")
    print("\(step)-titlebar=\(window.chromeLayout.state.isTitlebarVisible)")
  }

  try run(application) {
    try await waitForFirstFrame(window)
    report("before")
    window.setFullscreen(true)
    try await settle(fullscreen: true)
    report("fullscreen")
    print("fullscreen-changes=\(fullscreenChanges)")
    print("restored-so-far=\(restoredChanges)")
    framesAtChange = nil
    window.setFullscreen(false)
    try await settle(fullscreen: false)
    report("after")
    print("fullscreen-changes-after=\(fullscreenChanges)")
    print("restored-changes=\(restoredChanges)")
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

func isImpellers(_ thread: String) -> Bool {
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
    title: "probe", size: PortableSwiftUI.Size(width: 440, height: 248))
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
    families: [family], size: 20, color: PortableSwiftUI.Color(red: 0, green: 0, blue: 0))
  func draw(_ text: String) throws {
    let list = try encoder.displayList(
      for: [.text(text, style, at: PortableSwiftUI.Point(x: 0, y: 0), width: 800)], scale: 1)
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

/// How many offscreen images `measureOffscreenMemory()` draws before it measures, and in each of its samples.
///
/// What is kept of an image is in every sample. What is not kept is the allocator's and the driver's transient
/// mappings, 0.5-1.3 MB on a worker and 5.5 MB on a GitHub runner, which come back down within a few hundred draws
/// whether 2,000 or 18,000 have been drawn before: more warmup keeps none of them out. A sample's two readings catch
/// one of them up or down, so a sample is wrong by at most that many bytes however long it is, and the error of an
/// image is that over the sample's draws: 4,000 draws make 5.5 MB 1.4 kB of an image, a third of the budget, where
/// 1,000 made it 5.5 kB, over it, as the median of five samples of 1,000 once was on CI.
enum OffscreenMemoryProbe {
  /// The draws before the first reading: the renderer's one-time 52 MB, which the first 500 draws take.
  static let warmupDraws = 1_000
  /// The draws in each sample.
  static let drawsPerSample = 4_000
  /// The samples whose median is reported: a leak is in every one, a transient mapping in some, so the median needs
  /// four of the seven caught at a high end to be wrong.
  static let sampleCount = 7
}

/// What the process keeps of each image drawn with no window: the median of `OffscreenMemoryProbe.sampleCount`
/// samples of `OffscreenMemoryProbe.drawsPerSample` draws each, after `OffscreenMemoryProbe.warmupDraws` that warmed
/// up, as `OffscreenMemoryProbe` says why. The median and not a mean: a one-time allocation of the allocator or the
/// driver lands in one sample, where a mean would spread it over all.
@MainActor
private func measureOffscreenMemory() throws {
  let renderer = try OffscreenRenderer(fonts: try FontRegistry(missingGlyphs: .refused))
  func draw(_ count: Int) throws {
    for _ in 0..<count {
      _ = try renderer.image(
        of: [.fill(Color(red: 1, green: 0, blue: 0))],
        size: PortableSwiftUI.Size(width: 80, height: 80), scale: 1)
    }
  }
  try draw(OffscreenMemoryProbe.warmupDraws)
  var kept: [Int] = []
  for _ in 0..<OffscreenMemoryProbe.sampleCount {
    let before = try residentBytes()
    try draw(OffscreenMemoryProbe.drawsPerSample)
    kept.append((try residentBytes() - before) / OffscreenMemoryProbe.drawsPerSample)
  }
  print("bytes-kept-of-an-image-samples=\(kept)")
  print("bytes-kept-of-an-image=\(kept.sorted()[kept.count / 2])")
}

// MARK: - Stage 1 End-to-End ViewGraph Probe

@MainActor
@Observable
private final class Stage1ProbeModel {
  var title: String
  var count: Int

  init(title: String, count: Int) {
    self.title = title
    self.count = count
  }
}

@MainActor
private struct Stage1ProbeView: View {
  let model: Stage1ProbeModel
  @State private var taps = 0
  @Environment(\.appearsActive) private var appearsActive

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 8) {
        Text(model.title)
          .font(.headline)
          .foregroundStyle(Color(red: 0.1, green: 0.1, blue: 0.12))
          .accessibilityLabel("Title")
        Spacer()
        Text("Count: \(model.count)")
          .font(.body)
          .foregroundStyle(Color(red: 0.25, green: 0.25, blue: 0.3))
          .accessibilityLabel("Count")
          .accessibilityValue("\(model.count)")
      }
      Text(appearsActive ? "Active" : "Inactive")
        .font(.subheadline)
        .foregroundStyle(appearsActive ? Color.blue : Color.secondary)
        .accessibilityLabel("ActiveState")
        .accessibilityValue(appearsActive ? "active" : "inactive")
      Spacer()
      HStack {
        Text("Tap (\(taps))")
          .font(.body)
          .foregroundStyle(Color.white)
          .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
          .background {
            RoundedRectangle(cornerRadius: 6).fill(Color.blue)
          }
          .onTapGesture {
            taps += 1
          }
          .accessibilityLabel("TapButton")
          .accessibilityValue("\(taps)")
        Spacer()
      }
    }
    .padding(16)
    .background(Color(red: 0.96, green: 0.96, blue: 0.97))
  }
}

private func findAccessibilityNode(label: String, in node: AccessibilityNode) -> AccessibilityNode?
{
  if node.info.label == label { return node }
  for child in node.children {
    if let match = findAccessibilityNode(label: label, in: child) {
      return match
    }
  }
  return nil
}

@MainActor
func waitForCondition(
  _ description: String,
  _ predicate: @MainActor () -> Bool
) async throws {
  for _ in 0..<250 {
    if predicate() { return }
    try await Task.sleep(for: .milliseconds(5))
  }
  throw ProbeError(description: "timed out waiting for \(description)")
}

@MainActor
private func runStage1ViewGraphProbe() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let model = Stage1ProbeModel(title: "Stage 1 ViewGraph", count: 1)
  let host = try application.makeWindow(
    title: "Stage 1 ViewGraph",
    size: PortableSwiftUI.Size(width: 420, height: 280),
    fontFamilies: families,
    rootView: Stage1ProbeView(model: model))
  let window = host.window

  try run(application) {
    print("driver=\(application.videoDriver)")
    try await waitForFirstFrame(window)
    let initialFrames = window.frameCount
    print("initial_frames=\(initialFrames)")

    guard let initialTree = host.graph.accessibilityTree(for: host.surfaceID),
      let titleNode = findAccessibilityNode(label: "Title", in: initialTree),
      titleNode.info.bounds.width > 0, titleNode.info.bounds.height > 0
    else {
      throw ProbeError(description: "missing or zero-sized Title accessibility node")
    }

    // 1. Mutate @Observable model from a detached task and wait for automatic repaint.
    let beforeObs = window.frameCount
    await Task.detached {
      await MainActor.run {
        model.count = 42
      }
    }.value
    try await waitForCondition("observable repaint with count=42") {
      guard window.frameCount > beforeObs,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "Count", in: tree)?.info.value == "42"
    }
    print("observable_updated=true")

    // 2. Resize window and verify backing swapchain size.
    let expectedResize = PortableSwiftUI.PixelSize(width: 520, height: 340)
    try window.requestSize(PortableSwiftUI.Size(width: 520, height: 340))
    try await waitForCondition("swapchain resize to 520x340") {
      window.imageSize == expectedResize
    }
    let resized = window.imageSize.map { "\($0.width)x\($0.height)" } ?? "none"
    print("resized_size=\(resized)")

    // 3. Deliver focusChanged(false) and verify @Environment(\.appearsActive) updated.
    let beforeBlur = window.frameCount
    host.handleEvent(.focusChanged(false))
    try await waitForCondition("appearsActive blur repaint") {
      guard window.frameCount > beforeBlur,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "ActiveState", in: tree)?.info.value == "inactive"
    }
    print("appears_active_after_blur=false")

    // 4. Click center of TapButton using accessibility bounds in content coordinates.
    guard let preTapTree = host.graph.accessibilityTree(for: host.surfaceID),
      let buttonNode = findAccessibilityNode(label: "TapButton", in: preTapTree)
    else {
      throw ProbeError(description: "missing TapButton accessibility node")
    }
    let center = PortableSwiftUI.Point(
      x: buttonNode.info.bounds.x + buttonNode.info.bounds.width / 2,
      y: buttonNode.info.bounds.y + buttonNode.info.bounds.height / 2)
    let beforeTap = window.frameCount
    host.handleEvent(.pointerDown(center, button: .primary, clickCount: 1))
    host.handleEvent(.pointerUp(center, button: .primary))
    try await waitForCondition("tap repaint with taps=1") {
      guard window.frameCount > beforeTap,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "TapButton", in: tree)?.info.value == "1"
    }
    print("taps_after_click=1")
  }
  print("graphics_threads_left=\(try threadNames().filter(isImpellers))")
}

// MARK: - Stage 2 End-to-End Sequoia Controls Probe

@MainActor
private struct Stage2ControlsProbeView: View {
  @State private var clicks = 0
  @State private var toggleOn = false
  @State private var sliderValue = 0.25
  @State private var segmentIndex = 0
  @State private var radioChoice = "a"

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 10) {
        Button("Increment") {
          clicks += 1
        }
        .buttonStyle(.borderedProminent)
        Text("Clicks: \(clicks)")
          .font(.body)
          .accessibilityLabel("ClicksValue")
          .accessibilityValue("\(clicks)")
        Spacer()
        Toggle("Sync", isOn: $toggleOn)
          .toggleStyle(.switch)
      }
      Slider(value: $sliderValue, in: 0...1) {
        Text("Level")
      }
      .frame(width: 240)
      HStack(alignment: .center, spacing: 12) {
        SegmentedControl(label: "Mode", segments: ["One", "Two"], selectedIndex: $segmentIndex)
        RadioGroup(
          label: "Choice",
          options: [
            SequoiaRadioOption(id: "a", label: "Alpha"),
            SequoiaRadioOption(id: "b", label: "Beta"),
          ],
          selection: $radioChoice,
          axis: .horizontal)
      }
      VirtualizedList(0..<1_000_000, rowHeight: 24, overscanRows: 2) { row in
        Text("Row \(row)").font(.caption)
      }
      .frame(width: 440, height: 96)
      .accessibilityLabel("MillionList")
    }
    .padding(16)
    .background(Color(red: 0.94, green: 0.94, blue: 0.95))
  }
}

@MainActor
private func runStage2ControlsProbe() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let host = try application.makeWindow(
    title: "Stage 2 Controls",
    size: PortableSwiftUI.Size(width: 520, height: 420),
    fontFamilies: families,
    rootView: Stage2ControlsProbeView())
  let window = host.window

  try run(application) {
    print("driver=\(application.videoDriver)")
    try await waitForFirstFrame(window)

    // 1. Click Increment button via accessibility bounds.
    guard let tree1 = host.graph.accessibilityTree(for: host.surfaceID),
      let button = findAccessibilityNode(label: "Increment", in: tree1)
    else {
      throw ProbeError(description: "missing Increment button node")
    }
    let buttonCenter = PortableSwiftUI.Point(
      x: button.info.bounds.x + button.info.bounds.width / 2,
      y: button.info.bounds.y + button.info.bounds.height / 2)
    let beforeClick = window.frameCount
    host.handleEvent(.pointerDown(buttonCenter, button: .primary, clickCount: 1))
    host.handleEvent(.pointerUp(buttonCenter, button: .primary))
    try await waitForCondition("Increment click repaint") {
      guard window.frameCount > beforeClick,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "ClicksValue", in: tree)?.info.value == "1"
    }
    print("clicks=1")

    // 2. Click Sync toggle switch.
    guard let tree2 = host.graph.accessibilityTree(for: host.surfaceID),
      let toggle = findAccessibilityNode(label: "Sync", in: tree2)
    else {
      throw ProbeError(description: "missing Sync toggle node")
    }
    let toggleCenter = PortableSwiftUI.Point(
      x: toggle.info.bounds.x + toggle.info.bounds.width / 2,
      y: toggle.info.bounds.y + toggle.info.bounds.height / 2)
    let beforeToggle = window.frameCount
    host.handleEvent(.pointerDown(toggleCenter, button: .primary, clickCount: 1))
    host.handleEvent(.pointerUp(toggleCenter, button: .primary))
    try await waitForCondition("Sync toggle repaint") {
      guard window.frameCount > beforeToggle,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "Sync", in: tree)?.info.value == "on"
    }
    print("toggle_state=on")

    // 3. Press Slider, drag past right edge, and release to verify capture clamping.
    guard let tree3 = host.graph.accessibilityTree(for: host.surfaceID),
      let slider = findAccessibilityNode(label: "Level", in: tree3)
    else {
      throw ProbeError(description: "missing Level slider node")
    }
    let sliderCenter = PortableSwiftUI.Point(
      x: slider.info.bounds.x + slider.info.bounds.width / 2,
      y: slider.info.bounds.y + slider.info.bounds.height / 2)
    let pastRight = PortableSwiftUI.Point(x: slider.info.bounds.maxX + 40, y: sliderCenter.y)
    let beforeSlider = window.frameCount
    host.handleEvent(.pointerDown(sliderCenter, button: .primary, clickCount: 1))
    host.handleEvent(.pointerDragged(pastRight))
    host.handleEvent(.pointerUp(pastRight, button: .primary))
    try await waitForCondition("Slider drag clamp repaint") {
      guard window.frameCount > beforeSlider,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "Level", in: tree)?.info.value == "1"
    }
    print("slider_value=1")

    // 4. Press Tab and verify focus manager assigns a focused control.
    host.handleEvent(.keyDown(.tab, []))
    print("tab_focused=\(host.graph.focusedID(for: host.surfaceID) != nil)")

    // 5. Scroll 1,000,000-row List deep and verify mounted node count stays O(visible).
    guard let tree5 = host.graph.accessibilityTree(for: host.surfaceID),
      let listNode = findAccessibilityNode(label: "MillionList", in: tree5)
    else {
      throw ProbeError(description: "missing MillionList accessibility node")
    }
    let listCenter = PortableSwiftUI.Point(
      x: listNode.info.bounds.x + listNode.info.bounds.width / 2,
      y: listNode.info.bounds.y + listNode.info.bounds.height / 2)
    let beforeScroll = window.frameCount
    host.handleEvent(.scroll(deltaX: 0, deltaY: 120_000, at: listCenter))
    try await waitForCondition("List scroll repaint") {
      window.frameCount > beforeScroll
    }
    print("mounted_nodes_after_scroll=\(host.graph.mountedNodeCount(for: host.surfaceID))")
  }
  print("graphics_threads_left=\(try threadNames().filter(isImpellers))")
}

// MARK: - Stage 3 End-to-End Text Fields, IME & Clipboard Probe

@MainActor
private struct Stage3FieldsProbeView: View {
  @State private var note = ""
  @State private var secret = ""
  @State private var query = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("Note", text: $note)
        .frame(width: 320)
      Text(note)
        .font(.caption)
        .accessibilityLabel("NoteValue")
        .accessibilityValue(note)
      SecureField("Passcode", text: $secret)
        .frame(width: 320)
      Text("\(secret.count)")
        .font(.caption)
        .accessibilityLabel("SecretCount")
        .accessibilityValue("\(secret.count)")
      SearchField("Find", text: $query)
        .frame(width: 320)
      Text(query)
        .font(.caption)
        .accessibilityLabel("QueryValue")
        .accessibilityValue(query)
    }
    .padding(24)
    .background(Color(red: 0.95, green: 0.95, blue: 0.96))
  }
}

@MainActor
private func runStage3FieldsProbe() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let host = try application.makeWindow(
    title: "Stage 3 Fields",
    size: PortableSwiftUI.Size(width: 520, height: 360),
    fontFamilies: families,
    rootView: Stage3FieldsProbeView())
  let window = host.window

  func center(of label: String) throws -> PortableSwiftUI.Point {
    guard let tree = host.graph.accessibilityTree(for: host.surfaceID),
      let node = findAccessibilityNode(label: label, in: tree)
    else {
      throw ProbeError(description: "missing accessibility node '\(label)'")
    }
    return PortableSwiftUI.Point(
      x: node.info.bounds.x + node.info.bounds.width / 2,
      y: node.info.bounds.y + node.info.bounds.height / 2)
  }

  func click(_ point: PortableSwiftUI.Point) {
    host.handleEvent(.pointerDown(point, button: .primary, clickCount: 1))
    host.handleEvent(.pointerUp(point, button: .primary))
  }

  try run(application) {
    print("driver=\(application.videoDriver)")
    try await waitForFirstFrame(window)

    // 1. Focus Note TextField and verify IME caret activation.
    click(try center(of: "Note"))
    guard host.graph.activeTextInputCaretRect(for: host.surfaceID) != nil else {
      throw ProbeError(description: "expected active IME caret after focusing Note")
    }

    // 2. Commit ASCII + IME preedit + commit CJK.
    let beforeText = window.frameCount
    host.handleEvent(.textCommitted("Swift"))
    host.handleEvent(.textComposing("ㄋㄧˇ", selection: nil))
    host.handleEvent(.textCommitted("你好"))
    try await waitForCondition("Note IME commit") {
      guard window.frameCount > beforeText,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "NoteValue", in: tree)?.info.value == "Swift你好"
    }
    print("note_after_ime=Swift你好")

    // 3. Select all, copy, delete, paste back via application.clipboard.
    host.handleEvent(.keyDown(.a, [.command]))
    host.handleEvent(.keyDown(.c, [.command]))
    let copied = application.clipboard
    let beforePasteCheck = window.frameCount
    host.handleEvent(.keyDown(.delete, []))
    host.handleEvent(.keyDown(.v, [.command]))
    try await waitForCondition("Note clipboard roundtrip") {
      guard window.frameCount > beforePasteCheck,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "NoteValue", in: tree)?.info.value == "Swift你好"
    }
    print("clipboard_roundtrip=\(copied == "Swift你好")")

    // 4. Undo reverts paste back to empty text.
    let beforeUndo = window.frameCount
    host.handleEvent(.keyDown(.z, [.command]))
    try await waitForCondition("Note undo") {
      guard window.frameCount > beforeUndo,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "NoteValue", in: tree)?.info.value == ""
    }
    print("undo_worked=true")

    // 5. Focus SecureField, type secret, verify accessibility redaction and copy refusal.
    click(try center(of: "Passcode"))
    let beforeSecret = window.frameCount
    host.handleEvent(.textCommitted("topsecret"))
    host.handleEvent(.keyDown(.a, [.command]))
    host.handleEvent(.keyDown(.c, [.command]))
    try await waitForCondition("Secret count update") {
      guard window.frameCount > beforeSecret,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "SecretCount", in: tree)?.info.value == "9"
    }
    let passcodeNode = host.graph.accessibilityTree(for: host.surfaceID)
      .flatMap { findAccessibilityNode(label: "Passcode", in: $0) }
    print("secure_redacted=\(passcodeNode?.info.value == nil)")
    print("secure_copy_refused=\(application.clipboard == "Swift你好")")

    // 6. Focus SearchField, enter text, clear with Escape.
    click(try center(of: "Find"))
    let beforeSearch = window.frameCount
    host.handleEvent(.textCommitted("filter"))
    try await waitForCondition("Search query update") {
      guard window.frameCount > beforeSearch,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "QueryValue", in: tree)?.info.value == "filter"
    }
    let beforeEscape = window.frameCount
    host.handleEvent(.keyDown(.escape, []))
    try await waitForCondition("Search clear on Escape") {
      guard window.frameCount > beforeEscape,
        let tree = host.graph.accessibilityTree(for: host.surfaceID)
      else { return false }
      return findAccessibilityNode(label: "QueryValue", in: tree)?.info.value == ""
    }
    print("search_cleared=true")

    // 7. Click empty background to blur and stop IME session.
    click(PortableSwiftUI.Point(x: 4, y: 4))
    print("ime_stopped_on_blur=\(host.graph.activeTextInputCaretRect(for: host.surfaceID) == nil)")
  }
  print("graphics_threads_left=\(try threadNames().filter(isImpellers))")
}

// MARK: - M1B Wire-level IME Probe over labwc

/// The `zwp_text_input_v3` content type of a password field, as `text-input-unstable-v3.xml` numbers it: purpose
/// `password` is 8, and the hints `hidden_text` (0x40) and `sensitive_data` (0x80) are both set.
private let passwordPurpose: UInt32 = 8
private let passwordHints: UInt32 = 0x40 | 0x80

@MainActor
@Observable
private final class WireImeModel {
  var note = ""
  var secret = ""
}

/// Two fields over a background: the background takes the click that blurs.
@MainActor
private struct WireImeProbeView: View {
  let model: WireImeModel

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("Note", text: Binding(get: { model.note }, set: { model.note = $0 }))
        .frame(width: 320)
      SecureField("Password", text: Binding(get: { model.secret }, set: { model.secret = $0 }))
        .frame(width: 320)
    }
    .padding(24)
    .background(Color(red: 0.95, green: 0.95, blue: 0.96))
  }
}

/// Drives a `TextField` and a `SecureField` of a real window through an input method of this probe's own on a second
/// Wayland connection: the compositor relays between its `zwp_input_method_v2` and the window's `zwp_text_input_v3`,
/// so every character crosses the socket and nothing is simulated. Prints what the input method was told and what
/// the fields hold.
@MainActor
private func driveInputMethodOverTheWire() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let model = WireImeModel()
  let host = try application.makeWindow(
    title: "Wire IME",
    size: PortableSwiftUI.Size(width: 520, height: 240),
    fontFamilies: families,
    rootView: WireImeProbeView(model: model))
  let window = host.window
  let inputMethod = WaylandInputMethodV2Driver()
  var socket: Int32 = -1

  func field(_ label: String) -> AccessibilityInfo? {
    guard let tree = host.graph.accessibilityTree(for: host.surfaceID) else { return nil }
    return findAccessibilityNode(label: label, in: tree)?.info
  }

  func click(_ point: PortableSwiftUI.Point) {
    host.handleEvent(.pointerDown(point, button: .primary, clickCount: 1))
    host.handleEvent(.pointerUp(point, button: .primary))
  }

  func click(_ label: String) throws {
    guard let info = field(label) else {
      throw ProbeError(description: "missing accessibility node '\(label)'")
    }
    click(
      PortableSwiftUI.Point(
        x: info.bounds.x + info.bounds.width / 2, y: info.bounds.y + info.bounds.height / 2))
  }

  /// Reads the input method's connection until the compositor has told it `what`: `predicate` of what it applied.
  func waitUntil(
    _ what: String, _ predicate: (InputMethodV2Snapshot) -> Bool
  ) async throws {
    for _ in 0..<500 {
      try inputMethod.pump()
      if predicate(inputMethod.snapshot()) { return }
      try await Task.sleep(for: .milliseconds(5))
    }
    throw ProbeError(
      description:
        "the compositor did not tell the input method \(what) within 2.5 seconds; it holds: \(inputMethod.snapshot())"
    )
  }

  try run(application) {
    print("driver=\(application.videoDriver)")
    try await waitForFirstFrame(window)
    try inputMethod.start()
    socket = inputMethod.socketDescriptor

    // 1. Focus the Note field: the compositor activates the input method and tells it where the caret is.
    try click("Note")
    try await waitUntil("activate and the caret rectangle") {
      $0.isActive && $0.textInputRectangle != nil
    }
    let activated = inputMethod.snapshot()
    let area = window.textInputArea()
    let rectangle =
      activated.textInputRectangle ?? InputMethodV2Rectangle(x: 0, y: 0, width: 0, height: 0)
    // The caret in content coordinates, the titlebar above it, and what was sent for both: surface coordinates.
    let caretY = host.graph.activeTextInputCaretRect(for: host.surfaceID)?.y ?? -1
    let titlebar = window.chromeLayout.contentRect.y
    print("activated=\(activated.activateCount == 1 && activated.isActive)")
    print("caret_y=\(caretY)")
    print("titlebar_height=\(titlebar)")
    print("cursor_rect=\(Int(area.x)),\(Int(area.y)),\(Int(area.width)),\(Int(area.height))")
    print("cursor_rect_y=\(Int(area.y))")
    print("ime_rect=\(rectangle.x),\(rectangle.y),\(rectangle.width),\(rectangle.height)")

    // 2. A Bopomofo preedit, 8 UTF-8 bytes long, with the cursor at its end.
    var done = inputMethod.snapshot().doneSerial
    inputMethod.sendPreedit("ㄋㄧˇ", cursorBegin: 8, cursorEnd: 8)
    try await waitUntil("done of the Bopomofo preedit") { $0.doneSerial > done }
    try await waitForCondition("Note shows ㄋㄧˇ") { field("Note")?.value == "ㄋㄧˇ" }
    print("preedit_bopomofo=\(field("Note")?.value ?? "")")

    // 3. A preedit whose first character takes 4 UTF-8 bytes, with the cursor over that character alone.
    done = inputMethod.snapshot().doneSerial
    inputMethod.sendPreedit("𠮷好", cursorBegin: 0, cursorEnd: 4)
    try await waitUntil("done of the 4-byte preedit") { $0.doneSerial > done }
    try await waitForCondition("Note shows 𠮷好") { field("Note")?.value == "𠮷好" }
    print("preedit_4byte=\(field("Note")?.value ?? "")")

    // 4. Commit: the preedit gives way to the committed text, which the window sends back as the surrounding text.
    done = inputMethod.snapshot().doneSerial
    inputMethod.sendCommit("你好")
    try await waitUntil("the surrounding text 你好") {
      $0.doneSerial > done && $0.surroundingText == "你好"
    }
    try await waitForCondition("Note holds 你好") { model.note == "你好" }
    let committed = inputMethod.snapshot()
    print("committed=\(model.note)")
    print(
      "surrounding_synced=\(committed.surroundingText ?? ""):\(committed.surroundingCursor):\(committed.surroundingAnchor)"
    )

    // 5. Delete the 3 bytes of 好 before the caret and commit 世界 in their place.
    done = inputMethod.snapshot().doneSerial
    inputMethod.sendDeleteSurroundingAndCommit(before: 3, after: 0, commit: "世界")
    try await waitUntil("done of the deletion") { $0.doneSerial > done }
    try await waitForCondition("Note holds 你世界") { model.note == "你世界" }
    print("after_delete_surrounding=\(model.note)")

    // 6. The password field: its content type goes to the input method, and the secret typed into it does not.
    try click("Password")
    try await waitUntil("the password content type") {
      $0.isActive && $0.contentPurpose == passwordPurpose && $0.contentHint == passwordHints
    }
    done = inputMethod.snapshot().doneSerial
    inputMethod.sendCommit("s3cr3t")
    try await waitUntil("done of the secret") { $0.doneSerial > done }
    try await waitForCondition("Password holds s3cr3t") { model.secret == "s3cr3t" }
    let secure = inputMethod.snapshot()
    print(
      "secure_purpose=\(secure.contentPurpose == passwordPurpose ? "password" : "\(secure.contentPurpose)")"
    )
    print("secure_hint_ok=\(secure.contentHint == passwordHints)")
    print("secure_surrounding_leaked=\(secure.surroundingText?.contains("s3cr3t") ?? false)")

    // 7. A click on the background blurs the field: the input method is deactivated.
    click(PortableSwiftUI.Point(x: 4, y: 4))
    try await waitUntil("deactivate") { !$0.isActive && $0.deactivateCount > 0 }
    print("deactivated_on_blur=\(!inputMethod.snapshot().isActive)")
    inputMethod.shutdown()
  }
  print("ime_socket_closed=\(!WaylandInputMethodV2Driver.isOpen(socket))")
  print("graphics_threads_left=\(try threadNames().filter(isImpellers))")
}

// MARK: - Win32 IMM32 Integration Probe

/// The IMM32 session of a real window on Windows, read back through `Win32ImmProbe` as `Win32ImeIntegrationTests`
/// asserts it. The window is made and driven here, with no message loop running, as `Application` takes the main
/// thread's dispatch handle, which the test runner's process does not give. The IME messages are sent through
/// `SendMessageW`, which runs the window's procedure as the loop would. The window's pixels per point are printed
/// with the driver, as the composition and candidate windows stand in client pixels at that scale, and so is whether
/// IMM32 is enabled in this Windows session, as a session without it gives the window no input context.
@MainActor
private func runWin32ImeProbe() throws {
  let (fonts, families) = try systemFonts()
  let application = try Application(fonts: fonts)
  let window = try application.makeWindow(
    title: "IME Probe", size: PortableSwiftUI.Size(width: 400, height: 300))
  window.titleFontFamilies = families
  defer { application.close(window) }
  let scale = Win32ImmProbe.pixelsPerPoint(window)
  let focusID = InteractionID("f1")

  /// Prints what IMM32 `held` for the window at `step`, against the caret's rectangle in client pixels, which
  /// `Win32ImeMapping.candidateExcludeRect` makes of the caret's last place in the surface at the window's scale.
  func report(_ step: String, held: Win32ImmInspection) {
    let area = window.textInputArea()
    let caretBox = Win32ImeMapping.candidateExcludeRect(caretInSurface: area, scale: scale)
    print("\(step)_area=\(area.x),\(area.y),\(area.width),\(area.height)")
    print("\(step)_has_context=\(held.hasContext)")
    print("\(step)_comp_style=\(held.compositionStyle)")
    print("\(step)_cand_style=\(held.candidateStyle)")
    print(
      "\(step)_exclude=\(held.excludeLeft),\(held.excludeTop),\(held.excludeRight),\(held.excludeBottom)"
    )
    print(
      "\(step)_exclude_matches_mapping=\(held.excludeLeft == caretBox.left && held.excludeTop == caretBox.top && held.excludeRight == caretBox.right && held.excludeBottom == caretBox.bottom)"
    )
    print("\(step)_comp=\(held.compositionX),\(held.compositionY)")
    print("\(step)_cand=\(held.candidateX),\(held.candidateY)")
    print(
      "\(step)_comp_at_left_top=\(held.compositionX == caretBox.left && held.compositionY == caretBox.top)"
    )
    print(
      "\(step)_cand_at_left_bottom=\(held.candidateX == caretBox.left && held.candidateY == caretBox.bottom)"
    )
  }

  print("driver=\(application.videoDriver)")
  print("scale=\(scale)")
  print("imm_enabled=\(Win32ImmProbe.isImmEnabled)")

  // A text input of normal purpose is focused: the window has the default input context, its composition window
  // stands at the caret's top-left corner (CFS_POINT) and its candidate window below the caret, kept out of the
  // caret's rectangle in client pixels (CFS_EXCLUDE). The caret is held in the surface, under the 28 pt titlebar.
  try window.startTextInput(
    session: TextInputSession(
      focusID: focusID, caretRect: Rect(x: 40, y: 50, width: 2, height: 18), purpose: .normal))
  let started = Win32ImmProbe.inspect(window)
  report("start", held: started)

  // The window is activated with every part of the context's UI asked for: the composition window, which the field
  // draws itself, is left out and the rest goes to the default procedure, which answers and keeps the context.
  _ = Win32ImmProbe.sendImeSetContext(window, lParam: 0xC000_000F)
  print("set_context_keeps_context=\(Win32ImmProbe.inspect(window).hasContext)")

  var events: [WindowEvent] = []
  window.onEvent = { events.append($0) }

  // WM_IME_CHAR for a composed character commits nothing: the result string was read from WM_IME_COMPOSITION,
  // and a WM_CHAR for it would commit it a second time.
  _ = Win32ImmProbe.sendImeChar(window, codeUnit: 0x4E2D)
  print("ime_char_commits_nothing=\(events.isEmpty)")

  // WM_IME_COMPOSITION with no GCS_* flag is the input method ending its composition without committing, as
  // Escape does: the preedit ends.
  _ = Win32ImmProbe.sendImeCompositionCancel(window)
  print("cancel_emits_empty_preedit=\(events == [.textComposing("", selection: nil)])")

  // WM_IME_ENDCOMPOSITION ends the preedit the same way, with nothing committed.
  events.removeAll()
  _ = Win32ImmProbe.sendImeEndComposition(window)
  print("end_emits_empty_preedit=\(events == [.textComposing("", selection: nil)])")

  // A password field: the input method is off for the window, which has no input context.
  try window.resetTextInput(
    session: TextInputSession(
      focusID: focusID, caretRect: Rect(x: 40, y: 50, width: 2, height: 18), purpose: .password))
  print("password_has_context=\(Win32ImmProbe.inspect(window).hasContext)")

  // A text input of normal purpose at another caret: the context is back and the windows moved with it, to the
  // right and down.
  try window.resetTextInput(
    session: TextInputSession(
      focusID: focusID, caretRect: Rect(x: 100, y: 80, width: 3, height: 20), purpose: .normal))
  let moved = Win32ImmProbe.inspect(window)
  report("moved", held: moved)
  print(
    "moved_right_and_down=\(moved.excludeLeft > started.excludeLeft && moved.excludeTop > started.excludeTop)"
  )

  // No text input is focused: the window has no input context.
  try window.stopTextInput()
  print("stop_has_context=\(Win32ImmProbe.inspect(window).hasContext)")
}
