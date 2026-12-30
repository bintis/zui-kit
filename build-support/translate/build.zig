// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

pub fn build(b: *std.Build) void {
    const package = b.dependency("translate_c", .{});
    b.installArtifact(package.artifact("translate-c"));
    for ([_][]const u8{ "c_builtins", "helpers" }) |name| {
        const source = package.module(name).root_source_file.?;
        b.getInstallStep().dependOn(&b.addInstallFile(source, b.fmt("{s}.zig", .{name})).step);
    }
    b.installDirectory(.{
        .source_dir = package.namedLazyPath("aro_resource_dir").path(b, "include"),
        .install_dir = .prefix,
        .install_subdir = "include",
    });
}
