// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const loop = @import("loop");
const api = @import("window.zig");
const input = @import("android_input.zig");

const linux = std.os.linux;

pub const NativeWindow = opaque {};
const InputQueue = opaque {};
const InputEvent = opaque {};
const Looper = opaque {};
const Configuration = opaque {};
const Table = [256]?*const anyopaque;
const Env = *const *const Table;

const Rect = extern struct { left: i32, top: i32, right: i32, bottom: i32 };

const Hook = ?*const fn (*Activity) callconv(.c) void;
const WindowHook = ?*const fn (*Activity, *NativeWindow) callconv(.c) void;
const QueueHook = ?*const fn (*Activity, *InputQueue) callconv(.c) void;

pub const Callbacks = extern struct {
    on_start: Hook,
    on_resume: Hook,
    on_save_instance_state: ?*const fn (*Activity, *usize) callconv(.c) ?*anyopaque,
    on_pause: Hook,
    on_stop: Hook,
    on_destroy: Hook,
    on_window_focus_changed: ?*const fn (*Activity, i32) callconv(.c) void,
    on_native_window_created: WindowHook,
    on_native_window_resized: WindowHook,
    on_native_window_redraw_needed: WindowHook,
    on_native_window_destroyed: WindowHook,
    on_input_queue_created: QueueHook,
    on_input_queue_destroyed: QueueHook,
    on_content_rect_changed: ?*const fn (*Activity, *const Rect) callconv(.c) void,
    on_configuration_changed: Hook,
    on_low_memory: Hook,
};

pub const Activity = extern struct {
    callbacks: *Callbacks,
    vm: ?*anyopaque,
    env: ?Env,
    clazz: ?*anyopaque,
    internal_data_path: ?[*:0]const u8,
    external_data_path: ?[*:0]const u8,
    sdk_version: i32,
    instance: ?*anyopaque,
    asset_manager: ?*anyopaque,
    obb_path: ?[*:0]const u8,
};

const InputHandler = *const fn (c_int, c_int, ?*anyopaque) callconv(.c) c_int;

extern fn ANativeWindow_getWidth(window: *NativeWindow) i32;
extern fn ANativeWindow_getHeight(window: *NativeWindow) i32;
extern fn ANativeWindow_acquire(window: *NativeWindow) void;
extern fn ANativeWindow_release(window: *NativeWindow) void;
extern fn ANativeActivity_finish(activity: *Activity) void;
extern fn ANativeActivity_showSoftInput(activity: *Activity, flags: u32) void;
extern fn ANativeActivity_hideSoftInput(activity: *Activity, flags: u32) void;
extern fn ALooper_forThread() ?*Looper;
extern fn AInputQueue_attachLooper(
    queue: *InputQueue,
    looper: ?*Looper,
    ident: c_int,
    callback: ?InputHandler,
    data: ?*anyopaque,
) void;
extern fn AInputQueue_detachLooper(queue: *InputQueue) void;
extern fn AInputQueue_getEvent(queue: *InputQueue, event: *?*InputEvent) i32;
extern fn AInputQueue_preDispatchEvent(queue: *InputQueue, event: *InputEvent) i32;
extern fn AInputQueue_finishEvent(queue: *InputQueue, event: *InputEvent, handled: c_int) void;
extern fn AInputEvent_getType(event: *const InputEvent) i32;
extern fn AMotionEvent_getAction(event: *const InputEvent) i32;
extern fn AMotionEvent_getPointerCount(event: *const InputEvent) usize;
extern fn AMotionEvent_getPointerId(event: *const InputEvent, index: usize) i32;
extern fn AMotionEvent_getToolType(event: *const InputEvent, index: usize) i32;
extern fn AMotionEvent_getX(event: *const InputEvent, index: usize) f32;
extern fn AMotionEvent_getY(event: *const InputEvent, index: usize) f32;
extern fn AMotionEvent_getAxisValue(event: *const InputEvent, axis: i32, index: usize) f32;
extern fn AMotionEvent_getButtonState(event: *const InputEvent) i32;
extern fn AMotionEvent_getMetaState(event: *const InputEvent) i32;
extern fn AKeyEvent_getAction(event: *const InputEvent) i32;
extern fn AKeyEvent_getKeyCode(event: *const InputEvent) i32;
extern fn AKeyEvent_getRepeatCount(event: *const InputEvent) i32;
extern fn AKeyEvent_getMetaState(event: *const InputEvent) i32;
extern fn AConfiguration_new() ?*Configuration;
extern fn AConfiguration_delete(config: *Configuration) void;
extern fn AConfiguration_fromAssetManager(config: *Configuration, assets: ?*anyopaque) void;
extern fn AConfiguration_getDensity(config: *Configuration) i32;
extern fn AConfiguration_getUiModeNight(config: *Configuration) i32;

