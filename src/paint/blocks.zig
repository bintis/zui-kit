// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");

pub const edge = 256;
pub const head_bytes = 16;
const mark = "BC7 ";
const small = 128;
const Row = @Vector(16, f32);
const Color = @Vector(4, f32);

pub const Shape = struct {
    width: u32,
    height: u32,
    side: u32,
    levels: u8,
    bytes: usize,

    pub fn of(width: u32, height: u32) ?Shape {
        const long = @max(width, height);
        if (@min(width, height) < 1 or long > edge) return null;
        const mipped = long <= small;
        return .{
            .width = width,
            .height = height,
            .side = if (mipped) small else edge,
            .levels = if (mipped) 6 else 1,
            .bytes = if (mipped) 21_840 else 65_536,
        };
    }

    pub fn read(head: []const u8, size: u64) ?Shape {
        if (head.len < head_bytes or !std.mem.startsWith(u8, head, mark)) return null;
        const width = std.mem.readInt(u32, head[4..8], .little);
        const shape = of(width, std.mem.readInt(u32, head[8..12], .little)) orelse return null;
        return if (size == head_bytes + shape.bytes) shape else null;
    }
};

pub const Coder = struct {
    out: []u8,
    pixels: []u8,
    shape: Shape,
    size: [2]u32,
    level: u8 = 0,
    row: u32 = 0,
    to: usize = head_bytes,

    pub fn init(out: []u8, shape: Shape, pixels: []u8) Coder {
        @memset(out, 0);
        out[0..4].* = mark.*;
        std.mem.writeInt(u32, out[4..8], shape.width, .little);
        std.mem.writeInt(u32, out[8..12], shape.height, .little);
        const size = [2]u32{ shape.width, shape.height };
        return .{ .out = out, .pixels = pixels, .shape = shape, .size = size };
    }

    pub fn next(c: *Coder) bool {
        if (c.level == c.shape.levels) return false;
        const across = (c.shape.side >> @intCast(c.level)) / 4;
        if (c.row == across) {
            c.level += 1;
            c.row = 0;
            if (c.level < c.shape.levels) halve(c.pixels, &c.size);
            return true;
        }
        for (0..across) |column| {
            if (4 * column < c.size[0] and 4 * c.row < c.size[1]) {
                c.out[c.to..][0..16].* = coded(texelsAt(c.pixels, c.size, column, c.row));
            }
            c.to += 16;
        }
        c.row += 1;
        return true;
    }
};

fn halve(pixels: []u8, size: *[2]u32) void {
    const wide = (size[0] + 1) / 2;
    const high = (size[1] + 1) / 2;
    for (0..high) |y| for (0..wide) |x| {
        var sum: @Vector(4, u16) = @splat(2);
        for ([2]usize{ 2 * y, @min(2 * y + 1, size[1] - 1) }) |row| {
            for ([2]usize{ 2 * x, @min(2 * x + 1, size[0] - 1) }) |column| {
                const texel: @Vector(4, u8) = pixels[(row * size[0] + column) * 4 ..][0..4].*;
                sum += @as(@Vector(4, u16), @intCast(texel));
            }
        }
        const mean: @Vector(4, u8) = @intCast(sum / @as(@Vector(4, u16), @splat(4)));
        pixels[(y * wide + x) * 4 ..][0..4].* = mean;
    };
    size.* = .{ wide, high };
}

fn texelsAt(pixels: []const u8, size: [2]u32, column: usize, row: usize) [4]Row {
    var texels: [4][16]f32 = undefined;
    for (0..16) |n| {
        const x: usize = @min(4 * column + n % 4, size[0] - 1);
        const y: usize = @min(4 * row + n / 4, size[1] - 1);
        const from = (y * size[0] + x) * 4;
        for (&texels, pixels[from..][0..4]) |*channel, value| channel[n] = @floatFromInt(value);
    }
    return .{ texels[0], texels[1], texels[2], texels[3] };
}

