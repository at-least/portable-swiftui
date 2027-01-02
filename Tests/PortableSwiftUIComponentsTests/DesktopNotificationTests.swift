import Foundation
import PortableSwiftUI
import PortableSwiftUIComponents
import Synchronization
import Testing

// MARK: - Helpers

private let timeout: Duration = .seconds(5)

/// Events a test waits for one at a time; one that does not come within `timeout` ends the waiting with nothing.
private struct Events<Event: Sendable> {
  private let stream: AsyncStream<Event>
  let continuation: AsyncStream<Event>.Continuation

  init() {
    (stream, continuation) = AsyncStream.makeStream(of: Event.self)
  }

  var yield: (Event) -> Void { { continuation.yield($0) } }

  @MainActor
  func next() async -> Event? {
    let deadline = Task {
      do {
        try await Task.sleep(for: timeout)
      } catch {
        return
      }
      continuation.finish()
    }
    var iterator = stream.makeAsyncIterator()
    let event = await iterator.next()
    deadline.cancel()
    return event
  }
}

/// What a call threw, as `E`, where it threw that; `nil` where it returned or threw another error, which is recorded.
@MainActor
private func thrown<E: Error, R>(
  _ type: E.Type, _ body: @MainActor () async throws -> R
) async -> E? {
  do {
    _ = try await body()
    return nil
  } catch let error as E {
    return error
  } catch {
    Issue.record("expected \(E.self), got \(error)")
    return nil
  }
}

/// What `body` threw, as `thrown(_:_:)` reads it, asked in a task of its own: a call that is not refused and waits
/// is reported within `timeout` as nothing thrown, and the test goes on to end what it waits for.
@MainActor
private func thrownSoon<E: Error & Sendable, R>(
  _ type: E.Type, _ body: @escaping @MainActor () async throws -> R
) async -> E? {
  let result = Events<E?>()
  Task { result.yield(await thrown(type, body)) }
  return await result.next() ?? nil
}

/// Whether the next completion of `events` came in time and was a success.
@MainActor
private func succeeded(_ events: Events<Result<Void, any Error>>, _ what: String) async -> Bool {
  guard let outcome = await events.next() else {
    Issue.record("\(what): no completion came within \(timeout)")
    return false
  }
  guard case .success = outcome else {
    Issue.record("\(what): expected .success, got \(outcome)")
    return false
  }
  return true
}

/// What a synchronous call threw, as a `DesktopNotificationError`.
private func refusal<R>(_ body: () throws -> R) -> DesktopNotificationError? {
  do {
    _ = try body()
    return nil
  } catch let error as DesktopNotificationError {
    return error
  } catch {
    Issue.record("expected DesktopNotificationError, got \(error)")
    return nil
  }
}

/// The ids a handler was asked for, from any thread.
private final class AskedIDs: Sendable {
  private let ids = Mutex<[String]>([])

  var values: [String] {
    ids.withLock { $0 }
  }

  func record(_ id: String) {
    ids.withLock { $0.append(id) }
  }
}

/// A view that delivers `request` through the handler of its environment when its task starts, then reports what came
/// of it.
private struct Notifier: View {
  var request: DesktopNotificationRequest
  var onCompletion: @MainActor (Result<Void, any Error>) -> Void
  @Environment(\.desktopNotificationHandler) private var handler

  var body: some View {
    Color.clear.task {
      do {
        try await handler.deliver(request)
        onCompletion(.success(()))
      } catch {
        onCompletion(.failure(error))
      }
    }
  }
}

/// `gdbus call` on the session bus up to its method: what every command for the notification daemon starts with.
private let gdbusCall = [
  "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
  "--object-path", "/org/freedesktop/Notifications", "--method",
]

private let request = DesktopNotificationRequest(
  id: "build-finished", title: "Build finished", body: "42 tests passed")

// MARK: - Tests

@Suite struct DesktopNotificationTests {
  @Test @MainActor
  func
    `the handler of an environment where nothing put one is noop: both calls return and refuse nothing`()
    async
  {
    let handler = EnvironmentValues().desktopNotificationHandler
    let nameless = DesktopNotificationRequest(id: "", title: "", body: "")
    await #expect(throws: Never.self) { try await handler.deliver(nameless) }
    await #expect(throws: Never.self) { try await handler.withdraw("") }
  }

