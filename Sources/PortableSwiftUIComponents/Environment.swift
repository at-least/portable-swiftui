import Foundation

/// This process's environment, which `AppStorageStore.defaultConfigURL(appName:)` reads `XDG_CONFIG_HOME` and `APPDATA`
/// of where no environment is given. The process's environment is read in a file named Environment.swift alone, as
/// OneGate's rule environment-at-entry asks.
func processEnvironment() -> [String: String] {
  ProcessInfo.processInfo.environment
}
