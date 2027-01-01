import Foundation
import Observation
public import PortableSwiftUI

// MARK: - Path

/// One entry of a `NavigationPath`: the value a `NavigationLink(value:)` pushed, kept with its concrete type, by which
/// a `.navigationDestination(for:)` resolves it. The entry is `Sendable` as the value it holds is: `AnyHashable` takes
/// any `Hashable` and says nothing of `Sendable`.
struct NavigationPathElement: Hashable, Sendable {
  let value: any Hashable & Sendable

  init<V: Hashable & Sendable>(_ value: V) {
    self.value = value
  }

  static func == (lhs: NavigationPathElement, rhs: NavigationPathElement) -> Bool {
    AnyHashable(lhs.value) == AnyHashable(rhs.value)
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(AnyHashable(value))
  }

  /// The concrete type of the value: what a `.navigationDestination(for:)` is registered for.
  var valueType: Any.Type { type(of: value) }
}

/// The entries a `NavigationStack` shows a page for, in the order they were pushed: a `NavigationLink(value:)` appends
/// to the path of its stack and the stack's back button removes the last entry. Two paths are equal whose entries are
/// equal, each to one of the same type.
///
/// A stack that manages its own path keeps one; a stack given a `Binding<NavigationPath>` pushes to and pops from the
/// bound one. The entries keep their types, so a `.navigationDestination(for:)` resolves each by the type of its value.
public struct NavigationPath: Equatable, Sendable {
  var elements: [NavigationPathElement]

  public init() {
    elements = []
  }

  /// A path of `elements`, in their order.
  public init<S: Sequence>(_ elements: S) where S.Element: Hashable & Sendable {
    self.elements = elements.map { NavigationPathElement($0) }
  }

  /// How many entries the path holds.
  public var count: Int { elements.count }

  /// Whether the path holds no entry.
  public var isEmpty: Bool { elements.isEmpty }

  /// Appends `value` to the path.
  public mutating func append<V: Hashable & Sendable>(_ value: V) {
    elements.append(NavigationPathElement(value))
  }

  /// Removes the last `k` entries of the path.
  ///
  /// The process stops where `k` is negative or above `count`, as `Array.removeLast(_:)` does, saying so.
  public mutating func removeLast(_ k: Int = 1) {
    guard k >= 0, k <= elements.count else {
      fatalError(
        "PortableSwiftUI: NavigationPath.removeLast(\(k)) asked for \(k) entries of a path of \(elements.count); "
          + "pass a count from 0 to the path's count, or append to the path first.")
    }
    elements.removeLast(k)
  }

  /// Appends `element`, an entry made already.
  mutating func append(_ element: NavigationPathElement) {
    elements.append(element)
  }

  /// The entry on top of the path, which the stack shows as its page; `nil` for an empty path.
  var last: NavigationPathElement? { elements.last }
}

// MARK: - What the stack reaches its views by

/// The stack a view is in, as `NavigationStack` sets it in the environment of its content: the coordinator a
/// `NavigationLink(value:)` pushes to, the path of the stack, the level of the view (0 in the root page, one more in
/// each page a destination shows), and the page the view is shown as, whose title `.navigationTitle(_:)` sets.
///
/// A site answers for the last entry of its type from the view's level on, and the destination it shows is one level
/// past that entry: a destination pushed from inside a page of another type shows inside that page, the site of the
/// root shows every page of its type, and a site nested in a destination for the same type never answers, as the
/// entries it would answer for are the one the site around it shows. `NavigationStack` says it.
///
/// The stack writes a new context each time its path changes, and what differs in it makes the views inside
/// re-evaluate: the coordinator and the page by identity, the rest by value.
struct NavigationStackContext: Equatable, Sendable {
  let coordinator: NavigationStackCoordinator
  let path: NavigationPath
  let level: Int
  let page: NavigationPageInfo

  /// The last entry of the path from the view's level on whose value is a `Destination`, with its index in the
  /// path; `nil` where the view shows its own content.
  func presented<Destination: Hashable & Sendable>(as type: Destination.Type)
    -> (value: Destination, index: Int)?
  {
    for index in stride(from: path.elements.count - 1, through: level, by: -1) {
      if let value = path.elements[index].value as? Destination {
        return (value, index)
      }
    }
    return nil
  }

  /// The context of the page a destination shows for the entry at `index` of the path: the level past that entry,
  /// where the sites inside the destination answer for the entries after it, and the page of the entry.
  @MainActor
  func showing(entryIndex index: Int) -> NavigationStackContext {
    NavigationStackContext(
      coordinator: coordinator,
      path: path,
      level: index + 1,
      page: coordinator.pages.info(at: index + 1, value: path.elements[index]))
  }

  static func == (lhs: NavigationStackContext, rhs: NavigationStackContext) -> Bool {
    lhs.coordinator === rhs.coordinator && lhs.path == rhs.path && lhs.level == rhs.level
      && lhs.page === rhs.page
  }
}

