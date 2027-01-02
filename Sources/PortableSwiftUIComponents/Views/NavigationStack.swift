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

  /// Appends `element`, an entry made already.
  mutating func append(_ element: NavigationPathElement) {
    elements.append(element)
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

  /// The entry on top of the path, which the stack shows as its page; `nil` for an empty path.
  var last: NavigationPathElement? { elements.last }
}

// MARK: - What the stack reaches its views by

/// The stack a view is in, as `NavigationStack` sets it in the environment of each page it shows: the coordinator a
/// `NavigationLink(value:)` pushes to, the path of the stack, the level of the view (0 in the root page, one more in
/// each page a destination shows), and the page the view is shown as, whose title `.navigationTitle(_:)` sets.
///
/// A `.navigationDestination(for:)` site registers itself, with a builder of its destination, for its type at the
/// level of its page, and shows its destination in place of the view it is applied to while the entry on top of the
/// path is of its type: the page of that entry is mounted under the entry's identity. Where the entry on top is of
/// another type whose site is registered in a page deeper than this one, the outermost site that is passed through
/// shows that site's page whole in its own place, built by the builder the site registered: a destination declared
/// inside a page replaces the page as one declared on the page's root does, and the page it was declared in is
/// mounted anew when the entry is popped. In the root page the stack itself does so, in place of the whole root view,
/// wherever inside it the deeper or nested site is. So a site applied to the root of a page replaces the whole page with each
/// page pushed from inside it, a chain of sites on the root each answers its own type, and where a type is declared
/// at two levels the one closer to the root shows it, as the one deeper is mounted only inside the page the other
/// shows. The destination of an entry is mounted anew for each entry, under the entry's identity. `NavigationStack`
/// says it.
///
/// The stack writes a new context each time its path changes, and what differs in it makes the views inside
/// re-evaluate: the page by identity, the rest by value.
struct NavigationStackContext: Equatable, Sendable {
  let coordinator: NavigationStackCoordinator
  let path: NavigationPath
  let level: Int
  let page: NavigationPageInfo

  /// The entry a `.navigationDestination(for: type)` at this level shows its destination for, with its index in the
  /// path: the entry on top of the path where it is of that type and this page is shown, which a site inside a page
  /// shown for an entry leaves to the site that shows the page; `nil` where the site shows its content, or the page
  /// of a deeper site as `deeperPage` says.
  @MainActor
  func presented<Destination: Hashable & Sendable>(as type: Destination.Type)
    -> (value: Destination, index: Int)?
  {
    guard path.count > level, let value = path.last?.value as? Destination else { return nil }
    return (value, path.count - 1)
  }

  /// The page a `.navigationDestination(for:)` at this level shows where the entry on top of the path is of a type
  /// its own destination is not for: the view the site for that type registered at a page deeper than this one
  /// builds for the entry, with the context of the entry's page and under its identity; `nil` where no such site is
  /// registered, and the site shows its content. The outermost site passed through shows the page, and the sites
  /// inside it, in the page it showed until then, are unmounted with that page and kept, to show that page again as
  /// the entry is popped.
  @MainActor
  func deeperPage() -> AnyView? {
    guard let top = path.last, path.count > level,
      let page = coordinator.deeperDestination(for: top, below: level)
    else { return nil }
    return shownAsTopPage(page)
  }

  /// The page the stack shows in place of its whole root view: the one the site for the type of the entry on top of
  /// the path builds, where such a site is registered at the root page or one below it; `nil` for an empty path or
  /// where none is registered, and the root view is shown.
  @MainActor
  func pageOverRoot() -> AnyView? {
    coordinator.observeSites()
    guard let top = path.last, let page = coordinator.deeperDestination(for: top, below: -1) else {
      return nil
    }
    return shownAsTopPage(page)
  }

