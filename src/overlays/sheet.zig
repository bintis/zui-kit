// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const tokens = @import("../tokens.zig");
const types = @import("../types.zig");
const overlays = @import("../overlays.zig");
const gesture = @import("values").gesture;

pub const Sheet = struct {
    is_open: bool = false,
    height: f32 = 0,
    shift: f32 = 0,
    key: u64 = 0,

    pub fn open(s: *Sheet, height: f32) void {
        s.* = .{ .is_open = true, .height = height };
    }

    pub fn close(s: *Sheet) void {
        s.is_open = false;
        s.shift = 0;
    }

    pub fn drag(s: *Sheet, shift: f32) void {
        if (s.is_open) s.shift = gesture.pull(shift);
    }

    pub fn release(s: *Sheet, shift: f32, speed: f32, distance: f32) bool {
        s.shift = 0;
        if (!s.is_open or !gesture.commits(shift, speed, distance, gesture.fling)) return false;
        s.is_open = false;
        return true;
    }

    pub fn motion(s: *const Sheet, table: tokens.MotionTable) types.Motion {
        var m = overlays.presence(.sheet, table, !s.is_open);
        m.enter.?.translation = .{ 0, s.height };
        m.exit.?.translation = .{ 0, s.height };
        return m;
    }
};

test "a sheet follows the drag and closes only past the distance or with a fast fling" {
    var s: Sheet = .{};
    s.open(300);
    s.drag(80);
    try std.testing.expectEqual(@as(f32, 80), s.shift);
    try std.testing.expect(!s.release(80, 0.1, 120));
    try std.testing.expect(s.is_open and s.shift == 0);
    s.drag(-200);
    try std.testing.expect(s.shift < 0 and s.shift > -35);
    try std.testing.expect(s.release(40, 0.9, 120));
    try std.testing.expect(!s.is_open);
    s.open(300);
    try std.testing.expect(s.release(150, 0, 120));
    const m = s.motion(.standard);
    try std.testing.expect(m.exiting);
    try std.testing.expectEqual([2]f32{ 0, 300 }, m.exit.?.translation);
}
