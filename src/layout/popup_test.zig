// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const units = @import("../units.zig");
const layout = @import("layout.zig");
const list = @import("list.zig");
const fixtures = @import("../fixtures.zig");

test "a popup pinned to the right of a bar button opens above it, ends at its right edge, fits" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.screen = .{ .w = 1000, .h = 700 };
    const bar: types.Style = .{ .row = true, .width = 1000, .height = 100 };
    const space: types.Style = .{ .width = 700, .height = 36 };
    const tool: types.Style = .{ .width = 36, .height = 36 };
    const pinned: types.Style = .{ .inset = .{ null, 0, 0, 0 } };
    const body: types.Style = .{ .width = 288, .height = 120 };
    var all = [_]types.Node{
        fixtures.node("bar", .container, &bar),
        fixtures.node("space", .container, &space),
        fixtures.node("at", .container, &tool),
        fixtures.node("pop", fixtures.popup(true), &pinned),
        fixtures.node("body", .container, &body),
        fixtures.node("tail", .container, &tool),
    };
    const ends = [_]u32{ 6, 2, 5, 5, 5, 6 };
    const ups = [_]u32{ types.none, 0, 0, 2, 3, 0 };
    for (&all, ends, ups) |*n, end, up| {
        n.end = end;
        n.parent = up;
    }
    const area: units.Rect = .{ .x = 0, .y = 600, .w = 1000, .h = 100 };
    const task: layout.Arrange = .{ .scene = 1, .list = &all, .area = area, .now_ns = 0 };
    const boxes = l.arrange(arena.allocator(), task);
    try fixtures.expectRect(.{ .x = 700, .y = 600, .w = 36, .h = 36 }, boxes[2].rect);
    try fixtures.expectRect(.{ .x = 436, .y = 462, .w = 300, .h = 132 }, boxes[3].rect);
    try std.testing.expect(boxes[3].shown and boxes[3].layer >= 100000);
    try fixtures.expectRect(l.screen, boxes[3].clip);
}

test "a popup taller than the space cuts its scrolling child and has no scroll bar of its own" {
    const controls = @import("controls.zig");
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.screen = .{ .w = 400, .h = 300 };
    const tool: types.Style = .{ .width = 36, .height = 36 };
    const pinned: types.Style = .{ .inset = .{ 0, 36, null, null } };
    const head: types.Style = .{ .width = 200, .height = 30 };
    const body: types.Style = .{ .width = 200, .scroll_y = true };
    const row: types.Style = .{ .full_width = true, .height = 1000 };
    var all = [_]types.Node{
        fixtures.node("at", .container, &tool),
        fixtures.node("pop", fixtures.popup(true), &pinned),
        fixtures.node("head", .container, &head),
        fixtures.node("body", .container, &body),
        fixtures.node("row", .container, &row),
        fixtures.node("foot", .container, &head),
    };
    const ends = [_]u32{ 6, 6, 3, 5, 5, 6 };
    const ups = [_]u32{ types.none, 0, 1, 1, 3, 1 };
    for (&all, ends, ups) |*n, end, up| n.end, n.parent = .{ end, up };
    const area: units.Rect = .{ .w = 36, .h = 36 };
    const task: layout.Arrange = .{ .scene = 1, .list = &all, .area = area, .now_ns = 0 };
    const boxes = l.arrange(arena.allocator(), task);
    try std.testing.expectEqual(@as(f32, 300), boxes[1].rect.h);
    try std.testing.expectEqual(@as(f32, 228), boxes[3].rect.h);
    try std.testing.expectEqual(@as(f32, 264), boxes[5].rect.y);
    try std.testing.expect(controls.barThumb(&all[1], &boxes[1], 1) == null);
    try std.testing.expect(controls.barThumb(&all[3], &boxes[3], 1) != null);
}

test "a turned box gets its own frame that turns it clockwise about its centre" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const frame: types.Style = .{ .width = 200, .height = 100 };
    const art: types.Style = .{
        .width = 84,
        .height = 84,
        .inset = .{ null, null, -10, -18 },
        .rotation = 90,
    };
    const flat: types.Style = .{ .width = 84, .height = 84 };
    var all = [_]types.Node{
        fixtures.node("root", .container, &frame),
        fixtures.node("a", .container, &art),
        fixtures.node("b", .container, &flat),
    };
    all[0].end = 3;
    all[1].parent = 0;
    all[1].end = 2;
    all[2].parent = 0;
    all[2].end = 3;
    const area: units.Rect = .{ .x = 0, .y = 0, .w = 400, .h = 500 };
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = area,
        .now_ns = 0,
    });
    try fixtures.expectRect(.{ .x = 126, .y = 34, .w = 84, .h = 84 }, boxes[1].rect);
    try std.testing.expect(boxes[1].own != boxes[1].frame);
    const want = [6]f32{ 0, 1, -1, 0, 168, 76 };
    const got = l.frames(1)[boxes[1].own].pivot;
    for (want, got) |w, g| try std.testing.expectApproxEqAbs(w, g, 0.0001);
    try std.testing.expectEqual(boxes[2].frame, boxes[2].own);
}

