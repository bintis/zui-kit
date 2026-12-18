// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("types.zig");
const tokens = @import("tokens.zig");
const icons = @import("icons.zig");
const layout = @import("layout/layout.zig");
const units = @import("units.zig");
const window = @import("window/window.zig");
const interact = @import("interact/interact.zig");
const glass = @import("glass/glass.zig");
const Allocator = std.mem.Allocator;
const Rect = units.Rect;

pub const scene_id: u32 = 0xffff0000;
const overlay_paint: types.Paint = .{ .z_index = 1000 };
const tip_offset = [2]f32{ 12, 20 };
const float_shadow = tokens.shadow.dark.float;
pub const surface: glass.Options = .{ .preset = .surface };
const menu_paint: types.Paint = .{ .z_index = 1000, .shadow = float_shadow, .glass = &surface };
const row_paint: types.Paint = .{ .hide_label = true };
const sheet_style: types.Style = .{ .paint = &menu_paint };
const title_paint: types.Paint = .{ .font_weight = 600, .disabled_alpha = 1 };
const pick_type: types.Paint = .{ .font_weight = tokens.font.body_strong.weight };
const check_paint: types.Paint = .{ .symbol = icons.symbol(.check, 1, false), .hide_label = true };
const lens_paint: types.Paint = .{ .z_index = 1000, .shadow = float_shadow };
const lens_type: types.Paint = .{
    .font_weight = 700,
    .font_families = tokens.font.mono,
    .line_height = 34,
    .text_align = .center,
};
const menu_pad: f32 = 5;
const menu_border: f32 = 1;
const menu_gap: f32 = 6;
const menu_max_h: f32 = 280;
const item_gap: f32 = 2;
const row_pad: [2]f32 = .{ 10, 6 };
const check_size: f32 = 14;
const check_room: f32 = tokens.space.s3 + check_size;
const col_style: types.Style = .{ .grow = 1, .gap = item_gap };
const pick_pad: [4]f32 = .{ row_pad[1], row_pad[0] + check_room, row_pad[1], row_pad[0] };
const fade: types.Motion = .{
    .exiting = true,
    .exit = .{
        .delay_ms = 350,
        .transition = @import("layout/motion.zig").ease(tokens.motion.ms, tokens.motion.css),
        .opacity_duration_ms = tokens.motion.ms,
    },
};
pub const Tip = enum { hint, lens, fading };
pub const Float = enum { dialog, toast, sheet };

pub fn presence(float: Float, table: tokens.MotionTable, leaving: bool) types.Motion {
    const wet = table == .liquid;
    const ends: [2]f32 = switch (float) {
        .dialog => if (wet) .{ 0.92, 0.97 } else .{ 0.96, 0.96 },
        .toast => if (wet) .{ 0.8, 1.03 } else .{ 1, 1 },
        .sheet => .{ 1, 1 },
    };
    const rise: f32 = if (float == .toast and !wet) tokens.space.s2 else 0;
    const out = tokens.pace(table, .fade_out);
    return .{
        .enter = .{
            .translation = .{ 0, rise },
            .scale = @splat(ends[0]),
            .transition = tokens.pace(table, .press),
            .opacity_duration_ms = tokens.pace(table, .fade_in).cubic.duration_ms,
        },
        .exit = .{
            .translation = .{ 0, rise },
            .scale = @splat(ends[1]),
            .transition = out,
            .opacity_duration_ms = out.cubic.duration_ms,
        },
        .exiting = leaving,
    };
}

pub const Overlay = struct {
    scene: u32 = scene_id,
    list: []const types.Node,
    boxes: []const layout.Box = &.{},
    anchor_scene: u32,
    anchor_id: []u8,
    tip: bool = false,
    focus: usize = 0,
    screen: Rect = .{},
    tall: f32 = 0,
};

const FlatStyles = struct {
    overlay: types.Style,
    title: types.Style = .{},
    motion: types.Motion = .{},
    row: [2]types.Style = @splat(.{}),
    check: types.Style = .{},
};
const TwoStyles = struct {
    row: [2]types.Style = @splat(.{}),
    head: [2]types.Style = @splat(.{}),
    sub: types.Style,
    check: types.Style,
};

fn fillRows(f: *FlatStyles, extra: ?*TwoStyles, th: *const tokens.Theme, lh: f32, h: [2]f32) void {
    f.check = .{
        .width = check_size,
        .height = check_size,
        .foreground = th.accent,
        .paint = &check_paint,
    };
    if (extra) |s| s.* = .{
        .sub = .{
            .full_width = true,
            .height = tokens.font.label.size * lh,
            .font_size = tokens.font.label.size,
            .foreground = th.dim,
        },
        .check = f.check,
    };
    f.check.inset = .{ null, @max(0, (h[0] - check_size) / 2 - row_pad[1]), -check_room, null };
    for ([_]bool{ false, true }, 0..) |picked, p| {
        const ink = if (picked) th.text else th.text_secondary;
        const pick_pt: ?*const types.Paint = if (picked) &pick_type else null;
        if (extra) |s| s.head[p] = .{
            .full_width = true,
            .height = tokens.font.body.size * lh,
            .font_size = tokens.font.body.size,
            .foreground = ink,
            .paint = pick_pt,
        };
        const rows = [2]?*types.Style{ &f.row[p], if (extra) |s| &s.row[p] else null };
        for (rows, [_]bool{ false, true }) |slot, two| if (slot) |dst| {
            dst.* = .{
                .row = two,
                .center = two,
                .full_width = true,
                .height = if (two) h[1] else h[0],
                .padding = row_pad,
                .padding_edges = if (!two and picked) pick_pad else null,
                .gap = if (two) tokens.space.s3 else 0,
                .radius = tokens.radius.md,
                .font_size = tokens.font.secondary.size,
                .background = if (picked) th.accent_subtle else @splat(0),
                .foreground = ink,
                .paint = if (two) &row_paint else pick_pt,
            };
        };
    }
}

