// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const loop = @import("loop");
const api = @import("window.zig");
const world = @import("world.zig");
const input = @import("android_input.zig");
const ime = @import("android_ime.zig");
const media = @import("android_media.zig");
const handover = @import("handover.zig");
const units = @import("../units.zig");

const linux = std.os.linux;

pub const NativeWindow = opaque {};
const InputQueue = opaque {};
const InputEvent = opaque {};
const Looper = opaque {};
const Choreographer = opaque {};
const HintSession = opaque {};
const Hint = struct {
    session: *HintSession,
    report: *const fn (*HintSession, i64) callconv(.c) c_int,
    update: *const fn (*HintSession, i64) callconv(.c) c_int,
    close: *const fn (*HintSession) callconv(.c) void,
    target_ns: i64 = hint_target_ns,

    fn aim(h: *Hint, period_ns: u64) void {
        const target_ns: i64 = @intCast(period_ns * 7 / 10);
        if (target_ns == 0 or target_ns == h.target_ns) return;
        h.target_ns = target_ns;
        _ = h.update(h.session, target_ns);
    }
};
const Refresh = *const fn (i64, ?*anyopaque) callconv(.c) void;
const Configuration = opaque {};
const SensorManager = opaque {};
const Sensor = opaque {};
const SensorQueue = opaque {};
const Table = [256]?*const anyopaque;
pub const Env = *const *const Table;

const Rect = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const SensorEvent = extern struct {
    version: i32,
    sensor: i32,
    kind: i32,
    reserved0: i32,
    timestamp: i64,
    data: [16]f32,
    flags: u32,
    reserved1: [3]i32,
};
const Hinge = struct { queue: *SensorQueue, sensor: *const Sensor };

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
extern fn ANativeWindow_getFormat(window: *NativeWindow) i32;
extern fn ANativeWindow_setBuffersGeometry(window: *NativeWindow, w: i32, h: i32, format: i32) i32;
extern fn ANativeWindow_acquire(window: *NativeWindow) void;
extern fn ANativeWindow_release(window: *NativeWindow) void;
extern fn ANativeWindow_setFrameRate(window: *NativeWindow, rate: f32, compatibility: i8) i32;
extern fn ANativeActivity_finish(activity: *Activity) void;
extern fn __android_log_write(priority: c_int, tag: [*:0]const u8, message: [*:0]const u8) c_int;
extern fn ALooper_forThread() ?*Looper;
extern fn AChoreographer_getInstance() ?*Choreographer;
extern fn AChoreographer_postFrameCallback64(
    choreographer: *Choreographer,
    callback: Refresh,
    data: ?*anyopaque,
) void;
extern fn AChoreographer_registerRefreshRateCallback(
    choreographer: *Choreographer,
    callback: Refresh,
    data: ?*anyopaque,
) void;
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
extern fn AMotionEvent_getEventTime(event: *const InputEvent) i64;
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
extern fn AConfiguration_getUiModeNight(config: *Configuration) i32;
extern fn __system_property_get(name: [*:0]const u8, value: [*]u8) c_int;
extern fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern fn ASensorManager_getInstanceForPackage(package: [*:0]const u8) ?*SensorManager;
extern fn ASensorManager_getDefaultSensor(manager: *SensorManager, kind: c_int) ?*const Sensor;
extern fn ASensorManager_createEventQueue(
    manager: *SensorManager,
    looper: ?*Looper,
    ident: c_int,
    callback: ?InputHandler,
    data: ?*anyopaque,
) ?*SensorQueue;
extern fn ASensorEventQueue_enableSensor(queue: *SensorQueue, sensor: *const Sensor) c_int;
extern fn ASensorEventQueue_disableSensor(queue: *SensorQueue, sensor: *const Sensor) c_int;
extern fn ASensorEventQueue_getEvents(
    queue: *SensorQueue,
    events: [*]SensorEvent,
    count: usize,
) isize;

const event_key = 1;
pub const key_back = 4;
const event_motion = 2;
const tool_mouse = 3;
const axis_vscroll = 9;
const axis_hscroll = 10;
const night_yes = 2;
const sensor_hinge = 36;
const wheel_step: f32 = 15;
const ack_wait_ms = 1000;
const note_limit = 256;
const line_limit = 1000;
const log_tag = "zui-kit";
const log_info = 4;
const log_warn = 5;
const hint_target_ns: i64 = std.time.ns_per_s / 120 * 7 / 10;
const calm_ms = 1000;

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
    touch: api.Touch,
    motion: [2]f32,
    press: struct { at: [2]f32, button: u32, meta: i32 },
    release: struct { at: [2]f32, button: u32, meta: i32 },
    scroll: struct { at: [2]f32, delta: [2]f32, meta: i32 },
    leave,
    key: Key,
    close,
    memory,
    picked: []const u8,
    refused: api.Refusal,
};

const State = struct {
    window: ?*NativeWindow = null,
    serial: u32 = 0,
    rect: [4]i32 = @splat(0),
    density: i32 = input.base_density,
    device: api.DeviceKind = .phone,
    hinge: ?f32 = null,
    night: bool = false,
    resumed: bool = false,
    focused: bool = false,
    fastest: f32 = 120,
    ack: bool = false,
    refreshed: ?u64 = null,
    ime: i32 = -1,
};

