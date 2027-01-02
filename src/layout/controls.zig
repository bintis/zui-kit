// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const tokens = @import("../tokens.zig");
const icons = @import("../icons.zig");
const units = @import("../units.zig");
const Painter = @import("../paint/paint.zig").Painter;
const Swell = @import("../paint/paint.zig").Swell;
const text = @import("../text/text.zig");
const layout = @import("layout.zig");
const motion = @import("motion.zig");
const features = @import("../features.zig");
const liquid = if (features.active.glass) @import("../glass/stage.zig") else struct {};

const Allocator = std.mem.Allocator;
const Rect = units.Rect;
const Node = types.Node;
const Box = layout.Box;

pub const State = types.State;
pub const Edit = struct {
    text: []const u8,
    caret: u32,
    anchor: u32,
    preedit: []const u8,
    scroll_y: f32 = 0,
};
pub const Composed = struct {
    text: []const u8,
    caret: u32,
    anchor: u32,
};

const plain: types.Paint = .{};
const line_height = tokens.font.line_height;
const bullet = "\u{2022}";
const focus_line: f32 = 1.5;
const popup_blur: f32 = 48;
const popup_tone: [2]f32 = .{ 1.6, 1 };

fn paintOf(n: *const Node) *const types.Paint {
    return n.style.paint orelse &plain;
}

fn boxy(n: *const Node) bool {
    return switch (n.widget) {
        .button, .choice, .menu, .file_picker => true,
        else => false,
    };
}

pub fn pressFloor(n: *const Node, size: [2]f32, least: f32) [2]f32 {
    const drawn = !boxy(n) and n.style.width != null and n.style.height != null;
    const kept = n.widget == .toggle or n.widget == .range or drawn;
    const grown = !kept and pressable(n, least);
    return if (grown) .{ @max(size[0], least), @max(size[1], least) } else size;
}

pub fn pressable(n: *const Node, least: f32) bool {
    return least > 0 and (n.interactive or switch (n.widget) {
        .button, .item, .toggle, .choice, .menu, .file_picker, .text_input => true,
        .range => |w| w.interactive,
        else => false,
    });
}

fn iconLeads(n: *const Node) bool {
    return switch (n.widget) {
        .choice, .button, .file_picker => true,
        else => false,
    };
}

fn field(n: *const Node) bool {
    return n.widget == .text_input or n.widget == .text_area;
}

pub fn labelled(n: *const Node) bool {
    const drawn = switch (n.widget) {
        .text => return n.label.len > 0,
        .button, .item, .toggle, .range, .choice, .menu, .file_picker => true,
        else => field(n),
    };
    return drawn and n.label.len > 0 and !paintOf(n).hide_label;
}

pub fn textStyle(n: *const Node) text.Style {
    const s = n.style;
    const p = paintOf(n);
    const multi = s.text_wrap or n.widget == .text_area;
    return .{
        .size = s.font_size * n.text_scale,
        .weight = p.font_weight orelse 400,
        .color = s.foreground,
        .alignment = if (boxy(n) and n.widget != .choice and p.text_align == .start)
            .center
        else
            p.text_align,
        .vertical = if (n.widget == .text_area) .top else .middle,
        .wrap = multi,
        .lines = if (multi) 0 else 1,
        .line_height = p.line_height orelse 0,
        .letter_spacing = p.letter_spacing orelse 0,
        .families = p.font_families,
        .language = n.language,
        .writing_mode = s.writing_mode,
    };
}

pub fn retold(list: []const Node, boxes: []const Box) void {
    for (list[0..boxes.len], boxes) |*n, *box| {
        const sized = n.style.width != null and n.style.height != null;
        if (sized and n.widget == .text) @constCast(box).text = 0;
    }
}

pub fn headStyle(n: *const Node) text.Style {
    var ts = textStyle(n);
    ts.size = 11.5;
    ts.alignment = .start;
    return ts;
}

pub fn hugs(n: *const Node, full: bool) ?bool {
    const s = n.style;
    if (s.full_width or s.width_percent != null) return false;
    if (s.width != null) return true;
    return switch (n.widget) {
        .text, .button, .file_picker, .choice, .toggle, .popup => true,
        .container, .surface => if (!full)
            n.widget == .container
        else if (s.grid != null or s.writing_mode != .horizontal)
            false
        else
            null,
        else => false,
    };
}

pub fn textRect(n: *const Node, box: *const Box) Rect {
    const s = n.style;
    const pad = layout.padEdges(s);
    const margin: f32 = if (field(n)) tokens.space.s2 else 0;
    const left = pad[3] + margin;
    const right = pad[1] + margin;
    const extra_y: f32 = if (n.widget == .text_area) 6 else 0;
    const top = pad[0] + extra_y;
    const bottom = pad[2] + extra_y;
    const w = @max(0, box.rect.w - left - right);
    const h = @max(0, box.rect.h - top - bottom);
    var r: Rect = .{ .x = box.rect.x + left, .y = box.rect.y + top, .w = w, .h = h };
    switch (n.widget) {
        .toggle => {
            r.x += tokens.size.toggle_chrome;
            r.w = @max(0, r.w - tokens.size.toggle_chrome);
        },
        .choice, .button, .file_picker => {
            const lead: f32 = if (paintOf(n).symbol != null) tokens.size.lead_room else 0;
            r.x += lead;
            r.w = @max(0, r.w - lead - @as(f32, if (n.widget == .choice) 24 else 0));
        },
        .menu => r.w = @max(0, r.w - 24),
        .range => r.h = @min(r.h, s.font_size * line_height),
        else => {},
    }
    return r;
}

pub fn upright(n: *const Node) bool {
    return n.style.writing_mode != .horizontal;
}

pub fn track(n: *const Node, box: *const Box) Rect {
    const s = n.style;
    const pad = layout.padEdges(s);
    const spec = paintOf(n).range;
    const thumb = if (spec) |g| g.thumb_size else 14;
    const height = if (spec) |g| g.track_height else 4;
    const label: f32 = if (paintOf(n).hide_label) 0 else s.font_size * line_height;
    const top = box.rect.y + pad[0] + label;
    const room = @max(0, box.rect.h - pad[0] - pad[2] - label);
    if (upright(n)) {
        const x = box.rect.x + (box.rect.w + pad[3] - pad[1] - height) / 2;
        return .{ .x = x, .y = top + thumb / 2, .w = height, .h = @max(0, room - thumb) };
    }
    const left = box.rect.x + pad[3] + thumb / 2;
    const w = @max(0, box.rect.w - pad[1] - pad[3] - thumb);
    return .{ .x = left, .y = top + (room - height) / 2, .w = w, .h = height };
}

pub fn dim(c: units.Color, a: f32) units.Color {
    return .{ c[0], c[1], c[2], c[3] * a };
}

pub fn ranged(w: anytype, now_ns: u64, px: f64) struct { f64, u64 } {
    const ran: f64 = @floatFromInt(now_ns -| w.at_ns);
    const value = @min(w.max, w.value + w.rate * ran / std.time.ns_per_s);
    const never = std.math.maxInt(u64);
    const step = (w.max - w.min) / px / w.rate * std.time.ns_per_s;
    const moving = w.rate > 0 and value < w.max;
    const fits = step < @as(f64, @floatFromInt(never));
    if (!moving or !fits) return .{ value, never };
    return .{ value, now_ns +| @as(u64, @intFromFloat(@ceil(step))) };
}

