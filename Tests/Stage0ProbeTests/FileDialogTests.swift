import Foundation
import PortableSwiftUIPlatform
import TestSupport
import Testing

/// Tests for `org.freedesktop.portal.FileChooser` request serialization, response parsing,
/// `file://` URI decoding, injectable runner roundtrips, and Linux portal-unavailable handling.
struct FileDialogTests {
  // MARK: - file:// URI decoding

  @Test func decodesLocalFileURIsIncludingSpacesAndCJK() throws {
    #expect(
      try PortalFileChooserProtocol.decodeFileURI("file:///home/user/notes.txt")
        == "/home/user/notes.txt"
    )
    #expect(
      try PortalFileChooserProtocol.decodeFileURI("file:///home/user/My%20Document%201.pdf")
        == "/home/user/My Document 1.pdf"
    )
    #expect(
      try PortalFileChooserProtocol.decodeFileURI(
        "file:///home/user/%E4%B8%AD%E6%96%87/%E5%A0%B1%E5%91%8A%202026.md"
      ) == "/home/user/中文/報告 2026.md"
    )
    #expect(
      try PortalFileChooserProtocol.decodeFileURI("file://localhost/tmp/file%25name+v1.txt")
        == "/tmp/file%name+v1.txt"
    )
  }

  @Test func rejectsMalformedOrNonLocalFileURIs() {
    let invalidURIs = [
      "https://example.com/document.txt",
      "/tmp/plain-path.txt",
      "file://remote.example/tmp/file.txt",
      "file:///tmp/bad%2",
      "file:///tmp/bad%ZZ.txt",
      "file:///tmp/bad%00name.txt",
      "file:///tmp/bad%FF%FE.txt",
    ]
    for uri in invalidURIs {
      #expect(throws: FileDialogError.self) {
        _ = try PortalFileChooserProtocol.decodeFileURI(uri)
      }
    }
  }

  // MARK: - Request & GVariant options serialization

  @Test func buildsDeterministicOpenPanelGVariantOptions() {
    let options = OpenPanelOptions(
      title: "Choose 'Images'",
      defaultDirectory: "/tmp/圖片",
      allowsMultipleSelection: true,
      canChooseDirectories: true,
      filters: [
        FileTypeFilter(label: "Images", extensions: ["png", ".jpg", "*.webp"]),
        FileTypeFilter(label: "Empty", extensions: ["", "   "]),
      ]
    )
    let request = PortalFileChooserProtocol.buildOpenRequest(
      options,
      parentWindow: "",
      handleToken: "req-token! 1"
    )

    let expectedFolder = PortalFileChooserProtocol.encodeByteArrayGVariant("/tmp/圖片")
    let expectedOptions =
      "{'current_folder': <\(expectedFolder)>, "
      + "'directory': <true>, "
      + "'filters': <[('Images', [(uint32 0, '*.png'), (uint32 0, '*.jpg'), (uint32 0, '*.webp')])]>, "
      + "'handle_token': <'reqtoken1'>, "
      + "'multiple': <true>, "
      + "'title': <'Choose \\'Images\\''>}"

    #expect(request.kind == .openFile)
    #expect(request.destination == "org.freedesktop.portal.Desktop")
    #expect(request.objectPath == "/org/freedesktop/portal/desktop")
    #expect(request.interface == "org.freedesktop.portal.FileChooser")
    #expect(request.handleToken == "reqtoken1")
    #expect(request.title == "Choose 'Images'")
    #expect(request.optionsGVariant == expectedOptions)
    #expect(expectedFolder.hasSuffix(", 0x00]"))
  }

  @Test func buildsDeterministicSavePanelGVariantOptions() {
    let options = SavePanelOptions(
      title: "Save Document",
      defaultDirectory: "/tmp",
      suggestedFileName: "summary.txt",
      filters: [
        FileTypeFilter(label: "Text", extensions: ["txt", "md"]),
        FileTypeFilter(label: "All Files", extensions: ["*"]),
      ]
    )
    let request = PortalFileChooserProtocol.buildSaveRequest(
      options,
      handleToken: "save_42"
    )

    let expectedOptions =
      "{'current_folder': <[byte 0x2f, 0x74, 0x6d, 0x70, 0x00]>, "
      + "'current_name': <'summary.txt'>, "
      + "'filters': <[('Text', [(uint32 0, '*.txt'), (uint32 0, '*.md')]), ('All Files', [(uint32 0, '*')])]>, "
      + "'handle_token': <'save_42'>, "
      + "'title': <'Save Document'>}"

    #expect(request.kind == .saveFile)
    #expect(request.optionsGVariant == expectedOptions)
  }

  // MARK: - Portal response parsing

  @Test func parsesSelectedCancelledAndMonitorLineResponses() throws {
    let single = try PortalFileChooserProtocol.parseResponsePayload(
      "(uint32 0, {'uris': <['file:///tmp/My%20File.txt']>})"
    )
    #expect(single == .selected(["/tmp/My File.txt"]))

    let multipleWithMonitorPrefix = try PortalFileChooserProtocol.parseResponsePayload(
      "/org/freedesktop/portal/desktop/request/1_7/portableswiftui_9: "
        + "org.freedesktop.portal.Request.Response "
        + "(uint32 0, {'current_filter': <('Images', [(uint32 0, '*.png')])>, "
        + "'uris': <['file:///tmp/a.png', 'file:///tmp/%E4%B8%AD%E6%96%87.png']>, "
        + "'writable': <true>})"
    )
    #expect(multipleWithMonitorPrefix == .selected(["/tmp/a.png", "/tmp/中文.png"]))

    let cancelled = try PortalFileChooserProtocol.parseResponsePayload(
      "(uint32 1, @a{sv} {})"
    )
    #expect(cancelled == .cancelled)

    let ended = try PortalFileChooserProtocol.parseResponsePayload(
      "(uint32 2, {})"
    )
    #expect(ended == .cancelled)
  }

  @Test func rejectsMalformedPortalResponsesAndObjectPaths() throws {
    let invalidPayloads = [
      "",
      "not a tuple",
      "(uint32 0, {})",
      "(uint32 0, {'uris': <['https://example.com/a.txt']>})",
      "(uint32 3, {})",
      "(uint32 0, {'uris': <['file:///tmp/unterminated]>})",
      "(uint32 1, {}) trailing",
      "(uint32 0, {'uris': <'not-an-array'>})",
    ]
    for payload in invalidPayloads {
      #expect(throws: FileDialogError.self) {
        _ = try PortalFileChooserProtocol.parseResponsePayload(payload)
      }
    }

    #expect(
      try PortalFileChooserProtocol.parseRequestObjectPath(
        fromCallOutput:
          "(objectpath '/org/freedesktop/portal/desktop/request/1_9/portableswiftui_1',)\n"
      ) == "/org/freedesktop/portal/desktop/request/1_9/portableswiftui_1"
    )
    #expect(throws: FileDialogError.self) {
      _ = try PortalFileChooserProtocol.parseRequestObjectPath(
        fromCallOutput: "(objectpath 'relative/path',)"
      )
    }
  }

  // MARK: - Injectable runner roundtrips

  @Test func roundTripsOpenAndSaveThroughInjectableRunner() async throws {
    let runner = RecordingRunner(
      responsePayload: "(uint32 0, {'uris': <['file:///tmp/%E5%A0%B1%E5%91%8A.pdf']>})")
    let openResult = try await FileDialog.open(
      OpenPanelOptions(title: "Open Report", allowsMultipleSelection: true),
      runner: runner
    )
    #expect(openResult == .selected(["/tmp/報告.pdf"]))

    let saveResult = try await FileDialog.save(
      SavePanelOptions(title: "Save Report", suggestedFileName: "report.pdf"),
      runner: runner
    )
    #expect(saveResult == .selected(["/tmp/報告.pdf"]))

    let recorded = await runner.recordedRequests()
    #expect(recorded.count == 2)
    #expect(recorded[0].kind == .openFile)
    #expect(recorded[0].optionsGVariant.contains("'multiple': <true>"))
    #expect(recorded[1].kind == .saveFile)
    #expect(recorded[1].optionsGVariant.contains("'current_name': <'report.pdf'>"))
  }

  // MARK: - Linux portal runner bounds & unavailability

  @Test(.enabled(if: Machine.isLinux, "org.freedesktop.portal.FileChooser runs on Linux"))
  func reportsPortalUnavailableWithoutSessionBusOrExecutable() async {
    let noBusRunner = FileDialog.makeSystemRunner(environment: ["PATH": "/usr/bin:/bin"])
    let noBusError = await #expect(throws: FileDialogError.self) {
      _ = try await FileDialog.open(OpenPanelOptions(title: "Open"), runner: noBusRunner)
    }
    if case .portalUnavailable(let reason) = noBusError {
      #expect(reason.contains("DBUS_SESSION_BUS_ADDRESS"))
    } else {
      Issue.record(
        "Expected portalUnavailable without DBUS_SESSION_BUS_ADDRESS, got \(String(describing: noBusError))"
      )
    }

    let noBinaryRunner = FileDialog.makeSystemRunner(
      environment: ["DBUS_SESSION_BUS_ADDRESS": "unix:path=/nonexistent/bus"],
      gdbusPath: "/nonexistent/gdbus"
    )
    let noBinaryError = await #expect(throws: FileDialogError.self) {
      _ = try await FileDialog.save(SavePanelOptions(title: "Save"), runner: noBinaryRunner)
    }
    if case .portalUnavailable(let reason) = noBinaryError {
      #expect(reason.contains("gdbus"))
    } else {
      Issue.record(
        "Expected portalUnavailable without gdbus, got \(String(describing: noBinaryError))")
    }
  }

  @Test(.enabled(if: Machine.isLinux, "Process runner roundtrip runs on Linux"))
  func linuxRunnerRoundTripsAndBoundsOversizedCallOutput() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appending(
      path: "portable-swiftui-filedialog-\(UUID().uuidString)"
    )
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fakeGDBus = tempDir.appending(path: "fake-gdbus")
    let script = """
      #!/bin/sh
      set -eu
      mode="$1"
      if [ "$mode" = "monitor" ]; then
        while [ ! -f "\(tempDir.path)/token" ]; do
          sleep 0.01
        done
        token="$(cat "\(tempDir.path)/token")"
        printf "/org/freedesktop/portal/desktop/request/1_5/%s: org.freedesktop.portal.Request.Response (uint32 0, {'uris': <['file:///tmp/Chosen%%20Doc.txt']>})\\n" "$token"
        sleep 10
      elif [ "$mode" = "call" ]; then
        token="$(printf '%s' "$*" | sed -n "s/.*'handle_token': <'\\([^']*\\)'>.*/\\1/p")"
        printf '%s' "$token" > "\(tempDir.path)/token"
        printf "(objectpath '/org/freedesktop/portal/desktop/request/1_5/%s',)\\n" "$token"
      fi
      """
    let writeScript: (String, URL) async throws -> Void = { contents, destination in
      // Write via a child shell so the Swift test process never holds a writable fd to the script inode
      // (a concurrent fork/exec from a sibling test suite would otherwise inherit it and fail with ETXTBSY).
      _ = try await Command(
        "/bin/sh",
        ["-c", "printf '%s' \"$2\" > \"$1\" && chmod 755 \"$1\"", "sh", destination.path, contents]
      ).output(within: .seconds(10))
    }
    try await writeScript(script, fakeGDBus)

    let runner = FileDialog.makeSystemRunner(
      environment: ["DBUS_SESSION_BUS_ADDRESS": "unix:path=/tmp/fake-bus"],
      gdbusPath: fakeGDBus.path,
      callTimeout: .seconds(5),
      responseTimeout: .seconds(5)
    )
    let result = try await FileDialog.open(OpenPanelOptions(title: "Pick"), runner: runner)
    #expect(result == .selected(["/tmp/Chosen Doc.txt"]))

    let oversizedScript = """
      #!/bin/sh
      if [ "$1" = "monitor" ]; then
        sleep 10
      elif [ "$1" = "call" ]; then
        head -c 2048 /dev/zero | tr '\\0' 'x'
      fi
      """
    let oversizedGDBus = tempDir.appending(path: "oversized-gdbus")
    try await writeScript(oversizedScript, oversizedGDBus)

    let boundedRunner = FileDialog.makeSystemRunner(
      environment: ["DBUS_SESSION_BUS_ADDRESS": "unix:path=/tmp/fake-bus"],
      gdbusPath: oversizedGDBus.path,
      callTimeout: .seconds(5),
      responseTimeout: .seconds(5),
      maxOutputBytes: 256,
      maxStderrBytes: 256
    )
    let oversizedError = await #expect(throws: FileDialogError.self) {
      _ = try await FileDialog.open(OpenPanelOptions(title: "Pick"), runner: boundedRunner)
    }
    if case .invalidResponse(let detail) = oversizedError {
      #expect(detail.contains("exceeded maximum allowed size"))
    } else {
      Issue.record(
        "Expected invalidResponse for oversized stdout, got \(String(describing: oversizedError))")
    }

    let hangingScript = """
      #!/bin/sh
      exec sleep 10
      """
    let hangingGDBus = tempDir.appending(path: "hanging-gdbus")
    try await writeScript(hangingScript, hangingGDBus)

    let cancellableRunner = FileDialog.makeSystemRunner(
      environment: ["DBUS_SESSION_BUS_ADDRESS": "unix:path=/tmp/fake-bus"],
      gdbusPath: hangingGDBus.path,
      callTimeout: .seconds(10),
      responseTimeout: .seconds(10)
    )
    let task = Task {
      try await FileDialog.open(OpenPanelOptions(title: "Pick"), runner: cancellableRunner)
    }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await #expect(throws: CancellationError.self) {
      _ = try await task.value
    }
  }
}

private actor RecordingRunner: FileDialogPortalRunner {
  private let responsePayload: String
  private var requests: [PortalFileChooserRequest] = []

  init(responsePayload: String) {
    self.responsePayload = responsePayload
  }

  func run(_ request: PortalFileChooserRequest) async throws -> FileDialogResult {
    requests.append(request)
    return try PortalFileChooserProtocol.parseResponsePayload(responsePayload)
  }

  func recordedRequests() -> [PortalFileChooserRequest] {
    requests
  }
}
