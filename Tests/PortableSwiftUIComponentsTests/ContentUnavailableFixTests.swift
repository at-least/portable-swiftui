import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

private func findNode(_ label: String, in root: AccessibilityNode?) -> AccessibilityNode? {
  guard let root else { return nil }
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label, in: child) { return found }
  }
  return nil
}

/// Where the node of each of `labels` lies in `view` on a 300 x 300 pt surface; `nil` for one that is not there.
@MainActor
private func bounds(of labels: [String], in view: some View) -> [Rect?] {
  var environment = EnvironmentValues()
  environment.sequoiaTheme = .light
  let graph = ViewGraph()
  let surface = graph.addSurface(view, environment: environment)
  _ = graph.render(surface: surface, in: Size(width: 300, height: 300))
  let tree = graph.accessibilityTree(for: surface)
  return labels.map { findNode($0, in: tree)?.info.bounds }
}

/// Actions that are a view of their own, which shows a button or nothing by its environment.
@MainActor
private struct RetryAction: View {
  var shows: Bool

  var body: some View {
    if shows { Button("Retry") {} }
  }
}

@MainActor
struct ContentUnavailableFixTests {
  private let labels = ["Empty", "Nothing here"]

  private func view<Actions: View>(@ViewBuilder actions: () -> Actions) -> some View {
    ContentUnavailableView {
      Text("Empty")
    } description: {
      Text("Nothing here")
    } actions: {
      actions()
    }
  }

  @Test func `actions that a false condition leaves out take no room`() throws {
    let without = bounds(
      of: labels,
      in: ContentUnavailableView {
        Text("Empty")
      } description: {
        Text("Nothing here")
      })
    #expect(without.allSatisfy { $0 != nil })
    let show = false
    #expect(bounds(of: labels, in: view { if show { Button("Retry") {} } }) == without)
    #expect(bounds(of: labels, in: view { RetryAction(shows: false) }) == without)
  }

  @Test func `actions that are shown lie 20 pt under the description, each 8 pt under the last`()
    throws
  {
    let shown = bounds(
      of: ["Nothing here", "Retry", "Cancel"],
      in: view {
        Button("Retry") {}
        Button("Cancel") {}
      })
    let description = try #require(shown[0])
    let retry = try #require(shown[1])
    let cancel = try #require(shown[2])
    #expect(abs(retry.y - (description.maxY + 20)) < 1e-9)
    #expect(abs(cancel.y - (retry.maxY + 8)) < 1e-9)
    let optional = bounds(of: ["Nothing here", "Retry"], in: view { RetryAction(shows: true) })
    #expect(abs(try #require(optional[1]).y - (try #require(optional[0]).maxY + 20)) < 1e-9)
  }

  @Test func `a header or footer that a false condition leaves out takes no gap in a Section`()
    throws
  {
    let show = false
    let without = bounds(of: ["Row"], in: Section { Text("Row") })
    #expect(without[0] != nil)
    #expect(
      bounds(
        of: ["Row"],
        in: Section {
          Text("Row")
        } header: {
          if show { Text("Head") }
        }) == without)
    #expect(
      bounds(
        of: ["Row"],
        in: Section {
          Text("Row")
        } footer: {
          if show { Text("Foot") }
        }) == without)
  }

  @Test func `a Section looks for no header through an if, a Group, a ForEach or an AnyView alone`()
    throws
  {
    let without = bounds(of: ["Row"], in: Section { Text("Row") })
    let none: [AnyView] = [
      AnyView(Group { EmptyView() }),
      AnyView(ForEach([Int](), id: \.self) { _ in Text("Head") }),
      AnyView(AnyView(EmptyView())),
    ]
    for header in none {
      #expect(
        bounds(
          of: ["Row"],
          in: Section {
            Text("Row")
          } header: {
            header
          }) == without)
    }

    var appeared = 0
    _ = bounds(
      of: ["Row"],
      in: Section {
        Text("Row")
      } header: {
        EmptyView().onAppear { appeared += 1 }
      })
    #expect(appeared == 1)
  }
}