fn maskText(buf: []u8, source: []const u8) []const u8 {
    const count = @min(
        buf.len / bullet.len,
        std.unicode.utf8CountCodepoints(source) catch source.len,
    );
    for (0..count) |i| @memcpy(buf[i * bullet.len ..][0..bullet.len], bullet);
    return buf[0 .. count * bullet.len];
}

fn maskOffset(source: []const u8, offset: u32) u32 {
    const head = source[0..@min(offset, source.len)];
    return @intCast((std.unicode.utf8CountCodepoints(head) catch head.len) * bullet.len);
}

pub fn textAreaRows(
    rows: u16,
    min_rows: u16,
    max_rows: u16,
    measured_h: f32,
    line_h: f32,
) f32 {
    if (min_rows == 0 and max_rows == 0) return @floatFromInt(rows);
    const floor_rows: u16 = if (min_rows > 0)
        min_rows
    else if (max_rows > 0)
        @min(@max(@as(u16, 1), rows), max_rows)
    else
        @max(@as(u16, 1), rows);
    const wrapped: f32 = if (line_h > 0 and measured_h > 0) @ceil(measured_h / line_h) else 1;
    var count = @max(@as(f32, @floatFromInt(floor_rows)), wrapped);
    if (max_rows > 0) {
        const cap: f32 = @floatFromInt(@max(max_rows, floor_rows));
        count = @min(count, cap);
    }
    return count;
}

pub fn textAreaHeightFor(n: *const Node, measured_h: f32) f32 {
    const w = n.widget.text_area;
    const ts = textStyle(n);
    const lh = if (ts.line_height > 0) ts.line_height else ts.size * line_height;
    const rows = textAreaRows(w.rows, w.min_rows, w.max_rows, measured_h, lh);
    const pad = layout.padEdges(n.style);
    const extra_pad: f32 = if (w.min_rows > 0 or w.max_rows > 0) pad[0] + pad[2] else 0;
    return rows * lh + 12 + extra_pad;
}

pub fn textAreaHeight(texts: *text.Text, n: *const Node, avail_w: f32) f32 {
    const w = n.widget.text_area;
    if (w.min_rows == 0 and w.max_rows == 0) return textAreaHeightFor(n, 0);
    const ts = textStyle(n);
    const lh = if (ts.line_height > 0) ts.line_height else ts.size * line_height;
    const pad = layout.padEdges(n.style);
    const inner_w = @max(1, avail_w - pad[1] - pad[3] - 2 * tokens.space.s2);
    var mh = if (w.value.len > 0) texts.measure(w.value, inner_w, &ts)[1] else lh;
    if (w.value.len > 0 and w.value[w.value.len - 1] == '\n') mh += lh;
    return textAreaHeightFor(n, mh);
}

pub fn caretScrollY(
    current: f32,
    caret_y: f32,
    caret_h: f32,
    view_h: f32,
    content_h: f32,
) f32 {
    if (!(view_h > 0)) return 0;
    const max_scroll = @max(0, content_h - view_h);
    var scroll = std.math.clamp(current, 0, max_scroll);
    if (caret_y < scroll) {
        scroll = caret_y;
    } else if (caret_y + caret_h > scroll + view_h) {
        scroll = caret_y + caret_h - view_h;
    }
    return std.math.clamp(scroll, 0, max_scroll);
}

pub fn composeEdit(arena: Allocator, e: *const Edit, secret: bool) Allocator.Error!Composed {
    if (secret) {
        const count = std.unicode.utf8CountCodepoints(e.text) catch e.text.len;
        const buf = try arena.alloc(u8, count * bullet.len);
        return .{
            .text = maskText(buf, e.text),
            .caret = maskOffset(e.text, e.caret),
            .anchor = maskOffset(e.text, e.anchor),
        };
    }
    if (e.preedit.len > 0 and e.caret <= e.text.len) {
        const total = e.text.len + e.preedit.len;
        const buf = try arena.alloc(u8, total);
        const after = e.caret + e.preedit.len;
        @memcpy(buf[0..e.caret], e.text[0..e.caret]);
        @memcpy(buf[e.caret..after], e.preedit);
        @memcpy(buf[after..total], e.text[e.caret..]);
        const caret = e.caret + @as(u32, @intCast(e.preedit.len));
        return .{ .text = buf, .caret = caret, .anchor = caret };
    }
    return .{ .text = e.text, .caret = e.caret, .anchor = e.anchor };
}

fn editField(
    p: *Painter,
    texts: *text.Text,
    n: *const Node,
    box: *const Box,
    state: State,
    edit: ?*const Edit,
    secret: bool,
) void {
    const s = n.style;
    const arena = p.arena.allocator();
    const multi = n.widget == .text_area;
    const value = switch (n.widget) {
        .text_input => |w| w.value,
        .text_area => |w| w.value,
        else => "",
    };
    const area = textRect(n, box);
    const ts = textStyle(n);
    p.save();
    defer p.restore();
    p.clip(area, 0);
    const e = edit orelse {
        if (value.len == 0) {
            var faint = ts;
            faint.color = dim(s.foreground, 0.5);
            texts.draw(n.label, area, &faint);
        } else if (secret) {
            const count = std.unicode.utf8CountCodepoints(value) catch value.len;
            const buf = arena.alloc(u8, count * bullet.len) catch return;
            texts.draw(maskText(buf, value), area, &ts);
        } else texts.draw(value, area, &ts);
        return;
    };
    const composed = composeEdit(arena, e, secret) catch return;
    const shown = composed.text;
    const caret = composed.caret;
    const anchor = composed.anchor;
    const size: [2]f32 = if (multi) .{ area.w, 0 } else .{ area.w, area.h };
    const c = texts.caret(shown, size, &ts, caret);
    const content_h: f32 = if (multi)
        @max(texts.measure(shown, area.w, &ts)[1], c.y + c.h)
    else
        area.h;
    const scroll_y: f32 = if (multi) caretScrollY(e.scroll_y, c.y, c.h, area.h, content_h) else 0;
    if (caret != anchor) {
        const from = @min(caret, anchor);
        const to = @max(caret, anchor);
        for (texts.selection(arena, shown, size, &ts, from, to)) |r| {
            const marked: Rect = .{
                .x = area.x + r.x,
                .y = area.y + r.y - scroll_y,
                .w = r.w,
                .h = r.h,
            };
            p.fill(marked, @splat(0), dim(s.foreground, 0.3));
        }
    }
    const draw_area: Rect = if (multi)
        .{ .x = area.x, .y = area.y - scroll_y, .w = area.w, .h = @max(area.h, content_h + 1) }
    else
        area;
    texts.draw(shown, draw_area, &ts);
    if (state.focused) {
        const bar: Rect = .{
            .x = area.x + c.x,
            .y = area.y + c.y - scroll_y,
            .w = 1.5,
            .h = c.h,
        };
        p.fill(bar, @splat(0), s.foreground);
    }
}

