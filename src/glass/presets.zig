// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const types = @import("../types.zig");
const units = @import("../units.zig");
const zui = @import("zui");

pub const Preset = enum(u16) { custom, sheet, frost, surface, button, lens, knob, thumb };

pub const Ink = enum(u16) {
    text,
    secondary,
    muted,

    pub fn ceiling(ink: Ink) f32 {
        return switch (ink) {
            .text => 0.46,
            .secondary => 0.39,
            .muted => 0.34,
        };
    }
};

pub const least_hidden: f32 = 0.83;

pub const Pane = struct {
    size: [2]f32,
    radii: [4]f32 = @splat(0),
    color: units.Color,
    base: units.Color = .{ 0, 0, 0, 1 },
    ink: ?Ink = null,
    dark: bool = true,
    ground: f32 = 1,
    pixel: f32 = 1,
    press: f32 = 0,
};

pub const Made = struct {
    glass: zui.Glass,
    line: units.Color = .{ 0, 0, 0, 0 },
    line_width: f32 = 0,
    lifted: bool = false,
    shadows: ?[2]types.Shadow = null,
};

pub fn resolve(preset: Preset, pane: *const Pane) ?Made {
    return switch (preset) {
        .custom, .lens, .knob, .thumb => null,
        .sheet => sheet(pane),
        .button => button(pane),
        .frost => frost(pane, false),
        .surface => frost(pane, true),
    };
}

pub fn mix(range: [2]f32, share: f32) f32 {
    return range[0] + (range[1] - range[0]) * share;
}

pub fn shades(opacity: f32, blur: f32, drop: f32) [2]types.Shadow {
    const color: units.Color = .{ 0, 0, 0, opacity };
    return .{
        .{ .color = color, .offset = .{ 0, drop }, .blur = blur, .spread = 0 },
        .{ .color = color, .offset = .{ 0, 1.6 * drop }, .blur = 1.5 * blur, .spread = 0 },
    };
}

fn sheet(pane: *const Pane) Made {
    return .{ .glass = .{
        .source = .none,
        .edge = .clamp,
        .blur = 0,
        .bezel = 0,
        .low = 0,
        .curve = 1,
        .radii = pane.radii,
        .frost = 1,
        .fill = covering(pane),
        .bevel = @min(0.42 * pane.size[1], 14),
        .light = 0.5,
        .rim = 0.35,
        .rim_width = pane.pixel,
        .keep_alpha = pane.ground < 1,
    } };
}

fn button(pane: *const Pane) Made {
    const held = std.math.clamp(pane.press, 0, 1);
    const high = pane.size[1];
    var made = sheet(pane);
    made.glass.light = mix(.{ 0.5, 1 }, held);
    made.shadows = shades(
        mix(.{ 0.066, 0.12 }, held),
        mix(.{ 0.17, 0.283 }, held) * high,
        mix(.{ 0.092, 0.183 }, held) * high,
    );
    return made;
}

fn frost(pane: *const Pane, lifted: bool) Made {
    const short = @min(pane.size[0], pane.size[1]);
    const tint = covering(pane);
    return .{
        .glass = .{
            .source = .frost,
            .edge = .clamp,
            .profile = .radial,
            .blur = 10.25,
            .bezel = 0,
            .bend = @min(0.065 * short, 16),
            .band = 0.35 * short,
            .bend_curve = 12,
            .saturation = 1.5,
            .low = 0,
            .high = brightest(pane, tint),
            .curve = 1,
            .rim = 0,
            .tint = tint,
            .radii = pane.radii,
            .keep_alpha = pane.ground < 1,
        },
        .line = if (pane.dark) .{ 1, 1, 1, 0.47 } else .{ 0, 0, 0, 0.08 },
        .line_width = pane.pixel,
        .lifted = lifted,
    };
}

fn covering(pane: *const Pane) units.Color {
    if (pane.ink == null or pane.ground >= least_hidden) return pane.color;
    const own = pane.color[3];
    const all = (least_hidden - pane.ground) / (1 - pane.ground);
    if (own >= all) return pane.color;
    var out: units.Color = .{ 0, 0, 0, all };
    for (out[0..3], pane.color[0..3], pane.base[0..3]) |*channel, given, under| {
        channel.* = (given * own + under * (all - own)) / all;
    }
    return out;
}

fn brightest(pane: *const Pane, tint: units.Color) f32 {
    const ink = pane.ink orelse return 1;
    if (!pane.dark or tint[3] >= 1) return 1;
    return std.math.clamp((ink.ceiling() - tint[3] * luma(tint)) / (1 - tint[3]), 0, 1);
}

pub fn luma(color: units.Color) f32 {
    return 0.2126 * color[0] + 0.7152 * color[1] + 0.0722 * color[2];
}

