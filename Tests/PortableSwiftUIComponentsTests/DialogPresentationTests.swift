import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

// MARK: - Helpers

private let surfaceSize = Size(width: 400, height: 300)
private let surfaceBounds = Rect(x: 0, y: 0, width: 400, height: 300)

/// The padding of a dialog's card, the spacing between its texts, before its buttons and between two buttons, and the
/// widths of the two cards, as `DialogMetrics` gives them.
private let padding: Double = 16
private let textSpacing: Double = 4
private let actionSpacing: Double = 16
private let buttonSpacing: Double = 8
private let alertWidth: Double = 260
private let confirmationDialogWidth: Double = 280

private func findNode(_ label: String, in root: AccessibilityNode?) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label, in: child) { return found }
  }
  return nil
}

private func requireNode(_ label: String, in tree: AccessibilityNode?) throws -> AccessibilityNode {
  try #require(
    findNode(label, in: tree),
    "no accessibility node is labeled \"\(label)\"")
}

private func hasNode(_ label: String, in tree: AccessibilityNode?) -> Bool {
  findNode(label, in: tree) != nil
}

private func allLabels(_ node: AccessibilityNode) -> [String] {
  [node.info.label] + node.children.flatMap { allLabels($0) }
}

private func center(of rect: Rect) -> Point {
  Point(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
}

/// A press and a release of the primary button at `point`.
@MainActor
private func click(_ graph: ViewGraph, surface: SurfaceID, at point: Point) {
  _ = graph.sendPointerEvent(
    surface: surface, .down(button: .primary, position: point, timestamp: 0))
  _ = graph.sendPointerEvent(
    surface: surface, .up(button: .primary, position: point, timestamp: 0.1))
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

/// The shadow the card's surface casts: a blur shadow of the presentation's corner radius, which no button has.
private func isCardShadow(_ op: DrawOp) -> Bool {
  if case .blurShadow(_, let radius, _, _, _, _, _) = op {
    return radius == sequoiaPresentationCornerRadius
  }
  return false
}

/// A blur of the card's surface, or one of its hairlines: of the presentation's corner radius, which no button has.
private func isCardSurfaceOp(_ op: DrawOp) -> Bool {
  switch op {
  case .backdropBlur(_, let radius, _, _), .innerBorder(_, let radius, _, _, _):
    return radius == sequoiaPresentationCornerRadius
  default:
    return false
  }
}

/// The frame of the card a dialog shows: the one its surface's shadow is cast around.
private func cardRect(in ops: [DrawOp]) -> Rect? {
  ops.first(where: isCardShadow).flatMap(rect(of:))
}

private func rect(of op: DrawOp) -> Rect? {
  switch op {
  case .fillRect(let rect, _), .fillSquircle(let rect, _, _),
    .blurShadow(let rect, _, _, _, _, _, _), .backdropBlur(let rect, _, _, _),
    .innerBorder(let rect, _, _, _, _):
    return rect
  default:
    return nil
  }
}

/// The style of the `.text` op drawing `string`.
private func textStyle(of string: String, in ops: [DrawOp]) -> TextStyle? {
  for op in ops {
    if case .text(string, let style, _, _) = op { return style }
  }
  return nil
}

/// Where the `.text` op drawing `string` starts and how wide it is laid out.
private func textOp(_ string: String, in ops: [DrawOp]) -> (at: Point, width: Double)? {
  for op in ops {
    if case .text(string, _, let at, let width) = op { return (at, width) }
  }
  return nil
}

/// One blur shadow as drawn: where it is offset, how widely it is blurred and in what color.
private struct ShadowSpec: Equatable {
  var offset: Point
  var blurSigma: Double
  var color: Color
}

/// The shadow `op` draws, where it is a card's shadow; `nil` where it is any other op.
private func shadowSpec(of op: DrawOp) -> ShadowSpec? {
  guard
    case .blurShadow(_, let radius, _, let offset, let blurSigma, _, let color) = op,
    radius == sequoiaPresentationCornerRadius
  else {
    return nil
  }
  return ShadowSpec(offset: offset, blurSigma: blurSigma, color: color)
}

/// The shadows a sheet surface throws in `theme`, the layers of `SequoiaPresentationShadow.sheet` over the theme's
/// shadow color, from the one lying closest to the surface to the widest.
private func sheetShadowSpecs(theme: SequoiaTheme) -> [ShadowSpec] {
  let shadowColor = theme.colors.shadowColor
  return SequoiaPresentationShadow.sheet.map { layer in
    ShadowSpec(
      offset: Point(x: 0, y: layer.offsetY),
      blurSigma: layer.blurSigma,
      color: Color(
        red: shadowColor.red,
        green: shadowColor.green,
        blue: shadowColor.blue,
        opacity: shadowColor.alpha * layer.opacity))
  }
}

/// The middle of the focus ring drawn in `ops`, the one stroke of the theme's focus ring color and line width.
private func focusRingCenter(in ops: [DrawOp], theme: SequoiaTheme) -> Point? {
  for op in ops {
    if case .strokeSquircle(let rect, _, let lineWidth, let color) = op,
      lineWidth == theme.radii.focusRingLineWidth, color == theme.colors.focusRing
    {
      return center(of: rect)
    }
  }
  return nil
}

// MARK: - What the dialogs are shown over

/// The document an alert is about, as `presenting data:` passes it.
private struct Document: Equatable {
  var name: String
}

/// What the dialogs of the tests present, and count.
@Observable
@MainActor
private final class DialogModel {
  var showAlert = false
  var showDialog = false
  var document: Document? = nil
  var detail: String? = nil
  var deletes = 0
  var empties = 0
  var cancels = 0
  var thirds = 0
  var behindClicks = 0
  /// Whether the alert was still up when its Delete button's action ran.
  var alertUpWhenDeleteRan: Bool? = nil
  /// The titles of the buttons of the alert whose actions are a `ForEach`, and those picked.
  var choices: [String] = []
  var picked: [String] = []
}

/// How many times the `presenting data:` closures of a host built their views.
@MainActor
private final class BuildCounter {
  var actions = 0
  var messages = 0
}

/// An alert over "Behind" titled "Delete the document?", with the message "It will be lost." and no actions of its own,
/// so that the default "OK" button is shown.
@MainActor
private struct DefaultAlertHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert("Delete the document?", isPresented: $model.showAlert) {
      } message: {
        Text("It will be lost.")
      }
  }
}

