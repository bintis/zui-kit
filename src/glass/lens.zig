// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const units = @import("../units.zig");
const motion = @import("../layout/motion.zig");
const presets = @import("presets.zig");
const liquid = @import("values").liquid;
const zui = @import("zui");

const Track = motion.Track;
const Moment = motion.Moment;
const pace = liquid.motion;
const mix = presets.mix;

pub const Kind = enum(u8) { lens, knob, thumb };
pub const Axis = enum(u8) { x, y };

pub const Seat = struct {
    rect: units.Rect = .{},
    radius: f32 = 0,

    fn goals(s: *const Seat) [5]f64 {
        const r = s.rect;
        const round = @min(s.radius, @min(r.w, r.h) / 2);
        return .{ r.x + r.w / 2, r.y + r.h / 2, r.w, r.h, round };
    }
};

const Traits = struct {
    grow: [2]f32,
    springy: bool = false,
    height: f32 = 1,
    bevel: [2]f32,
    bend: [2]f32,
    magnify: f32 = 0,
    shadow_rest: f32 = 0,
    shadow_blur: [2]f32,
    shadow_drop: [2]f32,
    lead: f32 = 0,
    stretch_max: f32 = 0,
    travels: bool = true,
    lands: bool = false,
    buds: bool = false,
    arrive: f32 = 0,
    by_span: bool = false,
    travel: types.Transition,
    drag: types.Transition,
};

const lens_traits: Traits = .{
    .grow = .{ 0.12, 0.35 },
    .springy = true,
    .bevel = .{ 0.42, 0.7 },
    .bend = .{ 0.0675, 0.416 },
    .magnify = 0.12,
    .shadow_rest = 1,
    .shadow_blur = .{ 0.23, 0.38 },
    .shadow_drop = .{ 0.124, 0.25 },
    .lands = true,
    .buds = true,
    .arrive = liquid.arrive,
    .travel = pace.slide,
    .drag = pace.drag,
};

const knob_traits: Traits = .{
    .grow = .{ 0.55, 0.55 },
    .bevel = .{ 0.42, 0.8 },
    .bend = .{ 0.0784, 0.51 },
    .shadow_blur = .{ 0.26, 0.44 },
    .shadow_drop = .{ 0.14, 0.28 },
    .arrive = 0.08,
    .by_span = true,
    .travel = pace.knob,
    .drag = pace.drag,
};

const thumb_traits: Traits = .{
    .grow = .{ 0.86, 0.76 },
    .height = 1.76,
    .bevel = .{ 0.24, 0.52 },
    .bend = .{ 0.05, 0.31 },
    .shadow_blur = .{ 0.17, 0.28 },
    .shadow_drop = .{ 0.09, 0.18 },
    .lead = 0.18,
    .stretch_max = 0.04,
    .travels = false,
    .travel = pace.value,
    .drag = pace.value,
};

fn traitsOf(kind: Kind) *const Traits {
    return switch (kind) {
        .lens => &lens_traits,
        .knob => &knob_traits,
        .thumb => &thumb_traits,
    };
}

pub const Skin = struct {
    fill: units.Color,
    high: f32 = 1,
    dark: bool = true,
    see_through: bool = false,
};

pub const Frame = struct {
    rect: units.Rect,
    radius: f32,
    clear: f32,
    glass: zui.Glass,
    shadows: [2]types.Shadow,
    flat: f32,
    moving: bool,

    pub fn shift(f: Frame, by: [2]f32) Frame {
        var out = f;
        out.rect.x += by[0];
        out.rect.y += by[1];
        for (0..2) |k| {
            out.glass.glow[k] += by[k];
            out.glass.press[k] += by[k];
        }
        return out;
    }

    pub fn share(f: *const Frame, box: units.Rect, chosen: bool) f32 {
        if (chosen) return 1;
        const area = box.w * box.h;
        if (area <= 0) return 0;
        const both = f.rect.overlap(box);
        return f.clear * both.w * both.h / area;
    }

    pub fn label(
        f: *const Frame,
        box: units.Rect,
        chosen: bool,
        inks: [2]units.Color,
    ) units.Color {
        const lit = f.share(box, chosen);
        var out: units.Color = undefined;
        for (&out, inks[0], inks[1]) |*channel, off, on| channel.* = mix(.{ off, on }, lit);
        return out;
    }
};