@MainActor
private struct NavigationStackContextKey: EnvironmentKey {
  static let defaultValue: NavigationStackContext? = nil
}

extension EnvironmentValues {
  /// The stack the view is in; `nil` outside any `NavigationStack`.
  var navigationStackContext: NavigationStackContext? {
    get { self[NavigationStackContextKey.self] }
    set { self[NavigationStackContextKey.self] = newValue }
  }
}

/// What the modifiers on a page of a `NavigationStack` set on it as they are evaluated: its title and its subtitle,
/// which the stack's bar draws and reads at the time it measures and draws itself, after every view of the pass has
/// been evaluated. Where two modifiers of a page set the title, the one applied innermost, evaluated last, wins.
@MainActor
final class NavigationPageInfo {
  var title: String?
  var subtitle: String?

  /// Whether the page sets a title or a subtitle that is not empty.
  var hasText: Bool {
    !(title ?? "").isEmpty || !(subtitle ?? "").isEmpty
  }
}

/// The page key: the page's index, 0 for the root page and one more for each entry of the path, and the entry
/// pushed to it (`nil` for the root page).
private struct NavigationPageKey: Hashable {
  let index: Int
  let value: NavigationPathElement?
}

/// The pages of one `NavigationStack`, one `NavigationPageInfo` per entry of its path and one for the root, kept
/// while the entry is in the path: a page that is shown again finds what its modifiers set on it, and a page shown
/// for another entry than before starts with nothing set.
@MainActor
final class NavigationPages {
  private var infos: [NavigationPageKey: NavigationPageInfo] = [:]

  /// The page at `index`: the root page for 0, else the page of the entry pushed to it.
  func info(at index: Int, value: NavigationPathElement?) -> NavigationPageInfo {
    let key = NavigationPageKey(index: index, value: value)
    if let info = infos[key] { return info }
    let info = NavigationPageInfo()
    infos[key] = info
    return info
  }

  /// Keeps the pages of the entries of `path` and the root's, and drops the rest.
  func retain(_ path: NavigationPath) {
    var keys: Set<NavigationPageKey> = [NavigationPageKey(index: 0, value: nil)]
    for (index, element) in path.elements.enumerated() {
      keys.insert(NavigationPageKey(index: index + 1, value: element))
    }
    infos = infos.filter { keys.contains($0.key) }
  }
}

/// How the coordinator of a stack reaches the path it was given: a binding's, read and written whole.
@MainActor
struct NavigationPathAccess {
  var read: @MainActor () -> NavigationPath
  var write: @MainActor (NavigationPath) -> Void
}

/// What a `NavigationStack` owns for its views to reach it by: its path, the sites registered for a destination type,
/// and its pages. A `NavigationLink(value:)` pushes to the path and the back button pops from it; the stack's own
/// `body` reads the path under observation, so that a push or a pop makes the stack show the page on top.
@MainActor
final class NavigationStackCoordinator: Observable {
  private let observation = ObservationRegistrar()
  /// The path the stack was given; `nil` where the stack manages its own.
  private var access: NavigationPathAccess?
  /// The stack's own path, where it manages it.
  private var ownPath = NavigationPath()
  /// The sites registered for a destination type, by the identity of the type: what `hasDestination(for:)` answers.
  private var sites: [ObjectIdentifier: Set<UUID>] = [:]
  let pages = NavigationPages()

  init(access: NavigationPathAccess?) {
    self.access = access
  }

  /// The path of the stack: the one it was given, else its own. A read is observed, so that the view that read it is
  /// made to re-evaluate when the path changes.
  var path: NavigationPath {
    get {
      observation.access(self, keyPath: \.path)
      return access?.read() ?? ownPath
    }
    set {
      observation.withMutation(of: self, keyPath: \.path) {
        if let access {
          access.write(newValue)
        } else {
          ownPath = newValue
        }
      }
    }
  }

  /// Takes the access to the path the stack was given this time, `nil` where the stack manages its own, and returns
  /// the path: the stack's `body` calls it first, as the binding it was given may be another than the last time.
  func bind(_ access: NavigationPathAccess?) -> NavigationPath {
    self.access = access
    return path
  }

  /// The context of the root page of `path`: the pages of the entries of the path and the root's are kept, the rest
  /// dropped.
  func rootContext(for path: NavigationPath) -> NavigationStackContext {
    pages.retain(path)
    return NavigationStackContext(
      coordinator: self,
      path: path,
      level: 0,
      page: pages.info(at: 0, value: nil))
  }

  /// Registers the `.navigationDestination(for: type)` of `site` as answering for `type`.
  func register(site: UUID, for type: Any.Type) {
    sites[ObjectIdentifier(type), default: []].insert(site)
  }

  /// Forgets the site of `site` for `type`, as its view unmounts; the type is answered for while another site is.
  func unregister(site: UUID, for type: Any.Type) {
    let key = ObjectIdentifier(type)
    guard var registered = sites[key] else { return }
    registered.remove(site)
    if registered.isEmpty {
      sites.removeValue(forKey: key)
    } else {
      sites[key] = registered
    }
  }

