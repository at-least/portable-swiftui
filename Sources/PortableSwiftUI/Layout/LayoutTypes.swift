/// A size proposal sent from a parent layout to a child during measurement.
///
/// A `nil` dimension means the parent leaves that axis unspecified, asking the child for its ideal size.
/// A `.infinity` dimension asks for the child's maximum size; `0` asks for its minimum size.
public struct ProposedViewSize: Hashable, Sendable {
  public var width: Double?
  public var height: Double?

  public init(width: Double?, height: Double?) {
    self.width = width
    self.height = height
  }

  public init(_ size: Size) {
    self.width = size.width
    self.height = size.height
  }

  public static let zero = ProposedViewSize(width: 0, height: 0)
  public static let infinity = ProposedViewSize(width: .infinity, height: .infinity)
  public static let unspecified = ProposedViewSize(width: nil, height: nil)

  /// Replaces any `nil` (or NaN) dimension with the corresponding dimension from `size`.
  public func replacingUnspecifiedDimensions(
    by size: Size = Size(width: 10, height: 10)
  ) -> Size {
    let resolvedWidth = width.flatMap { $0.isNaN ? nil : $0 } ?? size.width
    let resolvedHeight = height.flatMap { $0.isNaN ? nil : $0 } ?? size.height
    return Size(width: resolvedWidth, height: resolvedHeight)
  }
}

/// Identifies a custom alignment guide and supplies its default offset within a view's dimensions.
public protocol AlignmentID: Sendable {
  static func defaultValue(in context: ViewDimensions) -> Double
}

private enum LeadingAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { 0 }
}

private enum HorizontalCenterAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { context.width / 2 }
}

private enum TrailingAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { context.width }
}

private enum TopAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { 0 }
}

private enum VerticalCenterAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { context.height / 2 }
}

private enum BottomAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { context.height }
}

private enum FirstTextBaselineAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { context.height }
}

private enum LastTextBaselineAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Double { context.height }
}

/// An alignment position along the horizontal axis.
public struct HorizontalAlignment: Hashable, Sendable {
  private let id: ObjectIdentifier
  private let computeDefault: @Sendable (ViewDimensions) -> Double

  public init<ID: AlignmentID>(_ id: ID.Type) {
    self.id = ObjectIdentifier(id)
    self.computeDefault = { ID.defaultValue(in: $0) }
  }

  public static let leading = HorizontalAlignment(LeadingAlignmentID.self)
  public static let center = HorizontalAlignment(HorizontalCenterAlignmentID.self)
  public static let trailing = HorizontalAlignment(TrailingAlignmentID.self)

  public func defaultValue(in dimensions: ViewDimensions) -> Double {
    computeDefault(dimensions)
  }

  public static func == (lhs: HorizontalAlignment, rhs: HorizontalAlignment) -> Bool {
    lhs.id == rhs.id
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(id)
  }
}

/// An alignment position along the vertical axis.
public struct VerticalAlignment: Hashable, Sendable {
  private let id: ObjectIdentifier
  private let computeDefault: @Sendable (ViewDimensions) -> Double

  public init<ID: AlignmentID>(_ id: ID.Type) {
    self.id = ObjectIdentifier(id)
    self.computeDefault = { ID.defaultValue(in: $0) }
  }

  public static let top = VerticalAlignment(TopAlignmentID.self)
  public static let center = VerticalAlignment(VerticalCenterAlignmentID.self)
  public static let bottom = VerticalAlignment(BottomAlignmentID.self)
  public static let firstTextBaseline = VerticalAlignment(FirstTextBaselineAlignmentID.self)
  public static let lastTextBaseline = VerticalAlignment(LastTextBaselineAlignmentID.self)

  public func defaultValue(in dimensions: ViewDimensions) -> Double {
    computeDefault(dimensions)
  }

  public static func == (lhs: VerticalAlignment, rhs: VerticalAlignment) -> Bool {
    lhs.id == rhs.id
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(id)
  }
}

/// An alignment in both axes.
public struct Alignment: Hashable, Sendable {
  public var horizontal: HorizontalAlignment
  public var vertical: VerticalAlignment

  public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public static let topLeading = Alignment(horizontal: .leading, vertical: .top)
  public static let top = Alignment(horizontal: .center, vertical: .top)
  public static let topTrailing = Alignment(horizontal: .trailing, vertical: .top)
  public static let leading = Alignment(horizontal: .leading, vertical: .center)
  public static let center = Alignment(horizontal: .center, vertical: .center)
  public static let trailing = Alignment(horizontal: .trailing, vertical: .center)
  public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom)
  public static let bottom = Alignment(horizontal: .center, vertical: .bottom)
  public static let bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)

  public static let leadingFirstTextBaseline = Alignment(
    horizontal: .leading, vertical: .firstTextBaseline)
  public static let centerFirstTextBaseline = Alignment(
    horizontal: .center, vertical: .firstTextBaseline)
  public static let trailingFirstTextBaseline = Alignment(
    horizontal: .trailing, vertical: .firstTextBaseline)
  public static let leadingLastTextBaseline = Alignment(
    horizontal: .leading, vertical: .lastTextBaseline)
  public static let centerLastTextBaseline = Alignment(
    horizontal: .center, vertical: .lastTextBaseline)
  public static let trailingLastTextBaseline = Alignment(
    horizontal: .trailing, vertical: .lastTextBaseline)
}

