import Foundation
import PortableSwiftUIPlatform
import SwiftUI
import Testing

struct FileDialogFiltersTests {
  @Test func `a filter holds every extension of its type`() {
    #expect(
      AppLauncher.filters(for: [.jpeg, .plainText, .folder]) == [
        FileTypeFilter(label: "jpeg", extensions: ["jpg", "jpeg"]),
        FileTypeFilter(label: "plain-text", extensions: ["txt", "text"]),
      ])
    let own = UTType(identifier: "test.own", preferredFilenameExtension: "own")
    #expect(
      AppLauncher.filters(for: [own, .utf8PlainText]) == [
        FileTypeFilter(label: "own", extensions: ["own"]),
        FileTypeFilter(label: "utf8-plain-text", extensions: ["txt"]),
      ])
  }

  @Test func `a type without an extension among the types leaves the dialog unfiltered`() {
    #expect(AppLauncher.filters(for: [.json, .data]) == [])
    #expect(AppLauncher.filters(for: [.image]) == [])
  }

  @Test func `an open dialog that chose no file has failed`() {
    let empty = AppLauncher.openOutcome(of: .selected([]))
    guard case .failure(let error) = empty else {
      Issue.record("openOutcome(of: .selected([])) returned \(empty), wanted .failure")
      return
    }
    #expect(error as? FileDialogError == .invalidResponse("The open dialog chose no file."))
    let chosen = AppLauncher.openOutcome(of: .selected(["/tmp/a.json"]))
    guard case .success(let files) = chosen else {
      Issue.record(
        "openOutcome(of: .selected([\"/tmp/a.json\"])) returned \(chosen), wanted .success of that file"
      )
      return
    }
    #expect(files == [URL(filePath: "/tmp/a.json")])
  }
}
