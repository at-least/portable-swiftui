import Observation
import PortableSwiftUI
import Testing

/// What the controls of the focus and key tests were told, in its order.
@MainActor final class KeyLog {
  var events: [String] = []
}

/// A focusable control that takes Space and Enter, and, as a text input, Backspace too.
@Observable @MainActor private final class TwoTexts {
  var first = "same"
  var second = "same"
}

@MainActor private final class TextHandles {
  var text: Binding<String>?
  var bodies = 0
}

private struct TextHolder: View {
  var handles: TextHandles
  @FocusedValue(\.testText) private var text

  var body: some View {
    handles.text = text
    return Text("holder")
  }
}

private struct SwitchingPublisher: View {
  var model: Model
  var texts: TwoTexts
  var handles: TextHandles

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "only", log: KeyLog())
        .focusedValue(
          \.testText, model.hidden ? Bindable(texts).second : Bindable(texts).first)
      TextHolder(handles: handles)
    }
  }
}

/// A reader of the focused text that builds the view publishing it, which each notice to the reader builds again.
private struct ReadingPublisher: View {
  var texts: TwoTexts
  var handles: TextHandles
  @FocusedValue(\.testText) private var text

  var body: some View {
    handles.bodies += 1
    return VStack(spacing: 0) {
      KeyPad(name: "only", log: KeyLog()).focusedValue(\.testText, Bindable(texts).first)
      Text(text?.wrappedValue ?? "-")
    }
  }
}

/// What makes the publisher of a `LaterSwitchingPublisher` switch its Binding within a layout.
private enum SwitchCause: CaseIterable {
  case geometryChange
  case preferenceChange
  case changeOfGeometryRead
  case appearanceAfterGeometryRead
  case changeAfterGeometryChange
  case appearanceAfterGeometryChange
}

private struct WidthKey: PreferenceKey {
  static var defaultValue: Double { 0 }
  static func reduce(value: inout Double, nextValue: () -> Double) {
    value = max(value, nextValue())
  }
}

/// A publisher that switches its Binding once the layout finds the surface wide.
private struct LaterSwitchingPublisher: View {
  var cause: SwitchCause
  var model: Model
  var texts: TwoTexts
  var handles: TextHandles

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "only", log: KeyLog())
        .focusedValue(
          \.testText, model.hidden ? Bindable(texts).second : Bindable(texts).first)
      TextHolder(handles: handles)
      switcher
    }
  }

  /// Sets `model.disabled` once the layout finds the surface wide, for an action of the update after it to see.
  private var widening: some View {
    Color.red.frame(height: 10)
      .onGeometryChange(
        for: Bool.self, of: { $0.size.width > 300 },
        action: { isWide in
          if isWide { model.disabled = true }
        })
  }

  @ViewBuilder private var switcher: some View {
    switch cause {
    case .geometryChange:
      Color.red.frame(height: 10)
        .onGeometryChange(
          for: Bool.self, of: { $0.size.width > 300 },
          action: { isWide in
            if isWide { model.hidden = true }
          })
    case .preferenceChange:
      GeometryReader { proxy in
        Color.red.preference(key: WidthKey.self, value: proxy.size.width)
      }
      .frame(height: 10)
      .onPreferenceChange(WidthKey.self) { width in
        if width > 300 { model.hidden = true }
      }
    case .changeOfGeometryRead:
      GeometryReader { proxy in
        Color.red.onChange(of: proxy.size.width > 300) { _, isWide in
          if isWide { model.hidden = true }
        }
      }
      .frame(height: 10)
    case .appearanceAfterGeometryRead:
      GeometryReader { proxy in
        if proxy.size.width > 300 {
          Color.red.onAppear { model.hidden = true }
        }
      }
      .frame(height: 10)
    case .changeAfterGeometryChange:
      widening
        .onChange(of: model.disabled) { model.hidden = true }
    case .appearanceAfterGeometryChange:
      widening
      if model.disabled {
        Color.red.frame(height: 10).onAppear { model.hidden = true }
      }
    }
  }
}

private struct TwoPublishers: View {
  var texts: TwoTexts
  var handles: TextHandles

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "first", log: KeyLog()).focusedValue(\.testText, Bindable(texts).first)
      KeyPad(name: "second", log: KeyLog()).focusedValue(\.testText, Bindable(texts).second)
      TextHolder(handles: handles)
    }
  }
}

