// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const zui = @import("zui");
const fixtures = @import("../fixtures.zig");

const Rect = zui.Rect;
const Tint = @Vector(4, f32);
const Build = @FieldType(zui.Scene, "now");
const Entry = Listed(Build, "items");
const Shape = Listed(Build, "instances");
const Going = Listed(zui.Scene, "going");
const never = std.math.maxInt(u64);
const grain_ns = std.time.ns_per_ms / 4;
const first_ns = 4 * std.time.ns_per_ms;
const identity = [6]f32{ 1, 0, 0, 1, 0, 0 };
const plain_tone = [2]u8{ 128, 128 };

pub const Wait = struct {
    until_ns: u64 = never,
    mark: u64,
    last_ns: u64 = 0,
    end_ns: u64 = never,

    fn add(held: *Wait, track: anytype, look: anytype, now_ns: u64) bool {
        if (!steady(track)) return false;
        const shown = look.at(track.at(now_ns).value[0]);
        const rest = look.at(track.to[0]);
        if (@reduce(.And, shown == rest)) {
            held.end_ns = @min(held.end_ns, endNs(track, now_ns));
            return true;
        }
        const high = turnNs(track, look, now_ns);
        held.until_ns = @min(held.until_ns, high);
        const last = @reduce(.And, rest == look.at(track.at(high).value[0]));
        held.last_ns = @max(held.last_ns, if (last) high else never);
        return true;
    }
};

fn steady(track: anytype) bool {
    return track.repeat == 1 and switch (track.curve) {
        .cubic => |c| @reduce(.Min, @as(Tint, c)) >= 0 and @reduce(.Max, @as(Tint, c)) <= 1,
        else => false,
    };
}

fn endNs(track: anytype, now_ns: u64) u64 {
    const from_ns = @max(now_ns, track.start_ns);
    return from_ns +| track.dueNs(from_ns);
}

fn turnNs(track: anytype, look: anytype, now_ns: u64) u64 {
    const shown = look.at(track.at(now_ns).value[0]);
    var low = now_ns;
    var high = endNs(track, now_ns);
    while (high - low > grain_ns) {
        const middle = low + (high - low) / 2;
        const same = @reduce(.And, shown == look.at(track.at(middle).value[0]));
        if (same) low = middle else high = middle;
    }
    return high;
}

fn Listed(comptime Owner: type, comptime name: []const u8) type {
    return @typeInfo(@FieldType(@FieldType(Owner, name), "items")).pointer.child;
}

fn tintOf(color: u32) Tint {
    var out: [4]f32 = undefined;
    for (&out, 0..) |*channel, at| {
        const shift: u5 = @intCast(at * 8);
        channel.* = @floatFromInt((color >> shift) & 0xff);
    }
    return out;
}

fn over(under: Tint, color: u32, share: f32) Tint {
    var top = tintOf(color);
    const part = top[3] / 255 * share;
    top[3] = 255;
    return @round(under + (top - under) * @as(Tint, @splat(part)));
}

const Plate = struct {
    under: Tint = @splat(255),
    color: u32 = 0,
    share: f32 = 0,

    fn at(plate: Plate, part: f32) Tint {
        return over(plate.under, plate.color, plate.share * part);
    }
};

const Change = struct {
    from: [2]Tint,
    to: [2]Tint,

    fn of(g: *const Going) ?Change {
        const same = std.meta.eql(g.from.rect, g.to.rect) and
            std.meta.eql(g.from.radii, g.to.radii) and
            g.from.edge_width == g.to.edge_width and g.from.soft == g.to.soft;
        return if (same) .{
            .from = .{ tintOf(g.from.fill), tintOf(g.from.edge_color) },
            .to = .{ tintOf(g.to.fill), tintOf(g.to.edge_color) },
        } else null;
    }

    fn at(change: Change, part: f32) @Vector(8, f32) {
        var out: [2]Tint = undefined;
        for (&out, change.from, change.to) |*tint, from, to| {
            tint.* = @round(from + (to - from) * @as(Tint, @splat(part)));
        }
        return std.simd.join(out[0], out[1]);
    }
};

fn lined(shape: *const Shape) bool {
    return shape.edge_width > 0 and shape.edge_color >> 24 != 0;
}

