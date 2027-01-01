import PortableSwiftUI
import Testing

@Suite struct FocusManagerTests {
  private let first = InteractionID("first")
  private let disabled = InteractionID("disabled")
  private let second = InteractionID("second")
  private let nonFocusable = InteractionID("label")
  private let third = InteractionID("third")

  private func sampleRing() -> [FocusNode] {
    [
      FocusNode(id: first),
      FocusNode(id: disabled, isEnabled: false),
      FocusNode(id: second),
      FocusNode(id: nonFocusable, isFocusable: false),
      FocusNode(id: third),
    ]
  }

  @Test func `tab and shift-tab wrap around while skipping disabled and non-focusable nodes`() {
    var manager = FocusManager(ring: sampleRing())

    #expect(manager.focusNext() == FocusChange(previous: nil, current: first))
    #expect(manager.focusNext() == FocusChange(previous: first, current: second))
    #expect(manager.focusNext() == FocusChange(previous: second, current: third))
    #expect(manager.focusNext() == FocusChange(previous: third, current: first))

    #expect(manager.focusPrevious() == FocusChange(previous: first, current: third))
    #expect(manager.focusPrevious() == FocusChange(previous: third, current: second))
    #expect(manager.focusPrevious() == FocusChange(previous: second, current: first))
  }

  @Test func `shift-tab from unfocused state selects the last focusable node`() {
    var manager = FocusManager(ring: sampleRing())
    #expect(manager.focusPrevious() == FocusChange(previous: nil, current: third))
    #expect(manager.focusedID == third)
  }

  @Test func `programmatic focus rejects disabled or absent targets and clearFocus resets state`() {
    var manager = FocusManager(ring: sampleRing())

    #expect(manager.focus(disabled) == nil)
    #expect(manager.focus(nonFocusable) == nil)
    #expect(manager.focus(InteractionID("missing")) == nil)
    #expect(manager.focusedID == nil)

    #expect(manager.focus(second) == FocusChange(previous: nil, current: second))
    #expect(manager.focus(second) == nil)
    #expect(manager.isFocused(second))

    #expect(manager.clearFocus() == FocusChange(previous: second, current: nil))
    #expect(manager.clearFocus() == nil)
    #expect(manager.focusedID == nil)
  }

  @Test func `windowAppearsActive hides focus ring while preserving logical focus`() {
    var manager = FocusManager(ring: sampleRing(), windowAppearsActive: true)
    manager.focus(second)

    #expect(manager.focusedID == second)
    #expect(manager.effectiveFocusedID == second)
    #expect(manager.showsFocusRing(for: second))

    manager.windowAppearsActive = false
    #expect(manager.focusedID == second)
    #expect(manager.effectiveFocusedID == nil)
    #expect(!manager.showsFocusRing(for: second))

    manager.windowAppearsActive = true
    #expect(manager.effectiveFocusedID == second)
    #expect(manager.showsFocusRing(for: second))
  }

  @Test func `updating the ring clears focus when the focused node disappears or is disabled`() {
    var manager = FocusManager(ring: sampleRing())
    manager.focus(second)

    let changed = manager.setRing([
      FocusNode(id: first),
      FocusNode(id: second, isEnabled: false),
      FocusNode(id: third),
    ])
    #expect(changed == FocusChange(previous: second, current: nil))
    #expect(manager.focusedID == nil)

    // All-disabled ring stays unfocused under Tab/Shift-Tab.
    manager.setRing([FocusNode(id: first, isEnabled: false)])
    #expect(manager.focusNext() == nil)
    #expect(manager.focusPrevious() == nil)
  }
}
