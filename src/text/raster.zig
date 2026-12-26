// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const loop = @import("loop");
const outlines = @import("outline.zig");
const android = @import("android_fonts.zig");
const units = @import("../units.zig");
const keeps = @import("fonts.zig").keeps;
const packTag = @import("shape.zig").packTag;
const Queue = @import("../paint/decoder.zig").Queue;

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
const read_limit_ns = 100 * std.time.ns_per_ms;
const look_ns = 500 * std.time.ns_per_us;
pub const part_bytes = 128 << 10;
const part_ns = 50 * std.time.ns_per_us;
const rest_gap_ns = 4 * std.time.ns_per_s;
const idle_gap_ns = 30 * std.time.ns_per_s;
const never = std.math.maxInt(u64);
const most_bytes = 256 << 10;
const first_tables = [_]*const [4]u8{
    "head", "maxp", "hhea", "OS/2", "name", "cmap", "cvt ", "fpgm", "prep",
};

pub const Place = struct {
    file: i32 = -1,
    offsets: u32 = 0,
    data: u32 = 0,
    step: u8 = 0,
    scale: u8 = 1,

    pub fn of(face: ?*c.hb_face_t, start: [*]const u8, path: [*:0]const u8) Place {
        const linux = std.os.linux;
        const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return .{};
        var place: Place = .{ .file = @intCast(rc) };
        const base = @intFromPtr(start);
        const loca, const glyf = .{ tableOf(face, "loca"), tableOf(face, "glyf") };
        const head = tableOf(face, "head");
        if (loca.len != 0 and glyf.len != 0 and head.len > 51) {
            place.step = if (head[51] != 0) 4 else 2;
            place.scale = if (head[51] != 0) 1 else 2;
            place.offsets = @intCast(@intFromPtr(loca.ptr) - base);
            place.data = @intCast(@intFromPtr(glyf.ptr) - base);
            return place;
        }
        const second = tableOf(face, "CFF2");
        const cff = if (second.len != 0) second else tableOf(face, "CFF ");
        const wide: usize = if (second.len != 0) 4 else 2;
        const at = charStrings(cff, second.len != 0) orelse return place;
        const count: usize = number(cff, at, wide) orelse return place;
        const step = number(cff, at + wide, 1) orelse return place;
        const offsets = at + wide + 1;
        const end = offsets + (count + 1) * step;
        if (step == 0 or step > 4 or end > cff.len) return place;
        const from = @intFromPtr(cff.ptr) - base;
        place.step = @intCast(step);
        place.offsets = @intCast(from + offsets);
        place.data = @intCast(from + end - 1);
        return place;
    }

    pub fn span(place: Place, id: u32) ?[2]usize {
        var ends: [8]u8 = @splat(0);
        const step: usize = place.step;
        const at = place.offsets + id * step;
        if (step != 0 and !place.take(ends[0 .. 2 * step], at)) return null;
        const from: usize = std.mem.readVarInt(u32, ends[0..step], .big);
        const to = std.mem.readVarInt(u32, ends[step..][0..step], .big);
        return .{ place.data + from * place.scale, (to -| from) * place.scale };
    }

    fn take(place: Place, out: []u8, at: usize) bool {
        const linux = std.os.linux;
        const part = [1]linux.iovec{.{ .base = out.ptr, .len = out.len }};
        const got = linux.preadv2(place.file, &part, part.len, @intCast(at), linux.RWF.NOWAIT);
        return switch (linux.errno(got)) {
            .SUCCESS => got == out.len,
            .AGAIN => false,
            else => true,
        };
    }

    fn holds(place: Place, from: usize, size: usize) bool {
        var byte: [1]u8 = undefined;
        var held = true;
        var at = from;
        const end = from + @min(size, most_bytes);
        while (at < end) : (at = std.mem.alignForward(usize, at + 1, std.heap.pageSize()))
            held = place.take(&byte, at) and held;
        return held;
    }
};