pub fn room(height: f32) [4]f32 {
    return .{ 0.3 * height + 6, 16, 1.1 * height + 8, 16 };
}

pub fn nearest(axis: Axis, seats: []const Seat, at: f32) ?usize {
    var best: ?usize = null;
    var least = std.math.inf(f32);
    for (seats, 0..) |*seat, k| {
        const gap = @abs(middle(axis, seat) - at);
        if (gap >= least) continue;
        least = gap;
        best = k;
    }
    return best;
}

fn middle(axis: Axis, seat: *const Seat) f32 {
    const r = seat.rect;
    return if (axis == .x) r.x + r.w / 2 else r.y + r.h / 2;
}

pub fn axisOf(seats: []const Seat) Axis {
    const ends = [2]*const Seat{ &seats[0], &seats[seats.len - 1] };
    const across = @abs(middle(.x, ends[1]) - middle(.x, ends[0]));
    const down = @abs(middle(.y, ends[1]) - middle(.y, ends[0]));
    return if (down > across) .y else .x;
}

pub const Trail = struct {
    marks: [10]Mark = undefined,
    count: usize = 0,

    const Mark = struct { ms: u64, at: f32 };
    const gap_ms = 10;
    const span_ms = 80;
    const quick: f32 = 0.11;

    pub fn note(t: *Trail, ms: u64, at: f32) void {
        if (t.count > 0 and ms -| t.marks[(t.count - 1) % t.marks.len].ms < gap_ms) return;
        t.marks[t.count % t.marks.len] = .{ .ms = ms, .at = at };
        t.count += 1;
    }

    pub fn flick(t: *const Trail, ms: u64, at: f32) ?bool {
        if (t.count == 0) return null;
        const oldest = t.count -| t.marks.len;
        var from = t.marks[oldest % t.marks.len];
        for (oldest..t.count) |k| {
            const mark = t.marks[k % t.marks.len];
            if (ms -| mark.ms >= span_ms) from = mark;
        }
        const gone: f32 = @floatFromInt(std.math.clamp(ms -| from.ms, 1, span_ms));
        const speed = (at - from.at) / gone;
        return if (@abs(speed) >= quick) speed > 0 else null;
    }
};

pub fn aim(track: *Track, now: f64, transition: types.Transition, to: f64) void {
    if (track.to != to) track.go(now, transition, to, true);
}

