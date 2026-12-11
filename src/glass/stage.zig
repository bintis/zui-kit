// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const tokens = @import("../tokens.zig");
const units = @import("../units.zig");
const controls = @import("../layout/controls.zig");
const layout = @import("../layout/layout.zig");
const motion = @import("../layout/motion.zig");
const paint = @import("../paint/paint.zig");
const lens = @import("lens.zig");
const presets = @import("presets.zig");
const liquid = @import("values").liquid;

const Allocator = std.mem.Allocator;
const Painter = paint.Painter;
const Rect = units.Rect;
const Color = units.Color;
const Node = types.Node;
const Box = layout.Box;
const Frame = lens.Frame;
const Radii = @Vector(4, f32);
const pace = liquid.motion;
const most_frosts = 4;
const knob_span: f32 = 11;
pub const hold_ms: u64 = @intFromFloat(pace.hold_ms);

const Slot = struct { seen: bool = false, body: lens.Lens = .{}, chosen: u64 = 0 };
const Feel = struct {
    seen: bool = false,
    tracks: [5]motion.Track = @splat(.{}),
    lit_at: ?f64 = null,
    spot: [2]f32 = .{ 0, 0 },
};
pub const Grab = struct {
    key: u64 = 0,
    kind: ?lens.Kind = null,
    phase: enum { down, grown, pulled } = .down,
    over: bool = false,
    fixed: bool = false,
    axis: lens.Axis = .x,
    start: [2]f32 = .{ 0, 0 },
    at: [2]f32 = .{ 0, 0 },
    trail: lens.Trail = .{},
    mine: usize = 0,
    count: usize = 0,
    seats: [16]lens.Seat = undefined,

    pub fn options(g: *const Grab) []const lens.Seat {
        return g.seats[0..g.count];
    }

    pub fn lane(g: *const Grab) usize {
        return if (g.axis == .x) 0 else 1;
    }

    pub fn turns(g: *const Grab, ms: u64, checked: bool) bool {
        const moved = g.at[0] - g.start[0];
        const place = if (checked) knob_span + moved else moved;
        const on = g.trail.flick(ms, g.at[0]) orelse (place > knob_span / 2);
        return on != checked;
    }

    fn spotIn(g: *const Grab, origin: [2]f32) [2]f32 {
        return .{ g.at[0] - origin[0], g.at[1] - origin[1] };
    }
};
const Cover = struct { frame: Frame, after: *const Node, on: Color };

fn Table(comptime V: type) type {
    return struct {
        map: std.HashMapUnmanaged(u64, V, units.Hashed, 80) = .empty,

        fn take(t: *@This(), gpa: Allocator, key: u64) ?*V {
            const found = t.map.getOrPut(gpa, key) catch return null;
            if (!found.found_existing) found.value_ptr.* = .{};
            found.value_ptr.seen = true;
            return found.value_ptr;
        }

        fn sweep(t: *@This(), gpa: Allocator) void {
            const before = t.map.count();
            if (before == 0) return;
            var each = t.map.iterator();
            while (each.next()) |entry| {
                if (entry.value_ptr.seen) {
                    entry.value_ptr.seen = false;
                } else t.map.removeByPtr(entry.key_ptr);
            }
            const left = t.map.count();
            if (left == 0) t.map.clearAndFree(gpa) else if (left != before) {
                t.map.rehash(units.Hashed{});
            }
        }
    };
}

pub const Stage = struct {
    lenses: Table(Slot) = .{},
    feels: Table(Feel) = .{},
    cover: ?Cover = null,
    now: f64 = 0,
    frozen: bool = false,
    moving: bool = false,
    ready: bool = false,
    frosts: u8 = 0,
    panel: ?*const Node = null,
    grab: Grab = .{},

    pub fn deinit(s: *Stage, gpa: Allocator) void {
        s.lenses.map.deinit(gpa);
        s.feels.map.deinit(gpa);
    }

    pub fn turn(s: *Stage, gpa: Allocator) bool {
        const more = s.moving and !s.frozen;
        s.lenses.sweep(gpa);
        s.feels.sweep(gpa);
        s.cover = null;
        s.panel = null;
        s.frosts = 0;
        s.moving = false;
        if (s.grab.over) s.grab = .{};
        if (!s.frozen) s.now = 0;
        return more;
    }

    fn touched(s: *const Stage, key: u64) ?*const Grab {
        return if (s.grab.key == key) &s.grab else null;
    }

    fn moment(s: *Stage, p: *const Painter) motion.Moment {
        if (s.now == 0) s.now = @as(f64, @floatFromInt(units.clock(.MONOTONIC))) / 1e6;
        return .{ .now = s.now, .reduced = quiet(p) };
    }
};

pub fn quiet(p: *const Painter) bool {
    return p.still or p.access.reduce_motion;
}

pub fn carried(p: *const Painter) bool {
    return p.stage.grab.kind == .lens and p.stage.grab.phase != .down;
}

pub fn keyOf(scene: u32, id: []const u8) u64 {
    return std.hash.Wyhash.hash(scene, id);
}

fn darkTone(p: *const Painter) bool {
    const c = p.theme.text;
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] > 0.5;
}

fn skinOf(p: *const Painter, fill: Color) lens.Skin {
    return .{ .fill = fill, .dark = darkTone(p), .see_through = p.backdrop < 1 };
}

fn unit(value: f64) f32 {
    return @floatCast(std.math.clamp(value, 0, 1));
}

