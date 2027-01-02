// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const gesture = @import("values").gesture;
const types = @import("../types.zig");
const units = @import("../units.zig");
const fixtures = @import("../fixtures.zig");
const window = @import("../window/window.zig");
const layout = @import("../layout/layout.zig");
const controls = @import("../layout/controls.zig");
const root = @import("interact.zig");
const ptr = @import("pointer.zig");
const kbd = @import("keys.zig");
const tch = @import("touch.zig");

const Interact = root.Interact;
const Stub = ptr.Stub;
const motion = ptr.motion;
const press = ptr.press;
const release = ptr.release;
const rows_ns = ptr.rows_ns;
const scroll = ptr.scroll;

test "no pointer handler reads an old scene after a send that clears the scenes" {
    const P = kbd.Probe;
    const Clear = struct {
        i: *Interact,
        sent: [3][]const u8 = .{ "", "", "" },
        count: u32 = 0,

        fn outcome(context: *anyopaque, _: u32, n: *const root.Node, _: root.Outcome) void {
            const clear: *@This() = @ptrCast(@alignCast(context));
            clear.sent[clear.count] = n.id;
            clear.count += 1;
            clear.i.scenes = clear.i.scenes[0..0];
        }
    };
    const art: types.Widget = .{
        .image = .{ .url = "", .alt = "", .flip_y = false, .opacity = 1 },
    };
    const dragged: types.DragDrop = .{ .group = "g", .source = true, .target = null };
    const source: types.Style = .{ .drag_drop = dragged };
    var list = [_]root.Node{
        fixtures.node("menu", fixtures.popup(true), &fixtures.plain),
        fixtures.node("add/row", .container, &fixtures.plain),
        fixtures.node("add", art, &fixtures.plain),
        fixtures.node("add-menu", fixtures.popup(true), &fixtures.plain),
        fixtures.node("add-menu/list", art, &fixtures.plain),
        fixtures.node("go", art, &fixtures.plain),
        fixtures.node("drag", .container, &source),
    };
    const none = types.none;
    const parents = [_]u32{ none, 0, 1, 1, 3, none, none };
    const ends = [_]u32{ 5, 5, 3, 5, 5, 1, 2 };
    for (&list, parents, ends) |*node, up, end| {
        node.parent = up;
        node.end = end;
    }
    const menu_layer = 100000;
    const boxes = [_]root.Box{
        fixtures.box(10, 30, 40, 40, menu_layer),
        fixtures.box(10, 30, 40, 10, menu_layer),
        fixtures.box(10, 30, 40, 10, menu_layer),
        fixtures.box(55, 30, 40, 40, 2 * menu_layer),
        fixtures.box(55, 30, 40, 10, 2 * menu_layer),
        fixtures.box(0, 0, 100, 20, 0),
        fixtures.box(0, 50, 100, 20, 0),
    };
    const scenes = [_]root.Scene{
        .{ .id = 1, .list = list[0..5], .boxes = boxes[0..5] },
        .{ .id = 2, .list = list[5..], .boxes = boxes[5..] },
    };
    const gpa = std.testing.allocator;
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Layout = @import("../layout/layout.zig").Layout;
    var l: Layout = .{ .gpa = gpa, .texts = undefined };
    const i = try Interact.open(gpa, &win, undefined, undefined, &l, undefined);
    defer i.close();
    var clear: Clear = .{ .i = i };
    i.sink = .{ .context = &clear, .outcome = Clear.outcome, .key = P.taken, .picture = P.picture };
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const item: window.Pointer = .{ .x = 60, .y = 35, .button = 1 };
    i.scenes = &scenes;
    press(i, arena, item);
    release(i, arena, item);
    try std.testing.expect(clear.count == 1 and i.press == null);
    i.scenes = &scenes;
    press(i, arena, .{ .x = 5, .y = 5, .button = 3 });
    try std.testing.expectEqual(2, clear.count);
    try std.testing.expect(Interact.is(i.released, 1, "menu"));
    i.scenes = scenes[1..];
    press(i, arena, .{ .x = 5, .y = 55, .button = 1 });
    motion(i, arena, .{ .x = 50, .y = 90, .button = 1 });
    const sent = [_][]const u8{ "add-menu/list", "menu", "drag" };
    for (sent, clear.sent) |want, got| try std.testing.expectEqualStrings(want, got);
}

