import Foundation

/// This process's whole environment, which a program it starts is given too.
func ownEnvironment() -> [String: String] {
  ProcessInfo.processInfo.environment
}
