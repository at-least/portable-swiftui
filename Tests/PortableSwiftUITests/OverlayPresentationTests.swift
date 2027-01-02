import Observation
import PortableSwiftUI
import Testing

@MainActor
private final class ControlLog {
  var clicks = 0
  var keys: [PrimitiveKey] = []
  var textInputEndedCount = 0
}

/// A control of a presentation test: a focusable block that counts its clicks and keys, tells by
/// `handleTextInputEnded` when it stops being the input method's, and handles every key itself when `handlesKeys`
/// is set.
@MainActor
private struct TestControl: CustomPrimitiveView {
  let label: String
  var width: Double = 100
  var height: Double = 30
  var focusable = true
  var isTextInput = false
  var handlesKeys = false
  var log = ControlLog()
  var onClick: (@MainActor () -> Void)? = nil

  var isFocusable: Bool { focusable }
  var acceptsTextInput: Bool { isTextInput }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: width, height: height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, interaction.isFocused ? .blue : .secondary)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: isTextInput ? .textField : .button,
      label: label,
      value: interaction.isFocused ? "focused" : "idle",
      bounds: frame,
      actions: interaction.isDisabled ? [] : [.focus])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      log.clicks += 1
      onClick?()
    }
  }

  func handleKey(_ key: PrimitiveKey, modifiers: PrimitiveKeyModifiers) -> Bool {
    log.keys.append(key)
    return handlesKeys
  }

  func textInputCaretRect(
    in frame: Rect,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Rect? {
    guard isTextInput else { return nil }
    return Rect(x: frame.x + 2, y: frame.y + 4, width: 2, height: frame.height - 8)
  }

  func handleTextInputEnded() {
    log.textInputEndedCount += 1
  }
}

/// What the tests present and dismiss: an `@Observable` model, so that the bindings a `.sheet` and a `.popover` take
/// are read under observation by the node presenting, and a change made by the test reaches the graph.
@Observable
@MainActor
private final class PresentationModel {
  var showSheet = false
  var showPopover = false
}

/// The logs of the controls a test's views hold, each read by the test after the views were built.
@MainActor
private final class Logs {
  let a = ControlLog()
  let field = ControlLog()
  let c = ControlLog()
  let sheetFirst = ControlLog()
  let sheetSecond = ControlLog()
  let popover = ControlLog()
  let popoverSecond = ControlLog()
  let corner = ControlLog()
}

/// A view reading `EnvironmentValues.dismiss`, which its control calls when clicked. A control that takes no focus
/// leaves the focus where it was, on a text input of the sheet.
@MainActor
private struct DismissingContent: View {
  @Environment(\.dismiss) private var dismiss
  var log = ControlLog()
  var focusable = true

  var body: some View {
    TestControl(label: "Dismiss", focusable: focusable, log: log, onClick: { dismiss() })
  }
}

/// A model with a flag for each of three presentations chained on one view.
@Observable
@MainActor
private final class ChainedModel {
  var showSheet = false
  var showAlert = false
  var showDialog = false
}

/// The content of the sheet in most tests: a title and two controls, in a card 132 x 133 points.
@MainActor
private struct SheetCard: View {
  var logs: Logs

  var body: some View {
    VStack(spacing: 12) {
      Text("Sheet title")
      TestControl(label: "S1", log: logs.sheetFirst)
      TestControl(label: "S2", log: logs.sheetSecond)
    }
    .padding(16)
    .accessibilityLabel("Sheet card")
  }
}

/// A content that brings its own chrome, as the Sequoia surfaces do.
@MainActor
private struct ChromeContent: View, PresentationChromeView {
  var body: some View {
    Rectangle().fill(Color.blue).frame(width: 100, height: 100)
  }
}

/// A view that tells, as its accessibility value, how many presentations deep it is shown.
@MainActor
private struct DepthReader: View {
  @Environment(\.presentationDepth) private var depth
  let label: String

  var body: some View {
    EmptyView().accessibilityLabel(label).accessibilityValue("\(depth)")
  }
}

/// Wraps `content` and counts, through `onChange(of:)`, the times the model's popover was dismissed: its flag
/// turning from true to false, as a `.popover` has no `onDismiss` of its own.
@MainActor
private struct PopoverDismissalCounter<Content: View>: View {
  let model: PresentationModel
  let count: @MainActor () -> Void
  let content: Content

  init(
    model: PresentationModel,
    count: @escaping @MainActor () -> Void,
    @ViewBuilder content: () -> Content
  ) {
    self.model = model
    self.count = count
    self.content = content()
  }

  var body: some View {
    content.onChange(of: model.showPopover) { wasPresented, isPresented in
      if wasPresented, !isPresented {
        count()
      }
    }
  }
}

/// A host presenting a sheet and a popover over a background of three controls, `A`, the text field `Field` and `C`,
/// 114 points tall and centered on the surface, and a 40 x 20 control `Corner` at the surface's top-leading corner,
/// outside a sheet's card. The popover is attached to the three controls, below them by its default arrow edge.
@MainActor
private struct PresentationHost<SheetContent: View, PopoverContent: View>: View {
  @Bindable var model: PresentationModel
  let logs: Logs
  var onSheetDismiss: (@MainActor () -> Void)?
  let sheetContent: () -> SheetContent
  let popoverContent: () -> PopoverContent
  /// Whether the stack of controls has a popover of its own, shown by `showPopover`, beside the sheet.
  let presentsRootPopover: Bool

