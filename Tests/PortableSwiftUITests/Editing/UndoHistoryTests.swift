import PortableSwiftUI
import Testing

@Suite struct UndoHistoryTests {
  @Test func `record undo and redo traverse snapshots and clear redo on new edit`() {
    var history = UndoHistory<String>()
    #expect(!history.canUndo)
    #expect(!history.canRedo)
    #expect(history.undoCount == 0)
    #expect(history.redoCount == 0)

    history.record(before: "one")
    history.record(before: "two")
    #expect(history.undoCount == 2)
    #expect(history.canUndo)
    #expect(!history.canRedo)

    #expect(history.undo(current: "three") == "two")
    #expect(history.undoCount == 1)
    #expect(history.redoCount == 1)

    #expect(history.undo(current: "two") == "one")
    #expect(history.undoCount == 0)
    #expect(history.redoCount == 2)
    #expect(history.undo(current: "one") == nil)

    #expect(history.redo(current: "one") == "two")
    #expect(history.undoCount == 1)
    #expect(history.redoCount == 1)

    // Recording a new edit discards remaining redo entries.
    history.record(before: "two")
    #expect(!history.canRedo)
    #expect(history.redoCount == 0)
    #expect(history.undoCount == 2)
    #expect(history.redo(current: "branch") == nil)
  }

  @Test func `typing coalescing merges adjacent runs and breaks on boundaries`() {
    var history = UndoHistory<String>()

    // First typing run: "" -> "a" -> "ab" -> "abc" merges into a single entry storing "".
    history.record(before: "", coalescingGroup: .typing)
    history.record(before: "a", coalescingGroup: .typing)
    history.record(before: "ab", coalescingGroup: .typing)
    #expect(history.undoCount == 1)

    // Explicit boundary starts a new run.
    history.breakCoalescing()
    history.record(before: "abc", coalescingGroup: .typing)
    history.record(before: "abcd", coalescingGroup: .typing)
    #expect(history.undoCount == 2)

    // A nil group (e.g. paste or deletion) records an atomic entry and breaks coalescing.
    history.record(before: "abcde", coalescingGroup: nil)
    #expect(history.undoCount == 3)
    history.record(before: "abcde!", coalescingGroup: .typing)
    #expect(history.undoCount == 4)

    // A different custom group also starts a fresh entry.
    history.record(before: "abcde!x", coalescingGroup: .custom("replace"))
    history.record(before: "abcde!xy", coalescingGroup: .custom("replace"))
    #expect(history.undoCount == 5)

    #expect(history.undo(current: "abcde!xyz") == "abcde!x")
    #expect(history.undo(current: "abcde!x") == "abcde!")
    #expect(history.undo(current: "abcde!") == "abcde")
    #expect(history.undo(current: "abcde") == "abc")
    #expect(history.undo(current: "abc") == "")
    #expect(!history.canUndo)
  }

  @Test func `bounded entry count evicts oldest snapshots over 1000 edits`() {
    let cap = 50
    var history = UndoHistory<String>(maxEntryCount: cap, maxMemoryBytes: 1_048_576)

    for step in 0..<1_000 {
      history.record(before: "state-\(step)", coalescingGroup: nil)
      #expect(history.undoCount <= cap)
    }

    #expect(history.undoCount == cap)

    // Undoing `cap` times walks strictly backward from 999 down to 950 (oldest 0..<950 evicted).
    var current = "state-1000"
    for expected in stride(from: 999, through: 1_000 - cap, by: -1) {
      let restored = history.undo(current: current)
      #expect(restored == "state-\(expected)")
      #expect(history.redoCount <= cap)
      current = restored ?? ""
    }
    #expect(!history.canUndo)
    #expect(history.redoCount == cap)

    // Redoing walks strictly forward back to state-1000.
    for expected in (1_000 - cap + 1)...1_000 {
      let restored = history.redo(current: current)
      #expect(restored == "state-\(expected)")
      #expect(history.undoCount <= cap)
      current = restored ?? ""
    }
    #expect(!history.canRedo)
    #expect(history.undoCount == cap)
  }

