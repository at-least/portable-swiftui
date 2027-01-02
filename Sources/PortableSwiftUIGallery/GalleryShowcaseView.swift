public import PortableSwiftUI
public import PortableSwiftUIComponents

import struct Foundation.URL

/// The pages a link of the showcase pushes onto its `NavigationStack`.
public enum ShowcasePage: Hashable, Sendable {
  case about
}

/// What the showcase is built from, as its table lists it.
struct Component: Identifiable, Hashable, Sendable {
  let id: Int
  let name: String
  let year: Int
  let layer: String
  /// The year as a column shows it, sorted by `year` itself.
  var yearText: String { String(year) }
}

/// A control the grid of the showcase names.
struct Feature: Identifiable, Hashable, Sendable {
  let id: Int
  let name: String
  let detail: String
  /// A symbol of `SystemIcons.supportedNames`.
  let symbol: String
}

/// Colors the Swift source of the showcase's editor: keywords semibold in the keyword color, strings, numbers and
/// comments in theirs, each line on its own, as `TextSyntaxHighlighter` is asked for one. Offsets are UTF-8 bytes of
/// the line, and every delimiter is ASCII, so the scan is over bytes; a word is a keyword when it is one whole.
enum SwiftHighlighter {
  struct Palette: Sendable {
    var keyword: Color
    var string: Color
    var number: Color
    var comment: Color
  }

  static let light = Palette(
    keyword: .purple,
    string: Color(red: 0.79, green: 0.31, blue: 0.0),
    number: .blue,
    comment: .gray)
  static let dark = Palette(
    keyword: Color(red: 0.83, green: 0.52, blue: 1.0),
    string: Color(red: 1.0, green: 0.5, blue: 0.4),
    number: Color(red: 0.47, green: 0.76, blue: 1.0),
    comment: Color(red: 0.55, green: 0.58, blue: 0.62))

  static let keywords: Set<String> = [
    "associatedtype", "async", "await", "break", "case", "class", "continue", "defer", "do", "else",
    "enum",
    "extension",
    "false", "fileprivate", "for", "func", "guard", "if", "import", "in", "init", "inout",
    "internal", "is", "let",
    "nil", "open", "operator", "private", "protocol", "public", "repeat", "return", "self", "Self",
    "static", "struct",
    "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "var", "where",
    "while", "some",
    "any",
  ]

  private static let slash = UInt8(ascii: "/")
  private static let quote = UInt8(ascii: "\"")
  private static let backslash = UInt8(ascii: "\\")
  private static let dot = UInt8(ascii: ".")
  private static let underscore = UInt8(ascii: "_")

  /// The highlighter of `palette`, for `textEditorSyntaxHighlighter(_:)`.
  static func highlighter(_ palette: Palette) -> TextSyntaxHighlighter {
    { line in spans(of: line, in: palette) }
  }

  static func spans(of line: String, in palette: Palette) -> [TextHighlightSpan] {
    let bytes = Array(line.utf8)
    var spans: [TextHighlightSpan] = []
    var index = 0
    while index < bytes.count {
      let byte = bytes[index]
      // A comment runs from `//` to the end of the line.
      if byte == slash, index + 1 < bytes.count, bytes[index + 1] == slash {
        spans.append(TextHighlightSpan(range: index..<bytes.count, color: palette.comment))
        break
      }
      // A string literal, ending at the quote no backslash escapes; a backslash escapes the byte after it, another
      // backslash too, so the quote after two backslashes ends the string.
      if byte == quote {
        var end = index + 1
        while end < bytes.count,
          bytes[end] != quote || quoteIsEscaped(at: end, opening: index, in: bytes)
        {
          end += 1
        }
        end = min(end + 1, bytes.count)
        spans.append(TextHighlightSpan(range: index..<end, color: palette.string))
        index = end
        continue
      }
      // A word, which an underscore may start as Swift lets one: a keyword, or nothing.
      if isLetter(byte) || byte == underscore {
        var end = index
        while end < bytes.count,
          isLetter(bytes[end]) || isDigit(bytes[end]) || bytes[end] == underscore
        {
          end += 1
        }
        let word = String(decoding: bytes[index..<end], as: UTF8.self)
        if keywords.contains(word) {
          spans.append(
            TextHighlightSpan(range: index..<end, color: palette.keyword, weight: .semibold))
        }
        index = end
        continue
      }
      // A number.
      if isDigit(byte) {
        var end = index
        while end < bytes.count, isDigit(bytes[end]) || bytes[end] == dot { end += 1 }
        spans.append(TextHighlightSpan(range: index..<end, color: palette.number))
        index = end
        continue
      }
      index += 1
    }
    return spans
  }

