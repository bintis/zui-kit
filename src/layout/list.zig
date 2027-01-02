// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const units = @import("../units.zig");
const layout = @import("layout.zig");
const controls = @import("controls.zig");
const motion = @import("motion.zig");
const paint = @import("../paint/paint.zig");
const log = std.log.scoped(.layout);
const list = @This();
const slack: f32 = 0.5;
const crowded: f32 = 2.0 / 3.0;

pub const Geometry = struct {
    cols: u64 = 1,
    pitch: f32 = 0,
    total: u64 = 0,
    extent: f32 = 0,
    cell: f32 = 0,
    gap: f32 = 0,
    head: f32 = 0,
};

pub const HeightCache = struct {
    count: usize = 0,
    default_pitch: f32 = 0,
    gap: f32 = 0,
    custom: bool = false,
    heights: []f32 = &.{},
    bit: []f64 = &.{},

    pub fn deinit(self: *HeightCache, gpa: std.mem.Allocator) void {
        if (self.heights.len != 0) gpa.free(self.heights);
        if (self.bit.len != 0) gpa.free(self.bit);
        self.* = .{};
    }

    pub fn reset(
        self: *HeightCache,
        gpa: std.mem.Allocator,
        total: u64,
        pitch: f32,
        gap: f32,
    ) void {
        const n: usize = @intCast(@min(total, 1_000_000));
        if (n == self.count and pitch == self.default_pitch and gap == self.gap) return;
        if (n > self.heights.len) {
            const nh = gpa.alloc(f32, n) catch |err| return log.warn("height cache: {t}", .{err});
            const nb = gpa.alloc(f64, n + 1) catch |err| {
                gpa.free(nh);
                return log.warn("height cache: {t}", .{err});
            };
            if (self.heights.len != 0) gpa.free(self.heights);
            if (self.bit.len != 0) gpa.free(self.bit);
            self.heights = nh;
            self.bit = nb;
        }
        self.count = n;
        self.default_pitch = pitch;
        self.gap = gap;
        self.custom = false;
    }

    pub fn setHeight(self: *HeightCache, index: u64, h: f32) void {
        if (index >= self.count) return;
        const i: usize = @intCast(index);
        const wanted = @max(0, h) + self.gap;
        const stored = if (self.custom) self.heights[i] else 0;
        const prev: f64 = if (stored > 0) stored else self.default_pitch;
        if (@abs(wanted - prev) < 0.01) return;
        if (!self.custom) {
            @memset(self.heights[0..self.count], 0);
            @memset(self.bit[0 .. self.count + 1], 0);
            self.custom = true;
        }
        self.heights[i] = wanted;
        const delta: f64 = @as(f64, wanted) - prev;
        var k: usize = i + 1;
        while (k <= self.count) : (k += k & (~k +% 1)) self.bit[k] += delta;
    }

    pub fn prefix(self: *const HeightCache, index: u64) f32 {
        const n: usize = @intCast(@min(index, self.count));
        var sum: f64 = @as(f64, @floatFromInt(n)) * self.default_pitch;
        if (self.custom) {
            var k: usize = n;
            while (k > 0) : (k -= k & (~k +% 1)) sum += self.bit[k];
        }
        return @floatCast(@max(0, sum));
    }

    pub fn rowAt(self: *const HeightCache, index: u64) [2]f32 {
        const at = self.prefix(index);
        return .{ at, @max(0, self.prefix(index + 1) - at - self.gap) };
    }

    pub fn totalExtent(self: *const HeightCache) f32 {
        if (self.count == 0) return 0;
        return @max(0, self.prefix(self.count) - self.gap);
    }

    pub fn indexAt(self: *const HeightCache, offset: f32) u64 {
        if (self.count == 0 or !(offset > 0)) return 0;
        if (!self.custom) {
            if (!(self.default_pitch > 0)) return self.count;
            const g: Geometry = .{ .cols = 1, .pitch = self.default_pitch, .total = self.count };
            return list.visible(g, offset, offset)[0];
        }
        var pos: usize = 0;
        var acc: f64 = 0;
        var step = std.math.floorPowerOfTwo(usize, self.count);
        while (step > 0) : (step >>= 1) {
            const next = pos + step;
            if (next > self.count) continue;
            const cand = acc + @as(f64, @floatFromInt(step)) * self.default_pitch + self.bit[next];
            if (@as(f32, @floatCast(@max(0, cand))) <= offset) {
                pos = next;
                acc = cand;
            }
        }
        return pos;
    }

    pub fn visible(self: *const HeightCache, from: f32, to: f32) [2]u64 {
        if (self.count == 0 or to <= 0) return .{ 0, 0 };
        const first = self.indexAt(from);
        const last = @min(self.indexAt(to) + 1, self.count);
        return .{ @min(first, self.count), @max(first, last) };
    }
};

pub const Fit = struct {
    gap: [2]f32,
    main: f32 = 0,
    cross: f32 = 0,
    room: f32,
    wrap: bool = false,
    grow: bool = false,
};

pub fn geometry(wl: *const types.WindowList, fit: Fit) Geometry {
    var cols: u64 = 1;
    var cell = fit.cross;
    if (fit.wrap and fit.cross > 0) {
        const room = fit.room + fit.gap[0];
        const step = fit.cross + fit.gap[0];
        const fits: u64 = if (step > 0) @intFromFloat(@max(0, @floor(room / step))) else 0;
        cols = if (wl.per_row > 0) wl.per_row else @max(1, fits);
        if (fit.grow or wl.per_row > 0) {
            const spaces: f32 = @floatFromInt(cols - 1);
            cell = (fit.room - fit.gap[0] * spaces) / @as(f32, @floatFromInt(cols));
        }
    }
    const total = if (wl.rows > 0) @min(wl.total, @as(u64, wl.rows) * cols) else wl.total;
    const pitch = (if (fit.main > 0) fit.main else wl.estimate) + fit.gap[1];
    const lines: f32 = @floatFromInt(if (total == 0) 0 else (total - 1) / cols + 1);
    const extent = if (lines == 0) 0 else lines * pitch - fit.gap[1];
    return .{
        .cols = cols,
        .pitch = pitch,
        .total = total,
        .extent = extent,
        .cell = cell,
        .gap = fit.gap[0],
        .head = if (wl.columns.len > 0) layout.head_band else 0,
    };
}

pub fn start(g: Geometry, index: u64) f32 {
    return @as(f32, @floatFromInt(index / g.cols)) * g.pitch;
}

pub fn visible(g: Geometry, from: f32, to: f32) [2]u64 {
    if (!(g.pitch > 0) or g.total == 0 or g.cols == 0) return .{ 0, 0 };
    const max_r: f32 = @floatFromInt((g.total - 1) / g.cols + 1);
    const first: u64 = @intFromFloat(@min(@floor(@max(0, from - g.head) / g.pitch), max_r));
    const last: u64 = @intFromFloat(@min(@ceil(@max(0, to - g.head) / g.pitch), max_r));
    return .{ @min(first *| g.cols, g.total), @min(last *| g.cols, g.total) };
}

pub fn rowsAt(e: *const layout.Entry, from: f32, to: f32) [2]u64 {
    return if (e.heights.count != 0) e.heights.visible(from, to) else visible(e.geo, from, to);
}

pub fn leaves(e: *const layout.Entry, end: u64) ?u64 {
    const held = if (e.rows) |old| @max(old.end, end) else end;
    const column = e.geo.cols == 1 and e.heights.count == 0;
    return if (column and held < e.geo.total) held else null;
}

pub fn placed(e: *const layout.Entry) ?layout.Rows {
    var rows = e.rows orelse return null;
    rows.end = e.later orelse rows.end;
    return rows;
}

fn startAt(e: *const layout.Entry, index: u64) f32 {
    return if (e.heights.count != 0) e.heights.prefix(index) else start(e.geo, index);
}

pub fn shiftView(l: *const layout.Layout, e: *layout.Entry, by: f32) void {
    const step = l.snap(by);
    e.scroll[1] += step;
    e.base[1] += step;
    for (&e.reach[1]) |*edge| edge.* += step;
    e.glide[1].from += step;
    e.glide[1].to += step;
}

