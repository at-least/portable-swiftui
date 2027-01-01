/// What a test asks of the machine before it runs. Tests themselves have no `#if`.
public enum Machine: Sendable {
  #if os(Linux)
    public static let isLinux = true
  #else
    public static let isLinux = false
  #endif

  #if os(Windows)
    public static let isWindows = true
  #else
    public static let isWindows = false
  #endif

  /// The name of the folder under `Tests/Stage0ProbeTests/Snapshots/` that holds this system's own PNG baselines.
  #if os(Linux)
    public static let platformName = "linux"
  #elseif os(Windows)
    public static let platformName = "windows"
  #else
    #error("portable-swiftui supports Linux and Windows only")
  #endif
}
