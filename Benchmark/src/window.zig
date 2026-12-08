// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const linux = std.os.linux;
const c = @import("c");
const kit = @import("zui_kit");
const zui = kit.zui;

pub const BTN_LEFT: u32 = 0x110;

pub const Event = union(enum) {
    pointer_move: struct { x: f32, y: f32, inside: bool },
    click: struct { x: f32, y: f32 },
    scroll: struct { dy: f32, lines: f32, wheel: bool, x: f32, y: f32 },
    key: struct { sym: u32, text_buf: [16]u8 = undefined, text_len: u8 = 0 },
};

const AxisAccum = struct {
    dy: f32 = 0.0,
    discrete: f32 = 0.0,
    wide: f32 = 0.0,
    has_wide: bool = false,
    source: u32 = 99,
    pending: bool = false,
};

pub const Window = struct {
    gpa: std.mem.Allocator,
    display: *c.wl_display,
    registry: *c.wl_registry,
    compositor: ?*c.wl_compositor = null,
    wm_base: ?*c.xdg_wm_base = null,
    deco_mgr: ?*c.zxdg_decoration_manager_v1 = null,
    seat: ?*c.wl_seat = null,
    seat_version: u32 = 0,
    pointer: ?*c.wl_pointer = null,
    keyboard: ?*c.wl_keyboard = null,
    xkb_ctx: ?*c.xkb_context = null,
    xkb_keymap: ?*c.xkb_keymap = null,
    xkb_state: ?*c.xkb_state = null,
    surface: ?*c.wl_surface = null,
    xdg_surface: ?*c.xdg_surface = null,
    toplevel: ?*c.xdg_toplevel = null,
    deco: ?*c.zxdg_toplevel_decoration_v1 = null,
    frame_cb: ?*c.wl_callback = null,
    atlas: ?*zui.Atlas = null,
    canvas: ?*zui.Canvas = null,
    width: u32 = 1280,
    height: u32 = 800,
    next_w: u32 = 0,
    next_h: u32 = 0,
    pending_w: u32 = 0,
    pending_h: u32 = 0,
    pending_serial: u32 = 0,
    has_pending_serial: bool = false,
    configured: bool = false,
    open: bool = true,
    dirty: bool = true,
    more: bool = false,
    frame_done: bool = false,
    pointer_x: f32 = 0.0,
    pointer_y: f32 = 0.0,
    pointer_inside: bool = false,
    axis: AxisAccum = .{},
    events: std.ArrayList(Event) = .empty,

    pub fn create(
        gpa: std.mem.Allocator,
        width: u32,
        height: u32,
        title: [:0]const u8,
    ) !*Window {
        const dpy = c.wl_display_connect(null) orelse return error.WaylandConnect;
        errdefer c.wl_display_disconnect(dpy);
        const reg = c.wl_display_get_registry(dpy) orelse return error.WaylandRegistry;
        const w = try gpa.create(Window);
        errdefer gpa.destroy(w);
        w.* = .{
            .gpa = gpa,
            .display = dpy,
            .registry = reg,
            .width = width,
            .height = height,
        };
        w.xkb_ctx = c.xkb_context_new(c.XKB_CONTEXT_NO_FLAGS);
        _ = c.wl_registry_add_listener(reg, &reg_listener, w);
        _ = c.wl_display_roundtrip(dpy);
        _ = c.wl_display_roundtrip(dpy);
        const comp = w.compositor orelse return error.NoCompositor;
        const wm = w.wm_base orelse return error.NoXdgWmBase;
        const surf = c.wl_compositor_create_surface(comp) orelse return error.NoSurface;
        w.surface = surf;
        const xs = c.xdg_wm_base_get_xdg_surface(wm, surf) orelse return error.NoXdgSurface;
        w.xdg_surface = xs;
        _ = c.xdg_surface_add_listener(xs, &xdg_surf_listener, w);
        const tl = c.xdg_surface_get_toplevel(xs) orelse return error.NoToplevel;
        w.toplevel = tl;
        _ = c.xdg_toplevel_add_listener(tl, &toplevel_listener, w);
        c.xdg_toplevel_set_app_id(tl, "gui-bench.zui-kit");
        c.xdg_toplevel_set_title(tl, title.ptr);
        if (w.deco_mgr) |dm| {
            w.deco = c.zxdg_decoration_manager_v1_get_toplevel_decoration(dm, tl);
            if (w.deco) |d| {
                c.zxdg_toplevel_decoration_v1_set_mode(
                    d,
                    c.ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE,
                );
            }
        }
        w.updateOpaqueRegion();
        c.wl_surface_commit(surf);
        _ = c.wl_display_roundtrip(dpy);
        while (!w.configured and w.open) {
            if (c.wl_display_dispatch(dpy) < 0) break;
        }
        if (w.pending_w > 0 and w.pending_h > 0) {
            w.width = w.pending_w;
            w.height = w.pending_h;
            w.updateOpaqueRegion();
        }
        const at = try zui.Atlas.open(gpa, dpy);
        errdefer at.close();
        const cv = try zui.Canvas.openShared(
            gpa,
            at,
            .{ .display = dpy, .window = surf },
            .{ .width = w.width, .height = w.height, .scale = 1.0 },
            .{ .present = .mailbox, .images = 3, .spare = false },
        );
        w.atlas = at;
        w.canvas = cv;
        return w;
    }

    pub fn deinit(self: *Window) void {
        if (self.frame_cb) |cb| c.wl_callback_destroy(cb);
        if (self.canvas) |cv| cv.close();
        if (self.atlas) |at| at.close();
        self.events.deinit(self.gpa);
        if (self.deco) |p| c.zxdg_toplevel_decoration_v1_destroy(p);
        if (self.toplevel) |p| c.xdg_toplevel_destroy(p);
        if (self.xdg_surface) |p| c.xdg_surface_destroy(p);
        if (self.surface) |p| c.wl_surface_destroy(p);
        if (self.pointer) |p| c.wl_pointer_destroy(p);
        if (self.keyboard) |p| c.wl_keyboard_destroy(p);
        if (self.seat) |p| c.wl_seat_destroy(p);
        if (self.xkb_state) |p| c.xkb_state_unref(p);
        if (self.xkb_keymap) |p| c.xkb_keymap_unref(p);
        if (self.xkb_ctx) |p| c.xkb_context_unref(p);
        if (self.deco_mgr) |p| c.zxdg_decoration_manager_v1_destroy(p);
        if (self.wm_base) |p| c.xdg_wm_base_destroy(p);
        if (self.compositor) |p| c.wl_compositor_destroy(p);
        c.wl_registry_destroy(self.registry);
        c.wl_display_disconnect(self.display);
        self.gpa.destroy(self);
    }

    pub fn fd(self: *const Window) i32 {
        return c.wl_display_get_fd(self.display);
    }

    pub fn updateOpaqueRegion(self: *Window) void {
        const comp = self.compositor orelse return;
        const surf = self.surface orelse return;
        const reg = c.wl_compositor_create_region(comp) orelse return;
        c.wl_region_add(reg, 0, 0, @intCast(self.width), @intCast(self.height));
        c.wl_surface_set_opaque_region(surf, reg);
        c.wl_region_destroy(reg);
    }

    pub fn applyPendingConfigure(self: *Window) bool {
        if (!self.has_pending_serial) return false;
        var resized = false;
        if (self.pending_w > 0 and self.pending_h > 0 and
            (self.pending_w != self.width or self.pending_h != self.height))
        {
            self.width = self.pending_w;
            self.height = self.pending_h;
            resized = true;
            self.updateOpaqueRegion();
            if (self.canvas) |cv| {
                cv.resize(.{ .width = self.width, .height = self.height, .scale = 1.0 });
                cv.damage(.{
                    .x = 0,
                    .y = 0,
                    .w = @floatFromInt(self.width),
                    .h = @floatFromInt(self.height),
                });
            }
        }
        if (self.xdg_surface) |xs| c.xdg_surface_ack_configure(xs, self.pending_serial);
        self.has_pending_serial = false;
        return resized;
    }

    pub fn present(self: *Window, now_ns: u64, bg: zui.Color) bool {
        const cv = self.canvas orelse return false;
        const armed_cb = self.frame_cb == null and self.surface != null;
        if (armed_cb) {
            self.frame_cb = c.wl_surface_frame(self.surface.?);
            if (self.frame_cb) |cb| _ = c.wl_callback_add_listener(cb, &frame_cb_listener, self);
        }
        const shown = cv.frame(now_ns, bg);
        self.more = shown.more;
        if (shown.drawn or !shown.more) {
            self.dirty = false;
        }
        if (!shown.drawn and armed_cb and self.frame_cb != null) {
            c.wl_callback_destroy(self.frame_cb.?);
            self.frame_cb = null;
        }
        _ = c.wl_display_flush(self.display);
        return shown.drawn or !shown.more;
    }
};

