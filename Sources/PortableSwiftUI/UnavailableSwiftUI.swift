// Guardrails redirecting legacy Combine-based, deprecated, or non-Sequoia SwiftUI spellings
// directly to the canonical PortableSwiftUI declarations.

@available(
  *, unavailable,
  message:
    "PortableSwiftUI uses Swift Observation instead of Combine's ObservableObject. Annotate your model class with @Observable."
)
public protocol ObservableObject: AnyObject {}

@available(
  *, unavailable,
  message: "PortableSwiftUI uses @State with an @Observable class instead of @StateObject."
)
@MainActor
@propertyWrapper
public struct StateObject<ObjectType: AnyObject> {
  public var wrappedValue: ObjectType {
    fatalError("unavailable")
  }
  public init(wrappedValue: @autoclosure @escaping () -> ObjectType) {
    fatalError("unavailable")
  }
}

@available(
  *, unavailable,
  message:
    "PortableSwiftUI uses @Observable models directly (or @Bindable for two-way bindings) instead of @ObservedObject."
)
@MainActor
@propertyWrapper
public struct ObservedObject<ObjectType: AnyObject> {
  public var wrappedValue: ObjectType {
    fatalError("unavailable")
  }
  public init(wrappedValue: ObjectType) {
    fatalError("unavailable")
  }
}

@available(
  *, unavailable,
  message: "PortableSwiftUI uses @Observable stored properties instead of @Published."
)
@MainActor
@propertyWrapper
public struct Published<Value> {
  public var wrappedValue: Value {
    fatalError("unavailable")
  }
  public init(wrappedValue: Value) {
    fatalError("unavailable")
  }
}

@available(
  *, unavailable,
  message:
    "PortableSwiftUI uses @Environment(Model.self) with .environment(model) instead of @EnvironmentObject."
)
@MainActor
@propertyWrapper
public struct EnvironmentObject<ObjectType: AnyObject> {
  public var wrappedValue: ObjectType {
    fatalError("unavailable")
  }
  public init() {
    fatalError("unavailable")
  }
}

@available(
  *, unavailable,
  message: "NavigationView is deprecated and unsupported in PortableSwiftUI."
)
@MainActor
public struct NavigationView<Content: View>: View {
  public init(@ViewBuilder content: () -> Content) {
    fatalError("unavailable")
  }

  public var body: Never {
    fatalError("unavailable")
  }
}

extension View {
  @available(
    *, unavailable,
    message: "Use foregroundStyle(_:) instead of deprecated foregroundColor(_:)."
  )
  public func foregroundColor(_ color: Color?) -> Never {
    fatalError("unavailable")
  }

  @available(
    *, unavailable,
    message:
      "Use clipShape(_:) with a rounded rectangle shape instead of deprecated cornerRadius(_:)."
  )
  public func cornerRadius(_ radius: Double) -> Never {
    fatalError("unavailable")
  }

  @available(
    *, unavailable,
    message:
      "PortableSwiftUI targets the macOS Sequoia (macOS 15) visual language and does not provide glassEffect; use Sequoia materials and in-window backdrop blur instead."
  )
  public func glassEffect() -> Never {
    fatalError("unavailable")
  }

  @available(
    *, unavailable,
    message: "Use .environment(_:) with an @Observable model instead of .environmentObject(_:)."
  )
  public func environmentObject<T: AnyObject>(_ object: T) -> Never {
    fatalError("unavailable")
  }
}