  /// Whether a `.navigationDestination(for: type)` inside the stack is registered, which a `NavigationLink(value:)`
  /// of that type asks before pushing.
  func hasDestination(for type: Any.Type) -> Bool {
    sites[ObjectIdentifier(type)]?.isEmpty == false
  }
}

// MARK: - NavigationStack

/// A macOS 15 Sequoia navigation stack: a bar over the page on top of its `path`, the root view while the path is
/// empty and the destination of the top entry otherwise.
///
/// The bar is `38 pt` tall, filled with `SequoiaColors.windowBackground` over a `0.5 pt` hairline of
/// `SequoiaColors.separator`, and shows a back button labeled "Back" that pops the top entry, from the depth of one
/// entry on; the title the page sets with `.navigationTitle(_:)`, `13 pt` bold in the primary label color, and its
/// subtitle from `.navigationSubtitle(_:)`, `11 pt` in the secondary one, centered in the bar. The bar is not drawn
/// while the path is empty and the page sets neither a title nor a subtitle.
///
/// A `NavigationLink(value:)` inside the stack appends its value to the path, where a `.navigationDestination(for:)`
/// for the value's type is registered inside the stack; without one, or outside any stack, the link does nothing. A
/// destination is shown by the `.navigationDestination(for: destination:)` applied to the view it replaces: the
/// modifier shows `destination(value)` in place of the view it is applied to, for the last entry of its type in the
/// path from its level on, and the view again once the path has no such entry left, mounted anew, its `@State` made
/// over. A destination's own destinations answer for the entries pushed after the one it shows, so that a page of
/// another type pushed from inside it shows in its place inside it, and a page of the same type, pushed from
/// inside it too, is shown by the site closest to the root of the stack, as a site nested in a destination for
/// its own type answers for the entries after the one that destination shows, which are not the one on top. The
/// title and subtitle of a page are those its own modifiers set, as `NavigationPageInfo` says.
///
/// A stack that manages its own path keeps one; a stack given a `Binding<NavigationPath>` or a `Binding` to an array
/// pushes to and pops from the bound one, and a change made to it from outside is shown as made from inside.
@MainActor
public struct NavigationStack<Data, Root: View>: View {
  private let root: Root
  /// The path the stack was given; `nil` where it manages its own.
  private let pathAccess: NavigationPathAccess?
  /// The stack's coordinator: the one of the first of its values to mount, as `@State` keeps it.
  @State private var coordinator = NavigationStackCoordinator(access: nil)
  @Environment(\.self) private var environment

  /// Creates a stack that manages its own path, showing `root` until a link in it pushes a value.
  public init(@ViewBuilder root: () -> Root) where Data == NavigationPath {
    self.root = root()
    self.pathAccess = nil
  }

  /// Creates a stack that pushes to and pops from `path`, showing `root` while `path` is empty.
  public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root)
  where Data == NavigationPath {
    self.root = root()
    let access = NavigationPathAccess(
      read: { path.wrappedValue },
      write: { path.wrappedValue = $0 })
    self.pathAccess = access
    self._coordinator = State(wrappedValue: NavigationStackCoordinator(access: access))
  }

  /// Creates a stack that pushes to and pops from `path`, an array of one type of value, showing `root` while `path`
  /// is empty. A value of another type pushed onto it stops the process, saying which type it found and wanted.
  public init<Element: Hashable & Sendable>(
    path: Binding<[Element]>, @ViewBuilder root: () -> Root
  ) where Data == [Element] {
    self.root = root()
    let access = Self.typedAccess(to: path)
    self.pathAccess = access
    self._coordinator = State(wrappedValue: NavigationStackCoordinator(access: access))
  }

  /// The access to the array `path`: read as a `NavigationPath` of its values, and written whole, each entry of
  /// the new path a value of `Element`.
  private static func typedAccess<Element: Hashable & Sendable>(
    to path: Binding<[Element]>
  ) -> NavigationPathAccess {
    NavigationPathAccess(
      read: { NavigationPath(path.wrappedValue) },
      write: { newPath in
        var values: [Element] = []
        for element in newPath.elements {
          guard let value = element.value as? Element else {
            fatalError(
              "PortableSwiftUI: a value of type \(element.valueType) was pushed onto a NavigationStack(path:) of "
                + "[\(Element.self)]; push values of \(Element.self) onto that stack, or give it a "
                + "Binding<NavigationPath>.")
          }
          values.append(value)
        }
        path.wrappedValue = values
      })
  }

  public var body: some View {
    let path = coordinator.bind(pathAccess)
    let context = coordinator.rootContext(for: path)
    // The bar shows the page on top; the content is the root page's subtree, where the sites lead up to it.
    let topPage = coordinator.pages.info(at: path.count, value: path.last)
    LayoutModifierView(
      content: TupleView(
        NavigationBar(depth: path.count, page: topPage) { coordinator.path.removeLast() },
        root.environment(\.navigationStackContext, context)),
      layout: NavigationStackLayout())
  }
}

