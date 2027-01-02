// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.interact);
const types = @import("../types.zig");
const window = @import("../window/window.zig");
const root = @import("interact.zig");
const ted = @import("edit.zig");
const kbd = @import("keys.zig");
const flow = @import("flow.zig");
const controls = @import("../layout/controls.zig");
const layout = @import("../layout/layout.zig");
const linear = @import("../layout/motion.zig").linear;
const tokens = @import("../tokens.zig");
const units = @import("../units.zig");
const dmg = @import("damage.zig");
const wheels = @import("wheel.zig");
const loop = @import("loop");
const gesture = @import("values").gesture;
const glass = @import("../features.zig").active.glass;
const stage = if (glass) @import("../glass/stage.zig") else struct {};
const lens = if (glass) @import("../glass/lens.zig") else struct {};

const Interact = root.Interact;
const Hit = root.Hit;

pub const Head = struct { slot: u32, edge: bool };
pub const Drag = struct {
    source: ?root.Ref = null,
    drop: ?root.Ref = null,
    start: [2]f32 = .{ 0, 0 },
    active: bool = false,
    after: bool = false,
    axis: ?u1 = null,
    grab: f32 = 0,
    local: bool = false,
    head: ?Head = null,
    told: f64 = 0,
    notch: f32 = 0,
    width: f32 = 0,
    to: u32 = 0,
    wet: bool = false,
    hold: ?loop.Timer = null,
    gesture: ?root.Ref = null,
    swiping: ?gesture.Axis = null,
    from: [2]f32 = .{ 0, 0 },
    paced_at: [2]f32 = .{ 0, 0 },
    paced_ms: u64 = 0,
    speed: [2]f32 = .{ 0, 0 },
    tapped_at: [2]f32 = .{ 0, 0 },
    tapped_ms: u64 = 0,
    tapped: ?root.Ref = null,
    tap: ?loop.Timer = null,
};
pub const rows_ns = 1700 * std.time.ns_per_us;
pub const covers_ns = 2 * std.time.ns_per_ms;
pub const answer_ns = 1500 * std.time.ns_per_us;
pub const spread_ns = 800 * std.time.ns_per_us;
pub const bare_ns = 32 * std.time.ns_per_ms;
pub const most = 32;
const edge_zone = [2]f32{ -1, 8 };
const move_slop: f32 = 4;
const widths = [2]f32{ 44, 640 };
const pressable = [_]types.Event{ .press, .context, .activate };

fn ancestor(i: *const Interact, from: Hit, comptime test_fn: fn (*const root.Node) bool) ?Hit {
    var h = from;
    while (true) {
        if (test_fn(&i.scenes[h.s].list[h.n])) return h;
        const parent = i.scenes[h.s].list[h.n].parent;
        if (parent == types.none) return null;
        h.n = parent;
    }
}

fn isRange(n: *const root.Node) bool {
    return n.widget == .range and n.enabled;
}

pub fn rangeAxis(i: *const Interact, from: Hit) ?u1 {
    const h = ancestor(i, from, isRange) orelse return null;
    if (!i.interactive(h, .edit)) return null;
    return @intFromBool(controls.upright(&i.scenes[h.s].list[h.n]));
}

fn isRegion(n: *const root.Node) bool {
    return n.widget == .drag_region;
}

fn isSource(n: *const root.Node) bool {
    return if (n.style.drag_drop) |d| d.source and d.group.len != 0 else false;
}

fn isFiles(n: *const root.Node) bool {
    return n.style.files_drop;
}

fn focusable(n: *const root.Node) bool {
    return n.enabled and switch (n.widget) {
        .button, .choice, .menu, .item, .text_input, .text_area => true,
        .toggle, .range, .file_picker => true,
        else => false,
    };
}

pub const focusableNode = focusable;

fn hovers(n: *const root.Node) bool {
    return focusable(n) or (n.enabled and switch (n.widget) {
        .gesture => true,
        .drag_region => |d| d.target != .window,
        else => false,
    });
}

fn far(a: [2]f32, b: [2]f32, d: f32) bool {
    return @abs(a[0] - b[0]) > d or @abs(a[1] - b[1]) > d;
}

fn nowMs() u64 {
    return loop.monotonicNs() / std.time.ns_per_ms;
}

const Rail = struct {
    group: u32,
    thumb: u32 = types.none,
    mine: usize = types.none,
    count: usize = 0,
    options: [@typeInfo(@FieldType(stage.Grab, "seats")).array.len]u32 = undefined,

    fn of(i: *const Interact, h: Hit) ?Rail {
        const sc = i.scenes[h.s];
        var out: Rail = .{ .group = sc.list[h.n].parent };
        if (out.group == types.none) return null;
        var at = out.group + 1;
        while (at < sc.list[out.group].end) : (at = sc.list[at].end) {
            const box = &sc.boxes[at];
            if (if (sc.list[at].style.paint) |p| p.thumb else false) {
                out.thumb = at;
                continue;
            }
            if (!box.shown or box.hidden) continue;
            if (!i.interactive(.{ .s = h.s, .n = at }, .press)) continue;
            if (out.count == out.options.len) return null;
            if (at == h.n) out.mine = out.count;
            out.options[out.count] = at;
            out.count += 1;
        }
        return if (out.thumb == types.none or out.mine == types.none) null else out;
    }

    fn measure(rail: *const Rail, sc: root.Scene, grab: *stage.Grab) void {
        const home = sc.boxes[rail.group].rect;
        const round = sc.list[rail.thumb].style.radius;
        for (rail.options[0..rail.count], grab.seats[0..rail.count]) |n, *seat| {
            seat.* = .{ .rect = sc.boxes[n].rect, .radius = round };
            seat.rect.x -= home.x;
            seat.rect.y -= home.y;
        }
        grab.mine = rail.mine;
        grab.count = rail.count;
        grab.axis = lens.axisOf(grab.options());
    }
};

fn laid(i: *const Interact, h: Hit) [2]f32 {
    const sc = i.scenes[h.s];
    return i.rest(sc, sc.boxes[h.n].frame, i.point, units.clock(.MONOTONIC));
}

fn liquid(i: *const Interact) bool {
    return i.layout.table == .liquid and i.painter.look.material == .liquid;
}

fn grasp(i: *Interact, h: Hit, free: bool) void {
    if (!liquid(i)) return;
    i.drag.wet = true;
    i.touchRef(i.press);
    const sc = i.scenes[h.s];
    const node = &sc.list[h.n];
    const grab = &i.painter.stage.grab;
    const spot = laid(i, h);
    grab.* = .{ .key = stage.keyOf(sc.id, node.id), .start = spot, .at = spot };
    if (!free or stage.quiet(i.painter)) return;
    if (node.widget == .toggle) {
        grab.kind = .knob;
    } else if (Rail.of(i, h)) |rail| {
        rail.measure(sc, grab);
        grab.kind = .lens;
        grab.key = stage.keyOf(sc.id, sc.list[rail.thumb].id);
        grab.fixed = !sc.list[rail.thumb].style.paint.?.thumb_drag;
        if (node.active) grab.phase = .grown else wait(i);
    } else return;
    grab.trail.note(nowMs(), spot[grab.lane()]);
}

fn wait(i: *Interact) void {
    const timer = i.drag.hold orelse (i.win.events.addTimer(.init(i, swell)) catch |err| {
        log.warn("the hold timer is not armed: {t}", .{err});
        return;
    });
    i.drag.hold = timer;
    i.win.events.arm(timer, stage.hold_ms);
}

fn swell(i: *Interact) void {
    const grab = &i.painter.stage.grab;
    if (!i.drag.wet or grab.phase != .down) return;
    grab.phase = .grown;
    i.touchRef(i.press);
}

fn pull(i: *Interact, h: Hit) void {
    if (!i.drag.wet) return;
    const grab = &i.painter.stage.grab;
    if (grab.fixed) return;
    grab.at = laid(i, h);
    const kind = grab.kind orelse return;
    const k = grab.lane();
    grab.trail.note(nowMs(), grab.at[k]);
    if (grab.phase != .pulled and @abs(grab.at[k] - grab.start[k]) < move_slop) return;
    grab.phase = .pulled;
    if (kind == .lens) if (Rail.of(i, h)) |rail| rail.measure(i.scenes[h.s], grab);
    i.repaint();
}

const Landing = struct { on: ?Hit = null };

fn letGo(i: *Interact) ?Landing {
    if (!i.drag.wet) return null;
    i.drag.wet = false;
    if (i.drag.hold) |timer| i.win.events.disarm(timer);
    const grab = &i.painter.stage.grab;
    grab.over = true;
    if (grab.phase != .pulled or !liquid(i)) return null;
    const h = i.findRef(i.press) orelse return .{};
    if (i.used) return .{};
    grab.at = laid(i, h);
    const sc = i.scenes[h.s];
    if (grab.kind == .knob) {
        const turns = grab.turns(nowMs(), sc.list[h.n].widget.toggle.checked);
        return .{ .on = if (turns) h else null };
    }
    const rail = Rail.of(i, h) orelse return .{};
    rail.measure(sc, grab);
    const home = sc.boxes[rail.group].rect;
    const at = if (grab.axis == .x) grab.at[0] - home.x else grab.at[1] - home.y;
    const n = rail.options[lens.nearest(grab.axis, grab.options(), at) orelse return .{}];
    return .{ .on = if (sc.list[n].active) null else .{ .s = h.s, .n = n } };
}

