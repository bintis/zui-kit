// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const app = @import("app.zig");
const types = @import("types.zig");
const tokens = @import("tokens.zig");
const units = @import("units.zig");
const features = @import("features.zig");
const window = @import("window/window.zig");
const paint = @import("paint/paint.zig");
const text_module = @import("text/text.zig");
const layout_module = @import("layout/layout.zig");
const interact_module = @import("interact/interact.zig");
const pointer = @import("interact/pointer.zig");
const fixtures = @import("fixtures.zig");

const Allocator = std.mem.Allocator;
const CloseReason = app.CloseReason;
const Driver = app.Driver;
const Host = app.Host;
const Style = app.Style;
const blank_frame_ms = app.blank_frame_ms;
const look_ns = app.look_ns;
const lookOf = app.lookOf;
const never = app.never;
const release_ms = app.release_ms;
const wallMs = app.wallMs;
const wantedSize = app.wantedSize;

const StubHost = struct {
    styled: bool = true,
    next_ms: ?i64 = null,
    timed_hits: u32 = 0,
    closed: ?CloseReason = null,
    phase: ?window.Lifecycle = null,

    fn host(h: *StubHost) Host {
        return .{
            .context = h,
            .compose = compose,
            .style = style,
            .close = close,
            .timed = timed,
            .lifecycle = lifecycle,
        };
    }

    fn lifecycle(raw: *anyopaque, phase: window.Lifecycle) void {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        h.phase = phase;
    }

    fn compose(
        _: *anyopaque,
        _: Allocator,
        _: units.Rect,
        _: u64,
        _: *std.ArrayList(interact_module.Scene),
    ) Allocator.Error!void {}

    fn style(raw: *anyopaque) ?Style {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        return if (h.styled) .{} else null;
    }

    fn close(raw: *anyopaque, reason: CloseReason) void {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        h.closed = reason;
    }

    fn timed(raw: *anyopaque, now: i64) ?i64 {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        if (h.next_ms) |at| if (at <= now) {
            h.timed_hits += 1;
            return null;
        };
        return h.next_ms;
    }
};

test "a liquid look is flat with the standard motions until the glass pipeline is warm" {
    var stage: @FieldType(paint.Painter, "stage") = .{};
    const wet = tokens.look.liquid;
    if (comptime features.active.glass) {
        const cold = lookOf(&stage, wet);
        try std.testing.expectEqual(tokens.Material.flat, cold.material);
        try std.testing.expectEqual(tokens.MotionTable.standard, cold.motion);
        try std.testing.expectEqualDeep(wet.shadows, cold.shadows);
        stage.ready = true;
    }
    try std.testing.expectEqualDeep(wet, lookOf(&stage, wet));
    try std.testing.expectEqualDeep(tokens.look.light, lookOf(&stage, tokens.look.light));
}

test "a window that fits its content gets the size of the content from each size before it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    defer lay.scratch.deinit();
    const across: types.Style = .{ .row = true, .gap = 1, .padding = .{ 2, 2 } };
    const down: types.Style = .{ .gap = 1, .padding = .{ 2, 2 } };
    const left: types.Style = .{ .width = 300, .gap = 1 };
    const bar: types.Style = .{ .full_width = true, .height = 64 };
    const lyrics: types.Style = .{ .full_width = true, .min_height = 362, .grow = 1 };
    const queue: types.Style = .{
        .width = 320,
        .full_width = true,
        .height_percent = 100,
        .min_height = 427,
        .grow = 1000000,
    };
    const State = struct { lyrics: bool, queue: ?[2]f32, w: f32, h: f32 };
    const both: State = .{ .lyrics = true, .queue = .{ 303, 2 }, .w = 625, .h = 431 };
    const below: State = .{ .lyrics = false, .queue = .{ 2, 67 }, .w = 324, .h = 496 };
    const alone: State = .{ .lyrics = true, .queue = null, .w = 304, .h = 431 };
    const none: State = .{ .lyrics = false, .queue = null, .w = 304, .h = 68 };
    for ([_]f32{ 1, 1.1, 1.25, 1.7, 2 }) |zoom| {
        var area: units.Rect = .{ .w = 625, .h = 431 };
        for ([_]State{ both, below, both, alone, both, below, none, alone, none, both }) |state| {
            const root = if (state.lyrics) &across else &down;
            var list: [5]types.Node = undefined;
            var n: u32 = 0;
            for (
                [_]*const types.Style{ root, &left, &bar, &lyrics, &queue },
                [_][]const u8{ "root", "left", "bar", "lyrics", "queue" },
                [_]u32{ types.none, 0, 1, 1, 0 },
                [_]bool{ true, true, true, state.lyrics, state.queue != null },
            ) |style, id, parent, shown| if (shown) {
                list[n] = fixtures.node(id, .container, style);
                list[n].parent = parent;
                n += 1;
                list[n - 1].end = n;
            };
            list[0].end = n;
            list[1].end = 3 + @as(u32, @intFromBool(state.lyrics));
            const scene: interact_module.Scene = .{ .id = 1, .list = list[0..n], .boxes = &.{} };
            for (0..2) |_| {
                const size = wantedSize(&lay, a, scene, area, 0);
                try fixtures.expectRect(.{ .w = state.w, .h = state.h }, size);
                area.w = @ceil(size.w * zoom - 0.001) / zoom;
                area.h = @ceil(size.h * zoom - 0.001) / zoom;
            }
            const task: layout_module.Arrange =
                .{ .scene = 1, .list = scene.list, .area = area, .now_ns = 0 };
            const spot = lay.arrange(a, task)[n - 1].rect;
            const at = state.queue orelse continue;
            try std.testing.expectEqual(at, [2]f32{ spot.x, spot.y });
        }
    }
    const wide: types.Style = .{ .full_width = true, .height_percent = 100 };
    const filled = [_]types.Node{fixtures.node("root", .container, &wide)};
    const scene: interact_module.Scene = .{ .id = 1, .list = &filled, .boxes = &.{} };
    const area: units.Rect = .{ .w = 625, .h = 431 };
    try fixtures.expectRect(area, wantedSize(&lay, a, scene, area, 0));
}

