// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const hash = std.hash.Wyhash.hash;
const Allocator = std.mem.Allocator;
const types = @import("../types.zig");
const units = @import("../units.zig");
const window = @import("../window/window.zig");
const Painter = @import("../paint/paint.zig").Painter;
const Text = @import("../text/text.zig").Text;
const layout = @import("../layout/layout.zig");
const controls = @import("../layout/controls.zig");
const dmg = @import("damage.zig");
const ptr = @import("pointer.zig");
const kbd = @import("keys.zig");
const tch = @import("touch.zig");
const ted = @import("edit.zig");
pub const history = @import("history.zig");
pub const rails = @import("bars.zig");
pub const pose = @import("pose.zig");
pub const History = history.History;
pub const selection = @import("selection.zig");
pub const Selection = selection.Selection;

pub const Rect = units.Rect;
pub const Node = types.Node;
pub const Box = layout.Box;
pub const Input = types.Input;
pub const Error = Allocator.Error;

pub const LiveUpdate = union(enum) {
    range: struct { node: *const Node, value: f64 },
    column: struct { cell: *const Node, slot: u32, width: f64 },
};

pub const Outcome = struct {
    changed: bool = false,
    pending: bool = false,
    handled: bool = false,
    event: types.Event = .press,
    input: Input = .{},
    payload: ?*anyopaque = null,
};

pub const Handler = struct {
    context: *anyopaque,
    is_dirty: *const fn (*anyopaque) bool,
    mark_dirty: *const fn (*anyopaque) void,
    handles: *const fn (*anyopaque, *const Node, types.Event) bool,
    event: *const fn (*anyopaque, Allocator, *const Node, types.Event, Input) Error!Outcome,
    set_live: *const fn (*anyopaque, LiveUpdate) bool,
    finish_live: *const fn (*anyopaque) ?f64,
    clear_live: *const fn (*anyopaque) void,
    held: ?*const fn (*anyopaque, *const Node) ?[2]u64 = null,
};

pub const Scene = struct {
    id: u32,
    handler: ?Handler = null,
    list: []const Node,
    boxes: []const Box,
    frames: []const layout.Frame = &.{},
    host: ?Slot = null,
    shape: Shape = .{},
};
pub const Slot = struct { scene: u32 = 0, id: []const u8 = "" };
pub const Rim = enum { none, start, end };
pub const Shape = struct {
    round: f32 = 0,
    lifted: bool = false,
    rim: Rim = .none,
    bleed: [3]f32 = @splat(0),
    pose: ?*const pose.Pose = null,
};
const Rows = struct {
    rows: layout.Rows,
    got: [2]u64,
    seen: u32,
    laid: layout.Rows,
    asked: [2]u64,
    asked_ns: u64,
};
const Plan = struct {
    way: enum { none, up, down },
    moved: u64,
    shift: u64,
    lead: [2]u64,
    next: u64,

    fn of(was: layout.Rows, now: layout.Rows, step: u64, room: u64, dragged: bool) Plan {
        const size = now.end - now.first;
        const moved = @max(was.first, now.first) - @min(was.first, now.first);
        const grown = if (dragged) 0 else @max(was.end, now.end) - @min(was.end, now.end);
        const shift = @max(moved, grown);
        const falls = was.first <= now.first and was.end <= now.end;
        const climbs = now.first <= was.first and now.end <= was.end;
        if (dragged or falls == climbs) return .{
            .way = .none,
            .moved = moved,
            .shift = shift,
            .lead = @splat(2 * step + @min(moved, size / 2)),
            .next = if (dragged) 8 else @max(8, @min(moved, size / 2)),
        };
        const ahead = @max(2 * step + @min(shift, size), room -| size -| step);
        return .{
            .way = if (falls) .down else .up,
            .moved = moved,
            .shift = shift,
            .lead = if (falls) .{ step, ahead } else .{ ahead, step },
            .next = @max(ahead / 2, @min(shift + step, ahead - 1)),
        };
    }

    fn holds(p: Plan, span: [2]u64, now: layout.Rows, need: u64, total: u64) bool {
        const above = if (p.way == .down) 0 else need;
        const below = if (p.way == .up) 0 else need;
        return span[0] <= now.first -| above and @min(total, now.end +| below) <= span[1];
    }

    fn sent(p: Plan, span: [2]u64, room: u64) [2]u64 {
        return switch (p.way) {
            .none => if (span[1] - span[0] <= room) span else .{ 0, 0 },
            .down => .{ @max(span[0], span[1] -| room), span[1] },
            .up => .{ span[0], @min(span[1], span[0] +| room) },
        };
    }
};
pub const Sink = struct {
    context: *anyopaque,
    outcome: *const fn (*anyopaque, scene: u32, node: *const Node, outcome: Outcome) void,
    key: *const fn (*anyopaque, key: window.Key) bool,
    picture: *const fn (*anyopaque, scene: u32, url: []const u8) bool,
};

const slow_us = 3000;
const whole_rows = 128;
const flight_ns = 16 * std.time.ns_per_ms;
const rouse_ns = 200 * std.time.ns_per_us;
pub const Moves = struct {
    at_ns: u64 = 0,
    from_ns: u64 = 0,
    cpu_ns: u64 = 0,
    faults: u64 = 0,
    use: units.ThreadUse = .{},
    waits: [3]u64 = @splat(0),
    sent_ms: u32 = 0,
    inputs: u32 = 0,
    held: u32 = 0,
    most: [2]u32 = @splat(0),
    frames: u32 = 0,
    late: u32 = 0,
    missed: u32 = 0,
    bare: u32 = 0,
    more: u32 = 0,
    starved: bool = false,
    first: [5]u64 = @splat(0),
    worst: [5]u64 = @splat(0),
    shown: [2]u64 = @splat(0),
    load: [2]u64 = @splat(0),
    since: [3]u64 = @splat(0),
    whole: [3]u64 = @splat(0),
    parts: [std.enums.values(units.Phase).len]u64 = @splat(0),
    marks: [2]u64 = @splat(0),
    steps: [3]u64 = @splat(0),

    pub fn start(m: *Moves, sent_ms: ?u32) void {
        const now_ns = units.clock(.MONOTONIC);
        if (m.inputs == 0) {
            m.at_ns = now_ns;
            const cpu_ns = units.clock(.THREAD_CPUTIME_ID);
            m.since = .{ cpu_ns, now_ns, units.clock(.PROCESS_CPUTIME_ID) };
        }
        m.inputs += 1;
        m.held += 1;
        const now_ms: u32 = @truncate(now_ns / std.time.ns_per_ms);
        const age_ms = now_ms -% (sent_ms orelse now_ms);
        m.most = .{ @max(m.most[0], m.held), @max(m.most[1], age_ms) };
        if (m.starved) return;
        m.from_ns, m.sent_ms = .{ now_ns, age_ms };
        m.cpu_ns, m.faults = .{ units.clock(.THREAD_CPUTIME_ID), units.faults(.thread) };
        m.use = .now();
        units.parts.start(now_ns, now_ns + slow_us * std.time.ns_per_us);
    }

    pub fn drew(m: *Moves, ns: u64, bare: bool) void {
        const now = [2]u64{ units.clock(.THREAD_CPUTIME_ID), units.clock(.MONOTONIC) };
        var load: [2]u64 = undefined;
        for (&load, now, m.shown) |*spent, at, was| spent.* = (at -| was) / std.time.ns_per_us;
        if (m.shown[0] != 0 and load[0] > m.load[0]) m.load = load;
        m.shown = now;
        const ends = [3]u64{ now[0], now[1], units.clock(.PROCESS_CPUTIME_ID) };
        var whole: [3]u64 = undefined;
        for (&whole, ends, m.since) |*spent, at, was| spent.* = (at -| was) / std.time.ns_per_us;
        if (m.since[1] != 0 and whole[2] > m.whole[2]) m.whole = whole;
        m.since = ends;
        m.held = 0;
        if (m.from_ns == 0) {
            m.more += @intFromBool(m.frames != 0 and load[0] > 1000);
            return;
        }
        const took = [5]u64{
            (units.clock(.MONOTONIC) -| m.from_ns) / std.time.ns_per_us,
            (ns -| m.from_ns) / std.time.ns_per_us,
            (units.clock(.THREAD_CPUTIME_ID) -| m.cpu_ns) / std.time.ns_per_us,
            units.faults(.thread) -| m.faults,
            m.sent_ms,
        };
        if (m.frames == 0) m.first = took;
        if (took[0] > m.worst[0]) {
            m.worst = took;
            const use: units.ThreadUse = .now();
            m.waits = .{ use.read, use.turns[0], use.turns[1] };
            const from = [3]u64{ m.use.read, m.use.turns[0], m.use.turns[1] };
            for (&m.waits, from) |*count, before| count.* -|= before;
            for (&m.parts, units.parts.took.values) |*us, part| us.* = part / std.time.ns_per_us;
            const handled, const asked = m.marks;
            m.steps = .{ m.from_ns -| ns, handled -| m.from_ns, asked -| m.from_ns };
            for (&m.steps) |*us| us.* /= std.time.ns_per_us;
        }
        m.late += @intFromBool(took[0] > slow_us);
        m.frames += 1;
        m.bare += @intFromBool(bare);
        m.from_ns, m.starved = .{ 0, false };
    }

    pub fn tell(m: *Moves) void {
        const log = std.log.scoped(.app);
        if (m.frames != 0) log.info("moves at {d} ns: {d} inputs, {d} frames, {d} over 3000 us, " ++
            "{d} tries with no image; commit us, frame start us, cpu us, pages in, sent ms ago: " ++
            "first {any}, slowest {any}; most cpu us between two images, over us {any}; " ++
            "{d} without their rows, {d} more over 1000 us with no new input; the " ++
            "slowest: event, compose, layout, shape, glyph, paint, picture, submit, trace us " ++
            "{any}, pages read, sleeps, times put off the CPU {any}, most inputs with no " ++
            "image between them, ms from send to read {any}; the slowest: us from the wake to " ++
            "the read, from the read to its end and to the last compose request {any}; most cpu " ++
            "of the process from the first input or an image to the next image: us of this " ++
            "thread, us passed, us of all threads {any}", .{
            m.at_ns, m.inputs, m.frames, m.late, m.missed, m.first,
            m.worst, m.load,   m.bare,   m.more, m.parts,  m.waits,
            m.most,  m.steps,  m.whole,
        });
        m.* = .{};
    }
};

