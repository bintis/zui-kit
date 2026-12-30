// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
pub const addHeader = @import("build-support/header.zig").addHeader;
pub const Header = @import("build-support/header.zig").Header;
const window_build = @import("src/window/build.zig");
const backdrop_build = @import("src/backdrop/build.zig");
pub const webview = @import("src/webview/build.zig");
const locale_build = @import("src/locale/build.zig");
const sources = @import("build-support/sources.zig");
const lint = @import("build-support/line-limit.zig");

pub const Extra = struct { world: bool = false, bundled_libs: bool = false };

pub fn notices(b: *std.Build, dir: []const u8) void {
    noticesWith(b, dir, .{});
}

pub fn noticesWith(b: *std.Build, dir: []const u8, extra: Extra) void {
    locale_build.notices(b, dir);
    window_build.notices(b, dir, extra.world);
    const kit = b.dependency("zui_kit", .{});
    if (extra.bundled_libs) sources.notices(b, kit.builder, dir);
    const credit = kit.path("src/glass/licenses/LIQUID-GLASS.txt");
    const target = b.pathJoin(&.{ dir, "glass", "LIQUID-GLASS.txt" });
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(credit, .prefix, target).step);
}

const Archive = struct { name: []const u8, files: []const []const u8, include: []const u8 };
const archives = [_]Archive{
    .{ .name = "HARFBUZZ", .files = &.{"libharfbuzz.a"}, .include = "harfbuzz" },
    .{
        .name = "FREETYPE",
        .files = &.{ "libfreetype.a", "libbrotlidec.a", "libbrotlicommon.a" },
        .include = "freetype2",
    },
};
const win_libs = [_][]const u8{
    "kernel32", "user32", "gdi32", "shell32", "imm32", "dwmapi", "dwrite", "ole32",
};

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
    world: bool = false,
};

const Setup = struct { features: *std.Build.Module, extra: Extra };

fn resolveSetup(b: *std.Build) Setup {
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
    opts.addOption(u32, "rest_ms", b.option(u32, "rest_ms", "Rest delay in ms") orelse 500);
    var flags = base;
    inline for (@typeInfo(FeatureFlags).@"struct".field_names) |name| {
        @field(flags, name) = b.option(bool, name, "Enable " ++ name ++ " component") orelse
            @field(base, name);
        opts.addOption(bool, name, @field(flags, name));
    }
    const from_source = b.option(
        bool,
        "bundled_libs",
        "Build zlib, libpng, libjpeg-turbo, FreeType and HarfBuzz from source",
    ) orelse false;
    return .{
        .features = opts.createModule(),
        .extra = .{ .world = flags.world, .bundled_libs = from_source },
    };
}

const Bundle = struct {
    kit: *std.Build.Module,
    setup: Setup,
    pictures: *std.Build.Module,
    loop: *std.Build.Module,
    unicode: *std.Build.Module,
    values: *std.Build.Module,
    locale: *std.Build.Module,
    tui: *std.Build.Module,
    dbus: *std.Build.Module,
    environ: *std.Build.Module,
    backdrop: *std.Build.Module,
    objc: ?*std.Build.Module = null,
    com: ?*std.Build.Module = null,
    win: ?*std.Build.Module = null,
    text_c: *std.Build.Module,
    zui: *std.Build.Module,
};

