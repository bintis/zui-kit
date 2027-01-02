// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const fixtures = @import("../fixtures.zig");
const list = @import("list.zig");
const layout = @import("layout.zig");
const Allocator = std.mem.Allocator;
const Rect = types.Rect;
const Node = types.Node;
const Layout = layout.Layout;
const Box = layout.Box;
const Frame = layout.Frame;
const Arrange = layout.Arrange;
const Entry = layout.Entry;
const Ctx = layout.Ctx;
const hash = layout.hash;
const current = layout.current;
const absolute = layout.absolute;
const shiftLine = layout.shiftLine;
const skipped = layout.skipped;
const orderBefore = layout.orderBefore;
const tagOf = layout.tagOf;

test "an empty text in a grid tile keeps its line and one outside a grid is skipped" {
    const base = fixtures.node("", .{ .text = "" }, &fixtures.plain);
    const grid = fixtures.node("g", .{ .window_list = list.flat(9, 0) }, &fixtures.plain);
    var all = [_]Node{ grid, fixtures.node("t", .container, &fixtures.plain), base };
    all[1].parent = 0;
    all[2].parent = 1;
    try std.testing.expect(skipped(&all, 2));
    all[0].widget.window_list.per_row = 1;
    try std.testing.expect(!skipped(&all, 2));
}

test "an empty growing text in a row keeps its column" {
    const row: types.Style = .{ .row = true };
    const grown: types.Style = .{ .grow = 1 };
    const base = fixtures.node("", .{ .text = "" }, &fixtures.plain);
    var all = [_]Node{ base, base, base, base };
    for (all[1..]) |*one| one.parent = 0;
    all[0].style = &row;
    all[1].style = &grown;
    all[2].style = &grown;
    all[3].label = "x";
    try std.testing.expect(!skipped(&all, 1));
    all[2].parent = 1;
    try std.testing.expect(skipped(&all, 2));
    try std.testing.expect(!skipped(&all, 3));
}

test "a three-section bar keeps its centered track and edge bounds at 2560 and 1280 px" {
    const W = struct { bar: f32, lead: f32, label: f32, mid: f32, center: f32, tail: f32 };
    const track_limit = 520;
    const parents = [_]u32{ 0, 0, 2, 3, 2, 2, 0, 7, 8, 8, 10, 10, 10, 7, 14, 14, 14, 17, 17 };
    for ([_]W{
        .{ .bar = 2560, .lead = 674, .label = 120, .mid = 1778, .center = 1028, .tail = 742 },
        .{ .bar = 1280, .lead = 297, .label = 900, .mid = 875, .center = 502, .tail = 365 },
    }) |w| {
        const bar_s: types.Style = .{
            .row = true,
            .wrap = true,
            .gap = 16,
            .padding = .{ 16, 8 },
            .height = 64,
            .width = w.bar,
        };
        const track_s: types.Style = .{
            .row = true,
            .center = true,
            .full_width = true,
            .gap = 8,
            .height = 14,
            .max_width = track_limit,
        };
        const styles = [_]types.Style{
            bar_s,
            .{ .width = 44, .height = 44 },
            .{ .row = true, .center = true, .gap = 8, .height = 64, .width = w.lead },
            .{ .clip = true },
            .{ .height = 16, .width = w.label },
            .{ .width = 38, .height = 39 },
            .{ .grow = 1 },
            .{ .row = true, .center = true, .wrap = true, .gap = 8, .width = w.mid },
            .{ .center = true, .gap = 4, .width = w.center },
            .{ .row = true, .center = true, .full_width = true, .gap = 14, .height = 32 },
            track_s,
            .{ .width = 34, .height = 16 },
            .{ .grow = 1, .height = 16 },
            .{ .width = 34, .height = 16 },
            .{ .row = true, .center = true, .gap = 4, .height = 64, .width = w.tail },
            .{ .grow = 1 },
            .{ .width = 30, .height = 30 },
            .{ .row = true, .center = true, .gap = 4, .height = 30 },
            .{ .width = 30, .height = 30 },
            .{ .width = 84, .height = 30 },
        };
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        var all: [styles.len]Node = undefined;
        for (&all, &styles, 0..) |*one, *look, at| {
            one.* = fixtures.node("", .container, look);
            one.end = @intCast(at + 1);
        }
        for (all[1..], parents) |*one, parent| one.parent = parent;
        var back = all.len - 1;
        while (back > 0) : (back -= 1) {
            const above = &all[all[back].parent];
            above.end = @max(above.end, all[back].end);
        }
        const boxes = l.arrange(arena.allocator(), .{
            .scene = 1,
            .list = &all,
            .area = .{ .x = 0, .y = 0, .w = w.bar, .h = 64 },
            .now_ns = 0,
        });
        const lead = boxes[2].rect;
        const label = boxes[3].rect;
        const action = boxes[5].rect;
        const rail = boxes[10].rect;
        const prefix = boxes[11].rect;
        const slider = boxes[12].rect;
        const last = boxes[19].rect;
        const centred: Rect = .{ .x = rail.x + 42, .y = rail.y, .w = rail.w - 84, .h = 16 };
        try std.testing.expect(slider.w <= track_limit);
        try fixtures.expectRect(centred, slider);
        try std.testing.expect(slider.x - (prefix.x + prefix.w) <= 12);
        try std.testing.expect(action.x - (label.x + label.w) <= 16);
        try std.testing.expect(action.x + action.w <= lead.x + lead.w + 0.001);
        try std.testing.expectApproxEqAbs(w.bar - 16, last.x + last.w, 0.001);
    }
}

test "a thumb takes the box of the active node of its parent" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const slide: types.Paint = .{ .thumb = true };
    const styles = [_]types.Style{
        .{ .row = true, .padding = .{ 3, 3 }, .width = 200, .height = 34 },
        .{ .paint = &slide },
        .{ .row = true },
        .{ .width = 40, .height = 28 },
        .{ .width = 60, .height = 28 },
    };
    var all: [styles.len]Node = undefined;
    const up = [_]u32{ types.none, 0, 0, 2, 2 };
    const ends = [_]u32{ 5, 2, 5, 4, 5 };
    for (&all, &styles, up, ends) |*one, *look, p, e| {
        one.* = fixtures.node("", .container, look);
        one.parent = p;
        one.end = e;
    }
    all[4].active = true;
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 200, .h = 34 },
        .now_ns = 0,
    });
    try fixtures.expectRect(boxes[4].rect, boxes[1].rect);
    try std.testing.expectApproxEqAbs(@as(f32, 43), boxes[1].rect.x, 0.001);
    try std.testing.expect(absolute(&styles[1]));
}

test "a hovered list does not light the reveal nodes of its rows" {
    const window: types.WindowList = .{
        .generation = 1,
        .total = 2,
        .ranges = &.{},
        .estimate = 40,
        .rows = 0,
        .per_row = 1,
        .anchor = null,
    };
    var all: [5]Node = undefined;
    const ends = [_]u32{ 5, 3, 3, 5, 5 };
    const ups = [_]u32{ types.none, 0, 1, 0, 3 };
    for (&all, ends, ups, 0..) |*n, end, up, at| {
        const w: types.Widget = if (at == 0) .{ .window_list = window } else .container;
        n.* = fixtures.node("x", w, &fixtures.plain);
        n.end, n.parent = .{ end, up };
    }
    var c: Ctx = undefined;
    c.all = &all;
    c.hover = 0;
    try std.testing.expect(!c.hovered(2, true) and !c.hovered(4, true));
    c.hover = 1;
    try std.testing.expect(c.hovered(2, true) and !c.hovered(4, true));
    c.hover = 3;
    try std.testing.expect(c.hovered(4, true) and !c.hovered(2, true));
}

test "a hovered popup does not light the reveal plates of its rows and a hovered row press does" {
    var all = [_]Node{
        fixtures.node("menu", fixtures.popup(true), &fixtures.plain),
        fixtures.node("menu/row", .container, &fixtures.plain),
        fixtures.node("menu/row/hover", .container, &fixtures.plain),
        fixtures.button("menu/row/press"),
    };
    adopt(&all);
    all[1].end = 4;
    for (all[2..]) |*part| part.parent = 1;
    var c: Ctx = undefined;
    c.all = &all;
    c.hover = 0;
    try std.testing.expect(!c.hovered(2, true));
    c.hover = 3;
    try std.testing.expect(c.hovered(2, true));
}

test "the intersection of two rects is their common part and never negative" {
    const a: Rect = .{ .x = 0, .y = 0, .w = 10, .h = 10 };
    const cases = [_][2]Rect{
        .{ .{ .x = 5, .y = 5, .w = 10, .h = 10 }, .{ .x = 5, .y = 5, .w = 5, .h = 5 } },
        .{ .{ .x = 2, .y = 3, .w = 4, .h = 5 }, .{ .x = 2, .y = 3, .w = 4, .h = 5 } },
        .{ .{ .x = 20, .y = 20, .w = 5, .h = 5 }, .{ .x = 20, .y = 20, .w = 0, .h = 0 } },
    };
    for (cases) |case| try fixtures.expectRect(case[1], a.overlap(case[0]));
}

test "a line shift moves only the listed frames" {
    var frames = [_]Rect{ .{ .x = 1 }, .{ .x = 2 }, .{ .x = 3 } };
    shiftLine(&frames, &[_]u32{ 0, 2 }, 5);
    try std.testing.expectEqual(@as(f32, 6), frames[0].x);
    try std.testing.expectEqual(@as(f32, 2), frames[1].x);
    try std.testing.expectEqual(@as(f32, 8), frames[2].x);
}

test "children sort by their order and a popup node is skipped" {
    const popup = fixtures.popup(false);
    var all = [_]Node{
        fixtures.node("a", .container, &fixtures.plain),
        fixtures.node("b", .container, &fixtures.plain),
        fixtures.node("c", popup, &fixtures.plain),
    };
    all[0].order = 3;
    all[1].order = 1;
    all[2].order = 2;
    var kids = [_]u32{ 0, 1, 2 };
    std.sort.insertion(u32, &kids, @as([]const Node, &all), orderBefore);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 1, 2, 0 }, &kids);
    try std.testing.expect(!skipped(&all, 0));
    try std.testing.expect(skipped(&all, 2));
}