pub const Images = struct {
    pub const Why = enum { none, motion, paint, layout, look, hover, tip, view };
    next: Why = .none,
    last: Why = .none,
    last_ns: u64 = 0,
    before: Why = .none,
    before_ns: u64 = 0,
    unseen_ns: u64 = 0,
    hovered: bool = false,

    pub fn begin(m: *Images, i: *const Interact, composed: bool, tipped: bool) void {
        const drawn: Why = if (i.stale) .layout else if (i.arrival) .paint else .motion;
        const asked: Why = if (composed) .view else if (tipped) .tip else drawn;
        const held = i.holds() and i.hold_ns != 0;
        m.next = if (held) .look else if (i.hover_ns != 0) .hover else asked;
    }

    pub fn sent(m: *Images, tap_ns: u64, period_ns: u64) void {
        const now_ns = units.clock(.MONOTONIC);
        const gap_ns = now_ns -| m.last_ns;
        const line = "image for the tap at {d} ns: {t}, sent {d} us after it, " ++
            "{d} us after the image before it: {t}";
        const slow = m.next == .tip or now_ns -| tap_ns > std.time.ns_per_ms;
        if (tap_ns != 0 and (slow or gap_ns < period_ns)) std.log.scoped(.app).info(line, .{
            tap_ns,
            m.next,
            (now_ns -| tap_ns) / std.time.ns_per_us,
            gap_ns / std.time.ns_per_us,
            m.last,
        });
        const moved_us = (now_ns -| m.unseen_ns) / std.time.ns_per_us;
        if (moved_us > 3000 and moved_us < 20_000) std.log.scoped(.app).info(
            "move at {d} ns had no image of its own, the hover changed {}, the next one is {t}, " ++
                "sent {d} us after it",
            .{ m.unseen_ns, m.hovered, m.next, moved_us },
        );
        m.last, m.last_ns, m.unseen_ns = .{ m.next, now_ns, 0 };
    }
};

pub const Ref = struct { scene: u32, id: []u8 };
pub const Hit = struct { s: usize, n: u32 };
const Spot = struct { frame: u32 = types.none, at: [2]f32 = .{ 0, 0 }, sway: f32 = 0 };

pub fn pagesOf(scenes: []const Scene) usize {
    if (scenes.len == 0) return 0;
    const last = scenes[scenes.len - 1].list;
    const tipped = last.len != 0 and std.mem.eql(u8, last[0].id, "tooltip");
    return scenes.len - @intFromBool(tipped);
}

fn swayOf(m: *const types.Motion) f32 {
    if (m.layout != null or m.timeline != null) return std.math.inf(f32);
    var far: f32 = 0;
    for ([_]?[2]f32{
        if (m.enter) |e| e.translation else null,
        if (m.exit) |e| e.translation else null,
        if (m.hover) |h| h.translation else null,
    }) |move| if (move) |t| {
        far += @max(@abs(t[0]), @abs(t[1]));
    };
    return 4 * far;
}

pub fn inside(r: Rect, p: [2]f32) bool {
    return p[0] >= r.x and p[1] >= r.y and p[0] < r.x + r.w and p[1] < r.y + r.h;
}

