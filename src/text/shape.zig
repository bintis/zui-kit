// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const unicode = @import("unicode");
const Style = @import("text.zig").Style;
const Fonts = @import("fonts.zig").Fonts;

const Allocator = std.mem.Allocator;

pub const Glyph = struct { id: u32, x: f32, y: f32, advance: f32 };
pub const Run = struct { face: u16, level: u8, ascent: f32, descent: f32 };
pub const Cluster = struct {
    start: u32,
    end: u32,
    advance: f32,
    glyph: u32,
    count: u32,
    run: u32,
    space: bool,
    forced: bool = false,
    opening: bool = false,
};

pub const Paragraph = struct {
    glyphs: []Glyph,
    clusters: []Cluster,
    runs: []Run,
    ascent: f32,
    descent: f32,
    ellipsis_face: u16,
    ellipsis: Glyph,
    rtl: bool,
};

pub fn packTag(tag: [4]u8) u32 {
    return (@as(u32, tag[0]) << 24) |
        (@as(u32, tag[1]) << 16) |
        (@as(u32, tag[2]) << 8) |
        @as(u32, tag[3]);
}

const Shaper = struct {
    fonts: *Fonts,
    buffer: *c.hb_buffer_t,
    arena: Allocator,
    text: []const u8,
    style: *const Style,
    glyphs: std.ArrayList(Glyph) = .empty,
    clusters: std.ArrayList(Cluster) = .empty,
    runs: std.ArrayList(Run) = .empty,

    fn run(s: *Shaper, face_index: usize, level: u8, start: usize, end: usize) !void {
        const font = s.fonts.fontAt(face_index);
        const scale: c_int = @intFromFloat(@round(s.style.size * 64));
        c.hb_font_set_scale(font, scale, scale);
        var extents: c.hb_font_extents_t = undefined;
        _ = c.hb_font_get_h_extents(font, &extents);
        const run_index: u32 = @intCast(s.runs.items.len);
        try s.runs.append(s.arena, .{
            .face = @intCast(face_index),
            .level = level,
            .ascent = @as(f32, @floatFromInt(extents.ascender)) / 64,
            .descent = -@as(f32, @floatFromInt(extents.descender)) / 64,
        });
        c.hb_buffer_clear_contents(s.buffer);
        c.hb_buffer_add_utf8(
            s.buffer,
            s.text.ptr,
            @intCast(s.text.len),
            @intCast(start),
            @intCast(end - start),
        );
        c.hb_buffer_guess_segment_properties(s.buffer);
        const dir: c.hb_direction_t = if (level & 1 == 1)
            c.HB_DIRECTION_RTL
        else
            c.HB_DIRECTION_LTR;
        c.hb_buffer_set_direction(s.buffer, dir);
        if (s.style.language.len > 0) {
            const lang = c.hb_language_from_string(
                s.style.language.ptr,
                @intCast(s.style.language.len),
            );
            c.hb_buffer_set_language(s.buffer, lang);
        }
        var features: [18]c.hb_feature_t = undefined;
        var feature_count: c_uint = 0;
        if (s.style.writing_mode != .horizontal) {
            for ([_][]const u8{ "vert", "vrt2" }) |tag| {
                const ok = c.hb_feature_from_string(tag.ptr, 4, &features[feature_count]);
                if (ok != 0) feature_count += 1;
            }
        }
        const user_count = @min(s.style.features.len, 16);
        for (s.style.features[0..user_count]) |feat| {
            features[feature_count] = .{
                .tag = packTag(feat.tag),
                .value = feat.value,
                .start = 0,
                .end = c.HB_FEATURE_GLOBAL_END,
            };
            feature_count += 1;
        }
        _ = c.hb_shape_full(font, s.buffer, &features, feature_count, null);
        var count: c_uint = 0;
        const infos = c.hb_buffer_get_glyph_infos(s.buffer, &count);
        const positions = c.hb_buffer_get_glyph_positions(s.buffer, &count);
        const first_cluster = s.clusters.items.len;
        try s.glyphs.ensureUnusedCapacity(s.arena, count);
        try s.clusters.ensureUnusedCapacity(s.arena, count);
        var i: usize = 0;
        while (i < count) {
            var j = i;
            var advance: f32 = 0;
            const base = s.glyphs.items.len;
            while (j < count and infos[j].cluster == infos[i].cluster) : (j += 1) {
                const a = @as(f32, @floatFromInt(positions[j].x_advance)) / 64;
                advance += a;
                try s.glyphs.append(s.arena, .{
                    .id = infos[j].codepoint,
                    .x = @as(f32, @floatFromInt(positions[j].x_offset)) / 64,
                    .y = @as(f32, @floatFromInt(positions[j].y_offset)) / 64,
                    .advance = a,
                });
            }
            s.glyphs.items[s.glyphs.items.len - 1].advance += s.style.letter_spacing;
            const start_at = infos[i].cluster;
            const b0 = s.text[start_at];
            const space = if (b0 < 0x80)
                b0 == ' ' or (b0 >= 0x09 and b0 <= 0x0d)
            else
                unicode.isWhitespace(scalarAt(s.text, start_at));
            const newline = b0 == '\n' or b0 == '\r';
            try s.clusters.append(s.arena, .{
                .start = start_at,
                .end = 0,
                .advance = if (newline) 0 else advance + s.style.letter_spacing,
                .glyph = @intCast(base),
                .count = @intCast(j - i),
                .run = run_index,
                .space = space,
            });
            i = j;
        }
        const added = s.clusters.items[first_cluster..];
        if (level & 1 == 1) std.mem.reverse(Cluster, added);
        for (added, 0..) |*cluster, k| {
            cluster.end = @intCast(if (k + 1 < added.len) added[k + 1].start else end);
        }
    }
};