  @Test func `bounded memory byte budget holds strictly over 1000 edits and undo redo`() {
    let byteBudget = 256
    var history = UndoHistory<String>(maxEntryCount: 500, maxMemoryBytes: byteBudget)

    for step in 0..<1_000 {
      let payload = String(repeating: "x", count: 30) + "-\(step)"
      history.record(before: payload, coalescingGroup: nil)
      #expect(history.memoryUsageBytes <= byteBudget)
      #expect(history.undoMemoryBytes <= byteBudget)
    }

    #expect(history.undoCount > 0)
    #expect(history.memoryUsageBytes <= byteBudget)

    // Undo and redo transitions also preserve the combined byte budget strictly.
    var current = String(repeating: "y", count: 64)
    while let previous = history.undo(current: current) {
      #expect(history.memoryUsageBytes <= byteBudget)
      current = previous
    }
    while let next = history.redo(current: current) {
      #expect(history.memoryUsageBytes <= byteBudget)
      current = next
    }
  }

  @Test func `oversized single snapshot and zero capacity keep invariants intact`() {
    var smallBudget = UndoHistory<String>(maxEntryCount: 10, maxMemoryBytes: 16)
    smallBudget.record(before: "short")
    #expect(smallBudget.undoCount == 1)
    #expect(smallBudget.memoryUsageBytes == 5)

    // A snapshot larger than maxMemoryBytes is dropped cleanly without exceeding the budget.
    smallBudget.record(before: String(repeating: "z", count: 32), coalescingGroup: .typing)
    #expect(smallBudget.undoCount == 0)
    #expect(smallBudget.memoryUsageBytes == 0)

    // Coalescing reset after drop so the next fitting snapshot is still recorded.
    smallBudget.record(before: "fit", coalescingGroup: .typing)
    #expect(smallBudget.undoCount == 1)
    #expect(smallBudget.memoryUsageBytes == 3)

    smallBudget.clear()
    #expect(smallBudget.undoCount == 0)
    #expect(smallBudget.redoCount == 0)
    #expect(smallBudget.memoryUsageBytes == 0)

    var disabled = UndoHistory<String>(maxEntryCount: 0, maxMemoryBytes: 1024)
    disabled.record(before: "ignored")
    #expect(!disabled.canUndo)
    #expect(disabled.memoryUsageBytes == 0)
  }

  @Test
  func
    `evicted snapshots release heap references immediately and preserve equality across compaction`()
  {
    final class PayloadBox: Equatable, Sendable {
      let id: Int
      let undoMemoryCost: Int
      init(id: Int, cost: Int) {
        self.id = id
        self.undoMemoryCost = cost
      }
      static func == (lhs: PayloadBox, rhs: PayloadBox) -> Bool {
        lhs.id == rhs.id && lhs.undoMemoryCost == rhs.undoMemoryCost
      }
    }

    struct BoxSnapshot: Equatable, Sendable, UndoSnapshotCost {
      let box: PayloadBox
      var undoMemoryCost: Int { box.undoMemoryCost }
    }

    var history = UndoHistory<BoxSnapshot>(maxEntryCount: 2, maxMemoryBytes: 1_000)
    weak var firstBox: PayloadBox?
    weak var secondBox: PayloadBox?

    do {
      let b1 = PayloadBox(id: 1, cost: 400)
      let b2 = PayloadBox(id: 2, cost: 400)
      firstBox = b1
      secondBox = b2
      history.record(before: BoxSnapshot(box: b1))
      history.record(before: BoxSnapshot(box: b2))
    }

    #expect(firstBox != nil)
    #expect(secondBox != nil)

    // Recording a third snapshot evicts the first immediately (well before 64 compactions);
    // its strong reference must be cleared right away.
    history.record(before: BoxSnapshot(box: PayloadBox(id: 3, cost: 400)))
    #expect(firstBox == nil)
    #expect(secondBox != nil)

    // Verify equality and hashing stay consistent after >64 evictions (compaction boundary).
    var evicted = UndoHistory<String>(maxEntryCount: 4, maxMemoryBytes: 1_024)
    for step in 0..<150 {
      evicted.record(before: "item-\(step)")
    }
    var fresh = UndoHistory<String>(maxEntryCount: 4, maxMemoryBytes: 1_024)
    for step in 146..<150 {
      fresh.record(before: "item-\(step)")
    }
    #expect(evicted == fresh)
    #expect(Set([evicted, fresh]).count == 1)
  }
}