pub const Interact = struct {
    gpa: Allocator,
    win: *window.Window,
    painter: *Painter,
    texts: *Text,
    layout: *layout.Layout,
    sink: Sink,
    scenes: []const Scene = &.{},
    pages: usize = 0,
    turn: enum { whole, tip, owed } = .whole,
    rows: std.HashMapUnmanaged(u64, Rows, units.Hashed, 80) = .empty,
    stamp: u32 = 0,
    stale: bool = false,
    unhovered: bool = false,
    dirty: [2]Rect = @splat(.{}),
    asked: std.StringHashMapUnmanaged(bool) = .empty,
    arrival: bool = false,
    posed: bool = false,
    input_ns: u64 = 0,
    gap_ns: u64 = std.math.maxInt(u64),
    first_run: bool = false,
    point: [2]f32 = .{ 0, 0 },
    wheel: ?struct { at: [2]f32, on: ?Hit } = null,
    turned: f32 = 0,
    hover: ?Ref = null,
    hover_ns: u64 = 0,
    over: bool = false,
    bars: rails.Bars = .{},
    glided_ns: u64 = 0,
    tip: struct { id: u64 = 0, text: []const u8 = "" } = .{},
    press: ?Ref = null,
    released: ?Ref = null,
    waiting: bool = false,
    known: bool = false,
    hold_ns: u64 = 0,
    focus_ref: ?Ref = null,
    lens: ?Ref = null,
    keyed: bool = false,
    down: bool = false,
    used: bool = false,
    close_asked: bool = false,
    key_left: bool = false,
    main_asked: bool = false,
    clicked_ms: u64 = 0,
    clicked_at: [2]f32 = .{ 0, 0 },
    title_h: f32 = 0,
    drag: ptr.Drag = .{},
    passing: bool = false,
    wanting: bool = false,
    hopped: bool = false,
    leapt: bool = false,
    owed: bool = false,
    scaled: [2]f32 = @splat(0),
    waited_ns: u64 = 0,
    lack_ns: u64 = 0,
    bare: bool = false,
    touch: tch.State = .{},
    ed: ted.Edit = .{},
    sel: selection.Selection = .{},

    pub fn open(
        gpa: Allocator,
        win: *window.Window,
        painter: *Painter,
        texts: *Text,
        lay: *layout.Layout,
        sink: Sink,
    ) Error!*Interact {
        const i = try gpa.create(Interact);
        i.* = .{
            .gpa = gpa,
            .win = win,
            .painter = painter,
            .texts = texts,
            .layout = lay,
            .sink = sink,
        };
        return i;
    }

    pub fn close(i: *Interact) void {
        inline for (.{ i.drag.hold, i.drag.tap, i.touch.timer }) |slot|
            if (slot) |timer| i.win.events.removeTimer(timer);
        const rs = .{ &i.hover, &i.press, &i.released, &i.focus_ref, &i.lens };
        i.assign(&i.drag.gesture, 0, null);
        const held = .{ &i.drag.source, &i.drag.drop, &i.drag.tapped, &i.touch.from };
        inline for (rs ++ held) |r| i.assign(r, 0, null);
        i.ed.deinit(i.gpa);
        i.sel.deinit(i.gpa);
        i.rows.deinit(i.gpa);
        var it = i.asked.keyIterator();
        while (it.next()) |k| i.gpa.free(k.*);
        i.asked.deinit(i.gpa);
        i.gpa.destroy(i);
    }

    pub fn forget(i: *Interact, url: []const u8) void {
        if (i.asked.fetchRemove(url)) |kv| i.gpa.free(kv.key);
    }

    pub fn retry(i: *Interact) void {
        i.bare = false;
        const known = i.asked.count();
        var it = i.asked.iterator();
        while (it.next()) |e| if (e.value_ptr.*) {
            i.gpa.free(e.key_ptr.*);
            i.asked.removeByPtr(e.key_ptr);
        };
        if (i.asked.count() != known and !i.stale) dmg.again(i);
    }

    pub fn setScenes(i: *Interact, scenes: []const Scene) void {
        const pages = pagesOf(scenes);
        const kept = pages != scenes.len and i.scenes.len != 0 and pages == i.pages;
        i.turn = if (kept and i.turn != .owed) .tip else .whole;
        i.pages = pages;
        i.scenes = scenes;
        i.wheel = null;
        if (i.tip.id != 0) i.tip.text = found: {
            for (scenes) |sc| for (sc.list) |n| {
                if (n.tip.len != 0 and hash(0, n.tip) == i.tip.id) break :found n.tip;
            };
            break :found "";
        };
        if (scenes.len == 0) return;
        i.stamp +%= 1;
        ted.refresh(i);
        ted.spring(i);
        if (i.drag.axis != null and !i.layout.stale) if (i.findRef(i.press)) |h| {
            ptr.barAt(i, h, false, 1);
            if (i.layout.stale) i.redraw();
        };
        if (ptr.openPopup(i)) |o| if (i.scenes[o.s].list[o.n].widget.popup.keyboard) |kb| {
            const sc = i.scenes[o.s];
            const at = i.findRef(i.focus_ref);
            const typing = ted.current(i) != null;
            if (!typing and !ptr.within(o, sc.list[o.n].end, at)) i.focus(sc.id, kb.query);
        };
        i.passing, i.wanting = .{ false, false };
        while (i.pendingRows()) |r| {
            var arena = std.heap.ArenaAllocator.init(i.gpa);
            defer arena.deinit();
            i.send(arena.allocator(), r.s, r.n, .edit, .{ .rows = r.rows });
        }
        const before = i.rows.count();
        var it = i.rows.iterator();
        while (it.next()) |entry| {
            if (entry.value_ptr.seen != i.stamp) i.rows.removeByPtr(entry.key_ptr);
        }
        if (i.rows.count() != before) units.rehash(&i.rows);
    }

    fn rolls(i: *const Interact, scene: u32, id: []const u8) bool {
        const e = i.layout.find(scene, id) orelse return false;
        const sc = i.layout.scenes.getPtr(scene) orelse return false;
        const by = sc.map.getPtr(e.under) orelse return false;
        return by.glide[1].active and by.paused;
    }

    fn pendingRows(i: *Interact) ?struct { s: usize, n: u32, rows: [3]u64 } {
        const now_ns = units.clock(.MONOTONIC);
        for (i.scenes, 0..) |sc, s| {
            const handler = sc.handler orelse continue;
            for (sc.list, 0..) |*node, n| {
                if (node.widget != .window_list) continue;
                const rows = i.layout.rows(sc.id, node.id) orelse continue;
                if (rows.end <= rows.first) continue;
                const wl = node.widget.window_list;
                const slot = i.rows.getOrPut(i.gpa, hash(sc.id, node.id)) catch continue;
                const have = wl.ranges;
                const got: [2]u64 = if (have.len > 0)
                    .{ have[0].start, have[0].len }
                else
                    .{ 0, 0 };
                const old = slot.value_ptr;
                const was = if (slot.found_existing) old.laid else rows;
                const dragged = i.drag.axis != null;
                const step: u64 = @max(8, wl.per_row);
                const plan: Plan = .of(was, rows, step, got[1], dragged);
                const moved = plan.moved;
                const lead_ns = i.layout.lead_ns;
                const fast = !i.first_run and i.gap_ns <= lead_ns + lead_ns / 2;
                const size = rows.end - rows.first;
                i.leapt = i.leapt or (fast and 2 * moved >= size);
                i.hopped = i.hopped or i.leapt;
                const has = [2]u64{ got[0], got[0] + got[1] };
                const held = has[0] <= rows.first and rows.end <= has[1];
                const hops = moved >= size and i.layout.eyed(sc.id, node.id) != null;
                const past = !held and (hops or dragged);
                const near_by = if (moved < size) step else 0;
                const lead: [2]u64 = if (past) @splat(near_by) else plan.lead;
                const few = !past and wl.total <= whole_rows;
                const extra: u64 = if (past) 0 else 16 -| rows.first;
                const hi = @min(wl.total, rows.end +| lead[1] +| extra);
                var span: [2]u64 = if (few) .{ 0, wl.total } else .{ rows.first -| lead[0], hi };
                const built = if (node.end > n + 1) sc.list[node.end - 1].row + 1 else 0;
                const covered = built != 0 and sc.list[n + 1].row <= rows.first and
                    rows.end <= built;
                const eye: [2]u64 = i.layout.eyed(sc.id, node.id) orelse .{ rows.first, rows.end };
                const bare = !slot.found_existing and held and built != 0 and
                    (eye[0] < sc.list[n + 1].row or built < eye[1]);
                i.wanting = i.wanting or !covered;
                i.passing = i.wanting and dragged;
                const still = plan.shift == 0;
                const resting = slot.found_existing and still and old.rows.top != rows.top;
                const next = if (still) 0 else plan.next;
                const flying = slot.found_existing and !past and !dragged and
                    now_ns -| old.asked_ns < flight_ns and
                    plan.holds(old.asked, rows, next, wl.total);
                if (resting and !few and i.rolls(sc.id, node.id)) {
                    if (flying) span = old.asked else if (held) span = has;
                }
                const kept = if (still) covered or bare else plan.holds(has, rows, next, wl.total);
                const parked = i.layout.isParked(sc.id, node.id);
                const near = parked or (!resting and (kept or flying));
                if (bare) {
                    handler.mark_dirty(handler.context);
                    i.redraw();
                }
                if (slot.found_existing) {
                    const same = std.meta.eql(old.rows, rows);
                    const laid = if (covered)
                        old.laid.first <= rows.first and rows.end <= old.laid.end
                    else
                        old.laid.first == rows.first and old.laid.end == rows.end;
                    if ((covered or held) and !laid) {
                        handler.mark_dirty(handler.context);
                        i.redraw();
                    }
                    old.seen = i.stamp;
                    old.laid = rows;
                    if (near or (same and std.meta.eql(old.got, got))) continue;
                }
                old.* = .{
                    .rows = rows,
                    .got = got,
                    .seen = i.stamp,
                    .laid = rows,
                    .asked = if (near) .{ 0, 0 } else plan.sent(span, got[1]),
                    .asked_ns = now_ns,
                };
                if (near) continue;
                return .{ .s = s, .n = @intCast(n), .rows = .{ span[0], span[1], rows.top } };
            }
        }
        return null;
    }

    pub fn event(i: *Interact, arena: Allocator, e: window.Event) void {
        const urgent = switch (e) {
            .press, .release, .scroll, .touch => true,
            .motion => i.down,
            .key => |k| k.down,
            else => false,
        };
        if (urgent) {
            const at_ns = units.clock(.MONOTONIC);
            const run = e == .motion or e == .scroll;
            i.gap_ns = if (run) at_ns -| i.input_ns else std.math.maxInt(u64);
            i.first_run = run and i.hold_ns != 0;
            i.input_ns, i.bare = .{ at_ns, false };
            i.win.draw_now = true;
        }
        const tap = e == .press or e == .release or e == .key;
        if (urgent) i.hold_ns = if (tap) std.math.maxInt(u64) else 0;
        const began = e == .touch and e.touch.phase == .down;
        if (urgent and (e == .press or e == .key or began)) {
            if (i.waiting) i.unpress();
            i.waiting, i.known = .{ false, false };
        }
        if (i.down and (e == .leave or (e == .press and e.press.button == 1))) {
            i.used = true;
            ptr.release(i, arena, .{ .x = i.point[0], .y = i.point[1], .button = 1 });
        }
        var lost = false;
        switch (e) {
            .motion => |p| {
                i.over = true;
                ptr.motion(i, arena, p);
            },
            .press => |p| ptr.press(i, arena, p),
            .release => |p| {
                const tracks = i.hover != null or i.press == null;
                ptr.release(i, arena, p);
                if (tracks and p.button == 1) ptr.motion(i, arena, p);
            },
            .leave => {
                if (!i.down) i.drag.head = null;
                i.over = false;
                _ = rails.light(i, null);
                i.tip = .{};
                i.setHover(null);
            },
            .scroll => |s| {
                const calm = !i.stale;
                lost = ptr.scroll(i, arena, s);
                const slid = lost and calm and i.stale and !i.layout.stale;
                if (slid and i.layout.motions.items.len == 0)
                    i.stale, i.unhovered, i.gap_ns = .{ false, true, 0 };
            },
            .files => |paths| ptr.files(i, arena, paths),
            .key => |k| kbd.key(i, arena, k),
            .focus => |on| {
                ted.windowFocus(i, on);
                lost = !on;
            },
            .text, .paste => |s| ted.typed(i, s),
            .preedit => |p| ted.preedit(i, p),
            .delete_text => |d| ted.deleteAround(i, d),
            .resize => lost = true,
            .touch => |t| lost = tch.event(i, arena, t, t.at_ns orelse units.clock(.MONOTONIC)),
            .frame, .close, .disconnected, .token, .appearance, .paste_image => {},
            .lifecycle, .surface, .insets, .keyboard, .picked, .refused => {},
        }
        const glides = lost and e == .scroll and e.scroll.wheel and !i.layout.reduced;
        if (glides) i.gap_ns, i.glided_ns = .{ std.math.maxInt(u64), i.input_ns };
        if (glides and !i.down) i.used = false;
        if (!lost or i.layout.pointed.key == 0) return;
        const menu = ptr.openPopup(i) orelse return;
        const sc = i.scenes[menu.s];
        if (sc.handler) |h| if (h.is_dirty(h.context)) return;
        const opener = sc.list[menu.n].parent;
        if (opener == types.none) return;
        const pointed = i.layout.pointed;
        if (pointed.scene != sc.id or pointed.key != hash(0, sc.list[opener].id)) return;
        if (i.target(menu, &.{.press})) |t| i.send(arena, t.s, t.n, .press, .{});
    }

    pub const arrived = dmg.arrive;
    pub const askLeft = dmg.askLeft;
    pub const readAhead = dmg.readAhead;
    pub const heldDown = dmg.heldDown;
    pub const keepAsks = dmg.keepAsks;
    pub const reveal = ted.reveal;
    pub const shortcut = kbd.shortcut;
    pub const cycle = kbd.cycle;

    pub fn takeArrival(i: *Interact) bool {
        i.wheel = null;
        defer i.arrival = false;
        return i.arrival;
    }

    pub fn holds(i: *const Interact) bool {
        return i.waiting or (i.down and !i.used and i.press != null);
    }

    pub fn sees(i: *const Interact, urls: []const []const u8) bool {
        for (i.scenes) |sc| for (sc.list[0..sc.boxes.len], sc.boxes) |*node, *box| {
            if (!box.shown or box.hidden or box.ahead) continue;
            var shown = dmg.urlsOf(node);
            while (shown.next()) |url| for (urls) |got| {
                if (std.mem.eql(u8, url, got)) return true;
            };
        };
        return false;
    }

    pub fn nearsNext(i: *const Interact) bool {
        if (i.gap_ns == std.math.maxInt(u64)) return false;
        const lead_ns = i.layout.lead_ns;
        const ran_ns = units.clock(.MONOTONIC) -| i.input_ns;
        const late = ran_ns >= lead_ns / 8 * 5 and ran_ns < lead_ns;
        return late and i.gap_ns <= lead_ns / 2 * 3;
    }

    pub fn wanted(i: *Interact, scene: u32, node: *const Node) void {
        if (!i.nearsNext()) dmg.missing(i, scene, node);
    }

    pub fn heldUntil(i: *const Interact) ?u64 {
        const until_ns =
            if (i.bare) i.lack_ns +| ptr.bare_ns else if (i.holds()) i.hold_ns else 0;
        return if (units.clock(.MONOTONIC) < until_ns) until_ns else null;
    }

    pub fn rouse(i: *Interact) void {
        if (i.texts.fonts.inked or i.texts.fonts.owed_ns != 0) return;
        const until_ns = units.clock(.MONOTONIC) +| rouse_ns;
        for ([_]bool{ true, false }) |listed| for (i.scenes) |sc| {
            var end: usize = 0;
            for (sc.list[0..sc.boxes.len], sc.boxes, 0..) |*node, *box, n| {
                if (node.widget == .window_list) end = @max(end, node.end);
                if ((n < end) != listed or !box.shown or box.hidden) continue;
                if (!controls.labelled(node) or node.widget == .text_area) continue;
                if (units.clock(.MONOTONIC) >= until_ns) return;
                i.texts.rouse(node.label, &controls.textStyle(node));
            }
        };
    }

    pub fn redraw(i: *Interact) void {
        i.stale = true;
        i.win.requestFrame(0);
    }

    pub fn follow(i: *Interact) void {
        if (i.layout.stale) return i.redraw();
        for (i.layout.motions.items) |m| i.painter.animate(m) catch return i.redraw();
        i.layout.motions.clearRetainingCapacity();
        i.win.requestFrame(0);
    }

    pub const paint = dmg.paintAll;

    pub fn show(i: *Interact) bool {
        i.painter.sparse = i.layout.due == std.math.inf(f64);
        i.painter.show();
        dmg.owe(i);
        return i.painter.drawn();
    }

    pub fn focus(i: *Interact, scene: u32, id: ?[]const u8) void {
        const same = if (i.focus_ref) |r|
            id != null and r.scene == scene and std.mem.eql(u8, r.id, id.?)
        else
            id == null;
        if (same) return;
        var next: ?Ref = null;
        i.assign(&next, scene, id);
        ted.leave(i);
        var grows = false;
        for ([2]?Ref{ i.focus_ref, next }) |ref| {
            const h = i.findRef(ref) orelse continue;
            const list = i.scenes[h.s].list;
            var up = h.n;
            while (up != types.none and !grows) : (up = list[up].parent) {
                grows = list[up].style.focus_width != null;
            }
        }
        if (grows or i.ed.met.h > 0) i.redraw() else i.repaint();
        if (i.focus_ref) |r| i.gpa.free(r.id);
        i.focus_ref = next;
        ted.enter(i);
    }

    pub fn focused(i: *const Interact) ?[]const u8 {
        return if (i.focus_ref) |r| r.id else null;
    }

    pub fn assign(i: *Interact, slot: *?Ref, scene: u32, id: ?[]const u8) void {
        if (slot.*) |r| i.gpa.free(r.id);
        slot.* = null;
        if (id) |v| {
            const copy = i.gpa.dupe(u8, v) catch return;
            slot.* = .{ .scene = scene, .id = copy };
        }
    }

    pub fn is(ref: ?Ref, scene: u32, id: []const u8) bool {
        const r = ref orelse return false;
        return r.scene == scene and std.mem.eql(u8, r.id, id);
    }

    pub fn find(i: *const Interact, scene: u32, id: []const u8) ?Hit {
        for (i.scenes, 0..) |sc, s| {
            if (sc.id != scene) continue;
            for (sc.list, 0..) |*node, n| {
                if (std.mem.eql(u8, node.id, id)) return .{ .s = s, .n = @intCast(n) };
            }
        }
        return null;
    }

    pub fn findRef(i: *const Interact, ref: ?Ref) ?Hit {
        const r = ref orelse return null;
        return i.find(r.scene, r.id);
    }

    pub fn touchRef(i: *Interact, ref: ?Ref) void {
        if (ref != null) i.repaint();
    }

    pub fn touchPress(i: *Interact, ref: ?Ref) void {
        if (pressShows(i, ref)) return i.repaint();
        if (ref != null) i.win.requestFrame(0);
    }

    pub fn unpress(i: *Interact) void {
        i.touchPress(i.released);
        i.assign(&i.released, 0, null);
    }

    pub fn repaint(i: *Interact) void {
        i.arrival = true;
        i.win.requestFrame(0);
    }

    pub fn stateOf(i: *const Interact, scene: u32, id: []const u8) controls.State {
        const hovered = is(i.hover, scene, id);
        const held = i.down and i.drag.axis == null and i.drag.head == null and !i.drag.local;
        const pressed = (held and is(i.press, scene, id)) or is(i.released, scene, id);
        const foc = is(i.focus_ref, scene, id);
        return .{ .hovered = hovered, .pressed = pressed, .focused = foc, .ring = i.keyed and foc };
    }

    pub fn editOf(i: *Interact, scene: u32, node: *const Node) ?*const controls.Edit {
        if (!is(i.focus_ref, scene, node.id) or !ted.editable(node)) return null;
        return ted.view(i);
    }

    pub fn rest(i: *const Interact, sc: Scene, frame: u32, p: [2]f32, now: u64) [2]f32 {
        var q = pose.under(sc, p, now);
        var at = frame;
        while (at != types.none) : (at = sc.frames[at].parent) {
            const f = sc.frames[at];
            const d = i.layout.drift(sc.id, f, &sc.list[f.node], now);
            q = .{ q[0] - d[0], q[1] - d[1] };
        }
        return q;
    }

    pub fn framed(i: *const Interact, sc: Scene, frame: u32, p: [2]f32, now: u64) bool {
        var at = frame;
        while (at != types.none) : (at = sc.frames[at].parent) {
            const edge = sc.frames[at].clip orelse continue;
            if (!inside(edge, i.rest(sc, sc.frames[at].parent, p, now))) return false;
        }
        return true;
    }

    fn spotOf(i: *const Interact, sc: Scene, spots: []Spot, frame: u32, p: [2]f32, now: u64) Spot {
        if (frame == types.none) return .{ .at = pose.under(sc, p, now) };
        const held = &spots[frame % spots.len];
        if (held.frame == frame) return held.*;
        const f = sc.frames[frame];
        const node = &sc.list[f.node];
        var out = i.spotOf(sc, spots, f.parent, p, now);
        const moves = if (f.motion) node.style.motion else null;
        const sway: f32 = if (moves) |m| swayOf(m) else 0;
        if (f.scroll or std.math.isInf(sway)) {
            const d = i.layout.drift(sc.id, f, node, now);
            out.at = .{ out.at[0] - d[0], out.at[1] - d[1] };
        } else out.sway += sway;
        out.frame = frame;
        held.* = out;
        return out;
    }

    pub fn hit(i: *const Interact, p: [2]f32) ?Hit {
        const now = units.clock(.MONOTONIC);
        var best: ?Hit = null;
        var top: i32 = 0;
        for (i.scenes, 0..) |sc, s| {
            var spots: [16]Spot = @splat(.{});
            var spot = i.spotOf(sc, &spots, types.none, p, now);
            for (sc.boxes, sc.list, 0..) |*b, *node, n| {
                if (!b.shown or (best != null and b.layer < top)) continue;
                if (b.frame != spot.frame) spot = i.spotOf(sc, &spots, b.frame, p, now);
                const area = b.pressArea();
                const sway = spot.sway;
                const w, const h = .{ area.w + 2 * sway, area.h + 2 * sway };
                const wide: Rect = .{ .x = area.x - sway, .y = area.y - sway, .w = w, .h = h };
                const pinned = if (controls.locateRect(node, b)) |r| inside(r, spot.at) else false;
                if (!pinned and !inside(wide, spot.at)) continue;
                const passive = sc.handler != null and node.widget == .container and
                    !node.interactive and node.style.background[3] == 0 and
                    !node.style.scroll_x and !node.style.scroll_y and !(n == 0 and b.sheet);
                if (passive) continue;
                const q = if (sway == 0) spot.at else i.rest(sc, b.frame, p, now);
                if (!pinned and !inside(area, q)) continue;
                const slid = b.frame != types.none and sc.frames[b.frame].scroll;
                const kept = if (slid)
                    inside(b.local, q) and i.framed(sc, b.frame, p, now)
                else
                    inside(b.clip, q);
                if (kept) best, top = .{ .{ .s = s, .n = @intCast(n) }, b.layer };
            }
        }
        return best;
    }

    pub fn interactive(i: *const Interact, h: Hit, ev: types.Event) bool {
        const sc = i.scenes[h.s];
        const node = &sc.list[h.n];
        if (!node.enabled) return false;
        if (sc.handler) |handler| return handler.handles(handler.context, node, ev);
        return node.widget != .container and node.widget != .text;
    }

    pub fn target(i: *const Interact, from: Hit, events: []const types.Event) ?Hit {
        for (events) |ev| {
            var h = from;
            while (true) {
                if (i.interactive(h, ev)) return h;
                const parent = i.scenes[h.s].list[h.n].parent;
                if (parent == types.none) break;
                h.n = parent;
            }
        }
        return null;
    }

    pub fn send(
        i: *Interact,
        arena: Allocator,
        s: usize,
        n: u32,
        ev: types.Event,
        input: Input,
    ) void {
        const sc = i.scenes[s];
        const node = &sc.list[n];
        var out: Outcome = .{ .event = ev, .input = input };
        if (sc.handler) |handler| {
            out = handler.event(handler.context, arena, node, ev, input) catch return;
            out.event = ev;
            out.input = input;
        }
        const shuts = out.changed and node.active;
        if (ev == .press and out.pending and !shuts) i.waiting = true;
        if (out.changed and !i.waiting) i.hold_ns = 0;
        const opens = ev == .press and switch (node.widget) {
            .choice, .menu, .file_picker => true,
            else => false,
        };
        const quiet = !out.handled and !out.changed and !out.pending;
        if (sc.handler != null and !opens and quiet) return;
        i.touchPress(i.released);
        if (sc.handler == null or out.changed) i.redraw();
        i.sink.outcome(i.sink.context, sc.id, node, out);
    }

    pub fn hoverTo(i: *Interact, h: ?Hit) void {
        const left = i.hover != null;
        i.setHover(h);
        if (left and i.hover == null) i.hover_ns = units.clock(.MONOTONIC);
    }

    pub fn setHover(i: *Interact, h: ?Hit) void {
        const old = i.hover;
        const scene: u32 = if (h) |v| i.scenes[v.s].id else 0;
        const id: ?[]const u8 = if (h) |v| i.scenes[v.s].list[v.n].id else null;
        const to = i.partner(h);
        const same = if (id) |v|
            is(old, scene, v) and i.layout.host.scene == to.scene and
                std.mem.eql(u8, i.layout.host.id, to.id)
        else
            old == null;
        if (same) return;
        i.win.draw_now = true;
        i.hover_ns = if (h != null) units.clock(.MONOTONIC) else 0;
        i.layout.mark(&i.layout.host, to.scene, to.id);
        i.redraw();
        if (old) |r| i.layout.mark(&i.layout.hover, r.scene, null);
        i.assign(&i.hover, scene, id);
        if (id != null) i.layout.mark(&i.layout.hover, scene, id);
    }

    pub fn slotOf(i: *const Interact, h: Hit) ?Hit {
        const slot = i.scenes[h.s].host orelse return null;
        return i.find(slot.scene, slot.id);
    }

    fn partner(i: *const Interact, h: ?Hit) Slot {
        const on = h orelse return .{};
        const sc = i.scenes[on.s];
        if (sc.host) |slot| return slot;
        for (i.scenes) |guest| {
            const slot = guest.host orelse continue;
            if (slot.scene != sc.id or guest.list[0].widget != .gesture) continue;
            const at = i.find(slot.scene, slot.id) orelse continue;
            if (besides(sc, at.n, on.n)) return .{ .scene = guest.id, .id = guest.list[0].id };
        }
        return .{};
    }

    pub fn rehover(i: *Interact, arena: Allocator) void {
        if (!i.over or i.down) return;
        if (i.findRef(i.hover)) |h| return i.setHover(h);
        ptr.motion(i, arena, .{ .x = i.point[0], .y = i.point[1] });
    }
};

