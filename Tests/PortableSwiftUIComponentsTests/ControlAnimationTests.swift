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

/// What controls draw when they mount, and what a track of the surface's `AnimationTicker` moves in
/// them: a toggle mounts with its thumb at the end `isOn` names and nothing ticking, a progress view
/// lays out one bar and tells its label and value to assistive technology, and the indeterminate
/// sweep follows its track's phase.
@MainActor
@Suite struct ControlAnimationTests {
  private let surfaceSize = Size(width: 240, height: 40)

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
      #expect(!graph.hasActiveAnimations(for: surface), "\(testCase.spelling): rests at mount")
    }
  }

  @Test
  func
    `an indeterminate ProgressView's sweep waits out of its track at phase 0, crosses its middle at 0.5 and wraps back`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ProgressView("Syncing").frame(width: 200, height: 12))
    _ = graph.render(surface: surface, in: surfaceSize)
    let node = try #require(
      graph.accessibilityTree(for: surface).flatMap { findNode(label: "Syncing", in: $0) })
    #expect(node.info.value == "indeterminate")
    #expect(node.info.bounds.width == 200)
    let track = ProgressView.indeterminatePhaseTrackID

    /// The frame at `phase`: a track from `phase` to itself holds it on the surface without animating.
    func frame(at phase: Double) -> [DrawOp] {
      graph.startAnimation(
        surface: surface, id: track, from: phase, to: phase, animation: .linear(duration: 1), at: 0)
      #expect(!graph.hasActiveAnimations(for: surface))
      return graph.render(surface: surface, in: surfaceSize)
    }
    func indicator(of ops: [DrawOp]) throws -> Rect {
      try #require(roundedFills(ops).last)
    }

    let trackRect = try #require(roundedFills(graph.drawOps(for: surface)).first)
    let resting = frame(at: 0)
    let waiting = try indicator(of: resting)
    // Hidden to the left of the track, its right edge where the track begins.
    #expect(waiting.maxX == trackRect.x)
    #expect(waiting.height == trackRect.height)
    let quarter = try indicator(of: frame(at: 0.25))
    let middle = try indicator(of: frame(at: 0.5))
    let threeQuarters = try indicator(of: frame(at: 0.75))
    // Rightwards across the track, the same width all the way, and over its middle at the half.
    #expect(waiting.x < quarter.x)
    #expect(quarter.x < middle.x)
    #expect(middle.x < threeQuarters.x)
    #expect(waiting.width == quarter.width)
    #expect(quarter.width == middle.width)
    #expect(middle.width == threeQuarters.width)
    #expect(midX(middle) == midX(trackRect))
    // Phase 1 is phase 0 again, and a phase past 1 or below 0 is its wrap into 0..<1.
    #expect(frame(at: 1) == resting)
    #expect(frame(at: 2) == resting)
    #expect(frame(at: -1) == resting)
    #expect(frame(at: 1.25) != resting)
    #expect(frame(at: 1.25) == frame(at: 0.25))
    #expect(frame(at: -0.75) == frame(at: 0.25))
    #expect(frame(at: 1.5) == frame(at: 0.5))
    #expect(frame(at: -0.5) == frame(at: 0.5))
    #expect(frame(at: -0.25) == frame(at: 0.75))
  }

  @Test
  func
    `an indeterminate ProgressView's track carries its sweep from 0 to 1, and the surface rests once it settles`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(ProgressView("Syncing").frame(width: 200, height: 12))
    let resting = graph.render(surface: surface, in: surfaceSize)
    let trackRect = try #require(roundedFills(resting).first)

    graph.startAnimation(
      surface: surface, id: ProgressView.indeterminatePhaseTrackID, from: 0, to: 1,
      animation: .linear(duration: 1), at: 0)
    #expect(graph.hasActiveAnimations(for: surface))
    // The sweep starts where the bar rested: no jump at the first frame.
    #expect(graph.render(surface: surface, in: surfaceSize) == resting)

    #expect(graph.tickAnimations(surface: surface, at: 0.5))
    #expect(graph.hasActiveAnimations(for: surface))
    let middle = try #require(roundedFills(graph.render(surface: surface, in: surfaceSize)).last)
    #expect(midX(middle) == midX(trackRect))

    // The track ends at 1, which is where the sweep wrapped back to, and nothing ticks after it.
    #expect(graph.tickAnimations(surface: surface, at: 1))
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(graph.render(surface: surface, in: surfaceSize) == resting)
    #expect(!graph.tickAnimations(surface: surface, at: 1.5))
    #expect(!graph.hasActiveAnimations(for: surface))
  }

  @Test func `removing a surface leaves none of its animation tracks behind`() {
    let graph = ViewGraph()
    let surface = graph.addSurface(ProgressView("Syncing").frame(width: 200, height: 12))
    _ = graph.render(surface: surface, in: surfaceSize)
    graph.startAnimation(
      surface: surface, id: ProgressView.indeterminatePhaseTrackID, from: 0, to: 1,
      animation: .linear(duration: 10), at: 0)
    #expect(graph.hasActiveAnimations(for: surface))

    graph.removeSurface(surface)
    #expect(!graph.hasActiveAnimations(for: surface))
    #expect(!graph.tickAnimations(surface: surface, at: 1))
    #expect(graph.drawOps(for: surface).isEmpty)
  }
}
