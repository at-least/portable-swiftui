public import Foundation
public import Observation
public import PortableSwiftUI

// MARK: - Errors

/// Why `SceneStorageStore` refused a write or could not read or write its file.
public enum SceneStorageStoreError: Error, Hashable, Sendable, CustomStringConvertible {
  /// A new key was set while the store kept its `limit` entries, counted over all scenes.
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
      "the store keeps \(limit) entries at most and a new key was set; raise maxEntries, remove a key or a scene"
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

// MARK: - Store

/// A bounded store of values by scene and `String` key, in memory alone or in a JSON file that each change rewrites
/// whole, which `@SceneStorage` reads and writes. The file is an object of scenes, each an object of its values.
///
/// The bounds hold in memory and in the file alike: at most `maxEntries` keys over all scenes and JSON of at most
/// `maxFileBytes`. A write past either is refused with `SceneStorageStoreError` and changes nothing, as is a write whose
/// file cannot be written. A write of the value a key already holds writes nothing. A value reads as the types
/// `AppStorageStore` reads it as.
///
/// Reading makes the view that reads depend on the store (`Observation`), so that any write to the store rebuilds that
/// view.
@MainActor
@Observable
public final class SceneStorageStore {
  private typealias Scenes = [String: [String: AppStorageValue]]

  /// The file the store keeps its values in, or `nil` for a store in memory alone.
  public let fileURL: URL?
  /// How many keys the store keeps at most, over all scenes.
  public let maxEntries: Int
  /// How many bytes of JSON the store keeps at most.
  public let maxFileBytes: Int
  private var scenes: Scenes = [:]

  /// A store in memory alone, which touches no file: `SceneStorageStore(fileURL:)` makes one of a file.
  public init(maxEntries: Int = 1024, maxFileBytes: Int = 1_048_576) {
    fileURL = nil
    self.maxEntries = maxEntries
    self.maxFileBytes = maxFileBytes
  }

  /// A store in the JSON file at `fileURL`, holding what the file holds, or nothing where there is no file yet. The
  /// folder of the file is made where it does not exist and the file written on the first write. A file over a limit,
  /// that is not a store's, or that cannot be read is refused with `SceneStorageStoreError.loadFailed`.
  public convenience init(
    fileURL: URL, maxEntries: Int = 1024, maxFileBytes: Int = 1_048_576
  ) throws {
    self.init(
      scenes: try Self.load(fileURL, maxEntries: maxEntries, maxFileBytes: maxFileBytes),
      fileURL: fileURL, maxEntries: maxEntries, maxFileBytes: maxFileBytes)
  }

  private init(scenes: Scenes, fileURL: URL, maxEntries: Int, maxFileBytes: Int) {
    self.scenes = scenes
    self.fileURL = fileURL
    self.maxEntries = maxEntries
    self.maxFileBytes = maxFileBytes
  }

  /// The scenes that have a value, in order.
  ///
  /// - Complexity: O(*n* log *n*), where *n* is the number of scenes.
  public var sceneIDs: [String] {
    scenes.keys.sorted()
  }

  /// The keys that have a value in the scene, in order.
  ///
  /// - Complexity: O(*n* log *n*), where *n* is the number of keys of the scene.
  public func keys(inScene sceneID: String) -> [String] {
    scenes[sceneID]?.keys.sorted() ?? []
  }

  public func bool(forKey key: String, inScene sceneID: String) -> Bool? {
    if case .bool(let value) = scenes[sceneID]?[key] { return value }
    return nil
  }

  public func int(forKey key: String, inScene sceneID: String) -> Int? {
    scenes[sceneID]?[key]?.intValue
  }

  public func double(forKey key: String, inScene sceneID: String) -> Double? {
    scenes[sceneID]?[key]?.doubleValue
  }

  public func string(forKey key: String, inScene sceneID: String) -> String? {
    if case .string(let value) = scenes[sceneID]?[key] { return value }
    return nil
  }

  public func set(_ value: Bool, forKey key: String, inScene sceneID: String) throws {
    try write(.bool(value), forKey: key, inScene: sceneID)
  }

  public func set(_ value: Int, forKey key: String, inScene sceneID: String) throws {
    try write(.int(value), forKey: key, inScene: sceneID)
  }

