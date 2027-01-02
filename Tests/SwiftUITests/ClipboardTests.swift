import PortableSwiftUI
import SwiftUI
import Testing

private struct Pasted: View {
  @Environment(\.clipboard) private var clipboard
  var body: some View {
    Text(clipboard.getString())
  }
}

/// Stands for the platform's clipboard behind the two handlers.
@MainActor
private final class Board {
  var text = "on the board"
  var writes: [String] = []
}

@MainActor
struct ClipboardTests {
  @Test func aClipboardOfItsOwnKeepsItsTextInMemory() {
    let clipboard = Clipboard()
    #expect(clipboard.getString() == "")
    clipboard.setString("kept")
    #expect(clipboard.getString() == "kept")
    #expect(Clipboard().getString() == "")
  }

  @Test func handlersReadAndWriteInPlaceOfTheMemory() {
    let board = Board()
    let clipboard = Clipboard(
      read: { board.text }, write: { board.writes.append($0) })
    #expect(clipboard.getString() == "on the board")
    clipboard.setString("copied")
    #expect(board.writes == ["copied"])
  }

  @Test func theEnvironmentHasOneClipboardInMemoryByDefault() {
    #expect(EnvironmentValues().clipboard === EnvironmentValues().clipboard)
  }

  @Test func aViewReadsTheClipboardOfItsEnvironment() throws {
    let clipboard = Clipboard()
    clipboard.setString("from above")
    let graph = ViewGraph()
    let surface = graph.addSurface(Pasted().environment(\.clipboard, clipboard))
    let tree = try #require(graph.accessibilityTree(for: surface))
    func labels(_ node: AccessibilityNode) -> [String] {
      [node.info.label].filter { !$0.isEmpty } + node.children.flatMap(labels)
    }
    #expect(labels(tree) == ["from above"])
  }
}
