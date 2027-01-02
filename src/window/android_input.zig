// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const api = @import("window.zig");
const units = @import("../units.zig");

pub const contact_limit = 16;
pub const base_density = 160;
const closed_limit: f32 = 30;
const single_limit: f32 = 235;

pub const Contacts = struct {
    pointers: [contact_limit]i32 = @splat(-1),
    ids: [contact_limit]u32 = @splat(0),
    next: u32 = 1,

    pub fn press(c: *Contacts, pointer: i32) ?u32 {
        if (pointer < 0) return null;
        if (c.find(pointer)) |id| return id;
        const slot = std.mem.indexOfScalar(i32, &c.pointers, -1) orelse return null;
        c.pointers[slot] = pointer;
        c.ids[slot] = c.next;
        c.next +%= 1;
        if (c.next == 0) c.next = 1;
        return c.ids[slot];
    }

    pub fn find(c: *const Contacts, pointer: i32) ?u32 {
        if (pointer < 0) return null;
        const slot = std.mem.indexOfScalar(i32, &c.pointers, pointer) orelse return null;
        return c.ids[slot];
    }

    pub fn lift(c: *Contacts, pointer: i32) ?u32 {
        if (pointer < 0) return null;
        const slot = std.mem.indexOfScalar(i32, &c.pointers, pointer) orelse return null;
        c.pointers[slot] = -1;
        return c.ids[slot];
    }

    pub fn take(c: *Contacts) ?u32 {
        for (&c.pointers, c.ids) |*pointer, id| {
            if (pointer.* < 0) continue;
            pointer.* = -1;
            return id;
        }
        return null;
    }
};

pub const Finger = struct {
    id: u32 = 0,
    at: [2][2]f32 = @splat(@splat(0)),
    ns: [2]u64 = @splat(0),
    sent: [2]f32 = @splat(0),
    held: bool = false,

    pub fn press(f: *Finger, t: api.Touch) void {
        const at: [2]f32 = .{ t.x, t.y };
        f.* = .{ .id = t.id, .at = @splat(at), .ns = @splat(t.at_ns orelse 0), .sent = at };
    }

    pub fn put(f: *Finger, t: api.Touch) void {
        f.at = .{ f.at[1], .{ t.x, t.y } };
        f.ns = .{ f.ns[1], t.at_ns orelse f.ns[1] };
        f.held = true;
    }

    pub fn take(f: *Finger, tick_ns: u64, period_ns: u64) ?api.Touch {
        if (!f.held) return null;
        const last: f64 = @floatFromInt(f.ns[1]);
        const gap: f64 = @floatFromInt(f.ns[1] -| f.ns[0]);
        const age = @as(f64, @floatFromInt(tick_ns -| period_ns / 2)) - last;
        const most = @min(gap, @as(f64, @floatFromInt(period_ns))) / 2;
        f.held = age < gap;
        const ahead = if (f.held) @max(-gap, @min(age, most)) else 0;
        const part: f32 = if (gap > 0) @floatCast(ahead / gap) else 0;
        var at = f.at[1];
        for (&at, f.at[0]) |*to, from| to.* += (to.* - from) * part;
        if (std.meta.eql(at, f.sent)) return null;
        f.sent = at;
        const at_ns: u64 = @intFromFloat(last + ahead);
        return .{ .id = f.id, .phase = .move, .x = at[0], .y = at[1], .at_ns = at_ns };
    }
};

pub fn scaleOf(density: i32) f32 {
    if (density <= 0 or density >= 0xfffe) return 1;
    return @as(f32, @floatFromInt(density)) / base_density;
}

pub fn logical(pixels: u32, scale: f32) u32 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(pixels)) / scale));
}

pub fn deviceOf(characteristics: []const u8) api.DeviceKind {
    var traits = std.mem.splitScalar(u8, characteristics, ',');
    while (traits.next()) |trait| if (std.mem.eql(u8, trait, "tablet")) return .tablet;
    return .phone;
}

pub fn kindOf(traits: api.DeviceKind, hinge: ?f32) api.DeviceKind {
    const angle = hinge orelse return traits;
    return if (angle >= closed_limit and angle <= single_limit) .tablet else .phone;
}

pub const Placement = struct { insets: [4]f32 = @splat(0), keyboard: units.Rect = .{} };