fn scalarAt(text: []const u8, at: usize) u21 {
    const n = std.unicode.utf8ByteSequenceLength(text[at]) catch 1;
    return std.unicode.utf8Decode(text[at..@min(at + n, text.len)]) catch 0xfffd;
}

fn inherits(s: u21) bool {
    return s == 0x200d or s == 0xfe0f or s == 0xfe0e or
        (s >= 0x300 and s < 0x370) or unicode.isWhitespace(s);
}

fn ellipsisGlyph(
    fonts: *Fonts,
    buf: *c.hb_buffer_t,
    arena: Allocator,
    style: *const Style,
    dots: usize,
    scale: c_int,
    vertical: bool,
) !Glyph {
    const plain = !vertical and style.features.len == 0;
    if (plain) for (&fonts.dots) |*held| {
        if (held.face != dots or held.scale != scale) continue;
        if (held.spacing != style.letter_spacing) continue;
        return .{ .id = held.id, .x = 0, .y = 0, .advance = held.advance };
    };
    var e: Shaper = .{
        .fonts = fonts,
        .buffer = buf,
        .arena = arena,
        .text = "\xe2\x80\xa6",
        .style = style,
    };
    try e.run(dots, 0, 0, 3);
    const ok = e.glyphs.items.len > 0 and e.clusters.items.len > 0;
    const g: Glyph = .{
        .id = if (ok) e.glyphs.items[0].id else 0,
        .x = 0,
        .y = 0,
        .advance = if (ok) e.clusters.items[0].advance else 0,
    };
    if (plain) {
        fonts.dots[fonts.dots_at] = .{
            .face = @intCast(dots),
            .scale = scale,
            .spacing = style.letter_spacing,
            .id = g.id,
            .advance = g.advance,
        };
        fonts.dots_at = (fonts.dots_at + 1) % fonts.dots.len;
    }
    return g;
}