pub const Lens = struct {
    kind: Kind = .lens,
    axis: Axis = .x,
    seat: Seat = .{},
    place: [5]Track = @splat(.{}),
    press: Track = .{},
    bud: Track = .{ .to = 1 },
    white: Track = .{},
    spot: [2]f32 = .{ 0, 0 },
    stretch: f32 = 0,
    stepped_at: f64 = 0,
    arrive_at: ?f64 = null,
    landed_at: ?f64 = null,
    loose_at: ?f64 = null,
    over: Seat = .{},
    ready: bool = false,
    live: bool = false,
    held: bool = false,
    away: bool = false,

    pub fn sit(l: *Lens, seat: Seat) void {
        const goals = seat.goals();
        const kept: Lens = .{ .kind = l.kind, .axis = l.axis, .seat = seat, .ready = true };
        l.* = kept;
        for (&l.place, goals) |*track, goal| track.* = .{ .to = goal };
    }

    pub fn select(l: *Lens, when: Moment, seat: Seat) void {
        const asleep = !l.live and !traitsOf(l.kind).travels;
        if (when.reduced or !l.ready or asleep) return l.sit(seat);
        if (l.on(&seat)) {
            if (!l.live) l.sit(seat);
            return;
        }
        l.seat = seat;
        l.away = false;
        if (l.held) return;
        l.wake(when.now);
        l.travel(when.now);
    }

    pub fn hold(l: *Lens, when: Moment, seat: Seat, spot: [2]f32) void {
        if (!l.ready) l.sit(seat);
        if (when.reduced) return;
        const now = when.now;
        const here = l.on(&seat);
        if (!here and !l.live) {
            for (&l.place, seat.goals()) |*track, goal| track.* = .{ .to = goal };
            l.bud = .{};
        } else if (!here or l.away) {
            l.glide(now, traitsOf(l.kind).travel, seat.goals());
        }
        l.wake(now);
        l.away = !here;
        l.over = seat;
        l.held = true;
        l.spot = spot;
        l.arrive_at = null;
        l.landed_at = null;
        l.loose_at = null;
        aim(&l.bud, now, pace.press, 1);
        aim(&l.press, now, pace.press, 1);
        aim(&l.white, now, pace.light_rise, 1);
    }

    pub fn drag(l: *Lens, when: Moment, at: f32, seats: []const Seat) ?usize {
        const pick = nearest(l.axis, seats, at) orelse return null;
        if (when.reduced or !l.held) return pick;
        const ends = [2]f32{
            middle(l.axis, &seats[0]),
            middle(l.axis, &seats[seats.len - 1]),
        };
        const traits = traitsOf(l.kind);
        const seat = &seats[pick];
        var goals = seat.goals();
        goals[l.lane()] = std.math.clamp(at, @min(ends[0], ends[1]), @max(ends[0], ends[1]));
        for (&l.place, goals) |*track, goal| aim(track, when.now, traits.drag, goal);
        l.over = seats[pick];
        l.away = traits.buds and !l.on(seat);
        return pick;
    }

    pub fn release(l: *Lens, when: Moment) void {
        if (!l.held) return;
        if (when.reduced) return l.sit(l.seat);
        l.held = false;
        aim(&l.white, when.now, pace.light_fade, 0);
        if (!l.away) return l.travel(when.now);
        l.glide(when.now, traitsOf(l.kind).travel, l.over.goals());
        l.loose_at = when.now + pace.grace_ms;
    }

    pub fn step(l: *Lens, when: Moment, skin: *const Skin) ?Frame {
        if (!l.live) return null;
        if (when.reduced) {
            l.sit(l.seat);
            return null;
        }
        const now = when.now;
        const traits = traitsOf(l.kind);
        if (l.arrive_at) |at| if (now >= at) {
            l.arrive_at = null;
            aim(&l.press, at, pace.press, 0);
            if (traits.lands) l.landed_at = at;
        };
        if (l.loose_at) |at| if (now >= at) {
            l.loose_at = null;
            aim(&l.bud, at, pace.press, 0);
            aim(&l.press, at, pace.press, 0);
        };
        const k = l.lane();
        var moving = l.arrive_at != null or l.loose_at != null;
        var speed: f64 = 0;
        var box: [5]f32 = undefined;
        for (&l.place, &box, 0..) |*track, *out, i| {
            const s = track.get(now);
            out.* = @floatCast(s.value);
            if (i == k) speed = s.velocity;
            if (!s.done) moving = true;
        }
        var levels: [3]f32 = undefined;
        for ([_]*Track{ &l.press, &l.bud, &l.white }, &levels) |track, *out| {
            const s = track.get(now);
            out.* = @floatCast(s.value);
            if (!s.done) moving = true;
        }
        const closed = l.bud.to == 0 and levels[1] < 0.02;
        const tall = box[3] * traits.height * std.math.clamp(levels[1], 0, 1);
        if (l.pull(now, traits, speed / @max(1, box[3] * traits.height))) moving = true;
        var glow: [4]f32 = @splat(0);
        if (l.landed_at) |at| {
            if (pace.landing.at(now - at)) |light| {
                glow = .{ box[0], box[1], light.heights * tall, light.amount };
                moving = true;
            } else l.landed_at = null;
        }
        if (closed or (!l.held and !moving)) {
            l.sit(l.seat);
            return null;
        }
        const p = std.math.clamp(levels[0], -0.12, 1.15);
        const clear = std.math.clamp(p, 0, 1);
        const grown = if (traits.springy) p else clear;
        const bud = std.math.clamp(levels[1], 0, 1.15);
        const pulled = @abs(l.stretch);
        var size: [2]f32 = undefined;
        for (&size, box[2..4], traits.grow, 0..) |*out, rest, grow, i| {
            const drawn = if (i == k) 1 + pulled else 1 - 0.45 * pulled;
            out.* = rest * (1 + grow * grown) * bud * drawn;
        }
        box[k] -= traits.lead * tall * clear;
        const half = @min(size[0], size[1]) / 2;
        const radius = @min(half, box[4] * size[1] / @max(0.001, box[3]));
        const full = mix(traits.bevel, clear) * tall;
        const bevel = if (radius < half - 0.01) @min(full, 1.2 * radius) else full;
        const white = liquid.pressWhite(skin.dark) * std.math.clamp(levels[2], 0, 1);
        return .{
            .rect = .{
                .x = box[0] - size[0] / 2,
                .y = box[1] - size[1] / 2,
                .w = size[0],
                .h = size[1],
            },
            .radius = radius,
            .clear = clear,
            .glass = .{
                .source = .sharp,
                .profile = .rim,
                .blur = 0,
                .low = 0,
                .high = skin.high,
                .curve = 1,
                .radii = @splat(radius),
                .bend = mix(traits.bend, clear) * mix(.{ 0.06, 1 }, clear) * tall,
                .band = 0.35 * bevel,
                .magnify = traits.magnify * clear,
                .dispersion = 0.12 * clear,
                .frost = 1 - clear,
                .fill = skin.fill,
                .bevel = bevel,
                .light = clear,
                .studio = true,
                .rim = 0.55,
                .glow = glow,
                .press = .{ l.spot[0], l.spot[1], liquid.lightRadius(size), white },
                .keep_alpha = skin.see_through,
            },
            .shadows = presets.shades(
                mix(.{ 0.066, 0.12 }, clear) * mix(.{ traits.shadow_rest, 1 }, clear),
                mix(traits.shadow_blur, clear) * tall,
                mix(traits.shadow_drop, clear) * tall,
            ),
            .flat = if (l.away) 1 - std.math.clamp(bud, 0, 1) else 0,
            .moving = moving,
        };
    }

    fn on(l: *const Lens, seat: *const Seat) bool {
        for (l.seat.goals(), seat.goals()) |a, b| if (@abs(a - b) >= 0.5) return false;
        return true;
    }

    fn lane(l: *const Lens) usize {
        return if (l.axis == .x) 0 else 1;
    }

    fn wake(l: *Lens, now: f64) void {
        if (!l.live) l.stepped_at = now;
        l.live = true;
    }

    fn glide(l: *Lens, now: f64, transition: types.Transition, goals: [5]f64) void {
        for (&l.place, goals) |*track, goal| track.go(now, transition, goal, true);
    }

    fn travel(l: *Lens, now: f64) void {
        const traits = traitsOf(l.kind);
        l.glide(now, traits.travel, l.seat.goals());
        l.landed_at = null;
        l.loose_at = null;
        l.arrive_at = if (traits.travels) l.arrival(traits) else null;
        aim(&l.bud, now, pace.press, 1);
        aim(&l.press, now, pace.press, if (l.arrive_at == null) 0 else 1);
    }

    fn arrival(l: *const Lens, traits: *const Traits) ?f64 {
        const k = l.lane();
        const track = &l.place[k];
        const span = @abs(track.to - track.from);
        const band = traits.arrive * (if (traits.by_span) span else l.place[k + 2].to);
        const swing = @max(band, 0.03 * span);
        var found: ?f64 = null;
        var gone: f64 = 0;
        while (gone < 2000) : (gone += 2) {
            const s = motion.sample(track.transition, gone, track.from, track.to, track.velocity);
            const off = @abs(s.value - track.to);
            if (off > swing) found = null else if (off <= band and found == null) found = gone;
            if (s.done) break;
        }
        const first = found orelse gone;
        return if (first > 0) track.at + first else null;
    }

    fn pull(l: *Lens, now: f64, traits: *const Traits, heights: f64) bool {
        const most = traits.stretch_max;
        if (most == 0) return false;
        const goal: f32 = @floatCast(std.math.clamp(0.0108 * heights, -most, most));
        const gone = std.math.clamp((now - l.stepped_at) / 1000, 0, 1.0 / 30.0);
        const part: f32 = @floatCast(1 - @exp(-pace.stretch_rate * gone));
        l.stepped_at = now;
        l.stretch += (goal - l.stretch) * part;
        if (@abs(goal - l.stretch) > 0.0005) return true;
        l.stretch = goal;
        return false;
    }
};