fn slide(i: *Interact, sc: root.Scene, n: u32, v: f64) void {
    @constCast(&sc.list[n].widget.range).value = v;
    const handler = sc.handler orelse return;
    const live: root.LiveUpdate = .{ .range = .{ .node = &sc.list[n], .value = v } };
    if (handler.set_live(handler.context, live)) return i.redraw();
    for (i.scenes) |seen| if (seen.handler) |owner| if (owner.context == handler.context)
        controls.retold(seen.list, seen.boxes);
}

fn rangeAt(i: *Interact, arena: Allocator, h: Hit) void {
    const sc = i.scenes[h.s];
    const w = sc.list[h.n].widget.range;
    const tr = controls.track(&sc.list[h.n], &sc.boxes[h.n]);
    const share = if (controls.upright(&sc.list[h.n]))
        (tr.y + tr.h - i.point[1]) / @max(tr.h, 1)
    else
        (i.point[0] - tr.x) / @max(tr.w, 1);
    const ratio: f64 = std.math.clamp(share, 0, 1);
    const spot = w.min + ratio * (w.max - w.min);
    if (spot == w.value) return;
    slide(i, sc, h.n, spot);
    i.repaint();
    tell(i, arena, h, units.snapClamp(spot, w.min, w.max, w.step));
}

fn tell(i: *Interact, arena: Allocator, h: Hit, v: f64) void {
    if (v == i.drag.told) return;
    i.drag.told = v;
    var buf: [32]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{d}", .{v}) catch return;
    i.send(arena, h.s, h.n, .edit, .{ .text = text });
}

fn turn(i: *Interact, arena: Allocator, h: Hit, lines: f32) void {
    const sc = i.scenes[h.s];
    const w = sc.list[h.n].widget.range;
    const notches = i.drag.notch + lines;
    const whole = @trunc(notches);
    i.drag.notch = notches - whole;
    const v = units.snapClamp(w.value - whole * w.step, w.min, w.max, w.step);
    if (whole == 0 or v == w.value) return;
    slide(i, sc, h.n, v);
    i.drag.told = w.value;
    tell(i, arena, h, v);
    const handler = sc.handler orelse return i.redraw();
    _ = handler.finish_live(handler.context);
    handler.clear_live(handler.context);
    i.redraw();
}

pub fn barAt(i: *Interact, h: Hit, pressed: bool, slack: f32) void {
    const sc = i.scenes[h.s];
    const box = &sc.boxes[h.n];
    const a: usize = i.drag.axis orelse return;
    const size, const pace = controls.barSpan(&sc.list[h.n], box, a) orelse return;
    const e = i.layout.find(sc.id, sc.list[h.n].id) orelse return;
    layout.current(e, @as(f64, @floatFromInt(units.clock(.MONOTONIC))) / 1e6);
    var to = e.scroll;
    const at = laid(i, h)[a] - if (a == 1) box.rect.y else box.rect.x;
    const lo = at - pace * to[a];
    const held = pressed and lo >= 0 and lo <= size;
    if (pressed) i.drag.grab = if (held) lo / size else 0.5;
    const spot = (at - i.drag.grab * size) / @max(pace, 1e-6);
    const next = std.math.clamp(spot, 0, e.limit[a]);
    if (!held and @abs(next - to[a]) * pace >= slack) to[a] = next;
    i.layout.scrollTo(sc.id, sc.list[h.n].id, to, units.clock(.MONOTONIC));
}

pub fn barUnder(i: *const Interact, from: Hit) ?struct { Hit, ?u1 } {
    var b = from;
    while (true) {
        const sc = i.scenes[b.s];
        const n = &sc.list[b.n];
        const box = &sc.boxes[b.n];
        const g = [2]f32{ box.rect.x + box.rect.w - 12, box.rect.y + box.rect.h - 12 };
        const p = laid(i, b);
        if (controls.locateRect(n, box)) |t| if (root.inside(t, p)) return .{ b, null };
        for (0..2) |a| if (p[1 - a] >= g[1 - a] and controls.barSpan(n, box, a) != null)
            return .{ b, @intCast(a) };
        b.n = if (n.parent == types.none) return null else n.parent;
    }
}

fn grabBar(i: *Interact, from: Hit) bool {
    const b, const axis = barUnder(i, from) orelse return false;
    const sc = i.scenes[b.s];
    if (axis) |a| {
        i.drag.axis, i.waited_ns = .{ a, 0 };
        i.assign(&i.press, sc.id, sc.list[b.n].id);
        barAt(i, b, true, 0);
    } else i.layout.locate(sc.id, sc.list[b.n].id);
    i.follow();
    return true;
}

pub fn openPopup(i: *const Interact) ?Hit {
    var s = i.scenes.len;
    while (s > 0) {
        s -= 1;
        for (i.scenes[s].list, 0..) |*node, n| switch (node.widget) {
            .popup => |w| if (w.open) return .{ .s = s, .n = @intCast(n) },
            else => {},
        };
    }
    return null;
}

pub fn within(popup: Hit, end: u32, h: ?Hit) bool {
    const v = h orelse return false;
    return v.s == popup.s and v.n >= popup.n and v.n < end;
}

pub fn press(i: *Interact, arena: Allocator, p: window.Pointer) void {
    i.point = .{ p.x, p.y };
    if (openPopup(i)) |o| if (!within(o, i.scenes[o.s].list[o.n].end, i.hit(i.point))) {
        _ = kbd.press(i, arena, o);
        if (p.button != 3) return;
    };
    if (p.button > 3) {
        _ = i.sink.key(i.sink.context, .{
            .sym = window.side_keys[p.button - 4],
            .code = 0,
            .text = "",
            .down = true,
            .repeated = false,
            .modifiers = p.modifiers,
        });
        return;
    }
    var h = i.hit(i.point) orelse {
        if (p.button == 1) i.focus(0, null);
        return;
    };
    if (p.button == 3) {
        const opener = i.target(h, &.{.context}) orelse return;
        const scene = i.scenes[opener.s];
        const key = std.hash.Wyhash.hash(0, scene.list[opener.n].id);
        i.layout.pointed = .{ .scene = scene.id, .key = key, .at = i.point };
        i.assign(&i.released, scene.id, scene.list[opener.n].id);
        i.touchPress(i.released);
        i.send(arena, opener.s, opener.n, .context, .{});
        return;
    }
    if (p.button != 1) return;
    i.down = true;
    i.drag.head = null;
    const now = nowMs();
    const dbl = i.clicked_ms != 0 and now - i.clicked_ms < 400 and !far(i.point, i.clicked_at, 6);
    i.clicked_ms = if (dbl) 0 else now;
    i.clicked_at = i.point;
    i.used = grabBar(i, h);
    if (i.used) return;
    if (heading(i, h, i.point)) |found| {
        const scene = i.scenes[h.s];
        i.used = true;
        if (dbl and found.head.edge) {
            const said = std.fmt.allocPrint(arena, "reset {d}", .{found.head.slot}) catch return;
            return i.send(arena, h.s, h.n, .drag, .{ .text = said });
        }
        i.drag.head = found.head;
        i.drag.start = i.point;
        i.drag.width = scene.boxes[found.cell].rect.w;
        i.assign(&i.press, scene.id, scene.list[h.n].id);
        return;
    }
    if (ancestor(i, h, isRegion)) |r| {
        const target = i.scenes[r.s].list[r.n].widget.drag_region.target;
        switch (target) {
            .window => if (dbl) i.win.toggleMaximize() else i.win.startMove(),
            .minimize => i.win.minimize(),
            .maximize => i.win.toggleMaximize(),
            .close, .main => {
                i.close_asked = true;
                i.main_asked = target == .main;
            },
            .local => {
                i.drag.start = i.point;
                i.assign(&i.press, i.scenes[r.s].id, i.scenes[r.s].list[r.n].id);
                i.send(arena, r.s, r.n, .drag, .{ .text = "start 0" });
                i.drag.local = true;
            },
        }
        i.used = true;
        return;
    }
    const bare = i.target(h, &pressable) == null and ancestor(i, h, focusable) == null;
    if (i.point[1] < i.title_h and bare) {
        i.used = true;
        return if (dbl) i.win.toggleMaximize() else i.win.startMove();
    }
    if (i.keyed) i.touchRef(i.focus_ref);
    i.keyed = false;
    const prior = i.scenes[h.s];
    const id = arena.dupe(u8, prior.list[h.n].id) catch return;
    if (ancestor(i, h, focusable)) |n| i.focus(prior.id, prior.list[n.n].id) else i.focus(0, null);
    h = i.find(prior.id, id) orelse return;
    const sc = i.scenes[h.s];
    if (ancestor(i, h, ted.editable) != null) {
        i.used = true;
        ted.pressAt(i, dbl, p.modifiers.shift);
        return;
    }
    if (ancestor(i, h, isRange)) |r| {
        i.used = true;
        i.assign(&i.press, sc.id, sc.list[r.n].id);
        i.drag.told = sc.list[r.n].widget.range.value;
        if (comptime glass) grasp(i, r, false);
        return rangeAt(i, arena, r);
    }
    const t = i.target(h, &pressable);
    i.assign(&i.press, sc.id, if (t) |v| sc.list[v.n].id else null);
    i.touchPress(i.press);
    if (dbl) if (i.target(h, &.{.activate})) |a| {
        i.used = true;
        i.send(arena, a.s, a.n, .activate, .{});
        return;
    };
    const source = ancestor(i, h, isSource);
    if (source) |s| i.assign(&i.drag.source, sc.id, sc.list[s.n].id);
    i.drag.start = i.point;
    if (comptime glass) if (t) |v| grasp(i, v, source == null);
    const told = i.touch.count == 0 and sc.handler != null;
    if (t) |v| if (told and i.interactive(v, .down)) i.send(arena, v.s, v.n, .down, .{});
}