/// An enumeration of the four edges of a rectangle.
public enum Edge: Int8, CaseIterable, Hashable, Sendable {
  case top = 1
  case leading = 2
  case bottom = 4
  case trailing = 8

  /// A set of edges represented as a bitmask option set.
  public struct Set: OptionSet, Hashable, Sendable {
    public let rawValue: Int8

    public init(rawValue: Int8) {
      self.rawValue = rawValue
    }

    public init(_ edge: Edge) {
      self.rawValue = edge.rawValue
    }

    public static let top = Edge.Set(rawValue: Edge.top.rawValue)
    public static let leading = Edge.Set(rawValue: Edge.leading.rawValue)
    public static let bottom = Edge.Set(rawValue: Edge.bottom.rawValue)
    public static let trailing = Edge.Set(rawValue: Edge.trailing.rawValue)
    public static let horizontal: Edge.Set = [.leading, .trailing]
    public static let vertical: Edge.Set = [.top, .bottom]
    public static let all: Edge.Set = [.top, .leading, .bottom, .trailing]
  }
}

/// The inset distances for the sides of a rectangle, in points.
public struct EdgeInsets: Hashable, Sendable {
  public var top: Double
  public var leading: Double
  public var bottom: Double
  public var trailing: Double

  public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
    self.top = top
    self.leading = leading
    self.bottom = bottom
    self.trailing = trailing
  }

  public static let zero = EdgeInsets()

  public var horizontal: Double { leading + trailing }
  public var vertical: Double { top + bottom }
}

/// A normalized point in a view's coordinate space, where `(0, 0)` is top-leading and `(1, 1)` is bottom-trailing.
public struct UnitPoint: Hashable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double = 0, y: Double = 0) {
    self.x = x
    self.y = y
  }

  public static let zero = UnitPoint(x: 0, y: 0)
  public static let center = UnitPoint(x: 0.5, y: 0.5)
  public static let leading = UnitPoint(x: 0, y: 0.5)
  public static let trailing = UnitPoint(x: 1, y: 0.5)
  public static let top = UnitPoint(x: 0.5, y: 0)
  public static let bottom = UnitPoint(x: 0.5, y: 1)
  public static let topLeading = UnitPoint(x: 0, y: 0)
  public static let topTrailing = UnitPoint(x: 1, y: 0)
  public static let bottomLeading = UnitPoint(x: 0, y: 1)
  public static let bottomTrailing = UnitPoint(x: 1, y: 1)
}

/// The horizontal or vertical dimension in a 2D coordinate system.
public enum Axis: Int8, CaseIterable, Hashable, Sendable {
  case horizontal = 1
  case vertical = 2

  /// A set of axes represented as a bitmask option set.
  public struct Set: OptionSet, Hashable, Sendable {
    public let rawValue: Int8

    public init(rawValue: Int8) {
      self.rawValue = rawValue
    }

    public init(_ axis: Axis) {
      self.rawValue = axis.rawValue
    }

    public static let horizontal = Axis.Set(rawValue: Axis.horizontal.rawValue)
    public static let vertical = Axis.Set(rawValue: Axis.vertical.rawValue)
    public static let all: Axis.Set = [.horizontal, .vertical]
  }
}

/// A view's measured size and its alignment guides.
public struct ViewDimensions: Hashable, Sendable {
  public let width: Double
  public let height: Double
  private let explicitHorizontal: [HorizontalAlignment: Double]
  private let explicitVertical: [VerticalAlignment: Double]

  public init(
    width: Double,
    height: Double,
    explicitHorizontal: [HorizontalAlignment: Double] = [:],
    explicitVertical: [VerticalAlignment: Double] = [:]
  ) {
    self.width = width
    self.height = height
    self.explicitHorizontal = explicitHorizontal
    self.explicitVertical = explicitVertical
  }

  public init(
    size: Size,
    explicitHorizontal: [HorizontalAlignment: Double] = [:],
    explicitVertical: [VerticalAlignment: Double] = [:]
  ) {
    self.init(
      width: size.width,
      height: size.height,
      explicitHorizontal: explicitHorizontal,
      explicitVertical: explicitVertical
    )
  }

  public var size: Size { Size(width: width, height: height) }

  public subscript(guide: HorizontalAlignment) -> Double {
    explicitHorizontal[guide] ?? guide.defaultValue(in: self)
  }

  public subscript(guide: VerticalAlignment) -> Double {
    explicitVertical[guide] ?? guide.defaultValue(in: self)
  }

  public subscript(explicit guide: HorizontalAlignment) -> Double? {
    explicitHorizontal[guide]
  }

  public subscript(explicit guide: VerticalAlignment) -> Double? {
    explicitVertical[guide]
  }
}
