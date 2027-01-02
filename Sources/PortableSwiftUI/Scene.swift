public import Observation

// MARK: - Scene and App

/// A declarative description of an app's windows.
///
/// A scene is read once, when the app is launched, by `resolveScenes(from:)`: what a condition in a `body` was then
/// decides which scenes the app has, and a later change of it adds and removes none. Each `WindowGroup` and `Window`
/// opens one window at the launch, a `Settings` none, and a `MenuBarExtra` is an item of the menu bar, shown nowhere
/// yet; `EnvironmentValues.openWindow` opens windows later. The views inside a window follow their state as any view
/// does.
@MainActor
public protocol Scene {
  associatedtype Body: Scene
  @SceneBuilder @MainActor var body: Self.Body { get }
}

/// The program itself: its `body` names the windows it opens. `@State` of an app or of a scene of one's own is kept as
/// long as the app runs and shared by its windows.
@MainActor
public protocol App {
  associatedtype Body: Scene
  @SceneBuilder @MainActor var body: Self.Body { get }
  init()
}

/// Ends the chain of `body`s, by the `body` that `Never` has as a `View`.
extension Never: Scene {}

// MARK: - SceneBuilder

/// A result builder that composes the scenes of an `App` or a `Scene`.
@resultBuilder
public struct SceneBuilder: Sendable {
  @MainActor
  public static func buildBlock() -> EmptyScene {
    EmptyScene()
  }

  @MainActor
  public static func buildBlock<S: Scene>(_ content: S) -> S {
    content
  }

  @MainActor
  public static func buildBlock<each S: Scene>(
    _ components: repeat each S
  ) -> TupleScene<repeat each S> {
    TupleScene(repeat each components)
  }

  @MainActor
  public static func buildOptional<S: Scene>(_ component: S?) -> ConditionalScene<S, EmptyScene> {
    component.map { .first($0) } ?? .second(EmptyScene())
  }

  @MainActor
  public static func buildEither<TrueContent: Scene, FalseContent: Scene>(
    first component: TrueContent
  ) -> ConditionalScene<TrueContent, FalseContent> {
    .first(component)
  }

  @MainActor
  public static func buildEither<TrueContent: Scene, FalseContent: Scene>(
    second component: FalseContent
  ) -> ConditionalScene<TrueContent, FalseContent> {
    .second(component)
  }

  @MainActor
  public static func buildLimitedAvailability<S: Scene>(_ content: S) -> S {
    content
  }
}

// MARK: - Primitive scenes

/// A scene that opens no window.
@MainActor
public struct EmptyScene: Scene {
  public init() {}

  public var body: Never {
    fatalError("PortableSwiftUI: EmptyScene is a primitive scene and has no body.")
  }
}

/// The scenes of a `@SceneBuilder` block of several, in the order written.
@MainActor
public struct TupleScene<each S: Scene>: Scene {
  public var value: (repeat each S)

  public init(_ value: repeat each S) {
    self.value = (repeat each value)
  }

  public var body: Never {
    fatalError("PortableSwiftUI: TupleScene is a structural scene and has no body.")
  }
}

/// The scene of the branch taken of an `if` or `switch` in a `@SceneBuilder` block.
@MainActor
public enum ConditionalScene<TrueContent: Scene, FalseContent: Scene>: Scene {
  case first(TrueContent)
  case second(FalseContent)

  public var body: Never {
    fatalError("PortableSwiftUI: ConditionalScene is a structural scene and has no body.")
  }
}

/// The value a window of a `WindowGroup` for a type of data was opened for. The window's view reads and writes it
/// through its `Binding`.
@MainActor
@Observable
package final class PresentedWindowValue {
  package var value: AnyHashable?

  package init(_ value: AnyHashable? = nil) {
    self.value = value
  }
}

/// A window showing `content`, of which `openWindow(id:)` opens further ones. One without a title is titled by the
/// program's name.
@MainActor
public struct WindowGroup<Content: View>: Scene {
  internal let title: String?
  internal let id: String?
  /// The type of the values its windows are opened for, or `nil` for a group of no data.
  internal let valueType: ObjectIdentifier?
  internal let content: @MainActor (PresentedWindowValue) -> Content