pub fn barSpan(n: *const Node, box: *const Box, a: usize) ?[2]f32 {
    const s = n.style;
    const len = if (a == 1) box.rect.h else box.rect.w;
    const on = if (a == 1) s.scroll_y or n.widget == .popup or box.sheet else s.scroll_x;
    if (s.hide_scroll_bar or !on or box.content[a] <= len + 1) return null;
    const size = @max(24, len * len / box.content[a]);
    return .{ size, (len - size) / (box.content[a] - len) };
}

pub fn barThumb(n: *const Node, box: *const Box, a: usize) ?Rect {
    const span = barSpan(n, box, a) orelse return null;
    const r = box.rect;
    const at = span[1] * box.scroll[a];
    if (a == 1) return .{ .x = r.x + r.w - 7, .y = r.y + at, .w = 4, .h = span[0] };
    return .{ .x = r.x + at, .y = r.y + r.h - 7, .w = span[0], .h = 4 };
}

pub fn locateRect(n: *const Node, box: *const Box) ?Rect {
    if (!box.away) return null;
    const v = box.clip.overlap(box.rect);
    const end = v.x + v.w;
    if (n.label.len != 0) return .{ .x = end - 148, .y = v.y + v.h - 28, .w = 120, .h = 20 };
    const side, const room = .{ tokens.space.s8, tokens.space.s4 };
    const strip = box.clip.x + box.clip.w - end;
    const out = if (strip < room) -room else @min(strip, side);
    const low = v.y + v.h - tokens.space.s2;
    return .{ .x = end - side + out, .y = low - side, .w = side, .h = side };
}

fn raise(p: *Painter, r: Rect, by: f32) void {
    const round: @Vector(4, f32) = @splat(tokens.radius.md / by);
    p.fill(r, round, p.theme.popover);
    p.outline(r, round, p.theme.border, 1 / by);
}

pub const Bar = struct { tag: u32, ink: ?units.Color };

pub fn bars(
    p: *Painter,
    texts: *text.Text,
    n: *const Node,
    box: *const Box,
    shown: ?Bar,
    lit: bool,
) void {
    if (shown) |bar| {
        p.group(bar.tag, null, 0, .{ 1, 0, 0, 1, 0, 0 }, null);
        if (bar.ink) |ink| for (0..2) |a| if (barThumb(n, box, a)) |t| p.fill(t, @splat(2), ink);
        p.restore();
    }
    const r = locateRect(n, box) orelse return;
    if (n.label.len == 0) {
        const icon = icons.symbol(.locate, 1, false);
        p.shadow(r, @splat(tokens.radius.md), tokens.shadow.knob);
        raise(p, r, 1);
        const spot: Rect = .{ .x = r.x + 8, .y = r.y + 8, .w = 16, .h = 16 };
        p.symbol(icon, spot, if (lit) p.theme.accent else p.theme.muted);
        return;
    }
    var ts = textStyle(n);
    ts.size = 12;
    ts.color = p.theme.muted;
    ts.alignment = .end;
    texts.draw(n.label, r, &ts);
}

fn controlEaseTag(scene: u32, id: []const u8, r: Rect, is_thumb: bool) u32 {
    var h = std.hash.Wyhash.init(scene);
    h.update(id);
    if (is_thumb) {
        const band = [2]i32{ @intFromFloat(@round(r.y)), @intFromFloat(@round(r.h)) };
        h.update(std.mem.asBytes(&band));
    } else {
        const place = [4]i32{
            @intFromFloat(@round(r.x)),
            @intFromFloat(@round(r.y)),
            @intFromFloat(@round(r.w)),
            @intFromFloat(@round(r.h)),
        };
        h.update(std.mem.asBytes(&place));
    }
    return @max(1, @as(u32, @truncate(h.final())));
}

fn switchTrack(n: *const Node, r: Rect) Rect {
    const pad = layout.padEdges(n.style);
    return .{ .x = r.x + pad[3], .y = r.y + (r.h - 20) / 2, .w = 36, .h = 20 };
}

fn drawToggle(
    p: *Painter,
    scene: u32,
    n: *const Node,
    r: Rect,
    checked: bool,
    tag: u32,
    pace: ?types.Transition,
) void {
    const at = switchTrack(n, r);
    const shift: f32 = if (checked) 18 else 2;
    const knob = Rect{ .x = at.x + shift, .y = at.y + 2, .w = 16, .h = 16 };
    p.eased(tag +% 7, pace);
    p.fill(at, @splat(10), if (checked) p.theme.accent else p.theme.rail);
    var kh = std.hash.Wyhash.init(scene);
    kh.update(n.id);
    const ky: i32 = @intFromFloat(@round(at.y));
    kh.update(std.mem.asBytes(&ky));
    const ktag = @max(1, @as(u32, @truncate(kh.final())));
    p.eased(ktag, pace);
    p.shadow(knob, @splat(8), tokens.shadow.knob);
    p.eased(ktag +% 2, pace);
    p.fill(knob, @splat(8), if (checked) p.theme.on_accent else p.theme.knob);
    p.eased(0, null);
}

fn emblem(p: *Painter, n: *const Node, r: Rect, tone: units.Color) void {
    const s = n.style;
    const pt = paintOf(n);
    const sy = pt.symbol orelse return;
    const pad = layout.padEdges(s);
    const lead = iconLeads(n) and !pt.hide_label and n.label.len > 0;
    const fit = @min(r.w - pad[1] - pad[3], r.h - pad[0] - pad[2]);
    const side = if (lead) tokens.size.lead_icon else fit;
    const inset: [2]f32 = .{ if (lead) pad[3] else (r.w - side) / 2, (r.h - side) / 2 };
    const spot: Rect = .{ .x = r.x + inset[0], .y = r.y + inset[1], .w = side, .h = side };
    p.symbol(sy, spot, tone);
}

fn arrow(p: *Painter, n: *const Node, r: Rect) void {
    if (paintOf(n).hide_label or (n.widget != .choice and n.widget != .menu)) return;
    const down = icons.symbol(.down, 1, false);
    const side: f32 = if (n.widget == .choice) 12 else 16;
    const right = r.x + r.w - layout.padEdges(n.style)[1] - side;
    const spot: Rect = .{ .x = right, .y = r.y + (r.h - side) / 2, .w = side, .h = side };
    p.symbol(down, spot, if (n.widget == .choice) p.theme.muted else n.style.foreground);
}

pub fn iconOf(p: *Painter, n: *const Node, r: Rect) void {
    if (n.widget != .image) emblem(p, n, r, n.style.foreground);
    arrow(p, n, r);
}

fn popupPlate(p: *Painter, s: *const types.Style, r: Rect) void {
    const round: @Vector(4, f32) = @splat(tokens.radius.xl);
    if (s.background[3] == 0) {
        p.shadow(r, round, tokens.shadow.dark.float);
        if (p.theme.popover[3] < 1) {
            p.layerBegin(r, tokens.radius.xl, popup_tone);
            p.layerEnd(@splat(0), 0, popup_blur * p.blur_scale);
        }
        p.fill(r, round, p.theme.popover);
    }
    if (s.border == 0) p.outline(r, round, p.theme.border, 1);
}