fn flat(s: *const zui.Scene, e: *const Entry) ?*const Shape {
    const shape = &s.now.instances.items[e.first];
    const n = s.now.node(e.group);
    if (shape.kind != .box or shape.flags != 0 or n.depth != 0) return null;
    if (!std.meta.eql(shape.tone, plain_tone) or !std.meta.eql(n.hue, .{ 1, 1 })) return null;
    for (n.delta, identity) |got, still| if (@abs(got - still) > 0.001) return null;
    return shape;
}

fn base(s: *const zui.Scene, items: []const Entry, spot: Rect, ground: ?Tint) ?Tint {
    var under = ground;
    for (items) |*e| {
        if (!e.bounds.meets(spot)) continue;
        const shape = flat(s, e) orelse return null;
        const line: f32 = if (lined(shape)) shape.edge_width else 0;
        const clear = shape.fill >> 24 == 0;
        if (clear and line == 0) continue;
        const b = e.bounds;
        const inner: Rect = .{
            .x = b.x + line,
            .y = b.y + line,
            .w = b.w - 2 * line,
            .h = b.h - 2 * line,
        };
        const cut = inner.overlap(spot);
        const whole = cut.w >= spot.w - 0.01 and cut.h >= spot.h - 0.01;
        if (!whole or s.now.node(e.group).shade != 1) return null;
        if (clear) continue;
        const solid = shape.fill >> 24 == 255 and shape.opacity == 1;
        const below = under orelse if (solid) tintOf(shape.fill) else return null;
        under = over(below, shape.fill, shape.opacity);
    }
    return under;
}

fn plateOf(s: *const zui.Scene, n: anytype, ground: ?Tint) ?Plate {
    if (s.now.node(n.parent).shade != 1) return null;
    const items = s.now.items.items;
    var found: ?*const Entry = null;
    for (items[n.item_first..n.item_end]) |*e| {
        const shape = flat(s, e) orelse return null;
        if (lined(shape)) return null;
        if (shape.fill >> 24 == 0) continue;
        if (found != null or s.now.node(e.group).shade != n.shade) return null;
        found = e;
    }
    const e = found orelse return Plate{};
    const b = e.bounds;
    if (b.w <= 1 or b.h <= 1) return null;
    for (s.now.nodes.items) |*other| if (other.hasBackdrop()) {
        if (other.bounds) |area| if (area.meets(b)) return null;
    };
    const spot: Rect = .{ .x = b.x + 0.5, .y = b.y + 0.5, .w = b.w - 1, .h = b.h - 1 };
    const shape = &s.now.instances.items[e.first];
    return .{
        .under = base(s, items[0..n.item_first], spot, ground) orelse return null,
        .color = shape.fill,
        .share = shape.opacity,
    };
}

pub fn markOf(c: *const zui.Canvas) u64 {
    var mark: u64 = 0;
    for (&c.scenes) |*s| {
        for (s.going.items) |*g| mark = mark *% 31 +% g.track.start_ns;
        for (s.owned.items) |*o| mark = mark *% 31 +% o.track.start_ns;
    }
    return mark;
}

pub fn finish(c: *zui.Canvas, held: Wait, now_ns: u64) void {
    if (now_ns < held.last_ns or held.mark != markOf(c)) return;
    for (&c.scenes) |*s| if (!s.fresh) {
        for (s.going.items) |*g| {
            g.track.start_ns, g.track.duration_ms = .{ now_ns, 0 };
        }
        for (s.owned.items) |*o| if (!o.track.rested() and o.track.repeat != 0) {
            o.track.start_ns, o.track.duration_ms = .{ now_ns, 0 };
        };
    };
}

pub fn lead(c: *zui.Canvas, now_ns: u64) void {
    for (&c.scenes) |*s| for (s.going.items) |*g| {
        const track = &g.track;
        if (track.start_ns != s.now_ns) continue;
        if (!g.runs) track.start_ns = @max(s.now_ns, now_ns -| first_ns);
        const change = Change.of(g) orelse continue;
        if (!steady(track)) continue;
        const from = change.at(track.from[0]);
        const moved = @reduce(.Or, from != change.at(track.at(now_ns).value[0]));
        if (moved or @reduce(.And, from == change.at(track.to[0]))) continue;
        track.start_ns -|= turnNs(track, change, now_ns) - now_ns;
    };
}

