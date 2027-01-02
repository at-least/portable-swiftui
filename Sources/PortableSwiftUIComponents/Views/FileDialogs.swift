public import Foundation
public import PortableSwiftUI

// MARK: - UTType

/// A type of file, as `UTType` of `UniformTypeIdentifiers` names one on Apple's systems, which Swift on Linux and
/// Windows has no module for: an `identifier` in reverse-DNS form, and the `preferredFilenameExtension` of a file of
/// the type where it has one. Two types are equal and hash alike whose identifiers are equal.
public struct UTType: Hashable, Sendable {
  public let identifier: String
  public let preferredFilenameExtension: String?

  public init(identifier: String, preferredFilenameExtension: String? = nil) {
    self.identifier = identifier
    self.preferredFilenameExtension = preferredFilenameExtension
  }

  /// The known type whose filename extension is `filenameExtension`, without its dot and in any case:
  /// `UTType(filenameExtension: "json")` is `.json` and `UTType(filenameExtension: ".JPG")` is `.jpeg`; `nil` where
  /// no known type has it.
  public init?(filenameExtension: String) {
    var fileExtension = filenameExtension.trimmingCharacters(in: .whitespaces).lowercased()
    if fileExtension.hasPrefix(".") { fileExtension.removeFirst() }
    guard let type = Self.typesByFilenameExtension[fileExtension] else { return nil }
    self = type
  }

  public static let plainText = UTType(
    identifier: "public.plain-text", preferredFilenameExtension: "txt")
  public static let utf8PlainText = UTType(
    identifier: "public.utf8-plain-text", preferredFilenameExtension: "txt")
  public static let json = UTType(identifier: "public.json", preferredFilenameExtension: "json")
  public static let data = UTType(identifier: "public.data")
  public static let folder = UTType(identifier: "public.directory")
  public static let image = UTType(identifier: "public.image")
  public static let png = UTType(identifier: "public.png", preferredFilenameExtension: "png")
  public static let jpeg = UTType(identifier: "public.jpeg", preferredFilenameExtension: "jpg")
  public static let audio = UTType(identifier: "public.audio")
  public static let movie = UTType(identifier: "public.movie")
  public static let pdf = UTType(identifier: "com.adobe.pdf", preferredFilenameExtension: "pdf")
  public static let database = UTType(identifier: "public.database")
  public static let sqlite = UTType(
    identifier: "org.sqlite.database", preferredFilenameExtension: "sqlite")

  /// The extensions a file of the type may have, as a dialog filters by them: `preferredFilenameExtension`, and those
  /// `init(filenameExtension:)` knows the type by; none for a type that is known by none and prefers none.
  package var allFilenameExtensions: [String] {
    var extensions = preferredFilenameExtension.map { [$0] } ?? []
    for entry in Self.filenameExtensions where entry.type == self {
      extensions += entry.extensions.filter { !extensions.contains($0) }
    }
    return extensions
  }

  /// The extensions `init(filenameExtension:)` knows each known type by; the first of a type is its
  /// `preferredFilenameExtension`, and a type without one is known by none.
  static let filenameExtensions: [(type: UTType, extensions: [String])] = [
    (.plainText, ["txt", "text"]),
    (.utf8PlainText, []),
    (.json, ["json"]),
    (.data, []),
    (.folder, []),
    (.image, []),
    (.png, ["png"]),
    (.jpeg, ["jpg", "jpeg"]),
    (.audio, []),
    (.movie, []),
    (.pdf, ["pdf"]),
    (.database, []),
    (.sqlite, ["sqlite"]),
  ]

  private static let typesByFilenameExtension: [String: UTType] = {
    var table: [String: UTType] = [:]
    for (type, extensions) in filenameExtensions {
      for fileExtension in extensions { table[fileExtension] = type }
    }
    return table
  }()

  public static func == (lhs: UTType, rhs: UTType) -> Bool {
    lhs.identifier == rhs.identifier
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(identifier)
  }
}

// MARK: - FileDocument

/// A document a `.fileExporter` writes to the file the save dialog chooses: the types a file of it is read as, and
/// its bytes.
public protocol FileDocument {
  /// The types a file of the document is read as.
  static var readableContentTypes: [UTType] { get }

  /// Reads a document from the bytes of a file.
  init(data: Data) throws

  /// The bytes the document is written to a file as.
  func serialize() throws -> Data
}

// MARK: - Handler

/// What a `.fileImporter` asks `FileDialogHandler.open`: the types of the files to choose, and whether several may
/// be chosen.
public struct FileOpenRequest: Sendable, Hashable {
  public var allowedContentTypes: [UTType]
  public var allowsMultipleSelection: Bool

  public init(allowedContentTypes: [UTType], allowsMultipleSelection: Bool = false) {
    self.allowedContentTypes = allowedContentTypes
    self.allowsMultipleSelection = allowsMultipleSelection
  }
}