const event_key = 1;
const event_motion = 2;
const tool_mouse = 3;
const axis_vscroll = 9;
const axis_hscroll = 10;
const night_yes = 2;
const wheel_step: f32 = 15;
const ack_wait_ms = 1000;
const note_limit = 256;

const Key = struct {
    sym: u32,
    code: u32,
    down: bool,
    repeated: bool,
    meta: i32,
    text: [4]u8 = @splat(0),
    len: u8 = 0,
};

const Note = union(enum) {
    touch: struct { id: u32, phase: api.TouchPhase, x: f32, y: f32 },
    motion: [2]f32,
    press: struct { at: [2]f32, button: u32, meta: i32 },
    release: struct { at: [2]f32, button: u32, meta: i32 },
    scroll: struct { at: [2]f32, delta: [2]f32, meta: i32 },
    leave,
    key: Key,
    close,
    memory,
};

const State = struct {
    window: ?*NativeWindow = null,
    serial: u32 = 0,
    rect: [4]i32 = @splat(0),
    density: i32 = input.base_density,
    night: bool = false,
    resumed: bool = false,
    focused: bool = false,
    ack: bool = false,
};

const Shared = struct {
    lock: std.atomic.Mutex = .unlocked,
    activity: ?*Activity = null,
    state: State = .{},
    wake: linux.fd_t = -1,
    ack: linux.fd_t = -1,
    owned: bool = false,
    running: bool = false,
    notes: [note_limit]Note = undefined,
    head: usize = 0,
    len: usize = 0,
    contacts: input.Contacts = .{},
    buttons: i32 = 0,
};

var shared: Shared = .{};

fn hold() *Shared {
    while (!shared.lock.tryLock()) std.atomic.spinLoopHint();
    return &shared;
}

fn unhold(s: *Shared) void {
    s.lock.unlock();
}

fn signal(fd: linux.fd_t) void {
    if (fd < 0) return;
    const one: u64 = 1;
    _ = linux.write(fd, std.mem.asBytes(&one), @sizeOf(u64));
}

fn drain(fd: linux.fd_t) void {
    var counter: u64 = 0;
    _ = linux.read(fd, std.mem.asBytes(&counter), @sizeOf(u64));
}

fn waitFd(fd: linux.fd_t, timeout_ms: i32) bool {
    var fds = [1]linux.pollfd{.{ .fd = fd, .events = linux.POLL.IN, .revents = 0 }};
    const rc = linux.poll(&fds, 1, timeout_ms);
    if (linux.errno(rc) != .SUCCESS or rc == 0) return false;
    drain(fd);
    return true;
}

fn push(note: Note) void {
    const s = hold();
    defer unhold(s);
    if (s.len == note_limit) return;
    s.notes[(s.head + s.len) % note_limit] = note;
    s.len += 1;
}

fn pop() ?Note {
    const s = hold();
    defer unhold(s);
    if (s.len == 0) return null;
    const note = s.notes[s.head];
    s.head = (s.head + 1) % note_limit;
    s.len -= 1;
    return note;
}

