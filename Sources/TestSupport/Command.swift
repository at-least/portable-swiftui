public import Foundation

public struct CommandError: Error, CustomStringConvertible {
  public let description: String
}

/// A program run to its end.
public struct Command: Sendable {
  public var program: String
  public var arguments: [String]
  /// Set over this process's own.
  public var environment: [String: String]
  public var folder: URL?

  public init(
    _ program: String, _ arguments: [String], environment: [String: String] = [:],
    in folder: URL? = nil
  ) {
    self.program = program
    self.arguments = arguments
    self.environment = environment
    self.folder = folder
  }

  /// What the program printed on both streams. It throws, with that, where the program fails or has not ended at the
  /// bound, at which it is killed with all that it started.
  public func output(within bound: Duration) async throws -> String {
    let log = FileManager.default.temporaryDirectory.appending(
      path: "command-\(UUID().uuidString).log")
    guard FileManager.default.createFile(atPath: log.path, contents: nil) else {
      throw CommandError(description: "no file could be made at \(log.path)")
    }
    defer { discard(log) }
    let writer = try FileHandle(forWritingTo: log)
    defer { writer.closeFile() }

    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.environment = ownEnvironment().merging(environment) { _, new in new }
    process.currentDirectoryURL = folder
    process.standardOutput = writer
    process.standardError = writer
    process.standardInput = FileHandle.nullDevice
    let (ends, end) = AsyncStream.makeStream(of: Void.self)
    process.terminationHandler = { _ in end.finish() }
    try process.run()

    let isInTime = await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        for await _ in ends {}
        return !Task.isCancelled
      }
      group.addTask {
        // A cancelled sleep is the other task having won.
        do { try await Task.sleep(for: bound) } catch { return true }
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
    // The whole group, which Foundation makes the program the leader of: the wait below lasts until the last process that
    // the program left behind has ended too.
    if !isInTime {
      #if os(Linux)
        kill(-process.processIdentifier, SIGKILL)
      #else
        process.terminate()
      #endif
    }
    process.waitUntilExit()
    let printed = String(decoding: try Data(contentsOf: log), as: UTF8.self)
    let line = ([program] + arguments).joined(separator: " ")
    guard isInTime else {
      throw CommandError(
        description: "\(line) had not ended after \(bound); it printed:\n\(printed)")
    }
    guard process.terminationStatus == 0 else {
      throw CommandError(
        description:
          "\(line) ended with status \(process.terminationStatus); it printed:\n\(printed)")
    }
    return printed
  }

  private func discard(_ file: URL) {
    do { try FileManager.default.removeItem(at: file) } catch {
      print("\(file.path) was left behind: \(error)")
    }
  }
}
