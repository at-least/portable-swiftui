# swift-one-ui

README.md is for people using swift-one-ui. This file is for work on swift-one-ui itself.

## Documents

- `PLAN.md` holds the agreed architecture, module boundaries, runtime semantics, v1 scope, and Stage 0 Go/No-Go probes.
- What a test or a gate step checks is stated by its name and by its `why` in `one-gate.json`, not repeated here.

## What is decided of the design

Each decision below stands until the owner changes it.

- **Cross-platform scope**: Linux (Vulkan) and macOS (Metal) are both first-class targets from the start; Windows (Vulkan) is deferred until Stage 0 P0 probes pass and the core stabilizes.
- **Windowing and platform I/O**: SDL3 is the single cross-platform layer for windows, HiDPI, Vulkan/Metal surface creation, keyboard/pointer/scroll events, CJK IME (`text-input-v3` on Wayland, X11, Cocoa), clipboard, and file dialogs.
- **Visual design language and naming**: The default component kit targets **macOS Sequoia (macOS 15)**. Naming macOS Sequoia explicitly in this repository's documents, theme types, and tests is an explicit exception approved by the owner.
- **Sequoia visual reference measurements**: When measuring authentic macOS 15 Sequoia metrics (control sizes, colors, corner radii, typography, shadows), measure inside a pinned **macOS 15 Tart VM** on a Mac worker rather than against a host running a newer macOS release.
- **Module direction**: `OneUISDL -> OneUI <- OneUIImpeller -> Impeller -> CImpeller`, with `OneUIComponents -> OneUI`. `OneUI` has zero windowing, GPU, or host-font dependencies and emits immutable, comparable `DrawOp` values. `unsafe` C interop is confined to `CImpeller`, `Impeller`, `CVulkan`, `CSDL3`, `CDispatchMainQueue`, `OneUISDL`, and `CFontconfig` with the one file that calls it, `Sources/OneUIImpeller/SystemFonts.swift`.
- **Single-tree rendering (not native-widget `AppBackend`)**: Impeller is a 2D GPU and paragraph renderer, not a native widget toolkit. Views reconcile into a single persistent `ViewGraph` of `Node`s that hold state, layout results, hit-testing, accessibility metadata (`role`, `label`, `value`, `bounds`, `actions`), and emit `DrawOp`s.
- **Full-frame replay**: Never use `LoadAction::kLoad` for partial swapchain repaints (swapchain images rotate). `needsPaint` gates whether `DisplayList` is rebuilt and presented; every presented frame replays its full `DisplayList`.
- **SwiftUI-style DSL trade-off**: We keep SwiftUI-style `View` / `@ViewBuilder` / modifier chains because agents know the idioms well, despite builder type chains being heavier on the type-checker. We guard this with type-check time budget tests and `@available(*, unavailable, message:)` declarations for unsupported common SwiftUI APIs.
- **Impeller binary during Stage 0**: Stage 0 uses a repo-local download script pinning a fixed `shinyorg/impeller-natives` release by SHA256 (for `ImpellerSurfaceCreateOffscreenNew` and `ImpellerSurfaceReadPixels`). After Stage 0 P0 probes pass, we decide whether to vendor our own reproducible Impeller patch/build pipeline and single install recipe.
- **Three-tier testing**:
  1. Pure Swift layout and core state/editing unit tests using fixed-size stub leaves (including layout measurement count bounds).
  2. Cross-platform `DrawOp` structural snapshot tests as the primary shared rendering regression baseline.
  3. Per-platform offscreen pixel snapshot tests (separate baselines for Linux `lavapipe` and macOS Metal; never share one fuzzy baseline across backends). All tests load fixed repo-bundled test font subsets and must fail on missing glyphs rather than falling back to host fonts.
- **v1 out of scope**: Behind-window desktop vibrancy (v1 does in-window backdrop blur only), native OS menu bars, custom client-side Linux window decorations (CSD), OS accessibility bridges (AT-SPI2 / `NSAccessibility`), Windows backend, `Grid`, `Sheet`, `Popover`, `NavigationSplitView`, and variable-height `List` (v1 `List` uses fixed row height and discards offscreen row `@State`).

## Gate

```
one-gate test          # before each commit, on this machine's system
one-gate test --all    # nightly and before a tag
one-gate passed        # before a tag: HEAD passed the whole gate on Linux and macOS
```

Each push to `main` runs Linux's full gate on GitHub Actions (`.github/workflows/gate.yml`). `one-gate.Dockerfile` defines the Linux container image; `debian/packages.txt` and `macos/packages.txt` list the Debian 13 and Homebrew packages installed by `dotfiles-setup --system`.

## By hand

```
scripts/with-impeller.sh swift build
scripts/with-impeller.sh swift test --filter <test>
scripts/with-impeller.sh swift run Stage0ProbeApp          # the window; with a probe's name, that measurement
```

## On macOS

- `one-gate.json` marks which checks and steps run on macOS (Metal rendering, SDL3 Cocoa integration, CoreText font loading, offscreen Metal pixel tests).
- Run macOS checks from the checkout on boss with `on-mini one-gate test`.
- Visual reference measurements against macOS 15 Sequoia run inside a macOS 15 Tart VM on `mini` or `air`.
