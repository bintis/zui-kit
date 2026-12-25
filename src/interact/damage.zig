// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const tokens = @import("../tokens.zig");
const icons = @import("../icons.zig");
const units = @import("../units.zig");
const features = @import("../features.zig");
const controls = @import("../layout/controls.zig");
const layout = @import("../layout/layout.zig");
const root = @import("interact.zig");
const ptr = @import("pointer.zig");
const decoder = @import("../paint/paint.zig").decoder;
const stage = if (features.active.glass) @import("../glass/stage.zig") else struct {};

const Rect = units.Rect;
const Shadow = types.Shadow;
const Node = types.Node;
const none = types.none;
const log = std.log.scoped(.app);

const Open = struct {
    frame: u32 = none,
    end: u32 = 0,
    fade: [4]f32 = @splat(0),
    blur: f32 = 0,
    backdrop_blur: f32 = 0,
    clipped: bool = false,
    leaf: bool = false,
};
const Stack = struct { items: [24]Open = undefined, len: usize = 0 };

fn fadeLengths(p: *const types.Paint, r: Rect) [4]f32 {
    var out: [4]f32 = undefined;
    for (&out, 0..) |*v, n| {
        const span = if (n % 2 == 0) r.h else r.w;
        v.* = p.edge_fade[n] + p.edge_fade_percent[n] * span / 100;
    }
    return out;
}

fn scales(s: *const types.Style) bool {
    if (s.rotation != null or s.scale != null) return true;
    const m = s.motion orelse return false;
    inline for (.{ m.enter, m.exit }) |way| {
        if (way) |w| if (w.scale[0] != 1 or w.scale[1] != 1) return true;
    }
    const grows = if (m.hover) |h| h.grow[0] != 0 or h.grow[1] != 0 else false;
    return grows or m.layout != null or m.timeline != null;
}

pub fn urlsOf(node: *const Node) std.mem.SplitIterator(u8, .scalar) {
    const ground = if (node.style.paint) |p| p.image else null;
    const url = if (node.widget == .image) node.widget.image.url else ground orelse "";
    return std.mem.splitScalar(u8, url, 0);
}

pub fn again(i: *root.Interact) void {
    const hidden = if (@hasField(@TypeOf(i.win.*), "hidden")) i.win.hidden else false;
    const was = .{ i.arrival or hidden or !decoder.enabled, i.owed };
    i.arrival, i.owed = .{ false, true };
    if (!hidden) asks(i, i.scenes, false);
    if (i.arrival) {
        const since_us = (units.clock(.MONOTONIC) -| i.input_ns) / std.time.ns_per_us;
        log.info("covers read between two paints, {d} us after the input", .{since_us});
        i.win.requestFrame(0);
    }
    i.arrival, i.owed = .{ i.arrival or was[0], was[1] };
}

pub fn arrive(i: *root.Interact, urls: []const []const u8) void {
    var complete = false;
    for (urls) |wanted| {
        complete = complete or i.asked.contains(wanted);
        i.forget(wanted);
    }
    for (i.scenes) |sc| for (sc.list) |*node| {
        var shown = urlsOf(node);
        while (shown.next()) |url| {
            complete = complete and (i.asked.get(url) orelse true);
            for (urls) |wanted| i.arrival = i.arrival or std.mem.eql(u8, url, wanted);
        }
    };
    if (!i.arrival or !complete) return;
    if (!i.used or i.gap_ns != std.math.maxInt(u64)) return;
    i.win.draw_now = true;
    const since_us = (units.clock(.MONOTONIC) -| i.input_ns) / std.time.ns_per_us;
    if (since_us < std.time.us_per_s) log.info("covers in {d} us after the press", .{since_us});
}

pub fn missing(i: *root.Interact, scene: u32, node: *const Node) void {
    var urls = urlsOf(node);
    const url = while (urls.next()) |each| {
        if (each.len == 0) return;
        if (i.painter.pictureSize(each) != null) return i.forget(each);
        if (!(i.asked.get(each) orelse break each)) return;
    } else return;
    const copy = i.gpa.dupe(u8, url) catch return;
    const absent = !i.sink.picture(i.sink.context, scene, url);
    i.asked.put(i.gpa, copy, absent) catch return i.gpa.free(copy);
    if (!absent) return;
    i.arrival = i.arrival or (i.owed and i.painter.pictureSize(url) != null);
    missing(i, scene, node);
}

fn asks(i: *root.Interact, scenes: []const root.Scene, shut: bool) void {
    for ([_]bool{ false, true }) |ahead| for (scenes) |sc| {
        if (i.passing and i.drag.axis != null and onScene(i.press, sc.id)) continue;
        for (sc.list[0..sc.boxes.len], sc.boxes) |*node, *box| {
            if (!box.shown or box.hidden or box.ahead != ahead) continue;
            const named = urlsOf(node).buffer.len != 0;
            if (named and ((ahead and i.hopped) or putsOff(i, ahead))) {
                i.hopped = true;
                if (ahead) return;
            }
            if (!i.hopped and !shut) missing(i, sc.id, node) else if (!reads(i, node)) {
                if (shut) i.hopped, i.painter.left_ns = .{ true, i.painter.covers_until_ns };
                break;
            }
        }
    };
}

fn runs(i: *const root.Interact) bool {
    const lead_ns = i.layout.lead_ns;
    return i.glided_ns == i.input_ns or i.gap_ns <= lead_ns + lead_ns / 2;
}

fn putsOff(i: *const root.Interact, ahead: bool) bool {
    if (!i.painter.answers) return false;
    const drags = i.drag.axis != null;
    if (!ahead and (drags or i.gap_ns > i.layout.lead_ns / 2 * 3)) return false;
    const share: u64 = if (drags or runs(i)) 10 else 5;
    const room_ns = if (ahead) ptr.covers_ns / share else ptr.spread_ns;
    const ran_ns = units.clock(.MONOTONIC) -| i.painter.begun_ns;
    return ran_ns -% room_ns < ptr.covers_ns;
}

fn reads(i: *root.Interact, node: *const Node) bool {
    const p = i.painter;
    var urls = urlsOf(node);
    while (urls.next()) |url| {
        if (url.len == 0 or p.pictureSize(url) != null) return true;
        const now_ns = units.clock(.MONOTONIC);
        const late = now_ns -| i.input_ns >= ptr.covers_ns;
        const room_ns = @min(p.begun_ns +| ptr.spread_ns, i.input_ns +| ptr.answer_ns);
        if (late or now_ns >= @max(p.begun_ns +| ptr.covers_ns / 20, room_ns)) return false;
        const from: usize = if (std.mem.startsWith(u8, url, "file://")) 7 else 0;
        if (!p.pictureRead(url, url[from..])) continue;
        i.arrival = i.arrival or i.owed;
        return true;
    }
    return true;
}

pub fn keepAsks(i: *root.Interact, list: []const Node) void {
    const q, const to = i.painter.covers orelse return;
    for (list) |*node| {
        var urls = urlsOf(node);
        while (urls.next()) |url| if (i.asked.contains(url)) q.renew(to, decoder.hashOf(url));
    }
}

pub fn owe(i: *root.Interact) void {
    if (!i.hopped or !i.painter.drawn()) return;
    i.hopped, i.owed = .{ false, true };
}

pub fn askLeft(i: *root.Interact) void {
    if (!i.owed or i.arrival) return;
    const begun_ns = i.painter.begun_ns;
    i.painter.begun_ns = units.clock(.MONOTONIC);
    askAll(i, i.scenes);
    i.painter.begun_ns = begun_ns;
    i.owed = false;
}

pub fn readAhead(i: *root.Interact) void {
    defer i.leapt = false;
    if (i.leapt or !i.owed or i.down or !runs(i)) return;
    const p = i.painter;
    const held = .{ p.begun_ns, p.answers };
    p.begun_ns, p.answers = .{ units.clock(.MONOTONIC), false };
    const room_ns = ptr.covers_ns / 4;
    const next_ns = i.input_ns +| i.layout.lead_ns -| room_ns;
    i.owed = !readUntil(i, @min(p.begun_ns + room_ns, next_ns));
    p.begun_ns, p.answers = held;
}

fn readUntil(i: *root.Interact, until_ns: u64) bool {
    for ([_]bool{ false, true }) |ahead| for (i.scenes) |sc| {
        for (sc.list[0..sc.boxes.len], sc.boxes) |*node, *box| {
            if (!box.shown or box.hidden or box.ahead != ahead) continue;
            const named = ahead and controls.labelled(node);
            if (!named and urlsOf(node).buffer.len == 0) continue;
            if (units.clock(.MONOTONIC) >= until_ns) return false;
            if (named) shapeOne(i, node, box);
            missing(i, sc.id, node);
        }
    };
    return true;
}

fn shapeOne(i: *root.Interact, node: *const Node, box: *const layout.Box) void {
    if (node.widget == .text_area) return;
    i.texts.postAs(box.text, node.label, controls.textRect(node, box), &controls.textStyle(node));
}

fn shapeAll(i: *root.Interact, sc: root.Scene) void {
    for (sc.list[0..sc.boxes.len], sc.boxes) |*node, *box| {
        if (!box.shown or box.hidden or box.ahead or !controls.labelled(node)) continue;
        shapeOne(i, node, box);
    }
}

pub fn heldDown(i: *root.Interact, zoom: f32, until_ns: u64) bool {
    const p = i.painter;
    if (!i.down or zoom == p.zoom) {
        i.scaled = @splat(0);
        return i.down;
    }
    const scale = p.scale;
    defer p.scale = scale;
    p.scale = scale / p.zoom * zoom;
    if (i.scaled[0] != zoom) {
        i.texts.foreseen = i.texts.turn;
        for (i.scenes) |sc| shapeAll(i, sc);
        i.scaled[0] = zoom;
    }
    if (i.scaled[1] != zoom and iconsAhead(i, until_ns)) i.scaled[1] = zoom;
    return true;
}

fn iconsAhead(i: *root.Interact, until_ns: u64) bool {
    const p = i.painter;
    p.icon_scale = p.scale;
    defer p.icon_scale = 0;
    for (i.scenes) |sc| for (sc.list[0..sc.boxes.len], sc.boxes) |*node, *box| {
        if (!box.shown or box.hidden or box.ahead) continue;
        if (units.clock(.MONOTONIC) >= until_ns) return false;
        controls.iconOf(p, node, box.rect);
    };
    return true;
}

