// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const units = @import("../units.zig");
const values = @import("values");
const world = @import("world.zig");

pub const CursorShape = enum(u8) {
    default,
    pointer,
    text,
    grab,
    grabbing,
    ew_resize,
    ns_resize,
    nwse_resize,
    nesw_resize,
    not_allowed,
};
pub const CursorImage = if (world.on) struct {
    premultiplied_rgba: []const u8,
    width: u32,
    height: u32,
    hot: [2]u32,
    scale: f32,
} else @compileError(world.missing("CursorImage"));

pub fn cursorScale(scale: f32) f32 {
    if (!world.on) @compileError(world.missing("cursorScale"));
    const whole = builtin.os.tag != .linux or scale == @round(scale);
    return if (whole) scale else @ceil(scale * 1.5);
}

pub const Appearance = @import("appearance.zig").Appearance;
pub const power = @import("power.zig");
pub const ClipboardImage = struct {
    png: []const u8 = &.{},
    rgba: []const u8 = &.{},
    width: u32 = 0,
    height: u32 = 0,
};
pub const TrafficLights = struct {
    full_size_content_view: bool = false,
    position: ?[2]f32 = null,
};

pub const Options = struct {
    title: []const u8,
    app_id: []const u8,
    width: u32,
    height: u32,
    resizable: bool = true,
    decorations: bool = false,
    fullscreen: bool = false,
    panel: bool = false,
    hidden: bool = false,
    panel_namespace: []const u8 = "zui-panel",
    at: [2]i32 = @splat(0),
    close_on_blur: bool = false,
    min_width: u32 = 0,
    min_height: u32 = 0,
    traffic_lights: TrafficLights = .{},
    trace: bool = false,
};
pub const DeviceKind = enum { desktop, tablet, phone };
pub const Size = struct {
    width: u32,
    height: u32,
    scale: f32,
    device: DeviceKind = .desktop,
    pub fn pixels(s: Size) Size {
        return .{
            .width = @intFromFloat(@round(@as(f32, @floatFromInt(s.width)) * s.scale)),
            .height = @intFromFloat(@round(@as(f32, @floatFromInt(s.height)) * s.scale)),
            .scale = s.scale,
        };
    }
};
pub const Surface = struct { connection: *anyopaque, window: *anyopaque };
pub const Presentation = struct { resizable: bool, decorations: bool, fullscreen: bool };
pub const Modifiers = bitpack struct(u8) {
    shift: bool = false, ctrl: bool = false, alt: bool = false, super: bool = false, _: u4 = 0 };
pub const Pointer = struct { x: f32, y: f32, button: u32 = 0, modifiers: Modifiers = .{} };
pub const side_keys = [2]u32{ 0x1008ff26, 0x1008ff27 };
pub const back_code: ?u32 = if (builtin.abi.isAndroid())
    @import("android.zig").key_back
else
    null;
pub const Scroll = struct {
    x: f32,
    y: f32,
    dx: f32,
    dy: f32,
    lines: [2]f32,
    wheel: bool,
    modifiers: Modifiers,
};
pub const Key = struct {
    sym: u32,
    code: u32,
    text: []const u8,
    down: bool,
    repeated: bool,
    modifiers: Modifiers,
};
pub const Preedit = struct { text: []const u8, cursor: u32, anchor: u32 };
pub const TextInput = struct {
    text: []const u8,
    cursor: u32,
    anchor: u32,
    caret: units.Rect,
    kind: values.InputKind = .text,
};
pub const TouchPhase = enum(u8) { down, move, up, cancel };
pub const Touch = struct { id: u32, phase: TouchPhase, x: f32, y: f32, at_ns: ?u64 = null };
pub const Lifecycle = enum(u8) { background, foreground, memory_warning };
pub const Ask = enum(u16) { file, files, directory, save, link, local_network };
pub const Refusal = enum(u8) { none, file, link };
pub const Event = union(enum) {
    frame: u64,
    resize: Size,
    disconnected,
    close,
    focus: bool,
    motion: Pointer,
    press: Pointer,
    release: Pointer,
    leave,
    scroll: Scroll,
    key: Key,
    text: []const u8,
    preedit: Preedit,
    delete_text: [2]u32,
    paste: []const u8,
    files: []const []const u8,
    token: []const u8,
    appearance: Appearance,
    paste_image: ClipboardImage,
    touch: Touch,
    lifecycle: Lifecycle,
    surface: ?Surface,
    insets: [4]f32,
    keyboard: units.Rect,
    picked: []const u8,
    refused: Refusal,
};
pub const Sink = struct { context: *anyopaque, event: *const fn (*anyopaque, Event) void };
pub const Error = error{Unavailable} || std.mem.Allocator.Error;

pub const Window = switch (builtin.os.tag) {
    .windows => @import("windows.zig").Window,
    .macos => @import("macos.zig").Window,
    .ios => @import("uikit.zig").Window,
    else => if (builtin.abi.isAndroid())
        @import("android.zig").Window
    else
        @import("linux.zig").Window,
};

pub const Cursor = if (world.on) Window.Cursor else @compileError(world.missing("Cursor"));

pub const phone = builtin.abi.isAndroid() or builtin.os.tag == .ios;
pub const app_buttons = !phone;

pub const launch = switch (builtin.os.tag) {
    .ios => @import("uikit.zig").launch,
    else => void,
};

pub const ask = switch (builtin.os.tag) {
    .ios => @import("uikit_files.zig").ask,
    else => if (builtin.abi.isAndroid()) @import("android.zig").ask else void,
};

pub const dataPath = if (builtin.abi.isAndroid()) @import("android.zig").dataPath else void;
pub const media = if (builtin.abi.isAndroid()) @import("android_media.zig") else void;
