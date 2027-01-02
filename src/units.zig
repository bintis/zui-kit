// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const world = @import("features.zig").active.world;
pub const Rect = @import("zui").Rect;
pub const Color = [4]f32;
pub const Hashed = struct {
    pub fn hash(_: Hashed, k: u64) u64 {
        return k;
    }
    pub fn eql(_: Hashed, a: u64, b: u64) bool {
        return a == b;
    }
};
pub fn snapClamp(val: f64, lo: f64, hi: f64, step: f64) f64 {
    const clamped = std.math.clamp(val, lo, hi);
    if (!(step > 0)) return clamped;
    const steps = @round((clamped - lo) / step);
    return std.math.clamp(lo + steps * step, lo, hi);
}

const turn_gap_ns = std.time.ns_per_s / 16;

pub const FramePacer = struct {
    gap_ns: u64 = 0,
    at_ns: u64 = 0,
    beat_ns: u64 = 0,
    seen_ns: u64 = 0,

    pub fn setRate(p: *FramePacer, fps: ?u32) void {
        p.gap_ns = if (fps) |r| if (r > 0) std.time.ns_per_s / r else 0 else 0;
    }

    pub fn due(p: *FramePacer, now_ns: u64, input_ns: u64) ?u64 {
        const urgent = input_ns > p.at_ns;
        const elapsed = now_ns -% p.at_ns;
        const gap_left_ns = p.gap_ns -| elapsed;
        const late_ns = elapsed -| p.gap_ns;
        if (!urgent and gap_left_ns > std.time.ns_per_ms / 2) return gap_left_ns;
        p.at_ns = @max(now_ns -| @min(late_ns, p.gap_ns), @min(input_ns, now_ns));
        return null;
    }

    pub fn turnNs(p: *FramePacer, now_ns: u64, callback_ns: u64, period_ns: u64) u64 {
        const period = if (period_ns > 0) period_ns else turn_gap_ns;
        const apart = callback_ns -| p.seen_ns;
        if (apart -% (period - period / 8) < period / 4) p.beat_ns = callback_ns;
        p.seen_ns = callback_ns;
        const since = now_ns +| period / 4 -| p.beat_ns;
        p.beat_ns += since / period * period;
        return p.beat_ns + @max(1, (turn_gap_ns + period / 2) / period) * period;
    }
};

