import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// The sizes and colors macOS 15.7.7 draws a radio button, a knob, a card and a segment's title with, each expected
/// value written here from its bytes, apart from the renderer's own.
@Suite struct SequoiaPrecisionVisualTests {
  private static let frame = Rect(x: 10, y: 20, width: 140, height: 22)
  private static let circle = Rect(x: 10, y: 24, width: 14, height: 14)
  private static let dot = Rect(x: 14.25, y: 28.25, width: 5.5, height: 5.5)

  private static func srgb(_ hex: UInt32) -> Color {
    Color(
      red: Double((hex >> 16) & 0xFF) / 255.0,
      green: Double((hex >> 8) & 0xFF) / 255.0,
      blue: Double(hex & 0xFF) / 255.0)
  }

  private static func stops(_ top: Color, _ bottom: Color) -> [GradientStop] {
    [GradientStop(color: top, location: 0), GradientStop(color: bottom, location: 1)]
  }

  private static func stops(_ top: UInt32, _ bottom: UInt32) -> [GradientStop] {
    stops(srgb(top), srgb(bottom))
  }

  private static func circleFill(_ stops: [GradientStop]) -> DrawOp {
    .fillLinearGradient(
      circle, cornerRadius: 7, continuous: false, start: Point(x: 10, y: 24),
      end: Point(x: 10, y: 38), stops: stops)
  }

  private static func circleBorder(_ stops: [GradientStop]) -> DrawOp {
    .innerBorder(circle, cornerRadius: 7, continuous: false, width: 0.5, stops: stops)
  }

  @MainActor
  private func radio(
    isSelected: Bool, state: ControlState = .normal, size: ControlSize = .regular,
    theme: SequoiaTheme
  ) -> [DrawOp] {
    SequoiaRadioRenderer().render(
      label: "", isSelected: isSelected, size: size, state: state, frame: Self.frame, theme: theme,
      textMeasurer: FixedWidthTextMeasurer()
    ).drawOps
  }

  @Test func `switch and slider knob sizes are the measured ones at every control size`() {
    let expected: [(ControlSize, width: Double, height: Double, knob: Double, slider: Double)] = [
      (.mini, 26, 15, 13, 14), (.small, 32, 18, 16, 16), (.regular, 38, 22, 20, 20),
      (.large, 38, 22, 20, 22),
    ]
    for (size, width, height, knob, slider) in expected {
      let metrics = SequoiaTheme.light.metrics(for: size)
      #expect(metrics.switchWidth == width, "\(size)")
      #expect(metrics.switchHeight == height, "\(size)")
      #expect(metrics.switchKnobDiameter == knob, "\(size)")
      // The knob lies one point inside its track.
      #expect((metrics.switchHeight - metrics.switchKnobDiameter) / 2 == 1, "\(size)")
      #expect(metrics.sliderKnobDiameter == slider, "\(size)")
    }
  }

