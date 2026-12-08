#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
if [[ -z "${ZUI_KIT_ROOT:-}" && -f "$script_dir/../src/root.zig" ]]; then
    export ZUI_KIT_ROOT="$(cd -- "$script_dir/.." && pwd -P)"
fi
if [[ -z "${ZUI_ROOT:-}" && -n "${ZUI_KIT_ROOT:-}" && -f "$ZUI_KIT_ROOT/../zui/src/root.zig" ]]; then
    export ZUI_ROOT="$(cd -- "$ZUI_KIT_ROOT/../zui" && pwd -P)"
fi

deps_ready() {
    command -v pkg-config >/dev/null 2>&1 || return 1
    command -v wayland-scanner >/dev/null 2>&1 || return 1
    pkg-config --exists wayland-client wayland-protocols wlr-protocols \
        freetype2 harfbuzz fontconfig xkbcommon libpng zlib libturbojpeg 2>/dev/null || return 1
    [[ -n "${ZUI_VULKAN_INCLUDE:-}" || -f /usr/include/vulkan/vulkan.h ]] || return 1
}

if [[ ! -d /nix/store ]] || deps_ready; then
    if [[ -z "${ZUI_WAYLAND_PROTOCOLS:-}" ]]; then
        wp="$(pkg-config --variable=pkgdatadir wayland-protocols 2>/dev/null || true)"
        [[ -z "$wp" && -d /usr/share/wayland-protocols ]] && wp="/usr/share/wayland-protocols"
        [[ -n "$wp" ]] && export ZUI_WAYLAND_PROTOCOLS="$wp"
    fi
    if [[ -z "${ZUI_DRIVER_LIB:-}" && -d /run/opengl-driver/lib ]]; then
        export ZUI_DRIVER_LIB="/run/opengl-driver/lib"
    fi
    if [[ $# -gt 0 ]]; then exec "$@"; fi
    exit 0
fi

cache_file="$script_dir/.env-cache.sh"
if [[ -z "${ZUI_BENCH_REFRESH_ENV:-}" && -f "$cache_file" ]]; then
    # shellcheck disable=SC1090
    source "$cache_file"
    if [[ $# -gt 0 ]]; then exec "$@"; fi
    exit 0
fi

pick_first() {
    local p
    for p in "$@"; do
        if [[ -e "$p" ]]; then
            printf '%s' "$p"
            return 0
        fi
    done
    return 1
}

is_x86_64_so() {
    local so="$1"
    local hdr
    hdr="$(od -An -tx1 -N20 "$so" 2>/dev/null | tr -d ' \n')"
    [[ "$hdr" == 7f454c4602*3e00 ]]
}

pc=""
add_pc_if_so() {
    local d="$1"
    [[ -d "$d" ]] || return 0
    local f libdir so
    for f in "$d"/*.pc; do
        [[ -f "$f" ]] || continue
        libdir=$(PKG_CONFIG_PATH="$d" pkg-config --variable=libdir "$(basename "$f" .pc)" 2>/dev/null || true)
        if [[ -n "$libdir" && -d "$libdir" ]]; then
            for so in "$libdir"/*.so*; do
                [[ -f "$so" ]] || continue
                if is_x86_64_so "$so"; then
                    case ":$pc:" in
                        *":$d:"*) ;;
                        *) pc="${pc:+$pc:}$d" ;;
                    esac
                    return 0
                fi
            done
        fi
    done
}

ws_bin=""
vk_inc=""
vk_lib=""
wp=""

for pat in \
    "/nix/store/*-wayland-1*-dev/lib/pkgconfig" \
    "/nix/store/*-wayland-protocols-*/share/pkgconfig" \
    "/nix/store/*-wlr-protocols-*/share/pkgconfig" \
    "/nix/store/*-freetype-2*-dev/lib/pkgconfig" \
    "/nix/store/*-harfbuzz-*-dev/lib/pkgconfig" \
    "/nix/store/*-fontconfig-2*-dev/lib/pkgconfig" \
    "/nix/store/*-libxkbcommon-1*-dev/lib/pkgconfig" \
    "/nix/store/*-mesa-libgbm-*/lib/pkgconfig" \
    "/nix/store/*-libdrm-2*-dev/lib/pkgconfig" \
    "/nix/store/*-libglvnd-*-dev/lib/pkgconfig" \
    "/nix/store/*-libpng-apng-*-dev/lib/pkgconfig" \
    "/nix/store/*-libjpeg-turbo-*-dev/lib/pkgconfig" \
    "/nix/store/*-zlib-*-dev/lib/pkgconfig" \
    "/nix/store/*-bzip2-*-dev/lib/pkgconfig" \
    "/nix/store/*-brotli-*-dev/lib/pkgconfig" \
    "/nix/store/*-expat-*-dev/lib/pkgconfig" \
    "/nix/store/*-glib-*-dev/lib/pkgconfig" \
    "/nix/store/*-graphite2-*-dev/lib/pkgconfig" \
    "/nix/store/*-libffi-*-dev/lib/pkgconfig" \
    "/nix/store/*-pcre2-*-dev/lib/pkgconfig" \
    "/nix/store/*-libxml2-*-dev/lib/pkgconfig" \
    "/nix/store/*-xkeyboard-config-*/share/pkgconfig"; do
    for d in $pat; do
        [[ -d "$d" ]] || continue
        case "$d" in
            *mingw*|*darwin*|*aarch64*) continue ;;
        esac
        if [[ "$d" == */share/pkgconfig ]]; then
            case ":$pc:" in
                *":$d:"*) ;;
                *) pc="${pc:+$pc:}$d" ;;
            esac
        else
            add_pc_if_so "$d"
        fi
    done
done

ws_path="$(pick_first /nix/store/*-wayland-scanner-*-bin/bin/wayland-scanner || true)"
[[ -n "$ws_path" ]] && ws_bin="$(dirname "$ws_path")"
vk_inc="$(pick_first /nix/store/*-vulkan-headers-1.4.*/include /nix/store/*-vulkan-headers-*/include || true)"
vk_so="$(pick_first /nix/store/*-vulkan-loader-*/lib/libvulkan.so.1 || true)"
[[ -n "$vk_so" ]] && vk_lib="$(dirname "$vk_so")"
wp="$(pick_first /nix/store/*-wayland-protocols-*/share/wayland-protocols || true)"

if [[ -z "$wp" ]]; then
    wp="$(PKG_CONFIG_PATH="$pc" pkg-config --variable=pkgdatadir wayland-protocols 2>/dev/null || true)"
    [[ -z "$wp" && -d /usr/share/wayland-protocols ]] && wp="/usr/share/wayland-protocols"
fi

libs=""
for pkg in wayland-client freetype2 harfbuzz fontconfig xkbcommon libpng zlib libturbojpeg gbm libdrm egl gl; do
    flags="$(PKG_CONFIG_PATH="$pc" pkg-config --libs-only-L "$pkg" 2>/dev/null || true)"
    for f in $flags; do
        [[ "$f" == -L* ]] || continue
        dir="${f#-L}"
        case ":$libs:" in
            *":$dir:"*) ;;
            *) libs="${libs:+$libs:}$dir" ;;
        esac
    done