  public init(@ViewBuilder content: @escaping @MainActor () -> Content) {
    self.init(optionalTitle: nil, optionalID: nil, content: content)
  }

  public init(_ title: String, @ViewBuilder content: @escaping @MainActor () -> Content) {
    self.init(optionalTitle: title, optionalID: nil, content: content)
  }

  public init(
    _ title: String, id: String, @ViewBuilder content: @escaping @MainActor () -> Content
  ) {
    self.init(optionalTitle: title, optionalID: id, content: content)
  }

  public init(id: String, @ViewBuilder content: @escaping @MainActor () -> Content) {
    self.init(optionalTitle: nil, optionalID: id, content: content)
  }

  /// A group whose windows are each opened for a value of `type`, by `openWindow(id:value:)` or `openWindow(value:)`.
  /// The binding is `nil` in the window opened at the launch and in one opened by `openWindow(id:)`.
  public init<Data: Codable & Hashable & Sendable>(
    id: String, for type: Data.Type,
    @ViewBuilder content: @escaping @MainActor (Binding<Data?>) -> Content
  ) {
    self.init(optionalTitle: nil, optionalID: id, for: type, content: content)
  }

  public init<Data: Codable & Hashable & Sendable>(
    _ title: String, id: String, for type: Data.Type,
    @ViewBuilder content: @escaping @MainActor (Binding<Data?>) -> Content
  ) {
    self.init(optionalTitle: title, optionalID: id, for: type, content: content)
  }

  /// A group with no `id`, whose windows `openWindow(value:)` opens for a value of `type`. The binding is `nil` in the
  /// window opened at the launch.
  public init<Data: Codable & Hashable & Sendable>(
    for type: Data.Type, @ViewBuilder content: @escaping @MainActor (Binding<Data?>) -> Content
  ) {
    self.init(optionalTitle: nil, optionalID: nil, for: type, content: content)
  }

  public init<Data: Codable & Hashable & Sendable>(
    _ title: String, for type: Data.Type,
    @ViewBuilder content: @escaping @MainActor (Binding<Data?>) -> Content
  ) {
    self.init(optionalTitle: title, optionalID: nil, for: type, content: content)
  }

  private init(
    optionalTitle: String?, optionalID: String?, content: @escaping @MainActor () -> Content
  ) {
    self.title = optionalTitle
    self.id = optionalID
    self.valueType = nil
    self.content = { _ in content() }
  }

  private init<Data: Codable & Hashable & Sendable>(
    optionalTitle: String?, optionalID: String?, for type: Data.Type,
    content: @escaping @MainActor (Binding<Data?>) -> Content
  ) {
    self.title = optionalTitle
    self.id = optionalID
    self.valueType = ObjectIdentifier(type)
    self.content = { presented in
      content(
        Binding(
          get: { presented.value?.base as? Data },
          set: { presented.value = $0.map { AnyHashable($0) } }))
    }
  }

  public var body: Never {
    fatalError("PortableSwiftUI: WindowGroup is a primitive scene and has no body.")
  }
}

/// A scene of one window at most: `openWindow(id:)` opens it where it is closed and does nothing where it is open.
@MainActor
public struct Window<Content: View>: Scene {
  internal let title: String
  internal let id: String
  internal let content: @MainActor () -> Content

  public init(_ title: String, id: String, @ViewBuilder content: @escaping @MainActor () -> Content)
  {
    self.title = title
    self.id = id
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Window is a primitive scene and has no body.")
  }
}

/// The app's settings window, of one window at most. It is not opened at the launch: `openWindow(id: "settings")` opens
/// it, the id being reserved for it (of two scenes of one id, the one declared first is opened).
@MainActor
public struct Settings<Content: View>: Scene {
  internal let content: @MainActor () -> Content