pub fn cover(
    g: Geometry,
    extent: f32,
    held: [2]u64,
    frames: []const units.Rect,
    top: f32,
    sight: units.Rect,
    eye: units.Rect,
) f32 {
    const lo = @max(0, sight.y - top);
    const hi = @min(extent, sight.y + sight.h - top);
    if (hi <= lo or !(g.pitch > 0)) return 0;
    const cut: f32 = if (held[0] % g.cols == 0) 0 else g.pitch;
    const from: f32 = if (held[0] == 0) 0 else frames[0].y + cut;
    const tail = frames[frames.len - 1];
    const full: f32 = if (held[1] % g.cols == 0) @max(tail.h, g.pitch) else 0;
    const to = if (held[1] >= g.total) extent else tail.y + full;
    const down = from <= lo;
    if (down == (hi <= to)) return 0;
    const bands = @ceil((if (down) hi - to else from - lo) / g.pitch);
    const spare = @floor((if (down) lo - from else to - hi) / g.pitch);
    const here = if (down) sight.y + sight.h > eye.y + eye.h else sight.y < eye.y;
    const shift = g.pitch * (if (here) bands else @min(bands, spare));
    return if (down) shift else -shift;
}

pub fn reach(r: units.Rect, e: *const layout.Entry, path: bool) units.Rect {
    if (r.w <= 0 or r.h <= 0) return r;
    var span = e.reach;
    if (path) {
        for (&span, e.scroll, e.base) |*v, at, to| v.* = .{ @min(at, to), @max(at, to) };
    }
    const lo = [2]f32{ span[0][0] - e.base[0], span[1][0] - e.base[1] };
    const hi = [2]f32{ span[0][1] - e.base[0], span[1][1] - e.base[1] };
    const size = [2]f32{ r.w + hi[0] - lo[0], r.h + hi[1] - lo[1] };
    return .{ .x = r.x + lo[0], .y = r.y + lo[1], .w = size[0], .h = size[1] };
}

pub fn tellFollow(id: []const u8, row: f32, view: [2]f32, frames: []const units.Rect) void {
    var least = row;
    for (frames) |f| least = if (f.h > 0) @min(least, f.h) else least;
    const line = "follow {s}: row {d:.1} high, least row {d:.1} of {d}, view {d:.0}x{d:.0}";
    log.info(line, .{ id, row, least, frames.len, view[0], view[1] });
}

pub fn followRoom(s: *const types.Style, view: [2]f32) [2][2]f32 {
    var out: [2][2]f32 = .{ .{ 0, 0 }, .{ 0, 0 } };
    const f = s.scroll_follow orelse return out;
    if (!f.reach or !(s.scroll_x or s.scroll_y)) return out;
    const a: usize = if (s.scroll_x and !s.scroll_y) 0 else 1;
    out[0][a] = view[a] * f.@"align";
    out[1][a] = view[a];
    return out;
}

pub fn movers(nodes: []const types.Node) u32 {
    var count: u32 = 0;
    for (nodes) |*node| count += @intFromBool(node.style.motion != null);
    return count;
}

pub fn prepare(l: *layout.Layout, nodes: []const types.Node) void {
    l.spare.ensureTotalCapacity(l.gpa, movers(nodes)) catch return;
    for (nodes) |*node| if (node.style.motion != null) {
        l.spare.putAssumeCapacity(layout.hash(0, node.id), .{});
    };
    l.spare.clearRetainingCapacity();
}

pub fn hold(l: *layout.Layout, scene: u32, from: usize) void {
    const sc = l.scenes.getPtr(scene) orelse return;
    defer l.motions.shrinkRetainingCapacity(from);
    sc.ahead = l.gpa.dupe(paint.Motion, l.motions.items[from..]) catch return l.forget(scene);
}

pub fn reveal(l: *layout.Layout, scene: u32, kept: bool) void {
    const sc = l.scenes.getPtr(scene) orelse return;
    const sent = sc.ahead orelse return;
    if (!kept) return renew(l, scene);
    l.motions.appendSlice(l.gpa, sent) catch {
        l.stale = true;
    };
    l.gpa.free(sent);
    sc.ahead = null;
}

pub fn renew(l: *layout.Layout, scene: u32) void {
    const sc = l.scenes.getPtr(scene) orelse return;
    var fresh: @TypeOf(sc.*) = .{};
    var seats = false;
    var entries = sc.map.iterator();
    while (entries.next()) |kv| {
        var e = kv.value_ptr.*;
        if (e.heights.count != 0 or (e.seat == null and e.rows == null)) continue;
        seats = seats or e.seat != null;
        e.heights, e.seen, e.tags = .{ .{}, 0, .{ 0, 0 } };
        fresh.map.put(l.gpa, kv.key_ptr.*, e) catch break;
    }
    l.release(sc);
    sc.* = fresh;
    if (!seats) l.forget(scene);
}

pub const Seat = struct {
    scene: u32,
    key: u64,
    node: u32,
    seen: [3]u64,
    entry: layout.Entry,
};

fn seated(held: *const layout.Entry, s: *const types.Style) ?layout.Entry {
    const led = if (s.scroll_follow) |f| f.enabled and !held.paused else false;
    if (led or held.heights.count != 0) return null;
    var e = held.*;
    for (&e.scroll, &e.glide) |*at, *glide| {
        if (glide.active) at.* = @floatCast(glide.to);
        glide.* = .{};
    }
    if (e.scroll[0] == 0 and e.scroll[1] == 0) return null;
    e.seat = if (s.scroll_y) e.scroll[1] else null;
    e.goal, e.kept, e.base, e.heights = .{ null, e.scroll[1], e.scroll, .{} };
    e.drift, e.jumped, e.locate, e.owes = .{ false, false, false, false };
    return e;
}

pub fn keepSeats(
    l: *const layout.Layout,
    gpa: std.mem.Allocator,
    scene: u32,
    nodes: []const types.Node,
    out: *std.ArrayList(Seat),
) std.mem.Allocator.Error!void {
    const sc = l.scenes.getPtr(scene) orelse return;
    for (nodes, 0..) |*node, n| {
        if (!node.style.scroll_x and !node.style.scroll_y) continue;
        const key = layout.hash(0, node.id);
        const by = seated(sc.map.getPtr(key) orelse continue, node.style) orelse continue;
        for (nodes[n..node.end], n..) |*each, at| {
            if (at != n and each.widget != .window_list) continue;
            const id = layout.hash(0, each.id);
            var e = if (at == n) by else (sc.map.getPtr(id) orelse continue).*;
            const apart = e.under != key and e.under != 0;
            if (at != n and (apart or e.rows == null or e.heights.count != 0)) continue;
            e.seen, e.tags, e.heights = .{ 0, .{ 0, 0 }, .{} };
            const rows = e.rows orelse layout.Rows{ .first = 0, .end = 0 };
            const top = by.scroll[1];
            const r = if (e.under == key)
                rowsAt(&e, top + e.spans[0], top + e.spans[1])
            else
                [2]u64{ rows.first, rows.end };
            try out.append(gpa, .{
                .scene = scene,
                .key = id,
                .node = @intCast(at),
                .seen = .{ r[0], r[1], rows.top },
                .entry = e,
            });
        }
    }
}

pub fn sit(l: *layout.Layout, scene: u32, seat: *const Seat) void {
    const got = l.scenes.getOrPut(l.gpa, scene) catch return;
    if (!got.found_existing) got.value_ptr.* = .{};
    got.value_ptr.map.put(l.gpa, seat.key, seat.entry) catch return;
}

fn geometryIn(c: *layout.Ctx, i: u32, fl: anytype, at: u32) ?Geometry {
    if (i == at) return fl.geo;
    for (c.kids(i), fl.frames) |kid, f| if (kid <= at and at < c.all[kid].end) {
        const pad = layout.padded(c.l, c.all[kid].style);
        const w, const h = .{ f.w - pad[1] - pad[3], f.h - pad[0] - pad[2] };
        return geometryIn(c, kid, c.flow(kid, @max(0, w), @max(0, h)), at);
    };
    return null;
}