test "a pointer runs hover actions on entry only; a press on an activate row marks it pressed" {
    const gpa = std.testing.allocator;
    const rules = [_]Stub.Rule{
        .{ .id = "add", .event = .press, .act = .toggle },
        .{ .id = "add", .event = .hover, .act = .set },
        .{ .id = "next", .event = .press, .act = .toggle },
        .{ .id = "row", .event = .activate, .act = .toggle },
        .{ .id = "row", .event = .down, .act = .call },
    };
    var v: Stub = .{ .rules = &rules };
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const pointer: types.Widget = .{ .gesture = .{ .pointer = true } };
    var list = [_]root.Node{
        fixtures.node("menu", .container, &fixtures.plain),
        fixtures.button("next"),
        fixtures.button("add"),
        fixtures.node("row", pointer, &fixtures.plain),
    };
    const parents = [_]u32{ types.none, 0, 0, 0 };
    const ends = [_]u32{ 4, 2, 3, 4 };
    for (&list, parents, ends) |*n, up, end| {
        n.parent = up;
        n.end = end;
    }
    const boxes = [_]root.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 100, 20, 0),
        fixtures.box(0, 30, 100, 20, 0),
        fixtures.box(0, 60, 100, 20, 0),
    };
    const scene: root.Scene = .{ .id = 1, .handler = v.handler(), .list = &list, .boxes = &boxes };
    const scenes = [_]root.Scene{scene};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: @import("../layout/layout.zig").Layout = .{ .gpa = gpa, .texts = undefined };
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
    try std.testing.expect(!v.flag);
    motion(i, arena, .{ .x = 50, .y = 35 });
    try std.testing.expect(v.flag);
    press(i, arena, .{ .x = 50, .y = 35, .button = 1 });
    release(i, arena, .{ .x = 50, .y = 35, .button = 1 });
    try std.testing.expect(!v.flag);
    motion(i, arena, .{ .x = 60, .y = 40 });
    try std.testing.expect(!v.flag);
    motion(i, arena, .{ .x = 50, .y = 5 });
    try std.testing.expect(!v.flag);
    try std.testing.expectEqualStrings("add", probe.sent);
    motion(i, arena, .{ .x = 50, .y = 35 });
    try std.testing.expect(v.flag);
    i.stale = false;
    _ = i.takeArrival();
    press(i, arena, .{ .x = 50, .y = 65, .button = 1 });
    try std.testing.expectEqualStrings("row", i.press.?.id);
    try std.testing.expect(i.takeArrival() and !i.stale);
    release(i, arena, .{ .x = 50, .y = 65, .button = 1 });
    try std.testing.expect(i.press == null and v.flag);
    for ([_]u8{ 0, 1 }, [_][]const u8{ "row", "" }) |touches, sent| {
        probe.sent = "";
        i.clicked_ms = 0;
        i.touch.count = touches;
        press(i, arena, .{ .x = 50, .y = 65, .button = 1 });
        try std.testing.expectEqualStrings(sent, probe.sent);
    }
}

test "a press and a release ask for a frame at once and keep the look while an answer is due" {
    const gpa = std.testing.allocator;
    var rules = [_]Stub.Rule{.{ .id = "go", .event = .press, .act = .call }};
    var v: Stub = .{ .rules = &rules };
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    var list = [_]root.Node{fixtures.button("go")};
    const boxes = [_]root.Box{fixtures.box(0, 0, 100, 20, 0)};
    const scene: root.Scene = .{ .id = 1, .handler = v.handler(), .list = &list, .boxes = &boxes };
    const scenes = [_]root.Scene{scene};
    var events: loop.Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: @import("../layout/layout.zig").Layout = .{ .gpa = gpa, .texts = undefined };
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
    const at: window.Pointer = .{ .x = 50, .y = 10, .button = 1 };
    for ([_]Stub.Act{ .call, .both, .call }) |act| {
        rules[0].act = act;
        i.event(arena, .{ .press = at });
        try std.testing.expect(!i.waiting and win.frame_wanted and i.takeArrival());
        try std.testing.expect(i.heldUntil() != null);
        try std.testing.expect(i.stateOf(1, "go").pressed);
        win.frame_wanted = false;
        i.event(arena, .{ .release = at });
        try std.testing.expectEqualStrings("go", probe.sent);
        try std.testing.expect(i.waiting and Interact.is(i.released, 1, "go"));
        try std.testing.expect(i.heldUntil() != null);
        try std.testing.expect(win.frame_wanted and i.takeArrival());
        try std.testing.expect(i.stateOf(1, "go").pressed);
        win.frame_wanted = false;
    }
    i.event(arena, .{ .press = .{ .x = 50, .y = 60, .button = 1 } });
    try std.testing.expect(!i.waiting and i.released == null and !i.stateOf(1, "go").pressed);
    rules[0].act, list[0].active = .{ .both, true };
    i.event(arena, .{ .press = at });
    i.event(arena, .{ .release = at });
    try std.testing.expect(!i.waiting and i.stale and win.frame_wanted and i.heldUntil() == null);
}

