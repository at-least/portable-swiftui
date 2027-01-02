import Foundation

/// The environment variables of the program, all of them: `openURL` starts programs, and `SystemRoot` and the directory
/// of the user's configuration are looked for among them. A program's start (`App.main()`, a probe) reads them once and
/// gives them to `AppLauncher`, which reads none itself.
package func environmentOfProgram() -> [String: String] {
  ProcessInfo.processInfo.environment
}
