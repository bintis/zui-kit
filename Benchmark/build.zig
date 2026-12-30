// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Build = std.Build;
const addHeader = @import("zui_kit").addHeader;
const Header = @import("zui_kit").Header;

const FeatureProfile = enum { full, desktop, core, minimal };

const FeatureFlags = struct {
    glass: bool,
    surfaces: bool,
    rich_text: bool,
    markdown: bool,
    code_view: bool,
    diff_view: bool,
    terminal: bool,
    charts: bool,
    overlays_extra: bool,
    widgets_extra: bool,
    image_formats: bool,
    webview_multi: bool,
    appearance: bool,
    flex_shrink: bool,
    borrowed_catalogs: bool = false,
    release_fontconfig: bool = false,
};

const wayland_specs = [_][2][]const u8{
    .{ "wayland-protocols", "stable/xdg-shell/xdg-shell.xml" },
    .{ "wayland-protocols", "unstable/xdg-decoration/xdg-decoration-unstable-v1.xml" },
    .{ "wayland-protocols", "stable/viewporter/viewporter.xml" },
    .{ "wayland-protocols", "unstable/xdg-output/xdg-output-unstable-v1.xml" },
    .{ "wayland-protocols", "staging/fractional-scale/fractional-scale-v1.xml" },
    .{ "wayland-protocols", "staging/xdg-activation/xdg-activation-v1.xml" },
    .{ "wayland-protocols", "unstable/text-input/text-input-unstable-v3.xml" },
    .{ "wayland-protocols", "staging/ext-background-effect/ext-background-effect-v1.xml" },
    .{ "wayland-protocols", "unstable/tablet/tablet-unstable-v2.xml" },
    .{ "wayland-protocols", "staging/cursor-shape/cursor-shape-v1.xml" },
    .{ "wayland-protocols", "stable/presentation-time/presentation-time.xml" },
    .{ "wlr-protocols", "unstable/wlr-layer-shell-unstable-v1.xml" },
};

const gui_libs = [_][]const u8{
    "wayland-client",
    "freetype2",
    "harfbuzz",
    "fontconfig",
    "xkbcommon",
};

const pic_libs = [_][]const u8{ "libpng", "zlib", "libturbojpeg" };

fn resolveFeatures(b: *Build) *Build.Step.Options {
    const profile = b.option(
        FeatureProfile,
        "profile",
        "Component profile: full, desktop, core, or minimal",
    ) orelse .full;
    const base: FeatureFlags = switch (profile) {
        .full => .{
            .glass = true,
            .surfaces = true,
            .rich_text = true,
            .markdown = true,
            .code_view = true,
            .diff_view = true,
            .terminal = true,
            .charts = true,
            .overlays_extra = true,
            .widgets_extra = true,
            .image_formats = true,
            .webview_multi = true,
            .appearance = true,
            .flex_shrink = true,
        },
        .desktop => .{
            .glass = true,
            .surfaces = true,
            .rich_text = true,
            .markdown = true,
            .code_view = false,
            .diff_view = false,
            .terminal = false,
            .charts = false,
            .overlays_extra = true,
            .widgets_extra = true,
            .image_formats = true,
            .webview_multi = false,
            .appearance = true,
            .flex_shrink = true,
        },
        .core, .minimal => .{
            .glass = false,
            .surfaces = false,
            .rich_text = false,
            .markdown = false,
            .code_view = false,
            .diff_view = false,
            .terminal = false,
            .charts = false,
            .overlays_extra = false,
            .widgets_extra = false,
            .image_formats = false,
            .webview_multi = false,
            .appearance = false,
            .flex_shrink = false,
        },
    };
    const opts = b.addOptions();
    opts.addOption(bool, "lean", profile == .minimal);
    opts.addOption(bool, "world", false);
    opts.addOption(u32, "rest_ms", b.option(u32, "rest_ms", "Rest delay in ms") orelse 500);
    inline for (@typeInfo(FeatureFlags).@"struct".field_names) |name| {
        const val = b.option(bool, name, "Enable " ++ name ++ " component") orelse
            @field(base, name);
        opts.addOption(bool, name, val);
    }
    return opts;
}

