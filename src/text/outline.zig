// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("text_c");

const Allocator = std.mem.Allocator;
const log = std.log.scoped(.text);

const side = 1024;
const on: u8 = 1;
const cubic: u8 = 2;

pub const Box = struct { left: i32, top: i32, w: u16, h: u16 };

pub const Outline = struct {
    points: std.ArrayList(c.FT_Vector) = .empty,
    tags: std.ArrayList(u8) = .empty,
    ends: std.ArrayList(c_ushort) = .empty,
    funcs: ?*c.hb_draw_funcs_t = null,

    pub fn deinit(o: *Outline, gpa: Allocator) void {
        o.points.deinit(gpa);
        o.tags.deinit(gpa);
        o.ends.deinit(gpa);
        c.hb_draw_funcs_destroy(o.funcs);
        o.* = .{};
    }

    pub fn raster(
        o: *Outline,
        gpa: Allocator,
        library: c.FT_Library,
        font: *c.hb_font_t,
        id: u32,
        size: u32,
        pixels: *std.ArrayList(u8),
    ) ?Box {
        if (o.funcs == null) {
            const made = c.hb_draw_funcs_create() orelse return null;
            c.hb_draw_funcs_set_move_to_func(made, &moveTo, null, null);
            c.hb_draw_funcs_set_line_to_func(made, &lineTo, null, null);
            c.hb_draw_funcs_set_cubic_to_func(made, &cubicTo, null, null);
            c.hb_draw_funcs_set_close_path_func(made, &closePath, null, null);
            c.hb_draw_funcs_make_immutable(made);
            o.funcs = made;
        }
        o.points.clearRetainingCapacity();
        o.tags.clearRetainingCapacity();
        o.ends.clearRetainingCapacity();
        const upem = c.hb_face_get_upem(c.hb_font_get_face(font));
        const scale = c.FT_DivFix(@intCast(@max(size, 64)), @intCast(upem));
        var pen: Pen = .{ .gpa = gpa, .out = o, .scale = scale };
        if (c.hb_font_draw_glyph_or_fail(font, id, o.funcs, &pen) == 0) return null;
        if (pen.failed or o.ends.items.len == 0) return null;
        var path: c.FT_Outline = .{
            .n_contours = @intCast(o.ends.items.len),
            .n_points = @intCast(o.points.items.len),
            .points = o.points.items.ptr,
            .tags = o.tags.items.ptr,
            .contours = o.ends.items.ptr,
        };
        var box: c.FT_BBox = .{};
        c.FT_Outline_Get_CBox(&path, &box);
        const left = box.xMin >> 6;
        const bottom = box.yMin >> 6;
        const w = ((box.xMax + 63) >> 6) - left;
        const h = ((box.yMax + 63) >> 6) - bottom;
        if (w < 1 or h < 1 or w >= side or h >= side) return null;
        c.FT_Outline_Translate(&path, -left * 64, -bottom * 64);
        pixels.ensureTotalCapacityPrecise(gpa, @intCast(w * h)) catch |err| {
            log.warn("a glyph is not drawn: {t}", .{err});
            return null;
        };
        pixels.items.len = @intCast(w * h);
        @memset(pixels.items, 0);
        const target: c.FT_Bitmap = .{
            .rows = @intCast(h),
            .width = @intCast(w),
            .pitch = @intCast(w),
            .buffer = pixels.items.ptr,
            .num_grays = 256,
            .pixel_mode = 2,
        };
        if (c.FT_Outline_Get_Bitmap(library, &path, &target) != 0) return null;
        const top: i32 = @intCast(bottom + h);
        return .{ .left = @intCast(left), .top = top, .w = @intCast(w), .h = @intCast(h) };
    }
};

const Pen = struct {
    gpa: Allocator,
    out: *Outline,
    scale: i64,
    begin: usize = 0,
    failed: bool = false,

    fn add(p: *Pen, x: f32, y: f32, tag: u8) void {
        const point: c.FT_Vector = .{ .x = place(x, p.scale), .y = place(y, p.scale) };
        p.out.points.append(p.gpa, point) catch p.fail();
        p.out.tags.append(p.gpa, tag) catch p.fail();
    }

    fn close(p: *Pen) void {
        const o = p.out;
        if (p.failed or o.points.items.len <= p.begin) return;
        const first = o.points.items[p.begin];
        const last = o.points.getLast();
        if (o.tags.getLast() == on and first.x == last.x and first.y == last.y) {
            _ = o.points.pop();
            _ = o.tags.pop();
        }
        const count = o.points.items.len;
        if (count < p.begin + 2) {
            o.points.shrinkRetainingCapacity(p.begin);
            o.tags.shrinkRetainingCapacity(p.begin);
            return;
        }
        const end = std.math.cast(c_ushort, count) orelse return p.fail();
        o.ends.append(p.gpa, end - 1) catch p.fail();
    }

    fn fail(p: *Pen) void {
        p.failed = true;
    }
};

fn mulFix(a: i64, b: i64) i64 {
    const product = a * b;
    return (product + 0x8000 + (product >> 63)) >> 16;
}

