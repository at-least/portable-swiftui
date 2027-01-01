import Foundation

/// Reads the process environment for `PixelSnapshot`'s `PORTABLE_SWIFTUI_UPDATE_SNAPSHOTS` opt-in refresh flag.
func snapshotProcessEnvironment() -> [String: String] {
  ProcessInfo.processInfo.environment
}