pub fn cells(sc: root.Scene, at: usize, out: *[most]u32) usize {
    const list = &sc.list[at];
    const wanted = @min(list.widget.window_list.columns.len, most);
    var count: usize = 0;
    var seen = false;
    var past = at + 1;
    for (sc.list[at + 1 .. list.end], sc.boxes[at + 1 .. list.end], at + 1..) |*cell, *cb, n| {
        if (n == past) {
            if (seen) break;
            count, past = .{ 0, cell.end };
        }
        if (count == wanted) continue;
        const mark = std.mem.indexOf(u8, cell.id, "cell-") orelse continue;
        const digits = mark + 5;
        var end = digits;
        while (end < cell.id.len and std.ascii.isDigit(cell.id[end])) end += 1;
        if (end == digits or end == cell.id.len or cell.id[end] != '@' or cb.rect.w <= 0) continue;
        seen = seen or cb.shown;
        out[count] = @intCast(n);
        count += 1;
    }
    return if (seen) count else 0;
}

fn heading(i: *const Interact, h: Hit, p: [2]f32) ?struct { head: Head, cell: u32 } {
    const sc = i.scenes[h.s];
    const list = &sc.list[h.n];
    if (list.widget != .window_list or list.widget.window_list.columns.len == 0) return null;
    const box = sc.boxes[h.n];
    const q = i.rest(sc, box.frame, p, units.clock(.MONOTONIC));
    const top_pad = layout.padEdges(list.style)[0];
    if (q[1] >= box.rect.y + top_pad + dmg.band - box.scroll[1]) return null;
    var found: [most]u32 = undefined;
    for (found[0..cells(sc, h.n, &found)], 0..) |cell, k| {
        const r = sc.boxes[cell].rect;
        const right = r.x + r.w;
        const edge = q[0] >= right + edge_zone[0] and q[0] < right + edge_zone[1];
        if (!edge and (q[0] < r.x or q[0] >= right)) continue;
        return .{ .head = .{ .slot = @intCast(k), .edge = edge }, .cell = cell };
    }
    return null;
}

fn columnMove(i: *Interact) void {
    const head = i.drag.head orelse return;
    const pressed = i.press orelse return;
    const h = i.find(pressed.scene, pressed.id) orelse return;
    const sc = i.scenes[h.s];
    const handler = sc.handler orelse return;
    var found: [most]u32 = undefined;
    const row = found[0..cells(sc, h.n, &found)];
    if (head.slot >= row.len) return;
    const dx = i.point[0] - i.drag.start[0];
    if (head.edge) {
        const cols = sc.list[h.n].widget.window_list.columns;
        const col_min = if (head.slot < cols.len) cols[head.slot].min_width else widths[0];
        const lower = @max(widths[0], col_min);
        const width = std.math.clamp(@round(i.drag.width + dx), lower, widths[1]);
        const update: root.LiveUpdate = .{ .column = .{
            .cell = &sc.list[row[head.slot]],
            .slot = head.slot,
            .width = width,
        } };
        if (handler.set_live(handler.context, update)) i.redraw();
        return;
    }
    if (!i.drag.active and @abs(dx) < move_slop) return;
    const q = i.rest(sc, sc.boxes[h.n].frame, i.point, units.clock(.MONOTONIC));
    var into: u32 = 0;
    for (row) |cell| {
        const r = sc.boxes[cell].rect;
        if (r.x + r.w / 2 < q[0]) into += 1;
    }
    if (i.drag.active and i.drag.to == into) return;
    i.drag.active, i.drag.to = .{ true, into };
    i.repaint();
}

fn tellBar(i: *const Interact) void {
    const a: usize = i.drag.axis orelse return;
    const h = i.findRef(i.press) orelse return;
    const sc = i.scenes[h.s];
    const id = sc.list[h.n].id;
    const e = i.layout.find(sc.id, id) orelse return;
    const stands: f64 = if (e.glide[a].active) e.glide[a].to else e.scroll[a];
    const line = "the bar of {s} let go at {d:.1} of {d:.1}, view {d:.1}, input at {d} ns";
    log.info(line, .{ id, stands, e.limit[a], e.view[a], i.input_ns });
}

fn finishDrag(i: *Interact, arena: Allocator) void {
    const src = i.drag.source orelse return;
    const dst = i.drag.drop orelse return;
    const id = arena.dupe(u8, dst.id) catch return;
    const after = i.drag.after;
    const h = i.find(src.scene, src.id) orelse return;
    i.touchRef(i.drag.drop);
    i.send(arena, h.s, h.n, .drop, .{ .drop = .{ .target = id, .after = after } });
}

test "a press closes a popup only when it hits outside the popup nodes" {
    const popup: Hit = .{ .s = 1, .n = 4 };
    try std.testing.expect(within(popup, 9, .{ .s = 1, .n = 4 }));
    try std.testing.expect(within(popup, 9, .{ .s = 1, .n = 8 }));
    try std.testing.expect(!within(popup, 9, .{ .s = 1, .n = 9 }));
    try std.testing.expect(!within(popup, 9, .{ .s = 1, .n = 3 }));
    try std.testing.expect(!within(popup, 9, .{ .s = 0, .n = 5 }));
    try std.testing.expect(!within(popup, 9, null));
}

pub fn release(i: *Interact, arena: Allocator, p: window.Pointer) void {
    if (p.button != 1) return;
    i.point = .{ p.x, p.y };
    i.down = false;
    ted.release(i);
    settle(i, arena);
    const was_drag = i.drag.active;
    const settles = i.drag.axis != null and !i.passing;
    const slides = i.drag.axis != null or i.drag.head != null;
    const moves_edge = i.drag.local;
    tellBar(i);
    i.drag.axis = null;
    if (i.drag.local) if (i.findRef(i.press)) |h| {
        const shift = i.point[0] - i.drag.start[0];
        const ended = std.fmt.allocPrint(arena, "end {d}", .{shift}) catch "end 0";
        i.send(arena, h.s, h.n, .drag, .{ .text = ended });
    };
    i.drag.local = false;
    const landing: ?Landing = if (comptime glass) letGo(i) else null;
    const pressed = i.press;
    i.press = null;
    defer if (pressed) |r| i.gpa.free(r.id);
    if (settles)
        i.win.requestFrame(0)
    else if (slides) i.touchRef(pressed) else if (!moves_edge) i.touchPress(pressed);
    if (was_drag) {
        i.drag.active = false;
        finishDrag(i, arena);
    } else if (landing) |end| {
        if (end.on) |h| _ = kbd.press(i, arena, h);
    } else if (i.used or flow.taps(i, arena)) {
        i.used = true;
    } else if (pressed) |r| if (i.hit(i.point)) |h| if (i.target(h, &.{.press})) |t| {
        const list = i.scenes[t.s].list;
        if (Interact.is(r, i.scenes[t.s].id, list[t.n].id)) {
            var up = list[t.n].parent;
            while (up != types.none and list[up].widget != .popup) up = list[up].parent;
            const opener = if (up == types.none) types.none else list[up].parent;
            var holder = opener;
            while (holder != types.none and list[holder].widget != .popup) {
                holder = list[holder].parent;
            }
            const pointed = i.layout.pointed;
            const opened = if (opener == types.none)
                0
            else
                std.hash.Wyhash.hash(0, list[opener].id);
            if (pointed.scene == r.scene and pointed.key == opened) holder = types.none;
            const held = if (holder == types.none)
                null
            else
                arena.dupe(u8, list[holder].id) catch null;
            _ = kbd.press(i, arena, t);
            if (held) |k| if (i.find(r.scene, k)) |b| i.send(arena, b.s, b.n, .press, .{});
        }
    };
    i.assign(&i.drag.source, 0, null);
    i.assign(&i.drag.drop, 0, null);
    const owner = pressed orelse return;
    const sc = for (i.scenes) |each| {
        if (each.id == owner.scene) break each;
    } else return;
    const handler = sc.handler orelse return;
    const live = handler.finish_live(handler.context);
    const at = i.find(owner.scene, owner.id) orelse {
        if (live != null) handler.clear_live(handler.context);
        return i.redraw();
    };
    var buf: [64]u8 = undefined;
    const head = i.drag.head orelse {
        const spot = live orelse return;
        if (isRange(&sc.list[at.n])) {
            const w = sc.list[at.n].widget.range;
            slide(i, sc, at.n, units.snapClamp(spot, w.min, w.max, w.step));
            _ = handler.finish_live(handler.context);
        }
        handler.clear_live(handler.context);
        return i.redraw();
    };
    const from = head.slot;
    const to = i.drag.to;
    const width = live orelse if (head.edge) return else 0;
    const said = if (head.edge)
        std.fmt.bufPrint(&buf, "width {d} {d}", .{ from, width })
    else if (!was_drag)
        std.fmt.allocPrint(arena, "sort {d}", .{from})
    else if (to != from and to != from + 1)
        std.fmt.allocPrint(arena, "move {d} {d}", .{ from, if (to > from) to - 1 else to })
    else
        return;
    i.send(arena, at.s, at.n, .drag, .{ .text = said catch return });
}

