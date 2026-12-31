/// Events injected by tests in place of compositor/IME states that a headless test compositor cannot synthesize on cue.
package enum SimulatedEvent: Sendable {
  /// Wayland `zwp_text_input_v3` double-buffered sequence: optional `preedit_string` (UTF-8 byte offsets), optional
  /// `commit_string`, followed by `done`.
  case textInputBatch(
    preedit: (text: String, cursorBegin: Int32, cursorEnd: Int32)?, commit: String?)
  /// Wayland `XDG_TOPLEVEL_STATE_SUSPENDED` transition.
  case suspended(Bool)
  /// Wayland `wp_fractional_scale_v1.preferred_scale` update (120ths, e.g. 150 = 1.25x, 180 = 1.5x, 240 = 2.0x).
  case fractionalScale(UInt32)
}