/// What makes the `Switcher` of a `StateSwitchingPublisher` write the publisher's `@State`.
private enum StateSwitch: CaseIterable {
  case changeBeforeLayout
  case changeWithinLayout
  case appearanceWithinLayout
}

private struct Switcher: View {
  var cause: StateSwitch
  var model: Model
  @Binding var switched: Bool

  var body: some View {
    VStack(spacing: 0) {
      Color.red.frame(height: 10)
        .onGeometryChange(
          for: Bool.self, of: { $0.size.width > 300 },
          action: { isWide in
            if isWide { model.disabled = true }
          })
      if cause == .appearanceWithinLayout {
        if model.disabled {
          Color.red.frame(height: 10).onAppear { switched = true }
        }
      } else {
        Color.red.frame(height: 10)
          .onChange(of: model.disabled) { _, isDisabled in
            if isDisabled { switched = true }
          }
      }
    }
  }
}

/// A publisher that switches its Binding by its own `@State`, which a view inside it writes.
private struct StateSwitchingPublisher: View {
  var cause: StateSwitch
  var model: Model
  var texts: TwoTexts
  var handles: TextHandles
  @State private var switched = false

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "only", log: KeyLog())
        .focusedValue(\.testText, switched ? Bindable(texts).second : Bindable(texts).first)
      TextHolder(handles: handles)
      Switcher(cause: cause, model: model, switched: $switched)
    }
  }
}

private struct Toggled: View {
  var handles: ToggleHandles
  @State private var isOn = false

  var body: some View {
    handles.isOn = $isOn
    return Text(isOn ? "on" : "off")
  }
}

@MainActor private final class ToggleHandles {
  var isOn: Binding<Bool>?
}

@MainActor
struct KeyPad: CustomPrimitiveView {
  let name: String
  let log: KeyLog
  var isInput = false
  var onInputEnded: @MainActor () -> Void = {}

  func handleTextInputEnded() { onInputEnded() }

  var isFocusable: Bool { true }
  var acceptsTextInput: Bool { isInput }

  func sizeThatFits(
    _ proposal: ProposedViewSize, environment: EnvironmentValues, textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: 80, height: 20)
  }

  func draw(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    []
  }

  func accessibility(
    in frame: Rect, environment: EnvironmentValues, interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .button, label: name, value: nil, bounds: frame, actions: [])
  }

  func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    let takes: [PrimitiveKey] = isInput ? [.enter, .backspace] : [.space, .enter]
    guard takes.contains(key) else { return false }
    log.events.append("\(name) \(key)")
    return true
  }
}

@MainActor
func settle(_ graph: ViewGraph, _ surface: SurfaceID) -> [String] {
  let size = Size(width: 300, height: 300)
  var ops = graph.render(surface: surface, in: size)
  for _ in 0..<3 { ops = graph.render(surface: surface, in: size) }
  return ops.compactMap { op in
    guard case .text(let text, _, _, _) = op else { return nil }
    return text
  }
}

/// Presses and releases the primary button on the middle of the element labelled `label`.
@MainActor
func click(_ label: String, in graph: ViewGraph, _ surface: SurfaceID) throws {
  func find(_ node: AccessibilityNode) -> Rect? {
    node.info.label == label ? node.info.bounds : node.children.lazy.compactMap(find).first
  }
  let bounds = try #require(graph.accessibilityTree(for: surface).flatMap(find))
  let point = Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: 0))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
}

private enum Field: Hashable {
  case name
  case mail
  case later
}

@Observable @MainActor private final class Model {
  var hidden = false
  var disabled = false
  var showsLater = false
  var presented = false
  var title = "one"
  var onSaves = 0
}

@Observable @MainActor private final class Document {
  var name: String
  init(_ name: String) { self.name = name }
}

@MainActor private final class Handles {
  var flag: FocusState<Bool>.Binding?
  var field: FocusState<Field?>.Binding?
  var bodies = 0
}

private struct FlagForm: View {
  var handles: Handles
  var log: KeyLog
  var focusesOnAppear = false
  @FocusState private var isOn: Bool

