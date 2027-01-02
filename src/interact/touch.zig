// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Allocator = std.mem.Allocator;
const loop = @import("loop");
const types = @import("../types.zig");
const units = @import("../units.zig");
const window = @import("../window/window.zig");
const layout = @import("../layout/layout.zig");
const motion = @import("../layout/motion.zig");
const root = @import("interact.zig");
const ptr = @import("pointer.zig");
const kbd = @import("keys.zig");
const flow = @import("flow.zig");
const gesture = @import("values").gesture;
const tokens = @import("../tokens.zig");
const Sheet = @import("../overlays/sheet.zig").Sheet;

const Interact = root.Interact;
const Hit = root.Hit;

pub const hold_ms: u64 = 480;
const ahead_ms: u64 = 50;
pub const most = 10;
const still_ns: u64 = 100 * std.time.ns_per_ms;
const blend_ms: f32 = 32;
const reach_ms: f32 = @floatCast(motion.glide.decay.time_constant_ms);
const leave_ms: f32 = @floatCast(2 * tokens.motion.ms);

pub const Contact = struct { id: u32, start: [2]f32, at: [2]f32 };

pub const Mode = enum { idle, tap, caught, scroll, drag, pull, spent };

pub const State = struct {
    held: [most]Contact = undefined,
    count: u8 = 0,
    primary: ?u32 = null,
    mode: Mode = .idle,
    axis: u1 = 0,
    slide: ?u1 = null,
    from: ?root.Ref = null,
    sheet: Sheet = .{},
    speed: f32 = 0,
    moved_ns: u64 = 0,
    timer: ?loop.Timer = null,

    pub fn contacts(s: *const State) []const Contact {
        return s.held[0..s.count];
    }
};

pub fn event(i: *Interact, arena: Allocator, t: window.Touch, now_ns: u64) bool {
    const at: [2]f32 = .{ t.x, t.y };
    return switch (t.phase) {
        .down => down(i, arena, t.id, at, now_ns),
        .move => move(i, arena, t.id, at, now_ns),
        .up => up(i, arena, t.id, at, now_ns),
        .cancel => cancel(i),
    };
}

fn slot(s: *State, id: u32) ?*Contact {
    for (s.held[0..s.count]) |*c| {
        if (c.id == id) return c;
    }
    return null;
}

fn remove(s: *State, id: u32) ?*const Contact {
    const k = for (s.held[0..s.count], 0..) |c, n| {
        if (c.id == id) break n;
    } else return null;
    s.count -= 1;
    if (k < s.count) std.mem.swap(Contact, &s.held[k], &s.held[s.count]);
    return &s.held[s.count];
}

fn first(s: *const State, id: u32) bool {
    return if (s.primary) |p| p == id else false;
}

fn pointer(at: [2]f32, button: u32) window.Pointer {
    return .{ .x = at[0], .y = at[1], .button = button };
}

fn down(i: *Interact, arena: Allocator, id: u32, at: [2]f32, now_ns: u64) bool {
    const s = &i.touch;
    if (s.count == most or slot(s, id) != null) return false;
    s.held[s.count] = .{ .id = id, .start = at, .at = at };
    s.count += 1;
    if (s.count > 1) {
        disarm(i);
        switch (s.mode) {
            .tap, .drag => {
                ptr.cancel(i);
                s.mode = .spent;
            },
            .pull => {
                moveSheet(i, 0);
                s.sheet.close();
                s.mode = .spent;
            },
            .caught => s.mode = .spent,
            .idle, .scroll, .spent => {},
        }
        return false;
    }
    s.primary = id;
    s.speed = 0;
    s.moved_ns = now_ns;
    if (i.hit(at)) |h| {
        if (stop(i, h)) {
            s.mode = .caught;
            return false;
        }
    }
    s.mode = .tap;
    s.slide = if (i.hit(at)) |h| ptr.rangeAxis(i, h) else null;
    if (s.slide == null) {
        ptr.press(i, arena, pointer(at, 1));
        arm(i, ahead_ms);
    } else {
        i.point = at;
        i.down = true;
    }
    if (i.down) if (i.hit(at)) |h| ptr.seize(i, h);
    return false;
}