pub fn tableOf(face: ?*const c.hb_face_t, tag: *const [4]u8) []const u8 {
    const blob = c.hb_face_reference_table(face, packTag(tag.*));
    defer c.hb_blob_destroy(blob);
    var length: c_uint = 0;
    const data: [*]const u8 = @ptrCast(c.hb_blob_get_data(blob, &length) orelse return "");
    return data[0..length];
}

fn number(bytes: []const u8, at: usize, size: usize) ?u32 {
    if (size > 4 or at > bytes.len or size > bytes.len - at) return null;
    return std.mem.readVarInt(u32, bytes[at..][0..size], .big);
}

fn charStrings(cff: []const u8, second: bool) ?usize {
    var at: usize = number(cff, 2, 1) orelse return null;
    var end = at + (number(cff, 3, 2) orelse return null);
    if (!second) {
        const names = number(cff, at, 2) orelse return null;
        const wide = number(cff, at + 2, 1) orelse return null;
        const last: usize = number(cff, at + 3 + names * wide, wide) orelse return null;
        at += 2 + (names + 1) * wide + last;
        const tops = number(cff, at, 2) orelse return null;
        const step = number(cff, at + 2, 1) orelse return null;
        const size = number(cff, at + 3 + step, step) orelse return null;
        at += 3 + (tops + 1) * step;
        end = at + size -| 1;
    }
    var value: u32 = 0;
    while (at < end) {
        const byte = number(cff, at, 1) orelse return null;
        at += 1;
        switch (byte) {
            12 => at += 1,
            17 => return value,
            28, 29 => {
                const size: usize = if (byte == 28) 2 else 4;
                value = number(cff, at, size) orelse return null;
                at += size;
            },
            30 => {
                while ((number(cff, at, 1) orelse return null) & 15 != 15) at += 1;
                at += 1;
            },
            32...246 => value = byte -| 139,
            247...254 => {
                value = (byte - 247) * 256 + 108 + (number(cff, at, 1) orelse return null);
                at += 1;
            },
            else => {},
        }
    }
    return null;
}