pub fn turning(c: *const zui.Canvas, now_ns: u64) ?u64 {
    var due_ns: u64 = never;
    var turns = false;
    for (&c.scenes) |*s| for (s.owned.items) |*o| {
        if (o.track.repeat != 0 and !o.track.rested())
            due_ns = @min(due_ns, o.track.dueNs(now_ns));
        const moves = o.property == .scale or o.property == .translation;
        if (turns or o.track.repeat != 0 or !moves) continue;
        const nodes = s.now.nodes.items;
        for (nodes, 0..) |*n, at| {
            if (n.tag != o.tag) continue;
            const b = n.bounds orelse continue;
            const rest = s.now.node(n.parent).delta;
            turns = s.shown(nodes, @intCast(at), rest, n.mask, b) != null;
            if (turns) break;
        }
    };
    return if (turns) due_ns else null;
}

pub fn wait(c: *const zui.Canvas, now_ns: u64, ground: zui.Color) ?Wait {
    var held: Wait = .{ .mark = markOf(c) };
    var step_ns: u64 = never;
    for (&c.scenes, 0..) |*s, index| {
        const full: Tint = @round(@as(Tint, ground) * @as(Tint, @splat(255)));
        const under: ?Tint = if (index == 0 and ground[3] == 1) full else null;
        for (s.going.items) |*g| {
            const change = Change.of(g) orelse return null;
            if (!held.add(&g.track, change, now_ns)) return null;
        }
        for (s.owned.items) |*o| {
            if (o.track.rested()) continue;
            const loops = o.track.repeat == 0;
            if (!loops and o.property != .opacity) return null;
            for (s.now.nodes.items) |*n| if (n.tag == o.tag) {
                step_ns = @min(step_ns, o.track.stepNs(o.property, n.mask, n.box(), s.scale));
                if (loops or n.bounds == null) continue;
                const plate = plateOf(s, n, under) orelse return null;
                if (!held.add(&o.track, plate, now_ns)) return null;
            };
        }
    }
    if (held.until_ns == never) held.until_ns = held.end_ns;
    if (held.until_ns == never) return null;
    held.until_ns = @min(held.until_ns, now_ns +| step_ns);
    return held;
}

const css: zui.Curve = .{ .cubic = .{ 0.25, 0.1, 0.25, 1 } };
const row: Rect = .{ .x = 10, .y = 10, .w = 60, .h = 20 };

fn filled(rect: Rect, value: f32, alpha: f32) zui.Item {
    const color: zui.Color = .{ value / 255, value / 255, value / 255, alpha };
    return .{ .box = .{ .rect = rect, .fill = .{ .color = color } } };
}

test "a fade of a plate shows each color level once and ends with the last one" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const c = try fixtures.canvas(heap.allocator(), .{ .width = 100, .height = 50, .scale = 1 });
    const s = c.scene(0);
    s.begin();
    s.item(0, filled(.{ .w = 100, .h = 50 }, 11, 1));
    s.push(7, .{});
    s.item(0, filled(row, 23, 1));
    s.pop();
    s.end();
    const begun: u64 = std.time.ns_per_s;
    const fade: zui.Motion = .{
        .property = .opacity,
        .from = .{ 0.5, 0.5 },
        .to = .{ 1, 1 },
        .duration_ms = 200,
        .curve = css,
    };
    try s.animate(7, fade, begun);
    const track = &s.owned.items[0].track;
    var at = begun;
    var images: usize = 1;
    var before: Wait = .{ .mark = 0 };
    while (true) : (images += 1) {
        finish(c, before, at);
        _ = s.advance(at);
        s.fresh = false;
        const held = wait(c, at, @splat(1)) orelse break;
        before = held;
        try std.testing.expect(held.until_ns > at);
        const level = @round(11 + 12 * track.at(at).value[0]);
        const last = @round(11 + 12 * track.at(held.until_ns -| grain_ns).value[0]);
        try std.testing.expect(held.until_ns - at <= grain_ns or level == last);
        at = held.until_ns;
    }
    try std.testing.expectEqual(7, images);
    try std.testing.expect(at < begun + 199 * std.time.ns_per_ms);
    try std.testing.expectEqual(1, s.now.nodes.items[0].shade);
    try std.testing.expectEqual(0, s.owned.items.len);
    try s.animate(7, fade, begun + 1);
    try std.testing.expect(before.mark != markOf(c));
    finish(c, before, at);
    try std.testing.expectEqual(fade.duration_ms, s.owned.items[0].track.duration_ms);
}