fn coded(texels: [4]Row) [16]u8 {
    @setFloatMode(.optimized);
    var middle: [4]f32 = undefined;
    var away: [4]Row = undefined;
    for (&middle, &away, texels) |*mean, *offset, channel| {
        mean.* = @reduce(.Add, channel) / 16;
        offset.* = channel - @as(Row, @splat(mean.*));
    }
    var spread: [4][4]f32 = undefined;
    for (&spread, away) |*line, one| {
        for (line, away) |*value, other| value.* = @reduce(.Add, one * other);
    }
    var widest: usize = 0;
    for (1..4) |k| widest = if (spread[k][k] > spread[widest][widest]) k else widest;
    var axis: [4]f32 = spread[widest];
    for (0..4) |_| {
        var next: Color = @splat(0);
        for (spread, axis) |line, weight| next += @as(Color, line) * @as(Color, @splat(weight));
        const most = @reduce(.Max, @abs(next));
        if (most < 1e-3) break;
        axis = next / @as(Color, @splat(most));
    }
    var along: Row = @splat(0);
    for (away, axis) |offset, weight| along += offset * @as(Row, @splat(weight));
    const way: Color = axis;
    const long = @reduce(.Add, way * way);
    const unit: f32 = if (long > 0) 1 / long else 0;
    var ends: [2]Color = undefined;
    for (&ends, [2]f32{ @reduce(.Min, along), @reduce(.Max, along) }) |*end, reach| {
        end.* = rounded(@as(Color, middle) + way * @as(Color, @splat(reach * unit)));
    }
    const span = ends[1] - ends[0];
    const square = @reduce(.Add, span * span);
    const rate: f32 = if (square > 0) 15 / square else 0;
    const first: [4]f32 = ends[0];
    const step: [4]f32 = span;
    var place: Row = @splat(0);
    for (texels, first, step) |channel, from, reach| {
        place += (channel - @as(Row, @splat(from))) * @as(Row, @splat(reach * rate));
    }
    const held = @min(@max(@round(place), @as(Row, @splat(0))), @as(Row, @splat(15)));
    var steps: [16]u8 = @as(@Vector(16, u8), @intFromFloat(held));
    if (steps[0] > 7) {
        std.mem.swap(Color, &ends[0], &ends[1]);
        for (&steps) |*value| value.* = 15 - value.*;
    }
    var bits: u128 = 1 << 6;
    for (ends, 0..) |end, side| {
        const code: [4]u8 = @as(@Vector(4, u8), @intFromFloat(end));
        for (code, 0..) |value, k| {
            bits |= @as(u128, value >> 1) << @intCast(7 + 14 * k + 7 * side);
        }
        bits |= @as(u128, code[0] & 1) << @intCast(63 + side);
    }
    for (steps, 0..) |value, n| {
        const at: u7 = @intCast(if (n == 0) 65 else 64 + 4 * n);
        bits |= @as(u128, value) << at;
    }
    return @bitCast(std.mem.nativeToLittle(u128, bits));
}

fn rounded(value: Color) Color {
    @setFloatMode(.optimized);
    const none: Color = @splat(0);
    const two: Color = @splat(2);
    const held = @min(@max(value, none), @as(Color, @splat(255)));
    var best = held;
    var least: f32 = std.math.floatMax(f32);
    for ([2]Color{ @splat(0), @splat(1) }) |low| {
        const code = @min(@max(@round((held - low) / two), none), @as(Color, @splat(127)));
        const made = code * two + low;
        const off = made - held;
        const miss = @reduce(.Add, off * off * Color{ 1, 1, 1, 4 });
        if (miss >= least) continue;
        least = miss;
        best = made;
    }
    return best;
}

