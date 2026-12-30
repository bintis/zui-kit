// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");
const paint = @import("../paint/paint.zig");
const Fonts = @import("fonts.zig").Fonts;
const lines = @import("lines.zig");
const Layout = lines.Layout;
const units = @import("../units.zig");
const outlines = @import("outline.zig");
const raster = @import("raster.zig");
const Color = units.Color;

const Allocator = std.mem.Allocator;
const log = std.log.scoped(.text);

const side = 1024;
const max_pages = 8;
const glyph_budget_ns = 300 * std.time.ns_per_us;

pub const Slot = struct {
    page: i16 = -1,
    x: u16 = 0,
    y: u16 = 0,
    w: u16 = 0,
    h: u16 = 0,
    left: i16 = 0,
    top: i16 = 0,
};
const Shelf = struct { y: u16, height: u16, x: u16 };
const Page = struct {
    mask: u32,
    color: bool,
    shelves: std.ArrayList(Shelf) = .empty,
    bottom: u16 = 0,
    used: bool = true,
    live: bool = true,
    drawn: u64 = 0,
};

const Own = struct {
    count: u32 = 0,
    waiting: u32 = 0,
    unseen: u32 = 0,
    running: u32 = 0,
    gone: u32 = 0,
    unread: u32 = 0,
    first_ns: u64 = std.math.maxInt(u64),
    last_ns: u64 = 0,
};

