package import Foundation
public import PortableSwiftUI
package import PortableSwiftUIComponents
internal import PortableSwiftUIImpeller
package import PortableSwiftUIPlatform

extension App {
  /// Opens the app's windows and runs until the last of them is closed. `@main` on the app calls it. Where the app
  /// cannot start or its loop fails, it prints why on standard error and ends the program with status 1.
  public static func main() {
    do {
      // Before the display is asked for: an `init` that ends the program itself needs none.
      let app = Self()
      // The environment variables as they are at the launch.
      let launcher = try AppLauncher(environment: environmentOfProgram())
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
      "the body of \(app) opens no window, so the program would run with nothing to close; name a WindowGroup or Window "
        + "in it, outside any condition that is false at the launch"
    }
  }
}

/// An `openWindow` that names no scene of the app.
package enum OpenWindowError: Error, Equatable, CustomStringConvertible {
  case noScene(app: String, id: String?, valueType: String?)

  package var description: String {
    switch self {
    case .noScene(let app, let id, let valueType):
      let named = id.map { "id: \"\($0)\"" }
      let found = [named, valueType.map { "value: \($0)" }].compactMap(\.self).joined(
        separator: ", ")
      let group = [named, valueType.map { "for: \($0).self" }].compactMap(\.self).joined(
        separator: ", ")
      // `Settings` takes no `id`: its scene is "settings" always.
      let wanted =
        if valueType != nil {
          "a WindowGroup(\(group))"
        } else if id == "settings" {
          "a Settings scene"
        } else {
          "a Window or a WindowGroup of that id"
        }
      return "openWindow(\(found)) names no scene of \(app); declare in its body \(wanted)"
    }
  }
}

/// Runs the work of each `openWindow` in a task of its own, until the app is ending: at the first work that fails, or
/// when `end()` is called. Work that has not run by then does not run.
@MainActor
package final class OpenWindowSchedule {
  /// What the first `openWindow` to fail failed by.
  package private(set) var failure: (any Error)?
  private var hasEnded = false
  private let stop: @MainActor () -> Void

  /// `stop` is called once, by the first `fail(_:)` before the end.
  package init(stop: @escaping @MainActor () -> Void) {
    self.stop = stop
  }

  /// Runs `work` later, as a view calls `openWindow` while an event is dispatched to it, where no window is to be made.
  @discardableResult
  package func schedule(_ work: @escaping @MainActor () -> Void) -> Task<Void, Never> {
    Task { @MainActor in
      if !self.hasEnded { work() }
    }
  }

  package func fail(_ error: any Error) {
    guard !hasEnded else { return }
    failure = error
    end()
    stop()
  }

  package func end() {
    hasEnded = true
  }
}