pub const FrameGate = struct {
    wanted: bool = false,
    pending: bool = false,
    silent: u8 = 0,
    vsync_ns: ?u64 = null,
    cb_ns: u64 = 0,
    in_ns: u64 = 0,
    timed: bool = false,
    cb_cpu_ns: u64 = 0,
    go_cpu_ns: u64 = 0,
    begun_ns: u64 = 0,
    shown_ns: u64 = 0,
    tick_ns: u64 = 0,
    seen_ns: u64 = 0,
    blank: bool = false,

    pub const Step = enum { idle, wait, draw };

    pub fn request(g: *FrameGate, delay_ms: u64) bool {
        if (g.wanted and delay_ms > 0) return false;
        g.wanted = true;
        return !g.pending;
    }

    pub fn refresh(g: *FrameGate, timed: bool, paced: bool, urgent: bool, ns: u64, gap: u64) Step {
        if (!g.pending and !timed) return .idle;
        const silent = @intFromBool(g.pending and !(urgent and g.blank));
        g.silent = if (timed) g.silent +| silent else 0;
        const held = timed and !urgent and g.silent == 0 and g.vsync_ns != null;
        g.pending, g.blank = .{ false, false };
        if (!timed) g.vsync_ns = ns;
        if (!g.wanted) return .idle;
        const since = ns -| (g.vsync_ns orelse ns);
        const slot = ns - since % @max(gap, 1) + gap;
        const soon = paced and (held or slot <= g.shown_ns);
        g.pending = paced;
        g.wanted = soon;
        if (soon) return .wait;
        g.begun_ns = slot;
        g.timed = timed;
        return .draw;
    }

    pub fn tick(g: *FrameGate, now_ns: u64, gap: u64) u64 {
        const since = if (g.pending) now_ns -| (g.vsync_ns orelse now_ns) else 0;
        g.tick_ns = @max(g.tick_ns, now_ns - since % @max(gap, 1));
        return g.tick_ns;
    }

    pub fn quiet(g: FrameGate, turning: bool, now_ns: u64) bool {
        return turning and now_ns -| (g.vsync_ns orelse 0) < std.time.ns_per_s;
    }

    pub fn presented(g: *FrameGate, drawn: bool) void {
        g.blank = !drawn;
        if (drawn) g.shown_ns = g.begun_ns;
    }

    pub fn wait(g: FrameGate, bound_ms: u64) u64 {
        return if (g.silent < 2) bound_ms else bound_ms / 2;
    }

    pub fn bound(fps: u64) u64 {
        const rate = if (fps > 0) fps else 60;
        return (2 * std.time.ms_per_s + rate - 1) / rate;
    }
};
pub const ThreadCpu = struct {
    id: std.atomic.Value(u32) = .init(0),

    pub fn adopt(t: *ThreadCpu) void {
        const id: u32 = switch (builtin.os.tag) {
            .linux => (~@as(u32, @bitCast(linux.gettid())) << 3) | 6,
            .ios, .macos => pthread_mach_thread_np(std.c.pthread_self()),
            else => 0,
        };
        t.id.store(id, .release);
    }

    pub fn read(t: *const ThreadCpu) u64 {
        const id = t.id.load(.acquire);
        if (id == 0) return 0;
        if (builtin.os.tag == .linux) {
            var stamp: linux.timespec = undefined;
            const which: isize = @as(i32, @bitCast(id));
            const rc = linux.syscall2(.clock_gettime, @bitCast(which), @intFromPtr(&stamp));
            if (linux.errno(rc) != .SUCCESS) return 0;
            const nsec: u64 = @intCast(stamp.nsec);
            return @as(u64, @intCast(stamp.sec)) * std.time.ns_per_s + nsec;
        }
        if (builtin.os.tag != .ios and builtin.os.tag != .macos) return 0;
        var info: std.c.thread_basic_info = undefined;
        var count = std.c.THREAD.BASIC.INFO_COUNT;
        if (std.c.thread_info(id, std.c.THREAD.BASIC.INFO, @ptrCast(&info), &count) != 0) return 0;
        const user = info.user_time;
        const system = info.system_time;
        const seconds = @as(i64, user.seconds) + system.seconds;
        const us = seconds * std.time.us_per_s + user.microseconds + system.microseconds;
        return @as(u64, @intCast(@max(us, 0))) * std.time.ns_per_us;
    }
};
extern "c" fn pthread_mach_thread_np(thread: std.c.pthread_t) std.c.mach_port_t;
const k32 = struct {
    extern "kernel32" fn GetCurrentThread() callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetThreadTimes(?*anyopaque, *u64, *u64, *u64, *u64) callconv(.winapi) i32;
    extern "kernel32" fn GetCurrentProcess() callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetProcessTimes(?*anyopaque, *u64, *u64, *u64, *u64) callconv(.winapi) i32;
};
const Cycles = struct {
    const span_ns = 250 * std.time.ns_per_us;
    var per_ms: std.atomic.Value(u64) = .init(0);

    extern "kernel32" fn QueryThreadCycleTime(?*anyopaque, *u64) callconv(.winapi) i32;

    fn spent() u64 {
        var cycles: u64 = 0;
        _ = QueryThreadCycleTime(k32.GetCurrentThread(), &cycles);
        return cycles;
    }

    fn rate() u64 {
        const known = per_ms.load(.monotonic);
        if (known != 0) return known;
        var best: u64 = 1;
        for (0..4) |_| {
            const from_ns = clock(.MONOTONIC);
            const from = spent();
            var passed_ns: u64 = 0;
            while (passed_ns < span_ns) passed_ns = clock(.MONOTONIC) - from_ns;
            best = @max(best, (spent() - from) * std.time.ns_per_ms / passed_ns);
        }
        per_ms.store(best, .monotonic);
        return best;
    }

    fn elapsedNs() u64 {
        const cycles_per_ms = rate();
        return @intCast(@as(u128, spent()) * std.time.ns_per_ms / cycles_per_ms);
    }
};
pub fn clock(comptime id: enum { MONOTONIC, THREAD_CPUTIME_ID, PROCESS_CPUTIME_ID }) u64 {
    if (builtin.os.tag == .windows) {
        if (id == .MONOTONIC) return @import("loop").monotonicNs();
        if (world and id == .THREAD_CPUTIME_ID) return Cycles.elapsedNs();
        var times: [4]u64 = @splat(0);
        _ = if (id == .PROCESS_CPUTIME_ID)
            k32.GetProcessTimes(k32.GetCurrentProcess(), &times[0], &times[1], &times[2], &times[3])
        else
            k32.GetThreadTimes(k32.GetCurrentThread(), &times[0], &times[1], &times[2], &times[3]);
        return (times[2] + times[3]) * 100;
    }
    var stamp: std.c.timespec = undefined;
    _ = std.c.clock_gettime(@field(std.c.clockid_t, @tagName(id)), &stamp);
    return @as(u64, @intCast(stamp.sec)) * 1_000_000_000 + @as(u64, @intCast(stamp.nsec));
}
pub const Phase = enum { event, compose, layout, shape, glyph, paint, picture, submit, trace };
pub const Meter = MeterOf(Phase);
pub fn MeterOf(comptime Part: type) type {
    return struct {
        on: bool = false,
        walled: bool = false,
        phase: Part = .event,
        at_ns: u64 = 0,
        wall_at_ns: u64 = 0,
        spent: Spent = .initFill(0),
        wall: Spent = .initFill(0),
        submit_ns: u64 = 0,

        pub const Spent = std.EnumArray(Part, u64);

        pub inline fn enter(m: *@This(), phase: Part) Part {
            if (Part == Phase) if (phase == .submit and m.submit_ns == 0) {
                m.submit_ns = clock(.THREAD_CPUTIME_ID);
            };
            if (Part == Phase) if (parts.due_ns != 0) {
                const was = parts.enter(phase);
                if (!m.on) return was;
            };
            if (!m.on) return .event;
            const wall_ns = if (m.walled) clock(.MONOTONIC) else 0;
            return m.step(phase, clock(.THREAD_CPUTIME_ID), wall_ns);
        }

        pub fn step(m: *@This(), phase: Part, now_ns: u64, wall_ns: u64) Part {
            const was = m.phase;
            m.spent.getPtr(was).* += now_ns -| m.at_ns;
            m.wall.getPtr(was).* += wall_ns -| m.wall_at_ns;
            m.at_ns = now_ns;
            m.wall_at_ns = wall_ns;
            m.phase = phase;
            return was;
        }
    };
}
pub threadlocal var meter: Meter = .{};
const read_least_ns = 50 * std.time.ns_per_us;
pub const Laid = struct {
    scene: u32 = 0,
    why: enum { none, measured, moved, unsettled, changed, lit } = .none,
};
pub const Waited = struct {
    at: enum { none, asks, nodes, ends, cover_open, cover_copy, cover_upload } = .none,
    scene: u32 = 0,
    took_us: u64 = 0,
    since: [4]u64 = @splat(0),
};
const wait_least_us = 1000;
pub const Parts = struct {
    laid: [8]Laid = @splat(.{}),
    waits: [8]Waited = @splat(.{}),
    use: ThreadUse = .{},
    due_ns: u64 = 0,
    at_ns: u64 = 0,
    seen: u64 = 0,
    longest_ns: u64 = 0,
    phase: Phase = .event,
    longest: Phase = .event,
    took: Meter.Spent = .initFill(0),
    read: Meter.Spent = .initFill(0),

    pub fn start(p: *Parts, at_ns: u64, due_ns: u64) void {
        const seen = p.seen;
        p.* = .{ .due_ns = due_ns, .at_ns = at_ns, .seen = seen };
    }

    pub fn lay(p: *Parts, laid: Laid) void {
        if (p.due_ns == 0) return;
        for (&p.laid) |*one| if (one.why == .none) {
            one.* = laid;
            return;
        };
    }

    pub fn wait(p: *Parts, from_ns: u64, at: @FieldType(Waited, "at"), scene: u32) u64 {
        if (p.due_ns == 0) return from_ns;
        const now_ns = clock(.MONOTONIC);
        const took_us = (now_ns -| from_ns) / std.time.ns_per_us;
        if (took_us < wait_least_us) return now_ns;
        const use: ThreadUse = .now();
        for (&p.waits) |*one| if (one.at == .none) {
            one.* = .{ .at = at, .scene = scene, .took_us = took_us, .since = .{
                use.cpu_us -| p.use.cpu_us,
                use.pages -| p.use.pages,
                use.turns[0] -| p.use.turns[0],
                use.blocks -| p.use.blocks,
            } };
            break;
        };
        return now_ns;
    }

    fn enter(p: *Parts, phase: Phase) Phase {
        p.leave();
        if (p.at_ns > p.due_ns and p.longest_ns >= read_least_ns) _ = faults(.disk);
        defer p.phase = phase;
        return p.phase;
    }

    fn leave(p: *Parts) void {
        const now_ns = clock(.MONOTONIC);
        const stay_ns = now_ns -| p.at_ns;
        p.took.getPtr(p.phase).* += stay_ns;
        p.at_ns = now_ns;
        if (stay_ns > p.longest_ns) p.longest_ns, p.longest = .{ stay_ns, p.phase };
    }

    pub fn saw(p: *Parts, count: u64) void {
        if (p.due_ns != 0) p.leave();
        p.read.getPtr(p.longest).* += count -| p.seen;
        p.seen, p.longest_ns = .{ count, 0 };
    }
};
pub threadlocal var parts: Parts = .{};
pub const Work = struct {
    shapes: u64 = 0,
    new_glyphs: u64 = 0,
    face_opens: u64 = 0,
    new_chains: u64 = 0,
    served: u64 = 0,
    served_ns: u64 = 0,
    taken: u64 = 0,
    own: u64 = 0,
    own_ns: u64 = 0,
    miss_new: u64 = 0,
    miss_limit: u64 = 0,
    chain_key: u64 = 0,
    minflt: u64 = 0,
};
pub threadlocal var work: Work = .{};
pub inline fn note(comptime name: []const u8) void {
    if (meter.on) @field(work, name) += 1;
}
pub fn takeWork() Work {
    const seen = faults(.thread);
    var done = work;
    done.minflt = seen -| work.minflt;
    work = .{ .minflt = seen };
    return done;
}
pub const Notes = struct {
    names: [4][]const u8 = @splat(""),
    bytes: [4]std.atomic.Value(u64) = @splat(.init(0)),
};
pub var notes: [2]std.atomic.Value(?*const Notes) = @splat(.init(null));
const Blocks = extern struct {
    counts: [4]usize,
    hblkhd: usize,
    fast: [2]usize,
    uordblks: usize,
    fordblks: usize,
    keepcost: usize,
};
extern "c" fn mallinfo2() Blocks;
const has_mallinfo = builtin.os.tag == .linux and builtin.abi.isGnu() and
    std.c.versionCheck(.{ .major = 2, .minor = 33, .patch = 0 });
