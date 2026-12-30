// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const layout = @import("../layout/layout.zig");
const controls = @import("../layout/controls.zig");
const root = @import("interact.zig");
const dmg = @import("damage.zig");
const ptr = @import("pointer.zig");
const Interact = root.Interact;
const Hit = root.Hit;

pub const Bars = struct { tags: [4]u32 = @splat(0), lit: u32 = 0 };

pub fn under(i: *const Interact, h: ?Hit) Bars {
    var out: Bars = .{};
    const on = h orelse return out;
    const sc = i.scenes[on.s];
    var at = on.n;
    var count: usize = 0;
    while (at != types.none and count < out.tags.len) : (at = sc.list[at].parent) {
        if (!dmg.scrolls(&sc.list[at])) continue;
        out.tags[count] = layout.tagOf(sc.id, sc.list[at].id, 2);
        count += 1;
    }
    const held, const axis = ptr.barUnder(i, on) orelse return out;
    out.lit = layout.tagOf(sc.id, sc.list[held.n].id, if (axis == null) 3 else 2);
    return out;
}

pub fn light(i: *Interact, h: ?Hit) ?Hit {
    const now = under(i, h);
    if (!std.meta.eql(now, i.bars) and i.layout.touch.hover) i.repaint();
    i.bars = now;
    return h;
}

pub fn shown(i: *const Interact, scene: u32, node: *const root.Node) ?controls.Bar {
    const e = i.layout.find(scene, node.id) orelse return null;
    const tag = e.tags[1];
    if (tag == 0) return null;
    const shows = if (i.layout.touch.hover)
        node.widget == .popup or std.mem.indexOfScalar(u32, &i.bars.tags, tag) != null
    else
        i.touch.mode == .scroll or e.glide[0].active or e.glide[1].active;
    const theme = &i.painter.theme;
    const ink = if (tag == i.bars.lit) theme.muted else theme.border;
    return .{ .tag = tag, .ink = if (shows) ink else null };
}

const fixtures = @import("../fixtures.zig");

test "the locate button beside its list is a part of the list and lights up under the pointer" {
    const down: types.Style = .{ .scroll_y = true };
    var list = [_]root.Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("page", .container, &down),
    };
    list[0].end, list[1].end, list[1].parent = .{ 2, 2, 0 };
    var boxes = [_]root.Box{ fixtures.box(0, 0, 100, 100, 0), fixtures.box(0, 0, 70, 100, 0) };
    boxes[1].content = .{ 70, 400 };
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var i = fixtures.interact(std.testing.allocator, .{ .scenes = &scenes });
    i.point = .{ 90, 80 };
    try std.testing.expectEqual(0, under(&i, i.hit(i.point)).lit);
    boxes[1].away = true;
    const h = i.hit(i.point).?;
    try std.testing.expectEqual(layout.tagOf(1, "page", 3), under(&i, h).lit);
    const held, const axis = ptr.barUnder(&i, h).?;
    try std.testing.expect(held.n == 1 and axis == null);
    i.point = .{ 90, 50 };
    try std.testing.expectEqual(0, under(&i, i.hit(i.point)).lit);
}

test "a scroll bar shows while the pointer is in its scroll area and lights up under the pointer" {
    const gpa = std.testing.allocator;
    const down: types.Style = .{ .scroll_y = true };
    const across: types.Style = .{ .scroll_x = true };
    var list = [_]root.Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("page", .container, &down),
        fixtures.node("tabs", .container, &across),
        fixtures.node("side", .container, &down),
    };
    for (&list, [_]u32{ types.none, 0, 1, 0 }, [_]u32{ 4, 3, 3, 4 }) |*n, up, end|
        n.parent, n.end = .{ up, end };
    var boxes = [_]root.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 60, 100, 0),
        fixtures.box(0, 0, 60, 20, 0),
        fixtures.box(60, 0, 40, 100, 0),
    };
    for (boxes[1..], [_][2]f32{ .{ 60, 400 }, .{ 200, 20 }, .{ 40, 400 } }) |*b, size|
        b.content = size;
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    defer {
        l.forget(1);
        l.scenes.deinit(gpa);
    }
    try l.scenes.put(gpa, 1, .{});
    for (list[1..]) |n| try l.scenes.getPtr(1).?.map.put(gpa, layout.hash(0, n.id), .{
        .tags = .{ 0, layout.tagOf(1, n.id, 2) },
    });
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = gpa,
        .canvas = undefined,
        .scene = undefined,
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
    for ([_]struct { at: [2]f32, shows: [3]bool, lit: bool = false }{
        .{ .at = .{ 10, 50 }, .shows = .{ true, false, false } },
        .{ .at = .{ 57, 50 }, .shows = .{ true, false, false }, .lit = true },
        .{ .at = .{ 10, 5 }, .shows = .{ true, true, false } },
        .{ .at = .{ 70, 50 }, .shows = .{ false, false, true } },
    }) |case| {
        win.frame_wanted = false;
        i.event(gpa, .{ .motion = .{ .x = case.at[0], .y = case.at[1] } });
        try std.testing.expect(win.frame_wanted);
        for (list[1..], case.shows) |*n, shows|
            try std.testing.expectEqual(shows, shown(&i, 1, n).?.ink != null);
        const ink = if (case.lit) painter.theme.muted else painter.theme.border;
        if (case.shows[0]) try std.testing.expectEqual(ink, shown(&i, 1, &list[1]).?.ink);
    }
    i.event(gpa, .leave);
    for (list[1..]) |*n| try std.testing.expect(shown(&i, 1, n).?.ink == null);
}

test "a scroll bar that comes back is at its place in the first image after the list slid" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 100, .height = 100, .scale = 1 });
    const scene = canvas.scene(0);
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = a,
        .canvas = canvas,
        .scene = scene,
        .arena = .init(a),
        .trace = false,
    };
    const down: types.Style = .{ .scroll_y = true };
    const node = fixtures.node("page", .container, &down);
    var box = fixtures.box(0, 0, 100, 100, 0);
    box.content = .{ 100, 400 };
    const lit: ?@import("../units.zig").Color = painter.theme.border;
    for ([_]@TypeOf(lit){ lit, null, lit }, 0..) |ink, at| {
        try std.testing.expect(painter.begin(&.{}));
        controls.bars(&painter, undefined, &node, &box, .{ .tag = 7, .ink = ink }, false);
        scene.end();
        if (at == 0) try painter.animate(.{
            .tag = 7,
            .property = .translation,
            .from = .{ 0, 0 },
            .to = .{ 0, 20 },
            .transition = @import("../layout/motion.zig").linear,
            .at_ns = 0,
        });
        _ = scene.advance(1);
        try std.testing.expectEqual(20, scene.now.nodes.items[0].delta[5]);
        try std.testing.expectEqual(@intFromBool(ink != null), scene.now.items.items.len);
    }
}