fn poke() void {
    const s = hold();
    const fd = s.wake;
    unhold(s);
    signal(fd);
}

fn eventFd(flags: u32) ?linux.fd_t {
    const rc = linux.eventfd(0, flags);
    if (linux.errno(rc) != .SUCCESS) return null;
    return @intCast(rc);
}

pub const Window = struct {
    gpa: std.mem.Allocator,
    events: loop.EventLoop,
    sink: api.Sink,
    watcher: loop.Watcher = .{},
    timer: ?loop.Timer = null,
    native: ?*NativeWindow = null,
    serial: u32 = 0,
    pixels: [2]u32 = .{ 0, 0 },
    density: i32 = input.base_density,
    rect: [4]i32 = @splat(0),
    bar: i32 = 0,
    night: bool = false,
    resumed: bool = false,
    focused: bool = false,
    phase: api.Lifecycle = .background,
    placement: input.Placement = .{},
    hidden: bool = false,
    frame_wanted: bool = false,
    draw_now: bool = false,
    text_input: ?api.TextInput = null,
    cursor_shape: api.CursorShape = .default,
    inside: bool = false,
    live: bool = true,
    wake: linux.fd_t = -1,

    pub fn open(
        gpa: std.mem.Allocator,
        events: loop.EventLoop,
        options: api.Options,
        sink: api.Sink,
    ) api.Error!*Window {
        _ = options;
        const s = hold();
        const ready_fd = s.wake;
        const free = s.activity != null and ready_fd >= 0 and !s.owned;
        if (free) s.owned = true;
        unhold(s);
        if (!free) return error.Unavailable;
        errdefer {
            const back = hold();
            back.owned = false;
            unhold(back);
        }
        const win = try gpa.create(Window);
        errdefer gpa.destroy(win);
        win.* = .{ .gpa = gpa, .events = events, .sink = sink, .wake = ready_fd };
        win.timer = events.addTimer(.init(win, frameReady)) catch return error.Unavailable;
        errdefer events.removeTimer(win.timer.?);
        const cb = loop.SourceCallback.init(win, ready);
        events.watch(&win.watcher, ready_fd, .read, cb) catch return error.Unavailable;
        while (true) {
            const now = snapshot();
            if (now.window != null) break;
            if (now.ack) win.acknowledge();
            _ = waitFd(ready_fd, -1);
        }
        win.adopt(snapshot());
        signal(ready_fd);
        return win;
    }

    pub fn close(win: *Window) void {
        if (win.inside) {
            win.live = false;
            return;
        }
        win.live = false;
        win.events.unwatch(&win.watcher);
        if (win.timer) |t| win.events.removeTimer(t);
        if (win.native) |native| ANativeWindow_release(native);
        const s = hold();
        s.owned = false;
        const ack_fd = s.ack;
        unhold(s);
        signal(ack_fd);
        win.gpa.destroy(win);
    }

    pub fn hide(win: *Window) void {
        win.hidden = true;
        win.frame_wanted = false;
        win.draw_now = false;
    }

    pub fn show(win: *Window) void {
        win.hidden = false;
        win.draw_now = true;
    }

    pub fn size(win: *const Window) api.Size {
        const factor = input.scaleOf(win.density);
        return .{
            .width = input.logical(win.pixels[0], factor),
            .height = input.logical(win.pixels[1], factor),
            .scale = factor,
        };
    }

    pub fn scale(win: *const Window) f32 {
        return input.scaleOf(win.density);
    }

    pub fn surface(win: *Window) api.Surface {
        return .{ .connection = @ptrCast(win), .window = @ptrCast(win.native.?) };
    }

    pub fn requestFrame(win: *Window, delay_ms: u64) void {
        if (win.hidden or win.native == null) return;
        if (win.frame_wanted and delay_ms > 0 and !win.draw_now) return;
        win.frame_wanted = true;
        win.events.arm(win.timer.?, if (win.draw_now) 0 else delay_ms);
    }

    pub fn presented(_: *Window, _: bool) void {}

    pub fn blurBehind(_: *Window, _: bool) bool {
        return false;
    }

    pub fn setIdentity(_: *Window, _: []const u8, _: []const u8) void {}

    pub fn setPresentation(_: *Window, _: api.Presentation) void {}

    pub fn resize(_: *Window, _: u32, _: u32) void {}

    pub fn minimize(_: *Window) void {}

    pub fn toggleMaximize(_: *Window) void {}

    pub fn startMove(_: *Window) void {}

    pub fn activate(_: *Window, _: ?[]const u8) void {}

    pub fn setClipboard(_: *Window, _: []const u8) void {}

    pub fn requestPaste(win: *Window) void {
        win.emit(.{ .paste = "" });
    }

    pub fn setTextInput(win: *Window, state: ?api.TextInput) void {
        const was = win.text_input != null;
        win.text_input = state;
        if (was == (state != null)) return;
        const s = hold();
        const known = s.activity;
        unhold(s);
        const activity = known orelse return;
        if (state != null) ANativeActivity_showSoftInput(activity, 1) else {
            ANativeActivity_hideSoftInput(activity, 0);
        }
    }

    pub fn setCursor(win: *Window, shape: api.CursorShape) void {
        win.cursor_shape = shape;
    }

    pub fn setMinSize(_: *Window, _: u32, _: u32) void {}

    pub fn setMaximizeRect(_: *Window, _: ?[4]f32, _: bool) void {}

    pub fn appearance(win: *const Window) api.Appearance {
        return .{ .dark = win.night };
    }

    pub fn readClipboardImage(_: *Window, _: std.mem.Allocator) ?api.ClipboardImage {
        return null;
    }

    pub fn writeClipboardImage(_: *Window, _: api.ClipboardImage) bool {
        return false;
    }

    pub fn emit(win: *Window, event: api.Event) void {
        if (win.live) win.sink.event(win.sink.context, event);
    }

    fn frameReady(win: *Window) void {
        win.frame_wanted = false;
        win.draw_now = false;
        if (win.hidden or win.native == null) return;
        win.emit(.{ .frame = win.events.now() });
    }

    fn ready(win: *Window, readiness: loop.Readiness) void {
        if (readiness.readable) drain(win.wake);
        win.inside = true;
        win.sync();
        while (win.live) {
            const note = pop() orelse break;
            win.deliver(note);
        }
        win.inside = false;
        if (!win.live) win.close();
    }

    fn acknowledge(_: *Window) void {
        const s = hold();
        const ack_fd = s.ack;
        unhold(s);
        signal(ack_fd);
    }

    fn adopt(win: *Window, now: State) void {
        win.serial = now.serial;
        if (now.window) |fresh| {
            ANativeWindow_acquire(fresh);
            win.native = fresh;
        }
        win.density = now.density;
        win.night = now.night;
        win.resumed = now.resumed;
        win.focused = now.focused;
        win.rect = now.rect;
        win.measure();
        win.bar = input.barOf(win.rect, win.pixels);
        win.placement = input.place(win.rect, win.pixels, win.scale(), win.bar);
        const shown = win.resumed and win.native != null;
        win.phase = if (shown) .foreground else .background;
    }

    fn measure(win: *Window) void {
        const native = win.native orelse return;
        win.pixels = .{
            @intCast(@max(ANativeWindow_getWidth(native), 0)),
            @intCast(@max(ANativeWindow_getHeight(native), 0)),
        };
    }

    fn sync(win: *Window) void {
        const now = snapshot();
        if (now.serial != win.serial) {
            win.serial = now.serial;
            if (win.native) |old| {
                win.native = null;
                win.enter(.background);
                ANativeWindow_release(old);
            }
            if (now.window) |fresh| {
                ANativeWindow_acquire(fresh);
                win.native = fresh;
            }
        }
        if (now.ack) win.acknowledge();
        if (!win.live) return;
        const old_pixels = win.pixels;
        const old_density = win.density;
        win.measure();
        win.density = now.density;
        win.rect = now.rect;
        win.resumed = now.resumed;
        const shown = win.resumed and win.native != null;
        win.enter(if (shown) .foreground else .background);
        const resized = old_density != win.density or !std.meta.eql(old_pixels, win.pixels);
        if (resized and win.native != null) win.emit(.{ .resize = win.size() });
        if (win.text_input == null) win.bar = input.barOf(win.rect, win.pixels);
        const next = input.place(win.rect, win.pixels, win.scale(), win.bar);
        if (!std.meta.eql(next.insets, win.placement.insets)) win.emit(.{ .insets = next.insets });
        if (!std.meta.eql(next.keyboard, win.placement.keyboard)) {
            win.emit(.{ .keyboard = next.keyboard });
        }
        win.placement = next;
        if (now.focused != win.focused) {
            win.focused = now.focused;
            win.emit(.{ .focus = now.focused });
        }
        if (now.night != win.night) {
            win.night = now.night;
            win.emit(.{ .appearance = win.appearance() });
        }
    }

    fn enter(win: *Window, phase: api.Lifecycle) void {
        if (win.phase == phase) return;
        win.phase = phase;
        win.emit(.{ .lifecycle = phase });
    }

    fn deliver(win: *Window, note: Note) void {
        const factor = win.scale();
        switch (note) {
            .touch => |t| win.emit(.{ .touch = .{
                .id = t.id,
                .phase = t.phase,
                .x = t.x / factor,
                .y = t.y / factor,
            } }),
            .motion => |at| win.emit(.{ .motion = .{ .x = at[0] / factor, .y = at[1] / factor } }),
            .press => |p| win.emit(.{ .press = pointerAt(p.at, factor, p.button, p.meta) }),
            .release => |p| win.emit(.{ .release = pointerAt(p.at, factor, p.button, p.meta) }),
            .scroll => |w| win.emit(.{ .scroll = .{
                .x = w.at[0] / factor,
                .y = w.at[1] / factor,
                .dx = w.delta[0] * wheel_step,
                .dy = -w.delta[1] * wheel_step,
                .lines = .{ w.delta[0], -w.delta[1] },
                .wheel = true,
                .modifiers = input.modifiers(w.meta),
            } }),
            .leave => win.emit(.leave),
            .key => |k| {
                const mods = input.modifiers(k.meta);
                win.emit(.{ .key = .{
                    .sym = k.sym,
                    .code = k.code,
                    .text = "",
                    .down = k.down,
                    .repeated = k.repeated,
                    .modifiers = mods,
                } });
                if (!k.down or k.len == 0 or mods.ctrl or mods.super) return;
                win.emit(.{ .text = k.text[0..k.len] });
            },
            .close => win.emit(.close),
            .memory => win.emit(.{ .lifecycle = .memory_warning }),
        }
    }
};