  public func set(_ value: Double, forKey key: String, inScene sceneID: String) throws {
    guard value.isFinite else { throw SceneStorageStoreError.valueNotJSON(key: key) }
    try write(.double(value), forKey: key, inScene: sceneID)
  }

  public func set(_ value: String, forKey key: String, inScene sceneID: String) throws {
    try write(.string(value), forKey: key, inScene: sceneID)
  }

  /// Takes the value of `key` in the scene away, where it has one.
  public func removeValue(forKey key: String, inScene sceneID: String) throws {
    try write(nil, forKey: key, inScene: sceneID)
  }

  /// Takes all values of the scene away, in one write.
  public func removeScene(_ sceneID: String) throws {
    var updated = scenes
    updated[sceneID] = nil
    try commit(updated)
  }

  private func write(
    _ newValue: AppStorageValue?, forKey key: String, inScene sceneID: String
  ) throws {
    var values = scenes[sceneID] ?? [:]
    if newValue != nil, values[key] == nil,
      scenes.values.reduce(0, { $0 + $1.count }) >= maxEntries
    {
      throw SceneStorageStoreError.entryLimitExceeded(limit: maxEntries)
    }
    if let newValue, let held = values[key], held.isUnchanged(by: newValue) { return }
    values[key] = newValue
    var updated = scenes
    updated[sceneID] = values.isEmpty ? nil : values
    try commit(updated)
  }

  /// Makes the store hold `updated`: the JSON is made, refused over `maxFileBytes`, written to the file where there is
  /// one, and only then kept in memory.
  private func commit(_ updated: Scenes) throws {
    guard updated != scenes else { return }
    let json: Data
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      json = try encoder.encode(updated)
    } catch {
      throw SceneStorageStoreError.saveFailed(
        url: fileURL, reason: "the JSON was not encoded: \(error)")
    }
    guard json.count <= maxFileBytes else {
      throw SceneStorageStoreError.fileTooLarge(bytes: json.count, limit: maxFileBytes)
    }
    if let fileURL {
      do {
        let target = try symbolicLinkTarget(of: fileURL)
        try FileManager.default.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: target, options: .atomic)
      } catch {
        throw SceneStorageStoreError.saveFailed(url: fileURL, reason: "\(error)")
      }
    }
    scenes = updated
  }

  /// What the file at `url` holds, or nothing where there is no file. The size is checked before the file is read.
  private static func load(_ url: URL, maxEntries: Int, maxFileBytes: Int) throws -> Scenes {
    let target: URL
    do {
      target = try symbolicLinkTarget(of: url)
    } catch {
      throw SceneStorageStoreError.loadFailed(
        url: url, reason: "the link was not followed: \(error)")
    }
    guard FileManager.default.fileExists(atPath: target.path) else { return [:] }
    let scenes: Scenes
    do {
      guard let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
        throw SceneStorageStoreError.loadFailed(
          url: url, reason: "the size of the file was not read")
      }
      guard size <= maxFileBytes else {
        throw SceneStorageStoreError.loadFailed(
          url: url, reason: "the file is \(size) bytes, over the limit of \(maxFileBytes)")
      }
      scenes = try JSONDecoder().decode(Scenes.self, from: Data(contentsOf: target))
    } catch let error as SceneStorageStoreError {
      throw error
    } catch {
      throw SceneStorageStoreError.loadFailed(
        url: url, reason: "the file was not read as a JSON object of scenes: \(error)")
    }
    let count = scenes.values.reduce(0) { $0 + $1.count }
    guard count <= maxEntries else {
      throw SceneStorageStoreError.loadFailed(
        url: url, reason: "the file holds \(count) entries, over the limit of \(maxEntries)")
    }
    return scenes.filter { !$0.value.isEmpty }
  }
}

// MARK: - Environment

@MainActor
private struct SceneStorageStoreKey: EnvironmentKey {
  /// One store in memory for the whole process, so that a view with no store in its environment touches no file.
  static let defaultValue = SceneStorageStore()
}

@MainActor
private struct SceneIDKey: EnvironmentKey {
  static let defaultValue = "default"
}