  var body: some View {
    handles.bodies += 1
    return VStack(spacing: 0) {
      KeyPad(name: "first", log: log)
      KeyPad(name: "bound", log: log).focused($isOn)
      Text("on \(isOn)")
    }
    .onAppear {
      handles.flag = $isOn
      if focusesOnAppear { isOn = true }
    }
  }
}

private struct FieldForm: View {
  var model: Model
  var handles: Handles
  var log: KeyLog
  @FocusState private var field: Field?

  var body: some View {
    handles.bodies += 1
    return VStack(spacing: 0) {
      KeyPad(name: "name", log: log, isInput: true).focused($field, equals: .name)
      VStack(spacing: 0) {
        KeyPad(name: "mail", log: log, isInput: true).focused($field, equals: .mail)
      }
      .disabled(model.disabled)
      .hiddenMounted(model.hidden)
      if model.showsLater {
        KeyPad(name: "later", log: log).focused($field, equals: .later)
      }
      Text("field \(field.map { "\($0)" } ?? "none")")
    }
    .onAppear { handles.field = $field }
    .sheet(isPresented: Bindable(model).presented) { KeyPad(name: "sheet", log: log) }
  }
}

private struct Twins: View {
  var handles: Handles
  var log: KeyLog
  @FocusState private var isOn: Bool

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "covered", log: log).focused($isOn).hiddenMounted(true)
      KeyPad(name: "off", log: log).focused($isOn).disabled(true)
      KeyPad(name: "shown", log: log).focused($isOn)
    }
    .onAppear { handles.flag = $isOn }
  }
}

private struct Lone: View {
  var model: Model
  var handles: Handles
  @FocusState private var isOn: Bool

  var body: some View {
    VStack(spacing: 0) {
      if model.showsLater {
        KeyPad(name: "lone", log: KeyLog()).focused($isOn)
      }
      KeyPad(name: "free", log: KeyLog())
      Text("on \(isOn)")
    }
    .onAppear { handles.flag = $isOn }
  }
}

/// Values that nothing compares, or that compare equal to other ones.
private struct Plain { var name: String }

@Observable private final class Alike: Equatable {
  let name: String
  init(_ name: String) { self.name = name }
  static func == (lhs: Alike, rhs: Alike) -> Bool { true }
}

private struct PlainKey: FocusedValueKey { typealias Value = Plain }

@Observable @MainActor private final class Choice {
  var name = "one"
  var object = Alike("first")
}

private struct Uncompared: View {
  var choice: Choice
  @FocusedValue(\.testPlain) private var plain

  var body: some View {
    VStack(spacing: 0) {
      Text("plain \(plain?.name ?? "-")")
      // The reader holds the publisher, so each of its builds builds that again.
      KeyPad(name: "publisher", log: KeyLog())
        .focusedSceneValue(\.testPlain, Plain(name: choice.name))
    }
  }
}

private struct ObjectReader: View {
  @FocusedValue(Alike.self) private var object

  var body: some View { Text("object \(object?.name ?? "-")") }
}

private struct ObjectPublisher: View {
  var choice: Choice

  var body: some View {
    // Observation tells nothing of a swap to an equal object, so the name is what builds this again.
    KeyPad(name: choice.name, log: KeyLog()).focusedSceneValue(choice.object)
  }
}

private struct Pair: View {
  var handles: Handles
  @FocusState private var isOn: Bool

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "upper", log: KeyLog()).focused($isOn)
      KeyPad(name: "lower", log: KeyLog()).focused($isOn)
    }
    .onAppear { handles.flag = $isOn }
  }
}

/// Sends focus back to `name` the first time it leaves it.
private struct Returning: View {
  var handles: Handles
  @FocusState private var field: Field?
  @State private var returned = false

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(
        name: "name", log: KeyLog(), isInput: true,
        onInputEnded: {
          if !returned {
            returned = true
            field = .name
          }
        }
      )
      .focused($field, equals: .name)
      KeyPad(name: "mail", log: KeyLog()).focused($field, equals: .mail)
      Text("field \(field.map { "\($0)" } ?? "none")")
    }
    .onAppear { handles.field = $field }
  }
}

private struct Layers: View {
  var model: Model
  var handles: Handles