/// What a `.fileExporter` asks `FileDialogHandler.save`: the type of the file to write, and the `defaultFilename` it
/// is suggested under, which ends in one of the type's extensions where the type has any.
public struct FileSaveRequest: Sendable, Hashable {
  public var contentType: UTType
  public var defaultFilename: String

  public init(contentType: UTType, defaultFilename: String) {
    self.contentType = contentType
    self.defaultFilename = defaultFilename
  }
}

/// The failure of the `FileDialogHandler` a view reads where none is put in its environment and no `App` launched it:
/// there is no platform dialog to present. `AppLauncher` puts the platform's handler in the environment of an `App`'s
/// windows; a test puts its own.
public struct FileDialogUnavailableError: Error, Hashable, Sendable, CustomStringConvertible {
  public init() {}

  public var description: String {
    "no file dialog handler is installed: launch the App, which puts the platform's in its windows' environment, or "
      + "put a FileDialogHandler there with .environment(\\.fileDialogHandler, …)"
  }
}

/// A failure of `.fileExporter` after the handler chose the file.
public enum FileExportError: Error, Hashable, Sendable, CustomStringConvertible {
  /// The file at `url` was not written: `reason` says why.
  case writeFailed(url: URL, reason: String)

  public var description: String {
    switch self {
    case .writeFailed(let url, let reason):
      "the file at \(url.path) was not written: \(reason)"
    }
  }
}

/// Presents the file dialogs of the platform for `.fileImporter` and `.fileExporter`: `open` returns the files chosen,
/// and `save` the file to write to, or a failure, which the modifiers hand to their `onCompletion`. A user who
/// dismisses the dialog is `CancellationError`.
public struct FileDialogHandler: Sendable {
  public var open: @Sendable (FileOpenRequest) async -> Result<[URL], any Error>
  public var save: @Sendable (FileSaveRequest) async -> Result<URL, any Error>

  public init(
    open: @escaping @Sendable (FileOpenRequest) async -> Result<[URL], any Error>,
    save: @escaping @Sendable (FileSaveRequest) async -> Result<URL, any Error>
  ) {
    self.open = open
    self.save = save
  }

  /// The handler a view reads where none is put in its environment: both dialogs fail with
  /// `FileDialogUnavailableError`, so that nothing waits for a dialog that is not there and nothing is chosen.
  public static let unavailable = FileDialogHandler(
    open: { _ in .failure(FileDialogUnavailableError()) },
    save: { _ in .failure(FileDialogUnavailableError()) })
}

@MainActor
private struct FileDialogHandlerKey: EnvironmentKey {
  static let defaultValue = FileDialogHandler.unavailable
}

extension EnvironmentValues {
  /// Presents the file dialogs of `.fileImporter` and `.fileExporter` in this subtree. Where nothing put one, both
  /// fail with `FileDialogUnavailableError`.
  public var fileDialogHandler: FileDialogHandler {
    get { self[FileDialogHandlerKey.self] }
    set { self[FileDialogHandlerKey.self] = newValue }
  }
}

// MARK: - Modifiers

/// Whether the dialog of a `.fileImporter` or a `.fileExporter` is open, and whether the view that presents it is gone,
/// kept in the `@State` of the modifier's node. A plain object, not observed state: a write of it changes nothing a view
/// shows, so the graph is not told.
///
/// The cancellation of the task that opened the dialog does not say that the view is gone: a change of `isPresented`
/// while the dialog is open cancels it too, and that dialog's result is still to be reported.
@MainActor
private final class FileDialogSlot {
  var isOpen = false
  var isUnmounted = false
}

/// What restarts the task of a dialog: whether one is asked for, and how many have ended, so that `onCompletion` asking
/// for the next one before the view has updated restarts it too.
private struct FileDialogTaskID: Equatable {
  var isRequested: Bool
  var ended: Int
}

/// The `.fileImporter` modifier: while its task runs, it asks the handler to open a dialog and reports what came of it.
@MainActor
struct FileImporterModifier: ViewModifier {
  var isPresented: Binding<Bool>
  var request: FileOpenRequest
  var onCompletion: @MainActor (Result<[URL], any Error>) -> Void

  @Environment(\.fileDialogHandler) private var handler: FileDialogHandler
  @State private var dialog = FileDialogSlot()
  @State private var ended = 0

  func body(content: Content) -> some View {
    let slot = dialog
    return content.task(id: FileDialogTaskID(isRequested: isPresented.wrappedValue, ended: ended)) {
      guard !Task.isCancelled, isPresented.wrappedValue, !slot.isOpen else { return }
      slot.isOpen = true
      let result = await handler.open(request)
      slot.isOpen = false
      guard !slot.isUnmounted else { return }
      isPresented.wrappedValue = false
      ended += 1
      onCompletion(result)
    }
    .onDisappear { slot.isUnmounted = true }
  }
}

/// The `.fileExporter` modifier: while its task runs, it serializes the document, asks the handler for the file to
/// write, writes the bytes to it and reports the file or the failure.
@MainActor
struct FileExporterModifier<Document: FileDocument>: ViewModifier {
  var isPresented: Binding<Bool>
  var document: Document?
  var contentType: UTType
  var defaultFilename: String?
  var onCompletion: @MainActor (Result<URL, any Error>) -> Void

