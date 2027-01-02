// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Allocator = std.mem.Allocator;
const types = @import("../types.zig");
const units = @import("../units.zig");
const controls = @import("../layout/controls.zig");
const root = @import("interact.zig");
const ptr = @import("pointer.zig");
const kbd = @import("keys.zig");

const Interact = root.Interact;
const Rect = units.Rect;

const most = 8;
const far: f32 = most;
const eye: f32 = 3.2;
const level: f32 = 0.42;
const caption_gap: f32 = 14;
const plain: [2]f32 = .{ 1, 1 };

pub fn flows(node: *const types.Node) bool {
    return if (node.style.scroll_follow) |f| f.flow else false;
}

const Row = struct {
    n: usize,
    rect: Rect,
    at: f32,
    aimed: f32,
    cell: f32,
    last: f32,
    side: f32,
    moves: bool,

    fn of(i: *const Interact, sc: root.Scene, n: usize) ?Row {
        const node = &sc.list[n];
        const e = i.layout.find(sc.id, node.id) orelse return null;
        if (n + 1 >= node.end or sc.boxes[n + 1].rect.w <= 0) return null;
        const cell = sc.boxes[n + 1].rect.w;
        const last = @max(0, @round(e.limit[0] / cell) - 1);
        const now_ns = @min(i.painter.begun_ns, i.painter.tick_ns) +| i.layout.lead_ns;
        var glide = e.glide[0];
        const aimed: f32 = if (glide.active) @floatCast(glide.to) else e.scroll[0];
        const now = @as(f64, @floatFromInt(now_ns)) / std.time.ns_per_ms;
        const spot: f32 = if (glide.active) @floatCast(glide.get(now).value) else aimed;
        const rect = sc.boxes[n].rect;
        return .{
            .n = n,
            .rect = rect,
            .at = std.math.clamp(spot / cell - 0.5, 0, last),
            .aimed = aimed,
            .cell = cell,
            .last = last,
            .side = @min(rect.h * 0.5, rect.w * 0.3, 380),
            .moves = glide.active and @abs(spot - aimed) > 0.25,
        };
    }

    fn step(row: Row) f32 {
        return @min(row.side * 0.3, row.rect.w * 0.07);
    }

    fn covers(row: Row, i: *Interact, sc: root.Scene) void {
        var near: [2 * most]u32 = undefined;
        var lo: usize = 0;
        var hi: usize = 0;
        var first: f32 = 0;
        var nth: f32 = 0;
        var n = row.n + 1;
        while (n < sc.list[row.n].end) : ({
            n = sc.list[n].end;
            nth += 1;
        }) if (@abs(nth - row.at) < far) {
            if (hi == 0) first = nth - row.at;
            near[hi] = @intCast(n);
            hi += 1;
        };
        while (lo < hi) {
            const left = first + @as(f32, @floatFromInt(lo));
            const right = first + @as(f32, @floatFromInt(hi - 1));
            const outer = -left > right;
            row.cover(i, sc, near[if (outer) lo else hi - 1], if (outer) left else right);
            if (outer) lo += 1 else hi -= 1;
        }
        if (row.moves) i.painter.due_ns = @min(i.painter.due_ns, i.painter.begun_ns + 1);
    }

    fn cover(row: Row, i: *Interact, sc: root.Scene, cell: u32, off: f32) void {
        const url: []const u8 = for (sc.list[cell..sc.list[cell].end]) |*node| {
            if (node.widget == .image) break node.widget.image.url;
        } else "";
        const p = i.painter;
        const one, const two = pose(row.side, row.step(), off);
        const middle = row.rect.x + row.rect.w / 2;
        const wide = two[0] - one[0];
        const half = (one[1] + two[1]) / 4;
        const tall = @max(one[1], two[1]);
        const slope = (two[1] - one[1]) / (2 * wide);
        const x, const y = .{ middle + one[0], row.rect.y + row.rect.h * level };
        if (x > row.rect.x + row.rect.w or x + wide < row.rect.x) return;
        const mid = x + wide / 2;
        const pale = p.theme.background[1] > 0.5;
        const goal: [2]f32 = if (pale) .{ 0.8, 0.92 } else .{ 1, 0.58 };
        const turn = @min(1, @abs(off));
        const tone: [2]f32 = .{ 1 - turn * (1 - goal[0]), 1 - turn * (1 - goal[1]) };
        const dest: Rect = .{ .x = x, .y = y - tall / 2, .w = wide, .h = tall };
        p.save();
        p.opacity(far - @abs(off));
        p.lean(shear(-slope, mid), .{ .x = x, .y = y - half, .w = wide, .h = 2 * tall }, tone);
        const floor: Rect = .{ .x = x, .y = y + half - 2 * tall, .w = wide, .h = 2 * tall };
        p.lean(shear(2 * slope, mid), floor, plain);
        p.lean(shear(-slope, mid), null, plain);
        const ready = url.len != 0 and p.picture(url, dest, .fill, @splat(0), 1, false);
        if (!ready) p.fill(dest, @splat(0), p.theme.card);
        p.restore();
        if (!ready) return;
        const under: Rect = .{ .x = x, .y = y + half + 1, .w = wide, .h = tall };
        p.save();
        p.opacity(far - @abs(off));
        p.lean(shear(slope, mid), null, tone);
        p.layerBegin(under, 0, plain);
        _ = p.picture(url, under, .fill, @splat(0), 0.34, true);
        p.leafEnd(.{ 0, 0, tall, 0 });
        p.restore();
    }

    fn caption(row: Row, i: *Interact, sc: root.Scene, n: usize) void {
        var cell = n;
        while (sc.list[cell].parent != row.n) cell = sc.list[cell].parent;
        const from = sc.boxes[row.n + 1].rect.x;
        const off = @round((sc.boxes[cell].rect.x - from) / row.cell) - row.at;
        if (@abs(off) >= 0.5) return;
        const top = row.rect.y + row.rect.h * level + row.side / 2 + caption_gap;
        const above = sc.boxes[cell + 1].rect;
        const p = i.painter;
        p.save();
        defer p.restore();
        p.transform(.{ 0, top - above.y - above.h }, .{ 1, 1 });
        p.opacity(1 - 2 * @abs(off));
        controls.draw(p, i.texts, sc.id, sc.list, sc.boxes, n, .{}, null);
    }
};