fn askAll(i: *root.Interact, scenes: []const root.Scene) void {
    const shut = i.painter.isShut(i.painter.begun_ns);
    const work = &@TypeOf(i.painter.*).work;
    work[4] -%= units.clock(.THREAD_CPUTIME_ID);
    const held = &i.painter.canvas.atlas.textures;
    for (scenes) |sc| for (sc.list[0..sc.boxes.len], sc.boxes) |*node, *box| {
        var urls = urlsOf(node);
        if (!box.shown or box.hidden or urls.buffer.len == 0) continue;
        while (urls.next()) |url| if (held.picture(url, held.building) != null) break;
    };
    asks(i, scenes, shut);
    work[4] +%= units.clock(.THREAD_CPUTIME_ID);
}

fn above(frames: []const layout.Frame, from: u32, frame: u32) bool {
    var at = from;
    while (at != none) : (at = frames[at].parent) if (at == frame) return true;
    return false;
}

fn reach(i: *root.Interact, sc: root.Scene, stack: *Stack, n: usize, frame: u32) void {
    while (stack.len > 0) {
        const last = stack.items[stack.len - 1];
        if (last.frame == none) {
            if (n < last.end) break;
            if (last.leaf)
                i.painter.leafEnd(last.fade)
            else
                i.painter.layerEnd(last.fade, last.blur, last.backdrop_blur);
            if (last.clipped) i.painter.restore();
        } else {
            if (above(sc.frames, frame, last.frame)) break;
            i.painter.restore();
        }
        stack.len -= 1;
    }
    var inner: u32 = none;
    for (stack.items[0..stack.len]) |e| inner = if (e.frame != none) e.frame else inner;
    var path: [24]u32 = undefined;
    var count: usize = 0;
    var at = frame;
    while (at != none and at != inner and count < path.len) : (at = sc.frames[at].parent) {
        path[count] = at;
        count += 1;
    }
    while (count > 0 and stack.len < stack.items.len) {
        count -= 1;
        const f = sc.frames[path[count]];
        i.painter.group(f.tag, f.clip, f.round, f.pivot, f.exit);
        stack.items[stack.len] = .{ .frame = path[count] };
        stack.len += 1;
    }
}

fn scrolls(node: *const Node) bool {
    return node.style.scroll_x or node.style.scroll_y or node.widget == .popup;
}

fn bare(node: *const Node, box: *const layout.Box) bool {
    const s = node.style;
    const empty = switch (node.widget) {
        .container, .surface, .gesture, .drag_region => true,
        .text => node.label.len == 0,
        else => false,
    };
    const blank = s.paint == null and !(s.border > 0) and !(s.background[3] > 0);
    return empty and blank and !box.sheet and box.own == box.frame;
}

fn onScene(ref: ?root.Ref, id: u32) bool {
    return if (ref) |r| r.scene == id else false;
}

fn nodeState(
    i: *const root.Interact,
    sc: root.Scene,
    n: usize,
    has_hover: bool,
    press: ?root.Hit,
) controls.State {
    const node = &sc.list[n];
    var state = i.stateOf(sc.id, node.id);
    const inked = has_hover and if (node.style.paint) |pt| pt.hover_ink != null else false;
    const rev = press != null and if (node.style.motion) |m| m.hover != null else false;
    const plate = rev and node.widget == .container and node.style.background[3] > 0;
    var up = node.parent;
    const kin = up != none and sc.list[up].widget != .window_list and sc.list[up].widget != .popup;
    const near: root.Hit = .{ .s = if (press) |h| h.s else 0, .n = up };
    state.pressed = state.pressed or (plate and kin and ptr.within(near, sc.list[up].end, press));
    while ((inked or plate) and up != none) : (up = sc.list[up].parent) {
        const owner = &sc.list[up];
        const owner_state = i.stateOf(sc.id, owner.id);
        state.hovered = state.hovered or (inked and owner_state.hovered);
        state.pressed = state.pressed or (plate and owner_state.pressed);
        if (owner.widget != .container and owner.widget != .text) break;
    }
    return state;
}

fn drawBar(i: *root.Interact, sc: root.Scene, stack: *Stack, n: usize) void {
    const node = &sc.list[n];
    const box = &sc.boxes[n];
    reach(i, sc, stack, n, box.frame);
    i.painter.save();
    if (box.local.w < layout.unbounded.w) i.painter.clip(box.local, 0);
    const e = i.layout.find(sc.id, node.id);
    const glides = if (e) |m| m.glide[0].active or m.glide[1].active else false;
    const shows = i.layout.touch.hover or i.touch.mode == .scroll or glides;
    const tag = if (shows) i.layout.barTag(sc.id, node.id) else null;
    controls.bars(i.painter, i.texts, node, box, tag);
    i.painter.restore();
}

fn frameEdge(
    i: *root.Interact,
    sc: root.Scene,
    rim: Rect,
    round: @Vector(4, f32),
    first: bool,
    panel: bool,
) void {
    const look = i.painter.look;
    const border = i.painter.theme.border;
    const top: Rect = .{ .x = rim.x, .y = rim.y, .w = rim.w, .h = 1 };
    if (first) if (look.shadows.edge) |edge| i.painter.fill(top, @splat(0), edge.color);
    const seam_x = if (sc.shape.rim == .start) rim.x + rim.w - 1 else rim.x;
    const seam: Rect = .{ .x = seam_x, .y = rim.y, .w = 1, .h = rim.h };
    if (first and look.seam and sc.shape.rim != .none) i.painter.fill(seam, @splat(0), border);
    if (panel) i.painter.restore();
    if (first and panel) i.painter.outline(rim, round, border, 1);
}

fn pose(i: *root.Interact, sc: root.Scene, area: Rect) void {
    const tag = layout.tagOf(sc.id, "scene.pose", 3);
    const size: [2]f32 = @splat(sc.shape.scale);
    const middle = [6]f32{ 1, 0, 0, 1, area.x + area.w / 2, area.y + area.h / 2 };
    i.painter.group(tag, null, 0, middle, null);
    i.layout.motions.append(i.layout.gpa, .{
        .tag = tag,
        .property = .scale,
        .to = size,
        .from = size,
        .transition = tokens.motion.tint,
        .at_ns = i.painter.begun_ns,
    }) catch {};
}

fn walk(i: *root.Interact, sc: root.Scene, lo: i32, end: i32) void {
    const low = lo < tiers[2][0];
    const turned = low and sc.shape.scale != 1;
    const shaded = low and sc.shape.shade > 0;
    const posed = turned or shaded;
    if (posed and lo == tiers[1][0]) return;
    const hi = if (posed) tiers[2][0] else end;
    var layer: i32 = std.math.maxInt(i32);
    for (sc.boxes) |b| if (b.shown and !b.hidden and b.layer >= lo and b.layer < hi) {
        if (b.layer < layer) layer = b.layer;
    };
    if (layer == std.math.maxInt(i32)) return;
    const area = sc.boxes[0].clip;
    if (turned) pose(i, sc, area);
    defer if (turned) i.painter.restore();
    const shade: units.Color = .{ 0, 0, 0, sc.shape.shade };
    defer if (shaded) i.painter.fill(area, @splat(sc.shape.round), shade);
    const framed = sc.boxes.len != 0 and (sc.shape.round > 0 or sc.shape.rim != .none);
    const panel = framed and sc.shape.round > 0 and lo < 100000;
    const rim = if (framed) sc.boxes[0].rect else Rect{};
    const round: @Vector(4, f32) = @splat(sc.shape.round);
    const first = framed and lo == std.math.minInt(i32);
    if (first and sc.shape.lifted) i.painter.shadow(rim, round, i.painter.look.shadows.float);
    const poured = if (comptime features.active.glass)
        first and stage.panel(i.painter, &sc.list[0], rim, round)
    else
        false;
    if (panel) {
        i.painter.save();
        i.painter.clip(rim, sc.shape.round);
    }
    defer if (framed) frameEdge(i, sc, rim, round, first and !poured, panel);
    const arranged = i.layout.scenes.getPtr(sc.id);
    const hover_at = if (arranged) |p| p.hover else none;
    const focus_at = if (arranged) |p| p.focus else none;
    const held = i.down and i.drag.axis == null and i.drag.head == null and !i.drag.local;
    const has_hover = onScene(i.hover, sc.id);
    const has_focus = onScene(i.focus_ref, sc.id);
    const ref = if (held and onScene(i.press, sc.id)) i.press else i.released;
    const pressed = if (onScene(ref, sc.id)) i.findRef(ref) else null;
    const any_state = has_hover or pressed != null or has_focus;
    const flat = i.painter.look.material == .flat;
    while (true) {
        var next: ?i32 = null;
        var header: ?usize = null;
        var bars: [2]usize = .{ 0, 0 };
        var stack: Stack = .{};
        for (sc.list, sc.boxes, 0..) |*node, *box, n| {
            if (header) |at| if (n >= sc.list[at].end) {
                heads(i, sc, &stack, n, at);
                header = null;
            };
            if (!box.shown or box.hidden) continue;
            if (box.layer != layer) {
                const later = box.layer > layer and box.layer < hi;
                const sooner = if (next) |soonest| box.layer < soonest else true;
                if (later and sooner) next = box.layer;
                continue;
            }
            reach(i, sc, &stack, n, box.frame);
            if (scrolls(node)) bars = .{ if (bars[1] == 0) n else bars[0], n + 1 };
            if (flat and bare(node, box)) {
                const now: controls.State = if (any_state) i.stateOf(sc.id, node.id) else .{};
                if (!now.pressed and !now.ring) continue;
            }
            const fade: [4]f32 = if (node.style.paint) |p| fadeLengths(p, box.rect) else @splat(0);
            const widest = @reduce(.Max, @as(@Vector(4, f32), fade));
            const blur = if (node.style.paint) |p| p.blur * i.painter.blur_scale else 0;
            const backdrop = if (node.style.paint) |p|
                p.backdrop_blur * i.painter.blur_scale
            else
                0;
            const toned = if (node.style.paint) |p| p.tone else null;
            const clipped = box.local.w < layout.unbounded.w;
            const need_layer = @max(@max(widest, blur), backdrop) > 0 or toned != null;
            const faded = stack.len < stack.items.len and need_layer;
            if (faded) {
                if (clipped) {
                    i.painter.save();
                    i.painter.clip(box.local, box.round);
                }
                const rad: f32 = if (backdrop > 0) node.style.radius else 0;
                i.painter.layerBegin(box.rect, rad, toned orelse .{ 1, 1 });
                stack.items[stack.len] = .{
                    .end = node.end,
                    .fade = fade,
                    .blur = blur,
                    .backdrop_blur = backdrop,
                    .clipped = clipped,
                    .leaf = node.end <= n + 1 and @max(blur, backdrop) <= 0 and !scales(node.style),
                };
                stack.len += 1;
            }
            var state: controls.State = if (any_state)
                nodeState(i, sc, n, has_hover, pressed)
            else
                .{};
            const grows = node.style.focus_width != null;
            state.hovered = state.hovered or (grows and hover_at > n and hover_at < node.end);
            state.focused = state.focused or (grows and focus_at > n and focus_at < node.end);
            const grown = box.own != box.frame;
            @TypeOf(i.painter.*).work[9] += 1;
            @TypeOf(i.painter.*).work[10] += @intFromBool(box.ahead);
            i.painter.save();
            if (box.local.w < layout.unbounded.w) i.painter.clip(box.local, box.round);
            if (grown) {
                const own = sc.frames[box.own];
                i.painter.group(own.tag, null, 0, own.pivot, null);
            }
            const edit = if (has_focus) i.editOf(sc.id, node) else null;
            if (node.widget == .range and !i.layout.touch.hover) state.hovered = true;
            if (box.ahead) i.texts.ahead, i.painter.beyond = .{ true, true };
            controls.draw(i.painter, i.texts, sc.id, sc.list, sc.boxes, n, state, edit);
            if (box.ahead) i.texts.ahead, i.painter.beyond = .{ false, false };
            if (grown) i.painter.restore();
            i.painter.restore();
            if (node.widget == .window_list and node.widget.window_list.columns.len > 0) header = n;
        }
        if (header) |at| heads(i, sc, &stack, sc.list.len, at);
        const lo_bar, const hi_bar = bars;
        for (sc.list[lo_bar..hi_bar], sc.boxes[lo_bar..hi_bar], lo_bar..) |*node, *box, n| {
            if (box.shown and !box.hidden and box.layer == layer and scrolls(node)) {
                drawBar(i, sc, &stack, n);
            }
        }
        reach(i, sc, &stack, sc.list.len, none);
        if (lo == std.math.minInt(i32) and layer == 0 and sc.list.len != 0 and
            sc.list[0].widget == .window_surface and sc.list[0].style.background[3] == 0)
        {
            var veil = i.painter.theme.veil;
            if (veil[3] > 0 and veil[3] < 1) {
                veil[3] *= i.painter.backdrop;
                i.painter.fill(sc.boxes[0].rect, @splat(0), veil);
            }
        }
        layer = next orelse break;
    }
}