/// The scenes of one app and the windows of them that are open: which scene an `openWindow` opens, and whether it
/// opens a window at all. `Handle` is what stands for one open window.
@MainActor
package final class SceneWindows<Handle: AnyObject> {
  private struct OpenedWindow {
    let scene: Int
    let presented: PresentedWindowValue
    let handle: Handle
  }

  private let app: String
  private let untitled: String
  private let scenes: [WindowSceneDescriptor]
  private let schedule: @MainActor (@escaping @MainActor () -> Void) -> Void
  private let fail: @MainActor (any Error) -> Void
  private let make:
    @MainActor (WindowSceneDescriptor, PresentedWindowValue, OpenWindowAction) throws -> Handle
  private var opened: [OpenedWindow] = []

  /// `make` opens a window: of the descriptor given, titled `untitled` where its scene names none, showing the value
  /// given and with the action given in its environment. `schedule` runs the work of an `openWindow`, and `fail` takes
  /// what it threw.
  package init(
    app: String,
    untitled: String,
    scenes: [WindowSceneDescriptor],
    schedule: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void,
    fail: @escaping @MainActor (any Error) -> Void,
    make:
      @escaping @MainActor (WindowSceneDescriptor, PresentedWindowValue, OpenWindowAction) throws ->
      Handle
  ) {
    self.app = app
    self.untitled = untitled
    self.scenes = scenes
    self.schedule = schedule
    self.fail = fail
    self.make = make
  }

  /// The windows open now, in the order they were opened.
  package var handles: [Handle] { opened.map(\.handle) }

  /// The action that the views of this app's windows call. It holds the scenes weakly, as their windows hold it.
  package var action: OpenWindowAction {
    OpenWindowAction { [weak self] request in
      self?.schedule { [weak self] in
        guard let self else { return }
        do {
          try self.open(request)
        } catch {
          self.fail(error)
        }
      }
    }
  }

  package func openAtLaunch() throws {
    for index in scenes.indices where scenes[index].opensAtLaunch {
      try open(scene: index, value: nil)
    }
  }

  /// A `Window` or `Settings` that is open is left as it is, and so is the window of a value that one shows already;
  /// no window is brought to the front, which the platform has no call for. Any other request opens a window.
  package func open(_ request: OpenWindowRequest) throws {
    let found = scenes.indices.first { index in
      let scene = scenes[index]
      if let id = request.id, scene.id != id { return false }
      return request.valueType == nil || scene.valueType == request.valueType
    }
    guard let index = found else {
      throw OpenWindowError.noScene(app: app, id: request.id, valueType: request.valueTypeName)
    }
    let value = request.value.map { AnyHashable($0) }
    let isThere = opened.contains { window in
      guard window.scene == index else { return false }
      if scenes[index].kind != .group { return true }
      return value != nil && window.presented.value == value
    }
    if !isThere {
      try open(scene: index, value: value)
    }
  }

  /// Forgets the window of `handle`, which has closed.
  package func closed(_ handle: Handle) {
    opened.removeAll { $0.handle === handle }
  }

  private func open(scene index: Int, value: AnyHashable?) throws {
    var descriptor = scenes[index]
    if descriptor.title.isEmpty { descriptor.title = untitled }
    let presented = PresentedWindowValue(value)
    let handle = try make(descriptor, presented, action)
    opened.append(OpenedWindow(scene: index, presented: presented, handle: handle))
  }
}

/// What `AppLauncher` puts in the environment of every window of an app.
@MainActor
package struct AppServices {
  /// Where `@AppStorage` keeps the app's values.
  package var appStorageStore: AppStorageStore
  /// Where `@SceneStorage` keeps the values of each scene.
  package var sceneStorageStore: SceneStorageStore
  /// What shows and withdraws desktop notifications.
  package var desktopNotificationHandler: DesktopNotificationHandler
  /// The platform's file dialogs for `.fileImporter` and `.fileExporter`.
  package var fileDialogHandler: FileDialogHandler
  /// The system's clipboard.
  package var clipboard: Clipboard
  /// The program's environment variables, for `openURL`.
  package var systemEnvironment: [String: String]

  package init(
    appStorageStore: AppStorageStore,
    sceneStorageStore: SceneStorageStore,
    desktopNotificationHandler: DesktopNotificationHandler,
    fileDialogHandler: FileDialogHandler,
    clipboard: Clipboard,
    systemEnvironment: [String: String]
  ) {
    self.appStorageStore = appStorageStore
    self.sceneStorageStore = sceneStorageStore
    self.desktopNotificationHandler = desktopNotificationHandler
    self.fileDialogHandler = fileDialogHandler
    self.clipboard = clipboard
    self.systemEnvironment = systemEnvironment
  }

  /// The file of the app's `@SceneStorage` values, beside that of its `@AppStorage` values.
  package static func sceneStorageURL(appName: String, environment: [String: String]) -> URL {
    AppStorageStore.defaultConfigURL(appName: appName, environment: environment)
      .deletingLastPathComponent()
      .appending(path: "scene-state.json")
  }

  /// The root view of a window of `scene` showing `content`, with these services and `openWindow` in its environment.
  /// Its `sceneID` is the scene's `id`, or its title where it has none.
  package func rootView<Content: View>(
    _ content: Content, of scene: WindowSceneDescriptor, openWindow: OpenWindowAction
  ) -> some View {
    content
      .environment(\.appStorageStore, appStorageStore)
      .environment(\.sceneStorageStore, sceneStorageStore)
      .environment(\.sceneID, scene.id ?? scene.title)
      .environment(\.desktopNotificationHandler, desktopNotificationHandler)
      .environment(\.fileDialogHandler, fileDialogHandler)
      .environment(\.clipboard, clipboard)
      .environment(\.openWindow, openWindow)
      .environment(\.openURLSystemEnvironment, systemEnvironment)
  }
}

