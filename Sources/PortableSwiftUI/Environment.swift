public import Observation

/// A key for accessing and overriding a typed value propagated down a `ViewGraph` subtree.
@MainActor
public protocol EnvironmentKey {
  associatedtype Value
  static var defaultValue: Value { get }
}

private struct AnyEnvironmentEntry {
  let value: Any
  private let equalityCheck: @MainActor (Any) -> Bool

  @MainActor
  init<V>(_ value: V) {
    self.value = value
    if let equatable = value as? any Equatable {
      self.equalityCheck = { other in
        openEquatableCheck(equatable, other)
      }
    } else if type(of: value) is AnyClass {
      let lhsObject = value as AnyObject
      self.equalityCheck = { other in
        guard type(of: other) is AnyClass else { return false }
        return ObjectIdentifier(lhsObject) == ObjectIdentifier(other as AnyObject)
      }
    } else {
      self.equalityCheck = { _ in false }
    }
  }

  @MainActor
  func isEqual(to other: AnyEnvironmentEntry) -> Bool {
    equalityCheck(other.value)
  }
}

@MainActor
private func openEquatableCheck<T: Equatable>(_ lhs: T, _ rhs: Any) -> Bool {
  guard let rhsTyped = rhs as? T else { return false }
  return lhs == rhsTyped
}

/// A collection of environment values propagated down a `ViewGraph` hierarchy.
@MainActor
public struct EnvironmentValues {
  private var storage: [ObjectIdentifier: AnyEnvironmentEntry] = [:]

  public init() {}

  public subscript<K: EnvironmentKey>(_ key: K.Type) -> K.Value {
    get {
      if let entry = storage[ObjectIdentifier(key)], let typed = entry.value as? K.Value {
        return typed
      }
      return K.defaultValue
    }
    set {
      storage[ObjectIdentifier(key)] = AnyEnvironmentEntry(newValue)
    }
  }

  internal subscript<T: AnyObject & Observable>(observableType type: T.Type) -> T? {
    get {
      guard let entry = storage[ObjectIdentifier(type)] else { return nil }
      return entry.value as? T
    }
    set {
      let key = ObjectIdentifier(type)
      if let newValue {
        storage[key] = AnyEnvironmentEntry(newValue)
      } else {
        storage.removeValue(forKey: key)
      }
    }
  }

  internal func differs(from other: EnvironmentValues) -> Bool {
    if storage.count != other.storage.count {
      return true
    }
    for (key, lhsEntry) in storage {
      guard let rhsEntry = other.storage[key] else { return true }
      if !lhsEntry.isEqual(to: rhsEntry) {
        return true
      }
    }
    return false
  }
}

/// A typography description propagated down a `ViewGraph` via `EnvironmentValues.font`.
public struct Font: Hashable, Sendable {
  /// The face the system font is drawn in: the plain one, or one of its designs, as `monospaced()` asks for.
  public enum Design: Hashable, Sendable {
    case `default`
    case serif
    case rounded
    case monospaced
  }

  public var size: Double
  public var weight: FontWeight
  public var families: [String]?
  public var design: Design
  /// Whether the digits are drawn each as wide as the others, as `monospacedDigit()` asks for.
  public var hasMonospacedDigits: Bool

  public init(
    size: Double, weight: FontWeight = .regular, families: [String]? = nil,
    design: Design = .default,
    monospacedDigit: Bool = false
  ) {
    self.size = size
    self.weight = weight
    self.families = families
    self.design = design
    self.hasMonospacedDigits = monospacedDigit
  }

  public static let largeTitle = Font(size: 26, weight: .regular)
  public static let title = Font(size: 22, weight: .regular)
  public static let title2 = Font(size: 17, weight: .regular)
  public static let title3 = Font(size: 15, weight: .regular)
  public static let headline = Font(size: 13, weight: .bold)
  public static let subheadline = Font(size: 11, weight: .regular)
  public static let body = Font(size: 13, weight: .regular)
  public static let callout = Font(size: 12, weight: .regular)
  public static let footnote = Font(size: 10, weight: .regular)
  public static let caption = Font(size: 10, weight: .regular)
  /// 10 pt medium, as macOS 15.7.7 draws it (`SequoiaTypography.spec(for: .caption2)`).
  public static let caption2 = Font(size: 10, weight: .medium)