pub const band = layout.head_band;
pub const most = 32;
const mark_down = [_][2]f32{ .{ 0.25, 0.375 }, .{ 0.5, 0.625 }, .{ 0.75, 0.375 } };
const mark_up = [_][2]f32{ .{ 0.25, 0.625 }, .{ 0.5, 0.375 }, .{ 0.75, 0.625 } };

pub fn cells(sc: root.Scene, at: usize, out: *[most]u32) usize {
    const list = &sc.list[at];
    const wanted = @min(list.widget.window_list.columns.len, most);
    var count: usize = 0;
    for (sc.list[at + 1 .. list.end], sc.boxes[at + 1 .. list.end], at + 1..) |*cell, *cb, n| {
        if (count == wanted) break;
        const mark = std.mem.indexOf(u8, cell.id, "cell-") orelse continue;
        const digits = mark + 5;
        var end = digits;
        while (end < cell.id.len and std.ascii.isDigit(cell.id[end])) end += 1;
        if (end == digits or end == cell.id.len or cell.id[end] != '@' or !cb.shown) continue;
        out[count] = @intCast(n);
        count += 1;
    }
    return count;
}

fn heads(i: *root.Interact, sc: root.Scene, stack: *Stack, n: usize, at: usize) void {
    const list = &sc.list[at];
    const box = &sc.boxes[at];
    reach(i, sc, stack, n, box.frame);
    const columns = list.widget.window_list.columns;
    const theme = &i.painter.theme;
    var ts = controls.headStyle(list);
    i.painter.save();
    defer i.painter.restore();
    i.painter.clip(box.rect, 0);
    const top = box.rect.y + layout.padEdges(list.style)[0] - box.scroll[1];
    const owner = if (i.down) i.press else i.hover;
    const head = if (root.Interact.is(owner, sc.id, list.id)) i.drag.head else null;
    const dropping = i.down and i.drag.active and head != null and !head.?.edge;
    var found: [most]u32 = undefined;
    const count = cells(sc, at, &found);
    var glow: Shadow = .{ .color = theme.accent_line, .offset = @splat(0), .blur = 8, .spread = 0 };
    const radii: @Vector(4, f32) = @splat(0.5);
    const tint = tokens.motion.tint;
    const base = layout.tagOf(sc.id, list.id, 0) ^ @as(u32, @bitCast(top));
    var end: f32 = 0;
    for (found[0..count], columns[0..count], 0..) |cell, column, k| {
        const r = sc.boxes[cell].rect;
        end = r.x + r.w;
        const here = if (head) |h| h.slot == k else false;
        const lit = here or column.sort >= 2;
        ts.color = if (lit) theme.text_secondary else theme.muted;
        if (dropping and here) ts.color[3] *= 0.4;
        const name = column.label;
        const sorted = column.sort >= 2;
        const room = if (sorted) @max(r.w - 16, 0) else r.w;
        i.texts.draw(name, .{ .x = r.x, .y = top, .w = room, .h = band }, &ts);
        if (sorted) {
            const left = r.x + @min(i.texts.measure(name, room, &ts)[0], room) + 4;
            const mark: Rect = .{ .x = left, .y = top + (band - 12) / 2, .w = 12, .h = 12 };
            const points: []const [2]f32 = if (column.sort == 2) &mark_up else &mark_down;
            i.painter.polyline(points, mark, ts.color, 1.2);
        }
        const rule: Rect = .{ .x = end + 3, .y = top + 6, .w = 1, .h = band - 12 };
        const edged = here and head.?.edge;
        var col = if (edged) theme.accent else theme.border;
        col[3] *= if (edged) 1 else if (head != null) 0.45 else 0;
        const tag = base +% @as(u32, @intCast(k)) *% 2;
        if (edged) {
            i.painter.eased(tag +% 1, tint);
            i.painter.shadow(rule, radii, glow);
        }
        i.painter.eased(tag, tint);
        i.painter.fill(rule, radii, col);
        i.painter.eased(0, null);
    }
    if (!dropping or count == 0) return;
    const x = -7 + if (i.drag.to < count) sc.boxes[found[i.drag.to]].rect.x else end;
    const drop: Rect = .{ .x = x, .y = top + 4, .w = 2, .h = band - 8 };
    const round: @Vector(4, f32) = @splat(1);
    glow.blur = 10;
    i.painter.shadow(drop, round, glow);
    i.painter.fill(drop, round, theme.accent);
}

fn dragLine(i: *root.Interact) void {
    if (!i.drag.active) return;
    const h = i.findRef(i.drag.drop) orelse return;
    const sc = i.scenes[h.s];
    const b = sc.boxes[h.n].rect;
    const vertical = sc.list[h.n].style.drag_drop.?.target.? == .vertical;
    const line: Rect = if (vertical)
        .{ .x = b.x, .y = if (i.drag.after) b.y + b.h - 1 else b.y - 1, .w = b.w, .h = 2 }
    else
        .{ .x = if (i.drag.after) b.x + b.w - 1 else b.x - 1, .y = b.y, .w = 2, .h = b.h };
    i.painter.save();
    i.painter.clip(sc.boxes[h.n].clip, 0);
    i.painter.fill(line, @splat(0), sc.list[h.n].style.foreground);
    i.painter.restore();
}

const tiers = [_][2]i32{
    .{ std.math.minInt(i32), 1000 },
    .{ 1000, 100000 },
    .{ 100000, std.math.maxInt(i32) },
};

fn turnStage(i: *root.Interact) void {
    if (comptime features.active.glass) {
        if (i.painter.stage.turn(i.painter.gpa)) i.arrival = true;
    }
}

const scrim: [4]f32 = .{ 0, 0, 0, 0.45 };

fn scrimOf(i: *root.Interact, k: usize, s: usize) void {
    if (i.layout.touch.popups != .sheet) return;
    const at: [2]usize = for (i.scenes, 0..) |sc, n| {
        if (sc.boxes.len == 0) continue;
        const b = sc.boxes[0];
        if (!b.sheet or !b.shown or b.hidden) continue;
        break .{ for (tiers, 0..) |tier, t| {
            if (b.layer < tier[1]) break t;
        } else tiers.len - 1, n };
    } else if (k == 2 and s == 0 and ptr.openPopup(i) != null) .{ 2, 0 } else return;
    if (at[0] == k and at[1] == s) i.painter.fill(i.layout.screen, @splat(0), scrim);
}

pub fn paintAll(i: *root.Interact) bool {
    const was = units.meter.enter(.paint);
    defer _ = units.meter.enter(was);
    if (ptr.waitsRows(i)) return false;
    const begun_ns = i.layout.paced;
    i.layout.paced = 0;
    const dirty = i.dirty;
    i.dirty = @splat(.{});
    const a: usize = @intFromBool(!(dirty[0].w > 0) and dirty[1].w > 0);
    const b: usize = a + @intFromBool(dirty[0].w > 0) + @intFromBool(dirty[1].w > 0);
    const p = i.painter;
    const alone = i.turn == .tip;
    i.turn = if (alone) .owed else .whole;
    p.sparse, p.scene = .{ i.layout.due == std.math.inf(f64), p.canvas.scene(1) };
    defer p.scene = p.canvas.scene(0);
    if (!p.begin(dirty[a..b])) return false;
    const asked_ns = @max(i.input_ns, i.hover_ns);
    p.covers_until_ns = @min(p.covers_until_ns, asked_ns +| ptr.answer_ns);
    const late = p.begun_ns -| i.input_ns >= ptr.covers_ns;
    i.hopped = i.hopped or (late and begun_ns != 0 and i.drag.axis != null);
    const pages = i.scenes[0..root.pagesOf(i.scenes)];
    i.owed = false;
    const tapped = i.gap_ns == std.math.maxInt(u64) and i.glided_ns != i.input_ns;
    if (tapped and p.answers and !alone) for (pages) |sc| shapeAll(i, sc);
    askAll(i, if (alone) i.scenes[pages.len..] else i.scenes);
    for (i.scenes[pages.len..]) |sc| for (tiers) |tier| walk(i, sc, tier[0], tier[1]);
    if (alone) {
        if (p.present(i.layout.motions.items)) i.layout.motions.clearRetainingCapacity();
        i.arrival = true;
        return p.drawn();
    }
    p.endScene();
    for (i.layout.motions.items) |m| p.animate(m) catch {};
    p.scene = p.canvas.scene(0);
    p.scene.begin();
    var tops: [32]i32 = @splat(std.math.maxInt(i32));
    for (pages[0..@min(pages.len, tops.len)], 0..) |sc, s| {
        tops[s] = std.math.minInt(i32);
        for (sc.boxes) |*box| if (box.shown and !box.hidden) {
            tops[s] = @max(tops[s], box.layer);
        };
    }
    for (tiers, 0..) |tier, k| for (pages, 0..) |sc, s| {
        scrimOf(i, k, s);
        if (s >= tops.len or tops[s] >= tier[0]) walk(i, sc, tier[0], tier[1]);
    };
    dragLine(i);
    if (p.present(i.layout.motions.items)) {
        i.layout.motions.clearRetainingCapacity();
    } else i.arrival = true;
    owe(i);
    turnStage(i);
    if (!i.waiting) i.touchRef(i.released);
    if (i.painter.drawn() and !i.waiting) i.assign(&i.released, 0, null);
    return i.painter.drawn();
}