pub fn heapInUse() i64 {
    const was = meter.enter(.trace);
    defer _ = meter.enter(was);
    const blocks: Blocks = if (has_mallinfo) mallinfo2() else std.mem.zeroes(Blocks);
    return @intCast(blocks.uordblks + blocks.hblkhd);
}
pub fn words(path: [*:0]const u8) [3]u64 {
    var found: [3]u64 = @splat(0);
    if (builtin.os.tag != .linux) return found;
    const opened = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(opened) != .SUCCESS) return found;
    const fd: i32 = @intCast(opened);
    defer _ = linux.close(fd);
    var text: [128]u8 = undefined;
    const got = linux.read(fd, &text, text.len);
    if (linux.errno(got) != .SUCCESS) return found;
    var each = std.mem.tokenizeAny(u8, text[0..got], " \n");
    for (&found) |*word| word.* = std.fmt.parseInt(u64, each.next() orelse "", 10) catch 0;
    return found;
}
pub const Heap = struct {
    minflt: u64 = 0,
    anon: u64 = 0,
    uordblks: u64 = 0,
    fordblks: u64 = 0,
    hblkhd: u64 = 0,

    pub fn read(minflt: u64) Heap {
        var heap: Heap = .{ .minflt = minflt };
        if (has_mallinfo) {
            const blocks = mallinfo2();
            heap.uordblks = blocks.uordblks;
            heap.fordblks = blocks.fordblks;
            heap.hblkhd = blocks.hblkhd;
        }
        const held = words("/proc/self/statm");
        heap.anon = (held[1] -| held[2]) * std.heap.pageSize();
        return heap;
    }
};
pub fn faults(scope: enum { process, thread, disk }) u64 {
    if (builtin.os.tag != .linux) return 0;
    var usage: linux.rusage = undefined;
    const who: i32 = if (scope == .process) linux.rusage.SELF else linux.rusage.THREAD;
    const rc = linux.getrusage(who, &usage);
    if (linux.errno(rc) != .SUCCESS) return 0;
    if (scope != .process) parts.saw(@intCast(usage.majflt));
    return @intCast(usage.majflt + if (scope == .disk) 0 else usage.minflt);
}
pub const ThreadUse = struct {
    cpu_us: u64 = 0,
    pages: u64 = 0,
    read: u64 = 0,
    blocks: u64 = 0,
    turns: [2]u64 = @splat(0),

    pub fn now() ThreadUse {
        if (builtin.os.tag != .linux) return .{};
        var usage: linux.rusage = undefined;
        const rc = linux.getrusage(linux.rusage.THREAD, &usage);
        if (linux.errno(rc) != .SUCCESS) return .{};
        const seconds: i64 = usage.utime.sec + usage.stime.sec;
        return .{
            .cpu_us = @intCast(seconds * std.time.us_per_s + usage.utime.usec + usage.stime.usec),
            .pages = @intCast(usage.minflt + usage.majflt),
            .read = @intCast(usage.majflt),
            .blocks = @intCast(usage.inblock),
            .turns = .{ @intCast(usage.nvcsw), @intCast(usage.nivcsw) },
        };
    }
};
pub fn shortTurns() void {
    if (builtin.os.tag != .linux or builtin.abi.isAndroid()) return;
    var turn: linux.sched_attr = .{};
    var rc = linux.sched_getattr(0, &turn, turn.size, 0);
    if (linux.errno(rc) == .SUCCESS) {
        if (turn.policy != @backingInt(linux.SCHED.Mode.NORMAL)) return;
        turn.runtime = 100 * std.time.ns_per_us;
        rc = linux.sched_setattr(0, &turn, 0);
    }
    if (linux.errno(rc) == .SUCCESS) rc = linux.sched_getattr(0, &turn, turn.size, 0);
    const answer = linux.errno(rc);
    if (answer != .SUCCESS) {
        std.log.warn("thread {d}: the short slice is refused: {t}", .{ linux.gettid(), answer });
        return;
    }
    std.log.info("thread {d}: slice {d} ns", .{ linux.gettid(), turn.runtime });
}
pub const pages: std.mem.Allocator = if (builtin.os.tag == .linux and @sizeOf(usize) == 8)
    .{ .ptr = undefined, .vtable = &Reserve.vtable }