  @Environment(\.fileDialogHandler) private var handler: FileDialogHandler
  @State private var dialog = FileDialogSlot()
  @State private var ended = 0

  func body(content: Content) -> some View {
    let slot = dialog
    let id = FileDialogTaskID(
      isRequested: isPresented.wrappedValue && document != nil, ended: ended)
    return content.task(id: id) {
      guard !Task.isCancelled, isPresented.wrappedValue, let document, !slot.isOpen else { return }
      slot.isOpen = true
      let request = FileSaveRequest(
        contentType: contentType, defaultFilename: Self.filename(defaultFilename, of: contentType))
      let data: Data
      do {
        data = try document.serialize()
      } catch {
        slot.isOpen = false
        finish(.failure(error))
        return
      }
      let result = await handler.save(request)
      slot.isOpen = false
      guard !slot.isUnmounted else { return }
      finish(
        result.flatMap { url in
          Result {
            try Self.write(data, to: url)
            return url
          }
        })
    }
    .onDisappear { slot.isUnmounted = true }
  }

  /// Sets `isPresented` to false and reports `outcome`, in that order, so that `onCompletion` may present again.
  private func finish(_ outcome: Result<URL, any Error>) {
    isPresented.wrappedValue = false
    ended += 1
    onCompletion(outcome)
  }

  /// `defaultFilename`, or "Untitled" where it is nil or empty, with the preferred extension of `contentType` added
  /// where the type has one and the name ends in none of the type's extensions.
  static func filename(_ defaultFilename: String?, of contentType: UTType) -> String {
    let name = defaultFilename.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled"
    guard let fileExtension = contentType.preferredFilenameExtension,
      !contentType.allFilenameExtensions.contains(where: {
        name.lowercased().hasSuffix(".\($0.lowercased())")
      })
    else { return name }
    return "\(name).\(fileExtension)"
  }

  /// Writes `data` whole to the file `url` stands for, a symbolic link staying one: to a file beside it that is renamed
  /// over it, so that it is either the file it was or the whole of the new one. What is not a regular file is refused.
  static func write(_ data: Data, to url: URL) throws {
    do {
      try data.write(to: regularFileTarget(of: url).url, options: .atomic)
    } catch {
      throw FileExportError.writeFailed(url: url, reason: "\(error)")
    }
  }
}

extension View {
  /// Presents the platform's open dialog while `isPresented` becomes true, for files of `allowedContentTypes`, several
  /// of them where `allowsMultipleSelection` is true; `.folder` among the types lets a folder be chosen. When the
  /// dialog ends, `isPresented` is set to false and `onCompletion` gets the files chosen, or a failure: `CancellationError`
  /// where the user dismissed the dialog, or what the handler failed with.
  ///
  /// The dialog is presented by `EnvironmentValues.fileDialogHandler`, the platform's in the windows of an `App`, and
  /// one that fails with `FileDialogUnavailableError` where nothing put one. While the dialog is open, another request
  /// to present is merged into it: one dialog opens and `onCompletion` runs once. Where the view is gone by the time
  /// the dialog ends, nothing is set and `onCompletion` does not run.
  public func fileImporter(
    isPresented: Binding<Bool>,
    allowedContentTypes: [UTType],
    allowsMultipleSelection: Bool = false,
    onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void
  ) -> some View {
    modifier(
      FileImporterModifier(
        isPresented: isPresented,
        request: FileOpenRequest(
          allowedContentTypes: allowedContentTypes, allowsMultipleSelection: allowsMultipleSelection
        ),
        onCompletion: onCompletion))
  }

  /// Presents the platform's save dialog while `isPresented` is true and `document` is not nil, suggesting
  /// `defaultFilename`, or "Untitled", with the extension of `contentType` where it has one. The document is
  /// serialized before the dialog opens; when the dialog ends, the bytes are written whole to the file chosen,
  /// `isPresented` is set to false and `onCompletion` gets the file, or a failure: the serialization's, the handler's
  /// (`CancellationError` where the user dismissed the dialog), or `FileExportError.writeFailed`. Where `document` is
  /// nil nothing is presented, though `isPresented` is true.
  ///
  /// The dialog is presented by `EnvironmentValues.fileDialogHandler`, the platform's in the windows of an `App`, and
  /// one that fails with `FileDialogUnavailableError` where nothing put one. While the dialog is open, another request
  /// to present is merged into it: one dialog opens and `onCompletion` runs once. Where the view is gone by the time
  /// the dialog ends, nothing is written or set and `onCompletion` does not run.
  public func fileExporter<D: FileDocument>(
    isPresented: Binding<Bool>,
    document: D?,
    contentType: UTType,
    defaultFilename: String? = nil,
    onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void
  ) -> some View {
    modifier(
      FileExporterModifier(
        isPresented: isPresented, document: document, contentType: contentType,
        defaultFilename: defaultFilename, onCompletion: onCompletion))
  }
}
