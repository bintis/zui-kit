// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const loop = @import("loop");
const outlines = @import("outline.zig");
const android = @import("android_fonts.zig");
const units = @import("../units.zig");

const Allocator = std.mem.Allocator;
const log = std.log.scoped(.text);
const Box = outlines.Box;

pub const capacity = 512;
const batch = 4;
pub const free: u32 = 0;
const posted: u32 = 1;
pub const running: u32 = 2;
const dropped: u32 = 3;
const done: u32 = 4;
const idle: u8 = 0;
const serving: u8 = 1;
const closing: u8 = 2;

pub const Job = struct {
    font: ?*c.hb_font_t = null,
    data: []const u8 = "",
    index: c_int = 0,
    han: bool = false,
    pixels: ?[*]u8 = null,
    box: Box = .{ .left = 0, .top = 0, .w = 0, .h = 0 },
    id: u32 = 0,
    size: u32 = 0,
};

const Open = struct { font: ?*c.hb_font_t = null, ft: c.FT_Face = null, size: u32 = 0 };

pub fn loading(unhinted: bool) i32 {
    return if (unhinted) 0x1000A else 0x10008;
}

pub const File = struct {
    name: [1024]u8 = undefined,
    path: ?[:0]const u8 = null,
    blob: ?*c.hb_blob_t = null,
    state: std.atomic.Value(u32) = .init(free),
};