  public init(@ViewBuilder content: @escaping @MainActor () -> Content) {
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: Settings is a primitive scene and has no body.")
  }
}

// MARK: - Menu bar extras

/// A scene that puts one item in the menu bar of the system: it shows `label` there and `content` where the item is
/// chosen, as the items of a menu under the `.menu` style or in a window of its own under the `.window` style
/// (`Scene.menuBarExtraStyle(_:)`, `.menu` where none is named). It opens no window at the launch and `openWindow`
/// opens none for it.
///
/// `MenuBarExtra("Sync", systemImage: "arrow.clockwise") { ... }` shows the symbol `systemImage` names as its label,
/// the type of `Label` being `Image` as it is in SwiftUI, and `title` names the item to assistive technology and titles
/// the window of the `.window` style. `MenuBarExtra { ... } label: { ... }` shows the views of `label` and names nothing.
/// Where `isInserted` is given, the item is in the menu bar while it reads `true` and taken out while it reads `false`;
/// without it the item is always there. The `@State` of the `App` and of a `Scene` of one's own is bound inside the
/// label and the content as it is inside a window.
///
/// No menu bar shows one yet: what an app declares is resolved by `resolveMenuBarExtras(from:)`.
@MainActor
public struct MenuBarExtra<Label: View, Content: View>: Scene {
  internal let title: String?
  internal let systemImage: String?
  internal let isInserted: Binding<Bool>?
  internal let label: @MainActor () -> Label
  internal let content: @MainActor () -> Content

  /// Creates an extra whose label is the symbol `systemImage` and whose item is always in the menu bar.
  public init(
    _ title: String, systemImage: String,
    @ViewBuilder content: @escaping @MainActor () -> Content
  ) where Label == Image {
    self.init(
      title: title, systemImage: systemImage, isInserted: nil,
      label: { Image(systemName: systemImage) },
      content: content)
  }

  /// Creates an extra whose label is the symbol `systemImage`, in the menu bar while `isInserted` reads `true`.
  public init(
    _ title: String, systemImage: String, isInserted: Binding<Bool>,
    @ViewBuilder content: @escaping @MainActor () -> Content
  ) where Label == Image {
    self.init(
      title: title, systemImage: systemImage, isInserted: isInserted,
      label: { Image(systemName: systemImage) }, content: content)
  }

  /// Creates an extra whose label is the views `label` builds and whose item is always in the menu bar.
  public init(
    @ViewBuilder content: @escaping @MainActor () -> Content,
    @ViewBuilder label: @escaping @MainActor () -> Label
  ) {
    self.init(title: nil, systemImage: nil, isInserted: nil, label: label, content: content)
  }

  /// Creates an extra whose label is the views `label` builds, in the menu bar while `isInserted` reads `true`.
  public init(
    isInserted: Binding<Bool>,
    @ViewBuilder content: @escaping @MainActor () -> Content,
    @ViewBuilder label: @escaping @MainActor () -> Label
  ) {
    self.init(title: nil, systemImage: nil, isInserted: isInserted, label: label, content: content)
  }

  private init(
    title: String?, systemImage: String?, isInserted: Binding<Bool>?,
    label: @escaping @MainActor () -> Label, content: @escaping @MainActor () -> Content
  ) {
    self.title = title
    self.systemImage = systemImage
    self.isInserted = isInserted
    self.label = label
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: MenuBarExtra is a primitive scene and has no body.")
  }
}

/// A style for the `MenuBarExtra` scenes of an app, set by `Scene.menuBarExtraStyle(_:)`. The two built-in styles are
/// `.menu` and `.window`; a style of your own is not supported.
public protocol MenuBarExtraStyle: Sendable {}

/// The style of a `MenuBarExtra` whose content is the items of a menu, shown where the item is chosen.
public struct MenuMenuBarExtraStyle: MenuBarExtraStyle, Sendable {
  public init() {}
}

/// The style of a `MenuBarExtra` whose content is shown in a window of its own, titled by the extra's title, where the
/// item is chosen.
public struct WindowMenuBarExtraStyle: MenuBarExtraStyle, Sendable {
  public init() {}
}