else
    std.heap.page_allocator;
const Reserve = struct {
    const span = 64 << 20;
    const vtable: std.mem.Allocator.VTable = .{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };
    fn spanOf(len: usize) usize {
        return std.mem.alignForward(usize, @max(len, 1), span);
    }
    fn alloc(_: *anyopaque, n: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
        if (alignment.toByteUnits() > std.heap.pageSize()) return null;
        const flags: linux.MAP = .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .NORESERVE = true };
        const rw: linux.PROT = .{ .READ = true, .WRITE = true };
        const got = std.posix.mmap(null, spanOf(n), rw, flags, -1, 0) catch return null;
        _ = linux.madvise(got.ptr, got.len, linux.MADV.NOHUGEPAGE);
        return got.ptr;
    }
    fn resize(_: *anyopaque, memory: []u8, _: std.mem.Alignment, len: usize, _: usize) bool {
        if (spanOf(len) != spanOf(memory.len)) return false;
        const keep = std.mem.alignForward(usize, len, std.heap.pageSize());
        const used = std.mem.alignForward(usize, memory.len, std.heap.pageSize());
        if (used > keep) _ = linux.madvise(memory.ptr + keep, used - keep, linux.MADV.DONTNEED);
        return true;
    }
    fn remap(c: *anyopaque, memory: []u8, a: std.mem.Alignment, len: usize, r: usize) ?[*]u8 {
        return if (resize(c, memory, a, len, r)) memory.ptr else null;
    }
    fn free(_: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
        std.posix.munmap(@alignCast(memory.ptr[0..spanOf(memory.len)]));
    }
};
pub fn bytesOf(held: anytype) usize {
    const T = @TypeOf(held.*);
    if (T == std.heap.ArenaAllocator) return held.queryCapacity();
    if (@hasField(T, "items") and @hasField(T, "capacity")) {
        return held.capacity *| @sizeOf(@typeInfo(@FieldType(T, "items")).pointer.child);
    }
    if (@hasField(T, "metadata") and @hasDecl(T, "KV")) {
        return @as(usize, held.capacity()) * 5 / 4 * (@sizeOf(T.KV) + 1);
    }
    var sum: usize = 0;
    inline for (@typeInfo(T).@"struct".field_names) |name| {
        switch (@typeInfo(@FieldType(T, name))) {
            .@"struct" => sum +|= bytesOf(&@field(held, name)),
            .optional => |part| if (@typeInfo(part.child) == .@"struct") {
                if (@field(held, name)) |*some| sum +|= bytesOf(some);
            },
            else => {},
        }
    }
    return sum;
}
pub fn fitMap(gpa: std.mem.Allocator, map: anytype) void {
    const room = map.count() + map.count() / 4;
    if (room * 2 >= map.capacity()) return;
    const next = map.cloneContext(gpa, Hashed{}) catch return;
    map.deinit(gpa);
    map.* = next;
    map.ensureTotalCapacityContext(gpa, room, Hashed{}) catch {};
}
pub inline fn rehash(map: anytype) void {
    if (comptime @hasDecl(@TypeOf(map.*), "rehashContext")) {
        map.rehash();
    } else map.rehash(Hashed{});
}
pub fn writeFields(w: *std.Io.Writer, values: anytype) std.Io.Writer.Error!void {
    inline for (@typeInfo(@TypeOf(values)).@"struct".field_names) |name| {
        try w.print("\t" ++ name ++ "={d}", .{@field(values, name)});
    }
}

