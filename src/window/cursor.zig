// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const linux = std.os.linux;
const c = @import("wayland");
const L = @import("linux.zig");
const w = @import("window.zig");

pub const Cursor = struct {
    buffer: *c.struct_wl_buffer,
    side: [2]i32,
    hot: [2]i32,
    scale: i32,
};

pub const State = struct {
    surface: ?*c.struct_wl_surface = null,
    image: ?Cursor = null,
};

pub fn deinit(win: *L.Window) void {
    const s = &win.pointed.held.cursor;
    if (s.surface) |v| c.wl_surface_destroy(v);
    s.* = .{};
}

pub fn make(win: *L.Window, image: *const w.CursorImage) ?Cursor {
    const scale: u32 = @intFromFloat(image.scale);
    const whole = @as(f32, @floatFromInt(scale)) == image.scale and scale > 0 and
        image.width % scale == 0 and image.height % scale == 0;
    if (!whole) return null;
    const rgba = image.premultiplied_rgba;
    return .{
        .buffer = share(win, image.width, image.height, rgba) orelse return null,
        .side = .{ @intCast(image.width), @intCast(image.height) },
        .hot = .{ @intCast(image.hot[0]), @intCast(image.hot[1]) },
        .scale = @intCast(scale),
    };
}

pub fn show(win: *L.Window, cursor: *const Cursor) void {
    const pointer = win.pointer orelse return;
    const s = &win.pointed.held.cursor;
    if (s.surface == null) s.surface = c.wl_compositor_create_surface(win.compositor);
    const x, const y = cursor.hot;
    c.wl_pointer_set_cursor(pointer, win.pointed.held.serial, s.surface, x, y);
    c.wl_surface_attach(s.surface, cursor.buffer, 0, 0);
    c.wl_surface_set_buffer_scale(s.surface, cursor.scale);
    const width, const height = cursor.side;
    c.wl_surface_damage_buffer(s.surface, 0, 0, width, height);
    c.wl_surface_commit(s.surface);
    win.flush();
}

fn share(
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
