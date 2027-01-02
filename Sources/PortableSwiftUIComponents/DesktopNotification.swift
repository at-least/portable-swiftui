public import Foundation
public import PortableSwiftUI
import Synchronization

// MARK: - Request

/// A desktop notification an app asks for: `DesktopNotificationHandler.deliver` shows it and
/// `DesktopNotificationHandler.withdraw` takes it away under its `id`, which names it for that. What each platform
/// makes of the title, subtitle and body is `DesktopNotificationCommand`'s to say.
public struct DesktopNotificationRequest: Hashable, Sendable {
  /// What names the notification, to withdraw it by: `validateID(_:)` refuses one that is empty, holds whitespace alone
  /// or holds a control character.
  public var id: String
  /// The first line of the notification.
  public var title: String
  /// The text under the title; a line feed breaks its lines.
  public var body: String
  /// A line between the title and the body; `nil` where there is none.
  public var subtitle: String?

  public init(id: String, title: String, body: String, subtitle: String? = nil) {
    self.id = id
    self.title = title
    self.body = body
    self.subtitle = subtitle
  }

  /// Refuses the `id` of a request that names nothing: empty, whitespace alone, or holding a control character
  /// (`DesktopNotificationError.invalidRequest`). The platform builders and `InMemoryNotificationCenter` ask this first.
  public static func validateID(_ id: String) throws {
    let wanted =
      "give the request an id of at least one character that is neither whitespace nor a control character, as "
      + "id: \"build-finished\""
    if id.isEmpty {
      throw DesktopNotificationError.invalidRequest(
        reason: "DesktopNotificationRequest.id is empty; \(wanted)")
    }
    if id.allSatisfy({ $0.isWhitespace }) {
      throw DesktopNotificationError.invalidRequest(
        reason:
          "DesktopNotificationRequest.id \(id.debugDescription) holds whitespace alone; \(wanted)")
    }
    if let control = id.unicodeScalars.first(where: { $0.properties.generalCategory == .control }) {
      throw DesktopNotificationError.invalidRequest(
        reason:
          "DesktopNotificationRequest.id \(id.debugDescription) holds the control character \(codePoint(control)); "
          + wanted)
    }
  }

  /// The scalar as `U+0007` and `U+0085` are written, with four digits at least.
  private static func codePoint(_ scalar: Unicode.Scalar) -> String {
    let digits = String(scalar.value, radix: 16, uppercase: true)
    return "U+" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
  }

  /// The request with every control character out of its title, body and subtitle: those of ASCII and of C1
  /// (`Unicode.Scalar.Properties.generalCategory`, `.control`), but for line feeds and tabs, which a body keeps to
  /// break its lines. A carriage return goes, so a Windows line ending is one line feed. `id` is as it was: it holds
  /// none, or `validateID(_:)` refuses it.
  public var withoutControlCharacters: DesktopNotificationRequest {
    var request = self
    request.title = Self.withoutControlCharacters(title)
    request.body = Self.withoutControlCharacters(body)
    request.subtitle = subtitle.map(Self.withoutControlCharacters)
    return request
  }

  private static func withoutControlCharacters(_ text: String) -> String {
    var kept = ""
    kept.reserveCapacity(text.utf8.count)
    for scalar in text.unicodeScalars {
      if scalar.properties.generalCategory == .control && scalar != "\n" && scalar != "\t" {
        continue
      }
      kept.unicodeScalars.append(scalar)
    }
    return kept
  }
}

// MARK: - Error

/// Why a desktop notification was not shown or withdrawn.
public enum DesktopNotificationError: Error, Hashable, Sendable, CustomStringConvertible {
  /// The request names nothing: `reason` says what was found in `DesktopNotificationRequest.id` and what is wanted.
  case invalidRequest(reason: String)
  /// `limit` calls of the handler are in flight, the most it keeps (`DesktopNotificationHandler.limitingInFlight(to:)`).
  case tooManyInFlight(limit: Int)
  /// The platform could not show or withdraw the notification: `reason` says what it said.
  case deliveryFailed(reason: String)

  public var description: String {
    switch self {
    case .invalidRequest(let reason):
      "the notification was refused: \(reason)"
    case .tooManyInFlight(let limit):
      "the handler keeps \(limit) calls in flight at most and that many are; wait for one to end, or put a handler in "
        + "the environment that keeps more (DesktopNotificationHandler.limitingInFlight(to:))"
    case .deliveryFailed(let reason):
      "the notification was not delivered: \(reason)"
    }
  }
}

// MARK: - Handler

