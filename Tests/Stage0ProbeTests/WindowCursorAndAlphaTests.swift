import PortableSwiftUI
import PortableSwiftUIImpeller
import TestSupport
import Testing

@testable import Impeller
@testable import PortableSwiftUIPlatform

struct CursorShapeMappingTests {
  /// `wp_cursor_shape_device_v1.shape` of the protocol, and the `IDC_*` identifiers of Win32.
  private let expected: [CursorShape: (wayland: UInt32, win32: UInt16)] = [
    .default: (1, 32512),
    .text: (9, 32513),
    .pointer: (4, 32649),
    .grab: (16, 32512),
    .grabbing: (17, 32512),
    .resizeN: (19, 32645),
    .resizeS: (22, 32645),
    .resizeE: (18, 32644),
    .resizeW: (25, 32644),
    .resizeNE: (20, 32643),
    .resizeNW: (21, 32642),
    .resizeSE: (23, 32642),
    .resizeSW: (24, 32643),
    .notAllowed: (15, 32648),
    .columnResize: (30, 32644),
    .rowResize: (31, 32645),
    .crosshair: (8, 32515),
  ]

  @Test(arguments: CursorShape.allCases)
  func everyShapeHasItsCursorOnBothSystems(shape: CursorShape) throws {
    let cursor = try #require(expected[shape])
    #expect(shape.waylandShapeValue == cursor.wayland)
    #expect(shape.win32ResourceID == cursor.win32)
  }
}

struct ChromeCursorTests {
  /// A pointer moving over the content leaves the shape a window asked for; over the chrome it shows the chrome's.
  @Test func theChromeShowsItsOwnShapeAndLeavesTheContentToTheWindow() {
    let layout = WindowChromeLayout(
      windowSize: PortableSwiftUI.Size(width: 600, height: 400), state: WindowChromeState())
    #expect(layout.chromeCursor(at: PortableSwiftUI.Point(x: 300, y: 200)) == nil)
    #expect(layout.chromeCursor(at: PortableSwiftUI.Point(x: 300, y: 14)) == .default)
    #expect(layout.chromeCursor(at: PortableSwiftUI.Point(x: 598, y: 398)) == .resizeSE)
  }
}

/// The bits of `VkCompositeAlphaFlagBitsKHR`: opaque 1, premultiplied 2, postmultiplied 4, inherit 8.
struct CompositeAlphaTests {
  @Test(arguments: [UInt32(1), 2, 4, 8], [UInt32(1), 3, 15])
  func anOpaqueWindowKeepsWhatImpellerAskedFor(requested: UInt32, supported: UInt32) {
    #expect(
      VulkanInterposer.compositeAlpha(
        isTransparent: false, supported: supported, requested: requested) == requested)
  }

  @Test(arguments: [
    (supported: UInt32(15), chosen: UInt32(2)),
    (supported: 13, chosen: 8),
    (supported: 9, chosen: 8),
    (supported: 5, chosen: 1),
    (supported: 1, chosen: 1),
  ])
  func aTransparentWindowTakesTheFirstThatBlends(supported: UInt32, chosen: UInt32) {
    #expect(
      VulkanInterposer.compositeAlpha(isTransparent: true, supported: supported, requested: 1)
        == chosen)
  }

  /// A transparent window shows through where nothing is drawn: its frame paints no background of its own.
  @MainActor
  @Test func aFrameWithNoContentLeavesTheContentAreaClear() throws {
    let layout = WindowChromeLayout(
      windowSize: PortableSwiftUI.Size(width: 64, height: 64), state: WindowChromeState())
    let renderer = try SharedOffscreenRenderer.renderer(.noto)
    let image = try renderer.image(
      of: layout.compose(content: []), size: PortableSwiftUI.Size(width: 64, height: 64), scale: 1)
    func alpha(x: Int, y: Int) -> UInt8 { image.bytes[(y * image.width + x) * 4 + 3] }
    #expect(alpha(x: 32, y: 48) == 0)
    #expect(alpha(x: 48, y: 14) == 255)
  }
}

@Suite(.enabled(if: Machine.isLinux, "headless weston runs on Linux"))
struct WindowCursorAndAlphaWindowTests {
  @Test func aTransparentWindowBlendsAndHidingTheCursorIsPerWindow() async throws {
    let report = try await ProbeApp.run("cursor-and-alpha", on: .wayland)
    #expect(try report.text("transparent-is-transparent") == "true")
    #expect(try report.text("opaque-is-transparent") == "false")
    #expect(try report.number("transparent-frames") >= 1)
    // Premultiplied. Impeller itself asks for it on Wayland, so a window that did not ask to blend has it too.
    #expect(try report.text("transparent-composite-alpha") == "2")
    #expect(try report.text("opaque-composite-alpha") == "2")
    #expect(try report.text("hidden-at-first") == "false")
    #expect(try report.text("hidden") == "true")
    #expect(try report.text("shape-while-hidden") == "columnResize")
    #expect(try report.text("shape-after-showing") == "columnResize")
    #expect(try report.text("other-window-hidden") == "false")
    #expect(try report.text("hidden-after-showing") == "false")
    #expect(try report.number("graphics-threads") > 0)
    #expect(try report.text("graphics-threads-left") == "[]")
  }
}
