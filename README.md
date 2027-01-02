<div align="center">

**English** | [日本語](./README.ja.md) | [简体中文](./README.zh-CN.md)

# zui-kit

[![Release](https://img.shields.io/github/v/release/bintis/zui-kit?include_prereleases&style=flat-square)](https://github.com/bintis/zui-kit/releases/latest)
[![License: MIT](https://img.shields.io/github/license/bintis/zui-kit?style=flat-square)](./LICENSE)
[![Zig](https://img.shields.io/badge/Zig-0.18.0--dev.2051%2B779ca78e4-f7a41d?style=flat-square)](https://ziglang.org/)

A fast, low-memory, cross-platform reusable Zig UI component and application toolkit built on top of [zui](https://github.com/bintis/zui).

**Version `0.1.4` · pinned Zig `0.18.0-dev.2051+779ca78e4` · [zui](https://github.com/bintis/zui) `0.1.7`**

</div>

> [!WARNING]
> **Experimental**: This project is in early development. Component APIs, module boundaries, and interaction behavior are unstable and subject to breaking changes without notice. Not recommended for production use yet.

## Highlights

- **Native Cross-Platform Windowing & Desktop Integration**: Native Wayland (Linux), Win32 (Windows), and AppKit (macOS) windows with transparent surfaces and OS-level `blurBehind` (`ext-background-effect-v1` / DWM Acrylic / `NSVisualEffectView`); unified system `Tray` (SNI + DBusMenu / Win32 Notification Area / `NSStatusItem`), native file picker `Dialog` (`zenity` or `kdialog` / `IFileOpenDialog` / `NSOpenPanel`), desktop background-layer `backdrop` surfaces, and native `webview` embedding (WPE WebKit / WebView2 / WKWebView).
- **Complete Typography, Layout & High-Frame-Rate Interaction**: HarfBuzz shaping, FreeType rasterization, platform font discovery (Fontconfig / DirectWrite / CoreText), and Unicode 17.0.0 grapheme/word/line-break/bidi; Flex & Grid layout, sticky headers, uniform & multi-column virtual lists plus variable-height `HeightCache`, FLIP layout transitions & hover/enter/exit/glide motion; pointer/keyboard/IME/drag-and-drop interaction, undo history, dirty-rect damage, declarative `app.Driver` frame hosting, and headless UI `automation`.
- **Rich Optional Components & Compile-Time Profiles**: Liquid `glass` material, `rich` text, `markdown` parser & view, `charts`, syntax-highlighted `code_view` & `diff_view`, `terminal_view`, `tree` & extended `inputs`, and extra overlays (`confirm`, `palette`, `popover`, `toast`), tailored at compile time via `-Dprofile=full|desktop|core|minimal` or per-feature boolean flags.
- **Zero-External-C Foundation Modules**: `std`-only shared UI `values` & design `tokens` (plus `format`, `splitter`, `table`, `crossfade`), CLDR + ICU4X `locale` i18n runtime, cross-platform single-threaded `loop` (`poll` / `CFRunLoop` / `MsgWaitForMultipleObjectsEx`), pure-Zig Linux `dbus` client (no `libdbus`), and Linux terminal cell canvas `tui` with synchronized diff rendering & Kitty graphics.

## Modules

- `zui_kit`: Core UI toolkit providing windowing (Wayland / Win32 / AppKit), `Painter` & async picture decoding, HarfBuzz + FreeType text layout, Flex / Grid / sticky / virtual list layout (including variable-height `HeightCache`), FLIP / hover / enter / exit / glide motion, built-in controls + `Widget.custom`, pointer / keyboard / IME / drag interaction, overlays & `backdrop_blur` / window translucency, vector `icons`, and feature-gated extensions (`glass`, `rich`, `markdown`, `charts`, `widgets`, `overlays_extra`, `grid`).
- `zui_kit.app`: Generic single-window application frame driver (`Driver`, `Host`, `Options`, `Display`) wiring window, painter, text, layout, interaction, overlays, dialog, `FramePacer`, tooltip timing, picture decoding, window hide/show, content-fit resizing, and idle memory reclamation.
- `zui_kit.tray`: Single `Tray` type covering the macOS status bar item, Windows notification-area icon, and Linux StatusNotifierItem with DBusMenu; the caller supplies icon drawing, menu items, tooltip, and names.
- `zui_kit.dialog`: Native file picker `Dialog` (`zenity` / `kdialog` on Linux, `IFileOpenDialog` on Windows, `NSOpenPanel` on macOS, the system document pickers on iOS and Android) reporting chosen paths on the caller's event loop.
- `zui_kit.automation`: Headless UI automation control catalog and action dispatch (`Control`, `Work`, `Result`).
- `values`: Pure `std`-only UI value types (`State`, `Event`, `Input`, geometry/gradient/shadow/motion/widget/shortcut descriptors, `named_keys`), design tokens (`values.tokens`: themes, typography scale, spacing, radii, sizes, motion curves, shadows, `Look`, and `rgba`), and headless helpers (`values.format`, `values.splitter`, `values.table`, `values.crossfade`), shared by `zui_kit` and headless hosts without rendering, text, or windowing dependencies.
- `loop`: Cross-platform single-threaded event loop (`poll` / `CFRunLoop` / `MsgWaitForMultipleObjectsEx`) with descriptor watches, one-shot timers, thread-safe wakers, and duck-typed `EventLoop` / `WakerRef` adapters.
- `unicode`: Unicode 17.0.0 grapheme, word, line-break, bidi, display width, and search word-filter (`lower`, `Words`, `allWords`) utilities.
- `locale`: Pure `std` internationalization without UI dependencies: BCP 47 language tag subset, text direction, CLDR likely scripts and RTL lists, locale fallback chains, locale context, localized text model, message patterns with CLDR cardinal plural rules and decimal formatting (ICU4X data tables), and owner message catalogs with pseudo-locales (`en-XA`, `ar-XB`). The data license (Unicode License V3) and CLDR provenance live in [`src/locale/licenses/`](./src/locale/licenses/).
- `pictures`: PNG / JPEG / raw RGBA image decoder, extended via `pictures.formats` (when `image_formats` is enabled) with GIF / APNG / ICO / WebP / SVG support.
- `tui`: Terminal cell canvas for Linux: `Surface` (cell grid, wide cells, boxes, text with ellipsis, synchronized-output diff rendering, Kitty graphics and half-block images, text dump), `Tty` (raw mode, terminal size, Kitty probe), and key parsers `nextKey` / `tokenKey`.
- `dbus`: Pure-Zig D-Bus client for Linux on the `loop` event loop (session bus address resolution, calls, signals, name requests, served objects, standard interface helpers); links no D-Bus C library.
- `backdrop`: Standalone desktop background-layer surface module (Wayland `zwlr_layer_shell_v1` with dmabuf frames, macOS desktop-level window, Windows child window behind desktop icons); see [src/backdrop/SPEC.md](./src/backdrop/SPEC.md).
- `webview`: Native web view embedding created via `@import("zui_kit").webview.module(b, .of(kit_dep), options)`. Supports Windows WebView2 (environment & controller lifecycle, resize, focus, reparent), Linux WPE WebKit (screen pacing, timer sync observer, headless screen, `backdrop.Surface` to dmabuf bridge), and macOS WKWebView (delegate object, window, view).
- `environ` / `objc` / `com`: Process environment reader for shared libraries without `main` (`environ`), plus target-exported dynamic macOS Objective-C runtime helpers (`objc`) and Windows static COM callback helpers (`com`).

## Feature Profiles

Select a preset with `-Dprofile=<name>`, or override individual features with `-D<feature>=true|false`:

| Profile | Intended Use | Enabled Features by Default |
| :--- | :--- | :--- |
| `full` (default) | Full-featured desktop apps, editors & dev tools | All 12 features |
| `desktop` | General desktop apps (omits code / diff / terminal / charts / multi-webview) | `glass`, `surfaces`, `rich_text`, `markdown`, `overlays_extra`, `widgets_extra`, `image_formats` |
| `core` | Base windowing, text, layout, standard controls & core painting only | All disabled |
| `minimal` | Minimal footprint (`lean = true`) | All disabled |

Individual boolean feature flags (12): `glass`, `surfaces`, `rich_text`, `markdown`, `code_view`, `diff_view`, `terminal`, `charts`, `overlays_extra`, `widgets_extra`, `image_formats`, `webview_multi`.

Two switches are off in every profile. A program that does not turn them on contains no code of them:

- `-Dworld=true`: for a program that draws its own 3D scene with the `world` and `direct` parts of `zui`. It adds own cursor images, a pointer that stays in the window, and times of shown images and pointer events.
- `-Dbundled_libs=true`: builds zlib, libpng and libjpeg-turbo from source for Linux and Windows, and FreeType and HarfBuzz for Windows. A Windows build then needs no `ZUI_WINDOWS_PICTURES`, `ZUI_WINDOWS_FREETYPE` or `ZUI_WINDOWS_HARFBUZZ`.

## Directory Layout

```text
src/
  features.zig       Compile-time profile & component switches (kit_options)
  root.zig, app.zig  Toolkit entry point, shared exports, and app.Driver
  types.zig, icons.zig, overlays.zig, automation.zig
  window/            Wayland / Win32 / AppKit windows, IME, cursors, appearance, tray, dialog
  paint/             Painter, async decoder, PNG/JPEG + pure-Zig ICO/GIF/APNG/WebP/SVG
  text/              HarfBuzz shaping (tnum/italic), font discovery/registration, rich Span layout
  layout/            Flex, 2D Grid, sticky headers, virtual lists, motion, controls
  interact/          Hit testing, focus, IME editing, undo/redo history, read-only selection
  glass/             MyGo 1.0 Liquid Glass, multi-pane Group, ScrollEdge, ProgressiveBlur
  markdown/          Streaming GFM parser & declarative view builder
  widgets/           Syntax tokenizer, CodeView, DiffView, TerminalView, inputs, TreeController
  overlays/          ConfirmDialog, ToastStack, Popover/ContextMenu, Palette & ShortcutRecorder
  charts/            Scales, LTTB downsampling, line/area/bar/sparkline/donut painters
  webview/           Multi-instance WebView2 / WPE WebKit / WKWebView
  values/, unicode/, locale/, loop/, dbus/, tui/, backdrop/, platform/
Benchmark/           240Hz gui-bench Wayland + Vulkan benchmark suite (`zui-kit-bench`)
```

## Download & Quick Start

Download the source archive (`.tar.gz` / `.zip`) from [GitHub Releases](https://github.com/bintis/zui-kit/releases/latest), or fetch a release directly with `zig fetch`:

```sh
zig fetch --save https://github.com/bintis/zui-kit/releases/download/v0.1.4/zui-kit-0.1.4.tar.gz
```

For local multi-repo development, [build.zig.zon](./build.zig.zon) resolves [zui](https://github.com/bintis/zui) from the sibling `../zui` directory by default, or you can point `ZUI_ROOT` at your `zui` checkout.

Requirements:
- Zig `0.18.0-dev.2051+779ca78e4`. Each release is built and tested with this pinned version. The oldest version that builds is `0.18.0-dev.1452+1261d08ff`, which the Nix development shell provides.
- Network access on the first build with a new Zig. New Zig versions have no built-in C translator, so the build fetches the official package [`translate_c`](https://codeberg.org/ziglang/translate-c). If the server refuses the connection, run the build again.
- [zui](https://github.com/bintis/zui) and Vulkan headers (set `ZUI_VULKAN_INCLUDE` if not in your system include path)
- Linux build dependencies (`pkg-config` + `wayland-scanner`): `wayland-client`, `wayland-protocols`, `wlr-protocols`, `xkbcommon`, `freetype2`, `harfbuzz`, `fontconfig`, `libpng`, `zlib`, `libturbojpeg` (plus `wpe-webkit-2.0` and `wpe-platform-2.0` when building `webview` on Linux)
- Environment variables for cross-compilation / static archives / SDKs (all `ZUI_*`): `ZUI_ROOT`, `ZUI_VULKAN_INCLUDE`, `ZUI_FREETYPE`, `ZUI_HARFBUZZ`, `ZUI_WINDOWS_FREETYPE`, `ZUI_WINDOWS_HARFBUZZ`, `ZUI_WINDOWS_PICTURES`, `ZUI_WINDOWS_WEBVIEW2`, `ZUI_MACOS_FREETYPE`, `ZUI_MACOS_HARFBUZZ`, `ZUI_MACOS_PICTURES`

Build, test, and lint commands:

```sh
zig build test
zig build check-windows
zig build check-macos
zig build check
zig build gen -Ducd=<dir>
```

- `zig build check-windows` and `zig build check-macos` also install target-system check binaries for `loop`, `objc`, `backdrop`, and `tray` into `zig-out/bin` (see [SPEC.md](./SPEC.md) item 16) to run on the target OS.
- `zig build gen -Ducd=<dir>` regenerates `src/unicode/tables.zig` and `src/unicode/tables_class.zig` from an unpacked Unicode Character Database 17.0.0 directory.
- See [SPEC.md](./SPEC.md) and [src/backdrop/SPEC.md](./src/backdrop/SPEC.md) for detailed module contracts.

## Versioning

The project version is maintained centrally in [build.zig.zon](./build.zig.zon) (`.version`), and source archives are distributed via [GitHub Releases](https://github.com/bintis/zui-kit/releases).

[.zigversion](./.zigversion) holds the pinned Zig version. The Release workflow stops when a README does not name both the project version and the pinned Zig version.

## Contributing

Contributions are warmly welcome! To keep `zui-kit` fast, lean, and cohesive, we kindly ask contributors to keep a few guidelines in mind before opening a Pull Request:

- **Discuss in an Issue First (AI-Assisted Code Welcome)**: We do **not** reject AI-assisted or AI-generated code — you are welcome to use whatever tools make you productive. However, because APIs and architecture are evolving quickly, please **open an Issue first** to align on the problem, design, and scope before submitting non-trivial features or large changes. Every contributor remains responsible for understanding, verifying, and polishing the code they submit.
- **Elegant, Reusable Design**: Favor clean, idiomatic Zig with clear ownership and zero-copy borrowing over ad-hoc copies, compatibility shims, or one-off helpers. New abstractions should be general and reusable across modules and host applications without bloating binary size or API surface.
- **Pass `zig build check` & Zig Lints**: Please make sure `zig build check` passes locally (unit tests, Windows/macOS cross-compilation checks, 2-line MIT SPDX headers, `<= 100` code points per `.zig` line, `<= 2000` lines per file, no inline comments, and zero-copy lint rules).
- **Pass the 240Hz Gate in Core & Host**: Sustaining 240Hz responsiveness (`<= 4.16 ms` single-frame budget) with ultra-low memory overhead is a core invariant. Before merging, PRs must pass both the Zig lint checks and the **240Hz performance & acceptance gate** verified against [`./Benchmark`](./Benchmark) / [zui](https://github.com/bintis/zui)'s `gui-bench` suite and the upstream host application.

## License

- `zui-kit` core toolkit, first-party modules, build scripts, and source release archives: [MIT](./LICENSE) (`Copyright (c) 2026 Bintis@Xiryn`).
- [`./Benchmark`](./Benchmark) benchmark suite (Git repository only; omitted from source release archives): first-party `zui-kit` Wayland/Vulkan harness code is licensed under [MIT](./LICENSE); the benchmark scenario specification and deterministic dataset (`Benchmark/src/spec.zig`) are ported from `apps/shared/dashboard.rs` and `cli.rs` of [`zortax/gui-bench`](https://github.com/zortax/gui-bench) / [`huacnlee/gui-bench`](https://github.com/huacnlee/gui-bench) under [Apache-2.0](./Benchmark/LICENSE-APACHE) (see [Benchmark/NOTICE](./Benchmark/NOTICE) and [Benchmark/README.md](./Benchmark/README.md)).
- Bundled / generated Unicode, CLDR, and ICU4X data tables: the UCD 17.0.0 tables in `unicode` (`src/unicode/tables.zig`, `src/unicode/tables_class.zig`) and the CLDR / ICU4X fallback, plural, and decimal tables in `locale` (`src/locale/cldr.zig`, `src/locale/likely-scripts.txt`, `src/locale/icu_tables.zig`) incorporate upstream data governed by **Unicode License V3** ([src/locale/licenses/Unicode-3.0.txt](./src/locale/licenses/Unicode-3.0.txt); see [src/locale/licenses/CLDR-PROVENANCE.md](./src/locale/licenses/CLDR-PROVENANCE.md) for provenance and mechanical derivation). Downstream applications can call `@import("zui_kit").notices(b, dir)` from their `build.zig` to stage the `locale` Unicode notices and referenced Wayland protocol XML specifications (`wayland-protocols` / `wlr-protocols`, MIT) into their distribution directory.
- External system / static dependencies (`zui`, FreeType, HarfBuzz, Fontconfig, libpng, zlib, libjpeg-turbo, Wayland / libxkbcommon, and optional WPE WebKit / WebView2 / WebKit.framework): no third-party C source code is vendored in this repository; external libraries are linked via system packages, SDK headers, or external static archives under their respective upstream licenses.
