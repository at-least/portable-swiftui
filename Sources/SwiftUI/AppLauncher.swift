internal import Foundation
public import PortableSwiftUI
internal import PortableSwiftUIImpeller
internal import PortableSwiftUIPlatform

extension App {
  /// Opens the app's windows and runs until the last of them is closed. `@main` on the app calls it. Where the app
  /// cannot start or its loop fails, it prints why on standard error and ends the program with status 1.
  public static func main() {
    do {
      // Before the display is asked for: an `init` that ends the program itself needs none.
      let app = Self()
      let launcher = try AppLauncher()
      try launcher.openWindows(of: app)
      try launcher.run()
    } catch {
      FileHandle.standardError.write(Data("\(AppLauncher.programName): \(error)\n".utf8))
      exit(1)
    }
  }
}

package enum AppLaunchError: Error, Equatable, CustomStringConvertible {
  case noWindow(app: String)

  package var description: String {
    switch self {
    case .noWindow(let app):
      "the body of \(app) opens no window, so the program would run with nothing to close; name a WindowGroup in it, "
        + "outside any condition that is false at the launch"
    }
  }
}

/// Opens the windows of an `App` on the system's display.
@MainActor
package final class AppLauncher {
  package static var programName: String { ProcessInfo.processInfo.processName }

  private let application: Application
  private let fontFamilies: [String]
  private var hosts: [ViewWindowHost] = []

  package init() throws {
    let (fonts, families) = try FontRegistry.withSystemFallbacks()
    application = try Application(fonts: fonts)
    application.stopsAfterLastWindowCloses = true
    fontFamilies = families
  }

  package func openWindows<A: App>(of app: A) throws {
    try Self.openWindows(of: app) { window in
      // `stopOnClose` would end the app with the first window closed, and the others with it.
      hosts.append(
        try application.makeWindow(
          title: window.title, size: window.defaultSize, fontFamilies: fontFamilies,
          stopOnClose: false, rootView: window.makeView()))
    }
  }

  /// Gives `open` each window of `app` in the order its `body` names them, one without a title titled by the program's
  /// name. An app of no window is refused.
  package static func openWindows<A: App>(
    of app: A, open: (WindowSceneDescriptor) throws -> Void
  ) throws {
    let windows = resolveWindowScenes(from: app)
    guard !windows.isEmpty else { throw AppLaunchError.noWindow(app: "\(A.self)") }
    for var window in windows {
      if window.title.isEmpty { window.title = programName }
      try open(window)
    }
  }

  package func run() throws {
    try application.run()
  }

  /// Closes the window opened as the `index`th, as its red button does: for a probe, which has no pointer.
  package func closeWindow(at index: Int) {
    hosts[index].handleEvent(.closeRequested)
  }

  /// The frames each window has shown, in the order they were opened.
  package var frameCounts: [Int] { hosts.map(\.window.frameCount) }
}