fn decoded(code: [16]u8) [16][4]u8 {
    const bits = std.mem.readInt(u128, &code, .little);
    const weights = [16]u32{ 0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64 };
    var ends: [2][4]u32 = undefined;
    for (&ends, 0..) |*end, side| for (end, 0..) |*value, k| {
        const high: u7 = @truncate(bits >> @intCast(7 + 14 * k + 7 * side));
        const low: u1 = @truncate(bits >> @intCast(63 + side));
        value.* = @as(u32, high) * 2 + low;
    };
    var out: [16][4]u8 = undefined;
    for (&out, 0..) |*texel, n| {
        const at: u7 = @intCast(if (n == 0) 65 else 64 + 4 * n);
        const mask: u128 = if (n == 0) 7 else 15;
        const weight = weights[@intCast((bits >> at) & mask)];
        for (texel, ends[0], ends[1]) |*value, a, b| {
            value.* = @intCast((a * (64 - weight) + b * weight + 32) >> 6);
        }
    }
    return out;
}

test "a gradient, a solid colour, an alpha edge and noise stay near their source" {
    const Kind = enum { gradient, solid, alpha, noise };
    const shape = Shape.of(small, small) orelse return error.TestUnexpectedResult;
    var random: std.Random.DefaultPrng = .init(7);
    for (
        [_]Kind{ .gradient, .solid, .alpha, .noise },
        [_]f64{ 1.5, 1, 1, 48 },
        [_]u32{ 5, 1, 2, 255 },
    ) |kind, mean, most| {
        var source: [small * small * 4]u8 = undefined;
        for (0..small * small) |at| {
            const x: u8 = @intCast(at % small);
            const y: u8 = @intCast(at / small);
            source[at * 4 ..][0..4].* = switch (kind) {
                .gradient => .{ x * 2, y * 2, x + y, 255 },
                .solid => .{ 13, 200, 77, 255 },
                .alpha => if (@as(u32, x) + y < 61) .{ 180, 90, 30, 255 } else @splat(0),
                .noise => .{ random.random().int(u8), random.random().int(u8), x, 255 },
            };
        }
        var pixels = source;
        var out: [head_bytes + 21_840]u8 = undefined;
        var coder: Coder = .init(&out, shape, &pixels);
        while (coder.next()) {}
        var sum: f64 = 0;
        for (source, 0..) |wanted, at| {
            const x, const y = .{ (at / 4) % small, at / 4 / small };
            const code = out[head_bytes + ((y / 4) * (small / 4) + x / 4) * 16 ..][0..16].*;
            const off = @as(i32, decoded(code)[(y % 4) * 4 + x % 4][at % 4]) - wanted;
            try std.testing.expect(@abs(off) <= most);
            sum += @floatFromInt(off * off);
        }
        try std.testing.expect(@sqrt(sum / source.len) <= mean);
    }
}

test "a picture that is not square leaves no colour beside it, and a damaged head is refused" {
    const shape = Shape.of(100, 60) orelse return error.TestUnexpectedResult;
    var pixels: [100 * 60 * 4]u8 = @splat(255);
    var out: [head_bytes + 21_840]u8 = undefined;
    var coder: Coder = .init(&out, shape, &pixels);
    while (coder.next()) {}
    const none: [16]u8 = @splat(0);
    const white: [4]u8 = @splat(255);
    for ([_]usize{ 24, 14 * 32 }, [_]usize{ 25, 15 * 32 }) |shown, beside| {
        for (decoded(out[head_bytes + shown * 16 ..][0..16].*)) |texel| {
            try std.testing.expectEqual(white, texel);
        }
        try std.testing.expectEqual(none, out[head_bytes + beside * 16 ..][0..16].*);
    }
    try std.testing.expectEqual(shape, Shape.read(&out, out.len));
    try std.testing.expectEqual(null, Shape.read(&out, out.len - 1));
    for ([_]usize{ 0, 7, 9 }) |at| {
        var broken = out;
        broken[at] = 0xff;
        try std.testing.expectEqual(null, Shape.read(&broken, out.len));
    }
    try std.testing.expectEqual(null, Shape.of(257, 1));
}
