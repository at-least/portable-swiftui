import Observation
import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// The node of `root` whose label is `label`, depth first.
private func findNode(label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label: label, in: child) { return found }
  }
  return nil
}

/// The node of `root` with `role` and `value`, depth first.
private func findNode(
  role: AccessibilityRole, value: String? = nil, in root: AccessibilityNode
) -> AccessibilityNode? {
  if root.info.role == role, root.info.value == value { return root }
  for child in root.children {
    if let found = findNode(role: role, value: value, in: child) { return found }
  }
  return nil
}

/// The node of `root` with `role`, whatever its value, depth first.
private func findNode(role: AccessibilityRole, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.role == role { return root }
  for child in root.children {
    if let found = findNode(role: role, in: child) { return found }
  }
  return nil
}

/// The rectangles `ops` fills with rounded corners, in order: a progress bar's track, then its
/// sweep indicator, each a gradient of one color so that it snaps to device pixels.
private func roundedFills(_ ops: [DrawOp]) -> [Rect] {
  ops.compactMap { op in
    switch op {
    case .fillRoundedRect(let rect, _, _):
      rect
    case .fillLinearGradient(let rect, _, _, _, _, let stops)
    where stops.allSatisfy({ $0.color == stops.first?.color }):
      rect
    default:
      nil
    }
  }
}

private func midX(_ rect: Rect) -> Double {
  (rect.x + rect.maxX) / 2
}

/// What `SequoiaToggleRenderer` draws for a toggle mounted at rest with `isOn`, as the graph draws
/// it: the graph's own measurer, the Light theme, the regular size, and no hover, press or focus.
@MainActor
private func toggleDrawOps(
  label: String, isOn: Bool, style: SequoiaToggleStyle, thumbProgress: Double?, frame: Rect
) -> [DrawOp] {
  SequoiaToggleRenderer().render(
    label: label,
    isOn: isOn,
    style: style,
    thumbProgress: thumbProgress,
    size: .regular,
    state: .normal,
    frame: frame,
    theme: .light,
    textMeasurer: FixedWidthTextMeasurer()
  ).drawOps
}

/// What controls draw when they mount, and what the tracks they start by `reconcileAnimations(in:)` move in them: a
/// toggle mounts with its thumb at the end `isOn` names and nothing ticking, and the thumb of a switch slides from
/// where it is to the end a change names; a progress view lays out one bar and tells its label and value to assistive
/// technology, and an indeterminate one sweeps or turns by itself from its first tick.
@MainActor
@Suite struct ControlAnimationTests {
  private let surfaceSize = Size(width: 240, height: 40)

  /// The progress of the switch's thumb at `elapsed` seconds into its slide.
  private func thumbProgress(at elapsed: Double) -> Double {
    ToggleThumbAnimation.animation.evaluate(elapsed: elapsed).progress
  }