const Shared = struct {
    lock: std.atomic.Mutex = .unlocked,
    activity: ?*Activity = null,
    state: State = .{},
    wake: ?*loop.Waker = null,
    ack: ?*loop.Waker = null,
    choreographer: ?*Choreographer = null,
    bound_ms: u64 = units.FrameGate.bound(0),
    period_ns: u64 = 0,
    cb_ns: std.atomic.Value(u64) = .init(0),
    in_ns: std.atomic.Value(u64) = .init(0),
    cpu: units.ThreadCpu = .{},
    cb_cpu: std.atomic.Value(u64) = .init(0),
    owned: bool = false,
    running: bool = false,
    notes: handover.Ring(Note, note_limit) = .{},
    contacts: input.Contacts = .{},
    buttons: i32 = 0,
    field: ime.Field = .{},
};

var shared: Shared = .{};
var hinge: ?Hinge = null;

const Stream = struct {
    fd: linux.fd_t = -1,
    priority: c_int,
    len: usize = 0,
    line: [line_limit + 1]u8 = undefined,
};

const Output = struct {
    lock: std.atomic.Mutex = .unlocked,
    started: bool = false,
    streams: [2]Stream = .{ .{ .priority = log_info }, .{ .priority = log_warn } },
};

var output: Output = .{};

fn hold() *Shared {
    while (!shared.lock.tryLock()) std.atomic.spinLoopHint();
    return &shared;
}

fn unhold(s: *Shared) void {
    s.lock.unlock();
}

pub fn dataPath() ?[*:0]const u8 {
    const s = hold();
    defer unhold(s);
    const activity = s.activity orelse return null;
    return activity.internal_data_path;
}

pub fn ask(what: api.Ask, text: []const u8) void {
    const s = hold();
    const known = s.activity;
    unhold(s);
    const activity = known orelse return;
    const vm: Vm = @ptrCast(@alignCast(activity.vm orelse return));
    var found: ?Env = null;
    const fresh = invoke(vm, 6, Current)(vm, &found, jni_version) != 0;
    if (fresh and invoke(vm, 4, Attach)(vm, &found, null) != 0) return;
    defer if (fresh) {
        _ = invoke(vm, 5, Detach)(vm);
    };
    const env = found orelse return;
    const wide = std.unicode.utf8ToUtf16LeAlloc(std.heap.c_allocator, text) catch return;
    defer std.heap.c_allocator.free(wide);
    const string = jni(env, 163, NewString)(env, wide.ptr, @intCast(wide.len)) orelse return;
    defer jni(env, 23, Drop)(env, string);
    const args = [_]Value{ .{ .i = @backingInt(what) }, .{ .l = string } };
    call(env, activity, "ask", "(ILjava/lang/String;)V", &args);
}

fn call(
    env: Env,
    activity: *Activity,
    name: [*:0]const u8,
    signature: [*:0]const u8,
    args: [*]const Value,
) void {
    defer if (jni(env, 228, Check)(env) != 0) jni(env, 17, Clear)(env);
    const class = jni(env, 31, Object)(env, activity.clazz) orelse return;
    defer jni(env, 23, Drop)(env, class);
    const method = jni(env, 33, Method)(env, class, name, signature) orelse return;
    jni(env, 63, CallVoid)(env, activity.clazz, method, args);
}

fn signal(waker: ?*loop.Waker) void {
    if (waker) |known| known.wake();
}

fn waitFor(waker: *loop.Waker, timeout_ms: i32) void {
    var fds = [1]linux.pollfd{.{ .fd = waker.fd, .events = linux.POLL.IN, .revents = 0 }};
    _ = linux.poll(&fds, 1, timeout_ms);
    _ = waker.drain();
}

fn push(note: Note) void {
    _ = shared.notes.push(note);
}

fn pop() ?Note {
    return shared.notes.pop();
}

