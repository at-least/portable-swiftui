import Foundation

#if os(Linux)
  import Glibc
  import Synchronization
#elseif os(Windows)
  import CWin32Support
#endif

/// A file-type filter presented by a native open or save dialog.
public struct FileTypeFilter: Hashable, Sendable {
  /// Human-readable name displayed for this filter (for example, `"Images"`).
  public var label: String
  /// File extensions accepted by this filter (for example, `["png", "jpg"]`).
  /// Leading `"*."` or `"."` prefixes are normalized when building portal requests.
  public var extensions: [String]

  public init(label: String, extensions: [String]) {
    self.label = label
    self.extensions = extensions
  }
}

/// Configuration for presenting an open-file or directory-chooser dialog.
public struct OpenPanelOptions: Hashable, Sendable {
  public var title: String?
  public var defaultDirectory: String?
  public var allowsMultipleSelection: Bool
  public var canChooseDirectories: Bool
  public var filters: [FileTypeFilter]

  public init(
    title: String? = nil,
    defaultDirectory: String? = nil,
    allowsMultipleSelection: Bool = false,
    canChooseDirectories: Bool = false,
    filters: [FileTypeFilter] = []
  ) {
    self.title = title
    self.defaultDirectory = defaultDirectory
    self.allowsMultipleSelection = allowsMultipleSelection
    self.canChooseDirectories = canChooseDirectories
    self.filters = filters
  }
}

/// Configuration for presenting a save-file dialog.
public struct SavePanelOptions: Hashable, Sendable {
  public var title: String?
  public var defaultDirectory: String?
  public var suggestedFileName: String?
  public var filters: [FileTypeFilter]

  public init(
    title: String? = nil,
    defaultDirectory: String? = nil,
    suggestedFileName: String? = nil,
    filters: [FileTypeFilter] = []
  ) {
    self.title = title
    self.defaultDirectory = defaultDirectory
    self.suggestedFileName = suggestedFileName
    self.filters = filters
  }
}

/// Outcome of an open or save dialog interaction.
public enum FileDialogResult: Hashable, Sendable {
  case selected([String])
  case cancelled
}

/// Errors reported when invoking or decoding a platform file dialog.
public enum FileDialogError: Error, Equatable, Sendable, CustomStringConvertible {
  case portalUnavailable(reason: String)
  case invalidResponse(String)
  case unsupportedPlatform
  case executionFailed(status: Int32, stderr: String)

  public var description: String {
    switch self {
    case .portalUnavailable(let reason):
      return "Desktop file dialog portal is unavailable: \(reason)"
    case .invalidResponse(let detail):
      return "Invalid response from desktop file dialog portal: \(detail)"
    case .unsupportedPlatform:
      return "Native file dialogs are not yet implemented for this operating system."
    case .executionFailed(let status, let stderr):
      let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
      if detail.isEmpty {
        return "Desktop file dialog command exited with status \(status)."
      }
      return "Desktop file dialog command exited with status \(status): \(detail)"
    }
  }
}

/// Pure-value representation of an `org.freedesktop.portal.FileChooser` D-Bus invocation.
public struct PortalFileChooserRequest: Hashable, Sendable {
  public enum Kind: String, Hashable, Sendable {
    case openFile = "OpenFile"
    case saveFile = "SaveFile"
  }

  public var kind: Kind
  public var destination: String
  public var objectPath: String
  public var interface: String
  public var parentWindow: String
  public var title: String
  public var handleToken: String
  public var optionsGVariant: String

  public init(
    kind: Kind,
    destination: String = PortalFileChooserProtocol.destination,
    objectPath: String = PortalFileChooserProtocol.objectPath,
    interface: String = PortalFileChooserProtocol.interface,
    parentWindow: String = "",
    title: String = "",
    handleToken: String = PortalFileChooserProtocol.defaultHandleToken,
    optionsGVariant: String
  ) {
    self.kind = kind
    self.destination = destination
    self.objectPath = objectPath
    self.interface = interface
    self.parentWindow = parentWindow
    self.title = title
    self.handleToken = handleToken
    self.optionsGVariant = optionsGVariant
  }
}

/// Pure-Swift request builder and response parser for `xdg-desktop-portal`
/// (`org.freedesktop.portal.FileChooser`).
public enum PortalFileChooserProtocol: Sendable {
  public static let destination = "org.freedesktop.portal.Desktop"
  public static let objectPath = "/org/freedesktop/portal/desktop"
  public static let interface = "org.freedesktop.portal.FileChooser"
  public static let requestInterface = "org.freedesktop.portal.Request"
  public static let responseSignal = "Response"
  public static let defaultHandleToken = "swiftoneui_request"

  /// Hard byte limit for a single parsed portal response payload (1 MiB).
  public static let maxResponsePayloadBytes = 1024 * 1024
  private static let maxNestingDepth = 32

  /// Builds a deterministic `OpenFile` request for `org.freedesktop.portal.FileChooser`.
  public static func buildOpenRequest(
    _ options: OpenPanelOptions,
    parentWindow: String = "",
    handleToken: String = defaultHandleToken
  ) -> PortalFileChooserRequest {
    let token = sanitizeHandleToken(handleToken)
    return PortalFileChooserRequest(
      kind: .openFile,
      parentWindow: parentWindow,
      title: options.title ?? "",
      handleToken: token,
      optionsGVariant: buildOpenOptionsGVariant(options, handleToken: token)
    )
  }

  /// Builds a deterministic `SaveFile` request for `org.freedesktop.portal.FileChooser`.
  public static func buildSaveRequest(
    _ options: SavePanelOptions,
    parentWindow: String = "",
    handleToken: String = defaultHandleToken
  ) -> PortalFileChooserRequest {
    let token = sanitizeHandleToken(handleToken)
    return PortalFileChooserRequest(
      kind: .saveFile,
      parentWindow: parentWindow,
      title: options.title ?? "",
      handleToken: token,
      optionsGVariant: buildSaveOptionsGVariant(options, handleToken: token)
    )
  }

  /// Builds a deterministic, alphabetically sorted GVariant `a{sv}` options dictionary for `OpenFile`.
  public static func buildOpenOptionsGVariant(
    _ options: OpenPanelOptions,
    handleToken: String? = nil
  ) -> String {
    var entries: [(key: String, value: String)] = []
    if let dir = options.defaultDirectory, !dir.isEmpty {
      entries.append(("current_folder", "<\(encodeByteArrayGVariant(dir))>"))
    }
    entries.append(("directory", options.canChooseDirectories ? "<true>" : "<false>"))
    if let encodedFilters = encodeFiltersGVariant(options.filters) {
      entries.append(("filters", "<\(encodedFilters)>"))
    }
    if let token = handleToken, !token.isEmpty {
      let safeToken = sanitizeHandleToken(token)
      entries.append(("handle_token", "<'\(escapeGVariantString(safeToken))'>"))
    }
    entries.append(("multiple", options.allowsMultipleSelection ? "<true>" : "<false>"))
    if let title = options.title, !title.isEmpty {
      entries.append(("title", "<'\(escapeGVariantString(title))'>"))
    }
    return formatDictionary(entries)
  }

