// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const hash = std.hash.Wyhash.hash;
const units = @import("../units.zig");
const c = @import("text_c");
const paint = @import("../paint/paint.zig");
const features = @import("../features.zig");
const text = @import("text.zig");
const stacks = @import("../tokens.zig").font;
const Fonts = @import("fonts.zig").Fonts;
const Atlas = @import("atlas.zig").Atlas;
const Layout = lines.Layout;
const lines = @import("lines.zig");
const shape = @import("shape.zig");

const Allocator = std.mem.Allocator;
const Style = text.Style;
const Rect = text.Rect;
const Held = std.HashMapUnmanaged(u64, *Layout, units.Hashed, 80);
const Fitted = struct { *Layout, ?lines.Cut };
const kept_turns = 4;
const foreseen_most_ns = std.time.ns_per_s;
const ahead_most = 32;
const cold_ns = 20 * std.time.ns_per_us;
const slow_ns = std.time.ns_per_ms;

pub const Text = struct {
    gpa: Allocator,
    fonts: Fonts,
    atlas: Atlas,
    layouts: Held = .empty,
    shapes: Held = .empty,
    scratch: std.heap.ArenaAllocator,
    buffer: *c.hb_buffer_t,
    painter: *paint.Painter,
    turn: u16 = 1,
    shaped: u16 = 0,
    foreseen: ?u16 = null,
    foreseen_ns: u64 = 0,
    ahead: bool = false,
    calm: bool = false,
    revision: u32 = 0,
    pub const shaped_most = 96;

    pub fn open(gpa: Allocator, painter: *paint.Painter) text.Error!*Text {
        const t = try gpa.create(Text);
        errdefer gpa.destroy(t);
        t.* = .{
            .gpa = gpa,
            .fonts = try Fonts.init(gpa),
            .atlas = .{ .gpa = gpa, .painter = painter, .fonts = &t.fonts },
            .scratch = .init(units.pages),
            .buffer = c.hb_buffer_create() orelse return error.Unavailable,
            .painter = painter,
        };
        return t;
    }

    pub fn close(t: *Text) void {
        if (t.atlas.jobs) |q| q.glyphs.close(q.gpa);
        t.clear();
        t.layouts.deinit(t.gpa);
        t.shapes.deinit(t.gpa);
        t.atlas.deinit();
        t.fonts.deinit();
        t.scratch.deinit();
        c.hb_buffer_destroy(t.buffer);
        t.gpa.destroy(t);
    }

    fn clear(t: *Text) void {
        t.revision +%= 1;
        for ([_]*Held{ &t.layouts, &t.shapes }) |map| {
            var it = map.valueIterator();
            while (it.next()) |l| l.*.destroy(t.gpa);
            map.clearRetainingCapacity();
        }
    }

    pub fn setFonts(t: *Text, family: []const u8) !bool {
        const f = &t.fonts;
        if (std.mem.eql(u8, family, f.family)) return false;
        var skin: std.heap.ArenaAllocator = .init(t.gpa);
        errdefer skin.deinit();
        const a = skin.allocator();
        const own = try a.dupe(u8, family);
        const head: stacks.Families =
            if (own.len == 0) &.{} else try a.dupe([]const u8, &.{own});
        const ui = try std.mem.concat(a, []const u8, &.{ head, stacks.ui });
        const jp = try std.mem.concat(a, []const u8, &.{ head, stacks.jp });
        if (f.ring) |r| r.search.cancel();
        f.skin.deinit();
        f.skin = skin;
        f.family = own;
        f.ui = ui;
        f.jp = jp;
        f.dropChains();
        if (f.framing) f.warm();
        t.clear();
        return true;
    }

    pub fn trimLayouts(t: *Text, most: usize) void {
        t.shaped = 0;
        const soon = if (t.foreseen) |at| t.turn -% at <= kept_turns else false;
        if (t.atlas.jobs) |q| if (soon) {
            q.glyphs.since = q.glyphs.head;
        } else q.glyphs.sweep(q.gpa, true);
        for (t.atlas.pages.items) |*page| page.used = false;
        t.atlas.torn = false;
        const cap = if (soon) 2 * most else most;
        if (t.layouts.count() <= cap) return;
        const age = if (most == 0) 0 else t.lasting(cap * 3 / 4);
        for ([_]*Held{ &t.layouts, &t.shapes }) |map| {
            const before = map.count();
            var it = map.iterator();
            while (it.next()) |entry| if (t.turn -% entry.value_ptr.*.seen > age) {
                if (entry.value_ptr.*.seen == t.foreseen) {
                    if (entry.value_ptr.*.source) |s| if (t.turn -% s.seen > age) {
                        s.seen = entry.value_ptr.*.seen;
                    };
                    continue;
                }
                entry.value_ptr.*.destroy(t.gpa);
                map.removeByPtr(entry.key_ptr);
            };
            if (map.count() != before) units.rehash(map);
        }
    }

    fn lasting(t: *const Text, room: usize) u16 {
        var ages: [64]usize = @splat(0);
        var held = t.layouts.valueIterator();
        while (held.next()) |l| ages[@min(t.turn -% l.*.seen, ages.len - 1)] += 1;
        var sum: usize = 0;
        var age: u16 = 0;
        while (age < ages.len - 1) : (age += 1) {
            sum += ages[age];
            if (sum > room) break;
        }
        return @max(age, kept_turns + 1) - 1;
    }

    pub fn trim(t: *Text, hidden: bool) void {
        const loaded = t.fonts.makeWanted();
        t.revision +%= @intFromBool(loaded);
        const age_ns = units.clock(.MONOTONIC) -| t.foreseen_ns;
        const fresh = t.foreseen != null and age_ns < foreseen_most_ns;
        const keep = fresh and !hidden and !loaded;
        if (!keep) t.foreseen = null;
        for ([_]*Held{ &t.layouts, &t.shapes }) |map| {
            var held = map.valueIterator();
            while (held.next()) |l| {
                if (loaded and l.*.early) l.*.seen = t.turn -% 1;
                if (hidden) t.gpa.free(l.*.slots);
                if (hidden) l.*.slots = &.{};
            }
        }
        t.trimLayouts(0);
        t.atlas.rest(keep);
        _ = t.fonts.closeIdle();
        t.atlas.pixels.clearAndFree(t.gpa);
        t.atlas.outline.deinit(t.gpa);
        t.fonts.readLetters();
        t.fonts.release();
        _ = t.scratch.reset(.free_all);
    }

    pub fn answered(t: *Text) bool {
        if (!t.fonts.answered()) return false;
        t.revision +%= 1;
        for ([_]*Held{ &t.layouts, &t.shapes }) |map| {
            var it = map.iterator();
            while (it.next()) |entry| if (entry.value_ptr.*.early) {
                entry.value_ptr.*.destroy(t.gpa);
                map.removeByPtr(entry.key_ptr);
            };
        }
        return true;
    }

    pub fn registerFontBytes(t: *Text, bytes: []const u8) !void {
        try t.fonts.registerFontBytes(bytes);
        if (t.fonts.framing) t.fonts.warm();
        t.clear();
    }

    pub fn registerFontFile(t: *Text, path: []const u8) !void {
        try t.fonts.registerFontFile(path);
        if (t.fonts.framing) t.fonts.warm();
        t.clear();
    }

    pub fn styleKey(bytes: []const u8, style: *const Style) u64 {
        var base = hash(0, bytes);
        const sizes = [_]f32{ style.size, style.line_height, style.letter_spacing };
        base = hash(base, std.mem.asBytes(&sizes));
        const direction: u16 = if (style.direction) |d| @backingInt(d) + 1 else 0;
        const settings = [_]u16{
            style.weight,
            @intFromBool(style.italic),
            @backingInt(style.alignment),
            @intFromBool(style.wrap),
            style.lines,
            @backingInt(style.writing_mode),
            direction,
        };
        base = hash(base, std.mem.asBytes(&settings));
        for (style.families) |name| base = hash(base, name);
        for (style.features) |feat| {
            const pair = [_]u32{ shape.packTag(feat.tag), feat.value };
            base = hash(base, std.mem.asBytes(&pair));
        }
        return hash(base, style.language);
    }

    fn looseKey(base: u64) u64 {
        return (base ^ @as(u32, @bitCast(std.math.inf(f32)))) *% 0x9E3779B97F4A7C15;
    }

    pub fn touch(t: *Text, base: u64) void {
        t.see(t.layouts.get(looseKey(base)) orelse return);
    }

    fn see(t: *const Text, held: *Layout) void {
        if (@as(i16, @bitCast(t.turn -% held.seen)) > 0) held.seen = t.turn;
        if (held.source) |s| t.see(s);
    }

    fn layout(t: *Text, bytes: []const u8, limit: f32, block: f32, style: *const Style) ?*Layout {
        return t.laid(styleKey(bytes, style), bytes, limit, block, style);
    }

    fn laid(
        t: *Text,
        base: u64,
        bytes: []const u8,
        limit: f32,
        block: f32,
        style: *const Style,
    ) ?*Layout {
        if (!(style.size > 0)) return null;
        const loose = looseKey(base);
        const start = style.alignment == .start;
        const flat = style.writing_mode == .horizontal;
        const near = if (start or !style.wrap) t.layouts.get(loose) else null;
        const roomy = block == 0 or !style.wrap;
        if (near) |held| if (start) {
            const along = if (flat or style.wrap) held.width else held.height;
            if (along <= limit + 0.0625 and (roomy or held.height <= block)) {
                t.see(held);
                return held;
            }
        };
        const free = (base ^ @as(u32, @bitCast(limit))) *% 0x9E3779B97F4A7C15;
        const key = (free ^ @as(u32, @bitCast(block))) *% 0xC2B2AE3D27D4EB4F;
        for ([_]u64{ free, key }) |at| if (t.layouts.get(at)) |held| {
            if (at != key and !roomy and held.height > block) continue;
            t.see(held);
            return held;
        };
        const was = units.meter.enter(.shape);
        const use: units.ThreadUse = .now();
        const opened = t.fonts.opened;
        const from_ns = units.clock(.MONOTONIC);
        var shape_ns: u64 = 0;
        defer {
            const took_ns = units.clock(.MONOTONIC) -| from_ns;
            paint.Painter.work[11] += took_ns;
            paint.Painter.work[14] += shape_ns;
            if (took_ns >= cold_ns) t.tellCold(use, opened, .{ took_ns, shape_ns }, bytes.len);
            _ = units.meter.enter(was);
        }
        if (near == null) units.note("miss_new") else units.note("miss_limit");
        _ = t.scratch.reset(.retain_capacity);
        const arena = t.scratch.allocator();
        const source = t.shapes.get(base) orelse fresh: {
            const most: u16 = if (t.calm) shaped_most else ahead_most;
            if (t.ahead and t.shaped >= most) {
                t.shaped = shaped_most + 1;
                t.atlas.torn = true;
                return null;
            }
            units.note("shapes");
            paint.Painter.work[1] += 1;
            if (!std.unicode.utf8ValidateSlice(bytes)) return null;
            t.fonts.lost = false;
            const shaped = shape.shape(&t.fonts, t.buffer, arena, bytes, style) catch return null;
            shape_ns = units.clock(.MONOTONIC) -| from_ns;
            const paragraph = shaped orelse return null;
            const kept = lines.keep(t.gpa, &paragraph) catch return null;
            kept.early = t.fonts.wanted_n != 0 or t.fonts.lost;
            kept.seen = t.turn;
            t.shaped = @max(t.shaped, @min(t.shaped + 1, shaped_most));
            t.shapes.put(t.gpa, base, kept) catch {
                kept.destroy(t.gpa);
                return null;
            };
            break :fresh kept;
        };
        t.see(source);
        const kept_runs = &source.paragraph.?;
        const building = lines.build(t.gpa, arena, kept_runs, bytes, style, limit, block);
        const built = building catch return null;
        built.seen = t.turn;
        built.early = t.fonts.wanted_n != 0 or source.early;
        built.source = source;
        const full = start and !style.wrap and !built.cut and near == null;
        const bounded = if (roomy or built.height <= block) free else key;
        t.layouts.put(t.gpa, if (full) loose else bounded, built) catch {
            built.destroy(t.gpa);
            return null;
        };
        return built;
    }

    fn tellCold(
        t: *const Text,
        before: units.ThreadUse,
        opened: [3]u64,
        took: [2]u64,
        size: usize,
    ) void {
        const now: units.ThreadUse = .now();
        paint.Painter.work[15] += now.pages -| before.pages;
        if (took[0] < slow_ns) return;
        const us = std.time.ns_per_us;
        const line = "a text layout of {d} bytes took {d} us, {d} to shape, cpu {d}, " ++
            "{d} sleeps, {d} times put off the CPU, {d} pages in, {d} read; " ++
            "{d} fonts opened in {d} us, {d} us until their files were mapped";
        std.log.scoped(.text).info(line, .{
            size,
            took[0] / us,
            took[1] / us,
            now.cpu_us -| before.cpu_us,
            now.turns[0] -| before.turns[0],
            now.turns[1] -| before.turns[1],
            now.pages -| before.pages,
            now.read -| before.read,
            t.fonts.opened[0] - opened[0],
            (t.fonts.opened[1] - opened[1]) / us,
            (t.fonts.opened[2] - opened[2]) / us,
        });
    }

    pub fn rouse(t: *Text, bytes: []const u8, style: *const Style) void {
        if (!(style.size > 0) or !std.unicode.utf8ValidateSlice(bytes)) return;
        _ = t.scratch.reset(.retain_capacity);
        const arena = t.scratch.allocator();
        _ = shape.shape(&t.fonts, t.buffer, arena, bytes, style) catch null;
    }

    fn area(t: *Text, bytes: []const u8, width: f32, height: f32, style: *const Style) ?*Layout {
        const flip = style.writing_mode != .horizontal;
        return t.layout(bytes, if (flip) height else width, if (flip) width else height, style);
    }

    fn top(l: *const lines.Layout, height: f32, style: *const Style) f32 {
        return if (style.writing_mode == .horizontal)
            lines.blockTop(height, l.height, style.vertical)
        else
            0;
    }

    pub fn measure(t: *Text, bytes: []const u8, width: f32, style: *const Style) [2]f32 {
        return t.measureAs(0, bytes, width, style);
    }

    pub fn measureAs(
        t: *Text,
        key: u64,
        bytes: []const u8,
        width: f32,
        style: *const Style,
    ) [2]f32 {
        const count = if (style.size > 0) t.layouts.count() else 0;
        const base = if (key != 0) key else styleKey(bytes, style);
        const single = style.writing_mode == .horizontal and !style.wrap;
        const l, const cut = t.fitted(base, bytes, .{ width, 0 }, single, style) orelse
            return .{ 0, 0 };
        t.postNew(l, style.size, count);
        return .{ if (cut) |part| part.width else l.width, l.height };
    }

    fn postNew(t: *Text, l: *const Layout, size: f32, count: u32) void {
        const soon = t.foreseen == t.turn;
        if (soon or t.layouts.count() != count) t.atlas.post(l, size, soon);
    }

    fn fitted(
        t: *Text,
        base: u64,
        bytes: []const u8,
        box: [2]f32,
        loose: bool,
        style: *const Style,
    ) ?Fitted {
        if (loose) {
            const l = t.laid(base, bytes, std.math.inf(f32), 0, style) orelse return null;
            if (lines.fit(l, box, style.wrap)) |cut| return .{ l, cut };
        }
        return .{ t.laid(base, bytes, box[0], box[1], style) orelse return null, null };
    }

    pub fn draw(t: *Text, bytes: []const u8, rect: Rect, style: *const Style) void {
        t.drawAs(0, bytes, rect, style);
    }

    fn fittedIn(t: *Text, key: u64, bytes: []const u8, rect: Rect, style: *const Style) ?Fitted {
        if (bytes.len == 0 or !(rect.w > 0) or !(rect.h > 0)) return null;
        const base = if (key != 0) key else styleKey(bytes, style);
        const flat = style.writing_mode == .horizontal;
        const box: [2]f32 = if (flat) .{ rect.w, rect.h } else .{ rect.h, rect.w };
        return t.fitted(base, bytes, box, flat, style);
    }

    pub fn postAs(t: *Text, key: u64, bytes: []const u8, rect: Rect, style: *const Style) void {
        const l, _ = t.fittedIn(key, bytes, rect, style) orelse return;
        t.atlas.post(l, style.size, true);
    }

    pub fn drawAs(t: *Text, key: u64, bytes: []const u8, rect: Rect, style: *const Style) void {
        const alpha = style.color[3] * style.alpha;
        if (!(alpha > 0)) return;
        const l, const cut = t.fittedIn(key, bytes, rect, style) orelse return;
        const shift = if (cut) |part| lines.indent(style, rect.w, part.width) else 0;
        var color = style.color;
        color[3] = alpha;
        const origin: [2]f32 = .{ rect.x + shift, rect.y + top(l, rect.h, style) };
        t.atlas.draw(l, cut, origin, style.size, color, t.ahead);
    }

    pub fn hit(t: *Text, bytes: []const u8, size: [2]f32, style: *const Style, point: [2]f32) u32 {
        const l = t.area(bytes, size[0], size[1], style) orelse return 0;
        return lines.hit(l, bytes, top(l, size[1], style), point);
    }

    pub fn caret(t: *Text, bytes: []const u8, size: [2]f32, style: *const Style, offset: u32) Rect {
        if (!(style.size > 0)) return .{ .w = 1, .h = style.size };
        const inked = t.fonts.inked;
        defer t.fonts.inked = inked;
        const l = t.area(bytes, size[0], size[1], style) orelse return .{ .w = 1, .h = style.size };
        return lines.caret(l, top(l, size[1], style), style.size, offset);
    }

    pub fn selection(
        t: *Text,
        arena: Allocator,
        bytes: []const u8,
        size: [2]f32,
        style: *const Style,
        first: u32,
        last: u32,
    ) []const Rect {
        const l = t.area(bytes, size[0], size[1], style) orelse return &.{};
        return lines.selection(l, arena, top(l, size[1], style), first, last);
    }
};

