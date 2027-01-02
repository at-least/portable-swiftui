public import Foundation
public import Observation
public import PortableSwiftUI

// MARK: - Values

/// A value an `AppStorageStore` holds, as JSON holds it: a `Bool`, a number or a `String`.
///
/// A number reads as an `Int` where it is a whole one within `Int`'s range, and as a `Double` where it is exactly one; a
/// `Bool` and a `String` read as their own types alone. JSON is written for a `Double` that is whole as `2`, not `2.0`,
/// which is read back as an `Int`, so that rule is what reads it as the `Double` it was written for.
enum AppStorageValue: Hashable, Sendable, Codable {
  case bool(Bool)
  case int(Int)
  case double(Double)
  case string(String)

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    // A `null` is refused here: decoding a `String` of one throws an error that is no `typeMismatch`.
    guard !container.decodeNil() else {
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "A stored value is a Bool, a number or a String, and this one is null")
    }
    do {
      self = .bool(try container.decode(Bool.self))
      return
    } catch DecodingError.typeMismatch {}
    do {
      self = .string(try container.decode(String.self))
      return
    } catch DecodingError.typeMismatch {}
    do {
      self = .int(try container.decode(Int.self))
      return
    } catch {
      // A number that is no `Int`, as a fraction or one past `Int`'s range is: Foundation says so by an error of a type
      // of its own, which no `catch` can name. What is no number at all fails as a `Double` too.
    }
    do {
      self = .double(try container.decode(Double.self))
    } catch {
      throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription:
          "A stored value is a Bool, a number or a String, and a number one a Double holds: \(error)"
      )
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .bool(let value): try container.encode(value)
    case .int(let value): try container.encode(value)
    case .double(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    }
  }

  /// The value as an `Int` where it is a number that is a whole one within `Int`'s range.
  var intValue: Int? {
    switch self {
    case .int(let value): value
    case .double(let value): Int(exactly: value)
    case .bool, .string: nil
    }
  }

  /// Whether `other` is what this holds: numbers are the same where they are equal, as `2.0` and `2` are, which JSON
  /// writes alike.
  func isUnchanged(by other: AppStorageValue) -> Bool {
    switch (self, other) {
    case (.int(let int), .double(let double)), (.double(let double), .int(let int)):
      Int(exactly: double) == int
    default:
      self == other
    }
  }

  /// The value as a `Double` where it is a number that is exactly one.
  var doubleValue: Double? {
    switch self {
    case .int(let value): Double(exactly: value)
    case .double(let value): value
    case .bool, .string: nil
    }
  }
}

// MARK: - Errors

/// Why `AppStorageStore` refused a write or could not read or write its file.
public enum AppStorageStoreError: Error, Hashable, Sendable, CustomStringConvertible {
  /// A new key was set while the store kept its `limit` entries.
  case entryLimitExceeded(limit: Int)
  /// The JSON of the store is `bytes` long, over its limit of `limit`.
  case fileTooLarge(bytes: Int, limit: Int)
  /// The value of `key` is not a JSON number: a `Double` that is NaN or infinite.
  case valueNotJSON(key: String)
  /// The file of the store at `url`, if it has one, was not written: `reason` says why.
  case saveFailed(url: URL?, reason: String)
  /// The file at `url` was not read: it is over a limit, its JSON is not a store's, or it could not be opened. `reason`
  /// says which.
  case loadFailed(url: URL, reason: String)

  public var description: String {
    switch self {
    case .entryLimitExceeded(let limit):
      "the store keeps \(limit) entries at most and a new key was set; raise maxEntries or remove a key"
    case .fileTooLarge(let bytes, let limit):
      "the JSON of the store is \(bytes) bytes, over the limit of \(limit); raise maxFileBytes or store less"
    case .valueNotJSON(let key):
      "the Double of \"\(key)\" is NaN or infinite, which JSON does not hold; store a finite number"
    case .saveFailed(let url, let reason):
      "the store at \(url?.path ?? "no file") was not written: \(reason)"
    case .loadFailed(let url, let reason):
      "the store at \(url.path) was not read: \(reason)"
    }
  }
}

// MARK: - Files

/// How many symbolic links one after another `symbolicLinkTarget(of:)` follows, as Linux does.
private let symbolicLinkLimit = 40

/// A path that leads through more symbolic links one after another than are followed, as a loop of them does.
private struct SymbolicLinkLimitError: Error, CustomStringConvertible {
  var url: URL

  var description: String {
    "over \(symbolicLinkLimit) symbolic links at \(url.path); a loop of links is to be broken"
  }
}

