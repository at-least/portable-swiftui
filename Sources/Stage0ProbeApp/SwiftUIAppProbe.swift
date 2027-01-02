import PortableSwiftUI
import SwiftUI

/// What the second window has shown of the app's `@State`.
@MainActor private var shownCounts: [Int] = []

/// Two windows that share the app's `@State`: the first changes it, the second shows it.
private struct ProbeApp: App {
  @State private var count = 0

  var body: some Scene {
    WindowGroup("First") {
      Text("First").task { count = 42 }
    }
    .defaultSize(width: 300, height: 200)
    WindowGroup("Second") {
      Text("Count \(count)").onChange(of: count, initial: true) { _, new in
        shownCounts.append(new)
      }
    }
  }
}

private struct ClosedEarlyApp: App {
  var body: some Scene {
    WindowGroup("Closed early") { Text("Closed early") }
  }
}

/// An `App` launched as its `main()` does, each window closed in turn: the loop ends with the last one alone.
@MainActor
func runSwiftUIAppProbe() throws {
  let launcher = try AppLauncher(environment: environmentOfProgram())
  // A window closed while the next ones are still to open is the last one open, and ends nothing.
  try launcher.openWindows(of: ClosedEarlyApp())
  launcher.closeWindow(at: 0)
  try launcher.openWindows(of: ProbeApp())
  var failure: (any Error)?
  Task { @MainActor in
    do {
      try await waitForCondition("a frame of both windows and the app's state in the second") {
        launcher.frameCounts.dropFirst().allSatisfy { $0 > 0 } && shownCounts.last == 42
      }
      print("windows=\(launcher.frameCounts.dropFirst().count)")
      print("shared_state=\(shownCounts)")
      launcher.closeWindow(at: 1)
      // The loop would end before this sleep does, had the first close stopped it.
      try await Task.sleep(for: .milliseconds(100))
      print("running_after_first_close=true")
    } catch {
      failure = error
    }
    launcher.closeWindow(at: 2)
  }
  try launcher.run()
  if let failure { throw failure }
  print("ended_after_last_close=true")
  print("graphics_threads_left=\(try threadNames().filter(isImpellers))")
}
