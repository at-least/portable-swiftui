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
  /// Between two buttons, in the row of an alert or the column of a confirmation dialog.
  static let buttonSpacing: Double = 8
  /// How wide an alert's card is.
  static let alertWidth: Double = 260
  /// How wide a confirmation dialog's card is.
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
/// presents it: the `.popover` material of `SequoiaMaterialSurface` as a squircle of `sequoiaPresentationCornerRadius`
/// casting its shadow, `DialogMetrics.padding` around the title in 13 pt bold and the message in 11 pt in
/// `SequoiaColors.labelSecondary`, both centered and `DialogMetrics.textSpacing` apart, and the buttons
/// `DialogMetrics.actionSpacing` under them. An alert's buttons lie in a row at the trailing edge and a confirmation
/// dialog's in a column; the title of a confirmation dialog is shown as its `titleVisibility` says.
///
/// `actions` is read by `MenuContentReader`, as the content of a `Menu` is: a `Button` titled by one `Text` is a
/// button, keeping its role and its `.disabled(_:)`, and a `Group`, an `if`, an optional, a `TupleView` and the modifiers
/// around them are looked through; a `Text` is a button that cannot be pressed, as it is in a menu, and a `Divider` is
/// refused, as the actions of a dialog hold buttons alone. Where there is no button, one titled "OK" is shown, prominent.
/// Picking a button, by a click or by Space or Return on it, dismisses the dialog through `EnvironmentValues.dismiss`
/// and then runs the button's action. Escape, the focus trap and a press on the scrim are the sheet's.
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
    MaterialPanel(.popover, cornerRadius: sequoiaPresentationCornerRadius, hasShadow: true) {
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
      .frame(width: kind.width)
    }
  }

  /// The buttons of `actions` as `kind` lays them out, in a row at the trailing edge or in a column, the one "OK"
  /// button where there are none among them as any other.
  @ViewBuilder
  private var buttons: some View {
    switch kind {
    case .alert:
      HStack(spacing: DialogMetrics.buttonSpacing) {
        Spacer(minLength: 0)
        buttonItems
      }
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

/// Whether `view` lays something out: `EmptyView`, and an optional that is `nil` or holds an `EmptyView`, to which the
/// graph gives no layout node, lay nothing out, and every other view does. They are what the dialog modifiers make where
/// there is no message, and what `@ViewBuilder` makes of an `if` that holds no view.
private func laysOutContent(_ view: any View) -> Bool {
  if view is EmptyView {
    return false
  }
  let mirror = Mirror(reflecting: view)
  guard mirror.displayStyle == .optional else { return true }
  guard let wrapped = mirror.children.first?.value else { return false }
  return !(wrapped is EmptyView)
}

// MARK: - Modifiers

extension View {
  /// Presents an alert while `isPresented` is true: a modal card `DialogMetrics.alertWidth` wide, centered on the
  /// window over the scrim of a `.sheet`, holding `title` in 13 pt bold, `message` under it in 11 pt, and the buttons of
  /// `actions` in a row at the card's trailing edge; where `actions` holds no button, one titled "OK" is shown. Picking
  /// a button dismisses the alert, which sets `isPresented` to false, and runs the button's action; Escape dismisses it
  /// too, `Tab` moves the focus among its buttons alone, and a press on the scrim reaches nothing behind it.
  ///
  /// `actions` holds `Button` views titled by one `Text`; `DialogCard` says how they are read.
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
  /// lays it out, with `actions` and `message` built from `data`. Where `data` is nil nothing is presented, though
  /// `isPresented` is true, and neither is built.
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
      actions: data.map(actions), message: data.map(message))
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
      actions: data.map(actions), message: EmptyView())
  }

  /// Presents a confirmation dialog while `isPresented` is true: a modal card `DialogMetrics.confirmationDialogWidth`
  /// wide, centered on the window over the scrim of a `.sheet`, holding `title` as `titleVisibility` says (`.automatic`
  /// shows it on desktop macOS), `message` under it in 11 pt, and the buttons of `actions` in a column, the first at the
  /// top; where `actions` holds no button, one titled "OK" is shown. A button dismisses the dialog as an alert's does,
  /// and Escape, `Tab` and the scrim behave the same.
  ///
  /// `actions` holds `Button` views titled by one `Text`; `DialogCard` says how they are read.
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
  /// built from `data`. Where `data` is nil nothing is presented, though `isPresented` is true, and neither is built.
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
      hasData: data != nil, actions: data.map(actions), message: data.map(message))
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
      hasData: data != nil, actions: data.map(actions), message: EmptyView())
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
}
