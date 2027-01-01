# swift-one-ui

README.md is for people using swift-one-ui. This file is for work on swift-one-ui itself.

## Documents

- `PLAN.md` holds the agreed architecture, module boundaries, runtime semantics, v1 scope, and what Stage 0 measured and decided.
- What a test or a gate step checks is stated by its name and by its `why` in `one-gate.json`, not repeated here.

## What is decided of the design

Each decision below stands until the owner changes it.

- **Platforms**: Linux and Windows, and no others. macOS was dropped after Stage 0A, once every Linux probe had passed and before any macOS source had been compiled; nothing of this repository is built or tested on macOS.
- **One rendering pipeline, Vulkan**: both systems draw through `ImpellerContextCreateVulkanNew`, `vkCreateWaylandSurfaceKHR` (Linux) / `vkCreateWin32SurfaceKHR` (Windows), and `ImpellerVulkanSwapchainCreateNew`. No OpenGL ES and no ANGLE backend is added, and no CPU renderer of our own is written: the headless Linux tests draw with Mesa's software driver lavapipe, which `one-gate.json` picks with `VK_LOADER_DRIVERS_SELECT`.
- **The seam between the two systems**: System font discovery uses `Fontconfig` on Linux (`Sources/SwiftOneUIImpeller/SystemFonts.swift`) and DirectWrite on Windows. Windowing, input, IME, clipboard, and main-queue wakeup live behind `SwiftOneUIPlatform`'s platform-neutral public surface: modern Wayland on Linux (`xdg-shell`, `zxdg_decoration_manager_v1` client-side mode, `wp_fractional_scale_v1`, `wp_viewport`, `wp_cursor_shape_v1`, `zwp_text_input_v3`, `wl_data_device`, `libxkbcommon`, single-owner `poll()` over `wl_display_get_fd` + `CDispatchMainQueue` `eventfd` + `timerfd`), and native Win32 on Windows at bring-up.
- **Windows bring-up**: implemented (`Sources/CWin32Support`, Win32 backend under `#if os(Windows)` in `SwiftOneUIPlatform` with custom Sequoia CSD via `WM_NCCALCSIZE`/`WM_NCACTIVATE` + `DwmExtendFrameIntoClientArea` + `SWP_FRAMECHANGED`, DirectWrite font discovery in `Sources/SwiftOneUIImpeller/SystemFonts.swift`, `IFileOpenDialog`/`IFileSaveDialog`, IMM32 IME, clipboard, `win-x64` and `win-arm64` pinned in `scripts/fetch-impeller.sh`), verified interactively on a local Windows 11 Pro QEMU/KVM desktop (`SwiftOneUIGallery.exe`, `292/292` tests passing), and gated in GitHub Actions `.github/workflows/gate.yml` (`windows-2022`, Swift `6.4.3`, Mesa `lavapipe` ICD registered in `HKLM:\SOFTWARE\Khronos\Vulkan\Drivers`). Dedicated Windows text-rasterization pixel baselines are recorded in `Tests/Stage0ProbeTests/Snapshots/windows/` and verified on both the local Windows 11 Pro VM (`fleet exec windows`) and GitHub Actions `windows-2022`.
- **Windowing, CSD, and platform I/O**: Linux targets modern Wayland only (no SDL3, no X11, no `libdecor`). Client-Side Decorations (macOS Sequoia 28 pt titlebar, traffic lights, titlebar drag/double-click/window-menu, 8-way resize borders + `wp_cursor_shape_v1`) are drawn directly with Impeller (`WindowChromeLayout`); when a compositor advertises `zxdg_decoration_manager_v1`, `SwiftOneUIPlatform` explicitly requests `CLIENT_SIDE` mode. Automated Linux window tests run under headless `weston` on a per-test unique socket.
- **Visual design language and naming**: The default component kit targets **macOS Sequoia (macOS 15)**. Naming macOS Sequoia explicitly in this repository's documents, theme types, and tests is an explicit exception approved by the owner.
- **Sequoia visual reference measurements**: When measuring authentic macOS 15 Sequoia metrics (control sizes, colors, corner radii, typography, shadows), measure inside a pinned **macOS 15 Tart VM** on a Mac, not against a host running a newer macOS release. Initial calibration against **macOS 15.7.7 (24G720)** is complete and recorded in `PLAN.md`. The VM is for measuring alone: `swift-one-ui` is neither built nor tested on macOS.
- **Module names**: `SwiftOneUI`, `SwiftOneUIImpeller`, `SwiftOneUIPlatform` and the component kit `SwiftOneUIComponents`, with the package named `SwiftOneUI`. The Swift is part of each: without it, One UI is Samsung's, and a consumer or a search would take the module for it. The repository stays `at-least/swift-one-ui`, the package's identity to SwiftPM: a consumer writes it in `.product(name:package:)`, and it names the checkout's folder.
- **Module direction**: `SwiftOneUIPlatform -> SwiftOneUI <- SwiftOneUIImpeller -> Impeller -> CImpeller`, with `SwiftOneUIComponents -> SwiftOneUI`. `SwiftOneUI` has zero windowing, GPU, or host-font dependencies and emits immutable, comparable `DrawOp` values. `unsafe` C interop is confined to `CImpeller`, `Impeller`, `CVulkan`, `CWayland`, `CWaylandProtocols`, `CXKBCommon`, `CDispatchMainQueue`, `CWin32Support`, `SwiftOneUIPlatform`, `Sources/SwiftOneUIImpeller/SystemFonts.swift` (`CFontconfig`/DirectWrite), and `Sources/Stage0ProbeApp/ProcessFacts.swift`.
- **Single-tree rendering (not native-widget `AppBackend`)**: Impeller is a 2D GPU and paragraph renderer, not a native widget toolkit. Views reconcile into a single persistent `ViewGraph` of `Node`s that hold state, layout results, hit-testing, accessibility metadata (`role`, `label`, `value`, `bounds`, `actions`), and emit `DrawOp`s.
- **Full-frame replay**: Never use `LoadAction::kLoad` for partial swapchain repaints (swapchain images rotate). `needsPaint` gates whether `DisplayList` is rebuilt and presented; every presented frame replays its full `DisplayList`.
- **SwiftUI-style DSL trade-off**: We keep SwiftUI-style `View` / `@ViewBuilder` / modifier chains because agents know the idioms well, despite builder type chains being heavier on the type-checker. We guard this with type-check time budget tests and `@available(*, unavailable, message:)` declarations for unsupported common SwiftUI declarations.
- **Latest SwiftUI surface decoupled from Sequoia visual style**: Visual styling targets **macOS Sequoia (macOS 15)** while public declarations in `SwiftOneUI` match the latest non-deprecated SwiftUI surface (`@Observable`, `@State`, `@Binding`, `@Bindable`, `@Environment(\.appearsActive)`, `Group`, `.onChange(of:initial:_:)`, `.task(id:_:)`, `Color(red:green:blue:opacity:)`, `Double` coordinates without fake `CGFloat`/`CGPoint`/`CGRect` types), keeping one canonical modern spelling per concept and refusing legacy Combine/deprecated/Liquid Glass spellings via `@available(*, unavailable, message:)`.
- **Impeller binary, Option A**: pinned to our own `at-least/impeller-natives` release (`scripts/fetch-impeller.sh` and `one-gate.Dockerfile`, verified by `one-impeller-pin`), which adds six fixes on top of Flutter `3.50.2`: `ImpellerParagraphStyleSetLetterSpacing`, `ImpellerParagraphGetRectsForRange`, `ImpellerVulkanSwapchainUpdateSurfaceSize`, `ImpellerVulkanSwapchainAcquireNextSurfaceWithTimeoutNew`, `Surface::DisposeThreadLocalCachedResources()` after offscreen draws/readbacks, and a null check on `ImpellerMapping.on_release`. `VulkanInterposer` keeps only instance extension injection, undefined `currentExtent` fallback (`UINT32_MAX` on Wayland/headless), `imageSize` tracking, and Windows `vkGetPhysicalDeviceSurfaceFormatsKHR` preference for `VK_FORMAT_B8G8R8A8_UNORM` over `VK_FORMAT_R8G8B8A8_UNORM` (avoiding Mesa Win32 GDI WSI channel swap); `vkAcquireNextImageKHR` resizing is gone.
- **IME session**: the focused text input's session is `TextInputSession` from `ViewGraph.activeTextInputSession(for:)`, and `ViewWindowHost.syncTextInput(session:lastSession:start:update:reset:stop:)` starts, updates, resets (another field, purpose or reset count) or stops the platform session by what changed in it. A text input is told by `handleTextInputEnded()` when focus leaves it. `delete_surrounding_text` is applied only when its `done` serial equals the count of commits sent, before the commit of the same batch; what the user typed is applied whatever the serial. Linux keeps the desired state apart from the surface the input method entered and sends it on `enter`; a password field's surrounding text is never sent. Dead keys compose through xkbcommon's compose table of the locale: Control or Command drops a pending dead key, Shift keeps it.
- **Three-tier testing**:
  1. Pure Swift layout and core state/editing unit tests using fixed-size stub leaves (including layout measurement count bounds).
  2. Cross-platform `DrawOp` structural snapshot tests as the primary shared rendering regression baseline.
  3. Per-system offscreen pixel snapshot tests: the six shared non-text vector/blur/gradient/opacity/texture baselines live in `Tests/Stage0ProbeTests/Snapshots/` (matching bit-for-bit on Linux and Windows `lavapipe`), while per-system text-containing baselines live separately in `Tests/Stage0ProbeTests/Snapshots/linux/` and `Tests/Stage0ProbeTests/Snapshots/windows/`; never share one fuzzy text baseline across systems. All tests load fixed repo-bundled test font subsets and must fail on missing glyphs rather than falling back to host fonts.
- **v1 out of scope**: Behind-window desktop vibrancy (v1 does in-window backdrop blur only), native OS menu bars, OS accessibility bridges (AT-SPI2, UI Automation), `Grid`, `Sheet`, `Popover`, `NavigationSplitView`, and variable-height `List` (v1 `List` uses fixed row height and discards offscreen row `@State`).

## Gate

```
one-gate test          # before each commit, on Linux
one-gate test --all    # nightly and before a tag
one-gate passed        # before a tag: HEAD passed the whole gate on Linux
```

Each push to `main` runs Linux's full gate and the `windows-2022` Swift/Vulkan/DirectWrite CI job on GitHub Actions (`.github/workflows/gate.yml`). `one-gate.Dockerfile` defines the Linux container image; `debian/packages.txt` lists the Debian 13 packages installed by `dotfiles-setup --system`.

## By hand

```
scripts/with-impeller.sh swift build
scripts/with-impeller.sh swift test --filter <test>
scripts/with-impeller.sh swift run Stage0ProbeApp          # the window; with a probe's name, that measurement
```