fn appendOption(
    out: *std.ArrayList(types.Node),
    flat: *const FlatStyles,
    extra: ?*const TwoStyles,
    anchor: *const types.Node,
    option: types.ChoiceOption,
    picked: bool,
) void {
    const nl = std.mem.indexOfScalar(u8, option.label, '\n');
    const head = if (nl) |k| option.label[0..k] else option.label;
    const sub = if (nl) |k| option.label[k + 1 ..] else "";
    const btn_at: u32 = @intCast(out.items.len);
    const p: usize = @intFromBool(picked);
    const two = if (sub.len > 0) extra else null;
    out.appendAssumeCapacity(.{
        .id = option.id,
        .parent = 0,
        .widget = .{ .item = head },
        .style = if (two) |s| &s.row[p] else &flat.row[p],
        .label = head,
        .enabled = option.enabled,
        .selected = picked,
        .active = true,
        .language = anchor.language,
        .text_scale = anchor.text_scale,
    });
    if (two) |s| {
        const col_at: u32 = @intCast(out.items.len);
        out.appendAssumeCapacity(.{
            .id = "opt-col",
            .parent = btn_at,
            .end = col_at + 3,
            .style = &col_style,
        });
        out.appendAssumeCapacity(.{
            .id = "opt-head",
            .parent = col_at,
            .end = col_at + 2,
            .widget = .{ .text = head },
            .style = &s.head[p],
            .label = head,
            .language = anchor.language,
            .text_scale = anchor.text_scale,
        });
        out.appendAssumeCapacity(.{
            .id = "opt-sub",
            .parent = col_at,
            .end = col_at + 3,
            .widget = .{ .text = sub },
            .style = &s.sub,
            .label = sub,
            .language = anchor.language,
            .text_scale = anchor.text_scale,
        });
    }
    if (picked) out.appendAssumeCapacity(.{
        .id = "opt-check",
        .parent = btn_at,
        .end = @intCast(out.items.len + 1),
        .style = if (two) |s| &s.check else &flat.check,
    });
    out.items[btn_at].end = @intCast(out.items.len);
}

const Rows = struct { lh: f32, h: [2]f32, est_h: f32, cap: usize, extra: ?*TwoStyles };

fn measure(
    arena: Allocator,
    wet: bool,
    scale: f32,
    list: []const types.ChoiceOption,
    selected: ?[]const u8,
) !Rows {
    const low: f32 = if (wet) 36 else 34;
    const lh = scale * tokens.font.line_height;
    const text_h = (tokens.font.body.size + tokens.font.label.size) * lh;
    const row_h = @max(low * scale, tokens.font.secondary.size * lh + 2 * row_pad[1]);
    const two_h = @max(46 * scale, text_h + item_gap + 2 * row_pad[1]);
    const gaps = @as(f32, @floatFromInt(list.len -| 1)) * item_gap;
    var rows: Rows = .{
        .lh = lh,
        .h = .{ row_h, two_h },
        .est_h = 2 * (menu_pad + menu_border) + gaps,
        .cap = 1,
        .extra = null,
    };
    for (list) |opt| {
        const nl = std.mem.indexOfScalar(u8, opt.label, '\n');
        const two = if (nl) |k| k + 1 < opt.label.len else false;
        if (two and rows.extra == null) rows.extra = try arena.create(TwoStyles);
        rows.est_h += if (two) two_h else row_h;
        rows.cap += if (two) 4 else 1;
        if (selected) |id| rows.cap += @intFromBool(std.mem.eql(u8, id, opt.id));
    }
    return rows;
}

pub fn options(
    arena: Allocator,
    theme: *const tokens.Theme,
    table: tokens.MotionTable,
    anchor: *const types.Node,
    scene: u32,
    rect: Rect,
    screen: Rect,
    list: []const types.ChoiceOption,
    selected: ?[]const u8,
) !Overlay {
    const wet = table == .liquid;
    const rows = try measure(arena, wet, anchor.text_scale, list, selected);
    const w = @max(rect.w, tokens.size.submenu);
    const pop_h = @min(rows.est_h, menu_max_h);
    const placed = placeBy(rect, screen, w, pop_h);
    const flat = try arena.create(FlatStyles);
    const across = layout.stem(.{ rect.x, rect.w }, .{ placed.at[0], w });
    flat.* = .{
        .overlay = .{
            .position = placed.at,
            .width = w,
            .height = pop_h,
            .padding = .{ menu_pad, menu_pad },
            .gap = item_gap,
            .radius = tokens.radius.lg,
            .border = menu_border,
            .background = theme.popover,
            .border_color = theme.border_strong,
            .paint = &menu_paint,
            .motion = if (wet) &flat.motion else null,
            .origin = if (wet) .{ across, if (placed.flip) 1 else 0 } else null,
            .scroll_y = rows.est_h > menu_max_h,
        },
        .motion = if (wet) .{
            .enter = layout.opens(table, .{ rect.w / w, rect.h / @max(1, pop_h) }),
            .exit = .{ .transition = tokens.pace(table, .close) },
        } else .{},
    };
    var out: std.ArrayList(types.Node) = try .initCapacity(arena, rows.cap);
    out.appendAssumeCapacity(.{ .id = "overlay", .style = &flat.overlay, .active = true });
    var made = try finish(arena, &out, flat, rows, theme, anchor, scene, list, selected);
    made.screen = screen;
    made.tall = pop_h;
    return made;
}

fn finish(
    arena: Allocator,
    out: *std.ArrayList(types.Node),
    flat: *FlatStyles,
    rows: Rows,
    theme: *const tokens.Theme,
    anchor: *const types.Node,
    scene: u32,
    list: []const types.ChoiceOption,
    selected: ?[]const u8,
) !Overlay {
    fillRows(flat, rows.extra, theme, rows.lh, rows.h);
    var initial: usize = 0;
    for (list, 0..) |option, opt_idx| {
        const picked = if (selected) |id| std.mem.eql(u8, id, option.id) else false;
        if (picked) initial = opt_idx;
        appendOption(out, flat, rows.extra, anchor, option, picked);
    }
    out.items[0].end = @intCast(out.items.len);
    const aid = try arena.dupe(u8, anchor.id);
    return .{ .list = out.items, .anchor_scene = scene, .anchor_id = aid, .focus = initial };
}