pub fn shape(
    fonts: *Fonts,
    buf: *c.hb_buffer_t,
    arena: Allocator,
    text: []const u8,
    style: *const Style,
) !?Paragraph {
    fonts.inked = true;
    const chain = fonts.chainStyled(
        style.families,
        style.weight,
        style.italic,
        style.language,
    ) orelse return null;
    const primary = fonts.covering(chain, ' ', false) orelse return null;
    const vertical = style.writing_mode != .horizontal;
    const direction: ?bool = if (style.direction) |d| switch (d) {
        .auto => null,
        .left_to_right => false,
        .right_to_left => true,
    } else null;
    const ascii = for (text) |b| {
        if (b >= 0x80) break false;
    } else true;
    var rtl = false;
    var broken = style.wrap or (ascii and std.mem.indexOfAny(u8, text, "\r\n") != null);
    var s: Shaper = .{
        .fonts = fonts,
        .buffer = buf,
        .arena = arena,
        .text = text,
        .style = style,
    };
    if (ascii and direction != true and !vertical and fonts.asciiFace(chain) != null) {
        if (text.len > 0) try s.run(primary, 0, 0, text.len);
    } else {
        const levels = try arena.alloc(u8, text.len);
        if (vertical or (ascii and direction != true)) {
            @memset(levels, 0);
        } else rtl = unicode.bidi.levels(text, direction, levels);
        var it = std.unicode.Utf8Iterator{ .bytes = text, .i = 0 };
        var start: usize = 0;
        var face: usize = primary;
        var level: u8 = if (text.len > 0) levels[0] else 0;
        while (true) {
            const at = it.i;
            const scalar = it.nextCodepoint() orelse break;
            const emoji = scalar >= 0x1f300 and scalar < 0x1fb00;
            broken = broken or (!ascii and unicode.line.breaks(scalar));
            const cov = fonts.covering(chain, scalar, emoji) orelse primary;
            const wanted = if (at > start and inherits(scalar)) face else cov;
            if (at > start and (wanted != face or levels[at] != level)) {
                try s.run(face, level, start, at);
                start = at;
            }
            face = wanted;
            level = levels[at];
        }
        if (text.len > start) try s.run(face, level, start, text.len);
    }
    const scale: c_int = @intFromFloat(@round(style.size * 64));
    var ascent: f32 = 0;
    var descent: f32 = 0;
    if (s.runs.items.len > 0 and s.runs.items[0].face == primary) {
        ascent = s.runs.items[0].ascent;
        descent = s.runs.items[0].descent;
    } else {
        var extents: c.hb_font_extents_t = undefined;
        const head = fonts.fontAt(primary);
        c.hb_font_set_scale(head, scale, scale);
        _ = c.hb_font_get_h_extents(head, &extents);
        ascent = @as(f32, @floatFromInt(extents.ascender)) / 64;
        descent = -@as(f32, @floatFromInt(extents.descender)) / 64;
    }
    const dots = fonts.covering(chain, 0x2026, false) orelse primary;
    const ellipsis = try ellipsisGlyph(fonts, buf, arena, style, dots, scale, vertical);
    const clusters = s.clusters.items;
    if (broken) {
        var from: usize = 0;
        var j: usize = 0;
        while (from < text.len) {
            const piece = unicode.line.next(text, from);
            if (piece.end < text.len) {
                while (j < clusters.len and clusters[j].start < piece.end) j += 1;
                if (j < clusters.len and clusters[j].start == piece.end) {
                    clusters[j].opening = true;
                    clusters[j].forced = piece.forced;
                }
            }
            from = piece.end;
        }
    }
    return .{
        .glyphs = s.glyphs.items,
        .clusters = clusters,
        .runs = s.runs.items,
        .ascent = ascent,
        .descent = descent,
        .ellipsis_face = @intCast(dots),
        .ellipsis = ellipsis,
        .rtl = rtl,
    };
}

test "packTag matches HarfBuzz tag packing for tnum and liga" {
    try std.testing.expectEqual(c.hb_tag_from_string("tnum", 4), packTag("tnum".*));
    try std.testing.expectEqual(c.hb_tag_from_string("zero", 4), packTag("zero".*));
    try std.testing.expectEqual(c.hb_tag_from_string("liga", 4), packTag("liga".*));
}

