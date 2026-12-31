import Foundation
import SwiftOneUI
import SwiftOneUIComponents
import SwiftOneUIImpeller
import TestSupport
import Testing

private let snapshotsDirectory = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .appending(path: "Snapshots", directoryHint: .isDirectory)

@MainActor
private struct Stage2SequoiaShowcase: View {
  let theme: SequoiaTheme
  @State private var switchOn = true
  @State private var checkboxOn = true
  @State private var sliderValue = 0.65
  @State private var segmentIndex = 1
  @State private var radioSelection = "auto"

  var body: some View {
    let surfaceColor = theme.colors.windowBackground
    let primaryInk = theme.colors.labelPrimary
    let secondaryInk = theme.colors.labelSecondary
    ZStack(alignment: .center) {
      surfaceColor
      MaterialPanel(.popover, cornerRadius: 12, hasShadow: true) {
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .center, spacing: 8) {
            Text(theme.colorScheme == .light ? "Sequoia Light" : "Sequoia Dark")
              .font(.system(size: 16, weight: .regular))
              .foregroundStyle(primaryInk)
            Spacer()
            SegmentedControl(
              label: "Appearance",
              segments: ["Day", "Night"],
              selectedIndex: $segmentIndex)
          }

          HStack(alignment: .center, spacing: 8) {
            Button("Default") {}.buttonStyle(.default)
            Button("Bordered") {}.buttonStyle(.bordered)
            Button("Delete") {}.buttonStyle(.destructive)
          }

          HStack(alignment: .center, spacing: 18) {
            Toggle("Auto Sync", isOn: $switchOn).toggleStyle(.switch)
            Toggle("Beta Channel", isOn: $checkboxOn).toggleStyle(.checkbox)
          }

          RadioGroup(
            label: "Mode",
            options: [
              SequoiaRadioOption(id: "auto", label: "Automatic"),
              SequoiaRadioOption(id: "manual", label: "Manual"),
            ],
            selection: $radioSelection,
            axis: .horizontal,
            spacing: 14)

          VStack(alignment: .leading, spacing: 6) {
            Text("Volume & Progress")
              .font(.system(size: 11, weight: .regular))
              .foregroundStyle(secondaryInk)
            Slider("Volume", value: $sliderValue, in: 0...1)
              .frame(width: 340)
            ProgressView("Download", value: 0.72, total: 1.0)
              .frame(width: 340)
          }

          List(0..<500, rowHeight: 22, overscanRows: 1) { row in
            Text("Item \(row)")
              .font(.system(size: 12, weight: .regular))
              .foregroundStyle(primaryInk)
              .padding(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
          }
          .frame(width: 340, height: 66)
        }
        .padding(18)
      }
      .frame(width: 380, height: 320)
    }
    .sequoiaTheme(theme)
  }
}

/// Tier 3 verification of Stage 2 Sequoia controls (Light/Dark golden PNGs and live Wayland probe).
@MainActor
@Suite(.serialized)
struct Stage2SequoiaEndToEndTests {
  private func renderAndVerify(theme: SequoiaTheme, snapshotName: String) throws {
    let fonts = try TestFonts.registry()
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.families
    let surface = graph.addSurface(Stage2SequoiaShowcase(theme: theme), environment: environment)

    let size = Size(width: 440, height: 380)
    let ops = graph.render(surface: surface, in: size)
    try measurer.takeError()

    let renderer = try OffscreenRenderer(fonts: fonts)
    let image = try renderer.image(of: ops, size: size)
    try #require(image.width == 440)
    try #require(image.height == 380)
    // Text rasterization differs between Linux and Windows backends; keep Linux baselines Linux-only.
    guard Machine.isLinux else { return }
    let status = try PixelSnapshot.verify(
      image, named: snapshotName, in: snapshotsDirectory, tolerance: .tight)
    switch status {
    case .matched(let maxDelta, let differing, let total):
      print(
        "Snapshot '\(snapshotName)': matched (maxDelta=\(maxDelta), differing=\(differing)/\(total))"
      )
    case .updated(let path):
      print("Snapshot '\(snapshotName)': updated baseline at \(path)")
    }
  }

  @Test func `sequoia showcase renders bit exact golden PNG in light mode`() throws {
    try renderAndVerify(theme: .light, snapshotName: "stage2-sequoia-light")
  }

  @Test func `sequoia showcase renders bit exact golden PNG in dark mode`() throws {
    try renderAndVerify(theme: .dark, snapshotName: "stage2-sequoia-dark")
  }

  @Test(
    .enabled(
      if: Machine.isLinux,
      "the native Wayland Stage 2 controls probe runs on Linux under headless weston"))
  func `stage2 controls probe runs end to end under headless weston`() async throws {
    let report = try await ProbeApp.run("stage2-controls", on: .wayland)
    #expect(try report.text("driver") == "wayland")
    #expect(try report.text("clicks") == "1")
    #expect(try report.text("toggle_state") == "on")
    #expect(try report.text("slider_value") == "1")
    #expect(try report.text("tab_focused") == "true")
    #expect(try report.number("mounted_nodes_after_scroll") <= 50)
    #expect(try report.text("graphics_threads_left") == "[]")
  }
}