pub fn reseat(c: *layout.Ctx, i: u32, fl: anytype) *layout.Entry {
    const id = c.all[i].id;
    const key = layout.hash(0, id);
    for (c.all[i..c.all[i].end], i..) |*node, at| {
        if (node.widget != .window_list) continue;
        const old = c.sc.map.get(layout.hash(0, node.id)) orelse continue;
        const rows = old.rows orelse continue;
        if (old.under != key or old.heights.count != 0) continue;
        const now = geometryIn(c, i, fl, @intCast(at)) orelse continue;
        if (now.cols == old.geo.cols and @abs(now.pitch - old.geo.pitch) <= slack) continue;
        const by = c.entry(i);
        by.seat = by.seat.? + start(now, rows.top) - start(old.geo, rows.top);
    }
    const e = c.entry(i);
    e.scroll[1] = c.l.snap(e.seat.?);
    const line = "scene {d}: {s} takes its kept place {d:.1} of {d:.1}";
    if (c.sc.tick == 1) log.info(line, .{ c.scene, id, e.scroll[1], e.limit[1] });
    return e;
}

pub fn foresee(l: *layout.Layout, now_ns: u64) bool {
    l.paced = now_ns;
    const lead = @as(f64, @floatFromInt(l.lead_ns)) / std.time.ns_per_ms;
    const now = @as(f64, @floatFromInt(now_ns)) / 1e6 + lead;
    var changed = false;
    var scenes = l.scenes.valueIterator();
    while (scenes.next()) |sc| if (sc.ahead == null) {
        var entries = sc.map.valueIterator();
        while (entries.next()) |e| {
            const old = e.rows orelse continue;
            const by = sc.map.getPtr(e.under) orelse continue;
            var to = by.*;
            layout.current(&to, now);
            to.scroll[1] = std.math.clamp(to.scroll[1], 0, to.limit[1]);
            layout.aim(&to, 1, now, e.dense);
            const r = rowsAt(e, to.reach[1][0] + e.spans[0], to.reach[1][1] + e.spans[1]);
            const eye = e.spans[2] + if (to.glide[1].active) to.base[1] else to.scroll[1];
            e.rows = .{ .first = r[0], .end = r[1], .top = rowsAt(e, eye, eye)[0] };
            changed = changed or r[0] != old.first or r[1] != old.end;
        }
    };
    return changed;
}

pub fn eyed(l: *const layout.Layout, scene: u32, id: []const u8) ?[2]u64 {
    const sc = l.scenes.getPtr(scene) orelse return null;
    const e = sc.map.getPtr(layout.hash(0, id)) orelse return null;
    const by = sc.map.getPtr(e.under) orelse return null;
    if (e.rows == null or (by.glide[1].active and by.paused)) return null;
    return rowsAt(e, by.scroll[1] + e.spans[0], by.scroll[1] + e.spans[1]);
}

pub fn barRows(l: *const layout.Layout, scene: u32, id: []const u8, spot: ?f32) ?[2]u64 {
    const sc = l.scenes.getPtr(scene) orelse return null;
    const e = sc.map.getPtr(layout.hash(0, id)) orelse return null;
    const by = sc.map.getPtr(e.under) orelse return null;
    const limit = by.limit[1];
    if (e.rows == null or limit <= 0) return null;
    const far = if (by.scroll[1] + 1 < limit) limit else 0;
    const at = if (spot) |to| std.math.clamp(l.snap(to), 0, limit) else far;
    return rowsAt(e, at + e.spans[0], at + e.spans[1]);
}

pub fn noteRows(e: *layout.Entry, wl: *const types.WindowList) void {
    e.have = .{ 0, std.math.maxInt(u64) };
    if (wl.ranges.len == 0) return;
    const first = wl.ranges[0].start;
    e.have = .{ first, first + wl.ranges[0].len };
}

fn completeAt(l: *const layout.Layout, scene: u32, key: u64, at: f32) bool {
    const sc = l.scenes.getPtr(scene) orelse return true;
    var entries = sc.map.valueIterator();
    while (entries.next()) |e| if (e.under == key) {
        const r = rowsAt(e, at + e.spans[0] + slack, at + e.spans[1] - slack);
        if (r[0] < r[1] and (r[0] < e.have[0] or r[1] > e.have[1])) return false;
    };
    return true;
}

fn nearestTo(l: *const layout.Layout, scene: u32, key: u64, by: *const layout.Entry, to: f32) f32 {
    const sc = l.scenes.getPtr(scene) orelse return to;
    var low, var high = .{ -std.math.inf(f32), std.math.inf(f32) };
    var entries = sc.map.valueIterator();
    while (entries.next()) |e| if (e.under == key) {
        const first, const end = e.have;
        const top = startAt(e, first + e.geo.cols - 1) + e.geo.head - e.spans[0];
        const bottom = startAt(e, end) + e.geo.head - e.spans[1];
        if (first > 0) low = @max(low, top + 2 * slack);
        if (end < e.geo.total) high = @min(high, bottom - 2 * slack);
    };
    if (low > high) return to;
    return std.math.clamp(l.snap(std.math.clamp(to, low, high)), 0, by.limit[1]);
}

pub fn heldGoal(e: *const layout.Entry) ?f32 {
    return if (e.dragged) @min(e.goal orelse return null, e.limit[1]) else null;
}

pub fn nearGoal(e: *const layout.Entry) ?f32 {
    if (e.dragged) return null;
    const goal = e.goal orelse return null;
    return if (@abs(goal - e.scroll[1]) <= layout.room_views * e.view[1]) goal else null;
}

fn placeLacks(l: *const layout.Layout, scene: u32, key: u64, by: *const layout.Entry) bool {
    const to: f32 = if (by.glide[1].active) @floatCast(by.glide[1].to) else by.scroll[1];
    return !completeAt(l, scene, key, by.scroll[1]) or !completeAt(l, scene, key, to);
}

pub fn lacksRows(l: *const layout.Layout, scene: u32) bool {
    const sc = l.scenes.getPtr(scene) orelse return false;
    var entries = sc.map.iterator();
    while (entries.next()) |kv| {
        if (placeLacks(l, scene, kv.key_ptr.*, kv.value_ptr)) return true;
    }
    return false;
}

pub fn owesGoal(l: *const layout.Layout, scene: u32) bool {
    const sc = l.scenes.getPtr(scene) orelse return false;
    var entries = sc.map.valueIterator();
    while (entries.next()) |e| if (e.goal != null) return true;
    return false;
}

pub fn awaitsGoal(l: *const layout.Layout, scene: u32) bool {
    const sc = l.scenes.getPtr(scene) orelse return false;
    var entries = sc.map.iterator();
    while (entries.next()) |kv| {
        const goal = @min(nearGoal(kv.value_ptr) orelse continue, kv.value_ptr.limit[1]);
        if (!completeAt(l, scene, kv.key_ptr.*, goal)) return true;
    }
    return false;
}

pub fn isParked(l: *const layout.Layout, scene: u32, id: []const u8) bool {
    const sc = l.scenes.getPtr(scene) orelse return false;
    const e = sc.map.getPtr(layout.hash(0, id)) orelse return false;
    const by = sc.map.getPtr(e.under) orelse return false;
    return by.goal != null and nearGoal(by) == null;
}

pub fn parkView(l: *layout.Layout, scene: u32) bool {
    const sc = l.scenes.getPtr(scene) orelse return false;
    var stays = false;
    var entries = sc.map.iterator();
    while (entries.next()) |kv| {
        const key, const by = .{ kv.key_ptr.*, kv.value_ptr };
        if (!placeLacks(l, scene, key, by)) continue;
        const glide = &by.glide[1];
        const to: f32 = if (glide.active) @floatCast(glide.to) else by.scroll[1];
        const old = @min(by.kept, by.limit[1]);
        const at = if (completeAt(l, scene, key, old)) old else nearestTo(l, scene, key, by, to);
        if (!completeAt(l, scene, key, at)) continue;
        by.goal, by.seat = .{ by.goal orelse to, null };
        by.scroll[1], glide.active = .{ at, false };
        stays = true;
    }
    l.stale = l.stale or stays;
    return stays;
}