pub fn isPlate(node: *const Node) bool {
    const lit = if (node.style.motion) |m| m.hover != null else false;
    return lit and node.widget == .container and node.style.background[3] > 0;
}

pub fn besides(sc: Scene, n: usize, press: u32) bool {
    const up = sc.list[n].parent;
    if (up == types.none) return false;
    const owner = &sc.list[up];
    if (owner.widget == .window_list or owner.widget == .popup) return false;
    return press >= up and press < owner.end;
}

fn showsPress(node: *const Node) bool {
    const paint = node.style.paint;
    const spec = if (paint) |p| p.range else null;
    return switch (node.widget) {
        .range => |w| w.rate > 0 or if (spec) |g| g.thumb_size != g.active_thumb_size else false,
        .custom => true,
        else => if (paint) |p| !p.hide_lift or p.press_fill != null else true,
    };
}

pub fn pressShows(i: *const Interact, ref: ?Ref) bool {
    const at = i.findRef(ref) orelse return false;
    const sc = i.scenes[at.s];
    const gone = at.n < sc.boxes.len and (!sc.boxes[at.n].shown or sc.boxes[at.n].hidden);
    if (!gone and showsPress(&sc.list[at.n])) return true;
    for (sc.list, 0..) |*node, n| {
        if (!isPlate(node) or !showsPress(node)) continue;
        if ((n > at.n and n < sc.list[at.n].end) or besides(sc, n, at.n)) return true;
    }
    return i.layout.table == .liquid;
}

const fixtures = @import("../fixtures.zig");