const fixtures = @import("../fixtures.zig");

test "an absent picture is asked once until a retry asks with no paint, a failed one is not" {
    const Painter = @import("../paint/paint.zig").Painter;
    const Count = struct {
        asked: u32 = 0,
        found: bool = false,
        into: ?*Painter = null,
        fn outcome(_: *anyopaque, _: u32, _: *const Node, _: root.Outcome) void {}
        fn key(_: *anyopaque, _: @import("../window/window.zig").Key) bool {
            return false;
        }
        fn picture(context: *anyopaque, _: u32, url: []const u8) bool {
            const count: *@This() = @ptrCast(@alignCast(context));
            count.asked += 1;
            const p = count.into orelse return count.found;
            p.canvas.atlas.textures.pictures.put(std.testing.allocator, url, .{
                .texture = 0,
                .layer = 0,
                .width = 1,
                .height = 1,
                .side = 1,
                .levels = 1,
            }) catch {};
            return false;
        }
    };
    var canvas: @typeInfo(@FieldType(Painter, "canvas")).pointer.child = undefined;
    var atlas: @typeInfo(@FieldType(@TypeOf(canvas), "atlas")).pointer.child = undefined;
    atlas.textures.pictures = .empty;
    defer atlas.textures.pictures.deinit(std.testing.allocator);
    canvas.atlas = &atlas;
    var painter: Painter = undefined;
    painter.canvas = &canvas;
    var count: Count = .{};
    var i: root.Interact = undefined;
    i.gpa = std.testing.allocator;
    i.asked = .empty;
    i.arrival, i.passing, i.hopped, i.owed = .{ false, false, false, false };
    var events: @import("loop").Loop = try .init(i.gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    i.win = &win;
    defer {
        var it = i.asked.keyIterator();
        while (it.next()) |k| i.gpa.free(k.*);
        i.asked.deinit(i.gpa);
    }
    i.painter = &painter;
    i.sink = .{
        .context = &count,
        .outcome = Count.outcome,
        .key = Count.key,
        .picture = Count.picture,
    };
    const widget: types.Widget = .{ .image = .{
        .url = "/images/absent.512",
        .alt = "",
        .flip_y = false,
        .opacity = 1,
    } };
    const list = [_]Node{fixtures.node("art", widget, &fixtures.plain)};
    const boxes = [_]layout.Box{fixtures.box(0, 0, 10, 10, 0)};
    i.scenes = &.{.{ .id = 1, .list = &list, .boxes = &boxes }};
    missing(&i, 1, &list[0]);
    missing(&i, 1, &list[0]);
    try std.testing.expectEqual(@as(u32, 1), count.asked);
    i.bare, i.lack_ns = .{ true, units.clock(.MONOTONIC) };
    try std.testing.expectEqual(i.lack_ns + ptr.bare_ns, i.heldUntil().?);
    i.retry();
    try std.testing.expect(!i.bare);
    try std.testing.expectEqual(@as(u32, 2), count.asked);
    try std.testing.expectEqual(!decoder.enabled, i.arrival);
    count.found = true;
    i.retry();
    try std.testing.expectEqual(false, i.asked.get("/images/absent.512").?);
    if (@hasField(@TypeOf(win), "hidden")) {
        win.hidden = true;
        i.asked.getPtr("/images/absent.512").?.* = true;
        i.retry();
        try std.testing.expect(i.arrival and count.asked == 3);
        win.hidden = false;
    }
    const broken: types.Widget = .{ .image = .{
        .url = "/images/broken.512",
        .alt = "",
        .flip_y = false,
        .opacity = 1,
    } };
    const other = fixtures.node("bad", broken, &fixtures.plain);
    missing(&i, 1, &other);
    i.retry();
    missing(&i, 1, &other);
    try std.testing.expectEqual(@as(u32, 4), count.asked);
    i.arrival, i.owed, painter.answers = .{ false, true, false };
    askLeft(&i);
    try std.testing.expect(!i.arrival and !i.owed);
    i.forget("/images/absent.512");
    try i.asked.put(i.gpa, try i.gpa.dupe(u8, "/images/absent.512"), true);
    count.into, win.frame_wanted = .{ &painter, false };
    i.retry();
    try std.testing.expect(i.arrival and !i.owed and win.frame_wanted);
}

test "a small picture shows until the large one arrives, and the change damages only its box" {
    const zui = @import("zui");
    const gpa = std.testing.allocator;
    const Host = struct {
        asked: [2][]const u8 = undefined,
        count: usize = 0,
        fn outcome(_: *anyopaque, _: u32, _: *const Node, _: root.Outcome) void {}
        fn key(_: *anyopaque, _: @import("../window/window.zig").Key) bool {
            return false;
        }
        fn picture(context: *anyopaque, _: u32, url: []const u8) bool {
            const host: *@This() = @ptrCast(@alignCast(context));
            host.asked[host.count] = url;
            host.count += 1;
            return std.mem.endsWith(u8, url, ".128");
        }
    };
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1000, .height = 600, .scale = 1 });
    const atlas = canvas.atlas;
    const target = canvas.target;
    const pictures = &atlas.textures.pictures;
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = gpa,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(gpa),
        .trace = false,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    var host: Host = .{};
    var i = fixtures.interact(gpa, .{
        .painter = &painter,
        .layout = &l,
        .sink = .{
            .context = &host,
            .outcome = Host.outcome,
            .key = Host.key,
            .picture = Host.picture,
        },
    });
    defer {
        var it = i.asked.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        i.asked.deinit(gpa);
    }
    const large = "/images/a.512";
    const small = "/images/a.128";
    const lit: types.Style = .{ .background = .{ 0.8, 0.6, 0.2, 1 } };
    const cover: types.Widget = .{ .image = .{ .url = large ++ "\x00" ++ small } };
    const list = [_]Node{
        fixtures.node("cover", cover, &fixtures.plain),
        fixtures.node("title", .container, &lit),
    };
    const boxes = [_]layout.Box{ fixtures.box(20, 30, 60, 60, 0), fixtures.box(90, 30, 9, 9, 0) };
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    i.scenes = &scenes;
    painter.answers, i.gap_ns = .{ true, 0 };
    painter.begun_ns = units.clock(.MONOTONIC) -| std.time.ns_per_ms;
    asks(&i, &scenes, false);
    try std.testing.expect(i.hopped and host.count == 0);
    i.hopped, i.owed, painter.answers = .{ false, true, false };
    l.lead_ns = std.math.maxInt(u64);
    readAhead(&i);
    try std.testing.expect(!i.owed and host.count == 2);
    for ([_][]const u8{ "", small, large }) |arrived| {
        if (arrived.len != 0) {
            if (pictures.getPtr(small)) |old| old.seen = @splat(0);
            const pixels: zui.Pixels = .{
                .format = .rgba8,
                .width = 1,
                .height = 1,
                .bytes = &.{ 9, 9, 9, 255 },
            };
            try atlas.textures.store(arrived, pixels, false);
            pictures.getPtr(arrived).?.ready = true;
            i.arrival = false;
            arrive(&i, &.{arrived});
            try std.testing.expect(i.arrival);
        }
        target.damaged = 0;
        try std.testing.expect(painter.begin(&.{}));
        asks(&i, &scenes, false);
        for (tiers) |tier| for (i.scenes) |sc| walk(&i, sc, tier[0], tier[1]);
        painter.scene.end();
        try std.testing.expect(!painter.scene.failed);
        canvas.damageAll();
        if (arrived.len == 0) continue;
        try std.testing.expect(pictures.get(arrived).?.seen[0] != 0);
        try std.testing.expect(!target.whole);
        try std.testing.expectEqual(1, target.damaged);
        const got = target.damage[0];
        const seen = [4]i64{ got.offset.x, got.offset.y, got.extent.width, got.extent.height };
        try std.testing.expectEqual([4]i64{ 20, 30, 60, 60 }, seen);
    }
    try std.testing.expectEqual(0, pictures.get(small).?.seen[0]);
    try std.testing.expectEqual(2, host.count);
    try std.testing.expectEqualStrings(large, host.asked[0]);
    try std.testing.expectEqualStrings(small, host.asked[1]);
}

test "an arrived picture asks for a new paint only when a node shows its url" {
    const img_a: types.Widget = .{ .image = .{
        .url = "/images/a.256",
        .alt = "",
        .flip_y = false,
        .opacity = 1,
    } };
    const img_b: types.Widget = .{ .image = .{
        .url = "/images/b.256",
        .alt = "",
        .flip_y = false,
        .opacity = 1,
    } };
    const list = [_]Node{
        fixtures.node("a", img_a, &fixtures.plain),
        fixtures.node("b", img_b, &fixtures.plain),
    };
    var boxes = [_]layout.Box{ fixtures.box(0, 0, 10, 10, 0), fixtures.box(40, 0, 10, 10, 0) };
    var i: root.Interact = undefined;
    i.gpa = std.testing.allocator;
    i.asked = .empty;
    i.arrival = false;
    i.scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }};
    arrive(&i, &.{"/images/none"});
    try std.testing.expect(!i.arrival);
    arrive(&i, &.{"/images/a.256"});
    try std.testing.expect(i.arrival);
    var events: @import("loop").Loop = try .init(i.gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    defer i.asked.deinit(i.gpa);
    const urls = [_][]const u8{ "/images/a.256", "/images/b.256" };
    for ([_]u64{ 0, std.math.maxInt(u64) }) |gap_ns| {
        i.win, i.used, i.gap_ns = .{ &win, true, gap_ns };
        for (urls) |url| try i.asked.put(i.gpa, try i.gpa.dupe(u8, url), false);
        for (urls, [_]bool{ false, gap_ns != 0 }) |url, now| {
            arrive(&i, &.{url});
            try std.testing.expectEqual(now, win.draw_now);
        }
    }
}