fn move(i: *Interact, arena: Allocator, id: u32, at: [2]f32, now_ns: u64) bool {
    const s = &i.touch;
    const c = slot(s, id) orelse return false;
    const last = c.at;
    c.at = at;
    if (!first(s, id)) return false;
    switch (s.mode) {
        .tap, .caught => return claim(i, arena, c.*, now_ns),
        .scroll => return pan(i, last, at, now_ns),
        .drag => ptr.motion(i, arena, pointer(at, 1)),
        .pull => pullSheet(i, c.*, last, now_ns),
        .idle, .spent => {},
    }
    return false;
}

fn claim(i: *Interact, arena: Allocator, c: Contact, now_ns: u64) bool {
    const s = &i.touch;
    const d: [2]f32 = .{ c.at[0] - c.start[0], c.at[1] - c.start[1] };
    const axis = gesture.lock(d) orelse return false;
    disarm(i);
    s.axis = @intFromEnum(axis);
    const slides = s.mode == .tap and s.slide == s.axis;
    if (slides) {
        ptr.cancel(i);
        ptr.press(i, arena, pointer(c.start, 1));
    } else if (s.axis == 1 and d[1] > 0) {
        if (sheetOf(i, c.start)) |sh| {
            grabSheet(i, sh, c, now_ns);
            return false;
        }
    }
    const h = (if (slides) null else scroller(i, c.start, s.axis)) orelse {
        if (s.mode == .caught) {
            s.mode = .spent;
            return fling(i, now_ns);
        }
        s.mode = .drag;
        ptr.motion(i, arena, pointer(c.at, 1));
        return false;
    };
    if (s.mode == .tap) ptr.cancel(i);
    s.mode = .scroll;
    const sc = i.scenes[h.s];
    i.assign(&s.from, sc.id, sc.list[h.n].id);
    return pan(i, c.start, c.at, now_ns);
}

fn pan(i: *Interact, from: [2]f32, to: [2]f32, now_ns: u64) bool {
    const s = &i.touch;
    const h = i.findRef(s.from) orelse return false;
    var delta: [2]f32 = .{ 0, 0 };
    delta[s.axis] = from[s.axis] - to[s.axis];
    const gap = now_ns -| s.moved_ns;
    i.gap_ns = gap;
    if (gap > 0) {
        const v = delta[s.axis] * std.time.ns_per_ms / @as(f32, @floatFromInt(gap));
        s.speed = if (s.speed == 0) v else (v + s.speed) / 2;
    }
    s.moved_ns = now_ns;
    return ptr.scrollFrom(i, h, delta, null);
}

fn up(i: *Interact, arena: Allocator, id: u32, end: [2]f32, now_ns: u64) bool {
    const s = &i.touch;
    const c = remove(s, id) orelse return false;
    if (!first(s, id)) return false;
    disarm(i);
    const mode = s.mode;
    s.primary = null;
    s.mode = .idle;
    defer i.assign(&s.from, 0, null);
    switch (mode) {
        .tap, .drag => {
            if (mode == .tap and s.slide != null) ptr.press(i, arena, pointer(c.start, 1));
            ptr.release(i, arena, pointer(c.at, 1));
            i.setHover(null);
        },
        .scroll => {
            i.redraw();
            return fling(i, now_ns);
        },
        .caught => return fling(i, now_ns),
        .pull => dropSheet(i, arena, c, end, now_ns),
        .idle, .spent => {},
    }
    return false;
}

fn sheetOf(i: *Interact, at: [2]f32) ?Hit {
    if (i.layout.touch.popups != .sheet) return null;
    if (scroller(i, at, 1)) |h| {
        const sc = i.scenes[h.s];
        const e = i.layout.find(sc.id, sc.list[h.n].id) orelse return null;
        if (e.scroll[1] > 0) return null;
    }
    var h = i.hit(at) orelse return null;
    const list = i.scenes[h.s].list;
    const bare = ptr.openPopup(i) == null;
    var found: ?u32 = null;
    while (true) : (h.n = list[h.n].parent) {
        if (list[h.n].widget == .popup) found = h.n;
        const pulls = list[h.n].style.drag_close or (h.n == 0 and i.scenes[h.s].boxes[0].sheet);
        if (bare and found == null and pulls) found = h.n;
        if (list[h.n].parent == types.none) break;
    }
    return .{ .s = h.s, .n = found orelse return null };
}

