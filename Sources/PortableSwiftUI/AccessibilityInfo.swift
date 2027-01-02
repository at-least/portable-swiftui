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

/// What an element is to a screen reader beyond its role, as `accessibilityAddTraits(_:)` says of it: a header the
/// reader can jump to, a selected row, a link, or an element whose value changes often.
public struct AccessibilityTraits: OptionSet, Hashable, Sendable {
  public let rawValue: UInt16

  public init(rawValue: UInt16) {
    self.rawValue = rawValue
  }

  public static let isButton = AccessibilityTraits(rawValue: 1 << 0)
  public static let isHeader = AccessibilityTraits(rawValue: 1 << 1)
  public static let isSelected = AccessibilityTraits(rawValue: 1 << 2)
  public static let isStaticText = AccessibilityTraits(rawValue: 1 << 3)
  public static let isLink = AccessibilityTraits(rawValue: 1 << 4)
  public static let isImage = AccessibilityTraits(rawValue: 1 << 5)
  public static let isSearchField = AccessibilityTraits(rawValue: 1 << 6)
  public static let isToggle = AccessibilityTraits(rawValue: 1 << 7)
  public static let updatesFrequently = AccessibilityTraits(rawValue: 1 << 8)
}

/// What `accessibilityElement(children:)` makes of what is inside the view, for a screen reader.
public enum AccessibilityChildBehavior: Hashable, Sendable {
  /// One element for the view alone: what is inside is nothing to the reader.
  case ignore
  /// One element for the view, named by the labels of what is inside joined with a comma, where the view has no label
  /// of its own: what is inside is nothing else to the reader.
  case combine
  /// One element for the view holding what is inside as its children.
  case contain
}

/// What an element on the screen is, for a screen reader and for a test or an agent that finds an element by it.
public struct AccessibilityInfo: Hashable, Sendable {
  public var role: AccessibilityRole
  public var label: String
  public var value: String?
  /// In points of the window.
  public var bounds: Rect
  public var actions: Set<AccessibilityAction>
  /// What `accessibilityIdentifier(_:)` named the element, for a test or an agent to find it by.
  public var identifier: String?
  /// A sentence a screen reader says after the label, as `accessibilityHint(_:)` gave it.
  public var hint: String?
  public var traits: AccessibilityTraits
  /// The names of the actions `accessibilityAction(named:_:)` gave the element, the innermost first.
  public var customActions: [String]

  public init(
    role: AccessibilityRole,
    label: String,
    value: String? = nil,
    bounds: Rect,
    actions: Set<AccessibilityAction> = [],
    identifier: String? = nil,
    hint: String? = nil,
    traits: AccessibilityTraits = [],
    customActions: [String] = []
  ) {
    self.role = role
    self.label = label
    self.value = value
    self.bounds = bounds
    self.actions = actions
    self.identifier = identifier
    self.hint = hint
    self.traits = traits
    self.customActions = customActions
  }
}