  public static func system(
    size: Double, weight: FontWeight = .regular, design: Design = .default
  ) -> Font {
    Font(size: size, weight: weight, design: design)
  }

  public static func custom(_ name: String, size: Double, weight: FontWeight = .regular) -> Font {
    Font(size: size, weight: weight, families: [name])
  }

  public func weight(_ weight: FontWeight) -> Font {
    Font(
      size: size, weight: weight, families: families, design: design,
      monospacedDigit: hasMonospacedDigits)
  }

  /// This font in the system's monospaced design, of the same size and weight. `TextStyle.design` carries it to the
  /// renderer, which draws the design when it reads it; `View.monospaced(_:)` sets the design of the views inside it
  /// apart from its font, for the fonts whose design is the default one.
  public func monospaced() -> Font {
    Font(size: size, weight: weight, design: .monospaced, monospacedDigit: hasMonospacedDigits)
  }

  /// This font with its digits each as wide as the others.
  public func monospacedDigit() -> Font {
    Font(size: size, weight: weight, families: families, design: design, monospacedDigit: true)
  }

  /// The `TextStyle` a `Text` is drawn in under this font and the text modifiers of `environment`: `layout` carries
  /// what `lineLimit(_:)`, `lineSpacing(_:)`, `truncationMode(_:)` and `multilineTextAlignment(_:)` set around it, and
  /// the design and the digits are those of this font, for the renderer to draw. A design this font names stays, as
  /// none of them has a fixed-width variant to change to; the design of `layout` is that of a font of the default one.
  func resolvedTextStyle(
    defaultFamilies: [String], color: Color, tracking: Double, layout: TextLayoutOptions
  ) -> TextStyle {
    TextStyle(
      families: families ?? defaultFamilies,
      size: size, weight: weight, color: color, letterSpacing: tracking,
      lineLimit: layout.lineLimit, reservesLineLimitSpace: layout.reservesLineLimitSpace,
      lineSpacing: layout.lineSpacing, truncationMode: layout.truncationMode,
      alignment: layout.alignment,
      design: design == .default ? layout.design : design,
      monospacedDigit: hasMonospacedDigits || layout.monospacedDigit)
  }
}

private struct TrackingKey: EnvironmentKey {
  static let defaultValue: Double = 0
}

private struct AppearsActiveKey: EnvironmentKey {
  static let defaultValue = true
}

private struct IsEnabledKey: EnvironmentKey {
  static let defaultValue = true
}

private struct FontKey: EnvironmentKey {
  static let defaultValue = Font.body
}

private struct ForegroundStyleKey: EnvironmentKey {
  static let defaultValue = Color.primary
}

private struct DefaultFontFamiliesKey: EnvironmentKey {
  static let defaultValue: [String] = []
}

private struct DefaultMinListRowHeightKey: EnvironmentKey {
  static let defaultValue: Double? = nil
}

extension EnvironmentValues {
  /// Whether the enclosing window or surface currently appears active (focused).
  public var appearsActive: Bool {
    get { self[AppearsActiveKey.self] }
    set { self[AppearsActiveKey.self] = newValue }
  }

  /// Whether interactive controls in the current subtree are enabled.
  public var isEnabled: Bool {
    get { self[IsEnabledKey.self] }
    set { self[IsEnabledKey.self] = newValue }
  }

  /// Default font applied to `Text` views in this subtree.
  public var font: Font {
    get { self[FontKey.self] }
    set { self[FontKey.self] = newValue }
  }

  /// Default foreground color applied to `Text` and `Shape` views in this subtree.
  public var foregroundStyle: Color {
    get { self[ForegroundStyleKey.self] }
    set { self[ForegroundStyleKey.self] = newValue }
  }

  /// Fallback font family chain used when `Font.families` is `nil`.
  public var defaultFontFamilies: [String] {
    get { self[DefaultFontFamiliesKey.self] }
    set { self[DefaultFontFamiliesKey.self] = newValue }
  }

  /// Default minimum row height used by `VirtualizedList` when no explicit `rowHeight:` argument is given.
  public var defaultMinListRowHeight: Double? {
    get { self[DefaultMinListRowHeightKey.self] }
    set { self[DefaultMinListRowHeightKey.self] = newValue }
  }
}

@MainActor
internal final class EnvironmentBox {
  var values: EnvironmentValues?
}

@MainActor
private final class EnvironmentPropertyBox {
  var nodeEnvironmentBox: EnvironmentBox?
}

