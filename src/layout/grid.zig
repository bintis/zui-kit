// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const units = @import("../units.zig");

const Allocator = std.mem.Allocator;
const Rect = units.Rect;

pub const Track = types.GridTrack;
pub const Spec = types.GridSpec;

pub const Item = struct { col_span: u16 = 1, row_span: u16 = 1, intrinsic: [2]f32 = .{ 0, 0 } };
pub const Place = struct { col: usize, row: usize, col_span: usize, row_span: usize };

pub const Layout = struct {
    places: []Place = &.{},
    col_widths: []f32 = &.{},
    col_x: []f32 = &.{},
    row_heights: []f32 = &.{},
    row_y: []f32 = &.{},
    cols: usize = 0,
    rows: usize = 0,
    width: f32 = 0,
    height: f32 = 0,
};

pub const Result = struct {
    frames: []Rect = &.{},
    width: f32 = 0,
    height: f32 = 0,
    cols: usize = 0,
    rows: usize = 0,
};

const Axis = enum { col, row };
const TrackResult = struct { sizes: []f32 = &.{}, pos: []f32 = &.{}, total: f32 = 0 };

fn trackAt(tracks: []const Track, idx: usize, fallback: Track) Track {
    return if (idx < tracks.len) tracks[idx] else fallback;
}

fn fitsAt(occ: []const bool, cols: usize, row: usize, col: usize, rs: usize, cs: usize) bool {
    if (col + cs > cols) return false;
    for (row..row + rs) |r| {
        const base = r * cols;
        if (base + col + cs > occ.len) continue;
        for (col..col + cs) |c| if (occ[base + c]) return false;
    }
    return true;
}

fn markOccupied(arena: Allocator, occ: *std.ArrayList(bool), cols: usize, pl: Place) !void {
    const needed = (pl.row + pl.row_span) * cols;
    if (needed > occ.items.len) try occ.appendNTimes(arena, false, needed - occ.items.len);
    for (pl.row..pl.row + pl.row_span) |r| {
        @memset(occ.items[r * cols + pl.col .. r * cols + pl.col + pl.col_span], true);
    }
}

fn distribute(
    tracks: []const Track,
    fb: Track,
    sizes: []f32,
    start: usize,
    len: usize,
    amount: f32,
    bounded: bool,
    minmax_only: bool,
) void {
    var rem = amount;
    var iter: usize = 0;
    while (rem > 0.001 and iter < len) : (iter += 1) {
        var growable: usize = 0;
        for (start..start + len) |t| {
            const hi: f32 = switch (trackAt(tracks, t, fb)) {
                .minmax => |mm| @max(@max(0, mm[0]), mm[1]),
                .auto => if (minmax_only) 0 else std.math.inf(f32),
                .fr => if (!minmax_only and !bounded) std.math.inf(f32) else 0,
                .fixed => 0,
            };
            if (sizes[t] < hi - 0.001) growable += 1;
        }
        if (growable == 0) break;
        const share = rem / @as(f32, @floatFromInt(growable));
        var added: f32 = 0;
        for (start..start + len) |t| {
            const hi: f32 = switch (trackAt(tracks, t, fb)) {
                .minmax => |mm| @max(@max(0, mm[0]), mm[1]),
                .auto => if (minmax_only) 0 else std.math.inf(f32),
                .fr => if (!minmax_only and !bounded) std.math.inf(f32) else 0,
                .fixed => 0,
            };
            if (sizes[t] < hi - 0.001) {
                const add = @min(share, hi - sizes[t]);
                sizes[t] += add;
                added += add;
            }
        }
        if (added <= 0.0001) break;
        rem -= added;
    }
}