fn shear(slope: f32, x: f32) [6]f32 {
    return .{ 1, slope, 0, 1, 0, -slope * x };
}

fn pose(side: f32, step: f32, off: f32) [2][2]f32 {
    const turn = std.math.clamp(off, -1, 1);
    const angle = std.math.degreesToRadians(66 * @abs(turn));
    const sign = std.math.sign(off);
    const x = turn * side * 0.78 + sign * @max(0, @abs(off) - 1) * step;
    var out: [2][2]f32 = undefined;
    for (&out, [_]f32{ -side / 2, side / 2 }) |*edge, along| {
        const deep = @abs(turn) * side * 0.85 - along * sign * @sin(angle);
        const scale = eye * side / (eye * side + deep);
        edge.* = .{ (x + along * @cos(angle)) * scale, side * scale };
    }
    return out;
}

pub fn draws(i: *Interact, sc: root.Scene, n: usize) bool {
    const frame = sc.boxes[n].frame;
    const on = if (frame != types.none and sc.frames[frame].scroll) sc.frames[frame].node else n;
    const at = if (flows(&sc.list[n])) n else on;
    if (!flows(&sc.list[at])) return false;
    const row = Row.of(i, sc, at) orelse return true;
    if (at == n) row.covers(i, sc) else if (sc.list[n].widget == .text) row.caption(i, sc, n);
    return true;
}

pub fn settled(i: *const Interact, sc: root.Scene, n: usize, delta: f32, lines: [2]f32) [2]f32 {
    const row = Row.of(i, sc, n) orelse return .{ delta, 0 };
    const turn = lines[0] + lines[1];
    const by = if (turn != 0) turn * row.cell else delta;
    const nth = std.math.clamp(@round((row.aimed + by) / row.cell - 0.5), 0, row.last);
    return .{ (nth + 0.5) * row.cell - row.aimed, 0 };
}

pub fn taps(i: *Interact, arena: Allocator) bool {
    var h = i.hit(i.point) orelse return false;
    const sc = i.scenes[h.s];
    while (!flows(&sc.list[h.n])) {
        h.n = sc.list[h.n].parent;
        if (h.n == types.none) return false;
    }
    const row = Row.of(i, sc, h.n) orelse return true;
    const off = i.point[0] - row.rect.x - row.rect.w / 2;
    if (@abs(off) > row.side / 2) {
        var to: f32 = 1;
        while (to < far and pose(row.side, row.step(), to)[1][0] < @abs(off)) to += 1;
        _ = ptr.scrollFrom(i, h, .{ 0, 0 }, .{ std.math.sign(off) * to, 0 });
        return true;
    }
    var left = @round(row.at);
    h.n += 1;
    while (left > 0) : (left -= 1) h.n = sc.list[h.n].end;
    _ = kbd.press(i, arena, h);
    return true;
}

test "the middle cover is flat and a side cover stands back with its outer edge in front" {
    const middle = pose(100, 30, 0);
    try std.testing.expectEqual([2][2]f32{ .{ -50, 100 }, .{ 50, 100 } }, middle);
    const right = pose(100, 30, 1);
    const left = pose(100, 30, -1);
    try std.testing.expect(right[0][1] < right[1][1] and right[1][1] < 100);
    for (right, [_][2]f32{ left[1], left[0] }) |a, b| {
        try std.testing.expectApproxEqAbs(a[0], -b[0], 0.001);
        try std.testing.expectApproxEqAbs(a[1], b[1], 0.001);
    }
    for (1..8) |nth| {
        const near = pose(100, 30, @floatFromInt(nth));
        const next = pose(100, 30, @floatFromInt(nth + 1));
        try std.testing.expect(next[0][0] > near[0][0] and next[1][0] > near[1][0]);
        try std.testing.expectApproxEqAbs(near[1][1], next[1][1], 0.001);
    }
}
