// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("types.zig");
const tokens = @import("tokens.zig");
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
pub const surface: glass.Options = .{ .preset = .surface };
const float_paint: types.Paint = .{ .z_index = 1000, .shadow = tokens.shadow.dark.float };
const row_paint: types.Paint = .{ .hide_label = true };
const col_style: types.Style = .{ .grow = 1, .gap = 2 };
const pick_pad: [4]f32 = .{ 6, 36, 6, 10 };
const lens_type: types.Paint = .{
    .font_weight = 700,
    .font_families = tokens.font.mono,
    .line_height = 34,
    .text_align = .center,
};
const ease = @import("layout/motion.zig").ease(tokens.motion.ms, tokens.motion.css);
const fade: types.Motion = .{
    .exiting = true,
    .exit = .{
        .delay_ms = 350,
        .scale = .{ 1, 1 },
        .transition = ease,
        .opacity_duration_ms = tokens.motion.ms,
    },
};
pub const Tip = enum { hint, lens, fading };
pub const Float = enum { dialog, toast };

pub fn presence(float: Float, table: tokens.MotionTable, leaving: bool) types.Motion {
    const wet = table == .liquid;
    const ends: [2]f32 = switch (float) {
        .dialog => if (wet) .{ 0.92, 0.97 } else .{ 0.96, 0.96 },
        .toast => if (wet) .{ 0.8, 1.03 } else .{ 1, 1 },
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
};

fn boxed(arena: Allocator, style: types.Style) !*const types.Style {
    const own = try arena.create(types.Style);
    own.* = style;
    return own;
}

const FlatStyles = struct {
    overlay: types.Style,
    row: [2]types.Style = @splat(.{}),
    check: types.Style,
};
const TwoStyles = struct {
    row: [2]types.Style = @splat(.{}),
    head: [2]types.Style = @splat(.{}),
    sub: types.Style,
    check: types.Style,
};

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
        .end = btn_at + 1,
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
            .text_scale = anchor.text_scale,
        });
        for ([_]struct { []const u8, []const u8, *const types.Style }{
            .{ "opt-head", head, &s.head[p] },
            .{ "opt-sub", sub, &s.sub },
        }, 2..) |part, off| out.appendAssumeCapacity(.{
            .id = part[0],
            .parent = col_at,
            .end = col_at + @as(u32, @intCast(off)),
            .widget = .{ .text = part[1] },
            .style = part[2],
            .label = part[1],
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
    const scale = anchor.text_scale;
    const low: f32 = if (table == .liquid) 36 else 34;
    const lh = scale * tokens.font.line_height;
    const row_h = @max(low * scale, 12 * lh + 12);
    const two_h = @max(46 * scale, 24 * lh + 14);
    var est_h: f32 = 10;
    var cap: usize = 1;
    var has_two = false;
    for (list) |opt| {
        const nl = std.mem.indexOfScalar(u8, opt.label, '\n');
        const two = if (nl) |k| k + 1 < opt.label.len else false;
        has_two = has_two or two;
        est_h += if (two) two_h else row_h;
        cap += if (two) 4 else 1;
        if (selected) |id| cap += @intFromBool(std.mem.eql(u8, id, opt.id));
    }
    if (list.len > 1) est_h += @as(f32, @floatFromInt(list.len - 1)) * 2;
    const w = @max(rect.w, 200);
    const pop_h = @min(est_h, 280);
    const flip = screen.h > 0 and rect.y + rect.h + 14 + pop_h > screen.h and rect.y >= pop_h + 6;
    const pos_y = if (flip) @max(8, rect.y - pop_h - 6) else rect.y + rect.h + 6;
    const pos_x = if (screen.w > 0)
        @max(8, @min(rect.x, screen.w - w - 8))
    else
        @max(0, rect.x + @min(0, rect.w - w));
    const dot: types.Style = .{ .width = 6, .height = 6, .radius = 3, .background = theme.accent };
    const flat = try arena.create(FlatStyles);
    flat.* = .{
        .overlay = .{
            .position = .{ pos_x, pos_y },
            .width = w,
            .height = pop_h,
            .padding = .{ 5, 5 },
            .gap = 2,
            .radius = tokens.radius.lg,
            .border = 1,
            .background = theme.popover,
            .border_color = theme.border_strong,
            .paint = &overlay_paint,
            .scroll_y = est_h > 280,
            .max_height = 280,
        },
        .check = dot,
    };
    flat.check.inset = .{ null, @max(0, (row_h - 6) / 2 - 6), -22, null };
    const extra: ?*TwoStyles = if (has_two) try arena.create(TwoStyles) else null;
    if (extra) |s| s.* = .{
        .sub = .{ .full_width = true, .height = 11 * lh, .font_size = 11, .foreground = theme.dim },
        .check = dot,
    };
    const kinds: []const bool = if (has_two) &.{ false, true } else &.{false};
    for ([_]bool{ false, true }, 0..) |picked, p| {
        const ink = if (picked) theme.text else theme.text_secondary;
        if (extra) |s| s.head[p] =
            .{ .full_width = true, .height = 13 * lh, .font_size = 13, .foreground = ink };
        for (kinds) |two| {
            const dst = if (two) &extra.?.row[p] else &flat.row[p];
            dst.* = .{
                .row = two,
                .center = two,
                .full_width = true,
                .height = if (two) two_h else row_h,
                .min_height = (if (two) 46 else low) * scale,
                .padding = .{ 10, 6 },
                .padding_edges = if (!two and picked) pick_pad else null,
                .gap = if (two) 12 else 0,
                .radius = tokens.radius.md,
                .font_size = 12,
                .background = if (picked) theme.accent_subtle else @splat(0),
                .foreground = ink,
                .paint = if (two) &row_paint else null,
            };
        }
    }
    var out: std.ArrayList(types.Node) = .empty;
    try out.ensureTotalCapacityPrecise(arena, cap);
    out.appendAssumeCapacity(.{ .id = "overlay", .style = &flat.overlay, .active = true });
    var initial: usize = 0;
    for (list, 0..) |option, opt_idx| {
        const picked = if (selected) |id| std.mem.eql(u8, id, option.id) else false;
        if (picked) initial = opt_idx;
        appendOption(&out, flat, extra, anchor, option, picked);
    }
    out.items[0].end = @intCast(out.items.len);
    const aid = try arena.dupe(u8, anchor.id);
    return .{
        .list = out.items,
        .anchor_scene = scene,
        .anchor_id = aid,
        .focus = initial,
    };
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
        const byte = bytes[start];
        if (byte & 0xC0 == 0x80) continue;
        const need = std.unicode.utf8ByteSequenceLength(byte) catch return bytes.len;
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
) !Overlay {
    var fixed: std.heap.FixedBufferAllocator = .init(std.mem.asBytes(&tips.styles));
    const arena = fixed.allocator();
    const shown = tips.setText(text);
    const lens = tip != .hint;
    tips.list[0] = .{
        .id = "tooltip",
        .parent = types.none,
        .end = 2,
        .widget = .container,
        .style = try boxed(arena, .{
            .position = if (lens) at else .{ at[0] + tip_offset[0], at[1] + tip_offset[1] },
            .padding = if (lens) .{ 13, 6 } else .{ 8, 4 },
            .min_height = if (lens) 44 else 0,
            .radius = if (lens) tokens.radius.lg else tokens.radius.md,
            .border = 1,
            .background = theme.popover,
            .border_color = if (lens) theme.accent_line else theme.border,
            .paint = if (lens) &float_paint else &overlay_paint,
            .motion = if (tip == .fading) &fade else null,
        }),
    };
    tips.list[1] = .{
        .id = "tooltip-text",
        .parent = 0,
        .end = 2,
        .widget = .{ .text = shown },
        .style = try boxed(arena, .{
            .width = if (lens) 44 else null,
            .font_size = if (lens) 34 else 12,
            .foreground = if (lens) theme.accent else theme.text,
            .paint = if (lens) &lens_type else null,
        }),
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
    if (ptr < base) return null;
    const diff = ptr - base;
    if (diff % @sizeOf(types.Node) != 0) return null;
    const at = diff / @sizeOf(types.Node);
    if (at >= list.len or at >= boxes.len) return null;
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

pub fn outsidePress(overlay: ?Overlay, ix: *interact.Interact, scaled: window.Event) bool {
    const o = overlay orelse return false;
    if (o.tip or scaled != .press) return false;
    const point = [2]f32{ scaled.press.x, scaled.press.y };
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
        var closed = false;
        if (overlay.*) |o| if (o.tip) {
            overlay.* = null;
            closed = true;
        };
        t.id = ix.tip.id;
        const waits = t.id != 0 and scaled == .motion and overlay.* == null;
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
        const point = ix.point;
        ix.event(arena, .{ .motion = .{ .x = point[0], .y = point[1] } });
        var changed = false;
        if (overlay.*) |o| if (o.tip) {
            overlay.* = null;
            changed = true;
        };
        const text = ix.tip.text;
        if (ix.tip.id != t.id or overlay.* != null or text.len == 0) return changed;
        const th = theme orelse return changed;
        overlay.* = tooltip(tips, th, text, point, .hint) catch return changed;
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
        const id = ix.scenes[h.s].id;
        if (n.style.paint) |p| if (p.magnify) ix.assign(&ix.lens, id, n.id);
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
    const tip: Tip = if (ix.down) .lens else .fading;
    const spot: [2]f32 = .{ rail.x + rail.w - 102, y - 23 };
    if (pick != h.n) ix.send(arena, h.s, pick, .press, .{});
    overlay.* = tooltip(tips, th, list[pick].label, spot, tip) catch null;
    tracker.due_ms = if (ix.down) 0 else now_ms + 650;
    const kept = if (ix.down) list[pick].id else null;
    if (!ix.down or pick != h.n) ix.assign(&ix.lens, lens.scene, kept);
    return true;
}

const fixtures = @import("fixtures.zig");

test "boxed keeps a copy of the style in the arena" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const own = try boxed(arena.allocator(), .{ .gap = 3 });
    try std.testing.expectEqual(@as(f32, 3), own.gap);
}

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
    try std.testing.expectEqualStrings("opt-check", made.list[6].id);
    try std.testing.expect(made.list[6].style.paint == null);
    try std.testing.expectEqual(@as(usize, 6), flipped.list.len);
    try std.testing.expectEqual(@as(usize, 1), made.focus);
    try std.testing.expectEqual(@as(u32, 5), made.anchor_scene);
    try std.testing.expectEqualStrings("menu", made.anchor_id);
}

test "an option menu in the liquid table opens on an opaque surface without enter motion" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const choices = [_]types.ChoiceOption{
        .{ .id = "a", .label = "A" },
        .{ .id = "b", .label = "B" },
        .{ .id = "c", .label = "C" },
    };
    var anchor = fixtures.node("menu", .container, &fixtures.plain);
    anchor.language = "en";
    const rect: Rect = .{ .x = 10, .y = 20, .w = 150, .h = 32 };
    const screen: Rect = .{ .w = 800, .h = 600 };
    const theme = &tokens.dark_theme;
    const a = arena.allocator();
    const made = try options(a, theme, .liquid, &anchor, 5, rect, screen, &choices, "a");
    const style = made.list[0].style;
    try std.testing.expect(style.motion == null and style.origin == null);
    try std.testing.expect(style.paint.?.glass == null and style.paint.?.shadow == null);
    try std.testing.expectEqual(@as(usize, 5), made.list.len);
    try std.testing.expect(made.list[1].widget == .item);
    try std.testing.expectEqualStrings("en", made.list[1].language);
    try std.testing.expectEqual(@as(f32, 36), made.list[1].style.min_height);
    try std.testing.expectEqual(@as(f32, 36), made.list[1].style.height.?);
    try std.testing.expectEqual(@as(f32, 122), style.height.?);
    try std.testing.expect(!style.scroll_y);
    try std.testing.expect(made.list[1].style.paint == null);
    try std.testing.expect(made.list[2].style.paint == null);
    try std.testing.expectEqual(theme.accent, made.list[2].style.background);
    try std.testing.expectEqual(made.list[3].style, made.list[4].style);
    try std.testing.expect(made.list[3].style.paint == null);
    const many: [9]types.ChoiceOption = @splat(.{ .id = "x", .label = "X" });
    const long = try options(a, theme, .liquid, &anchor, 5, rect, screen, &many, null);
    try std.testing.expect(long.list[0].style.scroll_y);
    try std.testing.expectEqual(@as(f32, 280), long.list[0].style.height.?);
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
    const made = try tooltip(&tips, &tokens.dark_theme, &long, .{ 0, 0 }, .hint);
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
