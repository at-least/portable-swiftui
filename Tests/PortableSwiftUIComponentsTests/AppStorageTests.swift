import Foundation
import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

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

/// A view reading two values of the environment's store: `@AppStorage("count")` of `Int` and `@AppStorage("name")` of an
/// optional `String`, drawn into its accessibility value and handed out as `Binding`s.
private struct CounterView: View {
  @AppStorage("count") private var count = 0
  @AppStorage("name") private var name: String?
  let onBindings: @MainActor (Binding<Int>, Binding<String?>) -> Void

  var body: some View {
    onBindings($count, $name)
    return EmptyView()
      .accessibilityRole(.staticText)
      .accessibilityLabel("counter")
      .accessibilityValue("\(count)|\(name ?? "none")")
  }
}

/// A view reading `@AppStorage("count")` from the `store` of its own, where the environment holds another.
private struct OwnStoreView: View {
  @AppStorage(wrappedValue: 5, "count", store: Self.ownStore) private var count: Int
  static let ownStore = AppStorageStore()
  let onBindings: @MainActor (Binding<Int>) -> Void

  var body: some View {
    onBindings($count)
    return EmptyView()
      .accessibilityRole(.staticText)
      .accessibilityLabel("own")
      .accessibilityValue("\(count)")
  }
}