pub fn draw(
    p: *Painter,
    texts: *text.Text,
    scene: u32,
    list: []const Node,
    boxes: []const Box,
    at: usize,
    state: State,
    edit: ?*const Edit,
) void {
    const n = &list[at];
    const box = &boxes[at];
    if (!box.shown) return;
    const s = n.style;
    const pt = paintOf(n);
    const plate = state.pressed and n.widget == .container and n.parent < list.len;
    if (plate and paintOf(&list[n.parent]).press_fill != null) return;
    const r = box.rect;
    const rad: @Vector(4, f32) = s.corners orelse @splat(s.radius);
    const wet = if (comptime features.active.glass) p.look.material == .liquid else false;
    defer if (wet) liquid.cover(p, n);
    p.save();
    defer p.restore();
    const grown = if (wet) boxy(n) and !pt.hide_lift else false;
    const ease = if (grown or (wet and pt.thumb)) null else pt.ease;
    const pace = if (state.pressed and ease != null) motion.linear else ease;
    const eased = ease != null;
    const tag = if (eased) controlEaseTag(scene, n.id, r, pt.thumb) else 0;
    defer p.eased(0, null);
    if (!n.enabled) p.opacity(pt.disabled_alpha orelse tokens.opacity.disabled);
    if (wet) if (pt.thumb and liquid.segment(p, scene, list, boxes, at)) return;
    const seg = if (pt.thumb and pt.shadow != null) p.look.under.segment else null;
    if (seg) |under| {
        p.eased(tag, pace);
        p.shadow(r, rad, under);
    }
    if (pt.shadow) |sh| if (!grown) {
        p.eased(tag +% 2, pace);
        p.shadow(r, rad, sh);
    };
    if (box.sheet) p.fill(r, @splat(tokens.radius.xl), p.theme.popover);
    const filling = if (state.pressed) pt.press_fill orelse s.background else s.background;
    const ground = if (box.unstuck) dim(filling, 0) else filling;
    const poured = if (wet) !grown and liquid.pane(p, n, r, rad, ground) else false;
    const dressed = grown or poured;
    if (!dressed and (filling[3] > 0 or eased)) {
        p.eased(tag +% 4, pace);
        p.fill(r, rad, ground);
    }
    const lit = !pt.hide_lift and (boxy(n) or n.widget == .item);
    const carried = if (wet) n.widget == .toggle or liquid.carried(p) else false;
    const moves = n.widget == .range or carried;
    const held = state.pressed and !pt.hide_lift and !moves and pt.press_fill == null;
    const lift: f32 = if (held) 0.12 else if (lit and state.hovered) 0.06 else 0;
    if (!grown and (lift > 0 or (lit and eased))) {
        p.eased(tag +% 5, pace);
        p.fill(r, rad, dim(s.foreground, lift));
    }
    p.eased(0, null);
    const lit_ink = if (state.hovered and !n.selected) pt.hover_ink else null;
    const focused = state.focused and s.focus_width != null;
    const lit_edge = lit_ink orelse s.border_color;
    const edge = if (focused) p.theme.accent_line else lit_edge;
    const line = if (focused and s.border > 0) focus_line else s.border;
    if (grown) liquid.button(p, scene, n, &.{
        .rect = r,
        .radii = rad,
        .fill = ground,
        .line = edge,
        .width = line,
    }, state);
    const swell: Swell = if (state.hovered) motion.swell(s, r) else .{};
    if (pt.magnify and swell.by[1] > 1) {
        const under = p.theme.background;
        const round = tokens.radius.md / swell.by[1];
        p.fill(r, @splat(round), .{ under[0], under[1], under[2], 1 });
        raise(p, r, swell.by[1]);
    }
    var tone = lit_ink orelse s.foreground;
    if (wet) tone = liquid.inked(p, r, tone);
    for (pt.gradients) |g| p.gradient(r, rad, g);
    if (pt.image) |url| _ = p.picture(url, r, pt.image_fit, rad, 1, false);
    const covers = if (n.widget == .image)
        n.widget.image.opacity >= 1 and pt.image_fit != .contain
    else
        false;
    if (!covers) emblem(p, n, r, tone);
    if (pt.polyline.len > 0) p.polyline(pt.polyline, r, s.foreground, 1.5);
    if (!dressed and (s.border > 0 or (eased and !pt.thumb))) {
        p.eased(tag +% 6, pace);
        p.outline(r, rad, if (s.border > 0) edge else dim(edge, 0), if (s.border > 0) line else 1);
        p.eased(0, null);
    }
    const ring: Rect = .{ .x = r.x - 1, .y = r.y - 1, .w = r.w + 2, .h = r.h + 2 };
    const wider = rad + @as(@Vector(4, f32), @splat(1));
    switch (n.widget) {
        .image => |im| {
            const ready = p.picture(im.url, r, pt.image_fit, rad, im.opacity, im.flip_y);
            if (covers and !ready) emblem(p, n, r, tone);
        },
        .toggle => |w| if (wet) {
            liquid.toggle(p, scene, n, switchTrack(n, r), w.checked, state.pressed);
        } else drawToggle(p, scene, n, r, w.checked, tag, pace),
        .range => |w| part: {
            const spec = pt.range;
            const tr = track(n, box);
            const up = upright(n);
            const sides: [2]f32 = if (up) .{ tr.h, tr.w } else .{ tr.w, tr.h };
            const long, const thick = sides;
            const span = w.max - w.min;
            const value, const due = ranged(w, units.clock(.MONOTONIC), long * p.scale);
            p.due_ns = @min(p.due_ns, if (state.pressed) std.math.maxInt(u64) else due);
            const moved = (if (state.pressed) w.value else value) - w.min;
            const frac: f32 = if (span > 0) @floatCast(std.math.clamp(moved / span, 0, 1)) else 0;
            const back = if (spec) |g| g.background else dim(s.foreground, 0.25);
            const knob = if (spec) |g| g.thumb else s.foreground;
            const rest: f32 = if (spec) |g| g.thumb_size else 14;
            const active: f32 = if (spec) |g| g.active_thumb_size else rest;
            if (wet and !up) break :part liquid.slider(p, scene, n, &.{
                .track = tr,
                .value = frac,
                .size = if (rest > 0) rest else active,
                .room = rest,
                .back = back,
                .lead = s.foreground,
                .knob = knob,
            }, state);
            const size = if (rest == 0 or state.pressed) active else rest;
            const seen: f32 = if (rest > 0 or state.hovered or state.pressed) 1 else 0;
            const lead = if (frac > 0) s.foreground else dim(s.foreground, 0);
            const round: @Vector(4, f32) = @splat(thick / 2);
            const run = @max(long * frac, thick);
            const at_x = if (up) tr.x + tr.w / 2 else tr.x + tr.w * frac;
            const at_y = if (up) tr.y + tr.h * (1 - frac) else tr.y + tr.h / 2;
            var filled = tr;
            if (up) filled.y += tr.h - run;
            if (up) filled.h = run else filled.w = run;
            p.fill(tr, round, back);
            p.fill(filled, round, lead);
            const dot: Rect = .{ .x = at_x - size / 2, .y = at_y - size / 2, .w = size, .h = size };
            if (rest > 0) p.shadow(dot, @splat(size / 2), tokens.shadow.dark.thumb);
            p.fill(dot, @splat(size / 2), dim(knob, seen));
        },
        .choice, .menu => arrow(p, n, r),
        .popup => |w| if (w.open and !poured) popupPlate(p, s, r),
        .text_input => |w| editField(p, texts, n, box, state, edit, w.secret),
        .text_area => editField(p, texts, n, box, state, edit, false),
        .custom => |w| w.draw(w.context, p, texts, r, state),
        else => {},
    }
    if (state.ring and !field(n)) p.outline(ring, wider, s.foreground, focus_line);
    if (labelled(n) and !field(n)) {
        var ts = textStyle(n);
        ts.color = tone;
        p.swell = swell;
        defer p.swell = .{};
        texts.drawAs(box.text, n.label, textRect(n, box), &ts);
    }
}

