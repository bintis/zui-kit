// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const units = @import("../units.zig");
const layout = @import("../layout/layout.zig");
const motion = @import("../layout/motion.zig");
const root = @import("interact.zig");
const Property = @import("../paint/paint.zig").Property;
pub const Look = @import("values").gesture.Look;

pub const Pose = struct {
    from: Look = .{ .x = 0 },
    to: Look = .{ .x = 0 },
    area: units.Rect = .{},
    at_ns: u64 = 0,
    transition: types.Transition = motion.linear,

    fn ran(p: *const Pose, now_ns: u64) motion.Sample {
        const gone: i64 = @bitCast(now_ns -% p.at_ns);
        const gone_ms = @as(f64, @floatFromInt(gone)) / std.time.ns_per_ms;
        return motion.sample(p.transition, gone_ms, 0, 1, 0);
    }

    pub fn at(p: *const Pose, now_ns: u64) Look {
        const part: f32 = @floatCast(p.ran(now_ns).value);
        const a, const b = .{ p.from, p.to };
        return .{
            .x = a.x + (b.x - a.x) * part,
            .scale = a.scale + (b.scale - a.scale) * part,
            .shade = a.shade + (b.shade - a.shade) * part,
        };
    }

    pub fn rests(p: *const Pose, now_ns: u64) bool {
        return p.to.x == 0 and p.to.scale == 1 and p.to.shade == 0 and p.ran(now_ns).done;
    }
};

pub fn under(sc: root.Scene, p: [2]f32, now_ns: u64) [2]f32 {
    const pose = sc.shape.pose orelse return p;
    return .{ p[0] - pose.at(now_ns).x, p[1] };
}

pub fn begin(i: *root.Interact, sc: root.Scene) void {
    const area = sc.shape.pose.?.area;
    const middle = [6]f32{ 1, 0, 0, 1, area.x + area.w / 2, area.y + area.h / 2 };
    i.painter.group(layout.tagOf(sc.id, "scene.pose", 3), null, 0, middle, null);
    i.posed = true;
    send(i, sc);
}

pub fn end(i: *root.Interact, sc: root.Scene) void {
    if (sc.host == null) {
        const tag = layout.tagOf(sc.id, "scene.shade", 3);
        i.painter.group(tag, null, 0, .{ 1, 0, 0, 1, 0, 0 }, null);
        i.painter.fill(sc.boxes[0].clip, @splat(sc.shape.round), .{ 0, 0, 0, 1 });
        i.painter.restore();
    }
    i.painter.restore();
}

fn send(i: *root.Interact, sc: root.Scene) void {
    const p = sc.shape.pose orelse return;
    const a, const b = .{ p.from, p.to };
    const page = layout.tagOf(sc.id, "scene.pose", 3);
    const shade = layout.tagOf(sc.id, "scene.shade", 3);
    for ([_]struct { u32, Property, [2]f32, [2]f32 }{
        .{ page, .translation, .{ a.x, 0 }, .{ b.x, 0 } },
        .{ page, .scale, @splat(a.scale), @splat(b.scale) },
        .{ shade, .opacity, @splat(a.shade), @splat(b.shade) },
    }) |one| i.layout.motions.append(i.layout.gpa, .{
        .tag = one[0],
        .property = one[1],
        .from = one[2],
        .to = one[3],
        .transition = p.transition,
        .at_ns = p.at_ns,
    }) catch {
        i.layout.stale = true;
    };
}

fn still(i: *const root.Interact) bool {
    const now_ns = units.clock(.MONOTONIC);
    for (i.scenes) |sc| if (sc.shape.pose) |p| if (!p.rests(now_ns)) return false;
    return true;
}

pub fn ended(i: *const root.Interact) bool {
    return i.posed and still(i);
}

pub fn follow(i: *root.Interact) void {
    if (!i.posed) return if (!still(i)) i.repaint();
    for (i.scenes) |sc| send(i, sc);
    i.follow();
}

const fixtures = @import("../fixtures.zig");

test "a pose step moves the drawn page and its hit test with no paint, its end asks for one" {
    const gpa = std.testing.allocator;
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 400, .height = 600, .scale = 1 });
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = gpa,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(gpa),
        .trace = false,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    defer l.motions.deinit(gpa);
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const list = [_]root.Node{fixtures.button("row")};
    const boxes = [_]root.Box{fixtures.box(0, 0, 100, 40, 0)};
    var held: Pose = .{ .area = boxes[0].clip };
    const scenes = [_]root.Scene{
        .{ .id = 1, .list = &list, .boxes = &boxes, .shape = .{ .pose = &held } },
    };
    var i = fixtures.interact(gpa, .{
        .win = &win,
        .painter = &painter,
        .layout = &l,
        .scenes = &scenes,
    });
    follow(&i);
    try std.testing.expect(!i.arrival);
    held.from.x, held.to.x = .{ 30, 30 };
    follow(&i);
    try std.testing.expect(i.arrival);
    i.arrival = false;
    try std.testing.expect(painter.begin(&.{}));
    begin(&i, scenes[0]);
    end(&i, scenes[0]);
    painter.scene.end();
    l.motions.clearRetainingCapacity();
    held.from.x, held.to.x = .{ 60, 60 };
    follow(&i);
    try std.testing.expect(!i.arrival and !i.stale and l.motions.items.len == 0);
    _ = painter.scene.advance(units.clock(.MONOTONIC));
    try std.testing.expectEqual(@as(f32, 60), painter.scene.now.nodes.items[0].delta[4]);
    try std.testing.expectEqual(null, i.hit(.{ 30, 20 }));
    try std.testing.expectEqual(0, i.hit(.{ 130, 20 }).?.n);
    try std.testing.expect(!ended(&i));
    held.from.x, held.to.x = .{ 0, 0 };
    try std.testing.expect(ended(&i));
}
