import Foundation

/// Reads the process environment for `PixelSnapshot`'s `SWIFT_ONE_UI_UPDATE_SNAPSHOTS` opt-in refresh flag.
func snapshotProcessEnvironment() -> [String: String] {
  ProcessInfo.processInfo.environment
}