test "a rest trim of a shown window gives the mapped font pages back" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    const pages = std.heap.page_allocator;
    const data = try pages.alloc(u8, std.heap.pageSize());
    defer pages.free(data);
    @memset(data, 7);
    try t.fonts.faces.append(gpa, .{
        .ft = null,
        .hb = undefined,
        .data = data,
        .path = undefined,
        .index = 0,
        .color = false,
        .scalable = true,
        .han = true,
    });
    defer _ = t.fonts.faces.pop();
    t.trim(false);
    try std.testing.expectEqual(@as(u8, 0), data[0]);
}

test "the caret of a typed text leaves the fonts released, so that a wait shapes the rows again" {
    const t = try Text.open(std.testing.allocator, undefined);
    defer t.close();
    const style: Style = .{};
    t.fonts.release();
    _ = t.caret("a", .{ 300, 30 }, &style, 1);
    if (t.layouts.count() == 0) return error.SkipZigTest;
    try std.testing.expect(!t.fonts.inked and t.fonts.owed_ns == 0);
    t.rouse("Blue", &style);
    try std.testing.expect(t.fonts.inked);
    _ = t.caret("ab", .{ 300, 30 }, &style, 2);
    try std.testing.expect(t.fonts.inked);
}

test "a rest trim keeps the layouts of the last frame and drops the foreseen and older ones" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    for ([_]u16{ t.turn, t.turn -% 1 }, 0..) |seen, key| {
        const held = try gpa.create(Layout);
        held.* = .{ .seen = seen };
        try t.layouts.put(gpa, key, held);
    }
    t.trim(false);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
    try std.testing.expect(t.layouts.get(0) != null);
    t.trim(false);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
    t.turn +%= 1;
    t.trimLayouts(1);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
    t.foreseen = t.turn -% 1;
    t.see(t.layouts.get(0).?);
    try std.testing.expectEqual(t.turn, t.layouts.get(0).?.seen);
    t.turn -%= 1;
    t.see(t.layouts.get(0).?);
    t.turn +%= 1;
    try std.testing.expectEqual(t.turn, t.layouts.get(0).?.seen);
    t.layouts.get(0).?.seen = t.foreseen.?;
    t.trimLayouts(0);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
    t.trim(false);
    try std.testing.expectEqual(@as(u32, 0), t.layouts.count());
}