test "fitMap gives back a table that is too large and keeps its entries" {
    const gpa = std.testing.allocator;
    var map: std.HashMapUnmanaged(u64, u32, Hashed, 80) = .empty;
    defer map.deinit(gpa);
    for (0..3000) |key| try map.put(gpa, key, 7);
    const large = map.capacity();
    fitMap(gpa, &map);
    try std.testing.expectEqual(large, map.capacity());
    for (40..3000) |key| _ = map.remove(key);
    fitMap(gpa, &map);
    try std.testing.expect(map.capacity() * 16 <= large);
    try std.testing.expectEqual(40, map.count());
    for (0..40) |key| try std.testing.expectEqual(7, map.get(key));
}

test "bytesOf adds the lists, the maps and the arenas of a struct and of its optional parts" {
    const gpa = std.testing.allocator;
    var owner: struct {
        list: std.ArrayList(u32) = .empty,
        map: std.AutoHashMapUnmanaged(u64, u64) = .empty,
        part: ?struct { arena: std.heap.ArenaAllocator } = null,
        borrowed: []const u8 = "not counted",
    } = .{};
    defer owner.list.deinit(gpa);
    defer owner.map.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 0), bytesOf(&owner));
    try owner.list.ensureTotalCapacityPrecise(gpa, 6);
    try std.testing.expectEqual(@as(usize, 24), bytesOf(&owner));
    owner.part = .{ .arena = .init(gpa) };
    defer owner.part.?.arena.deinit();
    _ = try owner.part.?.arena.allocator().alloc(u8, 100);
    const kept = owner.part.?.arena.queryCapacity();
    try std.testing.expect(kept >= 100);
    try std.testing.expectEqual(24 + kept, bytesOf(&owner));
    try owner.map.put(gpa, 1, 2);
    try std.testing.expect(bytesOf(&owner) >= 24 + kept + @sizeOf([2]u64));
}

test "a heap read gives the faults of the caller and the anonymous bytes of the process" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const heap: Heap = .read(7);
    try std.testing.expectEqual(@as(u64, 7), heap.minflt);
    try std.testing.expect(faults(.process) > 0 and heap.anon > 0);
}

test "the text work of a frame counts only while the meter is on, and each read starts again" {
    const was = meter.on;
    defer meter.on = was;
    meter.on = false;
    _ = takeWork();
    note("shapes");
    try std.testing.expectEqual(@as(u64, 0), takeWork().shapes);
    meter.on = true;
    for (0..3) |_| note("new_glyphs");
    note("shapes");
    const done = takeWork();
    try std.testing.expectEqual([2]u64{ 1, 3 }, [2]u64{ done.shapes, done.new_glyphs });
    try std.testing.expect(done.minflt <= faults(.process));
    try std.testing.expectEqual(@as(u64, 0), takeWork().new_glyphs);
}

test "Meter gives a nested phase its own time, and the phases add up to the thread time" {
    var m: Meter = .{};
    try std.testing.expectEqual(Phase.event, m.enter(.paint));
    try std.testing.expectEqual(@as(u64, 0), m.at_ns);
    try std.testing.expectEqual(Phase.event, m.phase);
    try std.testing.expectEqual(Phase.event, m.step(.compose, 100, 1000));
    const outer = m.step(.layout, 130, 1040);
    const inner = m.step(.shape, 150, 1060);
    try std.testing.expectEqual(Phase.shape, m.step(inner, 157, 1560));
    try std.testing.expectEqual(Phase.layout, m.step(outer, 160, 1563));
    try std.testing.expectEqual(Phase.compose, m.step(.event, 200, 1603));
    try std.testing.expectEqual(@as(u64, 100), m.spent.get(.event));
    try std.testing.expectEqual(@as(u64, 70), m.spent.get(.compose));
    try std.testing.expectEqual(@as(u64, 23), m.spent.get(.layout));
    try std.testing.expectEqual(@as(u64, 7), m.spent.get(.shape));
    try std.testing.expectEqual(@as(u64, 80), m.wall.get(.compose));
    try std.testing.expectEqual(@as(u64, 23), m.wall.get(.layout));
    try std.testing.expectEqual(@as(u64, 500), m.wall.get(.shape));
    var sum: u64 = 0;
    var wall_sum: u64 = 0;
    for (std.enums.values(Phase)) |phase| {
        sum += m.spent.get(phase);
        wall_sum += m.wall.get(phase);
    }
    try std.testing.expectEqual(m.at_ns, sum);
    try std.testing.expectEqual(m.wall_at_ns, wall_sum);
}

