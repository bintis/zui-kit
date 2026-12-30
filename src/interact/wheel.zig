// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const window = @import("../window/window.zig");
const root = @import("interact.zig");
const Interact = root.Interact;

const notch: f32 = 100;

pub fn turn(i: *Interact, arena: std.mem.Allocator, s: window.Scroll) void {
    const from = (i.wheel orelse return).on orelse return;
    const list = i.scenes[from.s].list;
    var n = from.n;
    while (!takes(&list[n])) {
        n = list[n].parent;
        if (n == types.none) return;
    }
    const by = if (s.wheel) s.lines[1] else s.dy / notch;
    i.turned = if (by * i.turned < 0) by else i.turned + by;
    const steps = @trunc(i.turned);
    if (steps == 0) return;
    i.turned -= steps;
    const text = arena.print("{d}", .{steps}) catch return;
    i.send(arena, from.s, n, .edit, .{ .text = text });
}

fn takes(node: *const root.Node) bool {
    return node.enabled and switch (node.widget) {
        .gesture => |g| g.wheel,
        else => false,
    };
}

const fixtures = @import("../fixtures.zig");

test "a wheel over a gesture that takes the wheel sends whole steps, a touchpad adds up to one" {
    const Layout = @import("../layout/layout.zig").Layout;
    const Told = struct {
        text: [8]u8 = undefined,
        len: usize = 0,

        fn outcome(context: *anyopaque, _: u32, _: *const root.Node, o: root.Outcome) void {
            const told: *@This() = @ptrCast(@alignCast(context));
            const text = o.input.text orelse return;
            told.len = text.len;
            @memcpy(told.text[0..told.len], text);
        }
    };
    const Probe = @import("keys.zig").Probe;
    var list = [_]root.Node{
        fixtures.node("mask", .{ .gesture = .{ .wheel = true } }, &fixtures.plain),
        fixtures.node("words", .{ .text = "" }, &fixtures.plain),
        fixtures.node("beside", .container, &fixtures.plain),
    };
    for (&list, [_]u32{ types.none, 0, types.none }, [_]u32{ 2, 2, 3 }) |*n, up, end|
        n.parent, n.end = .{ up, end };
    const boxes = [_]root.Box{
        fixtures.box(0, 0, 100, 100, 0),
        fixtures.box(0, 0, 100, 40, 0),
        fixtures.box(100, 0, 100, 100, 0),
    };
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var told: Told = .{};
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var l: Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &l,
        .sink = .{
            .context = &told,
            .outcome = Told.outcome,
            .key = Probe.taken,
            .picture = Probe.picture,
        },
        .scenes = &scenes,
    });
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const Case = struct { f32, bool, f32, []const u8 };
    const cases = [_]Case{
        .{ 50, true, 1, "1" },    .{ 50, true, -2, "-2" },  .{ 50, false, 60, "" },
        .{ 50, false, 60, "1" },  .{ 50, false, -30, "" },  .{ 150, true, 1, "" },
    };
    for (cases) |case| {
        told.len = 0;
        const at = [2]f32{ case[0], 20 };
        i.wheel = .{ .at = at, .on = i.hit(at) };
        turn(&i, state.allocator(), .{
            .x = at[0],
            .y = at[1],
            .dx = 0,
            .dy = case[2],
            .lines = if (case[1]) .{ 0, case[2] } else .{ 0, 0 },
            .wheel = case[1],
            .modifiers = .{},
        });
        try std.testing.expectEqualStrings(case[3], told.text[0..told.len]);
    }
}
