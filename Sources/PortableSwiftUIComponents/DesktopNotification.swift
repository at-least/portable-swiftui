public import Foundation
public import PortableSwiftUI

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
  /// The request is refused: its `id` names nothing, or its toast is too long. `reason` says what was found and what is
  /// wanted.
  case invalidRequest(reason: String)
  /// `limit` calls of the handler are in flight, the most it keeps (`DesktopNotificationHandler.limitingInFlight(to:)`).
  case tooManyInFlight(limit: Int)
  /// The platform could not show the notification: `reason` says what it said.
  case deliveryFailed(reason: String)
  /// The platform could not withdraw the notification: `reason` says what it said.
  case withdrawalFailed(reason: String)

  public var description: String {
    switch self {
    case .invalidRequest(let reason):
      "the notification was refused: \(reason)"
    case .tooManyInFlight(let limit):
      "the handler keeps \(limit) calls in flight at most and that many are; wait for one to end, or put a handler in "
        + "the environment that keeps more (DesktopNotificationHandler.limitingInFlight(to:))"
    case .deliveryFailed(let reason):
      "the notification was not delivered: \(reason)"
    case .withdrawalFailed(let reason):
      "the notification was not withdrawn: \(reason)"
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
  /// asked, and one that ended, well or ill, makes room for the next. The count is this handler's alone.
  public func limitingInFlight(to limit: Int = 8) -> DesktopNotificationHandler {
    let inFlight = InFlightCalls(limit: limit)
    return DesktopNotificationHandler(
      deliver: { request in
        try await inFlight.run { try await self.deliver(request) }
      },
      withdraw: { id in
        try await inFlight.run { try await self.withdraw(id) }
      })
  }
}

/// How many calls of a handler are in flight, for one that bounds them.
private actor InFlightCalls {
  private let limit: Int
  private var count = 0

  init(limit: Int) {
    self.limit = limit
  }

  /// Runs `call` counted as one in flight, or refuses it where `limit` are.
  func run(_ call: @Sendable () async throws -> Void) async throws {
    guard count < limit else { throw DesktopNotificationError.tooManyInFlight(limit: limit) }
    count += 1
    defer { count -= 1 }
    try await call()
  }
}

// MARK: - System

extension DesktopNotificationHandler {
  /// The notifications of the desktop: on Linux the freedesktop daemon of the session, asked by `gdbus`, and on Windows
  /// a toast, shown by Windows PowerShell under its own name. Each program is run with `environment`, one at a time in
  /// the order of the calls, and killed where it has not ended within `timeout`; at most 8 calls are in flight
  /// (`limitingInFlight(to:)`). What fails is thrown as `deliveryFailed` or `withdrawalFailed`.
  ///
  /// A cancelled call throws `CancellationError`. One still waiting for its turn ends at once and runs no program, and
  /// `whenQueued` is told of each call that has to wait. One whose program is running has it killed; what the desktop did
  /// before that stays done, and a delivery cut short so leaves no id to withdraw it by. A program that ended well
  /// despite the cancellation counts as done.
  ///
  /// A request delivered under the id of one that is shown takes its place. On Linux the daemon names a notification by
  /// an id of its own, which this handler keeps for the `remembering` ids delivered last: `withdraw` of any other id,
  /// as of one delivered by an earlier run of the app, does nothing. A `remembering` of zero or less keeps none.
  package static func system(
    environment: [String: String], timeout: Duration = .seconds(10), remembering: Int = 1024,
    whenQueued: @escaping @Sendable () -> Void = {}
  ) -> DesktopNotificationHandler {
    let notifier = SystemNotifier(
      environment: environment, timeout: timeout, remembering: remembering, whenQueued: whenQueued)
    return DesktopNotificationHandler(
      deliver: { request in try await notifier.deliver(request) },
      withdraw: { id in try await notifier.withdraw(id) }
    ).limitingInFlight()
  }
}

/// Runs the programs of `DesktopNotificationHandler.system(environment:timeout:remembering:)`.
private actor SystemNotifier {
  private let environment: [String: String]
  private let timeout: Duration
  private let remembering: Int
  /// The daemon's id of each notification shown, the one delivered last at the end.
  private var shown: [(id: String, daemonID: UInt32)] = []
  /// Whether a call has its turn.
  private var turnTaken = false
  /// The calls waiting for their turn, the one made first at the front: finishing `turn` gives one its turn.
  private var waiting: [(ticket: UUID, turn: AsyncStream<Never>.Continuation)] = []

  /// How much of what a program wrote is read.
  private let outputLimit = 4096
  /// Told of each call that has to wait for its turn.
  private let whenQueued: @Sendable () -> Void

  init(
    environment: [String: String], timeout: Duration, remembering: Int,
    whenQueued: @escaping @Sendable () -> Void
  ) {
    self.environment = environment
    self.timeout = timeout
    self.remembering = max(0, remembering)
    self.whenQueued = whenQueued
  }

  func deliver(_ request: DesktopNotificationRequest) async throws {
    try DesktopNotificationRequest.validateID(request.id)
    try await inTurn { try await self.show(request) }
  }

  func withdraw(_ id: String) async throws {
    try DesktopNotificationRequest.validateID(id)
    try await inTurn { try await self.takeAway(id) }
  }

  /// Runs `call` once every call made before it has ended, so that a withdrawal finds what a delivery before it showed.
  /// `call` runs in the caller's task, which its cancellation so reaches.
  private func inTurn(_ call: () async throws -> Void) async throws {
    try await takeTurn()
    defer { passTurn() }
    try Task.checkCancellation()
    try await call()
  }

  /// Returns with the turn taken, or throws `CancellationError` where the caller is cancelled while it waits.
  private func takeTurn() async throws {
    guard turnTaken else {
      turnTaken = true
      return
    }
    let ticket = UUID()
    let (turn, continuation) = AsyncStream.makeStream(of: Never.self)
    waiting.append((ticket, continuation))
    whenQueued()
    // Ends when `passTurn()` finishes the stream, or when the caller is cancelled.
    for await _ in turn {}
    // A call still in `waiting` was given no turn: the caller was cancelled.
    if let index = waiting.firstIndex(where: { $0.ticket == ticket }) {
      waiting.remove(at: index)
      throw CancellationError()
    }
  }

  private func passTurn() {
    if waiting.isEmpty {
      turnTaken = false
    } else {
      waiting.removeFirst().turn.finish()
    }
  }

  private func show(_ request: DesktopNotificationRequest) async throws {
    #if os(Windows)
      let call = try DesktopNotificationCommand.toastShow(
        request, systemRoot: systemRoot(DesktopNotificationError.deliveryFailed))
      _ = try await run(
        call.command, named: "powershell", variables: call.variables,
        failure: DesktopNotificationError.deliveryFailed)
    #else
      let replaced = shown.first { $0.id == request.id }?.daemonID
      let output = try await run(
        DesktopNotificationCommand.gdbusNotify(request, replacing: replaced ?? 0), named: "gdbus",
        failure: DesktopNotificationError.deliveryFailed)
      let answer = output.trimmingCharacters(in: .whitespacesAndNewlines)
      guard answer.hasPrefix("(uint32 "), answer.hasSuffix(",)"),
        let daemonID = UInt32(answer.dropFirst("(uint32 ".count).dropLast(",)".count))
      else {
        throw DesktopNotificationError.deliveryFailed(
          reason:
            "gdbus answered \(String(reflecting: answer)) to Notify where (uint32 N,) was wanted")
      }
      shown.removeAll { $0.id == request.id }
      shown.append((request.id, daemonID))
      shown.removeFirst(max(0, shown.count - remembering))
    #endif
  }

  private func takeAway(_ id: String) async throws {
    #if os(Windows)
      let call = try DesktopNotificationCommand.toastRemove(
        id: id, systemRoot: systemRoot(DesktopNotificationError.withdrawalFailed))
      _ = try await run(
        call.command, named: "powershell", variables: call.variables,
        failure: DesktopNotificationError.withdrawalFailed)
    #else
      guard let daemonID = shown.first(where: { $0.id == id })?.daemonID else { return }
      _ = try await run(
        DesktopNotificationCommand.gdbusCloseNotification(daemonID: daemonID), named: "gdbus",
        failure: DesktopNotificationError.withdrawalFailed)
      shown.removeAll { $0.id == id }
    #endif
  }

  private func systemRoot(_ failure: (String) -> DesktopNotificationError) throws -> String {
    guard let root = windowsSystemRoot(in: environment) else {
      let found = windowsEnvironmentValue("SystemRoot", in: environment)
      throw failure(
        "powershell is looked for under SystemRoot, which is \(found.map { String(reflecting: $0) } ?? "not set"); "
          + "start the app with SystemRoot an absolute path, as C:\\Windows")
    }
    return root
  }

  /// What `command` wrote on standard output, where it ended with status 0 in time. The output goes to files, so that a
  /// process the program leaves behind holds no read up.
  private func run(
    _ command: DesktopNotificationCommand, named name: String, variables: [String: String] = [:],
    failure: (String) -> DesktopNotificationError
  ) async throws -> String {
    let files = FileManager.default
    let base = files.temporaryDirectory.appending(path: "notification-\(UUID().uuidString)")
    let outputURL = base.appendingPathExtension("out")
    let errorURL = base.appendingPathExtension("err")
    defer {
      try? files.removeItem(at: outputURL)
      try? files.removeItem(at: errorURL)
    }
    let output: FileHandle
    let errors: FileHandle
    do {
      try Data().write(to: outputURL)
      try Data().write(to: errorURL)
      output = try FileHandle(forWritingTo: outputURL)
      errors = try FileHandle(forWritingTo: errorURL)
    } catch {
      throw failure("the files for the output of \(name) were not made: \(error)")
    }
    defer {
      try? output.close()
      try? errors.close()
    }

    let process = Process()
    process.executableURL = command.executable
    process.arguments = command.arguments
    process.environment = environment.merging(variables) { _, added in added }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = errors
    let killProgram: @Sendable () -> Void = {
      guard process.isRunning else { return }
      #if os(Windows)
        process.terminate()
      #else
        _ = kill(process.processIdentifier, SIGKILL)
      #endif
    }
    // It starts once this call waits for the program below, so the program is running when it first looks.
    let deadline = Task {
      do {
        try await Task.sleep(for: timeout)
      } catch {
        return false
      }
      guard process.isRunning else { return false }
      killProgram()
      return true
    }
    let status: Int32
    do {
      status = try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
          do {
            try process.run()
            // A cancellation that came before the program was running found nothing to kill.
            if Task.isCancelled { killProgram() }
          } catch {
            process.terminationHandler = nil
            continuation.resume(throwing: error)
          }
        }
      } onCancel: {
        killProgram()
      }
    } catch {
      deadline.cancel()
      throw failure("\(name) was not started: \(error)")
    }
    deadline.cancel()
    if await deadline.value {
      throw failure("\(name) did not end within \(timeout) and was killed")
    }
    if status != 0 {
      try Task.checkCancellation()
    }
    func head(of url: URL) throws -> String {
      do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return String(decoding: try handle.read(upToCount: outputLimit) ?? Data(), as: UTF8.self)
      } catch {
        throw failure("the output of \(name) was not read: \(error)")
      }
    }
    guard status == 0 else {
      let said = try head(of: errorURL).trimmingCharacters(in: .whitespacesAndNewlines)
      throw failure("\(name) ended with status \(status): \(said)")
    }
    return try head(of: outputURL)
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
  /// are empty; `replaces_id` is `daemonID`, the notification this one takes the place of, or `uint32 0`; there is no
  /// action and no hint; and `expire_timeout` is `int32 -1`, the
  /// daemon's own. The title is the summary and the body the body, under the subtitle as its first line where there is
  /// one that is not empty. Control characters are taken out first (`DesktopNotificationRequest.withoutControlCharacters`)
  /// and `--` ends the options, so that no parameter is read as one.
  public static func gdbusNotify(
    _ request: DesktopNotificationRequest, replacing daemonID: UInt32 = 0
  ) throws -> DesktopNotificationCommand {
    try DesktopNotificationRequest.validateID(request.id)
    let text = request.withoutControlCharacters
    var body = text.body
    if let subtitle = text.subtitle, !subtitle.isEmpty {
      body = "\(subtitle)\n\(body)"
    }
    return gdbus(
      method: "Notify",
      parameters: [
        gvariantString(""), "uint32 \(daemonID)", gvariantString(""),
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

  /// The application a toast is shown as: Windows shows toasts only of an application it knows, and knows Windows
  /// PowerShell by this id without anything written to the registry.
  private static let toastApplication =
    #"{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"#
  private static let toastGroup = "PortableSwiftUI"

  /// Windows: the command that shows the toast of `toastXML(_:)` under the tag of `request.id`, and the environment
  /// variables it reads the toast from: no text of a request is part of the script.
  package static func toastShow(
    _ request: DesktopNotificationRequest, systemRoot: String
  ) throws -> (command: DesktopNotificationCommand, variables: [String: String]) {
    let xml = try toastXML(request)
    // An environment variable holds 32,767 UTF-16 code units at most.
    let limit = 32_000
    guard xml.utf16.count <= limit else {
      throw DesktopNotificationError.invalidRequest(
        reason:
          "the toast is \(xml.utf16.count) UTF-16 code units, over the limit of \(limit); shorten its text"
      )
    }
    let script = """
      $ErrorActionPreference = 'Stop'
      [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
      [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
      $xml = [Windows.Data.Xml.Dom.XmlDocument]::new()
      $xml.LoadXml($env:PORTABLE_SWIFTUI_TOAST_XML)
      $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
      $toast.Tag = $env:PORTABLE_SWIFTUI_TOAST_TAG
      $toast.Group = '\(toastGroup)'
      [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('\(toastApplication)').Show($toast)
      """
    return (
      powershell(script, systemRoot: systemRoot),
      ["PORTABLE_SWIFTUI_TOAST_XML": xml, "PORTABLE_SWIFTUI_TOAST_TAG": toastTag(request.id)]
    )
  }

  /// Windows: the command that takes the toast of `id` away, from the screen and from the notification center.
  package static func toastRemove(
    id: String, systemRoot: String
  ) throws -> (command: DesktopNotificationCommand, variables: [String: String]) {
    try DesktopNotificationRequest.validateID(id)
    let script = """
      $ErrorActionPreference = 'Stop'
      [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
      [Windows.UI.Notifications.ToastNotificationManager]::History.Remove($env:PORTABLE_SWIFTUI_TOAST_TAG, '\(toastGroup)', '\(toastApplication)')
      """
    return (
      powershell(script, systemRoot: systemRoot), ["PORTABLE_SWIFTUI_TOAST_TAG": toastTag(id)]
    )
  }

  /// A tag holds 64 characters at most, and an id any number: the tag is the 64-bit FNV-1a hash of the id.
  private static func toastTag(_ id: String) -> String {
    let hash = id.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) {
      ($0 ^ UInt64($1)) &* 0x100_0000_01b3
    }
    return String(hash, radix: 16)
  }

  /// Windows PowerShell of `systemRoot` running `script`, given as UTF-16 in base64, which no quoting rule changes.
  private static func powershell(_ script: String, systemRoot: String) -> DesktopNotificationCommand
  {
    let encoded = Data(script.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
    return DesktopNotificationCommand(
      executable: URL(filePath: "\(systemRoot)\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"),
      arguments: [
        "-NoProfile", "-NonInteractive", "-OutputFormat", "Text", "-EncodedCommand",
        encoded.base64EncodedString(),
      ])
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
    // By scalar: a `&` or `<` that a combining mark follows is one `Character` with it, which is neither.
    for scalar in text.unicodeScalars {
      switch scalar {
      case "&": escaped += "&amp;"
      case "<": escaped += "&lt;"
      case ">": escaped += "&gt;"
      case "\"": escaped += "&quot;"
      case "'": escaped += "&apos;"
      // Noncharacters that XML does not hold, not even as a reference.
      case "\u{FFFE}", "\u{FFFF}": break
      default: escaped.unicodeScalars.append(scalar)
      }
    }
    return escaped
  }
}