/// The layout of a `NavigationStack`, over two subviews: its bar and its page. The bar is as wide as the proposal and
/// as tall as it comes by its own subviews, `38 pt` or nothing; the page fills what is left, from under the bar to the
/// bottom of the proposal. Where a dimension of the proposal is left unspecified, the layout is as wide as the wider
/// of the two and as tall as both.
struct NavigationStackLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let barSize = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    let pageHeight = proposal.height.map { max(0, $0 - barSize.height) }
    let pageSize = subviews[1].sizeThatFits(
      ProposedViewSize(width: proposal.width, height: pageHeight))
    return Size(
      width: proposal.width ?? max(barSize.width, pageSize.width),
      height: proposal.height ?? barSize.height + pageSize.height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    let barSize = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
    subviews[0].place(
      at: Point(x: bounds.x, y: bounds.y),
      anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: barSize.height))
    let pageY = bounds.y + barSize.height
    subviews[1].place(
      at: Point(x: bounds.x, y: pageY),
      anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: max(0, bounds.maxY - pageY)))
  }
}

// MARK: - Bar

/// The dimensions of the bar of a `NavigationStack`: the ones this wave's task gives, not ones measured in the
/// macOS 15 Tart VM.
enum NavigationBarMetrics: Sendable {
  static let height: Double = 38
  static let hairlineWidth = sequoiaHairlineWidth
  /// Between the bar's leading edge and the back button's chevron, and between its title and what follows it.
  static let backHorizontalInset: Double = 12
  /// The box the back button's chevron lies in.
  static let backChevronWidth: Double = 7
  static let backChevronHeight: Double = 12
  /// Each leg of the back button's chevron.
  static let backChevronThickness: Double = 2
  /// Between the back button's chevron and its title.
  static let backTitleGap: Double = 4
  static let titleSize: Double = 13
  static let titleWeight: FontWeight = .bold
  static let subtitleSize: Double = 11
  /// Between the end of the title and the bar's trailing edge.
  static let titleTrailingInset: Double = 12
  /// How far the back button's highlight and focus ring stay inside its frame, around it.
  static let backHighlightInset: Double = 5
  static let backHighlightCornerRadius: Double = 5
}

/// The bar of a `NavigationStack`: `NavigationBarContent`, the theme's window background under a hairline of its
/// separator color at the bottom with the title and the subtitle of the page, and the back button from the depth of
/// one entry on, in `NavigationBarLayout`.
private struct NavigationBar: View {
  let depth: Int
  let page: NavigationPageInfo
  let pop: @MainActor () -> Void

  var body: some View {
    let back: NavigationBarBackButton? = depth > 0 ? NavigationBarBackButton(pop: pop) : nil
    LayoutModifierView(
      content: TupleView(NavigationBarContent(page: page, hasBackButton: depth > 0), back),
      layout: NavigationBarLayout(hasBackButton: depth > 0))
  }
}

/// The layout of the bar, over two subviews: the content, then the back button where `hasBackButton`. The bar is
/// `38 pt` tall while it has a back button or the content comes to a height, and nothing otherwise, when each
/// subview is placed at no size; as wide as the proposal, or as the back button, the content and the trailing inset
/// together where the width is left unspecified. The content fills the bar, and centers its text past the back
/// button; the back button stands at the leading edge, the full height of the bar.
struct NavigationBarLayout: Layout {
  let hasBackButton: Bool

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let contentSize = subviews[0].sizeThatFits(.unspecified)
    let backWidth = hasBackButton ? subviews[1].sizeThatFits(.unspecified).width : 0
    let height: Double = hasBackButton || contentSize.height > 0 ? NavigationBarMetrics.height : 0
    let idealWidth = backWidth + contentSize.width + NavigationBarMetrics.titleTrailingInset
    return Size(width: proposal.width ?? idealWidth, height: height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    let origin = Point(x: bounds.x, y: bounds.y)
    guard bounds.height > 0 else {
      for subview in subviews {
        subview.place(at: origin, anchor: .topLeading, proposal: .zero)
      }
      return
    }
    subviews[0].place(
      at: origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    if hasBackButton {
      let backWidth = subviews[1].sizeThatFits(.unspecified).width
      subviews[1].place(
        at: origin, anchor: .topLeading,
        proposal: ProposedViewSize(width: backWidth, height: bounds.height))
    }
  }
}

/// The content of the bar of a `NavigationStack`, one primitive: the theme's window background over the bar's
/// frame with a `0.5 pt` hairline of the separator color at its bottom, and the title and the subtitle of `page`,
/// read from it each time the content measures or draws itself: the title `13 pt` bold in the primary label color
/// over the subtitle `11 pt` in the secondary one, each centered past the back button where there is one, wrapped
/// short of the trailing inset. Nothing is drawn while the bar has no height.
///
/// Proposed a width, the content is the proposal, as the bar lays it out over itself; left unspecified, it is the
/// size of its text, and no height while the page sets none, by which the bar knows to go. The content is one
/// element of the accessibility tree, a static text named by the title and valued by the subtitle, with an empty
/// name while the page sets no title.
private struct NavigationBarContent: CustomPrimitiveView {
  let page: NavigationPageInfo
  let hasBackButton: Bool
  @State private var measurerBox = TextMeasurerBox()

