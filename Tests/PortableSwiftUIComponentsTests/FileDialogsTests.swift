import Foundation
import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Synchronization
import Testing

// MARK: - Helpers

private let timeout: Duration = .seconds(5)

/// Makes a directory of its own under the temporary directory, gives it to `body`, and removes it after.
@MainActor
private func withTemporaryDirectory<Value>(_ body: @MainActor (URL) async throws -> Value)
  async throws -> Value
{
  let files = FileManager.default
  let directory = files.temporaryDirectory.appending(path: UUID().uuidString)
  try files.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do {
      try files.removeItem(at: directory)
    } catch {
      print("\(directory.path) was left behind: \(error)")
    }
  }
  return try await body(directory)
}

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

/// Whether a view's `.fileImporter` or `.fileExporter` is asked to present.
@Observable
@MainActor
private final class PresentationFlag {
  var isPresented = false

  var binding: Binding<Bool> {
    Binding(get: { self.isPresented }, set: { self.isPresented = $0 })
  }
}

private struct ImporterHost: View {
  var flag: PresentationFlag
  var allowedContentTypes: [UTType]
  var allowsMultipleSelection: Bool = false
  var onCompletion: @MainActor (Result<[URL], any Error>) -> Void

  var body: some View {
    EmptyView()
      .fileImporter(
        isPresented: flag.binding,
        allowedContentTypes: allowedContentTypes,
        allowsMultipleSelection: allowsMultipleSelection,
        onCompletion: onCompletion)
  }
}

private struct ExporterHost<Document: FileDocument>: View {
  var flag: PresentationFlag
  var document: Document?
  var contentType: UTType
  var defaultFilename: String?
  var onCompletion: @MainActor (Result<URL, any Error>) -> Void

  var body: some View {
    EmptyView()
      .fileExporter(
        isPresented: flag.binding,
        document: document,
        contentType: contentType,
        defaultFilename: defaultFilename,
        onCompletion: onCompletion)
  }
}

/// A document that is the text it holds, as UTF-8.
private struct Note: FileDocument {
  static let readableContentTypes: [UTType] = [.plainText]

  var text: String

  init(_ text: String) {
    self.text = text
  }

  init(data: Data) throws {
    text = String(decoding: data, as: UTF8.self)
  }

  func serialize() throws -> Data {
    Data(text.utf8)
  }
}

private struct SerializationFailed: Error {}

/// A document that cannot be serialized.
private struct UnserializableDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.data]

  init() {}

  init(data: Data) throws {}

  func serialize() throws -> Data {
    throw SerializationFailed()
  }
}

/// A handler that fails the dialog a test does not exercise.
private let failingOpen: @Sendable (FileOpenRequest) async -> Result<[URL], any Error> = { _ in
  .failure(FileDialogUnavailableError())
}
private let failingSave: @Sendable (FileSaveRequest) async -> Result<URL, any Error> = { _ in
  .failure(FileDialogUnavailableError())
}

/// How many times a handler was asked, from any thread.
private final class AskCounter: Sendable {
  private let count = Mutex(0)

  var value: Int {
    count.withLock { $0 }
  }

  func increment() {
    count.withLock { $0 += 1 }
  }
}

/// A handler that counts its `save` calls and fails them.
private func countingSave(_ asks: AskCounter) -> FileDialogHandler {
  FileDialogHandler(
    open: failingOpen,
    save: { _ in
      asks.increment()
      return .failure(FileDialogUnavailableError())
    })
}

/// Mounts `view` with `handler` in its environment and asks it to present: the surface is dirty for its task to start.
@MainActor
private func present<V: View>(
  _ view: V, handler: FileDialogHandler, flag: PresentationFlag, graph: ViewGraph
)
  -> SurfaceID
{
  let surface = graph.addSurface(view.environment(\.fileDialogHandler, handler))
  flag.isPresented = true
  return surface
}

/// Mounts `view` with nothing put in its environment, so that it reads the default handler, and asks it to present.
@MainActor
private func presentWithDefaultHandler<V: View>(_ view: V, flag: PresentationFlag, graph: ViewGraph)
  -> SurfaceID
{
  let surface = graph.addSurface(view)
  flag.isPresented = true
  return surface
}

