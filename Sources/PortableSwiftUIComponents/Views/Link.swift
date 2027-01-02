public import Foundation
public import PortableSwiftUI

// MARK: - OpenURLAction

/// What opens a URL, as `EnvironmentValues.openURL` holds it: a handler that takes the URL, drops it, or leaves it to the
/// system, which opens `http`, `https` and `mailto` URLs alone. On Windows the system opens one only for an action read
/// from `EnvironmentValues.openURL` in a window of an `App`, which gives it the program's environment variables.
public struct OpenURLAction: Sendable {
  public struct Result: Hashable, Sendable {
    fileprivate enum Choice: Hashable, Sendable {
      case handled
      case discarded
      /// The system opens `url`, or the URL the action was called with where it is `nil`.
      case system(url: URL?)
    }

    fileprivate let choice: Choice

    /// The handler opened the URL itself.
    public static let handled = Result(choice: .handled)
    /// Nothing opens the URL.
    public static let discarded = Result(choice: .discarded)
    /// The system opens the URL.
    public static let systemAction = Result(choice: .system(url: nil))

    /// The system opens `url` in the place of the URL the action was called with.
    public static func systemAction(_ url: URL) -> Result {
      Result(choice: .system(url: url))
    }
  }

  private let handler: @MainActor @Sendable (URL) -> Result
  /// What opens a URL the handler leaves to the system, and says whether it did.
  private let system: System
  /// The environment variables `system` is given: `EnvironmentValues.openURL` fills them in from
  /// `openURLSystemEnvironment`, so that an action of an app's own has them too.
  var systemEnvironment: [String: String] = [:]

  typealias System =
    @MainActor @Sendable (URL, [String: String], @escaping @MainActor (Bool) -> Void) -> Void

  public init(handler: @escaping @MainActor @Sendable (URL) -> Result) {
    self.init(handler: handler) { url, environment, completion in
      SystemURLOpener.shared.open(url, environment: environment, completion: completion)
    }
  }

  init(
    handler: @escaping @MainActor @Sendable (URL) -> Result,
    system: @escaping System
  ) {
    self.handler = handler
    self.system = system
  }

  @MainActor
  public func callAsFunction(_ url: URL) {
    callAsFunction(url) { _ in }
  }

  /// Opens `url` and calls `completion` with whether it was opened: at once where the handler says `.handled` or
  /// `.discarded`, and when the system's command ends where it says `.systemAction`, with the URL given to it or not.
  @MainActor
  public func callAsFunction(_ url: URL, completion: @escaping @MainActor (Bool) -> Void) {
    switch handler(url).choice {
    case .handled: completion(true)
    case .discarded: completion(false)
    case .system(let other): system(other ?? url, systemEnvironment, completion)
    }
  }
}

/// Opens a URL with the system's own program, run with the URL as one argument and no shell. What is refused or fails is
/// reported on standard error.
@MainActor
final class SystemURLOpener {
  static let shared = SystemURLOpener()

  /// How many commands run at once at most: a further open is refused until one ends. `xdg-open` may run as long as the
  /// browser it started.
  let limit: Int
  private var running = 0

  init(limit: Int = 8) {
    self.limit = limit
  }

  /// Why `url` is not given to the system, or `nil` where it is: it is `http` or `https` with a host, or `mailto`, and
  /// holds no control character, written as it is or percent-encoded.
  static func refusal(of url: URL) -> String? {
    let text = url.absoluteString
    if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
      || text.range(
        of: "%([01][0-9A-Fa-f]|7[Ff]|[Cc]2%[89][0-9A-Fa-f])", options: .regularExpression) != nil
    {
      return "it holds a control character"
    }
    switch url.scheme?.lowercased() {
    case "mailto": return nil
    case "http", "https": return url.host()?.isEmpty == false ? nil : "it names no host"
    default: return "its scheme is not http, https or mailto"
    }
  }

  /// The program that opens `url` and its arguments. On Windows it is not `cmd /c start`, which reads `&`, `|` and `^`
  /// of a URL as its own. `nil` where `environment` does not say, as `windowsSystemRoot(in:)` reads it, where Windows has
  /// its programs.
  static func command(
    for url: URL, environment: [String: String]
  ) -> (executable: URL, arguments: [String])? {
    #if os(Windows)
      guard let root = windowsSystemRoot(in: environment) else { return nil }
      return (
        URL(filePath: "\(root)\\System32\\rundll32.exe"),
        ["url.dll,FileProtocolHandler", url.absoluteString]
      )
    #else
      return (URL(filePath: "/usr/bin/env"), ["xdg-open", url.absoluteString])
    #endif
  }

