public import PortableSwiftUI

/// The modifier behind `.contextMenu`: the content with `onSecondaryClickWithLocalPoint` around it, which opens the
/// entries of `menuItems` where the secondary pointer button is pressed in the view's own space, as a popover of a
/// rectangle of no size at that place. The surface, the list, the highlight, the keys and the ways the menu closes are
/// `Menu`'s.
@MainActor
struct ContextMenuModifier<MenuItems: View>: ViewModifier {
  var menuItems: MenuItems

  @State private var isPresented = false
  @State private var highlightedIndex: Int?
  /// Where the secondary button was pressed in the view's own space, from the origin of its frame, which the menu is
  /// anchored to; the origin before any press, as nothing is presented then.
  @State private var pressedPoint = Point(x: 0, y: 0)

  func body(content: Content) -> some View {
    content
      .onSecondaryClickWithLocalPoint { _, localPoint in
        highlightedIndex = nil
        pressedPoint = localPoint
        isPresented = true
      }
      .popover(
        isPresented: $isPresented,
        attachmentAnchor: .rect(
          .rect(Rect(x: pressedPoint.x, y: pressedPoint.y, width: 0, height: 0))),
        arrowEdge: .top
      ) {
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
  /// `PresentationMetrics.popoverSpacing` below the press and centered on it, above it where it would leave the
  /// surface below, and moved inside the surface's edges, `PresentationMetrics.surfaceInset` from them. The menu is
  /// read as `Menu` reads its content and is the same surface and `MenuList`, with the same highlight, keys, and
  /// dismissal by a press outside it or by Escape; it opens with nothing highlighted, and `Tab` moves the keyboard
  /// focus into it.
  ///
  /// The press reaches this view wherever a control inside takes it as its own: a `Button`, a text field or a view
  /// with `.onTapGesture` inside still opens the menu, and the view is pressed where it is drawn, under an `.offset`
  /// or a `.scaleEffect` inside this modifier. The menu is anchored at the place of the press in the view's own space,
  /// which a modifier around this one moves with the view; one inside this modifier leaves the anchor where that
  /// place of the view is laid out, as a popover presentation places its anchor by the laid-out frame of the view it
  /// is attached to. The modifier adds no accessibility node of its own.
  public func contextMenu<MenuItems: View>(
    @ViewBuilder menuItems: () -> MenuItems
  ) -> some View {
    modifier(ContextMenuModifier(menuItems: menuItems()))
  }
}