  /// Builds a deterministic, alphabetically sorted GVariant `a{sv}` options dictionary for `SaveFile`.
  public static func buildSaveOptionsGVariant(
    _ options: SavePanelOptions,
    handleToken: String? = nil
  ) -> String {
    var entries: [(key: String, value: String)] = []
    if let dir = options.defaultDirectory, !dir.isEmpty {
      entries.append(("current_folder", "<\(encodeByteArrayGVariant(dir))>"))
    }
    if let name = options.suggestedFileName, !name.isEmpty {
      entries.append(("current_name", "<'\(escapeGVariantString(name))'>"))
    }
    if let encodedFilters = encodeFiltersGVariant(options.filters) {
      entries.append(("filters", "<\(encodedFilters)>"))
    }
    if let token = handleToken, !token.isEmpty {
      let safeToken = sanitizeHandleToken(token)
      entries.append(("handle_token", "<'\(escapeGVariantString(safeToken))'>"))
    }
    if let title = options.title, !title.isEmpty {
      entries.append(("title", "<'\(escapeGVariantString(title))'>"))
    }
    return formatDictionary(entries)
  }

  /// Restricts a portal `handle_token` to D-Bus-valid `[A-Za-z0-9_]` characters.
  public static func sanitizeHandleToken(_ raw: String) -> String {
    let filtered = raw.unicodeScalars.filter { scalar in
      (scalar.value >= 0x41 && scalar.value <= 0x5A)
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        || (scalar.value >= 0x30 && scalar.value <= 0x39)
        || scalar.value == 0x5F
    }
    if filtered.isEmpty {
      return defaultHandleToken
    }
    var result = String(String.UnicodeScalarView(filtered))
    if let first = result.unicodeScalars.first, first.value >= 0x30 && first.value <= 0x39 {
      result = "t_" + result
    }
    return result
  }