fn grabSheet(i: *Interact, h: Hit, c: Contact, now_ns: u64) void {
    const s = &i.touch;
    if (s.mode == .tap) ptr.cancel(i);
    s.mode = .pull;
    const sc = i.scenes[h.s];
    i.assign(&s.from, sc.id, sc.list[h.n].id);
    s.sheet.open(sc.boxes[h.n].rect.h);
    pullSheet(i, c, c.start, now_ns);
}

fn moveSheet(i: *Interact, rest_ms: ?f32) void {
    const h = i.findRef(i.touch.from) orelse return;
    ptr.nudge(i, h, .{ 0, i.touch.sheet.shift }, rest_ms);
}

fn pullSheet(i: *Interact, c: Contact, last: [2]f32, now_ns: u64) void {
    const s = &i.touch;
    const gap = @as(f32, @floatFromInt(now_ns -| s.moved_ns)) / std.time.ns_per_ms;
    s.speed = (s.speed * blend_ms + c.at[1] - last[1]) / (gap + blend_ms);
    s.moved_ns = now_ns;
    s.sheet.drag(c.at[1] - c.start[1]);
    moveSheet(i, null);
}

fn dropSheet(i: *Interact, arena: Allocator, c: *const Contact, end: [2]f32, now_ns: u64) void {
    const s = &i.touch;
    pullSheet(i, .{ .id = c.id, .start = c.start, .at = end }, c.at, now_ns);
    const pulled = s.sheet;
    const closes = s.sheet.release(end[1] - c.start[1], s.speed, pulled.height / 2);
    const h = i.findRef(s.from) orelse return;
    ptr.nudge(i, h, .{ 0, pulled.shift }, if (closes) leave_ms else 0);
    if (!closes) return;
    const sc = i.scenes[h.s];
    const root_sheet = h.n == 0 and sc.boxes[0].sheet and !sc.list[0].style.drag_close;
    if (root_sheet and sc.list[0].widget != .popup) {
        const esc: window.Key = .{
            .sym = kbd.escape,
            .code = 0,
            .text = "",
            .down = true,
            .repeated = false,
            .modifiers = .{},
        };
        _ = i.sink.key(i.sink.context, esc);
    } else if (shutOf(i, h)) |shut| _ = kbd.press(i, arena, shut);
}

fn shutOf(i: *const Interact, h: Hit) ?Hit {
    const list = i.scenes[h.s].list;
    if (list[h.n].widget == .popup) return h;
    for (h.n + 1..list[h.n].end) |n| {
        const kid: Hit = .{ .s = h.s, .n = @intCast(n) };
        if (i.interactive(kid, .press)) return kid;
    }
    return null;
}

fn fling(i: *Interact, now_ns: u64) bool {
    const s = &i.touch;
    const h = i.findRef(s.from) orelse return false;
    if (now_ns -| s.moved_ns > still_ns) s.speed = 0;
    if (s.speed == 0 and !flow.flows(&i.scenes[h.s].list[h.n])) return false;
    var delta: [2]f32 = .{ 0, 0 };
    delta[s.axis] = s.speed * reach_ms;
    const moved = ptr.scrollFrom(i, h, delta, .{ 0, 0 });
    if (moved and !i.layout.reduced) i.glided_ns = i.input_ns;
    return moved;
}

fn cancel(i: *Interact) bool {
    const s = &i.touch;
    disarm(i);
    switch (s.mode) {
        .tap, .drag => ptr.cancel(i),
        .pull => {
            moveSheet(i, 0);
            s.sheet.close();
        },
        .caught, .scroll => {
            s.speed = 0;
            _ = fling(i, s.moved_ns);
        },
        .idle, .spent => {},
    }
    i.assign(&s.from, 0, null);
    const timer = s.timer;
    s.* = .{ .timer = timer };
    return false;
}

fn scroller(i: *const Interact, at: [2]f32, axis: u1) ?Hit {
    var h = i.hit(at) orelse return null;
    while (true) {
        const node = &i.scenes[h.s].list[h.n];
        const rolls = node.style.scroll_y or (h.n == 0 and i.scenes[h.s].boxes[0].sheet);
        const scrolls = if (axis == 0) node.style.scroll_x else rolls;
        if (scrolls) return h;
        if (node.parent == types.none or node.widget == .popup) return null;
        h.n = node.parent;
    }
}