/// The file that `url` stands for: `url` itself where it is no symbolic link, and else what the link names, link after
/// link, whether or not that file is there. A file is written there whole by a rename, which would put a regular file in
/// the place of a link, and its size is read there, as a link has a size of its own.
func symbolicLinkTarget(of url: URL) throws -> URL {
  var target = url
  for _ in 0..<symbolicLinkLimit {
    guard try itemType(at: target) == .typeSymbolicLink else { return target }
    let destination = try FileManager.default.destinationOfSymbolicLink(atPath: target.path)
    // A relative destination starts at the folder of the link. It is joined as it is written, so that the system reads
    // its "..". `NSString` takes a leading "~" for an absolute path, which in a link is a name like any other.
    let isAbsolute = (destination as NSString).isAbsolutePath && !destination.hasPrefix("~")
    target = URL(
      filePath: isAbsolute
        ? destination : "\(target.deletingLastPathComponent().path)/\(destination)")
  }
  throw SymbolicLinkLimitError(url: url)
}

/// What stands at `url` itself, a link not followed, or `nil` where nothing does.
private func itemType(at url: URL) throws -> FileAttributeType? {
  do {
    return try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
  } catch CocoaError.fileReadNoSuchFile {
    return nil
  } catch let error as CocoaError where (error.underlying as? POSIXError)?.code == .ENOTDIR {
    // A file stands where a folder of the path would be: there is no item, and a write says what is in its way.
    return nil
  }
}

/// A path that stands for a folder, a FIFO or another item that holds no bytes of its own to read or replace.
private struct NotRegularFileError: Error, CustomStringConvertible {
  var url: URL
  var type: FileAttributeType

  var description: String {
    "\(url.path) is not a regular file (\(type.rawValue)); move it away or name another file"
  }
}

/// `symbolicLinkTarget(of:)` where that is a regular file or nothing, and whether it is there. Anything else is refused:
/// a rename would put a file in its place, and a read of a FIFO waits for a writer.
func regularFileTarget(of url: URL) throws -> (url: URL, exists: Bool) {
  let target = try symbolicLinkTarget(of: url)
  guard let type = try itemType(at: target) else { return (target, false) }
  guard type == .typeRegular else { throw NotRegularFileError(url: target, type: type) }
  return (target, true)
}

/// Why the file of a store was not read.
struct StoreFileReadError: Error {
  var reason: String
}

/// How many bytes of the file of a store one read asks for at most.
private let storeReadChunk = 65536

/// The bytes of the file of a store at `url`, or `nil` where there is no file. One that is not a regular file is refused
/// before it is opened, and one over `maxFileBytes` by its size then, or else once the read is past the limit: Linux
/// says a size of zero for a file of `/proc`, and a file can grow after its size was asked.
func storeFileData(at url: URL, maxFileBytes: Int) throws(StoreFileReadError) -> Data? {
  let file: (url: URL, exists: Bool)
  do {
    file = try regularFileTarget(of: url)
  } catch {
    throw StoreFileReadError(reason: "\(error)")
  }
  guard file.exists else { return nil }
  let fileSize: Int?
  do {
    fileSize = try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
  } catch {
    throw StoreFileReadError(reason: "the size of the file was not read: \(error)")
  }
  guard let size = fileSize else {
    throw StoreFileReadError(reason: "the size of the file was not read")
  }
  guard size <= maxFileBytes else {
    throw StoreFileReadError(reason: "the file is \(size) bytes, over the limit of \(maxFileBytes)")
  }
  var data = Data()
  do {
    let handle = try FileHandle(forReadingFrom: file.url)
    defer { try? handle.close() }
    while data.count <= maxFileBytes {
      // One byte past the limit shows the file is over it; the sum is not made where the limit is `Int.max`.
      let left = maxFileBytes - data.count
      let wanted = left < storeReadChunk ? left + 1 : storeReadChunk
      guard let chunk = try handle.read(upToCount: wanted), !chunk.isEmpty else { return data }
      data.append(chunk)
    }
  } catch {
    throw StoreFileReadError(reason: "the file was not read: \(error)")
  }
  throw StoreFileReadError(
    reason: "the file holds more than it said, over the limit of \(maxFileBytes)")
}

