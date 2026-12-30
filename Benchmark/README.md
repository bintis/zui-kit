# zui-kit Benchmark Suite (`gui-bench`)

Wayland + Vulkan 240Hz benchmark application implementing the [`huacnlee/gui-bench`](https://github.com/huacnlee/gui-bench) (`app/30..3000` dashboard & `list/10K..1M` virtual list) specification on top of `zui-kit` and [`zui`](https://github.com/bintis/zui).

## Requirements (Linux)

- Zig `0.18.0-dev.2038+a539e62dd` (the pinned version; the oldest that builds is `0.18.0-dev.1452+1261d08ff`)
- Sibling `zui` checkout (`../../zui`, or explicit `ZUI_ROOT=/path/to/zui`)
- `pkg-config`, `wayland-client`, `wayland-protocols`, `wlr-protocols`, `wayland-scanner`
- `freetype2`, `harfbuzz`, `fontconfig`, `xkbcommon`, `libpng`, `zlib`, `libturbojpeg`
- Vulkan headers (`ZUI_VULKAN_INCLUDE` if outside `/usr/include`) and Vulkan loader (`libvulkan.so.1`)

On NixOS, `./env.sh` automatically discovers required packages from `/nix/store` and caches the resolved environment in `.env-cache.sh` (gitignored). On standard Linux distributions, `./env.sh` uses the system `pkg-config` environment directly.

## Build & Test

Run the benchmark dataset, 600,000-row radix sort stability, and `zui-kit` integration unit tests:

```sh
./env.sh zig build test
```

Build both `ReleaseFast` (`target/release/zui-kit-bench`) and `ReleaseSmall -Dprofile=minimal` (`target/min/zui-kit-bench`):

```sh
./build.sh
```

## Running with `gui-bench`

Symlink this directory into a checkout of [`huacnlee/gui-bench`](https://github.com/huacnlee/gui-bench) (as `apps/zui-kit`, or as `apps/zui` for drop-in `gui-bench` runner compatibility; `./build.sh` installs both binary names):

```sh
ln -s /path/to/zui-kit/Benchmark /path/to/gui-bench/apps/zui
```

`./env.sh` resolves `ZUI_KIT_ROOT` and `ZUI_ROOT` physically through symlinks (or honors explicit `ZUI_KIT_ROOT` / `ZUI_ROOT`), so `gui-bench` can invoke `./build.sh` and benchmark `target/release/zui-kit-bench` / `target/min/zui-kit-bench` directly at 240Hz (`<= 4.12 ms` gate).

## Origin & License

- **Benchmark specification & dataset (`src/spec.zig`)**: Ported from `apps/shared/dashboard.rs` and `apps/shared/cli.rs` of [`zortax/gui-bench`](https://github.com/zortax/gui-bench) and [`huacnlee/gui-bench`](https://github.com/huacnlee/gui-bench) under **Apache-2.0** (see [`LICENSE-APACHE`](./LICENSE-APACHE) and [`NOTICE`](./NOTICE)).
- **First-party `zui-kit` harness**: The Wayland + Vulkan host, text shaping/caching engine, retained scene builder, and build scripts in `Benchmark/` (`build.zig`, `build.sh`, `env.sh`, `src/c.h`, `src/main.zig`, `src/window.zig`, `src/text.zig`, `src/dashboard.zig`, plus Zig-specific modifications in `src/spec.zig`) are licensed under **[MIT](../LICENSE)**.
- **Core `zui-kit` library**: `../src/` and the published `zui-kit` source release archives do **not** include `Benchmark/` and remain pure **[MIT](../LICENSE)** (with Unicode License V3 data tables in `src/locale/` and `src/unicode/`).