  @Test @MainActor
  func
    `a view delivers through the handler of its subtree, and an inner handler takes the place of an outer one`()
    async
  {
    let outer = InMemoryNotificationCenter()
    let inner = InMemoryNotificationCenter()
    let completed = Events<Result<Void, any Error>>()
    let throughInner = DesktopNotificationRequest(
      id: "inner", title: "Inner", body: "Through the inner handler")
    let throughOuter = DesktopNotificationRequest(
      id: "outer", title: "Outer", body: "Through the outer handler")
    let graph = ViewGraph()

    let innerSurface = graph.addSurface(
      Notifier(request: throughInner) { completed.yield($0) }
        .environment(\.desktopNotificationHandler, inner.handler)
        .environment(\.desktopNotificationHandler, outer.handler))
    #expect(await succeeded(completed, "the view under both handlers"))
    #expect(inner.delivered == [throughInner])
    #expect(outer.delivered.isEmpty)

    // A view under the outer handler alone asks the outer one.
    let outerSurface = graph.addSurface(
      Notifier(request: throughOuter) { completed.yield($0) }
        .environment(\.desktopNotificationHandler, outer.handler))
    #expect(await succeeded(completed, "the view under the outer handler"))
    #expect(outer.delivered == [throughOuter])
    #expect(inner.delivered == [throughInner])

    // A view with no handler in its environment asks neither, and fails nothing.
    graph.removeSurface(innerSurface)
    graph.removeSurface(outerSurface)
    _ = graph.addSurface(
      Notifier(request: throughOuter) { completed.yield($0) })
    #expect(await succeeded(completed, "the view with no handler put in its environment"))
    #expect(outer.delivered == [throughOuter])
    #expect(inner.delivered == [throughInner])
    #expect(outer.withdrawnIDs.isEmpty)
    #expect(inner.withdrawnIDs.isEmpty)
  }

  @Test @MainActor
  func
    `InMemoryNotificationCenter records the exact requests delivered and the ids withdrawn, in order`()
    async throws
  {
    let center = InMemoryNotificationCenter()
    let handler = center.handler
    let first = DesktopNotificationRequest(
      id: "build", title: "Build finished", body: "42 tests passed", subtitle: "Wave 5")
    let second = DesktopNotificationRequest(id: "test", title: "Tests", body: "All passed")
    try await handler.deliver(first)
    try await handler.withdraw(first.id)
    try await handler.deliver(second)
    try await handler.withdraw(second.id)
    try await handler.withdraw(first.id)
    #expect(center.delivered == [first, second])
    #expect(center.withdrawnIDs == ["build", "test", "build"])
  }