/// Shows and withdraws the desktop notifications of the platform: `deliver` shows `request`, `withdraw` takes the
/// notification of `id` away, and each throws `DesktopNotificationError` where it could not. A view reaches the one of
/// its subtree through `EnvironmentValues.desktopNotificationHandler`.
public struct DesktopNotificationHandler: Sendable {
  public var deliver: @Sendable (DesktopNotificationRequest) async throws -> Void
  public var withdraw: @Sendable (String) async throws -> Void

  public init(
    deliver: @escaping @Sendable (DesktopNotificationRequest) async throws -> Void,
    withdraw: @escaping @Sendable (String) async throws -> Void
  ) {
    self.deliver = deliver
    self.withdraw = withdraw
  }

  /// The handler a view reads where nothing put one: both calls return at once, and nothing is shown, withdrawn or
  /// asked of a daemon.
  public static let noop = DesktopNotificationHandler(deliver: { _ in }, withdraw: { _ in })

  /// A handler that keeps at most `limit` calls of this one in flight, `deliver` and `withdraw` alike: a call made
  /// while that many are in flight throws `DesktopNotificationError.tooManyInFlight(limit:)` and this handler is not
  /// asked, and one that ended, well or ill, makes room for the next. The count is this handler's alone, kept under a
  /// `Mutex` as calls come from any task.
  public func limitingInFlight(to limit: Int = 8) -> DesktopNotificationHandler {
    let inFlight = InFlightCalls(limit: limit)
    return DesktopNotificationHandler(
      deliver: { request in
        try inFlight.enter()
        defer { inFlight.leave() }
        try await self.deliver(request)
      },
      withdraw: { id in
        try inFlight.enter()
        defer { inFlight.leave() }
        try await self.withdraw(id)
      })
  }
}

/// How many calls of a handler are in flight, for one that bounds them: the count alone is read and written under the
/// `Mutex`, and nothing slow is done while it is held.
private final class InFlightCalls: Sendable {
  private let limit: Int
  private let count = Mutex(0)

  init(limit: Int) {
    self.limit = limit
  }

  /// Counts one call more, or refuses where `limit` are in flight.
  func enter() throws {
    try count.withLock { count in
      guard count < limit else { throw DesktopNotificationError.tooManyInFlight(limit: limit) }
      count += 1
    }
  }

  func leave() {
    count.withLock { $0 -= 1 }
  }
}

/// A center that keeps in memory what it was asked and asks no daemon, for a test or an app that shows none:
/// `handler` is the `DesktopNotificationHandler` to put in an environment, `delivered` the requests in the order they
/// were delivered and `withdrawnIDs` the ids in the order they were withdrawn, each exactly as it was given. A request
/// whose `id` `DesktopNotificationRequest.validateID(_:)` refuses is refused here as a platform refuses it, and recorded
/// nowhere.
@MainActor
public final class InMemoryNotificationCenter {
  public private(set) var delivered: [DesktopNotificationRequest] = []
  public private(set) var withdrawnIDs: [String] = []

  public init() {}

  /// The handler that asks this center from any task.
  public var handler: DesktopNotificationHandler {
    DesktopNotificationHandler(
      deliver: { request in
        try DesktopNotificationRequest.validateID(request.id)
        await self.deliver(request)
      },
      withdraw: { id in
        try DesktopNotificationRequest.validateID(id)
        await self.withdraw(id)
      })
  }

  /// Records `request` in `delivered`.
  public func deliver(_ request: DesktopNotificationRequest) {
    delivered.append(request)
  }

  /// Records `id` in `withdrawnIDs`.
  public func withdraw(_ id: String) {
    withdrawnIDs.append(id)
  }
}

// MARK: - Environment

@MainActor
private struct DesktopNotificationHandlerKey: EnvironmentKey {
  /// `DesktopNotificationHandler.noop`: a view with no handler in its environment shows nothing and asks no daemon.
  static let defaultValue = DesktopNotificationHandler.noop
}

extension EnvironmentValues {
  /// Shows and withdraws the desktop notifications of this subtree. Where nothing put one, nothing is shown and no
  /// daemon is asked; a test puts the `handler` of an `InMemoryNotificationCenter`.
  public var desktopNotificationHandler: DesktopNotificationHandler {
    get { self[DesktopNotificationHandlerKey.self] }
    set { self[DesktopNotificationHandlerKey.self] = newValue }
  }
}

// MARK: - Command

/// A program to run and the arguments to give it, as `Process` takes them: each argument is one element of the program's
/// `argv`, and no shell reads any, so a space, a quote, a `$` or a `;` in a notification's text is a character of the
/// text and nothing else. The static functions build what each platform is asked for a request, from the request alone.
public struct DesktopNotificationCommand: Hashable, Sendable {
  /// The program to run.
  public var executable: URL
  /// The arguments, in the order the program reads them.
  public var arguments: [String]

  public init(executable: URL, arguments: [String]) {
    self.executable = executable
    self.arguments = arguments
  }