fn pointerAt(at: [2]f32, scale: f32, button: u32, meta: i32) api.Pointer {
    return .{
        .x = at[0] / scale,
        .y = at[1] / scale,
        .button = button,
        .modifiers = input.modifiers(meta),
    };
}

fn snapshot() State {
    const s = hold();
    defer unhold(s);
    const now = s.state;
    s.state.ack = false;
    return now;
}

fn change(comptime field: []const u8, value: anytype) void {
    const s = hold();
    @field(s.state, field) = value;
    const fd = s.wake;
    unhold(s);
    signal(fd);
}

fn readConfig(activity: *Activity) void {
    const config = AConfiguration_new() orelse return;
    defer AConfiguration_delete(config);
    AConfiguration_fromAssetManager(config, activity.asset_manager);
    const density = AConfiguration_getDensity(config);
    const night = AConfiguration_getUiModeNight(config) == night_yes;
    const s = hold();
    s.state.density = density;
    s.state.night = night;
    const fd = s.wake;
    unhold(s);
    signal(fd);
}

fn onResume(_: *Activity) callconv(.c) void {
    change("resumed", true);
}

fn onPause(_: *Activity) callconv(.c) void {
    change("resumed", false);
}

fn onFocus(_: *Activity, focused: i32) callconv(.c) void {
    change("focused", focused != 0);
}

