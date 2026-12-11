// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const tray = @import("tray.zig");
const dialog = @import("dialog.zig");
const window = @import("window.zig");

const missing = "not supported on this platform";

pub const Tray = struct {
    pub fn open(
        item: *Tray,
        _: std.mem.Allocator,
        _: *loop.Loop,
        _: tray.Options,
    ) tray.OpenError!void {
        item.* = .{};
    }

    pub fn close(_: *Tray) void {}

    pub fn status(_: *const Tray) tray.Status {
        return .{ .failure = missing };
    }

    pub fn update(_: *Tray, _: tray.Tip) std.mem.Allocator.Error!void {}
};

pub const Dialog = struct {
    pub fn init(_: std.mem.Allocator, _: loop.EventLoop) Dialog {
        return .{};
    }

    pub fn deinit(_: *Dialog) void {}

    pub fn open(_: *Dialog, _: ?*window.Window, _: dialog.Request, cb: dialog.Callback) void {
        cb.done(cb.context, &.{});
    }
};
