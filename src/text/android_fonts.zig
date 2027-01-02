// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const fonts = @import("fonts.zig");
const loop = @import("loop");
const packTag = @import("shape.zig").packTag;
const xml = @import("fonts_xml.zig");

const Allocator = std.mem.Allocator;
const linux = std.os.linux;
const heap = std.heap.c_allocator;
const log = std.log.scoped(.fonts);

pub var font_list: [:0]const u8 = "/system/etc/fonts.xml";
pub var font_dir: []const u8 = "/system/fonts/";
pub const config: enum { off, live, freed } = .off;
pub const Cover = c.FT_Face;
pub const Set = struct { tag: [8]u8 = @splat(0), len: u8 = 0, weight: u16 = 0 };

pub fn covers(cover: Cover, scalar: u21) bool {
    return c.FT_Get_Char_Index(cover, scalar) != 0;
}

const Held = struct { path: [:0]u8, index: u32, face: c.FT_Face, color: bool };

pub const System = struct {
    library: c.FT_Library,
    loaded: bool = false,
    text: []const u8 = &.{},
    catalog: xml.Catalog = .{},
    order: []u32 = &.{},
    held: std.ArrayList(Held) = .empty,
    spare: c.FT_Library = null,
    pool: []?Held = &.{},
    pooled: std.atomic.Value(u32) = .init(0),
    taken: std.atomic.Value(u32) = .init(0),
    wanted: std.atomic.Value(u32) = .init(0),
    data: ?loop.WakerRef = null,
    seen: std.AutoHashMapUnmanaged(struct { [8]u8, u32 }, ?u32) = .empty,

    pub fn init() error{Unavailable}!System {
        var library: c.FT_Library = null;
        if (c.FT_Init_FreeType(&library) != 0) return error.Unavailable;
        return .{ .library = library };
    }

    pub fn deinit(s: *System) void {
        for (s.held.items) |held| {
            _ = c.FT_Done_Face(held.face);
            heap.free(held.path);
        }
        s.held.deinit(heap);
        for (s.pool[0..s.pooled.load(.acquire)]) |kept| if (kept) |held| {
            _ = c.FT_Done_Face(held.face);
            heap.free(held.path);
        };
        heap.free(s.pool);
        s.seen.deinit(heap);
        s.catalog.deinit(heap);
        heap.free(s.order);
        if (s.text.len > 0) _ = linux.munmap(s.text.ptr, s.text.len);
        _ = c.FT_Done_FreeType(s.library);
        _ = c.FT_Done_FreeType(s.spare);
    }

    pub fn drop(_: *System, _: Allocator, _: fonts.Found) void {}

    pub fn registerBytes(_: *System, _: []const u8) void {}

    pub fn registerFile(_: *System, _: Allocator, _: []const u8) void {}

    pub fn chain(
        s: *System,
        gpa: Allocator,
        families: []const []const u8,
        weight: u16,
        italic: bool,
        language: []const u8,
    ) ?fonts.Found {
        s.load();
        var found: fonts.Found = .{ .set = .{ .weight = weight }, .entries = .empty };
        const tag = xml.preferredTag(language);
        const len = @min(tag.len, found.set.tag.len);
        for (found.set.tag[0..len], tag[0..len]) |*to, from| to.* = from;
        found.set.len = @intCast(len);
        for (families) |raw| {
            const name = std.mem.trim(u8, raw, " \t\"");
            const named = s.catalog.find(name) orelse continue;
            const font = s.catalog.pick(named.family, named.weight orelse weight, italic) orelse
                continue;
            _ = keep(gpa, &found, s.hold(font, null));
        }
        if (found.entries.items.len == 0) {
            if (s.catalog.find("sans-serif")) |named| {
                const font = s.catalog.pick(named.family, weight, italic);
                if (font) |picked| _ = keep(gpa, &found, s.hold(picked, null));
            }
        }
        if (found.entries.items.len > 0) return found;
        const family = if (families.len > 0) families[0] else "sans-serif";
        const empty = s.catalog.families.items.len == 0;
        const reason = if (empty) " gives no family" else " opens no font";
        const path = if (empty) font_list else font_dir;
        log.warn("no system font for family {s}: {s}{s}", .{ family, path, reason });
        found.entries.deinit(gpa);
        return null;
    }

    pub fn fallback(s: *System, gpa: Allocator, found: *fonts.Found, scalar: u21) ?usize {
        return keep(gpa, found, s.covering(found.set, scalar));
    }

    pub fn covering(s: *System, set: Set, scalar: u21) ?Held {
        s.load();
        const seen = s.seen.getOrPut(heap, .{ set.tag, scalar }) catch return null;
        if (!seen.found_existing) {
            const io = std.Io.Threaded.global_single_threaded.io();
            const order = s.catalog.fallbacks(set.tag[0..set.len], s.order);
            seen.value_ptr.* = for (order) |family| {
                while (true) {
                    const at = s.pooled.load(.acquire);
                    if (at > family) break;
                    const asked = s.wanted.fetchMax(family + 1, .acq_rel) <= family;
                    if (s.data) |data| {
                        if (asked) data.wake();
                    } else if (s.holdNext()) continue;
                    io.futexWaitUncancelable(u32, &s.pooled.raw, at);
                }
                const held = s.pool[family] orelse continue;
                if (covers(held.face, scalar)) break family;
            } else null;
        }
        const found = seen.value_ptr.* orelse return null;
        const font = s.catalog.pick(found, set.weight, false) orelse return null;
        return s.hold(font, s.pool[found]);
    }

    pub fn holdNext(s: *System) bool {
        const at = s.pooled.load(.acquire);
        if (at >= s.pool.len or at >= s.wanted.load(.acquire)) return false;
        if (s.taken.cmpxchgStrong(at, at + 1, .acquire, .monotonic) != null) return false;
        defer std.Io.Threaded.global_single_threaded.io().futexWake(u32, &s.pooled.raw, 1);
        defer s.pooled.store(at + 1, .release);
        if (s.spare == null) _ = c.FT_Init_FreeType(&s.spare);
        const named = s.catalog.families.items[at].name.len != 0;
        const font = if (named) null else s.catalog.pick(at, 400, false);
        s.pool[at] = if (font) |picked| open(s.spare, picked, null) else null;
        return at + 1 < s.pool.len;
    }

    fn load(s: *System) void {
        if (s.loaded) return;
        s.loaded = true;
        s.text = mapFile(font_list) orelse return;
        s.catalog = xml.Catalog.parse(heap, s.text) catch .{};
        s.pool = heap.alloc(?Held, s.catalog.families.items.len) catch &.{};
        s.order = heap.alloc(u32, s.pool.len) catch &.{};
    }

    fn keep(gpa: Allocator, found: *fonts.Found, kept: ?Held) ?usize {
        const held = kept orelse return null;
        for (found.entries.items, 0..) |entry, position| {
            if (entry.index != held.index) continue;
            if (std.mem.eql(u8, entry.path, held.path)) return position;
        }
        found.entries.append(gpa, .{
            .path = held.path,
            .index = @intCast(held.index),
            .cover = held.face,
            .color = held.color,
        }) catch return null;
        return found.entries.items.len - 1;
    }

    fn hold(s: *System, font: xml.Font, like: ?Held) ?Held {
        var held = for (s.held.items) |kept| {
            if (kept.index != font.index) continue;
            if (std.mem.eql(u8, kept.path[font_dir.len..], font.file)) break kept;
        } else add: {
            const made = open(s.library, font, like) orelse return null;
            s.held.append(heap, made) catch {
                _ = c.FT_Done_Face(made.face);
                heap.free(made.path);
                return null;
            };
            break :add made;
        };
        if (held.face == null) return null;
        held.index |= instance(held.face, font.axis);
        return held;
    }

    fn instance(face: c.FT_Face, weight: u16) u32 {
        var made: [*c]c.FT_MM_Var = null;
        if (weight == 0 or c.FT_Get_MM_Var(face, &made) != 0) return 0;
        defer _ = c.FT_Done_MM_Var(face.*.glyph.*.library, made);
        const axes = made.*.axis[0..made.*.num_axis];
        var best: usize = 0;
        var least: c_ulong = std.math.maxInt(c_ulong);
        for (made.*.namedstyle[0..made.*.num_namedstyles], 1..) |style, at| {
            var away: c_ulong = 0;
            for (axes, style.coords[0..axes.len]) |axis, coord| {
                const heavy = axis.tag == packTag("wght".*);
                const wanted = if (heavy) @as(c_long, weight) << 16 else axis.def;
                const apart = @abs(coord - wanted);
                away += if (heavy or apart == 0) apart else 1 << 27;
            }
            if (away < least) best, least = .{ at, away };
        }
        return @intCast(best << 16);
    }

    fn open(library: c.FT_Library, font: xml.Font, like: ?Held) ?Held {
        const path = heap.allocSentinel(u8, font_dir.len + font.file.len, 0) catch return null;
        _ = std.fmt.bufPrint(path, "{s}{s}", .{ font_dir, font.file }) catch unreachable;
        var face: c.FT_Face = null;
        if (like) |held| if (font.axis == 0 or std.mem.eql(u8, held.path, path)) {
            face = held.face;
        };
        if (c.FT_Reference_Face(face) != 0 and
            c.FT_New_Face(library, path.ptr, @intCast(font.index), &face) != 0) face = null;
        const color = face != null and face.*.face_flags & c.FT_FACE_FLAG_COLOR != 0;
        return .{ .path = path, .index = font.index, .face = face, .color = color };
    }
};