/// Lets the tasks that are to start run.
@MainActor
private func settle() async {
  for _ in 0..<20 { await Task.yield() }
}

// MARK: - Tests

@Suite struct FileDialogsTests {
  @Test func `the common types have their identifiers and extensions, and equal by identifier`() {
    #expect(
      UTType.plainText == UTType(identifier: "public.plain-text", preferredFilenameExtension: "txt")
    )
    #expect(UTType.json == UTType(identifier: "public.json"))
    #expect(Set([UTType.json, UTType(identifier: "public.json")]).count == 1)
    #expect(UTType(filenameExtension: "json") == .json)
    #expect(UTType(filenameExtension: ".JPG") == .jpeg)
    #expect(UTType(filenameExtension: " txt ") == .plainText)
    #expect(UTType(filenameExtension: "sqlite") == .sqlite)
    #expect(UTType(filenameExtension: "exe") == nil)
    #expect(UTType.utf8PlainText.preferredFilenameExtension == "txt")
    #expect(UTType.jpeg.preferredFilenameExtension == "jpg")
    #expect(UTType.sqlite.preferredFilenameExtension == "sqlite")
    #expect(UTType.pdf.preferredFilenameExtension == "pdf")
    #expect(UTType.png.preferredFilenameExtension == "png")
    #expect(UTType.folder.preferredFilenameExtension == nil)
    #expect(UTType.data.preferredFilenameExtension == nil)
  }

  @Test @MainActor func `the default handler fails both dialogs with FileDialogUnavailableError`()
    async
  {
    let handler = EnvironmentValues().fileDialogHandler
    let opened = await handler.open(FileOpenRequest(allowedContentTypes: [.json]))
    guard case .failure(let openError) = opened else {
      Issue.record("expected .failure, got \(opened)")
      return
    }
    #expect(openError is FileDialogUnavailableError)
    let saved = await handler.save(FileSaveRequest(contentType: .json, defaultFilename: "a.json"))
    guard case .failure(let saveError) = saved else {
      Issue.record("expected .failure, got \(saved)")
      return
    }
    #expect(saveError is FileDialogUnavailableError)
  }

  @Test @MainActor
  func
    `fileImporter asks the handler when isPresented turns true, then resets it and reports the files`()
    async
  {
    let file = URL(filePath: "/tmp/notes.json")
    let asked = Events<FileOpenRequest>()
    let handler = FileDialogHandler(
      open: { request in
        asked.yield(request)
        return .success([file])
      },
      save: failingSave)
    let completed = Events<Result<[URL], any Error>>()
    let flag = PresentationFlag()
    let graph = ViewGraph()
    let surface = present(
      ImporterHost(
        flag: flag, allowedContentTypes: [.json, .folder], allowsMultipleSelection: true,
        onCompletion: { completed.yield($0) }),
      handler: handler, flag: flag, graph: graph)
    #expect(graph.update() == [surface])

    let request = await asked.next()
    #expect(
      request
        == FileOpenRequest(allowedContentTypes: [.json, .folder], allowsMultipleSelection: true))
    guard case .success(let files)? = await completed.next() else {
      Issue.record("expected .success")
      return
    }
    #expect(files == [file])
    #expect(flag.isPresented == false)
  }

  @Test @MainActor
  func `fileImporter reports a dismissal as CancellationError and a failure of the handler as it`()
    async
  {
    for failure in [CancellationError(), FileDialogUnavailableError()] as [any Error] {
      let handler = FileDialogHandler(open: { _ in .failure(failure) }, save: failingSave)
      let completed = Events<Result<[URL], any Error>>()
      let flag = PresentationFlag()
      let graph = ViewGraph()
      let surface = present(
        ImporterHost(
          flag: flag, allowedContentTypes: [.json], onCompletion: { completed.yield($0) }),
        handler: handler, flag: flag, graph: graph)
      #expect(graph.update() == [surface])
      guard case .failure(let error)? = await completed.next() else {
        Issue.record("expected .failure")
        return
      }
      #expect(error is CancellationError == failure is CancellationError)
      #expect(error is FileDialogUnavailableError == failure is FileDialogUnavailableError)
      #expect(flag.isPresented == false)
    }
  }

  @Test @MainActor
  func
    `fileImporter with no handler in the environment fails with FileDialogUnavailableError, not by waiting`()
    async
  {
    let completed = Events<Result<[URL], any Error>>()
    let flag = PresentationFlag()
    let graph = ViewGraph()
    let surface = presentWithDefaultHandler(
      ImporterHost(flag: flag, allowedContentTypes: [.json], onCompletion: { completed.yield($0) }),
      flag: flag, graph: graph)
    #expect(graph.update() == [surface])
    guard case .failure(let error)? = await completed.next() else {
      Issue.record("expected .failure")
      return
    }
    #expect(error is FileDialogUnavailableError)
    #expect(flag.isPresented == false)
  }

  @Test @MainActor
  func `a second request to present while the dialog is open opens no second dialog`() async {
    let asked = Events<Void>()
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let asks = AskCounter()
    let file = URL(filePath: "/tmp/notes.json")
    let handler = FileDialogHandler(
      open: { _ in
        asks.increment()
        asked.yield(())
        for await _ in gate {}
        return .success([file])
      },
      save: failingSave)
    let completed = Events<Result<[URL], any Error>>()
    let flag = PresentationFlag()
    let graph = ViewGraph()
    let surface = present(
      ImporterHost(flag: flag, allowedContentTypes: [.json], onCompletion: { completed.yield($0) }),
      handler: handler, flag: flag, graph: graph)
    #expect(graph.update() == [surface])

    // The first dialog is open: the handler was asked and waits.
    _ = await asked.next()
    #expect(asks.value == 1)

    // isPresented turns false and true again while it is open, which restarts the task, not the dialog.
    flag.isPresented = false
    #expect(graph.update() == [surface])
    flag.isPresented = true
    #expect(graph.update() == [surface])
    await settle()
    #expect(asks.value == 1)

    // The dialog ends: one completion, and isPresented is false.
    release.finish()
    guard case .success(let files)? = await completed.next() else {
      Issue.record("expected .success")
      return
    }
    #expect(files == [file])
    #expect(asks.value == 1)
    #expect(flag.isPresented == false)
  }

  @Test @MainActor
  func
    `fileExporter serializes the document, writes it whole to the file chosen and reports the file`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let target = directory.appending(path: "notes.txt")
      let asked = Events<FileSaveRequest>()
      let handler = FileDialogHandler(
        open: failingOpen,
        save: { request in
          asked.yield(request)
          return .success(target)
        })
      let completed = Events<Result<URL, any Error>>()
      let flag = PresentationFlag()
      let graph = ViewGraph()
      let surface = present(
        ExporterHost(
          flag: flag, document: Note("greeting"), contentType: .plainText, defaultFilename: "notes",
          onCompletion: { completed.yield($0) }),
        handler: handler, flag: flag, graph: graph)
      #expect(graph.update() == [surface])

      let request = await asked.next()
      #expect(request == FileSaveRequest(contentType: .plainText, defaultFilename: "notes.txt"))
      guard case .success(let url)? = await completed.next() else {
        Issue.record("expected .success")
        return
      }
      #expect(url == target)
      let written = try String(contentsOf: target, encoding: .utf8)
      #expect(written == "greeting")
      #expect(flag.isPresented == false)
    }
  }

  @Test @MainActor
  func
    `fileExporter suggests Untitled and adds the type's extension, keeping a name that ends in it`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let target = directory.appending(path: "untitled.json")
      let asked = Events<FileSaveRequest>()
      let handler = FileDialogHandler(
        open: failingOpen,
        save: { request in
          asked.yield(request)
          return .success(target)
        })
      let completed = Events<Result<URL, any Error>>()
      let flag = PresentationFlag()
      let graph = ViewGraph()
      let first = present(
        ExporterHost(
          flag: flag, document: Note("{}"), contentType: .json, defaultFilename: nil,
          onCompletion: { completed.yield($0) }),
        handler: handler, flag: flag, graph: graph)
      #expect(graph.update() == [first])
      let request = await asked.next()
      #expect(request == FileSaveRequest(contentType: .json, defaultFilename: "Untitled.json"))
      _ = await completed.next()

      // The first view goes, so that the flag is the second one's alone to observe.
      graph.removeSurface(first)
      let second = present(
        ExporterHost(
          flag: flag, document: Note("{}"), contentType: .json, defaultFilename: "Report.JSON",
          onCompletion: { completed.yield($0) }),
        handler: handler, flag: flag, graph: graph)
      #expect(graph.update() == [second])
      let again = await asked.next()
      #expect(again == FileSaveRequest(contentType: .json, defaultFilename: "Report.JSON"))
      _ = await completed.next()
    }
  }

  @Test @MainActor
  func `fileExporter reports a document that cannot be serialized, asking no dialog`() async {
    let asks = AskCounter()
    let handler = countingSave(asks)
    let completed = Events<Result<URL, any Error>>()
    let flag = PresentationFlag()
    let graph = ViewGraph()
    let surface = present(
      ExporterHost(
        flag: flag, document: UnserializableDocument(), contentType: .data,
        onCompletion: { completed.yield($0) }),
      handler: handler, flag: flag, graph: graph)
    #expect(graph.update() == [surface])
    guard case .failure(let error)? = await completed.next() else {
      Issue.record("expected .failure")
      return
    }
    #expect(error is SerializationFailed)
    #expect(asks.value == 0)
    #expect(flag.isPresented == false)
  }

  @Test @MainActor
  func `fileExporter reports a file it cannot write, and a failure of the handler as it`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let unwritable = directory.appending(path: "missing/file.txt")
      let asked = Events<Void>()
      let handler = FileDialogHandler(
        open: failingOpen,
        save: { _ in
          asked.yield(())
          return .success(unwritable)
        })
      let completed = Events<Result<URL, any Error>>()
      let flag = PresentationFlag()
      let graph = ViewGraph()
      let first = present(
        ExporterHost(
          flag: flag, document: Note("greeting"), contentType: .plainText,
          onCompletion: { completed.yield($0) }),
        handler: handler, flag: flag, graph: graph)
      #expect(graph.update() == [first])
      _ = await asked.next()
      guard case .failure(let writeError)? = await completed.next() else {
        Issue.record("expected .failure")
        return
      }
      guard case .writeFailed(let url, let reason) = writeError as? FileExportError else {
        Issue.record("expected FileExportError.writeFailed, got \(writeError)")
        return
      }
      #expect(url == unwritable)
      #expect(!reason.isEmpty)
      #expect(flag.isPresented == false)

      // The first view goes, so that the flag is the second one's alone to observe.
      graph.removeSurface(first)
      let cancelled = Events<Result<URL, any Error>>()
      let cancelling = FileDialogHandler(
        open: failingOpen, save: { _ in .failure(CancellationError()) })
      let second = present(
        ExporterHost(
          flag: flag, document: Note("greeting"), contentType: .plainText,
          onCompletion: { cancelled.yield($0) }),
        handler: cancelling, flag: flag, graph: graph)
      #expect(graph.update() == [second])
      guard case .failure(let cancellation)? = await cancelled.next() else {
        Issue.record("expected .failure")
        return
      }
      #expect(cancellation is CancellationError)
      #expect(flag.isPresented == false)
    }
  }

  @Test @MainActor
  func `fileExporter presents nothing for a nil document, leaving isPresented as it is`() async {
    let asks = AskCounter()
    let handler = countingSave(asks)
    var completions = 0
    let flag = PresentationFlag()
    let graph = ViewGraph()
    let surface = present(
      ExporterHost<Note>(
        flag: flag, document: nil, contentType: .plainText,
        onCompletion: { _ in completions += 1 }),
      handler: handler, flag: flag, graph: graph)
    #expect(graph.update() == [surface])
    await settle()
    #expect(asks.value == 0)
    #expect(completions == 0)
    #expect(flag.isPresented == true)
  }
}
