import PortableSwiftUI
import TestSupport
import Testing

@testable import PortableSwiftUIPlatform

struct LayerShellTrackerTests {
  private let panel = LayerShellConfiguration(
    layer: .top, anchor: [.top, .left, .right], size: Size(width: 0, height: 28),
    namespace: "panel")

  @Test func theEnumsAndAnchorBitsAreTheProtocolsNumbers() {
    let layers: [LayerShellLayer] = [.background, .bottom, .top, .overlay]
    #expect(layers.map(\.rawValue) == [0, 1, 2, 3])
    let anchors: [LayerShellAnchor] = [.top, .bottom, .left, .right]
    #expect(anchors.map(\.rawValue) == [1, 2, 4, 8])
    let interactivities: [LayerShellKeyboardInteractivity] = [
      LayerShellKeyboardInteractivity.none, .exclusive, .onDemand,
    ]
    #expect(interactivities.map(\.rawValue) == [0, 1, 2])
  }

  @Test func whatAConfigurationLeavesUnsaidIsTheProtocolsDefault() {
    #expect(panel.exclusiveZone == 0)
    #expect(panel.margins == LayerShellMargins(top: 0, right: 0, bottom: 0, left: 0))
    #expect(panel.keyboardInteractivity == LayerShellKeyboardInteractivity.none)
    #expect(!panel.isTransparent)
  }

  @Test func aSurfaceIsConfiguredResizedAndClosed() throws {
    var tracker = try LayerShellTracker(configuration: panel)
    #expect(tracker.state == .unconfigured)
    #expect(tracker.size == nil)
    let first = try tracker.configure(serial: 3, width: 1280, height: 28)
    #expect(first == Size(width: 1280, height: 28))
    #expect(tracker.state == .configured)
    try tracker.configure(serial: 4, width: 800, height: 28)
    #expect(tracker.size == Size(width: 800, height: 28))
    #expect(tracker.lastConfigure == LayerShellConfigure(serial: 4, width: 800, height: 28))
    try tracker.closed()
    #expect(tracker.state == .closed)
  }

  @Test func aSideAConfigureLeavesOpenIsTheOneAskedFor() throws {
    var tracker = try LayerShellTracker(configuration: panel)
    let size = try tracker.configure(serial: 1, width: 640, height: 0)
    #expect(size == Size(width: 640, height: 28))
  }

  @Test func aConfigureThatLeavesASideNobodyAskedForOpenIsRefused() throws {
    var tracker = try LayerShellTracker(configuration: panel)
    let before = tracker
    #expect(throws: LayerShellError.emptyConfigure(width: 0, height: 28)) {
      try tracker.configure(serial: 1, width: 0, height: 28)
    }
    #expect(tracker == before)
  }

  @Test func nothingFollowsClosed() throws {
    var tracker = try LayerShellTracker(configuration: panel)
    try tracker.closed()
    let before = tracker
    #expect(
      throws: LayerShellError.illegalTransition(operation: "configure", state: .closed)
    ) {
      try tracker.configure(serial: 1, width: 1, height: 1)
    }
    #expect(throws: LayerShellError.illegalTransition(operation: "closed()", state: .closed)) {
      try tracker.closed()
    }
    #expect(tracker == before)
  }

  @Test(arguments: [-1, 0.5, Double.nan, Double.infinity, 3_000_000_000])
  func aSideThatIsNoWholeNumberOfPointsIsRefused(width: Double) {
    var configuration = panel
    configuration.size.width = width
    // Not compared by value: a NaN equals nothing.
    #expect {
      try LayerShellTracker(configuration: configuration)
    } throws: { error in
      guard case LayerShellError.invalidSize = error else { return false }
      return true
    }
  }

  @Test func aSideOfZeroNeedsBothItsEdgesAnchored() {
    var narrow = panel
    narrow.anchor = [.top, .left]
    #expect(throws: LayerShellError.unanchoredZeroWidth([.top, .left])) { try narrow.validate() }
    var flat = panel
    flat.size.height = 0
    #expect(throws: LayerShellError.unanchoredZeroHeight(panel.anchor)) { try flat.validate() }
    flat.anchor = [.top, .bottom, .left, .right]
    #expect(throws: Never.self) { try flat.validate() }
  }

  @Test func anUnknownAnchorBitAndANulInTheNamespaceAreRefused() {
    var anchored = panel
    anchored.anchor.insert(LayerShellAnchor(rawValue: 16))
    #expect(throws: LayerShellError.unknownAnchor(anchored.anchor)) { try anchored.validate() }
    var named = panel
    named.namespace = "a\u{0}b"
    #expect(throws: LayerShellError.namespaceWithNul) { try named.validate() }
  }
}

@Suite(.enabled(if: Machine.isLinux, "headless labwc runs on Linux"))
struct WaylandLayerShellTests {
  @Test func aTopPanelIsConfiguredDrawnAndClosedUnderLabwc() async throws {
    let report = try await ProbeApp.run("layer-shell", on: .labwc)
    #expect(try report.text("supports-layer-shell") == "true")
    #expect(try report.text("state") == "configured")
    #expect(try report.number("width") > 0)
    #expect(try report.number("height") == 28)
    #expect(try report.number("frames") >= 1)
    #expect(try report.number("graphics-threads") >= 1)
    #expect(try report.text("state-after-close") == "closed")
    #expect(try report.text("state-after-run") == "closed")
    #expect(try report.text("graphics-threads-left") == "[]")

    // On the wire: what each of the two surfaces asked for, and that each was released once.
    let sent = report.description.split(separator: "\n").filter {
      $0.contains(" -> zwlr_layer_s")
    }
    #expect(sent.count { $0.contains("\"panel-probe\"") } == 2)
    #expect(sent.count { $0.contains(".set_size(0, 28)") } == 2)
    #expect(sent.count { $0.contains(".set_anchor(13)") } == 2)
    #expect(sent.count { $0.contains(".set_exclusive_zone(28)") } == 2)
    #expect(sent.count { $0.contains(".ack_configure(") } >= 2)
    #expect(sent.count { $0.contains("zwlr_layer_surface_v1") && $0.contains(".destroy()") } == 2)
  }
}