fn onWindowCreated(_: *Activity, window: *NativeWindow) callconv(.c) void {
    const s = hold();
    s.state.window = window;
    s.state.serial +%= 1;
    const fd = s.wake;
    unhold(s);
    signal(fd);
}

fn onWindowChanged(_: *Activity, _: *NativeWindow) callconv(.c) void {
    poke();
}

fn onWindowDestroyed(_: *Activity, _: *NativeWindow) callconv(.c) void {
    const s = hold();
    s.state.window = null;
    s.state.serial +%= 1;
    s.state.ack = s.owned;
    const wait = s.owned;
    const fd = s.wake;
    const ack_fd = s.ack;
    unhold(s);
    signal(fd);
    if (wait) _ = waitFd(ack_fd, ack_wait_ms);
}

fn onRect(_: *Activity, rect: *const Rect) callconv(.c) void {
    change("rect", [4]i32{ rect.left, rect.top, rect.right, rect.bottom });
}

fn onConfig(activity: *Activity) callconv(.c) void {
    readConfig(activity);
}

fn onLowMemory(_: *Activity) callconv(.c) void {
    push(.memory);
    poke();
}

fn onDestroy(_: *Activity) callconv(.c) void {
    const s = hold();
    const wait = s.owned;
    const ack_fd = s.ack;
    unhold(s);
    if (wait) {
        push(.close);
        poke();
        _ = waitFd(ack_fd, ack_wait_ms);
    }
    const back = hold();
    back.activity = null;
    unhold(back);
}

