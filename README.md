# portable-swiftui

Agents write portable-swiftui entirely, and it is fully optimized for agent vibe coding and debugging. This README is the only file written for people; every other document, comment and line of code is written for the agents that read and change them.

## What it is

A cross-platform SwiftUI-style declarative UI library written in Swift 6, rendering on Linux and Windows through Flutter's standalone [Impeller](https://docs.flutter.dev/perf/impeller) engine on Vulkan, styled after macOS Sequoia (macOS 15) with Impeller-drawn Client-Side Decorations (CSD). On Linux it talks directly to modern Wayland (`xdg-shell`, `zxdg_decoration_manager_v1`, `wp_fractional_scale_v1`, `wp_viewport`, `wp_cursor_shape_v1`, `zwp_text_input_v3`, `wl_data_device`, `libxkbcommon`) with no SDL3, no X11, and no `libdecor`; on Windows it targets native Win32. Vulkan is the one rendering backend on both systems: no OpenGL ES, no ANGLE, and no CPU renderer of our own; the headless Linux tests draw with Mesa's software driver lavapipe under headless `weston`.

## Using it

Name the package as a dependency with its `SwiftUI` product (and `CoreGraphics`, where a file imports it), and write an ordinary SwiftUI app:

```swift
import SwiftUI

@main
struct CounterApp: App {
  @State private var count = 0

  var body: some Scene {
    WindowGroup("Counter") {
      VStack(spacing: 12) {
        Text("Count: \(count)")
        Button("Add") { count += 1 }
      }
      .padding(20)
    }
    .defaultSize(width: 320, height: 200)
  }
}
```

```swift
.executableTarget(
  name: "Counter",
  dependencies: [.product(name: "SwiftUI", package: "portable-swiftui")])
```

A file that uses a type of Foundation, such as `Date`, imports `Foundation` itself. Every `WindowGroup` and `Window` opens its window at the launch; `Settings` opens by `openWindow(id: "settings")`.

Then run SwiftPM through the script that comes with it. It fetches the pinned Impeller, checks its SHA256 and tells SwiftPM where it is; no flag is needed in your own `Package.swift`. On Linux, install `libwayland-dev`, `libxkbcommon-dev`, `libfontconfig-dev`, and `libvulkan-dev` with `pkg-config`, and the fonts `fonts-noto-cjk` and `fonts-noto-color-emoji`, without which an app does not start: [debian/packages.txt](debian/packages.txt) names the packages on Debian 13.

```
swift package resolve
.build/checkouts/portable-swiftui/scripts/with-impeller.sh swift run
```

## Status

**Stages 0–3, Windows bring-up CI, and the patched `at-least/impeller-natives` release are complete.** `PortableSwiftUIPlatform` drives modern Wayland windows on Linux (under headless `weston` + `lavapipe`) and native Win32 windows on Windows (`WM_NCCALCSIZE` Sequoia CSD, DirectWrite, `IFileOpenDialog`, IMM32 IME, clipboard). Both Linux (`gate`) and Windows (`windows-2022` with Swift `6.4.3`, DirectWrite, and Mesa `lavapipe`) run on GitHub Actions. `scripts/fetch-impeller.sh` pins our patched `at-least/impeller-natives` release adding letter spacing (`.tracking(_:)`), direct swapchain resizing, and offscreen memory cleanup. [PLAN.md](PLAN.md) holds the architecture and measured probes; [AGENTS.md](AGENTS.md) holds the design decisions.