test "a press, and a move in a motion, draws at once, frames wait, a press closes an overlay" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var clock: loop.ManualClock = .{};
    var events: loop.Loop = try .init(std.testing.allocator, .{ .clock = .{ .manual = &clock } });
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 1 }),
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var texts: text_module.Text = .{
        .gpa = a,
        .fonts = try .init(a),
        .atlas = .{ .gpa = a, .painter = &painter, .fonts = undefined },
        .scratch = .init(a),
        .buffer = undefined,
        .painter = &painter,
    };
    defer texts.fonts.deinit();
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var touch = fixtures.interact(a, .{
        .win = &win,
        .painter = &painter,
        .texts = &texts,
        .layout = &lay,
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .text = &texts,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = false,
    };
    d.pacer.gap_ns = std.time.ns_per_s;
    d.pacer.at_ns = units.clock(.MONOTONIC);
    d.rest_timer = try d.events.addTimer(.init(&events, loop.Loop.stop));
    d.change_timer = try d.events.addTimer(.init(&d, Driver.timed));
    defer d.events.removeTimer(d.change_timer);
    d.onEvent(.{ .press = .{ .x = 4, .y = 4, .button = 1 } });
    d.onEvent(.{ .release = .{ .x = 4, .y = 4, .button = 1 } });
    try std.testing.expect(!d.stale and win.draw_now);
    const inside_gap_ns = d.pacer.at_ns;
    try std.testing.expect(touch.input_ns > inside_gap_ns and d.tap_ns == touch.input_ns);
    try std.testing.expectEqual(@as(u64, std.math.maxInt(u64)), touch.hold_ns);
    touch.arrival, touch.stale, win.frame_wanted = .{ false, false, false };
    d.frame(inside_gap_ns);
    try std.testing.expect(!win.frame_wanted);
    try std.testing.expectEqual(inside_gap_ns, d.pacer.at_ns);
    touch.input_ns, d.fed_ns = .{ inside_gap_ns, inside_gap_ns };
    d.frame(d.pacer.at_ns + std.time.ns_per_ms);
    try std.testing.expect(win.frame_wanted);
    try std.testing.expectEqual(inside_gap_ns, d.pacer.at_ns);
    clock.advance(loop.ceilMs(d.pacer.gap_ns - std.time.ns_per_ms) * std.time.ns_per_ms - 1);
    try std.testing.expect(events.waitMs() == -1);
    clock.advance(1);
    try std.testing.expect(events.waitMs() == 0);
    var anchor = "menu".*;
    d.overlay = .{ .list = &.{}, .anchor_scene = 1, .anchor_id = &anchor };
    d.onEvent(.{ .press = .{ .x = 4, .y = 4, .button = 1 } });
    try std.testing.expect(d.overlay == null and win.frame_wanted and win.draw_now);
    const menu_ns = d.pacer.at_ns;
    d.stale = false;
    d.frame(touch.input_ns);
    try std.testing.expect(d.pacer.at_ns > menu_ns);
    d.pacer.gap_ns = 4 * std.time.ns_per_ms;
    const slot_ns = d.pacer.at_ns + d.pacer.gap_ns;
    touch.arrival = false;
    d.frame(slot_ns + 1_600_000);
    try std.testing.expectEqual(slot_ns, d.pacer.at_ns);
    d.frame(slot_ns + 2_000_000);
    try std.testing.expectEqual(slot_ns, d.pacer.at_ns);
    touch.arrival = false;
    d.frame(slot_ns + 4_170_000);
    try std.testing.expectEqual(slot_ns + d.pacer.gap_ns, d.pacer.at_ns);
    touch.input_ns = d.pacer.at_ns;
    d.frame(touch.input_ns + std.time.ns_per_ms);
    try std.testing.expectEqual(touch.input_ns + std.time.ns_per_ms, d.pacer.at_ns);
    const idle_ns = d.pacer.at_ns + std.time.ns_per_min;
    touch.arrival = false;
    d.frame(idle_ns);
    try std.testing.expectEqual(idle_ns - d.pacer.gap_ns, d.pacer.at_ns);
    const held_ns = d.pacer.at_ns;
    touch.arrival = false;
    touch.waiting = true;
    touch.input_ns = units.clock(.MONOTONIC) + std.time.ns_per_hour;
    const first_ns = touch.input_ns + look_ns - look_ns / 5 * 2;
    for ([_]u64{ 0, std.time.ns_per_s, look_ns - 1 }, [_]u64{ 0, 0, 1 }) |period_ns, sooner_ns| {
        lay.lead_ns, touch.hold_ns, d.due_ns = .{ period_ns, 1, never };
        win.draw_now = false;
        d.frame(touch.input_ns);
        try std.testing.expect(win.draw_now and d.due_ns == first_ns - sooner_ns);
        try std.testing.expectEqual(d.due_ns, touch.hold_ns);
        try std.testing.expectEqual(held_ns, d.pacer.at_ns);
    }
    touch.waiting = false;
    d.frame(touch.hold_ns + std.time.ns_per_hour);
    try std.testing.expect(d.pacer.at_ns > held_ns and d.due_ns == never);
    win.frame_wanted = false;
    d.stale, touch.arrival = .{ false, false };
    painter.shown.more, painter.shown.step_ns = .{ false, 9 * std.time.ns_per_ms };
    const step_at_ns = units.clock(.MONOTONIC);
    d.settle(true, idle_ns, step_at_ns);
    try std.testing.expect(!win.frame_wanted);
    try std.testing.expectEqual(step_at_ns + 9 * std.time.ns_per_ms, d.due_ns);
    d.due_ns = 1;
    d.timed();
    try std.testing.expect(win.frame_wanted and d.due_ns == never);
    lay.lead_ns = std.time.ns_per_hour;
    touch.scenes = &.{.{ .id = 1, .list = &.{}, .boxes = &.{} }};
    for ([_]bool{ false, true, false }, [_]u64{ never, never, touch.input_ns }) |waiting, tap_ns| {
        win.draw_now = false;
        touch.waiting, d.tap_ns = .{ waiting, tap_ns };
        d.requestFrame();
        try std.testing.expectEqual(waiting or tap_ns != never, win.draw_now);
    }
    d.tap_ns, touch.lack_ns = .{ never, 1 };
    for ([_]u64{ never, touch.input_ns }) |fed_ns| {
        win.draw_now, d.fed_ns = .{ false, fed_ns };
        d.requestFrame();
        try std.testing.expectEqual(fed_ns == never, win.draw_now);
    }
    touch.lack_ns = 0;
    touch.scenes = &.{};
    const drawn_ns = d.pacer.at_ns;
    d.stale = false;
    touch.arrival = false;
    touch.waiting = false;
    touch.gap_ns = 0;
    touch.input_ns = units.clock(.MONOTONIC);
    d.fed_ns = touch.input_ns;
    lay.lead_ns = std.time.ns_per_hour;
    win.frame_wanted = false;
    d.frame(drawn_ns + std.time.ns_per_min);
    try std.testing.expect(win.frame_wanted and d.pacer.at_ns == drawn_ns);
    touch.input_ns += 1;
    d.frame(drawn_ns + std.time.ns_per_min);
    try std.testing.expect(d.pacer.at_ns > drawn_ns);
    const input_ns = touch.input_ns;
    touch.drag.axis, lay.lead_ns = .{ 1, std.time.ns_per_s };
    for ([_]bool{ true, false }) |arrival| {
        touch.input_ns = units.clock(.MONOTONIC) - 2 * lay.lead_ns;
        d.fed_ns, touch.arrival, d.stale = .{ touch.input_ns, arrival, false };
        const at_ns = d.pacer.at_ns;
        d.frame(at_ns + std.time.ns_per_min);
        try std.testing.expectEqual(arrival, d.pacer.at_ns == at_ns);
    }
    touch.drag.axis, lay.lead_ns, touch.input_ns = .{ null, std.time.ns_per_hour, input_ns };
    const edge_ns = d.pacer.at_ns;
    d.fed_ns = touch.input_ns;
    touch.drag.local = true;
    d.frame(edge_ns + std.time.ns_per_min);
    try std.testing.expect(d.pacer.at_ns > edge_ns);
    for ([_]u64{ never, touch.input_ns, never }, [_]bool{ true, true, false }) |fed_ns, whole| {
        painter.canvas.target.whole = whole;
        d.fed_ns = fed_ns;
        d.due_ns = never;
        d.stale = false;
        touch.arrival = false;
        painter.shown = .{ .drawn = false, .more = true, .instances = 0, .draws = 0 };
        d.settle(false, touch.input_ns, touch.input_ns);
        try std.testing.expectEqual(whole and fed_ns == never, d.due_ns != never);
    }
    lay.busy, win.frame_wanted = .{ true, false };
    d.stale = false;
    d.settle(false, touch.input_ns, touch.input_ns);
    try std.testing.expect(d.stale and win.frame_wanted and events.waitMs() == -1);
    lay.busy, d.stale = .{ false, false };
    for ([_]u64{ 360, 240, 144, 120, 60 }) |rate| {
        lay.lead_ns = std.time.ns_per_s / rate;
        painter.shown = .{ .drawn = true, .more = true, .instances = 0, .draws = 0 };
        d.due_ns, win.frame_wanted = .{ never, false };
        const begun = units.clock(.MONOTONIC);
        d.settle(true, begun, begun);
        try std.testing.expect(win.frame_wanted and d.due_ns == never);
    }
    lay.owing = true;
    d.settle(true, touch.input_ns, touch.input_ns);
    try std.testing.expect(d.stale and lay.stale);
    lay.owing, lay.stale, d.stale = .{ false, false, false };
    touch.arrival = false;
    painter.shown.more, painter.shown.step_ns = .{ false, 9 * std.time.ns_per_ms };
    for ([_]interact_module.Images.Why{ .motion, .view, .hover }) |why| {
        d.images.next, d.rested, d.rest_ns = .{ why, true, touch.input_ns };
        d.settle(true, touch.input_ns, touch.input_ns);
        try std.testing.expectEqual(why != .hover, d.rested);
    }
    for ([_]u64{ 240, 60 }, [_]u64{ 15, 4 }) |rate, count| {
        lay.lead_ns = std.time.ns_per_s / rate;
        painter.shown.step_ns, painter.turns = .{ never, true };
        d.due_ns, d.images.next, win.frame_wanted = .{ never, .hover, false };
        const begun = units.clock(.MONOTONIC);
        d.settle(true, begun, begun);
        try std.testing.expect(!win.frame_wanted);
        try std.testing.expectEqual(d.pacer.beat_ns + count * lay.lead_ns, d.due_ns);
        const armed = &events.timers[d.change_timer.index].timer.?.due;
        try std.testing.expectEqual(begun, armed.*.?.ns);
        for ([_]u64{ never, begun + 1 }) |next_ns| {
            d.images.next, d.next_ns = .{ .motion, next_ns };
            d.settle(true, begun, begun);
            try std.testing.expectEqual(@min(d.due_ns, next_ns), armed.*.?.ns);
        }
    }
    touch.stale, d.due_ns = .{ false, 1 };
    d.timed();
    try std.testing.expect(win.frame_wanted and d.due_ns == never);
    if (@hasField(window.Window, "turning")) {
        try std.testing.expect(win.turning);
        d.window.requestFrame(0);
        try std.testing.expect(!win.turning);
    }
    painter.turns, win.frame_wanted = .{ false, false };
    painter.shown.step_ns, d.due_ns = .{ never, never };
    touch.input_ns += 1;
    const paced_ns = d.pacer.at_ns;
    d.frame(paced_ns + std.time.ns_per_min);
    try std.testing.expect(d.pacer.at_ns > paced_ns and d.due_ns == never);
    for ([_]bool{ false, true }) |composes| {
        d.stale, touch.stale, d.widened = .{ composes, false, true };
        touch.input_ns += 1;
        d.frame(d.pacer.at_ns + std.time.ns_per_min);
        try std.testing.expectEqual(!composes, d.widened);
    }
    for ([_]u64{ touch.input_ns, never }) |fed_ns| {
        d.stale, d.tap_ns, d.fed_ns = .{ true, touch.input_ns, fed_ns };
        d.frame(touch.input_ns + 2 * @max(lay.lead_ns, look_ns));
        try std.testing.expectEqual(fed_ns != never, painter.answers);
    }
    d.due_ns, win.frame_wanted = .{ 1, false };
    d.timed();
    try std.testing.expect(win.frame_wanted and d.due_ns == never);
    touch.passing, touch.stale, d.stale = .{ true, false, true };
    touch.arrival = false;
    win.frame_wanted = false;
    const still: window.Scroll = .{
        .x = 4,
        .y = 4,
        .dx = 0,
        .dy = 0,
        .lines = @splat(0),
        .wheel = true,
        .modifiers = .{},
    };
    d.onEvent(.{ .scroll = still });
    try std.testing.expect(d.moves.inputs == 0 and touch.stale and !d.stale);
    const page = painter.canvas.scene(0);
    const frames = painter.canvas.atlas.textures.frame;
    page.fresh = false;
    try std.testing.expect(d.paintAhead(units.clock(.MONOTONIC)));
    try std.testing.expect(page.fresh and !touch.stale and !d.stale and !painter.ahead);
    try std.testing.expectEqual(frames, painter.canvas.atlas.textures.frame);
    const Why = interact_module.Images.Why;
    const Case = struct { more: bool, step_ns: u64, last: Why, asks: bool, turns: bool = false };
    for ([_]Case{
        .{ .more = false, .step_ns = never, .last = .motion, .asks = true, .turns = true },
        .{ .more = false, .step_ns = never, .last = .motion, .asks = false },
        .{ .more = true, .step_ns = never, .last = .motion, .asks = true },
        .{ .more = false, .step_ns = std.time.ns_per_ms, .last = .paint, .asks = true },
        .{ .more = true, .step_ns = never, .last = .hover, .asks = false },
    }) |case| {
        painter.shown.more, painter.shown.step_ns = .{ case.more, case.step_ns };
        d.images.last, touch.hover_ns, painter.turns = .{ case.last, 0, case.turns };
        win.draw_now, win.frame_wanted = .{ false, false };
        d.onEvent(.{ .motion = .{ .x = 4, .y = 4 } });
        try std.testing.expectEqual(case.asks, win.draw_now and win.frame_wanted);
        try std.testing.expectEqual(case.asks, touch.hover_ns != 0);
        try std.testing.expectEqual(case.asks, d.images.unseen_ns == 0);
    }
}

