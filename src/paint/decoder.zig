// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const loop = @import("loop");
const pictures = @import("pictures");
const raster = @import("../text/raster.zig");
const units = @import("../units.zig");
const zui = @import("zui");

pub const enabled = builtin.os.tag != .windows;
pub const formats = pictures.formats;

pub fn detectFormat(bytes: []const u8) formats.Format {
    return formats.detectFormat(bytes);
}

pub const Ask = struct {
    to: loop.WakerRef,
    url: []u8,
    path: []u8,
    image: ?pictures.Image = null,
    full_res: bool = false,
    paint: u32 = 0,
    asked_ns: u64 = 0,
    pushed_ns: u64 = 0,
    hash: u64 = 0,
    left: bool = false,
};

pub fn hashOf(url: []const u8) u64 {
    return std.hash.Wyhash.hash(0, url);
}

const near = 4;
const wait_ns = 250 * std.time.ns_per_ms;
const read_ns = 300 * std.time.ns_per_us;
const slow_ns = 3 * std.time.ns_per_ms;
pub const ready_bytes = 2 << 20;
const picture_bytes = pictures.edge * pictures.edge * 4;

pub const Queue = struct {
    gpa: std.mem.Allocator,
    limit: usize = 256,
    ready: usize = 4,
    data: ?loop.WakerRef = null,
    events: ?*loop.Loop = null,
    glyphs: raster.Ring = .{},
    lock: std.atomic.Mutex = .unlocked,
    items: std.ArrayList(Ask) = .empty,
    done: std.ArrayList(Ask) = .empty,
    pipelines: ?[]u8 = null,
    paint: u32 = 0,
    uploading: std.atomic.Value(usize) = .init(0),
    later: ?loop.Timer = null,
    turning: struct { u64, u32 } = .{ 0, 0 },
    served: [2]u64 = @splat(0),
    took_ns: u64 = 0,
    waited_ns: u64 = 0,
    read: struct { u32, u64, u32 } = .{ 0, 0, 0 },
    made: std.atomic.Value(u32) = .init(0),

    pub fn push(q: *Queue, to: loop.WakerRef, url: []const u8, skip: usize) !?Ask {
        return q.pushFullRes(to, url, skip, false);
    }

    pub fn pushFullRes(
        q: *Queue,
        to: loop.WakerRef,
        url: []const u8,
        skip: usize,
        full_res: bool,
    ) !?Ask {
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        for (q.items.items) |k| if (k.to.same(to) and std.mem.eql(u8, k.url, url)) return null;
        const own_url = try q.gpa.dupe(u8, url);
        errdefer q.gpa.free(own_url);
        try q.items.append(q.gpa, .{
            .to = to,
            .url = own_url,
            .path = own_url[skip..],
            .full_res = full_res,
            .paint = q.paint,
            .pushed_ns = units.clock(.MONOTONIC),
            .hash = hashOf(url),
        });
        to.retain();
        if (q.data) |waker| if (q.hasRoom(null)) waker.wake();
        if (q.items.items.len <= q.limit) return null;
        for (q.items.items, 0..) |kept, at| {
            if (kept.to.same(to)) return q.items.orderedRemove(at);
        }
        unreachable;
    }

    fn tellAbsent(q: *Queue, to: loop.WakerRef, now: []const u64) void {
        const now_ns = units.clock(.MONOTONIC);
        var longest_ns: u64 = 0;
        var counts: [3]usize = @splat(0);
        {
            while (!q.lock.tryLock()) std.atomic.spinLoopHint();
            defer q.lock.unlock();
            for (now) |hash| {
                const at = q.indexOf(to, hash);
                const pushed_ns = if (at) |index| q.items.items[index].pushed_ns else now_ns;
                longest_ns = @max(longest_ns, now_ns -| pushed_ns);
                const read = for (q.done.items) |ask| {
                    if (ask.hash == hash and ask.to.same(to)) break true;
                } else false;
                const queued = at != null or q.turning[0] == hash;
                counts[if (read) 1 else if (queued) 0 else 2] += 1;
            }
        }
        const line = "paint at {d} ns with {d} covers not drawn: {d} wait for the read, longest " ++
            "{d} us, {d} read, {d} without a request";
        const us = std.time.ns_per_us;
        const values = .{ now_ns, now.len, counts[0], longest_ns / us, counts[1], counts[2] };
        std.log.scoped(.app).info(line, values);
    }

    pub fn follow(q: *Queue, to: loop.WakerRef, was: []const u64, now: []const u64) void {
        if (was.len == 0 and now.len != 0) q.tellAbsent(to, now);
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        var back = false;
        for (q.items.items) |*ask| {
            if (!ask.to.same(to)) continue;
            const shown = std.mem.findScalar(u64, now, ask.hash) != null;
            if (!shown and std.mem.findScalar(u64, was, ask.hash) == null) continue;
            if (shown and ask.left) {
                ask.pushed_ns = units.clock(.MONOTONIC);
                back = true;
            }
            ask.left = !shown;
        }
        if (back) if (q.data) |waker| waker.wake();
    }

    pub fn isFull(q: *const Queue, count: usize, bytes: usize) bool {
        return count >= q.ready or bytes > ready_bytes - picture_bytes;
    }

    fn waiting(q: *const Queue, next: ?pictures.Image) usize {
        var bytes = q.uploading.load(.monotonic) + if (next) |image| image.data.len else 0;
        for (q.done.items) |ask| bytes += if (ask.image) |image| image.data.len else 0;
        return bytes;
    }

    fn hasRoom(q: *const Queue, next: ?pictures.Image) bool {
        var raw: usize = 0;
        for (q.done.items) |ask| raw += @intFromBool(!isCoded(ask.image));
        return !q.isFull(raw, q.waiting(next));
    }

    fn isCoded(image: ?pictures.Image) bool {
        return if (image) |held| held.block_levels != 0 else false;
    }

    pub fn tell(q: *Queue, held: *usize, bytes: usize) void {
        const was = held.*;
        held.* = bytes;
        pictures.drawn_ns.store(units.clock(.MONOTONIC), .monotonic);
        _ = q.uploading.fetchAdd(bytes -% was, .monotonic);
        if (bytes < was) if (q.data) |waker| waker.wake();
    }

    pub fn take(q: *Queue, list: *std.ArrayList(Ask), to: ?loop.WakerRef) ?Ask {
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        for (list.items, 0..) |a, at| {
            if (to == null or a.to.same(to.?)) return list.orderedRemove(at);
        }
        return null;
    }

    pub fn claim(q: *Queue, to: loop.WakerRef, url: []const u8, until_ns: u64) ?Ask {
        while (true) {
            const made = q.made.load(.acquire);
            const left_ns = until_ns -| units.clock(.MONOTONIC);
            {
                while (!q.lock.tryLock()) std.atomic.spinLoopHint();
                defer q.lock.unlock();
                for (q.done.items, 0..) |ask, at| {
                    if (ask.image == null or !ask.to.same(to)) continue;
                    if (!std.mem.eql(u8, ask.url, url)) continue;
                    if (q.data) |waker| waker.wake();
                    return q.done.orderedRemove(at);
                }
                if (!q.isNear(hashOf(url), left_ns)) break;
            }
            const span: std.Io.Clock.Duration =
                .{ .raw = .fromNanoseconds(left_ns), .clock = .awake };
            const io = std.Io.Threaded.global_single_threaded.io();
            io.futexWaitTimeout(u32, &q.made.raw, made, .{ .duration = span }) catch return null;
        }
        return q.fetch(to, url);
    }

    fn indexOf(q: *const Queue, to: loop.WakerRef, hash: u64) ?usize {
        return for (q.items.items, 0..) |ask, at| {
            if (ask.hash == hash and ask.to.same(to)) break at;
        } else null;
    }

    fn fetch(q: *Queue, to: loop.WakerRef, url: []const u8) ?Ask {
        const hash = hashOf(url);
        if (q.read[0] != q.paint) q.read = .{ q.paint, 0, q.read[2] };
        if (q.read[1] >= read_ns) return null;
        const size = size: {
            while (!q.lock.tryLock()) std.atomic.spinLoopHint();
            defer q.lock.unlock();
            const kept = q.items.items[q.indexOf(to, hash) orelse return null];
            if (!kept.left) return null;
            break :size kept.path.len;
        };
        const begun_ns = units.clock(.MONOTONIC);
        const image = pictures.fromBlocks(q.gpa, url[url.len - size ..]);
        q.read[1] += units.clock(.MONOTONIC) -| begun_ns;
        const held = image orelse return null;
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        const at = q.indexOf(to, hash) orelse {
            held.release();
            return null;
        };
        var ask = q.items.orderedRemove(at);
        ask.image = held;
        q.read[2] += 1;
        return ask;
    }

    fn isNear(q: *const Queue, hash: u64, left_ns: u64) bool {
        const start = q.nextAt(0) orelse q.items.items.len;
        const fresh = q.items.items[start..];
        if (left_ns == 0 or (fresh.len + 1) * q.took_ns > left_ns) return false;
        if (q.turning[0] == hash) return q.turning[1] == q.paint;
        for (fresh) |ask| {
            if (ask.hash == hash) return !ask.left and ask.paint == q.paint and ask.asked_ns == 0;
        }
        return false;
    }

    fn note(q: *Queue, took_ns: u64, coded: bool) void {
        q.turning = .{ 0, 0 };
        if (!coded) {
            q.served = .{ q.served[0] + 1, q.served[1] + took_ns };
            q.took_ns = @min(took_ns, q.served[1] / q.served[0]);
        }
        _ = q.made.fetchAdd(1, .release);
        if (q.nextAt(0) != null) return;
        const count, const spent_ns = q.served;
        const longest_ns = q.waited_ns;
        q.served, q.waited_ns = .{ @splat(0), 0 };
        if (count <= 2 * near and longest_ns < slow_ns) return;
        const us = std.time.ns_per_us;
        const line = "{d} covers decoded in {d} us, longest wait {d} us, {d} out of view, " ++
            "{d} read by the paint so far";
        const left = q.items.items.len;
        const values = .{ count, spent_ns / us, longest_ns / us, left, q.read[2] };
        std.log.scoped(.app).info(line, values);
    }

    pub fn storePipelines(q: *Queue, bytes: []u8) void {
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        const old = q.pipelines;
        q.pipelines = bytes;
        q.lock.unlock();
        if (old) |kept| zui.pipeline_cache.free(kept);
        q.data.?.wake();
    }

    pub fn serve(q: *Queue, _: loop.Readiness) void {
        _ = q.data.?.drain();
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        const pipelines = q.pipelines;
        q.pipelines = null;
        q.lock.unlock();
        if (pipelines) |bytes| zui.pipeline_cache.store(bytes);
        if (q.glyphs.serve(q.gpa, q.events, q)) return q.data.?.wake();
        var got = q.pick() orelse return;
        const begun_ns = units.clock(.MONOTONIC);
        got.image = if (got.full_res)
            pictures.fromFileFullRes(q.gpa, got.path)
        else
            pictures.fromFile(q.gpa, got.path);
        defer std.Io.Threaded.global_single_threaded.io().futexWake(u32, &q.made.raw, 1);
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        q.waited_ns = @max(q.waited_ns, units.clock(.MONOTONIC) -| got.pushed_ns);
        q.note(units.clock(.MONOTONIC) -| begun_ns, isCoded(got.image));
        if (q.items.items.len != 0 and q.hasRoom(got.image)) q.data.?.wake();
        if (got.to.alone()) return q.free(got);
        q.done.append(q.gpa, got) catch return q.free(got);
        got.to.wake();
    }

    fn pick(q: *Queue) ?Ask {
        for (0..near) |skip| {
            if (skip != 0 and q.events.?.pending(q)) return null;
            while (!q.lock.tryLock()) std.atomic.spinLoopHint();
            const at = if (q.isFull(0, q.waiting(null))) null else q.nextAt(skip);
            const newest = if (at) |index| q.items.orderedRemove(index) else null;
            if (newest) |found| q.turning = .{ found.hash, found.paint };
            q.lock.unlock();
            var ask = newest orelse return null;
            if (q.isReady(&ask) or !q.wakeLater()) return ask;
            while (!q.lock.tryLock()) std.atomic.spinLoopHint();
            defer q.lock.unlock();
            q.turning = .{ 0, 0 };
            _ = q.made.fetchAdd(1, .release);
            std.Io.Threaded.global_single_threaded.io().futexWake(u32, &q.made.raw, 1);
            q.items.insert(q.gpa, @min(at.?, q.items.items.len), ask) catch return ask;
        }
        return null;
    }

    fn nextAt(q: *const Queue, skip: usize) ?usize {
        const items = q.items.items;
        var first: ?usize = null;
        var at = items.len;
        while (at > 0) {
            at -= 1;
            if (items[at].left) continue;
            if (first) |found| if (items[at].paint != items[found].paint) break;
            first = at;
        }
        const start = first orelse return null;
        var passed: usize = 0;
        for (items[start..], start..) |ask, index| {
            if (ask.left) continue;
            if (passed == skip) return index;
            passed += 1;
        }
        return null;
    }

    fn isReady(q: *Queue, ask: *Ask) bool {
        const events = q.events orelse return true;
        if (ask.asked_ns == 0) ask.asked_ns = events.now();
        if (events.now() - ask.asked_ns > wait_ns) return true;
        return pictures.isResident(q.gpa, ask.path);
    }

    fn wakeLater(q: *Queue) bool {
        const events = q.events.?;
        if (q.later == null) q.later = events.addTimer(.init(q, rouse)) catch return false;
        events.arm(q.later.?, 1);
        return true;
    }

    fn rouse(q: *Queue) void {
        q.data.?.wake();
    }

    pub fn free(q: *Queue, ask: Ask) void {
        q.gpa.free(ask.url);
        if (ask.image) |image| image.release();
        ask.to.release();
    }
};