  static func titleStyle(in theme: SequoiaTheme) -> TextStyle {
    TextStyle(
      families: theme.typography.families,
      size: NavigationBarMetrics.titleSize,
      weight: NavigationBarMetrics.titleWeight,
      color: theme.colors.labelPrimary)
  }

  static func subtitleStyle(in theme: SequoiaTheme) -> TextStyle {
    TextStyle(
      families: theme.typography.families,
      size: NavigationBarMetrics.subtitleSize,
      weight: .regular,
      color: theme.colors.labelSecondary)
  }

  /// The lines of the page with their styles: the title and the subtitle, those not empty.
  static func lines(of page: NavigationPageInfo, in theme: SequoiaTheme)
    -> [(text: String, style: TextStyle)]
  {
    var lines: [(text: String, style: TextStyle)] = []
    if let title = page.title, !title.isEmpty {
      lines.append((title, titleStyle(in: theme)))
    }
    if let subtitle = page.subtitle, !subtitle.isEmpty {
      lines.append((subtitle, subtitleStyle(in: theme)))
    }
    return lines
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    var textSize = Size(width: 0, height: 0)
    for line in Self.lines(of: page, in: resolvedSequoiaTheme(in: environment)) {
      let lineSize = textMeasurer.measure(line.text, style: line.style, proposedWidth: nil)
      textSize = Size(
        width: max(textSize.width, lineSize.width), height: textSize.height + lineSize.height)
    }
    return Size(width: proposal.width ?? textSize.width, height: proposal.height ?? textSize.height)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    guard frame.width > 0, frame.height > 0 else { return [] }
    let theme = resolvedSequoiaTheme(in: environment)
    var ops: [DrawOp] = [
      .fillRect(frame, theme.colors.windowBackground),
      .fillRect(
        Rect(
          x: frame.x, y: frame.maxY - NavigationBarMetrics.hairlineWidth, width: frame.width,
          height: NavigationBarMetrics.hairlineWidth),
        theme.colors.separator),
    ]
    let lines = Self.lines(of: page, in: theme)
    guard !lines.isEmpty else { return ops }

    // The text is centered from the end of the back button to the trailing edge, kept short of the trailing inset.
    let leading =
      hasBackButton
      ? NavigationBarBackButton.width(in: theme, textMeasurer: measurerBox.measurer) : 0
    let regionWidth = max(0, frame.width - leading)
    let wrapWidth = max(0, regionWidth - NavigationBarMetrics.titleTrailingInset)
    var lineSizes: [Size] = []
    for line in lines {
      lineSizes.append(
        measurerBox.measurer.measure(line.text, style: line.style, proposedWidth: wrapWidth))
    }
    var top = frame.y + max(0, (frame.height - lineSizes.reduce(0) { $0 + $1.height }) / 2)
    for (line, lineSize) in zip(lines, lineSizes) {
      let x = min(
        frame.x + leading + (regionWidth - lineSize.width) / 2,
        frame.maxX - NavigationBarMetrics.titleTrailingInset - lineSize.width)
      ops.append(.text(line.text, line.style, at: Point(x: x, y: top), width: wrapWidth))
      top += lineSize.height
    }
    return ops
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(
      role: .staticText, label: page.title ?? "", value: page.subtitle, bounds: frame, actions: [])
  }
}

/// The back button of the bar of a `NavigationStack`: a chevron pointing left and the title "Back" in the accent
/// color, over the highlight of a toolbar button while hovered or pressed, and its focus ring while focused. A click,
/// Space or Return pops the top entry of the stack. It is a button named "Back" in the accessibility tree.
private struct NavigationBarBackButton: CustomPrimitiveView {
  let pop: @MainActor () -> Void
  @State private var measurerBox = TextMeasurerBox()

  static let title = "Back"

  var isFocusable: Bool { true }

  static func titleStyle(in theme: SequoiaTheme, color: Color) -> TextStyle {
    TextStyle(
      families: theme.typography.families,
      size: NavigationBarMetrics.titleSize,
      weight: .regular,
      color: color)
  }

