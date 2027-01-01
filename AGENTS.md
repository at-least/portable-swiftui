# portable-swiftui

README.md is for people using portable-swiftui. This file is for work on portable-swiftui itself.

## Documents

- `PLAN.md` holds the agreed architecture, module boundaries, runtime semantics, `v1.0.0` scope, and what Stage 0 measured and decided.
- What a test or a gate step checks is stated by its name and by its `why` in `one-gate.json`, not repeated here.

## What is decided of the design

Each decision below stands until the owner changes it.

- **Platforms**: Linux and Windows only. macOS was dropped after Stage 0A (before any macOS source compiled); nothing here builds or tests on macOS.
- **One rendering pipeline, Vulkan**: Both systems draw through `ImpellerContextCreateVulkanNew`, `vkCreateWaylandSurfaceKHR` (Linux) / `vkCreateWin32SurfaceKHR` (Windows), and `ImpellerVulkanSwapchainCreateNew`. No OpenGL ES, no ANGLE, no custom CPU renderer; headless Linux tests use Mesa `lavapipe` (`VK_LOADER_DRIVERS_SELECT` in `one-gate.json`).
- **Platform seam**: Font discovery uses `Fontconfig` on Linux (`Sources/PortableSwiftUIImpeller/SystemFonts.swift`) and DirectWrite on Windows. Windowing, input, IME, clipboard, and main-queue wakeup sit behind `PortableSwiftUIPlatform`: modern Wayland on Linux (`xdg-shell`, `zxdg_decoration_manager_v1` client-side mode, `wp_fractional_scale_v1`, `wp_viewport`, `wp_cursor_shape_v1`, `zwp_text_input_v3`, `wl_data_device`, `libxkbcommon`, single-owner `poll()` over `wl_display_get_fd` + `CDispatchMainQueue` `eventfd` + `timerfd`), and native Win32 on Windows.
- **Windows bring-up**: Implemented (`Sources/CWin32Support`, Win32 backend in `PortableSwiftUIPlatform` with Sequoia CSD via `WM_NCCALCSIZE`/`WM_NCACTIVATE` + `DwmExtendFrameIntoClientArea` + `SWP_FRAMECHANGED`, DirectWrite, `IFileOpenDialog`/`IFileSaveDialog`, IMM32 IME, clipboard, `win-x64`/`win-arm64` pinned in `scripts/fetch-impeller.sh`), verified interactively on a local Windows 11 Pro QEMU/KVM desktop (`fleet exec windows`), and gated in `.github/workflows/gate.yml` (`windows-2022`, Swift `6.4.3`, Mesa `lavapipe` ICD in `HKLM:\SOFTWARE\Khronos\Vulkan\Drivers`). Dedicated Windows text pixel baselines live in `Tests/Stage0ProbeTests/Snapshots/windows/`. `Win32ImeIntegrationTests` exercises a real `HWND` IMM32 session via `Win32ImmProbe` (`Sources/PortableSwiftUIPlatform/Win32ImeProbe.swift`) on Windows alone (`Machine.isWindows`).
- **Windowing, CSD, and platform I/O**: Linux targets modern Wayland only (no SDL3, X11, or `libdecor`). Client-Side Decorations (macOS Sequoia 28 pt titlebar, traffic lights, drag/double-click/window-menu, 8-way resize + `wp_cursor_shape_v1`) are drawn directly with Impeller (`WindowChromeLayout`); `CLIENT_SIDE` is explicitly requested when `zxdg_decoration_manager_v1` is advertised. Automated Linux window tests run under headless `weston` and wire-level IME tests run under headless `labwc` (`zwp_input_method_v2`) on per-test unique sockets.
- **Visual design language and naming**: Default component kit targets **macOS Sequoia (macOS 15)**; naming macOS Sequoia explicitly in this repo's docs, theme types, and tests is an owner-approved exception.
- **Sequoia visual reference measurements**: Measure authentic macOS 15 metrics inside a pinned **macOS 15 Tart VM** on a Mac, never a newer macOS host. Initial calibration against **macOS 15.7.7 (24G720)** is recorded in `PLAN.md`. The VM is for measuring only.
- **Module names**: `PortableSwiftUI`, `PortableSwiftUIImpeller`, `PortableSwiftUIPlatform`, and `PortableSwiftUIComponents`, package `PortableSwiftUI`: the library's purpose is modern pure SwiftUI on Linux and Windows, and app consumers will write `import SwiftUI` through the umbrella module of `v1.0.0`. Repository is `at-least/portable-swiftui` (SwiftPM package identity, which names the checkout's folder).
- **Module direction**: `PortableSwiftUIPlatform -> PortableSwiftUI <- PortableSwiftUIImpeller -> Impeller -> CImpeller`, with `PortableSwiftUIComponents -> PortableSwiftUI`. `PortableSwiftUI` has zero windowing, GPU, or host-font dependencies and emits immutable, comparable `DrawOp` values. `unsafe` C interop is confined to `CImpeller`, `Impeller`, `CVulkan`, `CWayland`, `CWaylandProtocols`, `CTestInputMethodV2`, `CXKBCommon`, `CDispatchMainQueue`, `CWin32Support`, `PortableSwiftUIPlatform`, `TestWaylandInputMethod`, `Sources/PortableSwiftUIImpeller/SystemFonts.swift` (`CFontconfig`/DirectWrite), and `Sources/Stage0ProbeApp/ProcessFacts.swift`.
- **Single-tree rendering (not native-widget `AppBackend`)**: Views reconcile into one persistent `ViewGraph` of `Node`s holding state, layout, hit-testing, accessibility metadata (`role`, `label`, `value`, `bounds`, `actions`), and emitting `DrawOp`s.
- **Full-frame replay**: Never use `LoadAction::kLoad` for partial swapchain repaints (swapchain images rotate). `needsPaint` gates `DisplayList` rebuild/present; every presented frame replays its full `DisplayList`.
- **SwiftUI-style DSL trade-off**: Keep SwiftUI-style `View` / `@ViewBuilder` / modifier chains for agent familiarity, guarded by type-check time budget tests and `@available(*, unavailable, message:)` declarations for unsupported spellings.
- **Latest SwiftUI surface decoupled from Sequoia style**: Visual styling targets **macOS Sequoia (macOS 15)** while public declarations match the latest non-deprecated SwiftUI surface (`@Observable`, `@State`, `@Binding`, `@Bindable`, `@Environment(\.appearsActive)`, `Group`, `.onChange(of:initial:_:)`, `.task(id:_:)`, `Color(red:green:blue:opacity:)`), with one canonical spelling per concept and legacy Combine/deprecated/Liquid Glass spellings refused via `@available(*, unavailable, message:)`. Target for `v1.0.0`: drop-in source compatibility for modern pure-SwiftUI macOS desktop apps on Linux and Windows (`@Observable`, zero Combine), adding a non-Darwin `CoreGraphics` geometry shim (`CGFloat`/`CGPoint`/`CGSize`/`CGRect`), a `SwiftUI` umbrella module, and `App`/`Scene`/`WindowGroup`/`Settings`/`Commands`.
- **Impeller binary, Option A**: Pinned to our `at-least/impeller-natives` release (`scripts/fetch-impeller.sh`, `one-gate.Dockerfile`, verified by `one-impeller-pin`), keeping four additions over Flutter `3.50.2`: `ImpellerParagraphStyleSetLetterSpacing`, `ImpellerVulkanSwapchainUpdateSurfaceSize`, `Surface::DisposeThreadLocalCachedResources()` after offscreen draws/readbacks, and 4x MSAA offscreen surfaces (`CreateOffscreenMSAA`). `ImpellerParagraphGetRectsForRange`, `ImpellerVulkanSwapchainAcquireNextSurfaceWithTimeoutNew` and a null guard for `ImpellerMapping.on_release` are dropped as unneeded (upstream checks the callback for null): the release pinned until the stripped one is published still exports them, and nothing here calls them. `VulkanInterposer` keeps only instance extension injection, undefined `currentExtent` fallback (`UINT32_MAX`), `imageSize` tracking, and Windows `VK_FORMAT_B8G8R8A8_UNORM` preference (avoiding Mesa Win32 GDI WSI channel swap).
- **Destructive prominent button**: Follows measured macOS 15 Sequoia, a fill of the **accent blue** like any prominent button, not red. `SequoiaButtonRenderer` still fills it with the destructive color until the controls' colors are recalibrated.
- **Text metrics and vertical centering**: The static Inter 4.1 faces bundled with `PortableSwiftUIImpeller` are registered by `FontRegistry.registerBundledInter()` as the gallery's first family; tests draw with the Noto subsets of `TestSupport` alone and with Inter alone for its metrics (`TestFonts.registryWithInter()`). `TextMeasurer.measureMetrics` returns `TextMetrics`: `firstBaseline` is the line's `ascent` rounded, where Impeller draws the glyphs (not the `baseline` of its line metrics, 0.65 to 0.9 pt off for Inter at 11 and 17 pt), and `capHeight` is the first family's `OS/2` `sCapHeight` over `head` `unitsPerEm` (`FontFile.capHeightRatio()`; 0.72 where the font says none). Every one-line control centers its title's capitals, `textY = (height + capHeight) / 2 - firstBaseline` (`VerticalCenteringTests`). A family answers a character with the face whose weight is nearest the asked one, so a glyph one weight lacks no longer refuses the family.
- **IME session**: Focused input state is `TextInputSession` (`ViewGraph.activeTextInputSession(for:)`); `ViewWindowHost.syncTextInput(session:lastSession:start:update:reset:stop:)` starts, updates, resets (field, purpose, or reset count change), or stops the platform session. Focus loss calls `handleTextInputEnded()`. `delete_surrounding_text` applies only when its `done` serial equals commits sent, before that batch's commit; user input applies regardless of serial. Linux holds desired state apart from the entered surface and sends it on `enter`; password surrounding text is never sent. Dead keys compose via xkbcommon locale compose table (Control/Command drops pending dead key; Shift keeps it).
- **Three-tier testing**:
  1. Pure Swift layout/state/editing unit tests with fixed-size stub leaves (including layout measurement count bounds).
  2. Cross-platform `DrawOp` structural snapshots as the primary rendering regression baseline.
  3. Per-system offscreen pixel snapshots: 6 shared non-text baselines in `Tests/Stage0ProbeTests/Snapshots/` (bit-exact across Linux/Windows `lavapipe`); text baselines split under `Snapshots/linux/` and `Snapshots/windows/`. Tests load bundled font subsets only and fail on missing glyphs.
- **Post-1.0 (`v1.x`) additive scope**: Behind-window desktop vibrancy (`v1.0.0` does in-window backdrop blur only), native OS menu bars, and OS accessibility bridges (AT-SPI2, UI Automation). Everything else needed for modern pure-SwiftUI desktop apps and generic Wayland shell surface roles ships before tagging `v1.0.0` (`PLAN.md`, section 5).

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