pub fn cancel(i: *Interact) void {
    var state = std.heap.ArenaAllocator.init(i.gpa);
    defer state.deinit();
    if (i.drag.swiping != null) if (i.findRef(i.drag.gesture)) |h| {
        carry(i, h, true);
        report(i, state.allocator(), h, .cancel);
    };
    if (i.drag.local) if (i.findRef(i.press)) |h| {
        i.send(state.allocator(), h.s, h.n, .drag, .{ .text = "cancel 0" });
    };
    i.assign(&i.drag.gesture, 0, null);
    if (comptime glass) _ = letGo(i);
    i.down = false;
    ted.release(i);
    i.touchRef(i.press);
    i.assign(&i.press, 0, null);
    i.assign(&i.drag.source, 0, null);
    i.assign(&i.drag.drop, 0, null);
    const was = i.drag;
    i.drag = .{ .hold = was.hold, .tap = was.tap, .tapped = was.tapped };
    i.setHover(null);
}

fn isSwipe(n: *const root.Node) bool {
    return switch (n.widget) {
        .gesture => |g| g.swipe != null,
        else => false,
    };
}

fn swipeOf(i: *const Interact, h: Hit) gesture.Swipe {
    return i.scenes[h.s].list[h.n].widget.gesture.swipe.?;
}

pub fn seize(i: *Interact, h: Hit) void {
    const sc = i.scenes[h.s];
    const found = ancestor(i, h, isSwipe);
    i.assign(&i.drag.gesture, sc.id, if (found) |g| sc.list[g.n].id else null);
    i.drag.swiping = null;
    i.drag.from = i.point;
    i.drag.paced_at = i.point;
    i.drag.paced_ms = nowMs();
    i.drag.speed = .{ 0, 0 };
}

fn taker(i: *const Interact, from: Hit, axis: gesture.Axis) ?Hit {
    var h = from;
    while (ancestor(i, h, isSwipe)) |found| {
        if (gesture.takes(swipeOf(i, found), axis, i.drag.from)) return found;
        const parent = i.scenes[found.s].list[found.n].parent;
        if (parent == types.none) return null;
        h = .{ .s = found.s, .n = parent };
    }
    return null;
}

fn gauge(i: *Interact) void {
    const d = &i.drag;
    const now = nowMs();
    const gap = now -| d.paced_ms;
    if (gap == 0) return;
    const span: f32 = @floatFromInt(gap);
    for (&d.speed, d.paced_at, i.point) |*v, a, b| v.* = ((b - a) / span + v.*) / 2;
    d.paced_at = i.point;
    d.paced_ms = now;
}

fn report(i: *Interact, arena: Allocator, h: Hit, r: gesture.Report) void {
    var buf: [96]u8 = undefined;
    i.send(arena, h.s, h.n, .drag, .{ .text = gesture.format(&buf, r) });
}

fn follow(i: *Interact, arena: Allocator) bool {
    const from = i.findRef(i.drag.gesture) orelse return false;
    const shift: [2]f32 = .{ i.point[0] - i.drag.from[0], i.point[1] - i.drag.from[1] };
    gauge(i);
    const h = if (i.drag.swiping != null) from else blk: {
        const axis = gesture.lock(shift) orelse return false;
        const t = taker(i, from, axis) orelse {
            i.assign(&i.drag.gesture, 0, null);
            return false;
        };
        const sc = i.scenes[t.s];
        i.assign(&i.drag.gesture, sc.id, sc.list[t.n].id);
        i.drag.swiping = axis;
        i.touchRef(i.press);
        i.assign(&i.press, 0, null);
        report(i, arena, t, .start);
        break :blk t;
    };
    carry(i, h, false);
    report(i, arena, h, .{ .move = shift });
    return true;
}

fn carry(i: *Interact, h: Hit, rests: bool) void {
    if (!swipeOf(i, h).follow or i.drag.swiping != .x) return;
    nudge(i, h, .{ i.point[0] - i.drag.from[0], 0 }, if (rests) 0 else null);
}

pub fn nudge(i: *Interact, h: Hit, at: [2]f32, rest_ms: ?f32) void {
    const sc = i.scenes[h.s];
    const rests = rest_ms != null;
    i.layout.motions.append(i.layout.gpa, .{
        .tag = layout.tagOf(sc.id, sc.list[h.n].id, 0),
        .property = .translation,
        .from = at,
        .to = if (rests) .{ 0, 0 } else at,
        .delay_ms = rest_ms orelse 0,
        .transition = if (rests and !i.layout.reduced) tokens.motion.layout else linear,
        .at_ns = units.clock(.MONOTONIC),
    }) catch return;
    i.follow();
}

fn settle(i: *Interact, arena: Allocator) void {
    const h = i.findRef(i.drag.gesture) orelse return;
    defer i.assign(&i.drag.gesture, 0, null);
    const spec = swipeOf(i, h);
    const axis = i.drag.swiping orelse return tapped(i, arena, h, spec.double_ms);
    carry(i, h, true);
    i.drag.swiping = null;
    const shift: [2]f32 = .{ i.point[0] - i.drag.from[0], i.point[1] - i.drag.from[1] };
    const still = nowMs() -| i.drag.paced_ms > gesture.sample_ms;
    const speed: [2]f32 = if (still) .{ 0, 0 } else i.drag.speed;
    report(i, arena, h, .{ .end = .{ .shift = shift, .speed = speed } });
    if (spec.distance == 0) return;
    if (gesture.direction(shift, axis, spec.distance)) |d| report(i, arena, h, .{ .swipe = d });
}

fn tapped(i: *Interact, arena: Allocator, h: Hit, window_ms: u32) void {
    if (window_ms == 0) return;
    const now = nowMs();
    const near = i.drag.tapped_ms != 0 and !far(i.point, i.drag.tapped_at, 6);
    if (gesture.double(if (near) now - i.drag.tapped_ms else null, window_ms)) {
        i.drag.tapped_ms = 0;
        i.assign(&i.drag.tapped, 0, null);
        return report(i, arena, h, .double);
    }
    i.drag.tapped_ms = now;
    i.drag.tapped_at = i.point;
    const sc = i.scenes[h.s];
    i.assign(&i.drag.tapped, sc.id, sc.list[h.n].id);
    const timer = i.drag.tap orelse (i.win.events.addTimer(.init(i, single)) catch return);
    i.drag.tap = timer;
    i.win.events.arm(timer, window_ms);
}

pub fn single(i: *Interact) void {
    const h = i.findRef(i.drag.tapped) orelse return;
    i.assign(&i.drag.tapped, 0, null);
    var state = std.heap.ArenaAllocator.init(i.gpa);
    defer state.deinit();
    report(i, state.allocator(), h, .tap);
}

fn dragMove(i: *Interact, arena: Allocator) void {
    const src = i.drag.source orelse return;
    const sh = i.find(src.scene, src.id) orelse return;
    if (!i.drag.active and !far(i.point, i.drag.start, 5)) return;
    const group = i.scenes[sh.s].list[sh.n].style.drag_drop.?.group;
    var found = i.hit(i.point);
    while (found) |h| {
        const node = &i.scenes[h.s].list[h.n];
        if (node.style.drag_drop) |d| {
            if (d.target != null and std.mem.eql(u8, d.group, group)) break;
        }
        found = if (node.parent == types.none) null else .{ .s = h.s, .n = node.parent };
    }
    if (i.drag.drop != null) i.repaint();
    if (found) |h| {
        const sc = i.scenes[h.s];
        const r = sc.boxes[h.n].rect;
        i.drag.after = switch (sc.list[h.n].style.drag_drop.?.target.?) {
            .vertical => i.point[1] > r.y + r.h / 2,
            .horizontal => i.point[0] > r.x + r.w / 2,
            .end, .into => true,
        };
        i.assign(&i.drag.drop, sc.id, sc.list[h.n].id);
        i.redraw();
    } else i.assign(&i.drag.drop, 0, null);
    if (i.drag.active) return;
    i.drag.active = true;
    i.send(arena, sh.s, sh.n, .drag, .{});
}

