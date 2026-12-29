// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

const H = ?*anyopaque;
const Pixels = ?[*]u8;

pub const Header = extern struct {
    size: u32 = @sizeOf(Header),
    width: i32,
    height: i32,
    planes: u16 = 1,
    bits: u16 = 32,
    compression: u32 = 0,
    image_size: u32 = 0,
    x_density: i32 = 0,
    y_density: i32 = 0,
    colors: u32 = 0,
    important: u32 = 0,
};

const Info = extern struct { icon: i32, x: u32, y: u32, mask: H, color: H };

extern "user32" fn CreateIconIndirect(*const Info) callconv(.winapi) H;
extern "user32" fn DestroyIcon(H) callconv(.winapi) i32;
extern "gdi32" fn CreateDIBSection(H, *const Header, u32, *Pixels, H, u32) callconv(.winapi) H;
extern "gdi32" fn CreateBitmap(i32, i32, u32, u32, ?*const anyopaque) callconv(.winapi) H;
extern "gdi32" fn DeleteObject(H) callconv(.winapi) i32;

pub fn make(size: [2]u32, hot: ?[2]u32, painter: anytype) H {
    const width: i32 = @intCast(size[0]);
    const height: i32 = @intCast(size[1]);
    const header: Header = .{ .width = width, .height = -height };
    var bits: Pixels = null;
    const color = CreateDIBSection(null, &header, 0, &bits, null, 0) orelse return null;
    defer _ = DeleteObject(color);
    const mask = CreateBitmap(width, height, 1, 1, null) orelse return null;
    defer _ = DeleteObject(mask);
    const count = @as(usize, size[0]) * size[1];
    const rgba = (bits orelse return null)[0 .. count * 4];
    painter.paint(rgba);
    for (0..count) |at| std.mem.swap(u8, &rgba[at * 4], &rgba[at * 4 + 2]);
    const x, const y = hot orelse .{ 0, 0 };
    return CreateIconIndirect(&.{
        .icon = @intFromBool(hot == null),
        .x = x,
        .y = y,
        .mask = mask,
        .color = color,
    });
}

pub fn free(icon: H) void {
    _ = DestroyIcon(icon);
}

pub const Straight = struct {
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
