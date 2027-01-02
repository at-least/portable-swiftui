public import PortableSwiftUI

/// Whether the title of a `.confirmationDialog` is shown.
///
/// A desktop confirmation dialog is a card centered on the window, as an alert is, and its title says what is asked:
/// `.automatic` and `.visible` show it, and `.hidden` leaves it out, so that the card holds the message, where there is
/// one, and the buttons alone.
public enum Visibility: Hashable, Sendable {
  case automatic
  case visible
  case hidden

  /// Whether a dialog shows its title with this visibility: `.automatic` shows it on desktop macOS.
  var showsTitle: Bool {
    self != .hidden
  }
}

/// The distances and the widths the `.alert` and `.confirmationDialog` cards are laid out with: the values chosen for
/// them, not ones measured in the macOS 15 Tart VM.
enum DialogMetrics {
  /// Between the edge of the card and its content.
  static let padding: Double = 16
  /// Between the title and the message under it.
  static let textSpacing: Double = 4
  /// Between the title and the message, where there are any, and the buttons.
  static let actionSpacing: Double = 16
  /// Between two buttons, in the row or the column of an alert or the column of a confirmation dialog.
  static let buttonSpacing: Double = 8
  /// How wide an alert's card is where the surface it is shown in leaves that room.
  static let alertWidth: Double = 260
  /// How wide a confirmation dialog's card is where the surface leaves that room.
  static let confirmationDialogWidth: Double = 280
}

/// The two modal dialogs, each a card centered on the window: an alert, whose buttons lie in a row at the card's
/// trailing edge, and a confirmation dialog, which is wider and whose buttons lie in a column.
enum DialogKind {
  case alert
  case confirmationDialog

  /// How wide the card is.
  var width: Double {
    switch self {
    case .alert: DialogMetrics.alertWidth
    case .confirmationDialog: DialogMetrics.confirmationDialogWidth
    }
  }
}

/// The card an `.alert` or a `.confirmationDialog` shows on macOS 15 Sequoia, over the scrim of the `.sheet` that
/// presents it: `SequoiaPresentationChrome`, the `.popover` material of `SequoiaMaterialSurface` as a squircle of
/// `sequoiaPresentationCornerRadius` over the shadow layers of `SequoiaPresentationShadow.sheet`, as a sheet's surface
/// is, and `DialogMetrics.padding` around the title in 13 pt bold and the message in 11 pt in
/// `SequoiaColors.labelSecondary`, both centered and `DialogMetrics.textSpacing` apart, and the buttons
/// `DialogMetrics.actionSpacing` under them. The card is `DialogKind.width` wide where the surface it is shown in
/// leaves that room and as wide as that surface proposes where it leaves less, and its content is clipped to it. An
/// alert's buttons lie in a row ending at the card's trailing edge, and in a column ending there where the row would be
/// wider than the card (`AlertDialogButtonsLayout`); a confirmation dialog's lie in a column; the title of a
/// confirmation dialog is shown as its `titleVisibility` says.
///
/// `actions` is read by `MenuContentReader`, as the content of a `Menu` is: a `Button` titled by one `Text` is a
/// button, keeping its role and its `.disabled(_:)`, and a `Group`, an `if`, an optional, a `TupleView`, a `ForEach`
/// and the modifiers around them are looked through; a `Text` is a button that cannot be pressed, as it is in a menu,
/// and a `Divider` is refused, as the actions of a dialog hold buttons alone. Where there is no button, one titled "OK"
/// is shown, prominent. Picking a button, by a click or by Space or Return on it, dismisses the dialog through
/// `EnvironmentValues.dismiss` and then runs the button's action. Escape, the focus trap and a press on the scrim are
/// the sheet's.
///
/// A `.sheet` presenting the card draws its scrim and no card of its own, as the card is a `PresentationChromeView`.
@MainActor
struct DialogCard<Actions: View, Message: View>: View, PresentationChromeView {
  var kind: DialogKind
  var title: String
  var titleVisibility: Visibility
  var actions: Actions
  var message: Message