extension MenuBarExtraStyle where Self == MenuMenuBarExtraStyle {
  /// The style that shows the content as the items of a menu.
  public static var menu: MenuMenuBarExtraStyle { MenuMenuBarExtraStyle() }
}

extension MenuBarExtraStyle where Self == WindowMenuBarExtraStyle {
  /// The style that shows the content in a window of its own.
  public static var window: WindowMenuBarExtraStyle { WindowMenuBarExtraStyle() }
}

/// The one of the two built-in styles a `MenuBarExtra` is of, as `resolveMenuBarExtras(from:)` reports it.
public enum ResolvedMenuBarExtraStyle: Hashable, Sendable {
  case menu
  case window
}

/// How the size of a window may be changed. It is carried on the scene's descriptor; no window reads it yet.
public enum WindowResizability: Hashable, Sendable {
  case automatic
  case contentSize
  case contentMinSize
}

// MARK: - Scene phase and window opening

/// Whether the window a view is in is in use: `.active` while it has the focus and `.inactive` while it has not. No
/// window reports `.background` yet.
public enum ScenePhase: Hashable, Sendable {
  case background
  case inactive
  case active
}

/// What `OpenWindowAction` was called with.
package struct OpenWindowRequest: Sendable {
  package var id: String?
  package var value: (any Hashable & Sendable)?
  package var valueType: ObjectIdentifier?
  /// The name of `valueType`, for a message.
  package var valueTypeName: String?

  package init(id: String?) {
    self.id = id
  }

  package init<D: Hashable & Sendable>(id: String?, value: D) {
    self.id = id
    self.value = value
    self.valueType = ObjectIdentifier(D.self)
    self.valueTypeName = "\(D.self)"
  }
}

/// Opens a window of one of the app's scenes, read as `@Environment(\.openWindow)`.
public struct OpenWindowAction: Sendable {
  private let handler: @MainActor @Sendable (OpenWindowRequest) -> Void

  package init(handler: @escaping @MainActor @Sendable (OpenWindowRequest) -> Void) {
    self.handler = handler
  }

  /// Opens the window of the scene of `id`.
  @MainActor
  public func callAsFunction(id: String) {
    handler(OpenWindowRequest(id: id))
  }

  /// Opens the window for `value` of the `WindowGroup` of `id` whose data is of the type of `value`.
  @MainActor
  public func callAsFunction<D: Encodable & Hashable & Sendable>(id: String, value: D) {
    handler(OpenWindowRequest(id: id, value: value))
  }

  /// Opens the window for `value` of the first `WindowGroup` whose data is of the type of `value`.
  @MainActor
  public func callAsFunction<D: Encodable & Hashable & Sendable>(value: D) {
    handler(OpenWindowRequest(id: nil, value: value))
  }
}

private struct ScenePhaseKey: EnvironmentKey {
  static let defaultValue = ScenePhase.active
}

private struct OpenWindowKey: EnvironmentKey {
  static let defaultValue = OpenWindowAction { _ in
    fatalError(
      "PortableSwiftUI: openWindow was called in a view that no App opened, so there is no scene to open. Open the view's window by an App's WindowGroup, or set .environment(\\.openWindow, _:) around it."
    )
  }
}

extension EnvironmentValues {
  public var scenePhase: ScenePhase {
    get { self[ScenePhaseKey.self] }
    set { self[ScenePhaseKey.self] = newValue }
  }

  public var openWindow: OpenWindowAction {
    get { self[OpenWindowKey.self] }
    set { self[OpenWindowKey.self] = newValue }
  }
}

@MainActor
private struct DefaultSizeScene<Content: Scene>: Scene {
  let content: Content
  let size: Size

  var body: Never {
    fatalError("PortableSwiftUI: DefaultSizeScene is a primitive scene and has no body.")
  }
}

@MainActor
private struct ResizabilityScene<Content: Scene>: Scene {
  let content: Content
  let resizability: WindowResizability

