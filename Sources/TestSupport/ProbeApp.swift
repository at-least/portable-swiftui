import Foundation

/// What one probe of Stage0ProbeApp measured: the `name=value` lines that it printed.
public struct ProbeReport: Sendable, CustomStringConvertible {
  public let description: String
  private let values: [String: String]

  init(_ printed: String) {
    description = printed
    let pairs = printed.split(separator: "\n").compactMap { line -> (String, String)? in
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
    /// SDL's driver without windows.
    case dummy
    /// The driver SDL chooses by itself. On macOS only its Cocoa driver waits in the application's run loop, which
    /// serves the main queue there.
    case system
    /// An X11 server of the run's own with no screen behind it.
    case virtual
  }

  /// Runs the probe in a process of its own, as it owns that process's main thread, and prints what it measured.
  public static func run(_ probe: String, on display: Display) async throws -> ProbeReport {
    // The build puts the program beside this module's resources.
    let app = Bundle.module.bundleURL.deletingLastPathComponent().appending(path: "Stage0ProbeApp")
      .path
    let command: Command
    switch display {
    case .dummy: command = Command(app, [probe], environment: ["SDL_VIDEODRIVER": "dummy"])
    case .system: command = Command(app, [probe])
    case .virtual:
      let screen = "-screen 0 1280x800x24 -nolisten tcp"
      command = Command(
        "/usr/bin/xvfb-run", ["--auto-servernum", "--server-args", screen, app, probe],
        environment: ["SDL_VIDEODRIVER": "x11"])
    }
    let report = ProbeReport(try await command.output(within: .seconds(20)))
    print("probe \(probe) on \(display):\n\(report)")
    return report
  }
}