test "a rest after new input waits one rest delay, starts at the first step and does no work" {
    var clock: loop.ManualClock = .{};
    var events: loop.Loop = try .init(std.testing.allocator, .{ .clock = .{ .manual = &clock } });
    defer events.deinit();
    var touch = fixtures.interact(std.testing.allocator, .{});
    touch.input_ns = 20;
    const handle = loop.EventLoop.from(&events);
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = std.testing.allocator,
        .events = handle,
        .host = stub.host(),
        .interact = &touch,
        .frame_arena = .init(std.testing.allocator),
        .event_arena = .init(std.testing.allocator),
        .overlay_arena = .init(std.testing.allocator),
        .rest_timer = try handle.addTimer(.init(&events, loop.Loop.stop)),
        .rest_ns = 10,
        .rest_step = 2,
    };
    d.rest();
    try std.testing.expectEqual(@as(u64, 20), d.rest_ns);
    try std.testing.expectEqual(@as(u8, 0), d.rest_step);
    try std.testing.expectEqual(@as(i32, -1), events.waitMs());
    clock.advance(@as(u64, features.active.rest_ms) * std.time.ns_per_ms);
    try std.testing.expectEqual(@as(i32, 0), events.waitMs());
}

test "a wider area at rest waits for rows not held yet, no answer and a new input end the wait" {
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    const row: types.Style = .{ .width = 200, .height = 20 };
    for ([_]u32{ 20, 20, 200 }, [_]bool{ false, true, false }) |held, moved| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var clock: loop.ManualClock = .{};
        var events: loop.Loop =
            try .init(std.testing.allocator, .{ .clock = .{ .manual = &clock } });
        defer events.deinit();
        var win = try fixtures.idleWindow(&events);
        var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
        defer lay.scratch.deinit();
        const listed: types.Widget = .{ .window_list = .{
            .generation = 1,
            .total = 1000,
            .ranges = &.{.{ .start = 0, .len = held }},
            .estimate = 20,
            .rows = 0,
            .anchor = null,
        } };
        var list: [22]types.Node = @splat(fixtures.node("row", .container, &row));
        list[0] = fixtures.node("wrap", .container, &wrap);
        list[1] = fixtures.node("list", listed, &wide);
        for (list[1..], 1..) |*node, at| {
            node.parent = @intFromBool(at > 1);
            node.end = if (at > 1) @intCast(at + 1) else list.len;
            node.row = at -| 2;
        }
        list[0].end = list.len;
        const area: units.Rect = .{ .x = 0, .y = 0, .w = 400, .h = 500 };
        const boxes = lay.arrange(a, .{ .scene = 1, .list = &list, .area = area, .now_ns = 0 });
        lay.stale = false;
        var page: pointer.Stub = .{ .rules = &.{} };
        const handler = page.handler();
        var touch = fixtures.interact(a, .{ .win = &win, .layout = &lay });
        const scenes = [_]interact_module.Scene{
            .{
                .id = 1,
                .handler = handler,
                .list = &list,
                .boxes = boxes,
                .frames = lay.frames(1),
            },
        };
        touch.setScenes(&scenes);
        const handle = loop.EventLoop.from(&events);
        var stub: StubHost = .{};
        var d: Driver = .{
            .gpa = a,
            .events = handle,
            .host = stub.host(),
            .window = &win,
            .layout = &lay,
            .interact = &touch,
            .frame_arena = .init(a),
            .event_arena = .init(a),
            .overlay_arena = .init(a),
            .release_timer = try handle.addTimer(.init(&events, loop.Loop.stop)),
            .ready = true,
            .stale = false,
        };
        for ([_]f32{ 100, 450 }) |x| {
            touch.point = .{ x, 10 };
            try std.testing.expectEqual(x == 100, pointer.overView(&touch));
        }
        touch.input_ns = units.clock(.MONOTONIC);
        d.releasePages();
        try std.testing.expect(!d.widened and !lay.stale and !touch.stale);
        for ([_]f32{ 100, 450 }, [_]u64{ blank_frame_ms, release_ms }) |x, ms| {
            touch.point = .{ x, 10 };
            try std.testing.expectEqual(ms, d.releaseMs());
        }
        touch.input_ns = 0;
        d.releasePages();
        try std.testing.expect(d.widened and lay.rows(1, "list").?.end > 20);
        for ([_]bool{ touch.stale, lay.stale, win.frame_wanted }) |asked|
            try std.testing.expectEqual(held == 200, asked);
        if (held == 200) continue;
        try std.testing.expectEqual(@as(i32, -1), events.waitMs());
        clock.advance(blank_frame_ms * std.time.ns_per_ms);
        try std.testing.expectEqual(@as(i32, 0), events.waitMs());
        touch.input_ns += @intFromBool(moved);
        d.releasePages();
        try std.testing.expect(d.widened and touch.stale and lay.stale and win.frame_wanted);
        try std.testing.expectEqual(moved, d.wide_ns != touch.input_ns);
    }
}

