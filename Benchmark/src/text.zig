// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("c");
const kit = @import("zui_kit");
const zui = kit.zui;

pub const Weight = enum(u8) { regular = 0, semibold = 1, bold = 2 };
pub const Align = enum(u8) { start, center, end };

const GlyphKey = struct { slot: u8, px: u16, glyph_id: u32 };

const GlyphEntry = struct {
    page: u32,
    sx: u16,
    sy: u16,
    w: u16,
    h: u16,
    left: i16,
    top: i16,
};

const CachedRun = struct {
    width: f32,
    asc_plus_desc: f32,
    start: u32,
    len: u32,
    page: u32,
    single_page: bool,
};

pub const WrapSpan = struct { start: u16, end: u16 };
const CachedWrap = struct { start: u32, len: u16 };
const L1_SIZE: usize = 8192;
const L1_MASK: usize = L1_SIZE - 1;
const WRAP_L1_SIZE: usize = 4096;
const WRAP_L1_MASK: usize = WRAP_L1_SIZE - 1;
const GROUP_SLOTS: usize = 7;

const FontSlot = struct {
    face: c.FT_Face = null,
    hb: ?*c.hb_font_t = null,
    active_px: u16 = 0,
    asc_plus_desc: f32 = 10.0,
};

const patterns = [_][:0]const u8{
    "sans-serif:weight=regular",
    "sans-serif:weight=semibold",
    "sans-serif:weight=bold",
};

const MAX_RUNS: usize = 65536;
const MAX_GLYPHS: usize = 524288;