test "a grid scroll that moves the rows under a hovered tile leaves no tile hovered" {
    const Layout = @import("../layout/layout.zig").Layout;
    const scrolling: types.Style = .{ .scroll_y = true };
    var list = [_]root.Node{
        fixtures.node("people-tiles", .container, &scrolling),
        fixtures.button("tiles-card@a"),
        fixtures.button("tiles-card@b"),
    };
    const ends = [_]u32{ 3, 2, 3 };
    const ups = [_]u32{ types.none, 0, 0 };
    for (&list, ends, ups) |*n, end, up| {
        n.end = end;
        n.parent = up;
    }
    const boxes = [_]root.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 100, 40, 0),
        fixtures.box(0, 50, 100, 40, 0),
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
        l.gpa.free(l.hover.id);
        l.gpa.free(l.host.id);
    }
    try l.scenes.put(l.gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    const key = std.hash.Wyhash.hash(0, "people-tiles");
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
    defer i.assign(&i.hover, 0, null);
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    motion(&i, state.allocator(), .{ .x = 50, .y = 20 });
    try std.testing.expectEqualStrings("tiles-card@a", l.hover.id);
    const wheel: window.Scroll = .{
        .x = 50,
        .y = 20,
        .dx = 0,
        .dy = 50,
        .lines = .{ 0, 0 },
        .wheel = false,
        .modifiers = .{},
    };
    try std.testing.expect(scroll(&i, state.allocator(), wheel));
    try std.testing.expectEqual(50, map.get(key).?.scroll[1]);
    try std.testing.expect(i.hover == null);
    try std.testing.expectEqualStrings("", l.hover.id);
}

test "a press on a thumb that slid on the GPU holds the list, a drag moves the thumb 1:1" {
    const gpa = std.testing.allocator;
    const Painter = @import("../paint/paint.zig").Painter;
    const Drawn = @typeInfo(@FieldType(Painter, "scene")).pointer.child;
    const outer: types.Style = .{ .scroll_y = true, .hide_scroll_bar = true };
    const both: types.Style = .{ .scroll_x = true, .scroll_y = true };
    var list = [_]root.Node{
        fixtures.node("page", .container, &outer),
        fixtures.node("list", .container, &both),
    };
    list[0].end = 2;
    list[1].end = 2;
    list[1].parent = 0;
    var boxes = [_]root.Box{ fixtures.box(0, 0, 100, 100, 0), fixtures.box(0, 0, 100, 100, 0) };
    boxes[1].frame = 0;
    boxes[1].content = .{ 400, 400 };
    boxes[1].scroll = .{ 40, 50 };
    const frames = [_]layout.Frame{
        .{ .tag = 5, .parent = types.none, .node = 0, .scroll = true },
        .{ .tag = 7, .parent = 0, .node = 1, .scroll = true },
    };
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes, .frames = &frames }};
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(gpa);
        l.motions.deinit(gpa);
    }
    try l.scenes.put(gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    try map.put(gpa, std.hash.Wyhash.hash(0, "page"), .{ .scroll = .{ 0, 10 } });
    const pace = controls.barSpan(&list[1], &boxes[1], 1).?[1];
    try map.put(gpa, std.hash.Wyhash.hash(0, "list"), .{
        .view = .{ 100, 100 },
        .limit = .{ 300, 300 },
        .base = .{ 40, 50 },
        .scroll = .{ 40, 50 },
        .reach = .{ .{ 0, 200 }, .{ 0, 200 } },
        .pace = .{ pace, pace },
        .tags = .{ 7, 8 },
    });
    var events: loop.Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var drawn: Drawn = .init(gpa, undefined, 0);
    defer drawn.deinit();
    var painter: Painter = .{
        .gpa = gpa,
        .canvas = undefined,
        .scene = &drawn,
        .arena = .init(gpa),
        .trace = false,
    };
    defer painter.arena.deinit();
    var i = fixtures.interact(gpa, .{
        .win = &win,
        .painter = &painter,
        .layout = &l,
        .scenes = &scenes,
    });
    defer i.assign(&i.press, 0, null);
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    try std.testing.expect(scroll(&i, arena, .{
        .x = 50,
        .y = 20,
        .dx = 40,
        .dy = 20,
        .lines = .{ 0, 0 },
        .wheel = false,
        .modifiers = .{},
    }));
    const e = l.find(1, "list").?;
    const rest = controls.barThumb(&list[1], &boxes[1], 1).?;
    const top = rest.y - 10 - l.drift(1, frames[1], &list[1], 0)[1] * pace;
    const centre = top + rest.h / 2;
    const edge = top + rest.h - 1;
    for ([_]f32{ centre, edge }) |y| {
        press(&i, arena, .{ .x = 98, .y = y, .button = 1 });
        try std.testing.expect(i.used and Interact.is(i.press, 1, "list"));
        try std.testing.expectEqual([2]f32{ 80, 70 }, e.scroll);
        i.arrival, win.frame_wanted = .{ false, false };
        release(&i, arena, .{ .x = 98, .y = y, .button = 1 });
        try std.testing.expectEqual([2]f32{ 80, 70 }, e.scroll);
        try std.testing.expect(!i.arrival and win.frame_wanted);
    }
    i.waited_ns = rows_ns;
    press(&i, arena, .{ .x = 98, .y = centre, .button = 1 });
    try std.testing.expectEqual(0, i.waited_ns);
    for ([_]f32{ 1, 19, -10 }) |by| {
        motion(&i, arena, .{ .x = 98, .y = centre + by, .button = 1 });
        const now = rest.y - 10 - l.drift(1, frames[1], &list[1], 0)[1] * pace;
        try std.testing.expectApproxEqAbs(top + by, now, 0.001);
        try std.testing.expectEqual(80, e.scroll[0]);
    }
    boxes[1].content = .{ 700, 700 };
    e.limit = .{ 600, 600 };
    i.setScenes(&scenes);
    const grown = controls.barThumb(&list[1], &boxes[1], 1).?;
    const span = controls.barSpan(&list[1], &boxes[1], 1).?;
    const slid = l.drift(1, frames[1], &list[1], 0)[1] * span[1];
    try std.testing.expectApproxEqAbs(centre - 10, grown.y - 10 - slid + grown.h / 2, 0.1);
    release(&i, arena, .{ .x = 98, .y = centre - 10, .button = 1 });
    try std.testing.expectEqual([2]f32{ 40, 50 }, boxes[1].scroll);
    try std.testing.expect(!l.stale and !i.stale);
}

