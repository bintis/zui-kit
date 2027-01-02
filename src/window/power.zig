// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

pub const Signal = enum(u8) { battery, metered, saver, hot, hidden, offline, lan_denied };
const Answer = enum(u8) { unknown, no, yes };

var told: std.EnumArray(Signal, std.atomic.Value(Answer)) = .initFill(.init(.unknown));
pub var moved: ?*const fn () void = null;

pub fn is(signal: Signal) ?bool {
    return switch (told.getPtr(signal).load(.monotonic)) {
        .unknown => null,
        .no => false,
        .yes => true,
    };
}

pub fn tell(signal: Signal, on: bool) void {
    const answer: Answer = if (on) .yes else .no;
    const news = told.getPtr(signal).swap(answer, .monotonic) != answer;
    if (news) std.log.scoped(.power).info("{t}: {}", .{ signal, on });
    const path = signal == .offline or (news and (signal == .hidden or signal == .lan_denied));
    if (path and !on) move();
}

pub fn move() void {
    std.log.scoped(.power).info("the network path can be new", .{});
    if (moved) |f| f();
}

test "a signal is unknown until the system tells it, and the newest answer stays" {
    defer told = .initFill(.init(.unknown));
    try std.testing.expectEqual(null, is(.metered));
    for ([_]bool{ true, true, false }) |on| {
        tell(.metered, on);
        try std.testing.expectEqual(on, is(.metered).?);
    }
    try std.testing.expectEqual(null, is(.battery));
}

test "a network event, a return to the front and a new permission tell a new path" {
    const Seen = struct {
        var count: usize = 0;

        fn tick() void {
            count += 1;
        }
    };
    moved = Seen.tick;
    defer moved, told = .{ null, .initFill(.init(.unknown)) };
    for ([_]Signal{ .offline, .hidden, .lan_denied }) |signal| tell(signal, true);
    try std.testing.expectEqual(0, Seen.count);
    for ([_]Signal{ .offline, .offline, .hidden, .hidden, .lan_denied, .metered }) |signal| {
        tell(signal, false);
    }
    try std.testing.expectEqual(4, Seen.count);
}
