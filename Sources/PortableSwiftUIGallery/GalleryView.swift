public import PortableSwiftUI
public import PortableSwiftUIComponents

/// Interactive showcase exercising every Stage 1 through Stage 3 declarative control in Light and Dark modes.
@MainActor
public struct GalleryRootView: View {
  @State private var colorScheme: ColorScheme = .light
  @State private var clicks = 0
  @State private var autoSync = true
  @State private var betaChannel = true
  @State private var mode = "auto"
  @State private var volume = 0.62
  @State private var username = "PortableSwiftUI"
  @State private var password = ""
  @State private var query = ""
  @State private var statusMessage = "Ready"
  private let onChooseFile: (@MainActor () -> Void)?

  public init(
    initialColorScheme: ColorScheme = .light,
    onChooseFile: (@MainActor () -> Void)? = nil
  ) {
    self._colorScheme = State(wrappedValue: initialColorScheme)
    self.onChooseFile = onChooseFile
  }

  public var body: some View {
    let theme: SequoiaTheme = colorScheme == .light ? .light : .dark
    let surfaceColor = theme.colors.windowBackground
    let primaryInk = theme.colors.labelPrimary
    let secondaryInk = theme.colors.labelSecondary
    let separatorColor = theme.colors.separator
    // #DCDCDC in Light and #3E3E3E in Dark, as macOS 15.7.7 borders a list.
    let listBorderGray = (colorScheme == .light ? 220.0 : 62.0) / 255.0
    let listBorder = Color(red: listBorderGray, green: listBorderGray, blue: listBorderGray)

    ZStack(alignment: .center) {
      surfaceColor
      MaterialPanel(.popover, cornerRadius: 12, hasShadow: true) {
        VStack(alignment: .leading, spacing: 14) {
          // Header
          HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              Text("PortableSwiftUI Gallery")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(primaryInk)
              Text("macOS Sequoia on Vulkan + Impeller")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(secondaryInk)
            }
            Spacer()
            SegmentedControl(
              label: "Appearance",
              segments: ["Light", "Dark"],
              selectedIndex: Binding(
                get: { colorScheme == .light ? 0 : 1 },
                set: { colorScheme = $0 == 0 ? .light : .dark }))
          }

          Rectangle()
            .fill(separatorColor)
            .frame(height: 1)

          // Two-column main content
          HStack(alignment: .top, spacing: 18) {
            // Left column: Controls
            VStack(alignment: .leading, spacing: 12) {
              Text("Buttons & Toggles")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(secondaryInk)

              HStack(alignment: .center, spacing: 8) {
                Button("Increment") {
                  clicks += 1
                  statusMessage = "Clicks: \(clicks)"
                }
                .buttonStyle(.borderedProminent)

                Button("Reset") {
                  clicks = 0
                  statusMessage = "Reset"
                }
                .buttonStyle(.bordered)

                Button("Delete", role: .destructive) {
                  statusMessage = "Delete clicked"
                }
                .buttonStyle(.borderedProminent)
              }

              HStack(alignment: .center, spacing: 16) {
                Toggle("Auto Sync", isOn: $autoSync)
                  .toggleStyle(.switch)
                Toggle("Beta Channel", isOn: $betaChannel)
                  .toggleStyle(.checkbox)
              }

              RadioGroup(
                label: "Update Mode",
                options: [
                  SequoiaRadioOption(id: "auto", label: "Automatic"),
                  SequoiaRadioOption(id: "manual", label: "Manual"),
                ],
                selection: $mode,
                axis: .horizontal,
                spacing: 12)

              VStack(alignment: .leading, spacing: 6) {
                Text("Level & Progress")
                  .font(.system(size: 11, weight: .regular))
                  .foregroundStyle(secondaryInk)
                Slider(value: $volume, in: 0...1) {
                  Text("Level")
                }
                .frame(width: 260)
                ProgressView("Sync Progress", value: volume, total: 1.0)
                  .progressViewStyle(.linear)
                  .frame(width: 260)
              }

              HStack(alignment: .center, spacing: 10) {
                Button("Open File...") {
                  if let onChooseFile {
                    onChooseFile()
                  } else {
                    statusMessage = "File dialog requested"
                  }
                }
                .buttonStyle(.bordered)

                Text(statusMessage)
                  .font(.system(size: 11, weight: .regular))
                  .foregroundStyle(secondaryInk)
                  .accessibilityLabel("GalleryStatus")
                  .accessibilityValue(statusMessage)
              }
            }
            .frame(width: 276, alignment: .leading)

            // Right column: Text Inputs & Virtualized List
            VStack(alignment: .leading, spacing: 10) {
              Text("Text Input & List")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(secondaryInk)

              TextField("Username", text: $username)
                .frame(width: 260)

              SecureField("Password", text: $password)
                .frame(width: 260)

              SearchField("Search items", text: $query)
                .frame(width: 260)

              VirtualizedList(0..<10_000, rowHeight: 22, overscanRows: 2) { row in
                HStack(alignment: .center, spacing: 8) {
                  Text("Item \(row)")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(primaryInk)
                  Spacer()
                  Text("#\(row)")
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(secondaryInk)
                }
                .padding(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
              }
              .frame(width: 260, height: 154)
              .background(theme.colors.controlBackground)
              .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
              .overlay {
                // Half a point strictly inside the list's edge: a stroke lies half to each side of its shape.
                RoundedRectangle(cornerRadius: 5.75, style: .continuous)
                  .stroke(listBorder, lineWidth: 0.5)
                  .padding(0.25)
              }
            }
            .frame(width: 266, alignment: .leading)
          }
        }
        .padding(20)
        .frame(width: 600, height: 472, alignment: .top)
      }
    }
    .preferredColorScheme(colorScheme)
  }
}
