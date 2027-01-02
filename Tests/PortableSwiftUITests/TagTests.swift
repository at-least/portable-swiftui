import PortableSwiftUI
import Testing

/// A view of its own `body`, as an option of a `Picker` often is, which shows one of two titles.
@MainActor
private struct CompositeOption: View {
  var showsFirst = true

  var body: some View {
    if showsFirst {
      Text("First").tag(1)
    } else {
      Text("Second").tag(2)
    }
  }
}

/// A control the graph reconciles itself, as a `Divider` is, which is no option of a `Picker` and holds none.
@MainActor
private struct TestDivider: CustomPrimitiveView {
  func sizeThatFits(
    _ proposal: ProposedViewSize,
    environment: EnvironmentValues,
    textMeasurer: any TextMeasurer
  ) -> Size {
    Size(width: proposal.width ?? 0, height: 1)
  }

  func draw(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> [DrawOp] {
    [.fillRect(frame, .secondary)]
  }

  func accessibility(
    in frame: Rect,
    environment: EnvironmentValues,
    interaction: PrimitiveInteractionState
  ) -> AccessibilityInfo {
    AccessibilityInfo(role: .group, label: "", value: nil, bounds: frame, actions: [])
  }
}

@MainActor
struct TagTests {
  @Test
  func `tag reads options through a stack, a view with a body of its own, an if and a nested tag`()
  {
    // A composite option: a stack of an image and a text, titled by its text.
    let composite = HStack(spacing: 4) {
      Image(systemName: "star")
      Text("Favourite")
    }
    .tag("fav")
    .taggedOptions()
    #expect(composite.map { $0.tag.base as? String } == ["fav"])
    #expect(composite.map(\.title) == ["Favourite"])

    // A view with a `body` of its own, read through its `body`, and the options tagged inside a stack.
    let ownBody = CompositeOption().taggedOptions()
    #expect(ownBody.map(\.title) == ["First"])
    #expect(CompositeOption(showsFirst: false).taggedOptions().map(\.title) == ["Second"])
    let inStack = VStack {
      Text("One").tag(1)
      Text("Two").tag(2)
    }
    .taggedOptions()
    #expect(inStack.map(\.title) == ["One", "Two"])

    // A tag on a view already tagged: the outer tag is the option's, and the title is read through the inner one.
    let nested = Text("A").tag(1).tag("outer").taggedOptions()
    #expect(nested.map { $0.tag.base as? String } == ["outer"])
    #expect(nested.map(\.title) == ["A"])

    // An `if` on its own, as a `Picker`'s content is built.
    func conditional(_ showFirst: Bool) -> some View {
      if showFirst {
        Text("E").tag(5)
      } else {
        Text("F").tag(6)
      }
    }
    #expect(conditional(true).taggedOptions().map(\.title) == ["E"])
    #expect(conditional(false).taggedOptions().map(\.title) == ["F"])
  }

  @Test
  func `an accessibility label outside a tag is the option's title where the option is no Text`() {
    let red = Circle().fill(.red).frame(width: 8, height: 8)
    let outside = red.tag(5).accessibilityLabel("Red").taggedOptions()
    #expect(outside.map(\.title) == ["Red"])
    // The outermost label wins, and a `Text` is read through the labels around it.
    let both = red.accessibilityLabel("Inner").tag(5).accessibilityLabel("Outer").taggedOptions()
    #expect(both.map(\.title) == ["Outer"])
    let text = Text("A").tag(1).accessibilityLabel("Label").taggedOptions()
    #expect(text.map(\.title) == ["A"])
    let none = red.tag(6).taggedOptions()
    #expect(none.map(\.title) == [""])
  }

  @Test
  func `a view the graph reconciles itself inside a Picker's content is no option and is skipped`()
  {
    let options = Group {
      Text("One").tag(1)
      TestDivider()
      Text("Two").tag(2)
    }
    .taggedOptions()
    #expect(options.map(\.title) == ["One", "Two"])
    #expect(TestDivider().taggedOptions().isEmpty)
    #expect(Spacer().taggedOptions().isEmpty)
  }

  @Test
  func
    `an option is disabled by a disabled modifier inside its tag or around it, as the environment says`()
  {
    let options = Group {
      Text("On").tag(1)
      Text("Off").tag(2).disabled(true)
      Text("Stuck").tag(3).disabled(true).disabled(false)
      Text("Inside").disabled(true).tag(4)
      Text("Rescued").environment(\.isEnabled, true).tag(5).disabled(true)
      Text("Off too").tag(6)
    }
    .disabled(true)
    .taggedOptions()
    // A `.disabled(true)` around a group reaches each option in it, and `.disabled(false)` enables nothing.
    #expect(options.map(\.title) == ["On", "Off", "Stuck", "Inside", "Rescued", "Off too"])
    #expect(options.map(\.isDisabled) == [true, true, true, true, false, true])

    // The same with nothing disabled around the group.
    let enabled = Group {
      Text("On").tag(1)
      Text("Off").tag(2).disabled(true)
      Text("Rescued").environment(\.isEnabled, true).tag(5).disabled(true)
    }
    .taggedOptions()
    #expect(enabled.map(\.isDisabled) == [false, true, false])
  }

  @Test
  func `a ForEach gives the views of its elements to a reader by value, each read as its own view`()
  {
    let rows = ForEach(0..<3) { index in Text("Row \(index)").tag(index) }
    #expect((rows as any View) is any ForEachContentEnumerable)

    var views: [any View] = []
    rows.appendElementViews(into: &views)
    #expect(views.count == 3)
    // Each element's view is read as the view it is: a tagged `Text` is an option of its own.
    #expect(views.map { $0.optionTitle() } == ["Row 0", "Row 1", "Row 2"])
    #expect(views.flatMap { $0.taggedOptions() }.map { $0.tag.base as? Int } == [0, 1, 2])

    // The same views through the readers by value, without the `body` a `ForEach` has none of.
    #expect(optionChildren(of: rows).map { $0.optionTitle() } == ["Row 0", "Row 1", "Row 2"])
    #expect(wrappingChildren(of: rows).isEmpty)
    #expect(rows.taggedOptions().map(\.title) == ["Row 0", "Row 1", "Row 2"])

    // A `ForEach` of views with a body of their own is read through each body.
    let composites = ForEach([true, false], id: \.self) { CompositeOption(showsFirst: $0) }
    #expect(optionChildren(of: composites).map { $0.optionTitle() } == ["First", "Second"])
    var none: [any View] = []
    ForEach(0..<0, content: { _ in Text("None") }).appendElementViews(into: &none)
    #expect(none.isEmpty)
  }

  @Test func `a reader by value looks through an AnyView to the view it holds`() {
    let anyView = AnyView(Text("Held").tag(1))
    #expect((anyView as any View) is any AnyContentWrappingView)
    #expect(optionChildren(of: anyView).map { $0.optionTitle() } == ["Held"])
    #expect(wrappingChildren(of: anyView).count == 1)
    #expect(
      wrappingChildren(of: AnyView(Group { Text("In a group") })).map { $0.optionTitle() } == [
        "In a group"
      ])
    // A `ForEach` and a view the graph reconciles itself are not looked through.
    #expect(wrappingChildren(of: ForEach(0..<2) { _ in Text("Row") }).isEmpty)
    #expect(wrappingChildren(of: TestDivider()).isEmpty)
  }
}