fn pkgQuery(b: *Build, flag: []const u8, pkgs: []const []const u8) []const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    argv.append(b.allocator, "pkg-config") catch @panic("oom");
    argv.append(b.allocator, flag) catch @panic("oom");
    for (pkgs) |p| argv.append(b.allocator, p) catch @panic("oom");
    return b.run(argv.items);
}

fn addPkgConfig(
    b: *Build,
    c_step: ?*Header,
    mod: ?*Build.Module,
    pkgs: []const []const u8,
) void {
    var it_i = std.mem.tokenizeAny(u8, pkgQuery(b, "--cflags-only-I", pkgs), " \t\r\n");
    while (it_i.next()) |flag| if (std.mem.startsWith(u8, flag, "-I")) {
        const dir: Build.LazyPath = .{ .cwd_relative = flag[2..] };
        if (c_step) |cs| cs.addIncludePath(dir);
        if (mod) |m| m.addIncludePath(dir);
    };
    if (mod) |m| {
        var it_l = std.mem.tokenizeAny(u8, pkgQuery(b, "--libs-only-L", pkgs), " \t\r\n");
        while (it_l.next()) |flag| if (std.mem.startsWith(u8, flag, "-L")) {
            const dir: Build.LazyPath = .{ .cwd_relative = flag[2..] };
            m.addLibraryPath(dir);
            m.addRPath(dir);
        };
        var it_n = std.mem.tokenizeAny(u8, pkgQuery(b, "--libs-only-l", pkgs), " \t\r\n");
        while (it_n.next()) |flag| if (std.mem.startsWith(u8, flag, "-l")) {
            m.linkSystemLibrary(flag[2..], .{ .preferred_link_mode = .dynamic });
        };
    }
}

fn kitPath(b: *Build, sub: []const u8) Build.LazyPath {
    if (b.graph.environ_map.get("ZUI_KIT_ROOT")) |root| {
        if (root.len > 0) return .{ .cwd_relative = b.pathJoin(&.{ root, sub }) };
    }
    return b.path(b.fmt("../{s}", .{sub}));
}

fn zuiPath(b: *Build, sub: []const u8) Build.LazyPath {
    if (b.graph.environ_map.get("ZUI_ROOT")) |root| {
        if (root.len > 0) return .{ .cwd_relative = b.pathJoin(&.{ root, sub }) };
    }
    if (b.graph.environ_map.get("ZUI_KIT_ROOT")) |root| {
        if (root.len > 0) return .{ .cwd_relative = b.pathJoin(&.{ root, "../zui", sub }) };
    }
    return b.path(b.fmt("../../zui/{s}", .{sub}));
}

fn xmlPath(b: *Build, spec: [2][]const u8) Build.LazyPath {
    if (std.mem.eql(u8, spec[0], "wayland-protocols")) {
        if (b.graph.environ_map.get("ZUI_WAYLAND_PROTOCOLS")) |wp| {
            if (wp.len > 0) return .{ .cwd_relative = b.pathJoin(&.{ wp, spec[1] }) };
        }
    }
    const raw = pkgQuery(b, "--variable=pkgdatadir", &.{spec[0]});
    const shared = std.mem.trim(u8, raw, " \t\r\n");
    return .{ .cwd_relative = b.pathJoin(&.{ shared, spec[1] }) };
}