fn shade(p: *Painter, frame: *const Frame) void {
    for (frame.shadows) |one| p.shadow(frame.rect, @splat(frame.radius), one);
}

fn pour(p: *Painter, frame: *const Frame) void {
    p.glass(frame.rect, &.{
        .optics = &frame.glass,
        .radius = frame.radius,
        .tint = frame.glass.fill,
    }, .{});
}

pub fn segment(p: *Painter, scene: u32, n: *const Node, box: *const Box) bool {
    if (n.parent == types.none) return false;
    const nodes = @as([*]const Node, @ptrCast(n)) - (n.end - 1);
    const boxes = @as([*]const Box, @ptrCast(box)) - (n.end - 1);
    const first = n.parent + 1;
    const last = nodes[n.parent].end;
    var pick: ?*const Node = null;
    var after = n;
    for (nodes[first..last], boxes[first..last]) |*node, *b| {
        if (pick == null and node.active and node != n) pick = node;
        if (b.shown and !b.hidden and b.layer == box.layer) after = node;
    }
    const option = pick orelse return false;
    const key = keyOf(scene, n.id);
    const slot = p.stage.lenses.take(p.gpa, key) orelse return false;
    const body = &slot.body;
    const home = boxes[n.parent].rect;
    var place = box.rect;
    place.x -= home.x;
    place.y -= home.y;
    const seat: lens.Seat = .{ .rect = place, .radius = n.style.radius };
    const old = body.seat.rect;
    const chosen = keyOf(scene, option.id);
    const changed = slot.chosen != chosen;
    slot.chosen = chosen;
    const empty = @min(@min(place.w, place.h), @min(old.w, old.h)) <= 0;
    const grab = if (carried(p) and !p.stage.grab.over) p.stage.touched(key) else null;
    if (empty or !(changed or body.live or grab != null)) {
        body.sit(seat);
        return false;
    }
    if (changed) body.axis = lens.axisOf(&.{ body.seat, seat });
    const when = p.stage.moment(p);
    body.select(when, seat);
    if (grab) |g| carry(body, when, g, .{ home.x, home.y }) else body.release(when);
    const skin = skinOf(p, n.style.background);
    const local = body.step(when, &skin) orelse return false;
    const frame = local.shift(.{ home.x, home.y });
    p.stage.moving = p.stage.moving or frame.moving;
    const left = controls.dim(n.style.background, frame.flat);
    if (frame.flat > 0) p.fill(box.rect, @splat(n.style.radius), left);
    if (@min(frame.rect.w, frame.rect.h) < 1) return true;
    shade(p, &frame);
    if (p.access.reduce_transparency) {
        pour(p, &frame);
    } else {
        const on = nodes[option.end - 1].style.foreground;
        p.stage.cover = .{ .frame = frame, .after = after, .on = on };
    }
    return true;
}

fn carry(body: *lens.Lens, when: motion.Moment, g: *const Grab, origin: [2]f32) void {
    const spot = g.spotIn(origin);
    body.axis = g.axis;
    if (!body.held) body.hold(when, g.seats[g.mine], spot);
    if (g.phase == .pulled) _ = body.drag(when, spot[g.lane()], g.options());
    body.spot = spot;
}

pub fn cover(p: *Painter, n: *const Node) void {
    if (p.stage.cover) |*top| if (top.after == n) {
        pour(p, &top.frame);
        p.stage.cover = null;
    };
}

pub fn inked(p: *const Painter, rect: Rect, own: Color) Color {
    if (p.stage.cover) |*top| return top.frame.label(rect, false, .{ own, top.on });
    return own;
}

const Grip = struct {
    kind: lens.Kind,
    first: Rect,
    span: f32,
    value: f32,
    origin: [2]f32,
    inks: [2]Color,
    pressed: bool,

    fn seat(g: *const Grip, share: f32) lens.Seat {
        var rect = g.first;
        rect.x += g.span * share;
        return .{ .rect = rect, .radius = rect.h / 2 };
    }
};

const Shown = struct {
    share: f32,
    ink: Color,
    rest: Rect,
    frame: ?Frame = null,

    fn draw(s: *const Shown, p: *Painter, seen: bool, under: ?types.Shadow) void {
        if (s.frame) |*frame| {
            shade(p, frame);
            return pour(p, frame);
        }
        if (!seen) return;
        const round: Radii = @splat(s.rest.h / 2);
        if (under) |one| p.shadow(s.rest, round, one);
        p.fill(s.rest, round, s.ink);
    }
};

fn drive(p: *Painter, key: u64, grip: *const Grip) Shown {
    const seat = grip.seat(grip.value);
    var rest = seat.rect;
    rest.x += grip.origin[0];
    rest.y += grip.origin[1];
    var out: Shown = .{ .share = grip.value, .ink = blend(grip.inks, grip.value), .rest = rest };
    const slot = p.stage.lenses.take(p.gpa, key) orelse return out;
    const body = &slot.body;
    const when = p.stage.moment(p);
    const middle = seat.rect.x + seat.rect.w / 2;
    body.kind = grip.kind;
    const grab = if (grip.pressed) p.stage.touched(key) else null;
    if (grip.pressed and !body.held) {
        const from = if (body.ready) body.seat else seat;
        body.hold(when, from, .{ middle, seat.rect.y + seat.rect.h / 2 });
    }
    body.select(when, seat);
    if (grab) |g| body.spot = g.spotIn(grip.origin);
    const pulled = if (grab) |g| g.phase == .pulled and !g.over else false;
    if (body.held and (grip.kind == .thumb or pulled)) {
        const moved = if (pulled) grab.?.at[0] - grab.?.start[0] else 0;
        _ = body.drag(when, middle + moved, &.{ grip.seat(0), grip.seat(1) });
    }
    if (!grip.pressed) body.release(when);
    if (body.live and grip.span > 0) {
        const start = grip.first.x + grip.first.w / 2;
        out.share = unit((body.place[0].get(when.now).value - start) / grip.span);
        out.ink = blend(grip.inks, out.share);
    }
    const skin = skinOf(p, out.ink);
    const local = body.step(when, &skin) orelse return out;
    p.stage.moving = p.stage.moving or local.moving;
    out.frame = local.shift(grip.origin);
    return out;
}

