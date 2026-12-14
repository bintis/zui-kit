// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const values = @import("values");
const units = @import("../units.zig");
const apple_text = @import("apple_text.zig");

pub const EdgeInsets = extern struct { top: f64, left: f64, bottom: f64, right: f64 };

pub const Contacts = struct {
    keys: [capacity]usize = @splat(0),
    ids: [capacity]u32 = @splat(0),
    last: u32 = 0,

    const capacity = 16;

    pub fn begin(c: *Contacts, key: usize) ?u32 {
        if (c.find(key)) |id| return id;
        const slot = std.mem.indexOfScalar(usize, &c.keys, 0) orelse return null;
        c.last +%= 1;
        c.keys[slot] = key;
        c.ids[slot] = c.last;
        return c.last;
    }

    pub fn find(c: *const Contacts, key: usize) ?u32 {
        const slot = std.mem.indexOfScalar(usize, &c.keys, key) orelse return null;
        return c.ids[slot];
    }

    pub fn sweep(c: *Contacts, live: []const usize) ?u32 {
        for (&c.keys, c.ids) |*key, id| {
            if (key.* == 0 or std.mem.indexOfScalar(usize, live, key.*) != null) continue;
            key.* = 0;
            return id;
        }
        return null;
    }

    pub fn end(c: *Contacts, key: usize) ?u32 {
        const slot = std.mem.indexOfScalar(usize, &c.keys, key) orelse return null;
        c.keys[slot] = 0;
        return c.ids[slot];
    }
};

pub fn insets(edges: EdgeInsets) [4]f32 {
    const top: f32 = @floatCast(edges.top);
    const right: f32 = @floatCast(edges.right);
    const bottom: f32 = @floatCast(edges.bottom);
    return .{ top, right, bottom, @floatCast(edges.left) };
}

pub fn keyboardArea(frame: units.Rect, bounds: units.Rect) units.Rect {
    const area = frame.overlap(bounds);
    return if (area.w > 0 and area.h > 0) area else .{};
}

pub const Plan = struct { delete: [2]u32, gap: [2]usize, gap_first: bool };

pub fn replacement(cursor: usize, from: usize, to: usize) Plan {
    if (to <= cursor) {
        const back: [2]u32 = .{ @intCast(cursor - from), 0 };
        return .{ .delete = back, .gap = .{ to, cursor }, .gap_first = false };
    }
    if (from >= cursor) {
        const ahead: [2]u32 = .{ 0, @intCast(to - cursor) };
        return .{ .delete = ahead, .gap = .{ cursor, from }, .gap_first = true };
    }
    const delete: [2]u32 = .{ @intCast(cursor - from), @intCast(to - cursor) };
    return .{ .delete = delete, .gap = .{ cursor, cursor }, .gap_first = false };
}

pub fn step(at: usize, direction: isize, offset: isize, length: usize) ?usize {
    const sign: isize = if (direction == 3 or direction == 4) -1 else 1;
    const target = @as(isize, @intCast(at)) + sign * offset;
    if (target < 0 or target > @as(isize, @intCast(length))) return null;
    return @intCast(target);
}

pub fn pack(from: usize, to: usize) usize {
    const most: usize = std.math.maxInt(u32);
    const low: usize = @min(from, most);
    const high: usize = @min(to, most);
    return low | (high << 32);
}

pub fn unpack(value: usize) [2]usize {
    return .{ value & std.math.maxInt(u32), value >> 32 };
}

pub fn named(usage: u32) u32 {
    return switch (usage) {
        40 => 0xff0d,
        41 => 0xff1b,
        42 => 0xff08,
        43 => 0xff09,
        44 => 0x20,
        58...69 => 0xffbe + (usage - 58),
        73 => 0xff63,
        74 => 0xff50,
        75 => 0xff55,
        76 => 0xffff,
        77 => 0xff57,
        78 => 0xff56,
        79 => 0xff53,
        80 => 0xff51,
        81 => 0xff54,
        82 => 0xff52,
        88 => 0xff8d,
        else => 0,
    };
}

pub fn keySym(usage: u32, bare: []const u8) u32 {
    if (usage >= 224 and usage <= 231) return 0;
    const sym = named(usage);
    if (sym != 0) return sym;
    return apple_text.symOf(apple_text.firstPoint(bare) orelse return 0);
}

pub fn keyboardType(kind: values.InputKind) isize {
    return switch (kind) {
        .text => 0,
        .search => 10,
        .number => 2,
        .url => 3,
    };
}

pub fn returnKeyType(kind: values.InputKind) isize {
    return if (kind == .search) 6 else 0;
}