test "a child without an order keeps its place and its ordered siblings sort around it" {
    var all = [_]Node{
        fixtures.node("lead", .container, &fixtures.plain),
        fixtures.node("late", .container, &fixtures.plain),
        fixtures.node("early", .container, &fixtures.plain),
        fixtures.node("tail", .container, &fixtures.plain),
    };
    for (&all, [_]i64{ -1, 2, 1, -1 }) |*node, order| node.order = order;
    var kids = [_]u32{ 0, 1, 2, 3 };
    std.sort.insertion(u32, &kids, @as([]const Node, &all), orderBefore);
    try std.testing.expectEqualSlices(u32, &[_]u32{ 0, 2, 1, 3 }, &kids);
}

test "a plain style is not absolute and a position or an inset makes it absolute" {
    const placed: types.Style = .{ .position = .{ 1, 2 } };
    const inset: types.Style = .{ .inset = .{ 0, null, null, null } };
    try std.testing.expect(!absolute(&fixtures.plain));
    try std.testing.expect(absolute(&placed));
    try std.testing.expect(absolute(&inset));
}

test "a wheel notch scrolls an eighth of the view and notches glide on from the current speed" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    try l.scenes.put(l.gpa, 1, .{});
    const list_key = hash(0, "list");
    try l.scenes.getPtr(1).?.map.put(l.gpa, list_key, .{
        .view = .{ 0, 800 },
        .limit = .{ 0, 10000 },
    });
    const e = l.find(1, "list").?;
    const ms = std.time.ns_per_ms;
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 15 }, .{ 0, 1 }, 0));
    try std.testing.expectEqual(100, e.glide[1].to);
    try std.testing.expect(l.stale);
    const early = e.glide[1].get(40).value;
    try std.testing.expectApproxEqAbs(100 * (1 - @exp(-1.0)), early, 0.01);
    const before = e.glide[1].get(35).velocity;
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 15 }, .{ 0, 1 }, 35 * ms));
    try std.testing.expectEqual(200, e.glide[1].to);
    try std.testing.expect(e.glide[1].get(35).velocity > 2 * before);
    current(e, 385);
    try std.testing.expect(e.glide[1].get(735).done);
    try std.testing.expectEqual(200, e.scroll[1]);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 15 }, null, 800 * ms));
    try std.testing.expectEqual(215, e.scroll[1]);
}

test "a scroll inside the built reach slides the content on the GPU without a rebuild" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    try l.scenes.put(l.gpa, 1, .{});
    const built: Entry = .{
        .view = .{ 0, 800 },
        .limit = .{ 0, 10000 },
        .base = .{ 0, 1000 },
        .scroll = .{ 0, 1000 },
        .reach = .{ .{ 0, 0 }, .{ 200, 1800 } },
        .pace = .{ 0, 0.1 },
        .tags = .{ 7, 8 },
    };
    try l.scenes.getPtr(1).?.map.put(l.gpa, hash(0, "list"), built);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 300 }, null, 0));
    try std.testing.expect(!l.stale);
    try std.testing.expectEqual(@as(usize, 2), l.motions.items.len);
    try std.testing.expectEqual([2]f32{ 0, -300 }, l.motions.items[0].to);
    try std.testing.expectEqual([2]f32{ 0, 30 }, l.motions.items[1].to);
    const frame: Frame = .{ .tag = 7, .parent = types.none, .node = 0, .scroll = true };
    const owner = fixtures.node("list", .container, &fixtures.plain);
    try std.testing.expectEqual([2]f32{ 0, -300 }, l.drift(1, frame, &owner, 0));
    l.motions.clearRetainingCapacity();
    l.lead_ns = 4;
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 100 }, null, 9));
    try std.testing.expectEqual(5, l.motions.items[0].at_ns);
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 900 }, null, 0));
    try std.testing.expect(l.stale);
}

test "a wheel jump from rest moves at once in its reach and asks for its layout after the image" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    l.lead_ns = std.time.ns_per_s / 240;
    try l.scenes.put(l.gpa, 1, .{});
    const built: Entry = .{
        .view = .{ 0, 800 },
        .limit = .{ 0, 10000 },
        .base = .{ 0, 1000 },
        .scroll = .{ 0, 1000 },
        .reach = .{ .{ 0, 0 }, .{ 800, 1200 } },
        .tags = .{ 7, 8 },
    };
    for ([_]f32{ 16, 8 }, [_]bool{ false, true }) |notches, leads| {
        l.stale = false;
        try l.scenes.getPtr(1).?.map.put(l.gpa, hash(0, "list"), built);
        try std.testing.expect(l.scrollBy(1, "list", .{ 0, 0 }, .{ 0, notches }, 0));
        try std.testing.expect(l.owing == leads and l.stale != leads);
        try std.testing.expectEqual(@as(usize, if (leads) 2 else 0), l.motions.items.len);
    }
    try std.testing.expect(l.scrollBy(1, "list", .{ 0, 0 }, .{ 0, 8 }, 4 * std.time.ns_per_ms));
    try std.testing.expect(!l.owing and l.stale);
}

test "a glide at 160 Hz has each visible row one frame before and a far jump asks for its target" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    var all = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("list", .{ .window_list = list.flat(50_000, 0) }, &wide),
    };
    adopt(&all);
    var task: Arrange = .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    };
    _ = l.arrange(arena.allocator(), task);
    const view = 400 / 20;
    var held = l.rows(1, "list").?;
    for ([_]f32{ 1, 8, 24, -24, -8, -1 }) |notches| for (0..40) |_| {
        task.now_ns += std.time.ns_per_s / 160;
        _ = l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, notches }, task.now_ns);
        if (l.stale) _ = l.arrange(arena.allocator(), task);
        l.stale = false;
        const top = l.find(1, "wrap").?.scroll[1] / 20;
        const low: u64 = @intFromFloat(@floor(top));
        const high: u64 = @intFromFloat(@ceil(top + view));
        try std.testing.expect(held.first <= low and high <= held.end);
        held = l.rows(1, "list").?;
        try std.testing.expect(held.end - held.first <= 4 * view + 4);
    };
    for ([_]f32{ 760, -760 }) |notches| {
        task.now_ns += std.time.ns_per_s;
        try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, notches }, task.now_ns));
        _ = l.arrange(arena.allocator(), task);
        const e = l.find(1, "wrap").?;
        const target: u64 = @intFromFloat(@floor(e.glide[1].to / 20));
        const asked = l.rows(1, "list").?;
        try std.testing.expect(asked.first <= target and target + view <= asked.end);
        try std.testing.expect(asked.end - asked.first <= 3 * view + 4);
        try std.testing.expectApproxEqAbs(800, @abs(e.glide[1].to - e.scroll[1]), 0.1);
    }
}

test "a list at rest gets rows past its view once and its first wheel step needs no layout" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    var all = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("list", .{ .window_list = list.flat(1000, 0) }, &wide),
    };
    adopt(&all);
    _ = arranged(&l, arena.allocator(), &all);
    const opened = l.rows(1, "list").?;
    try std.testing.expect(l.widen(true) and l.stale);
    l.stale = false;
    try std.testing.expect(!l.widen(true) and !l.stale);
    _ = arranged(&l, arena.allocator(), &all);
    l.stale = false;
    try std.testing.expect(l.rows(1, "list").?.end > opened.end);
    try std.testing.expect(!l.widen(true) and !l.stale);
    try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, 1 }, 0) and !l.stale);
    try std.testing.expect(l.eyed(1, "list") == null);
    l.scrollTo(1, "wrap", .{ 0, 8000 }, 0);
    try std.testing.expectEqual([2]u64{ 400, 420 }, l.eyed(1, "list").?);
    const e = l.find(1, "wrap").?;
    e.target = .{ 0, 20 };
    e.paused = false;
    try std.testing.expect(!l.widen(true));
    e.paused = true;
    try std.testing.expect(l.widen(true));
}

test "a short list that comes into an open page gets its far rows in the layout at rest" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    const tall: types.Style = .{ .width = 200, .height = 100 };
    var all: [22]Node = @splat(fixtures.node("row", .container, &tall));
    all[0] = fixtures.node("wrap", .container, &wrap);
    var bare = [_]Node{all[0]};
    all[1] = fixtures.node("list", .{ .window_list = list.flat(20, 0) }, &wide);
    adopt(&all);
    all[1].end = all.len;
    for (all[2..], 0..) |*node, at| {
        node.parent = 1;
        node.row = at;
    }
    _ = arranged(&l, arena.allocator(), &bare);
    const opened = arranged(&l, arena.allocator(), &all);
    try std.testing.expect(opened[2].shown and opened[21].rect.w == 0);
    try std.testing.expectEqual(20, l.rows(1, "list").?.end);
    l.find(1, "wrap").?.rested = true;
    try std.testing.expect(l.widen(false) and l.stale);
    l.stale = false;
    const whole = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(200, whole[21].rect.w);
    try std.testing.expect(!l.widen(false) and !l.stale);
}