pub const Ring = struct {
    jobs: [capacity]Job = @splat(.{}),
    states: [capacity]std.atomic.Value(u32) = @splat(.init(free)),
    top: std.atomic.Value(u32) = .init(0),
    awake: std.atomic.Value(bool) = .init(false),
    bench: std.atomic.Value(u8) = .init(idle),
    spare: std.atomic.Value(bool) = .init(false),
    head: u32 = 0,
    fresh: u32 = 0,
    live: u32 = 0,
    library: c.FT_Library = null,
    guard: std.atomic.Mutex = .unlocked,
    outline: outlines.Outline = .{},
    faces: [8]Open = @splat(.{}),
    served: std.atomic.Value(u64) = .init(0),
    served_ns: std.atomic.Value(u64) = .init(0),
    since: u32 = 0,
    files: [16]File = @splat(.{}),
    system: std.atomic.Value(?*android.System) = .init(null),
    data: ?loop.WakerRef = null,

    pub fn post(r: *Ring, gpa: Allocator, job: Job) ?u16 {
        const at = r.head % capacity;
        if (!r.reclaim(gpa, at)) return null;
        r.jobs[at] = job;
        r.states[at].store(posted, .release);
        r.head +%= 1;
        r.top.store(r.head, .release);
        r.live += 1;
        r.fresh += 1;
        return @intCast(at + 1);
    }

    fn reclaim(r: *Ring, gpa: Allocator, at: usize) bool {
        const state = &r.states[at];
        if (r.head -% r.since >= capacity and state.load(.acquire) != free) return false;
        switch (state.load(.acquire)) {
            free => return true,
            done => {
                r.finish(gpa, @intCast(at + 1));
                return true;
            },
            posted => return state.cmpxchgStrong(posted, free, .acq_rel, .monotonic) == null,
            else => return false,
        }
    }

    pub fn counts(r: *Ring) [2]u64 {
        return .{ r.served.swap(0, .monotonic), r.served_ns.swap(0, .monotonic) };
    }

    pub fn kick(r: *Ring, data: loop.WakerRef, soon: bool) void {
        if (r.fresh < @as(u32, if (soon) 1 else batch)) return;
        r.fresh = 0;
        if (!r.awake.swap(true, .acq_rel)) data.wake();
    }

    pub fn holds(r: *Ring, hint: u16, font: *c.hb_font_t, id: u32, size: u32) bool {
        if (hint == 0 or hint > capacity) return false;
        const job = &r.jobs[hint - 1];
        const state = r.states[hint - 1].load(.acquire);
        const kept = state == posted or state == running or state == done;
        return kept and job.font == font and job.id == id and job.size == size;
    }

    pub fn take(r: *Ring, hint: u16, font: *c.hb_font_t, id: u32, size: u32, own: bool) !?*Job {
        if (!r.holds(hint, font, id, size)) return null;
        const state = &r.states[hint - 1];
        var seen = state.load(.acquire);
        if (seen == posted and !own) return error.Busy;
        while (true) seen = switch (seen) {
            posted => state.cmpxchgStrong(posted, free, .acq_rel, .acquire) orelse {
                units.note("taken");
                return null;
            },
            running => return error.Busy,
            done => return &r.jobs[hint - 1],
            else => return null,
        };
    }

    pub fn map(r: *Ring, path: []const u8) void {
        var open: ?*File = null;
        for (&r.files) |*file| {
            const held = file.path orelse {
                open = file;
                continue;
            };
            if (std.mem.eql(u8, held, path)) return;
        }
        const file = open orelse return;
        file.path = std.mem.printSentinel(&file.name, "{s}", .{path}, 0) catch return;
        file.state.store(posted, .release);
    }

    pub fn mapped(r: *Ring, path: []const u8) ?*c.hb_blob_t {
        for (&r.files) |*file| {
            const held = file.path orelse continue;
            if (!std.mem.eql(u8, held, path)) continue;
            _ = file.state.cmpxchgStrong(posted, free, .monotonic, .monotonic);
            settle(&file.state);
            const blob = file.blob;
            file.blob = null;
            file.path = null;
            file.state.store(free, .release);
            return blob;
        }
        return null;
    }

    fn mapNext(r: *Ring) bool {
        for (&r.files) |*file| {
            if (file.state.cmpxchgStrong(posted, running, .acquire, .monotonic) != null) continue;
            defer std.Io.Threaded.global_single_threaded.io().futexWake(u32, &file.state.raw, 1);
            defer file.state.store(done, .release);
            file.blob = c.hb_blob_create_from_file_or_fail(file.path.?.ptr);
            var length: c_uint = 0;
            const blob = file.blob orelse return true;
            const data = c.hb_blob_get_data(blob, &length) orelse return true;
            const hook = @import("text.zig").on_file_map orelse return true;
            hook(@intFromPtr(data), @intFromPtr(data) + length);
            return true;
        }
        return false;
    }

    pub fn finish(r: *Ring, gpa: Allocator, hint: u16) void {
        const job = &r.jobs[hint - 1];
        if (job.pixels) |pixels| gpa.free(pixels[0 .. @as(usize, job.box.w) * job.box.h]);
        job.pixels = null;
        r.states[hint - 1].store(free, .release);
    }

    pub fn sweep(r: *Ring, gpa: Allocator, keep: bool) void {
        r.since = r.head;
        if (r.live == 0) return;
        r.live = 0;
        r.fresh = 0;
        for (&r.states, 1..) |*state, hint| {
            var seen = state.load(.acquire);
            while (seen == posted or (seen == running and !keep)) {
                const want = if (seen == posted) free else dropped;
                seen = state.cmpxchgStrong(seen, want, .acq_rel, .acquire) orelse break;
            }
            if (seen == done and !keep) r.finish(gpa, @intCast(hint));
        }
    }

    pub fn rest(r: *Ring, gpa: Allocator) void {
        r.live = capacity;
        r.sweep(gpa, false);
        r.spare.store(true, .seq_cst);
        r.tidy(gpa);
    }

    pub fn close(r: *Ring, gpa: Allocator) void {
        r.rest(gpa);
        while (r.spare.load(.seq_cst)) : (std.atomic.spinLoopHint()) r.tidy(gpa);
        while (r.bench.cmpxchgWeak(idle, closing, .acquire, .monotonic) != null)
            std.atomic.spinLoopHint();
        r.shut();
        r.system.store(null, .release);
        r.bench.store(idle, .release);
        for (&r.states) |*state| while (state.load(.acquire) == dropped) std.atomic.spinLoopHint();
        for (&r.files) |*file| {
            const blob = r.mapped(file.path orelse continue) orelse continue;
            c.hb_blob_destroy(blob);
        }
    }

    pub fn serve(r: *Ring, gpa: Allocator, events: ?*loop.Loop, own: *const anyopaque) bool {
        if (r.bench.cmpxchgStrong(idle, serving, .acquire, .monotonic) != null) return false;
        defer {
            r.bench.store(idle, .seq_cst);
            r.tidy(gpa);
        }
        var cleared = false;
        while (true) {
            const at = r.next() orelse {
                const system = r.system.load(.acquire);
                if (cleared) return r.mapNext() or (system != null and system.?.holdNext());
                _ = r.awake.swap(false, .acq_rel);
                cleared = true;
                continue;
            };
            if (events) |e| if (e.pending(own)) return true;
            if (r.states[at].cmpxchgStrong(posted, running, .acquire, .monotonic) != null) continue;
            r.run(gpa, at);
        }
    }

    fn next(r: *Ring) ?usize {
        const top = r.top.load(.acquire);
        for (0..capacity) |ahead| {
            const at = (top +% @as(u32, @intCast(ahead))) % capacity;
            if (r.states[at].load(.monotonic) == posted) return at;
        }
        return null;
    }

    fn run(r: *Ring, gpa: Allocator, at: usize) void {
        const job = &r.jobs[at];
        const state = &r.states[at];
        defer std.Io.Threaded.global_single_threaded.io().futexWake(u32, &state.raw, 1);
        const begun = units.clock(.MONOTONIC);
        const cpu = units.clock(.THREAD_CPUTIME_ID);
        const seen, const read = .{ units.faults(.thread), units.faults(.disk) };
        const made = r.make(gpa, job);
        const took = units.clock(.MONOTONIC) -| begun;
        const line = "a glyph job took {d} us, cpu {d}, {d} pages in, {d} read";
        if (took > std.time.ns_per_ms) log.info(line, .{
            took / 1000,
            (units.clock(.THREAD_CPUTIME_ID) -| cpu) / 1000,
            units.faults(.thread) -| seen,
            units.faults(.disk) -| read,
        });
        if (made and state.cmpxchgStrong(running, done, .release, .monotonic) == null) {
            _ = r.served_ns.fetchAdd(took, .monotonic);
            _ = r.served.fetchAdd(1, .monotonic);
            return;
        }
        if (made) gpa.free(job.pixels.?[0 .. @as(usize, job.box.w) * job.box.h]);
        job.pixels = null;
        state.store(free, .release);
    }

    fn make(r: *Ring, gpa: Allocator, job: *Job) bool {
        const font = job.font orelse return false;
        var pixels: std.ArrayList(u8) = .empty;
        defer pixels.deinit(gpa);
        const box = (if (job.data.len == 0)
            r.outline.raster(gpa, r.opened() orelse return false, font, job.id, job.size, &pixels)
        else
            r.hinted(gpa, job, &pixels)) orelse return false;
        const owned = pixels.toOwnedSlice(gpa) catch |err| {
            log.warn("a glyph is not drawn: {t}", .{err});
            return false;
        };
        job.pixels = owned.ptr;
        job.box = box;
        return true;
    }

    fn lock(r: *Ring) void {
        while (!r.guard.tryLock()) std.atomic.spinLoopHint();
    }

    fn opened(r: *Ring) c.FT_Library {
        r.lock();
        defer r.guard.unlock();
        return r.shared();
    }

    fn shared(r: *Ring) c.FT_Library {
        if (r.library == null and c.FT_Init_FreeType(&r.library) != 0) r.library = null;
        return r.library;
    }

    fn faceOf(r: *Ring, job: *const Job) ?*Open {
        const at = for (r.faces, 0..) |held, at| {
            if (held.font == job.font) break at;
        } else r.faces.len - 1;
        std.mem.rotate(Open, r.faces[0 .. at + 1], at);
        const held = &r.faces[0];
        if (held.font == job.font) return held;
        if (held.ft != null) _ = c.FT_Done_Face(held.ft);
        held.* = .{};
        const length: c.FT_Long = @intCast(job.data.len);
        const library = r.shared() orelse return null;
        const made = c.FT_New_Memory_Face(library, job.data.ptr, length, job.index, &held.ft);
        if (made != 0) return null;
        held.font = job.font;
        return held;
    }

    pub fn hinted(r: *Ring, gpa: Allocator, job: *const Job, pixels: *std.ArrayList(u8)) ?Box {
        r.lock();
        defer r.guard.unlock();
        pixels.clearRetainingCapacity();
        const held = r.faceOf(job) orelse return null;
        if (held.size != job.size) _ = c.FT_Set_Char_Size(held.ft, 0, @intCast(job.size), 72, 72);
        held.size = job.size;
        if (c.FT_Load_Glyph(held.ft, job.id, loading(job.han)) != 0) return null;
        const glyph = held.ft.*.glyph;
        if (c.FT_Render_Glyph(glyph, 0) != 0) return null;
        const bitmap = glyph.*.bitmap;
        if (bitmap.width == 0 or bitmap.rows == 0 or bitmap.pitch <= 0) return null;
        if (bitmap.pixel_mode != 2) return null;
        const box: Box = .{
            .left = glyph.*.bitmap_left,
            .top = glyph.*.bitmap_top,
            .w = @intCast(bitmap.width),
            .h = @intCast(bitmap.rows),
        };
        const from: [*]const u8 = bitmap.buffer;
        const row: usize = @intCast(bitmap.pitch);
        for (0..box.h) |y| pixels.appendSlice(gpa, from[y * row ..][0..box.w]) catch |err| {
            log.warn("a glyph is not drawn: {t}", .{err});
            return null;
        };
        return box;
    }

    fn tidy(r: *Ring, gpa: Allocator) void {
        if (!r.spare.load(.seq_cst)) return;
        if (r.bench.cmpxchgStrong(idle, closing, .seq_cst, .seq_cst) != null) return;
        if (r.spare.swap(false, .seq_cst)) {
            r.lock();
            if (r.faces[0].font == null) r.shut();
            r.guard.unlock();
            r.outline.deinit(gpa);
        }
        r.bench.store(idle, .seq_cst);
    }

    fn shut(r: *Ring) void {
        if (r.library != null) _ = c.FT_Done_FreeType(r.library);
        r.library = null;
        r.faces = @splat(.{});
    }
};