test "a trim over the cap keeps the layouts of the last turns" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    for ([_]u16{ 0, kept_turns, kept_turns + 1 }, 0..) |age, key| {
        const held = try gpa.create(Layout);
        held.* = .{ .seen = t.turn -% age };
        try t.layouts.put(gpa, key, held);
    }
    t.foreseen = t.turn;
    t.trimLayouts(2);
    try std.testing.expectEqual(@as(u32, 3), t.layouts.count());
    t.trimLayouts(1);
    try std.testing.expectEqual(@as(u32, 2), t.layouts.count());
    try std.testing.expect(t.layouts.get(2) == null);
    t.foreseen = null;
    for ([_]u16{ 9, 6, 8, 7 }, 2..) |age, key| {
        const held = try gpa.create(Layout);
        held.* = .{ .seen = t.turn -% age };
        try t.layouts.put(gpa, key, held);
    }
    t.trimLayouts(5);
    try std.testing.expectEqual(@as(u32, 3), t.layouts.count());
    try std.testing.expect(t.layouts.get(3) != null);
}

test "the glyph jobs of a foreseen text wait through the frames of the last turns" {
    const gpa = std.testing.allocator;
    var q: paint.decoder.Queue = .{ .gpa = gpa };
    const t = try Text.open(gpa, undefined);
    defer t.close();
    t.atlas.jobs = &q;
    const font: *c.hb_font_t = @ptrFromInt(64);
    const hint = q.glyphs.post(gpa, .{ .font = font, .id = 1, .size = 64 }).?;
    for ([_]u16{ kept_turns, kept_turns + 1 }) |age| {
        t.foreseen = t.turn -% age;
        t.trimLayouts(0);
        try std.testing.expectEqual(age == kept_turns, q.glyphs.holds(hint, font, 1, 64));
    }
}