test "a scroll past the built rows asks for the new rows before the layout and not after it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var i = fixtures.interact(std.testing.allocator, .{ .win = &win, .layout = &l });
    defer i.rows.deinit(i.gpa);
    var stub: @import("../interact/pointer.zig").Stub = .{ .rules = &.{} };
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    const line: types.Style = .{ .width = 200, .height = 20 };
    var wl = list.flat(1000, 0);
    wl.ranges = &.{.{ .start = 0, .len = 400 }};
    var scenes = [_]@import("../interact/interact.zig").Scene{
        .{ .id = 1, .handler = stub.handler(), .list = &.{}, .boxes = &.{} },
    };
    for ([_]f32{ 0, 0, 2, 12, 40 }) |notches| {
        if (notches != 0) {
            try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, notches }, 0));
            try std.testing.expect(l.stale and l.foresee(0));
            i.setScenes(&scenes);
            try std.testing.expect(stub.stale);
        }
        const told = l.rows(1, "list") orelse layout.Rows{ .first = 0, .end = 20 };
        const all = try a.alloc(Node, @intCast(2 + told.end - told.first));
        @memset(all, fixtures.node("line", .container, &line));
        all[0] = fixtures.node("wrap", .container, &wrap);
        all[1] = fixtures.node("list", .{ .window_list = wl }, &wide);
        adopt(all);
        all[1].end = @intCast(all.len);
        for (all[2..], told.first..) |*node, at| {
            node.parent = 1;
            node.row = at;
        }
        scenes[0].list = all;
        scenes[0].boxes = arranged(&l, a, all);
        l.stale = false;
        stub.stale = false;
        i.setScenes(&scenes);
        try std.testing.expect(!stub.stale);
        if (notches != 0) try std.testing.expectEqual(told, l.rows(1, "list").?);
        if (notches != 0) try std.testing.expect(!i.wanting);
    }
    const e = l.find(1, "wrap").?;
    try std.testing.expect(e.reach[1][0] == e.scroll[1] and e.reach[1][1] > e.base[1]);
    const pointer = @import("../interact/pointer.zig");
    try std.testing.expect(pointer.rowsDue(&i, 0) == null);
    l.scrollTo(1, "wrap", .{ 0, 10_000 }, 0);
    try std.testing.expectEqual(pointer.rows_ns, pointer.rowsDue(&i, 0).?);
    try std.testing.expect(i.wanting and !i.passing);
    try std.testing.expect(pointer.rowsDue(&i, pointer.rows_ns) == null);
    i.drag.axis, i.waited_ns = .{ 1, pointer.rows_ns };
    try std.testing.expect(pointer.rowsDue(&i, 0) == null);
    const View = struct {
        fn held(_: *anyopaque, _: *const Node) ?[2]u64 {
            return .{ 400, 600 };
        }
    };
    scenes[0].handler.?.held = View.held;
    for ([_]bool{ false, true }) |news| {
        stub.stale, i.stale, i.waited_ns = .{ news, false, 0 };
        try std.testing.expectEqual(news, pointer.rowsDue(&i, 0) == null);
        try std.testing.expectEqual(news, i.stale);
    }
}

fn heldRows(l: *Layout, a: Allocator, first: u64, count: u32) ![]const Box {
    const all = try a.alloc(Node, 2 + count);
    @memset(all, fixtures.node("line", .container, &.{ .width = 200, .height = 20 }));
    const wrap: *const types.Style = &.{ .width = 200, .height = 400, .scroll_y = true };
    all[0] = fixtures.node("wrap", .container, wrap);
    const ranges = try a.alloc(types.WindowRange, 1);
    ranges[0] = .{ .start = first, .len = count };
    var wl = list.flat(1000, 0);
    wl.ranges = ranges;
    all[1] = fixtures.node("list", .{ .window_list = wl }, &.{ .full_width = true });
    adopt(all);
    all[1].end = @intCast(all.len);
    for (all[2..], first..) |*node, at| {
        node.parent = 1;
        node.row = at;
    }
    l.stale = false;
    return arranged(l, a, all);
}

test "a glide goes as far as the held rows, asks for its whole path and goes on when it arrives" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    _ = try heldRows(&l, a, 0, 40);
    try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, 12 }, 0));
    try std.testing.expectEqual(399, l.find(1, "wrap").?.glide[1].to);
    try std.testing.expect(l.stale and l.foresee(0));
    try std.testing.expect(l.rows(1, "list").?.end >= 50);
    for ([_]u32{ 40, 45, 60 }, [_]f32{ 399, 499, 600 }) |count, to| {
        _ = try heldRows(&l, a, 0, count);
        const e = l.find(1, "wrap").?;
        try std.testing.expect(e.glide[1].active and !l.lacksRows(1));
        try std.testing.expectEqual(to, e.glide[1].to);
        try std.testing.expectEqual(to != 600, l.owesGoal(1));
    }
}

test "a wheel run waits for the rows of its place, a step from rest shows the held rows at once" {
    const pointer = @import("../interact/pointer.zig");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined, .reduced = true };
    defer dropScenes(&l);
    l.lead_ns = 4 * std.time.ns_per_ms;
    var i = fixtures.interact(std.testing.allocator, .{ .layout = &l });
    i.scenes = &.{.{ .id = 1, .list = &.{}, .boxes = &.{} }};
    _ = try heldRows(&l, a, 0, 40);
    try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, 12 }, 0));
    try std.testing.expect(l.awaitsGoal(1) and !l.lacksRows(1));
    for ([_]u64{ std.math.maxInt(u64), l.lead_ns }, [_]bool{ false, true }) |gap_ns, waits| {
        i.gap_ns = gap_ns;
        try std.testing.expectEqual(waits, pointer.rowsDue(&i, 0) != null);
    }
    try std.testing.expect(pointer.rowsDue(&i, pointer.rows_ns - 1) == null);
    _ = try heldRows(&l, a, 0, 60);
    try std.testing.expectEqual(600, l.find(1, "wrap").?.scroll[1]);
    try std.testing.expect(!l.awaitsGoal(1));
}

test "a jump with no answer stays at the last whole view and goes on when its rows arrive" {
    const pointer = @import("../interact/pointer.zig");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    var i = fixtures.interact(std.testing.allocator, .{ .layout = &l });
    i.scenes = &.{.{ .id = 1, .list = &.{}, .boxes = &.{} }};
    _ = try heldRows(&l, a, 0, 40);
    l.scrollTo(1, "wrap", .{ 0, 10_000 }, 0);
    _ = try heldRows(&l, a, 0, 40);
    l.paced = 1;
    try std.testing.expect(pointer.waitsRows(&i) and i.heldUntil() != null);
    i.lack_ns = 1;
    try std.testing.expect(pointer.parks(&i) and l.isParked(1, "list"));
    const boxes = try heldRows(&l, a, 0, 40);
    var filled: f32 = 0;
    for (boxes[2..]) |b| filled += b.rect.overlap(boxes[0].rect).h;
    try std.testing.expectEqual(400, filled);
    l.scrollTo(1, "wrap", .{ 0, 10_000 }, 0);
    try std.testing.expect(!l.stale and !pointer.waitsRows(&i) and i.lack_ns == 1);
    l.unparkViews();
    try std.testing.expect(l.stale and l.foresee(0));
    _ = try heldRows(&l, a, 490, 60);
    try std.testing.expectEqual(10_000, l.find(1, "wrap").?.scroll[1]);
    try std.testing.expect(!l.lacksRows(1) and !pointer.waitsRows(&i) and i.lack_ns == 0);
}

fn stampOf(node: *const Node) u64 {
    return node.user_data;
}

test "a stamped row keeps its measure in the next layouts and a new stamp measures it again" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    const low: types.Style = .{ .width = 50, .height = 10 };
    const tall: types.Style = .{ .width = 50, .height = 30 };
    var all: [42]Node = undefined;
    all[0] = fixtures.node("wrap", .container, &wrap);
    all[1] = fixtures.node("list", .{ .window_list = list.flat(20, 0) }, &wide);
    all[1].parent = 0;
    for (all[0..2]) |*n| n.end = all.len;
    for (all[2..], 2..) |*n, at| {
        const part = at % 2 == 1;
        n.* = fixtures.node("row", .container, if (part) &low else &wide);
        n.parent = @intCast(if (part) at - 1 else 1);
        n.end = @intCast((at | 1) + 1);
        n.row = (at - 2) / 2;
        n.user_data = at;
    }
    const task: Arrange = .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
        .stamp = &stampOf,
    };
    const styles = [_]*const types.Style{ &low, &tall, &tall };
    for ([_]usize{ 4, 4, 99 }, styles, [_]f32{ 10, 10, 30 }) |stamp, style, height| {
        all[4].user_data = stamp;
        all[5].style = style;
        const boxes = l.arrange(arena.allocator(), task);
        try std.testing.expectEqual(height, boxes[5].rect.h);
        try std.testing.expectEqual(boxes[4].rect.y + height, boxes[6].rect.y);
        try std.testing.expectEqual(20, l.scenes.getPtr(1).?.kept.count());
    }
}

fn dropScenes(l: *Layout) void {
    var it = l.scenes.valueIterator();
    while (it.next()) |sc| l.release(sc);
    l.scenes.deinit(l.gpa);
    l.motions.deinit(l.gpa);
}

fn arranged(l: *Layout, arena: Allocator, all: []const Node) []const Box {
    return l.arrange(arena, .{
        .scene = 1,
        .list = all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    });
}

fn adopt(all: []Node) void {
    all[0].end = @intCast(all.len);
    for (all[1..], 1..) |*kid, n| {
        kid.parent = 0;
        kid.end = @intCast(n + 1);
    }
}

test "a column places its fixed children one under the other with the gap and the padding" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const column: types.Style = .{ .width = 200, .height = 300, .gap = 10, .padding = .{ 5, 5 } };
    const wide: types.Style = .{ .width = 100, .height = 40 };
    const mid: types.Style = .{ .width = 60, .height = 30 };
    const slim: types.Style = .{ .width = 80, .height = 20 };
    var all = [_]Node{
        fixtures.node("root", .container, &column), fixtures.node("a", .container, &wide),
        fixtures.node("b", .container, &mid),       fixtures.node("c", .container, &slim),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 200, .h = 300 }, boxes[0].rect);
    try fixtures.expectRect(.{ .x = 5, .y = 5, .w = 100, .h = 40 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 5, .y = 55, .w = 60, .h = 30 }, boxes[2].rect);
    try fixtures.expectRect(.{ .x = 5, .y = 95, .w = 80, .h = 20 }, boxes[3].rect);
    try std.testing.expectEqual([2]f32{ 110, 120 }, boxes[0].content);
    try std.testing.expect(boxes[1].shown and boxes[2].shown and boxes[3].shown);
}

test "a square container takes its width as its height and a plain one only its content" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrapped: types.Style = .{ .width = 200, .height = 400, .row = true, .wrap = true };
    const square: types.Style = .{ .full_width = true, .square = true };
    const flat: types.Style = .{ .full_width = true };
    var all = [_]Node{
        fixtures.node("root", .container, &wrapped),
        fixtures.node("blank", .container, &square),
        fixtures.node("flat", .container, &flat),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 200, .h = 200 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 0, .y = 200, .w = 200, .h = 0 }, boxes[2].rect);
}

