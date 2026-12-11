// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const api = @import("window.zig");

pub const Range = extern struct { location: usize = 0, length: usize = 0 };
pub const not_found: usize = @bitCast(@as(isize, std.math.maxInt(isize)));
pub const empty_range: Range = .{ .location = not_found, .length = 0 };

pub fn firstPoint(text: []const u8) ?u21 {
    if (text.len == 0) return null;
    const length = std.unicode.utf8ByteSequenceLength(text[0]) catch return null;
    if (length > text.len) return null;
    return std.unicode.utf8Decode(text[0..length]) catch null;
}

pub fn printable(text: []const u8) bool {
    const point = firstPoint(text) orelse return false;
    return !(point < 32 or point == 127 or (point >= 0xf700 and point <= 0xf8ff));
}

pub fn symOf(point: u21) u32 {
    const wide: u32 = point;
    const lower = if (wide >= 'A' and wide <= 'Z') wide + 32 else wide;
    return if (lower < 0x100) lower else 0x01000000 | lower;
}

pub fn modifiersOf(flags: usize) api.Modifiers {
    return .{
        .shift = flags & (1 << 17) != 0,
        .ctrl = flags & (1 << 18) != 0,
        .alt = flags & (1 << 19) != 0,
        .super = flags & (1 << 20) != 0,
    };
}

pub fn utf8ToUtf16(text: []const u8, byte_limit: usize) usize {
    const end = @min(byte_limit, text.len);
    var i: usize = 0;
    var units: usize = 0;
    while (i < end) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
            i += 1;
            units += 1;
            continue;
        };
        if (i + len > end) break;
        const cp = std.unicode.utf8Decode(text[i .. i + len]) catch {
            i += 1;
            units += 1;
            continue;
        };
        units += if (cp >= 0x10000) 2 else 1;
        i += len;
    }
    return units;
}

pub fn utf16ToUtf8(text: []const u8, target_units: usize) usize {
    var i: usize = 0;
    var units: usize = 0;
    while (i < text.len and units < target_units) {
        const len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
            i += 1;
            units += 1;
            continue;
        };
        if (i + len > text.len) break;
        const cp = std.unicode.utf8Decode(text[i .. i + len]) catch {
            i += 1;
            units += 1;
            continue;
        };
        const step: usize = if (cp >= 0x10000) 2 else 1;
        if (units + step > target_units) break;
        units += step;
        i += len;
    }
    return i;
}

pub fn selection(ti: api.TextInput) Range {
    const low = utf8ToUtf16(ti.text, @min(ti.cursor, ti.anchor));
    const high = utf8ToUtf16(ti.text, @max(ti.cursor, ti.anchor));
    return .{ .location = low, .length = high -| low };
}

pub fn preedit(marked: []const u8, selected: Range) api.Preedit {
    const anchor: u32 = @intCast(utf16ToUtf8(marked, selected.location));
    const cursor: u32 = @intCast(utf16ToUtf8(marked, selected.location +| selected.length));
    return .{ .text = marked, .cursor = cursor, .anchor = anchor };
}

test "UTF-16 offsets count a pair for each point above the basic plane" {
    const text = "a\u{1F600}\u{4E2D}b";
    try std.testing.expectEqual(@as(usize, 1), utf8ToUtf16(text, 1));
    try std.testing.expectEqual(@as(usize, 3), utf8ToUtf16(text, 5));
    try std.testing.expectEqual(@as(usize, 5), utf8ToUtf16(text, text.len));
    try std.testing.expectEqual(@as(usize, 5), utf16ToUtf8(text, 3));
    try std.testing.expectEqual(@as(usize, 1), utf16ToUtf8(text, 2));
    try std.testing.expectEqual(text.len, utf16ToUtf8(text, 9));
}

test "the selection is low to high in UTF-16 units for a reversed anchor" {
    const ti: api.TextInput = .{
        .text = "\u{4E2D}\u{6587}ab",
        .cursor = 3,
        .anchor = 7,
        .caret = .{},
    };
    const got = selection(ti);
    try std.testing.expectEqual(@as(usize, 1), got.location);
    try std.testing.expectEqual(@as(usize, 2), got.length);
}

test "the preedit gives the marked selection in bytes" {
    const got = preedit("\u{306B}\u{307B}\u{3093}", .{ .location = 1, .length = 2 });
    try std.testing.expectEqual(@as(u32, 3), got.anchor);
    try std.testing.expectEqual(@as(u32, 9), got.cursor);
    const end = preedit("ab", .{ .location = 2, .length = 0 });
    try std.testing.expectEqual(@as(u32, 2), end.cursor);
}

test "control and function key points are not text" {
    try std.testing.expect(printable("a"));
    try std.testing.expect(printable("\u{4E2D}"));
    try std.testing.expect(!printable("\n"));
    try std.testing.expect(!printable("\u{7F}"));
    try std.testing.expect(!printable("\u{F700}"));
    try std.testing.expect(!printable(""));
}

test "a key symbol is the lower case point, wide points carry the Unicode bit" {
    try std.testing.expectEqual(@as(u32, 'a'), symOf('A'));
    try std.testing.expectEqual(@as(u32, '1'), symOf('1'));
    try std.testing.expectEqual(@as(u32, 0x01004E2D), symOf(0x4E2D));
}

test "modifier flags map to the modifier set" {
    const mods = modifiersOf((1 << 17) | (1 << 20));
    try std.testing.expect(mods.shift and mods.super and !mods.ctrl and !mods.alt);
}