  @Environment(\.dismiss) private var dismiss
  @Environment(\.sequoiaTheme) private var theme

  var body: some View {
    SequoiaPresentationChrome(shadowLayers: SequoiaPresentationShadow.sheet) {
      // `DialogKind.width` wide where the surface it is shown in leaves that room, and as wide as that proposes where
      // it leaves less, the content centered in the card, which clips what crosses its edges.
      LayoutModifierView(content: cardContent, layout: BoundedWidthLayout(maxWidth: kind.width))
        .clipShape(RoundedRectangle(cornerRadius: sequoiaPresentationCornerRadius))
    }
  }

  /// The title and the message over the buttons, the padding of the card around them, in `SequoiaColors.labelPrimary`.
  private var cardContent: some View {
    VStack(spacing: DialogMetrics.actionSpacing) {
      if titleVisibility.showsTitle || laysOutContent(message) {
        VStack(spacing: DialogMetrics.textSpacing) {
          if titleVisibility.showsTitle {
            Text(title).font(.headline)
          }
          message
            .font(.subheadline)
            .foregroundStyle(theme.colors.labelSecondary)
        }
      }
      buttons
    }
    .foregroundStyle(theme.colors.labelPrimary)
    .padding(DialogMetrics.padding)
  }

  /// The buttons of `actions` as `kind` lays them out: for an alert in a row ending at the trailing edge of the card,
  /// or in a column ending there where the row would be wider than the card; for a confirmation dialog in a column
  /// centered in the card. The one "OK" button is shown where there are none among them, as any other.
  @ViewBuilder
  private var buttons: some View {
    switch kind {
    case .alert:
      LayoutModifierView(
        content: buttonItems,
        layout: AlertDialogButtonsLayout(spacing: DialogMetrics.buttonSpacing)
      )
      .frame(maxWidth: .infinity, alignment: .trailing)
    case .confirmationDialog:
      VStack(spacing: DialogMetrics.buttonSpacing) {
        buttonItems
      }
    }
  }

  /// The buttons `actions` holds, or the prominent "OK" button where it holds none.
  @ViewBuilder
  private var buttonItems: some View {
    let items = Self.items(in: actions)
    if items.isEmpty {
      Button("OK") { dismiss() }
        .buttonStyle(.borderedProminent)
    } else {
      ForEach(items.indices) { index in
        button(items[index])
      }
    }
  }

  /// One button of `actions`: picking it dismisses the dialog, then runs its action.
  private func button(_ item: MenuItem) -> some View {
    Button(item.title, role: item.role) {
      dismiss()
      item.action()
    }
    .disabled(item.isDisabled)
  }

  /// The buttons `actions` holds, read by `MenuContentReader`.
  private static func items(in actions: some View) -> [MenuItem] {
    var items: [MenuItem] = []
    for entry in MenuContentReader.entries(of: actions) {
      guard case .item(let item) = entry else {
        fatalError(
          "PortableSwiftUI: the actions of an alert or of a confirmationDialog hold Button views, as "
            + "Button(\"Title\") { … } is; found a Divider, which belongs in a Menu")
      }
      items.append(item)
    }
    return items
  }
}

/// The card of a dialog, as wide as the lesser of `maxWidth` and the width proposed to it, which is `maxWidth` where
/// none is: its content, proposed that width, is centered in it and as tall as it measures, so a card wider than the
/// surface it is shown in is made as wide as that leaves, and content wider than the card, as a long title or a wide
/// button, crosses its edges from the middle, where the card clips it.
struct BoundedWidthLayout: Layout {
  var maxWidth: Double

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let childProposal = childProposal(for: proposal)
    let childSize = subviews.first?.sizeThatFits(childProposal) ?? Size(width: 0, height: 0)
    return Size(width: childProposal.width ?? 0, height: childSize.height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    guard let child = subviews.first else { return }
    child.place(
      at: Point(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2),
      anchor: .center,
      proposal: childProposal(for: proposal))
  }