fn stop(i: *Interact, from: Hit) bool {
    const now_ns = units.clock(.MONOTONIC) +| i.layout.lead_ns;
    const now = @as(f64, @floatFromInt(now_ns)) / 1e6;
    var h = from;
    var stopped = false;
    while (true) {
        const sc = i.scenes[h.s];
        const node = &sc.list[h.n];
        if (node.style.scroll_x or node.style.scroll_y or (h.n == 0 and sc.boxes[0].sheet)) {
            if (i.layout.find(sc.id, node.id)) |e| {
                if (e.glide[0].active or e.glide[1].active) {
                    layout.current(e, now);
                    i.layout.scrollTo(sc.id, node.id, e.scroll, now_ns);
                    i.assign(&i.touch.from, sc.id, node.id);
                    stopped = true;
                }
            }
        }
        if (node.parent == types.none or node.widget == .popup) break;
        h.n = node.parent;
    }
    if (stopped) i.follow();
    return stopped;
}

fn arm(i: *Interact, ms: u64) void {
    const timer = i.touch.timer orelse (i.win.events.addTimer(.init(i, hold)) catch return);
    i.touch.timer = timer;
    i.win.events.arm(timer, ms);
}

fn disarm(i: *Interact) void {
    if (i.touch.timer) |timer| i.win.events.disarm(timer);
}

fn hold(i: *Interact) void {
    const s = &i.touch;
    if (s.mode != .tap) return;
    const c = slot(s, s.primary orelse return) orelse return;
    var state = std.heap.ArenaAllocator.init(i.gpa);
    defer state.deinit();
    const now_ns = units.clock(.MONOTONIC);
    const held_ms = (now_ns -| s.moved_ns) / std.time.ns_per_ms;
    if (held_ms < hold_ms) {
        if (i.findRef(i.press)) |h| if (!i.interactive(h, .hover)) {
            i.send(state.allocator(), h.s, h.n, .hover, .{});
        };
        return arm(i, hold_ms - held_ms);
    }
    ptr.cancel(i);
    s.mode = .spent;
    i.input_ns = now_ns;
    i.win.draw_now = true;
    ptr.press(i, state.allocator(), pointer(c.at, 3));
}

const fixtures = @import("../fixtures.zig");

const Rig = struct {
    events: loop.Loop,
    win: window.Window,
    l: layout.Layout,
    painter: @import("../paint/paint.zig").Painter,
    probe: kbd.Probe,
    list: [2]root.Node,
    boxes: [2]root.Box,
    scenes: [1]root.Scene,
    state: std.heap.ArenaAllocator,
    i: *Interact,

    const scrolling: types.Style = .{ .scroll_y = true };

    fn open(r: *Rig) !void {
        const gpa = std.testing.allocator;
        r.events = try .init(gpa, .{});
        r.win = try fixtures.idleWindow(&r.events);
        r.l = .{ .gpa = gpa, .texts = undefined };
        try r.l.scenes.put(gpa, 1, .{});
        const map = &r.l.scenes.getPtr(1).?.map;
        const seed: layout.Entry = .{ .limit = .{ 0, 200 }, .view = .{ 100, 100 } };
        try map.put(gpa, std.hash.Wyhash.hash(0, "list"), seed);
        r.probe = .{};
        r.list = .{ fixtures.node("list", .container, &scrolling), fixtures.button("row") };
        r.list[0].end = 2;
        r.list[1].parent = 0;
        r.list[1].end = 2;
        r.boxes = .{ fixtures.box(0, 0, 100, 100, 0), fixtures.box(0, 0, 100, 40, 1) };
        r.scenes = .{.{ .id = 1, .list = &r.list, .boxes = &r.boxes }};
        r.state = .init(gpa);
        const a = r.state.allocator();
        const canvas = try fixtures.canvas(a, .{ .width = 100, .height = 100, .scale = 1 });
        r.painter = .{
            .gpa = a,
            .canvas = canvas,
            .scene = canvas.scene(0),
            .arena = .init(a),
            .trace = false,
        };
        const sink: root.Sink = .{
            .context = &r.probe,
            .outcome = kbd.Probe.outcome,
            .key = kbd.Probe.taken,
            .picture = kbd.Probe.picture,
        };
        r.i = try Interact.open(gpa, &r.win, &r.painter, undefined, &r.l, sink);
        r.i.scenes = &r.scenes;
    }

    fn close(r: *Rig) void {
        r.i.close();
        r.state.deinit();
        inline for (.{ &r.l.hover, &r.l.host, &r.l.focus }) |m| r.l.gpa.free(m.id);
        var it = r.l.scenes.valueIterator();
        while (it.next()) |sc| sc.map.deinit(r.l.gpa);
        r.l.scenes.deinit(r.l.gpa);
        r.l.motions.deinit(r.l.gpa);
        r.events.deinit();
    }

    fn touch(r: *Rig, id: u32, phase: window.TouchPhase, at: [2]f32, ms: u64) bool {
        const t: window.Touch = .{ .id = id, .phase = phase, .x = at[0], .y = at[1] };
        return event(r.i, r.state.allocator(), t, ms * std.time.ns_per_ms);
    }

    fn entry(r: *Rig) *layout.Entry {
        return r.l.find(1, "list").?;
    }

    fn drawn(r: *Rig, after_ms: u64) f32 {
        const now_ns = units.clock(.MONOTONIC) + after_ms * std.time.ns_per_ms;
        _ = r.painter.scene.advance(now_ns);
        return r.painter.scene.now.nodes.items[0].delta[5];
    }
};

