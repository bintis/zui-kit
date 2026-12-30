// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const api = @import("window.zig");
const icons = @import("icon_windows.zig");
const native = @import("windows.zig");

const u32x = native.u32x;
const Box = native.Box;
const Point = native.Point;
const Window = native.Window;

extern "user32" fn ClientToScreen(Cursor, *Point) callconv(.winapi) i32;
extern "user32" fn ClipCursor(?*const Box) callconv(.winapi) i32;

pub const Cursor = *anyopaque;
pub const Kept = struct { live: bool = false, confined: bool = false };

pub fn makeCursor(_: *Window, image: *const api.CursorImage) ?Cursor {
    var hot: [2]u32 = undefined;
    for (&hot, image.hot) |*pixel, at| {
        pixel.* = @intFromFloat(@round(@as(f32, @floatFromInt(at)) * image.scale));
    }
    const straight: Straight = .{ .premultiplied = image.premultiplied_rgba };
    return icons.make(.{ image.width, image.height }, hot, &straight);
}

pub fn setCursorImage(w: *Window, cursor: Cursor) void {
    w.cursor_handle = cursor;
    if (w.tracking) _ = u32x.SetCursor(cursor);
}

pub fn freeCursor(w: *Window, cursor: Cursor) void {
    if (w.cursor_handle == cursor) w.setCursor(w.cursor_shape);
    icons.free(cursor);
}

pub fn confine(w: *Window, on: bool) void {
    w.kept.confined = on;
    clip(w, on);
}

pub fn clip(w: *Window, inside: bool) void {
    var area: Box = .{};
    var corner: Point = .{};
    const known = inside and u32x.GetClientRect(w.hwnd, &area) != 0 and
        ClientToScreen(w.hwnd, &corner) != 0;
    if (!known) {
        _ = ClipCursor(null);
        return;
    }
    _ = ClipCursor(&.{
        .left = corner.x,
        .top = corner.y,
        .right = corner.x + area.right,
        .bottom = corner.y + area.bottom,
    });
}

pub fn placeMiddle(w: *Window) void {
    var monitor: native.Monitor = .{};
    var area: Box = .{};
    const own = u32x.MonitorFromWindow(w.hwnd, 2);
    if (u32x.GetMonitorInfoW(own, &monitor) == 0) return;
    if (u32x.GetWindowRect(w.hwnd, &area) == 0) return;
    const work = monitor.work;
    const x = work.left + @divTrunc(work.right - work.left - (area.right - area.left), 2);
    const y = work.top + @divTrunc(work.bottom - work.top - (area.bottom - area.top), 2);
    const keep = native.swp_nosize | native.swp_nozorder | native.swp_noactivate;
    _ = u32x.SetWindowPos(w.hwnd, null, @max(work.left, x), @max(work.top, y), 0, 0, keep);
}

const Straight = struct {
    premultiplied: []const u8,

    pub fn paint(s: *const Straight, rgba: []u8) void {
        for (rgba, 0..) |*out, at| {
            const alpha: u32 = s.premultiplied[at | 3];
            const value: u32 = s.premultiplied[at];
            const color = if (alpha == 0) 0 else @min(255, (value * 255 + alpha / 2) / alpha);
            out.* = @intCast(if (at & 3 == 3) alpha else color);
        }
    }
};

test "the colour of a half clear pixel is whole again, and a clear pixel is empty" {
    var rgba: [8]u8 = @splat(9);
    const straight: Straight = .{ .premultiplied = &.{ 64, 128, 0, 128, 0, 0, 0, 0 } };
    straight.paint(&rgba);
    try std.testing.expectEqualSlices(u8, &.{ 128, 255, 0, 128, 0, 0, 0, 0 }, &rgba);
}