fn resolve(
    arena: Allocator,
    tracks: []const Track,
    count: usize,
    fb: Track,
    avail: f32,
    gap: f32,
    places: []const Place,
    axis: Axis,
    intrinsics: []const f32,
) Allocator.Error!TrackResult {
    if (count == 0) return .{};
    const sizes = try arena.alloc(f32, count);
    const pos = try arena.alloc(f32, count);
    const bounded = avail > 0 and std.math.isFinite(avail);
    const first = trackAt(tracks, 0, fb);
    const uniform_ok = switch (first) {
        .fixed => true,
        .fr => bounded,
        else => false,
    } and blk: {
        for (tracks[0..@min(tracks.len, count)]) |trk| {
            if (!std.meta.eql(trk, first)) break :blk false;
        }
        break :blk count <= tracks.len or std.meta.eql(fb, first);
    };
    if (uniform_ok) {
        const gaps = gap * @as(f32, @floatFromInt(count - 1));
        const sz: f32 = switch (first) {
            .fixed => |v| @max(0, v),
            .fr => |f| if (f > 0) @max(0, avail - gaps) / @as(f32, @floatFromInt(count)) else 0,
            else => unreachable,
        };
        const step = sz + gap;
        for (0..count) |t| {
            sizes[t] = sz;
            pos[t] = @as(f32, @floatFromInt(t)) * step;
        }
        const total = @max(0, @as(f32, @floatFromInt(count)) * step - gap);
        return .{ .sizes = sizes, .pos = pos, .total = total };
    }
    var need_intr = false;
    for (0..count) |t| {
        const trk = trackAt(tracks, t, fb);
        sizes[t] = switch (trk) {
            .fixed => |v| @max(0, v),
            .minmax => |mm| @max(0, mm[0]),
            .auto, .fr => 0,
        };
        if (trk == .auto or trk == .minmax or (trk == .fr and !bounded)) need_intr = true;
    }
    if (need_intr) {
        var has_multi = false;
        for (places, 0..) |pl, idx| {
            const start = if (axis == .col) pl.col else pl.row;
            const span = if (axis == .col) pl.col_span else pl.row_span;
            if (span > 1) {
                has_multi = true;
                continue;
            }
            if (span == 0 or start >= count) continue;
            const intr = @max(0, intrinsics[idx]);
            switch (trackAt(tracks, start, fb)) {
                .auto => sizes[start] = @max(sizes[start], intr),
                .minmax => |mm| {
                    sizes[start] = @max(sizes[start], @min(intr, @max(@max(0, mm[0]), mm[1])));
                },
                .fr => if (!bounded) {
                    sizes[start] = @max(sizes[start], intr);
                },
                .fixed => {},
            }
        }
        if (has_multi) for (places, 0..) |pl, idx| {
            const start = if (axis == .col) pl.col else pl.row;
            const span = if (axis == .col) pl.col_span else pl.row_span;
            if (span <= 1 or start + span > count) continue;
            var cur: f32 = gap * @as(f32, @floatFromInt(span - 1));
            for (start..start + span) |t| cur += sizes[t];
            const intr = @max(0, intrinsics[idx]);
            if (intr > cur) distribute(tracks, fb, sizes, start, span, intr - cur, bounded, false);
        };
    }
    if (bounded) {
        var used: f32 = gap * @as(f32, @floatFromInt(count - 1));
        var total_fr: f32 = 0;
        for (0..count) |t| {
            used += sizes[t];
            switch (trackAt(tracks, t, fb)) {
                .fr => |f| total_fr += @max(0, f),
                else => {},
            }
        }
        const rem = @max(0, avail - used);
        if (rem > 0 and total_fr > 0) {
            const unit = rem / total_fr;
            for (0..count) |t| switch (trackAt(tracks, t, fb)) {
                .fr => |f| if (f > 0) {
                    sizes[t] += f * unit;
                },
                else => {},
            };
        } else if (rem > 0) {
            distribute(tracks, fb, sizes, 0, count, rem, true, true);
        }
    }
    var cursor: f32 = 0;
    for (0..count) |t| {
        pos[t] = cursor;
        cursor += sizes[t] + gap;
    }
    return .{ .sizes = sizes, .pos = pos, .total = @max(0, cursor - gap) };
}

fn spanExtent(sizes: []const f32, start: usize, span: usize, gap: f32) f32 {
    if (span == 0 or start >= sizes.len) return 0;
    if (span == 1) return sizes[start];
    const end = @min(sizes.len, start + span);
    var sum: f32 = gap * @as(f32, @floatFromInt((end - start) -| 1));
    for (start..end) |t| sum += sizes[t];
    return sum;
}