test "a box with a focus width takes it while a node inside it has the focus" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    defer l.gpa.free(l.focus.id);
    const frame: types.Style = .{ .width = 400, .height = 100 };
    const box: types.Style = .{ .width = 300, .focus_width = 340, .height = 32 };
    const field: types.Style = .{ .width = 100, .height = 20 };
    var all = [_]Node{
        fixtures.node("root", .container, &frame),  fixtures.node("search", .container, &box),
        fixtures.node("query", .container, &field),
    };
    adopt(&all);
    all[1].end = 3;
    all[2].parent = 1;
    try std.testing.expectEqual(300, arranged(&l, arena.allocator(), &all)[1].rect.w);
    l.mark(&l.focus, 1, "query");
    try std.testing.expectEqual(1, l.focus.scene);
    try std.testing.expectEqualStrings("query", l.focus.id);
    const held = l.focus.id.ptr;
    l.mark(&l.focus, 1, "query");
    try std.testing.expectEqual(held, l.focus.id.ptr);
    try std.testing.expectEqual(340, arranged(&l, arena.allocator(), &all)[1].rect.w);
    l.mark(&l.focus, 1, null);
    try std.testing.expectEqualStrings("", l.focus.id);
    try std.testing.expectEqualStrings("", l.hover.id);
    try std.testing.expectEqual(300, arranged(&l, arena.allocator(), &all)[1].rect.w);
}

test "an absolute child takes its position and leaves the flow alone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const frame: types.Style = .{ .width = 200, .height = 100 };
    const flowing: types.Style = .{ .width = 50, .height = 20 };
    const pinned: types.Style = .{ .position = .{ 7, 9 }, .width = 10, .height = 10 };
    const away: types.Style = .{ .position = .{ 450, 9 }, .width = 10, .height = 10 };
    var all = [_]Node{
        fixtures.node("root", .container, &frame), fixtures.node("a", .container, &flowing),
        fixtures.node("b", .container, &pinned),   fixtures.node("c", .container, &away),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 50, .h = 20 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 7, .y = 9, .w = 10, .h = 10 }, boxes[2].rect);
    try std.testing.expect(boxes[2].shown);
    try std.testing.expect(!boxes[3].shown);
}

test "a root with a position, as the option menu under its opener, is placed at that position" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const menu: types.Style = .{ .position = .{ 220, 54 }, .width = 180, .height = 60 };
    var all = [_]Node{fixtures.node("overlay", .container, &menu)};
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 220, .y = 54, .w = 180, .h = 60 }, boxes[0].rect);
    try std.testing.expect(boxes[0].shown);
}

test "a sticky band is placed clear until its mark scrolls out and stays above tooltip text" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const tipped: types.Paint = .{ .tooltip = true };
    const over: types.Paint = .{ .z_index = 5 };
    const stick: types.Sticky = .{ .top = 0, .reveal_after = "mark" };
    const frame: types.Style = .{ .width = 200, .height = 100, .scroll_y = true };
    const mark: types.Style = .{ .inset = .{ 0, 0, null, null }, .height = 4 };
    const band: types.Style = .{ .width = 200, .height = 20, .sticky = stick, .paint = &over };
    const tall: types.Style = .{ .width = 200, .height = 400, .paint = &tipped };
    var all = [_]Node{
        fixtures.node("root", .container, &frame), fixtures.node("mark", .container, &mark),
        fixtures.node("band", .container, &band),  fixtures.node("tall", .container, &tall),
    };
    adopt(&all);
    const resting = arranged(&l, arena.allocator(), &all);
    try std.testing.expect(resting[2].shown and resting[2].unstuck);
    l.scrollTo(1, "root", .{ 0, 50 }, 0);
    const stuck = arranged(&l, arena.allocator(), &all);
    try std.testing.expect(stuck[2].shown and !stuck[2].unstuck);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 200, .h = 20 }, stuck[2].rect);
    try std.testing.expect(stuck[2].layer > stuck[3].layer);
}

test "an absolute node inside the column header band scrolls away with the list" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const frame: types.Style = .{ .width = 200, .height = 100 };
    const pane: types.Style = .{ .width = 200, .height = 100, .scroll_y = true };
    const row: types.Style = .{ .width = 200, .height = 40 };
    const menu: types.Style = .{ .inset = .{ null, 2.5, 8, null }, .width = 28, .height = 28 };
    const columns = [_]types.WindowColumn{.{ .label = "Title", .sort = 1 }};
    var table = list.flat(10, 0);
    table.estimate = 40;
    table.columns = &columns;
    var all: [13]Node = undefined;
    all[0] = fixtures.node("root", .container, &frame);
    all[0].end = all.len;
    all[1] = fixtures.node("list", .{ .window_list = table }, &pane);
    all[1].parent = 0;
    all[1].end = 12;
    for (all[2..12], 0..) |*n, at| {
        n.* = fixtures.node("r", .container, &row);
        n.parent = 1;
        n.end = @intCast(at + 3);
        n.row = at;
    }
    all[12] = fixtures.node("menu", .container, &menu);
    all[12].parent = 0;
    all[12].end = all.len;
    const resting = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 164, .y = 2.5, .w = 28, .h = 28 }, resting[12].rect);
    l.scrollTo(1, "list", .{ 0, 20 }, 0);
    const scrolled = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 164, .y = -17.5, .w = 28, .h = 28 }, scrolled[12].rect);
    l.stale = false;
    l.scrollTo(1, "list", .{ 0, 270 }, 0);
    try std.testing.expect(l.stale and l.foresee(0));
    const told = l.rows(1, "list").?;
    try std.testing.expectEqual(5, told.first);
    _ = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(told, l.rows(1, "list").?);
}

test "a popup that a secondary press on its parent opened sits at the pointer until it closes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const frame: types.Style = .{ .width = 300, .height = 100 };
    const sized: types.Style = .{ .width = 1, .height = 1 };
    var all = [_]Node{
        fixtures.node("row", .container, &frame),
        fixtures.node("row-menu", fixtures.popup(true), &sized),
    };
    adopt(&all);
    const anchored = arranged(&l, arena.allocator(), &all)[1].rect;
    try fixtures.expectRect(.{ .x = 8, .y = 8, .w = 232, .h = 12 }, anchored);
    l.pointed = .{ .scene = 1, .key = hash(0, "row"), .at = .{ 50, 40 } };
    const pointed = arranged(&l, arena.allocator(), &all)[1].rect;
    try fixtures.expectRect(.{ .x = 50, .y = 40, .w = 232, .h = 12 }, pointed);
    l.pointed.at = .{ 380, 495 };
    const corner = arranged(&l, arena.allocator(), &all)[1].rect;
    try fixtures.expectRect(.{ .x = 160, .y = 483, .w = 232, .h = 12 }, corner);
    all[1].widget = fixtures.popup(false);
    _ = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(0, l.pointed.key);
    all[1].widget = fixtures.popup(true);
    const reopened = arranged(&l, arena.allocator(), &all)[1].rect;
    try fixtures.expectRect(anchored, reopened);
}

test "a popup in a popup row opens beside the row while the pointer is on it and flips left" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    defer l.gpa.free(l.hover.id);
    const frame: types.Style = .{ .width = 400, .height = 500 };
    const menu: types.Style = .{ .inset = .{ 0, 0, null, null }, .width = 100 };
    const line: types.Style = .{ .full_width = true, .height = 34 };
    const sub: types.Style = .{ .inset = .{ 0, 0, null, null }, .width = 200 };
    const open = fixtures.popup(true);
    var all = [_]Node{
        fixtures.node("root", .container, &frame), fixtures.node("menu", open, &menu),
        fixtures.node("row", .container, &line),   fixtures.node("pick", .container, &line),
        fixtures.node("sub", open, &sub),
    };
    const ends = [_]u32{ 5, 5, 5, 4, 5 };
    const ups = [_]u32{ types.none, 0, 1, 2, 2 };
    for (&all, ends, ups) |*n, end, up| {
        n.end = end;
        n.parent = up;
    }
    try std.testing.expect(!arranged(&l, arena.allocator(), &all)[4].shown);
    l.mark(&l.hover, 1, "row");
    const right = arranged(&l, arena.allocator(), &all)[4];
    try fixtures.expectRect(.{ .x = 104, .y = 8, .w = 200, .h = 12 }, right.rect);
    l.mark(&l.hover, 1, null);
    try std.testing.expect(arranged(&l, arena.allocator(), &all)[4].shown);
    l.mark(&l.hover, 1, "pick");
    l.pointed = .{ .scene = 1, .key = hash(0, "root"), .at = .{ 300, 40 } };
    const left = arranged(&l, arena.allocator(), &all)[4].rect;
    try fixtures.expectRect(.{ .x = 96, .y = 40, .w = 200, .h = 12 }, left);
}

test "a hover beside an open popup keeps the boxes, a row that opens its popup does not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var both: [2]Layout = @splat(.{ .gpa = std.testing.allocator, .texts = undefined });
    defer for (&both) |*l| {
        l.gpa.free(l.hover.id);
        dropScenes(l);
    };
    const frame: types.Style = .{ .width = 400, .height = 500 };
    const menu: types.Style = .{ .inset = .{ 0, 0, null, null }, .width = 100 };
    const line: types.Style = .{ .full_width = true, .height = 34 };
    const open = fixtures.popup(true);
    var all = [_]Node{
        fixtures.node("root", .container, &frame), fixtures.node("menu", open, &menu),
        fixtures.node("row", .container, &line),   fixtures.node("sub", open, &menu),
        fixtures.node("bar", .container, &line),
    };
    const ends = [_]u32{ 5, 4, 4, 4, 5 };
    const ups = [_]u32{ types.none, 0, 1, 2, 0 };
    for (&all, ends, ups) |*n, end, up| n.end, n.parent = .{ end, up };
    const l = &both[0];
    for ([_]?[]const u8{ null, "row" }, [_][]const u8{ "bar", "menu" }) |from, to| {
        l.mark(&l.hover, 1, from);
        const boxes = @constCast(arranged(l, arena.allocator(), &all));
        try std.testing.expect(boxes[1].shown and boxes[3].shown == (from != null));
        const state = list.settled(l, 1, &all, boxes);
        try std.testing.expect(state.lit != 0);
        l.mark(&l.hover, 1, to);
        try std.testing.expectEqual(state, list.settled(l, 1, &all, boxes));
        try std.testing.expect(list.relight(l, 1, &all, boxes, 0));
        l.mark(&l.hover, 1, if (from == null) "row" else "bar");
        const turned = list.settled(l, 1, &all, boxes);
        try std.testing.expect(turned.base == state.base and turned.lit != state.lit);
        try std.testing.expect(!list.relight(l, 1, &all, boxes, 0));
    }
    const later_ns = @import("../units.zig").clock(.MONOTONIC) + std.time.ns_per_hour;
    const boxes = @constCast(both[1].arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = later_ns,
    }));
    const opening = list.settled(&both[1], 1, &all, boxes);
    try std.testing.expect(opening.base != 0 and opening.lit == 0);
    try std.testing.expect(list.relight(&both[1], 1, &all, boxes, later_ns));
}

