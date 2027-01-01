public enum AccessibilityRole: String, CaseIterable, Sendable {
  case window
  case group
  case staticText
  case button
  case textField
}

public enum AccessibilityAction: String, CaseIterable, Sendable {
  case press
  case focus
  case setValue
}

/// What an element on the screen is, for a screen reader and for a test or an agent that finds an element by it.
public struct AccessibilityInfo: Hashable, Sendable {
  public var role: AccessibilityRole
  public var label: String
  public var value: String?
  /// In points of the window.
  public var bounds: Rect
  public var actions: Set<AccessibilityAction>

  public init(
    role: AccessibilityRole, label: String, value: String? = nil, bounds: Rect,
    actions: Set<AccessibilityAction> = []
  ) {
    self.role = role
    self.label = label
    self.value = value
    self.bounds = bounds
    self.actions = actions
  }
}