  var body: some View {
    VStack(spacing: 0) {
      KeyPad(name: "behind", log: KeyLog())
    }
    .sheet(isPresented: Bindable(model).presented) {
      VStack(spacing: 0) {
        KeyPad(name: "in sheet", log: KeyLog()).focusedValue(\.testScene, "focused")
        Text("x").focusedSceneValue(\.testScene, "from sheet")
        Reader(handles: handles)
      }
    }
    .focusedValue(\.testTitle, "presenter")
  }
}

private struct TitleKey: FocusedValueKey { typealias Value = String }
private struct SceneKey: FocusedValueKey { typealias Value = String }
private struct SaveKey: FocusedValueKey { typealias Value = @MainActor () -> Void }
private struct TextKey: FocusedValueKey { typealias Value = Binding<String> }

extension FocusedValues {
  fileprivate var testTitle: String? {
    get { self[TitleKey.self] }
    set { self[TitleKey.self] = newValue }
  }

  fileprivate var testScene: String? {
    get { self[SceneKey.self] }
    set { self[SceneKey.self] = newValue }
  }

  fileprivate var testPlain: Plain? {
    get { self[PlainKey.self] }
    set { self[PlainKey.self] = newValue }
  }

  fileprivate var testSave: (@MainActor () -> Void)? {
    get { self[SaveKey.self] }
    set { self[SaveKey.self] = newValue }
  }

  fileprivate var testText: Binding<String>? {
    get { self[TextKey.self] }
    set { self[TextKey.self] = newValue }
  }
}

private struct Reader: View {
  var handles: Handles
  @FocusedValue(\.testTitle) private var title
  @FocusedValue(\.testScene) private var scene
  @FocusedValue(Document.self) private var document

  var body: some View {
    handles.bodies += 1
    return VStack(spacing: 0) {
      Text("title \(title ?? "-")")
      Text("scene \(scene ?? "-")")
      Text("document \(document?.name ?? "-")")
    }
  }
}

private struct Publishing: View {
  var model: Model
  var document: Document
  var handles: Handles
  var log: KeyLog

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        KeyPad(name: "outer", log: log)
        KeyPad(name: "inner", log: log)
          .focusedValue(\.testTitle, "inner")
          .focusedValue(document)
        KeyPad(name: "silent", log: log).focusedValue(\.testTitle, nil)
      }
      .focusedValue(\.testTitle, model.title)
      KeyPad(name: "aside", log: log)
        .focusedSceneValue(\.testScene, "aside")
        .hiddenMounted(model.hidden)
      Reader(handles: handles)
    }
  }
}

private struct ActionReader: View {
  var handles: Handles
  @FocusedValue(\.testSave) private var save
  @FocusedValue(\.testText) private var text

  var body: some View {
    handles.bodies += 1
    return VStack(spacing: 0) {
      Text("text \(text?.wrappedValue ?? "-")")
      KeyPad(name: "reader", log: KeyLog())
        .keyboardShortcut("s")
        .onKeyPress("r") {
          save?()
          return .handled
        }
    }
  }
}

private struct ActionForm: View {
  var model: Model
  var handles: Handles
  var log: KeyLog

  var body: some View {
    let saved = model.title
    return VStack(spacing: 0) {
      ActionReader(handles: handles)
      KeyPad(name: "unused", log: log)
        .focusedSceneValue(\.testSave) { log.events.append("save \(saved)") }
        .focusedSceneValue(\.testText, Bindable(model).title)
    }
  }
}

@MainActor
struct FocusStateAndValuesTests {
  @Test func `a Bool focus state moves focus into its view and takes it away`() throws {
    let handles = Handles()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(FlagForm(handles: handles, log: log))
    #expect(settle(graph, surface) == ["on false"])
    let flag = try #require(handles.flag)

    flag.wrappedValue = true
    #expect(settle(graph, surface) == ["on true"])
    #expect(graph.sendKey(surface: surface, .space))
    #expect(log.events == ["bound space"])

    flag.wrappedValue = false
    #expect(settle(graph, surface) == ["on false"])
    #expect(graph.focusedID(for: surface) == nil)
  }

  @Test func `a focus state set in onAppear is applied at the first layout`() {
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(FlagForm(handles: Handles(), log: log, focusesOnAppear: true))
    #expect(settle(graph, surface) == ["on true"])
    graph.sendKey(surface: surface, .space)
    #expect(log.events == ["bound space"])
  }