const Placed = struct { at: [2]f32, flip: bool };

fn placeBy(rect: Rect, screen: Rect, w: f32, pop_h: f32) Placed {
    const edge = tokens.space.s2;
    const below = rect.y + rect.h + menu_gap;
    const flip = screen.h > 0 and below + pop_h + edge > screen.h and rect.y >= pop_h + menu_gap;
    const pos_y = if (flip) @max(edge, rect.y - pop_h - menu_gap) else below;
    const pos_x = if (screen.w > 0)
        @max(edge, @min(rect.x, screen.w - w - edge))
    else
        @max(0, rect.x + @min(0, rect.w - w));
    return .{ .at = .{ pos_x, pos_y }, .flip = flip };
}

pub fn sheetOptions(
    arena: Allocator,
    theme: *const tokens.Theme,
    table: tokens.MotionTable,
    anchor: *const types.Node,
    scene: u32,
    list: []const types.ChoiceOption,
    selected: ?[]const u8,
) !Overlay {
    const rows = try measure(arena, table == .liquid, anchor.text_scale, list, selected);
    const flat = try arena.create(FlatStyles);
    flat.* = .{
        .overlay = sheet_style,
        .title = .{
            .full_width = true,
            .padding = .{ 10, 8 },
            .font_size = 13,
            .foreground = theme.dim,
            .paint = &title_paint,
        },
    };
    var out: std.ArrayList(types.Node) = try .initCapacity(arena, rows.cap + 1);
    out.appendAssumeCapacity(.{
        .id = "overlay",
        .widget = .{ .popup = .{ .open = true } },
        .style = &flat.overlay,
        .active = true,
    });
    const title = switch (anchor.widget) {
        .choice => |c| c.label,
        .menu => |m| m.label,
        else => anchor.label,
    };
    if (title.len > 0) out.appendAssumeCapacity(.{
        .id = "opt-title",
        .parent = 0,
        .end = 2,
        .widget = .{ .text = title },
        .style = &flat.title,
        .label = title,
        .enabled = false,
        .language = anchor.language,
        .text_scale = anchor.text_scale,
    });
    return finish(arena, &out, flat, rows, theme, anchor, scene, list, selected);
}

pub const Tips = struct {
    list: [2]types.Node = undefined,
    styles: [2]types.Style = undefined,
    boxes: [2]layout.Box = undefined,
    buf: [512]u8 = undefined,
    len: usize = 0,

    pub fn setText(tips: *Tips, text: []const u8) []const u8 {
        var writer: std.Io.Writer = .fixed(&tips.buf);
        writer.print("{s}", .{text}) catch |err| switch (err) {
            error.WriteFailed => {},
        };
        tips.len = wholeCharacters(writer.buffered());
        return tips.buf[0..tips.len];
    }
};

fn wholeCharacters(bytes: []const u8) usize {
    var start = bytes.len;
    while (start > 0 and bytes.len - start < 4) {
        start -= 1;
        if (bytes[start] & 0xC0 == 0x80) continue;
        const need = std.unicode.utf8ByteSequenceLength(bytes[start]) catch return bytes.len;
        return if (start + need <= bytes.len) bytes.len else start;
    }
    return bytes.len;
}

pub fn tooltip(
    tips: *Tips,
    theme: *const tokens.Theme,
    text: []const u8,
    at: [2]f32,
    tip: Tip,
) Overlay {
    const shown = tips.setText(text);
    const lens = tip != .hint;
    tips.styles[0] = .{
        .position = if (lens) at else .{ at[0] + tip_offset[0], at[1] + tip_offset[1] },
        .padding = if (lens) .{ 13, 6 } else .{ 8, 4 },
        .min_height = if (lens) 44 else 0,
        .radius = if (lens) tokens.radius.lg else tokens.radius.md,
        .border = 1,
        .background = theme.popover,
        .border_color = if (lens) theme.accent_line else theme.border,
        .paint = if (lens) &lens_paint else &overlay_paint,
        .motion = if (tip == .fading) &fade else null,
    };
    tips.styles[1] = .{
        .width = if (lens) 44 else null,
        .font_size = if (lens) 34 else 12,
        .foreground = if (lens) theme.accent else theme.text,
        .paint = if (lens) &lens_type else null,
    };
    tips.list[0] = .{ .id = "tooltip", .end = 2, .style = &tips.styles[0] };
    tips.list[1] = .{
        .id = "tooltip-text",
        .parent = 0,
        .end = 2,
        .widget = .{ .text = shown },
        .style = &tips.styles[1],
        .label = shown,
    };
    return .{ .list = &tips.list, .anchor_scene = 0, .anchor_id = &.{}, .tip = true };
}

pub fn scaleEvent(event: window.Event, zoom: f32) window.Event {
    if (zoom <= 0 or zoom == 1) return event;
    var scaled = event;
    switch (scaled) {
        .motion, .press, .release => |*at| {
            at.x /= zoom;
            at.y /= zoom;
        },
        .scroll => |*at| {
            at.x /= zoom;
            at.y /= zoom;
            at.dx /= zoom;
            at.dy /= zoom;
        },
        .touch => |*at| {
            at.x /= zoom;
            at.y /= zoom;
        },
        else => {},
    }
    return scaled;
}

pub fn anchorRect(
    lay: *layout.Layout,
    scene: u32,
    list: []const types.Node,
    boxes: []const layout.Box,
    node: *const types.Node,
    now_ns: u64,
) ?Rect {
    const base = @intFromPtr(list.ptr);
    const ptr = @intFromPtr(node);
    if (ptr < base or (ptr - base) % @sizeOf(types.Node) != 0) return null;
    const at = (ptr - base) / @sizeOf(types.Node);
    if (at >= @min(list.len, boxes.len)) return null;
    var r = boxes[at].rect;
    const frames = lay.frames(scene);
    var f_at = boxes[at].frame;
    while (f_at != types.none and f_at < frames.len) : (f_at = frames[f_at].parent) {
        const f = frames[f_at];
        const d = lay.drift(scene, f, &list[f.node], now_ns);
        r.x += d[0];
        r.y += d[1];
    }
    return r;
}