test "follow list shows locate state when target is out of view and scrolls to it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const follow: types.ScrollFollow = .{
        .identity = "f",
        .target = "t",
        .enabled = false,
        .@"resume" = 0,
        .@"align" = 0.5,
        .reach = false,
    };
    const pane: types.Style = .{
        .width = 200,
        .height = 100,
        .scroll_y = true,
        .scroll_follow = follow,
    };
    const row: types.Style = .{ .width = 100, .height = 40 };
    var all: [10]Node = undefined;
    all[0] = fixtures.node("root", .container, &pane);
    for (all[1..], 1..) |*n, at| n.* = fixtures.node(if (at == 8) "t" else "r", .container, &row);
    adopt(&all);
    try std.testing.expect(arranged(&l, arena.allocator(), &all)[0].away);
    l.locate(1, "root");
    try std.testing.expect(!arranged(&l, arena.allocator(), &all)[0].away);
    try std.testing.expectEqual(250, l.find(1, "root").?.glide[1].to);
    l.scrollTo(1, "root", .{ 0, 250 }, 0);
    try std.testing.expect(!arranged(&l, arena.allocator(), &all)[0].away);
    l.stale = false;
    try std.testing.expect(l.scrollBy(1, "root", .{ 0, 0 }, .{ 0, -8 }, 0));
    try std.testing.expect(l.stale);
    try std.testing.expect(arranged(&l, arena.allocator(), &all)[0].away);
    var wl = list.flat(10, 0);
    wl.estimate = 40;
    wl.anchor = .{ .request = 0, .index = 8, .key = null, .offset = 0 };
    const culled: types.ScrollFollow = .{
        .identity = "c",
        .target = null,
        .enabled = false,
        .@"resume" = 0,
        .@"align" = 0.5,
        .reach = false,
    };
    const wrap: types.Style = .{
        .width = 200,
        .height = 100,
        .scroll_y = true,
        .scroll_follow = culled,
    };
    const wide: types.Style = .{ .full_width = true };
    var nested = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("list", .{ .window_list = wl }, &wide),
    };
    adopt(&nested);
    try std.testing.expect(arranged(&l, arena.allocator(), &nested)[0].away);
    l.locate(1, "wrap");
    try std.testing.expect(!arranged(&l, arena.allocator(), &nested)[0].away);
    try std.testing.expectEqual(290, l.find(1, "wrap").?.glide[1].to);
    l.scrollTo(1, "wrap", .{ 0, 0 }, 0);
    try std.testing.expect(arranged(&l, arena.allocator(), &nested)[0].away);
    nested[1].widget.window_list.anchor = null;
    try std.testing.expect(arranged(&l, arena.allocator(), &nested)[0].away);
}

test "a scroll limit, a scroll offset and a built base stay on the device px grid" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined, .scale = 2 };
    defer dropScenes(&l);
    const pane: types.Style = .{ .width = 200, .height = 100, .scroll_y = true };
    const row: types.Style = .{ .width = 100, .height = 40.15 };
    var all: [10]Node = undefined;
    all[0] = fixtures.node("root", .container, &pane);
    for (all[1..]) |*n| n.* = fixtures.node("r", .container, &row);
    adopt(&all);
    _ = arranged(&l, arena.allocator(), &all);
    const e = l.find(1, "root").?;
    try std.testing.expect(e.limit[1] > 0);
    try std.testing.expectEqual(@round(e.limit[1] * 2), e.limit[1] * 2);
    try std.testing.expect(l.scrollBy(1, "root", .{ 0, 13.3 }, null, 0));
    try std.testing.expectEqual(13.5, e.scroll[1]);
    l.scrollTo(1, "root", .{ 0, 40.3 }, 0);
    _ = arranged(&l, arena.allocator(), &all);
    const built = l.find(1, "root").?;
    try std.testing.expectEqual(40.5, built.base[1]);
    try std.testing.expect(l.scrollBy(1, "root", .{ 0, 1e4 }, null, 0));
    try std.testing.expectEqual(built.limit[1], built.scroll[1]);
}

test "a follow with reach brings the first and the last row to the align point" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined, .reduced = true };
    defer dropScenes(&l);
    var pane: types.Style = .{
        .width = 200,
        .height = 100,
        .scroll_y = true,
        .scroll_follow = .{ .identity = "f", .target = "a", .enabled = true, .reach = true },
    };
    const row: types.Style = .{ .width = 100, .height = 40 };
    var all: [10]Node = undefined;
    all[0] = fixtures.node("root", .container, &pane);
    for (all[1..], 1..) |*n, at| {
        const id = if (at == 1) "a" else if (at == 9) "z" else "r";
        n.* = fixtures.node(id, .container, &row);
    }
    adopt(&all);
    const first = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(460, first[0].content[1]);
    try std.testing.expectEqual(360, l.find(1, "root").?.limit[1]);
    try std.testing.expectEqual(20, l.find(1, "root").?.scroll[1]);
    try std.testing.expectEqual(30, first[1].rect.y - first[0].rect.y);
    pane.scroll_follow.?.target = "z";
    const last = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(340, l.find(1, "root").?.scroll[1]);
    try std.testing.expectEqual(30, last[9].rect.y - last[0].rect.y);
    pane.scroll_follow.?.reach = false;
    pane.scroll_follow.?.target = "a";
    const plain = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(0, l.find(1, "root").?.scroll[1]);
    try std.testing.expectEqual(0, plain[1].rect.y - plain[0].rect.y);
}

test "a resized follow list shows its target at once and a new target at one size glides" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    var pane: types.Style = .{
        .width = 200,
        .height = 100,
        .scroll_y = true,
        .scroll_follow = .{ .identity = "f", .target = "z", .enabled = true },
    };
    const row: types.Style = .{ .width = 100, .height = 40 };
    var all: [10]Node = undefined;
    all[0] = fixtures.node("root", .container, &pane);
    for (all[1..], 1..) |*n, at| {
        const id = if (at == 4) "a" else if (at == 8) "z" else "r";
        n.* = fixtures.node(id, .container, &row);
    }
    adopt(&all);
    _ = arranged(&l, arena.allocator(), &all);
    pane.height = 60;
    const short = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(270, l.find(1, "root").?.scroll[1]);
    try std.testing.expect(!l.find(1, "root").?.glide[1].active);
    try std.testing.expectEqual(10, short[8].rect.y - short[0].rect.y);
    pane.scroll_follow.?.target = "a";
    _ = arranged(&l, arena.allocator(), &all);
    try std.testing.expect(l.find(1, "root").?.glide[1].active);
    try std.testing.expectEqual(270, l.find(1, "root").?.scroll[1]);
    try std.testing.expectEqual(110, l.find(1, "root").?.glide[1].to);
    pane.width = 150;
    const slim = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(110, l.find(1, "root").?.scroll[1]);
    try std.testing.expect(!l.find(1, "root").?.glide[1].active);
    try std.testing.expectEqual(10, slim[4].rect.y - slim[0].rect.y);
}

test "a hovered page or tile lights only the play button of the tile under the pointer" {
    var all: [6]Node = undefined;
    const ends = [_]u32{ 6, 6, 4, 4, 6, 6 };
    const ups = [_]u32{ types.none, 0, 1, 2, 1, 4 };
    for (&all, ends, ups, 0..) |*n, end, up, at| {
        const grid: types.Widget = .{ .window_list = list.flat(2, 0) };
        n.* = fixtures.node("x", if (at == 1) grid else .container, &fixtures.plain);
        n.end = end;
        n.parent = up;
    }
    var c: Ctx = undefined;
    c.all = &all;
    c.hover = 0;
    try std.testing.expect(!c.hovered(3, true));
    try std.testing.expect(!c.hovered(5, true));
    c.hover = 2;
    try std.testing.expect(c.hovered(3, true));
    try std.testing.expect(!c.hovered(5, true));
    c.hover = types.none;
    try std.testing.expect(!c.hovered(3, true));
    try std.testing.expect(!c.hovered(5, true));
    c.hover = 4;
    try std.testing.expect(!c.hovered(3, true));
    try std.testing.expect(c.hovered(5, true));
}

test "a reveal node placed but not drawn sends its rest look again when it is drawn" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const reveal: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const gap: types.Style = .{ .width = 400, .height = 300 };
    const shade: types.Style = .{ .width = 400, .height = 40, .motion = &reveal };
    var all = [_]Node{
        fixtures.node("list", .container, &fixtures.plain),
        fixtures.node("gap", .container, &gap),
        fixtures.node("row@a/hover", .container, &shade),
    };
    adopt(&all);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const tag = tagOf(1, "row@a/hover", 0);
    for ([_]f32{ 100, 500 }, [_]bool{ false, true }) |tall, drawn| {
        l.motions.clearRetainingCapacity();
        const area: Rect = .{ .x = 0, .y = 0, .w = 400, .h = tall };
        const task: Arrange = .{ .scene = 1, .list = &all, .area = area, .now_ns = 0 };
        const boxes = l.arrange(arena.allocator(), task);
        try std.testing.expectEqual(drawn, boxes[2].shown);
        const sent: ?[2]f32 = for (l.motions.items) |m| {
            if (m.tag == tag and m.property == .opacity) break m.to;
        } else null;
        try std.testing.expectEqual(@as(?[2]f32, .{ 0, 0 }), sent);
    }
}

test "a scene placed ahead keeps its motions until it is shown and starts again elsewhere" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const hidden: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const shade: types.Style = .{ .full_width = true, .height = 40, .motion = &hidden };
    const wide: types.Style = .{ .full_width = true };
    var all = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("shade", .container, &shade),
        fixtures.node("list", .{ .window_list = list.flat(1000, 0) }, &wide),
    };
    adopt(&all);
    for ([_]bool{ true, false }) |kept| {
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        const boxes = arranged(&l, arena.allocator(), &all);
        const state = list.settled(&l, 1, &all, boxes);
        const sent = l.motions.items.len;
        try std.testing.expect(state.lit != 0 and sent != 0);
        l.hold(1, 0);
        try std.testing.expect(l.motions.items.len == 0 and !l.widen(true) and !l.foresee(0));
        try std.testing.expectEqual(state, list.settled(&l, 1, &all, boxes));
        l.reveal(1, kept);
        try std.testing.expectEqual(if (kept) sent else 0, l.motions.items.len);
        try std.testing.expectEqual(kept, l.widen(true));
    }
}