  private static func isLetter(_ byte: UInt8) -> Bool {
    (65...90).contains(byte) || (97...122).contains(byte)
  }

  private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }

  /// Whether the quote at `offset`, in the string literal that opens at `opening`, is escaped: an odd number of
  /// backslashes precedes it.
  private static func quoteIsEscaped(at offset: Int, opening: Int, in bytes: [UInt8]) -> Bool {
    var backslashes = 0
    while offset - backslashes - 1 > opening, bytes[offset - backslashes - 1] == backslash {
      backslashes += 1
    }
    return backslashes % 2 == 1
  }

  /// The source the editor shows: a page of a stack, as SwiftUI spells it.
  static let sample = """
    // One page of a stack, as SwiftUI spells it.
    struct AboutPage: View {
      @State private var visits = 0

      var body: some View {
        Form {
          Section("Build") {
            LabeledContent("Design", value: "macOS 15 Sequoia")
            LabeledContent("Visits", value: String(visits))
          }
        }
        .navigationTitle("About")
        .onAppear { visits += 1 }
      }
    }
    """
}

/// The expanded showcase of macOS 15 Sequoia controls, Wave 4 and Wave 5, in Light and Dark: a `NavigationStack`
/// whose page scrolls a header card on `.regularMaterial`, a table with sortable columns behind a search field, a
/// form of sections, labeled contents, a disclosure group and pickers, a syntax-highlighted editor with line numbers
/// that a shortcut focuses, a grid of controls, and an about page a link pushes to; a bar of `.bar` material under
/// it shows the state. `GalleryRootView` stays the gallery of Stage 1 through Stage 3.
@MainActor
public struct GalleryShowcaseRootView: View {
  @State private var colorScheme: ColorScheme = .light
  @State private var accent: AccentColor = .blue
  @State private var query = ""
  @State private var sortOrder: [KeyPathComparator<Component>] = [KeyPathComparator(\.name)]
  @State private var fontFamily = "Inter"
  @State private var ligatures = true
  @State private var showInvisibles = false
  @State private var source = SwiftHighlighter.sample
  @FocusState private var editorFocused: Bool

  private static let components: [Component] = [
    Component(id: 1, name: "NavigationStack", year: 2022, layer: "Navigation"),
    Component(id: 2, name: "Table", year: 2022, layer: "Data"),
    Component(id: 3, name: "Form", year: 2019, layer: "Layout"),
    Component(id: 4, name: "TextEditor", year: 2019, layer: "Text"),
    Component(id: 5, name: "Material", year: 2021, layer: "Appearance"),
    Component(id: 6, name: "ContentUnavailableView", year: 2023, layer: "Feedback"),
  ]

  private static let features: [Feature] = [
    Feature(
      id: 1, name: "NavigationStack",
      detail: "Pushes a page under a bar with a title and a subtitle.", symbol: "sidebar.left"),
    Feature(
      id: 2, name: "Picker", detail: "Inline rows or a popup button, each with a checkmark.",
      symbol: "checkmark.circle.fill"),
    Feature(
      id: 3, name: "Menu", detail: "A button that opens a list of items and separators.",
      symbol: "line.3.horizontal.decrease.circle"),
    Feature(
      id: 4, name: "Label", detail: "A symbol beside its title, or over it.", symbol: "info.circle"),
    Feature(
      id: 5, name: "Link", detail: "A button in the look of a link that opens a URL.",
      symbol: "square.and.arrow.up"),
    Feature(
      id: 6, name: "ContentUnavailableView", detail: "A symbol, a title and what to do about it.",
      symbol: "exclamationmark.triangle"),
  ]

  /// Where the about page's link goes.
  private static let swiftSite: URL = {
    guard let url = URL(string: "https://www.swift.org") else {
      fatalError("PortableSwiftUIGallery: the Swift site's address is no URL")
    }
    return url
  }()

  public init(initialColorScheme: ColorScheme = .light) {
    self._colorScheme = State(wrappedValue: initialColorScheme)
  }