fn blend(inks: [2]Color, share: f32) Color {
    var out: Color = undefined;
    for (&out, inks[0], inks[1]) |*channel, a, b| channel.* = presets.mix(.{ a, b }, share);
    return out;
}

pub fn toggle(
    p: *Painter,
    scene: u32,
    n: *const Node,
    track: Rect,
    checked: bool,
    pressed: bool,
) void {
    const shown = drive(p, keyOf(scene, n.id), &.{
        .kind = .knob,
        .first = .{ .x = 2, .y = 2, .w = 21, .h = 16 },
        .span = knob_span,
        .value = if (checked) 1 else 0,
        .origin = .{ track.x, track.y },
        .inks = .{ p.theme.knob, p.theme.on_accent },
        .pressed = pressed,
    });
    const round: Radii = @splat(track.h / 2);
    if (shown.share < 1) p.fill(track, round, p.theme.rail);
    if (shown.share > 0) p.fill(track, round, controls.dim(p.theme.accent, shown.share));
    shown.draw(p, true, null);
}

pub const Rail = struct {
    track: Rect,
    value: f32,
    size: f32,
    room: f32,
    back: Color,
    lead: Color,
    knob: Color,
};

pub fn slider(
    p: *Painter,
    scene: u32,
    n: *const Node,
    rail: *const Rail,
    state: types.State,
) void {
    const tr = rail.track;
    const long = 1.94 * rail.size;
    const edge = (long - rail.room) / 2;
    const shown: Shown = if (rail.size > 0) drive(p, keyOf(scene, n.id), &.{
        .kind = .thumb,
        .first = .{
            .x = edge - long / 2,
            .y = (tr.h - rail.size) / 2,
            .w = long,
            .h = rail.size,
        },
        .span = @max(0, tr.w - 2 * edge),
        .value = rail.value,
        .origin = .{ tr.x, tr.y },
        .inks = @splat(rail.knob),
        .pressed = state.pressed,
    }) else .{ .share = rail.value, .ink = rail.knob, .rest = .{} };
    const round: Radii = @splat(tr.h / 2);
    p.fill(tr, round, rail.back);
    const wide = @max(tr.w * shown.share, tr.h);
    const lead: Rect = .{ .x = tr.x, .y = tr.y, .w = wide, .h = tr.h };
    if (shown.share > 0) p.fill(lead, round, rail.lead);
    const fixed = rail.room > 0;
    const under: ?types.Shadow = if (fixed) tokens.shadow.dark.thumb else null;
    shown.draw(p, fixed or state.hovered or state.pressed, under);
}

pub const Shape = struct { rect: Rect, radii: Radii, fill: Color, line: Color, width: f32 };

const Levels = struct {
    touch: liquid.Touch = .{},
    lift: f32,
    press: f32,
    white: f32 = 0,
    light: ?liquid.Glow.Light = null,
    spot: [2]f32,
};

fn feel(p: *Painter, key: u64, r: Rect, when: motion.Moment, state: types.State) Levels {
    const hot: f32 = if (state.hovered or state.pressed) 1 else 0;
    const held: f32 = if (state.pressed) 1 else 0;
    const middle = [2]f32{ r.w / 2, r.h / 2 };
    var out: Levels = .{ .lift = hot, .press = held, .spot = middle };
    const feels = &p.stage.feels;
    if (when.reduced or (hot == 0 and !feels.map.contains(key))) return out;
    const own = feels.take(p.gpa, key) orelse return out;
    if (held > own.tracks[3].to) {
        own.lit_at = when.now;
        own.spot = if (p.stage.touched(key)) |g| g.spotIn(.{ r.x, r.y }) else middle;
    }
    const white = if (state.pressed) pace.light_rise else pace.light_fade;
    const rates = [5]types.Transition{ pace.hover_x, pace.hover_y, pace.press, pace.press, white };
    var at: [5]f32 = undefined;
    var moving = false;
    for (&own.tracks, &at, rates, [5]f32{ hot, hot, hot, held, held }) |*track, *to, rate, goal| {
        lens.aim(track, when.now, rate, goal);
        const s = track.get(when.now);
        to.* = @floatCast(s.value);
        moving = moving or !s.done;
    }
    if (own.lit_at) |since| {
        out.light = pace.glow.at(when.now - since);
        if (out.light == null) own.lit_at = null else moving = true;
    }
    own.seen = moving or hot > 0;
    p.stage.moving = p.stage.moving or moving;
    out.touch = .{ .hover = .{ at[0], at[1] }, .content = at[2], .press = at[3] };
    out.lift = unit(at[2]);
    out.press = unit(at[3]);
    out.white = unit(at[4]);
    if (out.white > 0 or out.light != null) out.spot = own.spot;
    return out;
}