fn onFrameDone(data: ?*anyopaque, cb: ?*c.wl_callback, _: u32) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (cb) |p| c.wl_callback_destroy(p);
    w.frame_cb = null;
    w.frame_done = true;
}

const frame_cb_listener: c.wl_callback_listener = .{ .done = onFrameDone };

fn onWmPing(_: ?*anyopaque, wm: ?*c.xdg_wm_base, serial: u32) callconv(.c) void {
    c.xdg_wm_base_pong(wm, serial);
}

const wm_listener: c.xdg_wm_base_listener = .{ .ping = onWmPing };

fn onXdgConfigure(data: ?*anyopaque, xs: ?*c.xdg_surface, serial: u32) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    const target_w = if (w.next_w > 0) w.next_w else w.width;
    const target_h = if (w.next_h > 0) w.next_h else w.height;
    const size_changed = target_w != w.width or target_h != w.height;
    if (!w.configured or size_changed or w.has_pending_serial) {
        w.pending_serial = serial;
        w.has_pending_serial = true;
        w.pending_w = target_w;
        w.pending_h = target_h;
        w.configured = true;
        w.dirty = true;
    } else if (xs) |p| {
        c.xdg_surface_ack_configure(p, serial);
    }
}

const xdg_surf_listener: c.xdg_surface_listener = .{ .configure = onXdgConfigure };