test "a turned box lands on the same device pixels at two sub-pixel origins" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.scale = 2;
    const frame: types.Style = .{ .width = 200, .height = 100 };
    const art: types.Style = .{
        .width = 84,
        .height = 84,
        .inset = .{ null, null, -10, -18 },
        .rotation = 14,
    };
    const flat: types.Style = .{ .width = 84, .height = 84 };
    var all = [_]types.Node{
        fixtures.node("root", .container, &frame),
        fixtures.node("a", .container, &art),
        fixtures.node("b", .container, &flat),
    };
    all[0].end = 3;
    all[1].parent = 0;
    all[1].end = 2;
    all[2].parent = 0;
    all[2].end = 3;
    const r = std.math.degreesToRadians(@as(f32, 14));
    const want = [6]f32{ @cos(r), @sin(r), -@sin(r), @cos(r), 168, 76 };
    var flat_x: [2]f32 = undefined;
    for ([2]f32{ 0.05, 0.2 }, [2]u32{ 1, 2 }, &flat_x) |origin, scene, *x| {
        const area: units.Rect = .{ .x = origin, .y = origin, .w = 400, .h = 500 };
        const task: layout.Arrange = .{ .scene = scene, .list = &all, .area = area, .now_ns = 0 };
        const boxes = l.arrange(arena.allocator(), task);
        try fixtures.expectRect(.{ .x = 126, .y = 34, .w = 84, .h = 84 }, boxes[1].rect);
        const got = l.frames(scene)[boxes[1].own].pivot;
        for (want, got) |w, g| try std.testing.expectApproxEqAbs(w, g, 0.0001);
        x.* = boxes[2].rect.x;
    }
    try std.testing.expectApproxEqAbs(0.15, flat_x[1] - flat_x[0], 0.0001);
}

test "a custom widget participates in layout measurement and variable-height window list" {
    const Custom = struct {
        fn measure(ctx: ?*const anyopaque, avail: [2]f32) [2]f32 {
            const h: *const f32 = @ptrCast(@alignCast(ctx.?));
            return .{ avail[0], h.* };
        }
        fn draw(
            _: ?*const anyopaque,
            _: *@import("../paint/paint.zig").Painter,
            _: *@import("../text/text.zig").Text,
            _: units.Rect,
            _: types.State,
        ) void {}
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const h0: f32 = 40;
    const h1: f32 = 120;
    const h2: f32 = 60;
    var wl = @import("list.zig").flat(3, 0);
    wl.estimate = 30;
    const follow: types.ScrollFollow = .{ .identity = "", .reach = true };
    const wrap: types.Style =
        .{ .width = 300, .height = 400, .scroll_y = true, .gap = 10, .scroll_follow = follow };
    const w0: types.Widget = .{
        .custom = .{ .context = &h0, .measure = Custom.measure, .draw = Custom.draw },
    };
    const w1: types.Widget = .{
        .custom = .{ .context = &h1, .measure = Custom.measure, .draw = Custom.draw },
    };
    const w2: types.Widget = .{
        .custom = .{ .context = &h2, .measure = Custom.measure, .draw = Custom.draw },
    };
    var all = [_]types.Node{
        fixtures.node("list", .{ .window_list = wl }, &wrap),
        fixtures.node("r0", w0, &fixtures.plain),
        fixtures.node("r1", w1, &fixtures.plain),
        fixtures.node("r2", w2, &fixtures.plain),
    };
    all[0].end = 4;
    for (all[1..], 0..) |*n, idx| {
        n.parent = 0;
        n.end = @intCast(idx + 2);
        n.row = idx;
    }
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 300, .h = 400 },
        .now_ns = 0,
    });
    try fixtures.expectRect(.{ .x = 0, .y = 200, .w = 300, .h = 40 }, boxes[1].rect);
    try fixtures.expectRect(.{ .x = 0, .y = 250, .w = 300, .h = 120 }, boxes[2].rect);
    try fixtures.expectRect(.{ .x = 0, .y = 380, .w = 300, .h = 60 }, boxes[3].rect);
    try std.testing.expectApproxEqAbs(@as(f32, 640), boxes[0].content[1], 0.01);
}