fn poke() void {
    const s = hold();
    const waker = s.wake;
    unhold(s);
    signal(waker);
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
    device: api.DeviceKind = .phone,
    rect: [4]i32 = @splat(0),
    bar: i32 = 0,
    night: bool = false,
    resumed: bool = false,
    focused: bool = false,
    phase: api.Lifecycle = .background,
    placement: input.Placement = .{},
    hidden: bool = false,
    frames: units.FrameGate = .{},
    choreographer: ?*Choreographer = null,
    draw_now: bool = false,
    turning: bool = false,
    touched: bool = false,
    finger: input.Finger = .{},
    calm: ?loop.Timer = null,
    quick_ns: u64 = 0,
    fastest: f32 = 120,
    rate: f32 = 0,
    text_input: ?api.TextInput = null,
    cursor_shape: api.CursorShape = .default,
    inside: bool = false,
    live: bool = true,
    sized: bool = false,
    wake: *loop.Waker = undefined,
    ops: std.ArrayList(ime.Op) = .empty,
    bytes: std.ArrayList(u8) = .empty,
    flushing: bool = false,
    vm: ?Vm = null,
    env: ?Env = null,
    hint: ?Hint = null,

    pub const Cursor = world.part.Cursor;
    pub const makeCursor = world.part.makeCursor;
    pub const setCursorImage = world.part.setCursorImage;
    pub const freeCursor = world.part.freeCursor;
    pub const confine = world.part.confine;

    pub fn open(
        gpa: std.mem.Allocator,
        events: loop.EventLoop,
        options: api.Options,
        sink: api.Sink,
    ) api.Error!*Window {
        _ = options;
        _ = linux.syscall3(.setpriority, 0, 0, @bitCast(@as(isize, -4)));
        shared.cpu.adopt();
        const s = hold();
        const known = s.wake;
        const choreographer = s.choreographer;
        const free = s.activity != null and known != null and !s.owned;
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
        const waker = known.?;
        win.* = .{
            .gpa = gpa,
            .events = events,
            .sink = sink,
            .wake = waker,
            .choreographer = choreographer,
        };
        win.hint = openHint();
        const told = if (win.hint == null) "frame hint: off" else "frame hint: on";
        _ = __android_log_write(log_info, log_tag, told);
        win.timer = events.addTimer(.init(win, frameReady)) catch return error.Unavailable;
        errdefer events.removeTimer(win.timer.?);
        win.calm = events.addTimer(.init(win, calmed)) catch return error.Unavailable;
        errdefer events.removeTimer(win.calm.?);
        const cb = loop.SourceCallback.init(win, ready);
        events.watch(&win.watcher, waker.fd, .read, cb) catch return error.Unavailable;
        while (true) {
            const now = snapshot();
            if (now.window != null) break;
            if (now.ack) win.acknowledge();
            waitFor(waker, -1);
        }
        win.adopt(snapshot());
        waker.wake();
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
        if (win.calm) |t| win.events.removeTimer(t);
        if (win.native) |native| ANativeWindow_release(native);
        if (win.hint) |h| h.close(h.session);
        const s = hold();
        s.owned = false;
        const ack = s.ack;
        unhold(s);
        signal(ack);
        win.ops.deinit(std.heap.c_allocator);
        win.bytes.deinit(std.heap.c_allocator);
        if (win.vm) |vm| _ = invoke(vm, 5, Detach)(vm);
        win.gpa.destroy(win);
    }

    pub fn hide(win: *Window) void {
        win.hidden = true;
        win.frames = .{};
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
            .device = win.device,
        };
    }

    pub fn scale(win: *const Window) f32 {
        return input.scaleOf(win.density);
    }

    pub fn surface(win: *Window) api.Surface {
        return .{ .connection = @ptrCast(win), .window = @ptrCast(win.native.?) };
    }

    pub fn requestFrame(win: *Window, delay_ms: u64) void {
        win.turning = false;
        if (win.hidden or win.native == null) return;
        const wait_ms = if (win.draw_now) 0 else delay_ms;
        const asks = win.frames.request(wait_ms) or (win.draw_now and win.frames.blank);
        if (asks) win.events.arm(win.timer.?, wait_ms);
    }

    pub fn periodNs(_: *const Window) u64 {
        const s = hold();
        defer unhold(s);
        return s.period_ns;
    }

    pub fn quicken(win: *Window) void {
        win.quick_ns = win.events.now();
        if (win.rate == win.fastest) return;
        win.vote(win.fastest);
        win.events.arm(win.calm.?, calm_ms);
    }

    fn calmed(win: *Window) void {
        const spent_ms = (win.events.now() -| win.quick_ns) / std.time.ns_per_ms;
        const left_ms = if (win.touched) calm_ms else calm_ms -| spent_ms;
        if (left_ms > 0) return win.events.arm(win.calm.?, left_ms);
        win.vote(0);
    }

    fn vote(win: *Window, rate: f32) void {
        const native = win.native orelse return;
        win.rate = rate;
        const got = ANativeWindow_setFrameRate(native, rate, 0);
        std.log.scoped(.window).info("display rate asked: {d} Hz, answer {d}", .{ rate, got });
    }

    pub fn presented(win: *Window, drawn: bool) void {
        win.frames.presented(drawn);
        const h = win.hint orelse return;
        const spent: i64 = @intCast(loop.monotonicNs() -| win.events.now());
        if (drawn) _ = h.report(h.session, @max(spent, 1));
    }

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

    pub fn keyLeft(win: *Window, code: u32) void {
        if (code != key_back) return;
        const s = hold();
        const known = s.activity;
        unhold(s);
        const activity = known orelse return;
        call(win.attach(activity) orelse return, activity, "leave", "()V", &[_]Value{});
    }

    pub fn requestPaste(win: *Window) void {
        win.emit(.{ .paste = "" });
    }

    pub fn setTextInput(win: *Window, state: ?api.TextInput) void {
        win.text_input = state;
        if (!win.flushing) win.publish();
    }

    fn publish(win: *Window) void {
        const s = hold();
        const changed = s.field.publish(std.heap.c_allocator, win.text_input) catch false;
        const known = s.activity;
        unhold(s);
        const activity = known orelse return;
        if (!changed) return;
        call(win.attach(activity) orelse return, activity, "sync", "()V", &[_]Value{});
    }

    fn attach(win: *Window, activity: *Activity) ?Env {
        if (win.env) |env| return env;
        const vm: Vm = @ptrCast(@alignCast(activity.vm orelse return null));
        var env: ?Env = null;
        if (invoke(vm, 4, Attach)(vm, &env, null) != 0) return null;
        win.vm = vm;
        win.env = env;
        return env;
    }

    fn flush(win: *Window) void {
        const s = hold();
        std.mem.swap(std.ArrayList(ime.Op), &s.field.ops, &win.ops);
        std.mem.swap(std.ArrayList(u8), &s.field.bytes, &win.bytes);
        unhold(s);
        if (win.ops.items.len == 0) return;
        win.flushing = true;
        for (win.ops.items) |op| {
            switch (op) {
                .text => |r| win.emit(.{ .text = win.bytes.items[r[0]..r[1]] }),
                .preedit => |r| win.emit(.{ .preedit = .{
                    .text = win.bytes.items[r[0]..r[1]],
                    .cursor = r[1] - r[0],
                    .anchor = r[1] - r[0],
                } }),
                .delete => |around| win.emit(.{ .delete_text = around }),
            }
        }
        win.flushing = false;
        win.ops.clearRetainingCapacity();
        win.bytes.clearRetainingCapacity();
        win.publish();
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
        win.frames.go_cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        win.inside = true;
        win.refresh(true);
        win.inside = false;
        if (!win.live) win.close();
    }

    fn slide(win: *Window, tick_ns: u64, period: u64) void {
        if (win.finger.take(tick_ns, period)) |t| win.emit(.{ .touch = t });
    }

    fn refresh(win: *Window, timed: bool) void {
        const s = hold();
        const due = s.state.refreshed;
        const bound_ms = s.bound_ms;
        const period = s.period_ns;
        s.state.refreshed = null;
        unhold(s);
        const now = win.events.now();
        const waits = win.frames.pending;
        const silent = timed and waits and !win.frames.blank;
        if (due != null or silent or !(timed or waits)) win.slide(due orelse now, period);
        if (due == null and !timed) return;
        const shown = !win.hidden and win.native != null;
        const steady = win.frames.quiet(win.turning, now);
        const paced = shown and win.choreographer != null and !steady;
        const posted = due == null and win.frames.pending;
        const step = win.frames.refresh(due == null, paced, win.draw_now, due orelse now, period);
        if (step == .idle) return;
        win.frames.cb_ns = shared.cb_ns.load(.acquire);
        win.frames.in_ns = shared.in_ns.load(.acquire);
        win.frames.cb_cpu_ns = shared.cb_cpu.load(.acquire);
        win.draw_now, win.turning = .{ false, false };
        if (!shown) return;
        if (win.hint) |*h| h.aim(period);
        const post = if (posted or !win.frames.pending) null else win.choreographer;
        if (post) |known| AChoreographer_postFrameCallback64(known, &onRefresh, null);
        if (win.frames.pending) win.events.arm(win.timer.?, win.frames.wait(bound_ms));
        if (step == .draw) win.emit(.{ .frame = now });
    }

    fn ready(win: *Window, readiness: loop.Readiness) void {
        win.frames.go_cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        if (readiness.readable) _ = win.wake.drain();
        win.inside = true;
        win.sync();
        while (win.live) {
            const note = pop() orelse break;
            win.deliver(note);
        }
        if (win.live) win.refresh(false);
        if (win.live) win.flush();
        win.inside = false;
        if (!win.live) win.close();
    }

    fn acknowledge(_: *Window) void {
        const s = hold();
        const ack = s.ack;
        unhold(s);
        signal(ack);
    }

    fn adopt(win: *Window, now: State) void {
        win.serial = now.serial;
        if (now.window) |fresh| {
            ANativeWindow_acquire(fresh);
            win.native = fresh;
        }
        win.density = now.density;
        win.device = input.kindOf(now.device, now.hinge);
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

    fn report(win: *const Window) void {
        var buffer: [192]u8 = undefined;
        const now = win.size();
        const read = if (win.density <= 0) " (read gave 0, scale 1)" else "";
        const line = std.fmt.bufPrintSentinel(&buffer, "window: {d} px wide, density {d}{s}, " ++
            "{d} logical units wide, device {s}", .{
            win.pixels[0], win.density, read, now.width, @tagName(now.device),
        }, 0) catch return;
        _ = __android_log_write(log_info, log_tag, line.ptr);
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
        const renewed = now.serial != win.serial and now.window != null;
        if (now.serial != win.serial) {
            win.serial = now.serial;
            win.frames = .{};
            win.rate, win.touched = .{ 0, false };
            if (win.native) |old| {
                win.native = null;
                win.enter(.background);
                win.emit(.{ .surface = null });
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
        const old_device = win.device;
        win.measure();
        win.density = now.density;
        win.device = input.kindOf(now.device, now.hinge);
        win.rect = now.rect;
        win.resumed = now.resumed;
        win.fastest = now.fastest;
        if (renewed) win.emit(.{ .surface = win.surface() });
        const shown = win.resumed and win.native != null;
        win.enter(if (shown) .foreground else .background);
        const moved = old_density != win.density or old_device != win.device or
            !std.meta.eql(old_pixels, win.pixels);
        if ((moved or !win.sized) and win.native != null) {
            win.sized = true;
            const native = win.native.?;
            const wide: i32 = @intCast(win.pixels[0]);
            const high: i32 = @intCast(win.pixels[1]);
            const format = ANativeWindow_getFormat(native);
            _ = ANativeWindow_setBuffersGeometry(native, wide, high, format);
            win.report();
            win.emit(.{ .resize = win.size() });
        }
        if (win.text_input == null) win.bar = input.barOf(win.rect, win.pixels);
        var next = input.place(win.rect, win.pixels, win.scale(), win.bar);
        if (now.ime >= 0) next.keyboard = ime.keyboardFrame(win.pixels, now.ime, win.scale());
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
            .touch => |given| {
                var t = given;
                t.x /= factor;
                t.y /= factor;
                win.touched = t.phase == .down or t.phase == .move;
                win.quicken();
                const f = &win.finger;
                if (f.id == 0 and t.phase == .down) f.press(t);
                if (f.id == t.id) switch (t.phase) {
                    .down => {},
                    .move => return f.put(t),
                    .up, .cancel => {
                        if (t.phase == .up) win.slide(std.math.maxInt(u64), 0);
                        f.* = .{};
                    },
                };
                win.emit(.{ .touch = t });
            },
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
            .picked => |text| {
                defer std.heap.c_allocator.free(text);
                win.emit(.{ .picked = text });
            },
            .refused => |what| win.emit(.{ .refused = what }),
        }
    }
};

fn openHint() ?Hint {
    const lib = std.c.dlopen("libandroid.so", .{ .NOW = true }) orelse return null;
    const get = std.c.dlsym(lib, "APerformanceHint_getManager") orelse return null;
    const create = std.c.dlsym(lib, "APerformanceHint_createSession") orelse return null;
    const report = std.c.dlsym(lib, "APerformanceHint_reportActualWorkDuration") orelse return null;
    const update = std.c.dlsym(lib, "APerformanceHint_updateTargetWorkDuration") orelse return null;
    const close = std.c.dlsym(lib, "APerformanceHint_closeSession") orelse return null;
    const Manager = *const fn () callconv(.c) ?*anyopaque;
    const Create = *const fn (*anyopaque, [*]const i32, usize, i64) callconv(.c) ?*HintSession;
    const manager = @as(Manager, @ptrCast(@alignCast(get)))() orelse return null;
    const tids = [1]i32{linux.gettid()};
    const make: Create = @ptrCast(@alignCast(create));
    return .{
        .session = make(manager, &tids, tids.len, hint_target_ns) orelse return null,
        .report = @ptrCast(@alignCast(report)),
        .update = @ptrCast(@alignCast(update)),
        .close = @ptrCast(@alignCast(close)),
    };
}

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
    const waker = s.wake;
    unhold(s);
    signal(waker);
}

