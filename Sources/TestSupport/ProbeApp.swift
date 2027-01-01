import Foundation

/// What one probe of Stage0ProbeApp measured: the `name=value` lines that it printed.
public struct ProbeReport: Sendable, CustomStringConvertible {
  public let description: String
  private let values: [String: String]

  /// Makes the report of what a probe printed, whose lines end as the system writes them: `\n` on Linux, and `\r\n`
  /// on Windows, where a text-mode stream ends each of `print`'s `\n` with a carriage return. `"\r\n"` is one grapheme
  /// cluster, which is not `"\n"`, so the lines are split at every newline character.
  public init(_ printed: String) {
    description = printed
    let pairs = printed.split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
      let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
    }
    values = Dictionary(pairs) { _, last in last }
  }

  public func text(_ name: String) throws -> String {
    guard let value = values[name] else {
      throw CommandError(
        description: "the probe printed no line \(name)=; it printed:\n\(description)")
    }
    return value
  }

  public func number(_ name: String) throws -> Double {
    let value = try text(name)
    guard let number = Double(value) else {
      throw CommandError(description: "the probe's \(name) is no number: \(value)")
    }
    return number
  }
}

public enum ProbeApp: Sendable {
  public enum Display: Sendable {
    /// No Wayland compositor (for pure Vulkan/font/memory probes that open no window).
    case headless
    /// A dedicated headless `weston` Wayland compositor on a per-test unique socket.
    case wayland
  }

  /// Runs the probe in a process of its own, as it owns that process's main thread, and prints what it measured.
  public static func run(_ probe: String, on display: Display) async throws -> ProbeReport {
    // The build puts the program beside this module's resources.
    #if os(Windows)
      let executableName = "Stage0ProbeApp.exe"
    #else
      let executableName = "Stage0ProbeApp"
    #endif
    let app = Bundle.module.bundleURL.deletingLastPathComponent().appending(path: executableName)
      .path
    let printed: String
    switch display {
    case .headless:
      printed = try await Command(app, [probe]).output(within: .seconds(25))
    case .wayland:
      #if os(Linux)
        printed = try await runUnderHeadlessWeston(app: app, arguments: [probe])
      #else
        throw CommandError(description: "headless weston is only available on Linux")
      #endif
    }
    let report = ProbeReport(printed)
    print("probe \(probe) on \(display):\n\(report)")
    return report
  }

  #if os(Linux)
    private static func runUnderHeadlessWeston(app: String, arguments: [String]) async throws
      -> String
    {
      let files = FileManager.default
      let shortID = String(UUID().uuidString.prefix(8))
      let socketName = "wl"
      let candidateDir = files.temporaryDirectory.appending(path: "w-\(shortID)")
      // Unix domain socket paths (sun_path) are limited to 107 bytes + NUL.
      let runtimeDir: URL
      if candidateDir.appending(path: socketName).path.utf8.count < 100 {
        runtimeDir = candidateDir
      } else {
        runtimeDir = URL(filePath: "/tmp/w-\(shortID)")
      }
      try files.createDirectory(
        at: runtimeDir, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      defer {
        try? files.removeItem(at: runtimeDir)
      }

      let socketPath = runtimeDir.appending(path: socketName).path
      let westonLog = runtimeDir.appending(path: "weston.log")

      let weston = Process()
      weston.executableURL = URL(filePath: "/usr/bin/weston")
      weston.arguments = [
        "--backend=headless",
        "--no-config",
        "--socket=\(socketName)",
        "--width=1280",
        "--height=800",
        "--idle-time=0",
        "--log=\(westonLog.path)",
      ]
      weston.environment = ownEnvironment().merging([
        "XDG_RUNTIME_DIR": runtimeDir.path
      ]) { _, new in new }
      weston.standardOutput = FileHandle.nullDevice
      weston.standardError = FileHandle.nullDevice
      weston.standardInput = FileHandle.nullDevice
      try weston.run()

      defer {
        stopWeston(weston)
      }

      let socketReady = try await waitForSocket(atPath: socketPath, process: weston)
      guard socketReady else {
        let logText = (try? String(contentsOf: westonLog, encoding: .utf8)) ?? "<no weston log>"
        throw CommandError(
          description: "headless weston did not create socket \(socketPath); log:\n\(logText)")
      }

      let command = Command(
        app, arguments,
        environment: [
          "XDG_RUNTIME_DIR": runtimeDir.path,
          "WAYLAND_DISPLAY": socketName,
        ])
      return try await command.output(within: .seconds(25))
    }

    private static func stopWeston(_ weston: Process) {
      if weston.isRunning {
        weston.terminate()
        let deadline = Date().addingTimeInterval(1.0)
        while weston.isRunning && Date() < deadline {
          Thread.sleep(forTimeInterval: 0.01)
        }
      }
      if weston.isRunning {
        kill(-weston.processIdentifier, SIGKILL)
      }
      weston.waitUntilExit()
    }

    private static func waitForSocket(atPath path: String, process: Process) async throws -> Bool {
      let files = FileManager.default
      for _ in 0..<500 {
        if files.fileExists(atPath: path) { return true }
        if !process.isRunning { return false }
        try await Task.sleep(for: .milliseconds(10))
      }
      return files.fileExists(atPath: path)
    }
  #endif
}