fn onQueueCreated(_: *Activity, queue: *InputQueue) callconv(.c) void {
    AInputQueue_attachLooper(queue, ALooper_forThread(), 1, &onInput, queue);
}

fn onQueueDestroyed(_: *Activity, queue: *InputQueue) callconv(.c) void {
    AInputQueue_detachLooper(queue);
}

fn onInput(_: c_int, _: c_int, data: ?*anyopaque) callconv(.c) c_int {
    const queue: *InputQueue = @ptrCast(data orelse return 0);
    var event: ?*InputEvent = null;
    while (AInputQueue_getEvent(queue, &event) >= 0) {
        const got = event orelse continue;
        if (AInputQueue_preDispatchEvent(queue, got) != 0) continue;
        const handled = switch (AInputEvent_getType(got)) {
            event_motion => motion(got),
            event_key => key(got),
            else => false,
        };
        AInputQueue_finishEvent(queue, got, @intFromBool(handled));
    }
    poke();
    return 1;
}

fn motion(event: *const InputEvent) bool {
    const action = AMotionEvent_getAction(event);
    const kind = action & 0xff;
    const index: usize = @intCast((action >> 8) & 0xff);
    if (AMotionEvent_getToolType(event, 0) == tool_mouse) return mouse(event, kind);
    const contacts = &shared.contacts;
    switch (kind) {
        0, 5 => {
            const id = contacts.press(AMotionEvent_getPointerId(event, index)) orelse return true;
            pushTouch(event, index, id, .down);
        },
        2 => for (0..AMotionEvent_getPointerCount(event)) |i| {
            const id = contacts.find(AMotionEvent_getPointerId(event, i)) orelse continue;
            pushTouch(event, i, id, .move);
        },
        1, 6 => {
            const id = contacts.lift(AMotionEvent_getPointerId(event, index)) orelse return true;
            pushTouch(event, index, id, .up);
        },
        3 => while (contacts.take()) |id| {
            push(.{ .touch = .{ .id = id, .phase = .cancel, .x = 0, .y = 0 } });
        },
        else => return false,
    }
    return true;
}

