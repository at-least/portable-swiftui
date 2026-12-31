import SwiftOneUI
import SwiftOneUIPlatform
import Testing

/// Verifies Wayland `zwp_text_input_v3` double-buffered preedit/commit/done semantics and UTF-8 byte offset conversion.
struct TextInputStateMachineTests {
  @Test func buffersPreeditAndCommitUntilDoneAndConvertsUTF8ByteOffsets() throws {
    var ime = TextInputStateMachine()
    ime.enter()
    ime.setEnabled(true)

    // Preedit "𠮷好": "𠮷" is 4 UTF-8 bytes (1 scalar, 2 UTF-16 units); "好" is 3 UTF-8 bytes.
    ime.receivePreedit(text: "𠮷好", cursorBegin: 0, cursorEnd: 4)
    #expect(!ime.hasActivePreedit)

    let firstBatch = ime.done(serial: 1)
    let expectedSelection = TextRange(
      try TextPosition(UTF8Offset(0), in: "𠮷好"),
      try TextPosition(UTF8Offset(4), in: "𠮷好"))
    #expect(firstBatch == [.textComposing("𠮷好", selection: expectedSelection)])
    #expect(ime.hasActivePreedit)

    // Atomic commit + replacement preedit in a single done() batch ("ㄋㄧˇ" = 3+3+2 = 8 UTF-8 bytes).
    ime.receiveCommit(text: "你好")
    ime.receivePreedit(text: "ㄋㄧˇ", cursorBegin: 8, cursorEnd: 8)
    let secondBatch = ime.done(serial: 2)
    let endOfBopomofo = TextPosition(endOf: "ㄋㄧˇ")
    #expect(
      secondBatch == [
        .textCommitted("你好"),
        .textComposing("ㄋㄧˇ", selection: TextRange(endOfBopomofo, endOfBopomofo)),
      ])

    // Done with no preedit clears active preedit cleanly.
    let cleared = ime.done(serial: 3)
    #expect(cleared == [.textComposing("", selection: nil)])
    #expect(!ime.hasActivePreedit)
  }

  @Test func hiddenCursorAndLeaveResetPreedit() {
    var ime = TextInputStateMachine()
    ime.enter()
    ime.receivePreedit(text: "漢字", cursorBegin: -1, cursorEnd: -1)
    let first = ime.done(serial: 1)
    #expect(first == [.textComposing("漢字", selection: nil)])
    #expect(ime.hasActivePreedit)

    // Leaving focus must clear active preedit per zwp_text_input_v3.leave.
    let leaveEvents = ime.leave()
    #expect(leaveEvents == [.textComposing("", selection: nil)])
    #expect(!ime.hasActivePreedit)
    let secondLeave = ime.leave()
    #expect(secondLeave.isEmpty)
  }

  @Test func recordsCursorRectangleAndCommitCount() {
    var ime = TextInputStateMachine()
    let rect = Rect(x: 120, y: 92, width: 2, height: 18)
    ime.recordCommitRequest(cursorRectangle: rect)
    #expect(ime.cursorRectangle == rect)
    #expect(ime.commitCount == 1)
  }
}