test "a flat look gets no added arrival, a liquid look gets one only while a lens moves" {
    const slid: types.Paint = .{ .thumb = true, .ease = tokens.motion.slide };
    const pill: types.Style = .{ .background = .{ 1, 1, 1, 0.2 }, .radius = 10, .paint = &slid };
    var list = [_]Node{
        fixtures.node("row", .container, &fixtures.plain),
        fixtures.node("thumb", .{ .surface = "" }, &pill),
        fixtures.node("a", .{ .surface = "" }, &fixtures.plain),
        fixtures.node("b", .{ .surface = "" }, &fixtures.plain),
        fixtures.button("go"),
    };
    list[0].end = 4;
    for (list[1..4], 2..) |*node, end| {
        node.parent = 0;
        node.end = @intCast(end);
    }
    var boxes = [_]layout.Box{
        fixtures.box(0, 0, 80, 20, 0),
        fixtures.box(0, 0, 40, 20, 0),
        fixtures.box(0, 0, 40, 20, 0),
        fixtures.box(40, 0, 40, 20, 0),
        fixtures.box(0, 40, 40, 20, 0),
    };
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    defer if (comptime features.active.glass) painter.stage.deinit(painter.gpa);
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    const sc: root.Scene = .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes };
    i.scenes = &.{sc};
    var go = "go".*;
    const liquid = tokens.look.liquid;
    for ([_]tokens.Look{ tokens.look.dark, tokens.look.light, liquid }) |look| {
        painter.look = look;
        const wet = features.active.glass and look.material == .liquid;
        for ([_]usize{ 2, 3, 2 }, 0..) |at, round| {
            for (list[2..4], 2..) |*node, k| node.active = k == at;
            boxes[1].rect = boxes[at].rect;
            i.down = round > 0;
            i.press = if (i.down) .{ .scene = 1, .id = &go } else null;
            walk(&i, sc, 0, 1);
            turnStage(&i);
            try std.testing.expectEqual(wet and round > 0, i.arrival);
            i.arrival = false;
        }
        i.down = false;
        i.press = null;
        for ([_]f64{ 1e12, 2e12 }) |late| {
            if (comptime features.active.glass) painter.stage.now = late;
            walk(&i, sc, 0, 1);
            turnStage(&i);
            try std.testing.expectEqual(wet and late < 2e12, i.arrival);
            i.arrival = false;
        }
    }
}

test "a panel that asks for frost gets one pane with the panel radius only in the liquid look" {
    const asked: types.Paint = .{ .glass = &.{ .preset = .frost } };
    const ground: units.Color = .{ 0.1, 0.1, 0.1, 0.6 };
    const bar: types.Style = .{ .background = ground, .paint = &asked };
    const list = [_]Node{fixtures.node("bar", .container, &bar)};
    const boxes = [_]layout.Box{fixtures.box(0, 0, 80, 40, 0)};
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    const sc: root.Scene = .{ .id = 1, .list = &list, .boxes = &boxes, .shape = .{ .round = 12 } };
    i.scenes = &.{sc};
    for ([_]tokens.Look{ tokens.look.dark, tokens.look.liquid }) |look| {
        painter.look = look;
        painter.layers[0].clearRetainingCapacity();
        walk(&i, sc, tiers[0][0], tiers[0][1]);
        turnStage(&i);
        var panes: usize = 0;
        for (painter.layers[0].items) |op| if (op == .push) if (op.push.group.glass) |found| {
            panes += 1;
            try std.testing.expectEqual(.frost, found.source);
            try std.testing.expectEqual(@as(f32, 12), found.radii[0]);
        };
        const wet = features.active.glass and look.material == .liquid;
        try std.testing.expectEqual(@as(usize, @intFromBool(wet)), panes);
    }
}

test "a frame chain opens from the root and closes when a node leaves it" {
    const frames = [_]layout.Frame{
        .{ .tag = 1, .parent = none, .node = 0 },
        .{ .tag = 2, .parent = 0, .node = 1 },
        .{ .tag = 3, .parent = none, .node = 2 },
    };
    try std.testing.expect(above(&frames, 1, 0));
    try std.testing.expect(above(&frames, 1, 1));
    try std.testing.expect(!above(&frames, 2, 0));
    try std.testing.expect(!above(&frames, none, 0));
}

test "an edge fade in percent is that share of the box height, not a multiple of it" {
    const paint: types.Paint = .{ .edge_fade_percent = .{ 18, 0, 18, 0 } };
    const got = fadeLengths(&paint, .{ .x = 0, .y = 0, .w = 300, .h = 500 });
    try std.testing.expectEqual([4]f32{ 90, 0, 90, 0 }, got);
}

test "walk: hover ink unless selected, hide_lift draws no lift, a press lifts its hover plate" {
    const plus = icons.symbol(.plus, 1, false);
    const marked: units.Color = .{ 0.2, 0.4, 0.6, 1 };
    const inked: types.Paint = .{ .symbol = plus, .hover_ink = marked };
    const dim = tokens.opacity.disabled;
    const faded: types.Paint = .{ .symbol = plus, .disabled_alpha = dim };
    const icon_style: types.Style = .{ .paint = &inked };
    const dim_style: types.Style = .{ .paint = &faded };
    var list = [_]Node{
        fixtures.node("row", .{ .surface = "" }, &fixtures.plain),
        fixtures.node("option", .{ .surface = "" }, &fixtures.plain),
        fixtures.node("label", .{ .text = "" }, &icon_style),
        fixtures.node("off", .{ .text = "" }, &dim_style),
        fixtures.button("go"),
    };
    list[1].parent = 0;
    list[2].parent = 1;
    list[3].enabled = false;
    var boxes: [list.len]layout.Box = @splat(fixtures.box(0, 0, 40, 40, 0));
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var option = "option".*;
    var row = "row".*;
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    const sc: root.Scene = .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes };
    i.scenes = &.{sc};
    for ([_]struct { hovered: []u8, picked: bool, lights: bool }{
        .{ .hovered = &option, .picked = false, .lights = true },
        .{ .hovered = &row, .picked = false, .lights = false },
        .{ .hovered = &option, .picked = true, .lights = false },
    }) |case| {
        i.hover = .{ .scene = 1, .id = case.hovered };
        list[2].selected = case.picked;
        painter.layers[0].clearRetainingCapacity();
        walk(&i, sc, 0, 1);
        var ink: ?units.Color = null;
        var alpha: f32 = 1;
        for (painter.layers[0].items) |op| switch (op) {
            .item => |one| switch (one.value) {
                .path => |shape| if (shape.stroke) |line| {
                    if (ink == null) ink = line.color;
                },
                else => {},
            },
            .push => |value| alpha = @min(alpha, value.group.alpha),
            .pop => {},
        };
        try std.testing.expectEqual(case.lights, std.meta.eql(marked, ink.?));
        try std.testing.expectEqual(dim, alpha);
    }
    var go = "go".*;
    const held: root.Ref = .{ .scene = 1, .id = &go };
    i.hover = held;
    i.press = held;
    i.focus_ref = held;
    i.down = true;
    i.keyed = true;
    const flat: types.Paint = .{ .hide_lift = true };
    const flat_style: types.Style = .{ .paint = &flat };
    const styles = [_]*const types.Style{ &fixtures.plain, &flat_style };
    for (styles, [_]usize{ 1, 0 }) |look, lifts| {
        list[4].style = look;
        painter.layers[0].clearRetainingCapacity();
        walk(&i, sc, 0, 1);
        var fills: usize = 0;
        var rings: usize = 0;
        for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
            if (op.item.value.box.edge == null) fills += 1 else rings += 1;
        };
        try std.testing.expectEqual(lifts, fills);
        try std.testing.expectEqual(1, rings);
    }
    i.press = .{ .scene = 1, .id = &row };
    const pointer: types.Widget = .{
        .gesture = .{ .pointer = true, .wheel = false, .keyboard = false },
    };
    const shown: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0, 1 } } };
    const plate: types.Style = .{ .motion = &shown, .background = .{ 0.3, 0.3, 0.3, 1 } };
    const lift: units.Color = .{ 1, 1, 1, 0.12 };
    list[1].widget = .container;
    boxes[1] = fixtures.box(2, 4, 30, 20, 0);
    for ([_]struct { row: types.Widget, plate: *const types.Style, under: usize }{
        .{ .row = list[0].widget, .plate = &fixtures.plain, .under = 0 },
        .{ .row = pointer, .plate = &fixtures.plain, .under = 0 },
        .{ .row = pointer, .plate = &plate, .under = 1 },
    }) |press| {
        list[0].widget = press.row;
        list[1].style = press.plate;
        painter.layers[0].clearRetainingCapacity();
        walk(&i, sc, 0, 1);
        const ops = painter.layers[0].items;
        var lifted: ?usize = null;
        for (ops, 0..) |op, at| if (op == .item) switch (op.item.value) {
            .box => |drawn| if (drawn.edge == null and drawn.fill == .color) {
                if (std.meta.eql(lift, drawn.fill.color)) lifted = at;
            },
            .path => break,
            else => {},
        };
        const found = lifted orelse return error.TestExpectedLift;
        try fixtures.expectRect(boxes[press.under].rect, ops[found].item.value.box.rect);
        if (press.under == 0) continue;
        try std.testing.expectEqual(plate.background, ops[found - 1].item.value.box.fill.color);
    }
    i.press = held;
    list[0].widget = .{ .surface = "" };
    list[4].parent = 0;
    for ([_]u32{ 4, list.len }, [_]usize{ 0, 1 }) |end, lifts| {
        list[0].end = end;
        painter.layers[0].clearRetainingCapacity();
        walk(&i, sc, 0, 1);
        var lifted: usize = 0;
        for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
            const drawn = op.item.value.box;
            const lit = drawn.fill == .color and std.meta.eql(lift, drawn.fill.color);
            lifted += @intFromBool(lit and drawn.edge == null);
        };
        try std.testing.expectEqual(lifts, lifted);
    }
}