pub fn refit(o: *Overlay, lay: *layout.Layout, scenes: []const interact.Scene, now_ns: u64) void {
    const screen = lay.screen;
    if (o.screen.w == 0 or std.meta.eql(o.screen, screen)) return;
    o.screen = screen;
    const root = &o.list[0];
    const w = root.style.width orelse return;
    const old = root.style.position orelse return;
    const to = if (anchorIn(o, lay, scenes, now_ns)) |r| placeBy(r, screen, w, o.tall).at else old;
    @constCast(root.style).position = .{
        std.math.clamp(to[0], 0, @max(0, screen.w - w)),
        std.math.clamp(to[1], 0, @max(0, screen.h - o.tall)),
    };
}

fn anchorIn(
    o: *const Overlay,
    lay: *layout.Layout,
    scenes: []const interact.Scene,
    ns: u64,
) ?Rect {
    for (scenes) |sc| {
        if (sc.id != o.anchor_scene) continue;
        for (sc.list) |*n| {
            if (!std.mem.eql(u8, n.id, o.anchor_id)) continue;
            return anchorRect(lay, sc.id, sc.list, sc.boxes, n, ns);
        }
    }
    return null;
}

pub fn outsidePress(overlay: ?Overlay, ix: *interact.Interact, scaled: window.Event) bool {
    const o = overlay orelse return false;
    if (o.tip) return false;
    const point: [2]f32 = switch (scaled) {
        .press => |p| .{ p.x, p.y },
        .touch => |t| if (t.phase == .down) .{ t.x, t.y } else return false,
        else => return false,
    };
    const owner = if (ix.hit(point)) |h| ix.scenes[h.s].id else 0;
    if (owner == scene_id) return false;
    ix.input_ns = units.clock(.MONOTONIC);
    return true;
}

pub const KeyOutcome = union(enum) {
    ignored,
    consumed,
    close,
    pick: *const types.Node,
};

pub fn handleKey(overlay: *?Overlay, ix: *interact.Interact, k: window.Key) KeyOutcome {
    if (!k.down) return .ignored;
    const o = if (overlay.*) |*ov| if (!ov.tip) ov else return .ignored else return .ignored;
    if (k.sym == 0xff1b) return .close;
    const step = k.sym == 0xff52 or k.sym == 0xff54;
    if (!step and k.sym != 0xff0d and k.sym != 0xff8d) return .ignored;
    var n: usize = 0;
    for (o.list) |*item| n += @intFromBool(item.parent == 0 and item.enabled);
    if (n == 0) return .consumed;
    if (step) o.focus = if (k.sym == 0xff52) (o.focus + n - 1) % n else (o.focus + 1) % n;
    const want = if (step) o.focus else @min(o.focus, n - 1);
    var seen: usize = 0;
    for (o.list) |*item| if (item.parent == 0 and item.enabled) {
        if (seen == want) {
            if (!step) return .{ .pick = item };
            ix.keyed = true;
            ix.focus(scene_id, item.id);
            return .consumed;
        }
        seen += 1;
    };
    return .consumed;
}

pub const TipTracker = struct {
    id: u64 = 0,
    due_ms: i64 = 0,
    delay_ms: i64 = 500,

    pub fn noteInput(
        t: *TipTracker,
        overlay: *?Overlay,
        ix: *interact.Interact,
        scaled: window.Event,
        now_ms: i64,
    ) bool {
        if (scaled == .motion and ix.tip.id == t.id) return false;
        const closed = if (overlay.*) |o| o.tip else false;
        if (closed) overlay.* = null;
        t.id = ix.tip.id;
        const hovers = ix.layout.touch.hover;
        const waits = t.id != 0 and scaled == .motion and overlay.* == null and hovers;
        t.due_ms = if (waits) now_ms + t.delay_ms else 0;
        return closed;
    }

    pub fn poll(
        t: *TipTracker,
        tips: *Tips,
        overlay: *?Overlay,
        ix: *interact.Interact,
        arena: Allocator,
        theme: ?*const tokens.Theme,
        now_ms: i64,
    ) bool {
        if (t.due_ms == 0 or now_ms < t.due_ms) return false;
        t.due_ms = 0;
        ix.event(arena, .{ .motion = .{ .x = ix.point[0], .y = ix.point[1] } });
        const changed = if (overlay.*) |o| o.tip else false;
        if (changed) overlay.* = null;
        if (ix.tip.id != t.id or overlay.* != null or ix.tip.text.len == 0) return changed;
        overlay.* = tooltip(tips, theme orelse return changed, ix.tip.text, ix.point, .hint);
        return true;
    }
};

pub fn stepLens(
    tips: *Tips,
    overlay: *?Overlay,
    tracker: *TipTracker,
    ix: *interact.Interact,
    arena: Allocator,
    theme: ?*const tokens.Theme,
    scaled: window.Event,
    now_ms: i64,
) bool {
    if (scaled == .press) if (ix.hit(ix.point)) |h| {
        const n = &ix.scenes[h.s].list[h.n];
        if (n.style.paint) |p| if (p.magnify) ix.assign(&ix.lens, ix.scenes[h.s].id, n.id);
    };
    const lens = ix.lens orelse return false;
    const h = ix.find(lens.scene, lens.id) orelse {
        ix.assign(&ix.lens, 0, null);
        return false;
    };
    const th = theme orelse return false;
    const list = ix.scenes[h.s].list;
    const at = if (list[h.n].parent == types.none) h.n else list[h.n].parent;
    const rail = ix.scenes[h.s].boxes[at].rect;
    const pad = ix.scenes[h.s].boxes[h.n].rect.h / 2;
    const y = std.math.clamp(ix.point[1], rail.y + pad, rail.y + rail.h - pad);
    const near = ix.hit(.{ rail.x + rail.w / 2, y }) orelse h;
    const on = near.s == h.s and list[near.n].parent == at and list[near.n].enabled;
    const pick = if (on) near.n else h.n;
    const spot: [2]f32 = .{ rail.x + rail.w - 102, y - 23 };
    if (pick != h.n) ix.send(arena, h.s, pick, .press, .{});
    overlay.* = tooltip(tips, th, list[pick].label, spot, if (ix.down) .lens else .fading);
    tracker.due_ms = if (ix.down) 0 else now_ms + 650;
    const kept = if (ix.down) list[pick].id else null;
    if (!ix.down or pick != h.n) ix.assign(&ix.lens, lens.scene, kept);
    return true;
}

