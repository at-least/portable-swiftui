# portable-swiftui Architecture and Development Plan

`portable-swiftui` is a cross-platform Swift 6 declarative UI library powered by Flutter's standalone Impeller engine, targeting modern Wayland on Linux and native Win32 on Windows over Vulkan, styled after macOS Sequoia (macOS 15) with Impeller-drawn Client-Side Decorations (CSD).

## 1. Architecture and Module Graph

```
App ──► SwiftUI (umbrella, AppLauncher) ──► CoreGraphics, and every module below:

 ┌──► PortableSwiftUIComponents (Sequoia theme + controls) ──► PortableSwiftUI (pure Swift core)
 │                                                          ▲
 └──► PortableSwiftUIPlatform (event loop, window, CSD, IME) ────┘
        │
        └──► PortableSwiftUIImpeller (DrawOp -> DisplayList, offscreen, fonts) ──► Impeller ──► CImpeller
```

- **`CImpeller` + `Impeller`**: Strict Swift 6 RAII wrappers over `impeller.h`. Every handle's `Release` thread-safety must be checked individually; non-thread-safe handles (such as `ImpellerTypographyContext`) must never be released from an arbitrary thread's `deinit`. No `unsafeFlags` in `Package.swift`.
- **`PortableSwiftUI`** (zero window, GPU, or host-font dependencies):
  - Declarative DSL aligned with the latest non-deprecated SwiftUI surface (decoupled from macOS Sequoia visual styling): `View`, `@ViewBuilder` (Swift 6 parameter-pack `TupleView`), `EmptyView`, `ConditionalView`, `Optional: View`, `Group`, `ForEach`, `ViewModifier`, `@State`, `@Binding`, `@Bindable`, `@Environment`, `EnvironmentValues` (including `appearsActive`), `.onAppear`/`.onDisappear`, `.onChange(of:initial:_:)`, `.task(id:_:)`, `.id(...)`, and Swift `Observation`. Core layout uses `Double` internally; `App`, `Scene`, `WindowGroup`, `Window`, `Settings` and `MenuBarExtra` are values here, whose windows the `SwiftUI` module opens; a `MenuBarExtra` is resolved but shown nowhere. `Commands` are declared and resolved but shown nowhere (native menu bars are post-1.0).
  - `@State` semantics: holds a reference box; `ViewGraph` walks `DynamicProperty` fields on mount and reconnects existing storage by structural identity; accessing before mount traps loudly (`fatalError`).
  - `Observation` semantics: `withObservationTracking` is one-shot `willSet` and may fire on any thread; callbacks only buffer dirty node IDs through a `Synchronization.Mutex` and invoke the `@Sendable` wake callback without inline recomputation.
  - Parent-change recomputation scope is explicit and tested: when a parent rebuilds, an `Equatable` child skips re-evaluating its `body` when `oldView == newView`, the child is not dirty from its own `@State` or observed models, and its inherited `EnvironmentValues` are unchanged; a non-`Equatable` child always re-evaluates its `body` while preserving its mounted `@State`.
  - Two-pass layout (`ProposedViewSize` -> child size -> parent placement) with a bounded proposal measurement cache locked by tests against exponential nested-stack blowup.
  - Core primitives live here: `VStack`, `HStack`, `ZStack`, `Spacer`, `Padding`, `Frame`, `FixedSize`, `Overlay`, `Background`, `Text`, `Shape`, `Image`, `ScrollView`, and `VirtualizedList`, which discards offscreen row `@State` to keep memory strictly O(visible rows).
  - Multi-surface root (`ViewGraph` supporting multiple surface roots) from Stage 1.
  - `AccessibilityInfo` (`role`, `label`, `value`, `bounds`, `actions`) on every `Node` for future OS bridges and direct agent testing.
  - Immutable, comparable `DrawOp` values emitted by `Node`s.
  - Single unified text index/range conversion type bridging platform IME offsets (Wayland `zwp_text_input_v3` counts UTF-8 bytes), Swift `String.Index`/graphemes, and `ImpellerParagraph` units (including IME preedit inside grapheme clusters); no bare `Int` offsets across boundaries.
