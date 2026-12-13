// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const types = @import("types.zig");
const units = @import("units.zig");
const layout = @import("layout/layout.zig");
const window = @import("window/window.zig");
const zui = @import("zui");
const Interact = @import("interact/interact.zig").Interact;

pub const plain: types.Style = .{};

pub fn input(value: []const u8) types.Widget {
    return .{ .text_input = .{
        .label = "",
        .value = value,
        .secret = false,
        .edit_on_change = false,
        .submit = null,
        .suggestions = null,
    } };
}

pub fn popup(open: bool) types.Widget {
    return .{ .popup = .{ .label = "", .open = open, .keyboard = null } };
}

pub fn slider() types.Widget {
    return .{ .range = .{
        .label = "",
        .value = 0,
        .min = 0,
        .max = 1,
        .step = 0.1,
        .interactive = true,
    } };
}

pub fn node(id: []const u8, widget: types.Widget, style: *const types.Style) types.Node {
    return .{
        .id = id,
        .parent = types.none,
        .end = 1,
        .widget = widget,
        .style = style,
        .order = 0,
    };
}

pub fn button(id: []const u8) types.Node {
    return node(id, .{ .button = "" }, &plain);
}

pub fn box(x: f32, y: f32, w: f32, h: f32, layer: i32) layout.Box {
    const clip: units.Rect = .{ .x = 0, .y = 0, .w = 100, .h = 100 };
    return .{
        .rect = .{ .x = x, .y = y, .w = w, .h = h },
        .clip = clip,
        .layer = layer,
        .shown = true,
    };
}

pub fn expectRect(expected: units.Rect, actual: units.Rect) !void {
    inline for (.{ "x", "y", "w", "h" }) |name| {
        try std.testing.expectApproxEqAbs(@field(expected, name), @field(actual, name), 0.001);
    }
}

pub fn idleWindow(events: anytype) !window.Window {
    const L = @typeInfo(@TypeOf(events)).pointer.child;
    const handle = loop.EventLoop.from(events);
    const timer = try handle.addTimer(loop.Callback.init(events, L.stop));
    const gpa = std.testing.allocator;
    return switch (@import("builtin").os.tag) {
        .windows => .{
            .gpa = gpa,
            .events = handle,
            .sink = undefined,
            .panel = false,
            .close_on_blur = false,
            .resizable = true,
            .decorations = false,
            .base = .{ 1, 1 },
            .tick = timer,
        },
        .macos => .{
            .gpa = gpa,
            .events = handle,
            .sink = undefined,
            .shared = undefined,
            .window = undefined,
            .layer = undefined,
            .panel = false,
            .close_on_blur = false,
            .timer = timer,
        },
        else => .{
            .gpa = gpa,
            .events = handle,
            .sink = undefined,
            .display = undefined,
            .mapped = true,
            .timer = timer,
            .frame_callback = @ptrFromInt(64),
        },
    };
}

pub fn canvas(a: std.mem.Allocator, size: zui.Size) std.mem.Allocator.Error!*zui.Canvas {
    const Target = @typeInfo(@FieldType(zui.Canvas, "target")).pointer.child;
    const Atlas = @typeInfo(@FieldType(zui.Canvas, "atlas")).pointer.child;
    const target = try a.create(Target);
    target.* = .{ .device = undefined, .width = size.width, .height = size.height, .whole = false };
    const atlas = try a.create(Atlas);
    atlas.* = .{ .gpa = a, .device = undefined, .textures = .{ .gpa = a, .raster = undefined } };
    const made = try a.create(zui.Canvas);
    made.* = .{
        .gpa = a,
        .target = target,
        .pipelines = undefined,
        .size = size,
        .atlas = atlas,
        .epoch_ns = units.clock(.MONOTONIC),
    };
    for (&made.scenes, 0..) |*scene, index| {
        scene.* = .init(a, &atlas.textures, @intCast(index));
        scene.home = made;
    }
    for (&made.stores) |*store| store.buffer.handle = @ptrFromInt(std.heap.page_size_min);
    return made;
}

pub fn interact(gpa: std.mem.Allocator, parts: struct {
    win: @FieldType(Interact, "win") = undefined,
    painter: @FieldType(Interact, "painter") = undefined,
    texts: @FieldType(Interact, "texts") = undefined,
    layout: @FieldType(Interact, "layout") = undefined,
    sink: @FieldType(Interact, "sink") = undefined,
    scenes: @FieldType(Interact, "scenes") = &.{},
}) Interact {
    return .{
        .gpa = gpa,
        .win = parts.win,
        .painter = parts.painter,
        .texts = parts.texts,
        .layout = parts.layout,
        .sink = parts.sink,
        .scenes = parts.scenes,
    };
}
