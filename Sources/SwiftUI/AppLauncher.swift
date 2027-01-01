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
  /// Where `@AppStorage` keeps the app's values: the app's file under the user's configuration, read at the launch.
  private let appStorageStore: AppStorageStore
  private var hosts: [ViewWindowHost] = []

  package init() throws {
    let (fonts, families) = try FontRegistry.withSystemFallbacks()
    application = try Application(fonts: fonts)
    application.stopsAfterLastWindowCloses = true
    fontFamilies = families
    appStorageStore = try AppStorageStore(
      fileURL: AppStorageStore.defaultConfigURL(appName: Self.programName))
  }

  package func openWindows<A: App>(of app: A) throws {
    try Self.openWindows(of: app) { window in
      // `stopOnClose` would end the app with the first window closed, and the others with it.
      hosts.append(
        try application.makeWindow(
          title: window.title, size: window.defaultSize, fontFamilies: fontFamilies,
          stopOnClose: false,
          rootView: appRootView(window.makeView())))
    }
  }

  /// The root view of a window of the app: the window's view with the app's `@AppStorage` store and the platform's
  /// file dialogs in its environment.
  private func appRootView<Content: View>(_ content: Content) -> some View {
    content
      .environment(\.appStorageStore, appStorageStore)
      .environment(\.fileDialogHandler, Self.platformFileDialogHandler)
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

  /// The platform's file dialogs for `.fileImporter` and `.fileExporter`: the xdg-desktop-portal's on Linux and
  /// `IFileOpenDialog`/`IFileSaveDialog` on Windows, with a filter for each type that has a filename extension.
  package nonisolated static var platformFileDialogHandler: FileDialogHandler {
    FileDialogHandler(
      open: { request in
        do {
          let options = OpenPanelOptions(
            allowsMultipleSelection: request.allowsMultipleSelection,
            canChooseDirectories: request.allowedContentTypes.contains(.folder),
            filters: filters(for: request.allowedContentTypes))
          let result = try await FileDialog.open(options)
          return switch result {
          case .selected(let paths): .success(paths.map { URL(filePath: $0) })
          case .cancelled: .failure(CancellationError())
          }
        } catch {
          return .failure(error)
        }
      },
      save: { request in
        do {
          let options = SavePanelOptions(
            suggestedFileName: request.defaultFilename, filters: filters(for: [request.contentType])
          )
          let result = try await FileDialog.save(options)
          return switch result {
          case .selected(let paths):
            if let path = paths.first {
              .success(URL(filePath: path))
            } else {
              .failure(FileDialogError.invalidResponse("The save dialog chose no file."))
            }
          case .cancelled: .failure(CancellationError())
          }
        } catch {
          return .failure(error)
        }
      })
  }

  /// A filter per type that has a filename extension, labelled by the last part of its identifier.
  private nonisolated static func filters(for types: [UTType]) -> [FileTypeFilter] {
    types.compactMap { type in
      guard let fileExtension = type.preferredFilenameExtension else { return nil }
      let label = type.identifier.split(separator: ".").last.map(String.init) ?? type.identifier
      return FileTypeFilter(label: label, extensions: [fileExtension])
    }
  }
}
