// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Font = struct {
    file: []const u8,
    weight: u16 = 400,
    italic: bool = false,
    index: u32 = 0,
    axis: u16 = 0,
};
pub const Family = struct { name: []const u8, lang: []const u8, first: u32, count: u32 = 0 };
pub const Alias = struct { name: []const u8, to: []const u8, weight: ?u16 };
pub const Named = struct { family: usize, weight: ?u16 = null };

const generic = std.StaticStringMap([]const u8).initComptime(.{
    .{ "system-ui", "sans-serif" },
    .{ "ui-sans-serif", "sans-serif" },
    .{ "ui-serif", "serif" },
    .{ "ui-monospace", "monospace" },
});

pub const Catalog = struct {
    families: std.ArrayList(Family) = .empty,
    fonts: std.ArrayList(Font) = .empty,
    aliases: std.ArrayList(Alias) = .empty,

    pub fn deinit(c: *Catalog, gpa: Allocator) void {
        c.families.deinit(gpa);
        c.fonts.deinit(gpa);
        c.aliases.deinit(gpa);
    }

    pub fn parse(gpa: Allocator, text: []const u8) Allocator.Error!Catalog {
        var c: Catalog = .{};
        errdefer c.deinit(gpa);
        var open: ?usize = null;
        var at: usize = 0;
        while (std.mem.indexOfScalarPos(u8, text, at, '<')) |start| {
            if (std.mem.startsWith(u8, text[start..], "<!--")) {
                const end = std.mem.indexOfPos(u8, text, start, "-->") orelse break;
                at = end + 3;
                continue;
            }
            const close = std.mem.indexOfScalarPos(u8, text, start, '>') orelse break;
            const tag = text[start + 1 .. close];
            at = close + 1;
            if (named(tag, "family")) {
                try c.families.append(gpa, .{
                    .name = attr(tag, "name") orelse "",
                    .lang = attr(tag, "lang") orelse "",
                    .first = @intCast(c.fonts.items.len),
                });
                open = if (std.mem.endsWith(u8, tag, "/")) null else c.families.items.len - 1;
            } else if (named(tag, "/family")) {
                open = null;
            } else if (named(tag, "font")) {
                const family = open orelse continue;
                const end = std.mem.indexOfScalarPos(u8, text, at, '<') orelse text.len;
                const file = std.mem.trim(u8, text[at..end], " \t\r\n");
                if (file.len == 0) continue;
                try c.fonts.append(gpa, .{
                    .file = file,
                    .weight = number(u16, attr(tag, "weight")) orelse 400,
                    .italic = std.mem.eql(u8, attr(tag, "style") orelse "", "italic"),
                    .index = number(u32, attr(tag, "index")) orelse 0,
                });
                c.families.items[family].count += 1;
            } else if (named(tag, "axis") and c.fonts.items.len > 0) {
                if (!std.mem.eql(u8, attr(tag, "tag") orelse "", "wght")) continue;
                const weight = number(u16, attr(tag, "stylevalue")) orelse continue;
                c.fonts.items[c.fonts.items.len - 1].axis = weight;
            } else if (named(tag, "alias")) {
                const name = attr(tag, "name") orelse continue;
                const to = attr(tag, "to") orelse continue;
                const weight = number(u16, attr(tag, "weight"));
                try c.aliases.append(gpa, .{ .name = name, .to = to, .weight = weight });
            }
        }
        return c;
    }

    pub fn find(c: *const Catalog, raw: []const u8) ?Named {
        const name = generic.get(raw) orelse raw;
        for (c.families.items, 0..) |family, index| {
            if (family.count == 0 or family.name.len == 0) continue;
            if (std.ascii.eqlIgnoreCase(family.name, name)) return .{ .family = index };
        }
        for (c.aliases.items) |alias| {
            if (!std.ascii.eqlIgnoreCase(alias.name, name)) continue;
            const target = c.find(alias.to) orelse continue;
            return .{ .family = target.family, .weight = alias.weight orelse target.weight };
        }
        return null;
    }

    pub fn pick(c: *const Catalog, family: usize, weight: u16, italic: bool) ?Font {
        const range = c.families.items[family];
        const target: i32 = if (weight == 0) 400 else weight;
        var best: ?Font = null;
        var best_score: i32 = std.math.maxInt(i32);
        for (c.fonts.items[range.first..][0..range.count]) |font| {
            const slant: i32 = if (font.italic == italic) 0 else 1000;
            const diff = @as(i32, font.weight) - target;
            const score = slant + (if (diff < 0) -diff else diff);
            if (score >= best_score) continue;
            best_score = score;
            best = font;
        }
        return best;
    }

    pub fn fallbacks(c: *const Catalog, tag: []const u8, out: []u32) []u32 {
        var len: usize = 0;
        for ([_]bool{ true, false }) |preferred| {
            for (c.families.items, 0..) |family, index| {
                if (family.name.len != 0 or family.count == 0) continue;
                if (matches(family.lang, tag) != preferred) continue;
                if (len == out.len) return out;
                out[len] = @intCast(index);
                len += 1;
            }
        }
        return out[0..len];
    }
};

pub fn preferredTag(locale: []const u8) []const u8 {
    const end = std.mem.indexOfAny(u8, locale, "-_") orelse locale.len;
    const primary = locale[0..end];
    if (!std.ascii.eqlIgnoreCase(primary, "zh")) return primary;
    for ([_][]const u8{ "Hant", "TW", "HK", "MO" }) |mark| {
        if (std.ascii.findIgnoreCase(locale[end..], mark) != null) return "zh-Hant";
    }
    return "zh-Hans";
}