fn onTlConfigure(
    data: ?*anyopaque,
    _: ?*c.xdg_toplevel,
    width: i32,
    height: i32,
    _: ?*c.wl_array,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    w.next_w = if (width > 0) @intCast(width) else 0;
    w.next_h = if (height > 0) @intCast(height) else 0;
}

fn onTlClose(data: ?*anyopaque, _: ?*c.xdg_toplevel) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    w.open = false;
}

fn onTlBounds(_: ?*anyopaque, _: ?*c.xdg_toplevel, _: i32, _: i32) callconv(.c) void {}
fn onTlCaps(_: ?*anyopaque, _: ?*c.xdg_toplevel, _: ?*c.wl_array) callconv(.c) void {}

const toplevel_listener: c.xdg_toplevel_listener = .{
    .configure = onTlConfigure,
    .close = onTlClose,
    .configure_bounds = onTlBounds,
    .wm_capabilities = onTlCaps,
};

fn onPtrEnter(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    _: u32,
    _: ?*c.wl_surface,
    sx: c.wl_fixed_t,
    sy: c.wl_fixed_t,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    w.pointer_x = @floatCast(c.wl_fixed_to_double(sx));
    w.pointer_y = @floatCast(c.wl_fixed_to_double(sy));
    w.pointer_inside = true;
    w.events.append(w.gpa, .{ .pointer_move = .{
        .x = w.pointer_x,
        .y = w.pointer_y,
        .inside = true,
    } }) catch {};
}

fn onPtrLeave(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    _: u32,
    _: ?*c.wl_surface,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    w.pointer_inside = false;
    w.events.append(w.gpa, .{ .pointer_move = .{
        .x = w.pointer_x,
        .y = w.pointer_y,
        .inside = false,
    } }) catch {};
}

fn onPtrMotion(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    _: u32,
    sx: c.wl_fixed_t,
    sy: c.wl_fixed_t,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    w.pointer_x = @floatCast(c.wl_fixed_to_double(sx));
    w.pointer_y = @floatCast(c.wl_fixed_to_double(sy));
    w.pointer_inside = true;
    w.events.append(w.gpa, .{ .pointer_move = .{
        .x = w.pointer_x,
        .y = w.pointer_y,
        .inside = true,
    } }) catch {};
}

