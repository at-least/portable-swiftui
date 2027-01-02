public import PortableSwiftUI

/// The modifier behind `.contextMenu`: the content with `onSecondaryClick` around it, which opens the entries of
/// `menuItems` where the secondary pointer button is pressed, as a popover of the content's bounds. The surface, the
/// list, the highlight, the keys and the ways the menu closes are `Menu`'s.
@MainActor
struct ContextMenuModifier<MenuItems: View>: ViewModifier {
  var menuItems: MenuItems

  @State private var isPresented = false
  @State private var highlightedIndex: Int?

  func body(content: Content) -> some View {
    content
      .onSecondaryClick { _ in
        highlightedIndex = nil
        isPresented = true
      }
      .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
        MenuList(
          entries: MenuContentReader.entries(of: menuItems),
          highlightedIndex: $highlightedIndex,
          isPresented: $isPresented
        )
      }
  }
}

extension View {
  /// Shows the entries of `menuItems` as a menu where the secondary pointer button is pressed over this view:
  /// `PresentationMetrics.popoverSpacing` below it and centered on it, or above it where it would leave the surface,
  /// and moved inside the surface's edges, `PresentationMetrics.surfaceInset` from them. The menu is read as `Menu`
  /// reads its content and is the same surface and `MenuList`, with the same highlight, keys, and dismissal by a
  /// press outside it or by Escape; it opens with nothing highlighted, and `Tab` moves the keyboard focus into it.
  ///
  /// The press reaches this view wherever a control inside takes it as its own: a `Button`, a text field or a view
  /// with `.onTapGesture` inside still opens the menu, and the view is pressed where it is drawn, under an `.offset`
  /// or a `.scaleEffect` inside this modifier; the menu itself is placed by the view's laid-out bounds, which such a
  /// modifier around this one moves with the view. The modifier adds no accessibility node of its own.
  public func contextMenu<MenuItems: View>(
    @ViewBuilder menuItems: () -> MenuItems
  ) -> some View {
    modifier(ContextMenuModifier(menuItems: menuItems()))
  }
}