  @Test func `an optional focus state moves between views and reverts where none is on screen`()
    throws
  {
    let handles = Handles()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(FieldForm(model: Model(), handles: handles, log: log))
    _ = settle(graph, surface)
    let field = try #require(handles.field)

    for value in [Field.mail, .name] {
      field.wrappedValue = value
      #expect(settle(graph, surface) == ["field \(value)"])
      graph.sendKey(surface: surface, .enter)
    }
    #expect(log.events == ["mail enter", "name enter"])

    field.wrappedValue = .later
    #expect(settle(graph, surface) == ["field name"])

    field.wrappedValue = nil
    #expect(settle(graph, surface) == ["field none"])
    #expect(graph.focusedID(for: surface) == nil)
  }

  @Test func `a focus state reaches a view that appears with the same change`() throws {
    let model = Model()
    let handles = Handles()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(FieldForm(model: model, handles: handles, log: log))
    _ = settle(graph, surface)

    model.showsLater = true
    try #require(handles.field).wrappedValue = .later
    // A layout with no update before it, as the view the write names is not built yet.
    graph.layout(surface: surface, in: Size(width: 300, height: 300))
    #expect(settle(graph, surface) == ["field later"])
    graph.sendKey(surface: surface, .space)
    #expect(log.events == ["later space"])
  }