pub fn button(
    p: *Painter,
    scene: u32,
    n: *const Node,
    shape: *const Shape,
    state: types.State,
) void {
    const when = p.stage.moment(p);
    const r = shape.rect;
    const levels = feel(p, keyOf(scene, n.id), r, when, state);
    const grown = liquid.swell(.{ r.w, r.h }, levels.touch);
    const body: Rect = .{
        .x = r.x - grown.side[0],
        .y = r.y - grown.side[1],
        .w = r.w + 2 * grown.side[0],
        .h = r.h + 2 * grown.side[1],
    };
    const radii = shape.radii * @as(Radii, @splat(body.h / @max(1, r.h)));
    const middle = [2]f32{ r.x + r.w / 2, r.y + r.h / 2 };
    const level = @max(levels.lift, levels.press);
    const solid = shape.fill[3] > 0;
    if (solid or (level > 0 and !p.access.reduce_transparency)) {
        var made = presets.resolve(.button, &.{
            .size = .{ body.w, body.h },
            .radii = radii,
            .color = shape.fill,
            .base = p.theme.background,
            .dark = darkTone(p),
            .ground = p.backdrop,
            .pixel = 1 / p.scale,
            .press = levels.press,
        }).?;
        const white = liquid.pressWhite(darkTone(p)) * levels.white;
        const reach = liquid.lightRadius(.{ body.w, body.h });
        const spot = [2]f32{ r.x + levels.spot[0], r.y + levels.spot[1] };
        made.glass.press = .{ spot[0], spot[1], reach, white };
        if (levels.light) |light| {
            made.glass.glow = .{ spot[0], spot[1], light.heights * r.h, light.amount };
        }
        if (solid) {
            for (made.shadows.?) |one| p.shadow(body, radii, one);
        } else {
            made.glass.light *= level;
            made.glass.rim *= level;
        }
        const corners: [4]f32 = radii;
        p.glass(body, &.{ .optics = &made.glass, .corners = corners, .tint = shape.fill }, .{});
    }
    const lift = 0.06 * (levels.lift + levels.press);
    if (lift > 0) p.fill(body, radii, controls.dim(n.style.foreground, lift));
    p.outline(body, radii, shape.line, shape.width);
    const back = 1 - grown.content;
    p.transform(.{ middle[0] * back, middle[1] * back }, @splat(grown.content));
}

fn presetOf(n: *const Node) ?presets.Preset {
    const asked = if (n.style.paint) |pt| pt.glass else null;
    const preset: presets.Preset = if (asked) |options| options.preset else .custom;
    return switch (preset) {
        .sheet, .frost, .surface => preset,
        else => if (n.widget == .popup) .surface else null,
    };
}

fn lay(
    p: *Painter,
    asked: presets.Preset,
    r: Rect,
    radii: Radii,
    color: Color,
    shaded: bool,
) void {
    const full = p.stage.frosts == most_frosts;
    const preset: presets.Preset = if (full) .sheet else asked;
    if (preset != .sheet) p.stage.frosts += 1;
    const made = presets.resolve(preset, &.{
        .size = .{ r.w, r.h },
        .radii = radii,
        .color = color,
        .base = p.theme.background,
        .ink = .muted,
        .dark = darkTone(p),
        .ground = p.backdrop,
        .pixel = 1 / p.scale,
    }) orelse return;
    if (made.lifted and !shaded) p.shadow(r, radii, tokens.shadow.dark.float);
    const corners: [4]f32 = radii;
    p.glass(r, &.{ .optics = &made.glass, .corners = corners, .tint = color }, .{});
    p.outline(r, radii, made.line, made.line_width);
}

pub fn pane(p: *Painter, n: *const Node, r: Rect, radii: Radii, ground: Color) bool {
    if (p.stage.panel == n) return true;
    const preset = presetOf(n) orelse return false;
    const shaded = if (n.style.paint) |pt| pt.shadow != null else false;
    if (n.widget == .popup and ground[3] == 0) {
        lay(p, preset, r, @splat(tokens.radius.xl), p.theme.popover, shaded);
    } else lay(p, preset, r, radii, ground, shaded);
    return true;
}

pub fn panel(p: *Painter, n: *const Node, rim: Rect, radii: Radii) bool {
    if (p.look.material != .liquid) return false;
    const preset = presetOf(n) orelse return false;
    p.stage.panel = n;
    lay(p, preset, rim, radii, n.style.background, true);
    return true;
}

const testing = std.testing;
const fixtures = @import("../fixtures.zig");
const Marks = struct { glass: usize = 0, last_glass: usize = 0, last_item: usize = 0 };

fn studio() Painter {
    return .{
        .gpa = testing.allocator,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(testing.allocator),
        .look = tokens.look.liquid,
        .trace = false,
        .depth = 1,
    };
}

fn shut(p: *Painter) void {
    p.stage.deinit(p.gpa);
    p.arena.deinit();
}

fn show(p: *Painter, at: f64, list: []const Node, boxes: []const Box, state: types.State) bool {
    p.layers[0].clearRetainingCapacity();
    p.stage.now = at;
    for (list, boxes) |*node, *box| controls.draw(p, undefined, 1, node, box, state, null);
    return p.stage.turn(p.gpa);
}

fn marksOf(p: *const Painter) Marks {
    var out: Marks = .{};
    for (p.layers[0].items, 0..) |op, at| switch (op) {
        .item => out.last_item = at,
        .push => |value| if (value.group.glass != null) {
            out.glass += 1;
            out.last_glass = at;
        },
        .pop => {},
    };
    return out;
}