test "a touch inside the slop presses, past the slop it scrolls one axis and flings to its end" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    _ = r.touch(1, .down, .{ 50, 30 }, 0);
    _ = r.touch(1, .move, .{ 55, 24 }, 5);
    try std.testing.expectEqual(Mode.tap, r.i.touch.mode);
    try std.testing.expectEqualStrings("row", r.i.press.?.id);
    _ = r.touch(1, .up, .{ 55, 24 }, 10);
    try std.testing.expectEqualStrings("row", r.probe.sent);
    try std.testing.expect(r.i.hover == null and r.i.touch.count == 0);
    r.probe.sent = "";
    r.i.clicked_ms = 0;
    _ = r.touch(2, .down, .{ 50, 30 }, 100);
    try std.testing.expect(r.touch(2, .move, .{ 56, 10 }, 120));
    try std.testing.expectEqual(Mode.scroll, r.i.touch.mode);
    try std.testing.expect(r.i.press == null and !r.i.down);
    try std.testing.expectEqual(20, r.entry().scroll[1]);
    _ = r.touch(2, .move, .{ 90, 0 }, 130);
    try std.testing.expectEqual(0, r.entry().scroll[0]);
    try std.testing.expectEqual(30, r.entry().scroll[1]);
    try std.testing.expectEqual(10 * std.time.ns_per_ms, r.i.gap_ns);
    r.i.input_ns = 7;
    try std.testing.expect(r.touch(2, .up, .{ 90, 0 }, 140));
    try std.testing.expectEqual(7, r.i.glided_ns);
    const e = r.entry();
    try std.testing.expect(e.glide[1].active and !e.glide[0].active);
    try std.testing.expectApproxEqAbs(30 + reach_ms, @as(f32, @floatCast(e.glide[1].to)), 0.01);
    const end = @as(f64, @floatFromInt(units.clock(.MONOTONIC))) / 1e6 + 1000;
    layout.current(e, end);
    try std.testing.expect(!e.glide[1].active);
    try std.testing.expectApproxEqAbs(30 + reach_ms, e.scroll[1], 0.01);
    try std.testing.expectEqualStrings("", r.probe.sent);
}