  @Test func `Tab, a press and clearFocus write the focus state, and nothing rebuilds for ever`()
    throws
  {
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(FieldForm(model: Model(), handles: handles, log: KeyLog()))
    _ = settle(graph, surface)

    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface) == ["field name"])
    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface) == ["field mail"])
    graph.sendKey(surface: surface, .tab, shift: true)
    #expect(settle(graph, surface) == ["field name"])

    try click("mail", in: graph, surface)
    #expect(try #require(handles.field).wrappedValue == .mail)
    #expect(settle(graph, surface) == ["field mail"])

    graph.clearFocus(surface: surface)
    #expect(settle(graph, surface) == ["field none"])
    let bodies = handles.bodies
    _ = settle(graph, surface)
    #expect(handles.bodies == bodies)
    #expect(graph.update().isEmpty)
  }

  @Test func `a hidden or disabled view takes no focus, and one hidden with focus gives it up`()
    throws
  {
    let model = Model()
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(FieldForm(model: model, handles: handles, log: KeyLog()))
    _ = settle(graph, surface)
    let field = try #require(handles.field)

    field.wrappedValue = .mail
    #expect(settle(graph, surface) == ["field mail"])
    model.hidden = true
    #expect(settle(graph, surface) == ["field none"])
    #expect(graph.focusedID(for: surface) == nil)

    field.wrappedValue = .mail
    #expect(settle(graph, surface) == ["field none"])
    #expect(graph.focusedID(for: surface) == nil)

    model.hidden = false
    model.disabled = true
    _ = settle(graph, surface)
    field.wrappedValue = .mail
    #expect(settle(graph, surface) == ["field none"])
  }

  @Test func `a hidden view bound first leaves the focus to one on screen`() throws {
    let handles = Handles()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(Twins(handles: handles, log: log))
    _ = settle(graph, surface)

    try #require(handles.flag).wrappedValue = true
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .space)
    #expect(log.events == ["shown space"])
  }

  @Test func `a write that no control on screen can take goes back`() throws {
    let model = Model()
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(Lone(model: model, handles: handles))
    _ = settle(graph, surface)
    let flag = try #require(handles.flag)

    flag.wrappedValue = true
    #expect(settle(graph, surface) == ["on false"])
    #expect(flag.wrappedValue == false)

    graph.sendKey(surface: surface, .tab)
    let free = graph.focusedID(for: surface)
    // Nothing is bound on screen, so there is no focus for `false` to take away.
    flag.wrappedValue = false
    _ = settle(graph, surface)
    #expect(graph.focusedID(for: surface) == free)
  }

  @Test func `a focus state is cleared when its one view with focus goes away`() throws {
    let model = Model()
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(Lone(model: model, handles: handles))
    model.showsLater = true
    _ = settle(graph, surface)
    try #require(handles.flag).wrappedValue = true
    #expect(settle(graph, surface) == ["on true"])
    model.showsLater = false
    #expect(settle(graph, surface) == ["on false"])
  }

  @Test func `a write of the value that has focus leaves focus where it is`() throws {
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(Pair(handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    graph.sendKey(surface: surface, .tab)
    let focused = graph.focusedID(for: surface)
    try #require(handles.flag).wrappedValue = true
    _ = settle(graph, surface)
    #expect(graph.focusedID(for: surface) == focused)
  }

  @Test func `a press stands over a write not yet applied`() throws {
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(FieldForm(model: Model(), handles: handles, log: KeyLog()))
    _ = settle(graph, surface)
    try #require(handles.field).wrappedValue = .name
    try click("mail", in: graph, surface)
    #expect(settle(graph, surface) == ["field mail"])
  }

  @Test func `a write made as a text input loses focus stands`() throws {
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(Returning(handles: handles))
    #expect(settle(graph, surface) == ["field none"])
    let field = try #require(handles.field)
    field.wrappedValue = .name
    _ = settle(graph, surface)
    field.wrappedValue = .mail
    #expect(settle(graph, surface) == ["field name"])
  }

  @Test func `a sheet's values are read, and the presenter's own are not`() {
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(Layers(model: model, handles: Handles()))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    model.presented = true
    #expect(settle(graph, surface).contains("scene from sheet"))
    graph.sendKey(surface: surface, .tab)
    let texts = settle(graph, surface)
    // The focused view's value stands over the scene's, and the view presenting is not around the focus.
    #expect(texts.contains("scene focused"))
    #expect(texts.contains("title -"))
  }

  @Test func `a value nothing compares reaches the reader that holds its publisher`() {
    let choice = Choice()
    let graph = ViewGraph()
    let surface = graph.addSurface(Uncompared(choice: choice))
    #expect(settle(graph, surface) == ["plain one"])
    choice.name = "two"
    #expect(settle(graph, surface) == ["plain two"])
    #expect(graph.update().isEmpty)
  }

  @Test func `an equal other object takes the place of the one published`() {
    let choice = Choice()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      VStack(spacing: 0) {
        ObjectReader()
        ObjectPublisher(choice: choice)
      })
    #expect(settle(graph, surface) == ["object first"])
    choice.object = Alike("second")
    choice.name = "two"
    #expect(settle(graph, surface) == ["object second"])
  }

  @Test func `a sheet takes the focus from the views behind it and their focus state`() throws {
    let model = Model()
    let handles = Handles()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(FieldForm(model: model, handles: handles, log: log))
    _ = settle(graph, surface)
    let field = try #require(handles.field)
    field.wrappedValue = .name
    _ = settle(graph, surface)

    model.presented = true
    _ = settle(graph, surface)
    #expect(field.wrappedValue == nil)
    field.wrappedValue = .mail
    _ = settle(graph, surface)
    #expect(field.wrappedValue == nil)
    #expect(graph.focusedID(for: surface) == nil)
  }

  @Test func `a focused value is the innermost one around the focus`() throws {
    let model = Model()
    let handles = Handles()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Publishing(model: model, document: Document("draft"), handles: handles, log: KeyLog()))
    #expect(settle(graph, surface) == ["title -", "scene aside", "document -"])

    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface) == ["title one", "scene aside", "document -"])
    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface) == ["title inner", "scene aside", "document draft"])
    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface) == ["title one", "scene aside", "document -"])

    model.title = "two"
    #expect(settle(graph, surface) == ["title two", "scene aside", "document -"])
    let bodies = handles.bodies
    _ = settle(graph, surface)
    #expect(handles.bodies == bodies)
  }

  @Test func `a scene value shows wherever focus is, unless its view is hidden`() {
    let model = Model()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Publishing(model: model, document: Document("draft"), handles: Handles(), log: KeyLog()))
    #expect(settle(graph, surface)[1] == "scene aside")
    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface)[1] == "scene aside")

    model.hidden = true
    #expect(settle(graph, surface)[1] == "scene -")
    model.hidden = false
    #expect(settle(graph, surface)[1] == "scene aside")
  }

  @Test func `a focused observable object is observed by its reader`() {
    let document = Document("draft")
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Publishing(model: Model(), document: document, handles: Handles(), log: KeyLog()))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface)[2] == "document draft")
    document.name = "final"
    #expect(settle(graph, surface)[2] == "document final")
  }

  @Test func `a focused closure is the latest published, and a focused binding is followed`() {
    let model = Model()
    let handles = Handles()
    let log = KeyLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(ActionForm(model: model, handles: handles, log: log))
    #expect(settle(graph, surface) == ["text one"])
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    #expect(graph.sendKeyPress(surface: surface, key: "r", characters: "r"))

    model.title = "two"
    #expect(settle(graph, surface) == ["text two"])
    graph.sendKeyPress(surface: surface, key: "r", characters: "r")
    #expect(log.events == ["save one", "save two"])
    let bodies = handles.bodies
    _ = settle(graph, surface)
    #expect(handles.bodies == bodies)
  }

  @Test func `a reader of a focused Binding has the one of the view focus moved to`() throws {
    let two = TwoTexts()
    let handles = TextHandles()
    let graph = ViewGraph()
    let surface = graph.addSurface(TwoPublishers(texts: two, handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    try #require(handles.text).wrappedValue = "written"
    #expect(two.first == "same")
    #expect(two.second == "written")
  }

  @Test func `a reader has the Binding the focused view switched to, equal as its value is`() throws
  {
    let model = Model()
    let two = TwoTexts()
    let handles = TextHandles()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      SwitchingPublisher(model: model, texts: two, handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    model.hidden = true
    _ = settle(graph, surface)
    try #require(handles.text).wrappedValue = "written"
    #expect(two.first == "same")
    #expect(two.second == "written")
  }

  @Test(arguments: SwitchCause.allCases)
  fileprivate func `a reader has the Binding switched to within a layout`(cause: SwitchCause)
    throws
  {
    let model = Model()
    let two = TwoTexts()
    let handles = TextHandles()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      LaterSwitchingPublisher(cause: cause, model: model, texts: two, handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    try #require(!model.hidden)
    let wide = Size(width: 400, height: 300)
    _ = graph.render(surface: surface, in: wide)
    try #require(model.hidden)
    try #require(handles.text).wrappedValue = "written"
    #expect(two.first == "same")
    #expect(two.second == "written")
  }

  @Test func `a reader has the Binding switched to by the update before a layout`() throws {
    let model = Model()
    let two = TwoTexts()
    let handles = TextHandles()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      LaterSwitchingPublisher(
        cause: .changeAfterGeometryChange, model: model, texts: two, handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    try #require(!model.hidden)
    model.disabled = true
    _ = graph.render(surface: surface, in: Size(width: 300, height: 300))
    try #require(model.hidden)
    try #require(handles.text).wrappedValue = "written"
    #expect(two.first == "same")
    #expect(two.second == "written")
  }

  @Test(arguments: StateSwitch.allCases)
  fileprivate func `a reader has the Binding an unbuilt State change switched to`(
    cause: StateSwitch
  ) throws {
    let model = Model()
    let two = TwoTexts()
    let handles = TextHandles()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      StateSwitchingPublisher(cause: cause, model: model, texts: two, handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    _ = settle(graph, surface)
    var width = 400.0
    if cause == .changeBeforeLayout {
      model.disabled = true
      width = 300
    }
    _ = graph.render(surface: surface, in: Size(width: width, height: 300))
    try #require(handles.text).wrappedValue = "written"
    #expect(two.first == "same")
    #expect(two.second == "written")
  }

  @Test func `an unbuilt State change of another surface calls for no layout pass`() throws {
    let handles = ToggleHandles()
    let graph = ViewGraph()
    let still = graph.addSurface(Text("still"))
    let other = graph.addSurface(Toggled(handles: handles))
    let size = Size(width: 300, height: 300)
    _ = graph.render(surface: still, in: size)
    _ = graph.render(surface: other, in: size)
    try #require(handles.isOn).wrappedValue = true
    graph.layout(surface: still, in: size)
    #expect(graph.lastLayoutPassCount == 1)
  }

  @Test func `a reader that builds the publisher of its Binding comes to rest`() {
    let handles = TextHandles()
    let graph = ViewGraph()
    let surface = graph.addSurface(ReadingPublisher(texts: TwoTexts(), handles: handles))
    _ = settle(graph, surface)
    graph.sendKey(surface: surface, .tab)
    #expect(settle(graph, surface) == ["same"])
    let bodies = handles.bodies
    _ = settle(graph, surface)
    #expect(handles.bodies == bodies)
  }
}