  /// The root view of the showcase's window, as `main.swift` opens it with `--showcase`: the page in Light, with the
  /// program's environment variables in `EnvironmentValues.openURLSystemEnvironment`, which the about page's `Link`
  /// hands the system that opens its URL; Windows finds its programs through `SystemRoot` among them.
  package static func windowRootView(environment: [String: String]) -> some View {
    GalleryShowcaseRootView(initialColorScheme: .light)
      .environment(\.openURLSystemEnvironment, environment)
  }

  public var body: some View {
    let theme = SequoiaTheme(colorScheme: colorScheme, accentColor: accent)
    VStack(spacing: 0) {
      NavigationStack {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            headerCard(theme: theme)
            section("Components", theme: theme) { table }
            section("Preferences", theme: theme) { form }
            section("Source", theme: theme) { editor(theme: theme) }
            section("Controls", theme: theme) { grid(theme: theme) }
          }
          .padding(20)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(theme.colors.windowBackground)
        .navigationTitle("Showcase")
        .navigationSubtitle("macOS Sequoia controls, Wave 4 and Wave 5")
        .navigationDestination(for: ShowcasePage.self) { page in
          switch page {
          case .about: aboutPage
          }
        }
      }
      statusBar(theme: theme)
        .background(.bar)
    }
    .background(theme.colors.windowBackground)
    .sequoiaTheme(theme)
  }

  // MARK: - Header

  /// The title, a link to the about page, the appearance and a menu of actions, on a card of `.regularMaterial`.
  private func headerCard(theme: SequoiaTheme) -> some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("PortableSwiftUI Showcase")
          .font(.title2)
          .foregroundStyle(theme.colors.labelPrimary)
        Text("Every Wave 4 and Wave 5 control, in Light and Dark")
          .font(.subheadline)
          .foregroundStyle(theme.colors.labelSecondary)
      }
      Spacer()
      NavigationLink("About this showcase", value: ShowcasePage.about)
        .buttonStyle(.link)
      SegmentedControl(
        label: "Appearance",
        segments: ["Light", "Dark"],
        selectedIndex: Binding(
          get: { colorScheme == .light ? 0 : 1 },
          set: { colorScheme = $0 == 0 ? .light : .dark }))
      Menu("Actions") {
        Button("Sort by name") { sortOrder = [KeyPathComparator(\.name)] }
        Button("Sort by year") { sortOrder = [KeyPathComparator(\.year)] }
        Divider()
        Button("Reset preferences", role: .destructive) {
          accent = .blue
          fontFamily = "Inter"
          ligatures = true
          showInvisibles = false
        }
      }
    }
    .padding(16)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  /// A section's title over its content, as a window of macOS 15 groups them.
  private func section<Content: View>(
    _ title: String, theme: SequoiaTheme, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(.headline)
        .foregroundStyle(theme.colors.labelSecondary)
        .padding(.leading, 4)
      content()
    }
  }

  // MARK: - Table

  /// The components whose names contain the search field's text, either in any case, in the order the table's
  /// headers sorted them.
  private var visibleComponents: [Component] {
    let needle = query.lowercased()
    return Self.components
      .filter { needle.isEmpty || $0.name.lowercased().contains(needle) }
      .sorted(using: sortOrder)
  }

  /// A search field, then the table of what it leaves, or the view of a search that found nothing.
  private var table: some View {
    let shown = visibleComponents
    return VStack(alignment: .leading, spacing: 8) {
      SearchField("Filter components", text: $query)
        .frame(width: 240)
      if shown.isEmpty {
        ContentUnavailableView.search(text: query)
          .frame(height: 180)
      } else {
        Table(shown, sortOrder: $sortOrder) {
          TableColumn("Component", value: \.name).width(min: 160, ideal: 200)
          TableColumn("Year", value: \.yearText, sortUsing: \.year).width(min: 70, ideal: 70)
          TableColumn("Layer", value: \.layer)
        }
        .frame(height: 28 + 24 * Double(shown.count))
      }
    }
  }

  // MARK: - Form

  /// A form of three sections: a menu picker and labeled contents, an inline picker, and a disclosure group of
  /// toggles under a header, with a footer. In the page's scroll view it comes to its content's height, and grows
  /// as the group expands.
  private var form: some View {
    Form {
      Section("Text") {
        Picker("Font", selection: $fontFamily) {
          Text("Inter").tag("Inter")
          Text("Noto Sans").tag("Noto Sans")
          Text("System").tag("System")
        }
        .pickerStyle(.menu)
        LabeledContent("Line height", value: "1.25")
        LabeledContent("Fallback", value: "Noto Sans CJK TC")
      }
      Section("Colors") {
        Picker("Accent", selection: $accent) {
          Text("Blue").tag(AccentColor.blue)
          Text("Purple").tag(AccentColor.purple)
          Text("Orange").tag(AccentColor.orange)
        }
        .pickerStyle(.inline)
      }
      Section {
        DisclosureGroup("Advanced") {
          Toggle("Ligatures", isOn: $ligatures).toggleStyle(.switch)
          Toggle("Show invisibles", isOn: $showInvisibles).toggleStyle(.checkbox)
        }
      } header: {
        Text("Editing")
      } footer: {
        Text("What the editor does with each line.")
      }
    }
  }

  // MARK: - Editor

  /// The editor over two buttons a shortcut runs: Command-E focuses it and Shift-Command-E blurs it.
  private func editor(theme: SequoiaTheme) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      TextEditor(text: $source)
        .textEditorSyntaxHighlighter(
          SwiftHighlighter.highlighter(
            colorScheme == .light ? SwiftHighlighter.light : SwiftHighlighter.dark)
        )
        .textEditorLineNumbers(true)
        .focused($editorFocused)
        .frame(height: 190)
        .accessibilityLabel("Showcase editor")
      HStack(spacing: 8) {
        Button("Focus the editor") { editorFocused = true }
          .keyboardShortcut("e", modifiers: .command)
        Button("Blur the editor") { editorFocused = false }
          .keyboardShortcut("e", modifiers: [.command, .shift])
        Spacer()
        Text("Command-E focuses the editor, Shift-Command-E blurs it")
          .font(.caption)
          .foregroundStyle(theme.colors.labelSecondary)
      }
    }
  }

  // MARK: - Grid

  /// The controls in as many columns of 200 pt or more as fit, each a card with its symbol in the accent color.
  private func grid(theme: SequoiaTheme) -> some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
      ForEach(Self.features) { feature in
        VStack(alignment: .leading, spacing: 6) {
          Label {
            Text(feature.name).foregroundStyle(theme.colors.labelPrimary)
          } icon: {
            Image(systemName: feature.symbol).foregroundStyle(theme.colors.accent)
          }
          Text(feature.detail)
            .font(.caption)
            .foregroundStyle(theme.colors.labelSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.controlBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
    }
  }

  // MARK: - Status bar

  /// The appearance, the column the table is sorted by and whether the editor has the focus, on `.bar` material.
  private func statusBar(theme: SequoiaTheme) -> some View {
    HStack(spacing: 16) {
      Label(colorScheme == .light ? "Light" : "Dark", systemImage: "sidebar.left")
      Text("Sorted by \(sortedColumnName)")
      Spacer()
      Text(editorFocused ? "Editor focused" : "Editor not focused")
        .accessibilityLabel("Editor focus")
        .accessibilityValue(editorFocused ? "focused" : "not focused")
    }
    .font(.callout)
    .foregroundStyle(theme.colors.labelPrimary)
    .padding(.horizontal, 16)
    .frame(height: 28)
  }

  /// The title of the column the table is sorted by first, whichever order it sorts in: "Component" by name, "Layer"
  /// where nothing sorts it.
  private var sortedColumnName: String {
    guard let first = sortOrder.first else { return "Layer" }
    // A comparator equals one of its key path and order, so each column's is asked in the order `first` sorts in.
    if first == KeyPathComparator<Component>(\.year, order: first.order) { return "Year" }
    if first == KeyPathComparator<Component>(\.layer, order: first.order) { return "Layer" }
    return "Component"
  }

  // MARK: - About page

  /// What the window shows and where its link goes.
  private var aboutPage: some View {
    Form {
      Section("Build") {
        LabeledContent("Design", value: "macOS 15 Sequoia")
        LabeledContent("Renderer", value: "Impeller on Vulkan")
        LabeledContent("Windowing", value: "Wayland and Win32")
      }
      Section("Learn more") {
        Link("The Swift Programming Language", destination: Self.swiftSite)
        LabeledContent(
          "Controls",
          value: "\(Self.features.count) in the grid, \(Self.components.count) in the table")
      }
    }
    .navigationTitle("About")
    .navigationSubtitle("What this window shows")
  }
}
