// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const builtin = @import("builtin");
const loop = @import("loop");
const types = @import("types.zig");
const tokens = @import("tokens.zig");
const trace_lines = @import("trace_lines.zig");
const units = @import("units.zig");
const zui = @import("zui");
const features = @import("features.zig");
const window = @import("window/window.zig");
const dialog_module = @import("window/dialog.zig");
const paint = @import("paint/paint.zig");
const text_module = @import("text/text.zig");
const fonts = @import("text/fonts.zig");
const layout_module = @import("layout/layout.zig");
const controls = @import("layout/controls.zig");
const interact_module = @import("interact/interact.zig");
const pointer = @import("interact/pointer.zig");
const overlays = @import("overlays.zig");

const Allocator = std.mem.Allocator;
const log = std.log.scoped(.app);

pub const arena_keep: std.heap.ArenaAllocator.ResetMode = .{ .retain_with_limit = 16 * 1024 };
const scratch_keep: std.heap.ArenaAllocator.ResetMode = .{ .retain_with_limit = 512 * 1024 };
const paint_keep: std.heap.ArenaAllocator.ResetMode = .{ .retain_with_limit = 224 * 1024 };
pub const release_ms = 30;
const ahead_ms = 2;
const aside_ns = 250 * std.time.ns_per_ms;
pub const blank_frame_ms = 4;
const retry_ns = 500 * std.time.ns_per_us;
pub const quiet_ns = 2 * std.time.ns_per_s;
pub const look_ns = 3 * std.time.ns_per_ms;
pub const never = std.math.maxInt(u64);
const fault_step = 256;
const widest: f32 = 16384;

pub const Error = loop.AddTimerError || loop.WatchError || loop.InitError || window.Error;

pub const CloseReason = enum { requested, failed };

pub const Style = struct {
    theme: tokens.Theme = tokens.dark_theme,
    look: tokens.Look = tokens.look.dark,
};

pub const MotionSetting = struct {
    reduced: bool = false,
    frame_rate: ?u32 = null,
};

pub const BackdropSetting = struct {
    translucent: bool = false,
    alpha: f32 = 1,
};

pub const Display = struct {
    motion: ?MotionSetting = null,
    font_family: ?[]const u8 = null,
    zoom: ?f32 = null,
    blur_scale: ?f32 = null,
    backdrop: ?BackdropSetting = null,
};

pub const Options = struct {
    window: window.Options,
    decoder: ?*paint.decoder.Queue = null,
    trace: bool = false,
    zoom: f32 = 1,
    fit_content: bool = false,
    pipeline_cache_dir: []const u8 = "",
};

pub const DialogTarget = struct {
    scene: u32,
    node: []u8,
};

pub const Host = struct {
    context: *anyopaque,
    compose: *const fn (
        *anyopaque,
        Allocator,
        units.Rect,
        u64,
        *std.ArrayList(interact_module.Scene),
    ) Allocator.Error!void,
    style: *const fn (*anyopaque) ?Style,
    close: *const fn (*anyopaque, CloseReason) void,
    ready: ?*const fn (*anyopaque) void = null,
    resized: ?*const fn (*anyopaque, window.Size) void = null,
    outcome: ?*const fn (
        *anyopaque,
        u32,
        *const types.Node,
        interact_module.Outcome,
    ) void = null,
    edit: ?*const fn (*anyopaque, u32, []const u8, types.Input) void = null,
    key: ?*const fn (*anyopaque, Allocator, window.Key) bool = null,
    timed: ?*const fn (*anyopaque, i64) ?i64 = null,
    first_drawn: ?*const fn (*anyopaque) void = null,
    rest: ?*const fn (*anyopaque) void = null,
    lifecycle: ?*const fn (*anyopaque, window.Lifecycle) void = null,
    refused: ?*const fn (window.Refusal) void = null,
};

pub fn wallMs() i64 {
    if (builtin.os.tag == .windows) {
        const epoch = std.time.epoch.windows * (std.time.ns_per_s / 100);
        const ticks = std.os.windows.ntdll.RtlGetSystemTimePrecise() + epoch;
        return @intCast((@as(u64, @intCast(ticks)) * 100) / std.time.ns_per_ms);
    }
    var stamp: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.REALTIME, &stamp);
    return @as(i64, @intCast(stamp.sec)) * std.time.ms_per_s +
        @divTrunc(@as(i64, @intCast(stamp.nsec)), std.time.ns_per_ms);
}

pub fn readySwapchain(canvas: *zui.Canvas) void {
    const target = canvas.target;
    target.stale = true;
    if (comptime builtin.os.tag != .linux or builtin.abi.isAndroid()) return;
    target.settle();
    target.current = null;
    if (target.begin()) |_| {} else |err| log.warn("no swapchain in advance: {t}", .{err});
    target.settle();
    _ = target.trim(0);
}

pub fn rehearse(inter: *interact_module.Interact) void {
    const painter = inter.painter;
    const target = painter.canvas.target;
    if (target.current == null) readySwapchain(painter.canvas);
    target.whole = true;
    _ = inter.paint();
    inter.win.presented(painter.shown.drawn);
    target.settle();
    if (target.begin()) |_| {} else |err| log.warn("no image in advance: {t}", .{err});
    target.settle();
    _ = target.trim(0);
    painter.scene.begin();
    painter.scene.end();
}

pub fn resizePainter(painter: *paint.Painter, size: window.Size) void {
    painter.resize(size);
    const target = painter.canvas.target;
    if (target.stale) target.current = null;
}

