// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

pub const Signal = enum(u8) { battery, metered, saver, hot, hidden };
const Answer = enum(u8) { unknown, no, yes };

var told: std.EnumArray(Signal, std.atomic.Value(Answer)) = .initFill(.init(.unknown));

pub fn is(signal: Signal) ?bool {
    return switch (told.getPtr(signal).load(.monotonic)) {
        .unknown => null,
        .no => false,
        .yes => true,
    };
}

pub fn tell(signal: Signal, on: bool) void {
    const answer: Answer = if (on) .yes else .no;
    if (told.getPtr(signal).swap(answer, .monotonic) == answer) return;
    std.log.scoped(.power).info("{t}: {}", .{ signal, on });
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
