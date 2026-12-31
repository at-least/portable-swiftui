# swift-one-ui Architecture and Development Plan

`swift-one-ui` is a cross-platform Swift 6 declarative UI library powered by Flutter's standalone Impeller engine and SDL3, targeting Linux and Windows on Vulkan, styled after macOS Sequoia (macOS 15).

## 1. Architecture and Module Graph

```
App ──► SwiftOneUIComponents (Sequoia theme + controls) ──► SwiftOneUI (pure Swift core)
 │                                                          ▲
 └──► SwiftOneUISDL (event loop, window, IME, surface) ─────┘
        │
        └──► SwiftOneUIImpeller (DrawOp -> DisplayList, offscreen, fonts) ──► Impeller ──► CImpeller
```

- **`CImpeller` + `Impeller`**: Strict Swift 6 RAII wrappers over `impeller.h`. Every handle's `Release` thread-safety must be checked individually; non-thread-safe handles (such as `ImpellerTypographyContext`) must never be released from an arbitrary thread's `deinit`. No `unsafeFlags` in `Package.swift`.
- **`SwiftOneUI`** (zero window, GPU, or host-font dependencies):
  - Declarative DSL aligned with the latest non-deprecated SwiftUI surface (decoupled from macOS Sequoia visual styling): `View`, `@ViewBuilder` (Swift 6 parameter-pack `TupleView`), `EmptyView`, `ConditionalView`, `Optional: View`, `Group`, `ForEach`, `ViewModifier`, `@State`, `@Binding`, `@Bindable`, `@Environment`, `EnvironmentValues` (including `appearsActive`), `.onAppear`/`.onDisappear`, `.onChange(of:initial:_:)`, `.task(id:_:)`, `.id(...)`, and Swift `Observation`. Standard `Double` coordinates are used throughout (no fake `CGFloat`/`CGPoint`/`CGRect` types).
  - `@State` semantics: holds a reference box; `ViewGraph` walks `DynamicProperty` fields on mount and reconnects existing storage by structural identity; accessing before mount traps loudly (`fatalError`).
  - `Observation` semantics: `withObservationTracking` is one-shot `willSet` and may fire on any thread; callbacks only buffer dirty node IDs through a `Synchronization.Mutex` and invoke the `@Sendable` wake callback without inline recomputation.
  - Parent-change recomputation scope is explicit and tested: when a parent rebuilds, an `Equatable` child skips re-evaluating its `body` when `oldView == newView`, the child is not dirty from its own `@State` or observed models, and its inherited `EnvironmentValues` are unchanged; a non-`Equatable` child always re-evaluates its `body` while preserving its mounted `@State`.
  - Two-pass layout (`ProposedViewSize` -> child size -> parent placement) with a bounded proposal measurement cache locked by tests against exponential nested-stack blowup.
  - Core primitives live here: `VStack`, `HStack`, `ZStack`, `Spacer`, `Padding`, `Frame`, `FixedSize`, `Overlay`, `Background`, `Text`, `Shape`, `Image`, `ScrollView`.
  - Multi-surface root (`ViewGraph` supporting multiple surface roots) from Stage 1.
  - `AccessibilityInfo` (`role`, `label`, `value`, `bounds`, `actions`) on every `Node` for future OS bridges and direct agent testing.
  - Immutable, comparable `DrawOp` values emitted by `Node`s.
  - Single unified text index/range conversion type bridging SDL's Unicode scalar offsets (`SDL_TextEditingEvent` counts scalars, not UTF-8 bytes), Swift `String.Index`/graphemes, and `ImpellerParagraph` units (including IME preedit inside grapheme clusters); no bare `Int` offsets across boundaries.
- **`SwiftOneUIImpeller`**: Translates `DrawOp` to `ImpellerDisplayList`, implements `OffscreenSurface` + pixel readback, and owns font discovery/registration (independent of SDL so headless tests use it directly): Fontconfig on Linux, DirectWrite on Windows once it is brought up. Supports a strict test mode that loads only repo-bundled test fonts and fails on missing glyphs without host fallback. Verifies mmap vs heap copy and bounds registered face/glyph memory.
- **`SwiftOneUISDL`**: Sole owner of the main-thread event loop.
  - Integrates Swift Concurrency `MainActor` execution with `SDL_WaitEvent` so background `Task` hops to `@MainActor` wake SDL via `SDL_PushEvent` without polling. On Linux libdispatch writes an eventfd when the main queue has work; a dispatch source turns it into an SDL event and `CDispatchMainQueue` runs the queue (`MainQueue.swift`). Windows gets the same where its libdispatch behaves alike, and its own wiring where it differs.
  - When a window is occluded or minimized, avoids blocking `MainActor` on FIFO present or `nextDrawable`.
  - Takes the events first and runs the main queue after them, in every round of the loop: the other order lets `SDL_PollEvent` swallow a wake, and the loop then sleeps with work queued.
  - Lets go of the graphics context before the process exits, as Impeller's worker threads crash in `exit()` otherwise.
  - Vulkan on both systems: `SDL_Vulkan_CreateSurface` from the context's instance and `ImpellerVulkanSwapchainCreateNew`. `VulkanInterposer` (in `Impeller`) stands between Impeller and the loader, as `impeller.h` can set neither a swapchain's size nor further instance extensions. Its comment says what it does and which export of Impeller would end it.