fn onPtrButton(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    _: u32,
    _: u32,
    button: u32,
    state: u32,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (button == BTN_LEFT and state == c.WL_POINTER_BUTTON_STATE_PRESSED) {
        w.events.append(w.gpa, .{ .click = .{ .x = w.pointer_x, .y = w.pointer_y } }) catch {};
    }
}

fn onPtrAxis(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    _: u32,
    axis: u32,
    value: c.wl_fixed_t,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (axis != c.WL_POINTER_AXIS_VERTICAL_SCROLL or value == 0) return;
    w.axis.dy += @floatCast(c.wl_fixed_to_double(value));
    w.axis.pending = true;
    if (w.seat_version < 5) onPtrFrame(data, null);
}

fn onPtrAxisSource(data: ?*anyopaque, _: ?*c.wl_pointer, source: u32) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    w.axis.source = source;
}

fn onPtrAxisDiscrete(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    axis: u32,
    value: i32,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (axis != c.WL_POINTER_AXIS_VERTICAL_SCROLL) return;
    w.axis.discrete += @floatFromInt(value);
    w.axis.pending = true;
}

fn onPtrAxisValue120(
    data: ?*anyopaque,
    _: ?*c.wl_pointer,
    axis: u32,
    value: i32,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (axis != c.WL_POINTER_AXIS_VERTICAL_SCROLL) return;
    w.axis.wide += @as(f32, @floatFromInt(value)) / 120.0;
    w.axis.has_wide = true;
    w.axis.pending = true;
}

fn onPtrFrame(data: ?*anyopaque, _: ?*c.wl_pointer) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (!w.axis.pending) return;
    const a = w.axis;
    w.axis = .{};
    const lines = if (a.has_wide) a.wide else a.discrete;
    const wheel = a.source == c.WL_POINTER_AXIS_SOURCE_WHEEL or a.has_wide or a.discrete != 0.0;
    w.events.append(w.gpa, .{ .scroll = .{
        .dy = a.dy,
        .lines = lines,
        .wheel = wheel,
        .x = w.pointer_x,
        .y = w.pointer_y,
    } }) catch {};
}

fn onPtrU32U32(_: ?*anyopaque, _: ?*c.wl_pointer, _: u32, _: u32) callconv(.c) void {}

const pointer_listener: c.wl_pointer_listener = .{
    .enter = onPtrEnter,
    .leave = onPtrLeave,
    .motion = onPtrMotion,
    .button = onPtrButton,
    .axis = onPtrAxis,
    .frame = onPtrFrame,
    .axis_source = onPtrAxisSource,
    .axis_stop = onPtrU32U32,
    .axis_discrete = onPtrAxisDiscrete,
    .axis_value120 = onPtrAxisValue120,
    .axis_relative_direction = onPtrU32U32,
};

fn onKbKeymap(
    data: ?*anyopaque,
    _: ?*c.wl_keyboard,
    format: u32,
    fd_in: i32,
    size: u32,
) callconv(.c) void {
    defer _ = linux.close(fd_in);
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (format != c.WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 or size == 0) return;
    const m = linux.mmap(null, size, .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd_in, 0);
    if (linux.errno(m) != .SUCCESS) return;
    defer _ = linux.munmap(@ptrFromInt(m), size);
    const km = c.xkb_keymap_new_from_string(
        w.xkb_ctx,
        @ptrFromInt(m),
        c.XKB_KEYMAP_FORMAT_TEXT_V1,
        c.XKB_KEYMAP_COMPILE_NO_FLAGS,
    ) orelse return;
    if (w.xkb_state) |s| c.xkb_state_unref(s);
    if (w.xkb_keymap) |k| c.xkb_keymap_unref(k);
    w.xkb_keymap = km;
    w.xkb_state = c.xkb_state_new(km);
}

fn onKbEnter(
    _: ?*anyopaque,
    _: ?*c.wl_keyboard,
    _: u32,
    _: ?*c.wl_surface,
    _: ?*c.wl_array,
) callconv(.c) void {}

fn onKbLeave(
    _: ?*anyopaque,
    _: ?*c.wl_keyboard,
    _: u32,
    _: ?*c.wl_surface,
) callconv(.c) void {}