test {
    _ = @import("stage.zig");
}

const row = blk: {
    var seats: [4]Seat = undefined;
    for (&seats, 0..) |*seat, k| {
        const x: f32 = @floatFromInt(84 * k);
        seat.* = .{ .rect = .{ .x = x, .y = 10, .w = 80, .h = 32 }, .radius = 16 };
    }
    break :blk seats;
};
const plain: Skin = .{ .fill = .{ 1, 1, 1, 0.18 } };
const frame_ms: f64 = 1000.0 / 160.0;

fn settle(l: *Lens, from: f64) !f64 {
    var now = from;
    while (l.step(.{ .now = now }, &plain)) |_| {
        if (now > from + 2000) return error.StillMoving;
        now += frame_ms;
    }
    return now;
}

fn expectRect(want: units.Rect, got: units.Rect) !void {
    inline for (.{ "x", "y", "w", "h" }) |name| {
        try std.testing.expectApproxEqAbs(@field(want, name), @field(got, name), 0.01);
    }
}

test "the first frame is the flat highlight on the old place with the new label colours" {
    var l: Lens = .{};
    l.select(.{ .now = 0 }, row[0]);
    try std.testing.expect(l.step(.{ .now = 0 }, &plain) == null);
    l.select(.{ .now = 100 }, row[2]);
    const first = l.step(.{ .now = 100 }, &plain).?;
    try expectRect(row[0].rect, first.rect);
    try std.testing.expectEqual(@as(f32, 1), first.glass.frost);
    try std.testing.expectEqual(plain.fill, first.glass.fill);
    try std.testing.expectEqual(@as(f32, 0), first.glass.light);
    try std.testing.expectEqual(@as(f32, 0), first.flat);
    try std.testing.expect(first.moving);
    const inks = [2]units.Color{ .{ 0.5, 0.5, 0.5, 1 }, .{ 1, 1, 1, 1 } };
    try std.testing.expectEqual(inks[0], first.label(row[0].rect, false, inks));
    try std.testing.expectEqual(inks[0], first.label(row[1].rect, false, inks));
    try std.testing.expectEqual(inks[1], first.label(row[2].rect, true, inks));
    const passing = l.step(.{ .now = 190 }, &plain).?;
    const lit = passing.share(row[1].rect, false);
    try std.testing.expect(lit > 0.3 and lit < 1);
}

