/// What a test asks of the machine before it runs. Tests themselves have no `#if`.
public enum Machine: Sendable {
  #if os(Linux)
    public static let isLinux = true
  #else
    public static let isLinux = false
  #endif
}