- **`PortableSwiftUIImpeller`**: Translates `DrawOp` to `ImpellerDisplayList`, implements `OffscreenSurface` + pixel readback, and owns font discovery/registration (independent of windowing so headless tests use it directly): Fontconfig on Linux, DirectWrite on Windows once it is brought up. Supports a strict test mode that loads only repo-bundled test fonts and fails on missing glyphs without host fallback. Verifies mmap vs heap copy and bounds registered face/glyph memory.
- **`PortableSwiftUIPlatform`**: Sole owner of the main-thread event loop, windowing, macOS Sequoia CSD chrome, input, IME, and clipboard (replaces Stage 0's SDL3 host; Linux targets modern Wayland only with no SDL3, no X11, and no `libdecor`; Windows targets native Win32 under `#if os(Windows)` at bring-up).
  - Single-owner `poll()` main loop waiting simultaneously on `wl_display_get_fd`, libdispatch's main-queue `eventfd` (`CDispatchMainQueue`), and a `timerfd` for keyboard repeat, using the strict Wayland `wl_display_prepare_read` / `wl_display_flush` / `poll` / `wl_display_read_events` / `wl_display_dispatch_pending` cycle so neither Wayland events nor `@MainActor` wakes are ever lost.
  - Pure Wayland protocol stack (`CWaylandProtocols` generated deterministically from `/usr/share/wayland-protocols`): `xdg-shell`, `zxdg_decoration_manager_v1` (requesting `CLIENT_SIDE` when advertised), `wp_fractional_scale_v1`, `wp_viewport`, `wp_cursor_shape_v1`, `ext_session_lock_v1`, `zwp_text_input_v3` (double-buffered preedit/commit/done + cursor rectangle), `wl_data_device` clipboard (in-memory self-selection without deadlock + bounded non-blocking pipe reads), and `libxkbcommon` keyboard mapping.
  - Pure-Swift macOS Sequoia CSD titlebar (`WindowChromeLayout`): 28 pt titlebar, traffic lights (close/minimize/zoom with active, inactive muted, and hover-symbol states), titlebar drag (`xdg_toplevel_move`), double-click maximize/restore, right-click window menu (`xdg_toplevel_show_window_menu`), 8-way interactive resize edges (`xdg_toplevel_resize` + `wp_cursor_shape_v1`), square corners when maximized/fullscreen, and zero frames presented when `suspended` or hidden.
  - Releases the Impeller graphics context before process exit so its threads terminate cleanly before driver teardown.
  - Vulkan on both systems: `vkCreateWaylandSurfaceKHR` (Linux) / `vkCreateWin32SurfaceKHR` (Windows) from the context's instance and `ImpellerVulkanSwapchainCreateNew`, with `VulkanInterposer` (in `Impeller`) supplying exact physical pixel dimensions for Wayland's undefined surface extents.
- **`PortableSwiftUIComponents`**: Includes macOS Sequoia Light/Dark theme (no separate single-user theme module), continuous squircle corners (Swift path fallback if C interop lacks superellipse, with blur/shadow frame-time budget), multi-layer blur shadows, in-window backdrop blur, and controls (`Button`, `Toggle` Switch/Checkbox, `RadioGroup`, `Slider`, `ProgressView`, `TextField`, `SearchField`, `SegmentedControl`, and `List`, which mounts its rows in a `VirtualizedList`).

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
| P1 | **Stability & external consumer**: sustained redraw and a fresh external SwiftPM package depending on `portable-swiftui` | Drawable memory grows continuously, or external consumer requires `unsafeFlags` or undocumented steps |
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
| P1-3 External consumer | Go | A fresh package that names `portable-swiftui` by a tag builds and runs through `scripts/with-impeller.sh` alone, with no flag. |
| Shutdown | Go | Six of Impeller's threads ran during the loop; none outlived it. |
| Offscreen memory | A fault of Impeller, pinned | An offscreen image leaves 15,343 bytes behind in this run (15 to 57 kB over the Stage 0A runs); a window's frame leaves none. `anOffscreenImageStillLeavesMemoryBehind` fails with the first Impeller that mends it. |
| Vulkan validation | Not run by a test | The layer was silent when run by hand on X11; no test runs it. |
| Not run | | A minimized or really covered window (the occlusion is simulated with SDL's event); fractional scales on Wayland; a real Fcitx5 or IBus engine. |

### Stage 1W: what native Wayland measured

Stage 1W replaced SDL3 and X11 with `PortableSwiftUIPlatform` (pure Wayland + Impeller-drawn macOS Sequoia CSD, zero `libdecor`) and ran the probes on Linux through lavapipe (`llvmpipe (LLVM 19.1.7, 256 bits)`) under dedicated per-test headless `weston 14.0.2` instances (`weston --backend=headless --no-config --socket=<unique>`).

| Probe | Verdict | Measured |
|---|---|---|
| P0-1 Main loop & `MainActor` | Go | Single-owner `poll()` over `wl_display_get_fd`, libdispatch `eventfd`, and `timerfd`. Detached task hop to `@MainActor` took at most **0.24 ms** with no window and **0.26 ms** with a Wayland window, with the presented frame **0.33 ms** after the hop (budget: 100 ms). Idle window woke **1 time/s** (budget: `< 8`) and drew **0 frames**. A 20 ms timer kept **20 ticks** in 400 ms (longest gap **21.06 ms** suspended, **21.03 ms** hidden) with **0 frames** drawn while `suspended` or `hidden`, **16 frames** seen, and **17 frames** shown again. `nested-run` refused cleanly leaving `driver=wayland` intact; `wake-among-events` delivered `work=done`. |
| P0-2 Wayland swapchain, resize & fractional scale | Go | **32** consecutive resizes on real headless `weston`, **0 mismatches** (`wrong=[]`). `wp_fractional_scale_v1` + `wp_viewport` transitions verified exact swapchain backing pixel sizes: `1.25x` (`150/120`) -> `800x600`, `1.5x` (`180/120`) -> `960x720`, `2.0x` (`240/120`) -> `1280x960` (`wrong=[]`). |
| CSD Sequoia chrome | Go | Unit-tested in `WindowChromeTests`: 28 pt titlebar, traffic-light hit-testing (close/minimize/zoom without resize overlap), 8-way resize borders + `wp_cursor_shape_v1` cursor mapping, maximized/fullscreen square corners & disabled resize edges, active vs inactive muted vs hovered traffic-light `DrawOp` states, and `TitlebarClickTracker` double-click detection without triple-click false positives. |
| P0-4 CJK IME (`zwp_text_input_v3`) | Go | Double-buffered `preedit_string` (UTF-8 byte offsets) / `commit_string` / `done` and `set_cursor_rectangle` verified in `TextInputStateMachineTests` and headless `weston`: composing `ㄋㄧˇ` (8 UTF-8 bytes) caret scalar `19` (`off-by=0.0`), converting `𠮷好` (4-byte UTF-8 scalar) caret scalar `17` (`off-by=0.0`, 20 pt left of composing), committed `你好` caret scalar `18` (`off-by=0.0`), with surface cursor `y = 96` including the 28 pt CSD titlebar offset. |
| Clipboard (`wl_data_device`) | Go | Self-copy/paste roundtrip (`"Wayland CSD 剪貼簿 👨‍👩‍👧‍👦"`) served in-memory without self-deadlock (`0.115 s`). |
| Shutdown & Consumer | Go | **6** Impeller threads running during the Wayland loop, **0** remaining after `run()` exits (`graphics-threads-left=[]`). External `ConsumerTests` builds and runs with zero `unsafeFlags`. |

### Decision: Impeller Option A (adopted)

Stage 0 passed, so no fallback is taken: neither Skia behind a thin C shim, nor a custom 2D renderer on `SDL_GPU`, on which shaping, glyph atlases, vector paths, and blurs exceed the scope of this library. The repository now pins our own thin patched release from `at-least/impeller-natives` (`scripts/fetch-impeller.sh`, `one-gate.Dockerfile`), which adds letter spacing (`View.tracking(_:)`), `ImpellerVulkanSwapchainUpdateSurfaceSize`, and offscreen `DisposeThreadLocalCachedResources()` cleanup (`FontMemoryTests.anOffscreenImageReleasesItsMemory`); the fork is stripped to these and 4x MSAA offscreen surfaces in the release pinned (`3.50.2-7ba05ddf9b-p2bf5f6db`), and the three additions nothing needed (`ImpellerParagraphGetRectsForRange`, `ImpellerVulkanSwapchainAcquireNextSurfaceWithTimeoutNew`, a null guard for `ImpellerMapping.on_release`) are gone from it and have no wrapper here.

## 3. Stages 1-3

- **Stage 1 (Core engine, layout & live Wayland host), completed**: `PortableSwiftUI` (`View`, `@ViewBuilder`, `ViewGraph`, `@State`/`@Binding`/`@Environment`, `Observation`, multi-surface root, `AccessibilityInfo`, `Font`/`TextMeasurer`, declarative primitives `VStack`/`HStack`/`ZStack`/`Spacer`/`ScrollView`/`Shape`/`Rectangle`/`RoundedRectangle`/`Capsule`/`Circle`/`Text`/`Image` and layout/visual/tap modifiers, two-pass layout with bounded proposal cache, immutable `DrawOp` emission), `PortableSwiftUIImpeller` (`SceneEncoder`, `ImpellerTextMeasurer`, `OffscreenRenderer`, `PixelSnapshot`), `PortableSwiftUIPlatform` (pure Wayland, Sequoia CSD chrome, `ViewWindowHost`), and the 3-tier test suite (Tier 1 layout/interaction/accessibility unit tests, Tier 2 exact `DrawOp` text snapshots, Tier 3 `lavapipe` golden PNG baselines + live headless `weston` `stage1-viewgraph` probe). Verified with 219 passing tests (`core` 133, `components` 9, `consumer` 3, `stage-0-probes` 74).
- **Stage 2 (Interaction, scrolling & Sequoia controls), completed**: `CustomPrimitiveView`, `ViewGraph` integration of `PointerDispatcher` (hover/press/drag-capture/cancelled release), `FocusManager` (Tab/Shift-Tab ring, inactive window hiding focus ring), and `AnimationTicker` (~60 Hz auto-stopping loop in `ViewWindowHost` with zero idle wakeups), `Key.space` Wayland mapping, fixed-row-height virtualized `VirtualizedList` discarding offscreen row `@State`, Sequoia Light/Dark renderers upgraded to squircle/`blurShadow`/`backdropBlur` (`SequoiaRadioRenderer`, `SequoiaRadioGroupRenderer`, `SequoiaMaterialSurface`), declarative control views (`Button`, `Toggle`, `RadioGroup`, `Slider`, `ProgressView`, `SegmentedControl`, `MaterialPanel`), Tier 3 Light/Dark golden PNG baselines (`stage2-sequoia-light.png`, `stage2-sequoia-dark.png`), and live headless `weston` `stage2-controls` probe. Verified with 247 passing tests (`core` 139, `components` 23, `consumer` 3, `stage-0-probes` 82). The custom `at-least/impeller-natives` patch (Option A) is adopted, and macOS 15.7.7 (`24G720`) Tart VM calibration is complete (see below).

### Stage 2 Calibration: macOS 15.7.7 (`24G720`) AppKit measurements

Measured inside a macOS 15.7.7 (`24G720`) VM via AppKit (`NSWindow`, `NSControl`, `NSFont.preferredFont`, `NSColor.usingColorSpace(.sRGB)`):

| Category | Measured | Applied |
|---|---|---|
| Window chrome | titlebar `28` pt; close/minimize/zoom centers at `(14, 14)`, `(34, 14)`, `(54, 14)` | Already matched `WindowChromeLayout` |
| Typography (11 roles) | `26/32`, `22/26`, `17/22`, `15/20`, `13/16` bold, `13/16`, `12/15`, `11/14`, `10/13`, `10/13`, `10/13` medium | Already matched `SequoiaTypography`; button & segmented line height aligned to `(fontSize * 1.23).rounded(.up)` (`16` pt at `13` pt) |
| Switch visual size (`mini`/`small`/`regular`/`large`) | `26×15`, `32×18`, `38×22`, `38×22` | Updated `SequoiaTheme.metrics(for:)` |
| Checkbox / Radio image size (`mini`/`small`/`regular`/`large`) | `10`, `12`, `14`, `16` pt | Updated `SequoiaTheme.metrics(for:)` |
| Control heights in a layout, `intrinsicContentSize` (`mini`/`small`/`regular`/`large`) | push button `13`, `16`, `20`, `28`; checkbox and radio button `11`, `14`, `16`, `16`; slider `13`, `16`, `20`, `20`; progress bar `12`, `12`, `18`, `18` pt | `SequoiaControlMetrics`, one height per kind of control (`SequoiaIntrinsicLayoutTests`) |
| Push button title | 13 pt Regular, prominent ones too; bezel as tall as the button's `20` pt | `SequoiaButtonRenderer.titleWeight`, `bezelRect` |
| Light sRGB alphas | `label` `0.847`, `secondaryLabel` `0.498`, `tertiaryLabel` `0.259`, `separator` `0.098` | Updated `SequoiaTheme.makeColors` |
| Dark sRGB surfaces & controls | `windowBackground` `0.196`, `controlBackground`/`textBackground` `0.118`, `underPageBackground` `0.157`, `controlColor` white `@ 0.247`, `label` `0.847`, `secondaryLabel` `0.549`, `tertiaryLabel` `0.247`, `separator` `0.098` | Updated `SequoiaTheme.makeColors` (`surfaceElevated` `0.235`, `segmentedSelectedFill` white `@ 0.28`) |
- **Stage 3 (Text input, dialogs & Gallery app), Linux & Windows CI completed**: `TextEditEngine`/`UndoHistory`/`SecureFieldModel`/`SearchFieldModel`, `ViewGraph` text/IME/clipboard/caret routing with Sequoia/AppKit click-to-focus semantics, `SequoiaTextFieldRenderer` (`.roundedBorder`/`.plain`/`.search` with vector search/clear icons, vector password dots, selection, IME preedit underline, horizontal scroll, secure accessibility redaction), declarative `TextField`/`SecureField`/`SearchField` views + `.textFieldStyle(...)`, `ViewWindowHost` full key/modifier/clipboard/IME session sync, `xdg-desktop-portal` `FileDialog` (Linux) and STA COM `IFileOpenDialog`/`IFileSaveDialog` (Windows), `CWin32Support` DirectWrite font lookup, native Win32 backend (`WM_NCCALCSIZE` Sequoia CSD, `vkCreateWin32SurfaceKHR`, IMM32 IME, clipboard), `PortableSwiftUIGallery` app, Tier 3 Light/Dark Gallery golden PNG baselines (`stage3-gallery-light.png`, `stage3-gallery-dark.png`), and live headless `weston` `stage3-fields` probe. Both Linux (`gate`) and Windows (`windows-2022` with Swift `6.4.3`, DirectWrite, and Mesa `lavapipe`) run on GitHub Actions; interactive local Windows testing runs on a Windows 11 Pro QEMU/KVM VM via `fleet exec windows` (`292/292` tests and live `PortableSwiftUIGallery.exe` verified), and dedicated Windows text-rasterization pixel baselines are recorded under `Tests/Stage0ProbeTests/Snapshots/windows/`.
- **M1A (IME session lifecycle, Linux `zwp_text_input_v3` and Windows IMM32 protocol fixes)**: `TextInputSession` (focus, caret rect, `TextInputPurpose`, `TextInputSurroundingText` cut to 4000 UTF-8 bytes at character boundaries, reset count) comes from `ViewGraph.activeTextInputSession(for:)`, and `ViewWindowHost.syncTextInput(session:…)` starts, updates, resets (field, purpose or reset count changed) or stops the platform session by what changed. `ViewGraph` tells a text input by `handleTextInputEnded()` when focus leaves it by Tab, pointer, `focusNode`/`clearFocus` or the window going inactive; `sendDeleteSurroundingText` and `TextEditEngine.deleteSurroundingText` apply `delete_surrounding_text` in whole characters as one undo entry, and `TextInputStateMachine.done` emits it only when its serial equals the count of commits sent, always before the commit. Linux keeps the desired state apart from the entered surface and sends it on `enter`; a password field's surrounding text is never sent and its content type is password with hidden and sensitive hints. Windows reads `GCS_COMPATTR` for the converted run, hides the system composition UI (`WM_IME_SETCONTEXT`), swallows `WM_IME_CHAR`, places the candidate window by `CFS_EXCLUDE` and disables IMM32 for password fields and unfocused windows. Dead keys compose through xkbcommon's compose table of the locale; Control or Command drops a pending dead key, Shift keeps it. M1B's wire-level `labwc` + `zwp_input_method_v2` tests come next; `labwc` is declared for them.

## 4. Pre-1.0 Progress After Stage 3

What landed after Stage 3, each held by the tests named with it:

### Wave 1

- **M1A**, the IME session lifecycle of both systems (the last item of section 3).
- **`Grid` and `GridRow`** (`Sources/PortableSwiftUI/Grid.swift`, `Layout/GridLayout.swift`): a two-pass layout whose cells align by column, a column as wide as its widest single cell and a cell filling several columns widening each of them (`GridLayoutTests`). Landed.
- **Variable-height `VirtualizedList`**: a `VirtualizedList` without `rowHeight:` measures each mounted row at the list's width and places it at that height, keeping a bounded cache of measured heights; the fixed-row-height one is as it was (`VariableHeightListTests`). Landed.
- **`NavigationSplitView`** (`Sources/PortableSwiftUIComponents/Views/NavigationSplitView.swift`): two or three Sequoia columns, each drawn on its own material, with dividers a primary-button drag resizes in whole points, held to the column's `[min, max]` (`NavigationSplitViewTests`). Landed; its column widths are the task's Sequoia values, not measured in the macOS 15 Tart VM.
- **M1B-Win**: the IMM32 session of a real `HWND`, which `Win32ImeIntegrationTests` exercises through `Win32ImmProbe` (`Sources/PortableSwiftUIPlatform/Win32ImeProbe.swift`) on Windows alone. With it, `StackLayoutEngine.distributeFiniteSpace` sums the minimum sizes still to place instead of subtracting them from a running total, so a fractional minimum leaves the last child exactly the space left, one unit in the last place more than before (`StackPrecisionTests`); the `NavigationSplitView` tests compare the detail column's bounds exactly since.

### Wave 2

- **`TextEditor`** (`Sources/PortableSwiftUIComponents/Views/TextEditor.swift`): multi-line editable text with vertical scrolling and M1A IME support (`TextEditorTests`).
- **`Sheet` and `Popover`** (`OverlayPresentation.swift`, `SequoiaPresentation.swift`): modal and anchored overlay presentations with `@Environment(\.dismiss)`, modal focus trap, Escape/outside-press dismissal, and Sequoia surfaces (`OverlayPresentationTests`).
- **M1B-Linux**: wire-level IME integration tests running under headless `labwc` (`zwp_input_method_v2`) via `CTestInputMethodV2` and `TestWaylandInputMethod` (`WaylandWireImeTests`), plus median-of-5 stabilization in `FontMemoryTests`.

### Wave 3A and 3B-1 (SwiftUI surface alignment)

- **Wave 3A**: `.layoutValue(key:value:)` propagation (simplifying `Grid` cell modifiers to use `.layoutValue`), `ButtonRole`, `.onSubmit(of:_:)` / `SubmitTriggers` with stable node equality, and `.popover(isPresented:attachmentAnchor:arrowEdge:content:)` using standard `Edge`, `PopoverAttachmentAnchor`, and SwiftUI `arrowEdge` semantics.
- **Wave 3B-1**: SwiftUI-aligned `NavigationSplitView` (layout-value column widths via `NavigationSplitViewLayout`), `Button<Label>`, `Toggle<Label>`, `Slider<Label>`, `TextField`/`SecureField`/`SearchField` (`.onSubmit` via environment, no `onSubmit:` parameter), and `TextEditor(text:)` (no `placeholder:` parameter), keeping all four control golden PNGs bit-exact (`differing=0`).

### Wave 3C (app shell)

- **`CoreGraphics`** (`Sources/CoreGraphics`): Foundation's `CGFloat`/`CGPoint`/`CGSize`/`CGRect` by their usual import, with `CGVector` and `CGAffineTransform` (`CoreGraphicsTests`).
- **`App`, `Scene`, `WindowGroup`, `Window`, `Settings`, `MenuBarExtra`** (`Sources/PortableSwiftUI/Scene.swift`): `@SceneBuilder`, scenes of one's own, `.defaultSize`, `.windowResizability`, `.commands`, `openWindow`, `scenePhase`, and `@State` held by an app (`SceneTests`).
- **`SwiftUI`** (`Sources/SwiftUI`): the umbrella module, geometry conversions, and `App.main()` over `AppLauncher` (`SwiftUIModuleTests`, the live `swiftui-app` probe of `SwiftUIAppProbeTests`, and a package of its own in `ConsumerTests`).

## 5. `v1.0.0` Release Bar and Post-1.0 (`v1.x`)

No `v1.0.0` tag is cut until the public surface stabilizes across real cross-platform apps (until then, work stays on `main` / `0.x`):

### Release bar (`v1.0.0`)

1. **Remaining controls and app shell (Wave 3B-2)**: `Picker` + `.tag(_:)` + `.pickerStyle(.menu | .segmented | .radioGroup)`, `Menu`, `.contextMenu`, `ProgressView`; real CJK IME verification (M1C) and expanded Gallery snapshots (M4-Gallery).
2. **Real-app-driven modern pure-SwiftUI desktop compatibility** (`@Observable`, zero Combine): `Form`/`Section`/`LabeledContent`/`DisclosureGroup`, `alert`/`confirmationDialog`/`fileImporter`/`fileExporter`, `toolbar`/`help`/`searchable`, `@FocusState`/`@AppStorage`/`@SceneStorage`, `Image(systemName:)` open-icon mapper, `Table`, `Canvas`/`GeometryReader`/`PreferenceKey`, and `Settings`/`Commands`/`.keyboardShortcut`.
3. **Declarative animations**:
   - Phase 1: `Transaction`, `withTransaction`/`withAnimation`, `.animation(_:value:)`, `.transaction(_:)`, `.offset`/`.scaleEffect` and the interpolation of opacity, offset and scale in `ViewGraph` (done: `DeclarativeAnimationTests`); then the `Toggle` switch slide and the indeterminate `ProgressView` sweep driven by `AnimationTicker` (done: `ControlAnimationTests`).
   - Phase 2: the `Animatable` protocol, and `.transition(.opacity/.scale/.move/.combined)` with exiting nodes kept in `ViewGraph` until their transition ends.
4. **Generic Wayland desktop shell surface roles (`PortableSwiftUIPlatform`)**: `zwlr_layer_shell_v1`, `ext_session_lock_manager_v1` (done: `Application.makeSessionLock()`, `WaylandSessionLockTests`; lock surfaces receive no pointer, keyboard or text input yet, which a lock screen needs), and transparent alpha swapchain support (done: `Application.makeWindow(title:size:isTransparent:)`, `CompositeAlphaTests`) for standalone Linux desktop shell apps (panel, launcher, notifications, lock screen) running on `labwc`.
5. **Gate and surface stability**: zero remaining breaking renames, and full `one-gate test --all` passing on both Linux and Windows.

### Post-1.0 (`v1.x`, additive only — no breaking changes)

- Behind-window desktop vibrancy (`v1.0.0` does in-window backdrop blur only).
- Native OS menu bars.
- OS accessibility bridges (AT-SPI2, UI Automation).
- Specialized SwiftUI frameworks not needed by general desktop apps.