test "a sent press is painted pressed once more, also past a stray release; a cancel is not" {
    const window = @import("../window/window.zig");
    const pointer = @import("pointer.zig");
    const P = @import("keys.zig").Probe;
    const gpa = std.testing.allocator;
    const tinted: types.Paint = .{ .ease = tokens.motion.tint };
    const look: types.Style = .{ .foreground = .{ 1, 1, 1, 1 }, .paint = &tinted };
    const list = [_]Node{fixtures.node("go", .{ .button = "" }, &look)};
    const boxes = [_]layout.Box{fixtures.box(10, 10, 40, 20, 0)};
    const scenes = [_]root.Scene{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }};
    var events: @import("loop").Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    var said: P = .{};
    const i = try root.Interact.open(gpa, &win, &painter, undefined, &l, undefined);
    i.sink = .{ .context = &said, .outcome = P.outcome, .key = P.taken, .picture = P.picture };
    defer i.close();
    i.scenes = &scenes;
    var state = std.heap.ArenaAllocator.init(gpa);
    defer state.deinit();
    const arena = state.allocator();
    const at: window.Pointer = .{ .x = 20, .y = 20, .button = 1 };
    const inside: window.Pointer = .{ .x = 40, .y = 20, .button = 1 };
    const away: window.Pointer = .{ .x = 90, .y = 90, .button = 1 };
    const shown = &painter.layers[0];
    pointer.press(i, arena, at);
    try std.testing.expect(i.arrival);
    walk(i, scenes[0], 0, 1);
    const held = try arena.dupe(std.meta.Elem(@TypeOf(shown.items)), shown.items);
    for (held) |op| if (op == .item and op.item.value == .box) {
        try std.testing.expectEqual(0, op.item.value.box.ease.?.duration_ms);
    };
    shown.clearRetainingCapacity();
    pointer.release(i, arena, away);
    try std.testing.expectEqualStrings("", said.sent);
    walk(i, scenes[0], 0, 1);
    for (shown.items) |op| if (op == .item and op.item.value == .box) {
        try std.testing.expectEqual(200, op.item.value.box.ease.?.duration_ms);
    };
    for ([_]window.Pointer{ inside, away }) |end| {
        shown.clearRetainingCapacity();
        pointer.press(i, arena, end);
        pointer.release(i, arena, end);
        try std.testing.expectEqualStrings("go", said.sent);
        walk(i, scenes[0], 0, 1);
        try std.testing.expectEqualDeep(held, shown.items);
    }
}

test "the exit of a frame reaches the group that the painter pushes, and a still painter drops it" {
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    const frames = [_]layout.Frame{
        .{ .tag = 1, .parent = none, .node = 0, .exit = tokens.motion.pop },
        .{ .tag = 2, .parent = 0, .node = 0, .pivot = .{ 1, 0, 0, 1, 4, 4 } },
    };
    const list = [_]Node{fixtures.node("menu", fixtures.popup(true), &fixtures.plain)};
    const sc = root.Scene{
        .id = 1,
        .handler = null,
        .list = &list,
        .boxes = &.{},
        .frames = &frames,
    };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter });
    var stack: Stack = .{};
    reach(&i, sc, &stack, 0, 1);
    const ops = painter.layers[0].items;
    try std.testing.expect(ops.len == 3 and ops[0].push.tag == 1);
    const fade = ops[0].push.group.exit orelse return error.TestUnexpectedResult;
    try std.testing.expect(fade.property == .opacity and ops[1].push.group.exit == null);
    painter.still = true;
    painter.layers[0].clearRetainingCapacity();
    var fresh: Stack = .{};
    reach(&i, sc, &fresh, 0, 1);
    try std.testing.expect(painter.layers[0].items[0].push.group.exit == null);
}

test "a turned group maps a point a quarter turn clockwise about its pivot and moves back after" {
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    painter.group(1, null, 0, .{ 0, 1, -1, 0, 10, 20 }, null);
    const ops = painter.layers[0].items;
    try std.testing.expectEqual(2, ops.len);
    const m = ops[0].push.group.transform;
    const back = ops[1].push.group.transform;
    try std.testing.expectEqualSlices(f32, &.{ 1, 0, 0, 1, -10, -20 }, &back);
    const local = [2]f32{ 11 + back[4], 20 + back[5] };
    try std.testing.expectApproxEqAbs(@as(f32, 10), m[0] * local[0] + m[2] * local[1] + m[4], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 21), m[1] * local[0] + m[3] * local[1] + m[5], 1e-5);
}

test "a turned child of a rounded clipping card is cut by the card shape outside its turn" {
    const card_style: types.Style = .{ .clip = true, .radius = 12 };
    const art_style: types.Style = .{ .background = .{ 0.2, 0.2, 0.2, 1 } };
    var list = [_]Node{
        fixtures.node("card", .container, &card_style),
        fixtures.node("art", .container, &art_style),
    };
    list[0].end = 2;
    list[1].parent = 0;
    const card: Rect = .{ .x = 0, .y = 0, .w = 100, .h = 100 };
    const boxes = [_]layout.Box{
        fixtures.box(0, 0, 100, 100, 0),
        .{
            .rect = .{ .x = 70, .y = 70, .w = 50, .h = 50 },
            .clip = card,
            .local = card,
            .round = 12,
            .own = 0,
            .shown = true,
        },
    };
    const frames = [_]layout.Frame{
        .{ .tag = 3, .parent = none, .node = 1, .pivot = .{ 0, 1, -1, 0, 95, 95 } },
    };
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    walk(
        &i,
        .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes, .frames = &frames },
        0,
        1,
    );
    const ops = painter.layers[0].items;
    const turned = for (ops, 0..) |op, k| {
        if (op == .push and op.push.group.transform[1] != 0) break k;
    } else return error.TestUnexpectedResult;
    try std.testing.expect(turned > 0 and ops[turned - 1] == .push);
    const cut = ops[turned - 1].push.group.clip orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.meta.eql(card, cut.rect) and cut.radius == 12);
    for (ops[turned..]) |op| if (op == .push) try std.testing.expect(op.push.group.clip == null);
}

test "blurred or backdrop_blur uses a layer; tone-only uses a plain group" {
    const tone: [2]f32 = .{ 1.5, 0.55 };
    const soft: types.Paint = .{ .blur = 80, .tone = tone };
    const cover_style: types.Style = .{ .background = .{ 0.2, 0.2, 0.2, 1 }, .paint = &soft };
    const glass_paint: types.Paint = .{ .backdrop_blur = 20 };
    const glass_style: types.Style = .{ .radius = 12, .paint = &glass_paint };
    const tint: types.Paint = .{ .tone = tone };
    const tint_style: types.Style = .{ .background = .{ 0.2, 0.2, 0.2, 1 }, .paint = &tint };
    const list = [_]Node{
        fixtures.node("soft", .container, &cover_style),
        fixtures.node("glass", .container, &glass_style),
        fixtures.node("tint", .container, &tint_style),
    };
    const boxes = [_]layout.Box{
        fixtures.box(0, 0, 40, 40, 0),
        fixtures.box(50, 0, 40, 40, 0),
        fixtures.box(0, 50, 40, 40, 0),
    };
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    painter.blur_scale = tokens.glass.strong;
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    walk(&i, .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }, 0, 1);
    const ops = painter.layers[0].items;
    try std.testing.expect(ops.len > 2 and ops[ops.len - 1] == .pop);
    const layer = ops[0].push.group;
    try std.testing.expectEqual(soft.blur * tokens.glass.strong, layer.blur);
    try std.testing.expectEqual(tone, layer.tone);
    try std.testing.expect(std.meta.eql(boxes[0].rect, layer.clip.?.rect));
    var saw_backdrop = false;
    var last = layer;
    for (ops) |op| if (op == .push) {
        if (op.push.group.backdrop_blur > 0) {
            saw_backdrop = true;
            try std.testing.expectEqual(20 * tokens.glass.strong, op.push.group.backdrop_blur);
            try std.testing.expectEqual(@as(f32, 12), op.push.group.clip.?.radius);
        }
        last = op.push.group;
    };
    try std.testing.expect(saw_backdrop);
    try std.testing.expect(last.clip == null and last.fade == null and last.blur == 0);
    try std.testing.expectEqual(tone, last.tone);
}

test "a leaf picture fades in its own draw; a container, a border or a scale keeps the layer" {
    const gpa = std.testing.allocator;
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1000, .height = 600, .scale = 1 });
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = gpa,
        .canvas = canvas,
        .scene = undefined,
        .arena = .init(gpa),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    var i = fixtures.interact(gpa, .{ .painter = &painter, .layout = &l });
    const faded: types.Paint = .{ .image_fit = .cover, .edge_fade_percent = .{ 0, 0, 0, 60 } };
    const lit: types.Motion = .{ .hover = .{ .ancestor = true, .opacity = .{ 0.2, 0.32 } } };
    const grown: types.Motion = .{ .hover = .{ .grow = .{ 4, 4 } } };
    const styles = [_]types.Style{
        .{ .paint = &faded, .motion = &lit },
        .{ .paint = &faded, .motion = &grown },
        .{ .paint = &faded, .border = 1 },
        .{ .paint = &faded },
    };
    const cover: types.Widget = .{ .image = .{ .url = "" } };
    const frames = [_]layout.Frame{
        .{ .tag = 5, .parent = none, .node = 0 },
        .{ .tag = 6, .parent = 0, .node = 0, .pivot = .{ 1, 0, 0, 1, 20, 20 } },
    };
    var boxes: [2]layout.Box = @splat(fixtures.box(0, 0, 40, 40, 0));
    boxes[0].frame = 0;
    boxes[0].own = 1;
    boxes[1].frame = 0;
    boxes[1].own = 0;
    for (&styles, 0..) |*style, at| {
        const parent = at == 3;
        var list: [2]Node = @splat(fixtures.node("bg", cover, style));
        if (parent) list[0].widget = .container;
        list[0].end = if (parent) 2 else 1;
        list[1].style = &fixtures.plain;
        list[1].parent = 0;
        list[1].end = 2;
        const count: usize = list[0].end;
        painter.layers[0].clearRetainingCapacity();
        walk(&i, .{
            .id = 1,
            .list = list[0..count],
            .boxes = boxes[0..count],
            .frames = &frames,
        }, 0, 1);
        var layers: usize = 0;
        var edges: usize = 0;
        var left: f32 = 0;
        for (painter.layers[0].items) |op| switch (op) {
            .push => |one| {
                layers += @intFromBool(one.group.fade != null);
                if (one.group.clip) |k| edges += @intFromBool(std.meta.eql(k.rect, boxes[0].rect));
            },
            .item => |one| if (one.value == .picture) {
                left = one.value.picture.fade[3];
            },
            .pop => {},
        };
        try std.testing.expectEqual(1, edges);
        try std.testing.expectEqual(@intFromBool(at > 0), layers);
        try std.testing.expectEqual(@as(f32, if (at == 0) 24 else 0), left);
    }
}