  /// The chevron pointing left in `box`: two rounded bars from a vertex at the left of the box, one to the upper
  /// right and one to the lower right, drawn in a rotated space; their ends, caps included, meet the edges of the
  /// box.
  static func backChevron(in box: Rect, color: Color) -> [DrawOp] {
    let thickness = min(NavigationBarMetrics.backChevronThickness, min(box.width, box.height))
    let radius = thickness / 2
    let reachX = max(0, box.width - thickness)
    let reachY = max(0, (box.height - thickness) / 2)
    let leg = (reachX * reachX + reachY * reachY).squareRoot()
    let vertex = Point(x: box.x + radius, y: box.y + box.height / 2)
    let angle = (reachX == 0 && reachY == 0) ? 0 : atan2(reachY, reachX) * 180 / Double.pi
    var ops: [DrawOp] = []
    for degrees in [-angle, angle] {
      ops.append(.save)
      ops.append(.translate(x: vertex.x, y: vertex.y))
      ops.append(.rotate(degrees: degrees))
      ops.append(
        .fillRoundedRect(
          Rect(x: 0, y: -radius, width: leg, height: thickness), cornerRadius: radius, color))
      ops.append(.restore)
    }
    return ops
  }

  /// How wide the button is: an inset, the chevron, the gap, its title as `textMeasurer` measures it, an inset.
  static func width(in theme: SequoiaTheme, textMeasurer: any TextMeasurer) -> Double {
    let titleWidth = textMeasurer.measure(
      title, style: titleStyle(in: theme, color: theme.colors.accent), proposedWidth: nil
    ).width
    return NavigationBarMetrics.backHorizontalInset + NavigationBarMetrics.backChevronWidth
      + NavigationBarMetrics.backTitleGap + titleWidth + NavigationBarMetrics.backHorizontalInset
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    measurerBox.measurer = textMeasurer
    let width = Self.width(in: resolvedSequoiaTheme(in: environment), textMeasurer: textMeasurer)
    let height = proposal.replacingUnspecifiedDimensions(
      by: Size(width: 0, height: NavigationBarMetrics.height)
    ).height
    return Size(width: width, height: max(0, height))
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    render(frame: frame, environment: environment, interaction: interaction).drawOps
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    render(frame: frame, environment: environment, interaction: interaction).accessibility
  }

  func handlePointer(_ action: PointerAction, in frame: Rect) {
    if case .clicked(_, .primary, _, _) = action {
      pop()
    }
  }

  func handleKey(_ key: PrimitiveKey, shift: Bool) -> Bool {
    guard key == .space || key == .enter else { return false }
    pop()
    return true
  }

  private func render(
    frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> RenderedControl {
    let theme = resolvedSequoiaTheme(in: environment)
    let state = controlState(from: interaction)
    let inset = NavigationBarMetrics.backHighlightInset
    let highlight = Rect(
      x: frame.x + inset, y: frame.y + inset,
      width: max(0, frame.width - inset * 2), height: max(0, frame.height - inset * 2))
    var ops: [DrawOp] = []
    if state.isPressed {
      ops.append(
        .fillRoundedRect(
          highlight, cornerRadius: NavigationBarMetrics.backHighlightCornerRadius,
          theme.colors.controlFillPressed))
    } else if state.isHovered {
      ops.append(
        .fillRoundedRect(
          highlight, cornerRadius: NavigationBarMetrics.backHighlightCornerRadius,
          theme.colors.controlFillHover))
    }
    let color = state.isDisabled ? theme.colors.labelDisabled : theme.colors.accent
    let chevronBox = Rect(
      x: frame.x + NavigationBarMetrics.backHorizontalInset,
      y: frame.y + (frame.height - NavigationBarMetrics.backChevronHeight) / 2,
      width: NavigationBarMetrics.backChevronWidth,
      height: NavigationBarMetrics.backChevronHeight)
    ops.append(contentsOf: Self.backChevron(in: chevronBox, color: color))

    let style = Self.titleStyle(in: theme, color: color)
    let titleX = chevronBox.maxX + NavigationBarMetrics.backTitleGap
    let titleWidth = max(0, frame.maxX - NavigationBarMetrics.backHorizontalInset - titleX)
    let titleMetrics = measurerBox.measurer.measureMetrics(
      Self.title, style: style, proposedWidth: nil)
    ops.append(
      .text(
        Self.title, style,
        at: Point(
          x: titleX,
          y: frame.y + (frame.height + titleMetrics.capHeight) / 2 - titleMetrics.firstBaseline),
        width: titleWidth))

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      ops.append(
        .strokeSquircle(
          Rect(
            x: highlight.x - outset, y: highlight.y - outset,
            width: highlight.width + outset * 2, height: highlight.height + outset * 2),
          cornerRadius: NavigationBarMetrics.backHighlightCornerRadius + outset,
          lineWidth: theme.radii.focusRingLineWidth,
          theme.colors.focusRing))
    }

    return RenderedControl(
      drawOps: ops,
      accessibility: AccessibilityInfo(
        role: .button,
        label: Self.title,
        value: nil,
        bounds: frame,
        actions: state.isDisabled ? [] : [.press, .focus]))
  }
}

// MARK: - Destinations, titles, and links

/// The `.navigationDestination(for: destination:)` of a view in a `NavigationStack`, a site: the view is shown while
/// no entry of `Destination` is in the stack's path from the view's level on, and `destination(value)` in its place
/// for the last such entry while there is one, with the page of that entry in the environment, where the title of
/// the destination is set. The site registers itself for the type as its body is evaluated, before the views inside
/// it are, so that a link pushed from an `onAppear` inside the content finds it; it is forgotten as the site
/// unmounts.
@MainActor
private struct NavigationDestinationModifier<Destination: Hashable & Sendable, Dest: View>:
  ViewModifier
{
  let destination: @MainActor (Destination) -> Dest
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?
  @State private var siteID = UUID()

  /// The context of the stack around, with this site registered in it for `Destination`; `nil` outside any stack.
  private func registeredContext() -> NavigationStackContext? {
    guard let context else { return nil }
    context.coordinator.register(site: siteID, for: Destination.self)
    return context
  }

  func body(content: Content) -> some View {
    let context = registeredContext()
    Group {
      if let context, let shown = context.presented(as: Destination.self) {
        destination(shown.value)
          .environment(\.navigationStackContext, context.showing(entryIndex: shown.index))
      } else {
        content
      }
    }
    .onDisappear {
      context?.coordinator.unregister(site: siteID, for: Destination.self)
    }
  }
}

extension View {
  /// Associates `destination` with values of `Destination` pushed onto the `NavigationStack` around this view: while
  /// the stack's path holds such a value from this view's level on, `destination(value)` is shown in place of this
  /// view for the last of them, and the view again once none is left. `NavigationStack` says which site answers
  /// where there are several.
  public func navigationDestination<D: Hashable & Sendable, C: View>(
    for data: D.Type,
    @ViewBuilder destination: @escaping @MainActor (D) -> C
  ) -> some View {
    modifier(NavigationDestinationModifier<D, C>(destination: destination))
  }

