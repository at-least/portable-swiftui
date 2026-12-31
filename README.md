# swift-one-ui

Agents write swift-one-ui entirely, and it is fully optimized for agent vibe coding and debugging. This README is the only file written for people; every other document, comment and line of code is written for the agents that read and change them.

## What it is

A cross-platform SwiftUI-style declarative UI library written in Swift 6, rendering on Linux and Windows through Flutter's standalone [Impeller](https://docs.flutter.dev/perf/impeller) engine on Vulkan, styled after macOS Sequoia (macOS 15) with Impeller-drawn Client-Side Decorations (CSD). On Linux it talks directly to modern Wayland (`xdg-shell`, `zxdg_decoration_manager_v1`, `wp_fractional_scale_v1`, `wp_viewport`, `wp_cursor_shape_v1`, `zwp_text_input_v3`, `wl_data_device`, `libxkbcommon`) with no SDL3, no X11, and no `libdecor`; on Windows it targets native Win32. Vulkan is the one rendering backend on both systems: no OpenGL ES, no ANGLE, and no CPU renderer of our own; the headless Linux tests draw with Mesa's software driver lavapipe under headless `weston`.

## Using it

Name the package as a dependency, then run SwiftPM through the script that comes with it. It fetches the pinned Impeller, checks its SHA256 and tells SwiftPM where it is; no flag is needed in your own `Package.swift`. On Linux, install `libwayland-dev`, `libxkbcommon-dev`, `libfontconfig-dev`, and `libvulkan-dev` with `pkg-config`: [debian/packages.txt](debian/packages.txt) names the packages on Debian 13.

```
swift package resolve
.build/checkouts/swift-one-ui/scripts/with-impeller.sh swift run
```

## Status

**Stage 0 and Stage 1W (native Wayland + Sequoia CSD) passed on Linux.** `SwiftOneUIPlatform` drives real Wayland windows under headless `weston` + `lavapipe` with sub-millisecond `@MainActor` wake latency, 32 continuous resizes + fractional scales (`1.25x`/`1.5x`/`2.0x`), double-buffered `zwp_text_input_v3` CJK IME, deadlock-free `wl_data_device` clipboard, and Impeller-drawn macOS Sequoia CSD chrome. [PLAN.md](PLAN.md) holds the full architecture and every measured probe. Windows shares the Vulkan pipeline and adds native Win32 at bring-up; what its bring-up adds is decided in [AGENTS.md](AGENTS.md).