test "two fades that start apart send no image with the colors of the image before it" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const c = try fixtures.canvas(heap.allocator(), .{ .width = 100, .height = 50, .scale = 1 });
    const s = c.scene(0);
    s.begin();
    s.item(0, filled(.{ .w = 100, .h = 50 }, 11, 1));
    for ([_]Rect{ row, .{ .x = 10, .y = 32, .w = 60, .h = 10 } }, 1..) |rect, tag| {
        s.push(@intCast(tag), .{});
        s.item(0, filled(rect, 23, 1));
        s.pop();
    }
    s.end();
    const begun: u64 = std.time.ns_per_s;
    for ([_]f32{ 0, 100 }, 1..) |delay_ms, tag| try s.animate(@intCast(tag), .{
        .property = .opacity,
        .from = .{ 0.5, 0.5 },
        .to = .{ 1, 1 },
        .delay_ms = delay_ms,
        .duration_ms = 200,
        .curve = css,
    }, begun);
    var at = begun;
    var before: Wait = .{ .mark = 0 };
    var seen: [2]f32 = .{ 0, 0 };
    while (true) {
        finish(c, before, at);
        _ = s.advance(at);
        s.fresh = false;
        var levels: [2]f32 = undefined;
        for (&levels, s.now.nodes.items) |*level, n| level.* = @round(11 + 12 * n.shade);
        try std.testing.expect(!std.meta.eql(seen, levels));
        seen = levels;
        before = wait(c, at, @splat(1)) orelse break;
        at = before.until_ns;
    }
    try std.testing.expect(at < begun + 299 * std.time.ns_per_ms);
    for (s.now.nodes.items) |n| try std.testing.expectEqual(1, n.shade);
}

test "a fade over an unknown ground, of two plates or with a shift takes each refresh" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const c = try fixtures.canvas(heap.allocator(), .{ .width = 100, .height = 50, .scale = 1 });
    const s = c.scene(0);
    const small: Rect = .{ .x = 20, .y = 12, .w = 8, .h = 8 };
    const Case = struct {
        alpha: f32 = 1,
        under: ?Rect = null,
        twice: bool = false,
        shift: f32 = 0,
    };
    for ([_]Case{
        .{},
        .{ .alpha = 0 },
        .{ .under = small },
        .{ .twice = true },
        .{ .shift = 4 },
    }, 0..) |case, index| {
        s.begin();
        if (case.under) |rect| s.item(0, filled(rect, 90, 1));
        s.push(@intCast(index + 1), .{});
        s.item(0, filled(row, 23, 1));
        if (case.twice) s.item(0, filled(row, 40, 1));
        s.pop();
        s.end();
        s.owned.clearRetainingCapacity();
        for ([_]zui.Property{ .translation, .opacity }) |property| {
            const from: f32 = if (property == .opacity) 0 else -case.shift;
            const to: f32 = if (property == .opacity) 1 else 0;
            try s.animate(@intCast(index + 1), .{
                .property = property,
                .from = .{ from, from },
                .to = .{ to, to },
                .duration_ms = 200,
                .curve = css,
            }, 1);
        }
        _ = s.advance(1);
        const held = wait(c, 1, .{ 0, 0, 0, case.alpha });
        try std.testing.expectEqual(index == 0, held != null);
    }
}