@MainActor
private func counterValue(_ surface: SurfaceID, in graph: ViewGraph, label: String = "counter")
  throws -> String?
{
  @MainActor func find(_ node: AccessibilityNode) -> AccessibilityNode? {
    if node.info.label == label { return node }
    for child in node.children {
      if let found = find(child) { return found }
    }
    return nil
  }
  return find(try #require(graph.accessibilityTree(for: surface)))?.info.value
}

@Suite struct AppStorageTests {
  @Test @MainActor
  func
    `Bool, Int, Double and String round-trip in a store in memory, and read as absent once taken away`()
    throws
  {
    let store = AppStorageStore()
    try store.set(true, forKey: "on")
    try store.set(42, forKey: "answer")
    try store.set(1.5, forKey: "scale")
    try store.set("Ann", forKey: "name")
    #expect(store.bool(forKey: "on") == true)
    #expect(store.int(forKey: "answer") == 42)
    #expect(store.double(forKey: "scale") == 1.5)
    #expect(store.string(forKey: "name") == "Ann")
    #expect(store.keys == ["answer", "name", "on", "scale"])
    #expect(store.fileURL == nil)

    // A type reads what is stored as that type alone.
    #expect(store.string(forKey: "answer") == nil)
    #expect(store.bool(forKey: "name") == nil)

    try store.removeValue(forKey: "scale")
    #expect(store.double(forKey: "scale") == nil)
    #expect(store.keys == ["answer", "name", "on"])
  }

  @Test @MainActor
  func `a number that is whole reads as Int and as Double, and a fractional one as Double alone`()
    throws
  {
    let store = AppStorageStore()
    try store.set(7.0, forKey: "whole")
    try store.set(2.5, forKey: "fraction")
    try store.set(3, forKey: "count")
    #expect(store.int(forKey: "whole") == 7)
    #expect(store.double(forKey: "whole") == 7)
    #expect(store.int(forKey: "fraction") == nil)
    #expect(store.double(forKey: "fraction") == 2.5)
    #expect(store.int(forKey: "count") == 3)
    #expect(store.double(forKey: "count") == 3)
    #expect(store.int(forKey: "missing") == nil)
  }

  @Test @MainActor
  func
    `a store of a file is read back by another store of the file, which holds JSON of the values`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let fileURL = directory.appending(path: "app/preferences.json")
      let store = try AppStorageStore(fileURL: fileURL)
      #expect(store.keys.isEmpty)
      try store.set(true, forKey: "on")
      try store.set(42, forKey: "answer")
      try store.set("Ann", forKey: "name")
      #expect(store.fileURL == fileURL)

      let json = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any])
      #expect(json["on"] as? Bool == true)
      #expect(json["answer"] as? Int == 42)
      #expect(json["name"] as? String == "Ann")

      let reopened = try AppStorageStore(fileURL: fileURL)
      #expect(reopened.bool(forKey: "on") == true)
      #expect(reopened.int(forKey: "answer") == 42)
      #expect(reopened.string(forKey: "name") == "Ann")
      try reopened.removeValue(forKey: "answer")
      let third = try AppStorageStore(fileURL: fileURL)
      #expect(third.keys == ["name", "on"])
    }
  }

  @Test @MainActor
  func `a file that is not a store is refused with its place and reason, and nothing is discarded`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let corrupt = directory.appending(path: "corrupt.json")
      try Data("{ not json".utf8).write(to: corrupt)
      let corruptError = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: corrupt)
      }
      guard case .loadFailed(let url, let reason) = corruptError else {
        Issue.record("expected .loadFailed, got \(corruptError)")
        return
      }
      #expect(url == corrupt)
      #expect(reason.contains("not a JSON object"))
      // The file is left as it was.
      #expect(try Data(contentsOf: corrupt) == Data("{ not json".utf8))

      let array = directory.appending(path: "array.json")
      try Data("[]".utf8).write(to: array)
      #expect(throws: AppStorageStoreError.self) { try AppStorageStore(fileURL: array) }

      let nested = directory.appending(path: "nested.json")
      try Data(#"{"a": [1, 2]}"#.utf8).write(to: nested)
      #expect(throws: AppStorageStoreError.self) { try AppStorageStore(fileURL: nested) }

      let oversized = directory.appending(path: "oversized.json")
      try Data(repeating: 0x20, count: 100).write(to: oversized)
      let oversizedError = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: oversized, maxFileBytes: 64)
      }
      guard case .loadFailed(_, let oversizedReason) = oversizedError else {
        Issue.record("expected .loadFailed, got \(oversizedError)")
        return
      }
      #expect(oversizedReason.contains("100 bytes, over the limit of 64"))

      let crowded = directory.appending(path: "crowded.json")
      try Data(#"{"a": 1, "b": 2, "c": 3}"#.utf8).write(to: crowded)
      let crowdedError = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: crowded, maxEntries: 2)
      }
      guard case .loadFailed(_, let crowdedReason) = crowdedError else {
        Issue.record("expected .loadFailed, got \(crowdedError)")
        return
      }
      #expect(crowdedReason.contains("3 entries, over the limit of 2"))
    }
  }

  @Test @MainActor
  func
    `a new key past maxEntries is refused and changes nothing, while a key the store has is written`()
    throws
  {
    let store = AppStorageStore(maxEntries: 2)
    try store.set(1, forKey: "a")
    try store.set(2, forKey: "b")
    #expect(throws: AppStorageStoreError.entryLimitExceeded(limit: 2)) {
      try store.set(3, forKey: "c")
    }
    #expect(store.keys == ["a", "b"])
    #expect(store.int(forKey: "c") == nil)
    try store.set(20, forKey: "b")
    #expect(store.int(forKey: "b") == 20)
    try store.removeValue(forKey: "a")
    try store.set(3, forKey: "c")
    #expect(store.keys == ["b", "c"])
  }

  @Test @MainActor
  func `a store whose JSON would pass maxFileBytes is refused, in memory and in a file alike`()
    async throws
  {
    let memory = AppStorageStore(maxFileBytes: 64)
    let memoryError = try #require(throws: AppStorageStoreError.self) {
      try memory.set(String(repeating: "x", count: 100), forKey: "long")
    }
    guard case .fileTooLarge(let bytes, let limit) = memoryError else {
      Issue.record("expected .fileTooLarge, got \(memoryError)")
      return
    }
    #expect(bytes > 64)
    #expect(limit == 64)
    #expect(memory.keys.isEmpty)

    try await withTemporaryDirectory { directory in
      let fileURL = directory.appending(path: "app/preferences.json")
      let store = try AppStorageStore(fileURL: fileURL, maxFileBytes: 64)
      #expect(throws: AppStorageStoreError.self) {
        try store.set(String(repeating: "x", count: 100), forKey: "long")
      }
      #expect(store.keys.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }
  }

  @Test @MainActor
  func `a Double that is NaN or infinite is refused, as JSON holds no such number`() throws {
    let store = AppStorageStore()
    #expect(throws: AppStorageStoreError.valueNotJSON(key: "scale")) {
      try store.set(Double.nan, forKey: "scale")
    }
    #expect(throws: AppStorageStoreError.valueNotJSON(key: "scale")) {
      try store.set(.infinity, forKey: "scale")
    }
    #expect(store.keys.isEmpty)
  }

  @Test @MainActor func `a write the store cannot persist throws and leaves the store as it was`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let blocked = directory.appending(path: "blocked")
      try Data("not a directory".utf8).write(to: blocked)
      let fileURL = blocked.appending(path: "preferences.json")
      let store = try AppStorageStore(fileURL: fileURL)
      #expect(throws: AppStorageStoreError.self) { try store.set(1, forKey: "count") }
      #expect(store.keys.isEmpty)
    }
  }

  @Test @MainActor
  func `defaultConfigURL is under the configuration directory the environment names`() {
    let named = AppStorageStore.defaultConfigURL(
      appName: "Demo",
      environment: ["XDG_CONFIG_HOME": "/base/config", "APPDATA": "C:\\base\\config"])
    #expect(named.lastPathComponent == "preferences.json")
    #expect(named.deletingLastPathComponent().lastPathComponent == "Demo")
    #expect(named.deletingLastPathComponent().deletingLastPathComponent().path.hasSuffix("config"))

    let empty = AppStorageStore.defaultConfigURL(
      appName: "Demo", environment: ["XDG_CONFIG_HOME": ""])
    #expect(empty.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
    #expect(empty.deletingLastPathComponent().lastPathComponent == "Demo")

    // A directory that is absolute on both systems is taken.
    let base = FileManager.default.temporaryDirectory.path
    let absolute = AppStorageStore.defaultConfigURL(
      appName: "Demo", environment: ["XDG_CONFIG_HOME": base, "APPDATA": base])
    #expect(absolute == URL(filePath: base).appending(path: "Demo/preferences.json"))
  }

  @Test @MainActor func `the environment's default store is one store in memory for the process`() {
    let store = EnvironmentValues().appStorageStore
    #expect(store === EnvironmentValues().appStorageStore)
    #expect(store.fileURL == nil)
  }

  @Test @MainActor
  func
    `a view reading AppStorage is rebuilt when the store is written, and writes it through its Bindings`()
    throws
  {
    let store = AppStorageStore()
    let graph = ViewGraph()
    var bindings: (count: Binding<Int>, name: Binding<String?>)?
    let surface = graph.addSurface(
      CounterView(onBindings: { bindings = ($0, $1) }).environment(\.appStorageStore, store))
    #expect(try counterValue(surface, in: graph) == "0|none")
    let (count, name) = try #require(bindings)

    // A write to the store rebuilds the view, with the default where the store holds nothing of the type.
    try store.set("x", forKey: "count")
    #expect(graph.update() == [surface])
    #expect(try counterValue(surface, in: graph) == "0|none")
    try store.set(3, forKey: "count")
    #expect(graph.update() == [surface])
    #expect(try counterValue(surface, in: graph) == "3|none")

    // A write of the value already held rebuilds nothing.
    try store.set(3, forKey: "count")
    #expect(graph.update().isEmpty)

    // The bindings write the store, which rebuilds the view.
    count.wrappedValue = 7
    #expect(store.int(forKey: "count") == 7)
    #expect(graph.update() == [surface])
    #expect(try counterValue(surface, in: graph) == "7|none")
    name.wrappedValue = "Ann"
    #expect(store.string(forKey: "name") == "Ann")
    #expect(graph.update() == [surface])
    #expect(try counterValue(surface, in: graph) == "7|Ann")
    name.wrappedValue = nil
    #expect(store.string(forKey: "name") == nil)
    #expect(graph.update() == [surface])
    #expect(try counterValue(surface, in: graph) == "7|none")
    #expect(store.keys == ["count"])
  }

  @Test @MainActor func `AppStorage names its own store over the environment's`() throws {
    let store = AppStorageStore()
    var binding: Binding<Int>?
    let graph = ViewGraph()
    let surface = graph.addSurface(
      OwnStoreView(onBindings: { binding = $0 }).environment(\.appStorageStore, store))
    let count = try #require(binding)
    count.wrappedValue = 9
    #expect(OwnStoreView.ownStore.int(forKey: "count") == 9)
    #expect(store.keys.isEmpty)
    #expect(graph.update() == [surface])
    #expect(try counterValue(surface, in: graph, label: "own") == "9")
  }

  @Test @MainActor
  func `what a view writes through AppStorage is in the file, for the next launch to read`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let fileURL = directory.appending(path: "app/preferences.json")
      let store = try AppStorageStore(fileURL: fileURL)
      var bindings: (count: Binding<Int>, name: Binding<String?>)?
      let graph = ViewGraph()
      let surface = graph.addSurface(
        CounterView(onBindings: { bindings = ($0, $1) }).environment(\.appStorageStore, store))
      let (count, name) = try #require(bindings)
      count.wrappedValue = 12
      name.wrappedValue = "Bo"
      #expect(graph.update() == [surface])

      let nextLaunch = try AppStorageStore(fileURL: fileURL)
      #expect(nextLaunch.int(forKey: "count") == 12)
      #expect(nextLaunch.string(forKey: "name") == "Bo")
    }
  }

  @Test @MainActor
  func `a store of a symbolic link writes its target and the link stays, a dangling one too`()
    async throws
  {
    try await withTemporaryDirectory { directory in
      let files = FileManager.default
      let real = directory.appending(path: "real.json")
      try Data(#"{"a": 1}"#.utf8).write(to: real)
      let link = directory.appending(path: "link.json")
      try files.createSymbolicLink(atPath: link.path, withDestinationPath: "real.json")
      try AppStorageStore(fileURL: link).set(2, forKey: "a")
      #expect(try files.destinationOfSymbolicLink(atPath: link.path) == "real.json")
      #expect(try AppStorageStore(fileURL: real).int(forKey: "a") == 2)

      let dangling = directory.appending(path: "dangling.json")
      try files.createSymbolicLink(atPath: dangling.path, withDestinationPath: "made/new.json")
      try AppStorageStore(fileURL: dangling).set(3, forKey: "a")
      #expect(try files.destinationOfSymbolicLink(atPath: dangling.path) == "made/new.json")
      let made = directory.appending(path: "made/new.json")
      #expect(try AppStorageStore(fileURL: made).int(forKey: "a") == 3)
    }
  }

  @Test @MainActor
  func `a link to a name that starts with a tilde is read beside the link`() async throws {
    try await withTemporaryDirectory { directory in
      let link = directory.appending(path: "link.json")
      try FileManager.default.createSymbolicLink(
        atPath: link.path, withDestinationPath: "~kept.json")
      try AppStorageStore(fileURL: link).set(1, forKey: "a")
      let beside = directory.appending(path: "~kept.json")
      #expect(FileManager.default.fileExists(atPath: beside.path))
    }
  }

  @Test @MainActor
  func `a loop of symbolic links is refused when the store is made`() async throws {
    try await withTemporaryDirectory { directory in
      let files = FileManager.default
      let first = directory.appending(path: "first.json")
      let second = directory.appending(path: "second.json")
      try files.createSymbolicLink(atPath: first.path, withDestinationPath: "second.json")
      try files.createSymbolicLink(atPath: second.path, withDestinationPath: "first.json")
      let error = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: first)
      }
      #expect(error.description.contains("symbolic links"))
      #expect(try files.destinationOfSymbolicLink(atPath: first.path) == "second.json")
    }
  }

  @Test @MainActor
  func `the size limit of a file holds through a symbolic link`() async throws {
    try await withTemporaryDirectory { directory in
      let real = directory.appending(path: "real.json")
      try Data(repeating: 0x20, count: 100).write(to: real)
      let link = directory.appending(path: "link.json")
      try FileManager.default.createSymbolicLink(
        atPath: link.path, withDestinationPath: "real.json")
      let error = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: link, maxFileBytes: 64)
      }
      #expect(error.description.contains("100 bytes, over the limit of 64"))
    }
  }

  @Test @MainActor
  func `a whole Double set again after a reload writes nothing and tells nobody`() async throws {
    try await withTemporaryDirectory { directory in
      let fileURL = directory.appending(path: "preferences.json")
      let written = Data(#"{"n":2}"#.utf8)
      try written.write(to: fileURL)
      let store = try AppStorageStore(fileURL: fileURL)
      try await confirmation(expectedCount: 0) { told in
        withObservationTracking {
          _ = store.double(forKey: "n")
        } onChange: {
          told()
        }
        try store.set(2.0, forKey: "n")
        try store.set(2, forKey: "n")
      }
      #expect(try Data(contentsOf: fileURL) == written)
    }
  }

  @Test @MainActor func `a relative configuration directory is ignored`() {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let url = AppStorageStore.defaultConfigURL(
      appName: "Demo",
      environment: ["XDG_CONFIG_HOME": "relative/config", "APPDATA": "relative/config"])
    #expect(url.path.hasPrefix(home))
    #expect(!url.path.contains("relative"))
  }

  @Test @MainActor
  func `a number out of range is refused with what the decoder says of it`() async throws {
    try await withTemporaryDirectory { directory in
      let fileURL = directory.appending(path: "preferences.json")
      try Data(#"{"n":1e400}"#.utf8).write(to: fileURL)
      let error = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: fileURL)
      }
      #expect(error.description.contains("1e400"))
    }
  }

  @Test @MainActor
  func `a fraction and a whole number past Int's range are read back as Doubles`() async throws {
    try await withTemporaryDirectory { directory in
      let fileURL = directory.appending(path: "preferences.json")
      try Data(#"{"a":1.5,"b":99999999999999999999}"#.utf8).write(to: fileURL)
      let store = try AppStorageStore(fileURL: fileURL)
      #expect(store.double(forKey: "a") == 1.5)
      #expect(store.double(forKey: "b") == 1e20)
      #expect(store.int(forKey: "b") == nil)
    }
  }
}