pub const Atlas = struct {
    gpa: Allocator,
    painter: *paint.Painter,
    fonts: *Fonts,
    jobs: ?*paint.decoder.Queue = null,
    pages: std.ArrayList(Page) = .empty,
    slots: std.HashMapUnmanaged(u64, Slot, units.Hashed, 80) = .empty,
    near: [1024]struct { u64, Slot } = @splat(.{ 0, .{} }),
    pixels: std.ArrayList(u8) = .empty,
    outline: outlines.Outline = .{},
    quads: std.ArrayList(paint.Quad) = .empty,
    stamp: u64 = 1,
    torn: bool = false,
    spent: u64 = 0,
    own: Own = .{},
    build: u64 = 1,

    pub fn deinit(a: *Atlas) void {
        for (a.pages.items) |*page| {
            if (page.live) a.painter.maskDelete(page.mask);
            page.shelves.deinit(a.gpa);
        }
        a.pages.deinit(a.gpa);
        a.slots.deinit(a.gpa);
        a.pixels.deinit(a.gpa);
        a.outline.deinit(a.gpa);
        a.quads.deinit(a.gpa);
    }

    fn invalidate(a: *Atlas, index: usize) void {
        a.stamp += 1;
        var it = a.slots.iterator();
        while (it.next()) |s| if (s.value_ptr.page == index) a.slots.removeByPtr(s.key_ptr);
        for (&a.near) |*s| s[0] = if (s[1].page == index) 0 else s[0];
    }

    fn drop(a: *Atlas, index: usize) void {
        const page = &a.pages.items[index];
        a.painter.maskDelete(page.mask);
        page.live = false;
        page.shelves.clearRetainingCapacity();
        a.invalidate(index);
    }

    fn make(a: *Atlas, color: bool) ?usize {
        const mask = a.painter.maskCreate(side, side, color) orelse return null;
        for (a.pages.items, 0..) |*page, index| if (!page.live) {
            page.* = .{ .mask = mask, .color = color, .shelves = page.shelves };
            return index;
        };
        a.pages.append(a.gpa, .{ .mask = mask, .color = color }) catch return null;
        return a.pages.items.len - 1;
    }

    fn place(a: *Atlas, w: u16, h: u16, color: bool) ?struct { usize, u16, u16 } {
        if (w + 1 > side or h + 1 > side) return null;
        const class: u16 = (h + 4) & ~@as(u16, 3);
        var kind: usize = 0;
        for (a.pages.items, 0..) |*page, index| {
            if (!page.live or page.color != color) continue;
            kind += 1;
            for (page.shelves.items) |*shelf| {
                if (shelf.height == class and shelf.x + w + 1 <= side) {
                    const x = shelf.x;
                    shelf.x += w + 1;
                    return .{ index, x, shelf.y };
                }
            }
            if (page.bottom + class <= side) {
                const y = page.bottom;
                const shelf: Shelf = .{ .y = y, .height = class, .x = w + 1 };
                page.shelves.append(a.gpa, shelf) catch return null;
                page.bottom += class;
                return .{ index, 0, y };
            }
        }
        if (kind >= max_pages) if (a.victim(color)) |old| a.drop(old);
        const index = a.make(color) orelse return null;
        const page = &a.pages.items[index];
        page.shelves.append(a.gpa, .{ .y = 0, .height = class, .x = w + 1 }) catch return null;
        page.bottom = class;
        return .{ index, 0, 0 };
    }

    fn victim(a: *const Atlas, color: bool) ?usize {
        var drawn_before: ?usize = null;
        for (a.pages.items, 0..) |page, index| {
            if (!page.live or page.color != color or page.drawn == a.build) continue;
            if (!page.used) return index;
            drawn_before = drawn_before orelse index;
        }
        return drawn_before;
    }

    fn sized(a: *const Atlas, size: f32) u32 {
        return @intFromFloat(size * a.painter.scale * a.painter.swell.by[1] * 64 + 0.5);
    }

    pub fn post(a: *Atlas, l: *const Layout, size: f32, soon: bool) void {
        const q = a.jobs orelse return;
        const size26 = a.sized(size);
        if (l.stamp == a.stamp ^ (@as(u64, size26) << 40)) return;
        const dots: lines.PGlyph = .{ .face = l.dots.face, .id = l.dots.id, .x = 0, .y = 0 };
        for (0..l.glyphs.len + 1) |at| {
            const g = if (at < l.glyphs.len) &l.glyphs[at] else &dots;
            const key = keyOf(g.face, g.id, size26);
            const spot = &a.near[@intCast(key >> 54)];
            if (spot[0] == key and spot[1].page != -1) continue;
            const job = a.fonts.faces.items[g.face].job(g.id, size26) orelse continue;
            if (spot[0] == key and q.glyphs.holds(spot[1].x, job.font.?, g.id, size26)) continue;
            const entry = a.slots.getOrPut(a.gpa, key) catch |err| {
                log.warn("glyph posts stop early: {t}", .{err});
                break;
            };
            if (!entry.found_existing) entry.value_ptr.* = .{};
            const held = entry.value_ptr;
            if (held.page != -1) continue;
            if (!q.glyphs.holds(held.x, job.font.?, g.id, size26))
                held.x = q.glyphs.post(q.gpa, job) orelse break;
            spot.* = .{ key, .{ .x = held.x } };
        }
        q.glyphs.kick(q.data.?, soon);
    }

    pub fn rest(a: *Atlas, keep: bool) void {
        a.quads.clearAndFree(a.gpa);
        if (keep) return;
        const q = a.jobs orelse return;
        q.glyphs.rest(q.gpa);
        var it = a.slots.iterator();
        while (it.next()) |s| if (s.value_ptr.page == -1) a.slots.removeByPtr(s.key_ptr);
        units.fitMap(a.gpa, &a.slots);
    }

    fn rasterize(a: *Atlas, at: usize, id: u32, size: u32, hint: u16, own: bool) Slot {
        const was = units.meter.enter(.glyph);
        defer _ = units.meter.enter(was);
        a.fonts.inked = true;
        const face = &a.fonts.faces.items[at];
        face.used = true;
        if (face.job(id, size)) |w| if (a.jobs) |q| {
            if (own and !w.place.isRead(id)) return .{};
            const asked = own and q.glyphs.holds(hint, w.font.?, id, size);
            const held = q.glyphs.take(hint, w.font.?, id, size, own) catch {
                a.own.running += @intFromBool(own);
                return .{};
            };
            if (held) |done| {
                units.note("new_glyphs");
                defer q.glyphs.finish(q.gpa, hint);
                if (done.box.w == 0) return .{ .page = -2 };
                return a.store(done.box, false, done.pixels.?, done.box.w);
            }
            if (asked) {
                const left = &q.glyphs.jobs[hint - 1];
                a.own.waiting += 1;
                a.own.unseen += @intFromBool(left.asked_ns == 0);
                a.own.first_ns = @min(a.own.first_ns, left.posted_ns);
            } else a.own.gone += @intFromBool(own and hint != 0);
        };
        if (!own) return .{};
        units.note("new_glyphs");
        units.note("own");
        const use: units.ThreadUse = .now();
        const from_ns = units.clock(.MONOTONIC);
        const slot = a.render(at, id, size);
        const own_ns = units.clock(.MONOTONIC) -| from_ns;
        a.spent += own_ns;
        a.own.count += 1;
        a.own.last_ns = from_ns + own_ns;
        paint.Painter.work[2] += own_ns;
        const line = "an own glyph took {d} us, cpu {d}, {d} read: glyph {d}, size {d}, {s}";
        if (own_ns > std.time.ns_per_ms) {
            const now: units.ThreadUse = .now();
            const spent = .{ own_ns / std.time.ns_per_us, now.cpu_us -| use.cpu_us };
            log.info(line, spent ++ .{ now.read -| use.read, id, size, face.path });
        }
        if (units.meter.on) units.work.own_ns += own_ns;
        return slot;
    }

    fn tell(a: *Atlas) void {
        const o = a.own;
        a.own = .{};
        if (o.count + o.unread == 0) return;
        const us = std.time.ns_per_us;
        const line = "{d} own glyphs of a paint took {d} us, last at {d} ns: " ++
            "{d} of waiting jobs, {d} of them not looked at, {d} of running jobs, " ++
            "{d} of jobs taken back before, oldest waiting job {d} us, " ++
            "{d} not drawn before the font file is read";
        const age_us = (o.last_ns -| o.first_ns) / us;
        const jobs = .{ o.waiting, o.unseen, o.running, o.gone, age_us, o.unread };
        log.info(line, .{ o.count, a.spent / us, o.last_ns } ++ jobs);
    }

    fn render(a: *Atlas, at: usize, id: u32, size: u32) Slot {
        const face = &a.fonts.faces.items[at];
        if (face.outline) |font| {
            const library = a.fonts.library;
            const box = a.outline.raster(a.gpa, library, font, id, size, &a.pixels) orelse
                return .{ .page = -2 };
            return a.store(box, false, a.pixels.items.ptr, box.w);
        }
        const ft = (a.fonts.faceAt(at) orelse return .{ .page = -2 }).ft;
        var reduce: f32 = 1;
        if (face.scalable) {
            if (face.size != size) {
                _ = c.FT_Set_Char_Size(ft, 0, @intCast(size), 72, 72);
                face.size = size;
            }
        } else {
            const count: usize = @intCast(ft.*.num_fixed_sizes);
            if (count < 1) return .{ .page = -2 };
            if (face.size != size or face.strike < 0) {
                var best: usize = 0;
                for (1..count) |strike| {
                    const held = ft.*.available_sizes[best].y_ppem;
                    const other = ft.*.available_sizes[strike].y_ppem;
                    const closer = (held < size and other > held) or
                        (other >= size and other < held);
                    if (closer) best = strike;
                }
                if (c.FT_Select_Size(ft, @intCast(best)) != 0) return .{ .page = -2 };
                face.strike = @intCast(best);
                face.size = size;
            }
            const ppem = ft.*.available_sizes[@intCast(face.strike)].y_ppem;
            reduce = @as(f32, @floatFromInt(size)) / @as(f32, @floatFromInt(ppem));
        }
        const flags: i32 = if (face.color)
            0x110000
        else if (face.scalable)
            raster.loading(face.han)
        else
            0;
        if (c.FT_Load_Glyph(ft, id, flags) != 0) return .{ .page = -2 };
        if (c.FT_Render_Glyph(ft.*.glyph, 0) != 0) return .{ .page = -2 };
        const glyph = ft.*.glyph;
        const bitmap = glyph.*.bitmap;
        if (bitmap.width == 0 or bitmap.rows == 0 or bitmap.pitch <= 0) return .{ .page = -2 };
        const color = bitmap.pixel_mode == 7;
        var width: u16 = @intCast(bitmap.width);
        var height: u16 = @intCast(bitmap.rows);
        var left: i32 = glyph.*.bitmap_left;
        var top: i32 = glyph.*.bitmap_top;
        var row: usize = @intCast(bitmap.pitch);
        var pixels: [*]const u8 = bitmap.buffer;
        if (color) {
            const fw = @as(f32, @floatFromInt(bitmap.width)) * reduce + 0.5;
            const fh = @as(f32, @floatFromInt(bitmap.rows)) * reduce + 0.5;
            const sw: usize = @max(1, @as(usize, @intFromFloat(fw)));
            const sh: usize = @max(1, @as(usize, @intFromFloat(fh)));
            width = @intCast(sw);
            height = @intCast(sh);
            left = @intFromFloat(@round(@as(f32, @floatFromInt(left)) * reduce));
            top = @intFromFloat(@round(@as(f32, @floatFromInt(top)) * reduce));
            a.pixels.resize(a.gpa, sw * sh * 4) catch return .{ .page = -2 };
            for (0..sh) |y| {
                const y0 = y * bitmap.rows / sh;
                const y1 = @max(y0 + 1, (y + 1) * bitmap.rows / sh);
                for (0..sw) |x| {
                    const x0 = x * bitmap.width / sw;
                    const x1 = @max(x0 + 1, (x + 1) * bitmap.width / sw);
                    var sum = [4]u32{ 0, 0, 0, 0 };
                    for (y0..y1) |sy| for (x0..x1) |sx| for (0..4) |ch| {
                        sum[ch] += bitmap.buffer[sy * row + sx * 4 + ch];
                    };
                    const n: u32 = @intCast((y1 - y0) * (x1 - x0));
                    const out = a.pixels.items[(y * sw + x) * 4 ..][0..4];
                    out.* = .{
                        @intCast(sum[2] / n),
                        @intCast(sum[1] / n),
                        @intCast(sum[0] / n),
                        @intCast(sum[3] / n),
                    };
                }
            }
            pixels = a.pixels.items.ptr;
            row = sw * 4;
        } else if (bitmap.pixel_mode == 1) {
            a.pixels.resize(a.gpa, @as(usize, width) * height) catch return .{ .page = -2 };
            for (0..height) |y| for (0..width) |x| {
                const bit = bitmap.buffer[y * row + (x >> 3)] & (@as(u8, 0x80) >> @intCast(x & 7));
                a.pixels.items[y * width + x] = if (bit != 0) 255 else 0;
            };
            pixels = a.pixels.items.ptr;
            row = width;
        } else if (bitmap.pixel_mode != 2) return .{ .page = -2 };
        return a.store(.{ .left = left, .top = top, .w = width, .h = height }, color, pixels, row);
    }

    fn store(a: *Atlas, box: outlines.Box, color: bool, pixels: [*]const u8, row: usize) Slot {
        const index, const x, const y = a.place(box.w, box.h, color) orelse return .{ .page = -2 };
        const len = row * (box.h - 1) + @as(usize, box.w) * (if (color) @as(usize, 4) else 1);
        const mask = a.pages.items[index].mask;
        a.painter.maskUpdate(mask, x, y, box.w, box.h, pixels[0..len], @intCast(row));
        return .{
            .page = @intCast(index),
            .x = x,
            .y = y,
            .w = box.w,
            .h = box.h,
            .left = @intCast(box.left),
            .top = @intCast(box.top),
        };
    }

    pub fn draw(
        a: *Atlas,
        l: *Layout,
        cut: ?lines.Cut,
        origin: [2]f32,
        size: f32,
        color: Color,
        ahead: bool,
    ) void {
        const scale = a.painter.scale;
        const pin, const by = .{ a.painter.swell.at, a.painter.swell.by };
        const build = a.painter.scene.textures.builds[a.painter.scene.index];
        if (build != a.build) {
            a.tell();
            a.spent = 0;
        }
        a.build = build;
        const size26 = a.sized(size);
        const end = if (cut) |part| part.glyphs else l.glyphs.len;
        const tail = if (cut) |part| part.tail else null;
        const count = end + @intFromBool(tail != null);
        const drawn_as: u64 = if (tail != null) count else 0;
        const mark = (@as(u64, size26) << 40) ^ (drawn_as << 20);
        const stamp = a.stamp ^ mark;
        if (l.stamp != stamp or l.slots.len == 0) {
            if (l.slots.len == 0) l.slots = a.gpa.alloc(Slot, l.glyphs.len + 1) catch return;
            var open: usize = 0;
            const spare = !ahead or a.spent < glyph_budget_ns;
            for (0..3) |pass| if (pass == 0 or (open != 0 and spare)) for (0..count) |step| {
                if (step == 0) open = 0;
                const at = if (pass == 1) count - 1 - step else step;
                const g = if (at < end) &l.glyphs[at] else &tail.?;
                const held = &l.slots[at];
                if (pass != 0 and held.page != -1) continue;
                const key = keyOf(g.face, g.id, size26);
                const spot = &a.near[@intCast(key >> 54)];
                held.* = if (spot[0] == key and spot[1].page != -1) spot[1] else blk: {
                    const entry = a.slots.getOrPut(a.gpa, key) catch break :blk .{ .page = -2 };
                    if (!entry.found_existing) entry.value_ptr.* = .{};
                    const old = entry.value_ptr;
                    const made = if (old.page != -1) old.* else made: {
                        const own = pass == 1 and (!ahead or a.spent < glyph_budget_ns);
                        const drawn = a.rasterize(g.face, g.id, size26, old.x, own);
                        if (drawn.page != -1 or pass != 2 or ahead) break :made drawn;
                        break :made a.rasterize(g.face, g.id, size26, 0, true);
                    };
                    if (made.page == -1) break :blk made;
                    a.slots.getPtr(key).?.* = made;
                    spot.* = .{ key, made };
                    break :blk made;
                };
                open += @intFromBool(held.page == -1);
                if (held.page >= 0) a.pages.items[@intCast(held.page)].drawn = a.build;
            };
            const kept = a.stamp ^ mark == stamp and open == 0;
            a.torn = a.torn or !kept;
            l.stamp = if (kept) stamp else 0;
            if (!ahead) a.own.unread += @intCast(open);
            if (open != 0) a.post(l, size, true);
            if (open != 0 and !spare) return;
        }
        var home: i16 = -1;
        var mixed = false;
        for (l.slots[0..count]) |slot| {
            if (slot.page < 0) continue;
            mixed = mixed or (home != -1 and home != slot.page);
            home = slot.page;
        }
        if (home < 0) return;
        a.quads.ensureTotalCapacity(a.gpa, count) catch return;
        for (a.pages.items, 0..) |*page, index| {
            if (!page.live or (!mixed and index != home)) continue;
            a.quads.clearRetainingCapacity();
            for (l.slots[0..count], 0..) |slot, at| {
                if (slot.page != index) continue;
                const g = if (at < end) &l.glyphs[at] else &tail.?;
                const gx = @round((pin[0] + (origin[0] + g.x - pin[0]) * by[1]) * scale);
                const gy = @round((pin[1] + (origin[1] + g.y - pin[1]) * by[1]) * scale);
                const left = (gx + @as(f32, @floatFromInt(slot.left))) / scale;
                const top = (gy - @as(f32, @floatFromInt(slot.top))) / scale;
                a.quads.appendAssumeCapacity(.{
                    .dest = .{
                        .x = pin[0] + (left - pin[0]) / by[0],
                        .y = pin[1] + (top - pin[1]) / by[1],
                        .w = @as(f32, @floatFromInt(slot.w)) / scale / by[0],
                        .h = @as(f32, @floatFromInt(slot.h)) / scale / by[1],
                    },
                    .source = .{
                        .x = @floatFromInt(slot.x),
                        .y = @floatFromInt(slot.y),
                        .w = @floatFromInt(slot.w),
                        .h = @floatFromInt(slot.h),
                    },
                });
            }
            if (a.quads.items.len == 0) continue;
            page.used = true;
            page.drawn = a.build;
            a.painter.masks(page.mask, a.quads.items, color);
        }
    }
};