fn pushTouch(event: *const InputEvent, index: usize, id: u32, phase: api.TouchPhase) void {
    const x = AMotionEvent_getX(event, index);
    const y = AMotionEvent_getY(event, index);
    push(.{ .touch = .{ .id = id, .phase = phase, .x = x, .y = y } });
}

fn mouse(event: *const InputEvent, kind: i32) bool {
    const at = [2]f32{ AMotionEvent_getX(event, 0), AMotionEvent_getY(event, 0) };
    const meta = AMotionEvent_getMetaState(event);
    switch (kind) {
        2, 7 => push(.{ .motion = at }),
        8 => push(.{ .scroll = .{
            .at = at,
            .delta = .{
                AMotionEvent_getAxisValue(event, axis_hscroll, 0),
                AMotionEvent_getAxisValue(event, axis_vscroll, 0),
            },
            .meta = meta,
        } }),
        10 => push(.leave),
        11, 12 => {
            const state = AMotionEvent_getButtonState(event);
            const changed = state ^ shared.buttons;
            shared.buttons = state;
            for ([_]i32{ 1, 2, 4 }) |bit| {
                if (changed & bit == 0) continue;
                const button = input.buttonOf(bit);
                if (state & bit != 0) {
                    push(.{ .press = .{ .at = at, .button = button, .meta = meta } });
                } else {
                    push(.{ .release = .{ .at = at, .button = button, .meta = meta } });
                }
            }
        },
        0, 1 => {},
        else => return false,
    }
    return true;
}

fn key(event: *const InputEvent) bool {
    const action = AKeyEvent_getAction(event);
    if (action != 0 and action != 1) return false;
    const code = AKeyEvent_getKeyCode(event);
    switch (code) {
        3, 24, 25, 26, 164 => return false,
        else => {},
    }
    const meta = AKeyEvent_getMetaState(event);
    var note: Key = .{
        .sym = input.keySymbol(code),
        .code = @intCast(@max(code, 0)),
        .down = action == 0,
        .repeated = AKeyEvent_getRepeatCount(event) > 0,
        .meta = meta,
    };
    if (note.down) {
        const point = unicodeOf(code, meta);
        if (point >= 0x20 and point != 0x7f) {
            note.len = std.unicode.utf8Encode(point, &note.text) catch 0;
        }
    }
    push(.{ .key = note });
    return true;
}

const Value = extern union { i: i32, j: i64, l: ?*anyopaque };
const Find = *const fn (Env, [*:0]const u8) callconv(.c) ?*anyopaque;
const Method = *const fn (Env, *anyopaque, [*:0]const u8, [*:0]const u8) callconv(.c) ?*anyopaque;
const Make = *const fn (Env, *anyopaque, *anyopaque, [*]const Value) callconv(.c) ?*anyopaque;
const CallInt = *const fn (Env, *anyopaque, *anyopaque, [*]const Value) callconv(.c) i32;
const Drop = *const fn (Env, ?*anyopaque) callconv(.c) void;
const Check = *const fn (Env) callconv(.c) u8;
const Clear = *const fn (Env) callconv(.c) void;

fn jni(env: Env, comptime index: usize, comptime F: type) F {
    return @ptrCast(@alignCast(env.*[index].?));
}

