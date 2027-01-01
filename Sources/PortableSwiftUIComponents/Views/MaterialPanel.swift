public import PortableSwiftUI

/// A container that draws a macOS 15 Sequoia translucent `SequoiaMaterialSurface` behind its content.
@MainActor
public struct MaterialPanel<Content: View>: View {
  public var role: SequoiaMaterialRole
  public var cornerRadius: Double?
  public var hasShadow: Bool
  public var content: Content

  public init(
    _ role: SequoiaMaterialRole = .popover,
    cornerRadius: Double? = nil,
    hasShadow: Bool = true,
    @ViewBuilder content: () -> Content
  ) {
    self.role = role
    self.cornerRadius = cornerRadius
    self.hasShadow = hasShadow
    self.content = content()
  }

  public var body: some View {
    content
      .background {
        MaterialPanelBackground(
          role: role,
          cornerRadius: cornerRadius,
          hasShadow: hasShadow)
      }
  }
}

/// Draws a macOS 15 Sequoia `SequoiaMaterialSurface` over its frame, behind what it is placed under: the background
/// of a `MaterialPanel`, and the chrome of the sidebar column of a `NavigationSplitView`. It fills what it is
/// proposed, and is an accessibility group named for the material's role.
@MainActor
struct MaterialPanelBackground: CustomPrimitiveView {
  let role: SequoiaMaterialRole
  let cornerRadius: Double?
  let hasShadow: Bool

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    let size = proposal.replacingUnspecifiedDimensions(by: Size(width: 0, height: 0))
    return Size(width: max(0, size.width), height: max(0, size.height))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    SequoiaMaterialSurface().drawOps(
      role: role,
      frame: frame,
      cornerRadius: cornerRadius,
      showsShadow: hasShadow,
      theme: resolvedSequoiaTheme(in: environment))
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: role.rawValue, value: nil, bounds: frame, actions: [])
  }
}