const fixtures = @import("fixtures.zig");

test "an option overlay is one container with left-aligned option rows, check mark, and flip" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const choices = [_]types.ChoiceOption{
        .{ .id = "one", .label = "One\nSub", .enabled = true },
        .{ .id = "two", .label = "Two", .enabled = false },
    };
    const anchor = fixtures.node("menu", .container, &fixtures.plain);
    const rect: Rect = .{ .x = 10, .y = 20, .w = 100, .h = 32 };
    const screen: Rect = .{ .w = 800, .h = 600 };
    const theme = &tokens.dark_theme;
    const a = arena.allocator();
    const made = try options(a, theme, .standard, &anchor, 5, rect, screen, &choices, "two");
    try std.testing.expect(made.list[0].style.motion == null and made.list[0].style.origin == null);
    try std.testing.expectEqualStrings("overlay", made.list[0].id);
    try std.testing.expectEqual(@as(f32, 200), made.list[0].style.width.?);
    try std.testing.expectEqual([2]f32{ 10, 58 }, made.list[0].style.position.?);
    const low: Rect = .{ .x = 700, .y = 550, .w = 100, .h = 32 };
    const flipped = try options(a, theme, .standard, &anchor, 5, low, screen, &choices, null);
    try std.testing.expect(flipped.list[0].style.position.?[1] < low.y);
    try std.testing.expectEqual(@as(f32, 592), flipped.list[0].style.position.?[0]);
    try std.testing.expectEqualStrings("one", made.list[1].id);
    try std.testing.expectEqualStrings("One", made.list[1].label);
    try std.testing.expectEqual(@as(usize, 7), made.list.len);
    try std.testing.expectEqualStrings("opt-sub", made.list[4].id);
    try std.testing.expect(made.list[0].style.height != null);
    try std.testing.expect(made.list[1].style.height != null);
    try std.testing.expect(made.list[3].style.height != null);
    try std.testing.expect(made.list[4].style.height != null);
    try std.testing.expectEqualStrings("two", made.list[5].id);
    try std.testing.expectEqual(@as(u16, 500), made.list[5].style.paint.?.font_weight.?);
    try std.testing.expectEqualStrings("opt-check", made.list[6].id);
    try std.testing.expect(made.list[6].style.paint.?.symbol != null);
    try std.testing.expectEqual(@as(usize, 6), flipped.list.len);
    try std.testing.expectEqual(@as(usize, 1), made.focus);
    try std.testing.expectEqual(@as(u32, 5), made.anchor_scene);
    try std.testing.expectEqualStrings("menu", made.anchor_id);
}

test "an option menu in the liquid table grows from its control and fades on the close spring" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const choices = [_]types.ChoiceOption{
        .{ .id = "a", .label = "A" },
        .{ .id = "b", .label = "B" },
    };
    const anchor = fixtures.node("menu", .container, &fixtures.plain);
    const rect: Rect = .{ .x = 10, .y = 20, .w = 150, .h = 32 };
    const screen: Rect = .{ .w = 800, .h = 600 };
    const theme = &tokens.dark_theme;
    const a = arena.allocator();
    const made = try options(a, theme, .liquid, &anchor, 5, rect, screen, &choices, "a");
    const style = made.list[0].style;
    const held = style.motion orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(tokens.pace(.liquid, .open), held.enter.?.transition);
    try std.testing.expectEqual(tokens.pace(.liquid, .close), held.exit.?.transition);
    try std.testing.expectEqual([2]f32{ 0.75, 0.5 }, held.enter.?.scale);
    try std.testing.expectEqual([2]f32{ 0, 0 }, style.origin.?);
    try std.testing.expectEqual(.surface, style.paint.?.glass.?.preset);
    try std.testing.expect(made.list[1].widget == .item);
}

test "an open option sheet stays a titled bottom sheet with its check mark after a size change" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const choices = [_]types.ChoiceOption{
        .{ .id = "one", .label = "" },
        .{ .id = "two", .label = "" },
    };
    var anchor = fixtures.node("sort", .{ .choice = .{ .label = "Sort" } }, &fixtures.plain);
    const theme = &tokens.dark_theme;
    const titled = try sheetOptions(a, theme, .standard, &anchor, 5, &choices, "two");
    try std.testing.expect(titled.list[0].widget == .popup);
    try std.testing.expectEqualStrings("Sort", titled.list[1].label);
    try std.testing.expect(!titled.list[1].enabled);
    try std.testing.expectEqualStrings("opt-check", titled.list[titled.list.len - 1].id);
    try std.testing.expectEqual(@as(usize, 1), titled.focus);
    anchor.widget = .{ .choice = .{} };
    const bare = try sheetOptions(a, theme, .standard, &anchor, 5, &choices, "two");
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.touch = .{ .popups = .sheet };
    l.insets = .{ 0, 0, 34, 0 };
    for ([_]Rect{ .{ .w = 360, .h = 780 }, .{ .w = 900, .h = 400 } }) |screen| {
        l.screen = screen;
        const task: layout.Arrange = .{
            .scene = 9,
            .list = bare.list,
            .area = screen,
            .now_ns = 0,
        };
        const r = l.arrange(a, task)[0].rect;
        const w = @min(screen.w - 16, 480);
        try std.testing.expectEqual(w, r.w);
        try std.testing.expectEqual((screen.w - w) / 2, r.x);
        try std.testing.expectEqual(screen.h - 34 - 8, r.y + r.h);
        try std.testing.expect(r.h > 0 and r.h <= 0.72 * (screen.h - 34));
    }
}

