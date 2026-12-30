// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
pub const hash = std.hash.Wyhash.hash;
const types = @import("../types.zig");
const features = @import("../features.zig");
const tokens = @import("../tokens.zig");
const units = @import("../units.zig");
const text = @import("../text/text.zig");
const controls = @import("controls.zig");
pub const grid = @import("grid.zig");
const list = @import("list.zig");
const motion = @import("motion.zig");
const paint = @import("../paint/paint.zig");
const Sheet = @import("../overlays/sheet.zig").Sheet;

const Allocator = std.mem.Allocator;
const Rect = units.Rect;
const Node = types.Node;
const inf = std.math.inf(f32);
pub const built_slack_views: f32 = 1.25;
pub const room_views: f32 = 2;
const unknown: u8 = 3;
const lost: [2]f32 = @splat(std.math.nan(f32));

pub const Error = Allocator.Error;
pub const Rows = struct { first: u64, end: u64, top: u64 = 0 };
pub const Box = struct {
    rect: Rect = .{},
    clip: Rect = .{},
    content: [2]f32 = .{ 0, 0 },
    scroll: [2]f32 = .{ 0, 0 },
    layer: i32 = 0,
    shown: bool = false,
    hidden: bool = false,
    away: bool = false,
    ahead: bool = false,
    local: Rect = unbounded,
    round: f32 = 0,
    frame: u32 = types.none,
    own: u32 = types.none,
    text: u64 = 0,
    unstuck: bool = false,
    least: f32 = 0,
    sheet: bool = false,

    pub fn pressArea(b: Box) Rect {
        const w = @max(b.rect.w, b.least);
        const h = @max(b.rect.h, b.least);
        const r = b.rect;
        return .{ .x = r.x - (w - r.w) / 2, .y = r.y - (h - r.h) / 2, .w = w, .h = h };
    }
};
pub const Frame = struct {
    tag: u32,
    parent: u32,
    node: u32,
    clip: ?Rect = null,
    round: f32 = 0,
    pivot: [6]f32 = .{ 1, 0, 0, 1, 0, 0 },
    scroll: bool = false,
    motion: bool = false,
    exit: ?types.Transition = null,
};
pub const Arrange = struct {
    scene: u32,
    list: []const Node,
    area: Rect,
    now_ns: u64,
    placing: bool = true,
    sheet: ?f32 = null,
    sheet_bottom: f32 = 0,
    stamp: ?*const fn (node: *const Node) u64 = null,
};
pub const Pointed = struct {
    scene: u32 = 0,
    key: u64 = 0,
    at: [2]f32 = .{ 0, 0 },
    shown: bool = false,
};
pub const unbounded: Rect = .{ .x = -1e9, .y = -1e9, .w = 2e9, .h = 2e9 };
pub const head_band: f32 = 33;

const plain: types.Paint = .{};
const popup_pad: f32 = 6;
const popup_gap: f32 = 6;
const submenu_gap: f32 = 2;
const above_page: i32 = 2000;
const sheet_share: f32 = 0.72;

pub const Entry = struct {
    seen: u32 = 0,
    seat: ?f32 = null,
    scroll: [2]f32 = .{ 0, 0 },
    limit: [2]f32 = .{ 0, 0 },
    view: [2]f32 = .{ 0, 0 },
    glide: [2]motion.Track = .{ .{}, .{} },
    paused: bool = false,
    jumped: bool = false,
    rested: bool = false,
    away: bool = false,
    locate: bool = false,
    follow: u64 = 0,
    resumed: u64 = 0,
    anchor: u64 = 0,
    generation: u64 = std.math.maxInt(u64),
    rows: ?Rows = null,
    have: [2]u64 = .{ 0, std.math.maxInt(u64) },
    goal: ?f32 = null,
    kept: f32 = 0,
    base: [2]f32 = .{ 0, 0 },
    reach: [2][2]f32 = .{ .{ 0, 0 }, .{ 0, 0 } },
    way: [2]f32 = .{ 0, 0 },
    pace: [2]f32 = .{ 0, 0 },
    tags: [2]u32 = .{ 0, 0 },
    drift: bool = false,
    pitch: f32 = 0,
    room: f32 = 0,
    geo: list.Geometry = .{},
    under: u64 = 0,
    later: ?u64 = null,
    spans: [3]f32 = @splat(0),
    pinned: bool = false,
    owes: bool = false,
    nodes: u32 = 0,
    dense: f32 = 0,
    axis: u1 = 1,
    target: ?[2]f32 = null,
    heights: list.HeightCache = .{},
};

const Scene = struct {
    map: std.HashMapUnmanaged(u64, Entry, units.Hashed, 80) = .empty,
    moves: std.HashMapUnmanaged(u64, motion.State, units.Hashed, 80) = .empty,
    frames: std.ArrayList(Frame) = .empty,
    kept: std.HashMapUnmanaged(u64, Kept, units.Hashed, 80) = .empty,
    tick: u32 = 0,
    asked: u32 = 0,
    wide: u32 = 0,
    hover: u32 = types.none,
    focus: u32 = types.none,
    ahead: ?[]paint.Motion = null,
};

const Flow = struct {
    frames: []Rect = &.{},
    extent: f32 = 0,
    right: f32 = 0,
    geo: list.Geometry = .{},
};
const Memo = struct {
    n: u8 = 0,
    keys: [4][2]f32 = undefined,
    sizes: [4][2]f32 = undefined,
    label: ?[2]f32 = null,
    hugs: ?bool = null,
    kept: bool = false,
    text: u64 = 0,
    slot: u32 = 0,
};
const FlowMemo = struct {
    n: u8 = 0,
    last: u8 = 0,
    free: u8 = unknown,
    keys: [4][2]f32 = undefined,
    flows: [4]Flow = undefined,
};
const Shape = struct { key: [2]f32, extent: f32, right: f32, count: u32, free: u32 };
const Kept = struct {
    seen: u32,
    fonts: u32,
    fit: [5]f32,
    asked: [2]f32,
    size: [2]f32,
    shapes: []const Shape,
    frames: []Rect,
    texts: []const u64,
    data: []u64,
};

fn drop(gpa: Allocator, held: anytype) void {
    switch (@TypeOf(held)) {
        *Entry => held.heights.deinit(gpa),
        *Kept => gpa.free(held.data),
        else => {},
    }
}

const Pass = struct {
    shift: [2]f32 = .{ 0, 0 },
    space: [2]f32 = .{ 0, 0 },
    clip: Rect,
    local: Rect,
    round: f32 = 0,
    cull: Rect,
    sight: Rect,
    layer: i32 = 0,
    frame: u32 = types.none,
    hidden: bool = false,
    unstuck: bool = false,
};

pub fn bounded(r: Rect) ?Rect {
    return if (r.w >= unbounded.w) null else r;
}

fn inked(r: Rect, pt: *const types.Paint) Rect {
    const v = pt.shadow orelse return r;
    if (r.w <= 0 or r.h <= 0) return r;
    const by = v.spread + 1.5 * v.blur;
    const x, const y = .{ r.x + v.offset[0] - by, r.y + v.offset[1] - by };
    return r.join(.{ .x = x, .y = y, .w = r.w + 2 * by, .h = r.h + 2 * by });
}

pub fn tagOf(scene: u32, id: []const u8, kind: u64) u32 {
    const value: u32 = @truncate(hash((@as(u64, scene) << 2) | kind, id));
    return @max(value, 1);
}

pub fn current(e: *Entry, now: f64) void {
    for (0..2) |ax| if (e.glide[ax].active) {
        const at = e.glide[ax].get(now).value;
        if (@abs(at - e.glide[ax].to) < 0.25) e.glide[ax].active = false;
        e.scroll[ax] = @floatCast(if (e.glide[ax].active) at else e.glide[ax].to);
    };
}

pub fn aim(e: *Entry, ax: usize, now: f64, dense: ?f32) void {
    const glide = &e.glide[ax];
    const limit, const view = .{ e.limit[ax], e.view[ax] };
    const room, const at = .{ room_views * view, e.scroll[ax] };
    const goal: f32 = if (glide.active) @floatCast(glide.to) else at;
    const to = std.math.clamp(goal, 0, limit);
    const lo, const hi = e.reach[ax];
    if (dense != null and @abs(to - at) > room) {
        const start = std.math.clamp(at, to - room, to + room);
        const built = std.math.clamp(start, lo, hi);
        const near = @abs(start - built) < built_slack_views * view;
        e.scroll[ax] = if (near) built else start;
        glide.at = now;
        glide.from = e.scroll[ax];
    }
    const clear = e.rows == null or @min(e.base[ax], to) >= head_band;
    const held = clear and !e.pinned and !e.jumped and !glide.active and
        @abs(e.base[ax] - to) <= view and lo <= to and to <= hi;
    if (!held) e.base[ax] = if (e.pinned) e.scroll[ax] else to;
    const way: f32 = if (e.paused and dense != null) e.way[ax] else 0;
    const wish = if (ax == 1) list.nearGoal(e) orelse e.base[ax] else e.base[ax];
    const low = @min(e.scroll[ax], e.base[ax], wish);
    const high = @max(e.scroll[ax], e.base[ax], wish);
    const lead = list.leadOf(view, dense orelse 0);
    const cap = if ((dense orelse 0) > 0) lead else inf;
    const wide = @min(@max(0, room - (high - low)) / 2 + 1, cap);
    const free: f32 = if (e.paused) wide else if (e.rested) @min(wide, lead) else 0;
    const pad: f32 = if (e.pinned or e.jumped or limit <= 0) 0 else free;
    const under, const over = .{ pad * @min(1, 1 - way), pad * @min(1, 1 + way) };
    e.reach[ax] = .{ @max(0, low - under), @min(limit, high + over) };
}

pub fn opens(table: tokens.MotionTable, share: ?[2]f32) types.Entrance {
    const fade = tokens.pace(table, .fade_in);
    if (table == .standard) return .{
        .scale = .{ 0.96, 0.96 },
        .transition = tokens.pace(table, .open),
        .opacity_duration_ms = fade.cubic.duration_ms,
    };
    const near = tokens.pace(table, .fade_out);
    const from = share orelse return .{
        .scale = .{ 0.97, 0.97 },
        .transition = near,
        .opacity_duration_ms = near.cubic.duration_ms,
    };
    return .{
        .scale = .{ std.math.clamp(from[0], 0.5, 1), std.math.clamp(from[1], 0.5, 1) },
        .transition = tokens.pace(table, .open),
        .opacity_duration_ms = fade.cubic.duration_ms,
    };
}

pub fn stem(control: [2]f32, surface: [2]f32) f32 {
    return std.math.clamp((control[0] - surface[0]) / @max(1, surface[1] - control[1]), 0, 1);
}

fn surfaced(p: *const types.Paint) bool {
    return if (p.glass) |given| given.preset == .surface else false;
}

pub fn padEdges(s: *const types.Style) [4]f32 {
    return s.padding_edges orelse .{ s.padding[1], s.padding[0], s.padding[1], s.padding[0] };
}

pub fn padded(l: *const Layout, s: *const types.Style) [4]f32 {
    var pad = padEdges(s);
    const on = [4]bool{ s.safe_area.top, s.safe_area.right, s.safe_area.bottom, s.safe_area.left };
    for (&pad, on, l.safeInsets()) |*p, edge, by| {
        if (edge) p.* += by;
    }
    return pad;
}