test "FramePacer paces frames, locks phase on late ticks, and yields to urgent input" {
    const ms = std.time.ns_per_ms;
    var p: FramePacer = .{};
    try std.testing.expectEqual(@as(?u64, null), p.due(100, 0));
    try std.testing.expectEqual(@as(u64, 100), p.at_ns);
    p.setRate(60);
    try std.testing.expectEqual(@as(u64, std.time.ns_per_s / 60), p.gap_ns);
    p.setRate(0);
    try std.testing.expectEqual(@as(u64, 0), p.gap_ns);
    p.setRate(null);
    try std.testing.expectEqual(@as(u64, 0), p.gap_ns);
    const gap: u64 = 4 * ms;
    p = .{ .gap_ns = gap, .at_ns = 10 * ms };
    try std.testing.expectEqual(@as(?u64, 3 * ms), p.due(11 * ms, 0));
    try std.testing.expectEqual(@as(u64, 10 * ms), p.at_ns);
    try std.testing.expectEqual(@as(?u64, null), p.due(11 * ms, 11 * ms));
    try std.testing.expectEqual(@as(u64, 11 * ms), p.at_ns);
    try std.testing.expectEqual(@as(?u64, null), p.due(16 * ms, 0));
    try std.testing.expectEqual(@as(u64, 15 * ms), p.at_ns);
    const idle_ns: u64 = 50 * ms;
    try std.testing.expectEqual(@as(?u64, null), p.due(idle_ns, 0));
    try std.testing.expectEqual(idle_ns - gap, p.at_ns);
    try std.testing.expectEqual(@as(?u64, null), p.due(idle_ns + 10 * ms, idle_ns + 11 * ms));
    try std.testing.expectEqual(idle_ns + 10 * ms, p.at_ns);
    p.setRate(240);
    const period = p.gap_ns;
    var tick = p.at_ns;
    for (0..12) |i| {
        tick += period;
        const early_ns: u64 = if (i % 3 == 2) 400 * std.time.ns_per_us else 0;
        try std.testing.expectEqual(@as(?u64, null), p.due(tick - early_ns, idle_ns + 11 * ms));
    }
    p.setRate(120);
    p.at_ns = tick;
    try std.testing.expectEqual(@as(?u64, p.gap_ns - period), p.due(tick + period, 0));
    try std.testing.expectEqual(tick, p.at_ns);
    try std.testing.expectEqual(@as(?u64, null), p.due(tick + 2 * period, 0));
}

test "the images of a loop keep one gap of whole display periods from the last callback run" {
    for ([_]u64{ 240, 144, 60 }, [_]u64{ 15, 9, 4 }) |rate, count| {
        const period = std.time.ns_per_s / rate;
        const first = std.time.ns_per_s;
        var p: FramePacer = .{};
        _ = p.turnNs(first + 200, first, period);
        var due = p.turnNs(first + period + 200, first + period, period);
        try std.testing.expectEqual(first + period + count * period, due);
        for ([_]u64{ 0, 900_000, 300_000 }) |late| {
            const callback_ns = due - count * period + std.time.ns_per_ms / 2;
            const next = p.turnNs(due + late, callback_ns, period);
            try std.testing.expectEqual(due + count * period, next);
            due = next;
        }
    }
}

test "FrameGate draws the first frame at once and at most one frame per display refresh" {
    const ms = std.time.ns_per_ms;
    for ([_][3]u32{ .{ 60, 15, 17 }, .{ 120, 29, 31 } }) |case| {
        const refresh_ns: u64 = std.time.ns_per_s / case[0];
        var g: FrameGate = .{};
        try std.testing.expect(g.request(0));
        try std.testing.expect(g.refresh(true, true, false, 0, refresh_ns) == .draw);
        g.presented(true);
        var frames: u32 = 1;
        var period: u64 = 0;
        var refresh_at = refresh_ns;
        var ns: u64 = 0;
        while (ns < 250 * ms) : (ns += ms / 4) {
            const display = ns >= refresh_at;
            if (display) refresh_at += refresh_ns;
            const step = if (display) g.refresh(false, true, false, ns, refresh_ns) else .idle;
            const ask = step != .draw and g.request(0);
            if (step == .draw or (ask and g.refresh(true, true, false, ns, refresh_ns) == .draw)) {
                try std.testing.expect(ns / refresh_ns > period);
                period = ns / refresh_ns;
                g.presented(true);
                frames += 1;
            }
        }
        try std.testing.expect(frames >= case[1] and frames <= case[2]);
        try std.testing.expect(!g.request(0));
        try std.testing.expect(g.refresh(false, true, false, ns, refresh_ns) == .draw);
        try std.testing.expect(g.refresh(false, true, false, ns, refresh_ns) == .idle);
        try std.testing.expect(g.request(5));
        try std.testing.expect(!g.request(5));
        try std.testing.expect(g.refresh(true, true, false, ns, refresh_ns) == .wait);
        g.pending = false;
        try std.testing.expect(g.request(0));
        try std.testing.expect(g.refresh(true, false, false, ns, refresh_ns) == .draw);
        try std.testing.expect(g.request(0));
    }
}