pub fn place(rect: [4]i32, pixels: [2]u32, scale: f32, bar: i32) Placement {
    if (rect[2] <= rect[0] or rect[3] <= rect[1]) return .{};
    const width: i32 = @intCast(pixels[0]);
    const height: i32 = @intCast(pixels[1]);
    const below = @max(height - rect[3], 0);
    const lifted = @max(below - @max(bar, 0), 0);
    const top = @max(rect[1], 0);
    const edges = [4]i32{ top, @max(width - rect[2], 0), below - lifted, @max(rect[0], 0) };
    var out: Placement = .{};
    for (&out.insets, edges) |*to, edge| to.* = @as(f32, @floatFromInt(edge)) / scale;
    if (lifted == 0) return out;
    out.keyboard = .{
        .x = 0,
        .y = @as(f32, @floatFromInt(rect[3])) / scale,
        .w = @as(f32, @floatFromInt(width)) / scale,
        .h = @as(f32, @floatFromInt(lifted)) / scale,
    };
    return out;
}

pub fn barOf(rect: [4]i32, pixels: [2]u32) i32 {
    if (rect[3] <= rect[1]) return 0;
    return @max(@as(i32, @intCast(pixels[1])) - rect[3], 0);
}

pub fn keySymbol(code: i32) u32 {
    return switch (code) {
        7...16 => @intCast('0' + code - 7),
        29...54 => @intCast('a' + code - 29),
        4, 111 => 0xff1b,
        19 => 0xff52,
        20 => 0xff54,
        21 => 0xff51,
        22 => 0xff53,
        61 => 0xff09,
        62 => 0x20,
        66, 160 => 0xff0d,
        67 => 0xff08,
        92 => 0xff55,
        93 => 0xff56,
        112 => 0xffff,
        122 => 0xff50,
        123 => 0xff57,
        125 => api.side_keys[1],
        else => 0,
    };
}

pub fn modifiers(meta: i32) api.Modifiers {
    return .{
        .shift = meta & 0x1 != 0,
        .alt = meta & 0x2 != 0,
        .ctrl = meta & 0x1000 != 0,
        .super = meta & 0x10000 != 0,
    };
}

pub fn buttonOf(bit: i32) u32 {
    return switch (bit) {
        1 => 1,
        2 => 3,
        4 => 2,
        else => 0,
    };
}

test "contacts give each new finger a fresh id and reuse no live id" {
    var c: Contacts = .{};
    const first = c.press(0).?;
    const second = c.press(1).?;
    try std.testing.expect(first != second);
    try std.testing.expectEqual(first, c.press(0).?);
    try std.testing.expectEqual(second, c.find(1).?);
    try std.testing.expectEqual(first, c.lift(0).?);
    try std.testing.expectEqual(@as(?u32, null), c.find(0));
    const again = c.press(0).?;
    try std.testing.expect(again != first and again != second);
    try std.testing.expectEqual(@as(?u32, null), c.press(-1));
    var taken: u32 = 0;
    while (c.take()) |_| taken += 1;
    try std.testing.expectEqual(@as(u32, 2), taken);
    try std.testing.expectEqual(@as(?u32, null), c.find(1));
}

test "contacts refuse a finger past the limit" {
    var c: Contacts = .{};
    for (0..contact_limit) |i| _ = c.press(@intCast(i)).?;
    try std.testing.expectEqual(@as(?u32, null), c.press(contact_limit));
}

test "a finger with an even speed gives even steps at each refresh and ends at its last sample" {
    const ms = std.time.ns_per_ms;
    for ([_]u64{ 8, 4, 8 }, [_]u64{ 1, 3, 7 }) |gap, phase| {
        var f: Finger = .{};
        var next = 1000 + phase;
        f.press(.{ .id = 1, .phase = .down, .x = 0, .y = 0, .at_ns = next * ms });
        const start = next;
        var tick: u64 = 1032;
        while (tick < 1200) : (tick += 8) {
            while (next + gap <= tick) {
                next += gap;
                const y: f32 = @floatFromInt(next - start);
                f.put(.{ .id = 1, .phase = .move, .x = 0, .y = y, .at_ns = next * ms });
            }
            const got = f.take(tick * ms, 8 * ms).?;
            const y: f32 = @floatFromInt(tick - 4 - start);
            try std.testing.expectApproxEqAbs(y, got.y, 0.01);
            try std.testing.expectEqual((tick - 4) * ms, got.at_ns.?);
        }
        while (f.held) : (tick += 8) _ = f.take(tick * ms, 8 * ms);
        try std.testing.expectEqual(f.at[1], f.sent);
        f.put(.{ .id = 1, .phase = .move, .x = 0, .y = f.sent[1], .at_ns = tick * ms });
        try std.testing.expectEqual(null, f.take(std.math.maxInt(u64), 8 * ms));
    }
}