test "an open option list gets a place inside the new screen after a size change" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const choices = [_]types.ChoiceOption{
        .{ .id = "a", .label = "A" },
        .{ .id = "b", .label = "B" },
    };
    const anchor = fixtures.node("menu", .container, &fixtures.plain);
    const wide: Rect = .{ .w = 1200, .h = 900 };
    const at: Rect = .{ .x = 1000, .y = 800, .w = 150, .h = 32 };
    var o = try options(a, &tokens.dark_theme, .standard, &anchor, 5, at, wide, &choices, "a");
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    const small: Rect = .{ .w = 400, .h = 300 };
    l.screen = small;
    const list = [_]types.Node{anchor};
    const boxes = [_]layout.Box{.{ .rect = .{ .x = 300, .y = 260, .w = 80, .h = 32 } }};
    const scenes = [_]interact.Scene{.{ .id = 5, .list = &list, .boxes = &boxes }};
    const places = [_][2]f32{ .{ 200, 218 }, .{ 192, 172 } };
    for ([_][]const interact.Scene{ &.{}, &scenes }, places) |seen, want| {
        o.screen = wide;
        refit(&o, l, seen, 0);
        const p = o.list[0].style.position.?;
        try std.testing.expectEqual(want, p);
        try std.testing.expect(p[0] + o.list[0].style.width.? <= small.w);
        try std.testing.expect(p[1] + o.tall <= small.h);
    }
}

test "option menus share row styles, keep language, count borders in height, and gate scroll" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const choices = [_]types.ChoiceOption{
        .{ .id = "a", .label = "A\n" },
        .{ .id = "b", .label = "B" },
        .{ .id = "c", .label = "C" },
    };
    var anchor = fixtures.node("menu", .container, &fixtures.plain);
    anchor.language = "ja";
    const rect: Rect = .{ .x = 10, .y = 20, .w = 150, .h = 32 };
    const screen: Rect = .{ .w = 800, .h = 600 };
    const theme = &tokens.dark_theme;
    const a = arena.allocator();
    const made = try options(a, theme, .liquid, &anchor, 5, rect, screen, &choices, "a");
    try std.testing.expectEqual(@as(usize, 5), made.list.len);
    try std.testing.expectEqualStrings("ja", made.list[1].language);
    try std.testing.expectEqual(@as(f32, 36), made.list[1].style.height.?);
    try std.testing.expectEqual(@as(f32, 124), made.list[0].style.height.?);
    try std.testing.expect(!made.list[0].style.scroll_y);
    try std.testing.expectEqual(@as(u16, 500), made.list[1].style.paint.?.font_weight.?);
    try std.testing.expect(made.list[2].style.paint.?.symbol != null);
    try std.testing.expectEqual(made.list[3].style, made.list[4].style);
    const many: [9]types.ChoiceOption = @splat(.{ .id = "x", .label = "X" });
    const long = try options(a, theme, .liquid, &anchor, 5, rect, screen, &many, null);
    try std.testing.expect(long.list[0].style.scroll_y);
    try std.testing.expectEqual(@as(f32, 280), long.list[0].style.height.?);
    const two = [_]types.ChoiceOption{.{ .id = "t", .label = "Top\nSub" }};
    const dual = try options(a, theme, .liquid, &anchor, 5, rect, screen, &two, "t");
    try std.testing.expectEqualStrings("ja", dual.list[1].language);
    try std.testing.expectEqualStrings("ja", dual.list[3].language);
    try std.testing.expectEqualStrings("ja", dual.list[4].language);
    try std.testing.expectEqual(@as(u16, 500), dual.list[3].style.paint.?.font_weight.?);
    try std.testing.expect(dual.list[5].style.paint.?.symbol != null);
}

const Opened = struct { sent: usize, again: usize, busy: bool, joined: bool };

fn openOnce(held: *const types.Motion, table: tokens.MotionTable, reduced: bool) !Opened {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try layout.Layout.open(std.testing.allocator, undefined);
    defer l.close();
    l.table = table;
    l.reduced = reduced;
    const paint: types.Paint = .{ .glass = &surface };
    const frame: types.Style = .{ .width = 200, .height = 100, .paint = &paint, .motion = held };
    const body: types.Style = .{ .width = 50, .height = 20 };
    var list = [_]types.Node{
        fixtures.node("float", .container, &frame),
        fixtures.node("body", .container, &body),
    };
    list[0].end = 2;
    list[1].end = 2;
    list[1].parent = 0;
    var task: layout.Arrange = .{
        .scene = 1,
        .list = &list,
        .area = .{ .w = 400, .h = 300 },
        .now_ns = 1_000_000_000,
    };
    const boxes = l.arrange(arena.allocator(), task);
    const way = if (held.exiting) held.exit.? else held.enter.?;
    for (l.motions.items) |sent| {
        if (sent.property == .opacity) {
            const span = sent.transition.cubic.duration_ms;
            try std.testing.expectEqual(way.opacity_duration_ms, span);
            continue;
        }
        try std.testing.expectEqual(way.transition, sent.transition);
        if (sent.property == .scale) try std.testing.expectEqual(way.scale, sent.from.?);
    }
    var out: Opened = .{
        .sent = l.motions.items.len,
        .again = 0,
        .busy = l.busy,
        .joined = boxes[1].frame == boxes[0].own,
    };
    l.motions.clearRetainingCapacity();
    task.now_ns += 6_250_000;
    _ = l.arrange(arena.allocator(), task);
    out.again = l.motions.items.len;
    out.busy = out.busy or l.busy;
    return out;
}