  /// `page`, as the destination of the entry on top of the path: with the context of that entry's page, under its
  /// identity.
  @MainActor
  private func shownAsTopPage(_ page: AnyView) -> AnyView {
    let index = path.count - 1
    return AnyView(
      page
        .environment(\.navigationStackContext, showing(entryIndex: index))
        .id(pageKey(at: index)))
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

  /// The identity of the page of the entry at `index`, which the destination shown for it is mounted under.
  fileprivate func pageKey(at index: Int) -> NavigationPageKey {
    NavigationPageKey(index: index, value: path.elements[index])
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

/// The texts the modifiers of one kind on a page set, in the order their sites first registered: the page shows the
/// last, the one set innermost, as a view's modifiers are evaluated from the one around it to the ones inside.
private struct RegisteredTexts {
  private var texts: [(site: UUID, text: String)] = []

  var last: String? { texts.last?.text }

  mutating func set(_ text: String, for site: UUID) {
    if let index = texts.firstIndex(where: { $0.site == site }) {
      texts[index].text = text
    } else {
      texts.append((site, text))
    }
  }

  mutating func remove(_ site: UUID) {
    texts.removeAll { $0.site == site }
  }
}

/// What the modifiers on a page of a `NavigationStack` set on it while they are mounted: its title and its subtitle,
/// which the stack's bar draws and reads at the time it measures and draws itself. A modifier registers its text as
/// its body is evaluated and takes it back as it unmounts, so the page keeps what the views it shows set, no longer;
/// where two set the title, the innermost wins, whatever rebuilds around the inner one.
@MainActor
final class NavigationPageInfo {
  private var titles = RegisteredTexts()
  private var subtitles = RegisteredTexts()

  /// The title the page shows: the one set innermost.
  var title: String? { titles.last }

  /// The subtitle the page shows: the one set innermost.
  var subtitle: String? { subtitles.last }

  func setTitle(_ title: String, for site: UUID) { titles.set(title, for: site) }
  func removeTitle(for site: UUID) { titles.remove(site) }
  func setSubtitle(_ subtitle: String, for site: UUID) { subtitles.set(subtitle, for: site) }
  func removeSubtitle(for site: UUID) { subtitles.remove(site) }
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
struct NavigationPages {
  private var infos: [NavigationPageKey: NavigationPageInfo] = [:]

  /// The page at `index`: the root page for 0, else the page of the entry pushed to it; made where there is none yet.
  mutating func info(at index: Int, value: NavigationPathElement?) -> NavigationPageInfo {
    let key = NavigationPageKey(index: index, value: value)
    if let info = infos[key] { return info }
    let info = NavigationPageInfo()
    infos[key] = info
    return info
  }

  /// Keeps the pages of the entries of `path` and the root's, and drops the rest.
  mutating func retain(_ path: NavigationPath) {
    var keys: Set<NavigationPageKey> = [NavigationPageKey(index: 0, value: nil)]
    for (index, element) in path.elements.enumerated() {
      keys.insert(NavigationPageKey(index: index + 1, value: element))
    }
    infos = infos.filter { keys.contains($0.key) }
  }
}

/// A `.navigationDestination(for:)` site as the coordinator of its stack keeps it: the type it answers for, whether
/// the view holding it is mounted, and the view it shows for a value of that type, which it gives whatever the view
/// is mounted or not. The site of a page a deeper page is shown over is kept, unmounted, while its entry is in the
/// path: a link in the deeper page still finds its type, as a link finds a type declared in the root from every
/// page.
private struct NavigationDestinationSite {
  let id: UUID
  let type: ObjectIdentifier
  var isMounted: Bool
  /// The destination the site shows for a value of its type, as its `.navigationDestination(for: destination:)`
  /// builds it, the type of the view erased.
  var destination: @MainActor (any Hashable) -> AnyView
}

/// The `.navigationDestination(for:)` sites of a stack registered at each level, 0 for the root page and one more for
/// the page of each entry of its path.
@MainActor
private struct NavigationDestinationSites {
  private var byLevel: [Int: [NavigationDestinationSite]] = [:]
  /// The level of the page on top of the path: a site of that page is dropped as it unmounts, and a site of a page
  /// below kept, unmounted.
  var shownLevel = 0

  /// Registers the site `id` for `type` at `level` with `destination`, or marks it mounted again with that destination;
  /// returns whether the site is new.
  mutating func register(
    _ id: UUID, for type: Any.Type, at level: Int,
    destination: @escaping @MainActor (any Hashable) -> AnyView
  ) -> Bool {
    let isNew = !(byLevel[level] ?? []).contains { $0.id == id }
    var sites = byLevel[level] ?? []
    if let index = sites.firstIndex(where: { $0.id == id }) {
      sites[index].isMounted = true
      sites[index].destination = destination
    } else {
      sites.append(
        NavigationDestinationSite(
          id: id, type: ObjectIdentifier(type), isMounted: true, destination: destination))
    }
    byLevel[level] = sites
    return isNew
  }

  /// Takes the site `id` of `level` as its view unmounts: away while its page is the one on top, kept unmounted while
  /// a deeper page is on top.
  mutating func unregister(_ id: UUID, at level: Int) {
    guard let index = byLevel[level, default: []].firstIndex(where: { $0.id == id }) else { return }
    if level < shownLevel {
      byLevel[level]?[index].isMounted = false
    } else {
      byLevel[level]?.remove(at: index)
    }
  }

  /// Whether a site for `type` is registered at `level` or at a page below it.
  func hasSite(for type: Any.Type, atOrBelow level: Int) -> Bool {
    let wanted = ObjectIdentifier(type)
    return byLevel.contains { at, sites in
      at <= level && sites.contains { $0.type == wanted }
    }
  }

  /// The site for `type` registered at the shallowest page deeper than `level`, mounted or kept unmounted, which a
  /// site passed through at `level` shows the page of an entry of that type with; `nil` where none is registered
  /// there. A site kept unmounted is one whose page a deeper page was shown in place of: its page is shown again
  /// as that entry is popped, through this site.
  func site(for type: Any.Type, below level: Int) -> NavigationDestinationSite? {
    let wanted = ObjectIdentifier(type)
    return
      byLevel
      .filter { $0.key > level }
      .sorted { $0.key < $1.key }
      .flatMap(\.value)
      .first { $0.type == wanted }
  }

  mutating func dropLevels(above level: Int) {
    byLevel = byLevel.filter { $0.key <= level }
  }

  /// Drops the sites of `level` whose views are gone, as the page of that level is shown again and its views
  /// register theirs anew.
  mutating func dropUnmounted(at level: Int) {
    byLevel[level]?.removeAll { !$0.isMounted }
  }
}

/// How the coordinator of a stack reaches the path it was given: a binding's, read and written whole.
@MainActor
struct NavigationPathAccess {
  var read: @MainActor () -> NavigationPath
  var write: @MainActor (NavigationPath) -> Void
}

/// What a `NavigationStack` owns for its views to reach it by: its path, the pages of its entries, and the sites
/// registered for a destination type at each of them. A `NavigationLink(value:)` pushes to the path and the back
/// button pops from it; the stack's own `body` reads the path under observation, so that a push or a pop makes the
/// stack show the page on top.
@MainActor
final class NavigationStackCoordinator: Observable {
  private let observation = ObservationRegistrar()
  /// The path the stack was given; `nil` where the stack manages its own.
  private var access: NavigationPathAccess?
  /// The stack's own path, where it manages it.
  private var ownPath = NavigationPath()
  private var sites = NavigationDestinationSites()
  /// How many times a site new to the stack has registered while the path was not empty, which the root page reads
  /// under observation through `observedSiteCount`.
  private var siteCount = 0
  /// The page on top of the path as the stack last showed it; a change of it makes the sites of that page's level
  /// that no view holds go.
  private var shownTopKey: NavigationPageKey?
  var pages = NavigationPages()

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

  private var observedSiteCount: Int {
    get {
      observation.access(self, keyPath: \.observedSiteCount)
      return siteCount
    }
    set {
      observation.withMutation(of: self, keyPath: \.observedSiteCount) { siteCount = newValue }
    }
  }

  /// Makes the view reading this re-evaluate when a site new to the stack registers while the path is not empty: on
  /// the first render of a path filled beforehand, the sites register only as the root view is evaluated.
  func observeSites() {
    _ = observedSiteCount
  }

  /// Takes the access to the path the stack was given this time, `nil` where the stack manages its own, and returns
  /// the path: the stack's `body` calls it first, as the binding it was given may be another than the last time.
  func bind(_ access: NavigationPathAccess?) -> NavigationPath {
    self.access = access
    return path
  }

  /// Makes the stack show `path` and returns the context of its root page. The page on top sets the level whose sites
  /// are live; the pages of the entries of the path and the root's are kept, the rest dropped; and where the page on
  /// top is another than the last time, the sites of its level that no view holds are dropped, as the views of the
  /// page register theirs as they mount.
  func rootContext(for path: NavigationPath) -> NavigationStackContext {
    let topKey = NavigationPageKey(index: path.count, value: path.last)
    sites.shownLevel = path.count
    if topKey != shownTopKey {
      sites.dropUnmounted(at: path.count)
    }
    sites.dropLevels(above: path.count)
    shownTopKey = topKey
    pages.retain(path)
    return NavigationStackContext(
      coordinator: self,
      path: path,
      level: 0,
      page: pages.info(at: 0, value: nil))
  }

  /// The page on top of `path`: the root page while the path is empty, else the page of its last entry.
  func topPage(of path: NavigationPath) -> NavigationPageInfo {
    pages.info(at: path.count, value: path.last)
  }

  /// Registers the `.navigationDestination(for: type)` of the site `id` shown at `level`, which shows `destination`
  /// for a value of the type.
  func register(
    site id: UUID, for type: Any.Type, at level: Int,
    destination: @escaping @MainActor (any Hashable) -> AnyView
  ) {
    if sites.register(id, for: type, at: level, destination: destination), !path.elements.isEmpty {
      observedSiteCount = siteCount + 1
    }
  }

  /// Forgets the site `id` of `level` as its view unmounts; a page below the one on top keeps its sites.
  func unregister(site id: UUID, at level: Int) {
    sites.unregister(id, at: level)
  }

  /// Whether a `.navigationDestination(for: type)` is registered at `level` or at a page below it, which a
  /// `NavigationLink(value:)` of that type at `level` asks before pushing.
  func hasDestination(for type: Any.Type, atLevel level: Int) -> Bool {
    sites.hasSite(for: type, atOrBelow: level)
  }

  /// The view the site for the type of `value` registered at a page deeper than `level` shows for it, or `nil` where
  /// none is registered there: the page of the entry, which the outermost site passed through at `level` shows whole.
  func deeperDestination(for value: NavigationPathElement, below level: Int) -> AnyView? {
    sites.site(for: value.valueType, below: level)?.destination(value.value)
  }
}

// MARK: - NavigationStack

/// A macOS 15 Sequoia navigation stack: a bar over the page on top of its `path`, the root view while the path is
/// empty and the destination of the top entry otherwise.
///
/// The bar is `38 pt` tall, filled with `SequoiaColors.windowBackground` over a `0.5 pt` hairline of
/// `SequoiaColors.separator`, and shows a back button labeled "Back" that pops the top entry, from the depth of one
/// entry on; the title the page sets with `.navigationTitle(_:)`, the theme's `13 pt` bold headline in the primary
/// label color, and its subtitle from `.navigationSubtitle(_:)`, the `11 pt` subheadline in the secondary one,
/// centered in the bar, their capitals at its middle, clipped to it. The bar is not drawn while the path is empty and
/// the page sets neither a title nor a subtitle.
///
/// A `NavigationLink(value:)` inside the stack appends its value to the path, where a `.navigationDestination(for:)`
/// for the value's type is registered inside the stack, at the link's page or a page below it; without one, or
/// outside any stack, the link does nothing. A `.navigationDestination(for: destination:)` shows `destination(value)`
/// for the entry of its type on top of the path, as the page of that entry, in place of the view it is applied to:
/// applied to the page's root, it replaces the page whole, and the destinations chained there each answer their own
/// type and stay registered while another shows. Applied to a view inside a page, it is registered with the stack with
/// a builder of its destination, and the page it shows for an entry replaces the whole page too: the outermost
/// destination passed through, the one on the page's root, shows that page in its own place, built by the builder, so
/// that the views around the site do not stay beside the destination, as `NavigationStackContext` says which site
/// shows where there are several; in the root page the stack itself replaces the whole root view, so that none
/// of its views needs a site on it. A page is mounted anew for each entry of the path under the entry's identity: its
/// `@State` starts over, and `onDisappear` and `onAppear` fire as one page leaves and the next comes. A destination's
/// own destinations answer for the entries pushed after the one it shows, and the title and subtitle of a page are
/// those its own mounted modifiers set, as `NavigationPageInfo` says.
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
    // The bar shows the page on top; the page is one layout node over the root's subtree, whatever the root holds:
    // nothing, one view, or several overlaid at the page's top-leading corner, where the sites lead up to it.
    LayoutModifierView(
      content: TupleView(
        NavigationBar(depth: path.count, page: coordinator.topPage(of: path)) {
          // Pressed again before the next frame shows the pop, the button finds nothing left to pop.
          guard !coordinator.path.isEmpty else { return }
          coordinator.path.removeLast()
        },
        LayoutModifierView(
          content: NavigationRootPage(context: context, root: root),
          layout: ZStackLayout(alignment: .topLeading))),
      layout: NavigationStackLayout())
  }
}

/// The root page of a `NavigationStack`: the root view, or, where the entry on top of the path has a destination, the
/// page of that entry in place of all of it, wherever inside it the `.navigationDestination(for:)` is applied, as
/// `NavigationStackContext.pageOverRoot()` builds it. The root view is mounted anew once the path has no such entry.
private struct NavigationRootPage<Root: View>: View {
  let context: NavigationStackContext
  let root: Root

  var body: some View {
    if let page = context.pageOverRoot() {
      page
    } else {
      root.environment(\.navigationStackContext, context)
    }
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

/// The dimensions of the bar of a `NavigationStack`: no measurement in the macOS 15 Tart VM has checked them yet;
/// `height` is the 38 pt of a Sequoia window's toolbar strip, as `ToolbarMetrics.height` gives it.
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
  /// Between the end of the title and the bar's trailing edge.
  static let titleTrailingInset: Double = 12
  /// How far the back button's highlight and focus ring stay inside its frame, around it.
  static let backHighlightInset: Double = 5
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
/// read from it each time the content measures or draws itself: the title, the theme's headline in the primary label
/// color, over the subtitle, its subheadline in the secondary one, each centered past the back button where there is
/// one, wrapped short of the trailing inset, never started before the end of the back button, and clipped to the bar.
/// The lines are stacked from the middle of the bar, the capitals of each line's first row at the middle of that
/// row. Nothing is drawn while the bar has no height.
///
/// Proposed a width, the content is the proposal, as the bar lays it out over itself; left unspecified, it is the
/// size of its text, and no height while the page sets none, by which the bar knows to go. The content is one
/// element of the accessibility tree, a static text named by the title and valued by the subtitle, with an empty
/// name while the page sets no title.
private struct NavigationBarContent: CustomPrimitiveView {
  let page: NavigationPageInfo
  let hasBackButton: Bool

  static func titleStyle(in theme: SequoiaTheme) -> TextStyle {
    theme.typography.textStyle(for: .headline, color: theme.colors.labelPrimary)
  }

  static func subtitleStyle(in theme: SequoiaTheme) -> TextStyle {
    theme.typography.textStyle(for: .subheadline, color: theme.colors.labelSecondary)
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
    var textSize = Size(width: 0, height: 0)
    for line in Self.lines(of: page, in: resolvedSequoiaTheme(in: environment)) {
      let lineSize = textMeasurer.measure(line.text, style: line.style, proposedWidth: nil)
      textSize = Size(
        width: max(textSize.width, lineSize.width), height: textSize.height + lineSize.height)
    }
    return Size(width: proposal.width ?? textSize.width, height: proposal.height ?? textSize.height)
  }

  /// The graph draws the content with `draw(in:environment:interaction:textMeasurer:)`, which a primitive that
  /// does not override it forwards to this one; the content overrides that alone, to measure its text as it draws,
  /// so the graph does not call this.
  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    fatalError(
      "PortableSwiftUIComponents: NavigationBarContent draws with draw(in:environment:interaction:textMeasurer:), "
        + "which the graph calls; this one it does not.")
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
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

    // The text is centered from the end of the back button to the trailing edge, kept short of the trailing inset
    // and never started before the back button's end; the bar clips what it has no room for.
    let leading =
      hasBackButton
      ? NavigationBarBackButton.width(in: theme, textMeasurer: textMeasurer) : 0
    let regionWidth = max(0, frame.width - leading)
    let wrapWidth = max(0, regionWidth - NavigationBarMetrics.titleTrailingInset)
    // Each line is measured as one line, for where its capitals lie in it, and wrapped at the bar's width, for the
    // room it takes: the lines are stacked from the middle of the bar, each with the middle of its first line's
    // capitals at the middle of that line.
    let wrappedLines = lines.map {
      textMeasurer.measureMetrics($0.text, style: $0.style, proposedWidth: wrapWidth)
    }
    let linesHeight = wrappedLines.reduce(0) { $0 + $1.size.height }
    ops.append(.save)
    ops.append(.clip(frame))
    var lineTop = frame.y + max(0, (frame.height - linesHeight) / 2)
    for (line, wrapped) in zip(lines, wrappedLines) {
      let box = textMeasurer.measureMetrics(line.text, style: line.style, proposedWidth: nil)
      let centered = frame.x + leading + (regionWidth - wrapped.size.width) / 2
      let x = max(
        frame.x + leading,
        min(centered, frame.maxX - NavigationBarMetrics.titleTrailingInset - wrapped.size.width))
      ops.append(
        .text(
          line.text, line.style,
          at: Point(
            x: x, y: lineTop + sequoiaVerticallyCenteredTextY(in: box.size.height, metrics: box)),
          width: wrapWidth))
      lineTop += wrapped.size.height
    }
    ops.append(.restore)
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

/// The back button of the bar of a `NavigationStack`: the theme's chevron pointing left and the title "Back" in the
/// accent color, over the highlight of a toolbar button while hovered or pressed, and its focus ring while focused.
/// A click, Space or Return pops the top entry of the stack. It is a button named "Back" in the accessibility tree.
private struct NavigationBarBackButton: CustomPrimitiveView {
  let pop: @MainActor () -> Void

  static let title = "Back"

  var isFocusable: Bool { true }

  static func titleStyle(in theme: SequoiaTheme, color: Color) -> TextStyle {
    theme.typography.textStyle(for: .body, color: color)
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
    let width = Self.width(in: resolvedSequoiaTheme(in: environment), textMeasurer: textMeasurer)
    let height = proposal.replacingUnspecifiedDimensions(
      by: Size(width: 0, height: NavigationBarMetrics.height)
    ).height
    return Size(width: width, height: max(0, height))
  }

  /// The graph draws and reads the button with the overloads that end in `textMeasurer:`, which a primitive that
  /// does not override them forwards to these; the button overrides both, to measure its title as it draws and is
  /// read, so the graph does not call these.
  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    fatalError(
      "PortableSwiftUIComponents: NavigationBarBackButton draws with draw(in:environment:interaction:textMeasurer:), "
        + "which the graph calls; this one it does not.")
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    fatalError(
      "PortableSwiftUIComponents: NavigationBarBackButton is read with "
        + "accessibility(in:environment:interaction:textMeasurer:), which the graph calls; this one it does not."
    )
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> [DrawOp] {
    render(
      frame: frame, environment: environment, interaction: interaction, textMeasurer: textMeasurer
    )
    .drawOps
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> AccessibilityInfo {
    render(
      frame: frame, environment: environment, interaction: interaction, textMeasurer: textMeasurer
    )
    .accessibility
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
    interaction: PrimitiveInteractionState,
    textMeasurer: any TextMeasurer
  ) -> RenderedControl {
    let theme = resolvedSequoiaTheme(in: environment)
    let state = controlState(from: interaction)
    let inset = NavigationBarMetrics.backHighlightInset
    let highlight = Rect(
      x: frame.x + inset, y: frame.y + inset,
      width: max(0, frame.width - inset * 2), height: max(0, frame.height - inset * 2))
    let highlightRadius = theme.radii.control(for: .regular)
    var ops: [DrawOp] = []
    if state.isPressed {
      ops.append(
        .fillRoundedRect(highlight, cornerRadius: highlightRadius, theme.colors.controlFillPressed))
    } else if state.isHovered {
      ops.append(
        .fillRoundedRect(highlight, cornerRadius: highlightRadius, theme.colors.controlFillHover))
    }
    let color = state.isDisabled ? theme.colors.labelDisabled : theme.colors.accent
    let chevronBox = Rect(
      x: frame.x + NavigationBarMetrics.backHorizontalInset,
      y: frame.y + (frame.height - NavigationBarMetrics.backChevronHeight) / 2,
      width: NavigationBarMetrics.backChevronWidth,
      height: NavigationBarMetrics.backChevronHeight)
    ops.append(
      contentsOf: SequoiaGlyphs.chevron(
        in: chevronBox, direction: .left, color: color,
        thickness: NavigationBarMetrics.backChevronThickness))

    let style = Self.titleStyle(in: theme, color: color)
    let titleX = chevronBox.maxX + NavigationBarMetrics.backTitleGap
    let titleWidth = max(0, frame.maxX - NavigationBarMetrics.backHorizontalInset - titleX)
    let titleMetrics = textMeasurer.measureMetrics(Self.title, style: style, proposedWidth: nil)
    ops.append(
      .text(
        Self.title, style,
        at: Point(
          x: titleX,
          y: frame.y + sequoiaVerticallyCenteredTextY(in: frame.height, metrics: titleMetrics)),
        width: titleWidth))

    if state.showsFocusRing {
      let outset = theme.radii.focusRingOutset
      ops.append(
        .strokeSquircle(
          Rect(
            x: highlight.x - outset, y: highlight.y - outset,
            width: highlight.width + outset * 2, height: highlight.height + outset * 2),
          cornerRadius: highlightRadius + outset,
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
/// the entry on top of the path is not of `Destination`, or is one a site deeper shows the page of; and
/// `destination(value)` in its place for the entry on top of the path of `Destination`, with the page of that entry in
/// the environment, where the title of the destination is set. Where the entry on top is of another type whose site
/// is registered at a page deeper than this one, this site, the outermost passed through, shows that site's page
/// whole in its place, as `NavigationStackContext.deeperPage()` builds it. The site registers itself, with a builder of
/// its destination, for the type and its page's level as its body is evaluated, before the views inside it are, so
/// that a link pushed from an `onAppear` inside the content finds it; it is forgotten as the site unmounts, unless a
/// deeper page is on top, whose links still find the type.
@MainActor
private struct NavigationDestinationModifier<Destination: Hashable & Sendable, Dest: View>:
  ViewModifier
{
  let destination: @MainActor (Destination) -> Dest
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?
  @State private var siteID = UUID()

  func body(content: Content) -> some View {
    let context = registeredContext()
    Group {
      if let context, let shown = context.presented(as: Destination.self) {
        destination(shown.value)
          .environment(\.navigationStackContext, context.showing(entryIndex: shown.index))
          .id(context.pageKey(at: shown.index))
      } else if let context, let page = context.deeperPage() {
        page
      } else {
        content
      }
    }
    .onDisappear {
      guard let context else { return }
      context.coordinator.unregister(site: siteID, at: context.level)
    }
  }

  /// The context of the stack around, with this site registered in it for `Destination` at its page's level and with
  /// a builder of its destination; `nil` outside any stack.
  private func registeredContext() -> NavigationStackContext? {
    guard let context else { return nil }
    let destination = destination
    context.coordinator.register(
      site: siteID, for: Destination.self, at: context.level
    ) { value in
      guard let value = value as? Destination else {
        fatalError(
          "PortableSwiftUI: a .navigationDestination(for: \(Destination.self)) site was asked for the destination of a "
            + "value of \(type(of: value)); a site is asked for the values of its own type alone.")
      }
      return AnyView(destination(value))
    }
    return context
  }
}

extension View {
  /// Associates `destination` with values of `Destination` pushed onto the `NavigationStack` around this view: while
  /// the entry of `Destination` is on top of the stack's path, `destination(value)` is shown as the page of that
  /// entry in place of this view, and the view again once none is left, mounted anew. Applied inside a page, the
  /// destination shows as the whole page too. `NavigationStack` says which site answers where there are several.
  public func navigationDestination<D: Hashable & Sendable, C: View>(
    for data: D.Type,
    @ViewBuilder destination: @escaping @MainActor (D) -> C
  ) -> some View {
    modifier(NavigationDestinationModifier<D, C>(destination: destination))
  }

  /// Sets the title of the page this view is shown as in the `NavigationStack` around it, which its bar draws as the
  /// theme's headline. Outside any stack the modifier changes nothing.
  public func navigationTitle(_ title: String) -> some View {
    modifier(NavigationTitleModifier(title: title))
  }

  /// Sets the subtitle of the page this view is shown as in the `NavigationStack` around it, which its bar draws as
  /// the theme's subheadline under the title. Outside any stack the modifier changes nothing.
  public func navigationSubtitle(_ subtitle: String) -> some View {
    modifier(NavigationSubtitleModifier(subtitle: subtitle))
  }
}

/// `.navigationTitle(_:)`: registers `title` as the page's while the site is mounted, as its body is evaluated, and
/// takes it back as the site unmounts.
@MainActor
private struct NavigationTitleModifier: ViewModifier {
  let title: String
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?
  @State private var siteID = UUID()

  func body(content: Content) -> some View {
    context?.page.setTitle(title, for: siteID)
    return content.onDisappear { context?.page.removeTitle(for: siteID) }
  }
}

/// `.navigationSubtitle(_:)`: registers `subtitle` as the page's while the site is mounted, as its body is evaluated,
/// and takes it back as the site unmounts.
@MainActor
private struct NavigationSubtitleModifier: ViewModifier {
  let subtitle: String
  @Environment(\.navigationStackContext) private var context: NavigationStackContext?
  @State private var siteID = UUID()

  func body(content: Content) -> some View {
    context?.page.setSubtitle(subtitle, for: siteID)
    return content.onDisappear { context?.page.removeSubtitle(for: siteID) }
  }
}

/// A link that pushes `value` onto the `NavigationStack` around it when clicked, or pressed with Space or Return
/// while it has the keyboard focus: a `Button` with the label, which a `.navigationDestination(for:)` inside the stack
/// resolves to the page shown.
///
/// A link with a `nil` value is disabled. A link whose value has no `.navigationDestination(for:)` registered at its
/// page or below, or that is outside any stack, does nothing: the process goes on.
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

  @available(
    *, unavailable,
    message:
      "Use NavigationLink(value:label:) with a .navigationDestination(for:) inside the NavigationStack instead of NavigationLink(destination:label:)."
  )
  public init<Destination: View>(
    @ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label
  ) {
    fatalError("unavailable")
  }

  public var body: some View {
    Button(action: push) { label }
      .disabled(value == nil)
  }

  private func push() {
    guard let value, let context else { return }
    guard context.coordinator.hasDestination(for: value.valueType, atLevel: context.level) else {
      return
    }
    context.coordinator.path.append(value)
  }
}

extension NavigationLink where Label == Text {
  /// Creates a link titled `title` that pushes `value`.
  public init<P: Hashable & Sendable>(_ title: String, value: P?) {
    self.init(value: value) { Text(title) }
  }

  @available(
    *, unavailable,
    message:
      "Use NavigationLink(_:value:) with a .navigationDestination(for:) inside the NavigationStack instead of NavigationLink(_:destination:)."
  )
  public init<Destination: View>(_ title: String, @ViewBuilder destination: () -> Destination) {
    fatalError("unavailable")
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
  /// placing it along the other axis; this view takes the rest of the space. The modifier is as large as both. The
  /// content and the inset are each one layout node whatever they hold: nothing, one view, or several overlaid at
  /// the slot's top-leading corner.
  public func safeAreaInset<V: View>(
    edge: Edge,
    alignment: Alignment = .center,
    spacing: Double? = nil,
    @ViewBuilder content: () -> V
  ) -> some View {
    LayoutModifierView(
      content: TupleView(
        // Each slot is one layout node whatever it holds: nothing, one view, or several at the slot's corner.
        LayoutModifierView(content: self, layout: ZStackLayout(alignment: .topLeading)),
        LayoutModifierView(content: content(), layout: ZStackLayout(alignment: .topLeading))
      ),
      layout: SafeAreaInsetLayout(edge: edge, alignment: alignment, spacing: spacing ?? 0))
  }
}