test "a point on the top left edge is inside and a point on the bottom right edge is outside" {
    const r: Rect = .{ .x = 10, .y = 10, .w = 10, .h = 10 };
    try std.testing.expect(inside(r, .{ 10, 10 }));
    try std.testing.expect(inside(r, .{ 19.5, 19.5 }));
    try std.testing.expect(!inside(r, .{ 20, 15 }));
    try std.testing.expect(!inside(r, .{ 15, 9 }));
}

test "a wait for an answer shapes shown texts again, one time after each release of the fonts" {
    const t = try Text.open(std.testing.allocator, undefined);
    defer t.close();
    var list = [_]Node{fixtures.button("go")};
    list[0].label = "Go";
    const boxes = [_]Box{fixtures.box(0, 0, 40, 20, 0)};
    var i = fixtures.interact(std.testing.allocator, .{
        .texts = t,
        .scenes = &.{.{ .id = 1, .list = &list, .boxes = &boxes }},
    });
    for (0..2) |_| {
        i.rouse();
        try std.testing.expect(t.fonts.inked and t.layouts.count() == 0);
        const chains = t.fonts.chains.items.len;
        i.rouse();
        try std.testing.expectEqual(chains, t.fonts.chains.items.len);
        t.fonts.release();
        try std.testing.expect(!t.fonts.inked and t.fonts.owed_ns == 0);
    }
}

test "hit gives the node of the highest layer under the point; on one layer the later node wins" {
    const list = [_]Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.button("a"),
        fixtures.button("b"),
        fixtures.button("low"),
        fixtures.button("hidden"),
        fixtures.node("label", .{ .text = "Play" }, &fixtures.plain),
        fixtures.button("play"),
    };
    var boxes = [_]Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(10, 10, 40, 40, 0),
        fixtures.box(30, 30, 40, 40, 0),
        fixtures.box(30, 30, 40, 40, -1),
        fixtures.box(80, 80, 10, 10, 0),
        fixtures.box(10, 76, 20, 8, 0),
        fixtures.box(4, 72, 40, 16, 0),
    };
    boxes[4].shown = false;
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var i: Interact = undefined;
    i.scenes = &scenes;
    try std.testing.expectEqual(@as(u32, 0), i.hit(.{ 5, 5 }).?.n);
    try std.testing.expectEqual(@as(u32, 1), i.hit(.{ 15, 15 }).?.n);
    try std.testing.expectEqual(@as(u32, 2), i.hit(.{ 40, 40 }).?.n);
    try std.testing.expectEqual(@as(u32, 0), i.hit(.{ 85, 85 }).?.n);
    try std.testing.expectEqual(@as(u32, 6), i.hit(.{ 20, 80 }).?.n);
    try std.testing.expect(i.hit(.{ 150, 50 }) == null);
}

test "only a picture of a node in sight is seen, not one of a row built ahead" {
    const cover: types.Widget = .{ .image = .{ .url = "/images/a.256" } };
    const list = [_]Node{fixtures.node("cover", cover, &fixtures.plain)};
    for ([_]bool{ false, true }) |ahead| {
        var boxes = [_]Box{fixtures.box(0, 0, 40, 40, 0)};
        boxes[0].ahead = ahead;
        const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
        const i = fixtures.interact(std.testing.allocator, .{ .scenes = &scenes });
        try std.testing.expectEqual(!ahead, i.sees(&.{"/images/a.256"}));
        try std.testing.expect(!i.sees(&.{"/images/b.256"}));
    }
}

test "hit takes a point in the press area around a small toggle" {
    const off: types.Widget = .{ .toggle = .{ .label = "", .checked = false } };
    const list = [_]Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("switch", off, &fixtures.plain),
    };
    var boxes = [_]Box{ fixtures.box(0, 0, 100, 100, 0), fixtures.box(40, 40, 36, 20, 0) };
    boxes[1].least = 44;
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var i: Interact = undefined;
    i.scenes = &scenes;
    try std.testing.expectEqual(@as(u32, 1), i.hit(.{ 58, 29 }).?.n);
    try std.testing.expectEqual(@as(u32, 1), i.hit(.{ 39, 50 }).?.n);
    try std.testing.expectEqual(@as(u32, 0), i.hit(.{ 58, 27 }).?.n);
}

test "a target climbs from a passive node to its enabled control" {
    var list = [_]Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("label", .{ .text = "t" }, &fixtures.plain),
        fixtures.button("go"),
        fixtures.button("off"),
    };
    for (list[1..]) |*child| child.parent = 0;
    list[3].enabled = false;
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &.{} }};
    var i: Interact = undefined;
    i.scenes = &scenes;
    try std.testing.expectEqual(@as(u32, 2), i.target(.{ .s = 0, .n = 2 }, &.{.press}).?.n);
    try std.testing.expect(i.target(.{ .s = 0, .n = 1 }, &.{.press}) == null);
    try std.testing.expect(i.target(.{ .s = 0, .n = 3 }, &.{.press}) == null);
}

test "find, focused and the state of a node follow the references" {
    const list = [_]Node{ fixtures.button("root"), fixtures.button("go") };
    const scenes = [_]Scene{.{ .id = 7, .list = &list, .boxes = &.{} }};
    var i: Interact = undefined;
    i.scenes = &scenes;
    try std.testing.expectEqual(@as(u32, 1), i.find(7, "go").?.n);
    try std.testing.expect(i.find(8, "go") == null);
    try std.testing.expect(i.find(7, "gone") == null);
    var name = "go".*;
    const ref: Ref = .{ .scene = 7, .id = &name };
    i.hover = ref;
    i.released = null;
    i.focus_ref = ref;
    i.press = null;
    i.down = true;
    i.keyed = false;
    const state = i.stateOf(7, "go");
    try std.testing.expect(state.hovered and state.focused and !state.pressed);
    try std.testing.expect(!i.stateOf(7, "root").hovered);
    try std.testing.expectEqualStrings("go", i.focused().?);
    i.press = ref;
    i.drag = .{};
    try std.testing.expect(i.stateOf(7, "go").pressed);
    const head: ptr.Head = .{ .slot = 0, .edge = false };
    for ([_]ptr.Drag{ .{ .axis = 0 }, .{ .head = head }, .{ .local = true } }) |grab| {
        i.drag = grab;
        try std.testing.expect(!i.stateOf(7, "go").pressed);
    }
    i.down = false;
    try std.testing.expect(!i.stateOf(7, "go").pressed);
    try std.testing.expect(!Interact.is(null, 7, "go"));
    try std.testing.expect(!Interact.is(ref, 8, "go"));
}

test "a pointer focus draws no focus ring and a key focus does" {
    var id = "item-action".*;
    var i: Interact = undefined;
    i.hover, i.press, i.down, i.keyed = .{ null, null, false, false };
    i.released = null;
    i.focus_ref = .{ .scene = 1, .id = &id };
    try std.testing.expect(i.stateOf(1, "item-action").focused);
    try std.testing.expect(!i.stateOf(1, "item-action").ring);
    i.keyed = true;
    try std.testing.expect(i.stateOf(1, "item-action").ring);
}

test "a picture arrival or a changed control state asks for one paint without a layout pass" {
    var name = "go".*;
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var i = fixtures.interact(std.testing.allocator, .{ .win = &win });
    i.touchRef(null);
    try std.testing.expect(!i.takeArrival() and !win.frame_wanted);
    i.touchRef(.{ .scene = 7, .id = &name });
    try std.testing.expect(!i.stale and win.frame_wanted);
    try std.testing.expect(i.takeArrival() and !i.takeArrival());
    win.frame_wanted = false;
    i.repaint();
    try std.testing.expect(!i.stale and win.frame_wanted and i.takeArrival());
}

test "a press asks for a paint only where a pressed look is drawn, and always for a frame" {
    const gpa = std.testing.allocator;
    const quiet: types.Paint = .{ .hide_lift = true };
    const quiet_style: types.Style = .{ .paint = &quiet };
    const swells: types.Paint = .{
        .range = .{ .track_height = 4, .thumb_size = 0, .active_thumb_size = 8 },
    };
    const swell_style: types.Style = .{ .paint = &swells };
    const lit: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const plated: types.Style = .{ .motion = &lit, .background = .{ 0.3, 0.3, 0.3, 1 } };
    var ticking = fixtures.slider();
    ticking.range.rate = 1;
    var list = [_]Node{
        fixtures.button("go"),
        fixtures.node("link", .{ .button = "" }, &quiet_style),
        fixtures.node("level", fixtures.slider(), &fixtures.plain),
        fixtures.node("seek", fixtures.slider(), &swell_style),
        fixtures.node("tick", ticking, &fixtures.plain),
        fixtures.node("card", .{ .button = "" }, &quiet_style),
        fixtures.node("plate", .container, &plated),
        fixtures.button("closed"),
    };
    for (&list, 1..) |*node, end| node.end = @intCast(end);
    list[5].end = 7;
    list[6].parent = 5;
    var boxes: [list.len]Box = @splat(fixtures.box(0, 0, 40, 40, 0));
    boxes[7].shown = false;
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    var i = fixtures.interact(gpa, .{ .win = &win, .layout = &l, .scenes = &scenes });
    defer i.assign(&i.press, 0, null);
    for ([_]struct { id: []const u8, paints: bool }{
        .{ .id = "go", .paints = true },
        .{ .id = "link", .paints = false },
        .{ .id = "level", .paints = false },
        .{ .id = "seek", .paints = true },
        .{ .id = "tick", .paints = true },
        .{ .id = "card", .paints = true },
        .{ .id = "closed", .paints = false },
        .{ .id = "gone", .paints = false },
    }) |case| {
        win.frame_wanted = false;
        i.assign(&i.press, 1, case.id);
        i.touchPress(i.press);
        try std.testing.expectEqual(case.paints, i.takeArrival());
        try std.testing.expect(win.frame_wanted);
    }
    l.table = .liquid;
    i.assign(&i.press, 1, "link");
    i.touchPress(i.press);
    try std.testing.expect(i.takeArrival());
}

test "a press on a picker, a choice or a menu reaches the driver with no action of the page" {
    var stub: ptr.Stub = .{ .rules = &.{} };
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    for ([_]struct { types.Widget, []const u8 }{
        .{ .{ .file_picker = .{ .mode = .directory } }, "go" },
        .{ .{ .choice = .{} }, "go" },
        .{ .{ .menu = .{} }, "go" },
        .{ .{ .button = "" }, "" },
    }) |case| {
        const list = [_]Node{fixtures.node("go", case[0], &fixtures.plain)};
        const scenes = [_]Scene{
            .{ .id = 1, .handler = stub.handler(), .list = &list, .boxes = &.{} },
        };
        var probe: kbd.Probe = .{};
        var i = fixtures.interact(std.testing.allocator, .{ .scenes = &scenes, .sink = .{
            .context = &probe,
            .outcome = kbd.Probe.outcome,
            .key = kbd.Probe.taken,
            .picture = kbd.Probe.picture,
        } });
        i.send(state.allocator(), 0, 0, .press, .{});
        try std.testing.expectEqualStrings(case[1], probe.sent);
    }
}