fn keyOf(face: u32, id: u32, size26: u32) u64 {
    const spread = ((@as(u64, face) << 48) | (@as(u64, id) << 16) | (size26 & 0xffff)) *%
        0x9E3779B97F4A7C15;
    return spread ^ (spread >> 32);
}

test "a dropped glyph page takes its slots out of the slot map" {
    var a: Atlas = .{ .gpa = std.testing.allocator, .painter = undefined, .fonts = undefined };
    defer a.slots.deinit(a.gpa);
    for (0..300) |key| try a.slots.put(a.gpa, key, .{ .page = @intCast(key % 3) });
    a.near[5] = .{ 7, .{ .page = 1 } };
    a.near[6] = .{ 8, .{ .page = 2 } };
    a.invalidate(1);
    try std.testing.expectEqual(@as(u32, 200), a.slots.count());
    var it = a.slots.valueIterator();
    while (it.next()) |slot| try std.testing.expect(slot.page != 1);
    try std.testing.expectEqual(@as(u64, 0), a.near[5][0]);
    try std.testing.expectEqual(@as(u64, 8), a.near[6][0]);
    for (300..400) |key| try a.slots.put(a.gpa, key, .{ .page = 0 });
    a.invalidate(0);
    try std.testing.expectEqual(@as(u32, 100), a.slots.count());
}