/// Opens the windows of an `App` on the system's display.
@MainActor
package final class AppLauncher {
  package static var programName: String { ProcessInfo.processInfo.processName }

  private let application: Application
  private let fontFamilies: [String]
  /// What the views of every window are given. The stores' files are under the user's configuration, read at the
  /// launch.
  private let services: AppServices
  /// The windows opened at a launch, closed ones too, for a probe to name by their index.
  private var launchHosts: [ViewWindowHost] = []
  private var apps: [SceneWindows<ViewWindowHost>] = []
  /// Where the work of an `openWindow` runs; what it failed by ends `run()`.
  private let openWork: OpenWindowSchedule

  /// `environment` holds the program's environment variables.
  package init(environment: [String: String]) throws {
    let (fonts, families) = try FontRegistry.withSystemFallbacks()
    let application = try Application(fonts: fonts)
    self.application = application
    application.stopsAfterLastWindowCloses = true
    fontFamilies = families
    openWork = OpenWindowSchedule(stop: { [weak application] in application?.stop() })
    services = AppServices(
      appStorageStore: try AppStorageStore(
        fileURL: AppStorageStore.defaultConfigURL(
          appName: Self.programName, environment: environment)),
      sceneStorageStore: try SceneStorageStore(
        fileURL: AppServices.sceneStorageURL(
          appName: Self.programName, environment: environment)),
      desktopNotificationHandler: .system(environment: environment),
      fileDialogHandler: Self.platformFileDialogHandler,
      clipboard: Clipboard(
        read: { [weak application] in application?.clipboard ?? "" },
        write: { [weak application] in application?.clipboard = $0 }),
      systemEnvironment: environment)
  }

  package func openWindows<A: App>(of app: A) throws {
    let windows = SceneWindows<ViewWindowHost>(
      app: "\(A.self)", untitled: Self.programName, scenes: try Self.scenes(of: app),
      schedule: { [openWork] work in openWork.schedule(work) },
      fail: { [openWork] error in openWork.fail(error) },
      make: { [unowned self] window, presented, openWindow in
        try makeHost(window, presented: presented, openWindow: openWindow)
      })
    apps.append(windows)
    try windows.openAtLaunch()
    // No `openWindow` has run yet, as each is scheduled for later.
    launchHosts += windows.handles
  }

  private func makeHost(
    _ window: WindowSceneDescriptor, presented: PresentedWindowValue, openWindow: OpenWindowAction
  ) throws -> ViewWindowHost {
    // `stopOnClose` would end the app with the first window closed, and the others with it.
    let host = try application.makeWindow(
      title: window.title, size: window.defaultSize, fontFamilies: fontFamilies,
      stopOnClose: false,
      rootView: services.rootView(
        window.makeViewPresenting(presented), of: window,
        openWindow: openWindow))
    host.onModifiersChanged = { [weak host] modifiers in
      guard let host else { return }
      if Self.setPressedModifiers(modifiers, in: host.graph, surface: host.surfaceID) {
        host.window.setNeedsDisplay()
      }
    }
    setScenePhase(of: host, isFocused: host.window.chromeState.isFocused)
    let handle = host.window.onEvent
    host.window.onEvent = { [weak self, weak host] event in
      try handle(event)
      guard let self, let host else { return }
      switch event {
      case .focusChanged(let isFocused): self.setScenePhase(of: host, isFocused: isFocused)
      case .closeRequested: self.forget(host)
      default: break
      }
    }
    return host
  }

  private func setScenePhase(of host: ViewWindowHost, isFocused: Bool) {
    host.graph.updateSurfaceEnvironment(host.surfaceID) {
      $0.scenePhase = isFocused ? .active : .inactive
    }
  }

  private func forget(_ host: ViewWindowHost) {
    for windows in apps { windows.closed(host) }
  }

  /// The scenes of `app`. An app that opens no window at its launch is refused.
  private static func scenes<A: App>(of app: A) throws -> [WindowSceneDescriptor] {
    let windows = resolveScenes(from: app).windows
    guard windows.contains(where: \.opensAtLaunch) else {
      throw AppLaunchError.noWindow(app: "\(A.self)")
    }
    return windows
  }

  /// Gives `open` each window that `app` opens at its launch, in the order its `body` names them, one without a title
  /// titled by the program's name.
  package static func openWindows<A: App>(
    of app: A, open: (WindowSceneDescriptor) throws -> Void
  ) throws {
    for var window in try scenes(of: app) where window.opensAtLaunch {
      if window.title.isEmpty { window.title = programName }
      try open(window)
    }
  }

  package static func primitiveModifiers(from modifiers: KeyModifiers) -> PrimitiveKeyModifiers {
    var result: PrimitiveKeyModifiers = []
    if modifiers.contains(.shift) { result.insert(.shift) }
    if modifiers.contains(.control) { result.insert(.control) }
    if modifiers.contains(.option) { result.insert(.option) }
    if modifiers.contains(.command) { result.insert(.command) }
    return result
  }

  /// Puts the modifier keys held in the environment of `surface` and rebuilds the views that read them, so that the
  /// event dispatched next finds them. Whether a view was rebuilt.
  package static func setPressedModifiers(
    _ modifiers: KeyModifiers, in graph: ViewGraph, surface: SurfaceID
  ) -> Bool {
    graph.updateSurfaceEnvironment(surface) {
      $0.pressedKeyModifiers = primitiveModifiers(from: modifiers)
    }
    return !graph.update().isEmpty
  }

  package func run() throws {
    defer { openWork.end() }
    try application.run()
    if let failure = openWork.failure { throw failure }
  }

  /// Closes the window opened as the `index`th at a launch, as its red button does: for a probe, which has no pointer.
  package func closeWindow(at index: Int) {
    forget(launchHosts[index])
    launchHosts[index].handleEvent(.closeRequested)
  }

  /// The frames each window opened at a launch has shown, in the order they were opened.
  package var frameCounts: [Int] { launchHosts.map(\.window.frameCount) }

  /// The platform's file dialogs for `.fileImporter` and `.fileExporter`: the xdg-desktop-portal's on Linux and
  /// `IFileOpenDialog`/`IFileSaveDialog` on Windows, filtered as `filters(for:)` says.
  package nonisolated static var platformFileDialogHandler: FileDialogHandler {
    FileDialogHandler(
      open: { request in
        do {
          let options = OpenPanelOptions(
            allowsMultipleSelection: request.allowsMultipleSelection,
            canChooseDirectories: request.allowedContentTypes.contains(.folder),
            filters: filters(for: request.allowedContentTypes))
          let result = try await FileDialog.open(options)
          return openOutcome(of: result)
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

  /// What `FileDialogHandler.open` returns for the platform's `result`. A dialog that says a file was chosen and names
  /// none has failed.
  package nonisolated static func openOutcome(of result: FileDialogResult) -> Result<
    [URL], any Error
  > {
    switch result {
    case .selected(let paths):
      paths.isEmpty
        ? .failure(FileDialogError.invalidResponse("The open dialog chose no file."))
        : .success(paths.map { URL(filePath: $0) })
    case .cancelled: .failure(CancellationError())
    }
  }

  /// A filter per type, of all its filename extensions, labelled by the last part of its identifier. A type without an
  /// extension, as `.data`, may be any file, so that with one among `types` there is no filter at all: filters of the
  /// others would hide its files. `.folder` is no type of file and is passed over.
  package nonisolated static func filters(for types: [UTType]) -> [FileTypeFilter] {
    var filters: [FileTypeFilter] = []
    for type in types where type != .folder {
      let extensions = type.allFilenameExtensions
      guard !extensions.isEmpty else { return [] }
      let label = type.identifier.split(separator: ".").last.map(String.init) ?? type.identifier
      filters.append(FileTypeFilter(label: label, extensions: extensions))
    }
    return filters
  }
}