fn mapFile(path: [*:0]const u8) ?[]const u8 {
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: linux.fd_t = @intCast(rc);
    defer _ = linux.close(fd);
    const end = linux.lseek(fd, 0, linux.SEEK.END);
    if (linux.errno(end) != .SUCCESS or end == 0) return null;
    const length: usize = @intCast(end);
    const mapped = linux.mmap(null, length, .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd, 0);
    if (linux.errno(mapped) != .SUCCESS) return null;
    const bytes: [*]const u8 = @ptrFromInt(mapped);
    return bytes[0..length];
}

test "the data thread opens the fallback fonts and the render thread opens no file" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var f = try fonts.Fonts.init(gpa);
    defer f.deinit();
    const chain = f.chain(&.{}, 400, "") orelse return error.SkipZigTest;
    const given = f.chains.items[chain].found orelse return error.SkipZigTest;
    if (given.entries.items.len == 0) return error.SkipZigTest;
    const entry = given.entries.items[0];
    const name = std.fs.path.basename(entry.path);
    const folder = try std.fmt.allocPrint(gpa, "{s}/", .{std.fs.path.dirname(entry.path).?});
    defer gpa.free(folder);
    const sample = "<familyset><family lang=\"und-Zsym\"><font index=\"{0d}\">{1s}</font>" ++
        "<font weight=\"700\" index=\"{0d}\">{1s}<axis tag=\"wght\" stylevalue=\"700\"/></font>" ++
        "</family>" ++
        "<family lang=\"und-Zsym\"><font>missing.ttf</font></family></familyset>";
    const listed = try std.fmt.allocPrint(gpa, sample, .{ entry.index & 0xffff, name });
    defer gpa.free(listed);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "fonts.xml", .data = listed });
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const root = buffer[0..try tmp.dir.realPath(io, &buffer)];
    const list = try std.fs.path.joinZ(gpa, &.{ root, "fonts.xml" });
    defer gpa.free(list);
    const list_was = font_list;
    defer font_list = list_was;
    const dir_was = font_dir;
    defer font_dir = dir_was;
    font_list = list;
    font_dir = folder;
    var s = try System.init();
    defer s.deinit();
    s.load();
    const r = try gpa.create(@import("raster.zig").Ring);
    defer gpa.destroy(r);
    r.* = .{};
    defer r.close(gpa);
    r.system.store(&s, .release);
    while (r.serve(gpa, null, r)) {}
    try std.testing.expectEqual(@as(u32, 0), s.pooled.load(.acquire));
    const waker = try loop.Waker.create(gpa);
    defer waker.release();
    s.data = loop.WakerRef.from(waker);
    var stop: std.atomic.Value(bool) = .init(false);
    const Data = struct {
        fn run(ring: *@import("raster.zig").Ring, end: *std.atomic.Value(bool)) void {
            while (!end.load(.acquire)) _ = ring.serve(std.testing.allocator, null, ring);
        }
    };
    const data = try std.Thread.spawn(.{}, Data.run, .{ r, &stop });
    defer data.join();
    defer stop.store(true, .release);
    const held = s.covering(.{}, 'A') orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.endsWith(u8, held.path, name));
    const bold = s.covering(.{ .weight = 700 }, 'A') orelse return error.TestUnexpectedResult;
    const variable = held.face.*.face_flags & c.FT_FACE_FLAG_MULTIPLE_MASTERS != 0;
    try std.testing.expectEqual(held.face, bold.face);
    try std.testing.expectEqual(variable, held.index != bold.index);
    try std.testing.expect(s.covering(.{}, 0x10fffd) == null);
    try std.testing.expectEqual(@as(u32, 2), s.pooled.load(.acquire));
    try std.testing.expect(s.covering(.{}, 'A') != null);
    try std.testing.expectEqual(@as(u32, 2), s.seen.count());
}