test "a frame that stops before it sets scenes keeps no scene in the arena it reset" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var texts: text_module.Text = .{
        .gpa = a,
        .fonts = undefined,
        .atlas = .{ .gpa = a, .painter = &painter, .fonts = undefined },
        .scratch = .init(a),
        .buffer = undefined,
        .painter = &painter,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    const list = [_]types.Node{fixtures.button("b")};
    const boxes = [_]interact_module.Box{fixtures.box(0, 0, 40, 20, 0)};
    var touch = fixtures.interact(a, .{
        .win = &win,
        .painter = &painter,
        .texts = &texts,
        .layout = &lay,
        .scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }},
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(std.testing.failing_allocator),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = true,
    };
    var anchor = "menu".*;
    d.overlay = .{ .list = &.{}, .anchor_scene = 1, .anchor_id = &anchor };
    touch.tip = .{ .id = 7, .text = "old" };
    d.frame(d.pacer.at_ns + d.pacer.gap_ns);
    try std.testing.expect(!d.stale and d.overlay != null);
    try std.testing.expectEqual(@as(usize, 0), touch.scenes.len);
    try std.testing.expectEqual(@as(usize, 0), touch.tip.text.len);
}

test "an option press opens a menu that a hover and a row request keep, another outcome closes it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    const options = [_]types.ChoiceOption{.{ .id = "name", .label = "Name", .enabled = true }};
    const sort: types.Widget = .{ .choice = .{ .options = &options } };
    const list = [_]types.Node{
        fixtures.node("sort-choice", sort, &fixtures.plain),
        fixtures.button("close"),
    };
    const boxes: [2]layout_module.Box = @splat(fixtures.box(0, 0, 40, 20, 0));
    var touch = fixtures.interact(a, .{
        .win = &win,
        .layout = &lay,
        .scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }},
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = false,
    };
    Driver.onOutcome(&d, 1, &list[0], .{ .event = .hover });
    try std.testing.expect(d.overlay == null);
    Driver.onOutcome(&d, 1, &list[0], .{});
    const shown = d.overlay orelse return error.TestUnexpectedResult;
    try std.testing.expect(!shown.tip and !d.stale and d.tipped and win.frame_wanted);
    for (options) |option| {
        const listed = for (shown.list) |row| {
            if (std.mem.eql(u8, row.id, option.id)) break true;
        } else false;
        try std.testing.expect(listed);
    }
    try std.testing.expect(shown.list[0].style.width.? >= 200);
    Driver.onOutcome(&d, 1, &list[1], .{ .event = .hover });
    Driver.onOutcome(&d, 1, &list[1], .{ .input = .{ .rows = .{ 0, 10, 0 } } });
    try std.testing.expect(d.overlay != null);
    Driver.onOutcome(&d, 1, &list[1], .{});
    try std.testing.expect(d.overlay == null);
}