test "a popup that takes the focus inside a focus width box asks for a layout pass" {
    const frame: types.Style = .{ .width = 300, .focus_width = 340, .height = 100 };
    const sized: types.Style = .{ .width = 10, .height = 10 };
    var list = [_]Node{
        fixtures.node("frame", .container, &frame),
        fixtures.node("go", .container, &sized),
        fixtures.node("palette", fixtures.popup(true), &sized),
        fixtures.node("query", .container, &sized),
    };
    list[0].end = list.len;
    for (list[1..], 2..) |*kid, end| {
        kid.parent = 0;
        kid.end = @intCast(end);
    }
    list[2].end = list.len;
    list[3].parent = 2;
    list[2].widget.popup.keyboard = .{ .query = "query", .items = &.{} };
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(l.gpa);
        l.motions.deinit(l.gpa);
        l.gpa.free(l.focus.id);
    }
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const task: layout.Arrange = .{
        .scene = 1,
        .list = &list,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    };
    const boxes = l.arrange(state.allocator(), task);
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = boxes }};
    var i = fixtures.interact(std.testing.allocator, .{ .win = &win, .layout = &l });
    defer i.assign(&i.focus_ref, 0, null);
    i.assign(&i.focus_ref, 1, "go");
    i.setScenes(&scenes);
    try std.testing.expectEqualStrings("query", i.focused().?);
    try std.testing.expect(i.stale and win.frame_wanted);
    l.mark(&l.focus, 1, i.focused());
    _ = l.arrange(state.allocator(), task);
    try std.testing.expectEqual(3, l.scenes.getPtr(1).?.focus);
}

test "a wheel step with no glide keeps its input gap and a gliding step drops it" {
    const page: types.Style = .{ .scroll_y = true };
    const list = [_]Node{fixtures.node("list", .container, &page)};
    const boxes = [_]Box{fixtures.box(0, 0, 100, 100, 0)};
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        var it = l.scenes.valueIterator();
        while (it.next()) |sc| sc.map.deinit(l.gpa);
        l.scenes.deinit(l.gpa);
    }
    try l.scenes.put(l.gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    try map.put(l.gpa, hash(0, "list"), .{ .limit = .{ 0, 200 }, .view = .{ 100, 100 } });
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var i = fixtures.interact(l.gpa, .{ .win = &win, .layout = &l, .scenes = &scenes });
    const step: window.Scroll =
        .{ .x = 5, .y = 5, .dx = 0, .dy = 1, .lines = .{ 0, 1 }, .wheel = true, .modifiers = .{} };
    for ([_]bool{ true, false }) |still| {
        l.reduced, i.used = .{ still, true };
        i.event(l.gpa, .{ .scroll = step });
        try std.testing.expectEqual(still, i.gap_ns != std.math.maxInt(u64));
        try std.testing.expectEqual(still, i.used);
    }
    i.hold_ns = 1;
    for ([_]bool{ true, false }) |first| {
        i.event(l.gpa, .{ .scroll = step });
        try std.testing.expectEqual(first, i.first_run);
    }
}

test "work ahead rests in the last part of a period of a run, not after a run or a press" {
    const s = std.time.ns_per_s;
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined, .lead_ns = 80 * s };
    var i = fixtures.interact(l.gpa, .{ .layout = &l });
    const now_ns = units.clock(.MONOTONIC);
    const press = std.math.maxInt(u64);
    for ([_][2]u64{ .{ 80, 60 }, .{ 80, 20 }, .{ 80, 90 }, .{ press, 60 } }, 0..) |case, at| {
        i.gap_ns, i.input_ns = .{ case[0] *| s, now_ns -| case[1] * s };
        try std.testing.expectEqual(at == 0, i.nearsNext());
    }
}

test "a point over a sliding list is tested at the place where the row is drawn" {
    const owner = fixtures.node("list", .container, &fixtures.plain);
    const list = [_]Node{ owner, fixtures.button("row") };
    var boxes = [_]Box{ fixtures.box(0, 0, 100, 100, 0), fixtures.box(0, 0, 100, 20, 0) };
    boxes[1].frame = 0;
    const frames = [_]layout.Frame{.{ .tag = 9, .parent = types.none, .node = 0, .scroll = true }};
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        var it = l.scenes.valueIterator();
        while (it.next()) |sc| sc.map.deinit(l.gpa);
        l.scenes.deinit(l.gpa);
    }
    try l.scenes.put(l.gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    try map.put(l.gpa, hash(0, "list"), .{ .base = .{ 0, 300 }, .scroll = .{ 0, 260 } });
    const scenes = [_]Scene{.{
        .id = 1,
        .list = &list,
        .boxes = &boxes,
        .frames = &frames,
    }};
    const i = fixtures.interact(std.testing.allocator, .{ .layout = &l, .scenes = &scenes });
    try std.testing.expectEqual(@as(u32, 1), i.hit(.{ 50, 50 }).?.n);
    try std.testing.expectEqual(@as(u32, 0), i.hit(.{ 50, 10 }).?.n);
}

test "a release finds the hover again for the place of the pointer" {
    const gpa = std.testing.allocator;
    const page = fixtures.node("page", .container, &fixtures.plain);
    const list = [_]Node{ page, fixtures.button("row"), fixtures.button("next") };
    const boxes = [_]Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 100, 20, 0),
        fixtures.box(0, 40, 100, 20, 0),
    };
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    defer for ([_][]u8{ l.hover.id, l.host.id }) |id| gpa.free(id);
    var probe: kbd.Probe = .{};
    const i = try Interact.open(gpa, &win, undefined, undefined, &l, .{
        .context = &probe,
        .outcome = kbd.Probe.outcome,
        .key = kbd.Probe.taken,
        .picture = kbd.Probe.picture,
    });
    defer i.close();
    i.scenes = &scenes;
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const Case = struct { from: f32, to: f32, held: []const u8, want: []const u8 };
    for ([_]Case{
        .{ .from = 10, .to = 10, .held = "row", .want = "row" },
        .{ .from = 10, .to = 80, .held = "row", .want = "" },
        .{ .from = 10, .to = 50, .held = "row", .want = "next" },
        .{ .from = 80, .to = 50, .held = "", .want = "next" },
    }) |case| {
        const end: window.Pointer = .{ .x = 50, .y = case.to, .button = 1 };
        i.clicked_ms = 0;
        i.event(arena, .{ .motion = .{ .x = 50, .y = case.from } });
        i.event(arena, .{ .press = .{ .x = 50, .y = case.from, .button = 1 } });
        i.event(arena, .{ .motion = end });
        try std.testing.expectEqualStrings(case.held, l.hover.id);
        i.event(arena, .{ .release = end });
        try std.testing.expectEqualStrings(case.want, l.hover.id);
        try std.testing.expectEqual(case.want.len != 0, i.hover != null);
    }
    i.event(arena, .{ .motion = .{ .x = 50, .y = 10 } });
    for ([_]bool{ true, false }) |leaves| {
        i.hover_ns, i.stale = .{ 0, !leaves };
        win.draw_now, win.frame_wanted = .{ false, false };
        i.event(arena, .{ .motion = .{ .x = 50, .y = 80 } });
        try std.testing.expect(i.hover == null);
        try std.testing.expectEqual(leaves, i.hover_ns != 0);
        try std.testing.expectEqual(leaves, win.draw_now and win.frame_wanted);
    }
}

test "a pointer over a framed slot shows the controls of the frame and of the page in the slot" {
    const gpa = std.testing.allocator;
    const rows = @import("../layout/list.zig");
    const fade: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const veiled: types.Style = .{ .motion = &fade };
    const still: types.Widget =
        .{ .gesture = .{ .pointer = false, .wheel = false, .keyboard = false } };
    const close: types.Widget = .{ .drag_region = .{ .target = .close } };
    var frame = [_]Node{
        fixtures.node("stack", .container, &fixtures.plain),
        fixtures.node("bar", still, &fixtures.plain),
        fixtures.node("player.bar", .container, &fixtures.plain),
        fixtures.node("bar-over", .container, &veiled),
        fixtures.node("close", close, &fixtures.plain),
        fixtures.node("panel", still, &fixtures.plain),
        fixtures.node("player.list", .container, &fixtures.plain),
        fixtures.node("panel-over", .container, &veiled),
    };
    var bar = [_]Node{
        fixtures.node("session-bar", still, &fixtures.plain),
        fixtures.node("words", .{ .text = "" }, &fixtures.plain),
        fixtures.node("play-over", .container, &veiled),
        fixtures.button("play"),
    };
    var list = [_]Node{
        fixtures.node("session-list", .container, &fixtures.plain),
        fixtures.node("count", .{ .text = "" }, &fixtures.plain),
    };
    const parents = [_]u32{ types.none, 0, 1, 1, 3, 0, 5, 5 };
    for (&frame, parents, [_]u32{ 8, 5, 3, 5, 5, 8, 7, 8 }) |*n, up, end| {
        n.parent, n.end = .{ up, end };
    }
    for (&bar, [_]u32{ types.none, 0, 0, 2 }, [_]u32{ 4, 2, 4, 4 }) |*n, up, end| {
        n.parent, n.end = .{ up, end };
    }
    list[0].end, list[1].parent, list[1].end = .{ 2, 0, 2 };
    const whole = fixtures.box(0, 0, 100, 40, 0);
    const lower = fixtures.box(0, 60, 100, 40, 0);
    const frame_boxes = [_]Box{
        fixtures.box(0, 0, 100, 100, 0),
        whole,
        whole,
        fixtures.box(0, 0, 100, 40, 1000),
        fixtures.box(80, 0, 10, 10, 1000),
        fixtures.box(0, 50, 100, 50, 0),
        lower,
        fixtures.box(0, 50, 100, 10, 1000),
    };
    const bar_boxes = [_]Box{
        whole,
        fixtures.box(0, 0, 50, 20, 0),
        whole,
        fixtures.box(60, 20, 20, 20, 0),
    };
    const list_boxes = [_]Box{ lower, fixtures.box(0, 80, 50, 10, 0) };
    var stub: ptr.Stub = .{ .rules = &.{.{ .id = "play", .event = .press, .act = .call }} };
    const on = stub.handler();
    const scenes = [_]Scene{
        .{ .id = 1, .handler = on, .list = &frame, .boxes = &frame_boxes },
        .{
            .id = 2,
            .handler = on,
            .list = &bar,
            .boxes = &bar_boxes,
            .host = .{ .scene = 1, .id = "player.bar" },
        },
        .{
            .id = 3,
            .handler = on,
            .list = &list,
            .boxes = &list_boxes,
            .host = .{ .scene = 1, .id = "player.list" },
        },
    };
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    var i = fixtures.interact(gpa, .{ .win = &win, .layout = &l });
    defer {
        i.assign(&i.hover, 0, null);
        for ([_][]u8{ l.hover.id, l.host.id }) |id| gpa.free(id);
    }
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const lit = struct {
        fn lit(at: *const layout.Layout, sc: Scene, id: []const u8) bool {
            var c: layout.Ctx = undefined;
            c.all, c.hover = .{ sc.list, rows.hoverOf(at, sc.id, sc.list) };
            return c.hovered(rows.indexOf(sc.list, id), true);
        }
    }.lit;
    for ([_]struct { at: [2]f32, bar: bool = false, panel: bool = false }{
        .{ .at = .{ 10, 10 }, .bar = true },
        .{ .at = .{ 70, 30 }, .bar = true },
        .{ .at = .{ 85, 5 }, .bar = true },
        .{ .at = .{ 95, 35 }, .bar = true },
        .{ .at = .{ 50, 45 } },
        .{ .at = .{ 50, 55 }, .panel = true },
        .{ .at = .{ 10, 85 }, .panel = true },
        .{ .at = .{ 90, 95 }, .panel = true },
    }) |case| {
        for ([_]usize{ scenes.len, 0, 1 }) |early| {
            i.event(arena, .leave);
            i.scenes = scenes[0..early];
            i.event(arena, .{ .motion = .{ .x = case.at[0], .y = case.at[1] } });
            i.scenes = &scenes;
            i.rehover(arena);
            try std.testing.expectEqual(case.bar, lit(&l, scenes[0], "bar-over"));
            try std.testing.expectEqual(case.bar, lit(&l, scenes[1], "play-over"));
            try std.testing.expectEqual(case.panel, lit(&l, scenes[0], "panel-over"));
        }
    }
    i.event(arena, .leave);
    i.rehover(arena);
    try std.testing.expect(i.hover == null and !lit(&l, scenes[0], "bar-over"));
}

