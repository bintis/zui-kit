// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const api = @import("window.zig");
const units = @import("../units.zig");
const values = @import("values");
const apple_text = @import("apple_text.zig");
const Allocator = std.mem.Allocator;

pub const Op = union(enum) {
    text: [2]u32,
    preedit: [2]u32,
    delete: [2]u32,
};

pub const Edit = union(enum) {
    compose,
    commit,
    finish,
    delete: [2]u32,
    region: [2]u32,
};

pub const Parts = struct { before: []const u8, selected: []const u8, after: []const u8 };

pub const Error = std.unicode.Utf16LeToUtf8AllocError || error{InvalidUtf8};

pub const Field = struct {
    text: std.ArrayList(u8) = .empty,
    cursor: u32 = 0,
    anchor: u32 = 0,
    kind: values.InputKind = .text,
    active: bool = false,
    composing: std.ArrayList(u16) = .empty,
    incoming: std.ArrayList(u16) = .empty,
    view: std.ArrayList(u16) = .empty,
    ops: std.ArrayList(Op) = .empty,
    bytes: std.ArrayList(u8) = .empty,

    pub fn deinit(f: *Field, gpa: Allocator) void {
        f.text.deinit(gpa);
        f.composing.deinit(gpa);
        f.incoming.deinit(gpa);
        f.view.deinit(gpa);
        f.ops.deinit(gpa);
        f.bytes.deinit(gpa);
        f.* = .{};
    }

    pub fn publish(f: *Field, gpa: Allocator, state: ?api.TextInput) Allocator.Error!bool {
        const next = state orelse {
            const was = f.active;
            f.active = false;
            f.composing.clearRetainingCapacity();
            return was;
        };
        if (f.active and f.ops.items.len != 0) return false;
        if (f.active and f.kind == next.kind and f.cursor == next.cursor and
            f.anchor == next.anchor and std.mem.eql(u8, f.text.items, next.text)) return false;
        if (!f.active or f.kind != next.kind) f.composing.clearRetainingCapacity();
        try f.text.replaceRange(gpa, 0, f.text.items.len, next.text);
        const len: u32 = @intCast(f.text.items.len);
        f.active = true;
        f.kind = next.kind;
        f.cursor = @min(next.cursor, len);
        f.anchor = @min(next.anchor, len);
        return true;
    }

    pub fn apply(f: *Field, gpa: Allocator, edit: Edit) Error!void {
        switch (edit) {
            .compose => {
                std.mem.swap(std.ArrayList(u16), &f.incoming, &f.composing);
                try f.push(gpa, .preedit, f.composing.items);
            },
            .commit => {
                if (f.composing.items.len != 0) try f.push(gpa, .preedit, &.{});
                f.composing.clearRetainingCapacity();
                try f.place(gpa, f.incoming.items);
            },
            .finish => {
                if (f.composing.items.len == 0) return;
                try f.push(gpa, .preedit, &.{});
                std.mem.swap(std.ArrayList(u16), &f.incoming, &f.composing);
                f.composing.clearRetainingCapacity();
                try f.place(gpa, f.incoming.items);
            },
            .delete => |around| try f.delete(gpa, around),
            .region => |range| try f.region(gpa, range),
        }
    }

    pub fn parts(f: *const Field) Parts {
        const lo = @min(f.cursor, f.anchor);
        const hi = @max(f.cursor, f.anchor);
        const text = f.text.items;
        return .{
            .before = text[0..lo],
            .selected = if (f.composing.items.len == 0) text[lo..hi] else "",
            .after = text[hi..],
        };
    }

    fn push(
        f: *Field,
        gpa: Allocator,
        comptime tag: std.meta.Tag(Op),
        text: []const u16,
    ) Error!void {
        const start: u32 = @intCast(f.bytes.items.len);
        try std.unicode.utf16LeToUtf8ArrayList(gpa, &f.bytes, text);
        const range = [2]u32{ start, @intCast(f.bytes.items.len) };
        try f.ops.append(gpa, @unionInit(Op, @tagName(tag), range));
    }

    fn place(f: *Field, gpa: Allocator, text: []const u16) Error!void {
        const start: u32 = @intCast(f.bytes.items.len);
        if (text.len != 0) try f.push(gpa, .text, text);
        const lo = @min(f.cursor, f.anchor);
        const hi = @max(f.cursor, f.anchor);
        const added = f.bytes.items[start..];
        try f.text.replaceRange(gpa, lo, hi - lo, added);
        f.cursor = lo + @as(u32, @intCast(added.len));
        f.anchor = f.cursor;
    }

    fn delete(f: *Field, gpa: Allocator, around: [2]u32) Error!void {
        const text = f.text.items;
        const caret = apple_text.utf8ToUtf16(text, f.cursor);
        const start: u32 = @intCast(apple_text.utf16ToUtf8(text, caret -| around[0]));
        const end: u32 = @intCast(apple_text.utf16ToUtf8(text, caret + around[1]));
        if (start == f.cursor and end == f.cursor) return;
        try f.ops.append(gpa, .{ .delete = .{ f.cursor - start, end - f.cursor } });
        try f.text.replaceRange(gpa, start, end - start, &.{});
        f.cursor = start;
        f.anchor = start;
    }

    fn region(f: *Field, gpa: Allocator, range: [2]u32) Error!void {
        try f.apply(gpa, .finish);
        const text = f.text.items;
        const start: u32 = @intCast(apple_text.utf16ToUtf8(text, @min(range[0], range[1])));
        const end: u32 = @intCast(apple_text.utf16ToUtf8(text, @max(range[0], range[1])));
        if (start == end or f.cursor != f.anchor or f.cursor < start or f.cursor > end) return;
        f.composing.clearRetainingCapacity();
        try std.unicode.utf8ToUtf16LeArrayList(gpa, &f.composing, text[start..end]);
        try f.ops.append(gpa, .{ .delete = .{ f.cursor - start, end - f.cursor } });
        try f.text.replaceRange(gpa, start, end - start, &.{});
        f.cursor = start;
        f.anchor = start;
        try f.push(gpa, .preedit, f.composing.items);
    }
};