test "a tooltip shows its text after the pointer rests and hides when the pointer leaves" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var list = [_]types.Node{fixtures.button("b")};
    list[0].tip = "Drag to resize";
    const boxes = [_]interact_module.Box{fixtures.box(0, 0, 40, 20, 0)};
    var touch = fixtures.interact(a, .{
        .win = &win,
        .painter = &painter,
        .layout = &lay,
        .scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }},
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
    };
    d.change_timer = try d.events.addTimer(.init(&d, Driver.timed));
    defer d.events.removeTimer(d.change_timer);
    d.onEvent(.{ .motion = .{ .x = 10, .y = 10 } });
    try std.testing.expect(d.overlay == null and d.tip_tracker.due_ms > wallMs());
    d.timed();
    try std.testing.expect(d.overlay == null);
    d.tip_tracker.due_ms = wallMs();
    d.timed();
    const shown = d.overlay orelse return error.TestUnexpectedResult;
    try std.testing.expect(shown.tip);
    try std.testing.expectEqualStrings("Drag to resize", shown.list[1].label);
    d.onEvent(.{ .motion = .{ .x = 12, .y = 11 } });
    try std.testing.expect(d.overlay != null);
    d.onEvent(.leave);
    try std.testing.expect(
        d.overlay == null and d.tip_tracker.due_ms == 0 and d.tip_tracker.id == 0,
    );
}

