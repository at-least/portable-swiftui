import TestSupport
import Testing

/// M1B: the `zwp_text_input_v3` of a real window, driven by the probe's own `zwp_input_method_v2` through headless
/// `labwc`'s relay on a real socket. The probe runs with `WAYLAND_DEBUG=1`, so its report holds libwayland's wire log of
/// every message the window's client sent: the wire itself, read beside the lines the probe prints.
@Suite(.serialized, .enabled(if: Machine.isLinux, "headless labwc runs on Linux"))
struct WaylandWireImeTests {
  /// libwayland's line for a `set_cursor_rectangle(x, y, width, height)` the window's client sent. The object is
  /// printed as `interface#id` by libwayland 1.23 and as `interface@id` before.
  private let cursorRectangle =
    /-> zwp_text_input_v3[#@]\d+\.set_cursor_rectangle\((-?\d+), (-?\d+), (-?\d+), (-?\d+)\)/

  /// The lines of the wire log where the window's client sent `request` of `zwp_text_input_v3`.
  private func sent(_ request: String, in report: ProbeReport) -> [Substring] {
    report.description.split(separator: "\n").filter {
      $0.contains(" -> zwp_text_input_v3") && $0.contains(".\(request)(")
    }
  }

  @Test func anInputMethodDrivesTheFieldsOverTheSocket() async throws {
    let report = try await ProbeApp.run("wire-ime", on: .labwc)
    #expect(try report.text("driver") == "wayland")

    // 1. The focus of the Note field reaches the input method as an activation, with the caret's rectangle in
    //    surface coordinates: the caret's place in the content (its bottom on the text's line, a fraction of a point
    //    down), the 28 pt titlebar above it, both floored to the whole points of the wire's rectangle. labwc places the
    //    popup under the caret, so the rectangle it sends comes relative to the popup.
    #expect(try report.text("activated") == "true")
    let caretY = try report.number("caret_y")
    let titlebar = try report.number("titlebar_height")
    let cursorY = try report.number("cursor_rect_y")
    #expect(titlebar == 28)
    #expect(caretY != caretY.rounded(.down))
    #expect(cursorY == (caretY + titlebar).rounded(.down))
    let cursor = try report.text("cursor_rect").split(separator: ",").compactMap { Int($0) }
    let popup = try report.text("ime_rect").split(separator: ",").compactMap { Int($0) }
    #expect(cursor.count == 4)
    #expect(popup.count == 4)
    if cursor.count == 4, popup.count == 4 {
      #expect(popup[0] == 0)
      #expect(popup[1] == -(cursor[3]))
      #expect(popup[2] == cursor[2])
      #expect(popup[3] == cursor[3])
      // The same rectangle, as libwayland wrote it down going out of the window's client: the offset is on the wire.
      let same = ".set_cursor_rectangle(\(cursor[0]), \(cursor[1]), \(cursor[2]), \(cursor[3]))"
      #expect(sent("set_cursor_rectangle", in: report).contains { $0.contains(same) })
    }
    // Every cursor rectangle the client sent lies at or below the Note field's caret, the highest of them.
    let sentYs = sent("set_cursor_rectangle", in: report).compactMap {
      Int($0.firstMatch(of: cursorRectangle)?.output.2 ?? "-1")
    }
    #expect(!sentYs.isEmpty)
    #expect(sentYs.allSatisfy { Double($0) >= (caretY + titlebar).rounded(.down) })

    // 2. and 3. Preedits cross as sent: Bopomofo, then one with a 4-byte character.
    #expect(try report.text("preedit_bopomofo") == "ㄋㄧˇ")
    #expect(try report.text("preedit_4byte") == "𠮷好")

    // 4. The commit, and the surrounding text the window sends back for it, cursor and anchor in UTF-8 bytes.
    #expect(try report.text("committed") == "你好")
    #expect(try report.text("surrounding_synced") == "你好:6:6")
    #expect(
      sent("set_surrounding_text", in: report).contains {
        $0.contains(".set_surrounding_text(\"你好\", 6, 6)")
      })

    // 5. A deletion around the caret is applied with the commit of its batch.
    #expect(try report.text("after_delete_surrounding") == "你世界")

    // 6. The password field: purpose password (8) with the hidden and sensitive hints (0x40 | 0x80), and no
    //    surrounding text at all, before or after the secret was typed.
    #expect(try report.text("secure_purpose") == "password")
    #expect(try report.text("secure_hint_ok") == "true")
    #expect(try report.text("secure_surrounding_leaked") == "false")
    #expect(
      sent("set_content_type", in: report).contains { $0.contains(".set_content_type(192, 8)") })
    #expect(sent("set_surrounding_text", in: report).allSatisfy { !$0.contains("s3cr3t") })

    // 7. A click on the background blurs the field, and the input method is deactivated.
    #expect(try report.text("deactivated_on_blur") == "true")

    // The driver's socket is closed with it, and Impeller's threads ended with the loop.
    #expect(try report.text("ime_socket_closed") == "true")
    #expect(try report.text("graphics_threads_left") == "[]")
  }
}
