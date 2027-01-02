import PortableSwiftUI
import PortableSwiftUIComponents
import PortableSwiftUIImpeller
import TestSupport
import Testing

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
            Button("Default") {}.buttonStyle(.borderedProminent)
            Button("Bordered") {}.buttonStyle(.bordered)
            Button("Delete", role: .destructive) {}.buttonStyle(.borderedProminent)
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
            Slider(value: $sliderValue, in: 0...1) {
              Text("Volume")
            }
            .frame(width: 340)
            ProgressView("Download", value: 0.72, total: 1.0)
              .frame(width: 340)
          }

          VirtualizedList(0..<500, rowHeight: 22, overscanRows: 1) { row in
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
    let fonts = try SharedOffscreenRenderer.fonts(.noto)
    let measurer = ImpellerTextMeasurer(fonts: fonts)
    let graph = ViewGraph(textMeasurer: measurer)
    var environment = EnvironmentValues()
    environment.defaultFontFamilies = TestFonts.families
    let surface = graph.addSurface(Stage2SequoiaShowcase(theme: theme), environment: environment)

    let size = Size(width: 440, height: 380)
    let ops = graph.render(surface: surface, in: size)
    try measurer.takeError()

    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let image = try renderer.image(of: ops, size: size, scale: 1)
    try #require(image.width == 440)
    try #require(image.height == 380)
    try SnapshotBaselines.verifyPlatform(image, named: snapshotName)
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