pub fn linkCom(b: *std.Build, module: *std.Build.Module, header: std.Build.LazyPath) void {
    const win = addHeader(b, .{
        .root_source_file = header,
        .target = module.resolved_target.?,
        .optimize = module.optimize.?,
        .link_libc = true,
    }).createModule();
    module.addImport("com", b.createModule(.{
        .root_source_file = b.dependency("zui_kit", .{}).path("src/platform/com.zig"),
        .imports = &.{.{ .name = "win", .module = win }},
    }));
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const setup = resolveSetup(b);
    const main = createBundle(b, target, optimize, true, setup);

    const kit_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.kit }));
    const loop_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.loop }));
    const uni_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.unicode }));
    const values_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.values }));
    const locale_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.locale }));
    const corpus_tests = b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/locale/corpus.zig"),
        .target = target,
        .optimize = optimize,
    }) }));
    const pic_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.pictures }));
    const com_test_mod = b.createModule(.{
        .root_source_file = b.path("src/platform/com_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    com_test_mod.addImport("com", b.createModule(.{
        .root_source_file = b.path("src/platform/com.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "win", .module = com_test_mod }},
    }));
    const com_tests = b.addRunArtifact(b.addTest(.{ .root_module = com_test_mod }));
    const test_step = b.step("test", "Run zui-kit unit tests");
    test_step.dependOn(&kit_tests.step);
    test_step.dependOn(&loop_tests.step);
    test_step.dependOn(&uni_tests.step);
    test_step.dependOn(&values_tests.step);
    test_step.dependOn(&locale_tests.step);
    test_step.dependOn(&corpus_tests.step);
    test_step.dependOn(&pic_tests.step);
    test_step.dependOn(&com_tests.step);
    const environ_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.environ }));
    test_step.dependOn(&environ_tests.step);
    if (target.result.os.tag == .linux) {
        const dbus_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.dbus }));
        test_step.dependOn(&dbus_tests.step);
        const backdrop_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.backdrop }));
        test_step.dependOn(&backdrop_tests.step);
        const tui_tests = b.addRunArtifact(b.addTest(.{ .root_module = main.tui }));
        test_step.dependOn(&tui_tests.step);
    }
    const view = webview.module(b, .{
        .dir = b.path("src/webview"),
        .backdrop = main.backdrop,
        .objc = main.objc,
        .com = main.com,
    }, .{
        .target = target,
        .optimize = optimize,
        .sdk = b.graph.environ_map.get("ZUI_WINDOWS_WEBVIEW2"),
        .exported = true,
    });
    if (target.result.os.tag == .linux and webview.available(b)) {
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = view })).step);
    }

    addLiquidDemo(b, main.kit);

    const win_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .windows,
        .abi = .gnu,
    });
    const win_bundle = createBundle(b, win_target, optimize, false, setup);
    const win_mod = b.createModule(.{
        .root_source_file = b.path("src/windows_check.zig"),
        .target = win_target,
        .optimize = optimize,
        .link_libc = true,
    });
    wireCheck(b, win_mod, win_bundle, "ZUI_WINDOWS_");
    const check_windows = b.step("check-windows", "Compile zui-kit for x86_64-windows-gnu");
    for ([_]?[]const u8{ null, "src/direct_runner.zig" }) |runner| {
        if (runner == null and setup.extra.world) continue;
        const win_test = b.addTest(.{
            .root_module = win_mod,
            .test_runner = if (runner) |path| .{ .path = b.path(path), .mode = .simple } else null,
        });
        check_windows.dependOn(&win_test.step);
    }
    const win_parts = [_][2][]const u8{
        .{ "loop-windows-check", "src/loop/windows_check.zig" },
        .{ "backdrop-windows-check", "src/backdrop/windows_check.zig" },
        .{ "tray-windows-check", "src/window/tray_windows.zig" },
    };
    for (win_parts) |part| partCheck(b, check_windows, win_bundle, part[0], part[1], false);

    const mac_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .macos });
    const mac_bundle = createBundle(b, mac_target, optimize, false, setup);
    const mac_mod = b.createModule(.{
        .root_source_file = b.path("src/macos_check.zig"),
        .target = mac_target,
        .optimize = optimize,
        .link_libc = true,
    });
    wireCheck(b, mac_mod, mac_bundle, "ZUI_MACOS_");
    const mac_linked = b.graph.environ_map.get("ZUI_MACOS_FREETYPE") != null;
    const mac_artifact = if (mac_linked)
        b.addExecutable(.{ .name = "zui-kit-macos-check", .root_module = mac_mod })
    else
        b.addObject(.{ .name = "zui-kit-macos-check", .root_module = mac_mod });
    const check_macos = b.step("check-macos", "Compile zui-kit for aarch64-macos");
    check_macos.dependOn(&mac_artifact.step);
    const mac_parts = [_][2][]const u8{
        .{ "loop-macos-check", "src/loop/macos_check.zig" },
        .{ "objc-macos-check", "src/platform/objc_check.zig" },
        .{ "tray-macos-check", "src/window/tray_macos_check.zig" },
    };
    for (mac_parts) |part| partCheck(b, check_macos, mac_bundle, part[0], part[1], false);
    const mac_backdrop = "src/backdrop/macos_check.zig";
    partCheck(b, check_macos, mac_bundle, "backdrop-macos-check", mac_backdrop, true);

    addIosChecks(b, optimize, setup);
    addAndroidChecks(b, optimize, setup);
    const check = lint.addCheck(b);
    check.dependOn(test_step);
    check.dependOn(check_windows);
    check.dependOn(check_macos);
    addGen(b);
}