  var body: Never {
    fatalError("PortableSwiftUI: ResizabilityScene is a primitive scene and has no body.")
  }
}

@MainActor
private struct CommandsScene<Content: Scene>: Scene {
  let content: Content
  let commands: [CommandMenuDescriptor]

  var body: Never {
    fatalError("PortableSwiftUI: CommandsScene is a primitive scene and has no body.")
  }
}

@MainActor
private struct MenuBarExtraStyleScene<Content: Scene, Style: MenuBarExtraStyle>: Scene {
  let content: Content
  let style: Style

  var body: Never {
    fatalError("PortableSwiftUI: MenuBarExtraStyleScene is a primitive scene and has no body.")
  }
}

extension Scene {
  /// Gives the windows of this scene `resizability`, except those a `.windowResizability` inside it gives another.
  public func windowResizability(_ resizability: WindowResizability) -> some Scene {
    ResizabilityScene(content: self, resizability: resizability)
  }

  /// Gives the `MenuBarExtra` scenes inside this one `style`, except those a `.menuBarExtraStyle` inside them gives
  /// another. A `MenuBarExtra` that none gives any is of the `.menu` style.
  public func menuBarExtraStyle<S: MenuBarExtraStyle>(_ style: S) -> some Scene {
    MenuBarExtraStyleScene(content: self, style: style)
  }

  /// Adds the menu commands of `content` to the app, after those declared inside this scene.
  public func commands<Content: Commands>(
    @CommandsBuilder content: () -> Content
  ) -> some Scene {
    CommandsScene(content: self, commands: resolveCommands(from: content()))
  }

  /// Opens the windows of this scene at `size` points, except those a `.defaultSize` inside it gives another. Disfavored
  /// so that `.defaultSize(.init(width:height:))` means the `CGSize` of the `SwiftUI` module, as it does in SwiftUI.
  @_disfavoredOverload
  public func defaultSize(_ size: Size) -> some Scene {
    DefaultSizeScene(content: self, size: size)
  }

  /// Opens the windows of this scene at `width` by `height` points, except those a `.defaultSize` inside it gives
  /// another.
  public func defaultSize(width: Double, height: Double) -> some Scene {
    defaultSize(Size(width: width, height: height))
  }
}

// MARK: - Resolution

private let defaultWindowSize = Size(width: 800, height: 600)

/// One scene of windows an app declares.
@MainActor
package struct WindowSceneDescriptor {
  package enum Kind: Hashable, Sendable {
    /// A `WindowGroup`: any number of windows.
    case group
    /// A `Window`: one window at most.
    case single
    /// A `Settings`: one window at most, none at the launch.
    case settings
  }

  package var kind: Kind
  /// Empty where the `WindowGroup` names none.
  package var title: String
  package var id: String?
  /// The type of the values a `WindowGroup`'s windows are opened for, or `nil` for a scene of no data.
  package var valueType: ObjectIdentifier?
  package var defaultSize: Size
  package var resizability: WindowResizability
  /// Makes the root view of a window opened for `value`. It evaluates the scene's content in a `body` of its own, so a
  /// change of what the content reads rebuilds it.
  package var makeViewPresenting: @MainActor (PresentedWindowValue) -> any View

  package var opensAtLaunch: Bool { kind != .settings }

  /// The root view of a window opened for no value.
  package func makeView() -> any View {
    makeViewPresenting(PresentedWindowValue())
  }
}