  /// Linux: `/usr/bin/env gdbus call --session --dest org.freedesktop.Notifications --object-path
  /// /org/freedesktop/Notifications --method org.freedesktop.Notifications.Notify`, which shows `request` by the
  /// freedesktop notification daemon of the session. `env` finds `gdbus` on the `PATH`.
  ///
  /// Every parameter is written as the text format of a GVariant of the method's type, which `gdbus` sends as it is
  /// whether or not the daemon answers `Introspect`: a bare `0` or `[]` is sent as an `int32` or a string where it
  /// cannot. The strings are quoted, with a backslash, a quote, a line feed and a tab escaped; `app_name` and `app_icon`
  /// are empty; `replaces_id` is `uint32 0`; there is no action and no hint; and `expire_timeout` is `int32 -1`, the
  /// daemon's own. The title is the summary and the body the body, under the subtitle as its first line where there is
  /// one that is not empty. Control characters are taken out first (`DesktopNotificationRequest.withoutControlCharacters`)
  /// and `--` ends the options, so that no parameter is read as one.
  public static func gdbusNotify(_ request: DesktopNotificationRequest) throws
    -> DesktopNotificationCommand
  {
    try DesktopNotificationRequest.validateID(request.id)
    let text = request.withoutControlCharacters
    var body = text.body
    if let subtitle = text.subtitle, !subtitle.isEmpty {
      body = "\(subtitle)\n\(body)"
    }
    return gdbus(
      method: "Notify",
      parameters: [
        gvariantString(""), "uint32 0", gvariantString(""),
        gvariantString(text.title), gvariantString(body),
        "@as []", "@a{sv} {}", "int32 -1",
      ])
  }

  /// Linux: the same call for `org.freedesktop.Notifications.CloseNotification`, which takes the notification of
  /// `daemonID` away: the id the daemon returned when it showed it, which is not `DesktopNotificationRequest.id`.
  public static func gdbusCloseNotification(daemonID: UInt32) -> DesktopNotificationCommand {
    gdbus(method: "CloseNotification", parameters: ["uint32 \(daemonID)"])
  }

  /// Windows: the XML of a toast for `request`, which `Windows.UI.Notifications.ToastNotification` is made from: the
  /// title, the subtitle where there is one that is not empty, and the body, each a `<text>` of a `ToastGeneric`
  /// binding, with `&`, `<`, `>`, `"` and `'` escaped as XML writes them and control characters taken out
  /// (`DesktopNotificationRequest.withoutControlCharacters`).
  public static func toastXML(_ request: DesktopNotificationRequest) throws -> String {
    try DesktopNotificationRequest.validateID(request.id)
    let text = request.withoutControlCharacters
    var lines = [xmlText(text.title)]
    if let subtitle = text.subtitle, !subtitle.isEmpty {
      lines.append(xmlText(subtitle))
    }
    lines.append(xmlText(text.body))
    return "<toast><visual><binding template=\"ToastGeneric\">"
      + lines.map { "<text>\($0)</text>" }.joined()
      + "</binding></visual></toast>"
  }

  /// `gdbus call` on the session bus, asking the freedesktop notification daemon for `method` of its interface with
  /// `parameters`, each as the text format of a GVariant. `--` ends the options before them.
  private static func gdbus(method: String, parameters: [String]) -> DesktopNotificationCommand {
    DesktopNotificationCommand(
      executable: URL(filePath: "/usr/bin/env"),
      arguments: [
        "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
        "--object-path", "/org/freedesktop/Notifications",
        "--method", "org.freedesktop.Notifications.\(method)", "--",
      ] + parameters)
  }

  /// `text` as the text format of a GVariant string: the quotes make it a string whatever it holds, and a backslash, a
  /// quote, a line feed and a tab are escaped. Every other control character is to be taken out first, as `gdbus` reads
  /// a bare backslash as the start of an escape.
  private static func gvariantString(_ text: String) -> String {
    var quoted = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\\": quoted += "\\\\"
      case "\"": quoted += "\\\""
      case "\n": quoted += "\\n"
      case "\t": quoted += "\\t"
      default: quoted.unicodeScalars.append(scalar)
      }
    }
    return quoted + "\""
  }

  /// `text` as the content of an XML element: `&`, `<`, `>`, `"` and `'` as the entities XML writes them.
  private static func xmlText(_ text: String) -> String {
    var escaped = ""
    escaped.reserveCapacity(text.utf8.count)
    for character in text {
      switch character {
      case "&": escaped += "&amp;"
      case "<": escaped += "&lt;"
      case ">": escaped += "&gt;"
      case "\"": escaped += "&quot;"
      case "'": escaped += "&apos;"
      default: escaped.append(character)
      }
    }
    return escaped
  }
}