test "a contact keeps one id from down to up and a new contact gets a new id" {
    var contacts: Contacts = .{};
    const first = contacts.begin(0x1000).?;
    const second = contacts.begin(0x2000).?;
    try std.testing.expect(first != second);
    try std.testing.expectEqual(first, contacts.find(0x1000).?);
    try std.testing.expectEqual(first, contacts.end(0x1000).?);
    try std.testing.expectEqual(@as(?u32, null), contacts.find(0x1000));
    const third = contacts.begin(0x1000).?;
    try std.testing.expect(third != first and third != second);
    try std.testing.expectEqual(second, contacts.end(0x2000).?);
    try std.testing.expectEqual(@as(?u32, null), contacts.end(0x2000));
}

test "a full contact table refuses the next contact" {
    var contacts: Contacts = .{};
    for (1..Contacts.capacity + 1) |key| _ = contacts.begin(key).?;
    try std.testing.expectEqual(@as(?u32, null), contacts.begin(0x9999));
}

test "a sweep ends the touches that left the event and a new touch gets a slot" {
    var contacts: Contacts = .{};
    for (1..Contacts.capacity + 1) |key| _ = contacts.begin(key).?;
    const kept = contacts.find(3).?;
    var swept: usize = 0;
    while (contacts.sweep(&.{ 3, 0x9999 })) |_| swept += 1;
    try std.testing.expectEqual(Contacts.capacity - 1, swept);
    try std.testing.expectEqual(kept, contacts.find(3).?);
    try std.testing.expect(contacts.begin(0x9999) != null);
}

test "edge insets go to top, right, bottom, left" {
    const got = insets(.{ .top = 47, .left = 1, .bottom = 34, .right = 2 });
    try std.testing.expectEqual([4]f32{ 47, 2, 34, 1 }, got);
}

test "the keyboard area is the part of the frame on the view, zero when it is off" {
    const bounds: units.Rect = .{ .w = 390, .h = 844 };
    const shown = keyboardArea(.{ .y = 508, .w = 390, .h = 336 }, bounds);
    try std.testing.expectEqual(units.Rect{ .y = 508, .w = 390, .h = 336 }, shown);
    const gone = keyboardArea(.{ .y = 844, .w = 390, .h = 336 }, bounds);
    try std.testing.expectEqual(units.Rect{}, gone);
}

test "a replacement before the caret deletes to the caret and types the gap again" {
    const back = replacement(4, 0, 3);
    try std.testing.expectEqual([2]u32{ 4, 0 }, back.delete);
    try std.testing.expectEqual([2]usize{ 3, 4 }, back.gap);
    try std.testing.expect(!back.gap_first);
    const around = replacement(4, 2, 6);
    try std.testing.expectEqual([2]u32{ 2, 2 }, around.delete);
    try std.testing.expectEqual(around.gap[0], around.gap[1]);
    const ahead = replacement(1, 3, 5);
    try std.testing.expectEqual([2]u32{ 0, 4 }, ahead.delete);
    try std.testing.expectEqual([2]usize{ 1, 3 }, ahead.gap);
    try std.testing.expect(ahead.gap_first);
}

test "a position step stays inside the document" {
    try std.testing.expectEqual(@as(?usize, 5), step(3, 2, 2, 8));
    try std.testing.expectEqual(@as(?usize, 1), step(3, 3, 2, 8));
    try std.testing.expectEqual(@as(?usize, null), step(1, 4, 2, 8));
    try std.testing.expectEqual(@as(?usize, null), step(7, 5, 2, 8));
}

test "a text range packs both ends in one word" {
    try std.testing.expectEqual([2]usize{ 7, 12 }, unpack(pack(7, 12)));
    try std.testing.expectEqual([2]usize{ 0, 0 }, unpack(pack(0, 0)));
}

test "keyboard usages give the key symbols of the other backends" {
    try std.testing.expectEqual(@as(u32, 0xff0d), keySym(40, "\r"));
    try std.testing.expectEqual(@as(u32, 0xff08), keySym(42, ""));
    try std.testing.expectEqual(@as(u32, 0xffbe), keySym(58, ""));
    try std.testing.expectEqual(@as(u32, 0xffc9), keySym(69, ""));
    try std.testing.expectEqual(@as(u32, 0xff52), keySym(82, ""));
    try std.testing.expectEqual(@as(u32, 'a'), keySym(4, "A"));
    try std.testing.expectEqual(@as(u32, 0), keySym(225, ""));
}

test "the input kind selects the keyboard and the return key" {
    try std.testing.expectEqual(@as(isize, 10), keyboardType(.search));
    try std.testing.expectEqual(@as(isize, 3), keyboardType(.url));
    try std.testing.expectEqual(@as(isize, 6), returnKeyType(.search));
    try std.testing.expectEqual(@as(isize, 0), returnKeyType(.text));
}