test "the lens is clear until it is inside 6 percent, lands with one light and ends" {
    var l: Lens = .{};
    l.sit(row[0]);
    l.select(.{ .now = 0 }, row[1]);
    const at = l.arrive_at.?;
    try std.testing.expect(at > 200 and at < 240);
    const before = l.step(.{ .now = at - 4 }, &plain).?;
    try std.testing.expect(@abs(before.rect.x + before.rect.w / 2 - 124) > 0.06 * 80);
    try std.testing.expect(before.clear > 0.9);
    try std.testing.expectEqual(@as(f32, 0), before.glass.glow[3]);
    const lands = l.step(.{ .now = at + 10 }, &plain).?;
    try std.testing.expect(@abs(lands.rect.x + lands.rect.w / 2 - 124) <= 0.06 * 80);
    try std.testing.expect(lands.glass.glow[3] > 1);
    try std.testing.expectEqual(@as(f64, 0), l.press.to);
    const end = try settle(&l, at + 20);
    try std.testing.expect(end > 600 and end < 1500);
    try std.testing.expect(!l.live);
    try std.testing.expect(l.on(&row[1]));
    try std.testing.expect(l.step(.{ .now = end + 1000 }, &plain) == null);
}

test "a new selection in flight keeps the place and the speed" {
    var l: Lens = .{};
    l.sit(row[0]);
    l.select(.{ .now = 0 }, row[3]);
    const before = l.step(.{ .now = 120 }, &plain).?;
    const speed = l.place[0].get(120).velocity;
    l.select(.{ .now = 120 }, row[1]);
    const after = l.step(.{ .now = 120 }, &plain).?;
    try expectRect(before.rect, after.rect);
    try std.testing.expectApproxEqAbs(speed, l.place[0].get(120).velocity, 0.01);
    const target = l.place[0].to;
    l.select(.{ .now = 130 }, row[1]);
    try std.testing.expectEqual(@as(f64, 120), l.place[0].at);
    try std.testing.expectEqual(target, l.place[0].to);
    _ = try settle(&l, 130);
    try std.testing.expect(l.on(&row[1]));
}