test "a full atlas keeps the glyph pages that the current frame draws" {
    var a: Atlas = .{ .gpa = std.testing.allocator, .painter = undefined, .fonts = undefined };
    defer a.pages.deinit(a.gpa);
    a.build = 9;
    for (0..max_pages) |at| try a.pages.append(a.gpa, .{ .mask = @intCast(at), .color = false });
    for (a.pages.items) |*page| page.drawn = a.build;
    try std.testing.expectEqual(@as(?usize, null), a.victim(false));
    a.pages.items[5].drawn = 8;
    a.pages.items[6].drawn = 8;
    try std.testing.expectEqual(@as(?usize, 5), a.victim(false));
    a.pages.items[6].used = false;
    try std.testing.expectEqual(@as(?usize, 6), a.victim(false));
    a.pages.items[0].used = false;
    try std.testing.expectEqual(@as(?usize, 6), a.victim(false));
    try std.testing.expectEqual(@as(?usize, null), a.victim(true));
}

test "the render thread leaves a glyph to its waiting or running job and rasters it not twice" {
    const gpa = std.testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    const chain = f.chain(&.{}, 400, "zh-CN") orelse return error.SkipZigTest;
    const index = f.covering(chain, 0x97f3, false) orelse return error.SkipZigTest;
    const face = f.faceAt(index) orelse return error.SkipZigTest;
    const font = face.outline orelse return error.SkipZigTest;
    var q: paint.decoder.Queue = .{ .gpa = gpa };
    var a: Atlas = .{ .gpa = gpa, .painter = undefined, .fonts = &f, .jobs = &q };
    const hint = q.glyphs.post(gpa, face.job(1, 26 * 64).?).?;
    try std.testing.expectEqual(@as(i16, -1), a.rasterize(index, 1, 26 * 64, hint, false).page);
    try std.testing.expect(q.glyphs.holds(hint, font, 1, 26 * 64));
    q.glyphs.states[hint - 1].store(raster.running, .release);
    for ([_]bool{ false, true }) |own| {
        try std.testing.expectEqual(@as(i16, -1), a.rasterize(index, 1, 26 * 64, hint, own).page);
        try std.testing.expectEqual(raster.running, q.glyphs.states[hint - 1].load(.acquire));
    }
    try std.testing.expect(q.glyphs.holds(hint, font, 1, 26 * 64));
    q.glyphs.states[hint - 1].store(raster.free, .release);
    try std.testing.expectEqual(@as(i16, -1), a.rasterize(index, 2, 26 * 64, 0, false).page);
    try std.testing.expectEqual(@as(usize, 0), a.pixels.items.len);
    q.glyphs.close(gpa);
}

