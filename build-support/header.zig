// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Build = std.Build;
const TranslateC = Build.Step.TranslateC;

const built_in = @hasDecl(Build, "addTranslateC");
const parts = [_][]const u8{ "c_builtins", "helpers" };
const Translator = struct { dir: Build.LazyPath, modules: [parts.len]*Build.Module };
var translator: ?Translator = null;

pub const Options = struct {
    root_source_file: Build.LazyPath,
    target: Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    link_libc: bool = true,
};

pub const Header = if (built_in) TranslateC else struct {
    b: *Build,
    step: *Build.Step,
    run: *Build.Step.Run,
    module: *Build.Module,

    const Self = @This();

    pub fn addIncludePath(h: *Self, path: Build.LazyPath) void {
        h.run.addArg("-I");
        h.run.addDirectoryArg(path);
    }

    pub fn addSystemIncludePath(h: *Self, path: Build.LazyPath) void {
        h.run.addArg("-isystem");
        h.run.addDirectoryArg(path);
    }

    pub fn defineCMacro(h: *Self, name: []const u8, value: ?[]const u8) void {
        h.run.addArg(h.b.fmt("-D{s}={s}", .{ name, value orelse "1" }));
    }

    pub fn linkSystemLibrary(h: *Self, name: []const u8, _: anytype) void {
        h.module.linkSystemLibrary(name, .{});
        const asked = h.b.runFallible(&.{ "pkg-config", "--cflags", name }, .{});
        const found = switch (asked) {
            .success => |text| text,
            else => return,
        };
        var flags = std.mem.tokenizeAny(u8, found, " \t\r\n");
        while (flags.next()) |flag| {
            if (std.mem.startsWith(u8, flag, "-I")) {
                h.addIncludePath(.{ .cwd_relative = flag[2..] });
            } else if (std.mem.startsWith(u8, flag, "-D")) h.run.addArg(flag);
        }
    }

    pub fn createModule(h: *Self) *Build.Module {
        return h.module;
    }
};

pub fn addHeader(b: *Build, options: Options) *Header {
    if (comptime built_in) return b.addTranslateC(.{
        .root_source_file = options.root_source_file,
        .target = options.target,
        .optimize = options.optimize,
        .link_libc = options.link_libc,
    });
    const tool = translator orelse makeTranslator(b);
    translator = tool;
    const run = Build.Step.Run.create(b, "translate a C header");
    const suffix = b.graph.host.result.exeFileExt();
    run.addFileArg(tool.dir.path(b, b.fmt("bin/translate-c{s}", .{suffix})));
    const query = options.target.query;
    if (!query.isNative()) {
        const triple = query.zigTriple(b.graph.arena) catch @panic("oom");
        const cpu = query.serializeCpuAlloc(b.graph.arena) catch @panic("oom");
        run.addArgs(&.{ b.fmt("--target={s}", .{triple}), b.fmt("-mcpu={s}", .{cpu}) });
    }
    run.addArg(b.fmt("-O={t}", .{options.optimize}));
    run.addArgs(&.{ "-fmodule-libs", "-fdefault-init" });
    run.addPrefixedDirectoryArg("--zig-lib=", .zig_lib);
    const module = b.createModule(.{
        .root_source_file = run.addPrefixedOutputFileArg("-o=", "header.zig"),
        .target = options.target,
        .optimize = options.optimize,
        .link_libc = if (options.link_libc) true else null,
    });
    for (parts, tool.modules) |name, part| module.addImport(name, part);
    if (options.link_libc) run.addArg("-lc");
    run.addArgs(&.{ "--", "-funsigned-char", "-w" });
    run.addFileArg(options.root_source_file);
    run.addArgs(&.{ "-MD", "-MV", "-MF" });
    _ = run.addDepFileOutputArg("header.d");
    run.addArg("-resource-dir");
    run.addDirectoryArg(tool.dir);
    const header = b.allocator.create(Header) catch @panic("oom");
    header.* = .{ .b = b, .step = &run.step, .run = run, .module = module };
    return header;
}

fn makeTranslator(b: *Build) Translator {
    const files = b.addWriteFiles();
    const script = files.add("build.zig", @embedFile("translate/build.zig"));
    _ = files.add("build.zig.zon", @embedFile("translate/build.zig.zon"));
    const make = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "--build-file" });
    make.addFileArg(script);
    make.addArg("--prefix");
    const dir = make.addOutputDirectoryArg("translate");
    var modules: [parts.len]*Build.Module = undefined;
    for (parts, &modules) |name, *module| {
        module.* = b.createModule(.{ .root_source_file = dir.path(b, b.fmt("{s}.zig", .{name})) });
    }
    return .{ .dir = dir, .modules = modules };
}