pub fn unparkViews(l: *layout.Layout) void {
    var scenes = l.scenes.valueIterator();
    while (scenes.next()) |sc| {
        var entries = sc.map.valueIterator();
        while (entries.next()) |e| if (e.goal) |goal| if (nearGoal(e) == null) {
            e.scroll[1], e.goal, e.owes = .{ goal, null, true };
            l.stale = true;
        };
    }
}

pub fn advanceGoal(l: *layout.Layout, scene: u32, key: u64, e: *layout.Entry, now: f64) void {
    const goal = @min(nearGoal(e) orelse return, e.limit[1]);
    const there = completeAt(l, scene, key, goal);
    const at = if (there) goal else nearestTo(l, scene, key, e, goal);
    const glide = &e.glide[1];
    const from: f32 = if (glide.active) @floatCast(glide.to) else e.scroll[1];
    if (there) e.goal = null;
    if (at == from) return;
    if (!glide.active) glide.to = from;
    glide.go(now, motion.glide, at, !l.reduced);
    if (l.reduced) e.scroll[1] = at;
    e.drift = true;
}

pub fn leavePlace(l: *const layout.Layout, scene: u32, key: u64, e: *layout.Entry) void {
    if (completeAt(l, scene, key, e.scroll[1])) e.kept = l.snap(e.scroll[1]);
    e.goal, e.seat, e.dragged = .{ null, null, false };
}

fn boundTo(l: *const layout.Layout, scene: u32, key: u64, e: *layout.Entry, to: f32) f32 {
    leavePlace(l, scene, key, e);
    const far = @abs(to - e.scroll[1]) > layout.room_views * e.view[1];
    if (far or completeAt(l, scene, key, to)) return to;
    const at = nearestTo(l, scene, key, e, to);
    if (at != to) e.goal = to;
    return at;
}

pub fn scrollTo(
    l: *layout.Layout,
    scene: u32,
    id: []const u8,
    offset: [2]f32,
    now_ns: u64,
) void {
    const e = l.find(scene, id) orelse return;
    const key = layout.hash(0, id);
    layout.current(e, @as(f64, @floatFromInt(now_ns)) / 1e6);
    const before = e.scroll;
    var moved = false;
    for (0..2) |a| {
        const to = std.math.clamp(l.snap(offset[a]), 0, e.limit[a]);
        if (a == 1 and e.goal == to and !completeAt(l, scene, key, to)) continue;
        if (a == 1) leavePlace(l, scene, key, e);
        moved = moved or e.glide[a].active or to != e.scroll[a];
        e.scroll[a] = to;
        e.glide[a].active = false;
    }
    e.paused, e.dragged = .{ true, true };
    if (moved) l.follow(e, before, now_ns, false, !placeLacks(l, scene, key, e));
}

pub fn scrollBy(
    l: *layout.Layout,
    scene: u32,
    id: []const u8,
    delta: [2]f32,
    lines: ?[2]f32,
    now_ns: u64,
) bool {
    const e = l.find(scene, id) orelse return false;
    const key = layout.hash(0, id);
    const now = @as(f64, @floatFromInt(now_ns)) / 1e6;
    layout.current(e, now);
    const before = e.scroll;
    const glide = lines != null and !l.reduced;
    var moved = false;
    for (0..2) |a| {
        const step = if (lines) |w|
            (if (w[a] != 0) w[a] * e.view[a] / 8 else delta[a])
        else
            delta[a];
        if (step == 0) continue;
        const aimed = if (e.glide[a].active) @as(f32, @floatCast(e.glide[a].to)) else e.scroll[a];
        const cur = if (a == 1) e.goal orelse aimed else aimed;
        const to = std.math.clamp(l.snap(cur + step), 0, e.limit[a]);
        if (to == cur) continue;
        moved = true;
        const at = if (a == 1) boundTo(l, scene, key, e, to) else to;
        if (glide) {
            if (!e.glide[a].active) e.glide[a].to = e.scroll[a];
            e.glide[a].go(now, motion.glide, at, true);
        } else {
            e.scroll[a] = at;
            e.glide[a].active = false;
        }
    }
    if (moved) {
        e.paused = true;
        const whole = e.goal == null and !placeLacks(l, scene, key, e);
        l.follow(e, before, now_ns, glide, whole);
    }
    return moved;
}

pub fn regrid(
    l: *const layout.Layout,
    scene: u32,
    id: []const u8,
    per_row: u32,
    estimate: f32,
) ?[2]u64 {
    const sc = l.scenes.getPtr(scene) orelse return null;
    const e = sc.map.getPtr(layout.hash(0, id)) orelse return null;
    const old = e.rows orelse return null;
    if (old.end <= old.first) return null;
    const held = [2]u64{ old.first, old.end };
    const by = sc.map.getPtr(e.under) orelse return held;
    if (by == e or per_row == 0 or per_row == e.geo.cols) return held;
    by.jumped = true;
    var g, var to = .{ e.geo, by.* };
    g.cols = per_row;
    const share = @as(f32, @floatFromInt(e.geo.cols)) / @as(f32, @floatFromInt(per_row));
    g.cell = (g.cell + g.gap) * share - g.gap;
    if (g.pitch != estimate) g.pitch += g.cell - e.geo.cell;
    const last = g.total -| 1;
    const grown = start(g, last) + g.pitch - start(e.geo, last) - e.geo.pitch;
    to.limit[1] = @max(0, to.limit[1] + grown);
    if (to.seat != null) to.scroll[1] += start(g, old.top) - start(e.geo, old.top);
    to.scroll[1] = @min(to.scroll[1], to.limit[1]);
    layout.aim(&to, 1, 0, e.dense);
    const r = visible(g, to.reach[1][0] + e.spans[0], to.reach[1][1] + e.spans[1]);
    return if (r[1] > r[0]) r else held;
}

pub fn leads(l: *const layout.Layout, e: *const layout.Entry, at_ns: u64) bool {
    if (l.lead_ns == 0 or e.tags[0] == 0 or e.target != null) return false;
    const seen_ms = @as(f64, @floatFromInt(at_ns +| 2 *| l.lead_ns)) / std.time.ns_per_ms;
    for (e.glide, e.scroll, e.reach) |held, still, span| {
        if (held.active and held.velocity != 0) return false;
        var track = held;
        const place = if (held.active) track.get(seen_ms).value else still;
        if (place < span[0] or place > span[1]) return false;
    }
    return true;
}

pub fn leadOf(view: f32, dense: f32) f32 {
    return if (dense > crowded) @min(view / 8 + 1, view / 4) else view / 4;
}

pub fn widen(l: *layout.Layout, again: bool) bool {
    var short = false;
    var scenes = l.scenes.valueIterator();
    while (scenes.next()) |sc| {
        if (sc.wide == sc.tick or sc.ahead != null) continue;
        var entries = sc.map.valueIterator();
        while (entries.next()) |e| {
            const led = e.target != null and !e.paused;
            const fixed = e.seen != sc.tick or e.pinned or led;
            const late = e.later != null;
            if (fixed or (e.rested and !again and !late)) continue;
            const glide = e.glide[1];
            const at: f32 = if (glide.active) @floatCast(glide.to) else e.scroll[1];
            const step = 3 * leadOf(e.view[1], e.dense) / 4;
            const lo, const hi = e.reach[1];
            const wide = lo <= @max(0, at - step) and hi >= @min(e.limit[1], at + step);
            if (wide and !late) continue;
            e.rested, e.jumped = .{ true, false };
            e.way = .{ 0, 0 };
            sc.wide = sc.tick;
            short = true;
        }
    }
    l.stale = l.stale or short;
    return short;
}

