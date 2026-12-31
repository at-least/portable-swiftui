# swift-one-ui Architecture and Development Plan

`swift-one-ui` is a cross-platform Swift 6 declarative UI library powered by Flutter's standalone Impeller engine, targeting modern Wayland on Linux and native Win32 on Windows over Vulkan, styled after macOS Sequoia (macOS 15) with Impeller-drawn Client-Side Decorations (CSD).

## 1. Architecture and Module Graph

```
App ──► SwiftOneUIComponents (Sequoia theme + controls) ──► SwiftOneUI (pure Swift core)
 │                                                          ▲
 └──► SwiftOneUIPlatform (event loop, window, CSD, IME) ────┘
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
  - Single unified text index/range conversion type bridging platform IME offsets (Wayland `zwp_text_input_v3` counts UTF-8 bytes), Swift `String.Index`/graphemes, and `ImpellerParagraph` units (including IME preedit inside grapheme clusters); no bare `Int` offsets across boundaries.
- **`SwiftOneUIImpeller`**: Translates `DrawOp` to `ImpellerDisplayList`, implements `OffscreenSurface` + pixel readback, and owns font discovery/registration (independent of windowing so headless tests use it directly): Fontconfig on Linux, DirectWrite on Windows once it is brought up. Supports a strict test mode that loads only repo-bundled test fonts and fails on missing glyphs without host fallback. Verifies mmap vs heap copy and bounds registered face/glyph memory.
- **`SwiftOneUIPlatform`**: Sole owner of the main-thread event loop, windowing, macOS Sequoia CSD chrome, input, IME, and clipboard (replaces `SwiftOneUISDL`; Linux targets modern Wayland only with no SDL3, no X11, and no `libdecor`; Windows targets native Win32 under `#if os(Windows)` at bring-up).
  - Single-owner `poll()` main loop waiting simultaneously on `wl_display_get_fd`, libdispatch's main-queue `eventfd` (`CDispatchMainQueue`), and a `timerfd` for keyboard repeat, using the strict Wayland `wl_display_prepare_read` / `wl_display_flush` / `poll` / `wl_display_read_events` / `wl_display_dispatch_pending` cycle so neither Wayland events nor `@MainActor` wakes are ever lost.
  - Pure Wayland protocol stack (`CWaylandProtocols` generated deterministically from `/usr/share/wayland-protocols`): `xdg-shell`, `zxdg_decoration_manager_v1` (requesting `CLIENT_SIDE` when advertised), `wp_fractional_scale_v1`, `wp_viewport`, `wp_cursor_shape_v1`, `zwp_text_input_v3` (double-buffered preedit/commit/done + cursor rectangle), `wl_data_device` clipboard (in-memory self-selection without deadlock + bounded non-blocking pipe reads), and `libxkbcommon` keyboard mapping.
  - Pure-Swift macOS Sequoia CSD titlebar (`WindowChromeLayout`): 28 pt titlebar, traffic lights (close/minimize/zoom with active, inactive muted, and hover-symbol states), titlebar drag (`xdg_toplevel_move`), double-click maximize/restore, right-click window menu (`xdg_toplevel_show_window_menu`), 8-way interactive resize edges (`xdg_toplevel_resize` + `wp_cursor_shape_v1`), square corners when maximized/fullscreen, and zero frames presented when `suspended` or hidden.
  - Releases the Impeller graphics context before process exit so its threads terminate cleanly before driver teardown.
  - Vulkan on both systems: `vkCreateWaylandSurfaceKHR` (Linux) / `vkCreateWin32SurfaceKHR` (Windows) from the context's instance and `ImpellerVulkanSwapchainCreateNew`, with `VulkanInterposer` (in `Impeller`) supplying exact physical pixel dimensions for Wayland's undefined surface extents.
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

### Stage 1W: what native Wayland measured

Stage 1W replaced SDL3 and X11 with `SwiftOneUIPlatform` (pure Wayland + Impeller-drawn macOS Sequoia CSD, zero `libdecor`) and ran the probes on Linux through lavapipe (`llvmpipe (LLVM 19.1.7, 256 bits)`) under dedicated per-test headless `weston 14.0.2` instances (`weston --backend=headless --no-config --socket=<unique>`).

