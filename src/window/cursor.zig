// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const linux = std.os.linux;
const c = @import("wayland");
const L = @import("linux.zig");
const w = @import("window.zig");

const fixed_unit = 256;
const slack = 0.01;
const whole_surface = std.math.maxInt(i32);

pub const Cursor = struct {
    buffer: *c.struct_wl_buffer,
    source: [2]i32,
    size: [2]i32,
    hot: [2]i32,
    scale: i32,
};

pub const State = struct {
    surface: ?*c.struct_wl_surface = null,
    viewport: ?*c.struct_wp_viewport = null,
    image: ?Cursor = null,
};

pub fn deinit(win: *L.Window) void {
    const s = &win.cursor;
    if (s.viewport) |v| c.wp_viewport_destroy(v);
    if (s.surface) |v| c.wl_surface_destroy(v);
    s.* = .{};
}

pub fn make(win: *L.Window, image: *const w.CursorImage) ?Cursor {
    const wide = fit(image.width, image.scale);
    const high = fit(image.height, image.scale);
    const scale = @round(image.scale);
    const divides = scale == image.scale and
        wide.pixels * fixed_unit == wide.source and high.pixels * fixed_unit == high.source;
    if (win.viewporter == null and !divides) return null;
    const rgba = image.premultiplied_rgba;
    return .{
        .buffer = share(win, image.width, image.height, rgba) orelse return null,
        .source = .{ wide.source, high.source },
        .size = .{ wide.size, high.size },
        .hot = .{ @intCast(image.hot[0]), @intCast(image.hot[1]) },
        .scale = @intFromFloat(scale),
    };
}

pub fn show(win: *L.Window, cursor: *const Cursor) void {
    const pointer = win.pointer orelse return;
    const s = &win.cursor;
    if (s.surface == null) {
        s.surface = c.wl_compositor_create_surface(win.compositor);
        if (win.viewporter) |v| s.viewport = c.wp_viewporter_get_viewport(v, s.surface);
    }
    c.wl_surface_attach(s.surface, cursor.buffer, 0, 0);
    if (s.viewport) |v| {
        c.wp_viewport_set_source(v, 0, 0, cursor.source[0], cursor.source[1]);
        c.wp_viewport_set_destination(v, cursor.size[0], cursor.size[1]);
    } else c.wl_surface_set_buffer_scale(s.surface, cursor.scale);
    c.wl_surface_damage(s.surface, 0, 0, whole_surface, whole_surface);
    c.wl_surface_commit(s.surface);
    const x, const y = cursor.hot;
    c.wl_pointer_set_cursor(pointer, win.pointer_serial, s.surface, x, y);
    win.flush();
}

pub fn share(
    win: *L.Window,
    width: u32,
    height: u32,
    premultiplied_rgba: []const u8,
) ?*c.struct_wl_buffer {
    const count = @as(usize, width) * height;
    if (count == 0 or premultiplied_rgba.len < count * 4) return null;
    const rc = linux.memfd_create("zui-pixels", linux.MFD.CLOEXEC);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    if (linux.errno(linux.ftruncate(fd, @intCast(count * 4))) != .SUCCESS) return null;
    const access: linux.PROT = .{ .READ = true, .WRITE = true };
    const flags: linux.MAP = .{ .TYPE = .SHARED };
    const room = std.posix.mmap(null, count * 4, access, flags, fd, 0) catch return null;
    defer std.posix.munmap(room);
    for (0..count) |at| {
        const from = premultiplied_rgba[at * 4 ..][0..4];
        room[at * 4 ..][0..4].* = .{ from[2], from[1], from[0], from[3] };
    }
    const pool = c.wl_shm_create_pool(win.shm, fd, @intCast(count * 4)) orelse return null;
    defer c.wl_shm_pool_destroy(pool);
    const stride: i32 = @intCast(width * 4);
    const format = c.WL_SHM_FORMAT_ARGB8888;
    return c.wl_shm_pool_create_buffer(pool, 0, @intCast(width), @intCast(height), stride, format);
}

const Fit = struct { pixels: i32, source: i32, size: i32 };

fn fit(pixels: u32, scale: f32) Fit {
    const wide: f32 = @floatFromInt(pixels);
    const size = @max(1, @floor(wide / scale + slack));
    return .{
        .pixels = @intCast(pixels),
        .source = @intFromFloat(@floor(@min(wide, size * scale) * fixed_unit)),
        .size = @intFromFloat(size),
    };
}

test "a cursor image has whole logical units, and one of its pixels is one of the display" {
    const cases = [_]struct { u32, f32, i32, i32 }{
        .{ 32, 1, 32 * 256, 32 },
        .{ 64, 2, 64 * 256, 32 },
        .{ 40, 1.25, 40 * 256, 32 },
        .{ 39, 1.2, 9830, 32 },
        .{ 33, 1, 33 * 256, 33 },
    };
    for (cases) |case| {
        const pixels, const scale, const source, const size = case;
        const found = fit(pixels, scale);
        try std.testing.expectEqual(source, found.source);
        try std.testing.expectEqual(size, found.size);
        try std.testing.expect(found.source <= found.pixels * fixed_unit);
    }
}
