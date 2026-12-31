# swift-one-ui Architecture and Development Plan

`swift-one-ui` is a cross-platform Swift 6 declarative UI library powered by Flutter's standalone Impeller engine and SDL3, targeting Linux (Vulkan) and macOS (Metal), styled after macOS Sequoia (macOS 15).

## 1. Architecture and Module Graph

```
App ──► OneUIComponents (Sequoia theme + controls) ──► OneUI (pure Swift core)
 │                                                       ▲
 └──► OneUISDL (event loop, window, IME, surface) ───────┘
        │
        └──► OneUIImpeller (DrawOp -> DisplayList, offscreen, fonts) ──► Impeller ──► CImpeller
```

- **`CImpeller` + `Impeller`**: Strict Swift 6 RAII wrappers over `impeller.h`. Every handle's `Release` thread-safety must be checked individually; non-thread-safe handles (such as `ImpellerTypographyContext`) must never be released from an arbitrary thread's `deinit`. No `unsafeFlags` in `Package.swift`.
- **`OneUI`** (zero window, GPU, or host-font dependencies):
  - Declarative DSL: `View`, `@ViewBuilder`, `TupleView`, `ForEach`, `@State`, `@Binding`, `@Environment`, `EnvironmentValues`, Swift `Observation`.
  - `@State` semantics: holds a reference box; `ViewGraph` walks fields on mount and reconnects existing storage by structural identity; accessing before mount crashes loudly (`fatalError`).
  - `Observation` semantics: `withObservationTracking` is one-shot `willSet` and may fire on any thread; callbacks only mark nodes dirty and wake the main loop, never recomputing inline.
  - Parent-change recomputation scope is explicit and tested.
  - Two-pass layout (`ProposedViewSize` -> child size -> parent placement) with a bounded proposal measurement cache locked by tests against exponential nested-stack blowup.
  - Core primitives live here: `VStack`, `HStack`, `ZStack`, `Spacer`, `Padding`, `Frame`, `FixedSize`, `Overlay`, `Background`, `Text`, `Shape`, `Image`, `ScrollView`.
  - Multi-surface root (`ViewGraph` supporting multiple surface roots) from Stage 1.
  - `AccessibilityInfo` (`role`, `label`, `value`, `bounds`, `actions`) on every `Node` for future OS bridges and direct agent testing.
  - Immutable, comparable `DrawOp` values emitted by `Node`s.
  - Single unified text index/range conversion type bridging SDL UTF-8 byte offsets, Swift `String.Index`/graphemes, and `ImpellerParagraph` units (including IME preedit inside grapheme clusters); no bare `Int` offsets across boundaries.
- **`OneUIImpeller`**: Translates `DrawOp` to `ImpellerDisplayList`, implements `OffscreenSurface` + pixel readback, and owns font discovery/registration (independent of SDL so headless tests use it directly). Supports a strict test mode that loads only repo-bundled test fonts and fails on missing glyphs without host fallback. Verifies mmap vs heap copy and bounds registered face/glyph memory.
- **`OneUISDL`**: Sole owner of the main-thread event loop.
  - Integrates Swift Concurrency `MainActor` execution with `SDL_WaitEvent` so background `Task` hops to `@MainActor` wake SDL via `SDL_PushEvent` without polling on both Linux and macOS.
  - When a window is occluded or minimized, avoids blocking `MainActor` on FIFO present or `nextDrawable`.
  - Linux Vulkan: verifies `ImpellerContextCreateVulkanNew` enables `SDL_Vulkan_GetInstanceExtensions`, retrieves `vk_instance` via `ImpellerContextGetVulkanInfo`, creates `VkSurfaceKHR` via `SDL_Vulkan_CreateSurface`, and handles Wayland undefined `currentExtent` and fractional scaling (`1.25x`, `1.5x`) on resize.
  - macOS Metal: binds `CAMetalLayer` from `SDL_Metal_CreateView`, verifies `CAMetalLayer.device` matches Impeller's `MTLDevice`, wraps every frame in `autoreleasepool`, and handles live resize nested event loops.
