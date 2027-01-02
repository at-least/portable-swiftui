public import PortableSwiftUI

/// Plain text that the app cuts, copies and pastes, read as `@Environment(\.clipboard)`. A window of an `App` has the
/// system's clipboard; any other view has one in memory, which reaches nothing outside the program.
@MainActor
public final class Clipboard {
  private let read: @MainActor () -> String
  private let write: @MainActor (String) -> Void

  /// A clipboard in memory, empty at first.
  public convenience init() {
    let memory = Memory()
    self.init(read: { memory.text }, write: { memory.text = $0 })
  }

  public init(
    read: @escaping @MainActor () -> String, write: @escaping @MainActor (String) -> Void
  ) {
    self.read = read
    self.write = write
  }

  /// The text on the clipboard, empty where there is none.
  public func getString() -> String {
    read()
  }

  public func setString(_ value: String) {
    write(value)
  }

  private final class Memory {
    var text = ""
  }
}

private struct ClipboardKey: EnvironmentKey {
  static let defaultValue = Clipboard()
}

extension EnvironmentValues {
  public var clipboard: Clipboard {
    get { self[ClipboardKey.self] }
    set { self[ClipboardKey.self] = newValue }
  }
}