/// An alert over "Behind" titled "Delete the document?", with the message "It will be lost." and two actions: a
/// destructive "Delete" button, which notes whether the alert is still up when it runs, and a "Cancel" one.
@MainActor
private struct ButtonsAlertHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert("Delete the document?", isPresented: $model.showAlert) {
        Button("Delete", role: .destructive) {
          model.alertUpWhenDeleteRan = model.showAlert
          model.deletes += 1
        }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
      } message: {
        Text("It will be lost.")
      }
  }
}

/// An alert over "Behind" with a disabled "Delete" button and a `Text` among its actions, and no message.
@MainActor
private struct DisabledButtonsAlertHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert("Delete the document?", isPresented: $model.showAlert) {
        Button("Delete", role: .destructive) { model.deletes += 1 }
          .disabled(true)
        Text("Soon")
      }
  }
}

/// An alert about `model.document` over "Behind", whose "Delete" button and message are built from the document and
/// count their builds in `builds`.
@MainActor
private struct DocumentAlertHost: View {
  @Bindable var model: DialogModel
  var builds: BuildCounter

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert(
        "Delete the document?", isPresented: $model.showAlert, presenting: model.document
      ) { document in
        deleteButton(document)
      } message: { document in
        messageText(document)
      }
  }

  private func deleteButton(_ document: Document) -> some View {
    builds.actions += 1
    return Button("Delete \(document.name)") { model.deletes += 1 }
  }

  private func messageText(_ document: Document) -> some View {
    builds.messages += 1
    return Text("\"\(document.name)\" will be lost.")
  }
}

/// A confirmation dialog over "Behind" titled "Empty the trash?", its title shown as `titleVisibility` says, with the
/// message "You cannot undo this." where `withMessage` is set, and a destructive "Empty Trash" button over a "Cancel"
/// one.
@MainActor
private struct ConfirmationDialogHost: View {
  @Bindable var model: DialogModel
  var titleVisibility: Visibility
  var withMessage = true

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .confirmationDialog(
        "Empty the trash?", isPresented: $model.showDialog, titleVisibility: titleVisibility
      ) {
        Button("Empty Trash", role: .destructive) { model.empties += 1 }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
      } message: {
        if withMessage {
          Text("You cannot undo this.")
        }
      }
  }
}

/// A confirmation dialog over "Behind" titled "Empty the trash?" with the two buttons and no message at all, through
/// the overload that takes none.
@MainActor
private struct MessagelessConfirmationDialogHost: View {
  @Bindable var model: DialogModel
  var titleVisibility: Visibility

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .confirmationDialog(
        "Empty the trash?", isPresented: $model.showDialog, titleVisibility: titleVisibility
      ) {
        Button("Empty Trash", role: .destructive) { model.empties += 1 }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
      }
  }
}

/// A confirmation dialog over "Behind" whose two buttons come from a `ForEach` and whose message is an `AnyView`
/// holding an `EmptyView`.
@MainActor
private struct ErasedEmptyMessageDialogHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .confirmationDialog(
        "Empty the trash?", isPresented: $model.showDialog, titleVisibility: .hidden
      ) {
        ForEach(["Empty Trash", "Cancel"], id: \.self) { title in
          Button(title, role: title == "Cancel" ? .cancel : .destructive) {}
        }
      } message: {
        AnyView(EmptyView())
      }
  }
}

/// A confirmation dialog over "Behind" with the two buttons and a message that is an `if` holding an `EmptyView`
/// where `holdsIt` is set, and nothing where it is not.
@MainActor
private struct EmptyMessageConfirmationDialogHost: View {
  @Bindable var model: DialogModel
  var titleVisibility: Visibility
  var holdsIt: Bool

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .confirmationDialog(
        "Empty the trash?", isPresented: $model.showDialog, titleVisibility: titleVisibility
      ) {
        Button("Empty Trash", role: .destructive) { model.empties += 1 }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
      } message: {
        if holdsIt {
          EmptyView()
        }
      }
  }
}

/// A confirmation dialog over "Behind" about `model.detail`, whose buttons and message are built from it where it is
/// there.
@MainActor
private struct DetailConfirmationDialogHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .confirmationDialog("What is it?", isPresented: $model.showDialog, presenting: model.detail) {
        detail in
        Button("Open \(detail)") { model.empties += 1 }
      } message: { detail in
        Text("It is \(detail).")
      }
  }
}

/// A confirmation dialog over "Behind" about `model.detail` with its title hidden, whose message is built from the
/// detail where `withMessage` is set and is an `if` holding nothing where it is not.
@MainActor
private struct ConditionalMessageDialogHost: View {
  @Bindable var model: DialogModel
  var withMessage: Bool

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .confirmationDialog(
        "What is it?", isPresented: $model.showDialog, titleVisibility: .hidden,
        presenting: model.detail
      ) { detail in
        Button("Open \(detail)") { model.empties += 1 }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
      } message: { detail in
        if withMessage {
          Text("It is \(detail).")
        }
      }
  }
}

/// "Behind" with an alert and a confirmation dialog attached, the two the Escape test dismisses in turn.
@MainActor
private struct BothDialogsHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert("Delete the document?", isPresented: $model.showAlert) {
        Button("Delete", role: .destructive) { model.deletes += 1 }
      }
      .confirmationDialog("Empty the trash?", isPresented: $model.showDialog) {
        Button("Empty Trash", role: .destructive) { model.empties += 1 }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
      }
  }
}

/// An alert over "Behind" with a long message and three buttons too wide for a row in a card as narrow as the
/// surface it is shown in leaves.
@MainActor
private struct WideButtonsAlertHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert("Title", isPresented: $model.showAlert) {
        Button("Delete", role: .destructive) { model.deletes += 1 }
        Button("Cancel", role: .cancel) { model.cancels += 1 }
        Button("Third") { model.thirds += 1 }
      } message: {
        Text("A message that is long enough to wrap over lines in the card.")
      }
  }
}