fn readConfig(activity: *Activity) void {
    const config = AConfiguration_new() orelse return;
    defer AConfiguration_delete(config);
    AConfiguration_fromAssetManager(config, activity.asset_manager);
    const night = AConfiguration_getUiModeNight(config) == night_yes;
    var traits: [92]u8 = @splat(0);
    const device = input.deviceOf(property("ro.build.characteristics", &traits));
    const s = hold();
    s.state.device = device;
    s.state.night = night;
    const waker = s.wake;
    unhold(s);
    signal(waker);
}

fn property(name: [*:0]const u8, value: *[92]u8) [:0]const u8 {
    const length = __system_property_get(name, value);
    return value[0..@intCast(@max(length, 0)) :0];
}

fn adoptProperties() void {
    const root = @import("root");
    if (!@hasDecl(root, "android_environ")) return;
    for (root.android_environ) |pair| {
        var value: [92]u8 = @splat(0);
        const text = property(pair[0], &value);
        if (text.len > 0) _ = setenv(pair[1], text.ptr, 1);
    }
}

fn onRefresh(frame_ns: i64, _: ?*anyopaque) callconv(.c) void {
    shared.cb_ns.store(loop.monotonicNs(), .release);
    shared.cb_cpu.store(shared.cpu.read(), .release);
    change("refreshed", @as(u64, @intCast(@max(frame_ns, 0))));
}