pub const TextEngine = struct {
    gpa: std.mem.Allocator,
    ft: c.FT_Library = null,
    slots: [patterns.len]FontSlot = @splat(.{}),
    hb_buf: ?*c.hb_buffer_t = null,
    scale: f32 = 1.0,
    pages: std.ArrayList(u32) = .empty,
    cur_page: ?u32 = null,
    shelf_x: u32 = 1,
    shelf_y: u32 = 1,
    shelf_h: u32 = 0,
    cache: std.AutoHashMapUnmanaged(GlyphKey, GlyphEntry) = .empty,
    runs: std.AutoHashMapUnmanaged(u64, CachedRun) = .empty,
    l1_keys: [L1_SIZE]u64 = @splat(0),
    l1_vals: [L1_SIZE]CachedRun = undefined,
    run_quads: std.ArrayList(zui.Quad) = .empty,
    run_pages: std.ArrayList(u32) = .empty,
    wraps: std.AutoHashMapUnmanaged(u64, CachedWrap) = .empty,
    wrap_l1_keys: [WRAP_L1_SIZE]u64 = @splat(0),
    wrap_l1_vals: [WRAP_L1_SIZE]CachedWrap = undefined,
    wrap_spans: std.ArrayList(WrapSpan) = .empty,
    quads: std.ArrayList(zui.Quad) = .empty,
    batching: bool = false,
    batch_page: ?u32 = null,
    batch_color: zui.Color = .{ 0, 0, 0, 1 },
    group_quads: [GROUP_SLOTS]std.ArrayList(zui.Quad) = @splat(.empty),
    group_pages: [GROUP_SLOTS]?u32 = @splat(null),
    group_colors: [GROUP_SLOTS]zui.Color = @splat(.{ 0, 0, 0, 1 }),
    group_count: usize = 0,

    pub fn init(gpa: std.mem.Allocator) !TextEngine {
        var self: TextEngine = .{ .gpa = gpa };
        if (c.FT_Init_FreeType(&self.ft) != 0) return error.FreeTypeInit;
        self.hb_buf = c.hb_buffer_create();
        _ = c.FcInit();
        self.loadFonts();
        return self;
    }

    pub fn deinit(self: *TextEngine) void {
        self.pages.deinit(self.gpa);
        self.cache.deinit(self.gpa);
        self.runs.deinit(self.gpa);
        self.run_quads.deinit(self.gpa);
        self.run_pages.deinit(self.gpa);
        self.wraps.deinit(self.gpa);
        self.wrap_spans.deinit(self.gpa);
        self.quads.deinit(self.gpa);
        for (&self.group_quads) |*gq| gq.deinit(self.gpa);
        for (&self.slots) |*s| {
            if (s.hb) |hb| c.hb_font_destroy(hb);
            if (s.face != null) _ = c.FT_Done_Face(s.face);
        }
        if (self.hb_buf) |b| c.hb_buffer_destroy(b);
        if (self.ft != null) _ = c.FT_Done_FreeType(self.ft);
    }

    pub fn beginFrame(self: *TextEngine) void {
        if (self.runs.count() > MAX_RUNS or self.run_quads.items.len > MAX_GLYPHS) {
            self.runs.clearRetainingCapacity();
            self.l1_keys = @splat(0);
            self.run_quads.clearRetainingCapacity();
            self.run_pages.clearRetainingCapacity();
            self.wraps.clearRetainingCapacity();
            self.wrap_l1_keys = @splat(0);
            self.wrap_spans.clearRetainingCapacity();
        }
    }

    fn loadFonts(self: *TextEngine) void {
        var path_buf: [512]u8 = undefined;
        for (patterns, 0..) |pat_str, idx| {
            const m = matchFont(&path_buf, pat_str) orelse
                matchFont(&path_buf, "sans-serif") orelse continue;
            var face: c.FT_Face = null;
            if (c.FT_New_Face(self.ft, m.path.ptr, @intCast(m.index), &face) != 0 or face == null) {
                continue;
            }
            self.slots[idx].face = face;
            self.slots[idx].hb = c.hb_ft_font_create_referenced(face);
        }
        c.FcFini();
    }

    fn activate(self: *TextEngine, slot_idx: u8, px: u16) bool {
        var s = &self.slots[slot_idx];
        if (s.face == null or s.hb == null) return false;
        if (s.active_px == px) return true;
        if (c.FT_Set_Pixel_Sizes(s.face, 0, px) != 0) return false;
        c.hb_ft_font_changed(s.hb.?);
        s.active_px = px;
        const m = s.face.*.size.*.metrics;
        const asc: f32 = @as(f32, @floatFromInt(m.ascender)) / 64.0 / self.scale;
        const desc: f32 = @as(f32, @floatFromInt(m.descender)) / 64.0 / self.scale;
        s.asc_plus_desc = asc + desc;
        return true;
    }

    fn slotFor(self: *const TextEngine, weight: Weight) u8 {
        const idx: u8 = @backingInt(weight);
        if (self.slots[idx].face != null) return idx;
        return 0;
    }

    fn runKey(text: []const u8, px: u16, weight: Weight) u64 {
        const k = std.hash.Wyhash.hash((@as(u64, px) << 8) | @backingInt(weight), text);
        return if (k == 0) 1 else k;
    }

    fn getOrShapeRun(
        self: *TextEngine,
        atlas: *zui.Atlas,
        text: []const u8,
        px: u16,
        weight: Weight,
    ) CachedRun {
        const key = runKey(text, px, weight);
        const slot_i: usize = @intCast(key & L1_MASK);
        if (self.l1_keys[slot_i] == key) return self.l1_vals[slot_i];
        if (self.runs.get(key)) |hit| {
            self.l1_keys[slot_i] = key;
            self.l1_vals[slot_i] = hit;
            return hit;
        }
        const slot = self.slotFor(weight);
        const start: u32 = @intCast(self.run_quads.items.len);
        var pen_x: f32 = 0.0;
        var asc_desc: f32 = @as(f32, @floatFromInt(px)) * 0.72 / self.scale;
        var first_page: ?u32 = null;
        var single_page = true;
        if (text.len > 0 and self.activate(slot, px)) {
            asc_desc = self.slots[slot].asc_plus_desc;
            if (self.hb_buf) |buf| {
                c.hb_buffer_clear_contents(buf);
                c.hb_buffer_add_utf8(buf, text.ptr, @intCast(text.len), 0, @intCast(text.len));
                c.hb_buffer_guess_segment_properties(buf);
                c.hb_shape(self.slots[slot].hb.?, buf, null, 0);
                var len: c_uint = 0;
                const infos = c.hb_buffer_get_glyph_infos(buf, &len);
                const pos = c.hb_buffer_get_glyph_positions(buf, &len);
                const inv_s = 1.0 / self.scale;
                for (0..len) |i| {
                    const gid = infos[i].codepoint;
                    const adv = @as(f32, @floatFromInt(pos[i].x_advance)) / 64.0 * inv_s;
                    if (self.rasterGlyph(atlas, slot, px, gid)) |g| {
                        if (g.w > 0 and g.h > 0) {
                            const ox = @as(f32, @floatFromInt(pos[i].x_offset)) / 64.0 * inv_s;
                            const oy = @as(f32, @floatFromInt(pos[i].y_offset)) / 64.0 * inv_s;
                            if (first_page == null) {
                                first_page = g.page;
                            } else if (first_page.? != g.page) {
                                single_page = false;
                            }
                            const raw_x = pen_x + ox + @as(f32, @floatFromInt(g.left)) * inv_s;
                            const raw_y = -oy - @as(f32, @floatFromInt(g.top)) * inv_s;
                            self.run_quads.append(self.gpa, .{
                                .dest = .{
                                    .x = if (self.scale == 1.0) @round(raw_x) else raw_x,
                                    .y = if (self.scale == 1.0) @round(raw_y) else raw_y,
                                    .w = @as(f32, @floatFromInt(g.w)) * inv_s,
                                    .h = @as(f32, @floatFromInt(g.h)) * inv_s,
                                },
                                .source = .{
                                    .x = @floatFromInt(g.sx),
                                    .y = @floatFromInt(g.sy),
                                    .w = @floatFromInt(g.w),
                                    .h = @floatFromInt(g.h),
                                },
                            }) catch {};
                            self.run_pages.append(self.gpa, g.page) catch {};
                        }
                    }
                    pen_x += adv;
                }
            }
        }
        const run: CachedRun = .{
            .width = pen_x,
            .asc_plus_desc = asc_desc,
            .start = start,
            .len = @as(u32, @intCast(self.run_quads.items.len)) - start,
            .page = first_page orelse 0,
            .single_page = single_page,
        };
        self.runs.put(self.gpa, key, run) catch {};
        self.l1_keys[slot_i] = key;
        self.l1_vals[slot_i] = run;
        return run;
    }

    pub fn measure(
        self: *TextEngine,
        atlas: *zui.Atlas,
        text: []const u8,
        size_lp: f32,
        weight: Weight,
    ) f32 {
        if (text.len == 0) return 0.0;
        const px: u16 = @max(6, @as(u16, @intFromFloat(@round(size_lp * self.scale))));
        return self.getOrShapeRun(atlas, text, px, weight).width;
    }

    pub fn wrapSpans(
        self: *TextEngine,
        atlas: *zui.Atlas,
        text: []const u8,
        max_w: f32,
        size_lp: f32,
        weight: Weight,
    ) []const WrapSpan {
        if (text.len == 0) return &.{};
        const px: u16 = @max(6, @as(u16, @intFromFloat(@round(size_lp * self.scale))));
        const wb: u32 = @bitCast(max_w);
        const raw_k = runKey(text, px, weight) ^ (@as(u64, wb) *% 0x9e3779b97f4a7c15);
        const wkey = if (raw_k == 0) 1 else raw_k;
        const wslot: usize = @intCast(wkey & WRAP_L1_MASK);
        if (self.wrap_l1_keys[wslot] == wkey) {
            const hit = self.wrap_l1_vals[wslot];
            return self.wrap_spans.items[hit.start .. hit.start + hit.len];
        }
        if (self.wraps.get(wkey)) |hit| {
            self.wrap_l1_keys[wslot] = wkey;
            self.wrap_l1_vals[wslot] = hit;
            return self.wrap_spans.items[hit.start .. hit.start + hit.len];
        }
        const span_start: u32 = @intCast(self.wrap_spans.items.len);
        const space_w = self.measure(atlas, " ", size_lp, weight);
        var line_start: usize = 0;
        var line_end: usize = 0;
        var line_w: f32 = 0.0;
        var pos: usize = 0;
        while (pos < text.len) {
            while (pos < text.len and text[pos] == ' ') : (pos += 1) {}
            if (pos >= text.len) break;
            const w_start = pos;
            while (pos < text.len and text[pos] != ' ') : (pos += 1) {}
            const w_end = pos;
            const ww = self.measure(atlas, text[w_start..w_end], size_lp, weight);
            if (line_end == line_start) {
                line_start = w_start;
                line_end = w_end;
                line_w = ww;
            } else if (line_w + space_w + ww <= max_w) {
                line_end = w_end;
                line_w += space_w + ww;
            } else {
                self.wrap_spans.append(self.gpa, .{
                    .start = @intCast(line_start),
                    .end = @intCast(line_end),
                }) catch {};
                line_start = w_start;
                line_end = w_end;
                line_w = ww;
            }
        }
        if (line_end > line_start) {
            self.wrap_spans.append(self.gpa, .{
                .start = @intCast(line_start),
                .end = @intCast(line_end),
            }) catch {};
        }
        const len: u16 = @intCast(self.wrap_spans.items.len - span_start);
        const cw: CachedWrap = .{ .start = span_start, .len = len };
        if (text.len <= std.math.maxInt(u16)) {
            self.wraps.put(self.gpa, wkey, cw) catch {};
            self.wrap_l1_keys[wslot] = wkey;
            self.wrap_l1_vals[wslot] = cw;
        }
        return self.wrap_spans.items[span_start .. span_start + len];
    }

    pub fn wrapLines(
        self: *TextEngine,
        atlas: *zui.Atlas,
        text: []const u8,
        max_w: f32,
        size_lp: f32,
        weight: Weight,
        out: *std.ArrayList([]const u8),
    ) void {
        out.clearRetainingCapacity();
        const spans = self.wrapSpans(atlas, text, max_w, size_lp, weight);
        out.ensureUnusedCapacity(self.gpa, spans.len) catch {};
        for (spans) |sp| out.appendAssumeCapacity(text[sp.start..sp.end]);
    }

    pub fn beginGroup(self: *TextEngine, colors: []const zui.Color) void {
        const n = @min(colors.len, GROUP_SLOTS);
        self.group_count = n;
        for (0..n) |i| {
            self.group_colors[i] = colors[i];
            self.group_pages[i] = null;
            self.group_quads[i].clearRetainingCapacity();
        }
    }

    fn flushSlot(self: *TextEngine, scene: *zui.Scene, slot_idx: usize) void {
        if (self.group_pages[slot_idx]) |pg| {
            if (self.group_quads[slot_idx].items.len > 0) {
                scene.item(0, .{ .glyphs = .{
                    .page = pg,
                    .quads = self.group_quads[slot_idx].items,
                    .color = self.group_colors[slot_idx],
                } });
            }
        }
        self.group_quads[slot_idx].clearRetainingCapacity();
        self.group_pages[slot_idx] = null;
    }

    pub fn endGroup(self: *TextEngine, scene: *zui.Scene) void {
        for (0..self.group_count) |i| self.flushSlot(scene, i);
        self.group_count = 0;
    }

    pub fn drawSlot(
        self: *TextEngine,
        slot_idx: usize,
        atlas: *zui.Atlas,
        scene: *zui.Scene,
        rect: zui.Rect,
        text: []const u8,
        size_lp: f32,
        weight: Weight,
        alignment: Align,
    ) f32 {
        if (text.len == 0 or rect.w <= 0.5) return 0.0;
        const px: u16 = @max(6, @as(u16, @intFromFloat(@round(size_lp * self.scale))));
        const run = self.getOrShapeRun(atlas, text, px, weight);
        if (run.len == 0 or run.start + run.len > self.run_quads.items.len) return run.width;
        const start_x: f32 = switch (alignment) {
            .start => rect.x,
            .center => rect.x + (rect.w - run.width) * 0.5,
            .end => rect.x + rect.w - run.width,
        };
        const baseline_y = rect.y + (rect.h + run.asc_plus_desc) * 0.5;
        const src = self.run_quads.items[run.start .. run.start + run.len];
        const gq = &self.group_quads[slot_idx];
        if (run.single_page) {
            if (self.group_pages[slot_idx] != null and self.group_pages[slot_idx].? != run.page) {
                self.flushSlot(scene, slot_idx);
            }
            self.group_pages[slot_idx] = run.page;
            const dst = gq.addManyAsSlice(self.gpa, src.len) catch return run.width;
            if (self.scale == 1.0) {
                const ox = @round(start_x);
                const oy = @round(baseline_y);
                for (src, dst) |q, *out_q| {
                    out_q.* = .{
                        .dest = .{
                            .x = q.dest.x + ox,
                            .y = q.dest.y + oy,
                            .w = q.dest.w,
                            .h = q.dest.h,
                        },
                        .source = q.source,
                    };
                }
            } else {
                const inv_s = 1.0 / self.scale;
                for (src, dst) |q, *out_q| {
                    out_q.* = .{
                        .dest = .{
                            .x = @round((start_x + q.dest.x) * self.scale) * inv_s,
                            .y = @round((baseline_y + q.dest.y) * self.scale) * inv_s,
                            .w = q.dest.w,
                            .h = q.dest.h,
                        },
                        .source = q.source,
                    };
                }
            }
            return run.width;
        }
        const pages = self.run_pages.items[run.start .. run.start + run.len];
        const inv_s = 1.0 / self.scale;
        for (src, pages) |q, pg| {
            if (self.group_pages[slot_idx] != null and self.group_pages[slot_idx].? != pg) {
                self.flushSlot(scene, slot_idx);
            }
            self.group_pages[slot_idx] = pg;
            gq.append(self.gpa, .{
                .dest = .{
                    .x = @round((start_x + q.dest.x) * self.scale) * inv_s,
                    .y = @round((baseline_y + q.dest.y) * self.scale) * inv_s,
                    .w = q.dest.w,
                    .h = q.dest.h,
                },
                .source = q.source,
            }) catch {};
        }
        return run.width;
    }

    pub fn beginColor(self: *TextEngine, color: zui.Color) void {
        self.batching = true;
        self.batch_page = null;
        self.batch_color = color;
        self.quads.clearRetainingCapacity();
    }

    pub fn endColor(self: *TextEngine, scene: *zui.Scene) void {
        if (self.batch_page) |pg| {
            if (self.quads.items.len > 0) {
                scene.item(0, .{ .glyphs = .{
                    .page = pg,
                    .quads = self.quads.items,
                    .color = self.batch_color,
                } });
            }
        }
        self.quads.clearRetainingCapacity();
        self.batch_page = null;
        self.batching = false;
    }

    fn flushBatch(self: *TextEngine, scene: *zui.Scene, color: zui.Color) void {
        if (self.batch_page) |pg| {
            if (self.quads.items.len > 0) {
                scene.item(0, .{ .glyphs = .{
                    .page = pg,
                    .quads = self.quads.items,
                    .color = color,
                } });
            }
        }
        self.quads.clearRetainingCapacity();
        self.batch_page = null;
    }

    pub fn draw(
        self: *TextEngine,
        atlas: *zui.Atlas,
        scene: *zui.Scene,
        rect: zui.Rect,
        text: []const u8,
        size_lp: f32,
        weight: Weight,
        alignment: Align,
        color: zui.Color,
    ) void {
        _ = self.drawWidth(atlas, scene, rect, text, size_lp, weight, alignment, color);
    }

    pub fn drawWidth(
        self: *TextEngine,
        atlas: *zui.Atlas,
        scene: *zui.Scene,
        rect: zui.Rect,
        text: []const u8,
        size_lp: f32,
        weight: Weight,
        alignment: Align,
        color: zui.Color,
    ) f32 {
        if (text.len == 0 or rect.w <= 0.5) return 0.0;
        const px: u16 = @max(6, @as(u16, @intFromFloat(@round(size_lp * self.scale))));
        const run = self.getOrShapeRun(atlas, text, px, weight);
        if (run.len == 0 or run.start + run.len > self.run_quads.items.len) return run.width;
        const start_x: f32 = switch (alignment) {
            .start => rect.x,
            .center => rect.x + (rect.w - run.width) * 0.5,
            .end => rect.x + rect.w - run.width,
        };
        const baseline_y = rect.y + (rect.h + run.asc_plus_desc) * 0.5;
        const src = self.run_quads.items[run.start .. run.start + run.len];
        const use_color = if (self.batching) self.batch_color else color;
        if (!self.batching) {
            self.quads.clearRetainingCapacity();
            self.batch_page = null;
        }
        if (run.single_page) {
            if (self.batch_page != null and self.batch_page.? != run.page) {
                self.flushBatch(scene, use_color);
            }
            self.batch_page = run.page;
            const dst = self.quads.addManyAsSlice(self.gpa, src.len) catch return run.width;
            if (self.scale == 1.0) {
                const ox = @round(start_x);
                const oy = @round(baseline_y);
                for (src, dst) |q, *out_q| {
                    out_q.* = .{
                        .dest = .{
                            .x = q.dest.x + ox,
                            .y = q.dest.y + oy,
                            .w = q.dest.w,
                            .h = q.dest.h,
                        },
                        .source = q.source,
                    };
                }
            } else {
                const inv_s = 1.0 / self.scale;
                for (src, dst) |q, *out_q| {
                    out_q.* = .{
                        .dest = .{
                            .x = @round((start_x + q.dest.x) * self.scale) * inv_s,
                            .y = @round((baseline_y + q.dest.y) * self.scale) * inv_s,
                            .w = q.dest.w,
                            .h = q.dest.h,
                        },
                        .source = q.source,
                    };
                }
            }
            if (!self.batching) self.flushBatch(scene, use_color);
            return run.width;
        }
        const pages = self.run_pages.items[run.start .. run.start + run.len];
        const inv_s = 1.0 / self.scale;
        for (src, pages) |q, pg| {
            if (self.batch_page != null and self.batch_page.? != pg) {
                self.flushBatch(scene, use_color);
            }
            self.batch_page = pg;
            self.quads.append(self.gpa, .{
                .dest = .{
                    .x = @round((start_x + q.dest.x) * self.scale) * inv_s,
                    .y = @round((baseline_y + q.dest.y) * self.scale) * inv_s,
                    .w = q.dest.w,
                    .h = q.dest.h,
                },
                .source = q.source,
            }) catch {};
        }
        if (!self.batching) self.flushBatch(scene, use_color);
        return run.width;
    }

    fn allocPage(self: *TextEngine, atlas: *zui.Atlas) ?u32 {
        const p = atlas.glyphPage(false) orelse return null;
        self.pages.append(self.gpa, p) catch {};
        self.cur_page = p;
        self.shelf_x = 1;
        self.shelf_y = 1;
        self.shelf_h = 0;
        return p;
    }

    fn rasterGlyph(self: *TextEngine, atlas: *zui.Atlas, slot: u8, px: u16, gid: u32) ?GlyphEntry {
        const key: GlyphKey = .{ .slot = slot, .px = px, .glyph_id = gid };
        if (self.cache.get(key)) |hit| return hit;
        const face = self.slots[slot].face orelse return null;
        if (c.FT_Load_Glyph(face, gid, c.FT_LOAD_RENDER | c.FT_LOAD_TARGET_LIGHT) != 0) {
            return null;
        }
        const g = face.*.glyph;
        const bm = g.*.bitmap;
        const bw: u32 = bm.width;
        const bh: u32 = bm.rows;
        if (bw == 0 or bh == 0 or bm.buffer == null) {
            const empty: GlyphEntry = .{
                .page = self.cur_page orelse 0,
                .sx = 0,
                .sy = 0,
                .w = 0,
                .h = 0,
                .left = 0,
                .top = 0,
            };
            self.cache.put(self.gpa, key, empty) catch {};
            return empty;
        }
        var pg_id = self.cur_page orelse (self.allocPage(atlas) orelse return null);
        if (self.shelf_x + bw + 1 >= zui.glyph_side) {
            self.shelf_x = 1;
            self.shelf_y += self.shelf_h + 1;
            self.shelf_h = 0;
        }
        if (self.shelf_y + bh + 1 >= zui.glyph_side) {
            pg_id = self.allocPage(atlas) orelse return null;
        }
        const sx = self.shelf_x;
        const sy = self.shelf_y;
        const pitch: u32 = @intCast(@abs(bm.pitch));
        const slice = bm.buffer[0 .. pitch * bh];
        atlas.glyphUpdate(pg_id, sx, sy, bw, bh, slice, pitch);
        self.shelf_x += bw + 1;
        if (bh > self.shelf_h) self.shelf_h = bh;
        const entry: GlyphEntry = .{
            .page = pg_id,
            .sx = @intCast(sx),
            .sy = @intCast(sy),
            .w = @intCast(bw),
            .h = @intCast(bh),
            .left = @intCast(g.*.bitmap_left),
            .top = @intCast(g.*.bitmap_top),
        };
        self.cache.put(self.gpa, key, entry) catch {};
        return entry;
    }
};

const FontMatch = struct { path: [:0]const u8, index: c_int };

fn matchFont(buf: *[512]u8, pat_str: [:0]const u8) ?FontMatch {
    const pat = c.FcNameParse(pat_str.ptr) orelse return null;
    defer c.FcPatternDestroy(pat);
    _ = c.FcConfigSubstitute(null, pat, c.FcMatchPattern);
    c.FcDefaultSubstitute(pat);
    var res: c.FcResult = c.FcResultMatch;
    const match = c.FcFontMatch(null, pat, &res) orelse return null;
    defer c.FcPatternDestroy(match);
    var file: [*c]c.FcChar8 = null;
    if (c.FcPatternGetString(match, c.FC_FILE, 0, &file) != c.FcResultMatch or file == null) {
        return null;
    }
    var face_idx: c_int = 0;
    _ = c.FcPatternGetInteger(match, c.FC_INDEX, 0, &face_idx);
    const span = std.mem.span(@as([*:0]const u8, @ptrCast(file)));
    const z = std.fmt.bufPrintSentinel(buf, "{s}", .{span}, 0) catch return null;
    return .{ .path = z, .index = face_idx };
}