pub fn inputType(kind: values.InputKind) i32 {
    return switch (kind) {
        .text, .search => 1,
        .number => 2,
        .url => 17,
    };
}

pub fn imeAction(kind: values.InputKind) i32 {
    return switch (kind) {
        .text, .number => 0,
        .search => 3,
        .url => 2,
    };
}

pub fn keyboardFrame(pixels: [2]u32, bottom: i32, scale: f32) units.Rect {
    if (bottom <= 0 or scale <= 0) return .{};
    const height: f32 = @floatFromInt(pixels[1]);
    const lifted = @min(@as(f32, @floatFromInt(bottom)), height);
    return .{
        .x = 0,
        .y = (height - lifted) / scale,
        .w = @as(f32, @floatFromInt(pixels[0])) / scale,
        .h = lifted / scale,
    };
}

fn field(text: []const u8, cursor: u32, anchor: u32) !Field {
    var f: Field = .{};
    _ = try f.publish(std.testing.allocator, .{
        .text = text,
        .cursor = cursor,
        .anchor = anchor,
        .caret = .{},
    });
    return f;
}

fn incoming(f: *Field, text: []const u8) !void {
    f.incoming.clearRetainingCapacity();
    try std.unicode.utf8ToUtf16LeArrayList(std.testing.allocator, &f.incoming, text);
}

fn opText(f: *const Field, index: usize) []const u8 {
    const range = switch (f.ops.items[index]) {
        .text, .preedit => |r| r,
        .delete => unreachable,
    };
    return f.bytes.items[range[0]..range[1]];
}

test "a composition shows a preedit and a commit replaces it with text" {
    const gpa = std.testing.allocator;
    var f = try field("ab", 1, 1);
    defer f.deinit(gpa);
    try incoming(&f, "\u{4F60}");
    try f.apply(gpa, .compose);
    try std.testing.expectEqualStrings("\u{4F60}", opText(&f, 0));
    try std.testing.expectEqual(@as(usize, 1), f.composing.items.len);
    try std.testing.expectEqualStrings("", f.parts().selected);
    try incoming(&f, "\u{4F60}\u{597D}");
    try f.apply(gpa, .commit);
    try std.testing.expectEqual(@as(usize, 3), f.ops.items.len);
    try std.testing.expectEqualStrings("", opText(&f, 1));
    try std.testing.expectEqualStrings("\u{4F60}\u{597D}", opText(&f, 2));
    try std.testing.expectEqualStrings("a\u{4F60}\u{597D}b", f.text.items);
    try std.testing.expectEqual(@as(u32, 7), f.cursor);
    try std.testing.expectEqual(@as(usize, 0), f.composing.items.len);
}

test "finish commits the composing text and clears the preedit" {
    const gpa = std.testing.allocator;
    var f = try field("", 0, 0);
    defer f.deinit(gpa);
    try incoming(&f, "ni");
    try f.apply(gpa, .compose);
    try f.apply(gpa, .finish);
    try std.testing.expectEqual(@as(usize, 3), f.ops.items.len);
    try std.testing.expectEqualStrings("", opText(&f, 1));
    try std.testing.expectEqualStrings("ni", opText(&f, 2));
    try std.testing.expectEqualStrings("ni", f.text.items);
    try f.apply(gpa, .finish);
    try std.testing.expectEqual(@as(usize, 3), f.ops.items.len);
}