fn addLiquidDemo(b: *std.Build, kit: *std.Build.Module) void {
    const module = b.createModule(.{
        .root_source_file = b.path("examples/liquid/main.zig"),
        .target = kit.resolved_target,
        .optimize = kit.optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "zui_kit", .module = kit }},
    });
    for ([_][]const u8{ "ZUI_VULKAN_LOADER_LIB", "ZUI_DRIVER_LIB" }) |name| {
        const dir = b.graph.environ_map.get(name) orelse continue;
        if (dir.len > 0) module.addRPath(.{ .cwd_relative = dir });
    }
    const demo = b.addExecutable(.{ .name = "liquid-demo", .root_module = module });
    const step = b.step("liquid-demo", "Build the liquid glass example page");
    step.dependOn(&b.addInstallArtifact(demo, .{}).step);
}

fn addGen(b: *std.Build) void {
    const gen_step = b.step("gen", "Write the unicode tables from a UCD 17.0.0 directory");
    const ucd = b.option([]const u8, "ucd", "Unpacked UCD 17.0.0 directory") orelse {
        gen_step.dependOn(&b.addFail("zig build gen needs -Ducd=<dir>").step);
        return;
    };
    const gen = b.addExecutable(.{
        .name = "gen",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/unicode/gen.zig"),
            .target = b.graph.host,
            .optimize = .safe,
        }),
    });
    const update = b.addUpdateSourceFiles();
    for ([_][]const u8{ "tables", "tables_class" }) |part| {
        const run = b.addRunArtifact(gen);
        run.addDirectoryArg(.{ .cwd_relative = ucd });
        run.addArg(part);
        const dest = b.fmt("src/unicode/{s}.zig", .{part});
        update.addCopyFileToSource(run.captureStdOut(.{}), dest);
    }
    gen_step.dependOn(&update.step);
}