test "column resize dividers hide at rest, dim on header hover, and glow accent on edge hover" {
    const Head = @import("pointer.zig").Head;
    var wl = @import("../layout/list.zig").flat(1, 0);
    const cols = [_]types.WindowColumn{.{ .label = "", .sort = 0 }};
    wl.columns = &cols;
    var list = [_]Node{
        fixtures.node("tbl", .{ .window_list = wl }, &fixtures.plain),
        fixtures.node("c-cell-0@1", .{ .text = "" }, &fixtures.plain),
    };
    list[0].end = 2;
    list[1].parent = 0;
    list[1].end = 2;
    var boxes = [_]layout.Box{ fixtures.box(0, 0, 200, 100, 0), fixtures.box(10, 40, 80, 20, 0) };
    var theme: tokens.Theme = .{};
    theme.border = .{ 0.2, 0.2, 0.2, 1 };
    theme.accent = .{ 0.8, 0.6, 0.2, 1 };
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .theme = theme,
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter });
    var tbl = "tbl".*;
    const sc: root.Scene = .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes };
    const hover: Head = .{ .slot = 0, .edge = false };
    const edge: Head = .{ .slot = 0, .edge = true };
    for ([_]struct { head: ?Head, color: units.Color, glow: bool }{
        .{ .head = null, .color = .{ 0.2, 0.2, 0.2, 0 }, .glow = false },
        .{ .head = hover, .color = .{ 0.2, 0.2, 0.2, 0.45 }, .glow = false },
        .{ .head = edge, .color = .{ 0.8, 0.6, 0.2, 1 }, .glow = true },
    }) |c| {
        painter.layers[0].clearRetainingCapacity();
        i.hover = if (c.head != null) .{ .scene = 1, .id = &tbl } else null;
        i.drag.head = c.head;
        var stack: Stack = .{};
        heads(&i, sc, &stack, 0, 0);
        var box_col: ?units.Color = null;
        var glow = false;
        for (painter.layers[0].items) |op| if (op == .item) switch (op.item.value) {
            .box => |b| box_col = b.fill.color,
            .shadow => glow = true,
            else => {},
        };
        try std.testing.expectEqual(c.color, box_col.?);
        try std.testing.expectEqual(c.glow, glow);
    }
    var tags: [3]u32 = @splat(0);
    for (&tags, [_]f32{ 0, 0, 30 }) |*tag, scrolled| {
        painter.layers[0].clearRetainingCapacity();
        boxes[0].scroll[1] = scrolled;
        var stack: Stack = .{};
        heads(&i, sc, &stack, 0, 0);
        for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
            tag.* = op.item.tag;
        };
    }
    try std.testing.expect(tags[0] != 0 and tags[0] == tags[1] and tags[1] != tags[2]);
}

test "a glass window_surface paints a translucent veil over the backdrop, opaque themes do not" {
    const ws: types.Widget = .{ .window_surface = .{
        .show_host_controls = true,
        .close = false,
    } };
    const list = [_]Node{fixtures.node("shell.body", ws, &fixtures.plain)};
    const boxes = [_]layout.Box{fixtures.box(0, 0, 1280, 720, 0)};
    var theme: tokens.Theme = .{};
    theme.veil = .{ 0.04, 0.05, 0.07, 0.55 };
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .theme = theme,
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    const sc: root.Scene = .{ .id = 1, .handler = null, .list = &list, .boxes = &boxes };
    walk(&i, sc, std.math.minInt(i32), 1000);
    var filled: ?units.Color = null;
    for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
        filled = op.item.value.box.fill.color;
    };
    try std.testing.expectEqual(theme.veil, filled.?);
    painter.layers[0].clearRetainingCapacity();
    painter.theme.veil = .{ 0, 0, 0, 1 };
    walk(&i, sc, std.math.minInt(i32), 1000);
    var opaque_fill = false;
    for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
        opaque_fill = true;
    };
    try std.testing.expect(!opaque_fill);
}

test "a translated clipped container shifts its inset child once, never twice" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer {
        var it = l.scenes.valueIterator();
        while (it.next()) |sc| {
            sc.map.deinit(std.testing.allocator);
            sc.frames.deinit(std.testing.allocator);
        }
        l.scenes.deinit(std.testing.allocator);
        l.motions.deinit(std.testing.allocator);
    }
    const card_style: types.Style = .{
        .width = 200,
        .height = 120,
        .clip = true,
        .translation = .{ 0, -3 },
    };
    const edge_style: types.Style = .{ .inset = .{ 0, 0, 0, 0 } };
    const list = [_]Node{
        .{ .id = "root", .parent = none, .end = 3, .widget = .container, .style = &fixtures.plain },
        .{ .id = "card", .parent = 0, .end = 3, .widget = .container, .style = &card_style },
        .{ .id = "edge", .parent = 1, .end = 3, .widget = .container, .style = &edge_style },
    };
    const boxes = l.arrange(arena.allocator(), .{
        .scene = 9,
        .list = &list,
        .area = .{ .x = 0, .y = 10, .w = 400, .h = 300 },
        .now_ns = 1,
    });
    try std.testing.expectEqual(@as(f32, 7), boxes[1].rect.y);
    try std.testing.expectEqual(@as(f32, 7), boxes[2].rect.y);
    try std.testing.expectEqual(boxes[1].rect, boxes[2].rect);
    const bp: types.Paint = .{ .blur = 24 };
    const bstyle: types.Style = .{ .paint = &bp };
    var blist = [_]Node{.{
        .id = "bg",
        .parent = none,
        .end = 1,
        .widget = .container,
        .style = &bstyle,
    }};
    var bbox = [_]layout.Box{fixtures.box(0, 0, 200, 120, 0)};
    bbox[0].local = .{ .x = 0, .y = 0, .w = 200, .h = 120 };
    bbox[0].round = 14;
    var pt: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer pt.arena.deinit();
    var ix = fixtures.interact(std.testing.allocator, .{ .painter = &pt, .layout = &l });
    const bsc: root.Scene = .{ .id = 2, .handler = null, .list = &blist, .boxes = &bbox };
    walk(&ix, bsc, std.math.minInt(i32), 1000);
    var round_seen: ?usize = null;
    var blur_seen: ?usize = null;
    for (pt.layers[0].items, 0..) |op, idx| if (op == .push) {
        if (op.push.group.clip) |cl| if (cl.radius == 14 and round_seen == null) {
            round_seen = idx;
        };
        if (op.push.group.blur > 0 and blur_seen == null) {
            blur_seen = idx;
            try std.testing.expect(op.push.group.fade == null);
        }
    };
    try std.testing.expect(round_seen != null and blur_seen != null);
    try std.testing.expect(round_seen.? < blur_seen.?);

    const tint_p: types.Paint = .{ .ease = tokens.motion.tint };
    const thumb_p: types.Paint = .{ .thumb = true, .ease = tokens.motion.slide };
    const btn_s: types.Style = .{ .border = 1, .paint = &tint_p };
    const thm_s: types.Style = .{ .paint = &thumb_p };
    const btn = fixtures.node("opt", .{ .button = "" }, &btn_s);
    const thm = fixtures.node("thumb", .container, &thm_s);
    pt.layers[0].clearRetainingCapacity();
    controls.draw(&pt, undefined, 2, &.{btn}, &.{fixtures.box(10, 40, 80, 32, 0)}, 0, .{}, null);
    const btn_tag_a = pt.layers[0].items[0].item.tag;
    pt.layers[0].clearRetainingCapacity();
    controls.draw(&pt, undefined, 2, &.{btn}, &.{fixtures.box(10, 90, 80, 32, 0)}, 0, .{}, null);
    const btn_tag_b = pt.layers[0].items[0].item.tag;
    try std.testing.expect(btn_tag_a != btn_tag_b);

    pt.layers[0].clearRetainingCapacity();
    controls.draw(&pt, undefined, 2, &.{thm}, &.{fixtures.box(10, 40, 60, 28, 0)}, 0, .{}, null);
    const thm_tag_a = pt.layers[0].items[0].item.tag;
    pt.layers[0].clearRetainingCapacity();
    controls.draw(&pt, undefined, 2, &.{thm}, &.{fixtures.box(90, 40, 80, 28, 0)}, 0, .{}, null);
    const thm_tag_same_y = pt.layers[0].items[0].item.tag;
    pt.layers[0].clearRetainingCapacity();
    controls.draw(&pt, undefined, 2, &.{thm}, &.{fixtures.box(90, 140, 80, 28, 0)}, 0, .{}, null);
    const thm_tag_diff_y = pt.layers[0].items[0].item.tag;
    try std.testing.expectEqual(thm_tag_a, thm_tag_same_y);
    try std.testing.expect(thm_tag_a != thm_tag_diff_y);

    pt.layers[0].clearRetainingCapacity();
    pt.group(1, .{ .x = 0, .y = 0, .w = 200, .h = 120 }, 14, .{ 1, 0, 0, 1, 0, 0 }, null);
    try std.testing.expectEqual(@as(f32, 14), pt.layers[0].items[0].push.group.clip.?.radius);
    pt.restore();
}

test "a rounded bar cuts its own nodes at its rim, but not its open popup above the bar" {
    const filled: types.Style = .{ .background = .{ 0.1, 0.1, 0.1, 1 } };
    var list = [_]Node{
        fixtures.node("bar", .container, &filled),
        fixtures.node("pop", fixtures.popup(true), &fixtures.plain),
    };
    list[0].end = 2;
    list[1].parent = 0;
    list[1].end = 2;
    const boxes = [_]layout.Box{
        fixtures.box(0, 600, 1000, 100, 0),
        fixtures.box(436, 462, 300, 132, 100000),
    };
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    const shape: root.Shape = .{ .round = 12 };
    const sc: root.Scene = .{
        .id = 1,
        .handler = null,
        .list = &list,
        .boxes = &boxes,
        .shape = shape,
    };
    const Tier = struct { lo: i32, hi: i32, cut: bool };
    for ([_]Tier{
        .{ .lo = std.math.minInt(i32), .hi = 1000, .cut = true },
        .{ .lo = 100000, .hi = std.math.maxInt(i32), .cut = false },
    }) |tier| {
        painter.layers[0].clearRetainingCapacity();
        walk(&i, sc, tier.lo, tier.hi);
        var cut = false;
        var drawn = false;
        for (painter.layers[0].items) |op| switch (op) {
            .push => |p| if (p.group.clip) |cl| {
                cut = cut or cl.radius == 12;
            },
            .item => drawn = true,
            else => {},
        };
        try std.testing.expect(drawn);
        try std.testing.expectEqual(tier.cut, cut);
    }
}