test "a hover step moves the boxes as a whole layout does, a new layer asks for a layout" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fade: types.Hover = .{ .ancestor = true, .opacity = .{ 0, 1 }, .duration_ms = 100 };
    var reveal: types.Motion = .{ .hover = fade };
    const rise: types.Motion = .{ .hover = .{
        .ancestor = true,
        .translation = .{ 0, 4 },
        .duration_ms = 100,
    } };
    const shade: types.Style = .{ .full_width = true, .height = 40, .motion = &reveal };
    const card: types.Style = .{ .full_width = true, .height = 40, .motion = &rise };
    const art: types.Style = .{ .width = 20, .height = 20, .clip = true, .rotation = 8 };
    const mark: types.Style = .{ .width = 30, .height = 10, .motion = &rise };
    var all = [_]Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("a", .container, &shade),
        fixtures.node("b", .container, &card),
        fixtures.node("art", .container, &art),
        fixtures.node("mark", .container, &mark),
        fixtures.node("dot", .container, &fixtures.plain),
    };
    adopt(&all);
    for (all[3..], 2..) |*kid, up| kid.parent = @intCast(up);
    for (all[2..]) |*kid| kid.end = all.len;
    var both: [2]Layout = @splat(.{ .gpa = std.testing.allocator, .texts = undefined });
    defer for (&both) |*l| {
        l.gpa.free(l.hover.id);
        dropScenes(l);
    };
    var held: [2][]Box = undefined;
    for (&both, &held) |*l, *boxes| boxes.* = @constCast(arranged(l, arena.allocator(), &all));
    const base = list.settled(&both[0], 1, &all, held[0]).base;
    for ([_]?[]const u8{ "a", "b", "b", null, null }, 1..) |id, step| {
        const at_ns = step * 60 * std.time.ns_per_ms;
        for (&both) |*l| {
            l.motions.clearRetainingCapacity();
            l.mark(&l.hover, 1, id);
        }
        try std.testing.expectEqual(base, list.settled(&both[0], 1, &all, held[0]).base);
        try std.testing.expect(list.relight(&both[0], 1, &all, held[0], at_ns));
        held[1] = @constCast(both[1].arrange(arena.allocator(), .{
            .scene = 1,
            .list = &all,
            .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
            .now_ns = at_ns,
        }));
        try std.testing.expectEqualDeep(held[1], held[0]);
        try std.testing.expectEqualDeep(both[1].frames(1), both[0].frames(1));
        try std.testing.expectEqualDeep(both[1].motions.items, both[0].motions.items);
    }
    reveal.hover.?.z_index = 1;
    both[0].mark(&both[0].hover, 1, "a");
    _ = list.settled(&both[0], 1, &all, held[0]);
    try std.testing.expect(!list.relight(&both[0], 1, &all, held[0], 0));
}

test "a hover does not take a node below the layer of its paint" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    defer l.gpa.free(l.hover.id);
    const reveal: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const over: types.Paint = .{ .z_index = 1000 };
    const shade: types.Style =
        .{ .width = 200, .height = 40, .paint = &over, .motion = &reveal };
    var all = [_]Node{
        fixtures.node("bar", .container, &fixtures.plain),
        fixtures.node("shade", .container, &shade),
        fixtures.button("close"),
    };
    adopt(&all);
    all[1].end = 3;
    all[2].parent = 1;
    for ([_]?[]const u8{ null, "close" }) |at| {
        l.mark(&l.hover, 1, at);
        const boxes = arranged(&l, arena.allocator(), &all);
        try std.testing.expectEqual(1000, boxes[1].layer);
        try std.testing.expectEqual(1000, boxes[2].layer);
    }
}

test "a hover after a scroll in the built reach keeps the boxes, a farther scroll does not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    defer l.gpa.free(l.hover.id);
    const reveal: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const above: types.Style = .{ .width = 200, .height = 430 };
    const shade: types.Style = .{ .width = 200, .height = 40, .motion = &reveal };
    const below: types.Style = .{ .width = 200, .height = 1530 };
    var all = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("above", .container, &above),
        fixtures.node("shade", .container, &shade),
        fixtures.node("below", .container, &below),
    };
    adopt(&all);
    _ = arranged(&l, arena.allocator(), &all);
    try std.testing.expect(l.widen(true));
    l.stale = false;
    const boxes = @constCast(arranged(&l, arena.allocator(), &all));
    const state = list.settled(&l, 1, &all, boxes);
    try std.testing.expect(state.lit != 0 and boxes[2].shown and boxes[2].ahead);
    try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, 1 }, 0) and !l.stale);
    l.mark(&l.hover, 1, "shade");
    const moved = list.settled(&l, 1, &all, boxes);
    try std.testing.expect(moved.base == state.base and moved.lit != state.lit);
    try std.testing.expect(list.relight(&l, 1, &all, boxes, 2 * std.time.ns_per_s));
    try std.testing.expect(!boxes[2].ahead and !boxes[2].hidden);
    const now_ns = @import("../units.zig").clock(.MONOTONIC);
    try std.testing.expect(l.scrollBy(1, "wrap", .{ 0, 0 }, .{ 0, 1 }, now_ns) and !l.stale);
    try std.testing.expectEqual(0, list.settled(&l, 1, &all, boxes).base);
    l.scrollTo(1, "wrap", .{ 0, 1600 }, now_ns);
    try std.testing.expect(l.stale);
    try std.testing.expectEqual(0, list.settled(&l, 1, &all, boxes).base);
}

test {
    _ = @import("grid.zig");
}

test "padding_edges overrides symmetric padding with top, right, bottom, left offsets" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const frame: types.Style = .{
        .width = 200,
        .height = 120,
        .padding = .{ 5, 5 },
        .padding_edges = .{ 10, 20, 30, 40 },
    };
    const child: types.Style = .{ .full_width = true, .height = 25 };
    var all = [_]Node{
        fixtures.node("root", .container, &frame),
        fixtures.node("a", .container, &child),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 40, .y = 10, .w = 140, .h = 25 }, boxes[1].rect);
    try std.testing.expectEqual([2]f32{ 200, 65 }, boxes[0].content);
    try std.testing.expectEqual([4]f32{ 10, 20, 30, 40 }, layout.padEdges(&frame));
    const sym: types.Style = .{ .padding = .{ 8, 4 } };
    try std.testing.expectEqual([4]f32{ 4, 8, 4, 8 }, layout.padEdges(&sym));
}

test "a safe area pads only the selected edges by the root insets and the keyboard" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    l.screen = .{ .w = 400, .h = 500 };
    l.insets = .{ 40, 12, 30, 16 };
    const shell: types.Style = .{
        .width = 400,
        .height = 500,
        .safe_area = .{ .top = true, .left = true },
    };
    const child: types.Style = .{ .full_width = true, .height = 25 };
    var all = [_]Node{
        fixtures.node("root", .container, &shell),
        fixtures.node("a", .container, &child),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 16, .y = 40, .w = 384, .h = 25 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 400, .h = 500 }, boxes[0].rect);
    try std.testing.expectEqual([4]f32{ 40, 12, 30, 16 }, l.safeInsets());
    l.keyboard = .{ .x = 0, .y = 300, .w = 400, .h = 200 };
    try std.testing.expectEqual([4]f32{ 40, 12, 200, 16 }, l.safeInsets());
}

test "min_width is enforced in measurement and flex row grow distribution" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const row_s: types.Style = .{ .row = true, .width = 200, .height = 40 };
    const a_s: types.Style = .{ .grow = 1, .min_width = 140, .height = 20 };
    const b_s: types.Style = .{ .grow = 1, .height = 20 };
    var all = [_]Node{
        fixtures.node("row", .container, &row_s),
        fixtures.node("a", .container, &a_s),
        fixtures.node("b", .container, &b_s),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 140, .h = 20 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 140, .y = 0, .w = 60, .h = 20 }, boxes[2].rect);

    const floor_s: types.Style = .{ .width = 50, .min_width = 90, .height = 20 };
    var single = [_]Node{fixtures.node("only", .container, &floor_s)};
    adopt(&single);
    const floor_w = arranged(&l, arena.allocator(), &single)[0].rect.w;
    try std.testing.expectApproxEqAbs(@as(f32, 90), floor_w, 0.001);
}

test "a row stacks when the min_width of a growing child and the fixed children do not fit" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const narrow: types.Style = .{ .row = true, .width = 300 };
    const wide: types.Style = .{ .row = true, .width = 400 };
    const a_s: types.Style = .{ .grow = 1, .min_width = 200, .height = 20 };
    const b_s: types.Style = .{ .width = 150, .height = 20 };
    var all = [_]Node{
        fixtures.node("row", .container, &narrow),
        fixtures.node("a", .container, &a_s),
        fixtures.node("b", .container, &b_s),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 200, .h = 20 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 0, .y = 20, .w = 150, .h = 20 }, boxes[2].rect);
    var l2: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l2);
    all[0].style = &wide;
    const fit = arranged(&l2, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 250, .h = 20 }, fit[1].rect);
    try fixtures.expectRect(.{ .x = 250, .y = 0, .w = 150, .h = 20 }, fit[2].rect);
}

test "a row too narrow for a clipped title and a clipped count cuts the count first" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const styles = [_]types.Style{
        .{ .row = true, .width = 300, .height = 20 },
        .{ .clip = true },
        .{ .width = 200, .height = 20 },
        .{ .clip = true },
        .{ .width = 150, .height = 20 },
    };
    var all: [styles.len]Node = undefined;
    const up = [_]u32{ types.none, 0, 1, 0, 3 };
    const ends = [_]u32{ 5, 3, 3, 5, 5 };
    for (&all, &styles, up, ends) |*one, *look, p, e| {
        one.* = fixtures.node("", .container, look);
        one.parent = p;
        one.end = e;
    }
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 200, .h = 20 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 200, .y = 0, .w = 100, .h = 20 }, boxes[3].rect);
}