  func open(
    _ url: URL, environment: [String: String], completion: @escaping @MainActor (Bool) -> Void
  ) {
    if let reason = Self.refusal(of: url) {
      report("\(String(reflecting: url.absoluteString)) was not opened: \(reason)")
      completion(false)
      return
    }
    guard let command = Self.command(for: url, environment: environment) else {
      report(
        "\(String(reflecting: url.absoluteString)) was not opened: openURL was given no SystemRoot that is an absolute path; "
          + "call the action read from @Environment(\\.openURL) in a window of an App whose environment has one"
      )
      completion(false)
      return
    }
    run(command.executable, arguments: command.arguments, completion: completion)
  }

  /// Starts the program and returns; `completion` is told when it ends whether it ended with status 0.
  func run(
    _ executable: URL, arguments: [String], completion: @escaping @MainActor (Bool) -> Void
  ) {
    let line = ([executable.path] + arguments).joined(separator: " ")
    guard running < limit else {
      report("\(line) was not run: \(limit) such commands are running, which is the limit")
      completion(false)
      return
    }
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.terminationHandler = { ended in
      let status = ended.terminationStatus
      Task { @MainActor in
        self.running -= 1
        if status != 0 {
          self.report("\(line) ended with status \(status)")
        }
        completion(status == 0)
      }
    }
    do {
      try process.run()
      running += 1
    } catch {
      report("\(line) was not started: \(error)")
      completion(false)
    }
  }

  private func report(_ message: String) {
    FileHandle.standardError.write(Data("PortableSwiftUI: openURL: \(message)\n".utf8))
  }
}

@MainActor
private struct OpenURLKey: EnvironmentKey {
  static let defaultValue = OpenURLAction { _ in .systemAction }
}

@MainActor
private struct OpenURLSystemEnvironmentKey: EnvironmentKey {
  static let defaultValue: [String: String] = [:]
}

extension EnvironmentValues {
  /// The environment variables the system's opening of a URL reads: none where nothing put them. `AppLauncher` puts the
  /// process's in the environment of its windows, and Windows needs `SystemRoot` among them.
  package var openURLSystemEnvironment: [String: String] {
    get { self[OpenURLSystemEnvironmentKey.self] }
    set { self[OpenURLSystemEnvironmentKey.self] = newValue }
  }

  /// What `Link` opens its destination with: the system where nothing put another.
  public var openURL: OpenURLAction {
    get {
      var action = self[OpenURLKey.self]
      action.systemEnvironment = openURLSystemEnvironment
      return action
    }
    set { self[OpenURLKey.self] = newValue }
  }
}

// MARK: - Link

/// A button in the look of `.buttonStyle(.link)` that opens `destination` with `EnvironmentValues.openURL`.
@MainActor
public struct Link<Label: View>: View {
  public var destination: URL
  public var label: Label

  @Environment(\.openURL) private var openURL
  @Environment(\.self) private var environment

  public init(destination: URL, @ViewBuilder label: () -> Label) {
    self.destination = destination
    self.label = label()
  }

  public var body: some View {
    button
      .buttonStyle(.link)
      .accessibilityAddTraits(.isLink)
      .accessibilityHint(destination.absoluteString)
  }

  /// A `Text` goes to the button as it is, which draws it as its title in the link's colors; any other label is given the
  /// link's color here, as the button leaves such a label's colors alone.
  @ViewBuilder
  private var button: some View {
    if let text = label as? Text {
      Button(action: open) { text }
    } else {
      let colors = resolvedSequoiaTheme(in: environment).colors
      Button(action: open) {
        label.foregroundStyle(environment.isEnabled ? colors.accent : colors.labelDisabled)
      }
      // The button's chrome and each view of the label are elements of their own: one button, named by the label, is
      // what the link is to a screen reader.
      .accessibilityElement(children: .combine)
      .accessibilityRole(.button)
      .accessibilityActions(environment.isEnabled ? [.press, .focus] : [])
    }
  }

  private func open() {
    openURL(destination)
  }
}

extension Link where Label == Text {
  /// Creates a link titled `title`.
  public init(_ title: String, destination: URL) {
    self.init(destination: destination) { Text(title) }
  }
}