test "a dialog and a toast send one motion set for each table, and reduced motion sends none" {
    for (std.enums.values(Float)) |float| {
        for (std.enums.values(tokens.MotionTable)) |table| {
            const held = presence(float, table, false);
            const wet = table == .liquid;
            try std.testing.expectEqual(tokens.pace(table, .press), held.enter.?.transition);
            try std.testing.expectEqual(wet, held.enter.?.transition == .spring);
            try std.testing.expectEqual(@as(f64, 200), held.enter.?.opacity_duration_ms);
            const gone: f64 = if (wet) 150 else 200;
            try std.testing.expectEqual(gone, held.exit.?.opacity_duration_ms);
            const moving = try openOnce(&held, table, false);
            try std.testing.expectEqual(Opened{
                .sent = 3,
                .again = 0,
                .busy = false,
                .joined = wet,
            }, moving);
            const still = try openOnce(&held, table, true);
            try std.testing.expectEqual(@as(usize, 0), still.sent + still.again);
            try std.testing.expect(!still.busy);
        }
    }
}

test "a popup opens on the open spring in the liquid table and at the pointer on a short fade" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const room: types.Style = .{ .width = 150, .height = 40 };
    const pinned: types.Style = .{ .width = 200, .height = 40, .inset = .{ 0, 0, null, null } };
    var list = [_]types.Node{
        fixtures.node("bar", .container, &room),
        fixtures.node("menu", fixtures.popup(true), &pinned),
        fixtures.node("body", .container, &room),
    };
    for (&list, [_]u32{ types.none, 0, 1 }) |*node, up| {
        node.parent = up;
        node.end = list.len;
    }
    for ([_]bool{ false, true }) |pointed| {
        const l = try layout.Layout.open(std.testing.allocator, undefined);
        defer l.close();
        l.table = .liquid;
        l.screen = .{ .w = 400, .h = 300 };
        if (pointed) l.pointed = .{ .scene = 1, .key = layout.hash(0, "bar"), .at = .{ 30, 30 } };
        _ = l.arrange(arena.allocator(), .{
            .scene = 1,
            .list = &list,
            .area = l.screen,
            .now_ns = 1_000_000_000,
        });
        const want = tokens.pace(.liquid, if (pointed) .fade_out else .open);
        try std.testing.expectEqual(@as(usize, 3), l.motions.items.len);
        try std.testing.expectEqual(want, l.motions.items[1].transition);
        const from: f32 = if (pointed) 0.97 else 0.75;
        try std.testing.expectApproxEqAbs(from, l.motions.items[1].from.?[0], 0.001);
        try std.testing.expect(!l.busy);
        const frames = l.frames(1);
        try std.testing.expectEqual(tokens.pace(.liquid, .close), frames[0].exit.?);
    }
}

test "a tooltip text longer than its buffer is cut at a whole character" {
    var tips: Tips = undefined;
    var long: [600]u8 = undefined;
    for (0..200) |n| long[n * 3 ..][0..3].* = "€".*;
    const made = tooltip(&tips, &tokens.dark_theme, &long, .{ 0, 0 }, .hint);
    try std.testing.expectEqual(@as(usize, 510), made.list[1].label.len);
    try std.testing.expect(std.unicode.utf8ValidateSlice(made.list[1].label));
    try std.testing.expectEqual(@intFromPtr(&tips.list), @intFromPtr(made.list.ptr));
}

test "scaleEvent divides pointer and scroll coordinates by zoom" {
    const p = scaleEvent(.{ .press = .{ .x = 20, .y = 40, .button = 1 } }, 2);
    try std.testing.expectEqual(@as(f32, 10), p.press.x);
    try std.testing.expectEqual(@as(f32, 20), p.press.y);
    const s = scaleEvent(.{ .scroll = .{
        .x = 30,
        .y = 60,
        .dx = 15,
        .dy = -30,
        .lines = .{ 0, -2 },
        .wheel = true,
        .modifiers = .{},
    } }, 1.5);
    try std.testing.expectApproxEqAbs(@as(f32, 20), s.scroll.x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 40), s.scroll.y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 10), s.scroll.dx, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, -20), s.scroll.dy, 0.001);
    try std.testing.expect(scaleEvent(.leave, 2) == .leave);
}

test "outsidePress detects presses outside the menu overlay scene" {
    const page_list = [_]types.Node{fixtures.button("page")};
    const page_boxes = [_]layout.Box{fixtures.box(0, 0, 100, 100, 0)};
    const menu_list = [_]types.Node{fixtures.button("menu")};
    const menu_boxes = [_]layout.Box{fixtures.box(20, 20, 40, 40, 1000)};
    const scenes = [_]interact.Scene{
        .{ .id = 1, .list = &page_list, .boxes = &page_boxes },
        .{ .id = scene_id, .list = &menu_list, .boxes = &menu_boxes },
    };
    var ix: interact.Interact = undefined;
    ix.scenes = &scenes;
    ix.input_ns = 0;
    const menu: Overlay = .{ .list = &menu_list, .anchor_scene = 1, .anchor_id = &.{} };
    const tip_ov: Overlay = .{
        .list = &menu_list,
        .anchor_scene = 1,
        .anchor_id = &.{},
        .tip = true,
    };
    const inside: window.Event = .{ .press = .{ .x = 30, .y = 30, .button = 1 } };
    const outside: window.Event = .{ .press = .{ .x = 5, .y = 5, .button = 1 } };
    try std.testing.expect(!outsidePress(null, &ix, outside));
    try std.testing.expect(!outsidePress(tip_ov, &ix, outside));
    try std.testing.expect(!outsidePress(menu, &ix, inside));
    try std.testing.expect(!outsidePress(menu, &ix, .{ .motion = .{ .x = 5, .y = 5 } }));
    try std.testing.expect(outsidePress(menu, &ix, outside));
    try std.testing.expect(ix.input_ns != 0);
}