fn onRate(period_ns: i64, _: ?*anyopaque) callconv(.c) void {
    if (period_ns <= 0) return;
    const period: u64 = @intCast(period_ns);
    const s = hold();
    s.bound_ms = units.FrameGate.bound((std.time.ns_per_s + period / 2) / period);
    s.period_ns = period;
    unhold(s);
}

fn onResume(_: *Activity) callconv(.c) void {
    change("resumed", true);
    if (hinge) |known| _ = ASensorEventQueue_enableSensor(known.queue, known.sensor);
}

fn onPause(_: *Activity) callconv(.c) void {
    change("resumed", false);
    if (hinge) |known| _ = ASensorEventQueue_disableSensor(known.queue, known.sensor);
}

fn onHinge(_: c_int, _: c_int, _: ?*anyopaque) callconv(.c) c_int {
    const known = hinge orelse return 0;
    var events: [8]SensorEvent = undefined;
    var angle: ?f32 = null;
    while (true) {
        const count = ASensorEventQueue_getEvents(known.queue, &events, events.len);
        if (count <= 0) break;
        angle = events[@intCast(count - 1)].data[0];
    }
    if (angle != null) change("hinge", angle);
    return 1;
}

fn onFocus(_: *Activity, focused: i32) callconv(.c) void {
    change("focused", focused != 0);
}