fn glassOf(p: *const Painter) ?@import("zui").Glass {
    for (p.layers[0].items) |op| switch (op) {
        .push => |value| if (value.group.glass) |found| return found.*,
        else => {},
    };
    return null;
}

const option_style: types.Style = .{ .background = .{ 0.2, 0.2, 0.2, 1 } };
const thumb_paint: types.Paint = .{ .thumb = true, .ease = tokens.motion.slide };
const thumb_style: types.Style = .{
    .background = .{ 1, 1, 1, 0.18 },
    .radius = 16,
    .paint = &thumb_paint,
};

const Row = struct {
    list: [4]Node,
    boxes: [4]Box,

    fn init() Row {
        var row: Row = .{
            .list = .{
                fixtures.node("row", .container, &fixtures.plain),
                fixtures.node("thumb", .{ .surface = "" }, &thumb_style),
                fixtures.node("a", .{ .surface = "" }, &option_style),
                fixtures.node("b", .{ .surface = "" }, &option_style),
            },
            .boxes = .{
                fixtures.box(10, 10, 164, 32, 0),
                fixtures.box(10, 10, 80, 32, 0),
                fixtures.box(10, 10, 80, 32, 0),
                fixtures.box(94, 10, 80, 32, 0),
            },
        };
        for (row.list[1..], 2..) |*node, end| {
            node.parent = 0;
            node.end = @intCast(end);
        }
        row.list[0].end = row.list.len;
        row.pick(2);
        return row;
    }

    fn pick(row: *Row, at: usize) void {
        for (row.list[2..], 2..) |*node, k| node.active = k == at;
        row.boxes[1].rect = row.boxes[at].rect;
    }
};