fn alike(all: []const types.Node, m: *const types.Node, n: *const types.Node) bool {
    const s = n.style;
    if (m.style != s or m.text_scale != n.text_scale) return false;
    if (m.interactive != n.interactive) return false;
    if (std.meta.activeTag(m.widget) != std.meta.activeTag(n.widget)) return false;
    if ((m.label.len == 0) != (n.label.len == 0)) return false;
    switch (n.widget) {
        .window_list, .custom, .text_area => return false,
        else => {},
    }
    const level = !s.text_wrap and s.writing_mode == .horizontal;
    const sized = n.widget == .text and s.clip and s.full_width and level;
    const measured = controls.labelled(n) or (n.widget == .text and !sized);
    if (!measured or (sized and !all[n.parent].style.clip)) return true;
    return std.mem.eql(u8, m.label, n.label) and std.mem.eql(u8, m.language, n.language);
}

pub fn cutScroll(c: *const layout.Ctx, kids: []const u32, frames: []units.Rect, over: f32) f32 {
    var left = over;
    for (kids, frames, 1..) |kid, *f, rest| if (c.all[kid].style.scroll_y) {
        const less = @min(f.h, left);
        f.h, left = .{ f.h - less, left - less };
        for (frames[rest..]) |*under| under.y -= less;
    };
    return left;
}

pub fn lend(c: *layout.Ctx, a: u32, b: u32) void {
    const ends = [2]u32{ c.all[a].end, c.all[b].end };
    const focus = c.sc.focus;
    const typed = (focus >= a and focus < ends[0]) or (focus >= b and focus < ends[1]);
    if (typed or ends[0] - a != ends[1] - b or c.start[b + 1] == c.start[b]) return;
    if (c.fmemo[c.dmemo[b].slot].n > 0) return;
    for (c.all[a..ends[0]], c.all[b..ends[1]], 0..) |*m, *n, at| {
        if (m.end - a != n.end - b or (at > 0 and m.order != n.order)) return;
        if (!alike(c.all, m, n)) return;
    }
    for (a..ends[0], b..) |from, to| if (c.start[from + 1] > c.start[from]) {
        const held = &c.fmemo[c.dmemo[from].slot];
        const way = &c.fmemo[c.dmemo[to].slot];
        if (held.n == 0) continue;
        way.n, way.free = .{ 1, held.free };
        way.keys[0] = held.keys[held.last];
        way.flows[0] = held.flows[held.last];
    };
}

pub fn indexOf(nodes: []const types.Node, id: []const u8) u32 {
    if (id.len == 0) return types.none;
    for (nodes, 0..) |*node, n| if (std.mem.eql(u8, node.id, id)) return @intCast(n);
    return types.none;
}

pub fn hoverOf(l: *const layout.Layout, scene: u32, nodes: []const types.Node) u32 {
    const host = if (l.host.scene == scene) l.host.id else "";
    return indexOf(nodes, if (l.hover.scene == scene) l.hover.id else host);
}

pub fn outerOf(nodes: []const types.Node, n: u32) u32 {
    var at = nodes[n].parent;
    while (at != types.none and nodes[at].widget != .popup) at = nodes[at].parent;
    return at;
}

pub fn unfolds(c: *const layout.Ctx, n: u32, outer: u32) bool {
    const up = c.all[n].parent;
    if (c.hover >= up and c.hover < c.all[up].end) return true;
    const idle = c.hover == types.none or c.hover == outer;
    return idle and c.sc.map.contains(layout.hash(0, c.all[n].id));
}

fn sideOpen(c: *const layout.Ctx, n: u32) ?bool {
    const node = &c.all[n];
    if (node.widget != .popup or !node.widget.popup.open) return null;
    const outer = outerOf(c.all, n);
    return if (outer == types.none) null else unfolds(c, n, outer);
}

pub const Settled = struct { base: u64 = 0, lit: u64 = 0 };

pub fn settled(
    l: *const layout.Layout,
    scene: u32,
    nodes: []const types.Node,
    boxes: []const layout.Box,
) Settled {
    const sc = l.scenes.getPtr(scene) orelse return .{};
    const pulled = l.touch.popups == .sheet or l.pointed.scene == scene;
    if (pulled or nodes.len != boxes.len) return .{};
    const now = @as(f64, @floatFromInt(units.clock(.MONOTONIC))) / 1e6;
    var rolls = false;
    var lit: u64 = 0;
    var entries = sc.map.valueIterator();
    while (entries.next()) |e| {
        layout.current(e, now);
        const slid = e.pinned and !std.meta.eql(e.base, e.scroll);
        if (e.owes or e.locate or e.goal != null or slid) return .{};
        var place = e.scroll;
        for (&place, e.glide) |*at, glide| if (glide.active) {
            at.* = @floatCast(glide.to);
            rolls = true;
        };
        if (std.meta.eql(e.base, place)) continue;
        if (e.rows != null and @min(e.base[1], place[1]) < layout.head_band) return .{};
        lit = layout.hash(lit, std.mem.asBytes(&place));
    }
    if (rolls and sc.asked == sc.tick) return .{};
    sc.asked = sc.tick;
    var still = true;
    var moves = sc.moves.valueIterator();
    while (moves.next()) |s| {
        if (s.cpu or s.looped) return .{};
        if (std.mem.indexOfScalar(bool, &s.layout.active, true) != null) return .{};
        const enters = s.enters(now);
        if (enters and (s.exiting or s.sent.opacity <= 0.001)) return .{};
        still = still and !enters and !s.hover.active;
    }
    var fonts: u32 = 0;
    var c: layout.Ctx = undefined;
    c.sc, c.all, c.hover = .{ sc, nodes, hoverOf(l, scene, nodes) };
    sc.hover = c.hover;
    for (nodes, boxes, 0..) |*node, *box, n| {
        if (node.widget == .custom and node.widget.custom.measure != null) return .{};
        if (sideOpen(&c, @intCast(n))) |on| lit = layout.hash(lit, std.mem.asBytes(&on));
        if (node.style.motion) |m| if (m.hover) |*h| if (c.hovered(@intCast(n), h.ancestor)) {
            lit = layout.hash(lit, std.mem.asBytes(&n));
        };
        if (node.label.len == 0) continue;
        fonts = l.texts.revision;
        l.texts.touch(box.text);
    }
    const flags = [_]u32{ @intFromBool(l.reduced), @intFromBool(l.touch.hover) };
    const marks = [_]u32{ sc.tick, sc.wide, fonts, @backingInt(l.table) } ++ flags;
    const r = l.screen;
    const sizes = l.safeInsets() ++ l.insets ++ l.grid ++
        [_]f32{ r.x, r.y, r.w, r.h, l.zoom, l.scale, l.touch.min_press_pt };
    var sum = layout.hash(layout.hash(0, std.mem.asBytes(&marks)), std.mem.asBytes(&sizes));
    sum = layout.hash(sum, if (l.focus.scene == scene) l.focus.id else "");
    const base = sum | 1;
    still = still and !rolls;
    return .{ .base = base, .lit = if (still) layout.hash(base, std.mem.asBytes(&lit)) | 1 else 0 };
}