  @Test @MainActor
  func
    `InMemoryNotificationCenter refuses an id that is empty, whitespace or a control character, and records nothing`()
    async
  {
    let center = InMemoryNotificationCenter()
    let handler = center.handler
    for id in ["", "  ", "\t", "a\u{7}b", "\u{85}"] {
      await #expect(throws: DesktopNotificationError.self) {
        try await handler.deliver(DesktopNotificationRequest(id: id, title: "Title", body: "Body"))
      }
      await #expect(throws: DesktopNotificationError.self) { try await handler.withdraw(id) }
    }
    #expect(center.delivered.isEmpty)
    #expect(center.withdrawnIDs.isEmpty)
  }

  @Test
  func
    `gdbusNotify builds /usr/bin/env gdbus call for Notify with every parameter typed as gdbus sends it`()
    throws
  {
    let command = try DesktopNotificationCommand.gdbusNotify(request)
    #expect(command.executable == URL(filePath: "/usr/bin/env"))
    #expect(
      command.arguments == gdbusCall + [
        "org.freedesktop.Notifications.Notify", "--",
        "\"\"", "uint32 0", "\"\"", "\"Build finished\"", "\"42 tests passed\"",
        "@as []", "@a{sv} {}", "int32 -1",
      ])
  }

  @Test func `gdbusNotify keeps every character of the text inside one quoted argument`() throws {
    let title = "a \"quoted\" \\ backslash; $(pwd) <tag> & 'single' -x\n\t"
    let command = try DesktopNotificationCommand.gdbusNotify(
      DesktopNotificationRequest(id: "n", title: title, body: "true"))
    #expect(
      command.arguments == gdbusCall + [
        "org.freedesktop.Notifications.Notify", "--",
        "\"\"", "uint32 0", "\"\"",
        "\"a \\\"quoted\\\" \\\\ backslash; $(pwd) <tag> & 'single' -x\\n\\t\"", "\"true\"",
        "@as []", "@a{sv} {}", "int32 -1",
      ])
    // No shell and no option: each parameter is one element, and "--" is the last one that starts with a dash.
    #expect(command.arguments.count == gdbusCall.count + 10)
    #expect(command.arguments.lastIndex(where: { $0.hasPrefix("-") }) == gdbusCall.count + 1)
  }

  @Test
  func
    `gdbusNotify puts the subtitle above the body as the body's first line, and an empty subtitle adds no line`()
    throws
  {
    func bodyArguments(subtitle: String?) throws -> [String] {
      Array(
        try DesktopNotificationCommand.gdbusNotify(
          DesktopNotificationRequest(id: "n", title: "Title", body: "Done", subtitle: subtitle)
        ).arguments.suffix(8))
    }
    #expect(
      try bodyArguments(subtitle: "Wave 5") == [
        "\"\"", "uint32 0", "\"\"", "\"Title\"", "\"Wave 5\\nDone\"", "@as []", "@a{sv} {}",
        "int32 -1",
      ])
    #expect(
      try bodyArguments(subtitle: "") == [
        "\"\"", "uint32 0", "\"\"", "\"Title\"", "\"Done\"", "@as []", "@a{sv} {}", "int32 -1",
      ])
    #expect(
      try bodyArguments(subtitle: nil) == [
        "\"\"", "uint32 0", "\"\"", "\"Title\"", "\"Done\"", "@as []", "@a{sv} {}", "int32 -1",
      ])
  }

  @Test
  func
    `gdbusNotify and toastXML take control characters out of the text and keep line feeds and tabs`()
    throws
  {
    let dirty = DesktopNotificationRequest(
      id: "n", title: "\u{1}A\u{1F}B\u{7F}C\u{9F}D\r", body: "x\ty\nz\u{0}w", subtitle: "s\u{1B}[0m"
    )
    let command = try DesktopNotificationCommand.gdbusNotify(dirty)
    #expect(
      Array(command.arguments.suffix(8)) == [
        "\"\"", "uint32 0", "\"\"", "\"ABCD\"", "\"s[0m\\nx\\ty\\nzw\"", "@as []", "@a{sv} {}",
        "int32 -1",
      ])
    #expect(
      try DesktopNotificationCommand.toastXML(dirty)
        == "<toast><visual><binding template=\"ToastGeneric\"><text>ABCD</text><text>s[0m</text>"
        + "<text>x\ty\nzw</text></binding></visual></toast>")
    // The request itself is as it was given.
    #expect(dirty.title == "\u{1}A\u{1F}B\u{7F}C\u{9F}D\r")
    #expect(dirty.subtitle == "s\u{1B}[0m")
  }

  @Test
  func
    `gdbusNotify and toastXML refuse an id that is empty, whitespace or a control character, and say which`()
  {
    let cases: [(id: String, found: String)] = [
      ("", "DesktopNotificationRequest.id is empty"),
      (" \t", "DesktopNotificationRequest.id \" \\t\" holds whitespace alone"),
      ("a\u{7}b", "DesktopNotificationRequest.id \"a\\u{07}b\" holds the control character U+0007"),
    ]
    for (id, found) in cases {
      let nameless = DesktopNotificationRequest(id: id, title: "Title", body: "Body")
      for builder in [
        refusal { try DesktopNotificationCommand.gdbusNotify(nameless) },
        refusal { try DesktopNotificationCommand.toastXML(nameless) },
      ] {
        guard case .invalidRequest(let reason)? = builder else {
          Issue.record(
            "expected .invalidRequest for id \(id.debugDescription), got \(String(describing: builder))"
          )
          continue
        }
        #expect(reason.contains(found))
        #expect(reason.contains("id: \"build-finished\""))
      }
    }
    #expect(
      DesktopNotificationError.invalidRequest(reason: "r").description
        == "the notification was refused: r")
  }

  @Test func `gdbusCloseNotification builds the CloseNotification call with the daemon's id`() {
    let command = DesktopNotificationCommand.gdbusCloseNotification(daemonID: 42)
    #expect(command.executable == URL(filePath: "/usr/bin/env"))
    #expect(
      command.arguments == gdbusCall + [
        "org.freedesktop.Notifications.CloseNotification", "--", "uint32 42",
      ])
  }

  @Test
  func
    `toastXML escapes every character XML gives a meaning to, and gives the subtitle a line of its own`()
    throws
  {
    let special = DesktopNotificationRequest(
      id: "n", title: "a & b <c> \"d\" 'e'", body: "x & y < z", subtitle: "sub <s> & \"q\"")
    #expect(
      try DesktopNotificationCommand.toastXML(special)
        == "<toast><visual><binding template=\"ToastGeneric\">"
        + "<text>a &amp; b &lt;c&gt; &quot;d&quot; &apos;e&apos;</text>"
        + "<text>sub &lt;s&gt; &amp; &quot;q&quot;</text><text>x &amp; y &lt; z</text>"
        + "</binding></visual></toast>")
    #expect(
      try DesktopNotificationCommand.toastXML(request)
        == "<toast><visual><binding template=\"ToastGeneric\"><text>Build finished</text>"
        + "<text>42 tests passed</text></binding></visual></toast>")
  }

  @Test func `each error says what was found and what to do`() {
    let tooMany = DesktopNotificationError.tooManyInFlight(limit: 8)
    #expect(tooMany.description.contains("8 calls in flight at most and that many are"))
    #expect(tooMany.description.contains("limitingInFlight(to:)"))
    #expect(
      DesktopNotificationError.deliveryFailed(reason: "gdbus ended with status 1").description
        == "the notification was not delivered: gdbus ended with status 1")
  }

  @Test @MainActor
  func
    `limitingInFlight refuses a call made while the limit are in flight without asking the handler, and admits one after a call ended`()
    async
  {
    let limit = 2
    let asked = Events<DesktopNotificationRequest>()
    let ended = Events<Result<Void, any Error>>()
    let ids = AskedIDs()
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let handler = DesktopNotificationHandler(
      deliver: { request in
        ids.record(request.id)
        asked.yield(request)
        for await _ in gate {}
      },
      withdraw: { _ in }
    ).limitingInFlight(to: limit)
    let a = DesktopNotificationRequest(id: "a", title: "A", body: "")
    let b = DesktopNotificationRequest(id: "b", title: "B", body: "")
    let c = DesktopNotificationRequest(id: "c", title: "C", body: "")
    let d = DesktopNotificationRequest(id: "d", title: "D", body: "")
    func start(_ request: DesktopNotificationRequest) {
      Task {
        do {
          try await handler.deliver(request)
          ended.yield(.success(()))
        } catch {
          ended.yield(.failure(error))
        }
      }
    }

    // Two deliveries are in flight, each waiting at the gate. The second starts once the first was asked, as two tasks
    // started together reach the handler in either order.
    start(a)
    #expect(await asked.next() == a)
    start(b)
    #expect(await asked.next() == b)

    // The third is refused before the handler is asked.
    #expect(
      await thrownSoon(DesktopNotificationError.self) { try await handler.deliver(c) }
        == .tooManyInFlight(limit: limit))
    #expect(ids.values == ["a", "b"])

    // Both end: the next is admitted.
    release.finish()
    #expect(await succeeded(ended, "the first delivery"))
    #expect(await succeeded(ended, "the second delivery"))
    start(d)
    #expect(await asked.next() == d)
    #expect(ids.values == ["a", "b", "d"])
    #expect(await succeeded(ended, "the delivery after the limit made room"))
  }

  @Test @MainActor
  func `limitingInFlight counts a withdraw as a call in flight, and a call that failed makes room`()
    async
  {
    let asked = Events<String>()
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let handler = DesktopNotificationHandler(
      deliver: { _ in },
      withdraw: { id in
        asked.yield(id)
        for await _ in gate {}
      }
    ).limitingInFlight(to: 1)
    Task {
      do {
        try await handler.withdraw("a")
      } catch {
        Issue.record("withdraw of a failed: \(error)")
      }
    }
    #expect(await asked.next() == "a")
    #expect(
      await thrownSoon(DesktopNotificationError.self) { try await handler.withdraw("b") }
        == .tooManyInFlight(limit: 1))
    #expect(
      await thrownSoon(DesktopNotificationError.self) { try await handler.deliver(request) }
        == .tooManyInFlight(limit: 1))
    release.finish()

    // A call that throws makes room as one that returns does: the second failing call is not refused as the limit.
    struct Failed: Error {}
    let failing = DesktopNotificationHandler(deliver: { _ in throw Failed() }, withdraw: { _ in })
      .limitingInFlight(to: 1)
    #expect(await thrown(Failed.self) { try await failing.deliver(request) } != nil)
    #expect(await thrown(Failed.self) { try await failing.deliver(request) } != nil)
  }
}