test "a draw takes each glyph and the dots of a cut text from its job, also after a rest" {
    const testing = std.testing;
    const gpa = testing.allocator;
    const loop = @import("loop");
    const fixtures = @import("../fixtures.zig");
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const sheet = try fixtures.canvas(heap.allocator(), .{ .width = 1, .height = 1, .scale = 1 });
    var painter: paint.Painter = .{
        .gpa = gpa,
        .canvas = sheet,
        .scene = sheet.scene(0),
        .arena = .init(gpa),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    const waker = try loop.Waker.create(gpa);
    defer waker.release();
    const was = units.meter.on;
    defer units.meter.on = was;
    units.meter.on = true;
    var looks: [5][]const u8 = undefined;
    for ([_]bool{ false, true }) |helped| {
        const t = try @import("layout.zig").Text.open(gpa, &painter);
        defer t.close();
        var q: paint.decoder.Queue = .{ .gpa = gpa, .data = loop.WakerRef.from(waker) };
        if (helped) t.atlas.jobs = &q;
        for ([_][]const u8{ "B", "l", "u", "e", "Blue" }, &looks, 0..) |letter, *look, at| {
            const style: @import("text.zig").Style = .{ .wrap = at % 2 == 1 };
            const room: units.Rect = .{ .w = 500, .h = 40 };
            const wide = t.measure(letter, 500, &style)[0];
            if (wide == 0) return error.SkipZigTest;
            t.trim(false);
            t.foreseen = t.turn;
            t.postAs(0, letter, room, &style);
            const held = t.layouts.count();
            _ = q.glyphs.serve(gpa, null, &q);
            _ = units.takeWork();
            t.draw(letter, .{ .w = if (at == 4) wide - 1 else 500, .h = 40 }, &style);
            try testing.expectEqual(held, t.layouts.count());
            const work = units.takeWork();
            const own: u64 = @intFromBool(!helped);
            try testing.expectEqual([2]u64{ 1, own }, [2]u64{ work.new_glyphs, work.own });
            const made = sheet.atlas.textures.uploads.getLast().bytes;
            if (helped) try testing.expectEqualSlices(u8, look.*, made);
            if (!helped) look.* = try heap.allocator().dupe(u8, made);
        }
    }
}