  /// The width of the card, which the content is proposed, with the height the layout is proposed.
  private func childProposal(for proposal: ProposedViewSize) -> ProposedViewSize {
    ProposedViewSize(
      width: min(maxWidth, proposal.width ?? maxWidth),
      height: proposal.height)
  }
}

/// The buttons of an alert: in a row, each as wide as its title and a `spacing` apart, where the row fits the width
/// proposed, and in a column, a `spacing` apart, where it would be wider: a card narrower than the row of its buttons
/// stacks them rather than letting them cross its edges. A row is as tall as its tallest button and a column as wide
/// as its widest, and both end at the trailing edge of the bounds they are placed in.
struct AlertDialogButtonsLayout: Layout {
  var spacing: Double

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let sizes = Self.sizes(of: subviews)
    return Self.stacks(sizes, spacing: spacing, in: proposal.width)
      ? Self.columnSize(sizes, spacing: spacing) : Self.rowSize(sizes, spacing: spacing)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    let sizes = Self.sizes(of: subviews)
    if Self.stacks(sizes, spacing: spacing, in: proposal.width) {
      var y = bounds.y
      for index in subviews.indices {
        subviews[index].place(
          at: Point(x: bounds.maxX - sizes[index].width, y: y),
          anchor: .topLeading,
          proposal: .unspecified)
        y += sizes[index].height + spacing
      }
    } else {
      let height = Self.rowSize(sizes, spacing: spacing).height
      var x = bounds.maxX
      for index in subviews.indices.reversed() {
        x -= sizes[index].width
        subviews[index].place(
          at: Point(x: x, y: bounds.y + (height - sizes[index].height) / 2),
          anchor: .topLeading,
          proposal: .unspecified)
        x -= spacing
      }
    }
  }

  /// The size of each button as it is proposed nothing, which is as wide as its title.
  private static func sizes(of subviews: LayoutSubviews) -> [Size] {
    subviews.map { $0.sizeThatFits(.unspecified) }
  }

  /// Whether the buttons lie in a column: where a width is proposed and the row of them is wider than it.
  private static func stacks(_ sizes: [Size], spacing: Double, in proposedWidth: Double?) -> Bool {
    guard let proposedWidth else { return false }
    return rowSize(sizes, spacing: spacing).width > proposedWidth
  }

  private static func rowSize(_ sizes: [Size], spacing: Double) -> Size {
    Size(
      width: sizes.reduce(0) { $0 + $1.width } + gaps(in: sizes, spacing: spacing),
      height: sizes.map(\.height).max() ?? 0)
  }

  private static func columnSize(_ sizes: [Size], spacing: Double) -> Size {
    Size(
      width: sizes.map(\.width).max() ?? 0,
      height: sizes.reduce(0) { $0 + $1.height } + gaps(in: sizes, spacing: spacing))
  }

  /// The room the spacing takes between `sizes`.
  private static func gaps(in sizes: [Size], spacing: Double) -> Double {
    spacing * Double(max(0, sizes.count - 1))
  }
}

/// Whether `view` lays something out: `EmptyView`, and an optional that is `nil` or holds an `EmptyView`, a `Group`,
/// an `if`, a `TupleView`, an `AnyView` or the modifier views around them that show no view that lays anything out, to
/// which the graph gives no layout node, lay nothing out, and every other view does. They are what the dialog modifiers
/// make where there is no message, as `data.map(message)` does of a closure that builds nothing, and what `@ViewBuilder`
/// makes of an `if` that holds no view. The views a view stands aside for are looked through as `wrappingChildren(of:)`
/// finds them, whatever nests there; the `body` of a view of its own is not read.
@MainActor
private func laysOutContent(_ view: any View) -> Bool {
  if view is EmptyView {
    return false
  }
  // A view that stands aside for others lays out what they do; any other view lays itself out.
  guard
    view is any StructuralContentView || view is any ContentWrappingView
      || view is AnyView
  else { return true }
  return wrappingChildren(of: view).contains { laysOutContent($0) }
}

// MARK: - Modifiers

