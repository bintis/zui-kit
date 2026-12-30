// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("wayland");
const cursors = @import("cursor.zig");
const L = @import("linux.zig");

const log = std.log.scoped(.window);

pub const Cursor = cursors.Cursor;
pub const makeCursor = cursors.make;

pub const Displayed = struct {
    count: u32 = 0,
    dropped: u32 = 0,
    direct: u32 = 0,
    longest_ns: u64 = 0,
    wait_ns: u64 = 0,
    last_ns: u64 = 0,
    image_ns: u64 = 0,
    due_ns: u64 = 0,

    pub fn add(s: *Displayed, at_ns: u64, sent_ns: u64, flags: u64) void {
        if (at_ns == 0) {
            s.dropped += 1;
            return;
        }
        if (s.last_ns != 0) s.longest_ns = @max(s.longest_ns, at_ns -| s.last_ns);
        s.last_ns = at_ns;
        s.wait_ns = @max(s.wait_ns, at_ns -| sent_ns);
        s.direct += @intFromBool(flags & c.WP_PRESENTATION_FEEDBACK_KIND_ZERO_COPY != 0);
        s.count += 1;
    }

    pub fn take(s: *Displayed) Displayed {
        defer s.* = .{ .last_ns = s.last_ns, .image_ns = s.image_ns, .due_ns = s.due_ns };
        return s.*;
    }
};

pub const Pointed = struct {
    count: u32 = 0,
    cursors: u32 = 0,
    late: u32 = 0,
    latest_ms: u32 = 0,
    holes: u32 = 0,
    longest_ms: u32 = 0,
    last_ms: u32 = 0,
    held: Held = .{},

    const late_ms = 8;
    const still_ms = 150;

    pub fn add(s: *Pointed, sent_ms: u32, now_ms: u32) void {
        const late_by = now_ms -% sent_ms;
        const known = late_by < std.math.maxInt(u32) / 2;
        s.latest_ms = if (known) @max(s.latest_ms, late_by) else s.latest_ms;
        s.late += @intFromBool(known and late_by >= late_ms);
        const gap_ms = sent_ms -% s.last_ms;
        if (s.last_ms != 0 and gap_ms < still_ms) {
            s.holes += @intFromBool(gap_ms >= late_ms);
            s.longest_ms = @max(s.longest_ms, gap_ms);
        }
        s.last_ms = sent_ms;
        s.count += 1;
    }

    pub fn take(s: *Pointed) Pointed {
        defer s.* = .{ .last_ms = s.last_ms, .held = s.held };
        return s.*;
    }
};

const Held = struct {
    serial: u32 = 0,
    cursor: cursors.State = .{},
    constraints: ?*c.struct_zwp_pointer_constraints_v1 = null,
    confined: ?*c.struct_zwp_confined_pointer_v1 = null,
    confine: bool = false,
};

pub fn deinit(win: *L.Window) void {
    cursors.deinit(win);
    release(win);
    if (win.pointed.held.constraints) |m| c.zwp_pointer_constraints_v1_destroy(m);
}

pub fn setCursorImage(win: *L.Window, cursor: Cursor) void {
    win.pointed.held.cursor.image = cursor;
    applyCursor(win);
}

pub fn freeCursor(win: *L.Window, cursor: Cursor) void {
    const image = win.pointed.held.cursor.image;
    const shown = if (image) |own| own.buffer == cursor.buffer else false;
    if (shown) win.setCursor(win.cursor_shape);
    c.wl_buffer_destroy(cursor.buffer);
    win.flush();
}

pub fn applyCursor(win: *L.Window) void {
    const held = &win.pointed.held;
    if (held.serial == 0) return;
    win.pointed.cursors += 1;
    if (held.cursor.image) |*image| return cursors.show(win, image);
    win.ensureCursorDevice();
    const dev = win.cursor_device orelse return;
    c.wp_cursor_shape_device_v1_set_shape(dev, held.serial, L.waylandShape(win.cursor_shape));
    win.flush();
}

pub fn confine(win: *L.Window, on: bool) void {
    win.pointed.held.confine = on;
    if (on and win.pointed.held.constraints == null) log.warn(
        "the compositor has no pointer constraints, the pointer can leave the window",
        .{},
    );
    applyConfine(win);
    win.flush();
}

pub fn applyConfine(win: *L.Window) void {
    const held = &win.pointed.held;
    if (held.confine == (held.confined != null)) return;
    release(win);
    if (!held.confine) return;
    const manager = held.constraints orelse return;
    const pointer = win.pointer orelse return;
    held.confined = c.zwp_pointer_constraints_v1_confine_pointer(
        manager,
        win.wl_surface,
        pointer,
        null,
        c.ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_PERSISTENT,
    );
    _ = c.zwp_confined_pointer_v1_add_listener(held.confined, &confined_listener, win);
}

pub fn release(win: *L.Window) void {
    const held = &win.pointed.held;
    if (held.confined) |confined| c.zwp_confined_pointer_v1_destroy(confined);
    held.confined = null;
}

pub fn tellSeat(caps: u32) void {
    const has = .{ caps & 1 != 0, caps & 2 != 0, caps & 4 != 0 };
    log.info("seat: pointer {}, keyboard {}, touch {}", has);
}

fn pointerKept(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    log.info("the pointer stays in the window", .{});
}

fn pointerFreed(_: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    log.info("the pointer can leave the window", .{});
}

const confined_listener = L.listener(c.struct_zwp_confined_pointer_v1_listener, .{
    .confined = &pointerKept,
    .unconfined = &pointerFreed,
});

test "each function of the window compiles" {
    std.testing.refAllDecls(@This());
}

test "the pointer counts late moves and holes between them" {
    var pointed: Pointed = .{};
    for ([_][2]u32{ .{ 100, 101 }, .{ 101, 103 }, .{ 131, 151 }, .{ 900, 900 } }) |move| {
        pointed.add(move[0], move[1]);
    }
    const got = pointed.take();
    const counts = [4]u32{ got.count, got.late, got.latest_ms, got.holes };
    try std.testing.expectEqual([4]u32{ 4, 1, 20, 1 }, counts);
    try std.testing.expect(got.longest_ms == 30 and pointed.count == 0 and pointed.last_ms == 900);
}