const Pad = struct {
    const rules = [_]Stub.Rule{
        .{ .id = "row", .event = .drag, .act = .call },
        .{ .id = "row", .event = .press, .act = .set },
    };
    const scrolling: types.Style = .{ .scroll_y = true };

    events: loop.Loop,
    win: window.Window,
    l: layout.Layout,
    v: Stub,
    list: [2]root.Node,
    boxes: [2]root.Box,
    scenes: [1]root.Scene,
    state: std.heap.ArenaAllocator,
    i: *Interact,

    fn open(p: *Pad, swipe: gesture.Swipe, tall: f32) !void {
        const gpa = std.testing.allocator;
        p.events = try .init(gpa, .{});
        p.win = try fixtures.idleWindow(&p.events);
        p.l = .{ .gpa = gpa, .texts = undefined };
        p.v = .{ .rules = &rules };
        const row: types.Widget = .{ .gesture = .{ .pointer = true, .swipe = swipe } };
        p.list = .{
            fixtures.node("list", .container, &scrolling),
            fixtures.node("row", row, &fixtures.plain),
        };
        p.list[0].end = 2;
        p.list[1].parent = 0;
        p.list[1].end = 2;
        p.boxes = .{ fixtures.box(0, 0, 300, 200, 0), fixtures.box(0, 0, 300, tall, 0) };
        for (&p.boxes) |*b| b.clip = .{ .x = 0, .y = 0, .w = 300, .h = 200 };
        p.scenes = .{.{ .id = 1, .handler = p.v.handler(), .list = &p.list, .boxes = &p.boxes }};
        p.state = .init(gpa);
        p.i = try Interact.open(gpa, &p.win, undefined, undefined, &p.l, p.v.sink());
        p.i.scenes = &p.scenes;
    }

    fn close(p: *Pad) void {
        p.i.close();
        p.l.gpa.free(p.l.hover.id);
        p.l.gpa.free(p.l.host.id);
        p.events.deinit();
        p.state.deinit();
    }

    fn touch(p: *Pad, phase: window.TouchPhase, at: [2]f32) void {
        const t: window.Touch = .{ .id = 1, .phase = phase, .x = at[0], .y = at[1] };
        _ = tch.event(p.i, p.state.allocator(), t, units.clock(.MONOTONIC));
    }

    fn stroke(p: *Pad, from: [2]f32, to: [2]f32) []const u8 {
        p.v.len = 0;
        p.touch(.down, from);
        if (!std.meta.eql(from, to)) p.touch(.move, to);
        p.i.drag.paced_ms -|= 1000;
        p.touch(.up, to);
        return p.v.last();
    }
};