fn adopt(all: []types.Node) void {
    all[0].end = @intCast(all.len);
    for (all[1..], 1..) |*n, idx| {
        n.parent = 0;
        n.end = @intCast(idx + 1);
    }
}

test "a centered column puts its child in the middle of both axes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const frame: types.Style = .{ .width = 200, .height = 100, .center = true };
    const inner: types.Style = .{ .width = 50, .height = 20 };
    var all = [_]types.Node{
        fixtures.node("root", .container, &frame),
        fixtures.node("a", .container, &inner),
    };
    adopt(&all);
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    });
    try fixtures.expectRect(.{ .x = 75, .y = 40, .w = 50, .h = 20 }, boxes[1].rect);
}

test "a popup with a width takes its place in a centered row and opens there" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const frame: types.Style = .{ .row = true, .center = true, .width = 300, .height = 100 };
    const popup = fixtures.popup(true);
    const sized: types.Style = .{ .width = 100, .height = 0 };
    const space: types.Style = .{ .width = 60, .height = 20 };
    var all = [_]types.Node{
        fixtures.node("root", .container, &frame),
        fixtures.node("p", popup, &sized),
        fixtures.node("s", .container, &space),
    };
    adopt(&all);
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    });
    try fixtures.expectRect(.{ .x = 70, .y = 50, .w = 232, .h = 12 }, boxes[1].rect);
}

test "a panel of a narrow button near the right edge ends at the right edge of the button" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const bar: types.Style = .{ .row = true, .width = 400, .height = 500 };
    const space: types.Style = .{ .width = 330, .height = 30 };
    const tool: types.Style = .{ .width = 30, .height = 30 };
    const pane: types.Style = .{ .inset = .{ 0, 30, null, null }, .width = 232, .height = 0 };
    var all = [_]types.Node{
        fixtures.node("root", .container, &bar),
        fixtures.node("space", .container, &space),
        fixtures.node("tool", .container, &tool),
        fixtures.node("pop", fixtures.popup(true), &pane),
    };
    const ends = [_]u32{ 4, 2, 4, 4 };
    const ups = [_]u32{ types.none, 0, 0, 2 };
    for (&all, ends, ups) |*n, end, up| {
        n.end = end;
        n.parent = up;
    }
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &all,
        .area = .{ .x = 0, .y = 0, .w = 400, .h = 500 },
        .now_ns = 0,
    });
    try fixtures.expectRect(.{ .x = 128, .y = 30, .w = 232, .h = 12 }, boxes[3].rect);
    try std.testing.expectEqual(boxes[2].rect.x + boxes[2].rect.w, boxes[3].rect.x + 232);
}

const Placed = struct { panel: units.Rect, clip: units.Rect, view: units.Rect, last: units.Rect };

fn sheetOf(screen: units.Rect, insets: [4]f32, keyboard: units.Rect, tall: f32) !Placed {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.screen = screen;
    l.insets = insets;
    l.keyboard = keyboard;
    l.touch = .{ .popups = .sheet, .min_press_pt = 44, .hover = false };
    const bar: types.Style = .{ .row = true, .width = screen.w, .height = 40 };
    const tool: types.Style = .{ .width = 36, .height = 36 };
    const pinned: types.Style = .{ .inset = .{ 0, 0, null, null } };
    const body: types.Style = .{ .width = 288, .max_height = tall, .scroll_y = true };
    const row: types.Style = .{ .full_width = true, .height = 1000 };
    var all = [_]types.Node{
        fixtures.node("bar", .container, &bar),
        fixtures.node("at", .container, &tool),
        fixtures.node("pop", fixtures.popup(true), &pinned),
        fixtures.node("body", .container, &body),
        fixtures.node("row", .container, &row),
    };
    const ups = [_]u32{ types.none, 0, 1, 2, 3 };
    for (&all, ups) |*n, up| {
        n.end = 5;
        n.parent = up;
    }
    const task: layout.Arrange = .{ .scene = 1, .list = &all, .area = screen, .now_ns = 0 };
    _ = l.arrange(arena.allocator(), task);
    l.scrollTo(1, "body", .{ 0, 1000 }, 0);
    const boxes = l.arrange(arena.allocator(), task);
    try std.testing.expect(boxes[2].shown);
    const view = l.frames(1)[boxes[3].frame].clip.?;
    return .{ .panel = boxes[2].rect, .clip = boxes[2].clip, .view = view, .last = boxes[4].rect };
}

