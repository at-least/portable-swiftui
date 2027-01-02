// MARK: - Commands

/// A declarative description of an app's menu commands, put on a scene by `Scene.commands(content:)`.
///
/// No menu bar shows them yet: the native menu bars of the systems come after `v1.0.0`. What an app declares is
/// resolved by `resolveCommands(from:)`.
@MainActor
public protocol Commands {
  associatedtype Body: Commands
  @CommandsBuilder @MainActor var body: Self.Body { get }
}

/// Ends the chain of `body`s, by the `body` that `Never` has as a `View`.
extension Never: Commands {}

/// A result builder that composes the commands of a `commands` block or a `Commands`.
@resultBuilder
public struct CommandsBuilder: Sendable {
  @MainActor
  public static func buildBlock() -> EmptyCommands {
    EmptyCommands()
  }

  @MainActor
  public static func buildBlock<C: Commands>(_ content: C) -> C {
    content
  }

  @MainActor
  public static func buildBlock<each C: Commands>(
    _ components: repeat each C
  ) -> TupleCommands<repeat each C> {
    TupleCommands(repeat each components)
  }

  @MainActor
  public static func buildOptional<C: Commands>(
    _ component: C?
  ) -> ConditionalCommands<C, EmptyCommands> {
    component.map { .first($0) } ?? .second(EmptyCommands())
  }

  @MainActor
  public static func buildEither<TrueContent: Commands, FalseContent: Commands>(
    first component: TrueContent
  ) -> ConditionalCommands<TrueContent, FalseContent> {
    .first(component)
  }

  @MainActor
  public static func buildEither<TrueContent: Commands, FalseContent: Commands>(
    second component: FalseContent
  ) -> ConditionalCommands<TrueContent, FalseContent> {
    .second(component)
  }

  @MainActor
  public static func buildLimitedAvailability<C: Commands>(_ content: C) -> C {
    content
  }
}

/// No command.
@MainActor
public struct EmptyCommands: Commands {
  public init() {}

  public var body: Never {
    fatalError("PortableSwiftUI: EmptyCommands is a primitive and has no body.")
  }
}

/// The commands of a `@CommandsBuilder` block of several, in the order written.
@MainActor
public struct TupleCommands<each C: Commands>: Commands {
  public var value: (repeat each C)

  public init(_ value: repeat each C) {
    self.value = (repeat each value)
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TupleCommands is structural and has no body.")
  }
}

/// The commands of the branch taken of an `if` or `switch` in a `@CommandsBuilder` block.
@MainActor
public enum ConditionalCommands<TrueContent: Commands, FalseContent: Commands>: Commands {
  case first(TrueContent)
  case second(FalseContent)

  public var body: Never {
    fatalError("PortableSwiftUI: ConditionalCommands is structural and has no body.")
  }
}

// MARK: - Groups and menus

/// A place among the standard menu items of an app.
public struct CommandGroupPlacement: Hashable, Sendable {
  private let name: String

  public static let appInfo = CommandGroupPlacement(name: "appInfo")
  public static let appSettings = CommandGroupPlacement(name: "appSettings")
  public static let newItem = CommandGroupPlacement(name: "newItem")
  public static let saveItem = CommandGroupPlacement(name: "saveItem")
  public static let importExport = CommandGroupPlacement(name: "importExport")
  public static let undoRedo = CommandGroupPlacement(name: "undoRedo")
  public static let pasteboard = CommandGroupPlacement(name: "pasteboard")
  public static let textEditing = CommandGroupPlacement(name: "textEditing")
  public static let sidebar = CommandGroupPlacement(name: "sidebar")
  public static let toolbar = CommandGroupPlacement(name: "toolbar")
  public static let windowSize = CommandGroupPlacement(name: "windowSize")
  public static let windowArrangement = CommandGroupPlacement(name: "windowArrangement")
  public static let help = CommandGroupPlacement(name: "help")
}

/// Items that replace a standard group of menu items, or go before or after it.
@MainActor
public struct CommandGroup<Content: View>: Commands {
  private let target: CommandMenuDescriptor.Target
  private let content: Content

  public init(
    replacing placement: CommandGroupPlacement, @ViewBuilder addition: () -> Content
  ) {
    self.target = .replacing(placement)
    self.content = addition()
  }

  public init(before placement: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {
    self.target = .before(placement)
    self.content = addition()
  }

  public init(after placement: CommandGroupPlacement, @ViewBuilder addition: () -> Content) {
    self.target = .after(placement)
    self.content = addition()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: CommandGroup is a primitive and has no body.")
  }
}

/// A menu of the app's own, named in the menu bar.
@MainActor
public struct CommandMenu<Content: View>: Commands {
  private let name: String
  private let content: Content

  public init(_ name: String, @ViewBuilder content: () -> Content) {
    self.name = name
    self.content = content()
  }

  public var body: Never {
    fatalError("PortableSwiftUI: CommandMenu is a primitive and has no body.")
  }
}

/// The standard commands of a sidebar: a group after `.sidebar`, with no item in it until there is a menu bar to
/// toggle a sidebar from.
@MainActor
public struct SidebarCommands: Commands {
  public init() {}

  public var body: CommandGroup<EmptyView> {
    CommandGroup(after: .sidebar) { EmptyView() }
  }
}

// MARK: - Resolution

/// One menu or group of items an app declares.
@MainActor
package struct CommandMenuDescriptor {
  package enum Target: Hashable, Sendable {
    case menu(String)
    case replacing(CommandGroupPlacement)
    case before(CommandGroupPlacement)
    case after(CommandGroupPlacement)
  }

  package var target: Target
  package var content: any View
}

/// The menus and groups of `commands`, in the order they are declared.
@MainActor
package func resolveCommands<C: Commands>(from commands: C) -> [CommandMenuDescriptor] {
  if let primitive = commands as? any PrimitiveCommands {
    return primitive.descriptors
  }
  return resolveCommands(from: commands.body)
}

@MainActor
private protocol PrimitiveCommands {
  var descriptors: [CommandMenuDescriptor] { get }
}

extension EmptyCommands: PrimitiveCommands {
  fileprivate var descriptors: [CommandMenuDescriptor] { [] }
}

extension TupleCommands: PrimitiveCommands {
  fileprivate var descriptors: [CommandMenuDescriptor] {
    var result: [CommandMenuDescriptor] = []
    for commands in repeat each value {
      result += resolveCommands(from: commands)
    }
    return result
  }
}

extension ConditionalCommands: PrimitiveCommands {
  fileprivate var descriptors: [CommandMenuDescriptor] {
    switch self {
    case .first(let commands): resolveCommands(from: commands)
    case .second(let commands): resolveCommands(from: commands)
    }
  }
}

extension CommandGroup: PrimitiveCommands {
  fileprivate var descriptors: [CommandMenuDescriptor] {
    [CommandMenuDescriptor(target: target, content: content)]
  }
}

extension CommandMenu: PrimitiveCommands {
  fileprivate var descriptors: [CommandMenuDescriptor] {
    [CommandMenuDescriptor(target: .menu(name), content: content)]
  }
}