fn settle(state: *std.atomic.Value(u32)) void {
    const io = std.Io.Threaded.global_single_threaded.io();
    while (state.load(.acquire) == running) io.futexWaitUncancelable(u32, &state.raw, running);
}

const testing = std.testing;
const Fonts = @import("fonts.zig").Fonts;
const size26: u32 = 26 * 64;

fn han(f: *Fonts) ?*c.hb_font_t {
    const chain = f.chain(&.{}, 400, "zh-CN") orelse return null;
    const index = f.covering(chain, 0x97f3, false) orelse return null;
    return (f.faceAt(index) orelse return null).outline;
}

fn glyphs(font: *c.hb_font_t, ids: []u32) void {
    for (ids, 0..) |*id, step| {
        var glyph: c.hb_codepoint_t = 0;
        _ = c.hb_font_get_nominal_glyph(font, @intCast(0x4e00 + step * 41), &glyph);
        id.* = glyph;
    }
}

fn serveAll(r: *Ring) void {
    _ = r.serve(testing.allocator, null, r);
}

test "glyph jobs on the render thread, on the data thread and mixed equal the render raster" {
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const font = han(&f) orelse return error.SkipZigTest;
    var ids: [capacity]u32 = undefined;
    glyphs(font, &ids);
    var want: outlines.Outline = .{};
    defer want.deinit(gpa);
    var pixels: std.ArrayList(u8) = .empty;
    defer pixels.deinit(gpa);
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    defer r.close(gpa);
    for ([_]u8{ 0, 1, 2 }) |mode| {
        var hints: [capacity]u16 = undefined;
        for (&hints, ids) |*hint, id|
            hint.* = r.post(gpa, .{ .font = font, .id = id, .size = size26 }) orelse unreachable;
        const helper = if (mode == 0) null else try std.Thread.spawn(.{}, serveAll, .{r});
        if (mode == 1) helper.?.join();
        var made: usize = 0;
        var taken: usize = 0;
        for (hints, ids) |hint, id| {
            const box = want.raster(gpa, f.library, font, id, size26, &pixels);
            made += @intFromBool(box != null);
            const job = (r.take(hint, font, id, size26, true) catch continue) orelse continue;
            defer r.finish(gpa, hint);
            taken += 1;
            try testing.expectEqual(box.?, job.box);
            try testing.expectEqualSlices(u8, pixels.items, job.pixels.?[0..pixels.items.len]);
        }
        if (mode == 2) helper.?.join();
        try testing.expect(made > capacity / 2);
        if (mode == 0) try testing.expectEqual(@as(usize, 0), taken);
        if (mode == 1) try testing.expectEqual(made, taken);
        r.sweep(gpa, false);
        for (&r.states) |*state| try testing.expectEqual(free, state.load(.acquire));
    }
}