fn createBundle(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    export_modules: bool,
    setup: Setup,
) Bundle {
    const env = &b.graph.environ_map;
    const kit_options = setup.features;
    const windows = target.result.os.tag == .windows;
    const apple = target.result.os.tag.isDarwin();
    const android = target.result.abi.isAndroid();
    const native = windows or apple or android;

    const loop_libc: ?bool = if (apple) true else null;
    const loop_mod = makeMod(
        b,
        export_modules,
        "loop",
        b.path("src/loop/root.zig"),
        target,
        optimize,
        loop_libc,
    );
    const unicode_mod = makeMod(
        b,
        export_modules,
        "unicode",
        b.path("src/unicode/unicode.zig"),
        target,
        optimize,
        null,
    );
    const values_mod = makeMod(
        b,
        export_modules,
        "values",
        b.path("src/values/root.zig"),
        target,
        optimize,
        null,
    );
    const locale_mod = makeMod(
        b,
        export_modules,
        "locale",
        b.path("src/locale/root.zig"),
        target,
        optimize,
        null,
    );
    const pictures = makeMod(
        b,
        export_modules,
        "pictures",
        b.path("src/paint/pictures.zig"),
        target,
        optimize,
        true,
    );
    for ([_]*std.Build.Module{ locale_mod, pictures }) |m| m.addImport("kit_options", kit_options);
    const pic_env = if (apple or android)
        b.fmt("{s}PICTURES", .{prefixOf(target)})
    else
        "ZUI_WINDOWS_PICTURES";
    const own_pic = if (native) env.get(pic_env) else null;
    if (own_pic) |root| pictures.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ root, "lib" }) });
    const from_source = setup.extra.bundled_libs and !apple and !android and own_pic == null;
    if (from_source) if (sources.pictures(b, target, optimize)) |library| {
        pictures.linkLibrary(library);
    };
    const all_dec: []const []const u8 = &.{ "png", "z", "turbojpeg" };
    const no_dec = from_source or ((apple or android) and own_pic == null);
    const decoders = if (no_dec) all_dec[0..0] else all_dec;
    for (decoders) |name| {
        pictures.linkSystemLibrary(name, .{ .use_pkg_config = if (native) .no else .yes });
    }
    const tui_mod = makeMod(
        b,
        export_modules,
        "tui",
        b.path("src/tui/tui.zig"),
        target,
        optimize,
        true,
    );
    tui_mod.addImport("unicode", unicode_mod);
    tui_mod.addImport("pictures", pictures);

    const zui_mod = resolveZui(b, target, optimize);
    const kit = makeMod(
        b,
        export_modules,
        "zui_kit",
        b.path("src/root.zig"),
        target,
        optimize,
        true,
    );
    kit.addImport("loop", loop_mod);
    kit.addImport("unicode", unicode_mod);
    kit.addImport("values", values_mod);
    kit.addImport("pictures", pictures);
    kit.addImport("zui", zui_mod);
    kit.addImport("kit_options", kit_options);
    const environ_mod = makeMod(
        b,
        export_modules,
        "environ",
        b.path("src/platform/environ.zig"),
        target,
        optimize,
        loop_libc,
    );
    const dbus_mod = makeMod(
        b,
        export_modules,
        "dbus",
        b.path("src/dbus/root.zig"),
        target,
        optimize,
        null,
    );
    dbus_mod.addImport("loop", loop_mod);
    kit.addImport("environ", environ_mod);
    kit.addImport("dbus", dbus_mod);

    const text_c = addHeader(b, .{
        .root_source_file = b.path("src/text/c.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = !android,
    });
    const ios = target.result.os.tag == .ios;
    if (android or ios) addLibcIncludes(b, target, text_c);
    if (!native) {
        for ([_][]const u8{ "freetype2", "harfbuzz", "fontconfig" }) |name| {
            text_c.linkSystemLibrary(name, .{});
        }
    }
    const text_c_mod = text_c.createModule();
    if (android) text_c_mod.link_libc = true;
    kit.addImport("text_c", text_c_mod);

    const objc_mod: ?*std.Build.Module = if (apple) blk: {
        const mod = makeMod(
            b,
            export_modules,
            "objc",
            b.path("src/platform/objc.zig"),
            target,
            optimize,
            true,
        );
        mod.addImport("loop", loop_mod);
        kit.addImport("objc", mod);
        break :blk mod;
    } else null;

    const backdrop_mod = backdrop_build.module(
        b,
        export_modules,
        "src/backdrop",
        target,
        optimize,
        objc_mod,
    );

    var bundle: Bundle = .{
        .kit = kit,
        .setup = setup,
        .pictures = pictures,
        .loop = loop_mod,
        .unicode = unicode_mod,
        .values = values_mod,
        .locale = locale_mod,
        .tui = tui_mod,
        .dbus = dbus_mod,
        .environ = environ_mod,
        .backdrop = backdrop_mod,
        .objc = objc_mod,
        .text_c = text_c_mod,
        .zui = zui_mod,
    };

    if (apple) {
        linkArchives(b, kit, text_c, prefixOf(target), setup.extra);
        return bundle;
    }

    if (android) {
        linkArchives(b, kit, text_c, prefixOf(target), setup.extra);
        if (libcOf(b, target)) |installation| {
            if (installation.crt_dir) |dir| kit.addLibraryPath(.{ .cwd_relative = dir });
        }
        for (android_libs) |name| kit.linkSystemLibrary(name, .{ .use_pkg_config = .no });
        return bundle;
    }

    if (!windows) {
        window_build.link(b, kit, "src/window", target, optimize, setup.extra.world);
        linkArchives(b, kit, null, null, setup.extra);
        const system: []const []const u8 = &.{ "png", "z", "turbojpeg", "m", "dl" };
        for (if (setup.extra.bundled_libs) system[3..] else system) |name| {
            kit.linkSystemLibrary(name, .{});
        }
        return bundle;
    }

    const win_c = addHeader(b, .{
        .root_source_file = b.path("src/window/win.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    if (setup.extra.world) win_c.defineCMacro("ZUI_WORLD", "1");
    const win_mod = win_c.createModule();
    kit.addImport("win", win_mod);
    const com_mod = makeMod(
        b,
        export_modules,
        "com",
        b.path("src/platform/com.zig"),
        target,
        optimize,
        true,
    );
    com_mod.addImport("win", win_mod);
    kit.addImport("com", com_mod);
    bundle.win = win_mod;
    bundle.com = com_mod;
    linkArchives(b, kit, text_c, "ZUI_WINDOWS_", setup.extra);
    for (win_libs) |name| {
        kit.linkSystemLibrary(name, .{});
    }
    return bundle;
}

fn partCheck(
    b: *std.Build,
    step: *std.Build.Step,
    bundle: Bundle,
    name: []const u8,
    root: []const u8,
    program: bool,
) void {
    const target = bundle.loop.resolved_target.?;
    const os = target.result.os.tag;
    const mod = b.createModule(.{
        .root_source_file = b.path(root),
        .target = target,
        .optimize = bundle.loop.optimize.?,
        .link_libc = if (os == .macos) true else null,
    });
    mod.addImport("loop", bundle.loop);
    mod.addImport("backdrop", bundle.backdrop);
    if (bundle.objc) |m| mod.addImport("objc", m);
    if (os == .windows) {
        const libs = [_][]const u8{ "kernel32", "user32", "gdi32", "shell32" };
        for (libs) |lib| mod.linkSystemLibrary(lib, .{});
    }
    const made = if (program)
        b.addExecutable(.{ .name = name, .root_module = mod })
    else
        b.addTest(.{ .name = name, .root_module = mod });
    step.dependOn(&b.addInstallArtifact(made, .{}).step);
}

fn wireCheck(b: *std.Build, mod: *std.Build.Module, bundle: Bundle, prefix: []const u8) void {
    mod.addImport("loop", bundle.loop);
    mod.addImport("unicode", bundle.unicode);
    mod.addImport("values", bundle.values);
    mod.addImport("pictures", bundle.pictures);
    mod.addImport("backdrop", bundle.backdrop);
    mod.addImport("zui", bundle.zui);
    mod.addImport("kit_options", bundle.setup.features);
    mod.addImport("text_c", bundle.text_c);
    if (bundle.objc) |m| mod.addImport("objc", m);
    if (bundle.win) |m| mod.addImport("win", m);
    if (bundle.com) |m| mod.addImport("com", m);
    linkArchives(b, mod, null, prefix, bundle.setup.extra);
    if (std.mem.eql(u8, prefix, "ZUI_WINDOWS_")) {
        for (win_libs) |name| {
            mod.linkSystemLibrary(name, .{});
        }
    }
}

fn makeMod(
    b: *std.Build,
    exported: bool,
    name: []const u8,
    root: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    libc: ?bool,
) *std.Build.Module {
    const opts: std.Build.Module.CreateOptions = .{
        .root_source_file = root,
        .target = target,
        .optimize = optimize,
        .link_libc = libc,
    };
    return if (exported) b.addModule(name, opts) else b.createModule(opts);
}

fn resolveZui(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    const env = &b.graph.environ_map;
    const zui_root = env.get("ZUI_ROOT");
    const paths: ?[3]std.Build.LazyPath = if (zui_root) |root| .{
        .{ .cwd_relative = b.pathJoin(&.{ root, "src/root.zig" }) },
        .{ .cwd_relative = b.pathJoin(&.{ root, "src/gpu/vulkan.h" }) },
        .{ .cwd_relative = b.pathJoin(&.{ root, "src/gpu/direct/direct.h" }) },
    } else if (b.lazyDependency("zui", .{})) |dep| .{
        dep.path("src/root.zig"),
        dep.path("src/gpu/vulkan.h"),
        dep.path("src/gpu/direct/direct.h"),
    } else null;
    if (paths) |pair| {
        const zui = b.createModule(.{
            .root_source_file = pair[0],
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        const android = target.result.abi.isAndroid();
        const vulkan = addHeader(b, .{
            .root_source_file = pair[1],
            .target = target,
            .optimize = optimize,
            .link_libc = !android,
        });
        const ios = target.result.os.tag == .ios;
        if (android or ios) addLibcIncludes(b, target, vulkan);
        if (env.get("ZUI_VULKAN_INCLUDE")) |path| vulkan.addIncludePath(.{ .cwd_relative = path });
        const vulkan_mod = vulkan.createModule();
        if (android) vulkan_mod.link_libc = true;
        zui.addImport("vulkan", vulkan_mod);
        const os = target.result.os.tag;
        if (os == .windows) zui.addImport("direct", addHeader(b, .{
            .root_source_file = pair[2],
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }).createModule());
        if (os == .linux and !android) {
            zui.linkSystemLibrary("freetype", .{});
        } else {
            const ft_env = if (os.isDarwin() or android)
                b.fmt("{s}FREETYPE", .{prefixOf(target)})
            else
                "ZUI_WINDOWS_FREETYPE";
            if (env.get(ft_env)) |ft| {
                for ([_][]const u8{ "freetype", "brotlidec", "brotlicommon" }) |name| {
                    const archive = b.fmt("{s}/lib/lib{s}.a", .{ ft, name });
                    zui.addObjectFile(.{ .cwd_relative = archive });
                }
            }
        }
        return zui;
    }
    const fail = b.addFail("zui unavailable");
    const stub = b.addWriteFiles();
    stub.step.dependOn(&fail.step);
    return b.createModule(.{
        .root_source_file = stub.add("zui_unavailable.zig", ""),
        .target = target,
        .optimize = optimize,
    });
}

fn linkArchives(
    b: *std.Build,
    item: *std.Build.Module,
    headers: ?*Header,
    prefix: ?[]const u8,
    extra: Extra,
) void {
    const env = &b.graph.environ_map;
    const target = item.resolved_target.?;
    const windows = target.result.os.tag == .windows;
    if (extra.bundled_libs and windows and env.get("ZUI_WINDOWS_FREETYPE") == null) {
        const made = sources.text(b, target, item.optimize.?) orelse return;
        item.linkLibrary(made.library);
        const include = headers orelse return;
        for (made.headers) |path| include.addIncludePath(path);
        return;
    }
    for (archives) |part| {
        const own = if (prefix) |p| env.get(b.fmt("{s}{s}", .{ p, part.name })) else null;
        const named = prefix orelse "";
        const apple = std.mem.startsWith(u8, named, "ZUI_MACOS_") or
            std.mem.startsWith(u8, named, "ZUI_IOS_") or
            std.mem.startsWith(u8, named, "ZUI_ANDROID_");
        const shared = env.get(b.fmt("ZUI_{s}", .{part.name}));
        const root = own orelse shared orelse continue;
        const files: []const []const u8 = if (own != null or !apple) part.files else &.{};
        for (files) |name| {
            item.addObjectFile(.{ .cwd_relative = b.pathJoin(&.{ root, "lib", name }) });
        }
        const include = headers orelse continue;
        const inc = b.pathJoin(&.{ root, "include", part.include });
        include.addIncludePath(.{ .cwd_relative = inc });
    }
}

fn prefixOf(target: std.Build.ResolvedTarget) []const u8 {
    if (target.result.abi.isAndroid()) {
        return if (target.result.cpu.arch == .x86_64) "ZUI_ANDROID_X86_64_" else "ZUI_ANDROID_";
    }
    if (target.result.os.tag != .ios) return "ZUI_MACOS_";
    return if (target.result.abi == .simulator) "ZUI_IOS_SIMULATOR_" else "ZUI_IOS_";
}

fn libcOf(b: *std.Build, target: std.Build.ResolvedTarget) ?std.zig.LibCInstallation {
    const path = b.graph.environ_map.get(b.fmt("{s}LIBC", .{prefixOf(target)})) orelse return null;
    return std.zig.LibCInstallation.parse(b.allocator, b.graph.io, path, &target.result) catch null;
}

fn addIosChecks(b: *std.Build, optimize: std.builtin.OptimizeMode, setup: Setup) void {
    const frameworks = [_][]const u8{
        "UIKit",
        "QuartzCore",
        "Metal",
        "CoreText",
        "Foundation",
        "CoreGraphics",
        "CoreFoundation",
    };
    for ([_][2][]const u8{
        .{ "check-ios", "aarch64-ios" },
        .{ "check-ios-simulator", "aarch64-ios-simulator" },
    }) |entry| {
        const query = std.Target.Query.parse(.{ .arch_os_abi = entry[1] }) catch unreachable;
        const target = b.resolveTargetQuery(query);
        const bundle = createBundle(b, target, optimize, false, setup);
        const module = b.createModule(.{
            .root_source_file = b.path("src/ios_check.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        const prefix = prefixOf(target);
        wireCheck(b, module, bundle, prefix);
        const env = &b.graph.environ_map;
        const linked = env.get(b.fmt("{s}FREETYPE", .{prefix})) != null;
        const name = b.fmt("zui-kit-{s}", .{entry[0]});
        const step = b.step(entry[0], b.fmt("Compile zui-kit for {s}", .{entry[1]}));
        const libc_env = b.fmt("{s}LIBC", .{prefix});
        const libc = env.get(libc_env) orelse {
            const text = b.fmt("{s} needs {s}: the path of a libc file", .{ entry[0], libc_env });
            step.dependOn(&b.addFail(text).step);
            continue;
        };
        const artifact = if (linked)
            b.addExecutable(.{ .name = name, .root_module = module })
        else
            b.addObject(.{ .name = name, .root_module = module });
        artifact.setLibCFile(.{ .cwd_relative = libc });
        step.dependOn(&artifact.step);
        if (!linked) continue;
        const include = (libcOf(b, target) orelse continue).include_dir orelse continue;
        const usr = std.fs.path.dirname(include) orelse continue;
        const sdk = std.fs.path.dirname(usr) orelse continue;
        const framework_dir = b.pathJoin(&.{ sdk, "System", "Library", "Frameworks" });
        module.addSystemFrameworkPath(.{ .cwd_relative = framework_dir });
        module.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr", "lib" }) });
        for (frameworks) |framework| module.linkFramework(framework, .{});
        step.dependOn(&b.addInstallArtifact(artifact, .{}).step);
    }
}

const android_libs = [_][]const u8{ "m", "dl", "android", "nativewindow", "log" };

fn addLibcIncludes(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    item: *Header,
) void {
    const variable = b.fmt("{s}LIBC", .{prefixOf(target)});
    const path = b.graph.environ_map.get(variable) orelse return;
    const parsed = std.zig.LibCInstallation.parse(b.allocator, b.graph.io, path, &target.result);
    const libc = parsed catch |err| {
        const text = b.fmt("{s}={s}: the libc file does not parse ({t})", .{ variable, path, err });
        item.step.dependOn(&b.addFail(text).step);
        return;
    };
    for ([_]?[]const u8{ libc.include_dir, libc.sys_include_dir }) |dir| {
        item.addSystemIncludePath(.{ .cwd_relative = dir orelse continue });
    }
    if (!target.result.abi.isAndroid()) return;
    const level = b.fmt("{d}", .{target.result.os.version_range.linux.android});
    for ([_][]const u8{ "__ANDROID_MIN_SDK_VERSION__", "__ANDROID_API__" }) |name| {
        item.defineCMacro(name, level);
    }
}

fn addAndroidChecks(
    b: *std.Build,
    optimize: std.builtin.OptimizeMode,
    setup: Setup,
) void {
    for ([_]struct { []const u8, std.Target.Cpu.Arch, []const u8 }{
        .{ "check-android", .aarch64, "arm64-v8a" },
        .{ "check-android-x86_64", .x86_64, "x86_64" },
    }) |entry| {
        const target = b.resolveTargetQuery(.{
            .cpu_arch = entry[1],
            .os_tag = .linux,
            .abi = .android,
            .android_api_level = 30,
        });
        const about = b.fmt("Compile zui-kit for {t}-linux-android", .{entry[1]});
        const step = b.step(entry[0], about);
        const prefix = prefixOf(target);
        const libc_env = b.fmt("{s}LIBC", .{prefix});
        const libc = b.graph.environ_map.get(libc_env) orelse {
            const text = b.fmt("{s} needs {s}: the path of an NDK libc file", .{
                entry[0],
                libc_env,
            });
            step.dependOn(&b.addFail(text).step);
            continue;
        };
        const bundle = createBundle(b, target, optimize, false, setup);
        const module = b.createModule(.{
            .root_source_file = b.path("src/android_check.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        wireCheck(b, module, bundle, prefix);
        if (libcOf(b, target)) |installation| {
            if (installation.crt_dir) |dir| module.addLibraryPath(.{ .cwd_relative = dir });
        }
        for (android_libs) |name| module.linkSystemLibrary(name, .{ .use_pkg_config = .no });
        const library = b.addLibrary(.{
            .linkage = .dynamic,
            .name = "zui-kit-check",
            .root_module = module,
        });
        library.setLibCFile(.{ .cwd_relative = libc });
        const dir: std.Build.InstallDir = .{ .custom = b.fmt("android/lib/{s}", .{entry[2]}) };
        step.dependOn(&b.addInstallArtifact(library, .{ .dest_dir = .{ .override = dir } }).step);
    }
}