/// An alert over "Behind" whose actions are a `ForEach` over `model.choices`, each a button picking its title, the
/// one titled "Edit" disabled.
@MainActor
private struct ForEachAlertHost: View {
  @Bindable var model: DialogModel

  var body: some View {
    Button("Behind") { model.behindClicks += 1 }
      .alert("Open with…", isPresented: $model.showAlert) {
        ForEach(model.choices, id: \.self) { choice in
          Button(choice) { model.picked.append(choice) }
            .disabled(choice == "Edit")
        }
      }
  }
}

// MARK: - Tests

@MainActor
struct DialogPresentationTests {
  @Test func `an alert mounts no title, message or button while it is not presented`() throws {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(ButtonsAlertHost(model: model))
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(!ops.contains(where: isScrim))
    #expect(ops.filter(isCardShadow).isEmpty)
    #expect(allLabels(tree) == ["", "Behind"])
    // The button it is attached to is reached as if nothing were.
    let behind = try requireNode("Behind", in: tree)
    click(graph, surface: surface, at: center(of: behind.info.bounds))
    #expect(model.behindClicks == 1)
    #expect(model.deletes == 0)
    #expect(model.cancels == 0)
  }

  @Test
  func
    `an alert shows a card 260 pt wide with its title, message and the default OK, which dismisses it`()
    throws
  {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(DefaultAlertHost(model: model))
    _ = graph.render(surface: surface, in: surfaceSize)
    let behind = try requireNode("Behind", in: graph.accessibilityTree(for: surface)).info.bounds

    model.showAlert = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // The sheet's scrim covers the surface, and the window's one child is the modal container of the sheet.
    #expect(ops.filter(isScrim).map(rect(of:)) == [surfaceBounds])
    #expect(tree.children.count == 1)
    let container = try #require(tree.children.first)
    #expect(container.info.label == "Sheet")
    let title = try requireNode("Delete the document?", in: tree)
    #expect(title.info.role == .staticText)
    let message = try requireNode("It will be lost.", in: tree)
    #expect(message.info.role == .staticText)
    let ok = try requireNode("OK", in: tree)
    #expect(ok.info.role == .button)
    #expect(ok.info.actions == [.press, .focus])
    #expect(!hasNode("Behind", in: tree))

    // The card: its surface's shadow, material and hairline over one frame 260 pt wide, centered on the surface, and
    // no plain card of the sheet's around it.
    let card = try #require(cardRect(in: ops))
    #expect(card.width == alertWidth)
    #expect(center(of: card) == center(of: surfaceBounds))
    #expect(ops.filter(isCardSurfaceOp).map(rect(of:)) == [card, card])
    #expect(!ops.contains(where: isPlainCardFill))
    // The title and the message are centered, the padding from the card's top edge and a text spacing apart, and the
    // row of buttons ends at the card's trailing and bottom edges, the padding inside them.
    #expect(center(of: title.info.bounds).x == center(of: card).x)
    #expect(center(of: message.info.bounds).x == center(of: card).x)
    #expect(title.info.bounds.y == card.y + padding)
    #expect(message.info.bounds.y == title.info.bounds.maxY + textSpacing)
    #expect(ok.info.bounds.y == message.info.bounds.maxY + actionSpacing)
    #expect(ok.info.bounds.maxX == card.maxX - padding)
    #expect(ok.info.bounds.maxY == card.maxY - padding)

    // OK dismisses the alert: the flag turns false and the content is gone at once, before the next layout, as the
    // dismissal is the sheet's own; the button behind is reached again.
    click(graph, surface: surface, at: center(of: ok.info.bounds))
    #expect(!model.showAlert)
    #expect(!hasNode("OK", in: graph.accessibilityTree(for: surface)))
    #expect(!hasNode("Delete the document?", in: graph.accessibilityTree(for: surface)))
    #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    #expect(hasNode("Behind", in: graph.accessibilityTree(for: surface)))
    click(graph, surface: surface, at: center(of: behind))
    #expect(model.behindClicks == 1)
  }