test "FrameGate gives the time of the present refresh to a paced frame and never steps back" {
    var g: FrameGate = .{ .pending = true, .vsync_ns = 100 };
    for ([_]u64{ 107, 111, 129 }, [_]u64{ 100, 110, 120 }) |now_ns, at| {
        try std.testing.expectEqual(at, g.tick(now_ns, 10));
    }
    g.pending = false;
    try std.testing.expectEqual(133, g.tick(133, 10));
    g.pending = true;
    try std.testing.expectEqual(133, g.tick(134, 10));
    try std.testing.expectEqual(140, g.tick(141, 10));
}

test "FrameGate keeps frames coming at the bound when the display refresh is silent" {
    const ms = std.time.ns_per_ms;
    const refresh_ns: u64 = std.time.ns_per_s / 60;
    const bound_ns = FrameGate.bound(60) * ms;
    try std.testing.expectEqual(FrameGate.bound(60), FrameGate.bound(0));
    try std.testing.expectEqual(@as(u64, 17), FrameGate.bound(120));
    for ([_]bool{ false, true }) |live| {
        var g: FrameGate = .{};
        var frames: u64 = 0;
        var due: ?u64 = null;
        var refresh_at = refresh_ns;
        var ns: u64 = 0;
        while (ns < 350 * ms) : (ns += ms / 4) {
            if (ns < 250 * ms and g.request(0)) due = ns;
            const display = live and ns >= refresh_at;
            if (display) refresh_at += refresh_ns;
            const timed = due != null and ns >= due.?;
            if (timed) due = null;
            if ((display or timed) and g.refresh(timed, true, false, ns, refresh_ns) == .draw) {
                g.presented(true);
                due = ns + bound_ns;
                frames += 1;
            }
        }
        if (live) {
            try std.testing.expect(frames >= 15 and frames <= 17);
        } else {
            try std.testing.expectEqual((250 * ms + bound_ns - 1) / bound_ns + 1, frames);
        }
        try std.testing.expect(g.request(0));
    }
}

test "FrameGate holds asked frames to the display period after two silent time-outs" {
    const ms = std.time.ns_per_ms;
    for ([_][3]u32{ .{ 60, 55, 60 }, .{ 120, 115, 125 } }) |case| {
        const bound_ms = FrameGate.bound(case[0]);
        const period_ns: u64 = std.time.ns_per_s / case[0];
        var g: FrameGate = .{};
        try std.testing.expect(g.request(0));
        var frames: u32 = 0;
        var ns: u64 = 0;
        while (ns < 1000 * ms) : (ns += g.wait(bound_ms) * ms) {
            try std.testing.expect(g.refresh(true, true, false, ns, period_ns) == .draw);
            g.presented(true);
            frames += 1;
            try std.testing.expect(!g.request(0));
        }
        try std.testing.expect(frames >= case[1] and frames <= case[2]);
        try std.testing.expect(g.refresh(false, true, false, ns, period_ns) == .draw);
        try std.testing.expectEqual(bound_ms, g.wait(bound_ms));
    }
}

test "FrameGate presents once in each display period after input at 120 Hz" {
    const p: u64 = std.time.ns_per_s / 120;
    const tick = p / 8;
    var g: FrameGate = .{};
    try std.testing.expect(g.request(0));
    try std.testing.expect(g.refresh(true, true, false, 38 * p + 6 * tick, p) == .draw);
    g.presented(true);
    var shown: u64 = 39;
    var asked: ?u64 = null;
    var frames: u32 = 0;
    var at: u64 = 39 * 8;
    while (at < 72 * 8) : (at += 1) {
        const ns = (at / 8) * p + (at % 8) * tick;
        if (at == 39 * 8 + 2 or at == 58 * 8 + 5) asked = asked orelse ns;
        const timer = (at == 39 * 8 + 2 or at == 58 * 8 + 5) and g.request(0);
        const display = at % 8 == 0 and g.pending;
        const step = if (display) g.refresh(false, true, false, ns, p) else if (timer or
            (at == 45 * 8 + 6 and g.pending)) g.refresh(true, true, timer, ns, p) else .idle;
        if (step != .draw) continue;
        try std.testing.expectEqual(@max(shown + 1, asked.? / p + 1), ns / p + 1);
        shown = ns / p + 1;
        frames += 1;
        g.presented(true);
        asked = if (frames % 12 != 0 and frames < 20) ns else null;
        try std.testing.expect(asked == null or !g.request(0));
    }
    try std.testing.expectEqual(@as(u32, 20), frames);
}

test "FrameGate holds a timer frame to the next display callback and marks timer frames" {
    const p: u64 = std.time.ns_per_s / 120;
    const ms = std.time.ns_per_ms;
    var g: FrameGate = .{};
    try std.testing.expect(g.request(0));
    try std.testing.expect(g.refresh(true, true, false, 10 * p + 2 * ms, p) == .draw);
    g.presented(true);
    try std.testing.expect(!g.request(0));
    try std.testing.expect(g.refresh(false, true, false, 11 * p, p) == .draw);
    g.presented(true);
    try std.testing.expect(g.refresh(false, true, false, 12 * p, p) == .idle);
    try std.testing.expect(g.request(0));
    try std.testing.expect(g.refresh(true, true, false, 12 * p + 2 * ms, p) == .wait);
    try std.testing.expect(!g.request(0));
    try std.testing.expect(g.refresh(false, true, false, 13 * p, p) == .draw);
    try std.testing.expect(!g.timed);
    g.presented(true);
    try std.testing.expect(!g.request(9));
    try std.testing.expect(g.refresh(false, true, false, 14 * p, p) == .draw);
    g.presented(true);
    try std.testing.expect(g.refresh(false, true, false, 15 * p, p) == .idle);
    try std.testing.expect(g.request(0));
    try std.testing.expect(g.refresh(true, true, true, 15 * p + 3 * ms, p) == .draw);
    try std.testing.expect(g.timed);
}