pub fn absolute(s: *const types.Style) bool {
    const thumb = if (s.paint) |pt| pt.thumb else false;
    return s.position != null or s.inset != null or thumb;
}

pub fn shiftLine(frames: []Rect, spots: []const u32, by: f32) void {
    for (spots) |at| frames[at].x += by;
}

fn inGrid(all: []const Node, k: u32) bool {
    var p = all[k].parent;
    while (p != types.none) : (p = all[p].parent) {
        if (all[p].widget == .window_list) return all[p].widget.window_list.per_row > 0;
    }
    return false;
}

pub fn skipped(all: []const Node, k: u32) bool {
    const n = &all[k];
    const column = n.style.grow > 0 and n.parent != types.none and all[n.parent].style.row;
    const bare = n.widget == .text and n.label.len == 0 and n.style.min_height == 0;
    const popup = n.widget == .popup and (absolute(n.style) or n.style.width == null);
    return (bare and !column and !inGrid(all, k)) or popup;
}

pub fn orderBefore(all: []const Node, a: u32, b: u32) bool {
    return all[a].order >= 0 and all[a].order < all[b].order;
}

pub const Ctx = struct {
    l: *Layout,
    arena: Allocator,
    all: []const Node,
    boxes: []Box,
    sc: *Scene,
    area: Rect,
    now: f64,
    at_ns: u64,
    scene: u32,
    start: []u32,
    flat: []u32,
    dmemo: []Memo,
    fmemo: []FlowMemo,
    stamp: ?*const fn (node: *const Node) u64,
    fit: [5]f32,
    hover: u32,
    spare: Entry = .{},
    still: motion.State = .{},
    sheet: ?f32 = null,
    sheet_bottom: f32 = 0,
    measured: bool = false,

    fn padOf(c: *const Ctx, i: u32) [4]f32 {
        if (i == 0) if (c.sheet) |g| return .{ g, g, g + c.sheet_bottom, g };
        return padded(c.l, c.all[i].style);
    }

    pub fn kids(c: *Ctx, i: u32) []const u32 {
        return c.flat[c.start[i]..c.start[i + 1]];
    }

    pub fn entry(c: *Ctx, i: u32) *Entry {
        const got = c.sc.map.getOrPut(c.l.gpa, hash(0, c.all[i].id)) catch return &c.spare;
        if (!got.found_existing) got.value_ptr.* = .{};
        got.value_ptr.seen = c.sc.tick;
        return got.value_ptr;
    }

    fn moveOf(c: *Ctx, i: u32) *motion.State {
        const got = c.sc.moves.getOrPut(c.l.gpa, hash(0, c.all[i].id)) catch return &c.still;
        if (!got.found_existing) got.value_ptr.* = .{};
        got.value_ptr.seen = c.sc.tick;
        return got.value_ptr;
    }

    fn enter(c: *Ctx, f: Frame) u32 {
        c.sc.frames.append(c.l.gpa, f) catch return f.parent;
        return @intCast(c.sc.frames.items.len - 1);
    }

    fn scroller(c: *const Ctx, from: u32) u64 {
        var at = from;
        while (at != types.none) : (at = c.sc.frames.items[at].parent) {
            const f = &c.sc.frames.items[at];
            if (f.scroll) return hash(0, c.all[f.node].id);
        }
        return 0;
    }

    pub fn sinkOf(c: *Ctx, n: *const Node) motion.Sink {
        const tags = [2]u32{ tagOf(c.scene, n.id, 0), tagOf(c.scene, n.id, 3) };
        return .{ .gpa = c.l.gpa, .list = &c.l.motions, .tags = tags, .at_ns = c.at_ns };
    }

    pub fn launch(
        c: *Ctx,
        s: *motion.State,
        m: *const types.Motion,
        poses: [2]motion.Pose,
        sink: motion.Sink,
    ) void {
        const given = if (m.exiting) m.exit else m.enter;
        const start = @as(f64, @floatFromInt(sink.at_ns)) / 1e6;
        const begun = if (given) |way|
            way.transition == .spring and s.opacity.at == start + way.delay_ms
        else
            false;
        if (!begun or s.cpu or @popCount(poses[0].active) != 1) {
            if (s.send(m, poses, sink)) c.l.busy = true;
            return;
        }
        const way = &given.?;
        const at = motion.lookOf(poses[0], poses[1]);
        const end = motion.lookOf(poses[1], poses[1]);
        const control = tokens.pace(.liquid, .fade_in).cubic.control;
        const lift = [2][2]f32{ @splat(at.opacity), @splat(end.opacity) };
        const pairs = [3][2][2]f32{ .{ at.move, end.move }, .{ at.scale, end.scale }, lift };
        for (pairs, [3]paint.Property{ .translation, .scale, .opacity }) |pair, property| {
            const fades = property == .opacity;
            sink.list.append(sink.gpa, .{
                .tag = sink.tags[@intFromBool(property == .scale)],
                .property = property,
                .from = pair[0],
                .to = pair[1],
                .delay_ms = @floatCast(way.delay_ms),
                .transition = if (fades)
                    motion.ease(way.opacity_duration_ms, control)
                else
                    way.transition,
                .at_ns = sink.at_ns,
            }) catch {
                s.cpu = true;
                c.l.busy = true;
                return;
            };
        }
        s.sent = end;
    }

    fn scrolled(c: *Ctx, i: u32, parent: u32, local: Rect, round: f32) u32 {
        const e = c.entry(i);
        for (0..2) |a| e.pace[a] = if (controls.barSpan(&c.all[i], &c.boxes[i], a)) |v| v[1] else 0;
        const apart = !std.meta.eql(e.base, e.scroll);
        if (e.drift or apart) {
            const glide = e.glide[0].active or e.glide[1].active;
            var rest = e.base;
            for (&rest, e.glide, e.scroll) |*r, g, at| r.* = if (g.active) r.* else at;
            c.l.slide(e, e.scroll, rest, glide, c.at_ns);
        }
        e.drift = apart;
        return c.enter(.{
            .tag = e.tags[0],
            .parent = parent,
            .node = i,
            .clip = bounded(local),
            .round = round,
            .scroll = true,
        });
    }

    pub fn hovered(c: *Ctx, i: u32, ancestor: bool) bool {
        const h = c.hover;
        if (h == types.none or h == i) return h == i;
        const holder = switch (c.all[h].widget) {
            .window_list, .popup => true,
            else => false,
        };
        if (!ancestor or holder) return false;
        const up = c.all[i].parent;
        if (up != types.none and up != h and h > up and h < c.all[up].end) {
            return c.all[up].widget != .window_list and c.all[up].widget != .popup;
        }
        var at = up;
        while (at != types.none) : (at = c.all[at].parent) {
            if (at == h) return true;
            switch (c.all[at].widget) {
                .window_list, .popup => return false,
                else => {},
            }
        }
        return false;
    }

    pub fn faded(c: *const Ctx, i: u32) bool {
        const n = &c.all[i];
        const m = n.style.motion orelse return false;
        if (m.exit != null) return false;
        const s = c.sc.moves.getPtr(hash(0, n.id)) orelse return false;
        const pose = s.view(m, n.style, c.now, c.l.reduced);
        return pose.opacity <= 0.001 and pose.active == 0;
    }

    fn keyOf(c: *Ctx, kid: u32) ?u64 {
        const n = &c.all[kid];
        const own = (c.stamp orelse return null)(n);
        if (own == 0 or (c.sc.focus >= kid and c.sc.focus < n.end)) return null;
        const up = &c.all[n.parent];
        const tiled = up.widget.window_list.per_row > 0;
        return hash(own, &[_]u8{ @intFromBool(up.style.row), @intFromBool(tiled) });
    }

    fn textOf(c: *Ctx, i: u32) u64 {
        const n = &c.all[i];
        const m = &c.dmemo[i];
        const due = m.text == 0 and controls.labelled(n);
        if (due) m.text = text.Text.styleKey(n.label, &controls.textStyle(n));
        return m.text;
    }

    fn textSize(c: *Ctx, i: u32, room: f32) [2]f32 {
        const n = &c.all[i];
        c.measured = true;
        return c.l.texts.measureAs(c.textOf(i), n.label, room, &controls.textStyle(n));
    }

    fn recall(c: *Ctx, i: u32) void {
        for (c.kids(i)) |kid| {
            const held = c.sc.kept.getPtr(c.keyOf(kid) orelse continue) orelse continue;
            const dated = held.texts.len > 0 and held.fonts != c.l.texts.revision;
            if (dated or !std.meta.eql(held.fit, c.fit)) continue;
            held.seen = c.sc.tick;
            var next: usize = 0;
            const end = c.all[kid].end;
            for (c.all[kid..end], c.dmemo[kid..end]) |*d, *memo| if (d.label.len > 0) {
                memo.text = held.texts[next];
                c.l.texts.touch(memo.text);
                next += 1;
            };
            const m = &c.dmemo[kid];
            m.n, m.kept = .{ 1, true };
            m.keys[0] = held.asked;
            m.sizes[0] = held.size;
            var at: usize = 0;
            for (held.shapes, c.fmemo[m.slot..][0..held.shapes.len]) |*from, *way| {
                way.n = 1;
                way.free = @intCast(from.free);
                way.keys[0] = from.key;
                way.flows[0] = .{
                    .frames = held.frames[at..][0..from.count],
                    .extent = from.extent,
                    .right = from.right,
                };
                at += from.count;
            }
        }
    }

    fn remember(c: *Ctx, kid: u32) void {
        const n = &c.all[kid];
        const m = &c.dmemo[kid];
        const past = if (n.end < c.all.len) c.dmemo[n.end].slot else c.fmemo.len;
        const ways = c.fmemo[m.slot..past];
        const same = m.n == 1 and (ways.len == 0 or ways[0].n == 1);
        if (m.kept and same) return;
        const key = c.keyOf(kid) orelse return;
        const live = if (c.sc.kept.getPtr(key)) |held| held.seen == c.sc.tick else false;
        if (live and same) return;
        const lead = ways.len * @divExact(@sizeOf(Shape), @sizeOf(u64));
        const body = lead + (n.end - kid - 1) * @divExact(@sizeOf(Rect), @sizeOf(u64));
        var words = body;
        for (c.all[kid..n.end]) |*d| switch (d.widget) {
            .window_list, .custom => return,
            else => words += @intFromBool(d.label.len > 0),
        };
        const data = c.l.gpa.alloc(u64, words) catch return;
        const shapes: []Shape = @ptrCast(data[0..lead]);
        const frames: []Rect = @ptrCast(data[lead..body]);
        var at: usize = 0;
        for (ways, shapes) |*way, *to| {
            const fl: Flow = if (way.n > 0) way.flows[way.last] else .{};
            to.* = .{
                .key = if (way.n > 0) way.keys[way.last] else lost,
                .extent = fl.extent,
                .right = fl.right,
                .count = @intCast(fl.frames.len),
                .free = way.free,
            };
            for (fl.frames, frames[at..][0..fl.frames.len]) |f, *spot| spot.* = f;
            at += fl.frames.len;
            if (live) way.keys[0] = lost;
        }
        at = body;
        for (kid..n.end) |j| if (c.all[j].label.len > 0) {
            data[at] = c.textOf(@intCast(j));
            at += 1;
        };
        const got = c.sc.kept.getOrPut(c.l.gpa, key) catch return c.l.gpa.free(data);
        if (got.found_existing) c.l.gpa.free(got.value_ptr.data);
        const last = (m.n -% 1) % 4;
        got.value_ptr.* = .{
            .seen = c.sc.tick,
            .fonts = if (words > body) c.l.texts.revision else 0,
            .fit = c.fit,
            .asked = if (m.n > 0) m.keys[last] else lost,
            .size = if (m.n > 0) m.sizes[last] else .{ 0, 0 },
            .shapes = shapes,
            .frames = frames,
            .texts = data[body..],
            .data = data,
        };
    }

    fn freeOf(c: *Ctx, i: u32) u8 {
        const k = c.kids(i);
        const m: ?*FlowMemo = if (k.len > 0) &c.fmemo[c.dmemo[i].slot] else null;
        if (m) |held| if (held.free != unknown) return held.free;
        const s = c.all[i].style;
        const block = switch (c.all[i].widget) {
            .window_list, .popup => false,
            else => s.writing_mode == .horizontal,
        };
        var alone = block and s.height_percent == null and !s.fit and s.grid == null;
        var placed = !s.center;
        for (k) |kid| {
            if (!alone) break;
            const kid_style = c.all[kid].style;
            const pinned = absolute(kid_style);
            alone = pinned or ((s.row or kid_style.grow == 0) and c.freeOf(kid) != 0);
            placed = placed and !pinned;
        }
        const wide = s.width != null or s.full_width or s.width_percent != null;
        const fixed = s.height != null and s.height_percent == null and wide;
        const free: u8 = if (alone and placed) 2 else if (alone or fixed) 1 else 0;
        if (m) |held| held.free = free;
        return free;
    }

    fn hugs(c: *Ctx, i: u32) bool {
        const m = &c.dmemo[i];
        const k = c.kids(i);
        if (m.hugs == null) m.hugs = controls.hugs(&c.all[i], k.len > 0) orelse for (k) |kid| {
            if (!absolute(c.all[kid].style) and !c.hugs(kid)) break false;
        } else true;
        return m.hugs.?;
    }

    fn dims(c: *Ctx, i: u32, aw: f32, ah: f32) [2]f32 {
        const m = &c.dmemo[i];
        const bh = if (c.freeOf(i) != 0) 0 else ah;
        for (m.keys[0..@min(m.n, 4)], 0..) |k, j| if (k[1] == bh) {
            const w = m.sizes[j][0];
            if (k[0] == aw or (w < k[0] and w <= aw and c.hugs(i))) return m.sizes[j];
        };
        const least = c.l.touch.min_press_pt / c.l.zoom;
        const r = controls.pressFloor(&c.all[i], c.measure(i, aw, ah), least);
        m.keys[m.n % 4] = .{ aw, bh };
        m.sizes[m.n % 4] = r;
        m.n +%= 1;
        return r;
    }

    fn want(c: *Ctx, i: u32) f32 {
        var w = c.dims(i, 0, 0)[0];
        if (c.all[i].style.width != null) return w;
        for (c.kids(i)) |kid| {
            if (c.all[kid].widget == .popup) continue;
            const left = if (c.all[kid].style.inset) |at| at[0] orelse 0 else 0;
            w = @max(w, c.want(kid) + left);
        }
        return w;
    }

    fn measure(c: *Ctx, i: u32, aw: f32, ah: f32) [2]f32 {
        const n = &c.all[i];
        const s = n.style;
        if (n.widget == .popup) return .{ s.width orelse 0, s.height orelse 0 };
        const pad = c.padOf(i);
        const px = pad[1] + pad[3];
        const py = pad[0] + pad[2];
        const within = c.sc.focus >= i and c.sc.focus < n.end;
        const sheet = i == 0 and c.sheet != null;
        const percent = if (sheet) null else s.height_percent;
        const sw = if (sheet) null else if (within) s.focus_width orelse s.width else s.width;
        const stretch = sheet or s.full_width or s.width_percent != null;
        const fixed_w = sw != null or stretch;
        const sh = s.height orelse ((ah * (percent orelse 100)) / 100);
        if (fixed_w and (s.height != null or percent != null)) {
            var w = @max(0, sw orelse ((aw * (s.width_percent orelse 100)) / 100));
            w = @max(s.min_width, @min(w, s.max_width orelse w));
            return .{ w, @max(s.min_height, @min(sh, s.max_height orelse sh)) };
        }
        const vertical = s.writing_mode != .horizontal;
        const parent_row = n.parent != types.none and c.all[n.parent].style.row;
        const bound = s.width != null or stretch or (s.grow > 0 and parent_row);
        const sized = n.widget == .text and s.clip and !s.text_wrap and !vertical and bound;
        const blank = n.widget == .text and n.label.len == 0 and inGrid(c.all, i);
        const draw = controls.labelled(n) and !sized;
        const tm = c.dmemo[i].label orelse if (draw)
            c.textSize(i, inf)
        else if (blank and !sized)
            c.l.texts.measure(" ", inf, &controls.textStyle(n))
        else
            [2]f32{ 0, 0 };
        c.dmemo[i].label = tm;
        const button = n.widget == .button;
        const row = s.row or vertical;
        const lead = if ((s.paint orelse &plain).symbol != null) tokens.size.lead_room else 0;
        const chrome: ?f32 = switch (n.widget) {
            .text => 0,
            .button, .file_picker => tokens.size.button_chrome + if (draw) lead else 0,
            .choice => tokens.size.button_chrome + lead,
            .toggle => tokens.size.toggle_chrome,
            else => null,
        };
        var w = if (chrome) |extra| tm[0] + px + extra else aw;
        if (s.full_width) w = aw;
        if (s.width_percent) |p| w = aw * p / 100;
        if (sw) |v| w = v;
        const k = c.kids(i);
        const is_grid = comptime features.active.widgets_extra;
        if ((n.widget == .container or (n.widget == .surface and k.len > 0)) and !fixed_w) {
            if (is_grid and s.grid != null) {
                const fl = c.flow(i, @max(0, aw - px), @max(0, sh - py));
                w = @min(aw, fl.right + px);
            } else {
                var natural: f32 = 0;
                var count: f32 = 0;
                const cap = s.clip and s.grow == 0 and parent_row;
                for (k) |kid| {
                    if (absolute(c.all[kid].style) or skipped(c.all, kid)) continue;
                    const d = c.dims(kid, aw, ah);
                    const text_kid = c.all[kid].widget == .text;
                    const fit = if (cap and text_kid) c.textSize(kid, inf)[0] else inf;
                    natural = if (row)
                        natural + @min(d[0], fit)
                    else
                        @max(natural, @min(d[0], fit));
                    count += 1;
                }
                if (row and count > 1) natural += (count - 1) * s.gap;
                w = @min(aw, natural + px);
            }
        }
        w = @max(s.min_width, @min(w, s.max_width orelse w));
        const line = s.font_size * n.text_scale * tokens.font.line_height;
        var h = @max(tm[1] + py, line + py);
        if (button or n.widget == .text_input or n.widget == .range) h = @max(36, h);
        if (n.widget == .range and !(s.paint orelse &plain).hide_label) h += line;
        if (n.widget == .text_area) h = @max(h, controls.textAreaHeight(c.l.texts, n, w));
        if (n.widget == .custom) if (n.widget.custom.measure) |f| {
            const m = f(n.widget.custom.context, .{ w, sh });
            if (sw == null and !s.full_width and s.width_percent == null) w = m[0];
            h = m[1];
        };
        if (n.widget == .window_list) {
            const fl = c.flow(i, @max(0, w - px), ah);
            h = if (s.scroll_y) ah else fl.extent + py;
        }
        if (n.widget == .text and vertical) {
            h = sh;
            const m = c.textSize(i, @max(1, h - py));
            w = s.width orelse (m[0] + px);
            h = @max(h, m[1] + py);
        } else if (n.widget == .text and s.text_wrap) {
            h = c.textSize(i, @max(1, w - px))[1] + py;
        }
        const flowy = switch (n.widget) {
            .container, .window_surface, .surface, .gesture => true,
            else => false,
        };
        const fit_w = vertical and !s.scroll_x and s.width == null and s.width_percent == null;
        if (flowy and ((s.height == null and percent == null) or fit_w)) {
            const fl = c.flow(i, @max(0, w - px), @max(0, sh - py));
            h = fl.extent + py;
            if (fit_w) {
                w = px;
                for (fl.frames) |f| w = @max(w, f.x + f.w + pad[1]);
            }
        }
        if (n.widget == .image or s.square) h = w;
        if (percent) |p| h = ah * p / 100;
        if (s.height) |v| h = v;
        w = @max(s.min_width, @min(w, s.max_width orelse w));
        h = @max(s.min_height, @min(h, s.max_height orelse h));
        return .{ @max(0, w), @max(0, h) };
    }

    pub fn flow(c: *Ctx, i: u32, cw: f32, ch: f32) Flow {
        var spare: FlowMemo = .{};
        const m = if (c.start[i + 1] > c.start[i]) &c.fmemo[c.dmemo[i].slot] else &spare;
        const bh = if (c.freeOf(i) == 2) 0 else ch;
        for (m.keys[0..@min(m.n, 4)], 0..) |k, j| if (k[0] == cw and k[1] == bh) {
            m.last = @intCast(j);
            return m.flows[j];
        };
        const f = if (c.all[i].widget == .window_list)
            c.listFlow(i, cw, ch)
        else if (comptime features.active.widgets_extra)
            if (c.all[i].style.grid) |spec| c.gridFlow(i, spec, cw, ch) else c.stack(i, cw, ch)
        else
            c.stack(i, cw, ch);
        m.last = m.n % 4;
        m.keys[m.last] = .{ cw, bh };
        m.flows[m.last] = f;
        m.n +%= 1;
        return f;
    }

    fn placeAbsolute(c: *Ctx, k: []const u32, frames: []Rect, cw: f32, ch: f32) void {
        for (k, 0..) |kid, at| {
            const ks = c.all[kid].style;
            if (!absolute(ks)) continue;
            var f = frames[at];
            if (ks.inset) |e| {
                if (e[0]) |v| f.x = v;
                if (e[1]) |v| f.y = v;
                if (e[2]) |v| {
                    const free_width = ks.width == null and ks.width_percent == null;
                    if (e[0] == null) f.x = cw - v - f.w;
                    if (e[0] != null and free_width) f.w = @max(0, cw - f.x - v);
                }
                if (e[3]) |v| {
                    const free_height = ks.height == null and ks.height_percent == null;
                    if (e[1] == null) f.y = ch - v - f.h;
                    if (e[1] != null and free_height) f.h = @max(0, ch - f.y - v);
                }
            }
            if (ks.position) |p| {
                f.x = p[0];
                f.y = p[1];
            }
            f.w = @max(ks.min_width, @min(f.w, ks.max_width orelse f.w));
            f.h = @max(ks.min_height, @min(f.h, ks.max_height orelse f.h));
            frames[at] = f;
        }
    }

    fn gridFlow(c: *Ctx, i: u32, spec: *const types.GridSpec, cw: f32, ch: f32) Flow {
        const s = c.all[i].style;
        const k = c.kids(i);
        const frames = c.arena.alloc(Rect, k.len) catch return .{};
        @memset(frames, .{});
        const flow_idx = c.arena.alloc(usize, k.len) catch return .{};
        const items = c.arena.alloc(grid.Item, k.len) catch return .{};
        var count: usize = 0;
        for (k, 0..) |kid, at| {
            const ks = c.all[kid].style;
            if (skipped(c.all, kid)) continue;
            const d = c.dims(kid, cw, ch);
            frames[at] = .{ .w = d[0], .h = d[1] };
            if (absolute(ks)) continue;
            flow_idx[count] = at;
            items[count] = .{
                .col_span = ks.grid_col_span,
                .row_span = ks.grid_row_span,
                .intrinsic = d,
            };
            count += 1;
        }
        var g = grid.placeAndColumns(c.arena, spec, items[0..count], cw) catch return .{};
        const heights = c.arena.alloc(f32, count) catch return .{};
        for (0..count) |m| {
            const kid = k[flow_idx[m]];
            const cell_w = grid.cellWidth(&g, spec, m);
            heights[m] = c.dims(kid, cell_w, ch)[1];
        }
        const bounded_h = s.height != null or s.height_percent != null or s.grow > 0;
        const avail_h = if (bounded_h) ch else 0;
        const placed = grid.finishRows(c.arena, &g, spec, heights, avail_h) catch return .{};
        for (0..count) |m| frames[flow_idx[m]] = placed[m];
        c.placeAbsolute(k, frames, cw, ch);
        return .{ .frames = frames, .extent = @max(0, g.height), .right = @max(0, g.width) };
    }

    fn listFlow(c: *Ctx, i: u32, cw: f32, ch: f32) Flow {
        const s = c.all[i].style;
        const wl = &c.all[i].widget.window_list;
        const k = c.kids(i);
        const frames = c.arena.alloc(Rect, k.len) catch return .{};
        const across = s.row and !s.wrap;
        const wrapped = s.wrap and !across;
        const reaches = if (s.scroll_follow) |f| f.reach else false;
        const variable = reaches and !s.wrap and !s.row;
        const fixed = wl.per_row > 0;
        const a: usize = if (across) 0 else 1;
        const tile_grid = s.wrap and s.gap == tokens.look.dark.grid[0];
        const gap: [2]f32 = if (tile_grid) c.l.grid else @splat(s.gap);
        const lone: list.Fit = .{ .gap = gap, .cross = 1, .room = cw, .wrap = true };
        var lane = cw;
        if (wrapped and fixed) lane = list.geometry(wl, lone).cell;
        const first = if (k.len > 0) c.dims(k[0], lane, ch) else [2]f32{ 0, 0 };
        const grow = k.len > 0 and c.all[k[0]].style.grow > 0;
        var e = c.entry(i);
        const room = if (across) ch else cw;
        if (@abs(e.room - room) > 64) {
            e.room = room;
            e.pitch = 0;
        }
        if (variable and e.pitch == 0 and k.len > 0) {
            const plain_h = c.dims(k[0], 1e6, ch)[1];
            e = c.entry(i);
            e.pitch = plain_h;
        }
        if (!variable) e.pitch = if (fixed) first[a] else @max(e.pitch, first[a]);
        const g = list.geometry(wl, .{
            .gap = gap,
            .main = e.pitch,
            .cross = first[1 - a],
            .room = room,
            .wrap = wrapped,
            .grow = grow,
        });
        if (k.len > 0) e.nodes = @max(e.nodes, c.all[k[0]].end - k[0]);
        e.dense = @as(f32, @floatFromInt(e.nodes * g.cols)) / @max(1, g.pitch);
        var far: f32 = 0;
        if (variable) e.heights.reset(c.l.gpa, g.total, g.pitch, s.gap) else e.heights.count = 0;
        const eye = if (e.rows) |r| r.top else 0;
        const above = if (variable) e.heights.prefix(eye) else 0;
        const head: f32 = if (wl.columns.len > 0 and !across) head_band else 0;
        var run: ?f32 = null;
        var after: u64 = 0;
        const span = @min(if (across) cw else ch, 1e6);
        var near = e.rows orelse Rows{ .first = 0, .end = list.visible(g, 0, span)[1] };
        if (variable and (e.rows == null or near.end <= near.first)) {
            const lines = list.visible(g, 0, span)[1];
            const lead = if (wl.anchor) |an| an.index -| lines / 2 else 0;
            near = .{ .first = lead, .end = lead + lines };
        }
        for (k, frames) |kid, *f| {
            const r = c.all[kid].row;
            const outside = r + 2 * g.cols < near.first or r >= near.end + 2 * g.cols;
            const d = if (wrapped or outside) first else c.dims(kid, cw, ch);
            if (variable) {
                if (!outside) e = c.entry(i);
                if (!outside) e.heights.setHeight(r, d[1]);
                const at, const held = e.heights.rowAt(r);
                const tall = if (outside) held else d[1];
                f.* = .{ .x = 0, .y = at + head, .w = d[0], .h = tall };
                far = @max(far, d[0]);
                continue;
            }
            const at = run orelse list.start(g, r);
            if (!s.wrap) {
                run = at + d[a] + s.gap;
                after = r + 1;
            }
            if (across) {
                f.* = .{ .x = at, .y = 0, .w = d[0], .h = d[1] };
                far = @max(far, f.y + f.h);
            } else {
                const col: f32 = @floatFromInt(r % g.cols);
                const width = if (s.wrap) g.cell else d[0];
                f.* = .{ .x = col * (g.cell + gap[0]), .y = at + head, .w = width, .h = d[1] };
                far = @max(far, f.x + f.w);
            }
        }
        const tail = g.extent + (if (run) |end| end - list.start(g, after) else 0);
        if (across) return .{ .frames = frames, .extent = far, .right = tail, .geo = g };
        if (variable and s.scroll_y) list.shiftView(c.l, e, e.heights.prefix(eye) - above);
        const extent = if (variable) e.heights.totalExtent() else @max(0, tail);
        return .{ .frames = frames, .extent = extent + head, .right = far, .geo = g };
    }

    fn stack(c: *Ctx, i: u32, cw: f32, ch: f32) Flow {
        return c.stackAs(i, cw, ch, false);
    }

    fn stackAs(c: *Ctx, i: u32, cw: f32, ch: f32, wrapped: bool) Flow {
        const s = c.all[i].style;
        const k = c.kids(i);
        const block = c.arena.alloc(Rect, k.len + (k.len + 1) / 2) catch return .{};
        const frames = block[0..k.len];
        const tail: []u32 = @ptrCast(block[k.len..]);
        const spots = tail[0..k.len];
        const weights: []f32 = @ptrCast(tail[k.len .. 2 * k.len]);
        @memset(weights, 0);
        const vertical = s.writing_mode != .horizontal;
        const row = s.row or vertical;
        const wrap = row and (s.wrap or wrapped) and !vertical;
        var pick: ?usize = null;
        if (s.fit and k.len > 0) {
            pick = k.len - 1;
            for (k, 0..) |kid, at| if (c.all[kid].style.min_height <= ch) {
                pick = at;
                break;
            };
        }
        var count: usize = 0;
        var fixed: f32 = 0;
        var floor: f32 = 0;
        var growing: f32 = 0;
        for (k, 0..) |kid, at| {
            const ks = c.all[kid].style;
            frames[at] = .{};
            if ((pick != null and pick.? != at) or skipped(c.all, kid)) continue;
            var d = c.dims(kid, cw, ch);
            if (wrap) d[0] = @min(d[0], cw);
            frames[at] = .{ .w = d[0], .h = d[1] };
            if (absolute(ks) or (!row and d[1] == 0 and ks.grow == 0)) continue;
            spots[count] = @intCast(at);
            count += 1;
            const free_width = ks.width == null and ks.width_percent == null;
            const fill = row and !vertical and !wrap and ks.full_width and free_width;
            if (ks.grow > 0 and (!wrap or ks.width != null)) {
                weights[at] = ks.grow;
            } else if (fill) weights[at] = 1;
            if (weights[at] > 0) {
                growing += weights[at];
                if (!row) fixed += ks.min_height else if (ks.width != null) fixed += d[0];
                if (row and ks.width == null) floor += ks.min_width;
            } else fixed += if (row) d[0] else d[1];
        }
        const gaps = s.gap * @as(f32, @floatFromInt(count -| 1));
        const overfull = row and !vertical and !wrap and !s.scroll_x and s.height == null;
        const tight = fixed + floor + gaps > cw + 0.001;
        if (overfull and growing > 0 and tight) return c.stackAs(i, cw, ch, true);
        const spill = wrap and fixed + gaps > cw;
        if (row and !spill and growing > 0) {
            var rem_space = @max(0, cw - fixed - gaps);
            var rem_grow = growing;
            const frozen = c.arena.alloc(bool, count) catch return .{};
            @memset(frozen, false);
            var done = false;
            while (!done and rem_grow > 0) {
                done = true;
                for (spots[0..count], 0..) |at, m| {
                    if (frozen[m] or weights[at] == 0) continue;
                    const ks = c.all[k[at]].style;
                    const base: f32 = if (ks.width != null) frames[at].w else 0;
                    const share = rem_space * weights[at] / rem_grow;
                    if (base + share < ks.min_width) {
                        frozen[m] = true;
                        frames[at].w = ks.min_width;
                        rem_grow -= weights[at];
                        rem_space = @max(0, rem_space - @max(0, ks.min_width - base));
                        done = false;
                    }
                }
            }
            for (spots[0..count], 0..) |at, m| {
                if (weights[at] == 0) continue;
                const ks = c.all[k[at]].style;
                if (!frozen[m]) {
                    const base: f32 = if (ks.width != null) frames[at].w else 0;
                    const share = if (rem_grow > 0) rem_space * weights[at] / rem_grow else 0;
                    frames[at].w = @max(ks.min_width, base + share);
                }
                frames[at].h = c.dims(k[at], frames[at].w, ch)[1];
            }
        } else if (row and spill and growing > 0) {
            for (spots[0..count]) |at| {
                if (weights[at] == 0) continue;
                const ks = c.all[k[at]].style;
                frames[at].w = @max(ks.min_width, cw);
                frames[at].h = c.dims(k[at], frames[at].w, ch)[1];
            }
        }
        if (s.row and !wrap and !s.scroll_x) {
            var total_w = gaps;
            for (spots[0..count]) |at| total_w += frames[at].w;
            var over = total_w - cw;
            if (over > 0.001) {
                for (0..count) |back| {
                    const at = spots[count - 1 - back];
                    if (!(over > 0.001)) break;
                    const ks = c.all[k[at]].style;
                    const cuttable = ks.clip or (c.all[k[at]].widget == .text and !ks.text_wrap);
                    const clipped = cuttable and weights[at] == 0 and ks.width == null;
                    if (!clipped or (features.active.flex_shrink and !(ks.shrink > 0))) continue;
                    const min_w: f32 = if (features.active.flex_shrink) ks.min_width else 0;
                    const cut = std.math.clamp(over, 0, @max(0, frames[at].w - min_w));
                    frames[at].w -= cut;
                    over -= cut;
                }
                var iter: usize = if (features.active.flex_shrink) 0 else count;
                while (over > 0.001 and iter < count) : (iter += 1) {
                    var total_weight: f32 = 0;
                    for (spots[0..count]) |at| {
                        const ks = c.all[k[at]].style;
                        if (ks.shrink > 0 and frames[at].w > ks.min_width + 0.001) {
                            total_weight += ks.shrink * frames[at].w;
                        }
                    }
                    if (!(total_weight > 0)) break;
                    var reduced: f32 = 0;
                    for (spots[0..count]) |at| {
                        const ks = c.all[k[at]].style;
                        if (!(ks.shrink > 0) or frames[at].w <= ks.min_width + 0.001) continue;
                        const room = frames[at].w - ks.min_width;
                        const want_cut = over * (ks.shrink * frames[at].w) / total_weight;
                        const cut = @min(room, want_cut);
                        frames[at].w -= cut;
                        reduced += cut;
                    }
                    if (reduced <= 0.0001) break;
                    over -= reduced;
                }
            }
        }
        var x: f32 = 0;
        var y: f32 = 0;
        var line: f32 = 0;
        var extent: f32 = 0;
        var right: f32 = 0;
        var line_at: usize = 0;
        for (spots[0..count], 0..) |at, n| {
            const kid = k[at];
            const ks = c.all[kid].style;
            const w = frames[at].w;
            var h = frames[at].h;
            if (!row and growing > 0 and weights[at] > 0) {
                const rest = @max(0, ch - fixed - gaps);
                const share = rest * weights[at] / growing;
                const cap = ks.max_height orelse inf;
                h = @max(ks.min_height, @min(ks.min_height + share, cap));
            }
            if (wrap and c.kids(kid).len > 0 and w != c.dims(kid, cw, ch)[0]) {
                const kpad = padded(c.l, ks);
                const inner = c.flow(kid, @max(0, w - kpad[1] - kpad[3]), 0);
                h = @max(ks.min_height, inner.extent + kpad[0] + kpad[2]);
            }
            if (spill and x > 0 and x + w > cw) {
                if (s.center) shiftLine(frames, spots[line_at..n], (cw - x + s.gap) / 2);
                y += line + s.gap;
                x = 0;
                line = 0;
                line_at = n;
            }
            const column_x = if (s.center) (cw - w) / 2 else 0;
            frames[at] = .{ .x = if (row) x else column_x, .y = y, .w = w, .h = h };
            right = @max(right, frames[at].x + w);
            if (row) {
                line = @max(line, h);
                x += w + s.gap;
                extent = y + line;
            } else {
                extent = y + h;
                y += h + s.gap;
            }
        }
        if (row and s.center) {
            shiftLine(frames, spots[line_at..count], @max(0, (cw - x + s.gap) / 2));
            if (!wrap) for (spots[0..count]) |at| {
                frames[at].y = @max(0, (ch - frames[at].h) / 2);
            };
        }
        if (!row and s.center) {
            const lift = @max(0, (ch - extent) / 2);
            for (spots[0..count]) |at| frames[at].y += lift;
        }
        c.placeAbsolute(k, frames, cw, ch);
        if (vertical and s.writing_mode == .vertical_rl) {
            for (spots[0..count]) |at| frames[at].x = right - frames[at].x - frames[at].w;
        }
        return .{ .frames = frames, .extent = @max(0, extent), .right = right };
    }

    fn locateIn(c: *Ctx, i: u32, fl: Flow, tid: ?[]const u8) ?Rect {
        const n = &c.all[i];
        const s = n.style;
        const k = c.kids(i);
        if (tid) |wanted| for (k, fl.frames) |kid, fr| {
            if (std.mem.eql(u8, c.all[kid].id, wanted)) return fr;
        };
        if (n.widget == .window_list) if (n.widget.window_list.anchor) |an| {
            const cols = n.widget.window_list.columns.len;
            const across = s.row and !s.wrap;
            const head: f32 = if (cols > 0 and !across) head_band else 0;
            const reaches = if (s.scroll_follow) |f| f.reach else false;
            const at, const len = if (reaches and c.entry(i).heights.count != 0)
                c.entry(i).heights.rowAt(an.index)
            else
                [2]f32{ list.start(fl.geo, an.index), @max(0, fl.geo.pitch - s.gap) };
            return if (across) .{ .x = at, .w = len } else .{ .y = at + head, .h = len };
        };
        for (k, fl.frames) |kid, fr| {
            const kn = &c.all[kid];
            const ks = kn.style;
            if (ks.scroll_follow != null or ks.scroll_x or ks.scroll_y) continue;
            const found = for (c.all[kid..kn.end]) |*d| {
                const anchored = d.widget == .window_list and d.widget.window_list.anchor != null;
                if (anchored or (tid != null and std.mem.eql(u8, d.id, tid.?))) break true;
            } else false;
            if (!found) continue;
            if (c.kidSpot(kid, fr, tid)) |in| return in;
        }
        return null;
    }

    fn kidSpot(c: *Ctx, kid: u32, fr: Rect, tid: ?[]const u8) ?Rect {
        const kpad = padded(c.l, c.all[kid].style);
        const kw = @max(0, fr.w - kpad[1] - kpad[3]);
        const kh = @max(0, fr.h - kpad[0] - kpad[2]);
        const in = c.locateIn(kid, c.flow(kid, kw, kh), tid) orelse return null;
        return .{ .x = fr.x + kpad[3] + in.x, .y = fr.y + kpad[0] + in.y, .w = in.w, .h = in.h };
    }

    fn scrollOf(c: *Ctx, i: u32, fl: Flow, cw: f32, ch: f32) [2]f32 {
        const n = &c.all[i];
        const s = n.style;
        const now = c.now + @as(f64, @floatFromInt(c.l.lead_ns)) / std.time.ns_per_ms;
        const a: usize = if (s.scroll_x and !s.scroll_y) 0 else 1;
        const space = list.followRoom(s, .{ cw, ch });
        const down = s.scroll_y or n.widget == .popup or (i == 0 and c.sheet != null);
        const edge = [2]f32{
            if (s.scroll_x) @max(0, fl.right + space[1][0] - cw) else 0,
            if (down) @max(0, fl.extent + space[1][1] - ch) else 0,
        };
        const limit = [2]f32{ c.l.snap(edge[0]), c.l.snap(edge[1]) };
        var goal: ?f32 = null;
        var e = c.entry(i);
        const kept = if (e.away and e.limit[a] == limit[a]) e.target else null;
        e.limit = limit;
        if (n.widget == .window_list) {
            const wl = &n.widget.window_list;
            if (e.generation != wl.generation) {
                e.generation = wl.generation;
                e.scroll, e.goal, e.seat = .{ .{ 0, 0 }, null, null };
                for (&e.glide) |*g| g.active = false;
            }
            if (wl.per_row > 0 and e.seat == null) {
                const step = @abs(e.geo.pitch - fl.geo.pitch);
                if (e.rows) |r| if (e.geo.cols != fl.geo.cols or step > 0.5) {
                    e.scroll[a] = c.l.snap(list.start(fl.geo, r.first) + space[0][a]);
                    e.goal = null;
                    for (&e.glide) |*g| g.active = false;
                };
            }
        }
        const own = [1]u32{i};
        const lists: []const u32 = if (n.widget == .window_list) &own else c.kids(i);
        for (lists, 0..) |at, nth| if (c.all[at].widget == .window_list) {
            const an = c.all[at].widget.window_list.anchor orelse continue;
            if (an.request == 0 or an.request == e.anchor) continue;
            const fr = if (at == i) Rect{} else fl.frames[nth];
            if (at != i and (fr.w <= 0 or fr.h <= 0)) continue;
            const got = if (at == i) c.locateIn(i, fl, null) else c.kidSpot(at, fr, null);
            e = c.entry(i);
            const spot = got orelse continue;
            e.anchor, e.goal, e.seat = .{ an.request, null, null };
            e.scroll[a] = c.l.snap((if (a == 0) spot.x else spot.y) + an.offset + space[0][a]);
            for (&e.glide) |*g| g.active = false;
        };
        var span: ?[2]f32 = null;
        const size = if (a == 0) cw else ch;
        const resized = e.view[0] != cw or e.view[1] != ch;
        if (s.scroll_follow) |f| if (size > 0) {
            const at = c.locateIn(i, fl, f.target);
            e = c.entry(i);
            span = if (at) |fr| (if (a == 0) .{ fr.x, fr.w } else .{ fr.y, fr.h }) else kept;
            if (at != null) span.?[0] += space[0][a];
            const h = if (f.target) |tid| hash(0, tid) else 0;
            const moved = resized or !std.meta.eql(span, e.target);
            if (e.seat != null and c.sc.tick == 1) e.resumed = f.@"resume";
            const fresh = !e.paused and ((h != 0 and h != e.follow) or e.follow == 0 or moved);
            if (span) |sp| if (e.locate or (f.enabled and (fresh or f.@"resume" != e.resumed))) {
                e.locate, e.paused = .{ false, false };
                e.resumed = f.@"resume";
                if (h != 0) e.follow = h;
                goal = sp[0] - (size - sp[1]) * f.@"align";
                list.tellFollow(n.id, sp[1], .{ cw, ch }, fl.frames);
            };
        };
        if (goal == null) list.advanceGoal(c.l, c.scene, hash(0, n.id), e, c.now);
        current(e, now);
        if (e.seat != null) e = list.reseat(c, i, fl);
        for (0..2) |ax| e.scroll[ax] = std.math.clamp(e.scroll[ax], 0, limit[ax]);
        if (goal) |g| {
            const to = std.math.clamp(c.l.snap(g), 0, limit[a]);
            const jump = c.l.reduced or resized;
            list.leavePlace(c.l, c.scene, hash(0, n.id), e);
            if (jump) e.scroll[a] = to;
            e.drift = true;
            if (!e.glide[a].active) e.glide[a].to = e.scroll[a];
            e.glide[a].go(c.now, motion.glide, to, !jump);
            current(e, now);
        }
        e.view, e.tags = .{ .{ cw, ch }, .{ tagOf(c.scene, n.id, 1), tagOf(c.scene, n.id, 2) } };
        e.pinned = false;
        for (c.kids(i)) |kid| e.pinned = e.pinned or c.all[kid].style.sticky != null;
        const dense: ?f32 = for (c.all[i..n.end]) |*d| {
            if (d.widget != .window_list) continue;
            break if (c.sc.map.getPtr(hash(0, d.id))) |held| held.dense else 0;
        } else null;
        e.dense = dense orelse 0;
        for (0..2) |ax| aim(e, ax, now, dense);
        if (e.pinned and (e.glide[0].active or e.glide[1].active)) c.l.busy = true;
        e.away, e.owes, e.target = .{ false, false, span };
        if (span) |sp| {
            e.axis = @intCast(a);
            if (goal == null and (e.paused or !e.glide[a].active)) {
                const pos: f32 = if (e.glide[a].active) @floatCast(e.glide[a].to) else e.scroll[a];
                e.away = sp[0] - pos + sp[1] <= 0 or sp[0] - pos >= size;
            }
        }
        return e.base;
    }

    fn lifted(c: *Ctx, i: u32, fl: Flow, rows: Rows, top: f32, pass: Pass) f32 {
        const k = c.kids(i);
        const s = c.all[i].style;
        if (k.len == 0 or (s.row and !s.wrap)) return 0;
        const held = [2]u64{ c.all[k[0]].row, c.all[k[k.len - 1]].row + 1 };
        if (held[0] <= rows.first and rows.end <= held[1]) return 0;
        return list.cover(fl.geo, fl.extent, held, fl.frames, top, pass.sight, pass.clip);
    }

    fn placeKids(c: *Ctx, i: u32, fl: Flow, org: [2]f32, scr: [2]f32, ch: f32, pass: Pass) void {
        const k = c.kids(i);
        const shown = if (c.all[i].widget == .window_list) list.placed(c.entry(i)) else null;
        const top = org[1] - scr[1] + pass.shift[1];
        const lift: f32 = if (shown) |rows| c.lifted(i, fl, rows, top, pass) else 0;
        var band_scroll: f32 = 0;
        var prior: ?u32 = null;
        for (k, fl.frames) |kid, f| {
            const row = c.all[kid].row;
            if (shown) |rows| {
                const outside = row + fl.geo.cols < rows.first or row >= rows.end + fl.geo.cols;
                const beyond = f.y + lift < 0 or f.y + lift >= fl.extent;
                if (row >= fl.geo.total or (if (lift == 0) outside else beyond)) continue;
            }
            const in_band = absolute(c.all[kid].style) and f.y + f.h <= head_band;
            var y = f.y + lift - scr[1] - if (in_band) band_scroll else 0;
            var held = pass;
            if (c.all[kid].style.sticky) |st| {
                var at = if (c.all[i].style.scroll_y) c.all[i].end else i + 1;
                const inner = while (at < c.all[i].end) : (at += 1) {
                    const d = &c.all[at];
                    if (!d.style.scroll_y and d.widget != .window_list) continue;
                    const e = c.sc.map.getPtr(hash(0, d.id)) orelse continue;
                    if (e.seen +% 1 == c.sc.tick) break e.scroll[1];
                } else 0;
                if (st.reveal_after) |tid| for (k, fl.frames) |sib, sf| {
                    const seen = sf.y + sf.h - scr[1] - inner > 0;
                    if (std.mem.eql(u8, c.all[sib].id, tid)) held.unstuck = seen;
                };
                y = @min(@max(y, st.top), @max(y, ch - scr[1] - f.h));
            }
            const x = org[0] + f.x - scr[0];
            if (prior) |from| list.lend(c, from, kid);
            c.place(kid, .{ .x = x, .y = org[1] + y, .w = f.w, .h = f.h }, held);
            if (shown != null and c.all[i].style.wrap) prior = kid;
            if (shown != null) c.remember(kid);
            const table = c.all[kid].widget == .window_list and !c.all[kid].style.row;
            const headed = table and c.all[kid].widget.window_list.columns.len > 0;
            if (headed) band_scroll = c.boxes[kid].scroll[1];
        }
    }

    fn placePopup(c: *Ctx, i: u32, at: Rect, layer: i32) void {
        const n = &c.all[i];
        const pointed = c.l.pointed;
        const opener = if (n.parent == types.none) "" else c.all[n.parent].id;
        const at_pointer = pointed.scene == c.scene and pointed.key == hash(0, opener);
        const shut = !n.widget.popup.open;
        if (at_pointer and shut and pointed.shown) c.l.pointed = .{};
        if (at_pointer and !shut) c.l.pointed.shown = true;
        if (shut) return;
        var outer = n.parent;
        while (outer != types.none and c.all[outer].widget != .popup) outer = c.all[outer].parent;
        const beside = outer != types.none and !at_pointer;
        const on_row = beside and c.hover >= n.parent and c.hover < c.all[n.parent].end;
        const idle = c.hover == types.none or c.hover == outer;
        const kept = idle and c.sc.map.contains(hash(0, n.id));
        if (beside and !on_row and !kept) return;
        const tied = beside or (absolute(n.style) and n.parent != types.none);
        const host = if (tied) c.boxes[n.parent].rect else at;
        const level = if (beside) host else at;
        var anchor: Rect = .{ .x = host.x, .y = level.y, .w = host.w, .h = level.h };
        if (anchor.h <= 0) anchor.h = n.style.height orelse 0;
        if (at_pointer) anchor = .{ .x = pointed.at[0], .y = pointed.at[1] };
        const lim = if (c.l.screen.w > 0) c.l.screen else c.area;
        const k = c.kids(i);
        const pads = 2 * popup_pad;
        const declared = if (absolute(n.style)) n.style.width else null;
        const least = declared orelse tokens.size.menu;
        var w = @min(lim.w, if (beside) least else @max(least, at.w));
        for (k) |kid| {
            const wide = @max(c.dims(kid, w - pads, lim.h - pads)[0], c.want(kid));
            w = @min(lim.w, @max(w, wide + pads));
        }
        const sheet = c.l.touch.popups == .sheet;
        const docked = sheet and beside;
        if (sheet) w = c.sheetWide(outer, beside);
        const frames = c.arena.alloc(Rect, k.len) catch return;
        var extent: f32 = pads;
        const cap = c.sheetPanel(i, outer, false, w, lim.h).h - pads;
        const fit = if (sheet and !beside) @max(0, cap) else std.math.inf(f32);
        for (k, frames) |kid, *f| {
            const tall = c.dims(kid, w - pads, lim.h - pads)[1];
            const ch = if (c.all[kid].style.scroll_y) @min(tall, fit) else tall;
            f.* = .{ .x = popup_pad, .y = extent - popup_pad, .w = w - pads, .h = ch };
            extent += ch;
            if (sheet) extent += c.folded(i, kid, w - pads - tokens.size.lead_room);
        }
        var h = @min(lim.h, extent);
        const below = @max(0, lim.h - anchor.y - anchor.h);
        const room = @max(below, anchor.y - 8);
        if (!beside and anchor.w > 1 and anchor.h > 1 and room > 0) h = @min(h, room);
        if (!sheet) extent = h + list.cutScroll(c, k, frames, extent - h);
        const edge = @min(8, @max(0, (lim.w - w) / 2));
        const rise = @min(8, @max(0, (lim.h - h) / 2));
        const up = !beside and h > below and anchor.y >= h;
        const centered = anchor.x + (anchor.w - w) / 2;
        const flipped = @min(lim.w - edge, anchor.x + anchor.w) - w;
        const fits = anchor.x + w <= lim.w - edge;
        const pinned = if (n.style.inset) |e| e[0] == null and e[2] != null else false;
        const hang = if ((fits and !pinned) or at_pointer) anchor.x else flipped;
        const aside = anchor.x + anchor.w + submenu_gap;
        const turned = aside + w > lim.w - edge;
        const side = if (turned) anchor.x - submenu_gap - w else aside;
        const start = if (beside) side else if (up and anchor.w > 1 and !pinned) centered else hang;
        const x = @max(edge, @min(lim.w - edge - w, start));
        const gap: f32 = if (at_pointer) 0 else popup_gap;
        const lead = if (beside) anchor.y - popup_pad else anchor.y + anchor.h;
        const low = @max(rise, @min(lim.h - h - rise, lead));
        const y = if (up) @max(rise, anchor.y - h - gap) else low;
        const anchored_panel = Rect{ .x = x, .y = y, .w = w, .h = h };
        const panel = if (sheet) c.sheetPanel(i, outer, beside, w, extent) else anchored_panel;
        const cut = if (docked) c.boxes[outer].rect else lim;
        const fl: Flow = .{ .frames = frames, .extent = extent, .right = w };
        const scroll = c.scrollOf(i, fl, w, panel.h);
        const top = layer + 100000;
        const e = c.entry(i);
        var sink = c.sinkOf(n);
        sink.at_ns -|= c.l.lead_ns;
        const begun = @as(f64, @floatFromInt(sink.at_ns)) / 1e6;
        const still: motion.Moment = .{ .now = begun, .reduced = c.l.reduced };
        const grows = !beside and !at_pointer;
        const share: ?[2]f32 = if (grows) .{ host.w / @max(1, w), host.h / h } else null;
        const opened: types.Motion = .{ .enter = opens(c.l.table, share) };
        const s = c.moveOf(i);
        const pose = s.step(&opened, n.style, panel, still);
        const goal = s.view(&opened, n.style, motion.far_ms, c.l.reduced);
        c.launch(s, &opened, .{ pose, goal }, sink);
        const from_left = beside and !turned;
        const edge_x = if (up) x + w / 2 else if (from_left) x else x + w;
        const across = if (grows and c.l.table == .liquid)
            x + w * stem(.{ host.x, host.w }, .{ x, w })
        else
            edge_x;
        const anchored = [6]f32{ 1, 0, 0, 1, across, if (up) y + h else y };
        const pivot = if (at_pointer) [6]f32{ 1, 0, 0, 1, x, y } else anchored;
        const p = tokens.pace(c.l.table, .close);
        const fade = c.enter(.{ .tag = sink.tags[0], .parent = types.none, .node = i, .exit = p });
        const own = c.enter(.{ .tag = sink.tags[1], .parent = fade, .node = i, .pivot = pivot });
        c.boxes[i] = .{
            .rect = panel,
            .clip = cut,
            .local = lim,
            .content = .{ w, extent },
            .scroll = scroll,
            .layer = top,
            .frame = own,
            .own = own,
            .shown = true,
        };
        const view = if (sheet and !docked) Rect{
            .x = panel.x,
            .y = panel.y + popup_pad,
            .w = panel.w,
            .h = @max(0, panel.h - pads),
        } else panel;
        const inner: Pass = .{
            .clip = if (docked) cut else view,
            .local = unbounded,
            .cull = list.reach(panel, e, false),
            .sight = panel,
            .layer = top,
            .frame = c.scrolled(i, own, view, 0),
        };
        c.placeKids(i, fl, .{ panel.x, panel.y }, scroll, extent - popup_pad, inner);
    }

    fn sheetWide(c: *Ctx, outer: u32, beside: bool) f32 {
        const pads = 2 * popup_pad;
        if (beside) return @max(0, c.boxes[outer].rect.w - pads - tokens.size.lead_room);
        const lim = if (c.l.screen.w > 0) c.l.screen else c.area;
        const e = c.l.safeInsets();
        return @max(0, @min(lim.w - e[1] - e[3] - 16, 480));
    }

    fn sheetPanel(c: *Ctx, i: u32, outer: u32, beside: bool, w: f32, extent: f32) Rect {
        if (beside) {
            var row = c.all[i].parent;
            while (row != outer and c.all[row].parent != outer) row = c.all[row].parent;
            const at = c.boxes[row].rect;
            const x = c.boxes[outer].rect.x + popup_pad + tokens.size.lead_room;
            return .{ .x = x, .y = at.y + at.h, .w = w, .h = extent };
        }
        const lim = if (c.l.screen.w > 0) c.l.screen else c.area;
        const e = c.l.safeInsets();
        const top = lim.y + e[0];
        const bottom = lim.y + lim.h - e[2] - 8;
        const space = lim.h - c.l.insets[0] - c.l.insets[2];
        const h = @max(0, @min(extent, c.l.snap(sheet_share * space), bottom - top));
        const x = lim.x + e[3] + (lim.w - e[1] - e[3] - w) / 2;
        return .{ .x = x, .y = bottom - h + c.l.sheet.shift, .w = w, .h = h };
    }

    fn folded(c: *Ctx, outer: u32, kid: u32, w: f32) f32 {
        const lim = if (c.l.screen.w > 0) c.l.screen else c.area;
        const pads = 2 * popup_pad;
        var sum: f32 = 0;
        var j = kid;
        while (j < c.all[kid].end) : (j = if (c.all[j].widget == .popup) c.all[j].end else j + 1) {
            if (c.all[j].widget != .popup or !c.unfolded(outer, j)) continue;
            sum += pads;
            const inner = @max(0, w - pads - tokens.size.lead_room);
            for (c.kids(j)) |sub| {
                sum += c.dims(sub, w - pads, lim.h - pads)[1] + c.folded(j, sub, inner);
            }
        }
        return sum;
    }

    fn unfolded(c: *Ctx, outer: u32, j: u32) bool {
        const n = &c.all[j];
        const opener = &c.all[n.parent];
        const pointed = c.l.pointed;
        if (pointed.scene == c.scene and pointed.key == hash(0, opener.id)) return false;
        const on_row = c.hover >= n.parent and c.hover < opener.end;
        const idle = c.hover == types.none or c.hover == outer;
        const kept = idle and c.sc.map.contains(hash(0, n.id));
        return n.widget.popup.open and (on_row or kept);
    }

    fn place(c: *Ctx, i: u32, target: Rect, pass: Pass) void {
        const n = &c.all[i];
        const s = n.style;
        const pt = s.paint orelse &plain;
        const tip: i32 = if (pt.tooltip or s.sticky != null) above_page else 0;
        if (n.widget == .popup) return c.placePopup(i, target, pass.layer + pt.z_index + tip);
        var layer = pass.layer + pt.z_index + tip;
        var move = s.translation orelse [2]f32{ 0, 0 };
        var size = [2]f32{ target.w, target.h };
        var live = true;
        var hidden = pass.hidden;
        var frame = pass.frame;
        var local = pass.local;
        if (s.motion) |m| {
            const e = c.moveOf(i);
            var spot = target;
            spot.x += pass.space[0];
            spot.y += pass.space[1];
            const revealed = if (m.hover) |h| h.opacity != null else false;
            const bare = revealed and !c.l.touch.hover;
            const hot = bare or c.hovered(i, if (m.hover) |h| h.ancestor else false);
            const when: motion.Moment = .{ .now = c.now, .reduced = c.l.reduced, .hovered = hot };
            const pose = e.step(m, s, spot, when);
            const calm = pose.active == 0 and m.timeline == null;
            const goal = if (calm) pose else e.view(m, s, motion.far_ms, c.l.reduced);
            const sink = c.sinkOf(n);
            c.launch(e, m, .{ pose, goal }, sink);
            move = goal.translation;
            size = .{ pose.rect.w, pose.rect.h };
            layer = pass.layer + pose.z + tip;
            const still_zero = pose.opacity <= 0.001 and pose.active == 0;
            live = !(m.exiting and still_zero);
            if (still_zero and m.exit == null) hidden = true;
            if (m.exiting and pose.active != 0) c.l.due = @min(c.l.due, e.opacity.at);
            frame = c.enter(.{
                .tag = sink.tags[0],
                .parent = frame,
                .node = i,
                .clip = bounded(local),
                .round = pass.round,
                .motion = true,
                .exit = if (m.exit) |out| out.transition else null,
            });
            local = unbounded;
        }
        const pulled = s.drag_close or (i == 0 and c.sheet != null);
        if (pulled and c.l.sheet.key == hash(0, n.id)) move[1] += c.l.sheet.shift;
        var shift = [2]f32{ pass.shift[0] + move[0], pass.shift[1] + move[1] };
        if (s.rotation != null) shift[0] = c.l.snap(target.x + shift[0]) - target.x;
        if (s.rotation != null) shift[1] = c.l.snap(target.y + shift[1]) - target.y;
        const shown: Rect = .{
            .x = target.x + shift[0],
            .y = target.y + shift[1],
            .w = size[0],
            .h = size[1],
        };
        var own = frame;
        if (s.rotation != null or motion.resizes(s)) {
            const o = s.origin orelse [2]f32{ 0.5, 0.5 };
            const at = [2]f32{ shown.x + shown.w * o[0], shown.y + shown.h * o[1] };
            const r = std.math.degreesToRadians(s.rotation orelse 0);
            const pivot: [6]f32 = .{ @cos(r), @sin(r), -@sin(r), @cos(r), at[0], at[1] };
            const tag = tagOf(c.scene, n.id, 3);
            own = c.enter(.{ .tag = tag, .parent = frame, .node = i, .pivot = pivot });
            if (c.l.table == .liquid and s.motion != null and surfaced(pt)) frame = own;
        }
        const scrolling = s.scroll_x or s.scroll_y or (i == 0 and c.sheet != null);
        var next = pass;
        next.shift, next.layer, next.frame = .{ shift, layer, frame };
        next.local, next.hidden = .{ local, hidden };
        if (s.clip or scrolling) {
            next.clip = pass.clip.overlap(shown);
            next.local = local.overlap(shown);
            next.round = s.radius;
            next.cull = pass.cull.overlap(shown);
            next.sight = pass.sight.overlap(shown);
        }
        const visible = pass.cull.overlap(inked(shown, pt));
        const least = c.l.touch.min_press_pt / c.l.zoom;
        const in_sight = pass.sight.overlap(shown);
        c.boxes[i] = .{
            .rect = shown,
            .clip = pass.clip,
            .local = local,
            .round = pass.round,
            .frame = frame,
            .own = own,
            .text = c.textOf(i),
            .layer = layer,
            .shown = live and visible.w > 0 and visible.h > 0,
            .hidden = hidden,
            .ahead = !(in_sight.w > 0 and in_sight.h > 0),
            .unstuck = pass.unstuck,
            .least = if (controls.pressable(n, least)) least else 0,
            .sheet = i == 0 and c.sheet != null,
        };
        if (s.motion != null and !c.boxes[i].shown) c.moveOf(i).sent = .{};
        if (c.kids(i).len == 0 and n.widget != .window_list) return;
        const pad = c.padOf(i);
        const px = pad[1] + pad[3];
        const py = pad[0] + pad[2];
        const cw = @max(0, target.w - px);
        const ch = @max(0, target.h - py);
        const fl = c.flow(i, cw, ch);
        const space = list.followRoom(s, .{ cw, ch });
        var scroll = [2]f32{ 0, 0 };
        if (scrolling) {
            scroll = c.scrollOf(i, fl, cw, ch);
            next.space = .{ pass.space[0] + scroll[0], pass.space[1] + scroll[1] };
            c.boxes[i].away = c.entry(i).away;
        }
        const eye, var seen = .{ next.clip, next.cull };
        if (n.widget == .window_list and n.widget.window_list.columns.len > 0 and !s.row) {
            const below = pad[0] + @max(0, head_band - scroll[1]);
            var body = shown;
            body.y += below;
            body.h = @max(0, shown.h - below);
            next.clip = next.clip.overlap(body);
            next.local = next.local.overlap(body);
            next.cull = next.cull.overlap(body);
            next.sight = next.sight.overlap(body);
        }
        c.boxes[i].content = .{ fl.right + px + space[1][0], fl.extent + py + space[1][1] };
        c.boxes[i].scroll = scroll;
        if (scrolling) {
            next.frame = c.scrolled(i, frame, next.local, next.round);
            next.local = unbounded;
            next.cull = list.reach(next.cull, c.entry(i), false);
            seen = list.reach(seen, c.entry(i), false);
        }
        if (n.widget == .window_list) {
            const e = c.entry(i);
            const lo, const hi = .{ seen.y - shown.y, seen.y + seen.h - shown.y };
            const across = s.row and !s.wrap;
            const wide = [2]f32{ seen.x - shown.x, seen.x + seen.w - shown.x };
            const span = if (across) wide else [2]f32{ lo, hi };
            const a: usize = if (across) 0 else 1;
            const lead_pad = if (a == 0) pad[3] else pad[0];
            const off = scroll[a] - lead_pad - space[0][a];
            e.geo = fl.geo;
            var r = list.rowsAt(e, span[0] + off, span[1] + off);
            const even = e.heights.count == 0;
            if (fl.geo.cols == 1 and !across and even) for (c.kids(i), fl.frames) |kid, f| {
                if (f.y + f.h <= span[0] + off or f.y >= span[1] + off) continue;
                r = .{ @min(r[0], c.all[kid].row), @max(r[1], c.all[kid].row + 1) };
            };
            const full = !scrolling and fl.geo.total <= 64;
            const box = c.sc.map.getPtr(c.scroller(next.frame));
            const lag = if (box) |b| if (b.glide[a].active) 0 else b.scroll[a] - b.base[a] else 0;
            const near = (if (across) eye.x - shown.x else eye.y - shown.y) + off + lag;
            const from = near + fl.geo.pitch / 2;
            const top = list.rowsAt(e, from, from);
            e.later = if (full and !across and c.sc.tick != 1) list.leaves(e, r[1]) else null;
            e.rows = .{
                .first = if (full) 0 else r[0],
                .end = if (full) fl.geo.total else r[1],
                .top = top[0],
            };
            e.under = if (across or full) 0 else c.scroller(next.frame);
            if (c.sc.map.getPtr(e.under)) |by| e.spans = .{
                span[0] + off - by.reach[1][0],
                span[1] + off - by.reach[1][1],
                from - by.base[1] - lag,
            };
        }
        if (scrolling) next.sight = list.reach(next.sight, c.entry(i), true);
        const slid = [2]f32{ scroll[0] - space[0][0], scroll[1] - space[0][1] };
        c.placeKids(i, fl, .{ target.x + pad[3], target.y + pad[0] }, slid, fl.extent, next);
        for (c.kids(i)) |kid| {
            const thumb = c.all[kid].style.paint orelse continue;
            if (!thumb.thumb) continue;
            var at = i + 1;
            const goal = while (at < n.end) : (at += 1) {
                if (at != kid and c.all[at].active) break c.boxes[at].rect;
            } else Rect{};
            var spot = goal;
            spot.x -= next.shift[0];
            spot.y -= next.shift[1];
            c.place(kid, spot, next);
        }
    }
};