pub fn matches(lang: []const u8, tag: []const u8) bool {
    if (tag.len == 0) return false;
    var parts = std.mem.tokenizeAny(u8, lang, " ,");
    while (parts.next()) |part| {
        if (std.ascii.eqlIgnoreCase(part, tag)) return true;
    }
    return false;
}

fn named(tag: []const u8, name: []const u8) bool {
    if (!std.mem.startsWith(u8, tag, name)) return false;
    if (tag.len == name.len) return true;
    const next = tag[name.len];
    return next == '/' or std.ascii.isWhitespace(next);
}

fn attr(tag: []const u8, key: []const u8) ?[]const u8 {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, tag, at, key)) |pos| {
        at = pos + key.len;
        if (pos == 0 or !std.ascii.isWhitespace(tag[pos - 1])) continue;
        if (at + 1 >= tag.len or tag[at] != '=' or tag[at + 1] != '"') continue;
        const end = std.mem.indexOfScalarPos(u8, tag, at + 2, '"') orelse return null;
        return tag[at + 2 .. end];
    }
    return null;
}

fn number(comptime T: type, text: ?[]const u8) ?T {
    return std.fmt.parseInt(T, text orelse return null, 10) catch null;
}

const sample =
    \\<?xml version="1.0" encoding="utf-8"?>
    \\<familyset version="23">
    \\    <!-- first family is default <family name="fake"> -->
    \\    <family name="sans-serif">
    \\        <font weight="400" style="normal">Roboto-Regular.ttf
    \\            <axis tag="wght" stylevalue="400" />
    \\        </font>
    \\        <font weight="700" style="normal">Roboto-Bold.ttf</font>
    \\        <font weight="400" style="italic">Roboto-Italic.ttf</font>
    \\    </family>
    \\    <alias name="sans-serif-medium" to="sans-serif" weight="500" />
    \\    <family name="monospace">
    \\        <font weight="400" style="normal">DroidSansMono.ttf</font>
    \\    </family>
    \\    <family lang="und-Zsye">
    \\        <font weight="400" style="normal">NotoColorEmoji.ttf</font>
    \\    </family>
    \\    <family lang="zh-Hans">
    \\        <font weight="400" style="normal" index="2"
    \\              postScriptName="NotoSansCJKjp-Regular">NotoSansCJK-Regular.ttc</font>
    \\    </family>
    \\    <family lang="zh-Hant zh-Bopo">
    \\        <font weight="400" style="normal" index="3">NotoSansCJK-Regular.ttc</font>
    \\    </family>
    \\    <family lang="ja">
    \\        <font weight="400" style="normal" index="0">NotoSansCJK-Regular.ttc</font>
    \\    </family>
    \\    <family lang="ko">
    \\        <font weight="400" style="normal" index="1">NotoSansCJK-Regular.ttc</font>
    \\    </family>
    \\</familyset>
;

test "fonts.xml gives families, fonts, aliases and collection indexes" {
    var c = try Catalog.parse(std.testing.allocator, sample);
    defer c.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 7), c.families.items.len);
    try std.testing.expectEqual(@as(usize, 9), c.fonts.items.len);
    const sans = c.find("sans-serif").?;
    const regular = c.pick(sans.family, 400, false).?;
    try std.testing.expectEqualStrings("Roboto-Regular.ttf", regular.file);
    try std.testing.expectEqual(@as(u16, 400), regular.axis);
    try std.testing.expectEqualStrings("Roboto-Bold.ttf", c.pick(sans.family, 650, false).?.file);
    try std.testing.expectEqualStrings("Roboto-Italic.ttf", c.pick(sans.family, 400, true).?.file);
    const medium = c.find("sans-serif-medium").?;
    try std.testing.expectEqual(sans.family, medium.family);
    try std.testing.expectEqual(@as(?u16, 500), medium.weight);
    try std.testing.expectEqual(sans.family, c.find("system-ui").?.family);
    try std.testing.expectEqual(@as(?Named, null), c.find("fake"));
    const ja = c.families.items[5];
    try std.testing.expectEqual(@as(u32, 0), c.fonts.items[ja.first].index);
    try std.testing.expectEqual(@as(u32, 2), c.fonts.items[c.families.items[3].first].index);
}

test "fallback order puts the families of the locale first" {
    var c = try Catalog.parse(std.testing.allocator, sample);
    defer c.deinit(std.testing.allocator);
    var buffer: [8]u32 = undefined;
    try std.testing.expectEqualSlices(u32, &.{ 2, 3, 4, 5, 6 }, c.fallbacks("", &buffer));
    const ja_order = c.fallbacks(preferredTag("ja-JP"), &buffer);
    try std.testing.expectEqualSlices(u32, &.{ 5, 2, 3, 4, 6 }, ja_order);
    const hant = preferredTag("zh-TW");
    try std.testing.expectEqualStrings("zh-Hant", hant);
    try std.testing.expectEqualSlices(u32, &.{ 4, 2, 3, 5, 6 }, c.fallbacks(hant, &buffer));
    try std.testing.expectEqualStrings("zh-Hans", preferredTag("zh-CN"));
    try std.testing.expectEqualStrings("ko", preferredTag("ko_KR"));
    try std.testing.expectEqual(@as(usize, 2), c.fallbacks("ko", buffer[0..2]).len);
}