test "a sheet reads no backdrop and keeps the given colour" {
    const fill: units.Color = .{ 1, 1, 1, 0.07 };
    const pane: Pane = .{ .size = .{ 232, 1060 }, .color = fill, .ink = .muted, .pixel = 0.5 };
    const made = resolve(.sheet, &pane).?;
    try std.testing.expectEqual(.none, made.glass.source);
    try std.testing.expectEqual(.clamp, made.glass.edge);
    try std.testing.expectEqual(fill, made.glass.fill);
    try std.testing.expectEqual(@as(f32, 14), made.glass.bevel);
    try std.testing.expectEqual(@as(f32, 0.5), made.glass.light);
    try std.testing.expectEqual(@as(f32, 0.35), made.glass.rim);
    try std.testing.expectEqual(@as(f32, 0.5), made.glass.rim_width);
    try std.testing.expect(!made.glass.keep_alpha and !made.lifted and made.shadows == null);
}

test "a frost pane keeps muted text readable above a white backdrop" {
    var pane: Pane = .{
        .size = .{ 1616, 76 },
        .color = .{ 0.105, 0.105, 0.105, 0.6 },
        .ink = .muted,
        .pixel = 0.5,
    };
    const bar = resolve(.frost, &pane).?;
    try std.testing.expectEqual(.frost, bar.glass.source);
    try std.testing.expectEqual(.radial, bar.glass.profile);
    try std.testing.expectEqual(@as(f32, 10.25), bar.glass.blur);
    try std.testing.expectApproxEqAbs(@as(f32, 0.69), bar.glass.high, 0.005);
    try std.testing.expectApproxEqAbs(@as(f32, 4.94), bar.glass.bend, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 26.6), bar.glass.band, 0.001);
    try std.testing.expectEqual(@as(f32, 12), bar.glass.bend_curve);
    try std.testing.expectEqual(@as(f32, 1.5), bar.glass.saturation);
    try std.testing.expectEqual(units.Color{ 1, 1, 1, 0.47 }, bar.line);
    try std.testing.expect(!bar.lifted);
    pane.color = .{ 0.13, 0.13, 0.13, 0.78 };
    pane.size = .{ 448, 300 };
    const menu = resolve(.surface, &pane).?;
    try std.testing.expectEqual(@as(f32, 1), menu.glass.high);
    try std.testing.expectEqual(@as(f32, 16), menu.glass.bend);
    try std.testing.expect(menu.lifted);
    pane.dark = false;
    try std.testing.expectEqual(units.Color{ 0, 0, 0, 0.08 }, resolve(.surface, &pane).?.line);
}

test "a text pane hides at least 83 percent of the desktop in a see-through window" {
    const white: units.Color = .{ 1, 1, 1, 0.07 };
    const grounds = [_]f32{ 0, 0.3, 0.55, 0.9 };
    for ([_]Preset{ .sheet, .frost, .surface }) |preset| for (grounds) |ground| {
        const pane: Pane = .{
            .size = .{ 232, 400 },
            .color = white,
            .base = .{ 0.1, 0.1, 0.1, 1 },
            .ink = .muted,
            .ground = ground,
        };
        const made = resolve(preset, &pane).?;
        const cover = if (preset == .sheet) made.glass.fill else made.glass.tint;
        const hidden = ground + (1 - ground) * cover[3];
        try std.testing.expect(hidden >= least_hidden - 0.0001);
        const below = ground * pane.base[0] + (1 - ground);
        const worst = cover[3] * cover[0] + (1 - cover[3]) * below;
        try std.testing.expect(worst <= Ink.muted.ceiling());
        try std.testing.expect(made.glass.keep_alpha);
    };
    const plain: Pane = .{ .size = .{ 100, 40 }, .color = white, .ground = 0.3 };
    try std.testing.expectEqual(white, resolve(.sheet, &plain).?.glass.fill);
}

test "a button gets more light and a deeper shadow with the press" {
    var pane: Pane = .{ .size = .{ 100, 40 }, .color = .{ 1, 1, 1, 0.1 } };
    const rest = resolve(.button, &pane).?;
    pane.press = 1.1;
    const held = resolve(.button, &pane).?;
    try std.testing.expectEqual(@as(f32, 0.5), rest.glass.light);
    try std.testing.expectEqual(@as(f32, 1), held.glass.light);
    const near = [2]types.Shadow{ rest.shadows.?[0], held.shadows.?[0] };
    try std.testing.expectApproxEqAbs(@as(f32, 0.066), near[0].color[3], 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.12), near[1].color[3], 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 6.8), near[0].blur, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 11.3), near[1].blur, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 3.7), near[0].offset[1], 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 7.3), near[1].offset[1], 0.05);
    for ([_]Preset{ .custom, .lens, .knob, .thumb }) |preset| {
        try std.testing.expect(resolve(preset, &pane) == null);
    }
}