pub fn placeAndColumns(
    arena: Allocator,
    spec: *const Spec,
    items: []const Item,
    avail_w: f32,
) Allocator.Error!Layout {
    if (items.len == 0 and spec.columns.len == 0 and spec.rows.len == 0) return .{};
    const cols: usize = @max(@as(usize, 1), spec.columns.len);
    const gap = @max(0, spec.col_gap);
    const places = try arena.alloc(Place, items.len);
    const bounded = avail_w > 0 and std.math.isFinite(avail_w);
    const need_w = spec.columns.len == 0 or for (spec.columns) |trk| {
        if (trk == .auto or trk == .minmax or (trk == .fr and !bounded)) break true;
    } else false;
    const widths: []f32 = if (need_w) try arena.alloc(f32, items.len) else &.{};
    const unit = for (items) |item| {
        if ((item.col_span > 1 and cols > 1) or item.row_span > 1) break false;
    } else true;
    var used_rows: usize = 0;
    if (unit) {
        var r: usize = 0;
        var c: usize = 0;
        for (items, places, 0..) |item, *pl, idx| {
            pl.* = .{ .col = c, .row = r, .col_span = 1, .row_span = 1 };
            if (need_w) widths[idx] = item.intrinsic[0];
            c += 1;
            if (c == cols) c, r = .{ 0, r + 1 };
        }
        used_rows = if (items.len == 0) 0 else (items.len - 1) / cols + 1;
    } else {
        var occupied: std.ArrayList(bool) = .empty;
        var cur_row: usize = 0;
        var cur_col: usize = 0;
        for (items, 0..) |item, idx| {
            const cs: usize = @min(@max(@as(usize, 1), item.col_span), cols);
            const rs: usize = @max(@as(usize, 1), item.row_span);
            var r = cur_row;
            var c = cur_col;
            while (!fitsAt(occupied.items, cols, r, c, rs, cs)) {
                c += 1;
                if (c + cs > cols) c, r = .{ 0, r + 1 };
            }
            const pl: Place = .{ .col = c, .row = r, .col_span = cs, .row_span = rs };
            try markOccupied(arena, &occupied, cols, pl);
            places[idx] = pl;
            if (need_w) widths[idx] = item.intrinsic[0];
            used_rows = @max(used_rows, r + rs);
            cur_col = if (c + cs >= cols) 0 else c + cs;
            cur_row = if (c + cs >= cols) r + 1 else r;
        }
    }
    const rows = @max(spec.rows.len, used_rows);
    const tr = try resolve(arena, spec.columns, cols, .auto, avail_w, gap, places, .col, widths);
    return .{
        .places = places,
        .col_widths = tr.sizes,
        .col_x = tr.pos,
        .cols = cols,
        .rows = rows,
        .width = tr.total,
    };
}

pub fn cellWidth(g: *const Layout, spec: *const Spec, idx: usize) f32 {
    const pl = g.places[idx];
    return spanExtent(g.col_widths, pl.col, pl.col_span, @max(0, spec.col_gap));
}

pub fn finishRows(
    arena: Allocator,
    g: *Layout,
    spec: *const Spec,
    heights: []const f32,
    avail_h: f32,
) Allocator.Error![]Rect {
    const cg = @max(0, spec.col_gap);
    const rg = @max(0, spec.row_gap);
    const fb: Track = if (spec.auto_row > 0) .{ .fixed = spec.auto_row } else .auto;
    const tr = try resolve(arena, spec.rows, g.rows, fb, avail_h, rg, g.places, .row, heights);
    g.row_heights, g.row_y, g.height = .{ tr.sizes, tr.pos, tr.total };
    const frames = try arena.alloc(Rect, g.places.len);
    for (g.places, frames) |pl, *f| {
        f.* = .{
            .x = if (pl.col < g.col_x.len) g.col_x[pl.col] else 0,
            .y = if (pl.row < g.row_y.len) g.row_y[pl.row] else 0,
            .w = spanExtent(g.col_widths, pl.col, pl.col_span, cg),
            .h = spanExtent(g.row_heights, pl.row, pl.row_span, rg),
        };
    }
    return frames;
}

pub fn solve(
    arena: Allocator,
    spec: *const Spec,
    items: []const Item,
    avail_w: f32,
    avail_h: f32,
) Allocator.Error!Result {
    var g = try placeAndColumns(arena, spec, items, avail_w);
    const heights: []const f32 = if (spec.rows.len == 0 and spec.auto_row > 0) &.{} else blk: {
        const hs = try arena.alloc(f32, items.len);
        for (items, hs) |item, *h| h.* = item.intrinsic[1];
        break :blk hs;
    };
    const frames = try finishRows(arena, &g, spec, heights, avail_h);
    return .{
        .frames = frames,
        .width = g.width,
        .height = g.height,
        .cols = g.cols,
        .rows = g.rows,
    };
}