const fixtures = @import("../fixtures.zig");

fn fixture(widget: types.Widget) Node {
    return fixtures.node("", widget, &fixtures.plain);
}

test "a text of fixed size forgets its text key, a text that sizes itself keeps it" {
    const sized: types.Style = .{ .width = 34, .height = 16 };
    const words: types.Widget = .{ .text = "0:00" };
    const nodes = [_]Node{
        fixtures.node("fixed", words, &sized),
        fixtures.node("free", words, &fixtures.plain),
        fixtures.node("button", .{ .button = "0:00" }, &sized),
    };
    var boxes: [nodes.len]Box = @splat(fixtures.box(0, 0, 34, 16, 0));
    for (&boxes) |*box| box.text = 7;
    retold(&nodes, &boxes);
    for (boxes, [_]u64{ 0, 7, 7 }) |box, key| try std.testing.expectEqual(key, box.text);
}

test "a button text is centered and a text area text wraps from the top" {
    const button = fixture(.{ .button = "Play" });
    try std.testing.expectEqual(types.TextAlign.center, textStyle(&button).alignment);
    try std.testing.expectEqual(@as(u16, 1), textStyle(&button).lines);
    const area = fixture(.{ .text_area = .{
        .label = "",
        .value = "",
        .rows = 3,
    } });
    const style = textStyle(&area);
    try std.testing.expect(style.wrap);
    try std.testing.expectEqual(@as(u16, 0), style.lines);
    try std.testing.expect(style.vertical == .top);
    const line = textStyle(&fixture(fixtures.input("")));
    try std.testing.expect(!line.wrap);
    try std.testing.expect(line.vertical == .middle);
    try std.testing.expectEqual(types.TextAlign.start, line.alignment);
}

test "a label is drawn on a text and on a control that shows it, not on a surface" {
    const bare: types.Style = .{ .paint = &.{ .hide_label = true } };
    const cases = [_]struct { types.Widget, *const types.Style, bool }{
        .{ .{ .button = "" }, &fixtures.plain, true },
        .{ .{ .button = "" }, &bare, false },
        .{ .{ .text = "" }, &bare, true },
        .{ .{ .surface = "" }, &fixtures.plain, false },
    };
    for (cases) |case| {
        var node = fixtures.node("", case[0], case[1]);
        node.label = "Play";
        try std.testing.expectEqual(case[2], labelled(&node));
    }
}

test "a text field insets its text by the padding and the field margin" {
    const style: types.Style = .{ .padding = .{ 4, 2 } };
    const node = fixtures.node("", fixtures.input(""), &style);
    const blank = "";
    const switch_off: types.Widget = .{ .toggle = .{ .label = blank, .checked = false } };
    const toggle = fixtures.node("", switch_off, &style);
    const box: Box = .{ .rect = .{ .x = 10, .y = 20, .w = 200, .h = 40 } };
    try fixtures.expectRect(.{ .x = 22, .y = 22, .w = 176, .h = 36 }, textRect(&node, &box));
    try fixtures.expectRect(.{ .x = 58, .y = 22, .w = 148, .h = 36 }, textRect(&toggle, &box));
}

test "a file picker with an icon puts its label after the icon, as a button does" {
    const paint: types.Paint = .{ .symbol = .{} };
    const style: types.Style = .{ .paint = &paint };
    const picker = fixtures.node("", .{ .file_picker = .{ .label = "Add folder" } }, &style);
    const button = fixtures.node("", .{ .button = "Add folder" }, &style);
    const box: Box = .{ .rect = .{ .x = 10, .y = 20, .w = 200, .h = 40 } };
    const lead = tokens.size.lead_room;
    const want: Rect = .{ .x = 10 + lead, .y = 20, .w = 200 - lead, .h = 40 };
    try fixtures.expectRect(want, textRect(&picker, &box));
    try fixtures.expectRect(want, textRect(&button, &box));
    try std.testing.expect(iconLeads(&picker) and iconLeads(&button));
    try std.testing.expect(!iconLeads(&fixture(.{ .text = "Add folder" })));
}

test "flat looks draw each control with no effect and with the 200 ms curves of today" {
    const curves = [2][4]f32{ .{ 0.2, 0.7, 0.2, 1 }, .{ 0, 0, 1, 1 } };
    const slid: types.Paint = .{
        .ease = tokens.motion.slide,
        .thumb = true,
        .shadow = tokens.shadow.dark.thumb,
    };
    const tinted: types.Paint = .{ .ease = tokens.motion.tint };
    const lifted: types.Paint = .{
        .shadow = tokens.shadow.dark.float,
        .glass = &.{ .preset = .surface },
    };
    const ground: units.Color = .{ 0.2, 0.2, 0.2, 1 };
    const pill: types.Style = .{ .background = ground, .radius = 16, .paint = &slid };
    const plate: types.Style = .{ .background = ground, .border = 1, .paint = &tinted };
    const floating: types.Style = .{ .background = ground, .radius = 12, .paint = &lifted };
    var list = [_]Node{
        fixtures.node("segment", .container, &fixtures.plain),
        fixtures.node("thumb", .{ .surface = "" }, &pill),
        fixtures.node("option", .{ .surface = "" }, &plate),
        fixtures.node("button", .{ .button = "" }, &plate),
        fixtures.node("switch", .{ .toggle = .{ .checked = true } }, &plate),
        fixtures.node("slider", fixtures.slider(), &plate),
        fixtures.node("popup", fixtures.popup(true), &fixtures.plain),
        fixtures.node("toast", .container, &floating),
        fixtures.node("dialog", .container, &floating),
    };
    list[0].end = 3;
    for (list[1..3], 2..) |*node, end| {
        node.parent = 0;
        node.end = @intCast(end);
    }
    list[2].active = true;
    const boxes: [list.len]Box = @splat(fixtures.box(10, 10, 80, 32, 0));
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 1 });
    var painter: Painter = .{
        .gpa = a,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(a),
        .trace = false,
        .depth = 1,
    };
    const texts = try text.Text.open(a, &painter);
    defer texts.close();
    const states = [_]State{ .{}, .{ .hovered = true }, .{ .hovered = true, .pressed = true } };
    for ([_]tokens.Look{ tokens.look.dark, tokens.look.light }) |look| for (states) |state| {
        painter.look = look;
        painter.layers[0].clearRetainingCapacity();
        for (0..list.len) |at| draw(&painter, texts, 1, &list, &boxes, at, state, null);
        const span: f32 = if (state.pressed) 0 else 200;
        var count: usize = 0;
        for (painter.layers[0].items) |op| switch (op) {
            .push => |value| {
                const g = value.group;
                try std.testing.expect(g.glass == null and g.progressive_blur == null);
                try std.testing.expect(g.theme_wave == null and g.blur + g.backdrop_blur == 0);
            },
            .item => |one| {
                const given: ?@import("zui").Ease = switch (one.value) {
                    .box => |b| b.ease,
                    .shadow => |b| b.ease,
                    else => null,
                };
                const ease = given orelse continue;
                count += 1;
                try std.testing.expectEqual(span, ease.duration_ms);
                const control = ease.curve.cubic;
                const known = std.mem.eql(f32, &control, &curves[0]) or
                    std.mem.eql(f32, &control, &curves[1]);
                try std.testing.expect(known);
            },
            .pop => {},
        };
        try std.testing.expect(count >= 10);
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, texts);
    defer l.close();
    l.screen = .{ .w = 400, .h = 300 };
    const room: types.Style = .{ .width = 100, .height = 40 };
    var menu = [_]Node{
        fixtures.node("bar", .container, &room),
        fixtures.node("menu", fixtures.popup(true), &fixtures.plain),
        fixtures.node("body", .container, &room),
    };
    for (&menu, [_]u32{ types.none, 0, 1 }) |*node, up| {
        node.parent = up;
        node.end = menu.len;
    }
    _ = l.arrange(arena.allocator(), .{
        .scene = 1,
        .list = &menu,
        .area = l.screen,
        .now_ns = 1_000_000,
    });
    try std.testing.expect(l.motions.items.len > 0);
    for (l.motions.items) |sent| {
        try std.testing.expectEqual(@as(f64, 200), sent.transition.cubic.duration_ms);
        try std.testing.expectEqual([4]f64{ 0.2, 0.7, 0.2, 1 }, sent.transition.cubic.control);
    }
}