fn onKbKey(
    data: ?*anyopaque,
    _: ?*c.wl_keyboard,
    _: u32,
    _: u32,
    key: u32,
    state: u32,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if (state != c.WL_KEYBOARD_KEY_STATE_PRESSED) return;
    const st = w.xkb_state orelse return;
    const sym = c.xkb_state_key_get_one_sym(st, key + 8);
    var ev: Event = .{ .key = .{ .sym = sym } };
    const n = c.xkb_state_key_get_utf8(st, key + 8, &ev.key.text_buf[0], ev.key.text_buf.len);
    if (n > 0) ev.key.text_len = @intCast(@min(@as(usize, @intCast(n)), ev.key.text_buf.len));
    w.events.append(w.gpa, ev) catch {};
}

fn onKbMods(
    data: ?*anyopaque,
    _: ?*c.wl_keyboard,
    _: u32,
    dep: u32,
    lat: u32,
    loc: u32,
    grp: u32,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    const st = w.xkb_state orelse return;
    _ = c.xkb_state_update_mask(st, dep, lat, loc, 0, 0, grp);
}

fn onKbRepeat(_: ?*anyopaque, _: ?*c.wl_keyboard, _: i32, _: i32) callconv(.c) void {}

const kb_listener: c.wl_keyboard_listener = .{
    .keymap = onKbKeymap,
    .enter = onKbEnter,
    .leave = onKbLeave,
    .key = onKbKey,
    .modifiers = onKbMods,
    .repeat_info = onKbRepeat,
};

fn onSeatCaps(data: ?*anyopaque, seat: ?*c.wl_seat, caps: u32) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    if ((caps & c.WL_SEAT_CAPABILITY_POINTER) != 0 and w.pointer == null) {
        w.pointer = c.wl_seat_get_pointer(seat);
        if (w.pointer) |p| _ = c.wl_pointer_add_listener(p, &pointer_listener, w);
    }
    if ((caps & c.WL_SEAT_CAPABILITY_KEYBOARD) != 0 and w.keyboard == null) {
        w.keyboard = c.wl_seat_get_keyboard(seat);
        if (w.keyboard) |k| _ = c.wl_keyboard_add_listener(k, &kb_listener, w);
    }
}

fn onSeatName(_: ?*anyopaque, _: ?*c.wl_seat, _: [*c]const u8) callconv(.c) void {}

const seat_listener: c.wl_seat_listener = .{
    .capabilities = onSeatCaps,
    .name = onSeatName,
};

fn onRegGlobal(
    data: ?*anyopaque,
    reg: ?*c.wl_registry,
    name: u32,
    iface_c: [*c]const u8,
    ver: u32,
) callconv(.c) void {
    const w: *Window = @ptrCast(@alignCast(data orelse return));
    const iface = std.mem.span(iface_c);
    if (std.mem.eql(u8, iface, "wl_compositor")) {
        w.compositor = @ptrCast(
            c.wl_registry_bind(reg, name, &c.wl_compositor_interface, @min(ver, 5)),
        );
    } else if (std.mem.eql(u8, iface, "xdg_wm_base")) {
        w.wm_base = @ptrCast(
            c.wl_registry_bind(reg, name, &c.xdg_wm_base_interface, @min(ver, 6)),
        );
        if (w.wm_base) |wm| _ = c.xdg_wm_base_add_listener(wm, &wm_listener, w);
    } else if (std.mem.eql(u8, iface, "zxdg_decoration_manager_v1")) {
        w.deco_mgr = @ptrCast(
            c.wl_registry_bind(reg, name, &c.zxdg_decoration_manager_v1_interface, 1),
        );
    } else if (std.mem.eql(u8, iface, "wl_seat")) {
        w.seat_version = @min(ver, 8);
        w.seat = @ptrCast(
            c.wl_registry_bind(reg, name, &c.wl_seat_interface, w.seat_version),
        );
        if (w.seat) |s| _ = c.wl_seat_add_listener(s, &seat_listener, w);
    }
}

fn onRegRemove(_: ?*anyopaque, _: ?*c.wl_registry, _: u32) callconv(.c) void {}

const reg_listener: c.wl_registry_listener = .{
    .global = onRegGlobal,
    .global_remove = onRegRemove,
};