pub fn relight(
    l: *layout.Layout,
    scene: u32,
    nodes: []const types.Node,
    boxes: []layout.Box,
    at_ns: u64,
) bool {
    const sc = l.scenes.getPtr(scene) orelse return false;
    if (sc.ahead != null) return false;
    var c: layout.Ctx = undefined;
    c.l, c.sc, c.all, c.scene = .{ l, sc, nodes, scene };
    c.at_ns, c.now, c.hover = .{ at_ns, @as(f64, @floatFromInt(at_ns)) / 1e6, sc.hover };
    for ([_]bool{ false, true }) |go| for (nodes, 0..) |*node, n| {
        if (node.widget == .popup) {
            const on = sideOpen(&c, @intCast(n)) orelse continue;
            if (on != boxes[n].shown) return false;
            continue;
        }
        const m = node.style.motion orelse continue;
        const h = m.hover orelse continue;
        const s = sc.moves.getPtr(layout.hash(0, node.id)) orelse continue;
        const bare = h.opacity != null and !l.touch.hover;
        const hot = bare or c.hovered(@intCast(n), h.ancestor);
        if (hot == s.hovered and !s.hover.active) continue;
        const z = if (node.style.paint) |p| p.z_index else 0;
        if (h.z_index > z or m.exiting or m.timeline != null) return false;
        if (!go) {
            if (h.translation) |by| if (!rides(l, nodes[n..node.end], by)) return false;
            continue;
        }
        const was = s.view(m, node.style, motion.far_ms, l.reduced).translation;
        const when: motion.Moment = .{ .now = c.now, .reduced = l.reduced, .hovered = hot };
        const pose = s.step(m, node.style, s.aimed(), when);
        const calm = pose.active == 0;
        const goal = if (calm) pose else s.view(m, node.style, motion.far_ms, l.reduced);
        c.launch(s, m, .{ pose, goal }, c.sinkOf(node));
        const to = goal.translation;
        if (!std.meta.eql(was, to))
            carry(sc.frames.items, nodes, boxes, n, .{ to[0] - was[0], to[1] - was[1] });
        if (!boxes[n].shown) s.sent = .{};
        for (n..node.end) |k| {
            const up = nodes[k].parent;
            const under = up != types.none and boxes[up].hidden;
            boxes[k].hidden = under or c.faded(@intCast(k));
        }
    };
    bringIn(l, scene, nodes, boxes, at_ns);
    return true;
}

fn rides(l: *const layout.Layout, nodes: []const types.Node, by: [2]f32) bool {
    const even = l.snap(by[0]) == by[0] and l.snap(by[1]) == by[1];
    for (nodes) |*node| {
        const s = node.style;
        if (node.widget == .popup or node.widget == .window_list) return false;
        if (s.scroll_x or s.scroll_y or s.sticky != null or s.drag_close) return false;
        if (s.rotation != null and !even) return false;
    }
    return true;
}

fn roomOf(nodes: []const types.Node, boxes: []const layout.Box, n: usize) units.Rect {
    const up = nodes[n].parent;
    const local = boxes[up].local;
    return if (nodes[up].style.clip) local.overlap(boxes[up].rect) else local;
}

fn carry(
    frames: []layout.Frame,
    nodes: []const types.Node,
    boxes: []layout.Box,
    n: usize,
    by: [2]f32,
) void {
    const end = nodes[n].end;
    for (boxes[n..end], n..) |*box, k| {
        box.rect.x += by[0];
        box.rect.y += by[1];
        if (k == n) continue;
        const up = nodes[k].parent;
        const clip = boxes[up].clip;
        box.clip = if (nodes[up].style.clip) clip.overlap(boxes[up].rect) else clip;
        if (nodes[k].style.motion == null) box.local = roomOf(nodes, boxes, k);
    }
    for (frames) |*f| if (f.node >= n and f.node < end) {
        if (f.motion and f.node != n) f.clip = layout.bounded(roomOf(nodes, boxes, f.node));
        if (f.motion) continue;
        f.pivot[4] += by[0];
        f.pivot[5] += by[1];
    };
}

fn bringIn(
    l: *const layout.Layout,
    scene: u32,
    nodes: []const types.Node,
    boxes: []layout.Box,
    at_ns: u64,
) void {
    const frames = l.frames(scene);
    var last = types.none;
    var by: [2]f32 = .{ 0, 0 };
    for (boxes) |*box| if (box.ahead and box.shown) {
        var at = box.frame;
        while (at != types.none and !frames[at].scroll) at = frames[at].parent;
        if (at == types.none) continue;
        if (at != last) by = l.drift(scene, frames[at], &nodes[frames[at].node], at_ns);
        last = at;
        var spot = box.rect;
        spot.x += by[0];
        spot.y += by[1];
        const seen = spot.overlap(box.clip);
        box.ahead = !(seen.w > 0 and seen.h > 0);
    };
}

test "the first layout of a grid gives per_row columns that fill the width" {
    const widths = [_]f32{ 1900, 1200 };
    const counts = [_]u32{ 8, 5, 12 };
    for (widths) |room| for (counts) |count| for ([_]f32{ 1, 150, 96 }) |stale| {
        const wl: types.WindowList = .{
            .generation = 1,
            .total = 100,
            .ranges = &.{},
            .estimate = 240,
            .rows = 0,
            .per_row = count,
            .anchor = null,
        };
        const g = geometry(&wl, .{
            .gap = @splat(24),
            .main = 240,
            .cross = stale,
            .room = room,
            .wrap = true,
        });
        try std.testing.expectEqual(@as(u64, count), g.cols);
        try std.testing.expectApproxEqAbs(
            room,
            g.cell * @as(f32, @floatFromInt(count)) + 24 * @as(f32, @floatFromInt(count - 1)),
            0.01,
        );
    };
}

test "a resize keeps the anchor item visible and no part edge starts a row" {
    for ([_]u32{ 8, 12 }) |count| {
        const wl: types.WindowList = .{
            .generation = 1,
            .total = 5000,
            .ranges = &.{},
            .estimate = 240,
            .rows = 0,
            .per_row = count,
            .anchor = null,
        };
        const g = geometry(&wl, .{
            .gap = @splat(24),
            .main = 240,
            .cross = 1,
            .room = 1200,
            .wrap = true,
        });
        const top = start(g, 950);
        const seen = visible(g, top, top + 700);
        try std.testing.expect(seen[0] <= 950 and 950 < seen[1]);
        try std.testing.expectEqual(@as(u64, 0), seen[0] % count);
        try std.testing.expectEqual(@as(u64, 0), seen[1] % count);
        try std.testing.expectEqual(start(g, 96 - 96 % count), start(g, 99));
        try std.testing.expectEqual(start(g, 100 - 100 % count), start(g, 100));
    }
}

pub fn flat(total: u64, rows: u32) types.WindowList {
    return .{
        .generation = 1,
        .total = total,
        .ranges = &.{},
        .estimate = 20,
        .rows = rows,
        .per_row = 0,
        .anchor = null,
    };
}

test "a single column takes its pitch from the row height and caps the rows" {
    const wl = flat(100, 10);
    const g = geometry(&wl, .{ .gap = @splat(4), .main = 30, .room = 500 });
    try std.testing.expectEqual(@as(u64, 1), g.cols);
    try std.testing.expectEqual(@as(u64, 10), g.total);
    try std.testing.expectEqual(@as(f32, 34), g.pitch);
    try std.testing.expectEqual(@as(f32, 336), g.extent);
    try std.testing.expectEqual(@as(f32, 102), start(g, 3));
}

test "a row without a height uses the estimate and an empty list has no extent" {
    const g = geometry(&flat(100, 0), .{ .gap = @splat(4), .room = 500 });
    try std.testing.expectEqual(@as(f32, 24), g.pitch);
    try std.testing.expectEqual(@as(f32, 2396), g.extent);
    const empty = geometry(&flat(0, 0), .{ .gap = @splat(4), .main = 30, .room = 500 });
    try std.testing.expectEqual(@as(f32, 0), empty.extent);
}

test "a wrapping grid counts columns with the column gap, steps rows by the row gap, grows cells" {
    const wl = flat(100, 0);
    const fixed = geometry(&wl, .{ .gap = .{ 10, 20 }, .cross = 100, .room = 350, .wrap = true });
    try std.testing.expectEqual(@as(u64, 3), fixed.cols);
    try std.testing.expectEqual(@as(f32, 100), fixed.cell);
    try std.testing.expectEqual(@as(f32, 40), fixed.pitch);
    try std.testing.expectEqual(@as(f32, 1340), fixed.extent);
    try std.testing.expectEqual(@as(f32, 80), start(fixed, 7));
    const grown = geometry(&wl, .{
        .gap = @splat(10),
        .cross = 100,
        .room = 350,
        .wrap = true,
        .grow = true,
    });
    try std.testing.expectEqual(@as(u64, 3), grown.cols);
    try std.testing.expectEqual(@as(f32, 110), grown.cell);
}