private let mkfifo = "/usr/bin/mkfifo"

/// Awaited and not waited for: `Process.waitUntilExit` runs the run loop inside the main actor's job.
@MainActor
private func makeFIFO(at url: URL) async throws {
  let process = Process()
  process.executableURL = URL(filePath: mkfifo)
  process.arguments = [url.path]
  let status: Int32 = try await withCheckedThrowingContinuation { continuation in
    process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
    do {
      try process.run()
    } catch {
      process.terminationHandler = nil
      continuation.resume(throwing: error)
    }
  }
  try #require(status == 0)
}

private func fileType(at url: URL) throws -> FileAttributeType? {
  try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
}

@Suite struct AppStorageFileTests {
  @Test(arguments: [#"{"name":null}"#, #"{"a":1,"name":null}"#])
  @MainActor
  func `a stored null is refused with what a stored value can be`(json: String) async throws {
    try await withTemporaryDirectory { directory in
      let url = directory.appending(path: "preferences.json")
      try Data(json.utf8).write(to: url)
      let error = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: url)
      }
      #expect(error.description.contains("A stored value is a Bool, a number or a String"))
    }
  }

  @Test(.enabled(if: FileManager.default.fileExists(atPath: mkfifo), "a FIFO is made by mkfifo"))
  @MainActor
  func `a write over a FIFO is refused and the FIFO stays`() async throws {
    try await withTemporaryDirectory { directory in
      let url = directory.appending(path: "preferences.json")
      let store = try AppStorageStore(fileURL: url)
      try await makeFIFO(at: url)
      let error = try #require(throws: AppStorageStoreError.self) {
        try store.set(1, forKey: "count")
      }
      #expect(error.description.contains("not a regular file"))
      #expect(store.keys.isEmpty)
      #expect(try fileType(at: url) != .typeRegular)
    }
  }

  @Test(
    .enabled(if: FileManager.default.fileExists(atPath: "/usr/bin/env"), "the mode is a POSIX one"))
  @MainActor
  func `a write keeps the permissions of the file it replaces`() async throws {
    try await withTemporaryDirectory { directory in
      let files = FileManager.default
      let url = directory.appending(path: "preferences.json")
      try Data("{}".utf8).write(to: url)
      // Neither the mode of a temporary file (0o600) nor that of a new one under the usual umask (0o644).
      try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
      try AppStorageStore(fileURL: url).set(1, forKey: "count")
      let mode = try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
      #expect(mode == 0o640)
    }
  }
}