test "shrink zero preserves width and positive shrink scales overflow proportionally" {
    if (!@import("../features.zig").active.flex_shrink) return;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const row_s: types.Style = .{ .row = true, .width = 300, .height = 40 };
    const rigid: types.Style = .{ .width = 200, .height = 20, .shrink = 0 };
    const flex: types.Style = .{ .width = 200, .height = 20, .shrink = 1 };
    var all = [_]Node{
        fixtures.node("row", .container, &row_s),
        fixtures.node("a", .container, &rigid),
        fixtures.node("b", .container, &flex),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 200, .h = 20 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 200, .y = 0, .w = 100, .h = 20 }, boxes[2].rect);

    const row2: types.Style = .{ .row = true, .width = 200, .height = 40 };
    const s1: types.Style = .{ .width = 200, .height = 20, .shrink = 1 };
    const s3: types.Style = .{ .width = 200, .height = 20, .shrink = 3 };
    var prop = [_]Node{
        fixtures.node("row2", .container, &row2),
        fixtures.node("c", .container, &s1),
        fixtures.node("d", .container, &s3),
    };
    adopt(&prop);
    const prop_boxes = arranged(&l, arena.allocator(), &prop);
    try fixtures.expectRect(.{ .x = 0, .y = 0, .w = 150, .h = 20 }, prop_boxes[1].rect);
    try fixtures.expectRect(.{ .x = 150, .y = 0, .w = 50, .h = 20 }, prop_boxes[2].rect);
}

test "grid style lays out flow children with tracks, spans, and gaps" {
    if (!@import("../features.zig").active.widgets_extra) return;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const cols = [_]types.GridTrack{ .{ .fixed = 80 }, .{ .fr = 1 }, .{ .fr = 2 } };
    const spec: types.GridSpec = .{
        .columns = &cols,
        .col_gap = 10,
        .row_gap = 10,
        .auto_row = 30,
    };
    const root_s: types.Style = .{
        .width = 400,
        .padding_edges = .{ 10, 0, 10, 0 },
        .grid = &spec,
    };
    const cell: types.Style = .{ .height = 20 };
    const wide: types.Style = .{ .height = 20, .grid_col_span = 2 };
    var all = [_]Node{
        fixtures.node("grid", .container, &root_s),
        fixtures.node("c0", .container, &cell),
        fixtures.node("c1", .container, &cell),
        fixtures.node("c2", .container, &cell),
        fixtures.node("c3", .container, &wide),
        fixtures.node("c4", .container, &cell),
    };
    adopt(&all);
    const boxes = arranged(&l, arena.allocator(), &all);
    try std.testing.expectApproxEqAbs(@as(f32, 90), boxes[0].rect.h, 0.001);
    try fixtures.expectRect(.{ .x = 0, .y = 10, .w = 80, .h = 30 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 90, .y = 10, .w = 100, .h = 30 }, boxes[2].rect);
    try fixtures.expectRect(.{ .x = 200, .y = 10, .w = 200, .h = 30 }, boxes[3].rect);
    try fixtures.expectRect(.{ .x = 0, .y = 50, .w = 190, .h = 30 }, boxes[4].rect);
    try fixtures.expectRect(.{ .x = 200, .y = 50, .w = 200, .h = 30 }, boxes[5].rect);
}

test "a hover sends its motion over the shared motion token and reduced motion sends it at once" {
    const tokens = @import("../tokens.zig");
    const paint = @import("../paint/paint.zig");
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    defer std.testing.allocator.free(l.hover.id);
    const lift: types.Motion = .{ .hover = .{
        .opacity = .{ 0.5, 1 },
        .duration_ms = tokens.motion.ms,
    } };
    const row: types.Style = .{ .width = 400, .height = 40, .motion = &lift };
    var all = [_]Node{
        fixtures.node("list", .container, &fixtures.plain),
        fixtures.node("row", .container, &row),
    };
    adopt(&all);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const tag = tagOf(1, "row", 0);
    const steps = [_]struct { ns: u64, id: []const u8, reduced: bool, span: ?f64 }{
        .{ .ns = 0, .id = "", .reduced = false, .span = 0 },
        .{ .ns = 16_000_000, .id = "row", .reduced = false, .span = tokens.motion.ms },
        .{ .ns = 400_000_000, .id = "", .reduced = true, .span = 0 },
    };
    for (steps) |step| {
        l.motions.clearRetainingCapacity();
        l.reduced = step.reduced;
        l.mark(&l.hover, 1, step.id);
        const area: Rect = .{ .x = 0, .y = 0, .w = 400, .h = 500 };
        const task: Arrange = .{ .scene = 1, .list = &all, .area = area, .now_ns = step.ns };
        _ = l.arrange(arena.allocator(), task);
        const span: ?f64 = for (l.motions.items) |m| {
            if (m.tag == tag and m.property == .opacity) break paint.spanOf(m.transition);
        } else null;
        try std.testing.expectEqual(step.span, span);
    }
    try std.testing.expectEqual(@as(f64, 200), tokens.motion.ms);
}

test "a new jump request on a list in a scroll box puts its row at the top once" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    var wl = list.flat(1000, 0);
    wl.anchor = .{ .request = 0, .index = 300 };
    var all = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("list", .{ .window_list = wl }, &wide),
    };
    adopt(&all);
    const task: Arrange = .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    };
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(0, l.find(1, "wrap").?.scroll[1]);
    all[1].widget.window_list.anchor.?.request = 5;
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(300 * 20, l.find(1, "wrap").?.scroll[1]);
    l.find(1, "wrap").?.scroll[1] = 40;
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(40, l.find(1, "wrap").?.scroll[1]);
    all[1].widget.window_list.anchor.?.request = 0;
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(40, l.find(1, "wrap").?.scroll[1]);
}

test "a list in a scroll box gives its top row and a jump puts its GPU shift back to zero" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    var all = [_]Node{
        fixtures.node("wrap", .container, &wrap),
        fixtures.node("list", .{ .window_list = list.flat(1000, 0) }, &wide),
    };
    adopt(&all);
    const task: Arrange = .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    };
    _ = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(0, l.rows(1, "list").?.top);
    l.scrollTo(1, "wrap", .{ 0, 2015 }, 0);
    _ = l.arrange(arena.allocator(), task);
    const rows = l.rows(1, "list").?;
    try std.testing.expectEqual(101, rows.top);
    try std.testing.expect(rows.first <= rows.top and rows.top < rows.end);
    for ([_]f32{ 2035, 2055, 9000 }, [_]usize{ 0, 4, 2 }) |to, sent| {
        l.motions.clearRetainingCapacity();
        l.scrollTo(1, "wrap", .{ 0, to }, 0);
        _ = l.arrange(arena.allocator(), task);
        try std.testing.expectEqual(sent, l.motions.items.len);
        const seen: u64 = @intFromFloat((to + 10) / 20);
        try std.testing.expectEqual(seen, l.rows(1, "list").?.top);
    }
    try std.testing.expectEqual([2]f32{ 0, 0 }, l.motions.items[0].to);
    for ([_]f32{ 100, 120, 140 }) |to| {
        l.scrollTo(1, "wrap", .{ 0, to }, 0);
        _ = l.arrange(arena.allocator(), task);
    }
    try std.testing.expectEqual(120, l.find(1, "wrap").?.base[1]);
}

test "the held rows fill the view until the asked rows arrive" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    const line: types.Style = .{ .width = 200, .height = 20 };
    var all: [62]Node = @splat(fixtures.node("line", .container, &line));
    all[0] = fixtures.node("wrap", .container, &wrap);
    all[1] = fixtures.node("list", .{ .window_list = list.flat(1000, 0) }, &wide);
    adopt(&all);
    all[1].end = all.len;
    for ([_]u64{ 0, 445, 480, 510, 900 }) |first| {
        for (all[2..], first..) |*node, at| {
            node.parent = 1;
            node.row = at;
        }
        _ = arranged(&l, arena.allocator(), &all);
        l.scrollTo(1, "wrap", .{ 0, 10_000 }, 0);
        const boxes = arranged(&l, arena.allocator(), &all);
        const view = boxes[0].rect;
        var filled: f32 = 0;
        for (boxes[2..]) |b| filled += b.rect.overlap(view).h;
        try std.testing.expectEqual(400, filled);
    }
}

test "a row in the built reach past the sight is ahead and a row in the sight is not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const row: types.Style = .{ .width = 200, .height = 20 };
    var all: [61]Node = @splat(fixtures.node("row", .container, &row));
    all[0] = fixtures.node("wrap", .container, &wrap);
    adopt(&all);
    _ = arranged(&l, arena.allocator(), &all);
    l.scrollTo(1, "wrap", .{ 0, 0 }, 0);
    const boxes = arranged(&l, arena.allocator(), &all);
    try std.testing.expect(boxes[1].shown and !boxes[1].ahead);
    try std.testing.expect(boxes[26].shown and boxes[26].ahead);
}

test "a node past the edge is shown while its ring reaches the sight" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const row: types.Style = .{ .width = 200, .height = 20 };
    const line: types.Shadow = .{ .color = @splat(1), .offset = @splat(0), .blur = 0, .spread = 1 };
    var ringed = row;
    ringed.paint = &.{ .shadow = line };
    for ([_]bool{ false, true }) |lit| {
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        var all: [41]Node = @splat(fixtures.node("row", .container, if (lit) &ringed else &row));
        all[0] = fixtures.node("wrap", .container, &wrap);
        adopt(&all);
        const boxes = arranged(&l, arena.allocator(), &all);
        try std.testing.expect(boxes[20].shown and !boxes[20].ahead);
        try std.testing.expectEqual(lit, boxes[21].shown);
        try std.testing.expect(boxes[21].ahead and !boxes[22].shown);
    }
}