test "the visible range follows the offsets and stays inside the list" {
    const g = geometry(&flat(100, 10), .{ .gap = @splat(4), .main = 30, .room = 500 });
    try std.testing.expectEqual([2]u64{ 0, 3 }, visible(g, 0, 100));
    try std.testing.expectEqual([2]u64{ 1, 3 }, visible(g, 35, 70));
    try std.testing.expectEqual([2]u64{ 0, 1 }, visible(g, -50, 10));
    try std.testing.expectEqual([2]u64{ 0, 10 }, visible(g, 0, 100000));
    try std.testing.expectEqual([2]u64{ 0, 0 }, visible(.{}, 0, 100));
    var table = flat(100, 10);
    table.columns = &.{.{ .label = "Title", .sort = 1 }};
    const headed = geometry(&table, .{ .gap = @splat(4), .main = 30, .room = 500 });
    try std.testing.expectEqual([2]u64{ 0, 2 }, visible(headed, 35, 70));
}

test "the rows built for a window list follow the view and not the length of the list" {
    const fixtures = @import("../fixtures.zig");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    var built: [2]u64 = undefined;
    for ([_]u64{ 1_000, 100_000 }, &built) |total, *count| {
        const l = try layout.Layout.open(std.testing.allocator, undefined);
        defer l.close();
        var all = [_]types.Node{
            fixtures.node("wrap", .container, &wrap),
            fixtures.node("list", .{ .window_list = flat(total, 0) }, &.{ .full_width = true }),
        };
        all[0].end = 2;
        all[1].parent = 0;
        all[1].end = 2;
        const task: layout.Arrange = .{
            .scene = 1,
            .list = &all,
            .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
            .now_ns = 0,
        };
        _ = l.arrange(arena.allocator(), task);
        l.scrollTo(1, "wrap", .{ 0, 10_000 }, 0);
        _ = l.arrange(arena.allocator(), task);
        const rows = l.rows(1, "list").?;
        try std.testing.expect(rows.first > 0 and rows.end > rows.first);
        count.* = rows.end - rows.first;
        const by = l.find(1, "wrap").?;
        by.glide[1].active = true;
        try std.testing.expect(l.eyed(1, "list") == null);
        by.paused = false;
        try std.testing.expect(l.eyed(1, "list") != null);
        try std.testing.expectEqual(total, barRows(l, 1, "list", null).?[1]);
        const landed = barRows(l, 1, "list", 10_000).?;
        try std.testing.expectEqual([2]u64{ rows.first, rows.end }, landed);
    }
    try std.testing.expectEqual(built[0], built[1]);
    try std.testing.expect(built[1] <= 3 * 400 / 20 + 4);
}

test "a change of the column count gives the rows that the next layout shows" {
    const fixtures = @import("../fixtures.zig");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const wrap: types.Style = .{ .width = 1000, .height = 400, .scroll_y = true };
    const lines: types.Style = .{ .row = true, .wrap = true, .full_width = true, .gap = 10 };
    const tiles = [_]types.Style{
        .{ .full_width = true, .square = true },
        .{ .full_width = true, .height = 100 },
    };
    const steps = [_][2]u32{ .{ 8, 16 }, .{ 8, 4 }, .{ 16, 8 } };
    for (&tiles, [_]f32{ 240, 110 }) |*tile, estimate| for ([_]u64{ 30, 70, 1000 }) |total| {
        for ([_]f32{ 0, 2000, 1e6 }) |at| for (steps) |step| {
            const l = try layout.Layout.open(std.testing.allocator, undefined);
            defer l.close();
            var wl = flat(total, 0);
            wl.per_row, wl.estimate = .{ step[0], estimate };
            var all = [_]types.Node{
                fixtures.node("wrap", .container, &wrap),
                fixtures.node("list", .{ .window_list = wl }, &lines),
                fixtures.node("tile", .container, tile),
            };
            for (&all) |*node| node.end = 3;
            all[1].parent, all[2].parent = .{ 0, 1 };
            const task: layout.Arrange = .{
                .scene = 1,
                .list = &all,
                .area = .{ .x = 0, .y = 0, .w = 1000, .h = 500 },
                .now_ns = 0,
            };
            _ = l.arrange(arena.allocator(), task);
            l.scrollTo(1, "wrap", .{ 0, at }, 0);
            _ = l.arrange(arena.allocator(), task);
            const told = regrid(l, 1, "list", step[1], estimate).?;
            all[1].widget.window_list.per_row = step[1];
            _ = l.arrange(arena.allocator(), task);
            const shown = l.rows(1, "list").?;
            try std.testing.expectEqual([2]u64{ shown.first, shown.end }, told);
        };
    };
}

test "a kept seat puts a new scene at its scroll place in its first layout" {
    const fixtures = @import("../fixtures.zig");
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const wrap: types.Style = .{ .width = 1000, .height = 400, .scroll_y = true };
    const lines: types.Style = .{ .row = true, .wrap = true, .full_width = true, .gap = 10 };
    const tile: types.Style = .{ .full_width = true, .height = 100 };
    const l = try layout.Layout.open(gpa, undefined);
    defer l.close();
    var wl = flat(1000, 0);
    wl.per_row, wl.estimate = .{ 8, 110 };
    var all = [_]types.Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("list", .{ .window_list = wl }, &lines),
        fixtures.node("tile", .container, &tile),
    };
    for (&all) |*node| node.end = 3;
    all[1].parent, all[2].parent = .{ 0, 1 };
    var task: layout.Arrange = .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 1000, .h = 500 },
        .now_ns = 0,
    };
    _ = l.arrange(arena.allocator(), task);
    var seats: std.ArrayList(Seat) = .empty;
    defer seats.deinit(gpa);
    try keepSeats(l, gpa, 1, &all, &seats);
    try std.testing.expectEqual(0, seats.items.len);
    l.scrollTo(1, "wrap", .{ 0, 2225 }, 0);
    _ = l.arrange(arena.allocator(), task);
    const left = l.rows(1, "list").?;
    try keepSeats(l, gpa, 1, &all, &seats);
    try std.testing.expectEqual(2, seats.items.len);
    const seen = seats.items[1].seen;
    try std.testing.expect(seen[0] <= 160 and seen[1] >= 192 and seen[2] == left.top);
    l.forget(1);
    task.scene = 2;
    for (seats.items) |*seat| sit(l, 2, seat);
    all[1].widget.window_list.total = 8;
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(0, l.find(2, "wrap").?.scroll[1]);
    all[1].widget.window_list.total = 1000;
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(2225, l.find(2, "wrap").?.scroll[1]);
    try std.testing.expectEqual(left.top, l.rows(2, "list").?.top);
    renew(l, 2);
    all[1].widget.window_list.per_row = 4;
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(4425, l.find(2, "wrap").?.scroll[1]);
    try std.testing.expectEqual(left.top, l.rows(2, "list").?.top);
    l.scrollTo(2, "wrap", .{ 0, 500 }, 0);
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(500, l.find(2, "wrap").?.scroll[1]);
    renew(l, 2);
    try std.testing.expect(l.find(2, "wrap") == null);
}

test "a crowded grid at rest gets one wheel notch past its view, a sparse grid a quarter view" {
    const fixtures = @import("../fixtures.zig");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const wrap: types.Style = .{ .width = 1000, .height = 400, .scroll_y = true };
    const lines: types.Style = .{ .row = true, .wrap = true, .full_width = true, .gap = 10 };
    const tile: types.Style = .{ .full_width = true, .height = 100 };
    for ([_]u32{ 1, 8 }, [_]f32{ 100, 51 }) |per_row, lead| {
        const l = try layout.Layout.open(std.testing.allocator, undefined);
        defer l.close();
        var wl = flat(1000, 0);
        wl.per_row, wl.estimate = .{ per_row, 110 };
        var all: [14]types.Node = @splat(fixtures.node("part", .container, &fixtures.plain));
        all[0] = fixtures.node("wrap", .container, &wrap);
        all[1] = fixtures.node("list", .{ .window_list = wl }, &lines);
        all[2] = fixtures.node("tile", .container, &tile);
        for (all[0..3]) |*node| node.end = all.len;
        all[1].parent, all[2].parent = .{ 0, 1 };
        for (all[3..], 4..) |*node, end| {
            node.parent = 2;
            node.end = @intCast(end);
        }
        const task: layout.Arrange = .{
            .scene = 1,
            .list = &all,
            .area = .{ .x = 0, .y = 0, .w = 1000, .h = 500 },
            .now_ns = 0,
        };
        _ = l.arrange(arena.allocator(), task);
        try std.testing.expect(l.widen(true));
        l.stale = false;
        _ = l.arrange(arena.allocator(), task);
        const by = l.find(1, "wrap").?;
        try std.testing.expectApproxEqAbs(lead, by.reach[1][1], 0.01);
        try std.testing.expect(!l.widen(true) and !l.stale);
        try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, 1 }, 0) and !l.stale);
    }
}