test "a rest trim keeps the texts and glyph jobs of a hover for one second" {
    const gpa = std.testing.allocator;
    var q: paint.decoder.Queue = .{ .gpa = gpa };
    const t = try Text.open(gpa, undefined);
    defer t.close();
    t.atlas.jobs = &q;
    const font: *c.hb_font_t = @ptrFromInt(64);
    const hint = q.glyphs.post(gpa, .{ .font = font, .id = 1, .size = 64 }).?;
    const early = t.turn -% 1;
    var source: ?*Layout = null;
    for ([_]*Held{ &t.shapes, &t.layouts }) |map| {
        const held = try gpa.create(Layout);
        held.* = .{ .seen = early, .source = source };
        try map.put(gpa, 1, held);
        source = held;
    }
    const second = std.time.ns_per_s;
    for ([_]u64{ 0, second }, [_]u32{ 1, 0 }) |age_ns, count| {
        t.foreseen = early;
        t.foreseen_ns = units.clock(.MONOTONIC) - age_ns;
        t.trim(false);
        try std.testing.expectEqual(count, t.layouts.count());
        try std.testing.expectEqual(count, t.shapes.count());
        try std.testing.expectEqual(count == 1, q.glyphs.holds(hint, font, 1, 64));
        try std.testing.expectEqual(count == 1, t.foreseen != null);
    }
}