test "a popup or a floating sheet dims the screen under the sheet on a phone, not on a desktop" {
    var list = [_]Node{fixtures.node("pop", fixtures.popup(true), &fixtures.plain)};
    list[0].end = 1;
    var boxes = [_]layout.Box{fixtures.box(8, 300, 344, 400, 100000)};
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .scale = 1,
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    l.screen = .{ .w = 360, .h = 780 };
    const scenes = [_]root.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var i = fixtures.interact(std.testing.allocator, .{
        .painter = &painter,
        .layout = &l,
        .scenes = &scenes,
    });
    for ([_]bool{ false, true }) |phone| for ([_]bool{ false, true }) |floating| {
        l.touch = if (phone) .{ .popups = .sheet } else .{};
        list[0].widget = if (floating) .container else fixtures.popup(true);
        boxes[0].sheet = floating;
        boxes[0].layer = if (floating) 0 else 100000;
        painter.layers[0].clearRetainingCapacity();
        var at: usize = tiers.len;
        for (0..tiers.len) |k| {
            const was = painter.layers[0].items.len;
            scrimOf(&i, k, 0);
            if (painter.layers[0].items.len > was) at = k;
        }
        var fills: usize = 0;
        for (painter.layers[0].items) |op| if (op == .item and op.item.value == .box) {
            fills += 1;
            try std.testing.expectEqual(l.screen, op.item.value.box.rect);
            try std.testing.expectEqual([4]f32{ 0, 0, 0, 0.45 }, op.item.value.box.fill.color);
        };
        try std.testing.expectEqual(@as(usize, @intFromBool(phone)), fills);
        if (phone) try std.testing.expectEqual(@as(usize, if (floating) 0 else 2), at);
    };
}

test "a posed page scales about its middle with its raised nodes under one shade, not its popup" {
    const area: Rect = .{ .x = 0, .y = 50, .w = 400, .h = 600 };
    const raised: Rect = .{ .x = 20, .y = 70, .w = 40, .h = 40 };
    const menu: Rect = .{ .x = 30, .y = 90, .w = 90, .h = 90 };
    const dark: types.Style = .{ .background = .{ 0.1, 0.1, 0.1, 1 } };
    const list: [3]Node = @splat(fixtures.node("page", .container, &dark));
    var boxes: [3]layout.Box = undefined;
    for (&boxes, [_]Rect{ area, raised, menu }, [_]i32{ 0, 2000, 100000 }) |*box, rect, layer| {
        box.* = fixtures.box(rect.x, rect.y, rect.w, rect.h, layer);
        box.clip = area;
    }
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = std.testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(std.testing.allocator),
        .trace = false,
        .depth = 1,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = std.testing.allocator, .texts = undefined };
    defer l.motions.deinit(l.gpa);
    var i = fixtures.interact(std.testing.allocator, .{ .painter = &painter, .layout = &l });
    for ([_]root.Shape{ .{}, .{ .scale = 0.9, .shade = 0.5 } }, 0..) |shape, posed| {
        painter.layers[0].clearRetainingCapacity();
        const sc: root.Scene = .{ .id = 1, .list = &list, .boxes = &boxes, .shape = shape };
        for (tiers) |tier| walk(&i, sc, tier[0], tier[1]);
        var drawn: [4]Rect = undefined;
        var count: usize = 0;
        var turns: usize = 0;
        for (painter.layers[0].items) |op| switch (op) {
            .item => |one| {
                drawn[count] = one.value.box.rect;
                count += 1;
                if (count != 3 or posed == 0) continue;
                try std.testing.expectEqual([4]f32{ 0, 0, 0, 0.5 }, one.value.box.fill.color);
            },
            .push => |one| if (one.tag != 0) {
                turns += 1;
                try std.testing.expectEqual([6]f32{ 1, 0, 0, 1, 200, 350 }, one.group.transform);
            },
            .pop => {},
        };
        const all = [_]Rect{ area, raised, area, menu };
        const want: []const Rect = if (posed == 0) &.{ area, raised, menu } else &all;
        try std.testing.expectEqualSlices(Rect, want, drawn[0..count]);
        try std.testing.expectEqual(posed, turns);
        try std.testing.expectEqual(posed, l.motions.items.len);
        for (l.motions.items) |sent| try std.testing.expectEqual([2]f32{ 0.9, 0.9 }, sent.to);
    }
}

test "a posed page damages its area at each change and once at its end, a page at rest nothing" {
    const gpa = std.testing.allocator;
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1000, .height = 600, .scale = 1 });
    const target = canvas.target;
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = gpa,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(gpa),
        .trace = false,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    defer l.motions.deinit(gpa);
    var i = fixtures.interact(gpa, .{ .painter = &painter, .layout = &l });
    const dark: types.Style = .{ .background = .{ 0.1, 0.1, 0.1, 1 } };
    const list: [2]Node = @splat(fixtures.node("page", .container, &dark));
    const bar_boxes = [_]layout.Box{fixtures.box(0, 500, 1000, 100, 0)};
    var boxes = [_]layout.Box{
        fixtures.box(200, 50, 700, 450, 0),
        fixtures.box(300, 90, 60, 60, 2000),
    };
    for (&boxes) |*box| box.clip = boxes[0].rect;
    const full = [4]i64{ 200, 50, 700, 450 };
    const Step = struct { shape: root.Shape = .{}, want: ?[4]i64 = null };
    for ([_]Step{
        .{},
        .{},
        .{ .shape = .{ .scale = 0.95, .shade = 0.3 }, .want = full },
        .{ .shape = .{ .scale = 0.9, .shade = 0.6 }, .want = .{ 216, 60, 668, 430 } },
        .{ .shape = .{ .scale = 0.9, .shade = 0.6 } },
        .{ .shape = .{ .shade = 0.6 }, .want = full },
        .{ .want = full },
        .{},
    }, 0..) |step, at| {
        const scenes = [_]root.Scene{
            .{ .id = 2, .list = list[0..1], .boxes = &bar_boxes },
            .{ .id = 1, .list = &list, .boxes = &boxes, .shape = step.shape },
        };
        target.damaged = 0;
        try std.testing.expect(painter.begin(&.{}));
        for (tiers) |tier| for (&scenes) |sc| walk(&i, sc, tier[0], tier[1]);
        painter.scene.end();
        try std.testing.expect(!painter.scene.failed);
        for (l.motions.items) |sent| try painter.animate(sent);
        l.motions.clearRetainingCapacity();
        _ = painter.scene.advance(units.clock(.MONOTONIC));
        canvas.damageAll();
        if (at == 0) continue;
        try std.testing.expect(!target.whole);
        try std.testing.expectEqual(@intFromBool(step.want != null), target.damaged);
        const want = step.want orelse continue;
        const got = target.damage[0];
        const size = got.extent;
        const seen = [4]i64{ got.offset.x, got.offset.y, size.width, size.height };
        try std.testing.expectEqual(want, seen);
    }
}

test "a page change damages the page and two route rows, not the bar, the edge or the tools" {
    const gpa = std.testing.allocator;
    var heap: std.heap.ArenaAllocator = .init(gpa);
    defer heap.deinit();
    const a = heap.allocator();
    const canvas = try fixtures.canvas(a, .{ .width = 1000, .height = 600, .scale = 1 });
    const target = canvas.target;
    var painter: @import("../paint/paint.zig").Painter = .{
        .gpa = gpa,
        .canvas = canvas,
        .scene = canvas.scene(0),
        .arena = .init(gpa),
        .trace = false,
    };
    defer painter.arena.deinit();
    var l: layout.Layout = .{ .gpa = gpa, .texts = undefined };
    var i = fixtures.interact(gpa, .{ .painter = &painter, .layout = &l });
    const dark: types.Style = .{ .background = .{ 0.1, 0.1, 0.1, 1 } };
    const lit: types.Style = .{ .background = .{ 0.8, 0.6, 0.2, 1 } };
    const raised = 2000;
    var shell: [6]Node = @splat(fixtures.node("shell", .container, &dark));
    const shell_boxes = [_]layout.Box{
        fixtures.box(10, 100, 100, 20, 0),
        fixtures.box(10, 140, 100, 20, 0),
        fixtures.box(10, 180, 100, 20, 0),
        fixtures.box(10, 220, 100, 20, 0),
        fixtures.box(90, 400, 14, 14, raised),
        fixtures.box(950, 10, 20, 20, raised),
    };
    const bar: [5]Node = @splat(fixtures.node("bar", .container, &dark));
    const bar_boxes = [_]layout.Box{
        fixtures.box(0, 500, 1000, 100, 0),
        fixtures.box(10, 510, 40, 40, 0),
        fixtures.box(60, 510, 40, 40, 0),
        fixtures.box(110, 510, 40, 40, 0),
        fixtures.box(160, 510, 40, 40, raised),
    };
    const edge = [_]Node{fixtures.node("edge", .container, &lit)};
    const edge_boxes = [_]layout.Box{fixtures.box(995, 50, 5, 450, 0)};
    var page: [48]Node = @splat(fixtures.node("page", .container, &dark));
    var page_boxes: [48]layout.Box = undefined;
    for (&page_boxes, 0..) |*b, at| {
        const x: f32 = @floatFromInt(210 + (at % 8) * 40);
        const y: f32 = @floatFromInt(60 + at / 8 * 40);
        b.* = fixtures.box(x, y, 30, 30, if (at % 4 == 3) raised else 0);
    }
    const area: Rect = .{ .x = 200, .y = 50, .w = 700, .h = 450 };
    const want = [_][4]i64{ .{ 200, 50, 700, 450 }, .{ 10, 100, 100, 20 }, .{ 10, 180, 100, 20 } };
    for ([_]usize{ 48, 4, 48 }, [_]usize{ 0, 2, 0 }, 1..) |count, route, round| {
        target.damaged = 0;
        for (shell[0..4], 0..) |*n, at| n.style = if (at == route) &lit else &dark;
        for (&page) |*n| n.style = if (route == 0) &lit else &dark;
        const scenes = [_]root.Scene{
            .{ .id = 1, .list = &shell, .boxes = &shell_boxes },
            .{ .id = @intCast(10 + round), .list = page[0..count], .boxes = page_boxes[0..count] },
            .{ .id = 2, .list = &bar, .boxes = &bar_boxes },
            .{ .id = 3, .list = &edge, .boxes = &edge_boxes },
        };
        i.scenes = &scenes;
        try std.testing.expect(painter.begin(&.{ area, area }));
        for (tiers) |tier| for (i.scenes) |sc| walk(&i, sc, tier[0], tier[1]);
        painter.scene.end();
        try std.testing.expect(!painter.scene.failed);
        canvas.damageAll();
        if (round == 1) continue;
        try std.testing.expect(!target.whole);
        try std.testing.expectEqual(want.len, target.damaged);
        for (want, target.damage[0..want.len]) |expected, got| {
            const size = got.extent;
            const seen = [4]i64{ got.offset.x, got.offset.y, size.width, size.height };
            try std.testing.expectEqual(expected, seen);
        }
    }
}
