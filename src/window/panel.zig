// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const linux = std.os.linux;
const c = @import("wayland");
const L = @import("linux.zig");
const units = @import("../units.zig");

const Surface = ?*c.struct_wl_surface;
const Layer = ?*c.struct_zwlr_layer_surface_v1;
const Listener = c.struct_zwlr_layer_surface_v1_listener;

const Dismiss = struct {
    win: *L.Window,
    surface: Surface = null,
    viewport: ?*c.struct_wp_viewport = null,
    layer: Layer = null,
};

pub const State = struct {
    parent: Surface = null,
    child: ?*c.struct_wl_subsurface = null,
    viewport: ?*c.struct_wp_viewport = null,
    layer: Layer = null,
    buffer: ?*c.struct_wl_buffer = null,
    namespace: []const u8 = "",
    at: [2]i32 = @splat(0),
    output: ?usize = null,
    drawn: bool = false,
    awaited: ?*c.struct_wl_callback = null,
    sent_ns: u64 = 0,
    focus_ns: u64 = 0,
    dismiss: [8]Dismiss = undefined,
    count: usize = 0,
    hover_dismiss: bool = false,
    boxes: [8][4]i32 = @splat(@splat(0)),
    views: [8]?*c.struct_zxdg_output_v1 = @splat(null),
};

pub const Place = struct { output: ?usize = null, left: i32 = 0, low: bool = false };

const popup_listener = L.listener(
    c.struct_zwlr_layer_surface_v1_listener,
    .{ .configure = &popupConfigure, .closed = &popupClosed },
);
const dismiss_listener = L.listener(Listener, .{ .configure = &dismissConfigure });
const shown_listener = L.listener(c.struct_wl_callback_listener, .{ .done = &popupShown });
const Role = struct { name: [*:0]const u8, listener: *const Listener, cover: bool };
const output_listener = L.listener(c.struct_zxdg_output_v1_listener, .{
    .logical_position = &outputPosition,
    .logical_size = &outputSize,
});