test "a pressed row and a selected row have one fill each, and a row pressed again has one" {
    const tint: units.Color = .{ 0.8, 0.6, 0.4, 0.13 };
    const look: types.Paint = .{ .press_fill = tint };
    const idle: types.Style = .{ .radius = 6, .paint = &look };
    const chosen: types.Style = .{ .radius = 6, .paint = &look, .background = tint };
    const wash: types.Style = .{ .radius = 6, .background = .{ 1, 1, 1, 0.05 } };
    var list = [_]Node{
        fixtures.node("first", .{ .surface = "" }, &idle),
        fixtures.node("first/hover", .container, &wash),
        fixtures.node("second", .{ .surface = "" }, &idle),
        fixtures.node("second/hover", .container, &wash),
    };
    for ([_]u32{ 0, 2 }) |row| {
        list[row].end = row + 2;
        list[row + 1].parent = row;
        list[row + 1].end = row + 2;
    }
    const boxes: [list.len]Box = @splat(fixtures.box(10, 10, 80, 32, 0));
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 1 });
    var painter: Painter = .{
        .gpa = a,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(a),
        .trace = false,
        .depth = 1,
    };
    const texts = try text.Text.open(a, &painter);
    defer texts.close();
    for ([_]struct { chosen: usize, press: ?usize, tints: [2]usize }{
        .{ .chosen = 0, .press = 1, .tints = .{ 1, 1 } },
        .{ .chosen = 1, .press = null, .tints = .{ 0, 1 } },
        .{ .chosen = 0, .press = null, .tints = .{ 1, 0 } },
        .{ .chosen = 0, .press = 0, .tints = .{ 1, 0 } },
    }) |case| for (case.tints, 0..) |want, row| {
        const on, const down = .{ row == case.chosen, row == case.press };
        list[row * 2].style = if (on) &chosen else &idle;
        list[row * 2 + 1].style = if (on) &fixtures.plain else &wash;
        painter.layers[0].clearRetainingCapacity();
        const state: State = .{ .hovered = down, .pressed = down };
        for (row * 2..row * 2 + 2) |at| {
            draw(&painter, texts, 1, &list, &boxes, at, state, null);
        }
        var tints: usize = 0;
        var others: usize = 0;
        for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
            const fill = op.item.value.box.fill;
            const tinted = fill == .color and std.meta.eql(tint, fill.color);
            if (tinted) tints += 1 else others += 1;
        };
        try std.testing.expectEqual(want, tints);
        try std.testing.expectEqual(@intFromBool(!on and !down), others);
    };
}

test "a range track keeps room for the label and the thumb" {
    const style: types.Style = .{ .padding = .{ 5, 3 }, .font_size = 10 };
    const node = fixtures.node("", fixtures.slider(), &style);
    const box: Box = .{ .rect = .{ .x = 0, .y = 0, .w = 214, .h = 60 } };
    try fixtures.expectRect(.{ .x = 12, .y = 36, .w = 190, .h = 4 }, track(&node, &box));
    const paint: types.Paint = .{
        .hide_label = true,
        .range = .{ .track_height = 4, .thumb_size = 10, .active_thumb_size = 10 },
    };
    const tall: types.Style = .{ .writing_mode = .vertical_rl, .paint = &paint };
    const level = fixtures.node("", fixtures.slider(), &tall);
    const narrow = fixtures.box(2, 6, 20, 52, 0);
    try fixtures.expectRect(.{ .x = 10, .y = 11, .w = 4, .h = 42 }, track(&level, &narrow));
}

test "a range that takes no input has no press area" {
    var line = fixtures.slider();
    try std.testing.expect(pressable(&fixture(line), 44));
    line.range.interactive = false;
    try std.testing.expect(!pressable(&fixture(line), 44));
}

test "a secret value shows one bullet for each character" {
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("\u{2022}\u{2022}\u{2022}", maskText(&buf, "abc"));
    try std.testing.expectEqualStrings("\u{2022}\u{2022}", maskText(&buf, "\u{4f60}\u{597d}"));
    var small: [6]u8 = undefined;
    try std.testing.expectEqualStrings("\u{2022}\u{2022}", maskText(&small, "abc"));
}

test "a caret offset in a secret value counts bullets" {
    try std.testing.expectEqual(@as(u32, 3), maskOffset("\u{4f60}\u{597d}", 3));
    try std.testing.expectEqual(@as(u32, 9), maskOffset("abc", 99));
    try std.testing.expectEqual(@as(u32, 0), maskOffset("abc", 0));
}