  /// Escapes a string for placement inside single-quoted GVariant string literals.
  public static func escapeGVariantString(_ value: String) -> String {
    var output = ""
    output.reserveCapacity(value.count)
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\\":
        output += "\\\\"
      case "'":
        output += "\\'"
      case "\n":
        output += "\\n"
      case "\r":
        output += "\\r"
      case "\t":
        output += "\\t"
      default:
        if scalar.value < 0x20 || scalar.value == 0x7F {
          output += "\\x" + hexByte(UInt8(scalar.value))
        } else {
          output.unicodeScalars.append(scalar)
        }
      }
    }
    return output
  }

  /// Encodes a filesystem path as a single-NUL-terminated GVariant byte array (`ay`).
  /// Uses explicit `[byte 0xNN, ..., 0x00]` syntax so GLib always produces exactly one trailing NUL
  /// for both ASCII and UTF-8 paths.
  public static func encodeByteArrayGVariant(_ path: String) -> String {
    let bytes = path.utf8.filter { $0 != 0 } + [0x00]
    let formatted = bytes.map { "0x" + hexByte($0) }.joined(separator: ", ")
    return "[byte \(formatted)]"
  }

  /// Encodes file filters as GVariant `a(sa(us))` glob tuples (`uint32 0`).
  /// Returns `nil` when no filter contains a valid extension pattern.
  public static func encodeFiltersGVariant(_ filters: [FileTypeFilter]) -> String? {
    var encodedFilters: [String] = []
    for filter in filters {
      var patterns: [String] = []
      for raw in filter.extensions {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { continue }
        let glob: String
        if trimmed == "*" {
          glob = "*"
        } else if trimmed.hasPrefix("*.") {
          let suffix = String(trimmed.dropFirst(2))
          guard !suffix.isEmpty else { continue }
          glob = "*.\(suffix)"
        } else if trimmed.hasPrefix(".") {
          let suffix = String(trimmed.dropFirst(1))
          guard !suffix.isEmpty else { continue }
          glob = "*.\(suffix)"
        } else {
          glob = "*.\(trimmed)"
        }
        patterns.append("(uint32 0, '\(escapeGVariantString(glob))')")
      }
      guard !patterns.isEmpty else { continue }
      let label = escapeGVariantString(filter.label)
      encodedFilters.append("('\(label)', [\(patterns.joined(separator: ", "))])")
    }
    guard !encodedFilters.isEmpty else { return nil }
    return "[\(encodedFilters.joined(separator: ", "))]"
  }

  /// Parses the request object path returned by `gdbus call ... OpenFile|SaveFile`.
  public static func parseRequestObjectPath(fromCallOutput output: String) throws(FileDialogError)
    -> String
  {
    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw .invalidResponse("Empty output from portal method call.")
    }
    var cursor = GVariantCursor(Array(trimmed.utf8), maxDepth: maxNestingDepth)
    cursor.skipWhitespace()
    guard cursor.consumeByte(UInt8(ascii: "(")) else {
      throw .invalidResponse("Expected tuple '(objectpath ...)' in portal call output.")
    }
    cursor.skipWhitespace()
    cursor.consumeTypePrefix("objectpath")
    cursor.skipWhitespace()
    let path = try cursor.parseString()
    cursor.skipWhitespace()
    _ = cursor.consumeByte(UInt8(ascii: ","))
    cursor.skipWhitespace()
    guard cursor.consumeByte(UInt8(ascii: ")")) else {
      throw .invalidResponse("Unclosed tuple in portal call output.")
    }
    cursor.skipWhitespace()
    guard cursor.isAtEnd else {
      throw .invalidResponse("Unexpected trailing text in portal call output.")
    }
    guard isValidObjectPath(path) else {
      throw .invalidResponse("Portal returned invalid D-Bus object path '\(path)'.")
    }
    return path
  }

  /// Parses an `org.freedesktop.portal.Request::Response` signal payload (either raw
  /// `(uint32 N, {...})` or a full `gdbus monitor` line containing
  /// `org.freedesktop.portal.Request.Response (...)`).
  public static func parseResponsePayload(_ payload: String) throws(FileDialogError)
    -> FileDialogResult
  {
    guard payload.utf8.count <= maxResponsePayloadBytes else {
      throw .invalidResponse(
        "Portal response exceeds maximum allowed size of \(maxResponsePayloadBytes) bytes.")
    }
    var body = payload.trimmingCharacters(in: .whitespacesAndNewlines)
    let signalMarker = "\(requestInterface).\(responseSignal)"
    if let range = body.range(of: signalMarker) {
      body = body[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard !body.isEmpty else {
      throw .invalidResponse("Empty portal Response payload.")
    }

    var cursor = GVariantCursor(Array(body.utf8), maxDepth: maxNestingDepth)
    cursor.skipWhitespace()
    guard cursor.consumeByte(UInt8(ascii: "(")) else {
      throw .invalidResponse("Expected '(' at start of portal Response tuple.")
    }
    cursor.skipWhitespace()
    cursor.consumeTypePrefix("uint32")
    cursor.skipWhitespace()
    let code = try cursor.parseUInt32()
    cursor.skipWhitespace()
    guard cursor.consumeByte(UInt8(ascii: ",")) else {
      throw .invalidResponse("Expected ',' between Response code and results dictionary.")
    }
    cursor.skipWhitespace()
    let uris = try cursor.parseResultsDictionaryExtractingURIs()
    cursor.skipWhitespace()
    guard cursor.consumeByte(UInt8(ascii: ")")) else {
      throw .invalidResponse("Expected ')' at end of portal Response tuple.")
    }
    cursor.skipWhitespace()
    guard cursor.isAtEnd else {
      throw .invalidResponse("Unexpected trailing text after portal Response tuple.")
    }

    switch code {
    case 0:
      guard let uris else {
        throw .invalidResponse("Missing 'uris' entry in successful portal Response dictionary.")
      }
      var paths: [String] = []
      paths.reserveCapacity(uris.count)
      for uri in uris {
        paths.append(try decodeFileURI(uri))
      }
      return .selected(paths)
    case 1, 2:
      return .cancelled
    default:
      throw .invalidResponse(
        "Unknown portal Response code \(code); expected 0 (selected), 1 (cancelled), or 2 (ended).")
    }
  }

  /// Decodes a local `file://` URI into an absolute UTF-8 filesystem path.
  /// Rejects non-`file://` schemes, remote hosts, malformed percent-encoding, embedded NUL bytes,
  /// and invalid UTF-8 sequences.
  public static func decodeFileURI(_ uri: String) throws(FileDialogError) -> String {
    let prefix = "file://"
    guard uri.hasPrefix(prefix) else {
      throw .invalidResponse("Unsupported URI '\(uri)'; expected a 'file:///' URI.")
    }
    let afterScheme = uri.dropFirst(prefix.count)
    let rawPath: Substring
    if afterScheme.hasPrefix("/") {
      rawPath = afterScheme
    } else if afterScheme.hasPrefix("localhost/") {
      rawPath = afterScheme.dropFirst("localhost".count)
    } else {
      throw .invalidResponse(
        "Unsupported host in URI '\(uri)'; only local 'file:///' and 'file://localhost/' URIs are accepted."
      )
    }

    let utf8 = Array(rawPath.utf8)
    var decoded: [UInt8] = []
    decoded.reserveCapacity(utf8.count)
    var index = 0
    while index < utf8.count {
      let byte = utf8[index]
      if byte == UInt8(ascii: "%") {
        guard index + 2 < utf8.count,
          let high = hexValue(utf8[index + 1]),
          let low = hexValue(utf8[index + 2])
        else {
          throw .invalidResponse("Malformed percent-encoding in file URI '\(uri)'.")
        }
        let value = (high << 4) | low
        guard value != 0 else {
          throw .invalidResponse("File URI '\(uri)' contains an embedded NUL byte.")
        }
        decoded.append(value)
        index += 3
      } else {
        guard byte != 0 else {
          throw .invalidResponse("File URI '\(uri)' contains an embedded NUL byte.")
        }
        decoded.append(byte)
        index += 1
      }
    }

    guard let path = String(bytes: decoded, encoding: .utf8) else {
      throw .invalidResponse("File URI '\(uri)' does not decode to valid UTF-8.")
    }
    return path
  }

  static func isPortalUnavailableMessage(_ stderr: String) -> Bool {
    let lower = stderr.lowercased()
    let markers = [
      "serviceunknown",
      "namehasnoowner",
      "not provided by any .service files",
      "could not connect",
      "failed to execute child process",
      "cannot autolaunch d-bus",
      "connection refused",
      "unknowninterface",
      "unknownobject",
      "unknownmethod",
    ]
    return markers.contains { lower.contains($0) }
  }

  private static func formatDictionary(_ entries: [(key: String, value: String)]) -> String {
    let sorted = entries.sorted { $0.key < $1.key }
    if sorted.isEmpty {
      return "@a{sv} {}"
    }
    let formatted = sorted.map { "'\(escapeGVariantString($0.key))': \($0.value)" }
    return "{\(formatted.joined(separator: ", "))}"
  }

  private static func isValidObjectPath(_ path: String) -> Bool {
    guard path.hasPrefix("/") else { return false }
    if path == "/" { return true }
    guard !path.hasSuffix("/") else { return false }
    var previousWasSlash = false
    for byte in path.utf8 {
      let isValidChar =
        (byte >= 0x41 && byte <= 0x5A)
        || (byte >= 0x61 && byte <= 0x7A)
        || (byte >= 0x30 && byte <= 0x39)
        || byte == 0x5F
        || byte == 0x2F
      guard isValidChar else { return false }
      let isSlash = byte == 0x2F
      if isSlash && previousWasSlash { return false }
      previousWasSlash = isSlash
    }
    return true
  }

  private static func hexByte(_ byte: UInt8) -> String {
    let digits = Array("0123456789abcdef".utf8)
    let high = digits[Int(byte >> 4)]
    let low = digits[Int(byte & 0x0F)]
    return String(decoding: [high, low], as: UTF8.self)
  }

  private static func hexValue(_ byte: UInt8) -> UInt8? {
    if byte >= 0x30 && byte <= 0x39 { return byte - 0x30 }
    if byte >= 0x41 && byte <= 0x46 { return byte - 0x41 + 10 }
    if byte >= 0x61 && byte <= 0x66 { return byte - 0x61 + 10 }
    return nil
  }
}

/// Strategy for executing an `org.freedesktop.portal.FileChooser` request.
package protocol FileDialogPortalRunner: Sendable {
  func run(_ request: PortalFileChooserRequest) async throws -> FileDialogResult
}

/// Platform entry points for presenting native open and save file dialogs.
public enum FileDialog: Sendable {
  /// Presents a native open-file or directory-selection dialog.
  public static func open(
    _ options: OpenPanelOptions = OpenPanelOptions()
  ) async throws -> FileDialogResult {
    #if os(Windows)
      return try await Win32FileDialog.open(options)
    #else
      return try await open(options, runner: makeSystemRunner())
    #endif
  }

  /// Presents a native save-file dialog.
  public static func save(
    _ options: SavePanelOptions = SavePanelOptions()
  ) async throws -> FileDialogResult {
    #if os(Windows)
      return try await Win32FileDialog.save(options)
    #else
      return try await save(options, runner: makeSystemRunner())
    #endif
  }

  package static func open(
    _ options: OpenPanelOptions,
    runner: any FileDialogPortalRunner
  ) async throws -> FileDialogResult {
    let token = makeRequestToken()
    let request = PortalFileChooserProtocol.buildOpenRequest(options, handleToken: token)
    return try await runner.run(request)
  }

  package static func save(
    _ options: SavePanelOptions,
    runner: any FileDialogPortalRunner
  ) async throws -> FileDialogResult {
    let token = makeRequestToken()
    let request = PortalFileChooserProtocol.buildSaveRequest(options, handleToken: token)
    return try await runner.run(request)
  }

  package static func makeSystemRunner(
    environment: [String: String] = platformProcessEnvironment(),
    gdbusPath: String? = nil,
    callTimeout: Duration = .seconds(10),
    responseTimeout: Duration = .seconds(300),
    maxOutputBytes: Int = PortalFileChooserProtocol.maxResponsePayloadBytes,
    maxStderrBytes: Int = 64 * 1024
  ) -> any FileDialogPortalRunner {
    #if os(Linux)
      return GDBusPortalRunner(
        environment: environment,
        gdbusPath: gdbusPath,
        callTimeout: callTimeout,
        responseTimeout: responseTimeout,
        maxOutputBytes: maxOutputBytes,
        maxStderrBytes: maxStderrBytes
      )
    #else
      return UnsupportedPlatformRunner()
    #endif
  }

  private static func makeRequestToken() -> String {
    let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    return PortalFileChooserProtocol.sanitizeHandleToken("swiftoneui_\(raw)")
  }
}

private struct UnsupportedPlatformRunner: FileDialogPortalRunner {
  func run(_ request: PortalFileChooserRequest) async throws -> FileDialogResult {
    throw FileDialogError.unsupportedPlatform
  }
}

// MARK: - Minimal GVariant parser

private struct GVariantCursor {
  private let bytes: [UInt8]
  private var index: Int = 0
  private let maxDepth: Int

  init(_ bytes: [UInt8], maxDepth: Int) {
    self.bytes = bytes
    self.maxDepth = maxDepth
  }

  var isAtEnd: Bool { index >= bytes.count }

  mutating func skipWhitespace() {
    while index < bytes.count {
      let byte = bytes[index]
      guard byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D else {
        break
      }
      index += 1
    }
  }

  mutating func consumeByte(_ expected: UInt8) -> Bool {
    guard index < bytes.count, bytes[index] == expected else { return false }
    index += 1
    return true
  }

  mutating func consumeTypePrefix(_ word: String) {
    let saved = index
    let wordBytes = Array(word.utf8)
    guard index + wordBytes.count <= bytes.count else { return }
    for offset in 0..<wordBytes.count where bytes[index + offset] != wordBytes[offset] {
      return
    }
    let after = index + wordBytes.count
    if after < bytes.count && isWhitespace(bytes[after]) {
      index = after
    } else {
      index = saved
    }
  }

  mutating func parseUInt32() throws(FileDialogError) -> UInt32 {
    let start = index
    while index < bytes.count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
      index += 1
    }
    guard index > start else {
      throw .invalidResponse("Expected unsigned integer Response code.")
    }
    let text = String(decoding: bytes[start..<index], as: UTF8.self)
    guard let value = UInt32(text) else {
      throw .invalidResponse("Response code '\(text)' is out of range for uint32.")
    }
    return value
  }

  mutating func parseString() throws(FileDialogError) -> String {
    guard index < bytes.count else {
      throw .invalidResponse("Unexpected end of input while expecting string literal.")
    }
    let quote = bytes[index]
    guard quote == UInt8(ascii: "'") || quote == UInt8(ascii: "\"") else {
      throw .invalidResponse("Expected string literal in portal Response.")
    }
    index += 1
    var decoded: [UInt8] = []
    while index < bytes.count {
      let byte = bytes[index]
      index += 1
      if byte == quote {
        guard let result = String(bytes: decoded, encoding: .utf8) else {
          throw .invalidResponse("String literal in portal Response is not valid UTF-8.")
        }
        return result
      }
      if byte == UInt8(ascii: "\\") {
        guard index < bytes.count else {
          throw .invalidResponse("Trailing backslash in string literal.")
        }
        let esc = bytes[index]
        index += 1
        switch esc {
        case UInt8(ascii: "\\"), UInt8(ascii: "'"), UInt8(ascii: "\""):
          decoded.append(esc)
        case UInt8(ascii: "n"):
          decoded.append(0x0A)
        case UInt8(ascii: "r"):
          decoded.append(0x0D)
        case UInt8(ascii: "t"):
          decoded.append(0x09)
        case UInt8(ascii: "0"):
          decoded.append(0x00)
        case UInt8(ascii: "x"):
          let value = try parseFixedHex(count: 2)
          decoded.append(UInt8(truncatingIfNeeded: value))
        case UInt8(ascii: "u"):
          let value = try parseFixedHex(count: 4)
          try appendScalar(value, into: &decoded)
        case UInt8(ascii: "U"):
          let value = try parseFixedHex(count: 8)
          try appendScalar(value, into: &decoded)
        default:
          throw .invalidResponse("Unsupported escape sequence in portal Response string.")
        }
      } else {
        decoded.append(byte)
      }
    }
    throw .invalidResponse("Unterminated string literal in portal Response.")
  }

  mutating func parseResultsDictionaryExtractingURIs() throws(FileDialogError) -> [String]? {
    consumeTypePrefix("@a{sv}")
    skipWhitespace()
    guard consumeByte(UInt8(ascii: "{")) else {
      throw .invalidResponse("Expected '{' at start of portal Response results dictionary.")
    }
    skipWhitespace()
    if consumeByte(UInt8(ascii: "}")) {
      return nil
    }

    var uris: [String]?
    while true {
      skipWhitespace()
      let key = try parseString()
      skipWhitespace()
      guard consumeByte(UInt8(ascii: ":")) else {
        throw .invalidResponse("Expected ':' after dictionary key '\(key)' in portal Response.")
      }
      skipWhitespace()
      if key == "uris" {
        uris = try parseURIListVariant()
      } else {
        try skipValue(depth: 1)
      }
      skipWhitespace()
      if consumeByte(UInt8(ascii: ",")) {
        skipWhitespace()
        if consumeByte(UInt8(ascii: "}")) {
          break
        }
        continue
      }
      guard consumeByte(UInt8(ascii: "}")) else {
        throw .invalidResponse("Expected ',' or '}' in portal Response results dictionary.")
      }
      break
    }
    return uris
  }

  private mutating func parseURIListVariant() throws(FileDialogError) -> [String] {
    let wrapped = consumeByte(UInt8(ascii: "<"))
    skipWhitespace()
    consumeTypePrefix("@as")
    skipWhitespace()
    guard consumeByte(UInt8(ascii: "[")) else {
      throw .invalidResponse("Expected string array '[' for 'uris' in portal Response.")
    }
    skipWhitespace()
    var list: [String] = []
    if !consumeByte(UInt8(ascii: "]")) {
      while true {
        skipWhitespace()
        list.append(try parseString())
        skipWhitespace()
        if consumeByte(UInt8(ascii: ",")) {
          skipWhitespace()
          if consumeByte(UInt8(ascii: "]")) {
            break
          }
          continue
        }
        guard consumeByte(UInt8(ascii: "]")) else {
          throw .invalidResponse("Expected ',' or ']' in 'uris' array of portal Response.")
        }
        break
      }
    }
    if wrapped {
      skipWhitespace()
      guard consumeByte(UInt8(ascii: ">")) else {
        throw .invalidResponse("Expected '>' closing 'uris' variant in portal Response.")
      }
    }
    return list
  }

  private mutating func skipValue(depth: Int) throws(FileDialogError) {
    guard depth <= maxDepth else {
      throw .invalidResponse("Portal Response nesting exceeds maximum depth of \(maxDepth).")
    }
    skipWhitespace()
    guard index < bytes.count else {
      throw .invalidResponse("Unexpected end of input in portal Response dictionary value.")
    }
    let byte = bytes[index]
    switch byte {
    case UInt8(ascii: "'"), UInt8(ascii: "\""):
      _ = try parseString()
    case UInt8(ascii: "<"):
      try skipDelimited(open: "<", close: ">", depth: depth + 1)
    case UInt8(ascii: "("):
      try skipDelimited(open: "(", close: ")", depth: depth + 1)
    case UInt8(ascii: "["):
      try skipDelimited(open: "[", close: "]", depth: depth + 1)
    case UInt8(ascii: "{"):
      try skipDelimited(open: "{", close: "}", depth: depth + 1)
    default:
      while index < bytes.count {
        let current = bytes[index]
        if current == UInt8(ascii: ",")
          || current == UInt8(ascii: "}")
          || current == UInt8(ascii: ")")
          || current == UInt8(ascii: "]")
          || current == UInt8(ascii: ">")
        {
          break
        }
        if current == UInt8(ascii: "'")
          || current == UInt8(ascii: "\"")
          || current == UInt8(ascii: "<")
          || current == UInt8(ascii: "(")
          || current == UInt8(ascii: "[")
          || current == UInt8(ascii: "{")
        {
          try skipValue(depth: depth + 1)
        } else {
          index += 1
        }
      }
    }
  }

  private mutating func skipDelimited(open: Character, close: Character, depth: Int)
    throws(FileDialogError)
  {
    guard depth <= maxDepth else {
      throw .invalidResponse("Portal Response nesting exceeds maximum depth of \(maxDepth).")
    }
    let openByte = open.asciiValue ?? 0
    let closeByte = close.asciiValue ?? 0
    guard consumeByte(openByte) else {
      throw .invalidResponse("Expected '\(open)' while skipping portal Response value.")
    }
    while index < bytes.count {
      let current = bytes[index]
      if current == closeByte {
        index += 1
        return
      }
      if current == UInt8(ascii: "'") || current == UInt8(ascii: "\"") {
        _ = try parseString()
      } else if current == UInt8(ascii: "<") {
        try skipDelimited(open: "<", close: ">", depth: depth + 1)
      } else if current == UInt8(ascii: "(") {
        try skipDelimited(open: "(", close: ")", depth: depth + 1)
      } else if current == UInt8(ascii: "[") {
        try skipDelimited(open: "[", close: "]", depth: depth + 1)
      } else if current == UInt8(ascii: "{") {
        try skipDelimited(open: "{", close: "}", depth: depth + 1)
      } else {
        index += 1
      }
    }
    throw .invalidResponse("Unclosed '\(open)' in portal Response value.")
  }

  private mutating func parseFixedHex(count: Int) throws(FileDialogError) -> UInt32 {
    guard index + count <= bytes.count else {
      throw .invalidResponse("Incomplete hex escape in portal Response string.")
    }
    var value: UInt32 = 0
    for _ in 0..<count {
      let byte = bytes[index]
      index += 1
      let digit: UInt32
      if byte >= 0x30 && byte <= 0x39 {
        digit = UInt32(byte - 0x30)
      } else if byte >= 0x41 && byte <= 0x46 {
        digit = UInt32(byte - 0x41 + 10)
      } else if byte >= 0x61 && byte <= 0x66 {
        digit = UInt32(byte - 0x61 + 10)
      } else {
        throw .invalidResponse("Invalid hex escape digit in portal Response string.")
      }
      value = (value << 4) | digit
    }
    return value
  }

  private func appendScalar(_ codePoint: UInt32, into buffer: inout [UInt8]) throws(FileDialogError)
  {
    guard let scalar = Unicode.Scalar(codePoint) else {
      throw .invalidResponse("Invalid Unicode scalar escape in portal Response string.")
    }
    buffer.append(contentsOf: String(scalar).utf8)
  }

  private func isWhitespace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
  }
}