test "shaping after a rest opens no FreeType face and reads at most half of the font pages" {
    const builtin = @import("builtin");
    if (builtin.os.tag != .linux or !builtin.abi.isGnu()) return error.SkipZigTest;
    const linux = std.os.linux;
    const hooks = @import("text.zig");
    const units = @import("../units.zig");
    const uffd = struct {
        const user_mode_only: u32 = 1;
        const api: u64 = 0xAA;
        const ioctl_type: u8 = 0xAA;
        const api_nr: u8 = 0x3F;
        const register_nr: u8 = 0x00;
        const wp_unpopulated: u64 = 1 << 13;
        const wp_async: u64 = 1 << 15;
        const mode_wp: u64 = 2;
    };
    const watch = struct {
        var fd: i32 = -1;
        var missed = false;
        fn map(first: usize, end: usize) void {
            const size = std.mem.alignForward(usize, end - first, std.heap.pageSize());
            var range = [4]u64{ first, size, uffd.mode_wp, 0 };
            const request = linux.IOCTL.IOWR(uffd.ioctl_type, uffd.register_nr, [4]u64);
            const answer = linux.ioctl(fd, request, @intFromPtr(&range));
            if (linux.errno(answer) != .SUCCESS) missed = true;
        }
        fn resident(data: []const u8) !usize {
            const rc = linux.open("/proc/self/pagemap", .{ .CLOEXEC = true }, 0);
            if (linux.errno(rc) != .SUCCESS) return error.SkipZigTest;
            const pagemap: i32 = @intCast(rc);
            defer _ = linux.close(pagemap);
            const page = std.heap.pageSize();
            const first = @intFromPtr(data.ptr) / page;
            const total = std.math.divCeil(usize, data.len, page) catch unreachable;
            var count: usize = 0;
            var at: usize = 0;
            var entries: [512]u64 = undefined;
            while (at < total) : (at += entries.len) {
                const part = entries[0..@min(entries.len, total - at)];
                const size = part.len * @sizeOf(u64);
                const offset: i64 = @intCast((first + at) * @sizeOf(u64));
                const got = linux.pread(pagemap, @ptrCast(part.ptr), size, offset);
                try std.testing.expectEqual(size, got);
                for (part) |entry| count += @intCast(entry >> 63);
            }
            return count;
        }
    };
    const flags = @as(u32, @bitCast(linux.O{ .CLOEXEC = true })) | uffd.user_mode_only;
    const opened = linux.syscall1(.userfaultfd, flags);
    if (linux.errno(opened) != .SUCCESS) return error.SkipZigTest;
    watch.fd = @intCast(opened);
    defer _ = linux.close(watch.fd);
    var api = [3]u64{ uffd.api, uffd.wp_async | uffd.wp_unpopulated, 0 };
    const greet = linux.IOCTL.IOWR(uffd.ioctl_type, uffd.api_nr, [3]u64);
    const hello = linux.ioctl(watch.fd, greet, @intFromPtr(&api));
    if (linux.errno(hello) != .SUCCESS) return error.SkipZigTest;
    var f = try Fonts.init(std.testing.allocator);
    defer f.deinit();
    const buffer = c.hb_buffer_create() orelse return error.SkipZigTest;
    defer c.hb_buffer_destroy(buffer);
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const style: Style = .{ .language = "zh-CN" };
    const han = "\u{97f3}\u{4e50}\u{4e13}\u{8f91}";
    _ = (try shape(&f, buffer, arena, " ", &style)) orelse return error.SkipZigTest;
    const before = units.heapInUse();
    const hook = hooks.on_file_map;
    hooks.on_file_map = &watch.map;
    const shaped = shape(&f, buffer, arena, han, &style);
    hooks.on_file_map = hook;
    const first = (try shaped) orelse return error.SkipZigTest;
    const held = &f.faces.items[first.runs[0].face];
    if (!held.fallback or !held.han or watch.missed) return error.SkipZigTest;
    try std.testing.expect(held.outline == null or held.ft == null);
    var reader: c.FT_Face = null;
    const size: c.FT_Long = @intCast(held.data.len);
    const made = c.FT_New_Memory_Face(f.library, held.data.ptr, size, held.index, &reader);
    try std.testing.expectEqual(@as(c.FT_Error, 0), made);
    const opening = try watch.resident(held.data);
    _ = c.FT_Done_Face(reader);
    for (0..2) |_| _ = f.closeIdle();
    try std.testing.expect(held.ft == null);
    const kept = units.heapInUse() - before;
    f.release();
    try std.testing.expectEqual(@as(usize, 0), try watch.resident(held.data));
    const again = (try shape(&f, buffer, arena, han, &style)) orelse return error.SkipZigTest;
    const resumed = try watch.resident(held.data);
    errdefer std.debug.print("pages {d} to {d}, heap {d} B\n", .{ opening, resumed, kept });
    try std.testing.expect(held.ft == null);
    try std.testing.expectEqualSlices(Glyph, first.glyphs, again.glyphs);
    try std.testing.expectEqualSlices(Run, first.runs, again.runs);
    try std.testing.expect(resumed * 2 <= opening);
    try std.testing.expect(kept <= 300_000);
    if (held.place.file < 0) return;
    const raster = @import("raster.zig");
    var ring: raster.Ring = .{};
    f.ring = &ring;
    f.readLetters();
    const parts = for (&ring.sources) |*source| {
        if (source.data == held.data.ptr) break source.parts.load(.monotonic);
    } else 0;
    try std.testing.expect(parts * raster.part_bytes >= held.data.len);
}