test "a press on the selected option opens the lens in place and a release closes it" {
    var l: Lens = .{};
    l.sit(row[1]);
    l.hold(.{ .now = 0 }, row[1], .{ 100, 20 });
    const open = l.step(.{ .now = 1000 }, &plain).?;
    try expectRect(.{ .x = 79.2, .y = 4.4, .w = 89.6, .h = 43.2 }, open.rect);
    try std.testing.expect(!open.moving);
    try std.testing.expectEqual(@as(f32, 1), open.clear);
    const g = open.glass;
    try std.testing.expectApproxEqAbs(@as(f32, 0.416 * 32), g.bend, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7 * 32), g.bevel, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35 * 0.7 * 32), g.band, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.12), g.magnify, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.12), g.dispersion, 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.16), g.press[3], 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.12), open.shadows[0].color[3], 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.38 * 32), open.shadows[0].blur, 0.001);
    const edge = room(32);
    try std.testing.expect(row[1].rect.y - open.rect.y < edge[0]);
    try std.testing.expect(row[1].rect.x - open.rect.x < edge[3]);
    l.release(.{ .now = 1000 });
    try std.testing.expect(l.arrive_at == null);
    _ = try settle(&l, 1000);
    try std.testing.expect(!l.live and l.landed_at == null);
}

test "a drag stops at the end options and a release goes to the nearest one" {
    var l: Lens = .{};
    l.sit(row[1]);
    l.hold(.{ .now = 0 }, row[1], .{ 124, 20 });
    try std.testing.expectEqual(@as(?usize, 0), l.drag(.{ .now = 10 }, -500, &row));
    const low = l.step(.{ .now = 1500 }, &plain).?;
    try std.testing.expectApproxEqAbs(@as(f32, 40), low.rect.x + low.rect.w / 2, 0.01);
    try std.testing.expectEqual(@as(?usize, 3), l.drag(.{ .now = 1500 }, 9000, &row));
    const high = l.step(.{ .now = 3000 }, &plain).?;
    try std.testing.expectApproxEqAbs(@as(f32, 292), high.rect.x + high.rect.w / 2, 0.01);
    try std.testing.expect(!high.moving);
    const pick = l.drag(.{ .now = 3000 }, 190, &row).?;
    try std.testing.expectEqual(@as(usize, 2), pick);
    l.select(.{ .now = 3010 }, row[pick]);
    try std.testing.expect(l.held);
    l.release(.{ .now = 3010 });
    _ = try settle(&l, 3010);
    try std.testing.expect(l.on(&row[2]));
    try std.testing.expectEqual(@as(?usize, null), l.drag(.{ .now = 5000 }, 0, &.{}));
}

