import Foundation

/// The environment variables of the program, all of them: `openURL` starts programs, and `SystemRoot` and the directory
/// of the user's configuration are looked for among them. `AppLauncher` reads them once and passes them down.
func environmentOfProgram() -> [String: String] {
  ProcessInfo.processInfo.environment
}