test "a sheet drag moves the drawn sheet with no layout, past half its height it presses once" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    r.list[0].widget = fixtures.popup(true);
    r.l.touch.popups = .sheet;
    try std.testing.expect(r.painter.begin(&.{}));
    r.painter.group(layout.tagOf(1, "list", 0), null, 0, .{ 1, 0, 0, 1, 0, 0 }, null);
    r.painter.fill(r.boxes[0].rect, @splat(0), .{ 0, 0, 0, 1 });
    r.painter.restore();
    r.painter.scene.end();
    _ = r.touch(1, .down, .{ 50, 20 }, 0);
    _ = r.touch(1, .move, .{ 50, 40 }, 200);
    try std.testing.expectEqual(Mode.pull, r.i.touch.mode);
    r.i.stale, r.i.arrival = .{ false, false };
    _ = r.touch(1, .move, .{ 50, 50 }, 300);
    try std.testing.expectEqual(30, r.drawn(0));
    _ = r.touch(1, .up, .{ 50, 50 }, 2000);
    try std.testing.expect(!r.i.stale and !r.i.arrival and r.i.touch.sheet.is_open);
    try std.testing.expectEqual(0, r.drawn(1000));
    try std.testing.expectEqualStrings("", r.probe.sent);
    _ = r.touch(2, .down, .{ 50, 20 }, 3000);
    _ = r.touch(2, .move, .{ 50, 90 }, 3300);
    _ = r.touch(2, .up, .{ 50, 90 }, 3400);
    try std.testing.expectEqualStrings("list", r.probe.sent);
    try std.testing.expect(!r.i.touch.sheet.is_open);
    try std.testing.expectEqual(70, r.drawn(0));
    try std.testing.expectEqual(0, r.drawn(1000));
    r.probe.sent = "";
    _ = r.touch(2, .up, .{ 50, 90 }, 3500);
    try std.testing.expectEqualStrings("", r.probe.sent);
}

test "a sheet release reads the release point and a speed over time" {
    const Step = struct { y: f32, ms: u64 };
    const Case = struct { steps: []const Step, closes: bool };
    const cases = [_]Case{
        .{ .closes = false, .steps = &.{
            .{ .y = 30, .ms = 100 }, .{ .y = 40, .ms = 200 }, .{ .y = 45, .ms = 300 },
            .{ .y = 50, .ms = 301 }, .{ .y = 50, .ms = 320 },
        } },
        .{ .closes = true, .steps = &.{ .{ .y = 40, .ms = 40 }, .{ .y = 95, .ms = 100 } } },
        .{ .closes = true, .steps = &.{
            .{ .y = 30, .ms = 10 }, .{ .y = 40, .ms = 20 }, .{ .y = 55, .ms = 30 },
        } },
    };
    for (cases) |case| {
        var r: Rig = undefined;
        try r.open();
        defer r.close();
        r.list[0].widget = fixtures.popup(true);
        r.l.touch.popups = .sheet;
        _ = r.touch(1, .down, .{ 50, 20 }, 0);
        const moves = case.steps[0 .. case.steps.len - 1];
        for (moves) |step| _ = r.touch(1, .move, .{ 50, step.y }, step.ms);
        try std.testing.expectEqual(Mode.pull, r.i.touch.mode);
        const end = case.steps[case.steps.len - 1];
        _ = r.touch(1, .up, .{ 50, end.y }, end.ms);
        try std.testing.expectEqualStrings(if (case.closes) "list" else "", r.probe.sent);
        try std.testing.expectEqual(!case.closes, r.i.touch.sheet.is_open);
    }
}

test "a drag down from the bare top of a root sheet sends Escape once" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    var stub: ptr.Stub = .{ .rules = &.{} };
    r.scenes[0].handler = stub.handler();
    r.list[0].style = &fixtures.plain;
    r.boxes[0].sheet = true;
    r.l.touch.popups = .sheet;
    try std.testing.expectEqual(0, r.i.hit(.{ 50, 60 }).?.n);
    _ = r.touch(1, .down, .{ 50, 60 }, 0);
    _ = r.touch(1, .move, .{ 50, 120 }, 300);
    try std.testing.expectEqual(Mode.pull, r.i.touch.mode);
    _ = r.touch(1, .up, .{ 50, 120 }, 2000);
    try std.testing.expect(!r.i.touch.sheet.is_open);
    try std.testing.expectEqual(1, r.probe.seen);
    try std.testing.expectEqual(kbd.escape, r.probe.last);
}

