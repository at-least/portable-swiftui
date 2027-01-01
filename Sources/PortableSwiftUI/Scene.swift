// MARK: - Scene and App

/// A declarative description of an app's windows.
///
/// A scene is read once, when the app is launched, by `resolveWindowScenes(from:)`: what a condition in a `body` was
/// then decides which windows open, and a later change of it opens and closes none. The views inside a window follow
/// their state as any view does.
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

/// A window showing `content`. One without a title is titled by the program's name.
@MainActor
public struct WindowGroup<Content: View>: Scene {
  internal let title: String?
  internal let id: String?
  internal let content: @MainActor () -> Content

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

  private init(
    optionalTitle: String?, optionalID: String?, content: @escaping @MainActor () -> Content
  ) {
    self.title = optionalTitle
    self.id = optionalID
    self.content = content
  }

  public var body: Never {
    fatalError("PortableSwiftUI: WindowGroup is a primitive scene and has no body.")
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

extension Scene {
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

/// One window an app opens at its launch.
@MainActor
package struct WindowSceneDescriptor {
  /// Empty where the `WindowGroup` names none.
  package var title: String
  package var id: String?
  package var defaultSize: Size
  /// Makes the window's root view. It evaluates the `WindowGroup`'s content in a `body` of its own, so a change of
  /// what the content reads rebuilds it.
  package var makeView: @MainActor () -> any View
}

/// The windows `app` opens, in the order its `body` names them.
@MainActor
package func resolveWindowScenes<A: App>(from app: A) -> [WindowSceneDescriptor] {
  // Before the body, which may read it.
  let state = bindSceneState(of: app)
  return windowScenes(
    of: app.body, in: SceneContext(defaultSize: defaultWindowSize, state: state))
}

/// The windows `scene` opens, in the order it names them.
@MainActor
package func resolveWindowScenes<S: Scene>(from scene: S) -> [WindowSceneDescriptor] {
  windowScenes(of: scene, in: SceneContext(defaultSize: defaultWindowSize, state: []))
}

/// What the scenes around one, and the app, give it.
private struct SceneContext {
  var defaultSize: Size
  /// The `@State` they own, any of which a view of the window may read, by a `Binding` as well.
  var state: [any SceneState]
}

@MainActor
private func windowScenes<S: Scene>(of scene: S, in context: SceneContext)
  -> [WindowSceneDescriptor]
{
  if let primitive = scene as? any PrimitiveScene {
    return primitive.windowScenes(in: context)
  }
  var inner = context
  inner.state += bindSceneState(of: scene)
  return windowScenes(of: scene.body, in: inner)
}

/// Gives each `@State` of an `App` or `Scene` the storage a view's gets from its node.
@MainActor
private func bindSceneState(of value: Any) -> [any SceneState] {
  Mirror(reflecting: value).children.flatMap { child in
    if let state = child.value as? any SceneBindableProperty { return [state.bindToScene()] }
    return child.value is any DynamicProperty ? bindSceneState(of: child.value) : []
  }
}

/// A scene that has no `body` and says itself which windows it opens.
@MainActor
private protocol PrimitiveScene {
  func windowScenes(in context: SceneContext) -> [WindowSceneDescriptor]
}

extension EmptyScene: PrimitiveScene {
  fileprivate func windowScenes(in context: SceneContext) -> [WindowSceneDescriptor] { [] }
}

extension TupleScene: PrimitiveScene {
  fileprivate func windowScenes(in context: SceneContext) -> [WindowSceneDescriptor] {
    var descriptors: [WindowSceneDescriptor] = []
    for scene in repeat each value {
      descriptors += PortableSwiftUI.windowScenes(of: scene, in: context)
    }
    return descriptors
  }
}

extension ConditionalScene: PrimitiveScene {
  fileprivate func windowScenes(in context: SceneContext) -> [WindowSceneDescriptor] {
    switch self {
    case .first(let scene): PortableSwiftUI.windowScenes(of: scene, in: context)
    case .second(let scene): PortableSwiftUI.windowScenes(of: scene, in: context)
    }
  }
}

extension DefaultSizeScene: PrimitiveScene {
  fileprivate func windowScenes(in context: SceneContext) -> [WindowSceneDescriptor] {
    var inner = context
    inner.defaultSize = size
    return PortableSwiftUI.windowScenes(of: content, in: inner)
  }
}

extension WindowGroup: PrimitiveScene {
  fileprivate func windowScenes(in context: SceneContext) -> [WindowSceneDescriptor] {
    let content = self.content
    return [
      WindowSceneDescriptor(title: title ?? "", id: id, defaultSize: context.defaultSize) {
        WindowContent(content: content, state: context.state)
      }
    ]
  }
}

@MainActor
private struct WindowContent<Content: View>: View {
  let content: @MainActor () -> Content
  let state: [any SceneState]

  var body: Content {
    for value in state { value.rebuildOnChange() }
    return content()
  }
}
