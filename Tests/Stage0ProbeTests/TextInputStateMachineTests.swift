import PortableSwiftUI
import PortableSwiftUIPlatform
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

  @Test func deleteSurroundingTextIsAppliedBeforeTheCommitOfTheBatchItCameWith() {
    var ime = TextInputStateMachine()
    ime.enter()
    ime.setEnabled(true)
    ime.recordCommitRequest(cursorRectangle: Rect(x: 10, y: 20, width: 1, height: 16))
    #expect(ime.commitCount == 1)

    // The input method deletes the committed "ni" (2 bytes before the caret) and commits "你" in answer to the one
    // commit sent: the serial matches, so the deletion is applied, before the commit as the protocol orders.
    ime.receiveDeleteSurroundingText(before: 2, after: 0)
    ime.receiveCommit(text: "你")
    #expect(
      ime.done(serial: 1) == [
        .textDeleteSurrounding(beforeUTF8: 2, afterUTF8: 0), .textCommitted("你"),
      ])
    #expect(ime.commitCount == 1)

    // A deletion alone is delivered too, and the pending counts are reset after done.
    ime.receiveDeleteSurroundingText(before: 0, after: 3)
    #expect(ime.done(serial: 1) == [.textDeleteSurrounding(beforeUTF8: 0, afterUTF8: 3)])
    let nothing = ime.done(serial: 1)
    #expect(nothing.isEmpty)

    // A deletion with a preedit in the same batch: deletion first, then the preedit.
    ime.receiveDeleteSurroundingText(before: 1, after: 1)
    ime.receivePreedit(text: "ㄋ", cursorBegin: 3, cursorEnd: 3)
    let caret = TextPosition(endOf: "ㄋ")
    #expect(
      ime.done(serial: 1)
        == [
          .textDeleteSurrounding(beforeUTF8: 1, afterUTF8: 1),
          .textComposing("ㄋ", selection: TextRange(caret, caret)),
        ])
  }

  @Test func deleteSurroundingTextIsIgnoredWhenItsSerialIsNotTheCountOfCommits() {
    var ime = TextInputStateMachine()
    ime.enter()
    ime.setEnabled(true)
    ime.recordCommitRequest(cursorRectangle: Rect(x: 10, y: 20, width: 1, height: 16))
    ime.recordCommitRequest(cursorRectangle: Rect(x: 30, y: 20, width: 1, height: 16))
    #expect(ime.commitCount == 2)

    // The input method answered the first commit after the second was sent: the text it saw is not the text now, so
    // its deletion is dropped, while what the user typed is still applied.
    ime.receiveDeleteSurroundingText(before: 5, after: 0)
    ime.receiveCommit(text: "好")
    #expect(ime.done(serial: 1) == [.textCommitted("好")])

    // The matching serial applies the deletion.
    ime.receiveDeleteSurroundingText(before: 5, after: 0)
    #expect(ime.done(serial: 2) == [.textDeleteSurrounding(beforeUTF8: 5, afterUTF8: 0)])
    // A serial past the count is stale too.
    ime.receiveDeleteSurroundingText(before: 5, after: 0)
    let stale = ime.done(serial: 3)
    #expect(stale.isEmpty)

    // Zero counts are no deletion at all.
    ime.receiveDeleteSurroundingText(before: 0, after: 0)
    let zero = ime.done(serial: 2)
    #expect(zero.isEmpty)

    // A preedit is applied whatever the serial, as a commit is.
    ime.receivePreedit(text: "ㄋㄧ", cursorBegin: 6, cursorEnd: 6)
    let caret = TextPosition(endOf: "ㄋㄧ")
    #expect(
      ime.done(serial: 1) == [.textComposing("ㄋㄧ", selection: TextRange(caret, caret))])
    #expect(ime.hasActivePreedit)
  }

  @Test func recordCommitRequestKeepsThePurposeAndSurroundingTextSentWithIt() {
    var ime = TextInputStateMachine()
    let surrounding = TextInputSurroundingText(text: "Greet ", cursorUTF8: 6, anchorUTF8: 0)
    ime.recordCommitRequest(
      cursorRectangle: Rect(x: 1, y: 2, width: 3, height: 4), purpose: .search)
    #expect(ime.lastPurpose == .search)
    #expect(ime.lastSurroundingText == nil)

    ime.recordCommitRequest(cursorRectangle: nil, surroundingText: .some(surrounding))
    #expect(ime.lastSurroundingText == surrounding)
    #expect(ime.lastPurpose == .search)
    #expect(ime.cursorRectangle == Rect(x: 1, y: 2, width: 3, height: 4))
    #expect(ime.commitCount == 2)

    // A password's state is one that sends no surrounding text: `.some(nil)`, kept apart from "not given".
    ime.recordCommitRequest(cursorRectangle: nil, purpose: .password, surroundingText: .some(nil))
    #expect(ime.lastPurpose == .password)
    #expect(ime.lastSurroundingText == nil)
    ime.recordCommitRequest(cursorRectangle: nil, surroundingText: .some(surrounding))
    #expect(ime.lastSurroundingText == surrounding)
    ime.recordCommitRequest(cursorRectangle: nil, surroundingText: .some(nil))
    #expect(ime.lastSurroundingText == nil)
    #expect(ime.commitCount == 5)
  }

  @Test func enterKeepsTheEnabledStateSoThatItIsSentAgain() {
    var ime = TextInputStateMachine()
    let rect = Rect(x: 120, y: 92, width: 2, height: 18)
    let surrounding = TextInputSurroundingText(text: "ab", cursorUTF8: 2, anchorUTF8: 0)

    // Enabled and committed before the input method entered any surface.
    ime.setEnabled(true)
    ime.recordCommitRequest(
      cursorRectangle: rect, purpose: .normal, surroundingText: .some(surrounding))
    #expect(!ime.isFocused)

    ime.enter()
    #expect(ime.isFocused)
    #expect(ime.isEnabled)
    #expect(ime.cursorRectangle == rect)
    #expect(ime.lastPurpose == .normal)
    #expect(ime.lastSurroundingText == surrounding)

    // Leaving keeps the wish; a stale preedit is dropped on the way out.
    ime.receivePreedit(text: "ㄋ", cursorBegin: 3, cursorEnd: 3)
    let composing = ime.done(serial: 1)
    #expect(composing.count == 1)
    #expect(ime.leave() == [.textComposing("", selection: nil)])
    #expect(!ime.isFocused)
    #expect(ime.isEnabled)
    #expect(ime.cursorRectangle == rect)
    #expect(ime.lastSurroundingText == surrounding)

    // The next enter sends it again: the state is whole, and nothing is pending.
    ime.enter()
    #expect(ime.isFocused)
    #expect(ime.isEnabled)
    #expect(ime.cursorRectangle == rect)
    #expect(ime.lastSurroundingText == surrounding)
    let idle = ime.done(serial: 1)
    #expect(idle.isEmpty)

    // Disabling drops the enabled state; the next enter has nothing to send.
    ime.setEnabled(false)
    _ = ime.leave()
    ime.enter()
    #expect(!ime.isEnabled)
  }
}