test "a root popup in sheet mode sits centred at the bottom of the space at every space size" {
    const none: [4]f32 = @splat(0);
    const phone: units.Rect = .{ .w = 360, .h = 780 };
    try fixtures.expectRect(
        .{ .x = 8, .y = 640, .w = 344, .h = 132 },
        (try sheetOf(phone, none, .{}, 120)).panel,
    );
    const tall: units.Rect = .{ .w = 402, .h = 874 };
    try fixtures.expectRect(
        .{ .x = 8, .y = 700, .w = 386, .h = 132 },
        (try sheetOf(tall, .{ 62, 0, 34, 0 }, .{}, 120)).panel,
    );
    const wide: units.Rect = .{ .w = 900, .h = 400 };
    try fixtures.expectRect(
        .{ .x = 210, .y = 104, .w = 480, .h = 288 },
        (try sheetOf(wide, none, .{}, 400)).panel,
    );
    const keys: units.Rect = .{ .x = 0, .y = 480, .w = 360, .h = 300 };
    try fixtures.expectRect(
        .{ .x = 8, .y = 340, .w = 344, .h = 132 },
        (try sheetOf(phone, .{ 0, 0, 34, 0 }, keys, 120)).panel,
    );
}

test "a sheet taller than the space shows whole above the bottom inset and scrolls inside" {
    const phone: units.Rect = .{ .w = 402, .h = 874 };
    const got = try sheetOf(phone, .{ 62, 0, 34, 0 }, .{}, 1000);
    const h = @round(0.72 * (874.0 - 62 - 34));
    try fixtures.expectRect(.{ .x = 8, .y = 832 - h, .w = 386, .h = h }, got.panel);
    try std.testing.expectEqual(got.panel, got.clip.overlap(got.panel));
    try fixtures.expectRect(.{ .x = 8, .y = 838 - h, .w = 386, .h = h - 12 }, got.view);
    try std.testing.expectApproxEqAbs(got.view.y + got.view.h, got.last.y + got.last.h, 0.01);
}

test "a phone scene at rest keeps its layout, only the scene of a pulled sheet gets a new one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.screen = .{ .w = 360, .h = 780 };
    l.touch = .{ .popups = .sheet, .min_press_pt = 44, .hover = false };
    const frame: types.Style = .{ .width = 360, .height = 780, .drag_close = true };
    const pinned: types.Style = .{ .inset = .{ 0, 0, null, null } };
    const line: types.Style = .{ .full_width = true, .height = 34 };
    const Case = struct { open: bool, key: []const u8, moved: ?usize };
    const cases = [_]Case{
        .{ .open = true, .key = "pop", .moved = 1 },
        .{ .open = false, .key = "page", .moved = 0 },
        .{ .open = false, .key = "other", .moved = null },
    };
    for (cases, 1..) |case, scene| {
        var all = [_]types.Node{
            fixtures.node("page", .container, &frame),
            fixtures.node("pop", fixtures.popup(case.open), &pinned),
            fixtures.node("row", .container, &line),
        };
        for (&all, [_]u32{ types.none, 0, 1 }) |*n, up| n.end, n.parent = .{ 3, up };
        const id: u32 = @intCast(scene);
        const task: layout.Arrange =
            .{ .scene = id, .list = &all, .area = l.screen, .now_ns = 0 };
        const rest = l.arrange(arena.allocator(), task);
        const base = list.settled(l, id, &all, rest).base;
        try std.testing.expect(base != 0);
        try std.testing.expectEqual(base, list.settled(l, id, &all, rest).base);
        l.sheet.open(100);
        l.sheet.key = layout.hash(0, case.key);
        l.sheet.drag(30);
        const at = case.moved orelse {
            try std.testing.expectEqual(base, list.settled(l, id, &all, rest).base);
            continue;
        };
        try std.testing.expect(base != list.settled(l, id, &all, rest).base);
        const down = l.arrange(arena.allocator(), task);
        try std.testing.expectEqual(rest[at].rect.y + 30, down[at].rect.y);
        const held = list.settled(l, id, &all, down).base;
        try std.testing.expect(held != 0);
        l.sheet.close();
        try std.testing.expect(held != list.settled(l, id, &all, down).base);
    }
}