test "a hidden rest trim keeps the layouts of the last frame without their atlas slots" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    for ([_]u16{ t.turn, t.turn -% 1 }, 0..) |seen, key| {
        const held = try gpa.create(Layout);
        held.* = .{ .seen = seen };
        try t.layouts.put(gpa, key, held);
        held.slots = try gpa.alloc(@import("atlas.zig").Slot, 2);
    }
    t.trim(true);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
    try std.testing.expectEqual(@as(usize, 0), t.layouts.get(0).?.slots.len);
}

test "a rest trim that loads wanted fonts drops only the layouts shaped while they were wanted" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    for ([_]bool{ false, true }, 0..) |early, key| {
        const held = try gpa.create(Layout);
        held.* = .{ .seen = t.turn, .early = early };
        try t.layouts.put(gpa, key, held);
    }
    t.fonts.wanted[0] = .{ .weight = 400, .italic = false, .lang = "" };
    t.fonts.wanted_n = 1;
    t.trim(false);
    try std.testing.expectEqual(@as(u8, 0), t.fonts.wanted_n);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
    try std.testing.expect(t.layouts.get(0) != null);
}

test "a layout shaped while fonts are wanted is marked early" {
    const t = try Text.open(std.testing.allocator, undefined);
    defer t.close();
    const style: Style = .{};
    t.fonts.wanted[0] = .{ .weight = 400, .italic = false, .lang = "" };
    t.fonts.wanted_n = 1;
    defer t.fonts.wanted_n = 0;
    const got = t.layout("Blue", 500, 4, &style) orelse return error.SkipZigTest;
    try std.testing.expect(got.early);
}