test "a drag down on a drag-close surface presses its close control only in the touch layout" {
    for ([_]bool{ true, false }) |phone| {
        var r: Rig = undefined;
        try r.open();
        defer r.close();
        const surface: types.Style = .{ .scroll_y = true, .drag_close = true };
        r.list[0].style = &surface;
        if (phone) r.l.touch.popups = .sheet;
        _ = r.touch(1, .down, .{ 50, 20 }, 0);
        _ = r.touch(1, .move, .{ 50, 90 }, 300);
        try std.testing.expectEqual(if (phone) Mode.pull else Mode.scroll, r.i.touch.mode);
        _ = r.touch(1, .up, .{ 50, 90 }, 400);
        try std.testing.expectEqualStrings(if (phone) "row" else "", r.probe.sent);
    }
}

test "a touch on a moving list stops it and presses nothing" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    _ = r.touch(1, .down, .{ 50, 30 }, 0);
    _ = r.touch(1, .move, .{ 50, 10 }, 20);
    _ = r.touch(1, .up, .{ 50, 0 }, 30);
    try std.testing.expect(r.entry().glide[1].active);
    const end: f32 = @floatCast(r.entry().glide[1].to);
    r.l.lead_ns = std.time.ns_per_hour;
    _ = r.touch(1, .down, .{ 50, 30 }, 40);
    try std.testing.expectEqual(Mode.caught, r.i.touch.mode);
    try std.testing.expectApproxEqAbs(end, r.entry().scroll[1], 1);
    try std.testing.expect(!r.entry().glide[1].active and r.i.press == null);
    _ = r.touch(1, .up, .{ 50, 30 }, 50);
    try std.testing.expectEqualStrings("", r.probe.sent);
}

test "a Cover Flow row stops on a cell, and a tap beside the middle turns to that cover" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = undefined,
        .scale = 1,
        .trace = false,
    };
    r.i.painter = &painter;
    const row: types.Style = .{
        .scroll_x = true,
        .scroll_follow = .{ .identity = "row", .reach = true, .flow = true },
    };
    r.list[0].style = &row;
    r.boxes[1].rect.w = 50;
    const e = r.entry();
    e.limit, e.scroll = .{ .{ 300, 0 }, .{ 25, 0 } };
    _ = r.touch(1, .down, .{ 80, 30 }, 0);
    try std.testing.expect(r.touch(1, .move, .{ 10, 30 }, 20));
    try std.testing.expect(r.i.arrival and e.scroll[0] == 95);
    try std.testing.expect(r.touch(1, .up, .{ 10, 30 }, 500));
    try std.testing.expect(e.glide[0].active and e.glide[0].to == 75);
    layout.current(e, @as(f64, @floatFromInt(units.clock(.MONOTONIC))) / 1e6 + 10_000);
    try std.testing.expectEqual(75, e.scroll[0]);
    _ = r.touch(2, .down, .{ 80, 30 }, 600);
    _ = r.touch(2, .up, .{ 80, 30 }, 620);
    try std.testing.expectEqual(175, e.glide[0].to);
    try std.testing.expectEqualStrings("", r.probe.sent);
}

test "a long touch sends the secondary action and a cancel drops the press" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    _ = r.touch(1, .down, .{ 50, 20 }, 0);
    try std.testing.expect(r.i.touch.timer != null);
    hold(r.i);
    try std.testing.expectEqual(Mode.spent, r.i.touch.mode);
    try std.testing.expectEqualStrings("row", r.probe.sent);
    try std.testing.expect(r.i.press == null and !r.i.down);
    _ = r.touch(1, .up, .{ 50, 20 }, 600);
    r.probe.sent = "";
    r.i.clicked_ms = 0;
    ptr.motion(r.i, r.state.allocator(), pointer(.{ 50, 20 }, 0));
    _ = r.touch(4, .down, .{ 50, 20 }, 700);
    try std.testing.expect(r.i.down and r.i.hover != null);
    _ = r.touch(4, .cancel, .{ 0, 0 }, 710);
    try std.testing.expect(r.i.press == null and !r.i.down and r.i.hover == null);
    try std.testing.expectEqual(0, r.i.touch.contacts().len);
    hold(r.i);
    _ = r.touch(4, .up, .{ 50, 20 }, 720);
    try std.testing.expectEqualStrings("", r.probe.sent);
}