fn expectRect(expected: Rect, actual: Rect) !void {
    inline for (.{ "x", "y", "w", "h" }) |field| {
        try std.testing.expectApproxEqAbs(@field(expected, field), @field(actual, field), 0.001);
    }
}

test "grid solves fixed, fr, auto, and minmax column tracks with gaps and auto_row" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cols = [_]Track{
        .{ .fixed = 80 },
        .{ .auto = {} },
        .{ .minmax = .{ 60, 120 } },
        .{ .fr = 1 },
        .{ .fr = 2 },
    };
    const spec: Spec = .{
        .columns = &cols,
        .col_gap = 10,
        .row_gap = 8,
        .auto_row = 30,
    };
    const items = [_]Item{
        .{ .intrinsic = .{ 40, 20 } },
        .{ .intrinsic = .{ 50, 20 } },
        .{ .intrinsic = .{ 90, 20 } },
        .{ .intrinsic = .{ 10, 20 } },
        .{ .intrinsic = .{ 10, 20 } },
        .{ .intrinsic = .{ 40, 20 } },
    };
    const res = try solve(arena.allocator(), &spec, &items, 560, 0);
    try std.testing.expectEqual(@as(usize, 5), res.cols);
    try std.testing.expectEqual(@as(usize, 2), res.rows);
    try std.testing.expectApproxEqAbs(@as(f32, 560), res.width, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 68), res.height, 0.001);
    try expectRect(.{ .x = 0, .y = 0, .w = 80, .h = 30 }, res.frames[0]);
    try expectRect(.{ .x = 90, .y = 0, .w = 50, .h = 30 }, res.frames[1]);
    try expectRect(.{ .x = 150, .y = 0, .w = 90, .h = 30 }, res.frames[2]);
    try expectRect(.{ .x = 250, .y = 0, .w = 100, .h = 30 }, res.frames[3]);
    try expectRect(.{ .x = 360, .y = 0, .w = 200, .h = 30 }, res.frames[4]);
    try expectRect(.{ .x = 0, .y = 38, .w = 80, .h = 30 }, res.frames[5]);
}

test "grid honors col_span and row_span auto-placement around occupied cells" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cols = [_]Track{ .{ .fr = 1 }, .{ .fr = 1 }, .{ .fr = 1 } };
    const spec: Spec = .{
        .columns = &cols,
        .col_gap = 10,
        .row_gap = 10,
        .auto_row = 40,
    };
    const items = [_]Item{
        .{ .col_span = 1, .row_span = 2 },
        .{ .col_span = 2, .row_span = 1 },
        .{ .col_span = 1, .row_span = 1 },
        .{ .col_span = 1, .row_span = 1 },
        .{ .col_span = 3, .row_span = 1 },
    };
    const res = try solve(arena.allocator(), &spec, &items, 320, 0);
    try std.testing.expectEqual(@as(usize, 3), res.rows);
    try expectRect(.{ .x = 0, .y = 0, .w = 100, .h = 90 }, res.frames[0]);
    try expectRect(.{ .x = 110, .y = 0, .w = 210, .h = 40 }, res.frames[1]);
    try expectRect(.{ .x = 110, .y = 50, .w = 100, .h = 40 }, res.frames[2]);
    try expectRect(.{ .x = 220, .y = 50, .w = 100, .h = 40 }, res.frames[3]);
    try expectRect(.{ .x = 0, .y = 100, .w = 320, .h = 40 }, res.frames[4]);
    try std.testing.expectApproxEqAbs(@as(f32, 140), res.height, 0.001);
}

test "grid distributes free space across minmax tracks and explicit fr rows" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cols = [_]Track{ .{ .minmax = .{ 100, 200 } }, .{ .minmax = .{ 100, 120 } } };
    const rows = [_]Track{ .{ .fixed = 40 }, .{ .fr = 1 }, .{ .fr = 3 } };
    const spec: Spec = .{ .columns = &cols, .rows = &rows, .col_gap = 0, .row_gap = 10 };
    const items = [_]Item{ .{}, .{}, .{}, .{}, .{}, .{} };
    const res = try solve(arena.allocator(), &spec, &items, 300, 260);
    try expectRect(.{ .x = 0, .y = 0, .w = 180, .h = 40 }, res.frames[0]);
    try expectRect(.{ .x = 180, .y = 0, .w = 120, .h = 40 }, res.frames[1]);
    try expectRect(.{ .x = 0, .y = 50, .w = 180, .h = 50 }, res.frames[2]);
    try expectRect(.{ .x = 0, .y = 110, .w = 180, .h = 150 }, res.frames[4]);
}

