public import PortableSwiftUI

/// The modifier behind `.contextMenu`: the content with a `ContextMenuCatcher` behind it, which opens the entries of
/// `menuItems` where the secondary pointer button is pressed, as a `MenuSurface` popover at that point of the content.
/// The surface, the list, the highlight, the keys and the ways the menu closes are `Menu`'s.
@MainActor
struct ContextMenuModifier<MenuItems: View>: ViewModifier {
  var menuItems: MenuItems

  @State private var isPresented = false
  @State private var highlightedIndex: Int?
  @State private var anchorPoint = UnitPoint.zero

  func body(content: Content) -> some View {
    content
      .background {
        ContextMenuCatcher(
          isPresented: $isPresented,
          highlightedIndex: $highlightedIndex,
          anchorPoint: $anchorPoint
        )
      }
      .popover(isPresented: $isPresented, attachmentAnchor: .point(anchorPoint), arrowEdge: .top) {
        MenuSurface {
          MenuList(
            entries: MenuContentReader.entries(of: menuItems),
            highlightedIndex: $highlightedIndex,
            isPresented: $isPresented
          )
        }
      }
  }
}

extension View {
  /// Shows the entries of `menuItems` as a menu where the secondary pointer button is pressed over this view: centered
  /// on the pointer and `PresentationMetrics.popoverSpacing` below it, or above it where it would leave the surface,
  /// and moved inside the surface's edges, `PresentationMetrics.surfaceInset` from them. The menu is read as `Menu`
  /// reads its content and is the same `MenuSurface` and `MenuList`, with the same highlight, keys, and dismissal by a
  /// press outside it or by Escape; it opens with nothing highlighted, and `Tab` moves the keyboard focus into it.
  ///
  /// The press reaches this view where nothing over it takes presses itself: a `Button`, a view with `.onTapGesture` or
  /// a text field inside takes the press as its own, and the menu does not open, as the hit-testing of `ViewGraph`
  /// delivers a press to the front-most control alone.
  public func contextMenu<MenuItems: View>(
    @ViewBuilder menuItems: () -> MenuItems
  ) -> some View {
    modifier(ContextMenuModifier(menuItems: menuItems()))
  }
}

/// Behind the content of a `.contextMenu`, as wide and tall as it: a secondary press anywhere on it opens the menu at
/// the pointer, and a primary press does nothing. It draws nothing and is a group without a name to a screen reader.
@MainActor
struct ContextMenuCatcher: CustomPrimitiveView {
  var isPresented: Binding<Bool>
  var highlightedIndex: Binding<Int?>
  var anchorPoint: Binding<UnitPoint>

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    []
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "", value: nil, bounds: frame, actions: [])
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    guard case .pressed(_, .secondary, let position, _) = action else { return }
    anchorPoint.wrappedValue = UnitPoint(
      x: frame.width > 0 ? (position.x - frame.x) / frame.width : 0.5,
      y: frame.height > 0 ? (position.y - frame.y) / frame.height : 0.5)
    highlightedIndex.wrappedValue = nil
    isPresented.wrappedValue = true
  }
}