test "a loop that moves or scales a shape in sight turns, and the end of a fade comes first" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const c = try fixtures.canvas(heap.allocator(), .{ .width = 100, .height = 50, .scale = 1 });
    const s = c.scene(0);
    const Case = struct { property: zui.Property, repeat: u16, x: f32 = 10, turns: bool };
    for ([_]Case{
        .{ .property = .scale, .repeat = 0, .turns = true },
        .{ .property = .translation, .repeat = 0, .turns = true },
        .{ .property = .opacity, .repeat = 0, .turns = false },
        .{ .property = .scale, .repeat = 1, .turns = false },
        .{ .property = .scale, .repeat = 0, .x = 400, .turns = false },
    }, 1..) |case, tag| {
        s.begin();
        s.push(9, .{ .clip = .{ .rect = .{ .w = 100, .h = 50 }, .radius = 0 } });
        s.push(@intCast(tag), .{});
        s.item(0, filled(.{ .x = case.x, .y = 10, .w = 2, .h = 14 }, 200, 1));
        s.pop();
        s.pop();
        s.end();
        s.owned.clearRetainingCapacity();
        try s.animate(@intCast(tag), .{
            .property = case.property,
            .from = .{ 1, 0.3 },
            .to = .{ 1, 1 },
            .duration_ms = 400,
            .curve = css,
            .repeat = case.repeat,
            .alternate = true,
        }, 1);
        try s.animate(@intCast(tag), .{
            .property = .opacity,
            .from = .{ 0.5, 0.5 },
            .to = .{ 1, 1 },
            .duration_ms = 200,
            .curve = css,
        }, 1);
        _ = s.advance(1);
        const due_ns: ?u64 = if (case.turns) 200 * std.time.ns_per_ms else null;
        try std.testing.expectEqual(due_ns, turning(c, 1));
    }
}

test "a color change waits until one of its channels changes" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const c = try fixtures.canvas(heap.allocator(), .{ .width = 100, .height = 50, .scale = 1 });
    const s = c.scene(0);
    for ([_]f32{ 0, 0.04 }) |alpha| {
        var lift = filled(row, 255, alpha);
        lift.box.ease = .{ .duration_ms = 100, .curve = .{ .cubic = .{ 0, 0, 1, 1 } } };
        s.begin();
        s.item(5, lift);
        s.end();
        if (alpha == 0) _ = s.advance(0);
    }
    const held = wait(c, 0, @splat(1)) orelse return error.TestUnexpectedResult;
    const until_ns: f64 = @floatFromInt(held.until_ns);
    try std.testing.expectApproxEqAbs(@as(f64, 5e6), until_ns, 0.5e6);
}

test "the first image of a slow color change shows the next level, also after a rest" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const begun: u64 = std.time.ns_per_s;
    const size: zui.Size = .{ .width = 100, .height = 50, .scale = 1 };
    for ([_]u64{ 1, 400 }) |rest_ms| {
        const c = try fixtures.canvas(heap.allocator(), size);
        const s = c.scene(0);
        for ([_]f32{ 0, 0.06 }) |alpha| {
            var lift = filled(row, 255, alpha);
            lift.box.ease = .{ .duration_ms = 200, .curve = .{ .cubic = .{ 0, 0, 1, 1 } } };
            s.begin();
            s.item(5, lift);
            s.end();
            if (alpha == 0) _ = s.advance(begun);
        }
        const slot = s.going.items[0].slot;
        const goal = s.going.items[0].to.fill;
        var seen = s.now.instances.items[slot].fill;
        var before: Wait = .{ .mark = 0 };
        var at = begun + rest_ms * std.time.ns_per_ms;
        var images: usize = 1;
        while (true) : (images += 1) {
            finish(c, before, at);
            lead(c, at);
            _ = s.advance(at);
            s.fresh = false;
            const shown = s.now.instances.items[slot].fill;
            try std.testing.expect(shown != seen);
            seen = shown;
            before = wait(c, at, @splat(1)) orelse break;
            at = before.until_ns;
        }
        try std.testing.expectEqual(goal, seen);
        try std.testing.expectEqual(15, images);
    }
}

test "a new shape change starts at its first image and a running one keeps its time" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const c = try fixtures.canvas(heap.allocator(), .{ .width = 100, .height = 50, .scale = 1 });
    const s = c.scene(0);
    const lefts = [_]f32{ 0, 20, 40 };
    for (lefts, [_]u64{ 0, 400, 450 }, [_]f32{ 0, 0.8, 20.4 }) |left, ms, shown| {
        var moved = filled(.{ .x = left, .w = 60, .h = 20 }, 255, 1);
        moved.box.ease = .{ .duration_ms = 100, .curve = .{ .cubic = .{ 0, 0, 1, 1 } } };
        s.begin();
        s.item(5, moved);
        s.end();
        const at = std.time.ns_per_s + ms * std.time.ns_per_ms;
        lead(c, at);
        _ = s.advance(at);
        try std.testing.expectApproxEqAbs(shown, s.now.instances.items[0].rect[0], 0.01);
    }
}