extension View {
  /// Presents an alert while `isPresented` is true: a modal card `DialogMetrics.alertWidth` wide, centered on the
  /// window over the scrim of a `.sheet`, holding `title` in 13 pt bold, `message` under it in 11 pt, and the buttons of
  /// `actions` in a row at the card's trailing edge; where `actions` holds no button, one titled "OK" is shown. Picking
  /// a button dismisses the alert, which sets `isPresented` to false, and runs the button's action; Escape dismisses it
  /// too, `Tab` moves the focus among its buttons alone, and a press on the scrim reaches nothing behind it.
  ///
  /// `actions` holds `Button` views titled by one `Text`, one by one or in a `ForEach`; `DialogCard` says how they are
  /// read.
  public func alert<A: View, M: View>(
    _ title: String,
    isPresented: Binding<Bool>,
    @ViewBuilder actions: () -> A,
    @ViewBuilder message: () -> M
  ) -> some View {
    modalDialog(
      title, kind: .alert, isPresented: isPresented, titleVisibility: .visible, hasData: true,
      actions: actions(), message: message())
  }

  /// Presents an alert with a title and buttons alone, as `alert(_:isPresented:actions:message:)` shows one whose
  /// message is empty.
  public func alert<A: View>(
    _ title: String,
    isPresented: Binding<Bool>,
    @ViewBuilder actions: () -> A
  ) -> some View {
    alert(title, isPresented: isPresented, actions: actions, message: { EmptyView() })
  }

  /// Presents an alert about `data` while `isPresented` is true and `data` is not nil, as `alert(_:isPresented:actions:message:)`
  /// lays it out, with `actions` and `message` built from `data`. Where `data` is nil nothing is presented and neither
  /// is built, and `isPresented` is set to false at once, whether it was already up or is raised then, so that the
  /// alert never shows unasked when data comes later; it shows when the flag is raised with data there.
  public func alert<A: View, M: View, T>(
    _ title: String,
    isPresented: Binding<Bool>,
    presenting data: T?,
    @ViewBuilder actions: (T) -> A,
    @ViewBuilder message: (T) -> M
  ) -> some View {
    modalDialog(
      title, kind: .alert, isPresented: isPresented, titleVisibility: .visible,
      hasData: data != nil,
      actions: data.map(actions), message: data.map(message)
    )
    .dialogFlagFallsWithoutData(hasData: data != nil, isPresented: isPresented)
  }

  /// Presents an alert about `data` with a title and buttons alone, as `alert(_:isPresented:presenting:actions:message:)`
  /// shows one whose message is empty.
  public func alert<A: View, T>(
    _ title: String,
    isPresented: Binding<Bool>,
    presenting data: T?,
    @ViewBuilder actions: (T) -> A
  ) -> some View {
    modalDialog(
      title, kind: .alert, isPresented: isPresented, titleVisibility: .visible,
      hasData: data != nil,
      actions: data.map(actions), message: EmptyView()
    )
    .dialogFlagFallsWithoutData(hasData: data != nil, isPresented: isPresented)
  }

  /// Presents a confirmation dialog while `isPresented` is true: a modal card `DialogMetrics.confirmationDialogWidth`
  /// wide, centered on the window over the scrim of a `.sheet`, holding `title` as `titleVisibility` says (`.automatic`
  /// shows it on desktop macOS), `message` under it in 11 pt, and the buttons of `actions` in a column, the first at the
  /// top; where `actions` holds no button, one titled "OK" is shown. A button dismisses the dialog as an alert's does,
  /// and Escape, `Tab` and the scrim behave the same.
  ///
  /// `actions` holds `Button` views titled by one `Text`, one by one or in a `ForEach`; `DialogCard` says how they are
  /// read.
  public func confirmationDialog<A: View, M: View>(
    _ title: String,
    isPresented: Binding<Bool>,
    titleVisibility: Visibility = .automatic,
    @ViewBuilder actions: () -> A,
    @ViewBuilder message: () -> M
  ) -> some View {
    modalDialog(
      title, kind: .confirmationDialog, isPresented: isPresented, titleVisibility: titleVisibility,
      hasData: true, actions: actions(), message: message())
  }