// MARK: - Linux xdg-desktop-portal runner

#if os(Linux)
  private struct GDBusPortalRunner: FileDialogPortalRunner {
    let environment: [String: String]
    let gdbusPath: String?
    let callTimeout: Duration
    let responseTimeout: Duration
    let maxOutputBytes: Int
    let maxStderrBytes: Int

    func run(_ request: PortalFileChooserRequest) async throws -> FileDialogResult {
      guard let busAddress = environment["DBUS_SESSION_BUS_ADDRESS"],
        !busAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        throw FileDialogError.portalUnavailable(
          reason:
            "DBUS_SESSION_BUS_ADDRESS is not set; start a D-Bus session bus to present desktop file dialogs."
        )
      }
      let executable = try resolveGDBusExecutable()
      let monitorProcess = try startMonitorProcess(executable: executable)
      let stdoutPipe = Pipe()
      let stderrPipe = Pipe()
      let monitorState = MonitorLineMatcher(
        handleToken: request.handleToken,
        maxLineBytes: maxOutputBytes,
        maxStderrBytes: maxStderrBytes
      )

      monitorProcess.standardOutput = stdoutPipe
      monitorProcess.standardError = stderrPipe
      monitorProcess.standardInput = FileHandle.nullDevice

      let (monitorEnded, monitorEndContinuation) = AsyncStream.makeStream(of: Void.self)
      let monitorTerminator = ProcessTerminator()
      monitorProcess.terminationHandler = { _ in
        monitorTerminator.markExited()
        monitorEndContinuation.finish()
      }

      monitorState.attachHandlers(
        stdoutHandle: stdoutPipe.fileHandleForReading,
        stderrHandle: stderrPipe.fileHandleForReading
      )
      do {
        try monitorProcess.run()
        monitorTerminator.setPID(monitorProcess.processIdentifier)
      } catch {
        monitorTerminator.markExited()
        monitorState.detachHandlers(
          stdoutHandle: stdoutPipe.fileHandleForReading,
          stderrHandle: stderrPipe.fileHandleForReading
        )
        throw FileDialogError.portalUnavailable(
          reason: "Failed to launch \(executable): \(error.localizedDescription)")
      }

      defer {
        monitorState.detachHandlers(
          stdoutHandle: stdoutPipe.fileHandleForReading,
          stderrHandle: stderrPipe.fileHandleForReading
        )
        monitorTerminator.terminateIfRunning()
        monitorProcess.waitUntilExit()
        monitorTerminator.markExited()
      }

      let timeoutSeconds = max(1, Int(callTimeout / .seconds(1)))
      let callArguments = [
        "call",
        "--session",
        "--dest", request.destination,
        "--object-path", request.objectPath,
        "--method", "\(request.interface).\(request.kind.rawValue)",
        "--timeout", "\(timeoutSeconds)",
        request.parentWindow,
        request.title,
        request.optionsGVariant,
      ]

      let callResult = try await runBoundedProcess(
        executable: executable,
        arguments: callArguments,
        environment: environment,
        timeout: callTimeout,
        maxStdoutBytes: maxOutputBytes,
        maxStderrBytes: maxStderrBytes
      )

      guard callResult.status == 0 else {
        if PortalFileChooserProtocol.isPortalUnavailableMessage(callResult.stderr) {
          throw FileDialogError.portalUnavailable(
            reason: callResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        throw FileDialogError.executionFailed(status: callResult.status, stderr: callResult.stderr)
      }

      let expectedObjectPath = try PortalFileChooserProtocol.parseRequestObjectPath(
        fromCallOutput: callResult.stdout)

      let matchedLine = try await waitForResponseLine(
        monitorProcess: monitorProcess,
        monitorTerminator: monitorTerminator,
        monitorState: monitorState,
        monitorEnded: monitorEnded,
        expectedObjectPath: expectedObjectPath
      )

      return try PortalFileChooserProtocol.parseResponsePayload(matchedLine)
    }

    private func resolveGDBusExecutable() throws(FileDialogError) -> String {
      if let explicit = gdbusPath {
        guard FileManager.default.isExecutableFile(atPath: explicit) else {
          throw .portalUnavailable(
            reason: "gdbus executable was not found at '\(explicit)'.")
        }
        return explicit
      }
      let searchDirs =
        (environment["PATH"] ?? "/usr/bin:/bin")
        .split(separator: ":")
        .map(String.init)
      for dir in searchDirs where !dir.isEmpty {
        let candidate = dir.hasSuffix("/") ? "\(dir)gdbus" : "\(dir)/gdbus"
        if FileManager.default.isExecutableFile(atPath: candidate) {
          return candidate
        }
      }
      throw .portalUnavailable(
        reason:
          "gdbus executable was not found in PATH; install libglib2.0-bin to use org.freedesktop.portal.FileChooser."
      )
    }

    private func startMonitorProcess(executable: String) throws(FileDialogError) -> Process {
      let process = Process()
      process.executableURL = URL(filePath: executable)
      process.arguments = [
        "monitor",
        "--session",
        "--dest", PortalFileChooserProtocol.destination,
      ]
      process.environment = environment
      return process
    }

    private func waitForResponseLine(
      monitorProcess: Process,
      monitorTerminator: ProcessTerminator,
      monitorState: MonitorLineMatcher,
      monitorEnded: AsyncStream<Void>,
      expectedObjectPath: String
    ) async throws -> String {
      if let alreadyMatched = monitorState.matchedLine() {
        try validateMatchedPath(alreadyMatched, expectedObjectPath: expectedObjectPath)
        return alreadyMatched
      }

      let outcome: MonitorOutcome = await withTaskCancellationHandler {
        await withTaskGroup(of: MonitorOutcome.self) { group in
          group.addTask {
            for await line in monitorState.matches {
              return .matched(line)
            }
            return .eof
          }
          group.addTask {
            for await _ in monitorEnded {}
            return .processExited
          }
          group.addTask {
            do {
              try await Task.sleep(for: responseTimeout)
              return .timedOut
            } catch {
              return .cancelled
            }
          }
          let first = await group.next() ?? .eof
          group.cancelAll()
          return first
        }
      } onCancel: {
        monitorTerminator.terminateIfRunning()
      }

      monitorTerminator.terminateIfRunning()
      monitorProcess.waitUntilExit()
      monitorTerminator.markExited()

      switch outcome {
      case .matched(let line):
        try validateMatchedPath(line, expectedObjectPath: expectedObjectPath)
        return line
      case .timedOut:
        throw FileDialogError.portalUnavailable(
          reason: "Timed out waiting for portal Response after \(responseTimeout).")
      case .cancelled:
        throw CancellationError()
      case .eof, .processExited:
        if let alreadyMatched = monitorState.matchedLine() {
          try validateMatchedPath(alreadyMatched, expectedObjectPath: expectedObjectPath)
          return alreadyMatched
        }
        if monitorState.hitLineLimit() {
          throw FileDialogError.invalidResponse(
            "Portal monitor output line exceeded maximum allowed size of \(maxOutputBytes) bytes.")
        }
        let stderr = monitorState.stderrText()
        if PortalFileChooserProtocol.isPortalUnavailableMessage(stderr) {
          throw FileDialogError.portalUnavailable(
            reason: stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        throw FileDialogError.executionFailed(
          status: monitorProcess.terminationStatus,
          stderr: stderr
        )
      }
    }

    private func validateMatchedPath(_ line: String, expectedObjectPath: String)
      throws(FileDialogError)
    {
      let prefix = "\(expectedObjectPath):"
      guard line.hasPrefix(prefix) else {
        throw .invalidResponse(
          "Portal Response object path did not match expected '\(expectedObjectPath)'.")
      }
    }
  }

  private enum MonitorOutcome: Sendable {
    case matched(String)
    case timedOut
    case cancelled
    case eof
    case processExited
  }

  private struct BoundedProcessOutput: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
    let stdoutTruncated: Bool
    let stderrTruncated: Bool
  }

  private final class ProcessTerminator: Sendable {
    private struct State: Sendable {
      var pid: Int32 = 0
      var exited = false
    }

    private let state = Mutex(State())

    func setPID(_ pid: Int32) {
      state.withLock { $0.pid = pid }
    }

    func markExited() {
      state.withLock { $0.exited = true }
    }

    func terminateIfRunning() {
      let pid: Int32? = state.withLock { state in
        guard !state.exited, state.pid > 0 else { return nil }
        return state.pid
      }
      if let pid {
        _ = kill(pid, SIGTERM)
      }
    }
  }

  private final class BoundedByteCollector: Sendable {
    private let cap: Int
    private let state: Mutex<State>

    private struct State: Sendable {
      var data = Data()
      var truncated = false
      var detached = false
    }

    init(cap: Int) {
      self.cap = max(0, cap)
      self.state = Mutex(State())
    }

    func attach(to handle: FileHandle) {
      handle.readabilityHandler = { [weak self] readable in
        guard let self else { return }
        let chunk = readable.availableData
        if chunk.isEmpty {
          readable.readabilityHandler = nil
          return
        }
        self.append(chunk)
      }
    }

    func detach(from handle: FileHandle) {
      let shouldClear = state.withLock { state -> Bool in
        if state.detached { return false }
        state.detached = true
        return true
      }
      if shouldClear {
        handle.readabilityHandler = nil
      }
    }

    func drainRemaining(from handle: FileHandle) {
      detach(from: handle)
      let remaining = state.withLock { max(0, cap - $0.data.count) }
      guard remaining > 0 else { return }
      let chunk = handle.readData(ofLength: remaining + 1)
      if !chunk.isEmpty {
        append(chunk)
      }
    }

    func result() -> (text: String, truncated: Bool) {
      state.withLock { state in
        (String(decoding: state.data, as: UTF8.self), state.truncated)
      }
    }

    private func append(_ chunk: Data) {
      state.withLock { state in
        let available = cap - state.data.count
        if available <= 0 {
          state.truncated = true
          return
        }
        if chunk.count > available {
          state.data.append(chunk.prefix(available))
          state.truncated = true
        } else {
          state.data.append(chunk)
        }
      }
    }
  }

  private final class MonitorLineMatcher: Sendable {
    let matches: AsyncStream<String>

    private let matchContinuation: AsyncStream<String>.Continuation
    private let handleToken: String
    private let maxLineBytes: Int
    private let maxStderrBytes: Int
    private let state: Mutex<State>

    private struct State: Sendable {
      var pendingLine = Data()
      var discardingLongLine = false
      var matched: String?
      var hitLineLimit = false
      var stderr = Data()
      var detached = false
    }

    init(handleToken: String, maxLineBytes: Int, maxStderrBytes: Int) {
      self.handleToken = handleToken
      self.maxLineBytes = max(1, maxLineBytes)
      self.maxStderrBytes = max(0, maxStderrBytes)
      let (stream, continuation) = AsyncStream.makeStream(of: String.self)
      self.matches = stream
      self.matchContinuation = continuation
      self.state = Mutex(State())
    }

    func attachHandlers(stdoutHandle: FileHandle, stderrHandle: FileHandle) {
      stdoutHandle.readabilityHandler = { [weak self] readable in
        guard let self else { return }
        let chunk = readable.availableData
        if chunk.isEmpty {
          self.finishStdout()
          readable.readabilityHandler = nil
          return
        }
        self.ingestStdout(chunk)
      }
      stderrHandle.readabilityHandler = { [weak self] readable in
        guard let self else { return }
        let chunk = readable.availableData
        if chunk.isEmpty {
          readable.readabilityHandler = nil
          return
        }
        self.ingestStderr(chunk)
      }
    }

    func detachHandlers(stdoutHandle: FileHandle, stderrHandle: FileHandle) {
      let shouldClear = state.withLock { state -> Bool in
        if state.detached { return false }
        state.detached = true
        return true
      }
      if shouldClear {
        stdoutHandle.readabilityHandler = nil
        stderrHandle.readabilityHandler = nil
        matchContinuation.finish()
      }
    }

    func matchedLine() -> String? {
      state.withLock { $0.matched }
    }

    func hitLineLimit() -> Bool {
      state.withLock { $0.hitLineLimit }
    }

    func stderrText() -> String {
      state.withLock { String(decoding: $0.stderr, as: UTF8.self) }
    }

    private func ingestStdout(_ chunk: Data) {
      let marker =
        "\(PortalFileChooserProtocol.requestInterface).\(PortalFileChooserProtocol.responseSignal)"
      let tokenSuffix = "/\(handleToken):"
      var matchedNow: String?
      var hitLimit = false

      state.withLock { state in
        if state.matched != nil { return }
        for byte in chunk {
          if byte == 0x0A {
            if state.discardingLongLine {
              state.discardingLongLine = false
              state.pendingLine.removeAll(keepingCapacity: true)
              continue
            }
            let line = String(decoding: state.pendingLine, as: UTF8.self)
            state.pendingLine.removeAll(keepingCapacity: true)
            if line.contains(tokenSuffix) && line.contains(marker) {
              state.matched = line
              matchedNow = line
              break
            }
          } else if !state.discardingLongLine {
            if state.pendingLine.count < maxLineBytes {
              state.pendingLine.append(byte)
            } else {
              state.discardingLongLine = true
              state.hitLineLimit = true
              hitLimit = true
              state.pendingLine.removeAll(keepingCapacity: false)
            }
          }
        }
      }

      if let matchedNow {
        matchContinuation.yield(matchedNow)
        matchContinuation.finish()
      } else if hitLimit {
        matchContinuation.finish()
      }
    }

    private func finishStdout() {
      let marker =
        "\(PortalFileChooserProtocol.requestInterface).\(PortalFileChooserProtocol.responseSignal)"
      let tokenSuffix = "/\(handleToken):"
      let matchedNow: String? = state.withLock { state in
        guard state.matched == nil, !state.discardingLongLine, !state.pendingLine.isEmpty else {
          return nil
        }
        let line = String(decoding: state.pendingLine, as: UTF8.self)
        state.pendingLine.removeAll(keepingCapacity: false)
        if line.contains(tokenSuffix) && line.contains(marker) {
          state.matched = line
          return line
        }
        return nil
      }
      if let matchedNow {
        matchContinuation.yield(matchedNow)
      }
      matchContinuation.finish()
    }

    private func ingestStderr(_ chunk: Data) {
      state.withLock { state in
        let available = maxStderrBytes - state.stderr.count
        if available <= 0 { return }
        if chunk.count > available {
          state.stderr.append(chunk.prefix(available))
        } else {
          state.stderr.append(chunk)
        }
      }
    }
  }

  private func runBoundedProcess(
    executable: String,
    arguments: [String],
    environment: [String: String],
    timeout: Duration,
    maxStdoutBytes: Int,
    maxStderrBytes: Int
  ) async throws -> BoundedProcessOutput {
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    let stdoutCollector = BoundedByteCollector(cap: maxStdoutBytes)
    let stderrCollector = BoundedByteCollector(cap: maxStderrBytes)
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.environment = environment
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe
    process.standardInput = FileHandle.nullDevice

    let (ended, endContinuation) = AsyncStream.makeStream(of: Void.self)
    let terminator = ProcessTerminator()
    process.terminationHandler = { _ in
      terminator.markExited()
      endContinuation.finish()
    }

    stdoutCollector.attach(to: stdoutPipe.fileHandleForReading)
    stderrCollector.attach(to: stderrPipe.fileHandleForReading)
    do {
      try process.run()
      terminator.setPID(process.processIdentifier)
    } catch {
      terminator.markExited()
      stdoutCollector.detach(from: stdoutPipe.fileHandleForReading)
      stderrCollector.detach(from: stderrPipe.fileHandleForReading)
      throw FileDialogError.portalUnavailable(
        reason: "Failed to launch \(executable): \(error.localizedDescription)")
    }

    let finishedInTime = await withTaskCancellationHandler {
      await withTaskGroup(of: Bool.self) { group in
        group.addTask {
          for await _ in ended {}
          return !Task.isCancelled
        }
        group.addTask {
          do {
            try await Task.sleep(for: timeout)
            return false
          } catch {
            return false
          }
        }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
      }
    } onCancel: {
      terminator.terminateIfRunning()
    }

    if !finishedInTime {
      terminator.terminateIfRunning()
    }
    process.waitUntilExit()
    terminator.markExited()
    if !finishedInTime {
      stdoutCollector.detach(from: stdoutPipe.fileHandleForReading)
      stderrCollector.detach(from: stderrPipe.fileHandleForReading)
      if Task.isCancelled {
        throw CancellationError()
      }
      throw FileDialogError.portalUnavailable(
        reason: "Portal call timed out after \(timeout).")
    }
    stdoutCollector.drainRemaining(from: stdoutPipe.fileHandleForReading)
    stderrCollector.drainRemaining(from: stderrPipe.fileHandleForReading)

    let stdout = stdoutCollector.result()
    let stderr = stderrCollector.result()

    if stdout.truncated {
      throw FileDialogError.invalidResponse(
        "Portal call stdout exceeded maximum allowed size of \(maxStdoutBytes) bytes.")
    }

    return BoundedProcessOutput(
      status: process.terminationStatus,
      stdout: stdout.text,
      stderr: stderr.text,
      stdoutTruncated: stdout.truncated,
      stderrTruncated: stderr.truncated
    )
  }
#endif

// MARK: - Windows IFileOpenDialog / IFileSaveDialog runner

#if os(Windows)
  private enum Win32FileDialog {
    static let maxPathsBytes = 256 * 1024
    static let maxSinglePathBytes = 32 * 1024
    static let maxErrorBytes = 1_024

    static func open(_ options: OpenPanelOptions) async throws -> FileDialogResult {
      try await withCheckedThrowingContinuation { continuation in
        let thread = Thread {
          do {
            continuation.resume(returning: try runOpenSync(options))
          } catch {
            continuation.resume(throwing: error)
          }
        }
        thread.name = "swift-one-ui.file-dialog.open"
        thread.start()
      }
    }

    static func save(_ options: SavePanelOptions) async throws -> FileDialogResult {
      try await withCheckedThrowingContinuation { continuation in
        let thread = Thread {
          do {
            continuation.resume(returning: try runSaveSync(options))
          } catch {
            continuation.resume(throwing: error)
          }
        }
        thread.name = "swift-one-ui.file-dialog.save"
        thread.start()
      }
    }

    private static func runOpenSync(_ options: OpenPanelOptions) throws -> FileDialogResult {
      var pathsBuffer = [CChar](repeating: 0, count: maxPathsBytes)
      var errorBuffer = [CChar](repeating: 0, count: maxErrorBytes)
      var pathCount: Int = 0
      let filters = normalizedFilters(options.filters)

      let status = unsafe withOptionalCString(options.title) { titlePtr in
        unsafe withOptionalCString(options.defaultDirectory) { dirPtr in
          unsafe withWin32FilterSpecs(filters) { specsPtr, specCount in
            unsafe pathsBuffer.withUnsafeMutableBufferPointer { pathsPtr in
              unsafe errorBuffer.withUnsafeMutableBufferPointer { errPtr in
                guard let pathsBase = unsafe pathsPtr.baseAddress,
                  let errBase = unsafe errPtr.baseAddress
                else { return Int32(-1) }
                return unsafe swiftoneui_win32_open_file_dialog(
                  titlePtr,
                  dirPtr,
                  options.allowsMultipleSelection ? 1 : 0,
                  options.canChooseDirectories ? 1 : 0,
                  specsPtr,
                  specCount,
                  pathsBase,
                  pathsPtr.count,
                  &pathCount,
                  errBase,
                  errPtr.count)
              }
            }
          }
        }
      }

      switch status {
      case 0:
        return .selected(parseMultiString(pathsBuffer, count: pathCount))
      case 1:
        return .cancelled
      default:
        let message = unsafe errorBuffer.withUnsafeBufferPointer { ptr in
          guard let base = unsafe ptr.baseAddress else { return "" }
          return unsafe String(cString: base)
        }
        throw FileDialogError.executionFailed(status: status, stderr: message)
      }
    }

    private static func runSaveSync(_ options: SavePanelOptions) throws -> FileDialogResult {
      var pathBuffer = [CChar](repeating: 0, count: maxSinglePathBytes)
      var errorBuffer = [CChar](repeating: 0, count: maxErrorBytes)
      let filters = normalizedFilters(options.filters)

      let status = unsafe withOptionalCString(options.title) { titlePtr in
        unsafe withOptionalCString(options.defaultDirectory) { dirPtr in
          unsafe withOptionalCString(options.suggestedFileName) { namePtr in
            unsafe withWin32FilterSpecs(filters) { specsPtr, specCount in
              unsafe pathBuffer.withUnsafeMutableBufferPointer { pathPtr in
                unsafe errorBuffer.withUnsafeMutableBufferPointer { errPtr in
                  guard let pathBase = unsafe pathPtr.baseAddress,
                    let errBase = unsafe errPtr.baseAddress
                  else { return Int32(-1) }
                  return unsafe swiftoneui_win32_save_file_dialog(
                    titlePtr,
                    dirPtr,
                    namePtr,
                    specsPtr,
                    specCount,
                    pathBase,
                    pathPtr.count,
                    errBase,
                    errPtr.count)
                }
              }
            }
          }
        }
      }

      switch status {
      case 0:
        let path = unsafe pathBuffer.withUnsafeBufferPointer { ptr in
          guard let base = unsafe ptr.baseAddress else { return "" }
          return unsafe String(cString: base)
        }
        return .selected([path])
      case 1:
        return .cancelled
      default:
        let message = unsafe errorBuffer.withUnsafeBufferPointer { ptr in
          guard let base = unsafe ptr.baseAddress else { return "" }
          return unsafe String(cString: base)
        }
        throw FileDialogError.executionFailed(status: status, stderr: message)
      }
    }

    private static func normalizedFilters(_ filters: [FileTypeFilter]) -> [(
      label: String, pattern: String
    )] {
      filters.compactMap { filter in
        let patterns = filter.extensions.compactMap { raw -> String? in
          let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { return nil }
          if trimmed == "*" {
            return "*.*"
          } else if trimmed.hasPrefix("*.") {
            let suffix = trimmed.dropFirst(2)
            return suffix.isEmpty ? nil : "*.\(suffix)"
          } else if trimmed.hasPrefix(".") {
            let suffix = trimmed.dropFirst(1)
            return suffix.isEmpty ? nil : "*.\(suffix)"
          } else {
            return "*.\(trimmed)"
          }
        }
        guard !patterns.isEmpty else { return nil }
        return (label: filter.label, pattern: patterns.joined(separator: ";"))
      }
    }

    private static func parseMultiString(_ buffer: [CChar], count: Int) -> [String] {
      guard count > 0 else { return [] }
      var result: [String] = []
      result.reserveCapacity(count)
      var offset = 0
      while result.count < count && offset < buffer.count {
        guard buffer[offset] != 0 else { break }
        let start = offset
        while offset < buffer.count && buffer[offset] != 0 {
          offset += 1
        }
        let bytes = buffer[start..<offset].map { UInt8(bitPattern: $0) }
        result.append(String(decoding: bytes, as: UTF8.self))
        offset += 1
      }
      return result
    }

    private static func withOptionalCString<R>(
      _ string: String?,
      _ body: (UnsafePointer<CChar>?) -> R
    ) -> R {
      guard let string, !string.isEmpty else {
        return unsafe body(nil)
      }
      return unsafe string.withCString { pointer in
        unsafe body(pointer)
      }
    }

    private static func withWin32FilterSpecs<R>(
      _ filters: [(label: String, pattern: String)],
      _ body: (UnsafePointer<SwiftOneUIWin32FileFilter>?, Int) -> R
    ) -> R {
      guard !filters.isEmpty else {
        return unsafe body(nil, 0)
      }
      var labelBuffers: [UnsafeMutablePointer<CChar>] = []
      var patternBuffers: [UnsafeMutablePointer<CChar>] = []
      var specs: [SwiftOneUIWin32FileFilter] = []
      labelBuffers.reserveCapacity(filters.count)
      patternBuffers.reserveCapacity(filters.count)
      specs.reserveCapacity(filters.count)
      defer {
        for unsafe ptr in unsafe labelBuffers { unsafe ptr.deallocate() }
        for unsafe ptr in unsafe patternBuffers { unsafe ptr.deallocate() }
      }
      for filter in filters {
        let label = unsafe copyCString(filter.label)
        let pattern = unsafe copyCString(filter.pattern)
        unsafe labelBuffers.append(label)
        unsafe patternBuffers.append(pattern)
        unsafe specs.append(
          SwiftOneUIWin32FileFilter(
            label_utf8: UnsafePointer(label),
            pattern_utf8: UnsafePointer(pattern)))
      }
      return unsafe specs.withUnsafeBufferPointer { buffer in
        unsafe body(buffer.baseAddress, buffer.count)
      }
    }

    private static func copyCString(_ text: String) -> UnsafeMutablePointer<CChar> {
      let utf8 = text.utf8CString
      let pointer = unsafe UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
      unsafe utf8.withUnsafeBufferPointer { source in
        if let base = unsafe source.baseAddress {
          unsafe pointer.initialize(from: base, count: utf8.count)
        }
      }
      return pointer
    }
  }
#endif