test "density converts to a scale against 160 dpi" {
    try std.testing.expectEqual(@as(f32, 1), scaleOf(160));
    try std.testing.expectEqual(@as(f32, 2.75), scaleOf(440));
    try std.testing.expectEqual(@as(f32, 1), scaleOf(0));
    try std.testing.expectEqual(@as(f32, 1), scaleOf(0xffff));
    try std.testing.expectEqual(@as(u32, 393), logical(1080, 2.75));
}

test "a density change from the configuration gives the new scale and width" {
    try std.testing.expectEqual(@as(f32, 2.875), scaleOf(460));
    try std.testing.expectEqual(@as(u32, 287), logical(824, scaleOf(460)));
    try std.testing.expectEqual(@as(u32, 573), logical(824, scaleOf(230)));
}

test "the device characteristics give the device kind, without a tablet trait it is a phone" {
    try std.testing.expectEqual(api.DeviceKind.tablet, deviceOf("tablet"));
    try std.testing.expectEqual(api.DeviceKind.tablet, deviceOf("nosdcard,tablet"));
    try std.testing.expectEqual(api.DeviceKind.phone, deviceOf("default"));
    try std.testing.expectEqual(api.DeviceKind.phone, deviceOf("emulator,tablets"));
    try std.testing.expectEqual(api.DeviceKind.phone, deviceOf(""));
}

test "a hinge angle gives a tablet while open and a phone while closed or folded back" {
    try std.testing.expectEqual(api.DeviceKind.phone, kindOf(.phone, null));
    try std.testing.expectEqual(api.DeviceKind.tablet, kindOf(.tablet, null));
    try std.testing.expectEqual(api.DeviceKind.phone, kindOf(.tablet, 0));
    try std.testing.expectEqual(api.DeviceKind.phone, kindOf(.phone, 29.9));
    try std.testing.expectEqual(api.DeviceKind.tablet, kindOf(.phone, 30));
    try std.testing.expectEqual(api.DeviceKind.tablet, kindOf(.phone, 180));
    try std.testing.expectEqual(api.DeviceKind.tablet, kindOf(.phone, 235));
    try std.testing.expectEqual(api.DeviceKind.phone, kindOf(.phone, 235.1));
    try std.testing.expectEqual(api.DeviceKind.phone, kindOf(.phone, 360));
}

test "content rect becomes logical insets and a keyboard rect" {
    const pixels = [2]u32{ 1080, 2400 };
    const rect = [4]i32{ 0, 110, 1080, 2280 };
    const bar = barOf(rect, pixels);
    try std.testing.expectEqual(@as(i32, 120), bar);
    const calm = place(rect, pixels, 2, bar);
    try std.testing.expectEqual([4]f32{ 55, 0, 60, 0 }, calm.insets);
    try std.testing.expectEqual(@as(f32, 0), calm.keyboard.h);
    const typing = place(.{ 0, 110, 1080, 1480 }, pixels, 2, bar);
    try std.testing.expectEqual([4]f32{ 55, 0, 60, 0 }, typing.insets);
    const keyboard: units.Rect = .{ .x = 0, .y = 740, .w = 540, .h = 400 };
    try std.testing.expectEqual(keyboard, typing.keyboard);
    try std.testing.expectEqual(Placement{}, place(@splat(0), pixels, 2, 0));
}

test "key codes map to keysyms and meta state to modifiers" {
    try std.testing.expectEqual(@as(u32, 'a'), keySymbol(29));
    try std.testing.expectEqual(@as(u32, '9'), keySymbol(16));
    try std.testing.expectEqual(@as(u32, 0xff0d), keySymbol(66));
    try std.testing.expectEqual(@as(u32, 0xff1b), keySymbol(4));
    try std.testing.expectEqual(@as(u32, 0), keySymbol(3));
    try std.testing.expectEqual(api.side_keys[1], keySymbol(125));
    const mods = modifiers(0x1001);
    try std.testing.expect(mods.shift and mods.ctrl and !mods.alt and !mods.super);
    try std.testing.expectEqual(@as(u32, 3), buttonOf(2));
}
