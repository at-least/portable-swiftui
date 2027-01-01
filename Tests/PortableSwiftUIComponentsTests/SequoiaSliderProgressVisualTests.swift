import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// What `SequoiaSliderRenderer` and `SequoiaProgressRenderer` draw, as macOS 15.7.7 draws a
/// slider and a linear progress bar: the filled and the unfilled track of each appearance, the
/// hairline inside each, the knob, and the height of a progress bar. Every expected color is
/// written here from its bytes, apart from the renderer's own.
@Suite struct SequoiaSliderProgressVisualTests {
  /// A regular slider, 200 pt wide and 22 pt high, at half of its range: a track 4 pt high and a
  /// 20 pt knob.
  private static let sliderFrame = Rect(x: 0, y: 0, width: 200, height: 22)
  private static let track = Rect(x: 0, y: 9, width: 200, height: 4)
  private static let halfTrack = Rect(x: 0, y: 9, width: 100, height: 4)
  private static let knob = Rect(x: 90, y: 1, width: 20, height: 20)

  /// A regular progress bar, 200 pt wide, in a 12 pt frame: its track is 6 pt high, where a slider's is 4 pt,
  /// so it is 3 pt from the top.
  private static let progressFrame = Rect(x: 0, y: 0, width: 200, height: 12)
  private static let barTrack = Rect(x: 0, y: 3, width: 200, height: 6)
  private static let halfBar = Rect(x: 0, y: 3, width: 100, height: 6)

  /// The sRGB color of the hex triplet `0xRRGGBB`, each byte over 255.
  private func srgb(_ hex: UInt32) -> Color {
    Color(
      red: Double((hex >> 16) & 0xFF) / 255.0,
      green: Double((hex >> 8) & 0xFF) / 255.0,
      blue: Double(hex & 0xFF) / 255.0)
  }

  /// The hairline's two stops, from the top of the shape to its bottom.
  private func stops(_ top: UInt32, _ bottom: UInt32) -> [GradientStop] {
    [GradientStop(color: srgb(top), location: 0), GradientStop(color: srgb(bottom), location: 1)]
  }

  /// The fill of the regular slider's knob: one color, drawn as a gradient so that it is put on whole device pixels.
  private func knobFill(_ color: Color) -> DrawOp {
    .fillLinearGradient(
      Self.knob, cornerRadius: 10, continuous: false, start: Point(x: 90, y: 1),
      end: Point(x: 90, y: 21),
      stops: [GradientStop(color: color, location: 0), GradientStop(color: color, location: 1)])
  }

