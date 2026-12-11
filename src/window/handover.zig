// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

pub fn Ring(comptime Note: type, comptime limit: usize) type {
    return struct {
        const Self = @This();

        lock: std.atomic.Mutex = .unlocked,
        notes: [limit]Note = undefined,
        head: usize = 0,
        len: usize = 0,

        pub fn push(ring: *Self, note: Note) bool {
            ring.hold();
            defer ring.lock.unlock();
            if (ring.len == limit) return false;
            ring.notes[(ring.head + ring.len) % limit] = note;
            ring.len += 1;
            return true;
        }

        pub fn pop(ring: *Self) ?Note {
            ring.hold();
            defer ring.lock.unlock();
            if (ring.len == 0) return null;
            const note = ring.notes[ring.head];
            ring.head = (ring.head + 1) % limit;
            ring.len -= 1;
            return note;
        }

        fn hold(ring: *Self) void {
            while (!ring.lock.tryLock()) std.atomic.spinLoopHint();
        }
    };
}

const testing = std.testing;

test "the ring gives notes back in order and refuses a note when it is full" {
    var ring: Ring(u32, 3) = .{};
    try testing.expect(ring.push(1));
    try testing.expect(ring.push(2));
    try testing.expect(ring.push(3));
    try testing.expect(!ring.push(4));
    try testing.expectEqual(@as(?u32, 1), ring.pop());
    try testing.expect(ring.push(5));
    try testing.expectEqual(@as(?u32, 2), ring.pop());
    try testing.expectEqual(@as(?u32, 3), ring.pop());
    try testing.expectEqual(@as(?u32, 5), ring.pop());
    try testing.expectEqual(@as(?u32, null), ring.pop());
}

test "notes pushed on a second thread arrive in order on the first thread" {
    const Feed = struct {
        const count = 10_000;

        fn run(ring: *Ring(u32, 8)) void {
            var next: u32 = 0;
            while (next < count) {
                if (ring.push(next)) next += 1 else std.atomic.spinLoopHint();
            }
        }
    };
    var ring: Ring(u32, 8) = .{};
    const thread = try std.Thread.spawn(.{}, Feed.run, .{&ring});
    var want: u32 = 0;
    while (want < Feed.count) {
        const got = ring.pop() orelse continue;
        try testing.expectEqual(want, got);
        want += 1;
    }
    thread.join();
    try testing.expectEqual(@as(?u32, null), ring.pop());
}