test "timed merges host wakes, purgeDecode drops asks, a cover with no picture is asked once" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const wake = try loop.Waker.create(gpa);
    defer wake.release();
    var q: paint.decoder.Queue = .{ .gpa = gpa };
    defer {
        for ([_]*std.ArrayList(paint.decoder.Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(gpa);
        }
    }
    var touch = fixtures.interact(gpa, .{ .win = &win });
    defer {
        var it = touch.asked.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        touch.asked.deinit(gpa);
    }
    var stub: StubHost = .{};
    var painter: paint.Painter = .{
        .gpa = gpa,
        .canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 1 }),
        .scene = undefined,
        .arena = .init(a),
        .trace = false,
    };
    var d: Driver = .{
        .gpa = gpa,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .interact = &touch,
        .painter = &painter,
        .wake = wake,
        .decoder = &q,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
    };
    d.change_timer = try d.events.addTimer(.init(&d, Driver.timed));
    defer d.events.removeTimer(d.change_timer);
    const delay = d.tip_tracker.delay_ms;
    stub.next_ms = wallMs() + 5_000;
    d.tip_tracker.due_ms = wallMs() + delay;
    d.timed();
    try std.testing.expect(events.waitMs() <= delay);
    d.tip_tracker.due_ms = 0;
    d.timed();
    try std.testing.expectEqual(@as(u32, 0), stub.timed_hits);
    try std.testing.expect(events.waitMs() > delay);
    stub.next_ms = wallMs();
    d.timed();
    try std.testing.expectEqual(@as(u32, 1), stub.timed_hits);
    const wref = loop.WakerRef.from(wake);
    try std.testing.expect(try q.push(wref, "/images/one.png", 0) == null);
    try touch.asked.put(gpa, try gpa.dupe(u8, "/images/one.png"), false);
    touch.painter = &painter;
    painter.covers = .{ &q, wref };
    const cover: types.Widget = .{ .image = .{ .url = "/images/one.png" } };
    const card = [_]types.Node{fixtures.node("card", cover, &fixtures.plain)};
    d.purgeDecode(&[_]interact_module.Scene{.{ .id = 1, .list = &card, .boxes = &.{} }});
    try std.testing.expectEqual(q.paint + 1, q.items.items[0].paint);
    try std.testing.expect(touch.asked.contains("/images/one.png"));
    q.paint += 1;
    d.purgeDecode(&[_]interact_module.Scene{});
    try std.testing.expectEqual(@as(usize, 0), q.items.items.len);
    try std.testing.expect(!touch.asked.contains("/images/one.png"));
    try std.testing.expect(try q.push(wref, "/images/bad.png", 0) == null);
    try touch.asked.put(gpa, try gpa.dupe(u8, "/images/bad.png"), false);
    try q.done.append(gpa, q.take(&q.items, null).?);
    d.decodeStep(.{});
    try std.testing.expectEqual(@as(usize, 0), q.done.items.len);
    try std.testing.expect(touch.asked.contains("/images/bad.png"));
}