test "text in sight is shaped past the cap and text ahead of the sight waits" {
    const t = try Text.open(std.testing.allocator, undefined);
    defer t.close();
    const style: Style = .{};
    t.shaped = Text.shaped_most;
    _ = t.layout("Seen", 500, 4, &style) orelse return error.SkipZigTest;
    try std.testing.expectEqual(@as(u16, Text.shaped_most), t.shaped);
    t.ahead = true;
    try std.testing.expect(t.layout("Ahead", 500, 4, &style) == null);
    try std.testing.expect(t.shaped > Text.shaped_most and t.atlas.torn);
    t.shaped = 0;
    try std.testing.expect(t.layout("Ahead", 500, 4, &style) != null);
    for ([_]bool{ false, true }) |calm| {
        t.shaped, t.calm = .{ ahead_most, calm };
        try std.testing.expectEqual(calm, t.layout("Next", 500, 4, &style) != null);
    }
}

test "layout cache key distinguishes OpenType features and italic" {
    const types = @import("../types.zig");
    const plain: Style = .{};
    const tnum_feats = [_]types.FontFeature{types.FontFeature.tnum};
    const tabular: Style = .{ .features = &tnum_feats };
    const italic_style: Style = .{ .italic = true };
    const k_plain = Text.styleKey("0123456789", &plain);
    const k_tnum = Text.styleKey("0123456789", &tabular);
    const k_italic = Text.styleKey("0123456789", &italic_style);
    try std.testing.expect(k_plain != k_tnum);
    try std.testing.expect(k_plain != k_italic);
    try std.testing.expect(k_tnum != k_italic);
}