  /// Presents a confirmation dialog with a title and buttons alone, as `confirmationDialog(_:isPresented:titleVisibility:actions:message:)`
  /// shows one whose message is empty.
  public func confirmationDialog<A: View>(
    _ title: String,
    isPresented: Binding<Bool>,
    titleVisibility: Visibility = .automatic,
    @ViewBuilder actions: () -> A
  ) -> some View {
    confirmationDialog(
      title, isPresented: isPresented, titleVisibility: titleVisibility, actions: actions,
      message: { EmptyView() })
  }

  /// Presents a confirmation dialog about `data` while `isPresented` is true and `data` is not nil, as
  /// `confirmationDialog(_:isPresented:titleVisibility:actions:message:)` lays it out, with `actions` and `message`
  /// built from `data`. Where `data` is nil nothing is presented and neither is built, and `isPresented` is set to false
  /// at once, as the alert presenting data does.
  public func confirmationDialog<A: View, M: View, T>(
    _ title: String,
    isPresented: Binding<Bool>,
    titleVisibility: Visibility = .automatic,
    presenting data: T?,
    @ViewBuilder actions: (T) -> A,
    @ViewBuilder message: (T) -> M
  ) -> some View {
    modalDialog(
      title, kind: .confirmationDialog, isPresented: isPresented, titleVisibility: titleVisibility,
      hasData: data != nil, actions: data.map(actions), message: data.map(message)
    )
    .dialogFlagFallsWithoutData(hasData: data != nil, isPresented: isPresented)
  }

  /// Presents a confirmation dialog about `data` with a title and buttons alone, as
  /// `confirmationDialog(_:isPresented:titleVisibility:presenting:actions:message:)` shows one whose message is empty.
  public func confirmationDialog<A: View, T>(
    _ title: String,
    isPresented: Binding<Bool>,
    titleVisibility: Visibility = .automatic,
    presenting data: T?,
    @ViewBuilder actions: (T) -> A
  ) -> some View {
    modalDialog(
      title, kind: .confirmationDialog, isPresented: isPresented, titleVisibility: titleVisibility,
      hasData: data != nil, actions: data.map(actions), message: EmptyView()
    )
    .dialogFlagFallsWithoutData(hasData: data != nil, isPresented: isPresented)
  }

  /// The one every `.alert` and `.confirmationDialog` overload is made of: a `.sheet` presenting the `DialogCard` while
  /// `isPresented` is true and `hasData` says there is data to show it for, which a `presenting data:` overload has not
  /// where `data` is nil. A dismissal of the sheet sets `isPresented` to false.
  func modalDialog<Actions: View, Message: View>(
    _ title: String,
    kind: DialogKind,
    isPresented: Binding<Bool>,
    titleVisibility: Visibility,
    hasData: Bool,
    actions: Actions,
    message: Message
  ) -> some View {
    sheet(
      isPresented: Binding(
        get: { hasData && isPresented.wrappedValue },
        set: { isPresented.wrappedValue = $0 }
      )
    ) {
      DialogCard(
        kind: kind, title: title, titleVisibility: titleVisibility, actions: actions,
        message: message)
    }
  }

  /// For a dialog presenting data: sets `isPresented` to false whenever the dialog has no data while the flag is up,
  /// which is watched from the flag and the data together, as the view is built, and settled once the graph has laid
  /// the change out. The sheet of a dialog without data shows nothing while leaving the flag as it was set, and a
  /// flag left up that way shows the dialog unasked when data comes later; the flag falls instead, and is raised
  /// again to show it.
  private func dialogFlagFallsWithoutData(hasData: Bool, isPresented: Binding<Bool>) -> some View {
    let isUpWithoutData = !hasData && isPresented.wrappedValue
    return onChange(of: isUpWithoutData, initial: true) { _, isUpWithoutData in
      if isUpWithoutData {
        isPresented.wrappedValue = false
      }
    }
  }
}