- **`SwiftOneUIComponents`**: Includes macOS Sequoia Light/Dark theme (no separate single-user theme module), continuous squircle corners (Swift path fallback if C interop lacks superellipse, with blur/shadow frame-time budget), multi-layer blur shadows, in-window backdrop blur, and controls (`Button`, `Toggle` Switch/Checkbox, `RadioGroup`, `Slider`, `ProgressView`, `TextField`, `SearchField`, `SegmentedControl`, fixed-row-height virtualized `List` that discards offscreen row `@State` to keep memory strictly O(visible rows)).

### How C libraries are linked

Each C library is a `systemLibrary` target with a `pkgConfig` name, so neither this package nor one that depends on it has a flag. `scripts/fetch-impeller.sh` puts the pinned Impeller and an `impeller.pc` into `.impeller/`, and `scripts/with-impeller.sh <command>` runs a command with `PKG_CONFIG_PATH` set to it. On Linux a program records the library's absolute path by a link-time stub, so it starts with no `LD_LIBRARY_PATH`. Two other designs were tried: a `dlopen` shim, which would declare every function a second time and still has to find the library at run time; and an `-rpath` in `impeller.pc`, which SwiftPM drops.

## 2. Stage 0: Vertical Go/No-Go Spike

Before writing `ViewGraph` or components, build a minimal vertical slice on Linux: a real resizable window with one line of text editable via CJK IME, plus automated headless tests. Every numeric budget must be written into the test before running it. Windows runs the same probes at its bring-up.

| Priority | Probe | No-Go Condition |
|---|---|---|
| P0 | **Main loop & `MainActor`**: background `Task` wakes idle SDL loop; `MainActor` timer runs while window is occluded/minimized | Requires polling/user input to wake, or present/`nextDrawable` stalls `MainActor` with no non-blocking path |
| P0 | **Swapchain & resize**: continuous resize on Wayland (including `1.25x`/`1.5x` fractional scaling) and X11 | Wrong dimensions, blurry output, Vulkan validation error, or unfixable swapchain resize via public interface |
| P0 | **`TextField` layout primitives**: empty string, trailing newline, selection range rects, Emoji ZWJ, ligatures, Bidi, letter spacing | `ImpellerParagraph` cannot compute accurate caret positions or selection rectangles |
| P0 | **CJK IME**: Fcitx5 and IBus (Wayland/X11) preedit, candidate window positioning, commit | Duplicate commits, dropped characters, or broken candidate window coordinates |
| P0 | **Fonts & test isolation**: Noto CJK TTC faces, weights, color Emoji; disabling host fallback in test mode | Missing glyphs, weight ignored, or unable to prevent/detect silent host font fallback |
| P1 | **Font memory bound**: RSS before/after font registration and after scrolling through many distinct CJK characters | Exceeds pre-set RSS budget or grows unboundedly |
| P1 | **Headless offscreen readback**: Linux `lavapipe` rendering known color patches | Context creation fails, or RGBA channel/alpha/row-order mismatch |
| P1 | **Stability & external consumer**: sustained redraw and a fresh external SwiftPM package depending on `swift-one-ui` | Drawable memory grows continuously, or external consumer requires `unsafeFlags` or undocumented steps |
| P2 | **Sequoia visual budget**: continuous rounded-rect path, backdrop blur, and multi-layer shadow frame time | Exceeds pre-set per-frame time budget |

### Stage 0A: what Linux measured

Stage 0A ran the probes above on Linux through lavapipe (`llvmpipe (LLVM 19.1.7, 256 bits)`) and an X11 server with no screen. The budgets are in the tests of `Tests/Stage0ProbeTests`; the numbers are those of one run on one build machine.