test "a scroll bar thumb follows the scroll offset 3 px inside the edge, hides without scroll" {
    const style: types.Style = .{ .scroll_y = true };
    const node = fixtures.node("", .container, &style);
    const rect: Rect = .{ .x = 10, .y = 20, .w = 50, .h = 100 };
    var box: Box = .{ .rect = rect, .content = .{ 50, 400 }, .scroll = .{ 0, 150 } };
    try fixtures.expectRect(.{ .x = 53, .y = 57.5, .w = 4, .h = 25 }, barThumb(&node, &box, 1).?);
    try std.testing.expect(barThumb(&node, &box, 0) == null);
    const both: types.Style = .{ .scroll_x = true, .scroll_y = true };
    const wide: Box = .{ .rect = rect, .content = .{ 200, 400 }, .scroll = .{ 75, 150 } };
    const across = barThumb(&fixtures.node("", .container, &both), &wide, 0).?;
    try fixtures.expectRect(.{ .x = 23, .y = 113, .w = 24, .h = 4 }, across);
    box.content = .{ 50, 100 };
    try std.testing.expect(barThumb(&node, &box, 1) == null);
    const hidden: types.Style = .{ .scroll_y = true, .hide_scroll_bar = true };
    box.content = .{ 50, 400 };
    try std.testing.expect(barThumb(&fixtures.node("", .container, &hidden), &box, 1) == null);
}

test "the locate button is a 32 px square beside the rows and clear of the scroll bar" {
    const style: types.Style = .{ .scroll_y = true };
    const node = fixtures.node("", .container, &style);
    const clip: Rect = .{ .x = 10, .y = 20, .w = 400, .h = 300 };
    var box: Box = .{ .rect = clip, .clip = clip, .content = .{ 400, 900 } };
    try std.testing.expect(locateRect(&node, &box) == null);
    box.away = true;
    const inner = locateRect(&node, &box).?;
    try fixtures.expectRect(.{ .x = 362, .y = 280, .w = 32, .h = 32 }, inner);
    try std.testing.expect(inner.x + inner.w <= barThumb(&node, &box, 1).?.x);
    box.rect.w = 370;
    const beside = locateRect(&node, &box).?;
    try fixtures.expectRect(.{ .x = 378, .y = 280, .w = 32, .h = 32 }, beside);
    const thumb = barThumb(&node, &box, 1).?;
    try std.testing.expect(beside.x >= thumb.x + thumb.w);
    var said = node;
    said.label = "Back";
    try fixtures.expectRect(.{ .x = 232, .y = 292, .w = 120, .h = 20 }, locateRect(&said, &box).?);
}

test "a see-through popup blurs what is behind it, an opaque popup draws no blur" {
    const node = fixtures.node("menu", fixtures.popup(true), &fixtures.plain);
    const box = fixtures.box(10, 10, 80, 60, 0);
    var painter: Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    for ([_]f32{ 1, 0.78 }) |alpha| {
        painter.theme.popover[3] = alpha;
        painter.layers[0].clearRetainingCapacity();
        draw(&painter, undefined, 1, &.{node}, &.{box}, 0, .{}, null);
        var blurs: usize = 0;
        for (painter.layers[0].items) |op| if (op == .push) {
            const g = op.push.group;
            if (g.backdrop_blur == 0) continue;
            blurs += 1;
            try std.testing.expectEqual(popup_blur, g.backdrop_blur);
            try std.testing.expectEqual(popup_tone, g.tone);
            try fixtures.expectRect(box.rect, g.clip.?.rect);
            try std.testing.expectEqual(tokens.radius.xl, g.clip.?.radius);
        };
        try std.testing.expectEqual(@as(usize, @intFromBool(alpha < 1)), blurs);
    }
}

test "a grown letter is rastered at its shown size on whole pixels, over an opaque plate" {
    var heap: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 2 });
    var painter: Painter = .{
        .gpa = a,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(a),
        .scale = 2,
        .trace = false,
        .depth = 1,
    };
    painter.theme.popover[3] = 0.78;
    const texts = try text.Text.open(a, &painter);
    defer texts.close();
    const grow: types.Motion = .{ .hover = .{ .grow = .{ 9, 7 } } };
    const styles = [_]types.Style{ .{
        .font_size = 9.5,
        .origin = .{ 0.9, 0.5 },
        .motion = &grow,
        .paint = &.{ .magnify = true, .hide_lift = true },
    }, .{ .font_size = 9.5 * 1.5 } };
    const box = fixtures.box(10, 20, 22, 14, 0);
    var quads: [2]@import("zui").Quad = undefined;
    for (&styles, &quads, [_]usize{ 3, 0 }) |*style, *quad, plates| {
        var node = fixtures.node("a", .{ .button = "" }, style);
        node.label = "A";
        painter.layers[0].clearRetainingCapacity();
        draw(&painter, texts, 1, &.{node}, &.{box}, 0, .{ .hovered = plates > 0 }, null);
        var count: usize = 0;
        var inked = false;
        for (painter.layers[0].items) |op| if (op == .item) switch (op.item.value) {
            .box => |plate| {
                if (count == 0) try std.testing.expectEqual(@as(f32, 1), plate.fill.color[3]);
                count += 1;
            },
            .glyphs => |glyphs| {
                quad.* = glyphs.quads[0];
                inked = true;
            },
            else => {},
        };
        try std.testing.expectEqual(plates, count);
        if (!inked) return error.SkipZigTest;
    }
    try std.testing.expectEqual(quads[1].source, quads[0].source);
    const swell = motion.swell(&styles[0], box.rect);
    const small = quads[0].dest;
    for (swell.at, swell.by, [_]f32{ small.x, small.y }) |at, by, from| {
        const pixel = (at + (from - at) * by) * 2;
        try std.testing.expectApproxEqAbs(@round(pixel), pixel, 0.01);
    }
    try std.testing.expectApproxEqAbs(quads[0].source.w, small.w * swell.by[0] * 2, 0.01);
    try std.testing.expectApproxEqAbs(quads[0].source.h, small.h * swell.by[1] * 2, 0.01);
}

test "composeEdit and arena selection handle > 2048 bytes with IME preedit without truncation" {
    const gpa = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const big = try arena.allocator().alloc(u8, 3072);
    @memset(big, 'a');
    const pre = "\u{65e5}\u{672c}\u{8a9e}";
    const ed: Edit = .{ .text = big, .caret = 1500, .anchor = 1500, .preedit = pre };
    const got = try composeEdit(arena.allocator(), &ed, false);
    try std.testing.expectEqual(@as(usize, 3072 + pre.len), got.text.len);
    try std.testing.expectEqualStrings(pre, got.text[1500 .. 1500 + pre.len]);
    try std.testing.expectEqual(@as(u32, 1500 + @as(u32, @intCast(pre.len))), got.caret);
    try std.testing.expectEqual(got.caret, got.anchor);

    const masked = try composeEdit(arena.allocator(), &ed, true);
    try std.testing.expectEqual(@as(usize, 3072 * bullet.len), masked.text.len);
    try std.testing.expectEqual(@as(u32, 1500 * @as(u32, @intCast(bullet.len))), masked.caret);

    const lines_mod = @import("../text/lines.zig");
    const line_count: usize = 100;
    const clusters = try arena.allocator().alloc(lines_mod.PCluster, line_count);
    const lines = try arena.allocator().alloc(lines_mod.PLine, line_count);
    for (0..line_count) |idx| {
        const start: u32 = @intCast(idx * 30);
        clusters[idx] = .{ .start = start, .end = start + 30, .x = 0, .width = 180, .rtl = false };
        lines[idx] = .{
            .start = start,
            .end = start + 30,
            .x = 0,
            .top = @as(f32, @floatFromInt(idx)) * 18,
            .width = 180,
            .height = 18,
            .cluster = @intCast(idx),
            .clusters = 1,
        };
    }
    const laid: lines_mod.Layout = .{
        .clusters = clusters,
        .lines = lines,
        .width = 180,
        .height = @as(f32, @floatFromInt(line_count)) * 18,
    };
    const rects = lines_mod.selection(&laid, arena.allocator(), 0, 0, line_count * 30);
    try std.testing.expectEqual(line_count, rects.len);
    try fixtures.expectRect(.{ .x = 0, .y = 99 * 18, .w = 180, .h = 18 }, rects[99]);
}