pub const Driver = struct {
    gpa: Allocator,
    events: loop.EventLoop,
    host: Host,
    window: *window.Window = undefined,
    painter: *paint.Painter = undefined,
    text: *text_module.Text = undefined,
    layout: *layout_module.Layout = undefined,
    interact: *interact_module.Interact = undefined,
    pacer: units.FramePacer = .{},
    wake: *loop.Waker = undefined,
    wake_watcher: loop.Watcher = .{},
    decoder: ?*paint.decoder.Queue = null,
    decode_late: bool = false,
    uploading: usize = 0,
    frame_arena: std.heap.ArenaAllocator,
    event_arena: std.heap.ArenaAllocator,
    overlay_arena: std.heap.ArenaAllocator,
    tips: overlays.Tips = .{},
    overlay: ?overlays.Overlay = null,
    tip_tracker: overlays.TipTracker = .{},
    tipped: bool = false,
    dialog: ?dialog_module.Dialog = null,
    dialog_target: ?DialogTarget = null,
    change_timer: loop.Timer = undefined,
    rest_timer: loop.Timer = undefined,
    rest_ns: u64 = 0,
    wide_ns: u64 = never,
    widened: bool = false,
    aside: bool = false,
    tap_ns: u64 = never,
    trail: trace_lines.Trail = .{},
    insets: [4]f32 = @splat(0),
    keyboard: units.Rect = .{},
    due_ns: u64 = never,
    next_ns: u64 = 0,
    fed_ns: u64 = never,
    sent: [3]u64 = @splat(0),
    ends: [2]u64 = @splat(0),
    idle: [2]u64 = @splat(0),
    moves: interact_module.Moves = .{},
    images: interact_module.Images = .{},
    faults: u64 = 0,
    refitting: bool = false,
    rest_step: u8 = 0,
    rested: bool = false,
    release_timer: ?loop.Timer = null,
    ready: bool = false,
    hidden: bool = false,
    detached: bool = false,
    stale: bool = true,
    drawn: bool = false,
    reported: bool = false,
    show: [3]u64 = @splat(0),
    trace: bool = false,
    closing: bool = false,
    blur_offered: bool = false,
    zoom: f32 = 1,
    fit_content: bool = false,

    pub fn open(
        d: *Driver,
        gpa: Allocator,
        events: loop.EventLoop,
        options: Options,
        host: Host,
    ) Error!void {
        const back = if (builtin.is_test) gpa else units.pages;
        d.* = .{
            .gpa = gpa,
            .events = events,
            .host = host,
            .decoder = options.decoder,
            .trace = options.trace,
            .zoom = options.zoom,
            .fit_content = options.fit_content,
            .frame_arena = .init(back),
            .event_arena = .init(back),
            .overlay_arena = .init(back),
            .dialog = dialog_module.Dialog.init(gpa, events),
        };
        errdefer {
            if (d.dialog) |*dlg| dlg.deinit();
            d.frame_arena.deinit();
            d.event_arena.deinit();
            d.overlay_arena.deinit();
        }
        if (options.trace) units.meter.on = true;
        if (options.trace) units.meter.walled = true;
        if (options.trace) zui.HostHeap.count_vulkan = true;
        if (options.pipeline_cache_dir.len != 0) {
            zui.pipeline_cache.directory = options.pipeline_cache_dir;
        }
        d.change_timer = try events.addTimer(.init(d, timed));
        errdefer events.removeTimer(d.change_timer);
        d.rest_timer = try events.addTimer(.init(d, rest));
        errdefer events.removeTimer(d.rest_timer);
        d.release_timer = try events.addTimer(.init(d, releasePages));
        errdefer events.removeTimer(d.release_timer.?);
        d.wake = try loop.Waker.create(gpa);
        errdefer d.wake.release();
        const sink: window.Sink = .{ .context = d, .event = onEventCb };
        var shown = options.window;
        shown.trace = options.trace;
        d.window = try window.Window.open(gpa, events, shown, sink);
        errdefer d.window.close();
        const cpu = units.clock(.THREAD_CPUTIME_ID);
        if (window.phone) d.show = .{ units.clock(.MONOTONIC), cpu, units.faults(.thread) };
        try events.watch(&d.wake_watcher, d.wake.fd, .read, .init(d, decodeStep));
    }

    pub fn close(d: *Driver) void {
        d.closing = true;
        if (d.ready) {
            d.interact.close();
            d.layout.close();
            d.text.close();
            d.painter.close();
            d.ready = false;
        }
        if (d.dialog) |*dlg| dlg.deinit();
        if (d.dialog_target) |target| {
            d.gpa.free(target.node);
            d.dialog_target = null;
        }
        d.window.close();
        d.events.removeTimer(d.change_timer);
        d.events.removeTimer(d.rest_timer);
        if (d.release_timer) |t| d.events.removeTimer(t);
        d.events.unwatch(&d.wake_watcher);
        const wref = loop.WakerRef.from(d.wake);
        d.wake.release();
        if (d.decoder) |q| {
            q.tell(&d.uploading, 0);
            inline for (.{ &q.items, &q.done }) |list| {
                while (q.take(list, wref)) |ask| q.free(ask);
            }
        }
        d.frame_arena.deinit();
        d.event_arena.deinit();
        d.overlay_arena.deinit();
    }

    pub fn requestFrame(d: *Driver) void {
        if (d.ready and !d.detached) {
            const i = d.interact;
            if (i.passing and !d.stale) i.waited_ns = units.clock(.MONOTONIC) -| i.input_ns;
            d.stale = true;
            d.moves.marks[1] = units.clock(.MONOTONIC);
            if (d.hidden) return d.armRelease(ahead_ms);
            const tapped = i.scenes.len != 0 and d.tap_ns == i.input_ns and
                units.clock(.MONOTONIC) < i.input_ns +| d.layout.lead_ns;
            const lacked = i.lack_ns != 0 and d.fed_ns != i.input_ns;
            if (i.waiting or tapped or lacked) d.window.draw_now = true;
            d.window.requestFrame(0);
            d.armRelease(release_ms);
        }
    }

    fn swapSurface(d: *Driver, given: ?window.Surface) void {
        const surface = given orelse {
            if (!d.detached) d.painter.canvas.detach();
            d.detached = true;
            return;
        };
        if (!d.detached) return;
        const target: zui.Surface = .{ .display = surface.connection, .window = surface.window };
        d.painter.canvas.attach(target) catch |err| {
            log.err("attach failed: {s}", .{@errorName(err)});
            return d.host.close(d.host.context, .failed);
        };
        d.detached = false;
        d.requestFrame();
    }

    fn releaseGpu(d: *Driver) void {
        const canvas = d.painter.canvas;
        const held = canvas.memory();
        canvas.target.settle();
        canvas.atlas.pictureTrim(0);
        canvas.trim() catch |err| log.warn("GPU memory stays: {t}", .{err});
        log.info("GPU memory released: {any}, then {any}", .{ held, canvas.memory() });
    }

    pub fn shapeAhead(d: *Driver, list: []const types.Node) void {
        if (d.interact.nearsNext()) return;
        const composing = d.interact.scenes.len == 0;
        if (!composing) {
            d.layout.prepare(list);
            for (list) |*n| d.interact.wanted(0, n);
        }
        d.text.foreseen = if (composing) null else d.text.turn;
        for (list) |*n| {
            if (composing and d.text.shaped >= text_module.Text.shaped_most) return;
            if (n.widget == .window_list) for (n.widget.window_list.columns) |col| {
                _ = d.text.measure(col.label, std.math.inf(f32), &controls.headStyle(n));
            };
            const typed = switch (n.widget) {
                .text_input => |w| if (w.secret) "" else w.value,
                else => "",
            };
            if (typed.len == 0 and !controls.labelled(n)) continue;
            const words = if (typed.len != 0) typed else n.label;
            _ = d.text.measure(words, std.math.inf(f32), &controls.textStyle(n));
        }
    }

    pub fn lensAhead(d: *Driver, label: []const u8) void {
        if (d.overlay != null) return;
        const theme = d.hostTheme() orelse return;
        const lens = overlays.tooltip(&d.tips, &theme, label, .{ 0, 0 }, .lens);
        d.text.foreseen = d.text.turn;
        _ = d.text.measure(label, std.math.inf(f32), &controls.textStyle(&lens.list[1]));
    }

    pub fn closeOverlay(d: *Driver) void {
        const o = d.overlay orelse return;
        d.overlay = null;
        d.tipped = d.tipped or o.boxes.len != 0;
        d.window.requestFrame(0);
    }

    pub fn hideWindow(d: *Driver) bool {
        if (d.ready) d.interact.close_asked = false;
        if (d.hidden) return false;
        d.hidden = true;
        d.drawn = false;
        d.reported = false;
        d.purgeDecode(&[_]interact_module.Scene{});
        if (d.ready) d.events.arm(d.rest_timer, features.active.rest_ms);
        d.armRelease(ahead_ms);
        d.window.hide();
        if (d.ready) readySwapchain(d.painter.canvas);
        log.info("window hidden at {d} ns", .{units.clock(.MONOTONIC)});
        return true;
    }

    pub fn showWindow(d: *Driver) void {
        if (!d.hidden) return;
        d.hidden = false;
        d.drawn = false;
        d.reported = false;
        const cpu = units.clock(.THREAD_CPUTIME_ID);
        d.show = .{ units.clock(.MONOTONIC), cpu, units.faults(.thread) };
        if (d.ready) d.painter.canvas.target.fresh = true;
        d.window.show();
        if (d.decoder != null) d.wake.wake();
        d.window.requestFrame(0);
    }

    pub fn fitWindow(d: *Driver, root: interact_module.Scene, ns: u64) bool {
        const area, const zoom = .{ d.painter.area, d.painter.zoom };
        const size = wantedSize(d.layout, d.frame_arena.allocator(), root, area, ns);
        const w, const h = .{ @ceil(size.w * zoom - 0.001), @ceil(size.h * zoom - 0.001) };
        d.window.resize(@intFromFloat(w), @intFromFloat(h));
        return !std.meta.eql(area, d.painter.area);
    }

    pub fn applyDisplay(d: *Driver, display: Display) bool {
        if (display.blur_scale) |sheen| if (sheen != d.painter.blur_scale) {
            d.painter.blur_scale = sheen;
            d.requestFrame();
        };
        if (display.motion) |pace| {
            if (pace.reduced != d.layout.reduced) d.requestFrame();
            d.layout.reduced = pace.reduced;
            d.painter.still = pace.reduced;
            d.pacer.setRate(pace.frame_rate);
        }
        var fonts_changed = false;
        if (display.font_family) |family| {
            fonts_changed = d.text.setFonts(family) catch |err| kept: {
                log.warn("fonts update deferred: {s}", .{@errorName(err)});
                break :kept false;
            };
        }
        if (display.zoom) |zoom| {
            d.zoom = zoom;
            if (d.ready and d.interact.down) {
                _ = d.interact.heldDown(zoom, d.interact.input_ns +| std.time.ns_per_ms);
            } else if (d.ready and zoom != d.painter.zoom) {
                for (&d.interact.point) |*at| at.* *= d.painter.zoom / zoom;
                d.painter.zoom = zoom;
                d.onEvent(.{ .resize = d.window.size() });
            }
        }
        if (display.backdrop) |shown| {
            const asked = shown.translucent and shown.alpha < 1 and d.painter.shown.clear;
            d.blur_offered = d.window.blurBehind(asked);
            const alpha: f32 = if (asked) shown.alpha else 1;
            if (alpha != d.painter.backdrop) {
                d.painter.backdrop = alpha;
                d.requestFrame();
            }
        }
        return fonts_changed;
    }

    pub fn purgeDecode(d: *Driver, next: anytype) void {
        if (!d.ready) return;
        const q = d.decoder orelse return;
        const wref = loop.WakerRef.from(d.wake);
        for (next) |part| d.interact.keepAsks(part.list);
        while (q.drop(wref, d.hidden) orelse
            if (d.hidden) q.take(&q.done, wref) else null) |ask|
        {
            d.interact.forget(ask.url);
            d.interact.arrival = d.interact.arrival or d.hidden;
            q.free(ask);
        }
        if (!d.hidden) return;
        q.tell(&d.uploading, 0);
        if (q.data) |data| data.wake();
    }

    fn uploadsFull(d: *Driver, q: *paint.decoder.Queue) bool {
        const uploads = d.painter.canvas.atlas.textures.uploads.items;
        var held: [2]usize = @splat(0);
        for (uploads) |u| held = .{ held[0] + @intFromBool(!u.immediate), held[1] + u.bytes.len };
        q.tell(&d.uploading, held[1]);
        return q.isFull(held[0], held[1]) or d.painter.spent(q.nextBytes(.from(d.wake)));
    }

    pub fn openOptions(
        d: *Driver,
        scene: u32,
        list: []const types.Node,
        boxes: []const layout_module.Box,
        node: *const types.Node,
        opts: []const types.ChoiceOption,
        selected: ?[]const u8,
    ) void {
        const now = units.clock(.MONOTONIC);
        const r = overlays.anchorRect(d.layout, scene, list, boxes, node, now) orelse return;
        const a = d.overlay_arena.allocator();
        const theme = d.hostTheme() orelse tokens.dark_theme;
        const scr = d.layout.screen;
        const table = d.layout.table;
        const made = if (d.layout.touch.popups == .sheet)
            overlays.sheetOptions(a, &theme, table, node, scene, opts, selected)
        else
            overlays.options(a, &theme, table, node, scene, r, scr, opts, selected);
        d.overlay = made catch null;
        d.tipped = true;
        d.window.requestFrame(0);
    }

    pub fn choose(
        d: *Driver,
        scene: u32,
        node: *const types.Node,
        mode: types.FilePickerMode,
        save: ?types.FilePickerSave,
    ) void {
        const copy = d.gpa.dupe(u8, node.id) catch return;
        if (d.dialog_target) |old| d.gpa.free(old.node);
        d.dialog_target = .{ .scene = scene, .node = copy };
        if (d.dialog == null) d.dialog = dialog_module.Dialog.init(d.gpa, d.events);
        d.dialog.?.open(
            d.window,
            .{ .mode = mode, .save = save },
            .{ .context = d, .done = onChosen },
        );
    }

    fn slim(d: *Driver, all: bool) void {
        _ = d.layout.scratch.reset(if (all) arena_keep else scratch_keep);
        _ = d.painter.arena.reset(if (all) arena_keep else paint_keep);
    }

    pub fn rest(d: *Driver) void {
        if (d.interact.input_ns > d.rest_ns or d.interact.down) {
            d.rest_ns, d.rest_step, d.rested = .{ d.interact.input_ns, 0, false };
            if (d.decoder) |q| q.tell(&d.uploading, d.uploading);
            return d.events.arm(d.rest_timer, features.active.rest_ms);
        }
        const resumed = d.refitting and d.rest_step == 0;
        d.rest_step += 1;
        const from_ns = units.clock(.MONOTONIC);
        const calm_ns = from_ns -| d.interact.input_ns;
        defer d.idle = .{ from_ns, units.clock(.MONOTONIC) };
        const faulted = if (d.trace) units.faults(.thread) else 0;
        switch (d.rest_step) {
            1 => {
                d.moves.tell();
                _ = d.event_arena.reset(arena_keep);
                d.slim(d.hidden or d.detached or calm_ns >= quiet_ns);
                d.layout.rest();
                d.painter.pictureTrim();
                d.refitting = !d.detached and d.painter.canvas.rest();
            },
            2 => {
                d.warmGlass();
                for (&d.painter.canvas.scenes) |*s| {
                    paint.Painter.fitScene(s, calm_ns >= quiet_ns) catch |err|
                        log.warn("the scene lists keep their size: {s}", .{@errorName(err)});
                }
            },
            3 => {
                if (d.text.fonts.wanted_n != 0) d.requestFrame();
                d.interact.texts.trim(d.hidden);
            },
            else => {
                d.rested = true;
                if (d.host.rest) |f| f(d.host.context);
                if (d.release_timer) |t| if (!d.hidden and !d.widened) d.events.disarm(t);
                d.storePipelines();
            },
        }
        if (d.trace) std.debug.print("rest\tstep={d}\tus={d}\tminflt={d}\n", .{
            d.rest_step,
            (units.clock(.MONOTONIC) -| from_ns) / std.time.ns_per_us,
            units.faults(.thread) -| faulted,
        });
        if (resumed or d.rest_step == 4) d.rest_step = 0;
        if (d.rest_step != 0) return d.events.arm(d.rest_timer, release_ms);
        const ms = if (d.refitting) features.active.rest_ms else loop.ceilMs(quiet_ns -| calm_ns);
        if (ms == 0) {
            d.slim(true);
            if (resumed) if (d.host.rest) |f| f(d.host.context);
            d.events.disarm(d.rest_timer);
        } else d.events.arm(d.rest_timer, ms);
        if (d.trace) d.traceMemory(!resumed);
    }

    fn restAgain(d: *Driver, ns: u64, going: bool, again: bool) void {
        const last = d.images.last;
        const light = last == .paint or last == .motion;
        const kept = light or (d.rested and (last == .view or last == .layout));
        const tick = kept and !again and d.interact.input_ns <= d.rest_ns;
        const long = going and (tick or ns -| d.interact.input_ns > quiet_ns);
        const quiet = ns -| d.rest_ns >= quiet_ns;
        if (if (long) !quiet else !(again or d.painter.shown.drawn)) return;
        d.rest_ns, d.refitting, d.rest_step, d.rested = .{ ns, false, 0, false };
        d.events.arm(d.rest_timer, features.active.rest_ms);
    }

    fn storePipelines(d: *Driver) void {
        if (!d.drawn) return;
        const bytes = d.painter.canvas.pipelines.cacheData() orelse return;
        if (d.decoder) |q| if (q.data != null) return q.storePipelines(bytes);
        zui.pipeline_cache.store(bytes);
    }

    fn warmGlass(d: *Driver) void {
        if (comptime !features.active.glass) return;
        if (d.painter.stage.ready or d.interact.down or d.detached) return;
        const style = d.host.style(d.host.context) orelse return;
        if (style.look.material != .liquid) return;
        d.painter.canvas.warmGlass(true) catch |err| {
            return log.warn("the glass look stays flat: {s}", .{@errorName(err)});
        };
        d.painter.stage.ready = true;
        d.requestFrame();
    }

    noinline fn traceMemory(d: *Driver, rested: bool) void {
        const was = units.meter.enter(.trace);
        defer _ = units.meter.enter(was);
        var buffer: [4096]u8 = undefined;
        const w = &std.debug.lockStderr(&buffer).file_writer.interface;
        d.endTrace(w, d.writeMemory(w, rested));
    }

    fn writeMemory(d: *Driver, w: *std.Io.Writer, rested: bool) std.Io.Writer.Error!void {
        const faults = units.faults(.process);
        const minflt = faults -| d.faults;
        if (!try d.painter.writeMemory(w, rested or minflt >= fault_step)) return;
        d.faults = faults;
        try trace_lines.writeOwners(w, .read(minflt), d.owners());
    }

    fn endTrace(d: *Driver, w: *std.Io.Writer, written: std.Io.Writer.Error!void) void {
        const done = if (written) w.flush() else |err| err;
        std.debug.unlockStderr();
        done catch |err| {
            d.trace = false;
            log.warn("the trace stops: {s}", .{@errorName(err)});
        };
    }

    pub fn owners(d: *Driver) trace_lines.Owners {
        const canvas = d.painter.canvas;
        const textures = &canvas.atlas.textures;
        var sum: trace_lines.Owners = .{
            .layouts = d.text.layouts.count(),
            .scene_lists = units.bytesOf(canvas) + units.bytesOf(textures),
            .boxes = units.bytesOf(d.layout) -| d.layout.scratch.queryCapacity() +
                units.bytesOf(&d.interact.rows),
            .glyph_lists = units.bytesOf(&d.text.atlas) + units.bytesOf(&d.text.fonts),
            .vulkan = zui.HostHeap.vulkan.bytes.load(.monotonic),
        };
        sum.freetype, sum.harfbuzz = d.text.fonts.libraryHeap();
        if (@hasField(window.Window, "kb")) sum.xkb = d.window.kb.heap;
        for (d.text.fonts.faces.items) |face| sum.faces += @intFromBool(face.ft != null);
        var shaped = d.text.layouts.valueIterator();
        while (shaped.next()) |held| {
            sum.layout_bytes += @sizeOf(@TypeOf(held.*.*));
            inline for (.{ "glyphs", "clusters", "lines", "slots" }) |name| {
                sum.layout_bytes += std.mem.sliceAsBytes(@field(held.*, name)).len;
            }
        }
        var sources = d.text.shapes.valueIterator();
        while (sources.next()) |held| if (held.*.paragraph) |p| {
            inline for (.{ "glyphs", "clusters", "runs" }) |name| {
                sum.layout_bytes += std.mem.sliceAsBytes(@field(p, name)).len;
            }
        };
        for (&canvas.scenes) |*scene| sum.scene_lists += units.bytesOf(scene);
        var placed = d.layout.scenes.valueIterator();
        while (placed.next()) |scene| {
            sum.boxes += units.bytesOf(scene);
            sum.maps += units.bytesOf(&scene.map) + units.bytesOf(&scene.frames);
            var kept = scene.map.valueIterator();
            while (kept.next()) |e| sum.maps += e.heights.heights.len * 4 + e.heights.bit.len * 8;
        }
        const frames = .{ &d.frame_arena, &d.event_arena, &d.overlay_arena, &d.layout.scratch };
        inline for (frames ++ .{ &d.painter.arena, &d.text.scratch }) |arena| {
            sum.arenas += arena.queryCapacity();
        }
        for (textures.uploads.items) |upload| sum.decoded += upload.bytes.len;
        const q = d.decoder orelse return sum;
        while (!q.lock.tryLock()) std.atomic.spinLoopHint();
        defer q.lock.unlock();
        for (q.done.items) |ask|
            sum.decoded += if (ask.image) |i| (if (i.borrowed) 0 else i.data.len) else 0;
        return sum;
    }

    pub fn releasePages(d: *Driver) void {
        const from_ns = units.clock(.MONOTONIC);
        d.hoverShown(0);
        defer d.idle = .{ from_ns, units.clock(.MONOTONIC) };
        const release_cpu = if (d.trace) units.clock(.THREAD_CPUTIME_ID) else 0;
        const release_flt = if (d.trace) units.faults(.thread) else 0;
        defer if (d.trace) std.debug.print("release\tat={d}\tus={d}\tminflt={d}\n", .{
            units.clock(.MONOTONIC),
            (units.clock(.THREAD_CPUTIME_ID) -| release_cpu) / std.time.ns_per_us,
            units.faults(.thread) -| release_flt,
        });
        if (d.interact.heldDown(d.zoom, never)) return d.armRelease(release_ms);
        const i = d.interact;
        const owed = d.widened;
        const left_ns = i.input_ns +| aside_ns -| from_ns;
        const waits = left_ns > 0 and !owed and !d.hidden and !d.detached;
        d.aside = waits and !i.keyed and !pointer.overView(i);
        if (d.aside) return d.armRelease(loop.ceilMs(left_ns));
        const calm = !owed and !d.stale and !i.stale and !d.layout.stale;
        const again = d.wide_ns != i.input_ns;
        d.widened = !d.hidden and !d.detached and (owed or d.layout.widen(again));
        if (d.widened) {
            if (!owed) d.wide_ns = i.input_ns;
            d.layout.stale = true;
            if (calm) _ = pointer.rowsDue(i, from_ns);
            if (!calm or i.stale or !i.wanting) return i.redraw();
            d.layout.stale = false;
            return d.armRelease(blank_frame_ms);
        }
        if (d.hidden and !d.detached and d.paintAhead(from_ns))
            return d.armRelease(if (d.interact.stale) ahead_ms else release_ms);
        if (d.rest_step != 0) d.events.arm(d.rest_timer, release_ms);
        d.text.fonts.release();
        const rested_ms = (from_ns -| d.rest_ns) / std.time.ns_per_ms;
        const all = d.hidden or from_ns -| i.input_ns >= quiet_ns;
        if (rested_ms >= features.active.rest_ms)
            _ = d.layout.scratch.reset(if (all) arena_keep else scratch_keep);
        if (d.host.rest) |f| f(d.host.context);
    }

    pub fn paintAhead(d: *Driver, ns: u64) bool {
        const style = d.host.style(d.host.context) orelse return false;
        const asked = [2]bool{ d.stale, d.interact.stale or d.tipped };
        d.tipped = false;
        if (asked[0] or asked[1]) {
            const due = !d.arrange(style, ns) or d.layout.due != std.math.inf(f64);
            d.stale = d.stale or due or d.layout.busy;
            d.interact.arrival = true;
        }
        if (d.stale) return ns -| d.interact.input_ns < quiet_ns;
        if (!d.interact.takeArrival()) return false;
        d.painter.answers, d.painter.ahead = .{ false, true };
        defer d.painter.ahead = false;
        _ = d.interact.paint();
        d.interact.arrival = d.interact.arrival or d.interact.texts.atlas.torn;
        d.painter.pictureTrim();
        log.info("hidden page built at {d} ns in {d} us: view {}, layout {}, again {}", .{
            ns,
            (units.clock(.MONOTONIC) -| ns) / std.time.ns_per_us,
            asked[0],
            asked[1],
            d.interact.stale,
        });
        return true;
    }

    fn place(d: *Driver) void {
        const zoom = if (d.zoom > 0) d.zoom else 1;
        d.layout.zoom = zoom;
        for (&d.layout.insets, d.insets) |*to, from| to.* = from / zoom;
        const k = d.keyboard;
        d.layout.keyboard = .{ .x = k.x / zoom, .y = k.y / zoom, .w = k.w / zoom, .h = k.h / zoom };
    }

    pub fn releaseMs(d: *const Driver) u64 {
        const near = d.aside and d.interact.hover_ns == 0 and pointer.overView(d.interact);
        return if (near) blank_frame_ms else release_ms;
    }

    fn armRelease(d: *Driver, ms: u64) void {
        if (d.release_timer) |t| d.events.arm(t, ms);
    }

    fn waken(d: *Driver) u64 {
        if (!d.ready) return never;
        const mono = units.clock(.MONOTONIC);
        d.due_ns = @min(d.due_ns, d.painter.due_ns);
        const idle = !d.interact.arrival and d.painter.fade == null;
        const beat = window.phone and idle and d.painter.due_ns <= mono;
        if (d.painter.due_ns <= mono) d.interact.arrival, d.painter.due_ns = .{ true, never };
        if (d.due_ns == never or d.due_ns > mono) return d.due_ns;
        d.due_ns = never;
        d.window.requestFrame(0);
        const i = d.interact;
        const calm = !d.stale and !i.stale and (beat or !i.arrival) and i.hover_ns == 0;
        if (@hasField(window.Window, "turning"))
            d.window.turning = calm and (beat or d.painter.turns) and !d.painter.moving();
        return never;
    }

    pub fn timed(d: *Driver) void {
        const now = wallMs();
        var next: ?i64 = if (d.host.timed) |f| f(d.host.context, now) else null;
        const woken_ns = d.waken();
        const due = d.tip_tracker.due_ms != 0 and now >= d.tip_tracker.due_ms;
        const theme = if (due) d.hostTheme() else null;
        const changed = if (due) d.tip_tracker.poll(
            &d.tips,
            &d.overlay,
            d.interact,
            d.event_arena.allocator(),
            if (theme) |*th| th else null,
            now,
        ) else false;
        const tip_due = d.tip_tracker.due_ms;
        if (tip_due != 0) next = @min(next orelse tip_due, tip_due);
        d.next_ns = if (next) |at| units.clock(.MONOTONIC) +|
            @as(u64, @intCast(@max(1, at - now))) *| std.time.ns_per_ms else never;
        const at_ns = @min(d.next_ns, woken_ns);
        if (at_ns != never) d.events.armAt(d.change_timer, at_ns);
        d.tipped = d.tipped or changed;
        if (changed) d.window.requestFrame(0);
    }

    pub fn onEvent(d: *Driver, event: window.Event) void {
        const ev_on = d.trace and event != .frame;
        const ev_cpu = if (ev_on) units.clock(.THREAD_CPUTIME_ID) else 0;
        const ev_flt = if (ev_on) units.faults(.thread) else 0;
        defer if (ev_on) std.debug.print("ev\t{s}\tat={d}\tus={d}\tminflt={d}\n", .{
            @tagName(event),
            units.clock(.MONOTONIC),
            (units.clock(.THREAD_CPUTIME_ID) -| ev_cpu) / std.time.ns_per_us,
            units.faults(.thread) -| ev_flt,
        });
        if (d.hidden and event != .frame) log.info("hidden window told {s} at {d} ns", .{
            @tagName(event),
            units.clock(.MONOTONIC),
        });
        switch (event) {
            .frame => |ns| d.frame(ns),
            .resize => |size| {
                if (!d.ready) d.openModules() catch |err| {
                    log.err("open modules failed: {s}", .{@errorName(err)});
                    return d.host.close(d.host.context, .failed);
                };
                const canvas = d.painter.canvas;
                resizePainter(d.painter, size);
                if (d.hidden and canvas.target.stale) readySwapchain(canvas);
                d.interact.event(d.event_arena.allocator(), event);
                d.place();
                if (d.host.resized) |f| f(d.host.context, size);
                d.window.draw_now = true;
                d.requestFrame();
            },
            .close => d.host.close(d.host.context, .requested),
            .disconnected => d.host.close(d.host.context, .failed),
            .token => |token| d.window.activate(if (token.len == 0) null else token),
            .surface => |given| if (d.ready) d.swapSurface(given),
            .lifecycle => |phase| {
                if (phase != .memory_warning) window.power.tell(.hidden, phase == .background);
                if (d.ready) switch (phase) {
                    .background => {
                        log.info("window close, reason background", .{});
                        _ = d.hideWindow();
                        d.releaseGpu();
                        d.rest();
                    },
                    .foreground => {
                        d.showWindow();
                        d.requestFrame();
                    },
                    .memory_warning => {
                        d.releaseGpu();
                        d.rest();
                        d.releasePages();
                    },
                };
                if (d.host.lifecycle) |f| f(d.host.context, phase);
            },
            .picked => |text| {
                var paths: std.ArrayList([]const u8) = .empty;
                dialog_module.parseLines(d.event_arena.allocator(), text, &paths) catch {};
                onChosen(d, paths.items);
            },
            .refused => |what| {
                if (what == .file) onChosen(d, &.{});
                if (d.host.refused) |f| f(what);
            },
            .insets => |edges| {
                d.insets = edges;
                if (d.ready) {
                    d.place();
                    d.requestFrame();
                }
            },
            .keyboard => |rect| {
                d.keyboard = rect;
                if (d.ready) {
                    d.place();
                    d.requestFrame();
                }
            },
            .appearance => |a| if (d.ready) {
                if (comptime features.active.glass) {
                    d.painter.setAccess(.{
                        .dark = a.dark,
                        .reduce_motion = a.reduce_motion,
                        .reduce_transparency = a.reduce_transparency,
                        .high_contrast = a.high_contrast,
                    });
                }
                d.stale = true;
                d.requestFrame();
            },
            else => if (d.ready) d.onInput(event),
        }
    }

    fn onInput(d: *Driver, event: window.Event) void {
        const cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        _ = d.event_arena.reset(arena_keep);
        d.armRelease(if (d.hidden) ahead_ms else release_ms);
        const scaled = overlays.scaleEvent(event, d.painter.zoom);
        if (overlays.outsidePress(d.overlay, d.interact, scaled)) {
            d.window.draw_now = true;
            return d.closeOverlay();
        }
        const arena = d.event_arena.allocator();
        const modal = if (d.overlay) |o| !o.tip and scaled == .key else false;
        if (modal and onKey(d, scaled.key)) {
            d.interact.input_ns = units.clock(.MONOTONIC);
            d.window.draw_now = true;
            return;
        }
        const moves = d.moves;
        const moved = event == .scroll or (event == .motion and d.interact.down);
        if (moved) {
            d.moves.start(if (@hasField(window.Window, "moved_ms")) d.window.moved_ms else null);
            if (d.stale and d.interact.passing) d.stale, d.interact.stale = .{ false, true };
        }
        d.interact.event(arena, scaled);
        if (moved) d.moves.marks[0] = units.clock(.MONOTONIC);
        d.aside = d.aside and event == .motion;
        if (d.aside) d.armRelease(d.releaseMs());
        const hovered = d.interact.hover_ns != 0;
        const waits = d.painter.turns or d.painter.shown.step_ns != never;
        const steps = d.painter.moving() or waits;
        if (event == .motion and !d.interact.down and steps and d.images.last != .hover) {
            d.interact.hover_ns = units.clock(.MONOTONIC);
            d.window.draw_now = true;
            d.window.requestFrame(0);
        }
        if (event == .motion and !d.interact.down) {
            d.images.unseen_ns = if (d.interact.hover_ns == 0) units.clock(.MONOTONIC) else 0;
            d.images.hovered = hovered;
            d.trail.lit_ns = if (d.interact.arrival) d.images.unseen_ns else 0;
        }
        const taps = event == .press or event == .release or event == .key;
        if (taps) d.tap_ns = d.interact.input_ns;
        const hover_ns = @max(d.interact.hover_ns, d.trail.lit_ns);
        d.trail.begin(d.events.now(), if (taps) d.tap_ns else 0, hover_ns, cpu_ns);
        if (@hasField(window.Window, "frame_wanted")) {
            if (moved and !d.window.frame_wanted) d.moves = moves;
        }
        if (d.interact.close_asked) return d.host.close(d.host.context, .requested);
        if (d.interact.key_left) {
            d.interact.key_left = false;
            if (comptime @hasDecl(window.Window, "keyLeft")) d.window.keyLeft(event.key.code);
        }
        if (!d.interact.down and d.zoom != d.painter.zoom) {
            _ = d.applyDisplay(.{ .zoom = d.zoom });
        }
        const prev_due = d.tip_tracker.due_ms;
        const shut = d.tip_tracker.noteInput(&d.overlay, d.interact, scaled, wallMs());
        if (d.tip_tracker.due_ms != prev_due) d.timed();
        const theme = d.hostTheme();
        if (overlays.stepLens(
            &d.tips,
            &d.overlay,
            &d.tip_tracker,
            d.interact,
            arena,
            if (theme) |*th| th else null,
            scaled,
            wallMs(),
        )) {
            d.tipped = true;
            d.timed();
        } else d.tipped = d.tipped or shut;
        if (d.tipped) d.window.requestFrame(0);
    }

    fn foldNs(d: *const Driver) ?u64 {
        if (d.fed_ns != d.interact.input_ns or d.interact.drag.local) return null;
        if (d.interact.hover_ns != 0) return null;
        const period_ns = d.layout.lead_ns;
        if (d.interact.drag.axis == null and d.interact.gap_ns > period_ns / 2 * 3) return null;
        const drags = d.interact.drag.axis != null and d.interact.lack_ns == 0;
        const hold_ns = if (drags) period_ns / 2 * 3 else period_ns;
        const left_ns = d.fed_ns +| hold_ns -| units.clock(.MONOTONIC);
        return if (left_ns > 0) left_ns else null;
    }

    pub fn frame(d: *Driver, ns: u64) void {
        if (d.hidden or d.detached or !d.ready) return d.window.presented(false);
        const style = d.host.style(d.host.context) orelse return d.window.presented(false);
        const i = d.interact;
        if (i.holds() and i.hold_ns != 0) {
            const slot_ns = if (d.layout.lead_ns > 0) @min(d.layout.lead_ns, look_ns) else look_ns;
            const left_ns = if (i.waiting) slot_ns -| look_ns / 5 * 2 else look_ns / 16;
            i.hold_ns = i.input_ns +| left_ns;
        }
        const rows_due = if (d.stale) null else pointer.rowsDue(i, ns);
        if (i.heldUntil() orelse rows_due) |held_ns| {
            d.window.presented(false);
            if (rows_due != null or (i.waiting and !i.known)) i.rouse();
            d.window.draw_now = true;
            d.due_ns = @min(d.due_ns, held_ns);
            return d.events.armAt(d.change_timer, d.due_ns);
        }
        const asked_ns = @max(i.input_ns, i.hover_ns);
        const slow = d.layout.stale and !d.layout.owing;
        const period_ns = @max(d.layout.lead_ns, look_ns);
        const most = if (slow) pointer.rows_ns / 4 else period_ns;
        const since_ns = ns -| asked_ns;
        const looked = d.stale and d.tap_ns == i.input_ns and d.fed_ns == d.tap_ns;
        const follows = looked and since_ns > period_ns and since_ns <= 4 * period_ns;
        d.painter.answers = since_ns <= most or follows;
        const blank = d.fed_ns != i.input_ns and ns -| i.input_ns < d.pacer.gap_ns;
        const paced_ns = if (blank) @max(asked_ns, ns) else asked_ns;
        if (d.foldNs() orelse d.pacer.due(ns, paced_ns)) |wait_ns| {
            d.window.presented(false);
            return d.window.requestFrame(loop.ceilMs(wait_ns));
        }
        d.due_ns = never;
        const lead_ns = d.layout.lead_ns;
        const at_ns = if (window.phone)
            @max(d.window.frames.tick(ns, lead_ns), i.input_ns -| lead_ns)
        else
            ns;
        if (window.phone) d.painter.tick_ns = at_ns;
        const told = d.tap_ns != i.input_ns or d.fed_ns == d.tap_ns;
        const hovers = @max(i.hover_ns, d.trail.lit_ns) != 0;
        if (told and !hovers and d.moves.from_ns == 0) units.parts.due_ns = 0;
        _ = units.meter.enter(.compose);
        defer _ = units.meter.enter(.event);
        const begun = units.meter.at_ns;
        const composes = d.stale or i.stale;
        const whole = composes or d.tipped;
        d.images.begin(d.interact, d.stale, d.tipped);
        d.tipped = false;
        d.painter.shown.drawn = false;
        d.coverBelow();
        if (!whole) i.askLeft();
        if (!i.takeArrival() and !whole) return d.settle(i.show(), begun, ns);
        if (d.decoder) |q| q.paint +%= 1;
        d.interact.texts.trimLayouts(384);
        if (!whole) {
            if (!d.painter.answers) d.painter.spare = d.window;
            defer d.painter.spare = null;
            return d.settle(d.interact.paint(), begun, ns);
        }
        if (!d.arrange(style, at_ns)) return;
        if (window.phone and !d.reported and i.scenes.len == 0) return d.window.presented(false);
        if (pointer.parks(i) and !d.arrange(style, at_ns)) return;
        const rested = composes and d.wide_ns == i.input_ns and i.hover_ns == 0;
        if (d.widened and rested and (i.stale or i.wanting)) {
            d.widened, i.arrival = .{ false, true };
            d.window.presented(false);
            return d.window.requestFrame(if (i.stale) 0 else blank_frame_ms);
        }
        if (d.sent[0] == 0) {
            d.ends[0] = units.clock(.THREAD_CPUTIME_ID);
            units.meter.submit_ns = 0;
        }
        d.settle(d.interact.paint(), begun, ns);
        if (d.fit_content and composes) i.rehover(d.event_arena.allocator());
        d.widened = d.widened and !composes;
        const end_ns = units.clock(.MONOTONIC);
        if (d.painter.shown.drawn) i.readAhead() else d.idle = .{ ns, end_ns };
        if (d.due_ns == never) d.events.armAt(d.change_timer, ns);
    }

    fn arrange(d: *Driver, style: Style, ns: u64) bool {
        var arena = d.frame_arena.allocator();
        const area = d.painter.area;
        const look = lookOf(&d.painter.stage, style.look);
        var scenes: std.ArrayList(interact_module.Scene) = .empty;
        if (!d.stale and !d.interact.stale and d.interact.scenes.len != 0) {
            const kept = d.interact.scenes;
            const pages = kept.len - @intFromBool(kept[kept.len - 1].id == overlays.scene_id);
            scenes.items = @constCast(kept[0..pages]);
            scenes.capacity = pages + 1;
            arena = d.overlay_arena.allocator();
        } else {
            if (d.stale) d.layout.unparkViews();
            const moves = (d.layout.stale or d.widened) and d.layout.foresee(ns);
            if (moves) d.interact.setScenes(d.interact.scenes);
            d.interact.texts.turn +%= 1;
            d.stale = false;
            d.interact.stale = false;
            d.interact.unhovered = false;
            d.layout.stale, d.layout.owing = .{ false, false };
            d.layout.due = std.math.inf(f64);
            d.layout.busy = false;
            const held = ns -| d.interact.input_ns < quiet_ns;
            const keep: usize = if (held) 768 * 1024 else 256 * 1024;
            _ = d.frame_arena.reset(.{ .retain_with_limit = keep });
            d.interact.setScenes(&.{});
            const f = d.interact.focus_ref;
            d.layout.mark(&d.layout.focus, if (f) |r| r.scene else 0, if (f) |r| r.id else null);
            d.layout.screen = area;
            d.layout.scale = d.painter.scale;
            if (@hasDecl(window.Window, "periodNs")) d.layout.lead_ns = d.window.periodNs();
            d.layout.grid = style.look.grid;
            d.layout.table = look.motion;
            d.host.compose(d.host.context, arena, area, ns, &scenes) catch |err| {
                log.err("compose failed: {s}", .{@errorName(err)});
                d.window.presented(false);
                return false;
            };
            if (d.interact.close_asked) {
                d.host.close(d.host.context, .requested);
                return false;
            }
            if (d.fit_content and scenes.items.len != 0 and d.fitWindow(scenes.items[0], ns))
                return d.arrange(style, ns);
            scenes.ensureUnusedCapacity(arena, 1) catch {
                d.window.presented(false);
                return false;
            };
        }
        if (d.overlay == null) _ = d.overlay_arena.reset(arena_keep);
        var fixed: std.heap.FixedBufferAllocator = .init(std.mem.asBytes(&d.tips.boxes));
        if (d.overlay) |*o| {
            overlays.refit(o, d.layout, scenes.items, ns);
            o.boxes = d.layout.arrange(if (o.tip) fixed.allocator() else arena, .{
                .scene = o.scene,
                .list = o.list,
                .area = area,
                .now_ns = ns,
            });
            scenes.appendAssumeCapacity(.{
                .id = o.scene,
                .list = o.list,
                .boxes = o.boxes,
                .frames = d.layout.frames(o.scene),
            });
        }
        d.interact.setScenes(scenes.items);
        d.interact.reveal();
        d.painter.theme = style.theme;
        d.painter.look = look;
        d.coverBelow();
        return true;
    }

    fn coverBelow(d: *Driver) void {
        const opaque_ground = d.painter.ground()[3] >= 1;
        if (@hasDecl(window.Window, "coverBelow")) d.window.coverBelow(opaque_ground);
    }

    fn hostTheme(d: *Driver) ?tokens.Theme {
        return if (d.host.style(d.host.context)) |st| st.theme else null;
    }

    fn retry(d: *Driver) bool {
        if (!d.painter.pending()) return false;
        if (!paint.decoder.enabled) return true;
        var keys: [8][]const u8 = undefined;
        d.interact.arrived(keys[0..d.painter.lateKeys(&keys)]);
        return true;
    }

    pub fn settle(d: *Driver, drawn: bool, begun: u64, ns: u64) void {
        _ = units.meter.enter(.submit);
        const marks = [_]u64{ ns, d.painter.begun_ns, units.clock(.MONOTONIC) };
        if (@hasField(window.Window, "input_ns")) d.window.input_ns = d.interact.input_ns;
        d.window.presented(d.painter.shown.drawn);
        if (!d.painter.shown.drawn and marks[1] >= ns) {
            const line = "paint with no image at {d} ns: {t}, reach grew {}, waits for an " ++
                "image {}, {d} us after the input, took {d} us, {d} pictures missing";
            const since_us = (marks[1] -| d.interact.input_ns) / std.time.ns_per_us;
            const took_us = (marks[2] -| marks[1]) / std.time.ns_per_us;
            const waits = d.painter.canvas.target.changed();
            const why = .{ d.images.next, d.widened, waits, since_us, took_us };
            log.info(line, .{marks[1]} ++ why ++ .{d.painter.absent[0].count});
        }
        if (d.painter.shown.drawn) {
            if (d.sent[0] == 0) d.noteSent();
            const tap = d.tap_ns == d.interact.input_ns and d.fed_ns != d.tap_ns;
            if (tap) d.trail.tellTap(d.tap_ns, marks, d.idle, d.text.atlas.spent);
            d.images.sent(if (tap) d.tap_ns else 0, d.layout.lead_ns);
            d.fed_ns = d.interact.input_ns;
            d.moves.drew(ns, d.interact.passing);
            d.hoverShown(ns);
            d.trail.before, units.parts.due_ns = .{ d.moves.shown, 0 };
        }
        defer if (d.painter.shown.drawn and !d.reported) {
            d.drawn, d.reported = .{ true, true };
            const line = "window shown at {d} ns: {t}, frame {d} us, configure {d} us, " ++
                "paint after {d} us, cpu {d} us, pages in {d}";
            if (d.show[0] != 0) {
                log.info(line, .{
                    d.show[0],
                    d.images.next,
                    (units.clock(.MONOTONIC) - d.show[0]) / std.time.ns_per_us,
                    (ns -| d.show[0]) / std.time.ns_per_us,
                    (d.painter.begun_ns -| d.show[0]) / std.time.ns_per_us,
                    (units.clock(.THREAD_CPUTIME_ID) - d.show[1]) / std.time.ns_per_us,
                    units.faults(.thread) - d.show[2],
                });
                d.events.armAt(d.change_timer, ns);
            }
            d.show[0] = 0;
            if (d.host.first_drawn) |cb| cb(d.host.context);
        };
        const gate: units.FrameGate =
            if (@hasField(window.Window, "frames")) d.window.frames else .{};
        if (d.trace and drawn) {
            _ = units.meter.enter(.trace);
            const cpu = units.meter.at_ns - begun;
            const gpu = d.painter.gpuTime();
            const counts = d.painter.counts();
            const now = units.clock(.MONOTONIC);
            const input_ns = d.interact.input_ns;
            const head = [_]u64{ cpu, gpu, ns, now, counts[0], counts[1], input_ns };
            if (d.decoder) |q| {
                const served = q.glyphs.counts();
                units.work.served = served[0];
                units.work.served_ns = served[1];
            }
            var buffer: [1024]u8 = undefined;
            const w = &std.debug.lockStderr(&buffer).file_writer.interface;
            const spent = &units.meter.spent;
            d.endTrace(w, trace_lines.writeFrame(w, head, spent, units.takeWork(), gate));
            units.meter.spent = .initFill(0);
            std.debug.print("why\t{t}\nwall\t{any}\n", .{ d.images.next, units.meter.wall.values });
            units.meter.wall = .initFill(0);
        }
        _ = units.meter.enter(.event);
        d.painter.pictureTrim();
        if (d.trace) d.traceMemory(false);
        const late = d.decode_late;
        if (d.decoder) |q| {
            d.painter.follow(q, loop.WakerRef.from(d.wake));
            if (!d.uploadsFull(q) and late) d.wake.wake();
        }
        if (d.interact.texts.atlas.torn) d.interact.arrival = true;
        const calm = (ns -| d.interact.input_ns) / std.time.ns_per_ms >= features.active.rest_ms;
        const pending = calm and d.interact.texts.shaped > text_module.Text.shaped_most;
        const due = d.layout.due * 1e6 <= @as(f64, @floatFromInt(ns)) and !d.painter.moving();
        const left = d.painter.shown.drawn and (d.interact.unhovered or d.layout.owing);
        if (left) d.interact.unhovered = false;
        d.layout.stale = d.layout.stale or (left and d.layout.owing);
        const still = !d.stale and !d.painter.shown.drawn and !d.painter.canvas.target.changed();
        if (d.layout.busy or due or left) d.stale = true;
        if (pending) d.interact.arrival = true;
        const asked = d.interact.arrival or d.interact.owed;
        const again = d.stale or asked or d.painter.moving();
        const paced_ns = d.pacer.turnNs(ns, d.callbackNs(), d.layout.lead_ns);
        const turn_ns = if (d.painter.turns) paced_ns else never;
        const step_ns = @min(d.painter.shown.step_ns +| @min(ns, d.painter.tick_ns), turn_ns);
        if (!d.painter.moving()) d.due_ns = @min(d.due_ns, step_ns);
        if (d.images.next != .motion) d.next_ns = ns;
        const soon_ns = @min(d.due_ns, d.painter.due_ns);
        if (soon_ns != never) d.events.armAt(d.change_timer, @max(ns, @min(soon_ns, d.next_ns)));
        const going = d.painter.moving() or @min(step_ns, d.painter.due_ns) != never;
        if (comptime @hasDecl(window.Window, "quicken"))
            if (d.painter.moving() or d.painter.fade != null) d.window.quicken();
        d.text.fonts.releaseInked(going or again or d.interact.down);
        d.restAgain(ns, going, again or late);
        if (again or d.retry()) {
            if (d.release_timer) |t| d.events.disarm(t);
            const blank = !d.painter.shown.drawn and (still or !d.stale) and !asked;
            const hovers = d.interact.hover_ns != 0;
            const waited_ns = ns -| @max(d.interact.input_ns, d.interact.hover_ns);
            const fresh = waited_ns < 4 * blank_frame_ms * std.time.ns_per_ms;
            const lost = blank and d.painter.canvas.target.changed();
            if (lost and fresh and (hovers or d.fed_ns != d.interact.input_ns)) {
                d.moves.missed += 1;
                d.moves.starved = d.moves.from_ns != 0;
                d.window.draw_now = true;
                d.due_ns = @min(d.due_ns, units.clock(.MONOTONIC) + retry_ns);
                return d.events.armAt(d.change_timer, d.due_ns);
            }
            const pause_ms: u64 = if ((hovers or d.stale) and fresh) 1 else blank_frame_ms;
            return d.window.requestFrame(if (blank) pause_ms else 0);
        }
        if (!drawn) return d.window.requestFrame(1);
        if (d.interact.hover_ns != 0) d.images.unseen_ns = d.interact.hover_ns;
        d.interact.hover_ns, d.trail.lit_ns = .{ 0, 0 };
        d.moves.from_ns, d.moves.starved = .{ 0, false };
        if (d.release_timer) |t|
            if (going) d.events.disarm(t) else d.events.arm(t, d.releaseMs());
    }

    pub fn callbackNs(d: *const Driver) u64 {
        return if (@hasField(window.Window, "frames")) d.window.frames.vsync_ns orelse 0 else 0;
    }

    fn hoverShown(d: *Driver, ns: u64) void {
        const callback_ns = d.callbackNs();
        d.trail.hovered.tell(callback_ns);
        const from_ns = @max(d.interact.hover_ns, d.trail.lit_ns);
        if (from_ns == 0 or ns == 0) return;
        d.interact.hover_ns, d.trail.lit_ns = .{ 0, 0 };
        if (d.tap_ns >= from_ns and d.tap_ns != never) return;
        const now_ns = units.clock(.MONOTONIC);
        const now_ms: u32 = @truncate(now_ns / std.time.ns_per_ms);
        const moved_ms = if (@hasField(window.Window, "moved_ms")) d.window.moved_ms else now_ms;
        d.trail.shown(.{
            .at_ns = from_ns,
            .marks = .{ ns, d.painter.begun_ns, now_ns },
            .sent_ms = now_ms -% moved_ms,
            .before_ns = callback_ns,
            .idle = d.idle,
        }, d.moves.shown);
    }

    fn noteSent(d: *Driver) void {
        const cpu_ns = units.clock(.THREAD_CPUTIME_ID);
        d.sent = .{ units.clock(.MONOTONIC), cpu_ns, d.text.atlas.spent };
        d.ends[1] = units.meter.submit_ns;
        d.images.before, d.images.before_ns = .{ d.images.last, d.images.last_ns };
        if (@hasField(window.Window, "frames")) d.window.frames.seen_ns = 0;
    }

    pub fn seenNs(d: *const Driver) u64 {
        return if (@hasField(window.Window, "frames")) d.window.frames.seen_ns else 0;
    }

    fn openModules(d: *Driver) paint.Error!void {
        const from_ns = units.clock(.MONOTONIC);
        d.painter = try paint.Painter.open(d.gpa, d.trace, d.window);
        errdefer d.painter.close();
        d.painter.zoom = d.zoom;
        const gpu_ns = units.clock(.MONOTONIC);
        d.text = try text_module.Text.open(d.gpa, d.painter);
        errdefer d.text.close();
        if (d.decoder) |q| if (q.events != null and q.data != null) {
            d.text.atlas.jobs = q;
            d.text.fonts.ring = &q.glyphs;
            q.glyphs.data = q.data;
            q.glyphs.search.to = loop.WakerRef.from(d.wake);
        };
        d.layout = try layout_module.Layout.open(d.gpa, d.text);
        errdefer d.layout.close();
        const sink: interact_module.Sink = .{
            .context = d,
            .outcome = onOutcome,
            .key = onKey,
            .picture = onPicture,
        };
        const Interact = interact_module.Interact;
        d.interact = try Interact.open(d.gpa, d.window, d.painter, d.text, d.layout, sink);
        d.ready = true;
        d.text.fonts.warm();
        d.rest();
        while (d.rest_step != 0) d.rest();
        d.interact.input_ns = units.clock(.MONOTONIC);
        log.info("window modules open at {d} ns: GPU {d} us, text and layout {d} us", .{
            from_ns,
            (gpu_ns - from_ns) / std.time.ns_per_us,
            (d.interact.input_ns - gpu_ns) / std.time.ns_per_us,
        });
        if (d.host.ready) |f| f(d.host.context);
    }

    fn onEventCb(context: *anyopaque, event: window.Event) void {
        const d: *Driver = @ptrCast(@alignCast(context));
        d.onEvent(event);
    }

    pub fn onOutcome(
        context: *anyopaque,
        scene: u32,
        node: *const types.Node,
        got: interact_module.Outcome,
    ) void {
        const d: *Driver = @ptrCast(@alignCast(context));
        if (scene == overlays.scene_id) {
            const o = d.overlay orelse return;
            defer d.closeOverlay();
            if (node.widget == .popup) return;
            d.stale = true;
            if (d.host.edit) |f| {
                f(d.host.context, o.anchor_scene, o.anchor_id, .{ .text = node.id });
            }
            return;
        }
        const acts = got.event != .hover and got.input.rows == null;
        if (acts) d.closeOverlay();
        if (acts) switch (node.widget) {
            inline .choice, .menu => |c| for (d.interact.scenes) |sc| if (sc.id == scene) {
                d.openOptions(scene, sc.list, sc.boxes, node, c.options, c.selected);
                break;
            },
            .file_picker => |c| d.choose(scene, node, c.mode, c.save),
            else => {},
        };
        if (d.host.outcome) |f| f(d.host.context, scene, node, got);
    }

    fn onChosen(context: *anyopaque, paths: []const []const u8) void {
        const d: *Driver = @ptrCast(@alignCast(context));
        const target = d.dialog_target orelse return;
        d.dialog_target = null;
        defer d.gpa.free(target.node);
        if (d.closing) return;
        if (d.host.edit) |f| f(d.host.context, target.scene, target.node, .{ .paths = paths });
    }

    fn onKey(context: *anyopaque, k: window.Key) bool {
        const d: *Driver = @ptrCast(@alignCast(context));
        if (!k.down) return false;
        switch (overlays.handleKey(&d.overlay, d.interact, k)) {
            .close => {
                d.closeOverlay();
                return true;
            },
            .consumed => {
                d.requestFrame();
                return true;
            },
            .pick => |picked| {
                onOutcome(d, overlays.scene_id, picked, .{});
                return true;
            },
            .ignored => if (d.overlay) |o| if (!o.tip) return false,
        }
        if (d.host.key) |f| return f(d.host.context, d.event_arena.allocator(), k);
        return false;
    }

    pub fn decodeStep(d: *Driver, _: loop.Readiness) void {
        _ = d.wake.drain();
        if (d.ready and d.text.answered()) d.requestFrame();
        if (d.closing or !d.ready or d.hidden or d.detached) return;
        const q = d.decoder orelse return;
        var urls: [8][]const u8 = undefined;
        var taken: usize = 0;
        var count: usize = 0;
        const wref = loop.WakerRef.from(d.wake);
        while (taken < urls.len) : (taken += 1) {
            d.decode_late = d.uploadsFull(q);
            if (d.decode_late) break;
            const ask = q.take(&q.done, wref) orelse break;
            const image = ask.image orelse {
                log.info("cover {s}: the file gives no picture", .{ask.url});
                q.free(ask);
                continue;
            };
            ask.to.release();
            urls[count] = ask.url;
            count += 1;
            d.painter.pictureAdopt(ask.url, image) catch {};
        }
        if (taken == urls.len) d.wake.wake();
        if (d.decode_late) d.window.requestFrame(blank_frame_ms);
        if (taken == 0) return;
        d.armRelease(release_ms);
        if (q.data) |data| data.wake();
        d.interact.arrived(urls[0..count]);
        const pause_ms: u64 = if (d.interact.sees(urls[0..count])) 0 else blank_frame_ms;
        for (urls[0..count]) |url| q.gpa.free(url);
        if (d.interact.arrival) d.window.requestFrame(pause_ms);
    }

    fn onPicture(context: *anyopaque, _: u32, url: []const u8) bool {
        const d: *Driver = @ptrCast(@alignCast(context));
        const was = units.meter.enter(.picture);
        defer _ = units.meter.enter(was);
        const path = if (std.mem.startsWith(u8, url, "file://")) url[7..] else blk: {
            if (!std.fs.path.isAbsolute(url)) return true;
            break :blk url;
        };
        if (!paint.decoder.enabled or d.decoder == null) {
            d.painter.pictureLoad(url, .{ .file = path }) catch return false;
        }
        if (d.painter.pictureSize(url) != null or d.painter.pictureRead(url, path)) return false;
        const ok = if (builtin.os.tag == .linux) blk: {
            var z: [std.fs.max_path_bytes]u8 = undefined;
            const rc = std.os.linux.access(fonts.zero(&z, path), 0);
            break :blk path.len < z.len and std.os.linux.errno(rc) == .SUCCESS;
        } else !std.meta.isError(
            std.Io.Dir.cwd().access(std.Io.Threaded.global_single_threaded.io(), path, .{}),
        );
        if (!ok) d.armRelease(release_ms);
        if (!ok or !paint.decoder.enabled) return ok;
        const q = d.decoder orelse return ok;
        if (q.push(.from(d.wake), url, url.len - path.len) catch null) |gone| {
            d.interact.forget(gone.url);
            q.free(gone);
        }
        return true;
    }
};

pub fn wantedSize(
    l: *layout_module.Layout,
    arena: Allocator,
    root: interact_module.Scene,
    area: units.Rect,
    ns: u64,
) units.Rect {
    var task: layout_module.Arrange = .{
        .scene = root.id,
        .list = root.list,
        .area = .{ .w = widest, .h = 0 },
        .now_ns = ns,
        .placing = false,
    };
    var size = l.arrange(arena, task)[0].rect;
    if (size.w >= widest) {
        task.area.w = area.w;
        size = l.arrange(arena, task)[0].rect;
    }
    return .{ .w = size.w, .h = if (size.h > 0) size.h else area.h };
}

pub fn lookOf(stage: *const @FieldType(paint.Painter, "stage"), given: tokens.Look) tokens.Look {
    const ready = if (comptime features.active.glass) stage.ready else true;
    if (given.material == .liquid and ready) return given;
    var look = given;
    look.material = .flat;
    look.motion = .standard;
    return look;
}