test "a held touch tells a hover with no action of its own, a scroll stops the timer" {
    const Host = struct {
        fn event(
            _: *anyopaque,
            _: Allocator,
            _: *const root.Node,
            ev: types.Event,
            _: root.Input,
        ) root.Error!root.Outcome {
            return .{ .handled = ev == .hover };
        }
    };
    const rules = [_]ptr.Stub.Rule{
        .{ .id = "row", .event = .press, .act = .call },
        .{ .id = "row", .event = .hover, .act = .set },
    };
    for ([_]usize{ 1, 2 }, [_][]const u8{ "row", "" }) |count, sent| {
        var r: Rig = undefined;
        try r.open();
        defer r.close();
        var stub: ptr.Stub = .{ .rules = rules[0..count] };
        r.scenes[0].handler = stub.handler();
        r.scenes[0].handler.?.event = Host.event;
        const now_ms = units.clock(.MONOTONIC) / std.time.ns_per_ms;
        _ = r.touch(1, .down, .{ 50, 30 }, now_ms);
        const slots = r.events.timers;
        const at = r.i.touch.timer.?.index;
        hold(r.i);
        try std.testing.expectEqual(Mode.tap, r.i.touch.mode);
        try std.testing.expectEqualStrings(sent, r.probe.sent);
        try std.testing.expect(slots[at].timer.?.due != null);
        _ = r.touch(1, .move, .{ 50, 10 }, now_ms + 20);
        try std.testing.expectEqual(Mode.scroll, r.i.touch.mode);
        try std.testing.expect(slots[at].timer.?.due == null);
    }
}

test "a touch on a slider scrolls across it, slides along it and sets it on a tap" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    r.list[0].widget = .{ .gesture = .{ .pointer = true, .swipe = .{ .take = .x } } };
    r.list[1].widget = fixtures.slider();
    const value = &r.list[1].widget.range.value;
    _ = r.touch(1, .down, .{ 50, 30 }, 0);
    try std.testing.expect(r.i.touch.timer == null and r.i.press == null);
    _ = r.touch(1, .move, .{ 50, 10 }, 20);
    try std.testing.expectEqual(Mode.scroll, r.i.touch.mode);
    _ = r.touch(1, .up, .{ 50, 10 }, 500);
    try std.testing.expectEqual(20, r.entry().scroll[1]);
    try std.testing.expectEqual(0, value.*);
    try std.testing.expectEqualStrings("", r.probe.sent);
    _ = r.touch(1, .down, .{ 20, 20 }, 1000);
    _ = r.touch(1, .move, .{ 50, 22 }, 1020);
    try std.testing.expectEqual(Mode.drag, r.i.touch.mode);
    try std.testing.expectApproxEqAbs(0.5, value.*, 0.001);
    try std.testing.expectEqualStrings("row", r.probe.sent);
    _ = r.touch(1, .up, .{ 50, 22 }, 1040);
    _ = r.touch(1, .down, .{ 7, 20 }, 2000);
    try std.testing.expectApproxEqAbs(0.5, value.*, 0.001);
    _ = r.touch(1, .up, .{ 7, 20 }, 2010);
    try std.testing.expectApproxEqAbs(0, value.*, 0.001);
    try std.testing.expectEqual(20, r.entry().scroll[1]);
    try std.testing.expect(r.i.press == null and !r.i.down);
}

test "a second contact is tracked by its identifier and drops the press of the first" {
    var r: Rig = undefined;
    try r.open();
    defer r.close();
    _ = r.touch(7, .down, .{ 50, 20 }, 0);
    _ = r.touch(9, .down, .{ 50, 60 }, 10);
    const held = r.i.touch.contacts();
    try std.testing.expectEqual(2, held.len);
    try std.testing.expectEqual(7, held[0].id);
    try std.testing.expectEqual(9, held[1].id);
    try std.testing.expectEqual(Mode.spent, r.i.touch.mode);
    try std.testing.expect(r.i.press == null);
    _ = r.touch(9, .move, .{ 60, 80 }, 20);
    try std.testing.expectEqual(80, r.i.touch.contacts()[1].at[1]);
    _ = r.touch(7, .up, .{ 50, 20 }, 30);
    try std.testing.expectEqual(1, r.i.touch.contacts().len);
    try std.testing.expectEqual(null, r.i.touch.primary);
    _ = r.touch(9, .up, .{ 60, 80 }, 40);
    try std.testing.expectEqual(0, r.i.touch.contacts().len);
    try std.testing.expectEqualStrings("", r.probe.sent);
}
