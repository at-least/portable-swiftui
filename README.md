# swift-one-ui

Agents write swift-one-ui entirely, and it is fully optimized for agent vibe coding and debugging. This README is the only file written for people; every other document, comment and line of code is written for the agents that read and change them.

## What it is

A cross-platform SwiftUI-style declarative UI library written in Swift 6, rendering on Linux and Windows through Flutter's standalone [Impeller](https://docs.flutter.dev/perf/impeller) engine on Vulkan and [SDL3](https://libsdl.org/) for windowing, input, IME, clipboard, and system file dialogs, styled after macOS Sequoia (macOS 15). Vulkan is the one rendering backend on both systems: no OpenGL ES, no ANGLE, and no CPU renderer of our own; the headless tests draw with Mesa's software driver lavapipe.

## Using it

Name the package as a dependency, then run SwiftPM through the script that comes with it. It fetches the pinned Impeller, checks its SHA256 and tells SwiftPM where it is; no flag is needed in your own `Package.swift`. SDL3, Fontconfig and the Vulkan loader are installed by you, with `pkg-config`: [debian/packages.txt](debian/packages.txt) names the packages on Debian 13.

```
swift package resolve
.build/checkouts/swift-one-ui/scripts/with-impeller.sh swift run
```

## Status

**Stage 0's Go/No-Go passed on Linux.** The Stage 0A spike drew through Impeller in an SDL3 window and offscreen, and every P0 and P1 probe is a Go, with one gap: this Impeller has no letter spacing, which a thin patch of our own adds in Stage 2 (Impeller Option A). [PLAN.md](PLAN.md) has each probe's verdict and measurement. Next is **Stage 1**: the `SwiftOneUI` core engine and layout with the three-tier test suite. Windows shares the Vulkan pipeline and is not built yet; what its bring-up adds is decided in [AGENTS.md](AGENTS.md).