test "a point is tested at the place where a hover lift draws the tile" {
    const lift: types.Motion = .{ .hover = .{ .translation = .{ 0, 8 } } };
    const lifted: types.Style = .{ .motion = &lift };
    const root = fixtures.node("root", .container, &fixtures.plain);
    const list = [_]Node{ root, fixtures.node("tile", .{ .button = "" }, &lifted) };
    var boxes = [_]Box{ fixtures.box(0, 0, 100, 100, 0), fixtures.box(0, 0, 100, 20, 0) };
    boxes[1].frame = 0;
    const frames = [_]layout.Frame{.{ .tag = 9, .parent = types.none, .node = 1, .motion = true }};
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(l.gpa);
    }
    try l.scenes.put(l.gpa, 1, .{});
    try l.scenes.getPtr(1).?.moves.put(l.gpa, hash(0, "tile"), .{
        .ready = true,
        .hovered = true,
        .hover = .{ .at = 1e14, .to = 1, .active = true },
    });
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes, .frames = &frames }};
    const i = fixtures.interact(std.testing.allocator, .{ .layout = &l, .scenes = &scenes });
    try std.testing.expectEqual(@as(u32, 1), i.hit(.{ 50, 25 }).?.n);
    try std.testing.expectEqual(@as(u32, 0), i.hit(.{ 50, 4 }).?.n);
    try std.testing.expectEqual(@as(u32, 0), i.hit(.{ 50, 60 }).?.n);
}

test "a point over a list that slid back on the GPU hits the row drawn there" {
    const frame: types.Style = .{ .width = 100, .height = 100, .scroll_y = true };
    const row: types.Style = .{ .width = 100, .height = 20, .background = .{ 0, 0, 0, 1 } };
    const ids = [_][]const u8{ "r0", "r1", "r2", "r3", "r4", "r5", "r6", "r7", "r8", "r9" };
    var list: [ids.len + 1]Node = undefined;
    list[0] = fixtures.node("list", .container, &frame);
    list[0].end = list.len;
    for (list[1..], ids, 2..) |*kid, id, end| {
        kid.* = fixtures.node(id, .container, &row);
        kid.parent = 0;
        kid.end = @intCast(end);
    }
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(l.gpa);
        l.motions.deinit(l.gpa);
    }
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const task: layout.Arrange = .{
        .scene = 1,
        .list = &list,
        .area = .{ .x = 0, .y = 0, .w = 100, .h = 100 },
        .now_ns = 0,
    };
    _ = l.arrange(a, task);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 100 }, null, 0));
    _ = l.arrange(a, task);
    try std.testing.expect(l.widen(true));
    var scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = l.arrange(a, task) }};
    scenes[0].frames = l.frames(1);
    l.stale = false;
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, -100 }, null, 0));
    try std.testing.expect(!l.stale);
    const i = fixtures.interact(std.testing.allocator, .{ .layout = &l, .scenes = &scenes });
    for (0..2) |pass| {
        if (pass == 1) scenes[0].boxes = l.arrange(a, task);
        if (pass == 1) scenes[0].frames = l.frames(1);
        const b = scenes[0].boxes[1];
        try std.testing.expectEqual(0, b.rect.y - i.rest(scenes[0], b.frame, .{ 0, 0 }, 0)[1]);
        try std.testing.expectEqual(@as(u32, 1), i.hit(.{ 50, 10 }).?.n);
    }
}

test "a press inside a clipped row of a list that slid on the GPU hits the control drawn there" {
    const frame: types.Style = .{ .width = 100, .height = 100, .scroll_y = true };
    const row: types.Style = .{ .width = 100, .height = 40, .clip = true };
    const knob: types.Style = .{ .width = 30, .height = 20 };
    var list: [11]Node = undefined;
    list[0] = fixtures.node("list", .container, &frame);
    list[0].end = list.len;
    const ids = [_][2][]const u8{
        .{ "r0", "k0" }, .{ "r1", "k1" }, .{ "r2", "k2" }, .{ "r3", "k3" }, .{ "r4", "k4" },
    };
    for (ids, 0..) |pair, k| {
        const at: u32 = @intCast(1 + 2 * k);
        list[at] = fixtures.node(pair[0], .container, &row);
        list[at + 1] = fixtures.node(pair[1], .{ .button = "" }, &knob);
        list[at].parent, list[at].end = .{ 0, at + 2 };
        list[at + 1].parent, list[at + 1].end = .{ at, at + 2 };
    }
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(l.gpa);
        l.motions.deinit(l.gpa);
    }
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const task: layout.Arrange = .{
        .scene = 1,
        .list = &list,
        .area = .{ .x = 0, .y = 0, .w = 100, .h = 100 },
        .now_ns = 0,
    };
    _ = l.arrange(a, task);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 60 }, null, 0));
    _ = l.arrange(a, task);
    try std.testing.expect(l.widen(true));
    var scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = l.arrange(a, task) }};
    scenes[0].frames = l.frames(1);
    l.stale = false;
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, -40 }, null, 0));
    try std.testing.expect(!l.stale);
    const i = fixtures.interact(std.testing.allocator, .{ .layout = &l, .scenes = &scenes });
    try std.testing.expectEqual(-40, i.rest(scenes[0], scenes[0].boxes[4].frame, .{ 0, 0 }, 0)[1]);
    try std.testing.expectEqual(@as(u32, 4), i.hit(.{ 15, 30 }).?.n);
    try std.testing.expectEqual(@as(u32, 3), i.hit(.{ 60, 30 }).?.n);
    try std.testing.expectEqual(@as(u32, 6), i.hit(.{ 15, 70 }).?.n);
}

test "a tip over kept pages is painted alone, then the pages get their paint" {
    const list = [_]Node{fixtures.button("go")};
    const tip = [_]Node{fixtures.node("tooltip", .container, &fixtures.plain)};
    const boxes = [_]Box{fixtures.box(0, 0, 10, 10, 0)};
    const scenes = [_]Scene{
        .{ .id = 1, .list = &list, .boxes = &boxes },
        .{ .id = 2, .list = &tip, .boxes = &boxes },
    };
    var i = fixtures.interact(std.testing.allocator, .{});
    for ([_]usize{ 1, 2, 1, 0, 2 }, [_]bool{ false, true, false, false, false }) |count, alone| {
        i.setScenes(scenes[0..count]);
        try std.testing.expectEqual(alone, i.turn == .tip);
    }
    i.turn = .owed;
    i.setScenes(&scenes);
    try std.testing.expect(i.turn == .whole);
}

