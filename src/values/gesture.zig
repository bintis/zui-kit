// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

pub const slop: f32 = 8;
pub const sample_ms: u64 = 90;

pub const Axis = enum(u1) { x, y };
pub const Take = enum(u8) { any, x, y };
pub const Direction = enum(u8) { left, right, up, down };

pub const Swipe = struct {
    take: Take = .any,
    distance: f32 = 0,
    edge: f32 = 0,
    double_ms: u32 = 0,
    follow: bool = false,
};

pub const Report = union(enum) {
    start,
    move: [2]f32,
    end: Release,
    cancel,
    swipe: Direction,
    tap,
    double,
};

pub const Release = struct {
    shift: [2]f32,
    speed: [2]f32,
};

pub fn lock(shift: [2]f32) ?Axis {
    if (@abs(shift[0]) <= slop and @abs(shift[1]) <= slop) return null;
    return if (@abs(shift[0]) > @abs(shift[1])) .x else .y;
}

pub fn takes(spec: Swipe, axis: Axis, start: [2]f32) bool {
    if (spec.edge > 0 and (axis != .x or start[0] >= spec.edge)) return false;
    return switch (spec.take) {
        .any => true,
        .x => axis == .x,
        .y => axis == .y,
    };
}

pub fn direction(shift: [2]f32, axis: Axis, distance: f32) ?Direction {
    if (distance <= 0) return null;
    const along = if (axis == .x) shift[0] else shift[1];
    if (@abs(along) < distance) return null;
    return switch (axis) {
        .x => if (along < 0) .left else .right,
        .y => if (along < 0) .up else .down,
    };
}

pub fn double(gap_ms: ?u64, window_ms: u32) bool {
    const gap = gap_ms orelse return false;
    return window_ms > 0 and gap < window_ms;
}

pub fn commits(shift: f32, speed: f32, distance: f32, quick: f32) bool {
    return shift > distance or speed > quick;
}

pub fn rubber(x: f64, max: f64) f64 {
    if (x < 0) return -(1 - 1 / (1 - x * 2.4)) * 0.35;
    if (x > max) return max + (1 - 1 / (1 + (x - max) * 2.4)) * 0.35;
    return x;
}

pub fn snap(start: f64, at: f64, speed: f64, last: u16) u16 {
    const base = @round(start);
    const projected = @round(at + speed * 0.16);
    const near = std.math.clamp(projected, base - 1, base + 1);
    return @intFromFloat(std.math.clamp(near, 0, @as(f64, @floatFromInt(last))));
}

pub const fling: f32 = 0.5;

pub const Kind = enum(u8) { slide, depth };

pub const Look = struct {
    x: f32,
    scale: f32 = 1,
    shade: f32 = 0,
    z: i32 = 0,
};

pub const Pager = struct {
    count: u16,
    at: f64 = 0,
    start: f64 = 0,
    from: f64 = 0,

    pub fn begin(p: *Pager) void {
        p.start = p.at;
        p.from = p.at;
    }

    pub fn drag(p: *Pager, shift: f32, width: f32) void {
        if (width <= 0 or p.count == 0) return;
        const max: f64 = @floatFromInt(p.count - 1);
        p.at = rubber(p.start - @as(f64, shift / width), max);
    }

    pub fn release(p: *Pager, speed: f32, width: f32) u16 {
        const panes: f64 = if (width > 0) -speed / width * 1000 else 0;
        const to = snap(p.start, p.at, panes, p.count -| 1);
        p.from = p.at;
        p.at = @floatFromInt(to);
        return to;
    }

    pub fn go(p: *Pager, pane: u16) void {
        p.from = p.at;
        p.at = @floatFromInt(@min(pane, p.count -| 1));
    }

    pub fn index(p: Pager) u16 {
        const last: f64 = @floatFromInt(p.count -| 1);
        return @intFromFloat(std.math.clamp(@round(p.at), 0, last));
    }

    pub fn shown(p: Pager) [2]u16 {
        const last: f64 = @floatFromInt(p.count -| 1);
        const lo: u16 = @intFromFloat(std.math.clamp(@floor(p.at), 0, last));
        const hi: u16 = @intFromFloat(std.math.clamp(@ceil(p.at), 0, last));
        return .{ lo, hi };
    }

    pub fn away(p: Pager, width: f32) f32 {
        return @floatCast((p.from - p.at) * width);
    }

    pub fn look(p: Pager, kind: Kind, pane: u16, width: f32) Look {
        const d: f32 = @floatCast(@as(f64, @floatFromInt(pane)) - p.at);
        const ad = @min(@abs(d), 1);
        return switch (kind) {
            .slide => .{ .x = d * width },
            .depth => if (d < 0) .{
                .x = d * width * 0.3,
                .scale = 1 + d * 0.09,
                .shade = ad * 0.6,
                .z = 10,
            } else .{ .x = d * width, .z = 11 },
        };
    }
};