/// A property wrapper that reads a value from a mounted view's inherited `EnvironmentValues`.
///
/// Accessing `wrappedValue` before the enclosing view is mounted in a `ViewGraph` traps immediately.
@MainActor
@propertyWrapper
public struct Environment<Value>: GraphBindableProperty {
  private let readValue: @MainActor (EnvironmentValues) -> Value
  private let box = EnvironmentPropertyBox()

  public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
    self.readValue = { values in values[keyPath: keyPath] }
  }

  public init(_ objectType: Value.Type) where Value: AnyObject & Observable {
    self.readValue = { values in
      guard let object = values[observableType: objectType] else {
        fatalError(
          "PortableSwiftUI: No observable object of type \(objectType) found in EnvironmentValues. Provide one with .environment(_:) on an ancestor view."
        )
      }
      return object
    }
  }

  public var wrappedValue: Value {
    guard let values = box.nodeEnvironmentBox?.values else {
      fatalError(
        "PortableSwiftUI: @Environment<\(Value.self)> wrappedValue was read before its view was mounted in a ViewGraph. Mount the view via ViewGraph.addSurface(_:) and read @Environment only inside body or lifecycle callbacks of a mounted view."
      )
    }
    return readValue(values)
  }

  internal func bind(to node: Node, in graph: ViewGraph, slotIndex: inout Int) {
    box.nodeEnvironmentBox = node.environmentBox
  }
}

/// A view wrapper that transforms `EnvironmentValues` for its wrapped subtree alone.
@MainActor
public struct EnvironmentModifierView<Content: View>: View {
  public var content: Content
  internal let transform: @MainActor (inout EnvironmentValues) -> Void

  internal init(
    content: Content,
    transform: @escaping @MainActor (inout EnvironmentValues) -> Void
  ) {
    self.content = content
    self.transform = transform
  }

  public var body: Never {
    fatalError("PortableSwiftUI: EnvironmentModifierView is reconciled directly by ViewGraph.")
  }
}

extension EnvironmentModifierView {
  /// Changes `values` as this view changes the environment of its content, for a reader of views by value, outside the
  /// graph, that is to know what the views inside are given.
  package func apply(to values: inout EnvironmentValues) {
    transform(&values)
  }
}

extension View {
  /// Overrides a single environment value for this view's subtree without affecting siblings.
  public func environment<V>(
    _ keyPath: WritableKeyPath<EnvironmentValues, V>,
    _ value: V
  ) -> EnvironmentModifierView<Self> {
    EnvironmentModifierView(content: self) { values in
      values[keyPath: keyPath] = value
    }
  }

  /// Places an `@Observable` object into the environment for this view's subtree.
  public func environment<T: AnyObject & Observable>(
    _ object: T?
  ) -> EnvironmentModifierView<Self> {
    EnvironmentModifierView(content: self) { values in
      values[observableType: T.self] = object
    }
  }

  /// Disables the interactive controls in this view's subtree while `disabled` is true, whatever the views inside it
  /// say: a `.disabled(false)` on one of them enables nothing, where `.environment(\.isEnabled, true)` on it does.
  public func disabled(_ disabled: Bool) -> EnvironmentModifierView<Self> {
    EnvironmentModifierView(content: self) { values in
      if disabled { values.isEnabled = false }
    }
  }

  /// Sets the default font for `Text` views in this subtree.
  public func font(_ font: Font) -> EnvironmentModifierView<Self> {
    environment(\.font, font)
  }

  /// Sets the default foreground color for `Text` and `Shape` views in this subtree: the color `style` resolves to
  /// here, so that `.secondary` is the ink around this view at its secondary level and `.tint` the tint.
  public func foregroundStyle<S: ShapeStyle>(_ style: S) -> EnvironmentModifierView<Self> {
    EnvironmentModifierView(content: self) { values in
      values.foregroundStyle = style.resolveColor(in: values)
    }
  }

  /// Sets the inter-character tracking (letter spacing, in points) for `Text` views in this subtree.
  public func tracking(_ tracking: Double) -> EnvironmentModifierView<Self> {
    environment(\.tracking, tracking)
  }
}

extension EnvironmentValues {
  /// Inter-character tracking (letter spacing, in points) applied to `Text` views.
  public var tracking: Double {
    get { self[TrackingKey.self] }
    set { self[TrackingKey.self] = newValue }
  }
}