test "text_area honors min_rows and max_rows auto-grow and preserves rows when both are zero" {
    try std.testing.expectEqual(@as(f32, 3), textAreaRows(3, 0, 0, 200, 20));
    try std.testing.expectEqual(@as(f32, 2), textAreaRows(3, 2, 6, 20, 20));
    try std.testing.expectEqual(@as(f32, 4), textAreaRows(3, 2, 6, 80, 20));
    try std.testing.expectEqual(@as(f32, 6), textAreaRows(3, 2, 6, 200, 20));
    try std.testing.expectEqual(@as(f32, 10), textAreaRows(3, 2, 0, 200, 20));
    try std.testing.expectEqual(@as(f32, 2), textAreaRows(3, 0, 2, 200, 20));

    const style: types.Style = .{ .font_size = 10, .padding_edges = .{ 4, 6, 8, 6 } };
    const area: types.Widget = .{ .text_area = .{
        .rows = 3,
        .min_rows = 2,
        .max_rows = 5,
    } };
    const node = fixtures.node("ta", area, &style);
    const lh = 10 * line_height;
    try std.testing.expectApproxEqAbs(2 * lh + 12 + 12, textAreaHeightFor(&node, lh), 0.001);
    try std.testing.expectApproxEqAbs(4 * lh + 12 + 12, textAreaHeightFor(&node, 4 * lh), 0.001);
    try std.testing.expectApproxEqAbs(5 * lh + 12 + 12, textAreaHeightFor(&node, 9 * lh), 0.001);
}

test "caretScrollY keeps the caret line inside the visible text_area viewport" {
    try std.testing.expectApproxEqAbs(@as(f32, 0), caretScrollY(0, 0, 20, 60, 200), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0), caretScrollY(0, 40, 20, 60, 200), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 20), caretScrollY(0, 60, 20, 60, 200), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 140), caretScrollY(20, 180, 20, 60, 200), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 140), caretScrollY(140, 140, 20, 60, 200), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 120), caretScrollY(140, 120, 20, 60, 200), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0), caretScrollY(50, 20, 20, 60, 40), 0.001);
}

test "a moving range wakes at its next device pixel and a still or ended range does not" {
    const s = std.time.ns_per_s;
    const never = std.math.maxInt(u64);
    var w: @FieldType(types.Widget, "range") = .{ .max = 60 * s, .value = 30 * s, .rate = s };
    w.at_ns = 7;
    const value, const short = ranged(w, 7 + s, 376);
    try std.testing.expectEqual(@as(f64, 31 * s), value);
    const pixel: f64 = @floatFromInt(short - 7 - s);
    try std.testing.expectApproxEqAbs(@as(f64, 159_574_468.1), pixel, 1);
    w.max = 3600 * s;
    const long: f64 = @floatFromInt(ranged(w, 7, 376)[1] - 7);
    try std.testing.expectApproxEqAbs(@as(f64, 9_574_468_085.1), long, 1);
    w.rate = 0;
    try std.testing.expectEqual(@as(f64, 30 * s), ranged(w, 7 + s, 376)[0]);
    try std.testing.expectEqual(never, ranged(w, 7 + s, 376)[1]);
    w.rate = s;
    w.max = 30 * s;
    try std.testing.expectEqual(never, ranged(w, 7 + s, 376)[1]);
}

test "an overlay root on Layout.touch gets the sheet width, gutter, popover and corners" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const hud: types.Style = .{ .width = 300, .height_percent = 100, .padding = .{ 5, 5 } };
    const line: types.Style = .{ .full_width = true, .height = 20 };
    var all = [_]Node{
        fixtures.node("hud", .container, &hud),
        fixtures.node("line", .container, &line),
    };
    all[0].end = 2;
    all[1].parent = 0;
    all[1].end = 2;
    var painter: Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    const area: units.Rect = .{ .w = 390, .h = 800 };
    for ([_]bool{ false, true }) |phone| {
        l.touch = if (phone) .{ .popups = .sheet } else .{};
        const task: layout.Arrange = .{ .scene = 1, .list = &all, .area = area, .now_ns = 0 };
        var hud_task = task;
        hud_task.sheet = 24;
        const boxes = l.arrange(arena.allocator(), hud_task);
        try std.testing.expectEqual(@as(f32, if (phone) 390 else 300), boxes[0].rect.w);
        try std.testing.expectEqual(@as(f32, if (phone) 68 else 800), boxes[0].rect.h);
        try std.testing.expectEqual(@as(f32, if (phone) 24 else 5), boxes[1].rect.x);
        painter.layers[0].clearRetainingCapacity();
        draw(&painter, undefined, 1, &all, boxes, 0, .{}, null);
        var fills: usize = 0;
        for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
            fills += 1;
            try std.testing.expectEqual(painter.theme.popover, op.item.value.box.fill.color);
            try std.testing.expectEqual(tokens.radius.xl, op.item.value.box.radii[0]);
        };
        try std.testing.expectEqual(@as(usize, @intFromBool(phone)), fills);
    }
}

test "an overlay sheet on Layout.touch sits on the space bottom, at most 72 % tall, and scrolls" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const hud: types.Style = .{ .height_percent = 100 };
    for ([_]f32{ 1000, 100, 1000 }, [_]bool{ false, true, true }) |tall, phone| {
        const line: types.Style = .{ .full_width = true, .height = tall };
        var all = [_]Node{
            fixtures.node("hud", .container, &hud),
            fixtures.node("line", .container, &line),
        };
        all[0].end = 2;
        all[1].parent = 0;
        all[1].end = 2;
        l.touch = if (phone) .{ .popups = .sheet } else .{};
        const area: units.Rect = .{ .y = 40, .w = 390, .h = 800 };
        const task: layout.Arrange = .{ .scene = 2, .list = &all, .area = area, .now_ns = 0 };
        var hud_task = task;
        hud_task.sheet = 24;
        const box = l.arrange(arena.allocator(), hud_task)[0];
        try std.testing.expectEqual(@as(f32, 840), box.rect.y + box.rect.h);
        try std.testing.expectEqual(if (phone) @min(tall + 48, 0.72 * 800) else 800, box.rect.h);
        try std.testing.expectEqual(phone and tall > 528, l.scrollBy(2, "hud", .{ 0, 9 }, null, 0));
        hud_task.sheet_bottom = 50;
        const low = l.arrange(arena.allocator(), hud_task)[0].rect;
        try std.testing.expectEqual(@as(f32, 840), low.y + low.h);
        try std.testing.expectEqual(if (phone) @min(tall + 98, 0.72 * 750 + 50) else 800, low.h);
    }
}
