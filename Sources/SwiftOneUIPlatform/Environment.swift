import Foundation

/// Reads this process's whole environment so `FileDialog` can inspect session bus settings and pass them to the portal
/// helper process.
func platformProcessEnvironment() -> [String: String] {
  ProcessInfo.processInfo.environment
}