  @Test
  func
    `the buttons of an alert lie in a row at its trailing edge, and each dismisses it before it runs`()
    throws
  {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(ButtonsAlertHost(model: model))
    _ = graph.render(surface: surface, in: surfaceSize)
    let behind = try requireNode("Behind", in: graph.accessibilityTree(for: surface)).info.bounds

    model.showAlert = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(!hasNode("OK", in: tree))
    let card = try #require(cardRect(in: ops))
    let delete = try requireNode("Delete", in: tree)
    let cancel = try requireNode("Cancel", in: tree)
    // In a row at the trailing edge: Cancel ends at the card's padding, Delete lies a button spacing before it.
    #expect(cancel.info.bounds.maxX == card.maxX - padding)
    #expect(cancel.info.bounds.maxY == card.maxY - padding)
    #expect(delete.info.bounds.maxX + buttonSpacing == cancel.info.bounds.x)
    #expect(delete.info.bounds.y == cancel.info.bounds.y)
    // A destructive button's title takes the destructive color, a cancel one's the primary label color.
    #expect(textStyle(of: "Delete", in: ops)?.color == SequoiaTheme.light.colors.destructive)
    #expect(textStyle(of: "Cancel", in: ops)?.color == SequoiaTheme.light.colors.labelPrimary)

    // A press on the scrim, over the button behind the alert, reaches nothing and leaves the alert up.
    click(graph, surface: surface, at: center(of: behind))
    #expect(model.behindClicks == 0)
    #expect(model.showAlert)
    #expect(hasNode("Delete", in: graph.accessibilityTree(for: surface)))

    // Tab moves the focus among the alert's buttons alone, wrapping around, and never to the button behind it.
    let light = SequoiaTheme.light
    #expect(graph.focusedID(for: surface) == nil)
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      focusRingCenter(in: graph.drawOps(for: surface), theme: light)
        == center(of: delete.info.bounds))
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      focusRingCenter(in: graph.drawOps(for: surface), theme: light)
        == center(of: cancel.info.bounds))
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(
      focusRingCenter(in: graph.drawOps(for: surface), theme: light)
        == center(of: delete.info.bounds))

    // Space on the focused Delete runs it: the alert is dismissed first, then the action runs.
    #expect(graph.sendKey(surface: surface, .space))
    #expect(model.deletes == 1)
    #expect(model.alertUpWhenDeleteRan == false)
    #expect(!model.showAlert)
    #expect(!hasNode("Delete", in: graph.accessibilityTree(for: surface)))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(hasNode("Behind", in: graph.accessibilityTree(for: surface)))

    // Shown again, a click on Cancel dismisses it and runs Cancel alone.
    model.showAlert = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let cancelAgain = try requireNode("Cancel", in: graph.accessibilityTree(for: surface))
    click(graph, surface: surface, at: center(of: cancelAgain.info.bounds))
    #expect(model.cancels == 1)
    #expect(model.deletes == 1)
    #expect(!model.showAlert)
    #expect(!hasNode("Cancel", in: graph.accessibilityTree(for: surface)))
  }

  @Test
  func
    `the actions of an alert are read from a ForEach, each button keeping its state and its place`()
    throws
  {
    let model = DialogModel()
    model.choices = ["Open", "Edit", "Share"]
    let graph = ViewGraph()
    let surface = graph.addSurface(ForEachAlertHost(model: model))
    _ = graph.render(surface: surface, in: surfaceSize)

    model.showAlert = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    let card = try #require(cardRect(in: ops))
    // One button per element of the data, in a row at the trailing edge in the order of the data, and none other.
    #expect(!hasNode("OK", in: tree))
    let open = try requireNode("Open", in: tree)
    let edit = try requireNode("Edit", in: tree)
    let share = try requireNode("Share", in: tree)
    #expect(open.info.role == .button)
    #expect(open.info.actions == [.press, .focus])
    #expect(edit.info.actions.isEmpty, "the disabled element is a button that cannot be picked")
    #expect(share.info.actions == [.press, .focus])
    #expect(share.info.bounds.maxX == card.maxX - padding)
    #expect(edit.info.bounds.maxX + buttonSpacing == share.info.bounds.x)
    #expect(open.info.bounds.maxX + buttonSpacing == edit.info.bounds.x)
    #expect(open.info.bounds.y == edit.info.bounds.y)

    // A press on the disabled one reaches nothing and leaves the alert up; Share dismisses it and runs.
    click(graph, surface: surface, at: center(of: edit.info.bounds))
    #expect(model.showAlert)
    #expect(model.picked.isEmpty)
    click(graph, surface: surface, at: center(of: share.info.bounds))
    #expect(!model.showAlert)
    #expect(model.picked == ["Share"])
    #expect(!hasNode("Share", in: graph.accessibilityTree(for: surface)))

    // Shown again over other data, the buttons are those of the data then, and Tab and Return pick the first.
    model.choices = ["Move", "Copy"]
    model.showAlert = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let again = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Move", in: again))
    #expect(hasNode("Copy", in: again))
    #expect(!hasNode("Open", in: again))
    #expect(graph.sendKey(surface: surface, .tab))
    #expect(graph.sendKey(surface: surface, .enter))
    #expect(model.picked == ["Share", "Move"])
  }

  @Test
  func `a disabled button among the actions cannot be picked, and a Text is one that cannot be`()
    throws
  {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(DisabledButtonsAlertHost(model: model))
    model.showAlert = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    // No message: the title stands a text spacing above nothing, the buttons an action spacing below it.
    let title = try requireNode("Delete the document?", in: tree)
    let delete = try requireNode("Delete", in: tree)
    let soon = try requireNode("Soon", in: tree)
    #expect(!hasNode("It will be lost.", in: tree))
    #expect(delete.info.bounds.y == title.info.bounds.maxY + actionSpacing)
    #expect(delete.info.bounds.maxX + buttonSpacing == soon.info.bounds.x)
    // Both are buttons without actions, drawn in the disabled label color, and Tab skips them.
    #expect(delete.info.role == .button)
    #expect(delete.info.actions == [])
    #expect(soon.info.role == .button)
    #expect(soon.info.actions == [])
    #expect(textStyle(of: "Delete", in: ops)?.color == SequoiaTheme.light.colors.labelDisabled)
    #expect(textStyle(of: "Soon", in: ops)?.color == SequoiaTheme.light.colors.labelDisabled)
    #expect(!graph.sendKey(surface: surface, .tab))
    #expect(graph.focusedID(for: surface) == nil)
    click(graph, surface: surface, at: center(of: delete.info.bounds))
    click(graph, surface: surface, at: center(of: soon.info.bounds))
    #expect(model.deletes == 0)
    #expect(model.showAlert)
  }

  @Test
  func
    `an alert presenting data builds nothing and shows nothing without data, and shows the data with it`()
    throws
  {
    let model = DialogModel()
    let builds = BuildCounter()
    let graph = ViewGraph()
    let surface = graph.addSurface(DocumentAlertHost(model: model, builds: builds))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(builds.actions == 0)
    #expect(builds.messages == 0)

    // Presented without data: neither closure runs and nothing is shown, and the flag falls at once, though nothing
    // picked a button, so that the alert does not show unasked when data comes later.
    model.showAlert = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))
    #expect(builds.actions == 0)
    #expect(builds.messages == 0)
    #expect(!ops.contains(where: isScrim))
    #expect(ops.filter(isCardShadow).isEmpty)
    #expect(allLabels(tree) == ["", "Behind"])
    #expect(!model.showAlert)

    // With the data and the flag up: both are built from it and the card shows them.
    model.document = Document(name: "Report.pdf")
    model.showAlert = true
    let shownOps = graph.render(surface: surface, in: surfaceSize)
    let shownTree = try #require(graph.accessibilityTree(for: surface))
    #expect(builds.actions > 0)
    #expect(builds.messages > 0)
    #expect(shownOps.filter(isScrim).map(rect(of:)) == [surfaceBounds])
    #expect(hasNode("Delete Report.pdf", in: shownTree))
    #expect(hasNode("\"Report.pdf\" will be lost.", in: shownTree))
    #expect(!hasNode("OK", in: shownTree))
    let delete = try requireNode("Delete Report.pdf", in: shownTree)
    #expect(delete.info.role == .button)

    // Its button dismisses the alert and runs with the data.
    click(graph, surface: surface, at: center(of: delete.info.bounds))
    #expect(model.deletes == 1)
    #expect(!model.showAlert)
    #expect(!hasNode("Delete Report.pdf", in: graph.accessibilityTree(for: surface)))

    // Data that changes builds the actions again, with the data there is, as SwiftUI's non-escaping closures do
    // when the view is built; the card is shown only while the flag is up.
    let actionsSoFar = builds.actions
    model.document = Document(name: "Notes.txt")
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(builds.actions > actionsSoFar)
    #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    model.showAlert = true
    _ = graph.render(surface: surface, in: surfaceSize)
    let againTree = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Delete Notes.txt", in: againTree))
    #expect(!hasNode("Delete Report.pdf", in: againTree))

    // Data that goes while the card is up takes it away, and the flag with it.
    model.document = nil
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    let gone = try #require(graph.accessibilityTree(for: surface))
    #expect(allLabels(gone) == ["", "Behind"])
    #expect(!model.showAlert)
  }

  @Test
  func
    `presenting data turning nil resets isPresented, and data coming again shows nothing until the flag is raised`()
    throws
  {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(DocumentAlertHost(model: model, builds: BuildCounter()))
    model.showAlert = true
    model.document = Document(name: "Report.pdf")
    #expect(
      graph.render(surface: surface, in: surfaceSize).filter(isScrim).map(rect(of:)) == [
        surfaceBounds
      ])
    #expect(
      hasNode(
        "Delete Report.pdf", in: graph.accessibilityTree(for: surface)))

    // The data goes while the card is up: the card goes with it and the flag falls, though nothing picked a button.
    model.document = nil
    let goneOps = graph.render(surface: surface, in: surfaceSize)
    #expect(!goneOps.contains(where: isScrim))
    #expect(goneOps.filter(isCardShadow).isEmpty)
    let gone = try #require(graph.accessibilityTree(for: surface))
    #expect(allLabels(gone) == ["", "Behind"])
    #expect(!model.showAlert)

    // Data comes again: nothing shows, as the flag is down; the button behind is reached.
    model.document = Document(name: "Notes.txt")
    let againOps = graph.render(surface: surface, in: surfaceSize)
    #expect(!againOps.contains(where: isScrim))
    #expect(!hasNode("Delete Notes.txt", in: graph.accessibilityTree(for: surface)))
    #expect(!model.showAlert)
    let behind = try requireNode("Behind", in: graph.accessibilityTree(for: surface))
    click(graph, surface: surface, at: center(of: behind.info.bounds))
    #expect(model.behindClicks == 1)

    // Raising the flag shows the alert for the data there is.
    model.showAlert = true
    #expect(
      graph.render(surface: surface, in: surfaceSize).filter(isScrim).map(rect(of:)) == [
        surfaceBounds
      ])
    #expect(hasNode("Delete Notes.txt", in: graph.accessibilityTree(for: surface)))
  }

  @Test
  func
    `a confirmationDialog shows its title as titleVisibility says, over its message and a column of buttons`()
    throws
  {
    let showsTitle: [Visibility: Bool] = [.automatic: true, .visible: true, .hidden: false]
    for (titleVisibility, shows) in showsTitle {
      let model = DialogModel()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        ConfirmationDialogHost(model: model, titleVisibility: titleVisibility))
      model.showDialog = true
      let ops = graph.render(surface: surface, in: surfaceSize)
      let tree = try #require(graph.accessibilityTree(for: surface), "\(titleVisibility)")
      #expect(ops.filter(isScrim).map(rect(of:)) == [surfaceBounds], "\(titleVisibility)")
      #expect(hasNode("Empty the trash?", in: tree) == shows, "\(titleVisibility)")
      #expect(hasNode("You cannot undo this.", in: tree), "\(titleVisibility)")
      #expect(!hasNode("OK", in: tree), "\(titleVisibility)")

      // The card is 280 pt wide, centered; its text starts at the padding from the top edge, the title a text
      // spacing above the message where there is one; the buttons lie in a column under the message, centered, a
      // button spacing apart, the last ending at the padding from the bottom edge.
      let card = try #require(cardRect(in: ops), "\(titleVisibility)")
      #expect(card.width == confirmationDialogWidth, "\(titleVisibility)")
      #expect(center(of: card) == center(of: surfaceBounds), "\(titleVisibility)")
      let message = try requireNode("You cannot undo this.", in: tree)
      let empty = try requireNode("Empty Trash", in: tree)
      let cancel = try requireNode("Cancel", in: tree)
      if shows {
        let title = try requireNode("Empty the trash?", in: tree)
        #expect(title.info.bounds.y == card.y + padding, "\(titleVisibility)")
        #expect(center(of: title.info.bounds).x == center(of: card).x, "\(titleVisibility)")
        #expect(message.info.bounds.y == title.info.bounds.maxY + textSpacing, "\(titleVisibility)")
      } else {
        #expect(message.info.bounds.y == card.y + padding, "\(titleVisibility)")
      }
      #expect(center(of: message.info.bounds).x == center(of: card).x, "\(titleVisibility)")
      #expect(empty.info.bounds.y == message.info.bounds.maxY + actionSpacing, "\(titleVisibility)")
      #expect(center(of: empty.info.bounds).x == center(of: card).x, "\(titleVisibility)")
      #expect(cancel.info.bounds.y == empty.info.bounds.maxY + buttonSpacing, "\(titleVisibility)")
      #expect(center(of: cancel.info.bounds).x == center(of: card).x, "\(titleVisibility)")
      #expect(cancel.info.bounds.maxY == card.maxY - padding, "\(titleVisibility)")
      #expect(textStyle(of: "Empty Trash", in: ops)?.color == SequoiaTheme.light.colors.destructive)
    }
  }

  @Test
  func
    `a confirmationDialog presenting data whose message closure builds nothing holds its buttons alone`()
    throws
  {
    // The message is an optional holding an optional holding nothing, as `data.map(message)` makes of a closure
    // whose `if` shows no view: nothing of it is laid out, so the buttons start at the card's padding, as with no
    // message at all; with the view built, it lies the action spacing over them.
    for withMessage in [false, true] {
      let model = DialogModel()
      let graph = ViewGraph()
      let surface = graph.addSurface(
        ConditionalMessageDialogHost(model: model, withMessage: withMessage))
      model.detail = "a draft"
      model.showDialog = true
      let ops = graph.render(surface: surface, in: surfaceSize)
      let tree = try #require(graph.accessibilityTree(for: surface), "withMessage \(withMessage)")
      #expect(ops.filter(isScrim).map(rect(of:)) == [surfaceBounds], "withMessage \(withMessage)")
      let card = try #require(cardRect(in: ops), "withMessage \(withMessage)")
      let open = try requireNode("Open a draft", in: tree)
      let cancel = try requireNode("Cancel", in: tree)
      #expect(!hasNode("What is it?", in: tree), "withMessage \(withMessage)")
      #expect(hasNode("It is a draft.", in: tree) == withMessage, "withMessage \(withMessage)")
      if withMessage {
        let message = try requireNode("It is a draft.", in: tree)
        #expect(message.info.bounds.y == card.y + padding)
        #expect(open.info.bounds.y == message.info.bounds.maxY + actionSpacing)
      } else {
        #expect(open.info.bounds.y == card.y + padding, "withMessage \(withMessage)")
      }
      #expect(cancel.info.bounds.maxY == card.maxY - padding, "withMessage \(withMessage)")
    }
  }

  @Test
  func
    `a confirmationDialog with a hidden title and no message holds its buttons alone, the padding equal`()
    throws
  {
    // A message that is a nil optional, one that is an `if` holding an `EmptyView`, no message at all, and an
    // `AnyView` holding an `EmptyView`, under buttons from a `ForEach`: none of them leaves a gap above the buttons.
    let hosts: [(String, (DialogModel) -> any View)] = [
      (
        "optional",
        { ConfirmationDialogHost(model: $0, titleVisibility: .hidden, withMessage: false) }
      ),
      (
        "optional holding an EmptyView",
        {
          EmptyMessageConfirmationDialogHost(
            model: $0, titleVisibility: .hidden, holdsIt: true)
        }
      ),
      ("none", { MessagelessConfirmationDialogHost(model: $0, titleVisibility: .hidden) }),
      ("AnyView, its buttons a ForEach", { ErasedEmptyMessageDialogHost(model: $0) }),
    ]
    for (name, makeHost) in hosts {
      let model = DialogModel()
      let graph = ViewGraph()
      let surface = graph.addSurface(makeHost(model))
      model.showDialog = true
      let ops = graph.render(surface: surface, in: surfaceSize)
      let tree = try #require(graph.accessibilityTree(for: surface), "\(name)")
      #expect(!hasNode("Empty the trash?", in: tree), "\(name)")
      #expect(!hasNode("You cannot undo this.", in: tree), "\(name)")
      let card = try #require(cardRect(in: ops), "\(name)")
      let empty = try requireNode("Empty Trash", in: tree)
      let cancel = try requireNode("Cancel", in: tree)
      #expect(empty.info.bounds.y == card.y + padding, "\(name)")
      #expect(cancel.info.bounds.maxY == card.maxY - padding, "\(name)")
      #expect(cancel.info.bounds.y == empty.info.bounds.maxY + buttonSpacing, "\(name)")
      #expect(
        card.height == padding * 2 + empty.info.bounds.height + buttonSpacing
          + cancel.info.bounds.height, "\(name)")
    }
  }

  @Test
  func `a confirmationDialog presenting data shows nothing without the data and the data with it`()
    throws
  {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(DetailConfirmationDialogHost(model: model))
    // The flag up without the data shows nothing, and falls.
    model.showDialog = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    let hidden = try #require(graph.accessibilityTree(for: surface))
    #expect(allLabels(hidden) == ["", "Behind"])
    #expect(!model.showDialog)

    // With the data and the flag up, the dialog shows it.
    model.detail = "a draft"
    model.showDialog = true
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    let shown = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("What is it?", in: shown))
    #expect(hasNode("It is a draft.", in: shown))
    #expect(hasNode("Open a draft", in: shown))
    click(
      graph, surface: surface,
      at: center(of: try requireNode("Open a draft", in: shown).info.bounds))
    #expect(model.empties == 1)
    #expect(!model.showDialog)
  }

  @Test func `Escape dismisses an alert and a confirmationDialog`() throws {
    let light = SequoiaTheme.light
    for showsAlert in [true, false] {
      let model = DialogModel()
      let graph = ViewGraph()
      let surface = graph.addSurface(BothDialogsHost(model: model))
      // With nothing presented, Escape is not handled.
      #expect(!graph.sendKey(surface: surface, .escape))

      // With no control focused, Escape dismisses the dialog at once.
      model.showAlert = showsAlert
      model.showDialog = !showsAlert
      _ = graph.render(surface: surface, in: surfaceSize)
      #expect(graph.sendKey(surface: surface, .escape))
      #expect(model.showAlert == false)
      #expect(model.showDialog == false)
      #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
      #expect(hasNode("Behind", in: graph.accessibilityTree(for: surface)))

      // With a button focused, which does not handle Escape, it dismisses the dialog too; the actions do not run.
      model.showAlert = showsAlert
      model.showDialog = !showsAlert
      _ = graph.render(surface: surface, in: surfaceSize)
      #expect(graph.sendKey(surface: surface, .tab))
      #expect(focusRingCenter(in: graph.drawOps(for: surface), theme: light) != nil)
      #expect(graph.sendKey(surface: surface, .escape))
      #expect(model.showAlert == false)
      #expect(model.showDialog == false)
      #expect(model.deletes == 0)
      #expect(model.empties == 0)
      #expect(model.cancels == 0)
      #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
    }
  }

  @Test
  func
    `the card is the chrome of a sheet surface, and its texts take the theme's colors, Light and Dark`()
    throws
  {
    var snapshots: [ColorScheme: String] = [:]
    for theme in [SequoiaTheme.light, .dark] {
      let material = SequoiaMaterialSurface().style(for: .popover, theme: theme)
      let alertModel = DialogModel()
      let alertGraph = ViewGraph()
      var environment = EnvironmentValues()
      environment.sequoiaTheme = theme
      let alertSurface = alertGraph.addSurface(
        DefaultAlertHost(model: alertModel), environment: environment)
      alertModel.showAlert = true
      let alertOps = alertGraph.render(surface: alertSurface, in: surfaceSize)
      let card = try #require(cardRect(in: alertOps), "\(theme.colorScheme)")

      // The surface, as `SequoiaSheetSurface` draws it: the two shadow layers of a sheet, then the `.popover`
      // material's blur and tint, then its hairline, each over the card, and the content clipped to the card.
      let cardShadows = alertOps.filter(isCardShadow)
      #expect(
        cardShadows.compactMap(shadowSpec(of:)) == sheetShadowSpecs(theme: theme),
        "\(theme.colorScheme)")
      guard
        case .blurShadow(let shadowRect, let shadowRadius, let continuous, _, _, _, _) = cardShadows
          .first
      else {
        Issue.record("expected the card's blurShadow first, found \\(alertOps)")
        continue
      }
      #expect(shadowRect == card, "\(theme.colorScheme)")
      #expect(shadowRadius == sequoiaPresentationCornerRadius, "\(theme.colorScheme)")
      #expect(continuous, "\(theme.colorScheme)")
      let surfaceOps = alertOps.filter(isCardSurfaceOp)
      #expect(surfaceOps.count == 2, "\(theme.colorScheme)")
      guard case .backdropBlur(let blurRect, let blurRadius, let sigma, let tint) = surfaceOps.first
      else {
        Issue.record(
          "expected the material's backdropBlur after the shadows, found \\(surfaceOps.first)")
        continue
      }
      #expect(blurRect == card, "\(theme.colorScheme)")
      #expect(blurRadius == sequoiaPresentationCornerRadius, "\(theme.colorScheme)")
      #expect(sigma == material.sigma, "\(theme.colorScheme)")
      #expect(tint == material.tint, "\(theme.colorScheme)")
      guard
        case .innerBorder(let borderRect, let borderRadius, _, let lineWidth, let stops) =
          surfaceOps.last
      else {
        Issue.record("expected the material's hairline after its blur, found \\(surfaceOps.last)")
        continue
      }
      #expect(borderRect == card, "\(theme.colorScheme)")
      #expect(borderRadius == sequoiaPresentationCornerRadius, "\(theme.colorScheme)")
      #expect(lineWidth == material.borderWidth, "\(theme.colorScheme)")
      #expect(stops == material.borderStops, "\(theme.colorScheme)")
      // The content is drawn between a save and a clip to the card and its restore, after the hairline.
      let hairline = try #require(alertOps.lastIndex(where: isCardSurfaceOp)) + 1
      #expect(alertOps[hairline] == .save, "\(theme.colorScheme)")
      #expect(
        alertOps[hairline + 1]
          == .clipRoundedRect(card, cornerRadius: sequoiaPresentationCornerRadius, continuous: true),
        "\(theme.colorScheme)")
      #expect(alertOps.last == .restore, "\(theme.colorScheme)")

      // The texts: the title in 13 pt bold and the message in 11 pt in the theme's colors, and OK a prominent button's
      // title, of the regular weight macOS 15.7.7 gives it, in the on-accent color.
      let title = try #require(textStyle(of: "Delete the document?", in: alertOps))
      #expect(title.size == 13, "\(theme.colorScheme)")
      #expect(title.weight == .bold, "\(theme.colorScheme)")
      #expect(title.color == theme.colors.labelPrimary, "\(theme.colorScheme)")
      let message = try #require(textStyle(of: "It will be lost.", in: alertOps))
      #expect(message.size == 11, "\(theme.colorScheme)")
      #expect(message.weight == .regular, "\(theme.colorScheme)")
      #expect(message.color == theme.colors.labelSecondary, "\(theme.colorScheme)")
      let ok = try #require(textStyle(of: "OK", in: alertOps))
      #expect(ok.weight == .regular, "\(theme.colorScheme)")
      #expect(ok.color == theme.colors.labelOnAccent, "\(theme.colorScheme)")
      #expect(!alertOps.contains(where: isPlainCardFill), "\(theme.colorScheme)")
      snapshots[theme.colorScheme] = alertOps.snapshot

      // A confirmation dialog's card is the same surface, 280 pt wide.
      let dialogModel = DialogModel()
      let dialogGraph = ViewGraph()
      let dialogSurface = dialogGraph.addSurface(
        ConfirmationDialogHost(model: dialogModel, titleVisibility: .automatic),
        environment: environment)
      dialogModel.showDialog = true
      let dialogOps = dialogGraph.render(surface: dialogSurface, in: surfaceSize)
      let dialogCard = try #require(cardRect(in: dialogOps), "\(theme.colorScheme)")
      #expect(dialogCard.width == confirmationDialogWidth, "\(theme.colorScheme)")
      #expect(
        dialogOps.filter(isCardSurfaceOp).map(rect(of:)) == [dialogCard, dialogCard],
        "\(theme.colorScheme)")
      #expect(
        dialogOps.filter(isCardShadow).map(rect(of:)) == [dialogCard, dialogCard],
        "\(theme.colorScheme)")
      #expect(
        textStyle(of: "Empty the trash?", in: dialogOps)?.color == theme.colors.labelPrimary,
        "\(theme.colorScheme)")
      #expect(
        textStyle(of: "You cannot undo this.", in: dialogOps)?.color == theme.colors.labelSecondary,
        "\(theme.colorScheme)")
    }
    #expect(snapshots[.light] != snapshots[.dark])
  }

  @Test
  func `an alert and a confirmationDialog shown together put the dialog on top over one scrim`()
    throws
  {
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(BothDialogsHost(model: model))
    model.showAlert = true
    model.showDialog = true
    let ops = graph.render(surface: surface, in: surfaceSize)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // One scrim over the surface, drawn by the topmost sheet alone, right before its card: the alert's card and its
    // button come first, under the scrim, and the dialog's card and its buttons after it, over the scrim.
    #expect(ops.filter(isScrim).map(rect(of:)) == [surfaceBounds])
    let scrim = try #require(ops.firstIndex(where: isScrim))
    let alertCard = try #require(cardRect(in: Array(ops[..<scrim])))
    let dialogCard = try #require(cardRect(in: Array(ops[(scrim + 1)...])))
    #expect(alertCard.width == alertWidth)
    #expect(dialogCard.width == confirmationDialogWidth)
    #expect(
      ops.compactMap { op -> String? in
        if case .text(let string, _, _, _) = op { return string }
        return nil
      }
        == [
          "Behind", "Delete the document?", "Delete", "Empty the trash?", "Empty Trash", "Cancel",
        ])

    // The window's one child is the topmost sheet's container, the dialog's, holding its buttons alone: a press
    // where the alert's Delete button lies, under the dialog, reaches nothing, and the two stay up.
    #expect(tree.children.count == 1)
    #expect(tree.children.first?.info.label == "Sheet")
    #expect(tree.children.first?.info.bounds == dialogCard)
    #expect(hasNode("Empty Trash", in: tree))
    #expect(hasNode("Cancel", in: tree))
    #expect(!hasNode("Delete", in: tree))
    let deleteText = try #require(textOp("Delete", in: ops))
    click(
      graph, surface: surface,
      at: Point(x: deleteText.at.x + deleteText.width / 2, y: deleteText.at.y + 8.5))
    #expect(model.deletes == 0)
    #expect(model.showAlert)
    #expect(model.showDialog)

    // The dialog's button is picked: the dialog goes and its action runs; the alert under it is reached then, and
    // its button runs when picked.
    let emptyTrash = try requireNode("Empty Trash", in: tree)
    click(graph, surface: surface, at: center(of: emptyTrash.info.bounds))
    #expect(model.empties == 1)
    #expect(!model.showDialog)
    #expect(model.showAlert)
    let alertNow = try #require(graph.accessibilityTree(for: surface))
    #expect(hasNode("Delete", in: alertNow))
    #expect(!hasNode("Empty Trash", in: alertNow))
    let delete = try requireNode("Delete", in: alertNow)
    click(graph, surface: surface, at: center(of: delete.info.bounds))
    #expect(model.deletes == 1)
    #expect(!model.showAlert)
    #expect(!graph.render(surface: surface, in: surfaceSize).contains(where: isScrim))
  }

  @Test
  func
    `an alert in a surface narrower than its card is as wide as the surface leaves, and stacks its buttons`()
    throws
  {
    let narrow = Size(width: 200, height: 300)
    let model = DialogModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(WideButtonsAlertHost(model: model))
    model.showAlert = true
    let ops = graph.render(surface: surface, in: narrow)
    let tree = try #require(graph.accessibilityTree(for: surface))

    // The card is 8 pt inside each edge of the surface, 184 pt wide, centered; its content clipped to it.
    let card = try #require(cardRect(in: ops))
    #expect(card == Rect(x: 8, y: card.y, width: 184, height: card.height))
    #expect(
      center(of: card) == center(of: Rect(x: 0, y: 0, width: narrow.width, height: narrow.height)))
    #expect(ops.filter(isCardSurfaceOp).map(rect(of:)) == [card, card])
    #expect(ops.filter(isCardShadow).allSatisfy { rect(of: $0) == card })
    #expect(
      ops.contains(
        .clipRoundedRect(card, cornerRadius: sequoiaPresentationCornerRadius, continuous: true)))

    // The title and the message are centered in the card, the message wrapping in its 152 pt; the three buttons,
    // 200 pt in a row, lie in a column ending at the card's trailing padding, 8 pt apart, the first an action spacing
    // under the message.
    let title = try requireNode("Title", in: tree)
    let message = try requireNode(
      "A message that is long enough to wrap over lines in the card.", in: tree)
    #expect(center(of: title.info.bounds).x == center(of: card).x)
    #expect(center(of: message.info.bounds).x == center(of: card).x)
    #expect(message.info.bounds.width <= 184 - padding * 2)
    #expect(message.info.bounds.height > 17, "the message wraps")
    let delete = try requireNode("Delete", in: tree)
    let cancel = try requireNode("Cancel", in: tree)
    let third = try requireNode("Third", in: tree)
    #expect(delete.info.bounds.y == message.info.bounds.maxY + actionSpacing)
    #expect(cancel.info.bounds.y == delete.info.bounds.maxY + buttonSpacing)
    #expect(third.info.bounds.y == cancel.info.bounds.maxY + buttonSpacing)
    #expect(delete.info.bounds.maxX == card.maxX - padding)
    #expect(cancel.info.bounds.maxX == card.maxX - padding)
    #expect(third.info.bounds.maxX == card.maxX - padding)
    #expect(third.info.bounds.maxY == card.maxY - padding)

    // A wide surface shows the card 260 pt wide with the same three buttons in a row at its trailing edge.
    let wideModel = DialogModel()
    let wideGraph = ViewGraph()
    let wideSurface = wideGraph.addSurface(WideButtonsAlertHost(model: wideModel))
    wideModel.showAlert = true
    _ = wideGraph.render(surface: wideSurface, in: surfaceSize)
    let wideTree = try #require(wideGraph.accessibilityTree(for: wideSurface))
    let wideDelete = try requireNode("Delete", in: wideTree)
    let wideCancel = try requireNode("Cancel", in: wideTree)
    let wideThird = try requireNode("Third", in: wideTree)
    #expect(wideDelete.info.bounds.y == wideCancel.info.bounds.y)
    #expect(wideCancel.info.bounds.y == wideThird.info.bounds.y)
    #expect(wideDelete.info.bounds.maxX + buttonSpacing == wideCancel.info.bounds.x)
    #expect(wideCancel.info.bounds.maxX + buttonSpacing == wideThird.info.bounds.x)
    #expect(wideThird.info.bounds.maxX == 400 / 2 + alertWidth / 2 - padding)
  }
}
