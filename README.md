# swift-one-ui

Agents write swift-one-ui entirely, and it is fully optimized for agent vibe coding and debugging. This README is the only file written for people; every other document, comment and line of code is written for the agents that read and change them.

## What it is

A cross-platform SwiftUI-style declarative UI library written in Swift 6, rendering on Linux (Vulkan) and macOS (Metal) through Flutter's standalone [Impeller](https://docs.flutter.dev/perf/impeller) engine and [SDL3](https://libsdl.org/) for windowing, input, IME, clipboard, and system file dialogs, styled after macOS Sequoia (macOS 15).

## Using it

Name the package as a dependency, then run SwiftPM through the script that comes with it. It fetches the pinned Impeller, checks its SHA256 and tells SwiftPM where it is; no flag is needed in your own `Package.swift`. SDL3, and on Linux Fontconfig and the Vulkan loader, are installed by you, with `pkg-config`: [debian/packages.txt](debian/packages.txt) and [macos/packages.txt](macos/packages.txt) name the packages.

```
swift package resolve
.build/checkouts/swift-one-ui/scripts/with-impeller.sh swift run
```

## Status

Currently in **Stage 0 (Go/No-Go vertical spike)**: verifying the main-loop `MainActor` integration, Wayland/X11 and macOS swapchain resize, text layout and CJK IME primitives, font isolation, and offscreen pixel readback before building the full `ViewGraph` and component library. See [PLAN.md](PLAN.md) for the architecture and probes.