pub fn back(shift: f32, width: f32) [2]Look {
    const x = std.math.clamp(shift, 0, @max(width, 0));
    const part = if (width > 0) x / width else 1;
    return .{
        .{ .x = -(width - x) * 0.3, .shade = (1 - part) * 0.3, .z = 0 },
        .{ .x = x, .z = 1 },
    };
}

pub fn pull(shift: f32) f32 {
    if (shift >= 0) return shift;
    return @floatCast(rubber(shift / 100, 0) * 100);
}

pub fn format(buf: []u8, report: Report) []const u8 {
    const out = switch (report) {
        .start, .cancel, .tap, .double => std.fmt.bufPrint(buf, "{s}", .{@tagName(report)}),
        .move => |d| std.fmt.bufPrint(buf, "move {d} {d}", .{ d[0], d[1] }),
        .end => |r| std.fmt.bufPrint(buf, "end {d} {d} {d} {d}", .{
            r.shift[0], r.shift[1], r.speed[0], r.speed[1],
        }),
        .swipe => |d| std.fmt.bufPrint(buf, "swipe {s}", .{@tagName(d)}),
    };
    return out catch "";
}

pub fn parse(text: []const u8) ?Report {
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    const head = words.next() orelse return null;
    var nums: [4]f32 = @splat(0);
    var got: usize = 0;
    if (std.mem.eql(u8, head, "swipe")) {
        const word = words.next() orelse return null;
        return .{ .swipe = std.meta.stringToEnum(Direction, word) orelse return null };
    }
    while (words.next()) |word| : (got += 1) {
        if (got == nums.len) return null;
        nums[got] = std.fmt.parseFloat(f32, word) catch return null;
    }
    if (std.mem.eql(u8, head, "start") and got == 0) return .start;
    if (std.mem.eql(u8, head, "cancel") and got == 0) return .cancel;
    if (std.mem.eql(u8, head, "tap") and got == 0) return .tap;
    if (std.mem.eql(u8, head, "double") and got == 0) return .double;
    if (std.mem.eql(u8, head, "move") and got == 2) return .{ .move = .{ nums[0], nums[1] } };
    if (std.mem.eql(u8, head, "end") and got == 4) return .{ .end = .{
        .shift = .{ nums[0], nums[1] },
        .speed = .{ nums[2], nums[3] },
    } };
    return null;
}

test "the axis lock waits for the slop and takes the vertical axis on the diagonal" {
    try std.testing.expectEqual(@as(?Axis, null), lock(.{ 8, -6 }));
    try std.testing.expectEqual(@as(?Axis, .x), lock(.{ 12, 3 }));
    try std.testing.expectEqual(@as(?Axis, .y), lock(.{ 10, 10 }));
    try std.testing.expectEqual(@as(?Axis, .y), lock(.{ 2, -30 }));
    const pager: Swipe = .{ .take = .x };
    try std.testing.expect(takes(pager, .x, .{ 200, 40 }));
    try std.testing.expect(!takes(pager, .y, .{ 200, 40 }));
    const edge: Swipe = .{ .take = .x, .edge = 28 };
    try std.testing.expect(takes(edge, .x, .{ 12, 300 }));
    try std.testing.expect(!takes(edge, .x, .{ 40, 300 }));
    try std.testing.expect(!takes(edge, .y, .{ 12, 300 }));
}

test "the pager snaps by distance and by velocity to one neighbour at most" {
    try std.testing.expectEqual(@as(u16, 1), snap(1, 1.4, 0, 3));
    try std.testing.expectEqual(@as(u16, 2), snap(1, 1.6, 0, 3));
    try std.testing.expectEqual(@as(u16, 2), snap(1, 1.2, 3, 3));
    try std.testing.expectEqual(@as(u16, 0), snap(1, 0.8, -3, 3));
    try std.testing.expectEqual(@as(u16, 2), snap(1, 1.9, 40, 3));
    try std.testing.expectEqual(@as(u16, 3), snap(3, 3.2, 5, 3));
    try std.testing.expectEqual(@as(u16, 0), snap(0, -0.1, -5, 3));
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), rubber(1.5, 3), 1e-9);
    try std.testing.expect(rubber(-1, 3) > -0.35 and rubber(-1, 3) < 0);
    try std.testing.expect(rubber(4, 3) < 3.35 and rubber(4, 3) > 3);
}