/// One item an app puts in the menu bar.
@MainActor
package struct MenuBarExtraDescriptor {
  /// The title `MenuBarExtra(_:systemImage:)` named, which titles the window of the `.window` style and names the item
  /// to assistive technology; `nil` where `label:` built the label.
  package var title: String?
  /// The name of the symbol the label shows, where `MenuBarExtra(_:systemImage:)` built it; `nil` where `label:` did.
  package var systemImage: String?
  /// How the content is shown where the item is chosen, by the style named around the extra, `.menu` where none is.
  package var style: ResolvedMenuBarExtraStyle
  /// `nil` where the item is always in the menu bar; else whether it is there now.
  package var isInserted: Binding<Bool>?
  /// Makes the view shown in the menu bar. It evaluates the label in a `body` of its own, so a change of what the label
  /// reads rebuilds it, as a window's root view is rebuilt.
  package var makeLabel: @MainActor () -> any View
  /// Makes the root view of the content, shown by the style. It evaluates the content in a `body` of its own, so a
  /// change of what the content reads rebuilds it, as a window's root view is rebuilt.
  package var makeContent: @MainActor () -> any View
}

/// What the scenes of an app declare, in the order its `body` names them.
@MainActor
package struct SceneResolution {
  package var windows: [WindowSceneDescriptor] = []
  package var menuBarExtras: [MenuBarExtraDescriptor] = []
  package var commands: [CommandMenuDescriptor] = []
}

/// Every scene of `app`.
@MainActor
package func resolveScenes<A: App>(from app: A) -> SceneResolution {
  // Before the body, which may read it.
  let state = bindSceneState(of: app)
  return resolution(of: app.body, in: SceneContext(state: state))
}

/// Every scene of `scene`.
@MainActor
package func resolveScenes<S: Scene>(from scene: S) -> SceneResolution {
  resolution(of: scene, in: SceneContext(state: []))
}

/// The windows `app` opens at its launch, in the order its `body` names them.
@MainActor
package func resolveWindowScenes<A: App>(from app: A) -> [WindowSceneDescriptor] {
  resolveScenes(from: app).windows.filter(\.opensAtLaunch)
}

/// The windows `scene` opens at a launch, in the order it names them.
@MainActor
package func resolveWindowScenes<S: Scene>(from scene: S) -> [WindowSceneDescriptor] {
  resolveScenes(from: scene).windows.filter(\.opensAtLaunch)
}

/// The menu commands `app` declares.
@MainActor
package func resolveCommands<A: App>(from app: A) -> [CommandMenuDescriptor] {
  resolveScenes(from: app).commands
}

/// The menu commands `scene` declares.
@MainActor
package func resolveCommands<S: Scene>(from scene: S) -> [CommandMenuDescriptor] {
  resolveScenes(from: scene).commands
}

/// The items `app` puts in the menu bar, in the order its `body` names them. None of them is a window of `app`.
@MainActor
package func resolveMenuBarExtras<A: App>(from app: A) -> [MenuBarExtraDescriptor] {
  resolveScenes(from: app).menuBarExtras
}

/// The items `scene` puts in the menu bar, in the order it names them.
@MainActor
package func resolveMenuBarExtras<S: Scene>(from scene: S) -> [MenuBarExtraDescriptor] {
  resolveScenes(from: scene).menuBarExtras
}

/// What the scenes around one, and the app, give it.
private struct SceneContext {
  var defaultSize = defaultWindowSize
  var resizability = WindowResizability.automatic
  var menuBarExtraStyle = ResolvedMenuBarExtraStyle.menu
  /// The `@State` they own, any of which a view inside a window or a menu bar extra may read, by a `Binding` as well.
  var state: [any SceneState]
}

@MainActor
private func resolution<S: Scene>(of scene: S, in context: SceneContext) -> SceneResolution {
  if let primitive = scene as? any PrimitiveScene {
    return primitive.resolution(in: context)
  }
  var inner = context
  inner.state += bindSceneState(of: scene)
  return resolution(of: scene.body, in: inner)
}

/// Gives each `@State` of an `App` or `Scene` the storage a view's gets from its node.
@MainActor
private func bindSceneState(of value: Any) -> [any SceneState] {
  Mirror(reflecting: value).children.flatMap { child in
    if let state = child.value as? any SceneBindableProperty { return [state.bindToScene()] }
    return child.value is any DynamicProperty ? bindSceneState(of: child.value) : []
  }
}

/// A scene that has no `body` and says itself what it declares.
@MainActor
private protocol PrimitiveScene {
  func resolution(in context: SceneContext) -> SceneResolution
}

