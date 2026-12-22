// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const loop = @import("loop");
const pictures = @import("pictures");
const raster = @import("../text/raster.zig");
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
};

const near = 4;
const wait_ns = 250 * std.time.ns_per_ms;
const ready_bytes = 2 << 20;
const picture_bytes = pictures.edge * pictures.edge * 4;

const Later = struct {
    gpa: std.mem.Allocator,
    events: *loop.Loop,
    data: loop.WakerRef,
    timer: loop.Timer,

    fn fire(l: *Later) void {
        l.events.removeTimer(l.timer);
        l.data.wake();
        l.data.release();
        l.gpa.destroy(l);
    }
};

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
    again_ns: u64 = 0,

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
        });
        to.retain();
        if (q.data) |waker| if (q.hasRoom(null)) waker.wake();
        if (q.items.items.len <= q.limit) return null;
        for (q.items.items, 0..) |kept, at| {
            if (kept.to.same(to)) return q.items.orderedRemove(at);
        }
        unreachable;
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
        return !q.isFull(q.done.items.len, q.waiting(next));
    }

    pub fn tell(q: *Queue, held: *usize, bytes: usize) void {
        const was = held.*;
        held.* = bytes;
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
        got.image = if (got.full_res)
            pictures.fromFileFullRes(q.gpa, got.path)
        else
            pictures.fromFile(q.gpa, got.path);
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        if (q.items.items.len != 0 and q.hasRoom(got.image)) q.data.?.wake();
        if (got.to.alone()) return q.free(got);
        q.done.append(q.gpa, got) catch return q.free(got);
        got.to.wake();
    }

    fn pick(q: *Queue) ?Ask {
        for (0..near) |skip| {
            if (skip != 0 and q.events.?.pending(q)) return null;
            while (!q.lock.tryLock()) std.atomic.spinLoopHint();
            var at = q.items.items.len;
            const last = if (at == 0) 0 else q.items.items[at - 1].paint;
            while (at > 0 and q.items.items[at - 1].paint == last) at -= 1;
            at += skip;
            const none = at >= q.items.items.len or q.isFull(0, q.waiting(null));
            const newest = if (none) null else q.items.orderedRemove(at);
            q.lock.unlock();
            var ask = newest orelse return null;
            if (q.isReady(&ask) or !q.wakeLater()) return ask;
            while (!q.lock.tryLock()) std.atomic.spinLoopHint();
            defer q.lock.unlock();
            q.items.insert(q.gpa, @min(at, q.items.items.len), ask) catch return ask;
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
        if (events.now() < q.again_ns) return true;
        const later = q.gpa.create(Later) catch return false;
        const timer = events.addTimer(.init(later, Later.fire)) catch {
            q.gpa.destroy(later);
            return false;
        };
        later.* = .{ .gpa = q.gpa, .events = events, .data = q.data.?, .timer = timer };
        q.data.?.retain();
        events.arm(timer, 1);
        q.again_ns = events.now() + std.time.ns_per_ms;
        return true;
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
    for (0..2000) |_| if (q.items.items.len != 0) try data.turn(10);
    try std.testing.expectEqual(@as(usize, 2), q.done.items.len);
    while (data.waitMs() >= 0) try data.turn(10);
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
}

test {
    _ = @import("painter.zig");
}
