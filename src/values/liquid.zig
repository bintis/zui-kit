// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const t = @import("root.zig");

pub const tempo: f64 = 1;
pub const motion = Motion(tempo);
pub const arrive: f32 = 0.06;

pub fn spring(rate: f64, omega: f64, zeta: f64) t.Transition {
    const speed = omega * rate;
    return .{ .spring = .{ .stiffness = speed * speed, .damping = 2 * zeta * speed, .mass = 1 } };
}

fn cubic(rate: f64, ms: f64, control: [4]f64) t.Transition {
    return .{ .cubic = .{ .duration_ms = ms / rate, .control = control } };
}

pub fn Motion(comptime rate: f64) type {
    return struct {
        pub const press = spring(rate, 16, 0.6);
        pub const hover_x = spring(rate, 17, 0.42);
        pub const hover_y = spring(rate, 12, 0.34);
        pub const slide = spring(rate, 14, 0.75);
        pub const drag = spring(rate, 40, 1);
        pub const knob = spring(rate, 15, 0.7);
        pub const value = spring(rate, 30, 1);
        pub const fill = spring(rate, 18, 1);
        pub const light_rise = spring(rate, 26.18, 0.8);
        pub const light_fade = spring(rate, 14.96, 1);
        pub const open = spring(rate, 15.71, 0.82);
        pub const close = spring(rate, 23.27, 0.9);
        pub const fade_in = cubic(rate, 200, .{ 0, 0, 0.58, 1 });
        pub const fade_out = cubic(rate, 150, .{ 0.23, 1, 0.32, 1 });
        pub const swap = cubic(rate, 250, .{ 0.23, 1, 0.32, 1 });
        pub const hold_ms: f64 = 100 / rate;
        pub const grace_ms: f64 = 80 / rate;
        pub const stretch_rate: f64 = 18 * rate;
        pub const glow: Glow = .{
            .hold_ms = 200 / rate,
            .rise = 60 * rate,
            .fade = 5.5 * rate,
            .widen = 5 * rate,
        };
        pub const landing: Glow = .{
            .hold_ms = 50 / rate,
            .rise = 90 * rate,
            .fade = 11 * rate,
            .widen = 10 * rate,
        };
    };
}

pub const Glow = struct {
    amount: f32 = 3.55,
    reach: f32 = 1.65,
    spread: f32 = 3,
    hold_ms: f64,
    rise: f64,
    fade: f64,
    widen: f64,

    pub const Light = struct { amount: f32, heights: f32 };

    pub fn at(g: *const Glow, elapsed_ms: f64) ?Light {
        const lit = std.math.clamp(elapsed_ms, 0, g.hold_ms) / 1000;
        const late = @max(0, elapsed_ms - g.hold_ms) / 1000;
        const level = (1 - @exp(-g.rise * lit)) * @exp(-g.fade * late);
        if (late > 0 and level < 0.001) return null;
        const grown: f32 = @floatCast(1 - @exp(-g.widen * late));
        const shown: f32 = @floatCast(level);
        return .{ .amount = g.amount * shown, .heights = g.reach + g.spread * grown };
    }
};

pub fn pressWhite(dark: bool) f32 {
    return if (dark) 0.16 else 0.3;
}

pub fn lightRadius(size: [2]f32) f32 {
    return std.math.clamp(0.9 * @max(size[0], size[1]), 36, 180);
}

pub const Touch = struct { hover: [2]f32 = .{ 0, 0 }, content: f32 = 0, press: f32 = 0 };
pub const Swell = struct { side: [2]f32, content: f32 };

pub fn swell(size: [2]f32, touch: Touch) Swell {
    const most: f32 = 6;
    const limit = 2 * most / @max(1, size[0]);
    const body = @min(0.08, limit) * touch.press;
    var side: [2]f32 = undefined;
    for (&side, size, touch.hover) |*out, length, near| {
        out.* = @min(most, 0.08 * size[1] * near + length * body / 2);
    }
    return .{ .side = side, .content = 1 + @min(0.04, limit) * touch.content };
}