test "an edge swipe starts only in its zone and commits or cancels by its distance" {
    var p: Pad = undefined;
    try p.open(.{ .take = .x, .distance = 90, .edge = 28 }, 200);
    defer p.close();
    try std.testing.expectEqualStrings("swipe right", p.stroke(.{ 10, 50 }, .{ 120, 52 }));
    try std.testing.expectEqualStrings("end 40 0 0 0", p.stroke(.{ 10, 50 }, .{ 50, 50 }));
    try std.testing.expectEqualStrings("", p.stroke(.{ 100, 50 }, .{ 250, 50 }));
    try std.testing.expect(p.i.drag.gesture == null and p.i.drag.swiping == null);
}

test "a row swipe commits past its distance and a vertical drag stays with the list" {
    var p: Pad = undefined;
    try p.open(.{ .take = .x, .distance = 80 }, 40);
    defer p.close();
    try std.testing.expectEqualStrings("swipe left", p.stroke(.{ 200, 20 }, .{ 100, 30 }));
    try std.testing.expectEqualStrings("end -30 0 0 0", p.stroke(.{ 200, 20 }, .{ 170, 20 }));
    try std.testing.expectEqualStrings("", p.stroke(.{ 200, 20 }, .{ 190, 120 }));
    try std.testing.expect(p.i.drag.gesture == null and p.i.drag.swiping == null);
}

test "a second tap inside the window is a double tap and a late second tap is not" {
    var p: Pad = undefined;
    try p.open(.{ .double_ms = 300 }, 200);
    defer p.close();
    try std.testing.expectEqualStrings("", p.stroke(.{ 50, 50 }, .{ 50, 50 }));
    try std.testing.expectEqualStrings("double", p.stroke(.{ 52, 50 }, .{ 52, 50 }));
    ptr.single(p.i);
    try std.testing.expectEqualStrings("double", p.v.last());
    try std.testing.expectEqualStrings("", p.stroke(.{ 50, 50 }, .{ 50, 50 }));
    p.i.drag.tapped_ms -= 400;
    try std.testing.expectEqualStrings("", p.stroke(.{ 50, 50 }, .{ 50, 50 }));
    ptr.single(p.i);
    try std.testing.expectEqualStrings("tap", p.v.last());
}

test "a node with the follow mark moves with the finger and goes back at the release" {
    var p: Pad = undefined;
    try p.open(.{ .distance = 40, .follow = true }, 200);
    defer p.close();
    defer p.l.motions.deinit(p.l.gpa);
    p.l.stale = true;
    try std.testing.expectEqualStrings("swipe left", p.stroke(.{ 200, 20 }, .{ 150, 30 }));
    const sent = p.l.motions.items;
    try std.testing.expectEqual(2, sent.len);
    for (sent) |m| try std.testing.expectEqual([2]f32{ -50, 0 }, m.from.?);
    try std.testing.expectEqual([2]f32{ -50, 0 }, sent[0].to);
    try std.testing.expectEqual([2]f32{ 0, 0 }, sent[1].to);
}

test "a mouse press in a swipe row holds no swipe and presses on release; a touch waits" {
    var p: Pad = undefined;
    try p.open(.{ .take = .x, .distance = 80 }, 40);
    defer p.close();
    const arena = p.state.allocator();
    press(p.i, arena, .{ .x = 200, .y = 20, .button = 1 });
    try std.testing.expect(p.i.drag.gesture == null);
    motion(p.i, arena, .{ .x = 100, .y = 30, .button = 1 });
    release(p.i, arena, .{ .x = 100, .y = 30, .button = 1 });
    try std.testing.expect(p.v.flag and p.v.len == 0 and p.i.drag.swiping == null);
    p.v.flag = false;
    p.touch(.down, .{ 250, 20 });
    try std.testing.expect(p.i.drag.gesture != null and !p.v.flag);
    p.touch(.up, .{ 250, 20 });
    try std.testing.expect(p.v.flag);
    p.v.flag = false;
    try std.testing.expectEqualStrings("swipe left", p.stroke(.{ 200, 20 }, .{ 100, 30 }));
    try std.testing.expect(!p.v.flag);
}