fn onWindowCreated(_: *Activity, window: *NativeWindow) callconv(.c) void {
    const s = hold();
    s.state.window = window;
    s.state.serial +%= 1;
    const waker = s.wake;
    unhold(s);
    signal(waker);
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
    const waker = s.wake;
    const ack = s.ack;
    unhold(s);
    signal(waker);
    if (wait) if (ack) |known| waitFor(known, ack_wait_ms);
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
    const ack = s.ack;
    unhold(s);
    if (wait) {
        push(.close);
        poke();
        if (ack) |known| waitFor(known, ack_wait_ms);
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
        shared.in_ns.store(loop.monotonicNs(), .release);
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
    const at_ns: u64 = @intCast(@max(AMotionEvent_getEventTime(event), 0));
    push(.{ .touch = .{ .id = id, .phase = phase, .x = x, .y = y, .at_ns = at_ns } });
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

pub const Value = extern union { i: i32, j: i64, f: f32, l: ?*anyopaque };
const Find = *const fn (Env, [*:0]const u8) callconv(.c) ?*anyopaque;
pub const Method = *const fn (
    Env,
    *anyopaque,
    [*:0]const u8,
    [*:0]const u8,
) callconv(.c) ?*anyopaque;
pub const Make = *const fn (Env, *anyopaque, *anyopaque, [*]const Value) callconv(.c) ?*anyopaque;
const CallInt = *const fn (Env, *anyopaque, *anyopaque, [*]const Value) callconv(.c) i32;
const Drop = *const fn (Env, ?*anyopaque) callconv(.c) void;
pub const Check = *const fn (Env) callconv(.c) u8;
pub const Clear = *const fn (Env) callconv(.c) void;

pub fn jni(env: Env, comptime index: usize, comptime F: type) F {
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

pub const Object = *const fn (Env, ?*anyopaque) callconv(.c) ?*anyopaque;
pub const CallVoid = *const fn (Env, ?*anyopaque, ?*anyopaque, [*]const Value) callconv(.c) void;
pub const Length = *const fn (Env, ?*anyopaque) callconv(.c) i32;
const Region = *const fn (Env, ?*anyopaque, i32, i32, [*]u16) callconv(.c) void;
pub const NewString = *const fn (Env, [*]const u16, i32) callconv(.c) ?*anyopaque;
const SetObject = *const fn (Env, *anyopaque, *anyopaque, ?*anyopaque) callconv(.c) void;
const SetInt = *const fn (Env, *anyopaque, *anyopaque, i32) callconv(.c) void;
pub const Register = *const fn (Env, ?*anyopaque, [*]const Native, i32) callconv(.c) i32;
pub const Native = extern struct {
    name: [*:0]const u8,
    signature: [*:0]const u8,
    function: *const anyopaque,
};
pub const Vm = *const *const [8]?*const anyopaque;
pub const Attach = *const fn (Vm, *?Env, ?*anyopaque) callconv(.c) c_int;
pub const Detach = *const fn (Vm) callconv(.c) c_int;
const Current = *const fn (Vm, *?Env, i32) callconv(.c) c_int;
pub const Bytes = *const fn (Env, ?*anyopaque, i32, i32, [*]u8) callconv(.c) void;
const jni_version = 0x00010006;

const natives = [_]Native{
    .{ .name = "edit", .signature = "(ILjava/lang/String;II)V", .function = @ptrCast(&onEdit) },
    .{ .name = "pull", .signature = "()V", .function = @ptrCast(&onPull) },
    .{ .name = "keyboard", .signature = "(I)V", .function = @ptrCast(&onKeyboard) },
    .{ .name = "back", .signature = "()V", .function = @ptrCast(&onBack) },
    .{ .name = "density", .signature = "(I)V", .function = @ptrCast(&onDensity) },
    .{ .name = "fastest", .signature = "(F)V", .function = @ptrCast(&onFastest) },
    .{ .name = "power", .signature = "(IZ)V", .function = @ptrCast(&onPower) },
    .{ .name = "picked", .signature = "([B)V", .function = @ptrCast(&onPicked) },
    .{ .name = "refused", .signature = "(Z)V", .function = @ptrCast(&onRefused) },
};

pub fn invoke(vm: Vm, comptime index: usize, comptime F: type) F {
    return @ptrCast(@alignCast(vm.*[index].?));
}

fn register(activity: *Activity) void {
    const env = activity.env orelse return;
    defer if (jni(env, 228, Check)(env) != 0) jni(env, 17, Clear)(env);
    const class = jni(env, 31, Object)(env, activity.clazz) orelse return;
    defer jni(env, 23, Drop)(env, class);
    _ = jni(env, 215, Register)(env, class, &natives, natives.len);
    media.adopt(env, activity, class);
}

fn onEdit(
    env: Env,
    _: ?*anyopaque,
    kind: i32,
    text: ?*anyopaque,
    a: i32,
    b: i32,
) callconv(.c) void {
    const gpa = std.heap.c_allocator;
    const around = [2]u32{ @intCast(@max(a, 0)), @intCast(@max(b, 0)) };
    const action: ime.Edit = switch (kind) {
        0 => .compose,
        1 => .commit,
        2 => .finish,
        3 => .{ .delete = around },
        else => .{ .region = around },
    };
    const length = if (text) |t| jni(env, 164, Length)(env, t) else 0;
    const s = hold();
    const field = &s.field;
    field.incoming.resize(gpa, @intCast(@max(length, 0))) catch {
        unhold(s);
        return;
    };
    if (length > 0) jni(env, 220, Region)(env, text, 0, length, field.incoming.items.ptr);
    field.apply(gpa, action) catch {};
    unhold(s);
    poke();
}

fn onBack(_: Env, _: ?*anyopaque) callconv(.c) void {
    for ([_]bool{ true, false }) |pressed| push(.{ .key = .{
        .sym = input.keySymbol(key_back),
        .code = key_back,
        .down = pressed,
        .repeated = false,
        .meta = 0,
    } });
    poke();
}

fn onPicked(env: Env, _: ?*anyopaque, paths: ?*anyopaque) callconv(.c) void {
    const length = jni(env, 171, Length)(env, paths);
    const text = std.heap.c_allocator.alloc(u8, @intCast(length)) catch return;
    jni(env, 200, Bytes)(env, paths, 0, length, text.ptr);
    if (!shared.notes.push(.{ .picked = text })) std.heap.c_allocator.free(text);
    poke();
}

fn onRefused(_: Env, _: ?*anyopaque, link: u8) callconv(.c) void {
    push(.{ .refused = if (link != 0) .link else .file });
    poke();
}

fn onPull(env: Env, this: ?*anyopaque) callconv(.c) void {
    const object = this orelse return;
    const class = jni(env, 31, Object)(env, object) orelse return;
    defer jni(env, 23, Drop)(env, class);
    const s = hold();
    defer unhold(s);
    const field = &s.field;
    const parts = field.parts();
    setText(env, object, class, "before", field, parts.before);
    setText(env, object, class, "selected", field, parts.selected);
    setText(env, object, class, "after", field, parts.after);
    setUnits(env, object, class, "composing", field.composing.items);
    setInt(env, object, class, "type", ime.inputType(field.kind));
    setInt(env, object, class, "action", ime.imeAction(field.kind));
    setInt(env, object, class, "shown", @intFromBool(field.active));
}

fn onKeyboard(_: Env, _: ?*anyopaque, bottom: i32) callconv(.c) void {
    change("ime", bottom);
}

fn onDensity(_: Env, _: ?*anyopaque, dpi: i32) callconv(.c) void {
    change("density", dpi);
}

fn onFastest(_: Env, _: ?*anyopaque, hz: f32) callconv(.c) void {
    change("fastest", hz);
}

fn onPower(_: Env, _: ?*anyopaque, which: i32, on: u8) callconv(.c) void {
    api.power.tell(@fromBackingInt(@intCast(which)), on != 0);
}

fn setText(
    env: Env,
    object: *anyopaque,
    class: *anyopaque,
    name: [*:0]const u8,
    field: *ime.Field,
    text: []const u8,
) void {
    field.view.clearRetainingCapacity();
    std.unicode.utf8ToUtf16LeArrayList(std.heap.c_allocator, &field.view, text) catch return;
    setUnits(env, object, class, name, field.view.items);
}

fn setUnits(
    env: Env,
    object: *anyopaque,
    class: *anyopaque,
    name: [*:0]const u8,
    text: []const u16,
) void {
    const id = jni(env, 94, Method)(env, class, name, "Ljava/lang/String;") orelse return;
    const string = jni(env, 163, NewString)(env, text.ptr, @intCast(text.len)) orelse return;
    defer jni(env, 23, Drop)(env, string);
    jni(env, 104, SetObject)(env, object, id, string);
}

fn setInt(env: Env, object: *anyopaque, class: *anyopaque, name: [*:0]const u8, value: i32) void {
    const id = jni(env, 94, Method)(env, class, name, "I") orelse return;
    jni(env, 109, SetInt)(env, object, id, value);
}

fn routeOutput() void {
    if (output.started) return;
    var ends: [4]linux.fd_t = @splat(-1);
    defer for (ends) |fd| {
        if (fd >= 0) _ = linux.close(fd);
    };
    if (linux.errno(linux.pipe2(ends[0..2], .{ .CLOEXEC = true })) != .SUCCESS) return;
    if (linux.errno(linux.pipe2(ends[2..4], .{ .CLOEXEC = true })) != .SUCCESS) return;
    output.streams[0].fd = ends[0];
    output.streams[1].fd = ends[2];
    const thread = std.Thread.spawn(.{ .stack_size = 64 * 1024 }, pump, .{}) catch {
        for (&output.streams) |*stream| stream.fd = -1;
        return;
    };
    thread.detach();
    for ([_]usize{ 1, 3 }, 1..) |end, target| {
        _ = linux.dup3(ends[end], @intCast(target), 0);
    }
    ends[0] = -1;
    ends[2] = -1;
    output.started = true;
}

fn pump() void {
    var next = drain(false);
    while (next[0].fd >= 0 or next[1].fd >= 0) {
        _ = linux.poll(&next, next.len, -1);
        next = drain(false);
    }
}

fn drain(cut: bool) [2]linux.pollfd {
    while (!output.lock.tryLock()) std.atomic.spinLoopHint();
    defer output.lock.unlock();
    var next: [2]linux.pollfd = undefined;
    for (&output.streams, &next) |*stream, *watch| {
        while (stream.fd >= 0 and readable(stream.fd)) take(stream);
        if (cut and stream.len > 0) emit(stream);
        watch.* = .{ .fd = stream.fd, .events = linux.POLL.IN, .revents = 0 };
    }
    return next;
}

fn readable(fd: linux.fd_t) bool {
    var probe = [1]linux.pollfd{.{ .fd = fd, .events = linux.POLL.IN, .revents = 0 }};
    return linux.poll(&probe, 1, 0) == 1;
}

fn take(stream: *Stream) void {
    var chunk: [512]u8 = undefined;
    const got = linux.read(stream.fd, &chunk, chunk.len);
    const failed = linux.errno(got);
    if (failed == .INTR or failed == .AGAIN) return;
    if (failed != .SUCCESS or got == 0) {
        if (stream.len > 0) emit(stream);
        _ = linux.close(stream.fd);
        stream.fd = -1;
        return;
    }
    for (chunk[0..got]) |byte| {
        if (byte != '\n') {
            stream.line[stream.len] = byte;
            stream.len += 1;
        }
        if (byte == '\n' or stream.len == line_limit) emit(stream);
    }
}

fn emit(stream: *Stream) void {
    stream.line[stream.len] = 0;
    _ = __android_log_write(stream.priority, log_tag, stream.line[0..stream.len :0].ptr);
    stream.len = 0;
}

fn runMain() void {
    routeOutput();
    const result = start();
    _ = drain(true);
    var buffer: [128]u8 = undefined;
    const ok = if (result) |code| code == 0 else |_| false;
    const line = if (result) |code|
        std.fmt.bufPrintSentinel(&buffer, "main returned {d}", .{code}, 0)
    else |err|
        std.fmt.bufPrintSentinel(&buffer, "main failed: {t}", .{err}, 0);
    const text: [:0]const u8 = line catch "main ended";
    _ = __android_log_write(if (ok) log_info else log_warn, log_tag, text.ptr);
    const s = hold();
    s.running = false;
    if (s.activity) |activity| ANativeActivity_finish(activity);
    unhold(s);
}

fn start() anyerror!u8 {
    const root = @import("root");
    const gpa = std.heap.c_allocator;
    const environ: std.process.Environ = .{ .block = .empty };
    var threaded: std.Io.Threaded = .init(gpa, .{ .environ = environ });
    defer threaded.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var environ_map = try environ.createMap(gpa);
    defer environ_map.deinit();
    const preopens = try std.process.Preopens.init(arena.allocator());
    return exitCode(root.main(.{
        .minimal = .{ .args = .{ .vector = &.{} }, .environ = environ },
        .arena = &arena,
        .gpa = gpa,
        .io = threaded.io(),
        .environ_map = &environ_map,
        .preopens = preopens,
    }));
}

fn exitCode(result: anytype) anyerror!u8 {
    return switch (@typeInfo(@TypeOf(result))) {
        .int => result,
        .void => 0,
        .error_union => exitCode(try result),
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
    if (hinge == null) watch: {
        const sensors = ASensorManager_getInstanceForPackage("") orelse break :watch;
        const sensor = ASensorManager_getDefaultSensor(sensors, sensor_hinge) orelse break :watch;
        const looper = ALooper_forThread();
        const queue = ASensorManager_createEventQueue(sensors, looper, 2, &onHinge, null);
        hinge = .{ .queue = queue orelse break :watch, .sensor = sensor };
    }
    const choreographer = AChoreographer_getInstance();
    if (choreographer) |known| AChoreographer_registerRefreshRateCallback(known, &onRate, null);
    const s = hold();
    s.activity = activity;
    if (s.wake == null) s.wake = loop.Waker.create(std.heap.c_allocator) catch null;
    if (s.ack == null) s.ack = loop.Waker.create(std.heap.c_allocator) catch null;
    s.choreographer = choreographer;
    const spawn = !s.running and s.wake != null and s.ack != null;
    if (spawn) s.running = true;
    unhold(s);
    register(activity);
    readConfig(activity);
    if (!spawn) return;
    adoptProperties();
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