test "each liquid spring has the stiffness and the damping of the design table" {
    const rows = [_]struct { t.Transition, f64, f64 }{
        .{ motion.press, 256, 19.2 },
        .{ motion.hover_x, 289, 14.28 },
        .{ motion.hover_y, 144, 8.16 },
        .{ motion.slide, 196, 21 },
        .{ motion.drag, 1600, 80 },
        .{ motion.knob, 225, 21 },
        .{ motion.value, 900, 60 },
        .{ motion.fill, 324, 36 },
        .{ motion.light_rise, 685.4, 41.9 },
        .{ motion.light_fade, 223.8, 29.9 },
        .{ motion.open, 246.8, 25.76 },
        .{ motion.close, 541.5, 41.9 },
    };
    for (rows) |row| {
        try std.testing.expectApproxEqAbs(row[1], row[0].spring.stiffness, 0.05);
        try std.testing.expectApproxEqAbs(row[2], row[0].spring.damping, 0.05);
        try std.testing.expectEqual(@as(f64, 1), row[0].spring.mass);
    }
    try std.testing.expectEqual(@as(f64, 200), motion.fade_in.cubic.duration_ms);
    try std.testing.expectEqual(@as(f64, 150), motion.fade_out.cubic.duration_ms);
    try std.testing.expectEqual(@as(f64, 250), motion.swap.cubic.duration_ms);
    try std.testing.expectEqual([4]f64{ 0.23, 1, 0.32, 1 }, motion.fade_out.cubic.control);
    try std.testing.expectEqual(@as(f64, 100), motion.hold_ms);
    try std.testing.expectEqual(@as(f64, 80), motion.grace_ms);
}

test "one tempo value makes each spring and each time faster" {
    const twice = Motion(2);
    const slide = twice.slide.spring;
    try std.testing.expectEqual(4 * motion.slide.spring.stiffness, slide.stiffness);
    try std.testing.expectEqual(2 * motion.slide.spring.damping, slide.damping);
    try std.testing.expectEqual(@as(f64, 75), twice.fade_out.cubic.duration_ms);
    try std.testing.expectEqual(@as(f64, 50), twice.hold_ms);
    const slow = motion.landing.at(120).?;
    const fast = twice.landing.at(60).?;
    try std.testing.expectApproxEqAbs(slow.amount, fast.amount, 0.0001);
    try std.testing.expectApproxEqAbs(slow.heights, fast.heights, 0.0001);
}

test "the landing light has its peak at the end of its hold and is gone after 0.7 s" {
    const glow = &motion.landing;
    try std.testing.expectEqual(@as(f32, 0), glow.at(0).?.amount);
    const peak = glow.at(50).?;
    try std.testing.expect(peak.amount > 3.5 and peak.amount <= 3.55);
    try std.testing.expectEqual(@as(f32, 1.65), peak.heights);
    const late = glow.at(300).?;
    try std.testing.expect(late.amount < peak.amount and late.heights > peak.heights);
    try std.testing.expect(glow.at(600) != null);
    try std.testing.expect(glow.at(700) == null);
}

test "press light and swell stay inside their limits" {
    try std.testing.expectEqual(@as(f32, 0.16), pressWhite(true));
    try std.testing.expectEqual(@as(f32, 0.3), pressWhite(false));
    try std.testing.expectEqual(@as(f32, 36), lightRadius(.{ 20, 10 }));
    try std.testing.expectApproxEqAbs(@as(f32, 90), lightRadius(.{ 100, 40 }), 0.001);
    try std.testing.expectEqual(@as(f32, 180), lightRadius(.{ 40, 900 }));
    const hover = swell(.{ 100, 40 }, .{ .hover = .{ 1, 1 }, .content = 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 3.2), hover.side[0], 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 3.2), hover.side[1], 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.04), hover.content, 0.001);
    const held = swell(.{ 100, 40 }, .{ .press = 1 });
    try std.testing.expectApproxEqAbs(@as(f32, 4), held.side[0], 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.6), held.side[1], 0.001);
    const wide = swell(.{ 600, 40 }, .{ .hover = .{ 1.3, 1.3 }, .content = 1, .press = 1 });
    try std.testing.expectEqual(@as(f32, 6), wide.side[0]);
    try std.testing.expectApproxEqAbs(@as(f32, 1.02), wide.content, 0.001);
}