done
if [[ -n "$vk_lib" ]]; then
    case ":$libs:" in
        *":$vk_lib:"*) ;;
        *) libs="${libs:+$libs:}$vk_lib" ;;
    esac
fi
driver_lib=""
if [[ -d /run/opengl-driver/lib ]]; then
    driver_lib="/run/opengl-driver/lib"
    case ":$libs:" in
        *":$driver_lib:"*) ;;
        *) libs="$driver_lib${libs:+:$libs}" ;;
    esac
fi

{
    [[ -n "$pc" ]] && printf 'export PKG_CONFIG_PATH="%s${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"\n' "$pc"
    [[ -n "$ws_bin" ]] && printf 'export PATH="%s:$PATH"\n' "$ws_bin"
    [[ -n "$vk_inc" ]] && printf 'export ZUI_VULKAN_INCLUDE="%s"\n' "$vk_inc"
    [[ -n "$vk_lib" ]] && printf 'export ZUI_VULKAN_LOADER_LIB="%s"\n' "$vk_lib"
    [[ -n "$wp" ]] && printf 'export ZUI_WAYLAND_PROTOCOLS="%s"\n' "$wp"
    [[ -n "$driver_lib" ]] && printf 'export ZUI_DRIVER_LIB="%s"\n' "$driver_lib"
    [[ -n "$libs" ]] && printf 'export LIBRARY_PATH="%s${LIBRARY_PATH:+:$LIBRARY_PATH}"\n' "$libs"
    [[ -n "$libs" ]] && printf 'export LD_LIBRARY_PATH="%s${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$libs"
} > "$cache_file"

# shellcheck disable=SC1090
source "$cache_file"
if [[ $# -gt 0 ]]; then exec "$@"; fi