test "delete around the cursor counts UTF-16 units and gives bytes" {
    const gpa = std.testing.allocator;
    var f = try field("a\u{1F600}\u{4E2D}b", 5, 5);
    defer f.deinit(gpa);
    try f.apply(gpa, .{ .delete = .{ 2, 1 } });
    try std.testing.expectEqual(Op{ .delete = .{ 4, 3 } }, f.ops.items[0]);
    try std.testing.expectEqualStrings("ab", f.text.items);
    try std.testing.expectEqual(@as(u32, 1), f.cursor);
    try f.apply(gpa, .{ .delete = .{ 0, 0 } });
    try std.testing.expectEqual(@as(usize, 1), f.ops.items.len);
    try f.apply(gpa, .{ .delete = .{ 9, 9 } });
    try std.testing.expectEqual(Op{ .delete = .{ 1, 1 } }, f.ops.items[1]);
    try std.testing.expectEqualStrings("", f.text.items);
}

test "a composing region around the cursor becomes a preedit" {
    const gpa = std.testing.allocator;
    var f = try field("say hello", 9, 9);
    defer f.deinit(gpa);
    try f.apply(gpa, .{ .region = .{ 9, 4 } });
    try std.testing.expectEqual(Op{ .delete = .{ 5, 0 } }, f.ops.items[0]);
    try std.testing.expectEqualStrings("hello", opText(&f, 1));
    try std.testing.expectEqualStrings("say ", f.text.items);
    try std.testing.expectEqual(@as(usize, 5), f.composing.items.len);
    var g = try field("say hello", 2, 2);
    defer g.deinit(gpa);
    try g.apply(gpa, .{ .region = .{ 4, 9 } });
    try std.testing.expectEqual(@as(usize, 0), g.ops.items.len);
}

test "snapshot answers split the text at the selection" {
    const gpa = std.testing.allocator;
    var f = try field("one two", 7, 4);
    defer f.deinit(gpa);
    const got = f.parts();
    try std.testing.expectEqualStrings("one ", got.before);
    try std.testing.expectEqualStrings("two", got.selected);
    try std.testing.expectEqualStrings("", got.after);
    try incoming(&f, "x");
    try f.apply(gpa, .compose);
    try std.testing.expectEqualStrings("", f.parts().selected);
}

test "publish skips stale text while edits wait and reports changes" {
    const gpa = std.testing.allocator;
    var f = try field("ab", 2, 2);
    defer f.deinit(gpa);
    const same: api.TextInput = .{ .text = "ab", .cursor = 2, .anchor = 2, .caret = .{} };
    try std.testing.expect(!try f.publish(gpa, same));
    try incoming(&f, "c");
    try f.apply(gpa, .commit);
    try std.testing.expect(!try f.publish(gpa, same));
    try std.testing.expectEqualStrings("abc", f.text.items);
    f.ops.clearRetainingCapacity();
    const next: api.TextInput = .{ .text = "abc", .cursor = 3, .anchor = 3, .caret = .{} };
    try std.testing.expect(!try f.publish(gpa, next));
    try std.testing.expect(try f.publish(gpa, null));
    try std.testing.expect(!f.active);
    try std.testing.expect(!try f.publish(gpa, null));
}

test "the IME inset becomes the keyboard frame in logical units" {
    const shown = keyboardFrame(.{ 1080, 2400 }, 900, 2.75);
    try std.testing.expectEqual(@as(f32, 1500.0 / 2.75), shown.y);
    try std.testing.expectEqual(@as(f32, 1080.0 / 2.75), shown.w);
    try std.testing.expectEqual(@as(f32, 900.0 / 2.75), shown.h);
    try std.testing.expectEqual(units.Rect{}, keyboardFrame(.{ 1080, 2400 }, 0, 2.75));
    try std.testing.expectEqual(@as(f32, 2400.0 / 2.0), keyboardFrame(.{ 1080, 2400 }, 9000, 2).h);
}

test "the input kind selects the Android input type and editor action" {
    try std.testing.expectEqual(@as(i32, 1), inputType(.text));
    try std.testing.expectEqual(@as(i32, 2), inputType(.number));
    try std.testing.expectEqual(@as(i32, 17), inputType(.url));
    try std.testing.expectEqual(@as(i32, 3), imeAction(.search));
    try std.testing.expectEqual(@as(i32, 0), imeAction(.text));
}