test "a full ring keeps the jobs of this frame and takes back an older waiting job" {
    const gpa = testing.allocator;
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    const font: *c.hb_font_t = @ptrFromInt(64);
    var job: Job = .{ .font = font, .size = size26 };
    while (job.id < capacity) : (job.id += 1) try testing.expect(r.post(gpa, job) != null);
    try testing.expect(r.post(gpa, job) == null);
    try testing.expect(r.holds(1, font, 0, size26));
    r.states[0].store(done, .release);
    try testing.expect(r.post(gpa, job) == null);
    try testing.expect(r.holds(1, font, 0, size26));
    r.states[0].store(posted, .release);
    r.since = r.head;
    try testing.expectEqual(@as(?u16, 1), r.post(gpa, job));
    try testing.expect(!r.holds(1, font, 0, size26));
    try testing.expect(r.holds(1, font, capacity, size26));
    r.states[1].store(running, .release);
    try testing.expect(r.post(gpa, .{ .font = font, .id = 7, .size = size26 }) == null);
    r.states[1].store(posted, .release);
    r.sweep(gpa, false);
    try testing.expect(!r.holds(capacity, font, capacity - 1, size26));
    try testing.expectEqual(@as(?u16, 2), r.post(gpa, .{ .font = font, .id = 7, .size = size26 }));
    r.close(gpa);
}