test "a release on another option waits 80 ms for the selection before the glass goes away" {
    var l: Lens = .{};
    l.sit(row[0]);
    l.hold(.{ .now = 0 }, row[0], .{ 40, 20 });
    _ = l.drag(.{ .now = 10 }, 200, &row);
    _ = l.step(.{ .now = 1000 }, &plain);
    l.release(.{ .now = 1000 });
    const waits = l.step(.{ .now = 1079 }, &plain).?;
    try std.testing.expect(waits.moving and waits.clear == 1 and waits.flat == 0);
    var late = l;
    _ = late.step(.{ .now = 1081 }, &plain);
    try std.testing.expectEqual(@as(f64, 0), late.bud.to);
    const leaves = late.step(.{ .now = 1160 }, &plain).?;
    try std.testing.expect(leaves.flat > 0 and leaves.flat < 1);
    _ = try settle(&late, 1160);
    try std.testing.expect(late.on(&row[0]));
    l.select(.{ .now = 1079 }, row[2]);
    try std.testing.expect(l.loose_at == null);
    _ = try settle(&l, 1079);
    try std.testing.expect(l.on(&row[2]));
}

test "a flick needs 0.11 px in each ms of the last 80 ms" {
    var slow: Trail = .{};
    try std.testing.expectEqual(@as(?bool, null), slow.flick(0, 0));
    slow.note(0, 0);
    try std.testing.expectEqual(@as(?bool, null), slow.flick(80, 8));
    try std.testing.expectEqual(@as(?bool, true), slow.flick(80, 9));
    try std.testing.expectEqual(@as(?bool, false), slow.flick(40, -5));
    var rested: Trail = .{};
    for (0..40) |k| rested.note(5 * k, @floatFromInt(k));
    try std.testing.expectEqual(@as(usize, 20), rested.count);
    try std.testing.expectEqual(@as(?bool, true), rested.flick(200, 39));
    try std.testing.expectEqual(@as(?bool, null), rested.flick(600, 39));
    try std.testing.expectEqual(@as(?bool, false), rested.flick(600, 28));
}

test "the axis of a row of options is the longer way from the first to the last one" {
    try std.testing.expectEqual(Axis.x, axisOf(&row));
    try std.testing.expectEqual(Axis.x, axisOf(row[0..1]));
    var low = row[1];
    low.rect.y += 200;
    try std.testing.expectEqual(Axis.y, axisOf(&.{ row[0], low }));
}

test "glass that grows on another option goes away when the selection does not change" {
    var l: Lens = .{};
    l.sit(row[0]);
    l.hold(.{ .now = 0 }, row[2], .{ 208, 20 });
    const start = l.step(.{ .now = 0 }, &plain).?;
    try std.testing.expectEqual(@as(f32, 0), start.rect.w);
    try std.testing.expectEqual(@as(f32, 1), start.flat);
    const open = l.step(.{ .now = 1000 }, &plain).?;
    try expectRect(.{ .x = 163.2, .y = 4.4, .w = 89.6, .h = 43.2 }, open.rect);
    try std.testing.expectEqual(@as(f32, 0), open.flat);
    l.release(.{ .now = 1000 });
    const end = try settle(&l, 1000);
    try std.testing.expect(end < 1400);
    try std.testing.expect(l.on(&row[0]));
}