test "the queue is bounded and gives the oldest ask back" {
    const me_raw = try loop.Waker.create(std.testing.allocator);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var q: Queue = .{ .gpa = std.testing.allocator, .limit = 3 };
    defer {
        for ([_]*std.ArrayList(Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(q.gpa);
        }
    }
    for ([_][]const u8{ "/a", "/b", "/c" }) |url| {
        try std.testing.expect(try q.push(me, url, 0) == null);
    }
    const gone = (try q.push(me, "/d", 0)).?;
    defer q.free(gone);
    try std.testing.expectEqualStrings("/a", gone.url);
    try std.testing.expectEqual(@as(usize, 3), q.items.items.len);
}

test "the queue gives the asks in screen order and keeps one ask for a url" {
    const me_raw = try loop.Waker.create(std.testing.allocator);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var q: Queue = .{ .gpa = std.testing.allocator, .limit = 8 };
    defer {
        for ([_]*std.ArrayList(Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(q.gpa);
        }
    }
    const urls = [_][]const u8{ "/a", "/b", "/a", "/c" };
    for (urls) |url| try std.testing.expect(try q.push(me, url, 0) == null);
    try std.testing.expectEqual(@as(usize, 3), q.items.items.len);
    for ([_][]const u8{ "/a", "/b", "/c" }) |url| {
        const ask = q.take(&q.items, null).?;
        defer q.free(ask);
        try std.testing.expectEqualStrings(url, ask.url);
    }
    try std.testing.expect(q.take(&q.items, null) == null);
}

test "a paint waits only for its own covers, and only when all of them fit in the time" {
    const gpa = std.testing.allocator;
    const me_raw = try loop.Waker.create(gpa);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var q: Queue = .{ .gpa = gpa, .took_ns = 100 };
    defer {
        while (q.take(&q.items, null)) |ask| q.free(ask);
        q.items.deinit(gpa);
    }
    for ([_][]const u8{ "/old", "/a", "/b" }, [_]u32{ 1, 2, 2 }) |url, turn| {
        q.paint = turn;
        try std.testing.expect(try q.push(me, url, 0) == null);
    }
    for ([_][]const u8{ "/old", "/a", "/b" }, [_]bool{ false, true, true }) |url, near_now| {
        try std.testing.expectEqual(near_now, q.isNear(hashOf(url), 300));
        try std.testing.expect(!q.isNear(hashOf(url), 299));
    }
    q.free(q.items.pop().?);
    q.turning = .{ hashOf("/b"), 2 };
    try std.testing.expect(q.isNear(hashOf("/b"), 200));
    q.paint = 3;
    for ([_][]const u8{ "/a", "/b" }) |url| try std.testing.expect(!q.isNear(hashOf(url), 200));
    try std.testing.expect(q.claim(me, "/a", 0) == null);
}

test "a cover that left the view waits until its card is shown again" {
    const gpa = std.testing.allocator;
    const me_raw = try loop.Waker.create(gpa);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var q: Queue = .{ .gpa = gpa };
    defer {
        while (q.take(&q.items, null)) |ask| q.free(ask);
        q.items.deinit(gpa);
    }
    for ([_][]const u8{ "/a", "/b", "/unseen" }) |url| {
        try std.testing.expect(try q.push(me, url, 0) == null);
        q.paint += 1;
    }
    const a, const b = .{ hashOf("/a"), hashOf("/b") };
    try std.testing.expectEqual(2, q.nextAt(0));
    q.follow(me, &.{ a, b }, &.{b});
    try std.testing.expectEqual(2, q.nextAt(0));
    q.free(q.items.pop().?);
    try std.testing.expectEqual(1, q.nextAt(0));
    try std.testing.expectEqual(null, q.nextAt(1));
    q.follow(me, &.{b}, &.{a});
    try std.testing.expectEqual(0, q.nextAt(0));
    q.follow(me, &.{a}, &.{});
    try std.testing.expectEqual(null, q.nextAt(0));
}

test "a paint reads a block file whose ask left the view and is shown again" {
    if (builtin.os.tag != .linux or builtin.abi.isAndroid()) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const root = buffer[0..try tmp.dir.realPath(io, &buffer)];
    const me_raw = try loop.Waker.create(gpa);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var q: Queue = .{ .gpa = gpa };
    defer {
        while (q.take(&q.items, null)) |ask| q.free(ask);
        q.items.deinit(gpa);
    }
    var bytes: [pictures.blocks.head_bytes + 21_840]u8 = @splat(0);
    bytes[0..4].* = "BC7 ".*;
    for ([_]usize{ 4, 8 }) |at| bytes[at] = 8;
    for ([_][]const u8{ "coded", "plain" }) |name| {
        const coded = name[0] == 'c';
        const data: []const u8 = if (coded) &bytes else bytes[0..64];
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = data });
        const url = try std.fs.path.join(gpa, &.{ root, name });
        defer gpa.free(url);
        try std.testing.expect(try q.push(me, url, 0) == null);
        q.follow(me, &.{hashOf(url)}, &.{});
        const ask = q.claim(me, url, 0) orelse {
            try std.testing.expect(!coded and q.items.items.len == 1);
            continue;
        };
        defer q.free(ask);
        try std.testing.expect(coded and q.items.items.len == 0);
        try std.testing.expectEqual(6, ask.image.?.block_levels);
    }
}