test "a frame sweep cancels the waiting jobs and keeps the finished ones until the rest" {
    const gpa = testing.allocator;
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    const font: *c.hb_font_t = @ptrFromInt(64);
    const made = r.post(gpa, .{ .font = font, .id = 1, .size = size26 }).?;
    const waiting = r.post(gpa, .{ .font = font, .id = 2, .size = size26 }).?;
    r.states[made - 1].store(done, .release);
    r.sweep(gpa, true);
    try testing.expect(r.holds(made, font, 1, size26));
    try testing.expect(!r.holds(waiting, font, 2, size26));
    r.rest(gpa);
    try testing.expect(!r.holds(made, font, 1, size26));
    r.close(gpa);
}

test "the render thread waits for no glyph job, takes it when done and leaves a waiting job" {
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const font = han(&f) orelse return error.SkipZigTest;
    var ids: [1]u32 = undefined;
    glyphs(font, &ids);
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    const hint = r.post(gpa, .{ .font = font, .id = ids[0], .size = size26 }).?;
    try testing.expectError(error.Busy, r.take(hint, font, ids[0], size26, false));
    try testing.expectEqual(posted, r.states[hint - 1].load(.acquire));
    r.states[hint - 1].store(running, .release);
    try testing.expectError(error.Busy, r.take(hint, font, ids[0], size26, true));
    try testing.expectError(error.Busy, r.take(hint, font, ids[0], size26, false));
    try testing.expectEqual(running, r.states[hint - 1].load(.acquire));
    r.run(gpa, hint - 1);
    const job = try r.take(hint, font, ids[0], size26, false);
    try testing.expect(job != null);
    try testing.expectEqual(done, r.states[hint - 1].load(.acquire));
    try testing.expectEqual(@as(u64, 1), r.counts()[0]);
    r.finish(gpa, hint);
    r.close(gpa);
}