pub fn motion(i: *Interact, arena: Allocator, p: window.Pointer) void {
    i.point = .{ p.x, p.y };
    if (!i.down) {
        i.tip = .{};
        const h = root.rails.light(i, i.hit(i.point)) orelse {
            i.drag.head = null;
            return i.hoverTo(null);
        };
        const sc = i.scenes[h.s];
        const knob = isRange(&sc.list[h.n]) and i.interactive(h, .edit);
        const t = if (knob) h else i.target(h, &pressable);
        const enters = if (t) |v| !Interact.is(i.hover, sc.id, sc.list[v.n].id) else false;
        i.hoverTo(t orelse i.target(h, &.{.drag}) orelse ancestor(i, h, hovers) orelse i.slotOf(h));
        const found = heading(i, h, i.point);
        const head = if (found) |f| f.head else null;
        if (i.hover != null and !std.meta.eql(head, i.drag.head)) i.repaint();
        i.drag.head = head;
        var at: u32 = if (found) |f| (if (f.head.edge) f.cell else h.n) else h.n;
        while (at != types.none) {
            const n = &sc.list[at];
            if (found == null and n.widget == .window_list) {
                i.tip = .{};
                break;
            }
            if (n.tip.len != 0 and i.tip.id == 0) {
                i.tip = .{ .id = std.hash.Wyhash.hash(0, n.tip), .text = n.tip };
            }
            at = if (found == null) n.parent else types.none;
        }
        if (sc.handler == null) return;
        if (enters) i.send(arena, h.s, t.?.n, .hover, .{});
        const on, const axis = barUnder(i, h) orelse return;
        if (axis == 1) i.sink.outcome(i.sink.context, sc.id, &sc.list[on.n], .{ .event = .hover });
        return;
    }
    if (follow(i, arena)) return;
    if (i.drag.head != null) return columnMove(i);
    if (i.drag.axis != null) {
        if (i.findRef(i.press)) |h| barAt(i, h, false, 0);
        return i.follow();
    }
    if (i.drag.local) {
        const h = i.findRef(i.press) orelse return;
        const shift = i.point[0] - i.drag.start[0];
        const moved = std.fmt.allocPrint(arena, "move {d}", .{shift}) catch return;
        return i.send(arena, h.s, h.n, .drag, .{ .text = moved });
    }
    if (ted.drag(i)) return;
    if (i.findRef(i.press)) |h| {
        if (comptime glass) pull(i, h);
        if (isRange(&i.scenes[h.s].list[h.n])) {
            const run_ns = i.layout.lead_ns / 2 * 3;
            i.first_run, i.gap_ns = .{ i.first_run or i.gap_ns > run_ns, 0 };
            return rangeAt(i, arena, h);
        }
    }
    dragMove(i, arena);
}

pub fn scroll(i: *Interact, arena: Allocator, s: window.Scroll) bool {
    const p = [2]f32{ s.x, s.y };
    const held = if (i.wheel) |w| std.meta.eql(w.at, p) else false;
    if (!held) i.wheel = .{ .at = p, .on = i.hit(p) };
    const h = i.wheel.?.on orelse return false;
    if (s.wheel and !i.down) if (ancestor(i, h, isRange)) |r| {
        if (controls.upright(&i.scenes[r.s].list[r.n])) {
            turn(i, arena, r, s.lines[1]);
            return false;
        }
    };
    var delta = [2]f32{ s.dx, s.dy };
    var lines = s.lines;
    if (s.modifiers.shift and delta[0] == 0) delta, lines = .{ .{ s.dy, 0 }, .{ s.lines[1], 0 } };
    const moved = scrollFrom(i, h, delta, if (s.wheel) lines else null);
    if (!moved) wheels.turn(i, arena, s);
    return moved;
}

pub fn scrollFrom(i: *Interact, from: Hit, delta: [2]f32, step: ?[2]f32) bool {
    var h = from;
    while (true) {
        const sc = i.scenes[h.s];
        const node = &sc.list[h.n];
        const sheet = h.n == 0 and sc.boxes[0].sheet;
        const scrolls = node.style.scroll_x or node.style.scroll_y or sheet;
        const rolls = flow.flows(node);
        const by = if (!rolls) delta else if (step) |lines|
            flow.settled(i, sc, h.n, delta[0], lines)
        else
            delta;
        const rest = if (rolls and step != null) [2]f32{ 0, 0 } else step;
        if (scrolls and i.layout.scrollBy(sc.id, node.id, by, rest, units.clock(.MONOTONIC))) {
            i.arrival = i.arrival or rolls;
            i.follow();
            i.setHover(i.slotOf(h));
            return true;
        }
        if (node.parent == types.none or node.widget == .popup) return false;
        h.n = node.parent;
    }
}

pub fn overView(i: *const Interact) bool {
    var h = i.hit(i.point) orelse return false;
    if (barUnder(i, h) != null) return false;
    while (true) {
        const sc = i.scenes[h.s];
        const node = &sc.list[h.n];
        if (i.layout.find(sc.id, node.id)) |e| if (e.limit[1] > 0) return true;
        if (node.parent == types.none or node.widget == .popup) return false;
        h.n = node.parent;
    }
}

pub fn rowsDue(i: *Interact, now_ns: u64) ?u64 {
    const until_ns = i.input_ns +| rows_ns;
    const late = now_ns >= until_ns or (i.drag.axis != null and i.waited_ns >= rows_ns);
    if (i.layout.stale and i.layout.foresee(now_ns)) i.setScenes(i.scenes);
    if (i.layout.stale) takeRows(i);
    if (i.layout.stale and !late) {
        if (lacks(i)) return until_ns;
        const soon_ns = until_ns - rows_ns / 3;
        if (i.gap_ns > i.layout.lead_ns / 2 * 3 or now_ns >= soon_ns) return null;
        for (i.scenes) |sc| if (i.layout.awaitsGoal(sc.id)) return soon_ns;
        return null;
    }
    _ = waitsRows(i);
    return null;
}

fn takeRows(i: *Interact) void {
    for (i.scenes) |sc| {
        const h = sc.handler orelse continue;
        const held = h.held orelse continue;
        if (!h.is_dirty(h.context)) continue;
        for (sc.list) |*node| if (node.widget == .window_list) {
            const e = i.layout.find(sc.id, node.id) orelse continue;
            const have = held(h.context, node) orelse continue;
            if (std.meta.eql(e.have, have)) continue;
            const since_us = (units.clock(.MONOTONIC) -| i.input_ns) / std.time.ns_per_us;
            const line = "rows {any} of {s} came before the input and wait for a compose, " ++
                "{any} composed, {d} us after the input";
            log.info(line, .{ have, node.id, e.have, since_us });
            e.have, i.stale = .{ have, true };
        };
    }
}

pub fn waitsRows(i: *Interact) bool {
    const lacking = (i.lack_ns != 0 or i.layout.paced != 0) and lacks(i);
    const now_ns = units.clock(.MONOTONIC);
    if (lacking and i.lack_ns == 0) i.lack_ns = now_ns;
    i.bare = lacking and now_ns < i.lack_ns +| bare_ns;
    i.arrival, i.stale = .{ i.arrival or i.bare, i.stale or i.bare };
    if (lacking or (i.lack_ns != 0 and owes(i))) return i.bare;
    if (i.lack_ns != 0) log.info("an image waited {d} us for its rows, {d} us after the input", .{
        (now_ns - i.lack_ns) / std.time.ns_per_us,
        (now_ns -| i.input_ns) / std.time.ns_per_us,
    });
    i.lack_ns = 0;
    return false;
}

pub fn lacks(i: *const Interact) bool {
    for (i.scenes) |sc| if (i.layout.lacksRows(sc.id)) return true;
    return false;
}

pub fn owes(i: *const Interact) bool {
    for (i.scenes) |sc| if (i.layout.owesGoal(sc.id)) return true;
    return false;
}

pub fn parks(i: *Interact) bool {
    if (i.lack_ns == 0 or units.clock(.MONOTONIC) < i.lack_ns +| bare_ns) return false;
    var stays = false;
    for (i.scenes) |sc| stays = i.layout.parkView(sc.id) or stays;
    i.stale = i.stale or stays;
    return stays;
}

pub fn files(i: *Interact, arena: Allocator, paths: []const []const u8) void {
    const h = i.hit(i.point) orelse return;
    const t = ancestor(i, h, isFiles) orelse return;
    i.send(arena, t.s, t.n, .drop, .{ .paths = paths });
}

const fixtures = @import("../fixtures.zig");