test "reduced motion gives no lens" {
    var l: Lens = .{};
    l.sit(row[0]);
    l.select(.{ .now = 0, .reduced = true }, row[2]);
    try std.testing.expect(!l.live and l.on(&row[2]));
    l.hold(.{ .now = 10, .reduced = true }, row[2], .{ 0, 0 });
    try std.testing.expect(l.step(.{ .now = 10, .reduced = true }, &plain) == null);
    const pick = l.drag(.{ .now = 20, .reduced = true }, 0, &row);
    try std.testing.expectEqual(@as(?usize, 0), pick);
    try std.testing.expect(!l.live and l.on(&row[2]));
    l.select(.{ .now = 30 }, row[0]);
    try std.testing.expect(l.step(.{ .now = 60 }, &plain) != null);
    try std.testing.expect(l.step(.{ .now = 70, .reduced = true }, &plain) == null);
    try std.testing.expect(!l.live and l.on(&row[0]));
}

test "a switch knob is a lens on its way and a slider thumb is a lens only while held" {
    const ends = [2]Seat{
        .{ .rect = .{ .x = 2, .y = 2, .w = 21, .h = 16 }, .radius = 8 },
        .{ .rect = .{ .x = 13, .y = 2, .w = 21, .h = 16 }, .radius = 8 },
    };
    var knob: Lens = .{ .kind = .knob };
    knob.sit(ends[0]);
    knob.select(.{ .now = 0 }, ends[1]);
    const first = knob.step(.{ .now = 0 }, &plain).?;
    try std.testing.expectEqual(@as(f32, 0), first.shadows[0].color[3]);
    try std.testing.expect(knob.step(.{ .now = 120 }, &plain).?.clear > 0.5);
    _ = try settle(&knob, 130);
    knob.hold(.{ .now = 2000 }, ends[1], .{ 20, 10 });
    const open = knob.step(.{ .now = 3000 }, &plain).?;
    try std.testing.expectApproxEqAbs(@as(f32, 21 * 1.55), open.rect.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 16 * 1.55), open.rect.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.51 * 16), open.glass.bend, 0.001);
    try std.testing.expectEqual(@as(f32, 0), open.glass.magnify);
    var thumb: Lens = .{ .kind = .thumb };
    thumb.sit(ends[0]);
    thumb.select(.{ .now = 0 }, ends[1]);
    try std.testing.expect(!thumb.live and thumb.on(&ends[1]));
}

test "the stretch of a slider thumb stays inside 4 percent and goes back to 0" {
    const ends = [2]Seat{
        .{ .rect = .{ .x = 0, .y = 0, .w = 22, .h = 12 }, .radius = 6 },
        .{ .rect = .{ .x = 600, .y = 0, .w = 22, .h = 12 }, .radius = 6 },
    };
    var l: Lens = .{ .kind = .thumb };
    l.sit(ends[0]);
    l.hold(.{ .now = 0 }, ends[0], .{ 11, 6 });
    _ = l.drag(.{ .now = 0 }, 9000, &ends);
    var most: f32 = 0;
    var now: f64 = 0;
    while (now < 2000) : (now += frame_ms) {
        _ = l.step(.{ .now = now }, &plain);
        most = @max(most, @abs(l.stretch));
    }
    try std.testing.expect(most > 0.03 and most <= 0.04);
    const open = l.step(.{ .now = now }, &plain).?;
    try std.testing.expect(!open.moving);
    try std.testing.expectEqual(@as(f32, 0), l.stretch);
    try std.testing.expectApproxEqAbs(@as(f32, 22 * 1.86), open.rect.w, 0.01);
    const lead = 611 - 0.18 * 1.76 * 12;
    try std.testing.expectApproxEqAbs(@as(f32, lead), open.rect.x + open.rect.w / 2, 0.01);
}