test "grid auto rows expand for multi-row spanned items" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cols = [_]Track{ .{ .fixed = 100 }, .{ .fixed = 100 } };
    const spec: Spec = .{ .columns = &cols, .row_gap = 10 };
    const items = [_]Item{
        .{ .row_span = 2, .intrinsic = .{ 100, 110 } },
        .{ .intrinsic = .{ 100, 30 } },
        .{ .intrinsic = .{ 100, 30 } },
    };
    const res = try solve(arena.allocator(), &spec, &items, 200, 0);
    try expectRect(.{ .x = 0, .y = 0, .w = 100, .h = 110 }, res.frames[0]);
    try expectRect(.{ .x = 100, .y = 0, .w = 100, .h = 50 }, res.frames[1]);
    try expectRect(.{ .x = 100, .y = 60, .w = 100, .h = 50 }, res.frames[2]);
}

test "grid fast-paths uniform 1x1 grids across 8-col and 16-col relayouts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var items: [40]Item = undefined;
    for (&items) |*it| it.* = .{};
    inline for (.{ 8, 16 }) |n_cols| {
        const cols: [n_cols]Track = @splat(.{ .fr = 1 });
        const spec: Spec = .{ .columns = &cols, .col_gap = 12, .row_gap = 16, .auto_row = 120 };
        const avail_w: f32 = 1600;
        const res = try solve(arena.allocator(), &spec, &items, avail_w, 0);
        const want_rows: usize = (items.len + n_cols - 1) / n_cols;
        const want_w = (avail_w - 12 * @as(f32, n_cols - 1)) / @as(f32, n_cols);
        try std.testing.expectEqual(@as(usize, n_cols), res.cols);
        try std.testing.expectEqual(want_rows, res.rows);
        try std.testing.expectApproxEqAbs(avail_w, res.width, 0.01);
        try std.testing.expectApproxEqAbs(
            @as(f32, @floatFromInt(want_rows)) * 136 - 16,
            res.height,
            0.01,
        );
        for (res.frames, 0..) |fr, idx| {
            const c: f32 = @floatFromInt(idx % n_cols);
            const r: f32 = @floatFromInt(idx / n_cols);
            try expectRect(.{
                .x = c * (want_w + 12),
                .y = r * 136,
                .w = want_w,
                .h = 120,
            }, fr);
        }
    }
}

test "grid handles uniform fixed columns and unbounded fr tracks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const fixed = [_]Track{ .{ .fixed = 90 }, .{ .fixed = 90 }, .{ .fixed = 90 } };
    const fspec: Spec = .{ .columns = &fixed, .col_gap = 10, .row_gap = 8, .auto_row = 50 };
    const items = [_]Item{
        .{ .intrinsic = .{ 30, 10 } },
        .{ .intrinsic = .{ 45, 20 } },
        .{ .intrinsic = .{ 60, 30 } },
        .{ .intrinsic = .{ 75, 40 } },
    };
    const fres = try solve(arena.allocator(), &fspec, &items, 1000, 0);
    try std.testing.expectApproxEqAbs(@as(f32, 290), fres.width, 0.001);
    try expectRect(.{ .x = 200, .y = 0, .w = 90, .h = 50 }, fres.frames[2]);
    try expectRect(.{ .x = 0, .y = 58, .w = 90, .h = 50 }, fres.frames[3]);
    const frs = [_]Track{ .{ .fr = 1 }, .{ .fr = 1 } };
    const uspec: Spec = .{ .columns = &frs, .col_gap = 10, .row_gap = 6 };
    const ures = try solve(arena.allocator(), &uspec, &items, 0, 0);
    try expectRect(.{ .x = 0, .y = 0, .w = 60, .h = 20 }, ures.frames[0]);
    try expectRect(.{ .x = 70, .y = 0, .w = 75, .h = 20 }, ures.frames[1]);
    try expectRect(.{ .x = 0, .y = 26, .w = 60, .h = 40 }, ures.frames[2]);
    try expectRect(.{ .x = 70, .y = 26, .w = 75, .h = 40 }, ures.frames[3]);
}
