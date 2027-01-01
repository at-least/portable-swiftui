import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// The sRGB color of a display's three bytes, each as its share of 255.
private func sRGB(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Color {
  Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
}

private func stops(_ top: Color, _ bottom: Color) -> [GradientStop] {
  [GradientStop(color: top, location: 0), GradientStop(color: bottom, location: 1)]
}

/// A gradient fill or an inner border as a test reads it.
private struct Shape: Hashable {
  var rect: Rect
  var cornerRadius: Double
  var continuous: Bool
  var stops: [GradientStop]
}

private struct Border: Hashable {
  var shape: Shape
  var width: Double
}

private struct Shadow: Hashable {
  var rect: Rect
  var cornerRadius: Double
  var continuous: Bool
  var offset: Point
  var blurSigma: Double
  var spread: Double
  var color: Color
}

private struct TextOp: Hashable {
  var x: Double
  var y: Double
  var width: Double
}

private func fills(_ ops: [DrawOp]) -> [Shape] {
  ops.compactMap { op in
    guard case .fillLinearGradient(let rect, let radius, let continuous, _, _, let stops) = op
    else { return nil }
    return Shape(rect: rect, cornerRadius: radius, continuous: continuous, stops: stops)
  }
}

private func borders(_ ops: [DrawOp]) -> [Border] {
  ops.compactMap { op in
    guard case .innerBorder(let rect, let radius, let continuous, let width, let stops) = op
    else { return nil }
    return Border(
      shape: Shape(rect: rect, cornerRadius: radius, continuous: continuous, stops: stops),
      width: width)
  }
}

private func shadows(_ ops: [DrawOp]) -> [Shadow] {
  ops.compactMap { op in
    guard
      case .blurShadow(
        let rect, let radius, let continuous, let offset, let sigma, let spread, let color) =
        op
    else { return nil }
    return Shadow(
      rect: rect, cornerRadius: radius, continuous: continuous, offset: offset, blurSigma: sigma,
      spread: spread, color: color)
  }
}

private func text(_ ops: [DrawOp], _ string: String) -> TextOp? {
  for op in ops {
    if case .text(let text, _, let point, let width) = op, text == string {
      return TextOp(x: point.x, y: point.y, width: width)
    }
  }
  return nil
}

private func findNode(label: String, in root: AccessibilityNode) -> AccessibilityNode? {
  if root.info.label == label { return root }
  for child in root.children {
    if let found = findNode(label: label, in: child) { return found }
  }
  return nil
}

private func findNode(role: AccessibilityRole, value: String? = nil, in root: AccessibilityNode)
  -> AccessibilityNode?
{
  if root.info.role == role, root.info.value == value { return root }
  for child in root.children {
    if let found = findNode(role: role, value: value, in: child) { return found }
  }
  return nil
}

private func midY(_ rect: Rect) -> Double { rect.y + rect.height * 0.5 }

/// The switch and the checkbox as `SequoiaToggleRenderer` lays out and colors them, and `Toggle` as
/// it lays out each one with its label.
@MainActor
@Suite struct SequoiaToggleVisualTests {
  private let renderer = SequoiaToggleRenderer()
  private let measurer = FixedWidthTextMeasurer()
  private let metrics = SequoiaTheme.light.metrics(for: .regular)

  private func switchOps(
    isOn: Bool, thumbProgress: Double? = nil, state: ControlState = .normal,
    theme: SequoiaTheme = .light,
    frame: Rect? = nil
  ) -> [DrawOp] {
    renderer.render(
      label: "", isOn: isOn, style: .switch, thumbProgress: thumbProgress, state: state,
      frame: frame ?? Rect(x: 0, y: 0, width: metrics.switchWidth, height: metrics.height),
      theme: theme, textMeasurer: measurer
    ).drawOps
  }

  private func checkboxOps(
    isOn: Bool, thumbProgress: Double? = nil, state: ControlState = .normal,
    theme: SequoiaTheme = .light
  ) -> [DrawOp] {
    renderer.render(
      label: "", isOn: isOn, style: .checkbox, thumbProgress: thumbProgress, state: state,
      frame: Rect(x: 0, y: 0, width: metrics.checkboxSize, height: metrics.height),
      theme: theme, textMeasurer: measurer
    ).drawOps
  }

  /// The width the graph's own measurer gives a toggle's title at the regular size.
  private func measuredWidth(of title: String) -> Double {
    let style = TextStyle(
      families: SequoiaTheme.light.typography.families, size: metrics.fontSize, weight: .regular,
      color: .black)
    return FixedWidthTextMeasurer().measure(title, style: style, proposedWidth: nil).width
  }

  /// The switch's track: its gradient fill and its hairline.
  private func track(_ ops: [DrawOp]) throws -> (fill: Shape, border: Border) {
    let fill = try #require(fills(ops).first { $0.rect.width == metrics.switchWidth })
    let border = try #require(borders(ops).first { $0.shape.rect.width == metrics.switchWidth })
    return (fill, border)
  }

  /// The switch's knob: its gradient fill, its hairline and its shadow, which a disabled switch
  /// casts none of.
  private func knob(_ ops: [DrawOp]) throws -> (fill: Shape, border: Border, shadow: Shadow?) {
    let diameter = metrics.switchKnobDiameter
    let fill = try #require(fills(ops).first { $0.rect.width == diameter })
    let border = try #require(borders(ops).first { $0.shape.rect.width == diameter })
    return (fill, border, shadows(ops).first)
  }

  /// The checkbox's box: its gradient fill and its hairline.
  private func box(_ ops: [DrawOp]) throws -> (fill: Shape, border: Border) {
    let fill = try #require(fills(ops).first { $0.rect.width == metrics.checkboxSize })
    let border = try #require(borders(ops).first { $0.shape.rect.width == metrics.checkboxSize })
    return (fill, border)
  }

  @Test func `a switch's label leads it by 9 pt and a checkbox's follows it by 6 pt`() throws {
    let theme = SequoiaTheme.light
    let title = "Sync"
    let titleStyle = TextStyle(
      families: theme.typography.families, size: metrics.fontSize, weight: .regular, color: .black)
    let titleWidth = measurer.measure(title, style: titleStyle, proposedWidth: nil).width

    // The switch: its title from the frame's left edge, its track against the right one, 9 pt after
    // the title.
    let switchFrame = Rect(
      x: 10, y: 20, width: metrics.switchWidth + SequoiaToggleRenderer.switchLabelGap + titleWidth,
      height: metrics.height)
    let switchOps = renderer.render(
      label: title, isOn: true, style: .switch, frame: switchFrame, theme: theme,
      textMeasurer: measurer
    ).drawOps
    let switchTitle = try #require(text(switchOps, title))
    #expect(switchTitle.x == switchFrame.x)
    #expect(abs(switchTitle.width - titleWidth) < 1e-9)
    let (trackFill, _) = try track(switchOps)
    #expect(trackFill.rect.x == switchTitle.x + titleWidth + 9)
    #expect(trackFill.rect.maxX == switchFrame.maxX)
    #expect(midY(trackFill.rect) == midY(switchFrame))
    #expect(trackFill.rect.height == metrics.switchHeight)

    // The checkbox: its box against the left edge, its title 6 pt after it.
    let checkboxFrame = Rect(
      x: 10, y: 20, width: metrics.checkboxSize + SequoiaToggleRenderer.labelGap + titleWidth,
      height: metrics.height)
    let checkboxOps = renderer.render(
      label: title, isOn: true, style: .checkbox, frame: checkboxFrame, theme: theme,
      textMeasurer: measurer
    ).drawOps
    let (boxFill, _) = try box(checkboxOps)
    #expect(boxFill.rect.x == checkboxFrame.x)
    #expect(midY(boxFill.rect) == midY(checkboxFrame))
    let checkboxTitle = try #require(text(checkboxOps, title))
    #expect(checkboxTitle.x == boxFill.rect.maxX + 6)
    #expect(abs(checkboxTitle.width - titleWidth) < 1e-9)

    // A switch with no title, or with a frame too narrow for its title and the gap, is drawn
    // against the right edge all the same, and writes no title.
    let untitled = Rect(x: 10, y: 20, width: metrics.switchWidth, height: metrics.height)
    let untitledOps = renderer.render(
      label: "", isOn: false, style: .switch, frame: untitled, theme: theme, textMeasurer: measurer
    ).drawOps
    #expect(fills(untitledOps).count == 2)
    #expect(try track(untitledOps).fill.rect.maxX == untitled.maxX)
    let narrow = Rect(x: 10, y: 20, width: metrics.switchWidth + 8, height: metrics.height)
    let narrowOps = renderer.render(
      label: title, isOn: false, style: .switch, frame: narrow, theme: theme, textMeasurer: measurer
    ).drawOps
    #expect(text(narrowOps, title) == nil)
    #expect(try track(narrowOps).fill.rect.maxX == narrow.maxX)

    // The focus ring stays around the track at the right, 2 pt out from it on every side.
    let focused = renderer.render(
      label: title, isOn: true, style: .switch, state: ControlState(isFocused: true),
      frame: switchFrame,
      theme: theme, textMeasurer: measurer
    ).drawOps
    let ring = try #require(
      focused.last {
        if case .strokeSquircle = $0 { return true }
        return false
      })
    guard case .strokeSquircle(let ringRect, let ringRadius, let lineWidth, let ringColor) = ring
    else {
      Issue.record(
        "expected the focused switch's ring as a .strokeSquircle DrawOp, found: \(focused.snapshot)"
      )
      return
    }
    #expect(
      ringRect
        == Rect(
          x: trackFill.rect.x - 2, y: trackFill.rect.y - 2, width: trackFill.rect.width + 4,
          height: trackFill.rect.height + 4))
    #expect(ringRadius == metrics.switchHeight * 0.5 + 2)
    #expect(lineWidth == 3)
    #expect(ringColor == theme.colors.focusRing)
  }

  @Test
  func
    `a Toggle of one Text sizes itself to its indicator, its gap and its title, and places each`()
    throws
  {
    let graph = ViewGraph()
    var switchOn = true
    var checkboxOn = false
    let surface = graph.addSurface(
      VStack(alignment: .leading, spacing: 8) {
        Toggle("Auto Sync", isOn: Binding(get: { switchOn }, set: { switchOn = $0 }))
          .toggleStyle(.switch)
        Toggle("Beta Channel", isOn: Binding(get: { checkboxOn }, set: { checkboxOn = $0 }))
          .toggleStyle(.checkbox)
      })
    let ops = graph.render(surface: surface, in: Size(width: 240, height: 60))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let switchNode = try #require(findNode(label: "Auto Sync", in: tree))
    let checkboxNode = try #require(findNode(label: "Beta Channel", in: tree))

    // A switch is as wide as its track, the 9 pt gap and its title as the graph's measurer measures
    // it: the title starts the node at its whole width, and the track ends the node.
    let switchTitle = try #require(text(ops, "Auto Sync"))
    let switchTrack = try #require(fills(ops).first { $0.rect.width == metrics.switchWidth })
    #expect(switchNode.info.bounds.x == switchTitle.x)
    #expect(abs(switchTitle.width - measuredWidth(of: "Auto Sync")) < 1e-9)
    #expect(switchTrack.rect.x == switchTitle.x + switchTitle.width + 9)
    #expect(switchTrack.rect.maxX == switchNode.info.bounds.maxX)
    #expect(
      abs(switchNode.info.bounds.width - (metrics.switchWidth + 9 + switchTitle.width)) < 1e-9)
    #expect(switchNode.info.bounds.height == metrics.switchHeight)

    // A checkbox is as wide as its box, the 6 pt gap and its title as the graph's measurer measures
    // it: the box starts the node and the title, at its whole width, follows it.
    let checkboxTitle = try #require(text(ops, "Beta Channel"))
    let checkboxBox = try #require(fills(ops).first { $0.rect.width == metrics.checkboxSize })
    #expect(checkboxBox.rect.x == checkboxNode.info.bounds.x)
    #expect(abs(checkboxTitle.width - measuredWidth(of: "Beta Channel")) < 1e-9)
    #expect(checkboxTitle.x == checkboxBox.rect.maxX + 6)
    #expect(
      checkboxNode.info.bounds.width - (metrics.checkboxSize + 6 + checkboxTitle.width) < 1e-9)
    #expect(checkboxNode.info.bounds.height == metrics.checkboxHeight)

    // The switch's title stands before its track, the checkbox's after its box.
    #expect(switchTitle.x + switchTitle.width < switchTrack.rect.x)
    #expect(checkboxTitle.x > checkboxBox.rect.x)

    // A click on the track at the right flips the switch.
    let trackCenter = Point(
      x: switchTrack.rect.x + switchTrack.rect.width * 0.5, y: midY(switchTrack.rect))
    _ = graph.sendPointerEvent(
      surface: surface, .down(button: .primary, position: trackCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: surface, .up(button: .primary, position: trackCenter, timestamp: 0.1))
    #expect(!switchOn)
  }

  @Test
  func `a Toggle of a label of other views lays a switch after the label and a checkbox before it`()
    throws
  {
    let graph = ViewGraph()
    var switchOn = false
    var checkboxOn = false
    let switchSurface = graph.addSurface(
      Toggle(isOn: Binding(get: { switchOn }, set: { switchOn = $0 })) {
        HStack(spacing: 2) {
          Text("Auto")
          Text("Sync")
        }
      }
      .toggleStyle(.switch)
    )
    let checkboxSurface = graph.addSurface(
      Toggle(isOn: Binding(get: { checkboxOn }, set: { checkboxOn = $0 })) {
        HStack(spacing: 2) {
          Text("Auto")
          Text("Sync")
        }
      }
      .toggleStyle(.checkbox)
    )
    _ = graph.render(surface: switchSurface, in: Size(width: 240, height: 40))
    _ = graph.render(surface: checkboxSurface, in: Size(width: 240, height: 40))

    // The switch: its indicator 9 pt after the label's last view, centered on the label's line.
    let switchTree = try #require(graph.accessibilityTree(for: switchSurface))
    let switchIndicator = try #require(findNode(role: .button, value: "off", in: switchTree))
    let switchAuto = try #require(findNode(label: "Auto", in: switchTree))
    let switchSync = try #require(findNode(label: "Sync", in: switchTree))
    #expect(switchIndicator.info.bounds.width == metrics.switchWidth)
    #expect(switchIndicator.info.bounds.height == metrics.switchHeight)
    #expect(switchIndicator.info.bounds.x == switchSync.info.bounds.maxX + 9)
    #expect(midY(switchIndicator.info.bounds) == midY(switchAuto.info.bounds))
    #expect(midY(switchSync.info.bounds) == midY(switchAuto.info.bounds))
    let switchOps = graph.drawOps(for: switchSurface)
    let switchTrack = try #require(fills(switchOps).first { $0.rect.width == metrics.switchWidth })
    #expect(switchTrack.rect.x == switchIndicator.info.bounds.x)
    #expect(switchTrack.rect.maxX == switchIndicator.info.bounds.maxX)

    // The checkbox: its indicator at the left, the label 6 pt after it.
    let checkboxTree = try #require(graph.accessibilityTree(for: checkboxSurface))
    let checkboxIndicator = try #require(findNode(role: .button, value: "off", in: checkboxTree))
    let checkboxAuto = try #require(findNode(label: "Auto", in: checkboxTree))
    #expect(checkboxIndicator.info.bounds.width == metrics.checkboxSize)
    #expect(checkboxIndicator.info.bounds.height == metrics.checkboxHeight)
    #expect(checkboxAuto.info.bounds.x == checkboxIndicator.info.bounds.maxX + 6)
    #expect(midY(checkboxIndicator.info.bounds) == midY(checkboxAuto.info.bounds))

    // A click on the label flips either toggle.
    let switchLabelCenter = Point(x: switchAuto.info.bounds.x + 1, y: midY(switchAuto.info.bounds))
    _ = graph.sendPointerEvent(
      surface: switchSurface, .down(button: .primary, position: switchLabelCenter, timestamp: 0))
    _ = graph.sendPointerEvent(
      surface: switchSurface, .up(button: .primary, position: switchLabelCenter, timestamp: 0.1))
    #expect(switchOn)
    let checkboxLabelCenter = Point(
      x: checkboxAuto.info.bounds.x + 1, y: midY(checkboxAuto.info.bounds))
    _ = graph.sendPointerEvent(
      surface: checkboxSurface, .down(button: .primary, position: checkboxLabelCenter, timestamp: 0)
    )
    _ = graph.sendPointerEvent(
      surface: checkboxSurface, .up(button: .primary, position: checkboxLabelCenter, timestamp: 0.1)
    )
    #expect(checkboxOn)
  }

  @Test
  func `a switch's track and knob take the Light and Dark fills and hairlines measured of them`()
    throws
  {
    let trackHeight = metrics.switchHeight
    let knobDiameter = metrics.switchKnobDiameter
    for colors in Self.switchColors {
      let theme = colors.theme
      let name = theme.colorScheme == .light ? "Light" : "Dark"
      let on = colors.onFill
      let onBorder = colors.onBorder
      let off = colors.offFill
      let offBorder = colors.offBorder
      let knobFill = colors.knobFill
      let knobBorder = colors.knobBorder

      // On: the track is a pill filled with the blue gradient within its hairline.
      let (onTrack, onTrackBorder) = try track(switchOps(isOn: true, theme: theme))
      #expect(onTrack.stops == on, "\(name) switch on: track fill")
      #expect(onTrackBorder.shape.stops == onBorder, "\(name) switch on: track hairline")
      #expect(onTrackBorder.width == 0.5)
      #expect(onTrack.cornerRadius == trackHeight * 0.5)
      #expect(onTrackBorder.shape.cornerRadius == trackHeight * 0.5)
      #expect(onTrack.continuous == false)
      #expect(onTrackBorder.shape.continuous == false)
      #expect(onTrack.rect == onTrackBorder.shape.rect)

      // Off: the track is the flat gray within its hairline, a darker gray under the pointer.
      let (offTrack, offTrackBorder) = try track(switchOps(isOn: false, theme: theme))
      #expect(offTrack.stops == stops(off, off), "\(name) switch off: track fill")
      #expect(offTrackBorder.shape.stops == offBorder, "\(name) switch off: track hairline")
      #expect(
        try track(switchOps(isOn: false, state: ControlState(isHovered: true), theme: theme)).fill
          .stops
          == stops(colors.offFillHover, colors.offFillHover),
        "\(name) switch off under the pointer: track fill")
      #expect(
        try track(switchOps(isOn: false, state: ControlState(isHovered: true), theme: theme)).border
          .shape.stops
          == offBorder, "\(name) switch off under the pointer: track hairline")
      #expect(
        try track(switchOps(isOn: true, state: ControlState(isHovered: true), theme: theme)).fill
          .stops
          == on, "\(name) switch on under the pointer: track fill")

      // Halfway: each stop is the blend of the off one and the on one beside it.
      let (midTrack, midTrackBorder) = try track(
        switchOps(isOn: true, thumbProgress: 0.5, theme: theme))
      #expect(
        midTrack.stops == [
          GradientStop(color: blendColors(off, on[0].color, t: 0.5), location: 0),
          GradientStop(color: blendColors(off, on[1].color, t: 0.5), location: 1),
        ], "\(name) switch halfway: track fill")
      #expect(
        midTrackBorder.shape.stops == [
          GradientStop(
            color: blendColors(offBorder[0].color, onBorder[0].color, t: 0.5), location: 0),
          GradientStop(
            color: blendColors(offBorder[1].color, onBorder[1].color, t: 0.5), location: 1),
        ], "\(name) switch halfway: track hairline")

      // The knob: a circle of its fill within its hairline, over a shadow half a point below it, at
      // the track's left end when off and its right end when on.
      let (onKnob, onKnobBorder, onKnobShadow) = try knob(switchOps(isOn: true, theme: theme))
      #expect(onKnob.stops == stops(knobFill, knobFill), "\(name) knob fill")
      #expect(onKnobBorder.shape.stops == knobBorder, "\(name) knob hairline")
      #expect(onKnobBorder.width == 0.5)
      #expect(onKnob.cornerRadius == knobDiameter * 0.5)
      #expect(onKnobBorder.shape.cornerRadius == knobDiameter * 0.5)
      #expect(onKnob.continuous == false)
      #expect(onKnobBorder.shape.continuous == false)
      #expect(onKnob.rect == onKnobBorder.shape.rect)
      let inset = (trackHeight - knobDiameter) * 0.5
      #expect(onKnob.rect.x == onTrack.rect.maxX - inset - knobDiameter)
      #expect(onKnob.rect.y == onTrack.rect.y + inset)
      let (offKnob, _, offKnobShadow) = try knob(switchOps(isOn: false, theme: theme))
      #expect(offKnob.rect.x == offTrack.rect.x + inset)
      #expect(
        try knob(switchOps(isOn: true, thumbProgress: 0.5, theme: theme)).fill.rect.x
          == (onKnob.rect.x + offKnob.rect.x) * 0.5)
      #expect(onKnobShadow?.offset == offKnobShadow?.offset)
      #expect(onKnobShadow?.blurSigma == offKnobShadow?.blurSigma)
      #expect(onKnobShadow?.rect.x == onKnob.rect.x)
      let shadow = try #require(onKnobShadow)
      #expect(shadow.rect == onKnob.rect)
      #expect(shadow.cornerRadius == knobDiameter * 0.5)
      #expect(shadow.continuous == false)
      #expect(shadow.offset == Point(x: 0, y: 0.5))
      #expect(shadow.blurSigma == 1.5)
      #expect(shadow.spread == 0)
      #expect(shadow.color == theme.colors.shadowColor)
    }
  }

  @Test func `a checkbox's box takes the Light and Dark fills and hairlines measured of it`() throws
  {
    let boxRadius = SequoiaTheme.light.radii.checkbox(for: .regular)
    for colors in Self.checkboxColors {
      let theme = colors.theme
      let name = theme.colorScheme == .light ? "Light" : "Dark"
      let on = colors.onFill
      let onBorder = colors.onBorder
      let off = colors.offFill
      let offBorder = colors.offBorder

      // On: a squircle filled with the blue gradient within its hairline.
      let (onBox, onBoxBorder) = try box(checkboxOps(isOn: true, theme: theme))
      #expect(onBox.stops == on, "\(name) checkbox on: fill")
      #expect(onBoxBorder.shape.stops == onBorder, "\(name) checkbox on: hairline")
      #expect(onBoxBorder.width == 0.5)
      #expect(onBox.cornerRadius == boxRadius)
      #expect(onBoxBorder.shape.cornerRadius == boxRadius)
      #expect(onBox.continuous == true)
      #expect(onBoxBorder.shape.continuous == true)
      #expect(onBox.rect == onBoxBorder.shape.rect)
      #expect(onBox.rect.size == Size(width: metrics.checkboxSize, height: metrics.checkboxSize))

      // Off: the flat fill within its hairline; a hovered or a pressed one takes the theme's fill.
      let (offBox, offBoxBorder) = try box(checkboxOps(isOn: false, theme: theme))
      #expect(offBox.stops == stops(off, off), "\(name) checkbox off: fill")
      #expect(offBoxBorder.shape.stops == offBorder, "\(name) checkbox off: hairline")
      #expect(
        try box(checkboxOps(isOn: false, state: ControlState(isHovered: true), theme: theme)).fill
          .stops
          == stops(theme.colors.controlFillHover, theme.colors.controlFillHover))
      #expect(
        try box(checkboxOps(isOn: false, state: ControlState(isPressed: true), theme: theme)).fill
          .stops
          == stops(theme.colors.controlFillPressed, theme.colors.controlFillPressed))
      #expect(
        try box(checkboxOps(isOn: false, state: ControlState(isHovered: true), theme: theme)).border
          .shape.stops
          == offBorder)

      // Halfway: each stop is the blend of the off one and the on one beside it, and the checkmark
      // is half drawn.
      let (midBox, midBoxBorder) = try box(
        checkboxOps(isOn: true, thumbProgress: 0.5, theme: theme))
      #expect(
        midBox.stops == [
          GradientStop(color: blendColors(off, on[0].color, t: 0.5), location: 0),
          GradientStop(color: blendColors(off, on[1].color, t: 0.5), location: 1),
        ], "\(name) checkbox halfway: fill")
      #expect(
        midBoxBorder.shape.stops == [
          GradientStop(
            color: blendColors(offBorder[0].color, onBorder[0].color, t: 0.5), location: 0),
          GradientStop(
            color: blendColors(offBorder[1].color, onBorder[1].color, t: 0.5), location: 1),
        ], "\(name) checkbox halfway: hairline")
      let halfwayOps = checkboxOps(isOn: true, thumbProgress: 0.5, theme: theme)
      #expect(
        halfwayOps.contains { op in
          if case .rotate(let degrees) = op { return degrees == 45 }
          return false
        })

      // The box casts no shadow.
      #expect(shadows(checkboxOps(isOn: true, theme: theme)).isEmpty)
    }
  }

  /// A switch and a checkbox of an accent other than blue are filled with the theme's accent, one color from top to
  /// bottom, within the hairline that shades any accent, as `SequoiaRadioRenderer` draws a selected radio button:
  /// nothing is measured of any other accent. Pressed, the accent goes 16 % toward black in Light and toward white in
  /// Dark, as the blue does; halfway, each stop is the blend of the off color and the accent; off, the knob and the
  /// empty box look as they do with the blue; and a theme of the blue accent draws as the static one.
  @Test func `a switch and a checkbox of another accent than blue are filled with that accent`()
    throws
  {
    let shading = stops(Color.white.opacity(0.18), Color.black.opacity(0.12))
    for base in [SequoiaTheme.light, .dark] {
      let name = base.colorScheme == .light ? "Light" : "Dark"
      let theme = SequoiaTheme(colorScheme: base.colorScheme, accentColor: .purple)
      let accent = AccentColor.purple.color(for: base.colorScheme)

      let (onTrack, onTrackBorder) = try track(switchOps(isOn: true, theme: theme))
      #expect(onTrack.stops == stops(accent, accent), "\(name) switch on: track fill")
      #expect(onTrackBorder.shape.stops == shading, "\(name) switch on: track hairline")
      #expect(
        try onTrack.stops != track(switchOps(isOn: true, theme: base)).fill.stops,
        "\(name) switch on: not the blue accent's fill")
      let (onBox, onBoxBorder) = try box(checkboxOps(isOn: true, theme: theme))
      #expect(onBox.stops == stops(accent, accent), "\(name) checkbox on: fill")
      #expect(onBoxBorder.shape.stops == shading, "\(name) checkbox on: hairline")
      #expect(
        try onBox.stops != box(checkboxOps(isOn: true, theme: base)).fill.stops,
        "\(name) checkbox on: not the blue accent's fill")

      let toward = base.colorScheme == .light ? Color.black : Color.white
      let pressedAccent = blendColors(accent, toward, t: 0.16)
      #expect(
        try track(switchOps(isOn: true, state: ControlState(isPressed: true), theme: theme)).fill
          .stops == stops(pressedAccent, pressedAccent),
        "\(name) pressed switch on: track fill")
      #expect(
        try box(checkboxOps(isOn: true, state: ControlState(isPressed: true), theme: theme)).fill
          .stops
          == stops(pressedAccent, pressedAccent),
        "\(name) pressed checkbox on: fill")

      let (offTrack, _) = try track(switchOps(isOn: false, theme: theme))
      #expect(
        try track(switchOps(isOn: true, thumbProgress: 0.5, theme: theme)).fill.stops == [
          GradientStop(color: blendColors(offTrack.stops[0].color, accent, t: 0.5), location: 0),
          GradientStop(color: blendColors(offTrack.stops[1].color, accent, t: 0.5), location: 1),
        ],
        "\(name) switch halfway: track fill")

      #expect(
        try track(switchOps(isOn: false, theme: theme)).fill.stops
          == track(switchOps(isOn: false, theme: base)).fill.stops,
        "\(name) switch off: track fill")
      #expect(
        try knob(switchOps(isOn: true, theme: theme)).fill.stops
          == knob(switchOps(isOn: true, theme: base)).fill.stops,
        "\(name) knob fill")
      #expect(
        try box(checkboxOps(isOn: false, theme: theme)).fill.stops
          == box(checkboxOps(isOn: false, theme: base)).fill.stops,
        "\(name) checkbox off: fill")

      let blue = SequoiaTheme(colorScheme: base.colorScheme, accentColor: .blue)
      #expect(switchOps(isOn: true, theme: blue) == switchOps(isOn: true, theme: base), "\(name)")
      #expect(
        checkboxOps(isOn: true, theme: blue) == checkboxOps(isOn: true, theme: base), "\(name)")
    }
  }

  @Test func `pressed, inactive and disabled switches and checkboxes each look their own`() throws {
    let light = SequoiaTheme.light
    let dark = SequoiaTheme.dark
    for theme in [light, dark] {
      let toward = theme.colorScheme == .light ? Color.black : Color.white
      let name = theme.colorScheme == .light ? "Light" : "Dark"

      // A pressed switch on is its fill 16 % toward black in Light and toward white in Dark; an
      // inactive one is the theme's inactive track; a disabled one is 45 % opaque with the theme's
      // disabled hairline and a knob 60 % opaque that casts no shadow.
      let (onTrack, _) = try track(switchOps(isOn: true, theme: theme))
      let (pressedTrack, _) = try track(
        switchOps(isOn: true, state: ControlState(isPressed: true), theme: theme))
      #expect(
        pressedTrack.stops == [
          GradientStop(color: blendColors(onTrack.stops[0].color, toward, t: 0.16), location: 0),
          GradientStop(color: blendColors(onTrack.stops[1].color, toward, t: 0.16), location: 1),
        ], "\(name) pressed switch on: track fill")
      let (inactiveTrack, _) = try track(
        switchOps(isOn: true, state: ControlState(appearsActive: false), theme: theme))
      #expect(inactiveTrack.stops == stops(theme.colors.trackInactive, theme.colors.trackInactive))
      let disabledOn = switchOps(isOn: true, state: .disabled, theme: theme)
      let (disabledTrack, disabledBorder) = try track(disabledOn)
      #expect(
        disabledTrack.stops == [
          GradientStop(color: scaleAlpha(onTrack.stops[0].color, by: 0.45), location: 0),
          GradientStop(color: scaleAlpha(onTrack.stops[1].color, by: 0.45), location: 1),
        ], "\(name) disabled switch on: track fill")
      #expect(
        disabledBorder.shape.stops
          == stops(theme.colors.controlBorderDisabled, theme.colors.controlBorderDisabled))
      let (disabledKnob, disabledKnobBorder, disabledKnobShadow) = try knob(disabledOn)
      #expect(disabledKnob.stops.map(\.color.alpha) == [0.6, 0.6])
      #expect(disabledKnobShadow == nil)
      #expect(
        try knob(switchOps(isOn: true, theme: theme)).border.shape.stops
          == disabledKnobBorder.shape.stops)
      let (offTrack, _) = try track(switchOps(isOn: false, theme: theme))
      let (disabledOff, _) = try track(switchOps(isOn: false, state: .disabled, theme: theme))
      #expect(
        disabledOff.stops == [
          GradientStop(color: scaleAlpha(offTrack.stops[0].color, by: 0.45), location: 0),
          GradientStop(color: scaleAlpha(offTrack.stops[1].color, by: 0.45), location: 1),
        ], "\(name) disabled switch off: track fill")

      // A pressed checkbox on is its fill the same 16 % away; an inactive one is the theme's
      // inactive track; a disabled one is 40 % opaque within the theme's disabled hairline, and a
      // disabled empty one takes the theme's disabled fill.
      let (onBox, _) = try box(checkboxOps(isOn: true, theme: theme))
      let (pressedBox, _) = try box(
        checkboxOps(isOn: true, state: ControlState(isPressed: true), theme: theme))
      #expect(
        pressedBox.stops == [
          GradientStop(color: blendColors(onBox.stops[0].color, toward, t: 0.16), location: 0),
          GradientStop(color: blendColors(onBox.stops[1].color, toward, t: 0.16), location: 1),
        ], "\(name) pressed checkbox on: fill")
      let (inactiveBox, _) = try box(
        checkboxOps(isOn: true, state: ControlState(appearsActive: false), theme: theme))
      #expect(inactiveBox.stops == stops(theme.colors.trackInactive, theme.colors.trackInactive))
      let disabledChecked = checkboxOps(isOn: true, state: .disabled, theme: theme)
      let (disabledBox, disabledBoxBorder) = try box(disabledChecked)
      #expect(
        disabledBox.stops == [
          GradientStop(color: scaleAlpha(onBox.stops[0].color, by: 0.4), location: 0),
          GradientStop(color: scaleAlpha(onBox.stops[1].color, by: 0.4), location: 1),
        ], "\(name) disabled checkbox on: fill")
      #expect(
        disabledBoxBorder.shape.stops
          == stops(theme.colors.controlBorderDisabled, theme.colors.controlBorderDisabled))
      let (disabledEmpty, _) = try box(checkboxOps(isOn: false, state: .disabled, theme: theme))
      #expect(
        disabledEmpty.stops
          == stops(theme.colors.controlFillDisabled, theme.colors.controlFillDisabled))

      // Each state that changes an indicator draws a frame of its own: a pressed or inactive filled
      // switch, a hovered empty one, and a disabled one of either kind.
      let hovered = ControlState(isHovered: true)
      let pressed = ControlState(isPressed: true)
      let inactive = ControlState(appearsActive: false)
      let disabled = ControlState.disabled
      let switchOn = switchOps(isOn: true, theme: theme).snapshot
      #expect(
        switchOps(isOn: true, state: pressed, theme: theme).snapshot != switchOn,
        "\(name) switch on pressed")
      #expect(
        switchOps(isOn: true, state: inactive, theme: theme).snapshot != switchOn,
        "\(name) switch on inactive")
      #expect(
        switchOps(isOn: true, state: disabled, theme: theme).snapshot != switchOn,
        "\(name) switch on disabled")
      let switchOff = switchOps(isOn: false, theme: theme).snapshot
      #expect(
        switchOps(isOn: false, state: hovered, theme: theme).snapshot != switchOff,
        "\(name) switch off hovered")
      #expect(
        switchOps(isOn: false, state: disabled, theme: theme).snapshot != switchOff,
        "\(name) switch off disabled")
      let checkboxOn = checkboxOps(isOn: true, theme: theme).snapshot
      #expect(
        checkboxOps(isOn: true, state: pressed, theme: theme).snapshot != checkboxOn,
        "\(name) checkbox on pressed")
      #expect(
        checkboxOps(isOn: true, state: inactive, theme: theme).snapshot != checkboxOn,
        "\(name) checkbox on inactive")
      #expect(
        checkboxOps(isOn: true, state: disabled, theme: theme).snapshot != checkboxOn,
        "\(name) checkbox on disabled")
      let checkboxOff = checkboxOps(isOn: false, theme: theme).snapshot
      #expect(
        checkboxOps(isOn: false, state: pressed, theme: theme).snapshot != checkboxOff,
        "\(name) checkbox off pressed")
      #expect(
        checkboxOps(isOn: false, state: hovered, theme: theme).snapshot != checkboxOff,
        "\(name) checkbox off hovered")
      #expect(
        checkboxOps(isOn: false, state: disabled, theme: theme).snapshot != checkboxOff,
        "\(name) checkbox off disabled")

      // A pointer over a filled indicator changes nothing, nor does an inactive window on an empty
      // one, nor a press on an empty switch: as before.
      #expect(
        switchOps(isOn: true, state: hovered, theme: theme).snapshot == switchOn,
        "\(name) switch on hovered")
      #expect(
        switchOps(isOn: false, state: pressed, theme: theme).snapshot == switchOff,
        "\(name) switch off pressed")
      #expect(
        switchOps(isOn: false, state: inactive, theme: theme).snapshot == switchOff,
        "\(name) switch off inactive")
      #expect(
        checkboxOps(isOn: true, state: hovered, theme: theme).snapshot == checkboxOn,
        "\(name) checkbox on hovered")
      #expect(
        checkboxOps(isOn: false, state: inactive, theme: theme).snapshot == checkboxOff,
        "\(name) checkbox off inactive")
    }
    #expect(
      switchOps(isOn: true, theme: .dark).snapshot != switchOps(isOn: true, theme: .light).snapshot)
    #expect(
      checkboxOps(isOn: false, theme: .dark).snapshot
        != checkboxOps(isOn: false, theme: .light).snapshot)
  }

  /// The switch of one theme: its on fill and hairline, its off fill, off fill under the pointer,
  /// off hairline, and its knob's fill and hairline.
  private struct SwitchColors {
    var theme: SequoiaTheme
    var onFill: [GradientStop]
    var onBorder: [GradientStop]
    var offFill: Color
    var offFillHover: Color
    var offBorder: [GradientStop]
    var knobFill: Color
    var knobBorder: [GradientStop]
  }

  /// The checkbox of one theme: its on fill and hairline, and its off fill and hairline.
  private struct CheckboxColors {
    var theme: SequoiaTheme
    var onFill: [GradientStop]
    var onBorder: [GradientStop]
    var offFill: Color
    var offBorder: [GradientStop]
  }

  private static let switchColors = [
    SwitchColors(
      theme: .light,
      onFill: stops(sRGB(0x00, 0x72, 0xEF), sRGB(0x26, 0x8B, 0xF6)),
      onBorder: stops(sRGB(0x00, 0x5D, 0xC2), sRGB(0x1D, 0x7B, 0xE0)),
      offFill: sRGB(0xD6, 0xD6, 0xD6),
      offFillHover: sRGB(0xCC, 0xCC, 0xCC),
      offBorder: stops(sRGB(0xBD, 0xBD, 0xBD), sRGB(0xCC, 0xCC, 0xCC)),
      knobFill: sRGB(0xFF, 0xFF, 0xFF),
      knobBorder: stops(sRGB(0xD5, 0xD5, 0xD5), sRGB(0xB0, 0xB0, 0xB0))),
    SwitchColors(
      theme: .dark,
      onFill: stops(sRGB(0x1E, 0x65, 0xD0), sRGB(0x21, 0x6F, 0xE6)),
      onBorder: stops(sRGB(0x33, 0x73, 0xD4), sRGB(0x35, 0x7C, 0xE9)),
      offFill: sRGB(0x47, 0x47, 0x47),
      offFillHover: sRGB(0x52, 0x52, 0x52),
      offBorder: stops(sRGB(0x63, 0x63, 0x63), sRGB(0x40, 0x40, 0x40)),
      knobFill: sRGB(0xC9, 0xC9, 0xC9),
      knobBorder: stops(Color.white.opacity(0.35), Color.black.opacity(0.25))),
  ]

  private static let checkboxColors = [
    CheckboxColors(
      theme: .light,
      onFill: stops(sRGB(0x25, 0x8F, 0xFF), sRGB(0x00, 0x7A, 0xFF)),
      onBorder: stops(Color.white.opacity(0.18), Color.black.opacity(0.12)),
      offFill: sRGB(0xFF, 0xFF, 0xFF),
      offBorder: stops(sRGB(0xDC, 0xDC, 0xDC), sRGB(0xBB, 0xBB, 0xBB))),
    CheckboxColors(
      theme: .dark,
      onFill: stops(sRGB(0x17, 0x68, 0xE4), sRGB(0x14, 0x5C, 0xCC)),
      onBorder: stops(sRGB(0x4A, 0x8C, 0xEB), sRGB(0x10, 0x49, 0xA6)),
      offFill: sRGB(0x5F, 0x5F, 0x5F),
      offBorder: stops(sRGB(0x7F, 0x7F, 0x7F), sRGB(0x55, 0x55, 0x55))),
  ]
}