pub const Job = struct {
    font: ?*c.hb_font_t = null,
    data: []const u8 = "",
    index: c_int = 0,
    han: bool = false,
    place: Place = .{},
    asked_ns: u64 = 0,
    posted_ns: u64 = 0,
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

const Source = struct {
    data: ?[*]const u8 = null,
    file: i32 = -1,
    left: u32 = 0,
    parts: std.atomic.Value(u32) = .init(0),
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
    outline: outlines.Outline = .{},
    faces: [8]Open = @splat(.{}),
    served: std.atomic.Value(u64) = .init(0),
    served_ns: std.atomic.Value(u64) = .init(0),
    since: u32 = 0,
    files: [16]File = @splat(.{}),
    sources: [32]Source = @splat(.{}),
    soon: std.atomic.Value(bool) = .init(false),
    passed_ns: u64 = 0,
    system: std.atomic.Value(?*android.System) = .init(null),
    data: ?loop.WakerRef = null,
    waits: std.StaticBitSet(capacity) = .empty,
    unread: ?*c.hb_font_t = null,

    pub fn post(r: *Ring, gpa: Allocator, job: Job) ?u16 {
        const at = r.head % capacity;
        if (!r.reclaim(gpa, at)) return null;
        r.jobs[at] = job;
        r.jobs[at].posted_ns = units.clock(.MONOTONIC);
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

    pub fn readWhole(r: *Ring, data: []const u8, file: i32) void {
        if (file < 0) return;
        const parts: u32 = @intCast((data.len + part_bytes - 1) / part_bytes);
        for (&r.sources) |*source| {
            if (source.data == data.ptr) return source.parts.store(parts, .release);
            if (source.data != null) continue;
            source.data, source.file, source.left = .{ data.ptr, file, parts };
            source.parts.store(parts, .release);
            if (r.data) |waker| waker.wake();
            return;
        }
    }

    pub fn leave(r: *Ring, data: []const u8) void {
        for (&r.sources) |*source|
            if (source.data == data.ptr) source.parts.store(0, .release);
    }

    pub fn readAgain(r: *Ring) void {
        if (r.data) |waker| if (!r.soon.swap(true, .acq_rel)) waker.wake();
    }

    fn readFiles(r: *Ring) u64 {
        if (comptime !keeps) return never;
        const now_ns = units.clock(.MONOTONIC);
        const gap_ns: u64 = if (r.soon.swap(false, .acq_rel)) rest_gap_ns else idle_gap_ns;
        if (now_ns -| r.passed_ns >= gap_ns) for (&r.sources) |*source| {
            const parts = source.parts.load(.acquire);
            if (parts != 0) source.left, r.passed_ns = .{ parts, now_ns };
        };
        var due_ns: u64 = never;
        for (&r.sources) |*source| {
            const parts = source.parts.load(.acquire);
            if (parts == 0) continue;
            while (source.left != 0) : (source.left -= 1) {
                if (units.clock(.MONOTONIC) -| now_ns >= part_ns) return now_ns + look_ns;
                const at: i64 = @as(i64, parts - source.left) * part_bytes;
                const advice = std.os.linux.POSIX_FADV.WILLNEED;
                _ = std.os.linux.fadvise(source.file, at, part_bytes, advice);
            }
            due_ns = r.passed_ns + idle_gap_ns;
        }
        return due_ns;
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
        r.sources = @splat(.{});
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
        r.waits, r.unread = .{ .empty, null };
        if (events) |e| r.look(e, own);
        while (true) {
            const at = r.next() orelse {
                const system = r.system.load(.acquire);
                if (cleared) {
                    if (events) |e| r.endReads(e);
                    return r.mapNext() or (system != null and system.?.holdNext());
                }
                _ = r.awake.swap(false, .acq_rel);
                cleared = true;
                continue;
            };
            r.soon.store(true, .release);
            if (events) |e| if (e.pending(own)) return true;
            if (r.states[at].cmpxchgStrong(posted, running, .acquire, .monotonic) != null) continue;
            if (events == null or r.isRead(&r.jobs[at])) {
                r.run(gpa, at);
                continue;
            }
            r.waits.set(at);
            giveBack(&r.states[at]);
        }
    }

    fn giveBack(state: *std.atomic.Value(u32)) void {
        if (state.cmpxchgStrong(running, posted, .release, .monotonic) != null)
            state.store(free, .release);
    }

    fn look(r: *Ring, events: *loop.Loop, own: *const anyopaque) void {
        if (comptime !keeps) return;
        for (&r.states, &r.jobs) |*state, *job| {
            if (state.load(.monotonic) != posted) continue;
            if (state.cmpxchgStrong(posted, running, .acquire, .monotonic) != null) continue;
            const fresh = job.asked_ns == 0 and job.place.file >= 0;
            if (fresh) {
                job.asked_ns = units.clock(.MONOTONIC);
                if (job.place.span(job.id)) |part| _ = job.place.holds(part[0], part[1]);
            }
            giveBack(state);
            if (fresh and events.pending(own)) return;
        }
    }

    fn isRead(r: *Ring, job: *Job) bool {
        if (comptime !keeps) return true;
        const place = job.place;
        if (place.file < 0) return true;
        const now_ns = units.clock(.MONOTONIC);
        if (job.asked_ns == 0) job.asked_ns = now_ns;
        if (now_ns -| job.asked_ns > read_limit_ns) return true;
        const known = for (r.faces) |open| {
            if (open.font == job.font) break true;
        } else job.data.len == 0;
        var held = known or r.unread != job.font;
        if (held and !known) for (first_tables) |tag| {
            const table = tableOf(c.hb_font_get_face(job.font), tag);
            if (table.len == 0) continue;
            const at = @intFromPtr(table.ptr) - @intFromPtr(job.data.ptr);
            held = place.holds(at, table.len) and held;
        };
        if (!held) r.unread = job.font;
        const from, const size = place.span(job.id) orelse return false;
        return place.holds(from, size) and held;
    }

    fn endReads(r: *Ring, events: *loop.Loop) void {
        const files_ns = r.readFiles();
        const waits = r.waits.count() != 0;
        const due_ns = if (waits) units.clock(.MONOTONIC) + look_ns else files_ns;
        if (due_ns == never) return;
        const q: *Queue = @fieldParentPtr("glyphs", r);
        if (q.later == null) q.later = events.addTimer(.init(r, rouse)) catch return;
        events.armAt(q.later.?, due_ns);
    }

    fn rouse(r: *Ring) void {
        r.data.?.wake();
    }

    fn next(r: *Ring) ?usize {
        const top = r.top.load(.acquire);
        for (0..capacity) |ahead| {
            const at = (top +% @as(u32, @intCast(ahead))) % capacity;
            if (!r.waits.isSet(at) and r.states[at].load(.monotonic) == posted) return at;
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
        if (r.library == null and c.FT_Init_FreeType(&r.library) != 0) {
            r.library = null;
            return false;
        }
        const font = job.font orelse return false;
        var pixels: std.ArrayList(u8) = .empty;
        defer pixels.deinit(gpa);
        const box = (if (job.data.len == 0)
            r.outline.raster(gpa, r.library, font, job.id, job.size, &pixels)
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
        const made = c.FT_New_Memory_Face(r.library, job.data.ptr, length, job.index, &held.ft);
        if (made != 0) return null;
        held.font = job.font;
        return held;
    }

    fn hinted(r: *Ring, gpa: Allocator, job: *const Job, pixels: *std.ArrayList(u8)) ?Box {
        const held = r.faceOf(job) orelse return null;
        if (held.size != job.size) _ = c.FT_Set_Char_Size(held.ft, 0, @intCast(job.size), 72, 72);
        held.size = job.size;
        if (c.FT_Load_Glyph(held.ft, job.id, loading(job.han)) != 0) return null;
        const glyph = held.ft.*.glyph;
        if (c.FT_Render_Glyph(glyph, 0) != 0) return null;
        const bitmap = glyph.*.bitmap;
        if (bitmap.width == 0 or bitmap.rows == 0) return .{ .left = 0, .top = 0, .w = 0, .h = 0 };
        if (bitmap.pitch <= 0) return null;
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
            if (r.faces[0].font == null) r.shut();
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

test "the glyph index of a CFF and a CFF2 table is found in the first dictionary" {
    const first = [_]u8{ 1, 0, 4, 1, 0, 1, 1, 1, 3, 'a', 'b', 0, 1, 1, 1, 6, 30, 0x1f, 247, 2, 17 };
    try testing.expectEqual(@as(?usize, 110), charStrings(&first, false));
    const second = [_]u8{ 2, 0, 5, 0, 7, 139, 12, 7, 28, 0x12, 0x34, 17 };
    try testing.expectEqual(@as(?usize, 0x1234), charStrings(&second, true));
    try testing.expectEqual(@as(?usize, null), charStrings(second[0..9], true));
}

test "a glyph job knows its parts of the font file and starts when they are read" {
    if (!keeps) return error.SkipZigTest;
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    defer r.close(gpa);
    const chain = f.chain(&.{}, 400, "zh-CN") orelse return error.SkipZigTest;
    for ([_]u21{ 'A', 0x97f3 }) |scalar| {
        const index = f.covering(chain, scalar, false) orelse return error.SkipZigTest;
        var id: c.hb_codepoint_t = 0;
        _ = c.hb_font_get_nominal_glyph(f.fontAt(index), scalar, &id);
        var job = f.faces.items[index].job(id, size26) orelse return error.SkipZigTest;
        try testing.expect(job.place.file >= 0 and job.place.step != 0);
        _ = r.post(gpa, job).?;
        try testing.expect(!r.serve(gpa, null, r));
        try testing.expect(r.isRead(&job));
    }
}

test "the data thread asks for the file parts of all new glyph jobs before it draws one" {
    if (!keeps) return error.SkipZigTest;
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    var events = try loop.Loop.init(gpa, .{});
    defer events.deinit();
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    defer r.close(gpa);
    const chain = f.chain(&.{}, 400, "") orelse return error.SkipZigTest;
    const index = f.covering(chain, 'A', false) orelse return error.SkipZigTest;
    for (1..4) |id| {
        const job = f.faces.items[index].job(@intCast(id), size26) orelse return error.SkipZigTest;
        _ = r.post(gpa, job).?;
    }
    r.look(&events, r);
    for (r.jobs[0..3], r.states[0..3]) |*job, *state| {
        try testing.expect(job.asked_ns != 0);
        try testing.expectEqual(posted, state.load(.acquire));
    }
}

test "a whole font file is asked for in short steps, again at a rest, not for a hidden window" {
    if (!keeps) return error.SkipZigTest;
    const gpa = testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    var events = try loop.Loop.init(gpa, .{});
    defer events.deinit();
    var q: Queue = .{ .gpa = gpa };
    const r = &q.glyphs;
    defer r.close(gpa);
    f.ring = r;
    const chain = f.chain(&.{}, 400, "") orelse return error.SkipZigTest;
    const index = f.covering(chain, 'A', false) orelse return error.SkipZigTest;
    const face = f.faces.items[index];
    if (face.place.file < 0) return error.SkipZigTest;
    const source = &r.sources[0];
    try testing.expectEqual(face.data.ptr, source.data.?);
    try testing.expect(source.parts.load(.monotonic) * part_bytes >= face.data.len);
    try testing.expectEqual(source.parts.load(.monotonic), source.left);
    f.readLetters();
    try testing.expect(r.sources[f.faces.items.len].data == null);
    for (0..10_000) |_| if (r.readFiles() == r.passed_ns + idle_gap_ns) break;
    try testing.expectEqual(@as(u32, 0), source.left);
    r.endReads(&events);
    try testing.expect(events.waitMs() > rest_gap_ns / std.time.ns_per_ms);
    r.passed_ns -= rest_gap_ns;
    const passed_ns = r.passed_ns;
    _ = r.readFiles();
    try testing.expectEqual(passed_ns, r.passed_ns);
    r.soon.store(true, .release);
    _ = r.readFiles();
    try testing.expect(r.passed_ns > passed_ns);
    _ = r.post(gpa, face.job(1, size26) orelse return error.SkipZigTest).?;
    r.passed_ns -= rest_gap_ns;
    const posted_ns = r.passed_ns;
    _ = r.serve(gpa, &events, r);
    try testing.expect(r.passed_ns > posted_ns);
    f.leaveLetters();
    if (f.chain(&.{}, 400, "zh-CN")) |other| _ = f.covering(other, 0x97f3, false);
    r.passed_ns -= idle_gap_ns;
    const left_ns = r.passed_ns;
    try testing.expectEqual(never, r.readFiles());
    try testing.expectEqual(left_ns, r.passed_ns);
    f.readLetters();
    try testing.expect(r.readFiles() != never);
    try testing.expect(r.passed_ns > left_ns);
}

test "a step that ends in the first font file leaves the later files to the next steps" {
    if (!keeps) return error.SkipZigTest;
    const gpa = testing.allocator;
    const r = try gpa.create(Ring);
    defer gpa.destroy(r);
    r.* = .{};
    const parts: u32 = 1 << 14;
    for (r.sources[0..2]) |*source| source.parts.store(parts, .release);
    try testing.expect(r.readFiles() < r.passed_ns + idle_gap_ns);
    try testing.expect(r.sources[0].left != 0);
    try testing.expectEqual(parts, r.sources[1].left);
    while (r.readFiles() != r.passed_ns + idle_gap_ns) {}
    for (r.sources[0..2]) |*source| try testing.expectEqual(@as(u32, 0), source.left);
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