const Marked = struct { scene: u32 = 0, id: []u8 = &.{} };

pub const Touch = struct {
    popups: enum { anchored, sheet } = .anchored,
    min_press_pt: f32 = 0,
    hover: bool = true,
};

pub const Layout = struct {
    gpa: Allocator,
    texts: *text.Text,
    scenes: std.AutoHashMapUnmanaged(u32, Scene) = .empty,
    reduced: bool = false,
    stale: bool = false,
    owing: bool = false,
    due: f64 = std.math.inf(f64),
    busy: bool = false,
    lead_ns: u64 = 0,
    paced: u64 = 0,
    motions: std.ArrayList(paint.Motion) = .empty,
    hover: Marked = .{},
    host: Marked = .{},
    focus: Marked = .{},
    screen: Rect = .{},
    insets: [4]f32 = @splat(0),
    keyboard: Rect = .{},
    touch: Touch = .{},
    zoom: f32 = 1,
    sheet: Sheet = .{},
    scale: f32 = 1,
    grid: [2]f32 = tokens.look.dark.grid,
    table: tokens.MotionTable = .standard,
    pointed: Pointed = .{},
    scratch: std.heap.ArenaAllocator = .init(units.pages),
    spare: @FieldType(Scene, "moves") = .empty,

    pub fn safeInsets(l: *const Layout) [4]f32 {
        var out = l.insets;
        if (l.keyboard.h > 0) out[2] = @max(out[2], l.screen.y + l.screen.h - l.keyboard.y);
        return out;
    }

    pub fn open(gpa: Allocator, texts: *text.Text) Error!*Layout {
        const l = try gpa.create(Layout);
        l.* = .{ .gpa = gpa, .texts = texts };
        return l;
    }

    pub fn close(l: *Layout) void {
        var it = l.scenes.valueIterator();
        while (it.next()) |sc| l.release(sc);
        inline for (.{ &l.scenes, &l.spare, &l.motions }) |held| held.deinit(l.gpa);
        for ([_][]u8{ l.hover.id, l.host.id, l.focus.id }) |s| l.gpa.free(s);
        l.scratch.deinit();
        l.gpa.destroy(l);
    }

    pub fn release(l: *Layout, sc: *Scene) void {
        inline for (.{ &sc.map, &sc.moves, &sc.kept }) |map| {
            var it = map.valueIterator();
            while (it.next()) |held| drop(l.gpa, held);
            map.deinit(l.gpa);
        }
        sc.frames.deinit(l.gpa);
        if (sc.ahead) |held| l.gpa.free(held);
    }

    pub fn forget(l: *Layout, scene: u32) void {
        if (l.scenes.fetchRemove(scene)) |kv| {
            var sc = kv.value;
            l.release(&sc);
        }
    }

    pub fn frames(l: *const Layout, scene: u32) []const Frame {
        const sc = l.scenes.getPtr(scene) orelse return &.{};
        return sc.frames.items;
    }

    pub fn drift(l: *const Layout, scene: u32, f: Frame, node: *const Node, now_ns: u64) [2]f32 {
        const now = @as(f64, @floatFromInt(now_ns)) / 1e6;
        const sc = l.scenes.getPtr(scene) orelse return .{ 0, 0 };
        if (f.motion) if (node.style.motion) |m| {
            const s = sc.moves.getPtr(hash(0, node.id)) orelse return .{ 0, 0 };
            const goal = s.view(m, node.style, motion.far_ms, l.reduced);
            return motion.lookOf(s.view(m, node.style, now, l.reduced), goal).move;
        };
        if (!f.scroll) return .{ 0, 0 };
        const e = l.find(scene, node.id) orelse return .{ 0, 0 };
        var out = e.base;
        for (0..2) |a| {
            var glide = e.glide[a];
            const at: f32 = if (glide.active) @floatCast(glide.get(now).value) else e.scroll[a];
            out[a] -= at;
        }
        return out;
    }

    fn slide(l: *Layout, e: *const Entry, from: [2]f32, to: [2]f32, glide: bool, at_ns: u64) void {
        const moves = [2][2]f32{
            .{ e.base[0] - from[0], e.base[1] - from[1] },
            .{ e.base[0] - to[0], e.base[1] - to[1] },
        };
        var bars = moves;
        for (&bars) |*pair| for (pair, e.pace) |*v, pace| {
            v.* = -v.* * pace;
        };
        const curve = if (glide) motion.glide else motion.linear;
        for (e.tags, [2][2][2]f32{ moves, bars }) |tag, pair| {
            const made: paint.Motion = .{
                .tag = tag,
                .property = .translation,
                .from = pair[0],
                .to = pair[1],
                .transition = curve,
                .at_ns = at_ns,
            };
            l.motions.append(l.gpa, made) catch {
                l.stale = true;
            };
        }
    }

    pub fn follow(
        l: *Layout,
        e: *Entry,
        before: [2]f32,
        at_ns: u64,
        glide: bool,
        whole: bool,
    ) void {
        var target = e.scroll;
        var inside = whole and e.tags[0] != 0;
        var far = false;
        for (0..2) |a| {
            if (e.glide[a].active) target[a] = @floatCast(e.glide[a].to);
            inside = inside and target[a] >= e.reach[a][0] and target[a] <= e.reach[a][1];
            far = far or 4 * @abs(target[a] - before[a]) > e.view[a];
        }
        if (e.target) |span| {
            const at = span[0] - target[e.axis];
            if ((at + span[1] <= 0 or at >= e.view[e.axis]) != e.away) inside = false;
        }
        if (!inside) {
            e.owes = true;
            e.jumped = far and !glide;
            for (&e.way, target, before) |*way, to, was| way.* = std.math.clamp(to - was, -1, 1);
            l.owing = glide and whole and list.leads(l, e, at_ns);
            l.stale = l.stale or !l.owing;
            if (!l.owing) return;
        }
        l.slide(e, before, target, glide, at_ns -| l.lead_ns);
        e.drift = true;
    }

    pub fn mark(l: *Layout, marked: *Marked, scene: u32, id: ?[]const u8) void {
        const src = id orelse "";
        if (marked.scene == scene and std.mem.eql(u8, marked.id, src)) return;
        const copy = l.gpa.dupe(u8, src) catch return;
        l.gpa.free(marked.id);
        marked.* = .{ .scene = scene, .id = copy };
    }

    pub fn find(l: *const Layout, scene: u32, id: []const u8) ?*Entry {
        return (l.scenes.getPtr(scene) orelse return null).map.getPtr(hash(0, id));
    }

    pub const eyed = list.eyed;
    pub const scrollTo = list.scrollTo;
    pub const scrollBy = list.scrollBy;
    pub const lacksRows = list.lacksRows;
    pub const parkView = list.parkView;
    pub const unparkViews = list.unparkViews;
    pub const isParked = list.isParked;
    pub const owesGoal = list.owesGoal;
    pub const awaitsGoal = list.awaitsGoal;
    pub const foresee = list.foresee;
    pub const widen = list.widen;
    pub const prepare = list.prepare;
    pub const hold = list.hold;
    pub const reveal = list.reveal;

    pub fn rows(l: *const Layout, scene: u32, id: []const u8) ?Rows {
        return (l.find(scene, id) orelse return null).rows;
    }

    pub fn snap(l: *const Layout, v: f32) f32 {
        return @round(v * l.scale) / l.scale;
    }

    pub fn locate(l: *Layout, scene: u32, id: []const u8) void {
        const e = l.find(scene, id) orelse return;
        e.locate = true;
        l.stale = true;
    }

    pub fn arrange(l: *Layout, out: Allocator, task: Arrange) []const Box {
        const was = units.meter.enter(.layout);
        defer _ = units.meter.enter(was);
        const begun = units.clock(.THREAD_CPUTIME_ID);
        defer paint.Painter.work[0] += units.clock(.THREAD_CPUTIME_ID) -| begun;
        const n = task.list.len;
        const boxes = out.alloc(Box, n) catch return &.{};
        @memset(boxes, .{});
        if (n == 0) return boxes;
        defer _ = l.scratch.reset(.retain_capacity);
        const arena = l.scratch.allocator();
        const got = l.scenes.getOrPut(l.gpa, task.scene) catch return boxes;
        if (!got.found_existing) got.value_ptr.* = .{};
        const sc = got.value_ptr;
        sc.tick +%= 1;
        if (sc.tick == 1) {
            const moving = list.movers(task.list);
            std.mem.swap(@TypeOf(l.spare), &sc.moves, &l.spare);
            sc.moves.ensureTotalCapacity(l.gpa, moving) catch return boxes;
            sc.frames.ensureTotalCapacityPrecise(l.gpa, 2 * moving) catch return boxes;
        }
        const start = arena.alloc(u32, n + 1) catch return boxes;
        const flat = arena.alloc(u32, n) catch return boxes;
        const dmemo = arena.alloc(Memo, n) catch return boxes;
        @memset(start, 0);
        for (task.list[1..]) |*node| if (node.parent < n) {
            start[node.parent + 1] += 1;
        };
        var slots: u32 = 0;
        for (0..n) |i| {
            dmemo[i] = .{ .slot = slots };
            slots += @intFromBool(start[i + 1] != 0);
            start[i + 1] += start[i];
        }
        const fmemo = arena.alloc(FlowMemo, slots) catch return boxes;
        for (fmemo) |*way| way.n, way.last, way.free = .{ 0, 0, unknown };
        const cursor = arena.dupe(u32, start[0..n]) catch return boxes;
        for (task.list[1..], 1..) |*node, i| if (node.parent < n) {
            flat[cursor[node.parent]] = @intCast(i);
            cursor[node.parent] += 1;
        };
        sc.hover = list.hoverOf(l, task.scene, task.list);
        sc.focus = list.indexOf(task.list, if (l.focus.scene == task.scene) l.focus.id else "");
        var c: Ctx = .{
            .l = l,
            .arena = arena,
            .all = task.list,
            .boxes = boxes,
            .sc = sc,
            .area = task.area,
            .now = @as(f64, @floatFromInt(task.now_ns)) / 1e6,
            .at_ns = task.now_ns,
            .scene = task.scene,
            .start = start,
            .flat = flat[0..start[n]],
            .dmemo = dmemo,
            .fmemo = fmemo,
            .stamp = task.stamp,
            .fit = l.safeInsets() ++ [1]f32{l.touch.min_press_pt / l.zoom},
            .hover = sc.hover,
            .sheet = if (l.touch.popups == .sheet) task.sheet else null,
            .sheet_bottom = task.sheet_bottom,
        };
        for (0..n) |i| {
            const k = c.flat[start[i]..start[i + 1]];
            var ordered = false;
            for (k) |kid| ordered = ordered or task.list[kid].order >= 0;
            if (ordered) std.sort.insertion(u32, @constCast(k), task.list, orderBefore);
            if (task.list[i].widget != .window_list) continue;
            list.noteRows(c.entry(@intCast(i)), &task.list[i].widget.window_list);
            c.recall(@intCast(i));
        }
        const root = c.dims(0, task.area.w, task.area.h);
        if (c.measured) if (l.texts.atlas.jobs) |q| q.glyphs.kick(q.data.?, true);
        const cap = sheet_share * (task.area.h - c.sheet_bottom) + c.sheet_bottom;
        const tall = if (c.sheet == null) root[1] else @min(root[1], cap);
        const y = task.area.y + if (c.sheet == null) 0 else task.area.h - tall;
        const at: [2]f32 = task.list[0].style.position orelse .{ task.area.x, y };
        boxes[0].rect = .{ .x = at[0], .y = at[1], .w = root[0], .h = tall };
        if (!task.placing) return boxes;
        sc.frames.clearRetainingCapacity();
        const area = task.area;
        const whole: Pass = .{ .clip = area, .local = area, .cull = area, .sight = area };
        c.place(0, boxes[0].rect, whole);
        inline for (.{ &sc.map, &sc.moves, &sc.kept }) |map| {
            const before = map.count();
            var held = map.iterator();
            while (held.next()) |kv| if (kv.value_ptr.seen != sc.tick) {
                drop(l.gpa, kv.value_ptr);
                map.removeByPtr(kv.key_ptr);
            };
            if (map.count() != before) map.rehash(units.Hashed{});
        }
        return boxes;
    }

    pub fn rest(l: *Layout) void {
        l.spare.clearAndFree(l.gpa);
        var scenes = l.scenes.valueIterator();
        while (scenes.next()) |sc| inline for (.{ &sc.map, &sc.moves, &sc.kept }) |map|
            units.fitMap(l.gpa, map);
    }
};