test "handleKey navigates enabled menu rows, picks on enter, and closes on escape" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const anchor = fixtures.button("anchor");
    const opts = [_]types.ChoiceOption{
        .{ .id = "a", .label = "A" },
        .{ .id = "b", .label = "B", .enabled = false },
        .{ .id = "c", .label = "C" },
    };
    var overlay: ?Overlay = try options(
        arena.allocator(),
        &tokens.dark_theme,
        .standard,
        &anchor,
        1,
        .{ .x = 0, .y = 0, .w = 100, .h = 24 },
        .{ .x = 0, .y = 0, .w = 400, .h = 400 },
        &opts,
        "a",
    );
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var lay: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        lay.gpa.free(lay.hover.id);
        lay.gpa.free(lay.host.id);
    }
    var scenes = [_]interact.Scene{
        .{ .id = scene_id, .list = overlay.?.list, .boxes = &.{} },
    };
    var ix = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &lay,
        .scenes = &scenes,
    });
    defer ix.assign(&ix.focus_ref, 0, null);
    const down_k = std.mem.zeroInit(window.Key, .{ .sym = 0xff54, .down = true });
    const up_k = std.mem.zeroInit(window.Key, .{ .sym = 0xff52, .down = true });
    const enter_k = std.mem.zeroInit(window.Key, .{ .sym = 0xff0d, .down = true });
    const esc_k = std.mem.zeroInit(window.Key, .{ .sym = 0xff1b, .down = true });
    const release_k = std.mem.zeroInit(window.Key, .{ .sym = 0xff1b, .down = false });
    try std.testing.expect(handleKey(&overlay, &ix, release_k) == .ignored);
    try std.testing.expect(handleKey(&overlay, &ix, down_k) == .consumed);
    try std.testing.expect(ix.keyed);
    try std.testing.expectEqualStrings("c", ix.focused().?);
    const picked = handleKey(&overlay, &ix, enter_k);
    try std.testing.expectEqualStrings("c", picked.pick.id);
    try std.testing.expect(handleKey(&overlay, &ix, up_k) == .consumed);
    try std.testing.expectEqualStrings("a", ix.focused().?);
    try std.testing.expect(handleKey(&overlay, &ix, esc_k) == .close);
    var many: [140]types.ChoiceOption = undefined;
    for (&many, 0..) |*slot, idx| {
        const id = try std.fmt.allocPrint(arena.allocator(), "item-{d}", .{idx});
        slot.* = .{ .id = id, .label = id };
    }
    var big: ?Overlay = try options(
        arena.allocator(),
        &tokens.dark_theme,
        .standard,
        &anchor,
        1,
        .{ .x = 0, .y = 0, .w = 100, .h = 24 },
        .{ .x = 0, .y = 0, .w = 400, .h = 400 },
        &many,
        "item-0",
    );
    scenes[0].list = big.?.list;
    try std.testing.expect(handleKey(&big, &ix, up_k) == .consumed);
    try std.testing.expectEqualStrings("item-139", ix.focused().?);
    try std.testing.expectEqualStrings("item-139", handleKey(&big, &ix, enter_k).pick.id);
}

test "TipTracker schedules tooltip on hover, opens on poll, and closes on leave" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var item = fixtures.button("edge");
    item.tip = "Drag to resize";
    const list = [_]types.Node{item};
    const boxes = [_]layout.Box{fixtures.box(0, 0, 40, 40, 0)};
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var lay: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        lay.gpa.free(lay.hover.id);
        lay.gpa.free(lay.host.id);
    }
    var ix = fixtures.interact(std.testing.allocator, .{
        .win = &win,
        .layout = &lay,
        .scenes = &scenes,
    });
    defer ix.assign(&ix.hover, 0, null);
    var tips: Tips = .{};
    var overlay: ?Overlay = null;
    var tracker: TipTracker = .{};
    const move: window.Event = .{ .motion = .{ .x = 10, .y = 10 } };
    ix.event(arena.allocator(), move);
    try std.testing.expect(!tracker.noteInput(&overlay, &ix, move, 1000));
    try std.testing.expectEqual(@as(i64, 1500), tracker.due_ms);
    try std.testing.expect(!tracker.poll(
        &tips,
        &overlay,
        &ix,
        arena.allocator(),
        &tokens.dark_theme,
        1499,
    ));
    try std.testing.expect(overlay == null);
    try std.testing.expect(tracker.poll(
        &tips,
        &overlay,
        &ix,
        arena.allocator(),
        &tokens.dark_theme,
        1500,
    ));
    try std.testing.expect(overlay != null and overlay.?.tip);
    try std.testing.expectEqualStrings("Drag to resize", overlay.?.list[1].label);
    try std.testing.expect(!tracker.noteInput(&overlay, &ix, move, 1510));
    try std.testing.expect(overlay != null);
    ix.event(arena.allocator(), .leave);
    try std.testing.expect(tracker.noteInput(&overlay, &ix, .leave, 1520));
    try std.testing.expect(overlay == null and tracker.due_ms == 0 and tracker.id == 0);
}

test "TipTracker opens no tooltip when the touch layout has no hover" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var item = fixtures.button("edge");
    item.tip = "Drag to resize";
    const list = [_]types.Node{item};
    const boxes = [_]layout.Box{fixtures.box(0, 0, 40, 40, 0)};
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var lay: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    lay.touch.hover = false;
    defer {
        lay.gpa.free(lay.hover.id);
        lay.gpa.free(lay.host.id);
    }
    var ix: interact.Interact = .{
        .gpa = std.testing.allocator,
        .win = &win,
        .painter = undefined,
        .texts = undefined,
        .layout = &lay,
        .sink = undefined,
        .scenes = &scenes,
    };
    defer ix.assign(&ix.hover, 0, null);
    var tips: Tips = .{};
    var overlay: ?Overlay = null;
    var tracker: TipTracker = .{};
    const move: window.Event = .{ .motion = .{ .x = 10, .y = 10 } };
    ix.event(arena.allocator(), move);
    try std.testing.expect(!tracker.noteInput(&overlay, &ix, move, 1000));
    try std.testing.expectEqual(@as(i64, 0), tracker.due_ms);
    const dark = &tokens.dark_theme;
    try std.testing.expect(!tracker.poll(&tips, &overlay, &ix, arena.allocator(), dark, 1500));
    try std.testing.expect(overlay == null);
}