pub const Stub = struct {
    pub const Act = enum { toggle, set, call, both };
    pub const Rule = struct { id: []const u8, event: types.Event, act: Act };
    const Live = struct { key: u64, value: f64, held: bool = true };
    rules: []const Rule,
    stale: bool = false,
    live: ?Live = null,
    flag: bool = false,
    text: [32]u8 = undefined,
    len: usize = 0,

    fn of(raw: *anyopaque) *Stub {
        return @ptrCast(@alignCast(raw));
    }

    fn rule(stub: *const Stub, node: *const root.Node, ev: types.Event) ?Act {
        for (stub.rules) |r| {
            if (r.event == ev and std.mem.eql(u8, r.id, node.id)) return r.act;
        }
        return null;
    }

    fn dirty(raw: *anyopaque) bool {
        return of(raw).stale;
    }

    fn mark(raw: *anyopaque) void {
        of(raw).stale = true;
    }

    fn handles(raw: *anyopaque, node: *const root.Node, ev: types.Event) bool {
        return of(raw).rule(node, ev) != null;
    }

    fn event(
        raw: *anyopaque,
        _: Allocator,
        node: *const root.Node,
        ev: types.Event,
        _: root.Input,
    ) root.Error!root.Outcome {
        const stub = of(raw);
        switch (stub.rule(node, ev) orelse return .{}) {
            .toggle => stub.flag = !stub.flag,
            .set => stub.flag = true,
            .call => return .{ .handled = true, .pending = true },
            .both => return .{ .handled = true, .changed = true, .pending = true },
        }
        return .{ .handled = true, .changed = true };
    }

    fn setLive(raw: *anyopaque, live: root.LiveUpdate) bool {
        const stub = of(raw);
        switch (live) {
            .range => |u| {
                stub.live = .{ .key = std.hash.Wyhash.hash(0, u.node.id), .value = u.value };
                return false;
            },
            .column => |u| {
                stub.live = .{ .key = @intFromPtr(u.cell), .value = u.width };
                stub.stale = true;
                return true;
            },
        }
    }

    fn finishLive(raw: *anyopaque) ?f64 {
        if (of(raw).live) |*w| if (w.held) {
            w.held = false;
            return w.value;
        };
        return null;
    }

    fn clearLive(raw: *anyopaque) void {
        of(raw).live = null;
    }

    pub fn handler(stub: *Stub) root.Handler {
        return .{
            .context = stub,
            .is_dirty = dirty,
            .mark_dirty = mark,
            .handles = handles,
            .event = event,
            .set_live = setLive,
            .finish_live = finishLive,
            .clear_live = clearLive,
        };
    }

    fn heard(raw: *anyopaque, _: u32, _: *const root.Node, out: root.Outcome) void {
        const stub = of(raw);
        const said = out.input.text orelse return;
        @memcpy(stub.text[0..said.len], said);
        stub.len = said.len;
    }

    fn quiet(_: *anyopaque, _: window.Key) bool {
        return false;
    }

    pub fn sink(stub: *Stub) root.Sink {
        return .{ .context = stub, .outcome = heard, .key = quiet, .picture = kbd.Probe.picture };
    }

    pub fn last(stub: *const Stub) []const u8 {
        return stub.text[0..stub.len];
    }
};

test "a pointer which moved more than the slop on one axis is far" {
    try std.testing.expect(!far(.{ 0, 0 }, .{ 6, 6 }, 6));
    try std.testing.expect(far(.{ 0, 0 }, .{ 6.5, 0 }, 6));
    try std.testing.expect(far(.{ 0, 0 }, .{ 0, -7 }, 6));
}

test "focus goes to enabled controls and not to text or containers" {
    const on = fixtures.button("a");
    var off = on;
    off.enabled = false;
    try std.testing.expect(focusable(&on));
    try std.testing.expect(!focusable(&off));
    try std.testing.expect(!focusable(&fixtures.node("b", .{ .text = "" }, &fixtures.plain)));
    try std.testing.expect(!focusable(&fixtures.node("c", .container, &fixtures.plain)));
}

test "a node is a range, a region, a source or a files target by its widget and style" {
    const slider = fixtures.node("a", fixtures.slider(), &fixtures.plain);
    var locked = slider;
    locked.enabled = false;
    try std.testing.expect(isRange(&slider));
    try std.testing.expect(!isRange(&locked));
    const region: types.Widget = .{ .drag_region = .{ .label = "", .target = .window } };
    const edge = fixtures.node("b", region, &fixtures.plain);
    try std.testing.expect(isRegion(&edge));
    try std.testing.expect(!isRegion(&slider));
    const drag_drop: types.DragDrop = .{ .group = "g", .source = true, .target = null };
    const style: types.Style = .{ .drag_drop = drag_drop, .files_drop = true };
    const dragging = fixtures.node("c", .container, &style);
    try std.testing.expect(isSource(&dragging));
    try std.testing.expect(isFiles(&dragging));
    try std.testing.expect(!isSource(&slider));
    try std.testing.expect(!isFiles(&slider));
}

test "an edge hovers at its middle and presses on its line, the strip only at its top" {
    const Layout = @import("../layout/layout.zig").Layout;
    const label = "";
    const region: types.Widget = .{ .drag_region = .{ .label = label, .target = .local } };
    var list = [_]root.Node{
        fixtures.node("divider", .container, &fixtures.plain),
        fixtures.node("divider/drag", region, &fixtures.plain),
        fixtures.button("strip"),
        fixtures.node("page", .container, &fixtures.plain),
    };
    list[0].end, list[1].parent = .{ 2, 0 };
    const edge = fixtures.box(45, 4, 9, 92, 2);
    const grip = fixtures.box(45, 4, 9, 92, 2002);
    const strip = fixtures.box(0, 0, 50, 8, 2002);
    const page_box = fixtures.box(50, 0, 50, 100, 0);
    var boxes = [_]root.Box{ edge, grip, strip, page_box };
    for (boxes[0..3]) |*b| b.clip = .{ .x = 0, .y = 0, .w = 50, .h = 100 };
    const upper: root.Scene = .{ .id = 1, .list = list[0..3], .boxes = boxes[0..3] };
    const lower: root.Scene = .{ .id = 2, .list = list[3..], .boxes = boxes[3..] };
    const scenes = [_]root.Scene{ upper, lower };
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var probe: kbd.Probe = .{};
    const sink: root.Sink = .{
        .context = &probe,
        .outcome = kbd.Probe.outcome,
        .key = kbd.Probe.taken,
        .picture = kbd.Probe.picture,
    };
    var i = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &l,
        .sink = sink,
        .scenes = &scenes,
    });
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer {
        state.deinit();
        i.assign(&i.hover, 0, null);
        l.gpa.free(l.hover.id);
        l.gpa.free(l.host.id);
    }
    const arena = state.allocator();
    motion(&i, arena, .{ .x = 49.5, .y = 50 });
    try std.testing.expectEqualStrings("divider/drag", i.hover.?.id);
    try std.testing.expectEqualStrings("divider/drag", l.hover.id);
    try std.testing.expect(win.frame_wanted and i.stale);
    try std.testing.expectEqual(@as(u32, 2), i.hit(.{ 47, 5 }).?.n);
    press(&i, arena, .{ .x = boxes[1].rect.x + 4, .y = 90, .button = 1 });
    try std.testing.expect(i.drag.local);
    try std.testing.expectEqualStrings("divider/drag", i.press.?.id);
    motion(&i, arena, .{ .x = 127, .y = 50, .button = 1 });
    release(&i, arena, .{ .x = 127, .y = 50, .button = 1 });
    try std.testing.expect(!i.drag.local and i.press == null);
    for ([_]window.Event{ .leave, .{ .press = .{ .x = 300, .y = 50, .button = 1 } } }) |e| {
        press(&i, arena, .{ .x = boxes[1].rect.x + 4, .y = 90, .button = 1 });
        i.event(arena, e);
        try std.testing.expect(!i.down and !i.drag.local and i.press == null);
    }
}

test "the head cells come from one row in sight and a cell without text keeps its column" {
    const cols: [3]types.WindowColumn = @splat(.{ .label = "", .sort = 0 });
    var wl = @import("../layout/list.zig").flat(3, 0);
    wl.columns = &cols;
    var list: [13]root.Node = undefined;
    var boxes: [13]root.Box = undefined;
    list[0] = fixtures.node("tbl", .{ .window_list = wl }, &fixtures.plain);
    list[0].end = 13;
    boxes[0] = fixtures.box(0, 0, 300, 100, 0);
    const ids = [_][]const u8{ "row@a", "cell-0@a", "cell-1@a", "cell-2@a" };
    for (list[1..], boxes[1..], 1..) |*n, *b, at| {
        const part = (at - 1) % 4;
        const row = at - part;
        const x: f32 = @floatFromInt(part * 90);
        n.* = fixtures.node(ids[part], .{ .text = "" }, &fixtures.plain);
        n.parent = @intCast(if (part == 0) 0 else row);
        n.end = @intCast(if (part == 0) row + 4 else at + 1);
        b.* = fixtures.box(x, @floatFromInt(row * 10), 80, 20, 0);
        b.shown = row != 1;
    }
    boxes[7].rect.h, boxes[7].shown = .{ 0, false };
    const sc: root.Scene = .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes };
    var found: [most]u32 = undefined;
    try std.testing.expectEqualSlices(u32, &.{ 6, 7, 8 }, found[0..cells(sc, 0, &found)]);
    boxes[7].rect.w = 0;
    try std.testing.expectEqualSlices(u32, &.{ 6, 8 }, found[0..cells(sc, 0, &found)]);
    for (boxes[1..]) |*b| b.shown = false;
    try std.testing.expectEqual(0, cells(sc, 0, &found));
}