@Suite struct BoundedStoreReadTests {
  private static let proc = "/proc/cpuinfo"

  @Test(
    .enabled(
      if: FileManager.default.fileExists(atPath: proc), "Linux has regular files of size zero"))
  @MainActor
  func `a file that says it is empty is read no further than the limit`() throws {
    let url = URL(filePath: Self.proc)
    let preferences = try #require(throws: AppStorageStoreError.self) {
      try AppStorageStore(fileURL: url, maxFileBytes: 64)
    }
    #expect(preferences.description.contains("over the limit of 64"))
    let scenes = try #require(throws: SceneStorageStoreError.self) {
      try SceneStorageStore(fileURL: url, maxFileBytes: 64)
    }
    #expect(scenes.description.contains("over the limit of 64"))
  }

  @Test(arguments: [7, 100_007, Int.max])
  @MainActor
  func `a file of the limit or under it is read whole`(limit: Int) async throws {
    try await withTemporaryDirectory { directory in
      let url = directory.appending(path: "preferences.json")
      // Longer than one chunk of the read where the limit lets it be.
      let padding = String(repeating: " ", count: limit == 100_007 ? 100_000 : 0)
      try Data(#"{"n":2}\#(padding)"#.utf8).write(to: url)
      #expect(try AppStorageStore(fileURL: url, maxFileBytes: limit).int(forKey: "n") == 2)
    }
  }
}