/// Writes `data` whole as the file of a store at `url`, to a file beside it renamed over it, making the folder of the
/// file where there is none.
func writeStoreFile(_ data: Data, to url: URL) throws {
  let target = try regularFileTarget(of: url).url
  try FileManager.default.createDirectory(
    at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
  try data.write(to: target, options: .atomic)
}

// MARK: - Windows environment

/// The value of `name` in the environment of a Windows process, where names that differ by case alone are one name. Where
/// `environment` holds several of them and none is `name` itself, the one first in `String` order is taken.
package func windowsEnvironmentValue(_ name: String, in environment: [String: String]) -> String? {
  environment[name]
    ?? environment.filter { $0.key.caseInsensitiveCompare(name) == .orderedSame }
    .min { $0.key < $1.key }?.value
}

/// Whether `path` is an absolute path of Windows: a drive and a separator, as in `C:\`, or a UNC path.
private func isAbsoluteWindowsPath(_ path: String) -> Bool {
  path.range(of: #"^([A-Za-z]:[\\/]|\\\\|//)"#, options: .regularExpression) != nil
}

/// Where Windows has its programs, as `SystemRoot` of `environment` says it, or `nil` where that is not set, empty or not
/// an absolute path: a program under a relative one would be looked for in the working directory.
package func windowsSystemRoot(in environment: [String: String]) -> String? {
  guard let root = windowsEnvironmentValue("SystemRoot", in: environment),
    isAbsoluteWindowsPath(root)
  else { return nil }
  return root
}

// MARK: - Store

/// A bounded store of values by `String` key, in memory alone or in a JSON file that each change rewrites whole, which
/// `@AppStorage` reads and writes.
///
/// The bounds hold in memory and in the file alike: at most `maxEntries` keys and JSON of at most `maxFileBytes`. A
/// write past either is refused with `AppStorageStoreError` and changes nothing, as is a write whose file cannot be
/// written, since the store holds what its file holds. A write of the value a key already holds writes nothing.
///
/// Reading a value makes the view that reads it depend on the store (`Observation`), so that any write to the store
/// rebuilds that view.
@MainActor
@Observable
public final class AppStorageStore {
  /// The file the store keeps its values in, or `nil` for a store in memory alone.
  public let fileURL: URL?
  /// How many keys the store keeps at most.
  public let maxEntries: Int
  /// How many bytes of JSON the store keeps at most.
  public let maxFileBytes: Int
  private var values: [String: AppStorageValue] = [:]
  private let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }()

  /// A store in memory alone, which touches no file: `AppStorageStore(fileURL:)` makes one of a file.
  public init(maxEntries: Int = 1024, maxFileBytes: Int = 1_048_576) {
    fileURL = nil
    self.maxEntries = maxEntries
    self.maxFileBytes = maxFileBytes
  }

  /// A store in the JSON file at `fileURL`, holding what the file holds, or nothing where there is no file yet. The
  /// folder of the file is made where it does not exist and the file written on the first write. A file over a limit,
  /// whose JSON is not an object of values, or that cannot be read, is refused with `AppStorageStoreError.loadFailed`
  /// rather than left behind as an empty store.
  public convenience init(
    fileURL: URL, maxEntries: Int = 1024, maxFileBytes: Int = 1_048_576
  ) throws {
    self.init(
      values: try Self.load(fileURL, maxEntries: maxEntries, maxFileBytes: maxFileBytes),
      fileURL: fileURL, maxEntries: maxEntries, maxFileBytes: maxFileBytes)
  }

  private init(
    values: [String: AppStorageValue], fileURL: URL?, maxEntries: Int, maxFileBytes: Int
  ) {
    self.values = values
    self.fileURL = fileURL
    self.maxEntries = maxEntries
    self.maxFileBytes = maxFileBytes
  }

  /// The file of the store of `appName` under the user's configuration: `$XDG_CONFIG_HOME/<appName>/preferences.json`,
  /// or `~/.config/<appName>/preferences.json` where it is not set, on Linux; `%APPDATA%\<appName>\preferences.json`, or
  /// `<home>\AppData\Roaming\<appName>\preferences.json` where it is not set, on Windows. `environment` is the one
  /// looked in, and a directory it names by a relative path is taken as not set.
  public static func defaultConfigURL(appName: String, environment: [String: String]) -> URL {
    let home = FileManager.default.homeDirectoryForCurrentUser
    #if os(Windows)
      let base =
        Self.directory(windowsEnvironmentValue("APPDATA", in: environment))
        ?? home.appending(path: "AppData/Roaming", directoryHint: .isDirectory)
    #else
      let base =
        Self.directory(environment["XDG_CONFIG_HOME"])
        ?? home.appending(path: ".config", directoryHint: .isDirectory)
    #endif
    return base.appending(path: "\(appName)/preferences.json")
  }

  /// The directory a setting of the process's environment names, or `nil` where it is not set or is not an absolute
  /// path, as the XDG Base Directory Specification says to take it: a relative one would depend on the working
  /// directory.
  private static func directory(_ setting: String?) -> URL? {
    guard let setting else { return nil }
    #if os(Windows)
      let isAbsolute = isAbsoluteWindowsPath(setting)
    #else
      let isAbsolute = setting.hasPrefix("/")
    #endif
    guard isAbsolute else { return nil }
    return URL(filePath: setting, directoryHint: .isDirectory)
  }

  /// The keys that have a value, in order.
  ///
  /// - Complexity: O(*n* log *n*), where *n* is the number of keys.
  public var keys: [String] {
    values.keys.sorted()
  }

  /// The value of `key` where it is a `Bool`.
  public func bool(forKey key: String) -> Bool? {
    if case .bool(let value) = values[key] { return value }
    return nil
  }

  /// The value of `key` where it is a number that is a whole one within `Int`'s range.
  public func int(forKey key: String) -> Int? {
    values[key]?.intValue
  }

  /// The value of `key` where it is a number.
  public func double(forKey key: String) -> Double? {
    values[key]?.doubleValue
  }

  /// The value of `key` where it is a `String`.
  public func string(forKey key: String) -> String? {
    if case .string(let value) = values[key] { return value }
    return nil
  }

  public func set(_ value: Bool, forKey key: String) throws {
    try write(.bool(value), forKey: key)
  }

  public func set(_ value: Int, forKey key: String) throws {
    try write(.int(value), forKey: key)
  }

  public func set(_ value: Double, forKey key: String) throws {
    guard value.isFinite else { throw AppStorageStoreError.valueNotJSON(key: key) }
    try write(.double(value), forKey: key)
  }

  public func set(_ value: String, forKey key: String) throws {
    try write(.string(value), forKey: key)
  }

  /// Takes the value of `key` away, where it has one.
  public func removeValue(forKey key: String) throws {
    try write(nil, forKey: key)
  }

  /// Makes the store hold `newValue` for `key`, nothing where it is `nil`: the JSON is made, refused over
  /// `maxFileBytes`, written to the file where there is one, and only then kept in memory.
  private func write(_ newValue: AppStorageValue?, forKey key: String) throws {
    var updated = values
    if let newValue {
      if updated[key] == nil, updated.count >= maxEntries {
        throw AppStorageStoreError.entryLimitExceeded(limit: maxEntries)
      }
      if let held = updated[key], held.isUnchanged(by: newValue) { return }
      updated[key] = newValue
    } else {
      updated.removeValue(forKey: key)
    }
    guard updated != values else { return }
    let json: Data
    do {
      json = try encoder.encode(updated)
    } catch {
      throw AppStorageStoreError.saveFailed(
        url: fileURL, reason: "the JSON was not encoded: \(error)")
    }
    guard json.count <= maxFileBytes else {
      throw AppStorageStoreError.fileTooLarge(bytes: json.count, limit: maxFileBytes)
    }
    if let fileURL {
      try persist(json, to: fileURL)
    }
    values = updated
  }

  private func persist(_ json: Data, to url: URL) throws {
    do {
      try writeStoreFile(json, to: url)
    } catch {
      throw AppStorageStoreError.saveFailed(url: url, reason: "\(error)")
    }
  }

  /// What the file at `url` holds, or nothing where there is no file; a file over a limit or not of a store is refused.
  private static func load(_ url: URL, maxEntries: Int, maxFileBytes: Int) throws -> [String:
    AppStorageValue]
  {
    let data: Data?
    do {
      data = try storeFileData(at: url, maxFileBytes: maxFileBytes)
    } catch {
      throw AppStorageStoreError.loadFailed(url: url, reason: error.reason)
    }
    guard let data else { return [:] }
    let values: [String: AppStorageValue]
    do {
      values = try JSONDecoder().decode([String: AppStorageValue].self, from: data)
    } catch {
      throw AppStorageStoreError.loadFailed(
        url: url,
        reason: "the file is not a JSON object of Bool, number and String values: \(error)")
    }
    guard values.count <= maxEntries else {
      throw AppStorageStoreError.loadFailed(
        url: url, reason: "the file holds \(values.count) entries, over the limit of \(maxEntries)")
    }
    return values
  }
}

// MARK: - Environment

@MainActor
private struct AppStorageStoreKey: EnvironmentKey {
  /// One store in memory for the whole process, of no file: a view reading `@AppStorage` with no store of its own and
  /// none in its environment touches no file, and neither does a test.
  static let defaultValue = AppStorageStore()
}

extension EnvironmentValues {
  /// The store `@AppStorage` reads and writes in this subtree where the wrapper names none of its own. Where nothing
  /// put one, it is one store in memory for the process; `AppLauncher` puts the app's file in the environment of its
  /// windows.
  public var appStorageStore: AppStorageStore {
    get { self[AppStorageStoreKey.self] }
    set { self[AppStorageStoreKey.self] = newValue }
  }
}

// MARK: - @AppStorage

/// A property wrapper that reads and writes a value of an `AppStorageStore`: the one `store` names, or else
/// `EnvironmentValues.appStorageStore` of the view it is mounted in.
///
/// `wrappedValue` is the value of the key where the store holds one of its type, and the `wrappedValue` of the
/// initializer otherwise; an optional one is `nil` where the store holds none, and setting it to `nil` takes the value
/// away. A view that reads it in its `body` is rebuilt when the store is written to, and `projectedValue` is a
/// `Binding` to it. A write the store refuses or cannot persist is reported on standard error and leaves the value as
/// it was; `AppStorageStore` says which.
///
/// Reading or writing before the view is mounted in a `ViewGraph` traps, as `@Environment` does, where no store is
/// named.
@MainActor
@propertyWrapper
public struct AppStorage<Value>: DynamicProperty {
  private let key: String
  private let explicitStore: AppStorageStore?
  private let read: @MainActor (AppStorageStore) -> Value
  private let write: @MainActor (AppStorageStore, Value) throws -> Void
  @Environment(\.appStorageStore) private var environmentStore: AppStorageStore

  public init(wrappedValue: Value, _ key: String, store: AppStorageStore? = nil)
  where Value == Bool {
    self.init(
      key, store: store, read: { $0.bool(forKey: key) ?? wrappedValue },
      write: { try $0.set($1, forKey: key) })
  }

  public init(wrappedValue: Value, _ key: String, store: AppStorageStore? = nil)
  where Value == Int {
    self.init(
      key, store: store, read: { $0.int(forKey: key) ?? wrappedValue },
      write: { try $0.set($1, forKey: key) })
  }

  public init(wrappedValue: Value, _ key: String, store: AppStorageStore? = nil)
  where Value == Double {
    self.init(
      key, store: store, read: { $0.double(forKey: key) ?? wrappedValue },
      write: { try $0.set($1, forKey: key) })
  }

  public init(wrappedValue: Value, _ key: String, store: AppStorageStore? = nil)
  where Value == String {
    self.init(
      key, store: store, read: { $0.string(forKey: key) ?? wrappedValue },
      write: { try $0.set($1, forKey: key) })
  }

  public init(_ key: String, store: AppStorageStore? = nil) where Value == Bool? {
    self.init(
      key,
      store: store,
      read: { $0.bool(forKey: key) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($1, forKey: key) })
  }

  public init(_ key: String, store: AppStorageStore? = nil) where Value == Int? {
    self.init(
      key,
      store: store,
      read: { $0.int(forKey: key) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($1, forKey: key) })
  }

  public init(_ key: String, store: AppStorageStore? = nil) where Value == Double? {
    self.init(
      key,
      store: store,
      read: { $0.double(forKey: key) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($1, forKey: key) })
  }

  public init(_ key: String, store: AppStorageStore? = nil) where Value == String? {
    self.init(
      key,
      store: store,
      read: { $0.string(forKey: key) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($1, forKey: key) })
  }

  /// The write of an optional value: `nil` takes the value of `key` away, and a value is written by `write`.
  private static func takeAwayOrWrite<Wrapped>(
    key: String,
    _ write: @escaping @MainActor (AppStorageStore, Wrapped) throws -> Void
  ) -> @MainActor (AppStorageStore, Wrapped?) throws -> Void {
    { store, value in
      if let value {
        try write(store, value)
      } else {
        try store.removeValue(forKey: key)
      }
    }
  }

  private init(
    _ key: String,
    store: AppStorageStore?,
    read: @escaping @MainActor (AppStorageStore) -> Value,
    write: @escaping @MainActor (AppStorageStore, Value) throws -> Void
  ) {
    self.key = key
    self.explicitStore = store
    self.read = read
    self.write = write
    self._environmentStore = Environment(\.appStorageStore)
  }

  public var wrappedValue: Value {
    get { read(store) }
    nonmutating set {
      do {
        try write(store, newValue)
      } catch {
        FileHandle.standardError.write(
          Data("PortableSwiftUI: @AppStorage(\"\(key)\") was not written: \(error)\n".utf8))
      }
    }
  }

  public var projectedValue: Binding<Value> {
    Binding(
      get: { self.wrappedValue },
      set: { self.wrappedValue = $0 })
  }

  private var store: AppStorageStore {
    explicitStore ?? environmentStore
  }
}