test "hideWindow, showWindow, and applyDisplay update visibility, pacing, and backdrop" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    if (@hasField(window.Window, "effects")) win.effects = @ptrFromInt(64);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
    };
    painter.shown.clear = true;
    if (@hasField(window.Window, "blur_offered")) win.blur_offered = true;
    if (@hasField(window.Window, "blur_asked")) win.blur_asked = true;
    if (@hasField(window.Window, "effect")) win.effect = @ptrFromInt(64);
    _ = d.applyDisplay(.{
        .motion = .{ .reduced = true, .frame_rate = 60 },
        .blur_scale = 1.5,
        .backdrop = .{ .translucent = true, .alpha = 0.75 },
    });
    try std.testing.expect(lay.reduced and painter.still);
    try std.testing.expectEqual(@as(u64, std.time.ns_per_s / 60), d.pacer.gap_ns);
    try std.testing.expectEqual(@as(f32, 1.5), painter.blur_scale);
    try std.testing.expectEqual(@as(f32, 0.75), painter.backdrop);
    if (@hasField(window.Window, "hidden")) {
        d.drawn = true;
        d.reported = true;
        d.stale = false;
        try std.testing.expect(d.hideWindow());
        try std.testing.expect(!d.hideWindow());
        try std.testing.expect(d.hidden and win.hidden and !d.drawn and !d.reported);
        d.showWindow();
        try std.testing.expect(!d.hidden and !win.hidden and !d.stale);
        try std.testing.expect(!d.tipped and win.frame_wanted);
    }
}