fn buildZuiModule(
    b: *Build,
    target: Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *Build.Module {
    const zui_mod = b.createModule(.{
        .root_source_file = zuiPath(b, "src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const vk_c = addHeader(b, .{
        .root_source_file = zuiPath(b, "src/gpu/vulkan.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    if (b.graph.environ_map.get("ZUI_VULKAN_INCLUDE")) |inc| {
        if (inc.len > 0) vk_c.addIncludePath(.{ .cwd_relative = inc });
    }
    zui_mod.addImport("vulkan", vk_c.createModule());
    addPkgConfig(b, null, zui_mod, &.{"freetype2"});
    return zui_mod;
}

const KitResult = struct {
    kit: *Build.Module,
    headers: Build.LazyPath,
};

fn buildKitModule(
    b: *Build,
    target: Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    kit_options: *Build.Module,
) KitResult {
    const zui_mod = buildZuiModule(b, target, optimize);
    const loop_mod = b.createModule(.{
        .root_source_file = kitPath(b, "src/loop/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const uni_mod = b.createModule(.{
        .root_source_file = kitPath(b, "src/unicode/unicode.zig"),
        .target = target,
        .optimize = optimize,
    });
    const val_mod = b.createModule(.{
        .root_source_file = kitPath(b, "src/values/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const pic_mod = b.createModule(.{
        .root_source_file = kitPath(b, "src/paint/pictures.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    pic_mod.addImport("kit_options", kit_options);
    addPkgConfig(b, null, pic_mod, &pic_libs);
    const env_mod = b.createModule(.{
        .root_source_file = kitPath(b, "src/platform/environ.zig"),
        .target = target,
        .optimize = optimize,
    });
    const dbus_mod = b.createModule(.{
        .root_source_file = kitPath(b, "src/dbus/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    dbus_mod.addImport("loop", loop_mod);

    const text_c = addHeader(b, .{
        .root_source_file = kitPath(b, "src/text/c.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    addPkgConfig(b, text_c, null, &.{ "freetype2", "harfbuzz", "fontconfig" });

    const headers = b.addWriteFiles();
    const kit = b.createModule(.{
        .root_source_file = kitPath(b, "src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    for (wayland_specs) |spec| {
        const xml = xmlPath(b, spec);
        const stem = std.fs.path.stem(spec[1]);
        const hdr_name = b.fmt("{s}-client-protocol.h", .{stem});
        const hdr_run = b.addSystemCommand(&.{ "wayland-scanner", "client-header" });
        hdr_run.addFileArg(xml);
        _ = headers.addCopyFile(hdr_run.addOutputFileArg(hdr_name), hdr_name);
        const code_run = b.addSystemCommand(&.{ "wayland-scanner", "private-code" });
        code_run.addFileArg(xml);
        const src = code_run.addOutputFileArg(b.fmt("{s}-protocol.c", .{stem}));
        kit.addCSourceFile(.{ .file = src, .flags = &.{"-std=c11"} });
    }
    const wl_c = addHeader(b, .{
        .root_source_file = kitPath(b, "src/window/wayland.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    wl_c.addIncludePath(headers.getDirectory());
    addPkgConfig(b, wl_c, null, &.{ "wayland-client", "xkbcommon" });

    kit.addImport("loop", loop_mod);
    kit.addImport("unicode", uni_mod);
    kit.addImport("values", val_mod);
    kit.addImport("pictures", pic_mod);
    kit.addImport("zui", zui_mod);
    kit.addImport("kit_options", kit_options);
    kit.addImport("environ", env_mod);
    kit.addImport("dbus", dbus_mod);
    kit.addImport("text_c", text_c.createModule());
    kit.addImport("wayland", wl_c.createModule());
    addPkgConfig(b, null, kit, &gui_libs);
    addPkgConfig(b, null, kit, &pic_libs);
    kit.linkSystemLibrary("m", .{});
    kit.linkSystemLibrary("dl", .{});
    return .{ .kit = kit, .headers = headers.getDirectory() };
}

pub fn build(b: *Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const kit_options = resolveFeatures(b).createModule();
    const built = buildKitModule(b, target, optimize, kit_options);

    const tc = addHeader(b, .{
        .root_source_file = b.path("src/c.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    tc.addIncludePath(built.headers);
    addPkgConfig(b, tc, null, &gui_libs);

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = optimize != .debug,
        .link_libc = true,
        .imports = &.{
            .{ .name = "zui_kit", .module = built.kit },
            .{ .name = "c", .module = tc.createModule() },
        },
    });
    addPkgConfig(b, null, app_mod, &gui_libs);
    if (b.graph.environ_map.get("ZUI_VULKAN_LOADER_LIB")) |vl| {
        if (vl.len > 0) app_mod.addRPath(.{ .cwd_relative = vl });
    }
    if (b.graph.environ_map.get("ZUI_DRIVER_LIB")) |dl| {
        if (dl.len > 0) app_mod.addRPath(.{ .cwd_relative = dl });
    }

    const exe = b.addExecutable(.{ .name = "zui-kit-bench", .root_module = app_mod });
    b.installArtifact(exe);

    const spec_mod = b.createModule(.{
        .root_source_file = b.path("src/spec.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zui_kit", .module = built.kit }},
    });
    const tests = b.addTest(.{ .root_module = spec_mod });
    b.step("test", "Run benchmark spec unit tests").dependOn(&b.addRunArtifact(tests).step);
}