test "a click is answered in the same render turn while the cover decode waits on the data loop" {
    const gpa = std.testing.allocator;
    const Probe = struct {
        clicks: u32 = 0,
        wakes: u32 = 0,
        fn click(p: *@This()) void {
            p.clicks += 1;
        }
        fn wake(p: *@This()) void {
            p.wakes += 1;
        }
    };
    var probe: Probe = .{};
    var render: loop.Loop = try .init(gpa, .{ .on_wake = .init(&probe, Probe.wake) });
    defer render.deinit();
    var data: loop.Loop = try .init(gpa, .{});
    defer data.deinit();
    const data_waker = try loop.Waker.create(gpa);
    defer data_waker.release();
    var q: Queue = .{ .gpa = gpa, .data = loop.WakerRef.from(data_waker) };
    defer {
        for ([_]*std.ArrayList(Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(q.gpa);
        }
    }
    _ = try data.watch(data_waker.fd, .read, .init(&q, Queue.serve));
    const to = loop.WakerRef.from(render.waker());
    for ([_][]const u8{ "/covers/a", "/covers/b" }) |url| {
        try std.testing.expect(try q.push(to, url, 0) == null);
    }
    render.arm(try render.addTimer(.init(&probe, Probe.click)), 0);
    try render.turn(0);
    try std.testing.expectEqual(@as(u32, 1), probe.clicks);
    try std.testing.expectEqual(@as(u32, 0), probe.wakes);
    try std.testing.expect(q.take(&q.done, to) == null);
    try data.turn(0);
    try std.testing.expectEqual(@as(usize, 1), q.items.items.len);
    try render.turn(0);
    try std.testing.expectEqual(@as(u32, 1), probe.wakes);
    const got = q.take(&q.done, to).?;
    defer q.free(got);
    try std.testing.expectEqualStrings("/covers/a", got.url);
    try std.testing.expect(got.image == null);
}

test "a cover whose file is not in memory lets the next cover go first and then arrives" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(io, "cold", .{});
    defer file.close(io);
    try file.setLength(io, 1 << 20);
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const root = buffer[0..try tmp.dir.realPath(io, &buffer)];
    const cold = try std.fs.path.join(gpa, &.{ root, "cold" });
    defer gpa.free(cold);
    const me_raw = try loop.Waker.create(gpa);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var data: loop.Loop = try .init(gpa, .{});
    defer data.deinit();
    const data_waker = try loop.Waker.create(gpa);
    defer data_waker.release();
    var q: Queue = .{ .gpa = gpa, .data = loop.WakerRef.from(data_waker), .events = &data };
    defer {
        for ([_]*std.ArrayList(Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(q.gpa);
        }
    }
    _ = try data.watch(data_waker.fd, .read, .init(&q, Queue.serve));
    for ([_][]const u8{ cold, "/warm" }) |url| {
        try std.testing.expect(try q.push(me, url, 0) == null);
    }
    try data.turn(0);
    try std.testing.expectEqual(@as(usize, 1), q.done.items.len);
    try std.testing.expectEqualStrings("/warm", q.done.items[0].url);
    try std.testing.expectEqualStrings(cold, q.items.items[0].url);
    try std.testing.expect(q.made.load(.monotonic) >= 2);
    for (0..2000) |_| if (q.items.items.len != 0) try data.turn(10);
    try std.testing.expectEqual(@as(usize, 2), q.done.items.len);
}

test "the queue keeps the picture asks of 160 visible cards at 4K" {
    const me_raw = try loop.Waker.create(std.testing.allocator);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var q: Queue = .{ .gpa = std.testing.allocator };
    defer {
        while (q.take(&q.items, null)) |ask| q.free(ask);
        q.items.deinit(q.gpa);
    }
    var name: [8]u8 = undefined;
    for (0..160) |at| {
        const url = try std.fmt.bufPrint(&name, "/{d}", .{at});
        try std.testing.expect(try q.push(me, url, 0) == null);
    }
    try std.testing.expectEqual(@as(usize, 160), q.items.items.len);
    const first = q.take(&q.items, null).?;
    defer q.free(first);
    try std.testing.expectEqualStrings("/0", first.url);
}

test "decoded pictures that wait for the render turn stop at the ready limit" {
    const gpa = std.testing.allocator;
    const me_raw = try loop.Waker.create(gpa);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    var data: loop.Loop = try .init(gpa, .{});
    defer data.deinit();
    const data_waker = try loop.Waker.create(gpa);
    defer data_waker.release();
    var q: Queue = .{ .gpa = gpa, .data = loop.WakerRef.from(data_waker) };
    defer {
        for ([_]*std.ArrayList(Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(q.gpa);
        }
    }
    _ = try data.watch(data_waker.fd, .read, .init(&q, Queue.serve));
    for ([_][]const u8{ "/a", "/b", "/c", "/d", "/e", "/f" }) |url| {
        try std.testing.expect(try q.push(me, url, 0) == null);
    }
    for (0..8) |_| try data.turn(0);
    try std.testing.expectEqual(@as(usize, 5), q.done.items.len);
    try std.testing.expectEqual(@as(usize, 6) - q.ready - 1, q.items.items.len);
    q.free(q.take(&q.done, me).?);
    q.data.?.wake();
    for (0..8) |_| try data.turn(0);
    try std.testing.expectEqual(q.ready + 1, q.done.items.len);
    try std.testing.expectEqual(@as(usize, 6) - q.ready - 2, q.items.items.len);
}

test "two decoded pictures of 512 px leave no room for a third" {
    const gpa = std.testing.allocator;
    const me_raw = try loop.Waker.create(gpa);
    defer me_raw.release();
    const me = loop.WakerRef.from(me_raw);
    const pixels = try gpa.alloc(u8, 512 * 512 * 4);
    defer gpa.free(pixels);
    var q: Queue = .{ .gpa = gpa };
    defer {
        while (q.take(&q.done, null)) |ask| q.free(ask);
        q.done.deinit(gpa);
    }
    var image: pictures.Image = .{ .width = 512, .height = 512, .data = pixels };
    image.borrowed = true;
    try std.testing.expect(q.hasRoom(image));
    var uploads: usize = 0;
    q.tell(&uploads, 2 * pixels.len);
    try std.testing.expect(!q.hasRoom(null));
    q.tell(&uploads, 0);
    for (0..2) |_| {
        try std.testing.expect(q.hasRoom(null));
        const url = try gpa.dupe(u8, "/a");
        errdefer gpa.free(url);
        try q.done.append(gpa, .{ .to = me, .url = url, .path = url, .image = image });
        me.retain();
    }
    try std.testing.expect(!q.hasRoom(null));
    try std.testing.expect(q.claim(me, "/b", 0) == null);
    q.free(q.claim(me, "/a", 0).?);
    try std.testing.expect(q.hasRoom(null));
    q.free(q.take(&q.done, me).?);
    image = .{ .width = 8, .height = 8, .data = pixels[0..64], .block_levels = 6 };
    image.borrowed = true;
    for (0..2 * q.ready) |_| {
        const url = try gpa.dupe(u8, "/c");
        errdefer gpa.free(url);
        try q.done.append(gpa, .{ .to = me, .url = url, .path = url, .image = image });
        me.retain();
    }
    try std.testing.expect(q.hasRoom(null));
}

test {
    _ = @import("painter.zig");
}