| Probe | Verdict | Measured |
|---|---|---|
| P0-1 Main loop & `MainActor` | Go | A detached task's hop to the main actor took at most 1.06 ms with no window and 0.26 ms with one, and the frame that showed the change 0.27 ms after the hop (budget: 100 ms). An idle window woke the main thread once in a second (budget: under 8) and drew no frame. A timer of 20 ms kept 19 ticks in 400 ms with gaps of at most 21.84 ms while the window was seen, occluded, hidden and shown again, drawing 18 frames seen, none occluded or hidden, 18 shown again. `run()` from inside a task refused with its own message and left SDL to the outer loop. A wake that came as events were taken was not lost. |
| P0-2 Swapchain & resize | Go on X11; Wayland by hand | 32 sizes in a row, each with the first frame after it at the new size and none wrong. Impeller enables `VK_KHR_surface`, `VK_KHR_xlib_surface`, `VK_KHR_xcb_surface` and `VK_KHR_wayland_surface` by itself. A surface whose extent the driver leaves undefined, as every one of Wayland's does, was drawn at 640x480 and at 801x333 through `VulkanInterposer`. By hand alone: Wayland under a headless compositor at scale 1; fractional scales were not run. |
| P0-3 Text layout | Go, with one gap | Carets from glyph bounds: `Greet` at 0, 14.56, 22.42, 33.70, 44.98, 52.2; `fi fl ->` in eight glyphs, the ligatures `fi` and `fl` 5.2 wide where each letter alone is 6.02; in `Greet שלום 123` the caret moves left through the four Hebrew letters, from x 141.46 to 96.92, with `Greet` and `123` in order to their left; `A👨‍👩‍👧‍👦B` has four carets, the family of seven scalars being one glyph 24.95 wide; `哈囉世界\n第二行` at width 50 wraps onto lines 29 apart. `"Greet\n"` is two lines of height 27; the empty string has one caret as high as a line. A selection has one rectangle per line, and one into the other direction two on a line, each covering whole graphemes. **The gap**: `impeller.h` has no letter spacing at all, which nothing above it can make up for without breaking shaping (`LetterSpacingTests`). |
| P0-4 CJK IME | Go, with the events SDL sends | Preedit `ㄋㄧˇ` after `Greet 你好 👨‍👩‍👧‍👦`: the caret at scalar 19; converting `𠮷好`: 17; committed `你好`: 18. The candidate area set for each was off by at most 0.86 of an SDL unit from the caret, and the converting area lay 20 units left of the composing one. No Fcitx5 or IBus engine has typed into it. |
| P0-5 Fonts & test isolation | Go | Bold ink 1,108,450 against regular 716,171 (1.55x; budget: 1.15x). A missing glyph is refused in a test and drawn as a box 12 wide where the real character is 20. An unregistered family, a family the machine lacks, a weight the family lacks, a file that is no font and a face index that a collection lacks are each refused. The face index chooses the face of Noto's collection. |
| P1-1 Font memory | Go | Registering Noto Sans CJK TC Regular and Bold took 5.15 MiB (budget: 10). Drawing 1,200 distinct characters through a swapchain took 4.56 MiB more (budget: 64); 1,000 frames of the same characters took nothing more (budget: 8). |
| P1-2 Offscreen readback | Go | Red (255, 0, 0, 255), half-transparent green (0, 128, 0, 128), blue (0, 0, 255, 255), nothing (0, 0, 0, 0): the colors exact, multiplied by the alpha, the top row first. A PNG of them decodes by Python. |
| P1-3 External consumer | Go | A fresh package that names `swift-one-ui` by a tag builds and runs through `scripts/with-impeller.sh` alone, with no flag. |
| Shutdown | Go | Six of Impeller's threads ran during the loop; none outlived it. |
| Offscreen memory | A fault of Impeller, pinned | An offscreen image leaves 15,343 bytes behind in this run (15 to 57 kB over the Stage 0A runs); a window's frame leaves none. `anOffscreenImageStillLeavesMemoryBehind` fails with the first Impeller that mends it. |
| Vulkan validation | Not run by a test | The layer was silent when run by hand on X11; no test runs it. |
| Not run | | A minimized or really covered window (the occlusion is simulated with SDL's event); fractional scales on Wayland; a real Fcitx5 or IBus engine. |

### Decision: Impeller Option A

Stage 0 passed, so no fallback is taken: neither Skia behind a thin C shim, nor a custom 2D renderer on `SDL_GPU`, on which shaping, glyph atlases, vector paths, and blurs exceed the scope of this library. The pinned release `3.50.2-7ba05ddf9b-p44bab604` stays through Stage 1 (`AGENTS.md`, "Impeller binary, Option A"). Maintaining our own thin Impeller patch is Stage 2's work, where Sequoia's typography is refined and letter spacing is first needed: letter spacing, `GetRectsForRange`, a setter of the swapchain's size, a bound on the wait for its next image, freeing after an offscreen draw, and a check of `ImpellerMapping.on_release`, which the header calls nullable and which crashes when null. Each of those that a test pins today fails with the first Impeller that has it, and says then what to delete.

## 3. Stages 1-3

- **Stage 1 (Core engine & layout), next**: `SwiftOneUI` (`View`, `@ViewBuilder`, `ViewGraph`, `@State`/`@Binding`/`@Environment`, `Observation`, multi-surface root, `AccessibilityInfo`, two-pass layout with bounded proposal cache, `DrawOp`), `SwiftOneUIImpeller`, and the 3-tier test suite (fixed-size layout unit tests, `DrawOp` text snapshots, `lavapipe` offscreen PNG snapshots with repo-bundled test fonts; Windows' snapshots at its bring-up).
- **Stage 2 (Interaction, scrolling & Sequoia controls)**: hit-testing, pointer capture, focus ring, animation ticker, Sequoia Light/Dark theme measured against a macOS 15 Tart VM, `Button`, `Toggle`, `RadioGroup`, `Slider`, `ProgressView`, `ScrollView`, fixed-height virtualized `List` with memory-bound tests; our own Impeller patch for the typography (Option A).
- **Stage 3 (Text input & Gallery app)**: full Sequoia `TextField` and `SearchField` (caret, selection, clipboard, undo/redo, IME), system file dialogs, and a cross-platform Gallery app exercising every component in Light and Dark mode.