fn unicodeOf(code: i32, meta: i32) u21 {
    const activity = shared.activity orelse return 0;
    const env = activity.env orelse return 0;
    defer if (jni(env, 228, Check)(env) != 0) jni(env, 17, Clear)(env);
    const drop = jni(env, 23, Drop);
    const method = jni(env, 33, Method);
    const class = jni(env, 6, Find)(env, "android/view/KeyEvent") orelse return 0;
    defer drop(env, class);
    const make = method(env, class, "<init>", "(JJIIII)V") orelse return 0;
    const unicode = method(env, class, "getUnicodeChar", "(I)I") orelse return 0;
    const args = [_]Value{
        .{ .j = 0 }, .{ .j = 0 }, .{ .i = 0 }, .{ .i = code }, .{ .i = 0 }, .{ .i = meta },
    };
    const object = jni(env, 30, Make)(env, class, make, &args) orelse return 0;
    defer drop(env, object);
    const point = jni(env, 51, CallInt)(env, object, unicode, &[_]Value{.{ .i = meta }});
    if (point <= 0 or point > 0x10ffff) return 0;
    if (point >= 0xd800 and point <= 0xdfff) return 0;
    return @intCast(point);
}

fn runMain() void {
    const code = start();
    const s = hold();
    s.running = false;
    if (s.activity) |activity| ANativeActivity_finish(activity);
    unhold(s);
    _ = code;
}

fn start() u8 {
    const root = @import("root");
    const gpa = std.heap.c_allocator;
    const environ: std.process.Environ = .{ .block = .empty };
    var threaded: std.Io.Threaded = .init(gpa, .{ .environ = environ });
    defer threaded.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var environ_map = environ.createMap(gpa) catch return 1;
    defer environ_map.deinit();
    const preopens = std.process.Preopens.init(arena.allocator()) catch return 1;
    return exitCode(root.main(.{
        .minimal = .{ .args = .{ .vector = &.{} }, .environ = environ },
        .arena = &arena,
        .gpa = gpa,
        .io = threaded.io(),
        .environ_map = &environ_map,
        .preopens = preopens,
    }));
}

fn exitCode(result: anytype) u8 {
    return switch (@typeInfo(@TypeOf(result))) {
        .int => result,
        .void => 0,
        .error_union => if (result) |value| exitCode(value) else |_| 1,
        else => @compileError("main must return u8, void, or an error union of them"),
    };
}

fn onCreate(activity: *Activity, _: ?*anyopaque, _: usize) callconv(.c) void {
    const cb = activity.callbacks;
    cb.on_resume = &onResume;
    cb.on_pause = &onPause;
    cb.on_destroy = &onDestroy;
    cb.on_window_focus_changed = &onFocus;
    cb.on_native_window_created = &onWindowCreated;
    cb.on_native_window_resized = &onWindowChanged;
    cb.on_native_window_redraw_needed = &onWindowChanged;
    cb.on_native_window_destroyed = &onWindowDestroyed;
    cb.on_input_queue_created = &onQueueCreated;
    cb.on_input_queue_destroyed = &onQueueDestroyed;
    cb.on_content_rect_changed = &onRect;
    cb.on_configuration_changed = &onConfig;
    cb.on_low_memory = &onLowMemory;
    const s = hold();
    s.activity = activity;
    if (s.wake < 0) s.wake = eventFd(linux.EFD.CLOEXEC | linux.EFD.NONBLOCK) orelse -1;
    if (s.ack < 0) s.ack = eventFd(linux.EFD.CLOEXEC) orelse -1;
    const spawn = !s.running and s.wake >= 0 and s.ack >= 0;
    if (spawn) s.running = true;
    unhold(s);
    readConfig(activity);
    if (!spawn) return;
    const thread = std.Thread.spawn(.{}, runMain, .{}) catch {
        const back = hold();
        back.running = false;
        unhold(back);
        ANativeActivity_finish(activity);
        return;
    };
    thread.detach();
}

comptime {
    if (builtin.output_mode == .Lib and @hasDecl(@import("root"), "main")) {
        @export(&onCreate, .{ .name = "ANativeActivity_onCreate" });
    }
}