extension EnvironmentValues {
  /// The store `@SceneStorage` reads and writes in this subtree: one in memory for the process where nothing put one.
  public var sceneStorageStore: SceneStorageStore {
    get { self[SceneStorageStoreKey.self] }
    set { self[SceneStorageStoreKey.self] = newValue }
  }

  /// The scene whose values `@SceneStorage` reads and writes in this subtree: `"default"` where nothing put one.
  /// Windows do not get one of their own by themselves.
  public var sceneID: String {
    get { self[SceneIDKey.self] }
    set { self[SceneIDKey.self] = newValue }
  }
}

// MARK: - @SceneStorage

/// A property wrapper that reads and writes a value of the `EnvironmentValues.sceneStorageStore` of the view, in the
/// scene `EnvironmentValues.sceneID` names.
///
/// `wrappedValue` is the value of the key where the scene holds one of its type, and the `wrappedValue` of the
/// initializer otherwise; an optional one is `nil` where the scene holds none, and setting it to `nil` takes the value
/// away. A write the store refuses or cannot persist is reported on standard error and leaves the value as it was.
/// Reading or writing before the view is mounted in a `ViewGraph` traps, as `@Environment` does.
@MainActor
@propertyWrapper
public struct SceneStorage<Value>: DynamicProperty {
  private let key: String
  private let read: @MainActor (SceneStorageStore, String) -> Value
  private let write: @MainActor (SceneStorageStore, String, Value) throws -> Void
  @Environment(\.sceneStorageStore) private var store: SceneStorageStore
  @Environment(\.sceneID) private var sceneID: String

  public init(wrappedValue: Value, _ key: String) where Value == Bool {
    self.init(
      key, read: { $0.bool(forKey: key, inScene: $1) ?? wrappedValue },
      write: { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(wrappedValue: Value, _ key: String) where Value == Int {
    self.init(
      key, read: { $0.int(forKey: key, inScene: $1) ?? wrappedValue },
      write: { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(wrappedValue: Value, _ key: String) where Value == Double {
    self.init(
      key, read: { $0.double(forKey: key, inScene: $1) ?? wrappedValue },
      write: { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(wrappedValue: Value, _ key: String) where Value == String {
    self.init(
      key, read: { $0.string(forKey: key, inScene: $1) ?? wrappedValue },
      write: { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(_ key: String) where Value == Bool? {
    self.init(
      key, read: { $0.bool(forKey: key, inScene: $1) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(_ key: String) where Value == Int? {
    self.init(
      key, read: { $0.int(forKey: key, inScene: $1) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(_ key: String) where Value == Double? {
    self.init(
      key, read: { $0.double(forKey: key, inScene: $1) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($2, forKey: key, inScene: $1) })
  }

  public init(_ key: String) where Value == String? {
    self.init(
      key, read: { $0.string(forKey: key, inScene: $1) },
      write: Self.takeAwayOrWrite(key: key) { try $0.set($2, forKey: key, inScene: $1) })
  }

  /// The write of an optional value: `nil` takes the value of `key` away, and a value is written by `write`.
  private static func takeAwayOrWrite<Wrapped>(
    key: String,
    _ write: @escaping @MainActor (SceneStorageStore, String, Wrapped) throws -> Void
  ) -> @MainActor (SceneStorageStore, String, Wrapped?) throws -> Void {
    { store, sceneID, value in
      if let value {
        try write(store, sceneID, value)
      } else {
        try store.removeValue(forKey: key, inScene: sceneID)
      }
    }
  }

  private init(
    _ key: String,
    read: @escaping @MainActor (SceneStorageStore, String) -> Value,
    write: @escaping @MainActor (SceneStorageStore, String, Value) throws -> Void
  ) {
    self.key = key
    self.read = read
    self.write = write
  }

  public var wrappedValue: Value {
    get { read(store, sceneID) }
    nonmutating set {
      do {
        try write(store, sceneID, newValue)
      } catch {
        FileHandle.standardError.write(
          Data(
            "PortableSwiftUI: @SceneStorage(\"\(key)\") of scene \"\(sceneID)\" was not written: \(error)\n"
              .utf8))
      }
    }
  }

  public var projectedValue: Binding<Value> {
    Binding(
      get: { self.wrappedValue },
      set: { self.wrappedValue = $0 })
  }
}