test "edge, row, and sheet drags commit by distance or by speed" {
    try std.testing.expect(commits(120, 0.1, 90, 0.5));
    try std.testing.expect(commits(30, 0.8, 90, 0.5));
    try std.testing.expect(!commits(60, 0.2, 90, 0.5));
    try std.testing.expect(!commits(-40, -1, 90, 0.5));
    const rows = [_]struct { f32, f32, bool }{
        .{ -130, -0.1, true },
        .{ -80, -0.2, false },
        .{ -20, -0.9, true },
    };
    for (rows) |row| {
        const dx, const vx, const want = row;
        try std.testing.expectEqual(want, commits(-dx, -vx, 110, 0.6));
    }
}

test "a swipe needs the distance along its axis and a double tap needs the window" {
    try std.testing.expectEqual(@as(?Direction, .left), direction(.{ -60, 4 }, .x, 50));
    try std.testing.expectEqual(@as(?Direction, null), direction(.{ -40, 4 }, .x, 50));
    try std.testing.expectEqual(@as(?Direction, .down), direction(.{ 3, 70 }, .y, 50));
    try std.testing.expectEqual(@as(?Direction, .up), direction(.{ 3, -70 }, .y, 50));
    try std.testing.expectEqual(@as(?Direction, null), direction(.{ 300, 0 }, .x, 0));
    try std.testing.expect(double(200, 260));
    try std.testing.expect(!double(300, 260));
    try std.testing.expect(!double(null, 260));
    try std.testing.expect(!double(10, 0));
}

test "a report survives its text form" {
    var buf: [64]u8 = undefined;
    const reports = [_]Report{
        .start,
        .{ .move = .{ -12.5, 3 } },
        .{ .end = .{ .shift = .{ 90, -2 }, .speed = .{ 0.75, 0 } } },
        .cancel,
        .{ .swipe = .up },
        .tap,
        .double,
    };
    for (reports) |report| {
        const again = parse(format(&buf, report)).?;
        try std.testing.expect(std.meta.eql(report, again));
    }
    try std.testing.expectEqual(@as(?Report, null), parse("move 1"));
    try std.testing.expectEqual(@as(?Report, null), parse("swipe sideways"));
}

test "a pager lays out only the pane in view, and the neighbour while it moves" {
    var p: Pager = .{ .count = 4 };
    try std.testing.expectEqual([2]u16{ 0, 0 }, p.shown());
    p.begin();
    p.drag(-100, 400);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), p.at, 1e-6);
    try std.testing.expectEqual([2]u16{ 0, 1 }, p.shown());
    try std.testing.expectApproxEqAbs(@as(f32, 300), p.look(.slide, 1, 400).x, 1e-3);
    try std.testing.expectEqual(@as(u16, 0), p.release(0, 400));
    try std.testing.expectEqual([2]u16{ 0, 0 }, p.shown());
    try std.testing.expectApproxEqAbs(@as(f32, 100), p.away(400), 1e-3);
    p.begin();
    p.drag(-80, 400);
    try std.testing.expectEqual(@as(u16, 1), p.release(-1.2, 400));
    try std.testing.expectEqual(@as(u16, 1), p.index());
    try std.testing.expectEqual([2]u16{ 1, 1 }, p.shown());
    p.begin();
    p.drag(200, 400);
    try std.testing.expect(p.at > 0.49 and p.at < 0.51);
    p.go(9);
    try std.testing.expectEqual(@as(u16, 3), p.index());
    p.go(1);
    try std.testing.expectEqual(@as(u16, 1), p.index());
    try std.testing.expectApproxEqAbs(@as(f32, 800), p.away(400), 1e-3);
    try std.testing.expectEqual([2]u16{ 1, 1 }, p.shown());
}

test "a depth pager scales and shades the pane that leaves, and the back stack follows the edge" {
    const p: Pager = .{ .count = 2, .at = 0.5 };
    const left = p.look(.depth, 0, 400);
    try std.testing.expectApproxEqAbs(@as(f32, -60), left.x, 1e-3);
    try std.testing.expect(left.scale < 1 and left.shade > 0 and left.z < p.look(.depth, 1, 400).z);
    const rest = back(0, 400);
    try std.testing.expectApproxEqAbs(@as(f32, -120), rest[0].x, 1e-3);
    try std.testing.expectEqual(@as(f32, 0), rest[1].x);
    const half = back(200, 400);
    try std.testing.expectApproxEqAbs(@as(f32, -60), half[0].x, 1e-3);
    try std.testing.expectEqual(@as(f32, 200), half[1].x);
    try std.testing.expect(commits(120, 0, 90, fling) and !commits(40, 0.1, 90, fling));
    try std.testing.expectEqual(@as(f32, 30), pull(30));
    try std.testing.expect(pull(-200) > -35 and pull(-200) < 0);
}