  @MainActor
  @Test func `a selected radio is a blue gradient in an inner hairline around a shadowed dot`() {
    let cases = [
      (
        SequoiaTheme.light, Self.stops(0x258FFF, 0x047CFF),
        Self.stops(
          Color(red: 1, green: 1, blue: 1, opacity: 0.18),
          Color(red: 0, green: 0, blue: 0, opacity: 0.12)), Self.srgb(0xFFFFFF)
      ),
      (
        SequoiaTheme.dark, Self.stops(0x1769E5, 0x155FD0), Self.stops(0x4A8CEB, 0x1049A6),
        Self.srgb(0xF0F5FD)
      ),
    ]
    for (theme, fill, border, dot) in cases {
      let ops = radio(isSelected: true, theme: theme)
      // The circle's own shadow comes first.
      #expect(
        Array(ops.dropFirst()) == [
          Self.circleFill(fill),
          Self.circleBorder(border),
          .blurShadow(
            Self.dot, cornerRadius: 2.75, continuous: false, offset: Point(x: 0, y: 0.5),
            blurSigma: 0.75, spread: 0, theme.colors.shadowColor),
          .fillRoundedRect(Self.dot, cornerRadius: 2.75, dot),
        ], "\(theme.colorScheme)")
    }
  }

  @MainActor
  @Test func `an unselected radio is an opaque fill in an inner hairline`() {
    let light = radio(isSelected: false, theme: .light)
    #expect(
      Array(light.dropFirst()) == [
        Self.circleFill(Self.stops(0xFFFFFF, 0xFFFFFF)),
        Self.circleBorder(Self.stops(0xDCDCDC, 0xBBBBBB)),
      ])
    let dark = radio(isSelected: false, theme: .dark)
    #expect(
      Array(dark.dropFirst()) == [
        Self.circleFill(Self.stops(0x5F5F5F, 0x5F5F5F)),
        Self.circleBorder(Self.stops(0x7F7F7F, 0x555555)),
      ])
  }

  @MainActor
  @Test func `a radio of another accent than blue is filled with that accent`() {
    for scheme in ColorScheme.allCases {
      let theme = SequoiaTheme(colorScheme: scheme, accentColor: .purple)
      let accent = AccentColor.purple.color(for: scheme)
      #expect(
        radio(isSelected: true, theme: theme).contains(
          Self.circleFill(Self.stops(accent, accent))), "\(scheme)")
    }
  }

  @Test func `a popover's card is the measured opaque fill in a gradient hairline`() {
    let cases = [
      (SequoiaTheme.light, Self.srgb(0xF4F4F4), Self.stops(0xE9E9E9, 0xD5D5D5)),
      (SequoiaTheme.dark, Self.srgb(0x292929), Self.stops(0x383838, 0x242424)),
    ]
    for (theme, fill, border) in cases {
      let ops = SequoiaMaterialSurface().drawOps(
        role: .popover, frame: Self.frame, cornerRadius: 6, theme: theme)
      #expect(ops.count == 3, "\(theme.colorScheme)")
      #expect(
        ops[1] == .backdropBlur(Self.frame, cornerRadius: 6, sigma: 0, tint: fill),
        "\(theme.colorScheme)")
      #expect(
        ops[2]
          == .innerBorder(Self.frame, cornerRadius: 6, continuous: true, width: 0.5, stops: border),
        "\(theme.colorScheme)")
    }
  }

  @MainActor
  @Test func `a segment's title is centered by its own width with 6.75 pt clear at each side`()
    throws
  {
    let measurer = FixedWidthTextMeasurer()
    let graph = ViewGraph()
    let titles = ["Light", "Automatic"]
    let surface = graph.addSurface(
      SegmentedControl(label: "Mode", segments: titles, selectedIndex: .constant(0)))
    _ = graph.render(surface: surface, in: Size(width: 400, height: 40))
    let bounds = try #require(graph.accessibilityTree(for: surface)).info.bounds
    let style = TextStyle(
      families: SequoiaTheme.light.typography.families, size: 13, weight: .medium, color: .black)
    let widest = measurer.measure("Automatic", style: style, proposedWidth: nil).width
    #expect(abs(bounds.width - (widest + 13.5) * 2) < 1e-9)

    let ops = SequoiaSegmentedRenderer().render(
      label: "Mode", segments: titles, selectedIndex: 0, frame: bounds, theme: .light,
      textMeasurer: measurer
    ).drawOps
    let segments = SequoiaSegmentedRenderer().segmentRects(count: 2, in: bounds)
    var index = 0
    for case .text(let title, let style, let point, let width) in ops {
      let measured = measurer.measure(title, style: style, proposedWidth: nil).width
      let segment = segments[index]
      #expect(
        abs(point.x + measured / 2 - (segment.x + segment.width / 2)) < 1e-9, "\(title)")
      // The title has at least the width it is measured at, so it does not wrap.
      #expect(width >= measured - 1e-9, "\(title)")
      index += 1
    }
    #expect(index == 2)
  }

  @MainActor
  @Test func `a search field's lens is an inner border, its handle starting at the lens's edge`()
    throws
  {
    let ops = SequoiaTextFieldRenderer().render(
      label: "Search", text: "", placeholder: "Search", selection: TextRange(.start, .start),
      preedit: nil, caret: .start, style: .search, size: .regular, state: .normal,
      frame: Self.frame, theme: .light, textMeasurer: FixedWidthTextMeasurer()
    ).drawOps
    let gray = SequoiaTheme.light.colors.labelSecondary
    let lens = try #require(
      ops.compactMap { op -> Rect? in
        if case .innerBorder(let rect, let radius, false, _, let stops) = op,
          radius == rect.width / 2, stops == Self.stops(gray, gray)
        {
          return rect
        }
        return nil
      }.first)
    #expect(lens.size == Size(width: 10, height: 10))
    // Whole device pixels at 2x.
    #expect((lens.x * 2).rounded() == lens.x * 2)
    #expect((lens.y * 2).rounded() == lens.y * 2)
    #expect(ops.contains(.translate(x: lens.x + 5, y: lens.y + 5)))
    #expect(
      ops.contains {
        if case .fillRoundedRect(let rect, _, gray) = $0 { return rect.x == 5 }
        return false
      })
  }
}