extension EmptyScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution { SceneResolution() }
}

extension TupleScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    var result = SceneResolution()
    for scene in repeat each value {
      let next = PortableSwiftUI.resolution(of: scene, in: context)
      result.windows += next.windows
      result.menuBarExtras += next.menuBarExtras
      result.commands += next.commands
    }
    return result
  }
}

extension ConditionalScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    switch self {
    case .first(let scene): PortableSwiftUI.resolution(of: scene, in: context)
    case .second(let scene): PortableSwiftUI.resolution(of: scene, in: context)
    }
  }
}

extension DefaultSizeScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    var inner = context
    inner.defaultSize = size
    return PortableSwiftUI.resolution(of: content, in: inner)
  }
}

extension ResizabilityScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    var inner = context
    inner.resizability = resizability
    return PortableSwiftUI.resolution(of: content, in: inner)
  }
}

extension CommandsScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    var result = PortableSwiftUI.resolution(of: content, in: context)
    result.commands += commands
    return result
  }
}

extension MenuBarExtraStyleScene: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    var inner = context
    inner.menuBarExtraStyle = style.resolvedMenuBarExtraStyle
    return PortableSwiftUI.resolution(of: content, in: inner)
  }
}

extension MenuBarExtraStyle {
  /// The built-in style `self` is, or a stop where it is a style of the app's own, which nothing can show.
  fileprivate var resolvedMenuBarExtraStyle: ResolvedMenuBarExtraStyle {
    switch self {
    case is WindowMenuBarExtraStyle: .window
    case is MenuMenuBarExtraStyle: .menu
    default:
      fatalError(
        "PortableSwiftUI: menuBarExtraStyle(_:) was given \(self), which is neither .menu nor .window. A "
          + "MenuBarExtraStyle of your own is not supported: name .menu or .window."
      )
    }
  }
}

extension SceneContext {
  /// The one window scene of `kind` that shows `content` in this context.
  @MainActor
  fileprivate func window<Content: View>(
    kind: WindowSceneDescriptor.Kind, title: String, id: String?,
    valueType: ObjectIdentifier? = nil,
    content: @escaping @MainActor (PresentedWindowValue) -> Content
  ) -> SceneResolution {
    let state = self.state
    return SceneResolution(windows: [
      WindowSceneDescriptor(
        kind: kind, title: title, id: id, valueType: valueType, defaultSize: defaultSize,
        resizability: resizability
      ) { presented in
        SceneStateContent(content: { content(presented) }, state: state)
      }
    ])
  }
}

extension WindowGroup: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    context.window(
      kind: .group, title: title ?? "", id: id, valueType: valueType, content: content)
  }
}

extension Window: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    let content = self.content
    return context.window(kind: .single, title: title, id: id) { _ in content() }
  }
}

extension Settings: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    let content = self.content
    return context.window(kind: .settings, title: "Settings", id: "settings") { _ in content() }
  }
}

extension MenuBarExtra: PrimitiveScene {
  fileprivate func resolution(in context: SceneContext) -> SceneResolution {
    let state = context.state
    let label = self.label
    let content = self.content
    return SceneResolution(menuBarExtras: [
      MenuBarExtraDescriptor(
        title: title, systemImage: systemImage, style: context.menuBarExtraStyle,
        isInserted: isInserted,
        makeLabel: { SceneStateContent(content: label, state: state) },
        makeContent: { SceneStateContent(content: content, state: state) })
    ])
  }
}

/// The root view of what a scene shows, a window, the label of a menu bar extra or its content: the views `content`
/// builds, rebuilt at each change of the `@State` of the `App` or `Scene` that owns `state`, as a node is rebuilt at
/// each change of its own state.
@MainActor
private struct SceneStateContent<Content: View>: View {
  let content: @MainActor () -> Content
  let state: [any SceneState]

  var body: Content {
    for value in state { value.rebuildOnChange() }
    return content()
  }
}