test "a covered list asks one more frame when its rows move and sends its top row at rest" {
    const Mock = struct {
        dirty: bool = false,
        rows: ?[3]u64 = null,
        fn isDirty(ctx: *anyopaque) bool {
            const m: *@This() = @ptrCast(@alignCast(ctx));
            return m.dirty;
        }
        fn markDirty(ctx: *anyopaque) void {
            const m: *@This() = @ptrCast(@alignCast(ctx));
            m.dirty = true;
        }
        fn handles(_: *anyopaque, _: *const Node, _: types.Event) bool {
            return true;
        }
        fn event(
            ctx: *anyopaque,
            _: Allocator,
            _: *const Node,
            _: types.Event,
            input: Input,
        ) Error!Outcome {
            const m: *@This() = @ptrCast(@alignCast(ctx));
            m.rows = input.rows;
            return .{};
        }
        fn setLive(_: *anyopaque, _: LiveUpdate) bool {
            return false;
        }
        fn finishLive(_: *anyopaque) ?f64 {
            return null;
        }
        fn clearLive(_: *anyopaque) void {}
    };
    var mock: Mock = .{};
    const handler: Handler = .{
        .context = &mock,
        .is_dirty = Mock.isDirty,
        .mark_dirty = Mock.markDirty,
        .handles = Mock.handles,
        .event = Mock.event,
        .set_live = Mock.setLive,
        .finish_live = Mock.finishLive,
        .clear_live = Mock.clearLive,
    };
    const loaded = [_]types.WindowRange{.{ .start = 0, .len = 60 }};
    const listed: types.Widget = .{ .window_list = .{
        .generation = 1,
        .total = 165,
        .ranges = &loaded,
        .estimate = 21,
        .rows = 0,
        .anchor = null,
    } };
    var list = [_]Node{
        fixtures.node("list", listed, &fixtures.plain),
        fixtures.node("first", .container, &fixtures.plain),
        fixtures.node("last", .container, &fixtures.plain),
    };
    list[0].end = list.len;
    for (list[1..], 2..) |*kid, end| {
        kid.parent = 0;
        kid.end = @intCast(end);
    }
    list[2].row = 100;
    const boxes: [list.len]Box = @splat(fixtures.box(0, 0, 200, 400, 0));
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        var it = l.scenes.valueIterator();
        while (it.next()) |sc| sc.map.deinit(l.gpa);
        l.scenes.deinit(l.gpa);
    }
    try l.scenes.put(l.gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    try map.put(l.gpa, hash(0, "list"), .{ .rows = .{ .first = 0, .end = 13 } });
    const scenes = [_]Scene{.{ .id = 1, .handler = handler, .list = &list, .boxes = &boxes }};
    var i = fixtures.interact(std.testing.allocator, .{ .win = &win, .layout = &l });
    defer i.rows.deinit(i.gpa);
    i.setScenes(&scenes);
    try std.testing.expect(!i.stale);
    mock.dirty = false;
    map.getPtr(hash(0, "list")).?.rows = .{ .first = 0, .end = 17 };
    i.setScenes(&scenes);
    try std.testing.expect(i.stale and mock.dirty);
    i.stale = false;
    i.setScenes(&scenes);
    try std.testing.expect(!i.stale);
    mock.dirty = false;
    map.getPtr(hash(0, "list")).?.rows = .{ .first = 2, .end = 17 };
    i.setScenes(&scenes);
    try std.testing.expect(!i.stale and !mock.dirty);
    map.getPtr(hash(0, "list")).?.rows = .{ .first = 20, .end = 33, .top = 25 };
    i.setScenes(&scenes);
    try std.testing.expectEqual(null, mock.rows);
    i.setScenes(&scenes);
    try std.testing.expectEqual([3]u64{ 4, 49, 25 }, mock.rows.?);
    mock.rows = null;
    i.setScenes(&scenes);
    try std.testing.expectEqual(null, mock.rows);
    for ([_]u64{ std.math.maxInt(u64), 0 }, [_]u64{ 27, 40 }) |gap_ns, first| {
        try std.testing.expect(!i.hopped);
        i.gap_ns = gap_ns;
        map.getPtr(hash(0, "list")).?.rows = .{ .first = first, .end = first + 13 };
        i.setScenes(&scenes);
    }
    try std.testing.expect(i.hopped);
    try map.put(l.gpa, 0, .{});
    for ([_]?u1{ 1, 1, null }, [_]u64{ 120, 125, 140 }, [_][3]u64{
        .{ 120, 133, 0 }, .{ 117, 146, 0 }, .{ 140, 153, 0 },
    }) |axis, first, want| {
        i.drag.axis = axis;
        map.getPtr(hash(0, "list")).?.rows = .{ .first = first, .end = first + 13 };
        i.setScenes(&scenes);
        try std.testing.expectEqual(want, mock.rows.?);
    }
    i.drag.axis = null;
    mock.rows = null;
    mock.dirty = false;
    list[2].row = 30;
    try std.testing.expect(i.rows.remove(hash(1, "list")));
    try map.put(l.gpa, 0, .{ .paused = true });
    map.getPtr(0).?.glide[1].active = true;
    map.getPtr(hash(0, "list")).?.rows = .{ .first = 40, .end = 53 };
    i.setScenes(&scenes);
    try std.testing.expect(mock.dirty and mock.rows == null);
}

test "a wheel notch finds its rows in the answer to the notch before it" {
    const seen = [_][2]u64{ .{ 120, 208 }, .{ 176, 272 }, .{ 240, 328 }, .{ 296, 392 } };
    var was: layout.Rows = .{ .first = 8, .end = 88 };
    var now: layout.Rows = .{ .first = 64, .end = 152 };
    var room: u64 = 112;
    for (seen) |next| {
        const plan: Plan = .of(was, now, 8, room, false);
        const got = [2]u64{ now.first - plan.lead[0], now.end + plan.lead[1] };
        try std.testing.expect(got[0] <= next[0] and next[1] <= got[1]);
        was, now, room = .{ now, .{ .first = next[0], .end = next[1] }, got[1] - got[0] };
    }
}

test "a glide of 156 rows asks six times, each time for 24 new rows or more ahead of it" {
    const total = 4000;
    const gpa = std.testing.allocator;
    const id = "list";
    const key = hash(0, id);
    for ([_]bool{ false, true }) |up| {
        var loaded = [_]types.WindowRange{.{ .start = if (up) total - 96 else 0, .len = 96 }};
        const listed: types.Widget = .{ .window_list = .{
            .generation = 1,
            .total = total,
            .ranges = &loaded,
            .estimate = 21,
            .rows = 0,
            .anchor = null,
        } };
        var list = [_]Node{
            fixtures.node(id, listed, &fixtures.plain),
            fixtures.node("first", .container, &fixtures.plain),
            fixtures.node("last", .container, &fixtures.plain),
        };
        list[0].end = list.len;
        for (list[1..], 2..) |*kid, end| {
            kid.parent = 0;
            kid.end = @intCast(end);
        }
        list[2].row = total - 1;
        var events: @import("loop").Loop = try .init(gpa, .{});
        defer events.deinit();
        var win = try fixtures.idleWindow(&events);
        var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
        defer {
            l.forget(1);
            l.scenes.deinit(gpa);
        }
        try l.scenes.put(gpa, 1, .{});
        const map = &l.scenes.getPtr(1).?.map;
        try map.put(gpa, key, .{});
        try map.put(gpa, 0, .{ .paused = true });
        var stub: ptr.Stub = .{ .rules = &.{} };
        const scenes = [_]Scene{
            .{ .id = 1, .handler = stub.handler(), .list = &list, .boxes = &.{} },
        };
        var i = fixtures.interact(gpa, .{ .win = &win, .layout = &l, .scenes = &scenes });
        defer i.rows.deinit(gpa);
        var coming: ?struct { frame: usize, first: u64, end: u64 } = null;
        var asks: u32 = 0;
        for (0..42) |frame| {
            if (coming) |c| if (c.frame == frame and frame < 40) {
                loaded[0] = .{ .start = c.first, .len = @intCast(c.end - c.first) };
                coming = null;
            };
            const near = 4 * frame;
            const far = near + 24 + @min(2 * frame, 24);
            const rows: layout.Rows = if (up)
                .{ .first = total - far, .end = total - near }
            else
                .{ .first = near, .end = far };
            map.getPtr(key).?.rows = rows;
            const start, const end = .{ loaded[0].start, loaded[0].start + loaded[0].len };
            try std.testing.expect(start <= rows.first and rows.end <= end);
            if (frame == 41) i.rows.getPtr(hash(1, id)).?.asked_ns = 0;
            const ask = i.pendingRows() orelse {
                try std.testing.expect(frame != 41);
                continue;
            };
            try std.testing.expectEqual(frame < 40, coming == null);
            const news = if (up) start - ask.rows[0] else ask.rows[1] - end;
            try std.testing.expect(news >= 24 and ask.rows[1] - ask.rows[0] == 96);
            coming = .{ .frame = frame + 2, .first = ask.rows[0], .end = ask.rows[1] };
            i.rows.getPtr(hash(1, id)).?.asked_ns = std.math.maxInt(u64);
            asks += @intFromBool(frame < 40);
            try std.testing.expectEqual(null, i.pendingRows());
        }
        try std.testing.expectEqual(6, asks);
        i.rows.getPtr(hash(1, id)).?.asked_ns = 0;
        map.getPtr(0).?.glide[1].active = true;
        map.getPtr(key).?.rows.?.top = 7;
        const top = i.pendingRows().?.rows;
        const start = loaded[0].start;
        try std.testing.expectEqual([3]u64{ start, start + loaded[0].len, 7 }, top);
    }
}

test {
    _ = selection;
    _ = history;
}

test "a held scale makes the icons ahead in its time, and the draw at that scale makes none" {
    const gpa = std.testing.allocator;
    const zui = @import("zui");
    const Textures = @typeInfo(@FieldType(zui.Scene, "textures")).pointer.child;
    var textures = try Textures.init(gpa);
    defer textures.deinit();
    var scene: zui.Scene = .init(gpa, &textures, 0);
    defer scene.deinit();
    var painter: Painter = .{
        .gpa = gpa,
        .canvas = undefined,
        .scene = &scene,
        .arena = .init(gpa),
        .scale = 2,
        .trace = false,
    };
    defer painter.arena.deinit();
    var texts: Text = undefined;
    texts.turn = 3;
    const mark = @import("../icons.zig").symbol(.search, 1, false);
    const style: types.Style = .{ .paint = &.{ .symbol = mark } };
    const list = [_]Node{fixtures.node("find", .{ .button = "" }, &style)};
    const boxes = [_]Box{fixtures.box(0, 0, 16, 16, 0)};
    const scenes = [_]Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var i = fixtures.interact(gpa, .{ .painter = &painter, .texts = &texts, .scenes = &scenes });
    const forever = std.math.maxInt(u64);
    try std.testing.expect(!i.heldDown(1.5, forever));
    i.down = true;
    try std.testing.expect(i.heldDown(1, forever) and i.heldDown(1.5, 0));
    try std.testing.expectEqual(@as(usize, 0), textures.paths.count());
    try std.testing.expect(i.heldDown(1.5, forever));
    try std.testing.expectEqual(@as(usize, 2), textures.paths.count());
    try std.testing.expectEqual(@as(f32, 2), painter.scale);
    painter.scale, scene.scale = .{ 3, 3 };
    scene.begin();
    controls.iconOf(&painter, &list[0], boxes[0].rect);
    scene.end();
    try std.testing.expect(!scene.failed and scene.now.items.items.len == 2);
    try std.testing.expectEqual(@as(usize, 2), textures.paths.count());
}

test "the time of a move with no image counts from the first try, a move with no frame does not" {
    var m: Moves = .{};
    m.start(null);
    m.from_ns = 1;
    m.start(null);
    try std.testing.expect(m.from_ns > 1);
    m.starved = true;
    m.from_ns = 1;
    m.start(null);
    try std.testing.expectEqual(@as(u64, 1), m.from_ns);
    m.marks = .{ 2001, 5001 };
    m.drew(1, true);
    try std.testing.expectEqual([3]u64{ 0, 2, 5 }, m.steps);
    try std.testing.expect(!m.starved and m.frames == 1 and m.inputs == 3 and m.late == 1);
    try std.testing.expect(m.held == 0 and m.most[0] == 3);
    try std.testing.expectEqual(1, m.bare);
    try std.testing.expectEqual(m.first, m.worst);
    try std.testing.expectEqual(0, m.load[0]);
    m.shown, m.since = .{ .{ 1, 1000 }, .{ 1, 1000, 1 } };
    m.drew(1, false);
    try std.testing.expect(m.whole[0] > 0 and m.whole[2] >= m.whole[0]);
    try std.testing.expect(m.frames == 1 and m.more == 1 and m.load[0] > 0);
}
