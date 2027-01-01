import Foundation

/// Reads this process's whole environment so `FileDialog` can inspect session bus settings and pass them to the portal
/// helper process.
func platformProcessEnvironment() -> [String: String] {
  ProcessInfo.processInfo.environment
}

/// The locale the compose table is taken from: `LC_ALL`, then `LC_CTYPE`, then `LANG`, the first of them that is set;
/// `C` when none is, whose table `libx11-data` holds too.
func platformComposeLocale() -> String {
  let environment = platformProcessEnvironment()
  for name in ["LC_ALL", "LC_CTYPE", "LANG"] {
    if let setting = environment[name], !setting.isEmpty {
      return setting
    }
  }
  return "C"
}