test "the data thread serves the oldest waiting job first" {
    const gpa = testing.allocator;
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    const font: *c.hb_font_t = @ptrFromInt(64);
    const first = r.post(gpa, .{ .font = font, .id = 1, .size = size26 }).?;
    const second = r.post(gpa, .{ .font = font, .id = 2, .size = size26 }).?;
    try testing.expectEqual(@as(?usize, first - 1), r.next());
    r.states[first - 1].store(free, .release);
    try testing.expectEqual(@as(?usize, second - 1), r.next());
    r.close(gpa);
}

test "a close at shutdown cancels the jobs, waits for the running job and frees all" {
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const font = han(&f) orelse return error.SkipZigTest;
    var ids: [capacity]u32 = undefined;
    glyphs(font, &ids);
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    for (ids) |id| _ = r.post(gpa, .{ .font = font, .id = id, .size = size26 });
    r.bench.store(serving, .seq_cst);
    r.states[0].store(running, .release);
    r.states[1].store(running, .release);
    r.run(gpa, 1);
    try testing.expect(r.library != null and r.outline.points.capacity != 0);
    const closer = try std.Thread.spawn(.{}, Ring.close, .{ r, gpa });
    while (!r.spare.load(.seq_cst)) std.atomic.spinLoopHint();
    const held = r.states[0].load(.acquire);
    r.states[0].store(free, .release);
    r.bench.store(closing, .seq_cst);
    r.tidy(gpa);
    r.bench.store(idle, .seq_cst);
    closer.join();
    try testing.expectEqual(dropped, held);
    for (&r.states) |*state| try testing.expectEqual(free, state.load(.acquire));
    try testing.expect(r.library == null);
    try testing.expectEqual(@as(usize, 0), r.outline.points.capacity);
}

test "a rest frees the second raster object and the bitmaps of the data thread" {
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const font = han(&f) orelse return error.SkipZigTest;
    var ids: [16]u32 = undefined;
    glyphs(font, &ids);
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    for (ids) |id| _ = r.post(gpa, .{ .font = font, .id = id, .size = size26 });
    try testing.expect(!r.serve(gpa, null, r));
    try testing.expect(r.library != null and r.outline.points.capacity != 0);
    r.rest(gpa);
    try testing.expect(r.library == null);
    try testing.expectEqual(@as(usize, 0), r.outline.points.capacity + r.outline.ends.capacity);
    for (&r.states) |*state| try testing.expectEqual(free, state.load(.acquire));
}

test "glyph jobs wait while the data loop has other ready work" {
    const gpa = testing.allocator;
    var events: loop.Loop = try .init(gpa, .{});
    defer events.deinit();
    const other = try loop.Waker.create(gpa);
    defer other.release();
    const Probe = struct {
        fn hit(_: *loop.Waker, _: loop.Readiness) void {}
    };
    _ = try events.watch(other.fd, .read, .init(other, Probe.hit));
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    const font: *c.hb_font_t = @ptrFromInt(64);
    const hint = r.post(gpa, .{ .font = font, .id = 3, .size = size26 }).?;
    try testing.expect(!events.pending(r));
    other.wake();
    try testing.expect(events.pending(r));
    try testing.expect(r.serve(gpa, &events, r));
    try testing.expectEqual(posted, r.states[hint - 1].load(.acquire));
    r.close(gpa);
}

test "the data thread maps the files of a new chain and the render thread opens no file" {
    const gpa = testing.allocator;
    const hooks = @import("text.zig");
    const Maps = struct {
        var count: usize = 0;
        fn map(_: usize, _: usize) void {
            count += 1;
        }
    };
    const hook = hooks.on_file_map;
    hooks.on_file_map = &Maps.map;
    defer hooks.on_file_map = hook;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    defer r.close(gpa);
    f.ring = r;
    const chain = f.chain(&.{}, 400, "") orelse return error.SkipZigTest;
    while (r.serve(gpa, null, r)) {}
    const mapped = Maps.count;
    try testing.expect(mapped > 0);
    _ = f.covering(chain, 'A', false) orelse return error.SkipZigTest;
    try testing.expectEqual(mapped, Maps.count);
}