@Suite struct NonRegularFileTests {
  private static let hasFIFOs = FileManager.default.fileExists(atPath: mkfifo)

  @Test(.enabled(if: hasFIFOs, "a FIFO is made by mkfifo"), .timeLimit(.minutes(1)))
  @MainActor
  func `a store of a FIFO is refused at once`() async throws {
    try await withTemporaryDirectory { directory in
      let url = directory.appending(path: "store.json")
      try await makeFIFO(at: url)
      let preferences = try #require(throws: AppStorageStoreError.self) {
        try AppStorageStore(fileURL: url)
      }
      #expect(preferences.description.contains("not a regular file"))
      let scenes = try #require(throws: SceneStorageStoreError.self) {
        try SceneStorageStore(fileURL: url)
      }
      #expect(scenes.description.contains("not a regular file"))
    }
  }

  @Test(.enabled(if: hasFIFOs, "a FIFO is made by mkfifo"))
  @MainActor
  func `a scene store's write over a FIFO is refused and the FIFO stays`() async throws {
    try await withTemporaryDirectory { directory in
      let url = directory.appending(path: "scenes.json")
      let store = try SceneStorageStore(fileURL: url)
      try await makeFIFO(at: url)
      let error = try #require(throws: SceneStorageStoreError.self) {
        try store.set(1, forKey: "count", inScene: "a")
      }
      #expect(error.description.contains("not a regular file"))
      #expect(store.sceneIDs.isEmpty)
      #expect(try fileType(at: url) != .typeRegular)
    }
  }

  @Test(.enabled(if: hasFIFOs, "a FIFO is made by mkfifo"))
  @MainActor
  func `a fileExporter's write over a FIFO is refused and the FIFO stays`() async throws {
    try await withTemporaryDirectory { directory in
      let url = directory.appending(path: "export.txt")
      try await makeFIFO(at: url)
      let handler = FileDialogHandler(
        open: { _ in .failure(CancellationError()) }, save: { _ in .success(url) })
      let (outcomes, continuation) = AsyncStream.makeStream(of: Result<URL, any Error>.self)
      var isPresented = true
      let graph = ViewGraph()
      _ = graph.addSurface(
        Color.clear
          .fileExporter(
            isPresented: Binding(get: { isPresented }, set: { isPresented = $0 }),
            document: ExportedBytes(), contentType: .plainText,
            onCompletion: { continuation.yield($0) }
          )
          .environment(\.fileDialogHandler, handler))
      graph.update()
      var iterator = outcomes.makeAsyncIterator()
      let outcome = await iterator.next()
      guard case .failure(let error)? = outcome else {
        Issue.record(
          "fileExporter onto a FIFO reported \(String(describing: outcome)), wanted .failure")
        return
      }
      #expect("\(error)".contains("not a regular file"))
      #expect(try fileType(at: url) != .typeRegular)
    }
  }

  @Test func `of several spellings of a Windows variable the first in order is taken`() {
    // Every spelling of "APPDATA" but that one, so that a lookup in the dictionary's own order would seldom pick right.
    let spellings = (1..<64).map { mask in
      String(
        "APPDATA".prefix(6).enumerated().map { index, letter in
          mask & (1 << index) == 0 ? letter : Character(letter.lowercased())
        }) + "A"
    }
    let environment = Dictionary(uniqueKeysWithValues: spellings.map { ($0, $0) })
    #expect(windowsEnvironmentValue("APPDATA", in: environment) == spellings.min())
  }

  @Test(
    .enabled(if: FileManager.default.fileExists(atPath: "/usr/bin/env"), "the mode is a POSIX one"))
  @MainActor
  func `a fileExporter's write keeps the permissions of the file it replaces`() async throws {
    try await withTemporaryDirectory { directory in
      let files = FileManager.default
      let url = directory.appending(path: "export.txt")
      try Data("old".utf8).write(to: url)
      try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
      let handler = FileDialogHandler(
        open: { _ in .failure(CancellationError()) }, save: { _ in .success(url) })
      let (outcomes, continuation) = AsyncStream.makeStream(of: Result<URL, any Error>.self)
      var isPresented = true
      let graph = ViewGraph()
      _ = graph.addSurface(
        Color.clear
          .fileExporter(
            isPresented: Binding(get: { isPresented }, set: { isPresented = $0 }),
            document: ExportedBytes(), contentType: .plainText,
            onCompletion: { continuation.yield($0) }
          )
          .environment(\.fileDialogHandler, handler))
      graph.update()
      var iterator = outcomes.makeAsyncIterator()
      let outcome = await iterator.next()
      guard case .success? = outcome else {
        Issue.record("fileExporter reported \(String(describing: outcome)), wanted .success")
        return
      }
      #expect(try Data(contentsOf: url) == Data("new".utf8))
      let mode = try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
      #expect(mode == 0o640)
    }
  }

  @Test func `Windows variables are found whatever their case, and SystemRoot is to be absolute`() {
    #expect(windowsEnvironmentValue("APPDATA", in: ["AppData": "x"]) == "x")
    #expect(windowsEnvironmentValue("APPDATA", in: ["APPDATA": "x", "appdata": "y"]) == "x")
    #expect(windowsEnvironmentValue("APPDATA", in: [:]) == nil)
    #expect(windowsSystemRoot(in: ["SYSTEMROOT": "C:\\Windows"]) == "C:\\Windows")
    for root in ["", "Windows", "C:Windows", "\\Windows"] {
      #expect(windowsSystemRoot(in: ["SystemRoot": root]) == nil)
    }
  }
}

private struct ExportedBytes: FileDocument {
  static let readableContentTypes: [UTType] = [.plainText]

  init() {}
  init(data: Data) throws {}

  func serialize() throws -> Data {
    Data("new".utf8)
  }
}