fn expectPlaced(want: *const Layout, got: *const Layout, slack: f32) !void {
    const testing = std.testing;
    try testing.expectEqual([2]f32{ want.width, want.height }, [2]f32{ got.width, got.height });
    try testing.expectEqualSlices(lines.PCluster, want.clusters, got.clusters);
    try testing.expectEqualSlices(lines.PLine, want.lines, got.lines);
    try testing.expectEqual(want.glyphs.len, got.glyphs.len);
    for (want.glyphs, got.glyphs) |a, b| {
        try testing.expectApproxEqAbs(a.x, b.x, slack);
        try testing.expectEqual(a.y, b.y);
        try testing.expectEqual([2]u32{ a.face, a.id }, [2]u32{ b.face, b.id });
    }
}

const samples = [_][]const u8{
    "Selected Ambient Works, Volume II",
    "\u{97f3}\u{4e50}\u{4e13}\u{8f91}\u{3001}\u{7cbe}\u{9009}\u{96c6}\u{7b2c}\u{4e8c}\u{5377}",
    "Live 1973 \u{6771}\u{4eac}\u{30e9}\u{30a4}\u{30d6} (Remastered)",
    "one  two   three ",
    "first line\nsecond longer line\n\u{4e09}\u{884c}\u{76ee}\u{306e}\u{6b4c}",
    "first line\r\nsecond longer line",
    "\u{6bb5}\u{843d}\u{2028}next\u{2029}\u{6bb5}\u{843d} end",
    "",
};