test "a selection change sends one lens above the labels, then the flat thumb rests again" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    try testing.expect(!show(&p, 1000, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    row.pick(3);
    try testing.expect(show(&p, 1010, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(f32, 1), glassOf(&p).?.frost);
    try testing.expect(show(&p, 1130, &row.list, &row.boxes, .{}));
    const marks = marksOf(&p);
    try testing.expectEqual(@as(usize, 1), marks.glass);
    try testing.expect(marks.last_glass > marks.last_item);
    try testing.expect(glassOf(&p).?.frost < 0.5);
    var at: f64 = 1130;
    while (show(&p, at, &row.list, &row.boxes, .{})) at += 6.25;
    try testing.expect(at > 1300 and at < 3000);
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    const boxed = for (p.layers[0].items) |op| {
        if (op == .item and op.item.value == .box) break op.item.value.box.rect;
    } else return error.NoThumb;
    try fixtures.expectRect(row.boxes[3].rect, boxed);
}

test "a label below the lens goes to the colour of the selected label, and a scroll sends no lens" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    const own: Color = .{ 0.5, 0.5, 0.5, 1 };
    _ = show(&p, 1000, &row.list, &row.boxes, .{});
    for (&row.boxes) |*box| box.rect.y += 40;
    try testing.expect(!show(&p, 1010, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    row.pick(3);
    _ = show(&p, 1020, &row.list, &row.boxes, .{});
    p.stage.now = 1140;
    for (row.list[0..2], row.boxes[0..2]) |*node, *box| {
        controls.draw(&p, undefined, 1, node, box, .{}, null);
    }
    const top = &p.stage.cover.?;
    try testing.expect(top.after == &row.list[3]);
    try testing.expectEqual(option_style.foreground, inked(&p, top.frame.rect, top.on));
    const far: Rect = .{ .x = 900, .y = 900, .w = 20, .h = 20 };
    try testing.expectEqual(own, inked(&p, far, own));
    top.on = .{ 1, 1, 1, 1 };
    try testing.expect(inked(&p, top.frame.rect, own)[0] > own[0]);
}

test "a change from liquid to dark in the middle of a travel ends each lens in the next paint" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    _ = show(&p, 1000, &row.list, &row.boxes, .{});
    row.pick(3);
    _ = show(&p, 1010, &row.list, &row.boxes, .{});
    try testing.expect(show(&p, 1100, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    p.look = tokens.look.dark;
    try testing.expect(!show(&p, 1106, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    try testing.expectEqual(@as(u32, 0), p.stage.lenses.map.capacity());
    try testing.expectEqual(@as(u32, 0), p.stage.feels.map.capacity());
    try testing.expect(p.stage.cover == null);
}

test "reduced motion and reduced transparency put no lens above the labels" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    p.access.reduce_motion = true;
    for ([_]usize{ 2, 3, 2 }) |at| {
        row.pick(at);
        try testing.expect(!show(&p, 1000, &row.list, &row.boxes, .{}));
        try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    }
    p.access = .{ .reduce_transparency = true };
    row.pick(3);
    try testing.expect(show(&p, 1000, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
}

test "a held switch is a lens which asks for no frame after its motion, and a tap moves it" {
    var p = studio();
    defer shut(&p);
    const off: types.Widget = .{ .toggle = .{ .checked = false } };
    var list = [_]Node{fixtures.node("wifi", off, &fixtures.plain)};
    const boxes = [_]Box{fixtures.box(0, 0, 36, 20, 0)};
    try testing.expect(!show(&p, 1000, &list, &boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    const down: types.State = .{ .pressed = true };
    var at: f64 = 1010;
    while (show(&p, at, &list, &boxes, down)) at += 6.25;
    try testing.expect(at < 3000);
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    try testing.expect(glassOf(&p).?.frost < 0.01);
    list[0].widget.toggle.checked = true;
    while (show(&p, at, &list, &boxes, .{})) at += 6.25;
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    const seat = p.stage.lenses.map.get(keyOf(1, "wifi")).?.body.seat.rect;
    try fixtures.expectRect(.{ .x = 13, .y = 2, .w = 21, .h = 16 }, seat);
}

test "a held slider follows its value with a lens, and a value change at rest sends none" {
    var p = studio();
    defer shut(&p);
    var list = [_]Node{fixtures.node("volume", fixtures.slider(), &fixtures.plain)};
    const boxes = [_]Box{fixtures.box(0, 0, 214, 40, 0)};
    try testing.expect(!show(&p, 1000, &list, &boxes, .{}));
    list[0].widget.range.value = 0.5;
    try testing.expect(!show(&p, 1010, &list, &boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    const down: types.State = .{ .pressed = true };
    try testing.expect(show(&p, 1020, &list, &boxes, down));
    list[0].widget.range.value = 0.8;
    var at: f64 = 1030;
    while (show(&p, at, &list, &boxes, down)) at += 6.25;
    try testing.expect(at < 3000);
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    while (show(&p, at, &list, &boxes, .{})) at += 6.25;
    try testing.expect(at < 5000);
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
}

test "open surfaces are frosted up to the limit of one frame, and more of them are sheets" {
    var p = studio();
    defer shut(&p);
    const float = tokens.shadow.dark.float;
    const held: types.Paint = .{ .shadow = float, .glass = &.{ .preset = .surface } };
    const ground: Color = .{ 0.13, 0.13, 0.13, 0.78 };
    const framed: types.Style = .{ .background = ground, .border = 1, .radius = 9, .paint = &held };
    var list: [most_frosts + 2]Node = undefined;
    list[0] = fixtures.node("menu", fixtures.popup(true), &fixtures.plain);
    for (list[1..]) |*node| node.* = fixtures.node("dialog", .container, &framed);
    const boxes: [list.len]Box = @splat(fixtures.box(10, 10, 80, 60, 0));
    for (0..2) |_| {
        try testing.expect(!show(&p, 1000, &list, &boxes, .{}));
        var frosted: usize = 0;
        var count: usize = 0;
        var shadows: usize = 0;
        for (p.layers[0].items) |op| switch (op) {
            .push => |value| if (value.group.glass) |found| {
                frosted += @intFromBool(found.source == .frost);
                const round: f32 = if (count == 0) tokens.radius.xl else 9;
                try testing.expectEqual(round, found.radii[0]);
                count += 1;
            },
            .item => |one| shadows += @intFromBool(one.value == .shadow),
            .pop => {},
        };
        try testing.expectEqual(@as(usize, most_frosts), frosted);
        try testing.expectEqual(list.len, count);
        try testing.expectEqual(list.len, shadows);
    }
    p.look = tokens.look.dark;
    _ = show(&p, 1000, &list, &boxes, .{});
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
}

test "a held slider keeps the lens at its present value" {
    var p = studio();
    defer shut(&p);
    var list = [_]Node{fixtures.node("volume", fixtures.slider(), &fixtures.plain)};
    list[0].widget.range.value = 0.6;
    const boxes = [_]Box{fixtures.box(0, 0, 214, 40, 0)};
    _ = show(&p, 1000, &list, &boxes, .{});
    var at: f64 = 1010;
    while (show(&p, at, &list, &boxes, .{ .pressed = true })) at += 6.25;
    const body = &p.stage.lenses.map.getPtr(keyOf(1, "volume")).?.body;
    const track = controls.track(&list[0], &boxes[0]);
    const middle: f32 = @floatCast(track.x + body.place[0].get(at).value);
    const long = 1.94 * 14.0;
    const edge = (long - 14.0) / 2.0;
    try testing.expectApproxEqAbs(track.x + edge + 0.6 * (track.w - 2 * edge), middle, 0.01);
}

test "a button at rest is one still sheet, grows with hover and press and forgets its motion" {
    var p = studio();
    defer shut(&p);
    const filled: types.Style = .{ .background = .{ 1, 1, 1, 0.1 }, .radius = 20 };
    const list = [_]Node{fixtures.node("go", .{ .button = "" }, &filled)};
    const boxes = [_]Box{fixtures.box(10, 10, 100, 40, 0)};
    try testing.expect(!show(&p, 1000, &list, &boxes, .{}));
    const rest = glassOf(&p).?;
    try testing.expectEqual(.none, rest.source);
    try testing.expectEqual(@as(f32, 20), rest.radii[0]);
    try testing.expectEqual(@as(u32, 0), p.stage.feels.map.count());
    const down: types.State = .{ .hovered = true, .pressed = true };
    var at: f64 = 1010;
    while (show(&p, at, &list, &boxes, down)) at += 6.25;
    try testing.expect(at < 5000);
    const held = glassOf(&p).?;
    try testing.expect(held.radii[0] > 20 and held.light > rest.light and held.press[3] > 0);
    while (show(&p, at, &list, &boxes, .{})) at += 6.25;
    try testing.expect(at < 9000);
    try testing.expectEqual(rest.radii, glassOf(&p).?.radii);
    try testing.expectEqual(@as(u32, 0), p.stage.feels.map.capacity());
    const bare = [_]Node{fixtures.button("bare")};
    _ = show(&p, at, &bare, &boxes, .{});
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    _ = show(&p, at, &bare, &boxes, .{ .hovered = true });
    _ = show(&p, at + 60, &bare, &boxes, .{ .hovered = true });
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
}

const interact = @import("../interact/interact.zig");
const keys = @import("../interact/keys.zig");
const loop = @import("loop");
const window = @import("../window/window.zig");

const Hand = struct {
    clock: loop.ManualClock = .{},
    events: loop.Loop = undefined,
    win: window.Window = undefined,
    plan: layout.Layout = .{ .gpa = testing.allocator, .texts = undefined, .table = .liquid },
    probe: keys.Probe = .{},
    state: std.heap.ArenaAllocator = .init(testing.allocator),
    i: *interact.Interact = undefined,

    fn open(h: *Hand, p: *Painter, scenes: []const interact.Scene) !void {
        h.events = try .init(testing.allocator, .{ .clock = .{ .manual = &h.clock } });
        errdefer h.events.deinit();
        try fixtures.idleWindow(&h.win, &h.events);
        const gpa = testing.allocator;
        h.i = try interact.Interact.open(gpa, &h.win, p, undefined, &h.plan, .{
            .context = &h.probe,
            .outcome = keys.Probe.outcome,
            .key = keys.Probe.taken,
            .picture = keys.Probe.picture,
        });
        h.i.scenes = scenes;
    }

    fn close(h: *Hand) void {
        h.i.close();
        h.events.deinit();
        h.state.deinit();
    }

    fn down(h: *Hand, x: f32, y: f32) void {
        h.i.clicked_ms = 0;
        h.probe.sent = "";
        h.i.event(h.state.allocator(), .{ .press = .{ .x = x, .y = y, .button = 1 } });
    }

    fn move(h: *Hand, x: f32, y: f32) void {
        h.i.event(h.state.allocator(), .{ .motion = .{ .x = x, .y = y, .button = 1 } });
    }

    fn up(h: *Hand, x: f32, y: f32, sent: []const u8) !void {
        h.i.event(h.state.allocator(), .{ .release = .{ .x = x, .y = y, .button = 1 } });
        try testing.expectEqualStrings(sent, h.probe.sent);
    }
};

fn calm(p: *Painter, from: f64, list: []const Node, boxes: []const Box, state: types.State) !f64 {
    var at = from;
    while (show(p, at, list, boxes, state)) : (at += 6.25) {
        if (at > from + 3000) return error.StillMoving;
    }
    return at;
}

fn aimOf(p: *const Painter, id: []const u8) f32 {
    return @floatCast(p.stage.lenses.map.getPtr(keyOf(1, id)).?.body.place[0].to);
}

test "a click selects in its release event, and glass grows below a press of 100 ms" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    for (&row.boxes) |*box| box.clip = .{ .w = 400, .h = 200 };
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &row.list, .boxes = &row.boxes }};
    var hand: Hand = .{};
    try hand.open(&p, &scenes);
    defer hand.close();
    _ = show(&p, 1000, &row.list, &row.boxes, .{});
    hand.down(134, 26);
    try testing.expect(!show(&p, 1010, &row.list, &row.boxes, .{}));
    try hand.up(134, 26, "b");
    row.pick(3);
    try testing.expect(show(&p, 1020, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    const rest = try calm(&p, 1030, &row.list, &row.boxes, .{});
    hand.down(50, 26);
    hand.clock.advance(99 * std.time.ns_per_ms);
    try hand.events.turn(0);
    try testing.expect(p.stage.grab.phase == .down);
    hand.clock.advance(std.time.ns_per_ms);
    try hand.events.turn(0);
    try testing.expect(p.stage.grab.phase == .grown);
    try testing.expect(show(&p, rest, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    const open = try calm(&p, rest + 10, &row.list, &row.boxes, .{});
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    try testing.expectApproxEqAbs(@as(f32, 40), aimOf(&p, "thumb"), 0.01);
    try hand.up(300, 90, "");
    _ = try calm(&p, open, &row.list, &row.boxes, .{});
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    try testing.expectApproxEqAbs(@as(f32, 124), aimOf(&p, "thumb"), 0.01);
}

test "a drag of 4 px moves the lens up to the last option, and the release selects the nearest" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    for (&row.boxes) |*box| box.clip = .{ .w = 400, .h = 200 };
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &row.list, .boxes = &row.boxes }};
    var hand: Hand = .{};
    try hand.open(&p, &scenes);
    defer hand.close();
    _ = show(&p, 1000, &row.list, &row.boxes, .{});
    hand.down(50, 26);
    try testing.expect(p.stage.grab.phase == .grown);
    hand.move(53, 26);
    try testing.expect(p.stage.grab.phase == .grown);
    hand.move(120, 26);
    try testing.expect(p.stage.grab.phase == .pulled);
    var at = try calm(&p, 1010, &row.list, &row.boxes, .{});
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    try testing.expectApproxEqAbs(@as(f32, 110), aimOf(&p, "thumb"), 0.01);
    try testing.expectEqual(@as(f32, 120), glassOf(&p).?.press[0]);
    hand.move(400, 26);
    at = try calm(&p, at, &row.list, &row.boxes, .{});
    try testing.expectApproxEqAbs(@as(f32, 124), aimOf(&p, "thumb"), 0.01);
    try hand.up(400, 26, "b");
    row.pick(3);
    at = try calm(&p, at, &row.list, &row.boxes, .{});
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    hand.down(134, 26);
    hand.move(60, 26);
    _ = show(&p, at, &row.list, &row.boxes, .{});
    hand.move(130, 26);
    try hand.up(130, 26, "");
    at = try calm(&p, at + 10, &row.list, &row.boxes, .{});
    p.access.reduce_motion = true;
    hand.down(134, 26);
    hand.move(50, 26);
    try testing.expect(p.stage.grab.kind == null);
    try testing.expect(!show(&p, at, &row.list, &row.boxes, .{}));
    try testing.expectEqual(@as(usize, 0), marksOf(&p).glass);
    try hand.up(50, 26, "");
}

test "a thumb with no drag keeps its lens in place, and a click still selects" {
    var p = studio();
    defer shut(&p);
    var row = Row.init();
    for (&row.boxes) |*box| box.clip = .{ .w = 400, .h = 200 };
    const still: types.Paint = .{ .thumb = true, .thumb_drag = false };
    var style = thumb_style;
    style.paint = &still;
    row.list[1].style = &style;
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &row.list, .boxes = &row.boxes }};
    var hand: Hand = .{};
    try hand.open(&p, &scenes);
    defer hand.close();
    _ = show(&p, 1000, &row.list, &row.boxes, .{});
    hand.down(50, 26);
    hand.move(120, 26);
    try testing.expect(p.stage.grab.phase == .grown);
    _ = try calm(&p, 1010, &row.list, &row.boxes, .{});
    try testing.expectEqual(@as(usize, 1), marksOf(&p).glass);
    try testing.expectApproxEqAbs(@as(f32, 40), aimOf(&p, "thumb"), 0.01);
    try hand.up(120, 26, "");
    hand.down(134, 26);
    try hand.up(134, 26, "b");
}

test "a flick turns the switch in its direction, and a slow drag turns it after the middle" {
    var p = studio();
    defer shut(&p);
    const off: types.Widget = .{ .toggle = .{ .checked = false } };
    var list = [_]Node{fixtures.node("wifi", off, &fixtures.plain)};
    const boxes = [_]Box{fixtures.box(0, 0, 36, 20, 0)};
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var hand: Hand = .{};
    try hand.open(&p, &scenes);
    defer hand.close();
    _ = show(&p, 1000, &list, &boxes, .{});
    hand.down(8, 10);
    hand.move(14, 10);
    const at = try calm(&p, 1010, &list, &boxes, .{ .pressed = true });
    try testing.expectApproxEqAbs(@as(f32, 18.5), aimOf(&p, "wifi"), 0.01);
    try hand.up(18, 10, "wifi");
    list[0].widget.toggle.checked = true;
    _ = try calm(&p, at, &list, &boxes, .{});
    try testing.expectApproxEqAbs(@as(f32, 23.5), aimOf(&p, "wifi"), 0.01);
    hand.down(24, 10);
    hand.move(34, 10);
    try hand.up(35, 10, "");
    hand.down(24, 10);
    hand.move(22, 10);
    try hand.up(22, 10, "wifi");
    var slow: Grab = .{ .kind = .knob, .at = .{ 5, 0 } };
    slow.trail.note(0, 0);
    try testing.expect(!slow.turns(1000, false));
    slow.at[0] = 6;
    try testing.expect(slow.turns(1000, false));
    slow.at[0] = -6;
    try testing.expect(slow.turns(1000, true));
    slow.at[0] = 9;
    try testing.expect(slow.turns(80, false) and !slow.turns(80, true));
}

test "a slider press with no new value asks for a paint in the liquid look only" {
    var p = studio();
    defer shut(&p);
    const list = [_]Node{fixtures.node("volume", fixtures.slider(), &fixtures.plain)};
    const boxes = [_]Box{fixtures.box(0, 0, 90, 40, 0)};
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var hand: Hand = .{};
    try hand.open(&p, &scenes);
    defer hand.close();
    for ([_]tokens.Look{ tokens.look.liquid, tokens.look.dark }) |look| {
        p.look = look;
        hand.plan.table = look.motion;
        hand.down(5, 30);
        try hand.up(5, 30, "");
        _ = hand.i.takeArrival();
        hand.down(5, 30);
        try testing.expectEqual(look.material == .liquid, hand.i.takeArrival());
        try hand.up(5, 30, "");
    }
}

test "the light of a button is at the pointer, and a press with no pointer has it in the middle" {
    var p = studio();
    defer shut(&p);
    const filled: types.Style = .{ .background = .{ 1, 1, 1, 0.1 }, .radius = 20 };
    const list = [_]Node{fixtures.node("go", .{ .button = "" }, &filled)};
    const boxes = [_]Box{fixtures.box(10, 10, 60, 40, 0)};
    const scenes = [_]interact.Scene{.{ .id = 1, .list = &list, .boxes = &boxes }};
    var hand: Hand = .{};
    try hand.open(&p, &scenes);
    defer hand.close();
    const held: types.State = .{ .pressed = true };
    hand.down(20, 18);
    _ = show(&p, 1000, &list, &boxes, held);
    _ = show(&p, 1050, &list, &boxes, held);
    const near = glassOf(&p).?;
    try testing.expect(near.press[3] > 0 and near.glow[3] > 0);
    try testing.expectEqual([2]f32{ 20, 18 }, near.press[0..2].*);
    try testing.expectEqual([2]f32{ 20, 18 }, near.glow[0..2].*);
    try hand.up(20, 18, "go");
    const at = try calm(&p, 1060, &list, &boxes, .{});
    _ = show(&p, at, &list, &boxes, held);
    _ = show(&p, at + 50, &list, &boxes, held);
    try testing.expectEqual([2]f32{ 40, 30 }, glassOf(&p).?.press[0..2].*);
}