  /// Sets the title of the page this view is shown as in the `NavigationStack` around it, which its bar draws `13 pt`
  /// bold. Outside any stack the modifier changes nothing.
  public func navigationTitle(_ title: String) -> some View {
    modifier(NavigationTitleModifier(title: title))
  }

  /// Sets the subtitle of the page this view is shown as in the `NavigationStack` around it, which its bar draws
  /// `11 pt` under the title. Outside any stack the modifier changes nothing.
  public func navigationSubtitle(_ subtitle: String) -> some View {
    modifier(NavigationSubtitleModifier(subtitle: subtitle))
  }
}

/// `.navigationTitle(_:)`: writes the title to the page in the environment as its body is evaluated, and passes the
/// content on.
@MainActor
private struct NavigationTitleModifier: ViewModifier {
  let title: String
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?

  func body(content: Content) -> some View {
    titled(content)
  }

  /// Writes `title` to the page of the stack around and returns `content`.
  private func titled(_ content: Content) -> Content {
    context?.page.title = title
    return content
  }
}

/// `.navigationSubtitle(_:)`: writes the subtitle to the page in the environment as its body is evaluated, and
/// passes the content on.
@MainActor
private struct NavigationSubtitleModifier: ViewModifier {
  let subtitle: String
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?

  func body(content: Content) -> some View {
    subtitled(content)
  }

  /// Writes `subtitle` to the page of the stack around and returns `content`.
  private func subtitled(_ content: Content) -> Content {
    context?.page.subtitle = subtitle
    return content
  }
}

/// A link that pushes `value` onto the `NavigationStack` around it when clicked, or pressed with Space or Return
/// while it has the keyboard focus: a `Button` with the label, which a `.navigationDestination(for:)` inside the stack
/// resolves to the page shown.
///
/// A link with a `nil` value is disabled. A link whose value has no `.navigationDestination(for:)` registered inside
/// the stack, or that is outside any stack, does nothing: the process goes on.
public struct NavigationLink<Label: View>: View {
  /// The value a click pushes; `nil` while the link is disabled.
  private let value: NavigationPathElement?
  private let label: Label
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?

  /// Creates a link that pushes `value`.
  public init<P: Hashable & Sendable>(value: P?, @ViewBuilder label: () -> Label) {
    self.value = value.map { NavigationPathElement($0) }
    self.label = label()
  }

  public var body: some View {
    Button(action: push) { label }
      .disabled(value == nil)
  }

  private func push() {
    guard let value, let context else { return }
    guard context.coordinator.hasDestination(for: value.valueType) else { return }
    context.coordinator.path.append(value)
  }
}

extension NavigationLink where Label == Text {
  /// Creates a link titled `title` that pushes `value`.
  public init<P: Hashable & Sendable>(_ title: String, value: P?) {
    self.init(value: value) { Text(title) }
  }
}

// MARK: - Safe area inset

/// The layout of `.safeAreaInset(edge:alignment:spacing:content:)`, over two subviews: the content and the inset. The
/// inset stands along `edge` of the layout, `alignment` placing it along the other axis; the content takes the rest,
/// from the edge opposite the inset to `spacing` from it. The layout is the content's size along the edge's axis
/// with the spacing and the inset's added, and as large as both along the other. The inset is proposed the layout's
/// extent along the other axis and its ideal size along the edge's; the content, what is left of the proposal.
struct SafeAreaInsetLayout: Layout {
  let edge: Edge
  let alignment: Alignment
  let spacing: Double