test "a tile takes the flow of an equal tile and a tile that differs keeps its own frames" {
    const fixtures = @import("../fixtures.zig");
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const texts = try @import("../text/text.zig").Text.open(gpa, undefined);
    defer texts.close();
    const l = try layout.Layout.open(gpa, texts);
    defer l.close();
    const lines: types.Style = .{ .row = true, .wrap = true, .full_width = true };
    const wide: types.Style = .{ .full_width = true };
    const near: types.Style = .{ .row = true, .gap = 4 };
    const far: types.Style = .{ .row = true, .gap = 40 };
    const Part = struct {
        label: []const u8 = "Blue",
        language: []const u8 = "",
        scale: f32 = 1,
        row: *const types.Style = &near,
    };
    const pairs = [_][2]Part{
        .{ .{}, .{} },
        .{ .{}, .{ .label = "A longer title" } },
        .{ .{}, .{ .scale = 2 } },
        .{ .{}, .{ .row = &far } },
        .{ .{ .label = "" }, .{ .label = "", .language = "ja" } },
    };
    var wl = flat(2, 0);
    wl.per_row = 2;
    for (pairs, 0..) |pair, at| {
        var all: [9]types.Node = undefined;
        all[0] = fixtures.node("list", .{ .window_list = wl }, &lines);
        all[0].end = all.len;
        for (pair, 0..) |part, nth| {
            const base: u32 = @intCast(1 + 4 * nth);
            const tile = all[base..][0..4];
            tile.* = .{
                fixtures.node("tile", .container, &wide),
                fixtures.node("row", .container, part.row),
                fixtures.node("title", .{ .text = "" }, &fixtures.plain),
                fixtures.node("mark", .{ .text = "" }, &fixtures.plain),
            };
            const ups = [_]u32{ 0, base, base + 1, base + 1 };
            for (tile, ups, [_]u32{ 4, 4, 3, 4 }) |*n, up, end| {
                n.parent, n.end = .{ up, base + end };
            }
            tile[0].row = nth;
            tile[2].label, tile[2].language = .{ part.label, part.language };
            tile[2].text_scale = part.scale;
            tile[3].label = "x";
        }
        var lone = [_]types.Node{all[0]} ++ all[5..9].*;
        lone[0].end = lone.len;
        lone[1].row = 0;
        for (lone[1..]) |*n| n.parent, n.end = .{ n.parent -| 4, n.end - 4 };
        var task: layout.Arrange = .{
            .scene = 1,
            .list = &all,
            .area = .{ .x = 0, .y = 0, .w = 400, .h = 300 },
            .now_ns = 0,
        };
        const boxes = l.arrange(arena.allocator(), task);
        task.scene, task.list = .{ 2, &lone };
        const apart = l.arrange(arena.allocator(), task);
        for (boxes[6..], apart[2..]) |*got, *own| {
            var want = own.rect;
            want.x += boxes[5].rect.x - apart[1].rect.x;
            try fixtures.expectRect(want, got.rect);
        }
        var spans = [_]u32{ 0, 2, 3, 5, 5, 5, 6, 8, 8, 8 };
        var memos: [9]@typeInfo(@FieldType(layout.Ctx, "dmemo")).pointer.child = @splat(.{});
        var ways: [5]@typeInfo(@FieldType(layout.Ctx, "fmemo")).pointer.child = @splat(.{});
        for ([_]usize{ 1, 2, 5, 6 }, 1..) |n, slot| memos[n].slot = @intCast(slot);
        for (ways[1..3], [_]f32{ 10, 20 }) |*way, extent| {
            way.n, way.keys[0] = .{ 1, .{ 200, 0 } };
            way.flows[0] = .{ .extent = extent };
        }
        var c: layout.Ctx = undefined;
        c.all, c.sc = .{ &all, l.scenes.getPtr(1).? };
        c.start, c.dmemo, c.fmemo = .{ &spans, &memos, &ways };
        lend(&c, 1, 5);
        for (ways[1..3], ways[3..]) |*held, *got| {
            try std.testing.expectEqual(@intFromBool(at == 0), got.n);
            if (at == 0) try std.testing.expectEqual(held.flows[0].extent, got.flows[0].extent);
        }
    }
}

test "HeightCache tracks variable heights, prefix sums, and visible windows in O(log n)" {
    var hc: HeightCache = .{};
    defer hc.deinit(std.testing.allocator);
    hc.reset(std.testing.allocator, 1000, 44, 4);
    try std.testing.expectApproxEqAbs(@as(f32, 0), hc.prefix(0), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 440), hc.prefix(10), 0.01);
    hc.setHeight(2, 120);
    hc.setHeight(5, 200);
    try std.testing.expectApproxEqAbs(@as(f32, 88), hc.prefix(2), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 88 + 124), hc.prefix(3), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 88 + 124 + 88 + 204), hc.prefix(6), 0.01);
    try std.testing.expectEqual(@as(u64, 2), hc.indexAt(150));
    try std.testing.expectEqual(@as(u64, 5), hc.indexAt(400));
    const vis = hc.visible(100, 450);
    try std.testing.expectEqual([2]u64{ 2, 6 }, vis);
    try std.testing.expectApproxEqAbs(@as(f32, 1000 * 44 + 80 + 160 - 4), hc.totalExtent(), 0.1);
}

test "HeightCache fast-paths uniform rows and lifts shrunken rows cleanly" {
    var hc: HeightCache = .{};
    defer hc.deinit(std.testing.allocator);
    hc.reset(std.testing.allocator, 10_000, 44, 4);
    hc.setHeight(0, 40);
    hc.setHeight(500, 40);
    try std.testing.expect(!hc.custom);
    try std.testing.expectEqual(@as(u64, 0), hc.indexAt(0));
    try std.testing.expectEqual(@as(u64, 2), hc.indexAt(88));
    try std.testing.expectEqual(@as(u64, 1), hc.indexAt(87.5));
    try std.testing.expectEqual([2]u64{ 2, 3 }, hc.visible(88, 88));
    try std.testing.expectEqual(@as(u64, 10_000), hc.indexAt(1e9));
    try std.testing.expectApproxEqAbs(@as(f32, 10_000 * 44 - 4), hc.totalExtent(), 0.1);
    hc.setHeight(0, 16);
    try std.testing.expect(hc.custom);
    try std.testing.expectEqual(@as(usize, 10_000), hc.heights.len);
    try std.testing.expectApproxEqAbs(@as(f32, 20), hc.prefix(1), 0.01);
    try std.testing.expectEqual(@as(u64, 0), hc.indexAt(15));
    try std.testing.expectEqual(@as(u64, 1), hc.indexAt(20));
    try std.testing.expectEqual(@as(u64, 2), hc.indexAt(64));
    hc.reset(std.testing.allocator, 500, 30, 2);
    try std.testing.expect(!hc.custom);
    try std.testing.expectApproxEqAbs(@as(f32, 300), hc.prefix(10), 0.01);
    try std.testing.expectEqual(@as(u64, 10), hc.indexAt(300));
    try std.testing.expectApproxEqAbs(@as(f32, 500 * 30 - 2), hc.totalExtent(), 0.1);
}