test "a popup in a popup row of a sheet opens in the flow under its row" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    defer l.gpa.free(l.hover.id);
    l.screen = .{ .w = 360, .h = 780 };
    l.touch = .{ .popups = .sheet, .min_press_pt = 44, .hover = false };
    const frame: types.Style = .{ .width = 360, .height = 780 };
    const menu: types.Style = .{ .inset = .{ 0, 0, null, null }, .width = 100 };
    const line: types.Style = .{ .full_width = true, .height = 34 };
    const sub: types.Style = .{ .inset = .{ 0, 0, null, null }, .width = 200 };
    const open = fixtures.popup(true);
    var all = [_]Node{
        fixtures.node("root", .container, &frame), fixtures.node("menu", open, &menu),
        fixtures.node("row", .container, &line),   fixtures.node("pick", .container, &line),
        fixtures.node("sub", open, &sub),
    };
    const ends = [_]u32{ 5, 5, 5, 4, 5 };
    const ups = [_]u32{ types.none, 0, 1, 2, 2 };
    for (&all, ends, ups) |*n, end, up| {
        n.end = end;
        n.parent = up;
    }
    l.mark(&l.hover, 1, "row");
    const task: Arrange = .{ .scene = 1, .list = &all, .area = l.screen, .now_ns = 0 };
    const boxes = l.arrange(arena.allocator(), task);
    try std.testing.expect(boxes[1].shown and boxes[4].shown);
    try fixtures.expectRect(.{ .x = 8, .y = 714, .w = 344, .h = 58 }, boxes[1].rect);
    const row = boxes[2].rect;
    try fixtures.expectRect(.{ .x = 38, .y = row.y + row.h, .w = 308, .h = 12 }, boxes[4].rect);
    try std.testing.expect(boxes[4].rect.y + boxes[4].rect.h <= boxes[1].rect.y + boxes[1].rect.h);
    const frames = l.frames(1);
    try std.testing.expectEqual(boxes[1].own, frames[frames[boxes[4].own].parent].parent);
}

test "a button keeps min_press_pt over zoom as its least width and height at every zoom" {
    const bar: types.Style = .{ .row = true };
    for ([_]f32{ 0.75, 1, 2 }) |zoom| {
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        l.touch = .{ .min_press_pt = 44 };
        l.zoom = zoom;
        var all = [_]Node{ fixtures.node("bar", .container, &bar), fixtures.button("go") };
        adopt(&all);
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const boxes = arranged(&l, arena.allocator(), &all);
        const got = boxes[1].rect;
        try std.testing.expect(got.w >= 44 / zoom - 0.001 and got.h >= 44 / zoom - 0.001);
        try std.testing.expect(boxes[0].rect.h >= 44 / zoom - 0.001);
    }
}

test "a row with a lower fixed height takes min_press_pt from its controls and centres them" {
    const bar: types.Style = .{ .row = true, .center = true, .width = 200, .height = 28 };
    const mark: types.Style = .{ .width = 16, .height = 16 };
    for ([_]f32{ 0, 44 }, [_]f32{ 28, 44 }) |floor, want| {
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        l.touch = .{ .min_press_pt = floor };
        var all = [_]Node{
            fixtures.node("page", .container, &fixtures.plain),
            fixtures.node("bar", .container, &bar),
            fixtures.node("mark", .container, &mark),
            fixtures.button("go"),
        };
        adopt(&all);
        all[1].end = 4;
        all[2].parent, all[3].parent = .{ 1, 1 };
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const boxes = arranged(&l, arena.allocator(), &all);
        try std.testing.expectEqual(want, boxes[1].rect.h);
        try std.testing.expectEqual((want - 16) / 2, boxes[2].rect.y);
        if (floor > 0) try std.testing.expectEqual(boxes[1].rect.y, boxes[3].rect.y);
    }
}

test "a toggle keeps its painted size and gets min_press_pt as its press area" {
    const bar: types.Style = .{ .row = true };
    const off: types.Widget = .{ .toggle = .{ .label = "", .checked = false } };
    var painted: [2]Rect = undefined;
    for ([_]f32{ 0, 44 }, 0..) |floor, k| {
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        l.touch = .{ .min_press_pt = floor };
        var all = [_]Node{
            fixtures.node("bar", .container, &bar),
            fixtures.node("switch", off, &fixtures.plain),
        };
        adopt(&all);
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const got = arranged(&l, arena.allocator(), &all)[1];
        const area = got.pressArea();
        painted[k] = got.rect;
        try std.testing.expect(area.w >= floor and area.h >= floor);
        try std.testing.expect(area.x <= got.rect.x and area.y <= got.rect.y);
        try std.testing.expect(area.x + area.w >= got.rect.x + got.rect.w);
        try std.testing.expect(area.y + area.h >= got.rect.y + got.rect.h);
    }
    try fixtures.expectRect(painted[0], painted[1]);
    try std.testing.expect(painted[1].h < 44);
}

test "a node that shows only on hover is shown when the touch layout has no hover" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    l.touch = .{ .hover = false };
    l.reduced = true;
    const reveal: types.Motion = .{ .hover = .{ .opacity = .{ 0, 0.75 } } };
    const row: types.Style = .{ .width = 400, .height = 40, .motion = &reveal };
    var all = [_]Node{
        fixtures.node("list", .container, &fixtures.plain),
        fixtures.node("row", .container, &row),
    };
    adopt(&all);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    _ = arranged(&l, arena.allocator(), &all);
    const tag = tagOf(1, "row", 0);
    const seen: ?f32 = for (l.motions.items) |m| {
        if (m.tag == tag and m.property == .opacity) break m.to[0];
    } else null;
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), seen.?, 0.001);
}

test "a scene that lost its last scroll area before the rest is arranged again after it" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var all = [_]Node{
        fixtures.node("root", .container, &fixtures.plain),
        fixtures.node("row", .container, &fixtures.plain),
    };
    adopt(&all);
    _ = arranged(&l, arena.allocator(), &all);
    try l.scenes.getPtr(1).?.map.put(l.gpa, hash(0, "list"), .{});
    _ = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(null, l.find(1, "list"));
    l.rest();
    try std.testing.expectEqual(2, arranged(&l, arena.allocator(), &all).len);
}

fn leaveRoom(l: *Layout, count: u32) !void {
    try l.scenes.put(l.gpa, 1, .{});
    const map = &l.scenes.getPtr(1).?.map;
    try map.ensureTotalCapacity(l.gpa, count);
    while (map.available > count) try map.put(l.gpa, map.available, .{});
}

test "a scroll area keeps its new place when a list in it makes the map grow" {
    const follow: types.ScrollFollow = .{ .identity = "f", .enabled = true, .@"align" = 0 };
    const wrap: types.Style = .{
        .width = 200,
        .height = 400,
        .scroll_y = true,
        .scroll_follow = follow,
    };
    const fixed: types.Style = .{ .width = 200, .height = 2000 };
    for ([_]u64{ 0, 1 }) |request| {
        var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
        defer dropScenes(&l);
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        var wl = list.flat(100, 0);
        wl.anchor = .{ .request = request, .index = 40 };
        var all = [_]Node{
            fixtures.node("wrap", .container, &wrap),
            fixtures.node("list", .{ .window_list = wl }, &fixed),
        };
        adopt(&all);
        try leaveRoom(&l, 1);
        _ = arranged(&l, arena.allocator(), &all);
        try std.testing.expectEqual(800, l.find(1, "wrap").?.scroll[1]);
        try std.testing.expectEqual(request, l.find(1, "wrap").?.anchor);
    }
}

test "rows with different heights touch, and the followed row stays in the middle" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined, .reduced = true };
    defer dropScenes(&l);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const pane: types.Style = .{ .width = 200, .height = 200, .scroll_y = true, .scroll_follow = .{
        .identity = "f",
        .enabled = true,
        .@"align" = 0.5,
        .reach = true,
    } };
    const tall = [_]types.Style{
        .{ .width = 200, .height = 40 },
        .{ .width = 200, .height = 20 },
        .{ .width = 200, .height = 20 },
    };
    var names: [90][2]u8 = undefined;
    var all: [91]Node = undefined;
    all[0] = fixtures.node("lines", .{ .window_list = list.flat(90, 0) }, &pane);
    for (all[1..], &names, 0..) |*n, *name, row| {
        name.* = .{ @intCast('a' + row / 10), @intCast('0' + row % 10) };
        n.* = fixtures.node(name, .container, &tall[row % tall.len]);
        n.row = row;
    }
    adopt(&all);
    const area: Rect = .{ .x = 0, .y = 0, .w = 200, .h = 200 };
    const task: Arrange = .{ .scene = 1, .list = &all, .area = area, .now_ns = 0 };
    for ([_]u32{ 20, 4, 60 }, [_]u32{ 1, 3, 3 }) |active, turns| {
        all[0].widget.window_list.anchor = .{ .request = 0, .index = active };
        var boxes: []const Box = &.{};
        for (0..turns) |_| boxes = l.arrange(arena.allocator(), task);
        const at = boxes[active + 1].rect;
        try std.testing.expectApproxEqAbs(100, at.y + at.h / 2, 0.5);
        var end = at.y;
        for (boxes[active + 1 ..], active..) |b, row| {
            if (b.rect.y >= 200 or !b.shown) break;
            try std.testing.expectApproxEqAbs(end, b.rect.y, 0.01);
            try std.testing.expectEqual(tall[row % tall.len].height.?, b.rect.h);
            end += b.rect.h;
        }
        try std.testing.expect(end >= 200);
    }
    const e = l.find(1, "lines").?;
    e.paused = true;
    e.scroll[1] -= 700;
    const was = l.arrange(arena.allocator(), task);
    const top: usize = @intCast(l.find(1, "lines").?.rows.?.top + 1);
    const now = l.arrange(arena.allocator(), task);
    try std.testing.expect(was[top].shown and now[top].shown);
    try std.testing.expectApproxEqAbs(was[top].rect.y, now[top].rect.y, 0.5);
}

test "a list keeps its row heights when a list in a row makes the map grow" {
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer dropScenes(&l);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const follow: types.ScrollFollow = .{ .identity = "", .reach = true };
    const pane: types.Style =
        .{ .width = 200, .height = 400, .scroll_y = true, .scroll_follow = follow };
    const rows = list.flat(2, 0);
    var all = [_]Node{
        fixtures.node("list", .{ .window_list = rows }, &pane),
        fixtures.node("r0", .container, &fixtures.plain),
        fixtures.node("a", .{ .window_list = list.flat(1, 0) }, &fixtures.plain),
        fixtures.node("r1", .container, &fixtures.plain),
        fixtures.node("b", .{ .window_list = list.flat(5, 0) }, &fixtures.plain),
    };
    for (&all, [_]u32{ types.none, 0, 1, 0, 3 }, [_]u32{ 5, 3, 3, 5, 5 }) |*n, parent, end| {
        n.parent, n.end = .{ parent, end };
    }
    all[3].row = 1;
    try leaveRoom(&l, 2);
    _ = arranged(&l, arena.allocator(), &all);
    try std.testing.expectEqual(120, l.find(1, "list").?.heights.prefix(2));
}