  init(
    model: PresentationModel,
    logs: Logs,
    presentsRootPopover: Bool = true,
    onSheetDismiss: (@MainActor () -> Void)? = nil,
    sheetContent: @escaping () -> SheetContent,
    popoverContent: @escaping () -> PopoverContent
  ) {
    self.model = model
    self.logs = logs
    self.presentsRootPopover = presentsRootPopover
    self.onSheetDismiss = onSheetDismiss
    self.sheetContent = sheetContent
    self.popoverContent = popoverContent
  }

  var body: some View {
    ZStack {
      TestControl(label: "Corner", width: 40, height: 20, log: logs.corner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      VStack(spacing: 12) {
        TestControl(label: "A", log: logs.a)
        TestControl(label: "Field", isTextInput: true, log: logs.field)
        TestControl(label: "C", log: logs.c)
      }
      .sheet(isPresented: $model.showSheet, onDismiss: onSheetDismiss, content: sheetContent)
      .popover(
        isPresented: presentsRootPopover ? $model.showPopover : .constant(false),
        content: popoverContent)
    }
  }
}

/// A white 100 x 40 view centered on the surface, with a popover holding a 120 x 60 control attached to `anchor`
/// of it, on the side its arrow edge leaves it.
@MainActor
private struct AnchoredPopoverHost: View {
  @Bindable var model: PresentationModel
  let anchor: PopoverAttachmentAnchor
  let arrowEdge: Edge
  let log: ControlLog

  init(
    model: PresentationModel,
    anchor: PopoverAttachmentAnchor = .rect(.bounds),
    arrowEdge: Edge,
    log: ControlLog
  ) {
    self.model = model
    self.anchor = anchor
    self.arrowEdge = arrowEdge
    self.log = log
  }

  var body: some View {
    Color.white
      .frame(width: 100, height: 40)
      .popover(
        isPresented: $model.showPopover, attachmentAnchor: anchor, arrowEdge: arrowEdge
      ) {
        TestControl(label: "Pop", width: 120, height: 60, log: log)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private let surfaceSize = Size(width: 400, height: 300)
private let surfaceBounds = Rect(x: 0, y: 0, width: 400, height: 300)

private func findNode(label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label: label, in: child) { return found }
  }
  return nil
}

private func requireNode(_ label: String, in tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    tree.flatMap { findNode(label: label, in: $0) },
    "no accessibility node is labeled \"\(label)\"")
}

private func hasNode(_ label: String, in tree: AccessibilityNode?) -> Bool {
  tree.flatMap { findNode(label: label, in: $0) } != nil
}

private func allLabels(_ root: AccessibilityNode) -> [String] {
  [root.info.label] + root.children.flatMap { allLabels($0) }
}

private func isFocused(_ node: AccessibilityNode) -> Bool {
  node.info.value == "focused"
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

private func isText(_ op: DrawOp) -> Bool {
  if case .text = op { return true }
  return false
}

private func isScrim(_ op: DrawOp) -> Bool {
  if case .fillRect(_, let color) = op { return color == PresentationMetrics.sheetScrim }
  return false
}

private func isPlainCardFill(_ op: DrawOp) -> Bool {
  if case .fillSquircle(_, let radius, .white) = op {
    return radius == PresentationMetrics.plainCardCornerRadius
  }
  return false
}

private func isClipRoundedRect(_ op: DrawOp) -> Bool {
  if case .clipRoundedRect = op { return true }
  return false
}

/// A press and a release of the primary button at `point`.
@MainActor
private func click(_ graph: ViewGraph, surface: SurfaceID, at point: Point, timestamp: Double = 0) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: timestamp))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: timestamp + 0.1))
}

@MainActor
private func binding<Model: AnyObject>(
  to model: Model, _ keyPath: ReferenceWritableKeyPath<Model, Bool>
) -> Binding<Bool> {
  Binding(get: { model[keyPath: keyPath] }, set: { model[keyPath: keyPath] = $0 })
}

@MainActor
struct OverlayPresentationTests {
  // MARK: Sheets

