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
    /// A dedicated headless `labwc` Wayland compositor on a per-test unique socket, with an empty configuration: it
    /// relays `zwp_text_input_v3` to `zwp_input_method_v2`, which the wire-level IME probes need. The probe runs with
    /// `WAYLAND_DEBUG=1`, by which libwayland writes to the probe's stderr every message it sends and receives: the wire
    /// itself, which a test reads beside the lines the probe prints.
    case labwc
    /// `labwc` as above with two headless outputs, for what is made once per output.
    case labwcWithTwoOutputs
  }

  /// Runs the probe in a process of its own, as it owns that process's main thread, and prints what it measured. The
  /// probe is ended once it has run for `within`.
  public static func run(
    _ probe: String, on display: Display, within: Duration = .seconds(25)
  ) async throws -> ProbeReport {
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
      printed = try await Command(app, [probe]).output(within: within)
    case .wayland:
      #if os(Linux)
        printed = try await runUnderHeadlessWeston(app: app, arguments: [probe], within: within)
      #else
        throw CommandError(description: "headless weston is only available on Linux")
      #endif
    case .labwc, .labwcWithTwoOutputs:
      #if os(Linux)
        printed = try await runUnderHeadlessLabwc(
          app: app, arguments: [probe], outputs: display == .labwc ? 1 : 2, within: within)
      #else
        throw CommandError(description: "headless labwc is only available on Linux")
      #endif
    }
    let report = ProbeReport(printed)
    print("probe \(probe) on \(display):\n\(report)")
    return report
  }

  #if os(Linux)
    private static func runUnderHeadlessWeston(
      app: String, arguments: [String], within: Duration
    ) async throws -> String {
      let files = FileManager.default
      let runtimeDir = try runtimeDirectory(socketName: "wl")
      defer {
        try? files.removeItem(at: runtimeDir)
      }

      let socketPath = runtimeDir.appending(path: "wl").path
      let westonLog = runtimeDir.appending(path: "weston.log")

      let weston = Process()
      weston.executableURL = URL(filePath: "/usr/bin/weston")
      weston.arguments = [
        "--backend=headless",
        "--no-config",
        "--socket=wl",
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
        stopCompositor(weston)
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
          "WAYLAND_DISPLAY": "wl",
        ])
      return try await command.output(within: within)
    }

    /// `labwc` names its socket `wayland-0` itself and gives no option for another name. An empty configuration with
    /// Xwayland off keeps it from starting what no probe needs, and its output goes to a log the error names.
    private static func runUnderHeadlessLabwc(
      app: String, arguments: [String], outputs: Int, within: Duration
    ) async throws -> String {
      let files = FileManager.default
      let runtimeDir = try runtimeDirectory(socketName: "wayland-0")
      defer {
        try? files.removeItem(at: runtimeDir)
      }

      let configDir = runtimeDir.appending(path: "labwc")
      try files.createDirectory(at: configDir, withIntermediateDirectories: true)
      try "<labwc_config><core><xwayland>no</xwayland></core></labwc_config>".write(
        to: configDir.appending(path: "rc.xml"), atomically: true, encoding: .utf8)

      let socketPath = runtimeDir.appending(path: "wayland-0").path
      let labwcLog = runtimeDir.appending(path: "labwc.log")
      guard files.createFile(atPath: labwcLog.path, contents: nil) else {
        throw CommandError(description: "no file could be made at \(labwcLog.path)")
      }
      let labwcLogHandle = try FileHandle(forWritingTo: labwcLog)

      let labwc = Process()
      labwc.executableURL = URL(filePath: "/usr/bin/labwc")
      labwc.arguments = ["-C", configDir.path]
      labwc.environment = ownEnvironment().merging([
        "XDG_RUNTIME_DIR": runtimeDir.path,
        "WLR_BACKENDS": "headless",
        "WLR_RENDERER": "pixman",
        "WLR_HEADLESS_OUTPUTS": "\(outputs)",
        "WLR_LIBINPUT_NO_DEVICES": "1",
      ]) { _, new in new }
      labwc.standardOutput = labwcLogHandle
      labwc.standardError = labwcLogHandle
      labwc.standardInput = FileHandle.nullDevice
      try labwc.run()

      defer {
        stopCompositor(labwc)
        labwcLogHandle.closeFile()
      }

      let socketReady = try await waitForSocket(atPath: socketPath, process: labwc)
      guard socketReady else {
        let logText = (try? String(contentsOf: labwcLog, encoding: .utf8)) ?? "<no labwc log>"
        throw CommandError(
          description: "headless labwc did not create socket \(socketPath); log:\n\(logText)")
      }

      let command = Command(
        app, arguments,
        environment: [
          "XDG_RUNTIME_DIR": runtimeDir.path,
          "WAYLAND_DISPLAY": "wayland-0",
          "WAYLAND_DEBUG": "1",
        ])
      return try await command.output(within: within)
    }

    /// A directory of this run alone under the temporary folder, for the compositor's socket: its path stays under
    /// the 107 bytes of a Unix socket's `sun_path`, or `/tmp` is taken when the temporary folder's is longer.
    private static func runtimeDirectory(socketName: String) throws -> URL {
      let files = FileManager.default
      let shortID = String(UUID().uuidString.prefix(8))
      let candidateDir = files.temporaryDirectory.appending(path: "w-\(shortID)")
      let runtimeDir: URL
      if candidateDir.appending(path: socketName).path.utf8.count < 100 {
        runtimeDir = candidateDir
      } else {
        runtimeDir = URL(filePath: "/tmp/w-\(shortID)")
      }
      try files.createDirectory(
        at: runtimeDir, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      return runtimeDir
    }

    /// Ends the compositor by SIGTERM, which makes it take its socket away, and by SIGKILL on its process group
    /// when it has not ended a second later.
    private static func stopCompositor(_ compositor: Process) {
      if compositor.isRunning {
        compositor.terminate()
        let deadline = Date().addingTimeInterval(1.0)
        while compositor.isRunning && Date() < deadline {
          Thread.sleep(forTimeInterval: 0.01)
        }
      }
      if compositor.isRunning {
        kill(-compositor.processIdentifier, SIGKILL)
      }
      compositor.waitUntilExit()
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