  @Test func `a slider's tracks take the measured colors of each appearance`() {
    let light = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, frame: Self.sliderFrame, theme: .light
    ).drawOps
    #expect(light[0] == .fillRoundedRect(Self.track, cornerRadius: 2, srgb(0xE8E8E8)))
    #expect(
      light[1]
        == .innerBorder(
          Self.track, cornerRadius: 2, continuous: false, width: 0.5,
          stops: stops(0xDFDFDF, 0xE2E2E2)))
    #expect(light[2] == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, srgb(0x0A82FF)))
    #expect(light.count == 6)

    let dark = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, frame: Self.sliderFrame, theme: .dark
    ).drawOps
    #expect(dark[0] == .fillRoundedRect(Self.track, cornerRadius: 2, srgb(0x3F3F3F)))
    #expect(
      dark[1]
        == .innerBorder(
          Self.track, cornerRadius: 2, continuous: false, width: 0.5,
          stops: stops(0x353535, 0x484848)))
    #expect(dark[2] == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, srgb(0x177BE5)))
    #expect(dark.count == 6)
  }

  @Test
  func
    `a disabled slider fades its tracks, an inactive window grays its fill, the hairline stays`()
  {
    let lightDisabled = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: .disabled, frame: Self.sliderFrame, theme: .light
    ).drawOps
    // The unfilled track keeps its bytes at half its opacity, and the filled part at 0.35 of its
    // own.
    #expect(
      lightDisabled[0] == .fillRoundedRect(Self.track, cornerRadius: 2, srgb(0xE8E8E8).opacity(0.5))
    )
    #expect(
      lightDisabled[1]
        == .innerBorder(
          Self.track, cornerRadius: 2, continuous: false, width: 0.5,
          stops: stops(0xDFDFDF, 0xE2E2E2)))
    #expect(
      lightDisabled[2]
        == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, srgb(0x0A82FF).opacity(0.35)))

    let darkDisabled = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: .disabled, frame: Self.sliderFrame, theme: .dark
    ).drawOps
    #expect(
      darkDisabled[0] == .fillRoundedRect(Self.track, cornerRadius: 2, srgb(0x3F3F3F).opacity(0.5)))
    #expect(
      darkDisabled[1]
        == .innerBorder(
          Self.track, cornerRadius: 2, continuous: false, width: 0.5,
          stops: stops(0x353535, 0x484848)))
    #expect(
      darkDisabled[2]
        == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, srgb(0x177BE5).opacity(0.35)))

    let lightInactive = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: ControlState(appearsActive: false),
      frame: Self.sliderFrame,
      theme: .light
    ).drawOps
    #expect(lightInactive[0] == .fillRoundedRect(Self.track, cornerRadius: 2, srgb(0xE8E8E8)))
    #expect(
      lightInactive[2]
        == .fillRoundedRect(
          Self.halfTrack, cornerRadius: 2, SequoiaTheme.light.colors.trackInactive))

    let darkInactive = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: ControlState(appearsActive: false),
      frame: Self.sliderFrame,
      theme: .dark
    ).drawOps
    #expect(darkInactive[0] == .fillRoundedRect(Self.track, cornerRadius: 2, srgb(0x3F3F3F)))
    #expect(
      darkInactive[2]
        == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, SequoiaTheme.dark.colors.trackInactive)
    )
  }

  @Test
  func `a slider's knob is a circle with a hairline inside it and a shadow one point below`() {
    let light = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, frame: Self.sliderFrame, theme: .light
    ).drawOps
    let dark = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, frame: Self.sliderFrame, theme: .dark
    ).drawOps

    // The knob comes after the track: its shadow, its fill and the hairline inside it.
    #expect(
      light[3]
        == .blurShadow(
          Self.knob, cornerRadius: 10, continuous: false, offset: Point(x: 0, y: 1),
          blurSigma: 2.0,
          spread: 0, SequoiaTheme.light.colors.shadowColor))
    #expect(light[4] == knobFill(srgb(0xFFFFFF)))
    #expect(
      light[5]
        == .innerBorder(
          Self.knob, cornerRadius: 10, continuous: false, width: 0.5,
          stops: stops(0xE5E5E5, 0xBDBDBD)))
    #expect(
      dark[3]
        == .blurShadow(
          Self.knob, cornerRadius: 10, continuous: false, offset: Point(x: 0, y: 1),
          blurSigma: 2.0,
          spread: 0, SequoiaTheme.dark.colors.shadowColor))
    #expect(dark[4] == knobFill(srgb(0xFFFFFF)))
    #expect(
      dark[5]
        == .innerBorder(
          Self.knob, cornerRadius: 10, continuous: false, width: 0.5,
          stops: [
            GradientStop(color: Color(red: 1, green: 1, blue: 1, opacity: 0.35), location: 0),
            GradientStop(color: Color(red: 0, green: 0, blue: 0, opacity: 0.20), location: 1),
          ]))

    // The hairline is the knob's only border: an unfocused slider strokes nothing.
    #expect(
      !light.contains {
        if case .strokeRoundedRect = $0 { return true }
        return false
      })

    // Pressed, the knob is a tenth of the way to black in both appearances, and keeps its hairline
    // and its shadow.
    let lightPressed = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: ControlState(isPressed: true), frame: Self.sliderFrame,
      theme: .light
    ).drawOps
    let darkPressed = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: ControlState(isPressed: true), frame: Self.sliderFrame,
      theme: .dark
    ).drawOps
    #expect(
      lightPressed[4]
        == knobFill(Color(red: 0.9, green: 0.9, blue: 0.9)))
    #expect(
      darkPressed[4]
        == knobFill(Color(red: 0.9, green: 0.9, blue: 0.9)))
    #expect(lightPressed[3] == light[3])
    #expect(lightPressed[5] == light[5])
    #expect(darkPressed[3] == dark[3])
    #expect(darkPressed[5] == dark[5])

    // Disabled, the knob casts no shadow and keeps its bytes at 0.6 of its opacity.
    let lightDisabledKnob = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: .disabled, frame: Self.sliderFrame, theme: .light
    ).drawOps
    let darkDisabledKnob = SequoiaSliderRenderer().render(
      label: "Volume", value: 0.5, state: .disabled, frame: Self.sliderFrame, theme: .dark
    ).drawOps
    #expect(lightDisabledKnob.count == 5)
    #expect(
      lightDisabledKnob[3]
        == knobFill(srgb(0xFFFFFF).opacity(0.6)))
    #expect(
      darkDisabledKnob[3]
        == knobFill(srgb(0xFFFFFF).opacity(0.6)))
    #expect(lightDisabledKnob[4] == light[5])
    #expect(darkDisabledKnob[4] == dark[5])
  }

  @Test
  func `a progress bar draws its track in a slider's colors, and its sweep in the filled color`() {
    let lightHalf = SequoiaProgressRenderer().render(
      label: "Download", value: .determinate(0.5), frame: Self.progressFrame, theme: .light
    ).drawOps
    #expect(
      lightHalf == [
        .fillRoundedRect(Self.barTrack, cornerRadius: 3, srgb(0xE8E8E8)),
        .innerBorder(
          Self.barTrack, cornerRadius: 3, continuous: false, width: 0.5,
          stops: stops(0xDFDFDF, 0xE2E2E2)),
        .save,
        .clipRoundedRect(Self.barTrack, cornerRadius: 3, continuous: false),
        .fillRoundedRect(Self.halfBar, cornerRadius: 3, srgb(0x0A82FF)),
        .restore,
      ])

    let darkHalf = SequoiaProgressRenderer().render(
      label: "Download", value: .determinate(0.5), frame: Self.progressFrame, theme: .dark
    ).drawOps
    #expect(
      darkHalf == [
        .fillRoundedRect(Self.barTrack, cornerRadius: 3, srgb(0x3F3F3F)),
        .innerBorder(
          Self.barTrack, cornerRadius: 3, continuous: false, width: 0.5,
          stops: stops(0x353535, 0x484848)),
        .save,
        .clipRoundedRect(Self.barTrack, cornerRadius: 3, continuous: false),
        .fillRoundedRect(Self.halfBar, cornerRadius: 3, srgb(0x177BE5)),
        .restore,
      ])

    // An empty bar is its unfilled track and the hairline alone; the sweep, 35% of the bar wide, is
    // a quarter of the way from beyond the left end to beyond the right one; an inactive window
    // grays the filled part and leaves the track as it is.
    for (theme, fill, track, hairline, gray) in [
      (
        SequoiaTheme.light, srgb(0x0A82FF), lightHalf[0], lightHalf[1],
        SequoiaTheme.light.colors.trackInactive
      ),
      (
        SequoiaTheme.dark, srgb(0x177BE5), darkHalf[0], darkHalf[1],
        SequoiaTheme.dark.colors.trackInactive
      ),
    ] {
      let empty = SequoiaProgressRenderer().render(
        label: "Download", value: .determinate(0), frame: Self.progressFrame, theme: theme
      ).drawOps
      #expect(empty == [track, hairline])

      let sweep = SequoiaProgressRenderer().render(
        label: "Download", value: .indeterminate(phase: 0.25), frame: Self.progressFrame,
        theme: theme
      ).drawOps
      #expect(sweep[0] == track)
      #expect(sweep[1] == hairline)
      #expect(
        sweep[4]
          == .fillRoundedRect(Rect(x: -2.5, y: 3, width: 70, height: 6), cornerRadius: 3, fill))

      let inactive = SequoiaProgressRenderer().render(
        label: "Download", value: .determinate(0.5), appearsActive: false,
        frame: Self.progressFrame, theme: theme
      ).drawOps
      #expect(inactive[0] == track)
      #expect(inactive[1] == hairline)
      #expect(inactive[4] == .fillRoundedRect(Self.halfBar, cornerRadius: 3, gray))
    }
  }

  /// A progress bar of the regular size takes up 18 pt, as wide as it is asked to be, and draws its track of 6 pt,
  /// 12 px at 2x, in the middle of them.
  @MainActor
  @Test func `a progress bar of the regular size is 18 pt high with its 6 pt track in the middle`()
    throws
  {
    let graph = ViewGraph()
    let surface = graph.addSurface(
      ProgressView("Download", value: 0.5)
        .frame(width: 200)
        .padding(10)
    )
    let ops = graph.render(surface: surface, in: Size(width: 220, height: 38))
    let tree = try #require(graph.accessibilityTree(for: surface))
    let bar = try #require(accessibilityNode(labelled: "Download", in: tree))
    #expect(bar.info.bounds == Rect(x: 10, y: 10, width: 200, height: 18))
    #expect(bar.info.value == "50%")

    #expect(
      ops[0]
        == .fillRoundedRect(
          Rect(x: 10, y: 16, width: 200, height: 6), cornerRadius: 3, srgb(0xE8E8E8)))
    #expect(
      ops[4]
        == .fillRoundedRect(
          Rect(x: 10, y: 16, width: 100, height: 6), cornerRadius: 3, srgb(0x0A82FF)))
  }

  /// A slider and a progress bar of an accent other than blue fill the filled part of their track with the theme's
  /// accent, as `SequoiaRadioRenderer` fills a selected radio button: nothing is measured of any other accent. The
  /// unfilled track and the hairline are the measured ones whatever the accent; disabled fades the accent to 0.35 of
  /// its opacity; an inactive window grays it; and a theme of the blue accent draws as the static one.
  @Test
  func
    `a slider and a progress bar of another accent than blue fill their tracks with that accent`()
  {
    func slider(_ state: ControlState, _ theme: SequoiaTheme) -> [DrawOp] {
      SequoiaSliderRenderer().render(
        label: "Volume", value: 0.5, state: state, frame: Self.sliderFrame, theme: theme
      ).drawOps
    }
    func bar(_ value: SequoiaProgressValue, appearsActive: Bool = true, theme: SequoiaTheme)
      -> [DrawOp]
    {
      SequoiaProgressRenderer().render(
        label: "Download", value: value, appearsActive: appearsActive, frame: Self.progressFrame,
        theme: theme
      ).drawOps
    }
    let sweepRect = Rect(x: -2.5, y: 3, width: 70, height: 6)

    for base in [SequoiaTheme.light, .dark] {
      let scheme = "\(base.colorScheme)"
      let theme = SequoiaTheme(colorScheme: base.colorScheme, accentColor: .purple)
      let accent = AccentColor.purple.color(for: base.colorScheme)

      #expect(
        slider(.normal, theme)[2] == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, accent),
        "\(scheme) slider")
      #expect(
        slider(.normal, theme)[2] != slider(.normal, base)[2],
        "\(scheme) slider: not the blue accent")
      #expect(
        slider(.normal, theme)[0] == slider(.normal, base)[0], "\(scheme) slider: unfilled track")
      #expect(slider(.normal, theme)[1] == slider(.normal, base)[1], "\(scheme) slider: hairline")
      #expect(
        slider(.disabled, theme)[2]
          == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, scaleAlpha(accent, by: 0.35)),
        "\(scheme) disabled slider")
      #expect(
        slider(ControlState(appearsActive: false), theme)[2]
          == .fillRoundedRect(Self.halfTrack, cornerRadius: 2, base.colors.trackInactive),
        "\(scheme) inactive slider")

      #expect(
        bar(.determinate(0.5), theme: theme)[4]
          == .fillRoundedRect(Self.halfBar, cornerRadius: 3, accent),
        "\(scheme) progress bar")
      #expect(
        bar(.determinate(0.5), theme: theme)[4] != bar(.determinate(0.5), theme: base)[4],
        "\(scheme) progress bar: not the blue accent")
      #expect(
        bar(.determinate(0.5), theme: theme)[0...1] == bar(.determinate(0.5), theme: base)[0...1],
        "\(scheme) progress bar: unfilled track and hairline")
      #expect(
        bar(.indeterminate(phase: 0.25), theme: theme)[4]
          == .fillRoundedRect(sweepRect, cornerRadius: 3, accent),
        "\(scheme) progress bar sweep")
      #expect(
        bar(.determinate(0.5), appearsActive: false, theme: theme)[4]
          == .fillRoundedRect(Self.halfBar, cornerRadius: 3, base.colors.trackInactive),
        "\(scheme) inactive progress bar")

      let blue = SequoiaTheme(colorScheme: base.colorScheme, accentColor: .blue)
      #expect(slider(.normal, blue) == slider(.normal, base), "\(scheme) slider")
      #expect(
        bar(.determinate(0.5), theme: blue) == bar(.determinate(0.5), theme: base),
        "\(scheme) progress bar")
    }
  }

  private func accessibilityNode(labelled label: String, in root: AccessibilityNode)
    -> AccessibilityNode?
  {
    if root.info.label == label { return root }
    for child in root.children {
      if let found = accessibilityNode(labelled: label, in: child) { return found }
    }
    return nil
  }
}