fn pixel(win: *L.Window) ?*c.struct_wl_buffer {
    const rc = linux.memfd_create("zui-pixel", linux.MFD.CLOEXEC);
    if (linux.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    if (linux.errno(linux.ftruncate(fd, 4)) != .SUCCESS) return null;
    const pool = c.wl_shm_create_pool(win.shm, fd, 4) orelse return null;
    defer c.wl_shm_pool_destroy(pool);
    return c.wl_shm_pool_create_buffer(pool, 0, 1, 1, 4, 0);
}

fn roleName(
    buf: *[128]u8,
    base: []const u8,
    suffix: []const u8,
    fallback: [*:0]const u8,
) [*:0]const u8 {
    const name = std.fmt.bufPrintSentinel(buf, "{s}{s}", .{ base, suffix }, 0) catch
        return fallback;
    return name.ptr;
}

pub fn locate(win: *L.Window) bool {
    const manager = win.output_manager orelse return false;
    var added = false;
    for (win.outputs, &win.popup.views, &win.popup.boxes) |o, *view, *box| {
        if (o.proxy == null or view.* != null) continue;
        view.* = c.zxdg_output_manager_v1_get_xdg_output(manager, o.proxy);
        _ = c.zxdg_output_v1_add_listener(view.*, &output_listener, box);
        added = true;
    }
    return added;
}

pub fn forget(win: *L.Window, index: usize) void {
    const p = &win.popup;
    if (p.views[index]) |view| c.zxdg_output_v1_destroy(view);
    p.views[index] = null;
    p.boxes[index] = @splat(0);
}

pub fn create(win: *L.Window, output: ?usize) error{Unavailable}!void {
    unmap(win);
    errdefer unmap(win);
    const p = &win.popup;
    if (win.layer_shell == null or win.layer_version < 4) return error.Unavailable;
    if (win.subcompositor == null or win.viewporter == null) return error.Unavailable;
    if (win.shm == null) return error.Unavailable;
    const base = if (p.namespace.len > 0) p.namespace else "zui-panel";
    var dismiss_buf: [128]u8 = undefined;
    var popup_buf: [128]u8 = undefined;
    const dismiss_name = roleName(&dismiss_buf, base, "-dismiss", "zui-panel-dismiss");
    const popup_name = roleName(&popup_buf, base, "-popup", "zui-panel-popup");
    const dismiss_role: Role = .{
        .name = dismiss_name,
        .listener = &dismiss_listener,
        .cover = true,
    };
    const popup_role: Role = .{
        .name = popup_name,
        .listener = &popup_listener,
        .cover = false,
    };
    if (p.buffer == null) p.buffer = pixel(win) orelse return error.Unavailable;
    for (win.outputs, 0..) |o, index| {
        if (o.proxy == null) continue;
        const d = &p.dismiss[p.count];
        p.count += 1;
        d.* = .{ .win = win };
        d.surface = c.wl_compositor_create_surface(win.compositor);
        d.viewport = c.wp_viewporter_get_viewport(win.viewporter, d.surface);
        d.layer = getLayer(win, d.surface, index, dismiss_role, d);
        c.wl_surface_commit(d.surface);
    }
    p.parent = c.wl_compositor_create_surface(win.compositor);
    p.child = c.wl_subcompositor_get_subsurface(win.subcompositor, win.wl_surface, p.parent);
    c.wl_subsurface_set_sync(p.child);
    if (c.wl_compositor_create_region(win.compositor)) |region| {
        c.wl_surface_set_input_region(win.wl_surface, region);
        c.wl_region_destroy(region);
    }
    p.viewport = c.wp_viewporter_get_viewport(win.viewporter, p.parent);
    p.layer = getLayer(win, p.parent, output, popup_role, win) orelse
        return error.Unavailable;
    p.output = output;
    win.configured = false;
    win.sent_valid = false;
    c.wl_surface_commit(p.parent);
}

pub fn aim(win: *L.Window) error{Unavailable}!void {
    const p = &win.popup;
    if ((p.at[0] != 0 or p.at[1] != 0) and locate(win)) {
        if (c.wl_display_roundtrip(win.display) < 0) return error.Unavailable;
    }
    const spot = place(&p.boxes, p.at, win.width);
    const same = p.count == 1 or (spot.output != null and spot.output == p.output);
    if (p.layer == null or !same or p.awaited != null) try create(win, spot.output);
    const edge: u32 = if (spot.low) 2 else 1;
    const side: u32 = if (spot.output == null) 8 else 4;
    c.zwlr_layer_surface_v1_set_anchor(p.layer, edge | side);
    c.zwlr_layer_surface_v1_set_margin(p.layer, 8, 8, 8, spot.left);
}

fn getLayer(win: *L.Window, base: Surface, index: ?usize, role: Role, data: ?*anyopaque) Layer {
    const output = if (index) |i| win.outputs[i].proxy else null;
    const l = c.zwlr_layer_shell_v1_get_layer_surface(win.layer_shell, base, output, 3, role.name);
    if (l == null) return null;
    const cover = role.cover;
    _ = c.zwlr_layer_surface_v1_add_listener(l, role.listener, data);
    c.zwlr_layer_surface_v1_set_anchor(l, if (cover) 15 else 1 | 8);
    c.zwlr_layer_surface_v1_set_size(l, if (cover) 0 else win.width, if (cover) 0 else win.height);
    c.zwlr_layer_surface_v1_set_exclusive_zone(l, if (cover) -1 else 0);
    c.zwlr_layer_surface_v1_set_keyboard_interactivity(l, if (cover) 0 else 2);
    return l;
}

pub fn place(boxes: []const [4]i32, at: [2]i32, width: u32) Place {
    if (at[0] == 0 and at[1] == 0) return .{};
    const w: i32 = @intCast(width);
    for (boxes, 0..) |b, index| {
        if (at[0] < b[0] or at[1] < b[1] or at[0] >= b[0] + b[2] or at[1] >= b[1] + b[3]) continue;
        const left = at[0] - b[0] - @divTrunc(w, 2);
        return .{
            .output = index,
            .left = std.math.clamp(left, 8, @max(8, b[2] - w - 8)),
            .low = 2 * (at[1] - b[1]) >= b[3],
        };
    }
    return .{};
}

pub fn rehearse(win: *L.Window) void {
    const p = &win.popup;
    if (!win.configured) return;
    const nothing = c.wl_compositor_create_region(win.compositor) orelse return;
    defer c.wl_region_destroy(nothing);
    for (p.dismiss[0..p.count]) |d| c.wl_surface_set_input_region(d.surface, nothing);
    c.wl_surface_set_input_region(p.parent, nothing);
    c.zwlr_layer_surface_v1_set_keyboard_interactivity(p.layer, 0);
    catchClicks(win);
    awaitShown(win);
    map(win);
    win.flush();
}

pub fn appear(win: *L.Window) void {
    const p = &win.popup;
    p.drawn = true;
    p.focus_ns = 0;
    awaitShown(win);
    sync(win);
    p.sent_ns = units.clock(.MONOTONIC);
}

fn awaitShown(win: *L.Window) void {
    const p = &win.popup;
    p.awaited = c.wl_surface_frame(p.parent);
    _ = c.wl_callback_add_listener(p.awaited, &shown_listener, win);
}

fn popupShown(data: ?*anyopaque, _: ?*c.struct_wl_callback, _: u32) callconv(.c) void {
    const win = L.self(data);
    const p = &win.popup;
    if (p.drawn) {
        c.wl_callback_destroy(p.awaited);
        p.awaited = null;
        catchClicks(win);
        std.log.scoped(.window).info(
            "popup sent at {d} ns, keyboard focus {d} us later, shown {d} us later",
            .{
                p.sent_ns,
                (p.focus_ns -| p.sent_ns) / std.time.ns_per_us,
                (units.clock(.MONOTONIC) -| p.sent_ns) / std.time.ns_per_us,
            },
        );
    } else create(win, p.output) catch {};
    win.flush();
}

fn catchClicks(win: *L.Window) void {
    for (win.popup.dismiss[0..win.popup.count]) |d| c.wl_surface_commit(d.surface);
}

pub fn sync(win: *L.Window) void {
    if (!win.popup.drawn) return;
    map(win);
    c.wl_subsurface_set_desync(win.popup.child);
}

fn map(win: *L.Window) void {
    const p = &win.popup;
    c.wp_viewport_set_destination(p.viewport, @intCast(win.width), @intCast(win.height));
    c.wl_surface_attach(p.parent, p.buffer, 0, 0);
    c.wl_surface_damage(p.parent, 0, 0, @intCast(win.width), @intCast(win.height));
    c.wl_surface_commit(p.parent);
}

pub fn owns(win: *L.Window, surface: ?*anyopaque) bool {
    for (win.popup.dismiss[0..win.popup.count]) |d| {
        if (@as(?*anyopaque, d.surface) == surface) return true;
    }
    return false;
}

fn popupConfigure(
    data: ?*anyopaque,
    layer: ?*c.struct_zwlr_layer_surface_v1,
    serial: u32,
    width: u32,
    height: u32,
) callconv(.c) void {
    const win = L.self(data);
    c.zwlr_layer_surface_v1_ack_configure(layer, serial);
    if (width > 0 and height > 0) {
        win.width = width;
        win.height = height;
    }
    win.configured = true;
    sync(win);
}

fn popupClosed(data: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const win = L.self(data);
    if (!win.popup.drawn) unmap(win);
    if (!win.hidden) win.emit(.close);
}

fn outputPosition(data: ?*anyopaque, _: ?*anyopaque, x: i32, y: i32) callconv(.c) void {
    const box: *[4]i32 = @ptrCast(@alignCast(data.?));
    box[0] = x;
    box[1] = y;
}

fn outputSize(data: ?*anyopaque, _: ?*anyopaque, width: i32, height: i32) callconv(.c) void {
    const box: *[4]i32 = @ptrCast(@alignCast(data.?));
    box[2] = width;
    box[3] = height;
}

fn dismissConfigure(
    data: ?*anyopaque,
    layer: ?*c.struct_zwlr_layer_surface_v1,
    serial: u32,
    width: u32,
    height: u32,
) callconv(.c) void {
    const d: *Dismiss = @ptrCast(@alignCast(data.?));
    c.zwlr_layer_surface_v1_ack_configure(layer, serial);
    c.wp_viewport_set_destination(d.viewport, @intCast(@max(width, 1)), @intCast(@max(height, 1)));
    c.wl_surface_attach(d.surface, d.win.popup.buffer, 0, 0);
    c.wl_surface_damage(d.surface, 0, 0, @intCast(width), @intCast(height));
    const p = &d.win.popup;
    if (p.drawn and p.awaited == null) c.wl_surface_commit(d.surface);
}

pub fn unmap(win: *L.Window) void {
    const p = &win.popup;
    if (p.awaited) |v| c.wl_callback_destroy(v);
    p.awaited = null;
    for (p.dismiss[0..p.count]) |d| {
        if (d.layer) |v| c.zwlr_layer_surface_v1_destroy(v);
        if (d.viewport) |v| c.wp_viewport_destroy(v);
        if (d.surface) |v| c.wl_surface_destroy(v);
    }
    if (p.child) |v| c.wl_subsurface_destroy(v);
    if (p.layer) |v| c.zwlr_layer_surface_v1_destroy(v);
    if (p.viewport) |v| c.wp_viewport_destroy(v);
    if (p.parent) |v| c.wl_surface_destroy(v);
    p.child, p.layer, p.viewport, p.parent = .{ null, null, null, null };
    p.count = 0;
    p.drawn = false;
    p.hover_dismiss = false;
}

pub fn deinit(win: *L.Window) void {
    unmap(win);
    const p = &win.popup;
    for (0..p.views.len) |index| forget(win, index);
    win.gpa.free(p.namespace);
    if (p.buffer) |v| c.wl_buffer_destroy(v);
    p.* = .{};
}

test "the popup opens at the edge beside the click, fully on the output of the click" {
    const boxes = [_][4]i32{ .{ 0, 0, 1920, 1080 }, .{ 1920, 0, 1600, 900 } };
    const expect = std.testing.expectEqual;
    try expect(Place{ .output = 0, .left = 1458, .low = true }, place(&boxes, .{ 1638, 739 }, 360));
    try expect(Place{ .output = 1, .left = 1232, .low = true }, place(&boxes, .{ 3439, 737 }, 360));
    try expect(Place{ .output = 1, .left = 8 }, place(&boxes, .{ 1930, 10 }, 360));
    try expect(Place{ .output = 0, .left = 8 }, place(&boxes, .{ 0, 10 }, 360));
    try expect(Place{}, place(&boxes, .{ 0, 0 }, 360));
    try expect(Place{}, place(&boxes, .{ 5000, 10 }, 360));
    try expect(Place{}, place(&.{}, .{ 1638, 739 }, 360));
}