- **`OneUIComponents`**: Includes macOS Sequoia Light/Dark theme (no separate single-user theme module), continuous squircle corners (Swift path fallback if C interop lacks superellipse, with blur/shadow frame-time budget), multi-layer blur shadows, in-window backdrop blur, and controls (`Button`, `Toggle` Switch/Checkbox, `RadioGroup`, `Slider`, `ProgressView`, `TextField`, `SearchField`, `SegmentedControl`, fixed-row-height virtualized `List` that discards offscreen row `@State` to keep memory strictly O(visible rows)).

## 2. Stage 0: Vertical Go/No-Go Spike

Before writing `ViewGraph` or components, build a minimal vertical slice on Linux and macOS: a real resizable window with one line of text editable via CJK IME, plus automated headless tests. Every numeric budget must be written into the test before running it.

| Priority | Probe | No-Go Condition |
|---|---|---|
| P0 | **Main loop & `MainActor`**: background `Task` wakes idle SDL loop; `MainActor` timer runs while window is occluded/minimized | Requires polling/user input to wake, or present/`nextDrawable` stalls `MainActor` with no non-blocking path |
| P0 | **Swapchain & resize**: continuous resize on Wayland (including `1.25x`/`1.5x` fractional scaling) and X11; macOS live resize | Wrong dimensions, blurry output, Vulkan validation error, or unfixable swapchain resize via public interface |
| P0 | **`TextField` layout primitives**: empty string, trailing newline, selection range rects, Emoji ZWJ, ligatures, Bidi, letter spacing | `ImpellerParagraph` cannot compute accurate caret positions or selection rectangles |
| P0 | **CJK IME**: Fcitx5, IBus (Wayland/X11), and macOS Zhuyin preedit, candidate window positioning, commit | Duplicate commits, dropped characters, or broken candidate window coordinates |
| P0 | **Fonts & test isolation**: SF / PingFang / Noto CJK TTC faces, weights, color Emoji; disabling host fallback in test mode | Missing glyphs, weight ignored, or unable to prevent/detect silent host font fallback |
| P1 | **Font memory bound**: RSS before/after font registration and after scrolling through many distinct CJK characters | Exceeds pre-set RSS budget or grows unboundedly |
| P1 | **Headless offscreen readback**: Linux `lavapipe` and macOS Metal over SSH rendering known color patches | Context creation fails, or RGBA channel/alpha/row-order mismatch |
| P1 | **macOS stability & external consumer**: sustained redraw (`autoreleasepool`) and a fresh external SwiftPM package depending on `swift-one-ui` | Drawable memory grows continuously, or external consumer requires `unsafeFlags` or undocumented steps |
| P2 | **Sequoia visual budget**: continuous rounded-rect path, backdrop blur, and multi-layer shadow frame time | Exceeds pre-set per-frame time budget |

### Fallback Paths if Stage 0 Fails
- **Text P0 fails**: evaluate Skia + thin C shim (`SkParagraph` exposes full selection rect and caret APIs), accepting C++ build maintenance.
- **Only swapchain or offscreen readback fails**: maintain our own Impeller patch exposing the missing C interface without switching engines.
- **Do not build a custom 2D renderer on `SDL_GPU`**: shaping, glyph atlases, vector paths, and blurs exceed the scope of this library.

## 3. Stages 1-3 (After All Stage 0 P0 Probes Pass)

- **Stage 1 (Core engine & layout)**: `OneUI` (`View`, `@ViewBuilder`, `ViewGraph`, `@State`/`@Binding`/`@Environment`, `Observation`, multi-surface root, `AccessibilityInfo`, two-pass layout with bounded proposal cache, `DrawOp`), `OneUIImpeller`, and the 3-tier test suite (fixed-size layout unit tests, `DrawOp` text snapshots, separate Linux/macOS offscreen PNG snapshots with repo-bundled test fonts).
- **Stage 2 (Interaction, scrolling & Sequoia controls)**: hit-testing, pointer capture, focus ring, animation ticker, Sequoia Light/Dark theme measured against a macOS 15 Tart VM, `Button`, `Toggle`, `RadioGroup`, `Slider`, `ProgressView`, `ScrollView`, fixed-height virtualized `List` with memory-bound tests.
- **Stage 3 (Text input & Gallery app)**: full Sequoia `TextField` and `SearchField` (caret, selection, clipboard, undo/redo, IME), system file dialogs, and a cross-platform Gallery app exercising every component in Light and Dark mode.