  @Test
  func
    `a Toggle mounts at rest with its thumb at the end isOn names, as a switch and as a checkbox`()
    throws
  {
    for style in [SequoiaToggleStyle.switch, .checkbox] {
      for isOn in [false, true] {
        let graph = ViewGraph()
        let surface = graph.addSurface(
          Toggle("Auto Save", isOn: .constant(isOn)).toggleStyle(style))
        let ops = graph.render(surface: surface, in: surfaceSize)
        let node = try #require(
          graph.accessibilityTree(for: surface).flatMap { findNode(label: "Auto Save", in: $0) })
        #expect(node.info.value == (isOn ? "on" : "off"))

        // At rest: nothing ticks, and the thumb is where the renderer puts it at `isOn`'s end.
        #expect(!graph.hasActiveAnimations(for: surface))
        #expect(!graph.tickAnimations(surface: surface, at: 1))
        let frame = node.info.bounds
        func drawn(thumbProgress: Double?) -> [DrawOp] {
          toggleDrawOps(
            label: "Auto Save", isOn: isOn, style: style, thumbProgress: thumbProgress, frame: frame
          )
        }
        #expect(ops == drawn(thumbProgress: isOn ? 1 : 0))
        #expect(ops == drawn(thumbProgress: nil))
        #expect(ops != drawn(thumbProgress: isOn ? 0 : 1))
      }
    }
  }

  @Test
  func
    `a Toggle of a label of other views mounts its indicator at rest with its thumb at the end isOn names`()
    throws
  {
    for style in [SequoiaToggleStyle.switch, .checkbox] {
      for isOn in [false, true] {
        let graph = ViewGraph()
        let surface = graph.addSurface(
          Toggle(isOn: .constant(isOn)) { EmptyView() }.toggleStyle(style))
        let ops = graph.render(surface: surface, in: surfaceSize)
        // The indicator, not the tap the label's gesture leaves on the empty label beside it.
        let indicator = try #require(
          graph.accessibilityTree(for: surface).flatMap {
            findNode(role: .button, value: isOn ? "on" : "off", in: $0)
          })
        #expect(indicator.info.label == "")

        #expect(!graph.hasActiveAnimations(for: surface))
        #expect(!graph.tickAnimations(surface: surface, at: 1))
        // The label draws nothing, so the surface draws the indicator alone.
        let frame = indicator.info.bounds
        func drawn(thumbProgress: Double?) -> [DrawOp] {
          toggleDrawOps(
            label: "", isOn: isOn, style: style, thumbProgress: thumbProgress, frame: frame)
        }
        #expect(ops == drawn(thumbProgress: isOn ? 1 : 0))
        #expect(ops != drawn(thumbProgress: isOn ? 0 : 1))
      }
    }
  }

  @Test
  func
    `the thumb of a switch slides from where it is to the end isOn names as the binding changes, and rests at each end`()
    throws
  {
    // A switch bound to an observed model, so that a change reconciles the view.
    let model = SwitchModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Toggle("Auto Save", isOn: Bindable(model).isOn).toggleStyle(.switch))
    func frame() throws -> [DrawOp] { graph.render(surface: surface, in: surfaceSize) }
    let off = try frame()
    let node = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Auto Save", in: $0) })
    let bounds = node.info.bounds
    func drawn(_ thumbProgress: Double?) -> [DrawOp] {
      toggleDrawOps(
        label: "Auto Save", isOn: model.isOn, style: .switch, thumbProgress: thumbProgress,
        frame: bounds)
    }
    // At rest, off: nothing ticks and the thumb is at the off end.
    #expect(off == drawn(nil))
    #expect(!graph.hasActiveAnimations(for: surface))

    // Turned on: the track starts where the thumb rested, so the frame of the change is the one at rest off, the
    // accessibility value says on at once, and the surface ticks. The track starts at the first tick: no jump.
    model.isOn = true
    #expect(try frame() == off)
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Auto Save", in: $0) }?.info
        .value
        == "on")
    #expect(graph.tickAnimations(surface: surface, at: 0))
    #expect(try frame() == off)
    // An eighth of a second in, the thumb is as far along as the spring is then; at rest on once it arrives.
    #expect(graph.tickAnimations(surface: surface, at: 0.125))
    #expect(try frame() == drawn(thumbProgress(at: 0.125)))
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(graph.tickAnimations(surface: surface, at: 5))
    #expect(!graph.hasActiveAnimations(for: surface))
    let onResting = try frame()
    #expect(onResting == drawn(nil))
    #expect(onResting != off)

    // Turned off from rest: the thumb sets out from the on end, the frame of the change being the one at rest on,
    // and an eighth of a second in it is turned back on, through a plain binding reconciled by hand: the track
    // restarts from where the thumb is then, and it arrives at on, the frame it had at rest on.
    model.isOn = false
    #expect(try frame() == onResting)
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(graph.tickAnimations(surface: surface, at: 6))
    #expect(try frame() == onResting)
    #expect(graph.tickAnimations(surface: surface, at: 6.125))
    let out = 1 - thumbProgress(at: 0.125)
    #expect(try frame() == drawn(out))
    graph.updateSurface(
      surface, with: Toggle("Auto Save", isOn: .constant(true)).toggleStyle(.switch))
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(
      graph.render(surface: surface, in: surfaceSize)
        == toggleDrawOps(
          label: "Auto Save", isOn: true, style: .switch, thumbProgress: out, frame: bounds))
    #expect(graph.tickAnimations(surface: surface, at: 6.25))
    let back = out + (1 - out) * thumbProgress(at: 0.125)
    #expect(
      graph.render(surface: surface, in: surfaceSize)
        == toggleDrawOps(
          label: "Auto Save", isOn: true, style: .switch, thumbProgress: back, frame: bounds))
    #expect(graph.tickAnimations(surface: surface, at: 10))
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(graph.render(surface: surface, in: surfaceSize) == onResting)
  }

  @Test func `a checkbox changes at once: no track starts as its binding changes`()
    throws
  {
    let model = SwitchModel()
    let graph = ViewGraph()
    let surface = graph.addSurface(
      Toggle("Auto Save", isOn: Bindable(model).isOn).toggleStyle(.checkbox))
    let off = graph.render(surface: surface, in: surfaceSize)
    let node = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Auto Save", in: $0) })
    let bounds = node.info.bounds
    #expect(
      off
        == toggleDrawOps(
          label: "Auto Save", isOn: false, style: .checkbox, thumbProgress: nil, frame: bounds))
    model.isOn = true
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(
      graph.render(surface: surface, in: surfaceSize)
        == toggleDrawOps(
          label: "Auto Save", isOn: true, style: .checkbox, thumbProgress: nil, frame: bounds))
  }

  @Test
  func
    `ProgressView's initializers lay out one bar and tell its label and value to assistive technology`()
    throws
  {
    let metrics = SequoiaTheme.light.metrics(for: .regular)
    let cases: [(spelling: String, view: ProgressView, label: String, value: String)] = [
      ("ProgressView()", ProgressView(), "", "indeterminate"),
      ("ProgressView(\"Loading…\")", ProgressView("Loading…"), "Loading…", "indeterminate"),
      ("ProgressView(value: 0.4, total: 1.0)", ProgressView(value: 0.4, total: 1.0), "", "40%"),
      ("ProgressView(value: 0.4)", ProgressView(value: 0.4), "", "40%"),
      ("ProgressView(value: nil)", ProgressView(value: nil), "", "indeterminate"),
      ("ProgressView(value: 25, total: 50)", ProgressView(value: 25, total: 50), "", "50%"),
      (
        "ProgressView(value: 0.4) { Text(\"Loading…\") }",
        ProgressView(value: 0.4) { Text("Loading…") }, "Loading…", "40%"
      ),
      (
        "ProgressView(value: nil) { Text(\"Loading…\") }",
        ProgressView(value: nil) { Text("Loading…") }, "Loading…", "indeterminate"
      ),
      (
        "ProgressView(\"Upload\", value: 25, total: 50, style: .linear)",
        ProgressView("Upload", value: 25, total: 50, style: .linear), "Upload", "50%"
      ),
      (
        "ProgressView(\"Syncing\", value: nil, style: .linear)",
        ProgressView("Syncing", value: nil, style: .linear), "Syncing", "indeterminate"
      ),
    ]
    for testCase in cases {
      let graph = ViewGraph()
      let surface = graph.addSurface(testCase.view)
      let ops = graph.render(surface: surface, in: surfaceSize)
      // An indeterminate view sweeps by itself from its first tick, so its surface animates from the mount; a
      // determinate one rests.
      #expect(
        graph.hasActiveAnimations(for: surface) == (testCase.value == "indeterminate"),
        "\(testCase.spelling): animates at mount where indeterminate")
      let tree = try #require(
        graph.accessibilityTree(for: surface), "\(testCase.spelling) has a tree")
      let node = try #require(
        findNode(role: .group, in: tree),
        "\(testCase.spelling) is one group to assistive technology")
      #expect(node.info.label == testCase.label, "\(testCase.spelling): label")
      #expect(node.info.value == testCase.value, "\(testCase.spelling): value")
      #expect(node.info.actions.isEmpty, "\(testCase.spelling): actions")
      // As wide as it is proposed, and one bar high.
      #expect(node.info.bounds.width == surfaceSize.width, "\(testCase.spelling): width")
      #expect(node.info.bounds.height == metrics.progressHeight, "\(testCase.spelling): height")
      #expect(!ops.isEmpty, "\(testCase.spelling): draws")
    }
  }

  @Test
  func
    `an indeterminate ProgressView sweeps by itself: out of its track at mount, across its middle at the half second and wrapped back at the second`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ProgressView("Syncing").frame(width: 200, height: 12))
    let resting = graph.render(surface: surface, in: surfaceSize)
    let node = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Syncing", in: $0) })
    #expect(node.info.value == "indeterminate")
    #expect(node.info.bounds.width == 200)
    let trackRect = try #require(roundedFills(resting).first)

    /// What the renderer draws at `phase`.
    func drawn(at phase: Double) -> [DrawOp] {
      SequoiaProgressRenderer().render(
        label: "Syncing", value: .indeterminate(phase: phase), size: .regular, appearsActive: true,
        frame: node.info.bounds, theme: .light
      ).drawOps
    }
    func tick(_ time: Double) -> [DrawOp] {
      #expect(graph.tickAnimations(surface: surface, at: time))
      return graph.render(surface: surface, in: surfaceSize)
    }
    // Mounted, the track runs from the first tick: the sweep waits out of the track, to the left of it, at phase 0,
    // and nothing jumps at the first tick.
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(resting == drawn(at: 0))
    #expect(tick(0) == resting)
    let waiting = try #require(roundedFills(resting).last)
    #expect(waiting.maxX == trackRect.x)
    #expect(waiting.height == trackRect.height)

    // A quarter second in it is a quarter of the way, rightwards; at the half it is over the middle of the track; at
    // the second the sweep has wrapped back to phase 0, and it goes on from there as long as the view is mounted.
    let quarter = tick(0.25)
    #expect(quarter == drawn(at: 0.25))
    #expect(try #require(roundedFills(quarter).last).x > waiting.x)
    let middle = tick(0.5)
    #expect(middle == drawn(at: 0.5))
    #expect(midX(try #require(roundedFills(middle).last)) == midX(trackRect))
    #expect(tick(1) == resting)
    #expect(tick(1.25) == quarter)
    #expect(tick(600.5) == middle)
    #expect(graph.hasActiveAnimations(for: surface))
  }

  @Test
  func
    `a circular indeterminate ProgressView turns by itself, the same track moving its ticks, and never rests while mounted`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ProgressView("Syncing").progressViewStyle(.circular))
    let resting = graph.render(surface: surface, in: surfaceSize)
    let node = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Syncing", in: $0) })
    #expect(node.info.value == "indeterminate")
    func drawn(at phase: Double) -> [DrawOp] {
      SequoiaProgressRenderer().renderCircular(
        label: "Syncing", value: .indeterminate(phase: phase), size: .regular, appearsActive: true,
        frame: node.info.bounds, theme: .light
      ).drawOps
    }
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(resting == drawn(at: 0))
    #expect(graph.tickAnimations(surface: surface, at: 0))
    #expect(graph.render(surface: surface, in: surfaceSize) == resting)
    #expect(graph.tickAnimations(surface: surface, at: 0.5))
    let half = graph.render(surface: surface, in: surfaceSize)
    #expect(half == drawn(at: 0.5))
    #expect(half != resting)
    for time in [1.0, 2.0, 3600.0] {
      #expect(graph.tickAnimations(surface: surface, at: time))
      #expect(graph.hasActiveAnimations(for: surface))
    }
    #expect(graph.render(surface: surface, in: surfaceSize) == resting)
  }

  @Test
  func
    `an indeterminate ProgressView rests as it turns determinate, and its track ends as it is unmounted`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ProgressView(value: nil).progressViewStyle(.circular))
    _ = graph.render(surface: surface, in: surfaceSize)
    #expect(graph.hasActiveAnimations(for: surface))
    #expect(graph.tickAnimations(surface: surface, at: 0.25))

    // Determinate: the track is cancelled, its value gone, the bar drawn for the value, and nothing ticks.
    graph.updateSurface(surface, with: ProgressView(value: 0.4))
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 0.5))
    let determinate = graph.render(surface: surface, in: surfaceSize)
    let node = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(role: .group, in: $0) })
    #expect(node.info.value == "40%")
    #expect(
      determinate
        == SequoiaProgressRenderer().render(
          label: "", value: .determinate(0.4), size: .regular, appearsActive: true,
          frame: node.info.bounds, theme: .light
        ).drawOps)

    // Indeterminate again, then taken away: the track ends with the node, and the surface is at rest.
    graph.updateSurface(surface, with: ProgressView(value: nil))
    #expect(graph.hasActiveAnimations(for: surface))
    graph.updateSurface(surface, with: Text("Done"))
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 1))
    // And a surface removed leaves its tracks behind nowhere.
    let other = graph.addSurface(ProgressView(value: nil))
    _ = graph.render(surface: other, in: surfaceSize)
    #expect(graph.hasActiveAnimations(for: other))
    graph.removeSurface(other)
    #expect(!graph.hasActiveAnimations(for: other))
    #expect(graph.drawOps(for: other).isEmpty)
  }
}

/// A switch's value, held as an app holds it.
@Observable @MainActor private final class SwitchModel {
  var isOn = false
}
