import PortableSwiftUI
import PortableSwiftUIComponents
import Testing

/// The container and the placeholder of a macOS 15 text field as `SequoiaTextFieldRenderer` emits them: the fill and
/// the hairline `innerBorder` of a `.roundedBorder` and of a `.search` field in Light and Dark, enabled and disabled;
/// the search field's corner radius; and the placeholder's color.
@MainActor
@Suite struct SequoiaTextFieldVisualTests {
  @Test(arguments: borderedStyles)
  func `light enabled field is filled white under a hairline border that darkens downwards`(
    style: SequoiaTextFieldStyle
  ) {
    let rendered = render(style: style, theme: .light)

    #expect(
      containerOps(of: rendered)
        == [
          .fillSquircle(frame, cornerRadius: 5, srgb(0xFF, 0xFF, 0xFF)),
          .innerBorder(
            frame, cornerRadius: 5, continuous: true, width: 0.5,
            stops: [srgbStop(0xE1, 0xE1, 0xE1, at: 0), srgbStop(0xBA, 0xBA, 0xBA, at: 1)]),
        ])
  }

  @Test(arguments: borderedStyles)
  func `light disabled field is filled light gray under a flatter hairline border`(
    style: SequoiaTextFieldStyle
  ) {
    let rendered = render(style: style, theme: .light, state: .disabled)

    #expect(
      containerOps(of: rendered)
        == [
          .fillSquircle(frame, cornerRadius: 5, srgb(0xF6, 0xF6, 0xF6)),
          .innerBorder(
            frame, cornerRadius: 5, continuous: true, width: 0.5,
            stops: [srgbStop(0xE5, 0xE5, 0xE5, at: 0), srgbStop(0xD2, 0xD2, 0xD2, at: 1)]),
        ])
  }

  @Test(arguments: borderedStyles)
  func
    `dark enabled field is filled by a top to bottom gradient under a lightening border`(
      style: SequoiaTextFieldStyle
    )
  {
    let rendered = render(style: style, theme: .dark)

    #expect(
      containerOps(of: rendered)
        == [
          .fillLinearGradient(
            frame, cornerRadius: 5, continuous: true,
            start: Point(x: 110, y: 20), end: Point(x: 110, y: 42),
            stops: [
              srgbStop(0x30, 0x30, 0x30, at: 0),
              srgbStop(0x33, 0x33, 0x33, at: 0.15),
              srgbStop(0x34, 0x34, 0x34, at: 1),
            ]),
          .innerBorder(
            frame, cornerRadius: 5, continuous: true, width: 0.5,
            stops: [srgbStop(0x45, 0x45, 0x45, at: 0), srgbStop(0x60, 0x60, 0x60, at: 1)]),
        ])
  }

  @Test(arguments: borderedStyles)
  func `dark disabled field is filled dark gray under a flatter hairline border`(
    style: SequoiaTextFieldStyle
  ) {
    let rendered = render(style: style, theme: .dark, state: .disabled)

    #expect(
      containerOps(of: rendered)
        == [
          .fillSquircle(frame, cornerRadius: 5, srgb(0x2E, 0x2E, 0x2E)),
          .innerBorder(
            frame, cornerRadius: 5, continuous: true, width: 0.5,
            stops: [srgbStop(0x3D, 0x3D, 0x3D, at: 0), srgbStop(0x4C, 0x4C, 0x4C, at: 1)]),
        ])
  }

  @Test(arguments: ControlSize.allCases)
  func
    `a search field takes the control corner radius of its size, not a pill`(
      size: ControlSize
    )
  {
    // The theme's control radius: 3.5 for mini, 4 for small, 5 for regular and 6 for large.
    let controlRadii: [ControlSize: Double] = [.mini: 3.5, .small: 4, .regular: 5, .large: 6]
    let radius = controlRadii[size] ?? -1
    #expect(radius == SequoiaTheme.light.radii.control(for: size))
    #expect(radius == SequoiaTheme.dark.radii.control(for: size))
    #expect(radius < frame.height / 2)

    for theme in [SequoiaTheme.light, .dark] {
      for style in borderedStyles {
        let ops = containerOps(of: render(style: style, theme: theme, size: size))
        #expect(ops.count == 2)
        for op in ops {
          switch op {
          case .fillSquircle(_, let opRadius, _),
            .fillLinearGradient(_, let opRadius, _, _, _, _),
            .innerBorder(_, let opRadius, _, _, _):
            #expect(opRadius == radius)
          default:
            Issue.record(
              "Not a container op: \(op); expected .fillSquircle, .fillLinearGradient or .innerBorder for the field's container, found: \(ops.snapshot)"
            )
          }
        }
      }
    }
  }

  @Test(arguments: SequoiaTextFieldStyle.allCases)
  func
    `placeholder takes the tertiary label color in both appearances, text the primary one`(
      style: SequoiaTextFieldStyle
    )
  {
    for theme in [SequoiaTheme.light, .dark] {
      let placeholderColors = textColors(of: render(style: style, theme: theme))
      #expect(placeholderColors == [theme.colors.labelTertiary])
      #expect(placeholderColors != [theme.colors.labelSecondary])

      let contentColors = textColors(of: render(style: style, theme: theme, text: "Sequoia"))
      #expect(contentColors == [theme.colors.labelPrimary])
    }
    // The tertiary label color is macOS 15's placeholderTextColor, 0.2471.
    #expect(SequoiaTheme.light.colors.labelTertiary.opacity == 0.259)
    #expect(SequoiaTheme.dark.colors.labelTertiary.opacity == 0.247)
  }

  @Test
  func `a plain field draws no container in any appearance or state`() {
    for theme in [SequoiaTheme.light, .dark] {
      for state in [ControlState.normal, .disabled, ControlState(isFocused: true)] {
        #expect(containerOps(of: render(style: .plain, theme: theme, state: state)).isEmpty)
      }
    }
  }

  @Test(arguments: borderedStyles)
  func
    `a focused field keeps its fill and inner border, with the focus ring as its one stroke`(
      style: SequoiaTextFieldStyle
    )
  {
    for theme in [SequoiaTheme.light, .dark] {
      let unfocused = render(style: style, theme: theme)
      let focused = render(
        style: style, theme: theme, state: ControlState(isFocused: true, appearsActive: true))
      #expect(containerOps(of: focused) == containerOps(of: unfocused))
      #expect(focusRings(of: unfocused).isEmpty)
      #expect(focusRings(of: focused).count == 1)
      let outset = theme.radii.focusRingOutset
      let ring = DrawOp.strokeSquircle(
        Rect(
          x: frame.x - outset, y: frame.y - outset, width: frame.width + outset * 2,
          height: frame.height + outset * 2),
        cornerRadius: theme.radii.control(for: .regular) + outset,
        lineWidth: theme.radii.focusRingLineWidth,
        theme.colors.focusRing)

      #expect(focusRings(of: focused) == [ring])
    }
  }

  private func render(
    style: SequoiaTextFieldStyle,
    theme: SequoiaTheme,
    state: ControlState = .normal,
    text: String = "",
    size: ControlSize = .regular
  ) -> RenderedTextField {
    let caret = TextPosition(endOf: text)
    return SequoiaTextFieldRenderer().render(
      label: "Field",
      text: text,
      placeholder: "Placeholder",
      selection: TextRange(caret, caret),
      preedit: nil,
      caret: caret,
      style: style,
      size: size,
      state: state,
      frame: frame,
      theme: theme,
      textMeasurer: FixedWidthTextMeasurer())
  }

  /// The ops that fill or border a field's container: its fill, its gradient and its inner border, in their order. The
  /// lens of a search field is an inner border too, and lies within the frame.
  private func containerOps(of rendered: RenderedTextField) -> [DrawOp] {
    rendered.drawOps.filter { op in
      switch op {
      case .fillSquircle(let rect, _, _), .fillLinearGradient(let rect, _, _, _, _, _),
        .innerBorder(let rect, _, _, _, _):
        rect == frame
      default: false
      }
    }
  }

  /// The ops that stroke a squircle: a field's focus ring, the one stroke it draws.
  private func focusRings(of rendered: RenderedTextField) -> [DrawOp] {
    rendered.drawOps.filter { op in
      if case .strokeSquircle = op { return true }
      return false
    }
  }

  /// The colors of the text ops, in their order.
  private func textColors(of rendered: RenderedTextField) -> [Color] {
    rendered.drawOps.compactMap { op in
      if case .text(_, let style, _, _) = op { return style.color }
      return nil
    }
  }
}

private let frame = Rect(x: 10, y: 20, width: 200, height: 22)

/// The styles whose field draws a container.
private let borderedStyles: [SequoiaTextFieldStyle] = [.roundedBorder, .search]

/// An opaque sRGB color from its red, green and blue bytes.
private func srgb(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Color {
  Color(red: Double(red) / 255.0, green: Double(green) / 255.0, blue: Double(blue) / 255.0)
}

/// A gradient stop of an opaque sRGB color at `location`.
private func srgbStop(_ red: UInt8, _ green: UInt8, _ blue: UInt8, at location: Double)
  -> GradientStop
{
  GradientStop(color: srgb(red, green, blue), location: location)
}