fn place(value: f32, scale: i64) c_long {
    const units: i64 = @intFromFloat(@round(std.math.clamp(value, -32000, 32000) * 65536));
    return @intCast(mulFix(mulFix(units, 0x400) >> 10, scale));
}

const Funcs = ?*c.hb_draw_funcs_t;
const State = [*c]c.hb_draw_state_t;
const Any = ?*anyopaque;

fn penOf(data: Any) *Pen {
    return @ptrCast(@alignCast(data.?));
}

fn moveTo(_: Funcs, data: Any, _: State, x: f32, y: f32, _: Any) callconv(.c) void {
    const p = penOf(data);
    p.begin = p.out.points.items.len;
    p.add(x, y, on);
}

fn lineTo(_: Funcs, data: Any, _: State, x: f32, y: f32, _: Any) callconv(.c) void {
    penOf(data).add(x, y, on);
}

fn cubicTo(
    _: Funcs,
    data: Any,
    _: State,
    ax: f32,
    ay: f32,
    bx: f32,
    by: f32,
    x: f32,
    y: f32,
    _: Any,
) callconv(.c) void {
    const p = penOf(data);
    p.add(ax, ay, cubic);
    p.add(bx, by, cubic);
    p.add(x, y, on);
}

fn closePath(_: Funcs, data: Any, _: State, _: Any) callconv(.c) void {
    penOf(data).close();
}

test "a CJK outline from HarfBuzz gives the box and the coverage of FreeType" {
    const Fonts = @import("fonts.zig").Fonts;
    const expect = std.testing.expect;
    const gpa = std.testing.allocator;
    var f = try Fonts.init(gpa);
    defer f.deinit();
    var o: Outline = .{};
    defer o.deinit(gpa);
    var pixels: std.ArrayList(u8) = .empty;
    defer pixels.deinit(gpa);
    const sizes = [_]f32{ 10, 11, 12, 13, 16, 20, 24, 30 };
    const scales = [_]f32{ 1, 1.5, 2 };
    const weights = [_]u16{ 400, 500, 700 };
    var drawn: usize = 0;
    var changed: usize = 0;
    var largest: u32 = 0;
    errdefer std.debug.print("{d} glyphs, {d} pixels differ, largest difference {d} of 255\n", .{
        drawn, changed, largest,
    });
    for (weights) |weight| {
        const chain = f.chain(&.{}, weight, "zh-CN") orelse return error.SkipZigTest;
        const index = f.covering(chain, 0x97f3, false) orelse return error.SkipZigTest;
        const held = f.faceAt(index) orelse return error.SkipZigTest;
        const font = held.outline orelse return error.SkipZigTest;
        try expect(held.ft == null);
        var ft: c.FT_Face = null;
        const length: c.FT_Long = @intCast(held.data.len);
        const made = c.FT_New_Memory_Face(f.library, held.data.ptr, length, held.index, &ft);
        try expect(made == 0);
        defer _ = c.FT_Done_Face(ft);
        for (sizes) |size| for (scales) |scale| {
            const size26: u32 = @intFromFloat(size * scale * 64 + 0.5);
            try expect(c.FT_Set_Char_Size(ft, 0, @intCast(size26), 72, 72) == 0);
            for (0..300) |step| {
                const scalar = if (step < 60) 0x3041 + step else 0x4e00 + (step - 60) * 83;
                const id = c.FT_Get_Char_Index(ft, @intCast(scalar));
                if (id == 0) continue;
                try expect(c.FT_Load_Glyph(ft, id, 0x1000A) == 0);
                try expect(c.FT_Render_Glyph(ft.*.glyph, 0) == 0);
                const glyph = ft.*.glyph;
                const bitmap = glyph.*.bitmap;
                const advance = c.hb_font_get_glyph_h_advance(font, id);
                const wide = mulFix(advance, ft.*.size.*.metrics.x_scale);
                try std.testing.expectEqual(@as(i64, glyph.*.metrics.horiAdvance), wide);
                const box = o.raster(gpa, f.library, font, id, size26, &pixels);
                try expect((box == null) == (bitmap.width == 0 or bitmap.rows == 0));
                const got = box orelse continue;
                try std.testing.expectEqual(Box{
                    .left = glyph.*.bitmap_left,
                    .top = glyph.*.bitmap_top,
                    .w = @intCast(bitmap.width),
                    .h = @intCast(bitmap.rows),
                }, got);
                const row: usize = @intCast(bitmap.pitch);
                for (0..got.h) |y| {
                    const old = bitmap.buffer[y * row ..][0..got.w];
                    const new = pixels.items[y * got.w ..][0..got.w];
                    for (old, new) |a, b| {
                        const away: u32 = if (a > b) a - b else b - a;
                        changed += @intFromBool(away != 0);
                        largest = @max(largest, away);
                    }
                }
                drawn += 1;
            }
        };
    }
    try expect(drawn >= 200 * weights.len * sizes.len * scales.len);
    try expect(largest <= 2);
}