  @Test func `sheet shows a scrim and a centered card while presented, and nothing once dismissed`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(model: model, logs: logs, sheetContent: { SheetCard(logs: logs) }) {
        EmptyView()
      })
    let opsBefore = graph.render(surface: surface, in: surfaceSize)
    let treeBefore = graph.accessibilityTree(for: surface)
    let countBefore = graph.mountedNodeCount(for: surface)
    #expect(!opsBefore.contains(where: isScrim))
    #expect(hasNode("A", in: treeBefore))
    #expect(!hasNode("S1", in: treeBefore))

    model.showSheet = true
    let opsShown = graph.render(surface: surface, in: surfaceSize)
    let treeShown = try #require(graph.accessibilityTree(for: surface))
    #expect(opsShown.filter(isScrim).map { rect(of: $0) } == [surfaceBounds])
    // The window's one child is the sheet's modal container, over the controls behind it.
    #expect(treeShown.children.count == 1)
    let sheetContainer = try #require(treeShown.children.first)
    #expect(sheetContainer.info.role == .group)
    #expect(sheetContainer.info.label == "Sheet")
    #expect(allLabels(treeShown) == ["", "Sheet", "Sheet card", "Sheet title", "S1", "S2"])
    // The card hugs its content: the title and two controls, 16 points around, centered on the surface.
    let card = try requireNode("Sheet card", in: treeShown)
    #expect(card.info.bounds == Rect(x: 134, y: 83.5, width: 132, height: 133))
    #expect(sheetContainer.info.bounds == card.info.bounds)
    #expect(graph.mountedNodeCount(for: surface) > countBefore)
    // The scrim is painted after the surface's own content: the four controls' fills.
    #expect(opsShown.count > 4)
    #expect(
      opsShown.prefix(4).allSatisfy { op in
        if case .fillRect = op { return true }
        return false
      })
    #expect(isScrim(opsShown[4]))

    model.showSheet = false
    let opsAfter = graph.render(surface: surface, in: surfaceSize)
    let treeAfter = graph.accessibilityTree(for: surface)
    #expect(!opsAfter.contains(where: isScrim))
    #expect(!opsAfter.contains(where: isPlainCardFill))
    #expect(hasNode("A", in: treeAfter))
    #expect(!hasNode("S1", in: treeAfter))
    #expect(graph.mountedNodeCount(for: surface) == countBefore)
  }

  @Test
  func
    `sheet draws a plain card around content without chrome of its own, and none around a PresentationChromeView`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(model: model, logs: logs, sheetContent: { SheetCard(logs: logs) }) {
        EmptyView()
      })
    model.showSheet = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let card = try requireNode("Sheet card", in: tree).info.bounds
    #expect(ops.filter(isPlainCardFill).map { rect(of: $0) } == [card])
    // Around the content, in order: the shadow, the fill, a clip holding the content, then the border.
    let fillIndex = try #require(ops.firstIndex(where: isPlainCardFill))
    guard case .blurShadow(let shadowRect, _, let continuous, _, _, _, _) = ops[fillIndex - 1]
    else {
      Issue.record("expected a blurShadow before the card's fill, found \(ops[fillIndex - 1])")
      return
    }
    #expect(shadowRect == card)
    #expect(continuous)
    #expect(ops[fillIndex + 1] == .save)
    guard
      case .clipRoundedRect(let clipRect, let clipRadius, let clipContinuous) = ops[fillIndex + 2]
    else {
      Issue.record("expected the card's clip after its fill, found \(ops[fillIndex + 2])")
      return
    }
    #expect(clipRect == card)
    #expect(clipRadius == PresentationMetrics.plainCardCornerRadius)
    #expect(clipContinuous)
    #expect(ops[ops.count - 2] == .restore)
    #expect(
      ops.last
        == .strokeSquircle(
          card, cornerRadius: PresentationMetrics.plainCardCornerRadius, lineWidth: 1,
          Color(red: 0, green: 0, blue: 0, opacity: 0.12)))

    // A content that is a PresentationChromeView draws its own: the sheet draws the scrim alone.
    let chromeGraph = ViewGraph()
    let chromeModel = PresentationModel()
    let chromeSurface = chromeGraph.addSurface(
      Color.white.frame(width: 50, height: 50)
        .sheet(isPresented: binding(to: chromeModel, \.showSheet)) { ChromeContent() })
    chromeModel.showSheet = true
    let chromeOps = chromeGraph.render(surface: chromeSurface, in: surfaceSize)
    #expect(chromeOps.filter(isScrim).map { rect(of: $0) } == [surfaceBounds])
    #expect(!chromeOps.contains(where: isPlainCardFill))
    #expect(!chromeOps.contains(where: isClipRoundedRect))
    #expect(chromeOps.filter(isText).isEmpty)
  }

  @Test func `a press outside a sheet reaches nothing behind it and leaves the sheet presented`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(model: model, logs: logs, sheetContent: { SheetCard(logs: logs) }) {
        EmptyView()
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    let corner = try requireNode("Corner", in: graph.accessibilityTree(for: surface)).info.bounds
    #expect(corner == Rect(x: 0, y: 0, width: 40, height: 20))

    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("Corner", in: tree))
    let s1 = try requireNode("S1", in: tree)
    #expect(graph.sendKey(surface: surface, .tab))
    let s1AfterTab = try requireNode("S1", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s1AfterTab), "S1 is focused")

    // Over the control behind the sheet, outside its card, and over nothing: no click, no hover, and the sheet's
    // focus stays where it was.
    click(graph, surface: surface, at: center(of: corner))
    click(graph, surface: surface, at: Point(x: 380, y: 290))
    let moved = graph.sendPointerEvent(
      surface: surface, .move(position: center(of: corner), timestamp: 5))
    #expect(moved.isEmpty)
    #expect(logs.corner.clicks == 0)
    #expect(model.showSheet)
    let s1AfterBlockedPresses = try requireNode("S1", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s1AfterBlockedPresses), "S1 is focused")
    let ops = graph.render(surface: surface, in: surfaceSize)
    #expect(ops.filter(isScrim).map { rect(of: $0) } == [surfaceBounds])

    // Inside the sheet, a control takes its click.
    click(graph, surface: surface, at: center(of: s1.info.bounds))
    #expect(logs.sheetFirst.clicks == 1)
    #expect(model.showSheet)
  }

  @Test func `Tab and Shift-Tab move focus among the sheet's controls alone`() throws {
    let model = PresentationModel()
    let logs = Logs()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(model: model, logs: logs, sheetContent: { SheetCard(logs: logs) }) {
        EmptyView()
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.sendKey(surface: surface, .tab))
    let cornerBefore = try requireNode("Corner", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(cornerBefore), "Corner is focused")

    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    // Opening the sheet takes focus from the control behind it: Tab starts in the sheet.
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.sendKey(surface: surface, .tab))
    let s1First = try requireNode("S1", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s1First), "S1 is focused")
    #expect(graph.sendKey(surface: surface, .tab))
    let s2First = try requireNode("S2", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s2First), "S2 is focused")
    // Wraps around inside the sheet.
    #expect(graph.sendKey(surface: surface, .tab))
    let s1Wrapped = try requireNode("S1", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s1Wrapped), "S1 is focused")
    #expect(graph.sendKey(surface: surface, .tab, shift: true))
    let s2Backward = try requireNode("S2", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s2Backward), "S2 is focused")
    // A key reaches the sheet's focused control, which does not handle it, and never one behind it.
    #expect(!graph.sendKey(surface: surface, .enter))
    #expect(logs.sheetSecond.keys == [.enter])
    #expect(logs.a.keys.isEmpty)
    #expect(logs.c.keys.isEmpty)

    model.showSheet = false
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.sendKey(surface: surface, .tab))
    let cornerAfter = try requireNode("Corner", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(cornerAfter), "Corner is focused")
  }

  @Test func `dismiss read from the environment closes the sheet at once and runs onDismiss once`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    let dismissLog = ControlLog()
    var disappearCount = 0
    var onDismissCount = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(
        model: model, logs: logs, onSheetDismiss: { onDismissCount += 1 },
        sheetContent: { DismissingContent(log: dismissLog).onDisappear { disappearCount += 1 } },
        popoverContent: { EmptyView() }))
    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let dismiss = try requireNode("Dismiss", in: graph.accessibilityTree(for: surface)).info.bounds

    click(graph, surface: surface, at: center(of: dismiss))
    #expect(dismissLog.clicks == 1)
    #expect(!model.showSheet)
    #expect(onDismissCount == 1)
    #expect(disappearCount == 1)
    // Nothing is presented before the next layout, and a second dismiss does nothing more.
    #expect(!hasNode("Dismiss", in: graph.accessibilityTree(for: surface)))
    #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    #expect(hasNode("A", in: graph.accessibilityTree(for: surface)))
    #expect(!graph.sendKey(surface: surface, .escape))
    #expect(onDismissCount == 1)
  }

  @Test
  func
    `onDismiss runs once whether the sheet is dismissed by the environment, by Escape or by its binding`()
    throws
  {
    for way in 0..<3 {
      let model = PresentationModel()
      let logs = Logs()
      let dismissLog = ControlLog()
      var onDismissCount = 0
      let graph = ViewGraph()
      let surface = graph.addSurface(
        PresentationHost(
          model: model, logs: logs, onSheetDismiss: { onDismissCount += 1 },
          sheetContent: { DismissingContent(log: dismissLog) }, popoverContent: { EmptyView() }))
      model.showSheet = true
      _ = graph.render(surface: surface, in: surfaceSize)
      switch way {
      case 0:
        // The environment: at once.
        let dismiss = try requireNode("Dismiss", in: graph.accessibilityTree(for: surface)).info
          .bounds
        click(graph, surface: surface, at: center(of: dismiss))
        #expect(onDismissCount == 1, "way \(way)")
      case 1:
        // Escape: at once.
        #expect(graph.sendKey(surface: surface, .escape))
        #expect(onDismissCount == 1, "way \(way)")
      default:
        // The binding: when the graph takes the change.
        model.showSheet = false
        #expect(onDismissCount == 0, "way \(way)")
        _ = graph.update()
        #expect(onDismissCount == 1, "way \(way)")
      }
      #expect(!model.showSheet, "way \(way)")
      _ = graph.render(surface: surface, in: surfaceSize)
      #expect(!hasNode("Dismiss", in: graph.accessibilityTree(for: surface)), "way \(way)")
      #expect(onDismissCount == 1, "way \(way)")
    }
  }

  @Test func `Escape dismisses the topmost presentation unless the focused control handles it`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    let handlingLog = ControlLog()
    let passingLog = ControlLog()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(
        model: model, logs: logs,
        sheetContent: {
          VStack(spacing: 12) {
            TestControl(label: "Handles", handlesKeys: true, log: handlingLog)
            TestControl(label: "Passes", log: passingLog)
          }
        },
        popoverContent: { EmptyView() }))
    // With nothing presented there is nothing for Escape to dismiss.
    #expect(!graph.sendKey(surface: surface, .escape))

    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.sendKey(surface: surface, .tab))
    let handlingControl = try requireNode("Handles", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(handlingControl), "Handles is focused")
    // A focused control that handles Escape keeps the sheet up.
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(handlingLog.keys == [.escape])
    #expect(model.showSheet)
    // A focused control that returns false from handleKey lets Escape dismiss the sheet.
    #expect(graph.sendKey(surface: surface, .tab))
    let passingControl = try requireNode("Passes", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(passingControl), "Passes is focused")
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(passingLog.keys == [.escape])
    #expect(!model.showSheet)
    // With no control focused, Escape dismisses the sheet too; with nothing presented, it is not handled.
    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!model.showSheet)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.sendKey(surface: surface, .escape))
  }

  @Test func `opening a sheet ends the input method's hold on the text field focused behind it`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(model: model, logs: logs, sheetContent: { SheetCard(logs: logs) }) {
        EmptyView()
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    let field = try requireNode("Field", in: graph.accessibilityTree(for: surface)).info.bounds
    click(graph, surface: surface, at: center(of: field))
    #expect(graph.activeTextInputSession(for: surface) != nil)
    #expect(logs.field.textInputEndedCount == 0)

    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(logs.field.textInputEndedCount == 1)
    #expect(graph.activeTextInputSession(for: surface) == nil)
    #expect(graph.focusedID(for: surface) == nil)
    // Text committed with the sheet up reaches no control behind it.
    #expect(!graph.sendTextCommitted(surface: surface, "alpha"))
    // Closing the sheet leaves focus where the sheet left it, nowhere, until Tab moves it again.
    model.showSheet = false
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.sendKey(surface: surface, .tab))
    let cornerAfterClose = try requireNode("Corner", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(cornerAfterClose), "Corner is focused")
  }

  @Test
  func
    `dismissing a sheet tells the text input of its content at once that it is no longer the input method's`()
    throws
  {
    // By Escape, by a control of the sheet reading `EnvironmentValues.dismiss`, and by the binding turning false.
    for way in 0..<3 {
      let model = PresentationModel()
      let logs = Logs()
      let dismissLog = ControlLog()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        PresentationHost(
          model: model, logs: logs,
          sheetContent: {
            VStack(spacing: 12) {
              TestControl(label: "SheetField", isTextInput: true, log: logs.sheetFirst)
              DismissingContent(log: dismissLog, focusable: false)
            }
          },
          popoverContent: { EmptyView() }))
      model.showSheet = true
      _ = graph.render(surface: surface, in: surfaceSize)
      let field = try requireNode("SheetField", in: graph.accessibilityTree(for: surface)).info
        .bounds
      click(graph, surface: surface, at: center(of: field))
      #expect(graph.activeTextInputSession(for: surface) != nil, "way \(way)")
      #expect(logs.sheetFirst.textInputEndedCount == 0, "way \(way)")

      switch way {
      case 0: #expect(graph.sendKey(surface: surface, .escape), "way \(way)")
      case 1:
        let dismiss = try requireNode("Dismiss", in: graph.accessibilityTree(for: surface)).info
          .bounds
        click(graph, surface: surface, at: center(of: dismiss))
      default:
        model.showSheet = false
        #expect(logs.sheetFirst.textInputEndedCount == 0, "way \(way)")
        _ = graph.update()
      }
      // At once, before any layout, and once.
      #expect(!model.showSheet, "way \(way)")
      #expect(logs.sheetFirst.textInputEndedCount == 1, "way \(way)")
      #expect(graph.focusedID(for: surface) == nil, "way \(way)")
      #expect(graph.activeTextInputSession(for: surface) == nil, "way \(way)")
      _ = graph.render(surface: surface, in: surfaceSize)
      #expect(logs.sheetFirst.textInputEndedCount == 1, "way \(way)")
    }
  }

  // MARK: Chained

  @Test func `of sheets chained on one view the outermost modifier is on top, over one scrim`()
    throws
  {
    let model = ChainedModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.white.frame(width: 100, height: 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: binding(to: model, \.showSheet)) {
          TestControl(label: "Sheet", width: 100, height: 40)
        }
        .sheet(isPresented: binding(to: model, \.showAlert)) {
          TestControl(label: "Alert", width: 120, height: 50)
        }
        .sheet(isPresented: binding(to: model, \.showDialog)) {
          TestControl(label: "Dialog", width: 140, height: 60)
        })
    model.showSheet = true
    model.showAlert = true
    model.showDialog = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The window's one child is the modal container of the sheet on top, the dialog's.
    #expect(allLabels(tree) == ["", "Sheet", "Dialog"])
    #expect(graph.mountedNodeCount(for: surface) > 0)
    // The scrim is drawn once, right behind the card on top; the two cards below it are drawn under that one scrim.
    #expect(ops.filter(isScrim).count == 1)
    let scrimIndex = try #require(ops.firstIndex(where: isScrim))
    let dialogCard = try requireNode("Dialog", in: tree).info.bounds
    #expect(rect(of: ops[scrimIndex + 1]) == dialogCard)
    #expect(
      ops.filter(isPlainCardFill).map { rect(of: $0) } == [
        Rect(x: 150, y: 130, width: 100, height: 40), Rect(x: 140, y: 125, width: 120, height: 50),
        dialogCard,
      ])

    // Escape dismisses the one on top first, the outermost modifier, then the next, then the last.
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!model.showDialog)
    #expect(model.showAlert)
    #expect(model.showSheet)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!model.showAlert)
    #expect(model.showSheet)
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!model.showSheet)
    #expect(!graph.sendKey(surface: surface, .escape))
  }

  /// A content that brings its own chrome, wrapped as a modifier, an `if` or an `if let` wraps it: in a `Group` with
  /// a padding, in an `if` that holds, or in an `if let` of a value that is there.
  @ViewBuilder
  private static func wrappedChrome(_ way: Int) -> some View {
    switch way {
    case 0: Group { ChromeContent() }.padding(8)
    case 1: if true { ChromeContent() }
    default: if let content = Optional(ChromeContent()) { content }
    }
  }

  @Test
  func
    `modifiers and an if around a PresentationChromeView keep a sheet from drawing a plain card`()
    throws
  {
    let model = PresentationModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.white.frame(width: 50, height: 50)
        .sheet(isPresented: binding(to: model, \.showSheet)) {
          ChromeContent().frame(width: 240)
        })
    model.showSheet = true
    let framed = graph.render(surface: surface, in: surfaceSize)
    #expect(framed.filter(isScrim).map { rect(of: $0) } == [surfaceBounds])
    #expect(!framed.contains(where: isPlainCardFill))

    // Through a `Group` with a padding, an `if`, and an `if let`.
    for wrapped in 0..<3 {
      let wrappedGraph = ViewGraph()
      let wrappedModel = PresentationModel()
      let wrappedSurface = wrappedGraph.addSurface(
        Color.white.frame(width: 50, height: 50)
          .sheet(isPresented: binding(to: wrappedModel, \.showSheet)) {
            Self.wrappedChrome(wrapped)
          })
      wrappedModel.showSheet = true
      let ops = wrappedGraph.render(surface: wrappedSurface, in: surfaceSize)
      #expect(ops.filter(isScrim).count == 1, "way \(wrapped)")
      #expect(!ops.contains(where: isPlainCardFill), "way \(wrapped)")
    }
  }

  @Test func `content a presentation shows reads a presentationDepth one deeper than its host`()
    throws
  {
    let model = PresentationModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      DepthReader(label: "base")
        .frame(width: 40, height: 20)
        .sheet(isPresented: binding(to: model, \.showSheet)) {
          VStack {
            DepthReader(label: "sheet")
            Color.white.frame(width: 40, height: 20)
              .popover(isPresented: binding(to: model, \.showPopover)) {
                DepthReader(label: "popover")
              }
          }
        })
    func depth(_ label: String) throws -> String? {
      try requireNode(label, in: graph.accessibilityTree(for: surface)).info.value
    }
    #expect(try depth("base") == "0")
    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(try depth("sheet") == "1")
    model.showPopover = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(try depth("sheet") == "1")
    #expect(try depth("popover") == "2")
  }

  // MARK: Popovers

  @Test
  func
    `computePopoverFrame lays the popover on the side its arrow edge points away from, centered on the anchor`()
  {
    let anchor = Rect(x: 150, y: 130, width: 100, height: 40)
    let size = Size(width: 120, height: 60)
    // The arrow on the popover's top edge points up at the anchor: the popover lies below it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: anchor, arrowEdge: .top, surfaceBounds: surfaceBounds,
        spacing: 6, inset: 8)
        == Rect(x: 140, y: 176, width: 120, height: 60))
    // The arrow at the popover's bottom edge points down at the anchor: the popover lies above it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: anchor, arrowEdge: .bottom, surfaceBounds: surfaceBounds,
        spacing: 6, inset: 8)
        == Rect(x: 140, y: 64, width: 120, height: 60))
    // The arrow on the popover's leading edge points at the anchor's trailing side: the popover lies after it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: anchor, arrowEdge: .leading, surfaceBounds: surfaceBounds,
        spacing: 6, inset: 8)
        == Rect(x: 256, y: 120, width: 120, height: 60))
    // The arrow on the popover's trailing edge points back at the anchor: the popover lies before it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: anchor, arrowEdge: .trailing, surfaceBounds: surfaceBounds,
        spacing: 6, inset: 8)
        == Rect(x: 24, y: 120, width: 120, height: 60))
  }

  @Test
  func
    `computePopoverFrame attaches to the other side where its side has no room, moves inside the surface, and starts at the inset edge when oversize`()
  {
    let size = Size(width: 120, height: 60)
    // Crossing the leading edge along the other axis: moved in to the inset edge.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: Rect(x: 0, y: 0, width: 100, height: 40), arrowEdge: .top,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 8, y: 46, width: 120, height: 60))
    // No room below an anchor at the bottom: attached above it, where it fits, and moved in along x.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: Rect(x: 300, y: 260, width: 100, height: 40),
        arrowEdge: .top,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 272, y: 194, width: 120, height: 60))
    // No room above an anchor at the top, for an arrow at the bottom: attached below it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: Rect(x: 150, y: 0, width: 100, height: 40),
        arrowEdge: .bottom,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 140, y: 46, width: 120, height: 60))
    // No room after an anchor at the trailing edge, for an arrow at the leading edge: attached before it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: Rect(x: 360, y: 130, width: 30, height: 40),
        arrowEdge: .leading,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 234, y: 120, width: 120, height: 60))
    // No room before an anchor at the leading edge, for an arrow at the trailing edge: attached after it.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: Rect(x: 10, y: 130, width: 30, height: 40),
        arrowEdge: .trailing,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 46, y: 120, width: 120, height: 60))
    // Room on neither side: kept on its own side and moved inside, over its anchor.
    #expect(
      computePopoverFrame(
        popoverSize: Size(width: 120, height: 240),
        anchorFrame: Rect(x: 150, y: 120, width: 100, height: 40), arrowEdge: .top,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 140, y: 52, width: 120, height: 240))
    // Taller than the space inside the insets: starts at the inset edge.
    #expect(
      computePopoverFrame(
        popoverSize: Size(width: 120, height: 320),
        anchorFrame: Rect(x: 150, y: 120, width: 100, height: 40), arrowEdge: .top,
        surfaceBounds: surfaceBounds, spacing: 6, inset: 8)
        == Rect(x: 140, y: 8, width: 120, height: 320))
    // Without spacing or inset the popover touches the anchor and the surface's edge.
    #expect(
      computePopoverFrame(
        popoverSize: size, anchorFrame: Rect(x: 0, y: 0, width: 100, height: 40), arrowEdge: .top,
        surfaceBounds: surfaceBounds, spacing: 0, inset: 0)
        == Rect(x: 0, y: 40, width: 120, height: 60))
  }

  @Test
  func `popover is laid out beside its anchor on the side of each arrow edge, inside the surface`()
    throws
  {
    // The white view is at (150, 130), 100 x 40, in the 400 x 300 surface.
    let expected: [Edge: Rect] = [
      .top: Rect(x: 140, y: 176, width: 120, height: 60),
      .bottom: Rect(x: 140, y: 64, width: 120, height: 60),
      .leading: Rect(x: 256, y: 120, width: 120, height: 60),
      .trailing: Rect(x: 24, y: 120, width: 120, height: 60),
    ]
    for arrowEdge in [Edge.top, .bottom, .leading, .trailing] {
      let model = PresentationModel()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        AnchoredPopoverHost(model: model, arrowEdge: arrowEdge, log: ControlLog()))
      model.showPopover = true
      let ops = graph.render(surface: surface, in: surfaceSize)
      let tree = try #require(graph.accessibilityTree(for: surface))
      let pop = try requireNode("Pop", in: tree).info.bounds
      #expect(pop == expected[arrowEdge], "\(arrowEdge)")
      #expect(ops.filter(isPlainCardFill).map { rect(of: $0) } == [pop], "\(arrowEdge)")
      #expect(!ops.contains(where: isScrim), "\(arrowEdge)")
      // The view it is attached to is still painted under the popover, where it was.
      #expect(
        ops.first == .fillRect(Rect(x: 150, y: 130, width: 100, height: 40), .white), "\(arrowEdge)"
      )
      #expect(allLabels(tree) == ["", "Popover", "Pop"], "\(arrowEdge)")
    }

    // The arrow edge is the top one by default.
    let model = PresentationModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Color.white.frame(width: 100, height: 40)
        .popover(isPresented: binding(to: model, \.showPopover)) {
          TestControl(label: "Pop", width: 120, height: 60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity))
    model.showPopover = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let pop = try requireNode("Pop", in: graph.accessibilityTree(for: surface)).info.bounds
    #expect(pop == expected[.top])
  }

  @Test func `popover attaches to a rectangle or a point of its anchor by the attachment anchor`()
    throws
  {
    // A rectangle of the view: the lower half of it, 50 x 20 at its leading edge, in the view's own coordinates.
    // With the arrow at the leading edge, the popover lies after that rectangle, centered on it.
    let lowerHalf = PopoverAttachmentAnchor.rect(.rect(Rect(x: 0, y: 20, width: 50, height: 20)))
    #expect(
      try popoverFrame(
        anchor: lowerHalf, arrowEdge: .leading, in: Size(width: 400, height: 300))
        == Rect(x: 150 + 50 + 6, y: 130 + 20 + 10 - 30, width: 120, height: 60))
    // A rectangle as wide as the view, its top 10 points: below it with the arrow at the top, by default, centered
    // on the rectangle.
    let topStrip = PopoverAttachmentAnchor.rect(.rect(Rect(x: 0, y: 0, width: 100, height: 10)))
    #expect(
      try popoverFrame(anchor: topStrip, arrowEdge: .top, in: Size(width: 400, height: 300))
        == Rect(x: 150 + 50 - 60, y: 130 + 10 + 6, width: 120, height: 60))

    // A point of the view: the popover is centered on it along the other axis, `spacing` from it on its own. The
    // view's bottom-trailing corner, with the arrow at the top.
    let corner = PopoverAttachmentAnchor.point(.bottomTrailing)
    #expect(
      try popoverFrame(anchor: corner, arrowEdge: .top, in: Size(width: 400, height: 300))
        == Rect(x: 250 - 60, y: 170 + 6, width: 120, height: 60))
    // Its center, with the arrow at the trailing edge.
    #expect(
      try popoverFrame(
        anchor: .point(.center), arrowEdge: .trailing, in: Size(width: 400, height: 300))
        == Rect(x: 200 - 6 - 120, y: 150 - 30, width: 120, height: 60))
    // Its leading edge, halfway down, with the arrow at the top, in a surface as wide as the view: too narrow for
    // the popover centered on the point, which starts at the inset edge. There the view is at (0, 130).
    #expect(
      try popoverFrame(anchor: .point(.leading), arrowEdge: .top, in: Size(width: 100, height: 300))
        == Rect(x: 8, y: 150 + 6, width: 120, height: 60))
  }

  /// Lays a 120 x 60 popover attached to `anchor` of a white 100 x 40 view centered on a surface of `size`, with
  /// its arrow on `arrowEdge`, and returns the popover's frame.
  @MainActor
  private func popoverFrame(
    anchor: PopoverAttachmentAnchor, arrowEdge: Edge, in size: Size
  ) throws -> Rect {
    let model = PresentationModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      AnchoredPopoverHost(model: model, anchor: anchor, arrowEdge: arrowEdge, log: ControlLog()))
    model.showPopover = true
    _ = graph.render(surface: surface, in: size)
    let tree = try #require(graph.accessibilityTree(for: surface))
    return try requireNode("Pop", in: tree).info.bounds
  }

  @Test func `a popover is proposed the surface's inset where its ideal size does not fit`() {
    let model = PresentationModel()
    let graph = ViewGraph()
    // 180 characters of text, 1404 points on one line: proposed the 284 points inside the insets of a 300-point-wide
    // surface it wraps at the 252 the 16 points of padding leave, into six lines of 17.
    let text = String(repeating: "gamma ", count: 30)
    let surface = graph.addSurface(
      Color.white.frame(width: 100, height: 40)
        .popover(isPresented: binding(to: model, \.showPopover)) {
          Text(text).padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity))
    model.showPopover = true
    _ = graph.render(surface: surface, in: Size(width: 300, height: 400))
    let tree = graph.accessibilityTree(for: surface)
    let bounds = tree.flatMap { findNode(label: text, in: $0) }?.info.bounds
    #expect(bounds?.height == 102)
    #expect((bounds?.width ?? 0) < 252)
    #expect((bounds?.width ?? 0) > 200)
    #expect((bounds?.maxX ?? 0) <= 300 - PresentationMetrics.surfaceInset)
  }

  @Test
  func
    `a press inside a popover reaches its controls, a press outside dismisses it and reaches nothing else`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    var onDismissCount = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PopoverDismissalCounter(model: model, count: { onDismissCount += 1 }) {
        PresentationHost(
          model: model, logs: logs,
          sheetContent: { EmptyView() },
          popoverContent: { TestControl(label: "Pop", log: logs.popover).padding(8) })
      })
    _ = graph.render(surface: surface, in: surfaceSize)
    let a = try requireNode("A", in: graph.accessibilityTree(for: surface)).info.bounds
    model.showPopover = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The controls behind a popover stay in the tree; the popover's are grouped under a container after them.
    #expect(allLabels(tree) == ["", "Corner", "A", "Field", "C", "Popover", "Pop"])
    // Below the three controls, 114 points tall and centered, 6 points under them, where the arrow at the top points.
    #expect(
      try requireNode("Popover", in: tree).info.bounds
        == Rect(x: 142, y: 213, width: 116, height: 46))
    let pop = try requireNode("Pop", in: tree).info.bounds
    #expect(pop == Rect(x: 150, y: 221, width: 100, height: 30))
    #expect(onDismissCount == 0)

    // Inside: the popover's control takes its click, and the popover stays.
    click(graph, surface: surface, at: center(of: pop))
    #expect(logs.popover.clicks == 1)
    #expect(model.showPopover)
    #expect(onDismissCount == 0)

    // Outside, over a control behind it: the popover is dismissed, the flag turns false, which the test is told
    // of once the graph takes the change, and the control sees nothing.
    click(graph, surface: surface, at: center(of: a))
    #expect(!model.showPopover)
    #expect(logs.a.clicks == 0)
    #expect(!hasNode("Pop", in: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(onDismissCount == 1)

    // The same through sendPointerClick.
    model.showPopover = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(onDismissCount == 1)
    #expect(!graph.sendPointerClick(surface: surface, at: center(of: a)))
    #expect(!model.showPopover)
    #expect(logs.a.clicks == 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(onDismissCount == 2)
  }

  // MARK: Nested

  @Test
  func
    `a popover over a sheet is dismissed first, by Escape and by a press, and takes the focus ring alone`()
    throws
  {
    let model = PresentationModel()
    let logs = Logs()
    var sheetDismissCount = 0
    var popoverDismissCount = 0
    let graph = ViewGraph()
    let surface = graph.addSurface(
      PresentationHost(
        model: model, logs: logs, presentsRootPopover: false,
        onSheetDismiss: { sheetDismissCount += 1 },
        sheetContent: {
          VStack(spacing: 12) {
            SheetCard(logs: logs)
            PopoverDismissalCounter(model: model, count: { popoverDismissCount += 1 }) {
              TestControl(label: "Anchor")
                // After the anchor, where the arrow at the leading edge points away from it.
                .popover(
                  isPresented: binding(to: model, \.showPopover), arrowEdge: .leading
                ) {
                  VStack(spacing: 12) {
                    TestControl(label: "Pop", log: logs.popover)
                    TestControl(label: "Pop2", log: logs.popoverSecond)
                  }
                }
            }
          }
        },
        popoverContent: { EmptyView() }))
    model.showSheet = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let sheetTree = try #require(graph.accessibilityTree(for: surface))
    #expect(
      allLabels(sheetTree) == ["", "Sheet", "Sheet card", "Sheet title", "S1", "S2", "Anchor"])
    let anchor = try requireNode("Anchor", in: sheetTree).info.bounds

    model.showPopover = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(
      allLabels(tree)
        == [
          "", "Sheet", "Sheet card", "Sheet title", "S1", "S2", "Anchor", "Popover", "Pop", "Pop2",
        ])
    // Attached to the anchor's trailing edge, centered on it, over the sheet, in a card of its own over the sheet's.
    let pop = try requireNode("Pop", in: tree).info.bounds
    #expect(
      pop
        == Rect(
          x: anchor.maxX + PresentationMetrics.popoverSpacing, y: anchor.y - 21, width: 100,
          height: 30))
    #expect(
      try requireNode("Popover", in: tree).info.bounds
        == Rect(x: anchor.maxX + 6, y: anchor.y - 21, width: 100, height: 72))
    #expect(ops.filter(isPlainCardFill).count == 2)
    #expect(ops.filter(isScrim).map { rect(of: $0) } == [surfaceBounds])
    // The focus ring is the popover's alone: it wraps inside the popover and never reaches the sheet's controls.
    #expect(graph.sendKey(surface: surface, .tab))
    let popFirst = try requireNode("Pop", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(popFirst), "Pop is focused")
    #expect(graph.sendKey(surface: surface, .tab))
    let pop2AfterTab = try requireNode("Pop2", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(pop2AfterTab), "Pop2 is focused")
    #expect(graph.sendKey(surface: surface, .tab))
    let popWrapped = try requireNode("Pop", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(popWrapped), "Pop is focused")

    // Escape dismisses the popover and the sheet stays; the flag turning false is told of once the graph takes it.
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!model.showPopover)
    #expect(model.showSheet)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(popoverDismissCount == 1)
    #expect(sheetDismissCount == 0)
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.sendKey(surface: surface, .tab))
    let s1AfterPopover = try requireNode("S1", in: graph.accessibilityTree(for: surface))
    #expect(isFocused(s1AfterPopover), "S1 is focused")
    #expect(graph.sendKey(surface: surface, .escape))
    #expect(!model.showSheet)
    #expect(sheetDismissCount == 1)

    // A press outside the popover, on a control of the sheet, dismisses the popover and the control sees nothing;
    // the next press reaches the sheet's control.
    model.showSheet = true
    model.showPopover = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let s1 = try requireNode("S1", in: graph.accessibilityTree(for: surface)).info.bounds
    click(graph, surface: surface, at: center(of: s1))
    #expect(!model.showPopover)
    #expect(model.showSheet)
    #expect(logs.sheetFirst.clicks == 0)
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(popoverDismissCount == 2)
    click(graph, surface: surface, at: center(of: s1))
    #expect(logs.sheetFirst.clicks == 1)
  }
}

private func rect(of op: DrawOp) -> Rect? {
  switch op {
  case .fillRect(let rect, _), .fillSquircle(let rect, _, _),
    .blurShadow(let rect, _, _, _, _, _, _):
    return rect
  default:
    return nil
  }
}
