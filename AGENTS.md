# swift-one-ui

README.md is for people using swift-one-ui. This file is for work on swift-one-ui itself.

## Documents

- `PLAN.md` holds the agreed architecture, module boundaries, runtime semantics, v1 scope, and what Stage 0 measured and decided.
- What a test or a gate step checks is stated by its name and by its `why` in `one-gate.json`, not repeated here.

## What is decided of the design

Each decision below stands until the owner changes it.

- **Platforms**: Linux and Windows, and no others. macOS was dropped after Stage 0A, once every Linux probe had passed and before any macOS source had been compiled; nothing of this repository is built or tested on macOS.
- **One rendering pipeline, Vulkan**: both systems draw through `ImpellerContextCreateVulkanNew`, `SDL_Vulkan_CreateSurface` and `ImpellerVulkanSwapchainCreateNew`. No OpenGL ES and no ANGLE backend is added, and no CPU renderer of our own is written: the headless Linux tests draw with Mesa's software driver lavapipe, which `one-gate.json` picks with `VK_LOADER_DRIVERS_SELECT`.
- **The seam between the two systems** is two places alone. System font discovery: `Fontconfig` on Linux (`Sources/SwiftOneUIImpeller/SystemFonts.swift`), DirectWrite on Windows, written at the bring-up. The waking of the main queue, which on Linux libdispatch serves through `CDispatchMainQueue` (`Sources/SwiftOneUISDL/MainQueue.swift`) and which Windows wires where its libdispatch differs. Everything else is Vulkan's and SDL's, the same on both.
- **Windows bring-up**: not begun, and taken up once Stage 1's core is in place. It adds the DirectWrite branch, the main queue's wake-up where it differs, the linking of the Windows Impeller (`win-x64` and `win-arm64` are pinned in `scripts/fetch-impeller.sh` already), a Windows job on GitHub Actions `windows-latest`, and an offscreen pixel baseline of its own.
- **Windowing and platform I/O**: SDL3 is the single cross-platform layer for windows, HiDPI, Vulkan surface creation, keyboard/pointer/scroll events, CJK IME (`text-input-v3` on Wayland and X11), clipboard, and file dialogs.
- **Visual design language and naming**: The default component kit targets **macOS Sequoia (macOS 15)**. Naming macOS Sequoia explicitly in this repository's documents, theme types, and tests is an explicit exception approved by the owner.
- **Sequoia visual reference measurements**: When measuring authentic macOS 15 Sequoia metrics (control sizes, colors, corner radii, typography, shadows), measure inside a pinned **macOS 15 Tart VM** on a Mac, not against a host running a newer macOS release. The VM is for measuring alone: `swift-one-ui` is neither built nor tested on macOS.
- **Module names**: `SwiftOneUI`, `SwiftOneUIImpeller`, `SwiftOneUISDL` and the component kit `SwiftOneUIComponents`, with the package named `SwiftOneUI`. The Swift is part of each: without it, One UI is Samsung's, and a consumer or a search would take the module for it. The repository stays `at-least/swift-one-ui`, the package's identity to SwiftPM: a consumer writes it in `.product(name:package:)`, and it names the checkout's folder.
- **Module direction**: `SwiftOneUISDL -> SwiftOneUI <- SwiftOneUIImpeller -> Impeller -> CImpeller`, with `SwiftOneUIComponents -> SwiftOneUI`. `SwiftOneUI` has zero windowing, GPU, or host-font dependencies and emits immutable, comparable `DrawOp` values. `unsafe` C interop is confined to `CImpeller`, `Impeller`, `CVulkan`, `CSDL3`, `CDispatchMainQueue`, `SwiftOneUISDL`, and `CFontconfig` with the one file that calls it, `Sources/SwiftOneUIImpeller/SystemFonts.swift`.
- **Single-tree rendering (not native-widget `AppBackend`)**: Impeller is a 2D GPU and paragraph renderer, not a native widget toolkit. Views reconcile into a single persistent `ViewGraph` of `Node`s that hold state, layout results, hit-testing, accessibility metadata (`role`, `label`, `value`, `bounds`, `actions`), and emit `DrawOp`s.
- **Full-frame replay**: Never use `LoadAction::kLoad` for partial swapchain repaints (swapchain images rotate). `needsPaint` gates whether `DisplayList` is rebuilt and presented; every presented frame replays its full `DisplayList`.
- **SwiftUI-style DSL trade-off**: We keep SwiftUI-style `View` / `@ViewBuilder` / modifier chains because agents know the idioms well, despite builder type chains being heavier on the type-checker. We guard this with type-check time budget tests and `@available(*, unavailable, message:)` declarations for unsupported common SwiftUI declarations.
- **Latest SwiftUI surface decoupled from Sequoia visual style**: Visual styling targets **macOS Sequoia (macOS 15)** while public declarations in `SwiftOneUI` match the latest non-deprecated SwiftUI surface (`@Observable`, `@State`, `@Binding`, `@Bindable`, `@Environment(\.appearsActive)`, `Group`, `.onChange(of:initial:_:)`, `.task(id:_:)`, `Color(red:green:blue:opacity:)`, `Double` coordinates without fake `CGFloat`/`CGPoint`/`CGRect` types), keeping one canonical modern spelling per concept and refusing legacy Combine/deprecated/Liquid Glass spellings via `@available(*, unavailable, message:)`.
- **Impeller binary, Option A**: Stage 0 and Stage 1 use the pinned `shinyorg/impeller-natives` release `3.50.2-7ba05ddf9b-p44bab604` (`scripts/fetch-impeller.sh`, by SHA256 for `linux-x64`, `linux-arm64`, `win-x64` and `win-arm64`). Maintaining our own thin Impeller patch is deferred to Stage 2, where Sequoia's typography is refined: letter spacing, `GetRectsForRange`, a setter of the swapchain's size, a bound on the wait for its next image, freeing after an offscreen draw, and a check of `ImpellerMapping.on_release`, which the header calls nullable and which crashes when null. Until then `VulkanInterposer` stands in for the swapchain's size, and `LetterSpacingTests` and `anOffscreenImageStillLeavesMemoryBehind` fail with the first Impeller that has each mended.
- **Three-tier testing**:
  1. Pure Swift layout and core state/editing unit tests using fixed-size stub leaves (including layout measurement count bounds).
  2. Cross-platform `DrawOp` structural snapshot tests as the primary shared rendering regression baseline.
  3. Per-system offscreen pixel snapshot tests, a baseline for each: Linux `lavapipe`'s now, Windows' at its bring-up; never share one fuzzy baseline across systems. All tests load fixed repo-bundled test font subsets and must fail on missing glyphs rather than falling back to host fonts.
- **v1 out of scope**: Behind-window desktop vibrancy (v1 does in-window backdrop blur only), native OS menu bars, custom client-side Linux window decorations (CSD), OS accessibility bridges (AT-SPI2, UI Automation), `Grid`, `Sheet`, `Popover`, `NavigationSplitView`, and variable-height `List` (v1 `List` uses fixed row height and discards offscreen row `@State`).

## Gate

```
one-gate test          # before each commit, on Linux
one-gate test --all    # nightly and before a tag
one-gate passed        # before a tag: HEAD passed the whole gate on Linux
```

Each push to `main` runs Linux's full gate on GitHub Actions (`.github/workflows/gate.yml`). `one-gate.Dockerfile` defines the Linux container image; `debian/packages.txt` lists the Debian 13 packages installed by `dotfiles-setup --system`. Windows joins the gate with a job on GitHub Actions `windows-latest` once Windows bring-up lands.

## By hand

```
scripts/with-impeller.sh swift build
scripts/with-impeller.sh swift test --filter <test>
scripts/with-impeller.sh swift run Stage0ProbeApp          # the window; with a probe's name, that measurement
```