test "a header cell takes a press on its body or its right edge, a drag gives move, width, sort" {
    const gpa = std.testing.allocator;
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const rules = [_]Stub.Rule{.{ .id = "list", .event = .drag, .act = .call }};
    var v: Stub = .{ .rules = &rules };
    const columns = [_]types.WindowColumn{
        .{ .label = "Title", .sort = 1, .min_width = 90 },
        .{ .label = "Album", .sort = 1, .min_width = 60 },
    };
    var window_list = @import("../layout/list.zig").flat(1, 0);
    window_list.columns = &columns;
    const blank: types.Widget = .{ .text = "" };
    var list = [_]root.Node{
        fixtures.node("list", .{ .window_list = window_list }, &fixtures.plain),
        fixtures.node("line@a", .container, &fixtures.plain),
        fixtures.node("t-cell-0@a", blank, &fixtures.plain),
        fixtures.node("t-cell-1@a", blank, &fixtures.plain),
    };
    const parents = [_]u32{ types.none, 0, 1, 1 };
    const ends = [_]u32{ 4, 4, 3, 4 };
    const tipped = [_][]const u8{ "head", "", "edge", "" };
    for (&list, parents, ends, tipped) |*n, up, end, tip| {
        n.tip = tip;
        n.parent = up;
        n.end = end;
    }
    var boxes = [_]root.Box{
        fixtures.box(0, 0, 300, 200, 0),
        fixtures.box(0, 33, 300, 40, 0),
        fixtures.box(20, 40, 100, 20, 0),
        fixtures.box(132, 40, 80, 20, 0),
    };
    for (&boxes) |*b| b.clip = .{ .x = 0, .y = 0, .w = 300, .h = 200 };
    const scene: root.Scene = .{ .id = 1, .handler = v.handler(), .list = &list, .boxes = &boxes };
    const scenes = [_]root.Scene{scene};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Layout = @import("../layout/layout.zig").Layout;
    var l: Layout = .{ .gpa = gpa, .texts = undefined };
    defer {
        l.gpa.free(l.hover.id);
        l.gpa.free(l.host.id);
    }
    const i = try Interact.open(gpa, &win, undefined, undefined, &l, v.sink());
    defer i.close();
    i.scenes = &scenes;
    const at: Hit = .{ .s = 0, .n = 0 };
    const cases = [_]struct { x: f32, head: ?Head }{
        .{ .x = 60, .head = .{ .slot = 0, .edge = false } },
        .{ .x = 121, .head = .{ .slot = 0, .edge = true } },
        .{ .x = 140, .head = .{ .slot = 1, .edge = false } },
        .{ .x = 130, .head = null },
    };
    for (cases) |case| {
        const found = heading(i, at, .{ case.x, 10 });
        try std.testing.expectEqual(case.head, if (found) |f| f.head else null);
    }
    try std.testing.expect(heading(i, at, .{ 60, 34 }) == null);
    press(i, arena, .{ .x = 60, .y = 10, .button = 1 });
    release(i, arena, .{ .x = 60, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("sort 0", v.last());
    v.stale = false;
    press(i, arena, .{ .x = 121, .y = 10, .button = 1 });
    motion(i, arena, .{ .x = 151, .y = 10, .button = 1 });
    try std.testing.expect(v.stale and v.live.?.held);
    try std.testing.expectEqual(@as(f64, 130), v.live.?.value);
    try std.testing.expectEqual(@as(u64, @intFromPtr(&list[2])), v.live.?.key);
    release(i, arena, .{ .x = 151, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("width 0 130", v.last());
    try std.testing.expect(!v.live.?.held);
    v.len = 0;
    press(i, arena, .{ .x = 213, .y = 10, .button = 1 });
    release(i, arena, .{ .x = 213, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("", v.last());
    try std.testing.expectEqual(@as(u64, @intFromPtr(&list[2])), v.live.?.key);
    press(i, arena, .{ .x = 60, .y = 10, .button = 1 });
    motion(i, arena, .{ .x = 220, .y = 10, .button = 1 });
    try std.testing.expect(i.drag.active and i.drag.to == 2);
    _ = i.takeArrival();
    for ([_]f32{ 221, 60, 220 }, [_]bool{ false, true, true }) |x, paints| {
        motion(i, arena, .{ .x = x, .y = 10, .button = 1 });
        try std.testing.expectEqual(paints, i.takeArrival());
    }
    try std.testing.expectEqual(2, i.drag.to);
    release(i, arena, .{ .x = 220, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("move 0 1", v.last());
    try std.testing.expect(i.press == null and !i.drag.active);
    try std.testing.expectEqual(@as(f64, 130), v.live.?.value);
    press(i, arena, .{ .x = 121, .y = 10, .button = 1 });
    motion(i, arena, .{ .x = 141, .y = 10, .button = 1 });
    i.event(arena, .leave);
    try std.testing.expectEqualStrings("width 0 120", v.last());
    try std.testing.expect(i.drag.head == null and !v.live.?.held);
    i.clicked_ms = 0;
    press(i, arena, .{ .x = 121, .y = 10, .button = 1 });
    motion(i, arena, .{ .x = 81, .y = 10, .button = 1 });
    try std.testing.expectEqual(@as(f64, 90), v.live.?.value);
    release(i, arena, .{ .x = 81, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("width 0 90", v.last());
    i.clicked_ms = 0;
    press(i, arena, .{ .x = 121, .y = 10, .button = 1 });
    release(i, arena, .{ .x = 121, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("width 0 90", v.last());
    press(i, arena, .{ .x = 122, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("reset 0", v.last());
    try std.testing.expect(!v.live.?.held and i.drag.head == null);
    release(i, arena, .{ .x = 122, .y = 10, .button = 1 });
    try std.testing.expectEqualStrings("reset 0", v.last());
    const tips = [_]struct { x: f32, y: f32, key: []const u8 }{
        .{ .x = 60, .y = 10, .key = "head" },
        .{ .x = 121, .y = 10, .key = "edge" },
        .{ .x = 60, .y = 45, .key = "" },
    };
    for (tips) |tip| {
        motion(i, arena, .{ .x = tip.x, .y = tip.y });
        try std.testing.expectEqualStrings(tip.key, i.tip.text);
    }
    motion(i, arena, .{ .x = 60, .y = 10 });
    i.setScenes(i.scenes);
    try std.testing.expectEqualStrings("head", i.tip.text);
    i.setScenes(&.{});
    try std.testing.expectEqualStrings("", i.tip.text);
}

test "a range drag follows the pointer, sends each step once, the release sends no step again" {
    const gpa = std.testing.allocator;
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const rules = [_]Stub.Rule{
        .{ .id = "level", .event = .edit, .act = .call },
        .{ .id = "level", .event = .hover, .act = .call },
    };
    var v: Stub = .{ .rules = &rules };
    const knob: types.Widget = .{ .range = .{
        .label = "",
        .value = 0.5,
        .max = 1,
        .step = 0.02,
        .interactive = true,
    } };
    var list = [_]root.Node{fixtures.node("level", knob, &fixtures.plain)};
    var boxes = [_]root.Box{fixtures.box(0, 0, 100, 30, 0)};
    const scene: root.Scene = .{ .id = 1, .handler = v.handler(), .list = &list, .boxes = &boxes };
    const scenes = [_]root.Scene{scene};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Layout = @import("../layout/layout.zig").Layout;
    var l: Layout = .{ .gpa = gpa, .texts = undefined };
    defer {
        l.gpa.free(l.hover.id);
        l.gpa.free(l.host.id);
    }
    var probe: kbd.Probe = .{};
    const sink: root.Sink = .{
        .context = &probe,
        .outcome = kbd.Probe.outcome,
        .key = kbd.Probe.taken,
        .picture = kbd.Probe.picture,
    };
    const i = try Interact.open(gpa, &win, undefined, undefined, &l, sink);
    defer i.close();
    i.scenes = &scenes;
    motion(i, arena, .{ .x = 50, .y = 15 });
    try std.testing.expectEqualStrings("level", probe.sent);
    press(i, arena, .{ .x = 50, .y = 15, .button = 1 });
    i.stale = false;
    i.arrival = false;
    probe.sent = "";
    motion(i, arena, .{ .x = 90, .y = 15, .button = 1 });
    const shown = list[0].widget.range.value;
    try std.testing.expect(shown > 0.5);
    try std.testing.expect(!v.stale and !i.stale and i.arrival);
    try std.testing.expectEqual(shown, v.live.?.value);
    try std.testing.expectEqualStrings("level", probe.sent);
    probe.sent = "";
    motion(i, arena, .{ .x = 90.2, .y = 15, .button = 1 });
    try std.testing.expectEqualStrings("", probe.sent);
    try std.testing.expect(v.live.?.held and v.live.?.value > shown);
    try std.testing.expectEqual(v.live.?.value, list[0].widget.range.value);
    release(i, arena, .{ .x = 90.2, .y = 15, .button = 1 });
    try std.testing.expectEqualStrings("", probe.sent);
    try std.testing.expect(v.live == null and i.stale);
    try std.testing.expectApproxEqAbs(@as(f64, 0.96), list[0].widget.range.value, 1e-9);
    list[0].widget.range.value = 0.951;
    press(i, arena, .{ .x = 90.2, .y = 15, .button = 1 });
    try std.testing.expectEqualStrings("level", probe.sent);
    const gone = try arena.dupe(root.Node, &list);
    const lost: root.Scene = .{ .id = 1, .handler = v.handler(), .list = gone, .boxes = &boxes };
    const swapped = [_]root.Scene{lost};
    for ([_][]const u8{ "level-gone", "level" }) |id| {
        i.scenes = &scenes;
        press(i, arena, .{ .x = 50, .y = 15, .button = 1 });
        motion(i, arena, .{ .x = 30, .y = 15, .button = 1 });
        try std.testing.expect(v.live.?.held);
        gone[0].id = id;
        gone[0].enabled = !std.mem.eql(u8, id, "level");
        i.scenes = &swapped;
        release(i, arena, .{ .x = 30, .y = 15, .button = 1 });
        try std.testing.expect(v.live == null);
    }
}

test "an upright range is full at its top, and each wheel notch moves it one step" {
    const gpa = std.testing.allocator;
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const rules = [_]Stub.Rule{.{ .id = "level", .event = .edit, .act = .call }};
    var v: Stub = .{ .rules = &rules };
    const paint: types.Paint = .{
        .hide_label = true,
        .range = .{ .track_height = 4, .thumb_size = 10, .active_thumb_size = 10 },
    };
    const tall: types.Style = .{ .writing_mode = .vertical_rl, .paint = &paint };
    var knob = fixtures.slider();
    knob.range.step = 0.02;
    var list = [_]root.Node{fixtures.node("level", knob, &tall)};
    var boxes = [_]root.Box{fixtures.box(2, 6, 20, 52, 0)};
    const scenes = [_]root.Scene{
        .{ .id = 1, .handler = v.handler(), .list = &list, .boxes = &boxes },
    };
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    defer {
        l.gpa.free(l.hover.id);
        l.gpa.free(l.host.id);
    }
    const i = try Interact.open(gpa, &win, undefined, undefined, &l, v.sink());
    defer i.close();
    i.scenes = &scenes;
    for ([_]f32{ 53, 32, 11 }, [_][]const u8{ "", "0.5", "1" }) |y, sent| {
        press(i, arena, .{ .x = 4, .y = y, .button = 1 });
        release(i, arena, .{ .x = 4, .y = y, .button = 1 });
        try std.testing.expectEqualStrings(sent, v.last());
    }
    const values = [_][]const u8{ "1", "0.98", "0.98", "0.96", "0.98" };
    for ([_]f32{ -1, 1, 0.5, 0.5, -1 }, values) |by, sent| {
        const notch: window.Scroll = .{
            .x = 4,
            .y = 32,
            .dx = 0,
            .dy = by,
            .lines = .{ 0, by },
            .wheel = true,
            .modifiers = .{},
        };
        try std.testing.expect(!scroll(i, arena, notch));
        try std.testing.expectEqualStrings(sent, v.last());
        try std.testing.expect(v.live == null);
    }
}

test "a wheel that scrolls the page closes the menu that a secondary press opened at the pointer" {
    const Layout = @import("../layout/layout.zig").Layout;
    const scrolling: types.Style = .{ .scroll_y = true };
    var list = [_]root.Node{
        fixtures.node("list", .container, &scrolling),
        fixtures.button("row"),
        fixtures.node("row-menu", fixtures.popup(true), &fixtures.plain),
        fixtures.button("row-menu/play"),
    };
    list[0].end = list.len;
    for (list[1..], 0..) |*kid, up| {
        kid.parent = @intCast(up);
        kid.end = list.len;
    }
    const boxes = [_]root.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 100, 20, 0),
        fixtures.box(50, 40, 40, 30, 100000),
        fixtures.box(50, 40, 40, 30, 100000),
    };
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        var it = l.scenes.valueIterator();
        while (it.next()) |sc| sc.map.deinit(l.gpa);
        l.scenes.deinit(l.gpa);
    }
    try l.scenes.put(l.gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    const key = std.hash.Wyhash.hash(0, "list");
    try map.put(l.gpa, key, .{ .limit = .{ 0, 200 }, .view = .{ 100, 100 } });
    var probe: kbd.Probe = .{};
    const sink: root.Sink = .{
        .context = &probe,
        .outcome = kbd.Probe.outcome,
        .key = kbd.Probe.taken,
        .picture = kbd.Probe.picture,
    };
    var i = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &l,
        .sink = sink,
        .scenes = &scenes,
    });
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    defer i.assign(&i.released, 0, null);
    const over_page: window.Scroll = .{
        .x = 5,
        .y = 60,
        .dx = 0,
        .dy = 9,
        .lines = .{ 0, 0 },
        .wheel = false,
        .modifiers = .{},
    };
    const over_menu: window.Scroll = .{
        .x = 60,
        .y = 50,
        .dx = 0,
        .dy = 9,
        .lines = .{ 0, 0 },
        .wheel = false,
        .modifiers = .{},
    };
    i.event(arena, .{ .scroll = over_page });
    try std.testing.expectEqual(9, map.get(key).?.scroll[1]);
    try std.testing.expectEqualStrings("", probe.sent);
    l.pointed = .{ .scene = 1, .key = std.hash.Wyhash.hash(0, "row"), .at = .{ 50, 40 } };
    i.event(arena, .{ .scroll = over_menu });
    try std.testing.expectEqual(9, map.get(key).?.scroll[1]);
    try std.testing.expectEqualStrings("", probe.sent);
    i.event(arena, .{ .scroll = over_page });
    try std.testing.expectEqual(18, map.get(key).?.scroll[1]);
    try std.testing.expectEqualStrings("row-menu", probe.sent);
}

test "a row popup after the closed pointer menu of its row stays open on a focus loss" {
    const Layout = @import("../layout/layout.zig").Layout;
    const frame: types.Style = .{ .width = 300, .height = 100 };
    const sized: types.Style = .{ .width = 1, .height = 1 };
    var list = [_]root.Node{
        fixtures.node("row", .container, &frame),
        fixtures.node("row-menu", fixtures.popup(false), &sized),
        fixtures.node("row-export-menu", fixtures.popup(true), &sized),
    };
    list[0].end = list.len;
    for (list[1..], 2..) |*kid, end| {
        kid.parent = 0;
        kid.end = @intCast(end);
    }
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(l.gpa);
        l.motions.deinit(l.gpa);
    }
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const task: @import("../layout/layout.zig").Arrange = .{
        .scene = 1,
        .list = &list,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    };
    const below = l.arrange(arena, task)[2].rect;
    const row = std.hash.Wyhash.hash(0, "row");
    l.pointed = .{ .scene = 1, .key = row, .at = .{ 50, 40 }, .shown = true };
    const boxes = l.arrange(arena, task);
    try std.testing.expectEqual(0, l.pointed.key);
    try fixtures.expectRect(below, boxes[2].rect);
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = boxes }};
    var probe: kbd.Probe = .{};
    const sink: root.Sink = .{
        .context = &probe,
        .outcome = kbd.Probe.outcome,
        .key = kbd.Probe.taken,
        .picture = kbd.Probe.picture,
    };
    var i = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &l,
        .sink = sink,
        .scenes = &scenes,
    });
    i.event(arena, .{ .focus = false });
    try std.testing.expectEqualStrings("", probe.sent);
    l.pointed = .{ .scene = 1, .key = row, .at = .{ 50, 40 } };
    i.event(arena, .{ .focus = false });
    try std.testing.expectEqualStrings("row-export-menu", probe.sent);
}

test "a press in a submenu also presses the menu of its row, a press in a row menu does not" {
    const art: types.Widget = .{
        .image = .{ .url = "", .alt = "", .flip_y = false, .opacity = 1 },
    };
    var list = [_]root.Node{
        fixtures.node("hud", fixtures.popup(true), &fixtures.plain),
        fixtures.node("row", art, &fixtures.plain),
        fixtures.node("row-menu", fixtures.popup(true), &fixtures.plain),
        fixtures.node("add/row", .container, &fixtures.plain),
        fixtures.node("add", art, &fixtures.plain),
        fixtures.node("add-menu", fixtures.popup(true), &fixtures.plain),
        fixtures.node("add-menu/list", art, &fixtures.plain),
        fixtures.node("row-menu/play", art, &fixtures.plain),
    };
    const parents = [_]u32{ types.none, 0, 1, 2, 3, 3, 5, 2 };
    const ends = [_]u32{ 8, 8, 8, 7, 5, 7, 7, 8 };
    for (&list, parents, ends) |*node, up, end| {
        node.parent = up;
        node.end = end;
    }
    const menu_layer = 100000;
    const boxes = [_]root.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 100, 20, 0),
        fixtures.box(10, 30, 40, 40, menu_layer),
        fixtures.box(10, 30, 40, 10, menu_layer),
        fixtures.box(10, 30, 40, 10, menu_layer),
        fixtures.box(55, 30, 40, 40, 2 * menu_layer),
        fixtures.box(55, 30, 40, 10, 2 * menu_layer),
        fixtures.box(10, 50, 40, 10, menu_layer),
    };
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Layout = @import("../layout/layout.zig").Layout;
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    l.pointed = .{ .scene = 1, .key = std.hash.Wyhash.hash(0, "row"), .at = .{ 10, 30 } };
    var probe: kbd.Probe = .{};
    const sink: root.Sink = .{
        .context = &probe,
        .outcome = kbd.Probe.outcome,
        .key = kbd.Probe.taken,
        .picture = kbd.Probe.picture,
    };
    var i = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &l,
        .sink = sink,
        .scenes = &scenes,
    });
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    defer i.assign(&i.released, 0, null);
    const cases = [_]struct { [2]f32, []const u8 }{
        .{ .{ 60, 35 }, "row-menu" },
        .{ .{ 20, 55 }, "row-menu/play" },
    };
    for (cases) |case| {
        const at: window.Pointer = .{ .x = case[0][0], .y = case[0][1], .button = 1 };
        press(&i, arena, at);
        release(&i, arena, at);
        try std.testing.expectEqualStrings(case[1], probe.sent);
    }
}

test {
    _ = @import("pointer_test.zig");
}