test "a limited layout from the unlimited layout has the positions of a new shape" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    var held: std.heap.ArenaAllocator = .init(gpa);
    defer held.deinit();
    const arena = held.allocator();
    units.meter.on = true;
    defer units.meter.on = false;
    const inf = std.math.inf(f32);
    for (samples) |bytes| for ([_]f32{ 0, 0.66 }) |spacing| {
        for (std.enums.values(@FieldType(Style, "alignment"))) |alignment| {
            const style: Style = .{
                .alignment = alignment,
                .letter_spacing = spacing,
                .line_height = if (spacing == 0) 0 else 18.85,
                .language = "zh-CN",
            };
            const free = t.layout(bytes, inf, 0, &style) orelse return error.SkipZigTest;
            const shapes = units.work.shapes;
            const slack: f32 = if (alignment == .start or spacing == 0) 0 else 0.001;
            for ([_]f32{ 0, 8, 37.5, 90, 160, 1000 }) |limit| {
                const got = t.layout(bytes, limit, 4, &style) orelse
                    return error.TestUnexpectedResult;
                const shaped = try shape.shape(&t.fonts, t.buffer, arena, bytes, &style);
                const want = try lines.build(gpa, arena, &shaped.?, bytes, &style, limit, 4);
                defer want.destroy(gpa);
                try expectPlaced(want, got, slack);
                const cut = lines.fit(free, .{ limit, 0 }, false) orelse continue;
                try std.testing.expectEqual(want.width, cut.width);
                const tail = @intFromBool(cut.tail != null);
                try std.testing.expectEqual(want.glyphs.len, cut.glyphs + tail);
                for (want.glyphs, 0..) |a, at| {
                    const b = if (at < cut.glyphs) free.glyphs[at] else cut.tail.?;
                    try std.testing.expectApproxEqAbs(a.x, b.x + want.lines[0].x, 0.001);
                    try std.testing.expectEqual(a.y, b.y);
                    try std.testing.expectEqual([2]u32{ a.face, a.id }, [2]u32{ b.face, b.id });
                }
            }
            try std.testing.expectEqual(shapes, units.work.shapes);
        }
    };
}

test "text without wrap keeps its forced breaks when it gets no line-break pass" {
    const gpa = std.testing.allocator;
    const t = try Text.open(gpa, undefined);
    defer t.close();
    const inf = std.math.inf(f32);
    for (samples) |bytes| {
        const one: Style = .{ .language = "zh-CN", .lines = 0 };
        const wrapped: Style = .{ .language = "zh-CN", .lines = 0, .wrap = true };
        const got = t.layout(bytes, inf, 0, &one) orelse return error.SkipZigTest;
        const want = t.layout(bytes, inf, 0, &wrapped) orelse return error.TestUnexpectedResult;
        try expectPlaced(want, got, 0);
    }
}

test "a label that fits its box needs one shape and one layout" {
    const t = try Text.open(std.testing.allocator, undefined);
    defer t.close();
    units.meter.on = true;
    defer units.meter.on = false;
    const shapes = units.work.shapes;
    const style: Style = .{};
    const first = t.layout("Blue", 500, 4, &style) orelse return error.SkipZigTest;
    for ([_][2]f32{ .{ std.math.inf(f32), 0 }, .{ 300, 2 }, .{ 500, 40 } }) |box| {
        try std.testing.expectEqual(first, t.layout("Blue", box[0], box[1], &style).?);
    }
    try std.testing.expectEqual(shapes + 1, units.work.shapes);
    try std.testing.expectEqual(@as(u32, 1), t.layouts.count());
}

test {
    _ = shape;
    _ = @import("outline.zig");
    _ = @import("raster.zig");
    _ = @import("fonts.zig");
    if (comptime features.active.rich_text) _ = @import("rich.zig");
}