| Probe | Verdict | Measured |
|---|---|---|
| P0-1 Main loop & `MainActor` | Go | Single-owner `poll()` over `wl_display_get_fd`, libdispatch `eventfd`, and `timerfd`. Detached task hop to `@MainActor` took at most **0.24 ms** with no window and **0.26 ms** with a Wayland window, with the presented frame **0.33 ms** after the hop (budget: 100 ms). Idle window woke **1 time/s** (budget: `< 8`) and drew **0 frames**. A 20 ms timer kept **20 ticks** in 400 ms (longest gap **21.06 ms** suspended, **21.03 ms** hidden) with **0 frames** drawn while `suspended` or `hidden`, **16 frames** seen, and **17 frames** shown again. `nested-run` refused cleanly leaving `driver=wayland` intact; `wake-among-events` delivered `work=done`. |
| P0-2 Wayland swapchain, resize & fractional scale | Go | **32** consecutive resizes on real headless `weston`, **0 mismatches** (`wrong=[]`). `wp_fractional_scale_v1` + `wp_viewport` transitions verified exact swapchain backing pixel sizes: `1.25x` (`150/120`) -> `800x600`, `1.5x` (`180/120`) -> `960x720`, `2.0x` (`240/120`) -> `1280x960` (`wrong=[]`). |
| CSD Sequoia chrome | Go | Unit-tested in `WindowChromeTests`: 28 pt titlebar, traffic-light hit-testing (close/minimize/zoom without resize overlap), 8-way resize borders + `wp_cursor_shape_v1` cursor mapping, maximized/fullscreen square corners & disabled resize edges, active vs inactive muted vs hovered traffic-light `DrawOp` states, and `TitlebarClickTracker` double-click detection without triple-click false positives. |
| P0-4 CJK IME (`zwp_text_input_v3`) | Go | Double-buffered `preedit_string` (UTF-8 byte offsets) / `commit_string` / `done` and `set_cursor_rectangle` verified in `TextInputStateMachineTests` and headless `weston`: composing `ㄋㄧˇ` (8 UTF-8 bytes) caret scalar `19` (`off-by=0.0`), converting `𠮷好` (4-byte UTF-8 scalar) caret scalar `17` (`off-by=0.0`, 20 pt left of composing), committed `你好` caret scalar `18` (`off-by=0.0`), with surface cursor `y = 96` including the 28 pt CSD titlebar offset. |
| Clipboard (`wl_data_device`) | Go | Self-copy/paste roundtrip (`"Wayland CSD 剪貼簿 👨‍👩‍👧‍👦"`) served in-memory without self-deadlock (`0.115 s`). |
| Shutdown & Consumer | Go | **6** Impeller threads running during the Wayland loop, **0** remaining after `run()` exits (`graphics-threads-left=[]`). External `ConsumerTests` builds and runs with zero `unsafeFlags`. |

### Decision: Impeller Option A

Stage 0 passed, so no fallback is taken: neither Skia behind a thin C shim, nor a custom 2D renderer on `SDL_GPU`, on which shaping, glyph atlases, vector paths, and blurs exceed the scope of this library. The pinned release `3.50.2-7ba05ddf9b-p44bab604` stays through Stage 1 (`AGENTS.md`, "Impeller binary, Option A"). Maintaining our own thin Impeller patch is Stage 2's work, where Sequoia's typography is refined and letter spacing is first needed: letter spacing, `GetRectsForRange`, a setter of the swapchain's size, a bound on the wait for its next image, freeing after an offscreen draw, and a check of `ImpellerMapping.on_release`, which the header calls nullable and which crashes when null. Each of those that a test pins today fails with the first Impeller that has it, and says then what to delete.

## 3. Stages 1-3

- **Stage 1 (Core engine, layout & live Wayland host), completed**: `SwiftOneUI` (`View`, `@ViewBuilder`, `ViewGraph`, `@State`/`@Binding`/`@Environment`, `Observation`, multi-surface root, `AccessibilityInfo`, `Font`/`TextMeasurer`, declarative primitives `VStack`/`HStack`/`ZStack`/`Spacer`/`ScrollView`/`Shape`/`Rectangle`/`RoundedRectangle`/`Capsule`/`Circle`/`Text`/`Image` and layout/visual/tap modifiers, two-pass layout with bounded proposal cache, immutable `DrawOp` emission), `SwiftOneUIImpeller` (`SceneEncoder`, `ImpellerTextMeasurer`, `OffscreenRenderer`, `PixelSnapshot`), `SwiftOneUIPlatform` (pure Wayland, Sequoia CSD chrome, `ViewWindowHost`), and the 3-tier test suite (Tier 1 layout/interaction/accessibility unit tests, Tier 2 exact `DrawOp` text snapshots, Tier 3 `lavapipe` golden PNG baselines + live headless `weston` `stage1-viewgraph` probe). Verified with 219 passing tests (`core` 133, `components` 9, `consumer` 3, `stage-0-probes` 74).
- **Stage 2 (Interaction, scrolling & Sequoia controls), next**: hit-testing, pointer capture, focus ring, animation ticker, Sequoia Light/Dark theme (measured against a macOS 15 Tart VM when available), upgrade `Sequoia*Renderer` controls to Stage 1C squircle/shadow/backdropBlur `DrawOp`s, add `RadioGroup`, fixed-height virtualized `List` with memory-bound tests, and our own thin Impeller patch (Option A).
- **Stage 3 (Text input & Gallery app)**: full Sequoia `TextField` and `SearchField` (caret, selection, clipboard, undo/redo, IME), system file dialogs, and a cross-platform Gallery app exercising every component in Light and Dark mode.