  private var isHorizontalEdge: Bool { edge == .leading || edge == .trailing }

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) -> Size {
    let measured = measure(subviews, proposal: proposal)
    if isHorizontalEdge {
      return Size(
        width: measured.contentSize.width + spacing + measured.insetSize.width,
        height: max(measured.contentSize.height, measured.insetSize.height))
    }
    return Size(
      width: max(measured.contentSize.width, measured.insetSize.width),
      height: measured.contentSize.height + spacing + measured.insetSize.height)
  }

  func placeSubviews(
    in bounds: Rect,
    proposal: ProposedViewSize,
    subviews: LayoutSubviews,
    cache: inout Void
  ) {
    // Measured as `sizeThatFits` did, by the same proposals, which the proposal cache serves.
    let measured = measure(subviews, proposal: proposal)
    let insetOrigin: Point
    let contentOrigin: Point
    switch edge {
    case .top:
      insetOrigin = Point(
        x: bounds.x + crossOffset(measured.insetSize.width, along: bounds.width, horizontal: true),
        y: bounds.y)
      contentOrigin = Point(x: bounds.x, y: bounds.y + measured.insetSize.height + spacing)
    case .bottom:
      insetOrigin = Point(
        x: bounds.x + crossOffset(measured.insetSize.width, along: bounds.width, horizontal: true),
        y: bounds.maxY - measured.insetSize.height)
      contentOrigin = Point(x: bounds.x, y: bounds.y)
    case .leading:
      insetOrigin = Point(
        x: bounds.x,
        y: bounds.y
          + crossOffset(measured.insetSize.height, along: bounds.height, horizontal: false))
      contentOrigin = Point(x: bounds.x + measured.insetSize.width + spacing, y: bounds.y)
    case .trailing:
      insetOrigin = Point(
        x: bounds.maxX - measured.insetSize.width,
        y: bounds.y
          + crossOffset(measured.insetSize.height, along: bounds.height, horizontal: false))
      contentOrigin = Point(x: bounds.x, y: bounds.y)
    }
    subviews[0].place(at: contentOrigin, anchor: .topLeading, proposal: measured.contentProposal)
    subviews[1].place(at: insetOrigin, anchor: .topLeading, proposal: measured.insetProposal)
  }

  /// Where the inset stands along the other axis than the edge: `alignment`'s guide there, in the layout's extent
  /// and in the inset's own.
  private func crossOffset(_ insetExtent: Double, along extent: Double, horizontal: Bool) -> Double
  {
    let layoutGuide =
      horizontal
      ? ViewDimensions(width: extent, height: 0)[alignment.horizontal]
      : ViewDimensions(width: 0, height: extent)[alignment.vertical]
    let insetGuide =
      horizontal
      ? ViewDimensions(width: insetExtent, height: 0)[alignment.horizontal]
      : ViewDimensions(width: 0, height: insetExtent)[alignment.vertical]
    return layoutGuide - insetGuide
  }

  /// The inset and the content measured for `proposal`: the inset by `insetProposal`, the content by the proposal
  /// left of it along the edge's axis. Both passes measure by the same proposals.
  private func measure(
    _ subviews: LayoutSubviews, proposal: ProposedViewSize
  ) -> (
    insetSize: Size, insetProposal: ProposedViewSize, contentSize: Size,
    contentProposal: ProposedViewSize
  ) {
    if isHorizontalEdge {
      let insetProposal = ProposedViewSize(width: nil, height: proposal.height)
      let insetSize = subviews[1].sizeThatFits(insetProposal)
      let contentProposal = ProposedViewSize(
        width: proposal.width.map { max(0, $0 - insetSize.width - spacing) },
        height: proposal.height)
      return (insetSize, insetProposal, subviews[0].sizeThatFits(contentProposal), contentProposal)
    }
    let insetProposal = ProposedViewSize(width: proposal.width, height: nil)
    let insetSize = subviews[1].sizeThatFits(insetProposal)
    let contentProposal = ProposedViewSize(
      width: proposal.width, height: proposal.height.map { max(0, $0 - insetSize.height - spacing) }
    )
    return (insetSize, insetProposal, subviews[0].sizeThatFits(contentProposal), contentProposal)
  }
}

extension View {
  /// Places `content` along `edge` of this view, `spacing` from it (`nil`, or `0`, flush against it), `alignment`
  /// placing it along the other axis; this view takes the rest of the space. The modifier is as large as both.
  public func safeAreaInset<V: View>(
    edge: Edge,
    alignment: Alignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> V
  ) -> some View {
    LayoutModifierView(
      content: TupleView(self, content()),
      layout: SafeAreaInsetLayout(edge: edge, alignment: alignment, spacing: spacing ?? 0))
  }
}