test "FrameGate repeats an urgent frame with no image in the same refresh" {
    const p: u64 = std.time.ns_per_s / 120;
    const ms = std.time.ns_per_ms;
    var g: FrameGate = .{};
    try std.testing.expect(g.request(0));
    try std.testing.expect(g.refresh(true, true, false, 10 * p + 2 * ms, p) == .draw);
    g.presented(true);
    try std.testing.expect(!g.request(0) and !g.blank);
    for ([_]u64{ 0, ms, 2 * ms }) |late_ns| {
        try std.testing.expect(g.refresh(late_ns != 0, true, true, 11 * p + late_ns, p) == .draw);
        try std.testing.expect(g.pending and g.silent == 0);
        g.presented(false);
        try std.testing.expect(!g.request(0) and g.blank);
    }
    try std.testing.expect(g.refresh(true, true, true, 11 * p + 3 * ms, p) == .draw);
    g.presented(true);
    try std.testing.expect(!g.request(0) and !g.blank);
    try std.testing.expect(g.refresh(true, true, true, 11 * p + 4 * ms, p) == .wait);
    try std.testing.expect(g.refresh(false, true, false, 12 * p, p) == .draw);
}

test "FrameGate draws a turning step with no display callback for one second after the last one" {
    const p: u64 = std.time.ns_per_s / 120;
    const from = 10 * std.time.ns_per_s;
    var g: FrameGate = .{};
    try std.testing.expect(!g.quiet(true, from));
    try std.testing.expect(g.request(0));
    try std.testing.expect(g.refresh(true, true, false, from, p) == .draw);
    g.presented(true);
    try std.testing.expect(g.refresh(false, true, false, from + p, p) == .idle);
    for ([_]bool{ true, true, false }, [_]u64{ 8, 119, 130 }) |quiet, turn| {
        const ns = from + turn * p;
        try std.testing.expectEqual(quiet, g.quiet(true, ns));
        try std.testing.expect(!g.quiet(false, ns));
        try std.testing.expect(g.request(0));
        const step: FrameGate.Step = if (quiet) .draw else .wait;
        try std.testing.expectEqual(step, g.refresh(true, !quiet, false, ns, p));
        g.presented(quiet);
        try std.testing.expectEqual(!quiet, g.pending);
    }
}

test "ThreadCpu reads the CPU clock of the thread that adopted it" {
    const known = builtin.os.tag == .linux or builtin.os.tag == .ios or builtin.os.tag == .macos;
    if (!known) return error.SkipZigTest;
    var cpu: ThreadCpu = .{};
    try std.testing.expectEqual(@as(u64, 0), cpu.read());
    cpu.adopt();
    const before = clock(.THREAD_CPUTIME_ID) / std.time.ns_per_us;
    const read = cpu.read() / std.time.ns_per_us;
    const after = clock(.THREAD_CPUTIME_ID) / std.time.ns_per_us + 1;
    try std.testing.expect(read + 1 >= before and read <= after);
}

test "the thread clock counts work that is shorter than a tick of the system timer" {
    if (!world) return error.SkipZigTest;
    const wall_from = clock(.MONOTONIC);
    const from = clock(.THREAD_CPUTIME_ID);
    const began = clock(.MONOTONIC);
    while (clock(.MONOTONIC) - began < std.time.ns_per_ms) {}
    const spent = clock(.THREAD_CPUTIME_ID) - from;
    const wall = clock(.MONOTONIC) - wall_from;
    try std.testing.expect(spent > 0 and spent <= wall + wall / 50);
}

test "shortTurns gives the calling thread a slice of 100 us and keeps its policy and nice" {
    if (builtin.os.tag != .linux or builtin.abi.isAndroid()) return error.SkipZigTest;
    var before: linux.sched_attr = .{};
    try std.testing.expectEqual(0, linux.sched_getattr(0, &before, before.size, 0));
    if (before.runtime == 0) return error.SkipZigTest;
    shortTurns();
    var after: linux.sched_attr = .{};
    try std.testing.expectEqual(0, linux.sched_getattr(0, &after, after.size, 0));
    try std.testing.expectEqual(100_000, after.runtime);
    try std.testing.expectEqual(before.policy, after.policy);
    try std.testing.expectEqual(before.nice, after.nice);
}

test "an arena on pages grows in place and keeps its touched pages after a reset" {
    if (pages.vtable == std.heap.page_allocator.vtable) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(pages);
    defer arena.deinit();
    const first = try arena.allocator().alloc(u8, 4096);
    @memset(first, 7);
    const grown = try arena.allocator().alloc(u8, 1 << 20);
    @memset(grown, 9);
    try std.testing.expect(@intFromPtr(grown.ptr) -% @intFromPtr(first.ptr) < Reserve.span);
    try std.testing.expect(arena.reset(.retain_capacity));
    try std.testing.expectEqual(@as(u8, 7), first[0]);
    const again = try arena.allocator().alloc(u8, 4096);
    try std.testing.expectEqual(first.ptr, again.ptr);
    try std.testing.expect(arena.reset(.{ .retain_with_limit = 16 * 1024 }));
    try std.testing.expectEqual(first.ptr, (try arena.allocator().alloc(u8, 4096)).ptr);
}