test "a lifecycle phase reaches the host; insets and keyboard reach the layout in pointer units" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Canvas = @typeInfo(@FieldType(paint.Painter, "canvas")).pointer.child;
    const Target = @typeInfo(@FieldType(Canvas, "target")).pointer.child;
    var target: Target = .{ .device = undefined, .width = 1, .height = 1, .whole = false };
    var canvas: Canvas = undefined;
    canvas.target = &target;
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = &canvas,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var touch = fixtures.interact(a, .{ .win = &win });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
    };
    d.onEvent(.{ .lifecycle = .background });
    try std.testing.expectEqual(window.Lifecycle.background, stub.phase.?);
    try std.testing.expect(!d.hidden);
    d.onEvent(.{ .insets = .{ 40, 0, 68, 0 } });
    try std.testing.expectEqual([4]f32{ 40, 0, 68, 0 }, d.insets);
    try std.testing.expectEqual([4]f32{ 0, 0, 0, 0 }, lay.insets);
    d.ready = true;
    d.zoom = 2;
    d.stale = false;
    d.onEvent(.{ .insets = .{ 40, 0, 68, 0 } });
    try std.testing.expectEqual([4]f32{ 20, 0, 34, 0 }, lay.insets);
    d.onEvent(.{ .keyboard = .{ .x = 0, .y = 500, .w = 400, .h = 300 } });
    try std.testing.expectEqual(units.Rect{ .x = 0, .y = 250, .w = 200, .h = 150 }, lay.keyboard);
    try std.testing.expect(d.stale);
    if (@hasField(window.Window, "hidden")) {
        d.hidden = true;
        d.stale = false;
        d.onEvent(.{ .lifecycle = .foreground });
        try std.testing.expectEqual(window.Lifecycle.foreground, stub.phase.?);
        try std.testing.expect(!d.hidden and d.stale and target.fresh and !target.whole);
    }
}

test "a lost surface detaches the canvas once; a ready surface attaches it once, then one frame" {
    const Gpu = struct {
        var calls: [8]u8 = undefined;
        var count: usize = 0;

        fn note(mark: u8) void {
            calls[count] = mark;
            count += 1;
        }

        fn drop(comptime F: type, comptime mark: u8) F {
            const P = @typeInfo(@typeInfo(F).pointer.child).@"fn".param_types;
            return &struct {
                fn call(_: P[0].?, _: P[1].?, _: P[2].?) callconv(.c) void {
                    note(mark);
                }
            }.call;
        }

        fn make(comptime F: type) F {
            const info = @typeInfo(@typeInfo(F).pointer.child).@"fn";
            const P = info.param_types;
            const Result = info.return_type.?;
            return &struct {
                fn call(_: P[0].?, _: P[1].?, _: P[2].?, out: P[3].?) callconv(.c) Result {
                    note('a');
                    out.* = @ptrFromInt(64);
                    return 0;
                }
            }.call;
        }
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Canvas = @typeInfo(@FieldType(paint.Painter, "canvas")).pointer.child;
    const Target = @typeInfo(@FieldType(Canvas, "target")).pointer.child;
    const Device = @typeInfo(@FieldType(Target, "device")).pointer.child;
    var device: Device = undefined;
    device.d.vkDestroySwapchainKHR = Gpu.drop(@TypeOf(device.d.vkDestroySwapchainKHR), 's');
    device.i.vkDestroySurfaceKHR = Gpu.drop(@TypeOf(device.i.vkDestroySurfaceKHR), 'd');
    const Calls = @TypeOf(device.s);
    const names = @typeInfo(Calls).@"struct".field_names;
    const create = names[names.len - 1];
    @field(device.s, create) = Gpu.make(@FieldType(Calls, create));
    var target: Target = .{ .device = &device, .width = 1, .height = 1, .whole = false };
    var canvas: Canvas = undefined;
    canvas.target = &target;
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = &canvas,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var touch = fixtures.interact(a, .{ .win = &win });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = false,
    };
    var native: u8 = 0;
    const surface: window.Surface = .{ .connection = &native, .window = &native };
    d.onEvent(.{ .surface = null });
    d.onEvent(.{ .surface = null });
    d.requestFrame();
    try std.testing.expectEqualStrings("sd", Gpu.calls[0..Gpu.count]);
    try std.testing.expect(d.detached and !d.stale and !win.frame_wanted);
    d.onEvent(.{ .surface = surface });
    d.onEvent(.{ .surface = surface });
    try std.testing.expectEqualStrings("sda", Gpu.calls[0..Gpu.count]);
    try std.testing.expect(!d.detached and d.stale and win.frame_wanted);
    try std.testing.expect(target.surface != null and target.stale and target.whole);
    try std.testing.expect(stub.closed == null);
}
