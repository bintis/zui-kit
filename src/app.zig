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
const release_ms = 30;
const ahead_ms = 2;
const aside_ns = 250 * std.time.ns_per_ms;
const blank_frame_ms = 4;
const retry_ns = 500 * std.time.ns_per_us;
pub const quiet_ns = 2 * std.time.ns_per_s;
const look_ns = 3 * std.time.ns_per_ms;
const never = std.math.maxInt(u64);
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
        try events.watch(&d.wake_watcher, d.wake.fd, .read, .init(d, decodeStep));
        errdefer events.unwatch(&d.wake_watcher);
        const sink: window.Sink = .{ .context = d, .event = onEventCb };
        var shown = options.window;
        shown.trace = options.trace;
        d.window = try window.Window.open(gpa, events, shown, sink);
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

    fn releasePages(d: *Driver) void {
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

    fn paintAhead(d: *Driver, ns: u64) bool {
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

    fn releaseMs(d: *const Driver) u64 {
        const near = d.aside and d.interact.hover_ns == 0 and pointer.overView(d.interact);
        return if (near) blank_frame_ms else release_ms;
    }

    fn armRelease(d: *Driver, ms: u64) void {
        if (d.release_timer) |t| d.events.arm(t, ms);
    }

    fn waken(d: *Driver, now: i64) ?i64 {
        if (!d.ready) return null;
        const mono = units.clock(.MONOTONIC);
        d.due_ns = @min(d.due_ns, d.painter.due_ns);
        if (d.painter.due_ns <= mono) d.interact.arrival, d.painter.due_ns = .{ true, never };
        if (d.due_ns == never) return null;
        if (d.due_ns > mono) return now + @as(i64, @intCast(loop.ceilMs(d.due_ns - mono)));
        d.due_ns = never;
        d.window.requestFrame(0);
        return null;
    }

    pub fn timed(d: *Driver) void {
        const now = wallMs();
        var next: ?i64 = if (d.host.timed) |f| f(d.host.context, now) else null;
        const woken = d.waken(now);
        if (woken) |at| next = @min(next orelse at, at);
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
        if (next) |at| d.events.armAt(d.change_timer, if (woken != at) units.clock(.MONOTONIC) +|
            @as(u64, @intCast(@max(1, at - now))) *| std.time.ns_per_ms else d.due_ns);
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
                if (d.ready) switch (phase) {
                    .background => {
                        log.info("window close, reason background", .{});
                        _ = d.hideWindow();
                        d.rest();
                    },
                    .foreground => {
                        d.showWindow();
                        d.requestFrame();
                    },
                    .memory_warning => {
                        d.rest();
                        d.releasePages();
                    },
                };
                if (d.host.lifecycle) |f| f(d.host.context, phase);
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
        const turn = .{ d.events.now(), loop.long_turn };
        d.trail.begin(turn, if (taps) d.tap_ns else 0, hover_ns, cpu_ns);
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
        if (!whole) return d.settle(d.interact.paint(), begun, ns);
        if (!d.arrange(style, ns)) return;
        if (pointer.parks(i) and !d.arrange(style, ns)) return;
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

    fn settle(d: *Driver, drawn: bool, begun: u64, ns: u64) void {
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
        const step_ns = @min(d.painter.shown.step_ns +| ns, turn_ns);
        if (!d.painter.moving()) d.due_ns = @min(d.due_ns, step_ns);
        if (@min(d.due_ns, d.painter.due_ns) != never) d.events.armAt(d.change_timer, ns);
        const going = d.painter.moving() or @min(step_ns, d.painter.due_ns) != never;
        d.text.fonts.releaseInked(going or again);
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
        d.painter = try paint.Painter.open(d.gpa, d.trace, d.window);
        errdefer d.painter.close();
        d.painter.zoom = d.zoom;
        d.text = try text_module.Text.open(d.gpa, d.painter);
        errdefer d.text.close();
        if (d.decoder) |q| if (q.events != null and q.data != null) {
            d.text.atlas.jobs = q;
            d.text.fonts.ring = &q.glyphs;
            q.glyphs.data = q.data;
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
        if (d.host.ready) |f| f(d.host.context);
    }

    fn onEventCb(context: *anyopaque, event: window.Event) void {
        const d: *Driver = @ptrCast(@alignCast(context));
        d.onEvent(event);
    }

    fn onOutcome(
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

    fn decodeStep(d: *Driver, _: loop.Readiness) void {
        _ = d.wake.drain();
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

fn wantedSize(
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

fn lookOf(stage: *const @FieldType(paint.Painter, "stage"), given: tokens.Look) tokens.Look {
    const ready = if (comptime features.active.glass) stage.ready else true;
    if (given.material == .liquid and ready) return given;
    var look = given;
    look.material = .flat;
    look.motion = .standard;
    return look;
}

const fixtures = @import("fixtures.zig");

const StubHost = struct {
    styled: bool = true,
    next_ms: ?i64 = null,
    timed_hits: u32 = 0,
    closed: ?CloseReason = null,
    phase: ?window.Lifecycle = null,

    fn host(h: *StubHost) Host {
        return .{
            .context = h,
            .compose = compose,
            .style = style,
            .close = close,
            .timed = timed,
            .lifecycle = lifecycle,
        };
    }

    fn lifecycle(raw: *anyopaque, phase: window.Lifecycle) void {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        h.phase = phase;
    }

    fn compose(
        _: *anyopaque,
        _: Allocator,
        _: units.Rect,
        _: u64,
        _: *std.ArrayList(interact_module.Scene),
    ) Allocator.Error!void {}

    fn style(raw: *anyopaque) ?Style {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        return if (h.styled) .{} else null;
    }

    fn close(raw: *anyopaque, reason: CloseReason) void {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        h.closed = reason;
    }

    fn timed(raw: *anyopaque, now: i64) ?i64 {
        const h: *StubHost = @ptrCast(@alignCast(raw));
        if (h.next_ms) |at| if (at <= now) {
            h.timed_hits += 1;
            return null;
        };
        return h.next_ms;
    }
};

test "a liquid look is flat with the standard motions until the glass pipeline is warm" {
    var stage: @FieldType(paint.Painter, "stage") = .{};
    const wet = tokens.look.liquid;
    if (comptime features.active.glass) {
        const cold = lookOf(&stage, wet);
        try std.testing.expectEqual(tokens.Material.flat, cold.material);
        try std.testing.expectEqual(tokens.MotionTable.standard, cold.motion);
        try std.testing.expectEqualDeep(wet.shadows, cold.shadows);
        stage.ready = true;
    }
    try std.testing.expectEqualDeep(wet, lookOf(&stage, wet));
    try std.testing.expectEqualDeep(tokens.look.light, lookOf(&stage, tokens.look.light));
}

test "a window that fits its content gets the size of the content from each size before it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    defer lay.scratch.deinit();
    const across: types.Style = .{ .row = true, .gap = 1, .padding = .{ 2, 2 } };
    const down: types.Style = .{ .gap = 1, .padding = .{ 2, 2 } };
    const left: types.Style = .{ .width = 300, .gap = 1 };
    const bar: types.Style = .{ .full_width = true, .height = 64 };
    const lyrics: types.Style = .{ .full_width = true, .min_height = 362, .grow = 1 };
    const queue: types.Style = .{
        .width = 320,
        .full_width = true,
        .height_percent = 100,
        .min_height = 427,
        .grow = 1000000,
    };
    const State = struct { lyrics: bool, queue: ?[2]f32, w: f32, h: f32 };
    const both: State = .{ .lyrics = true, .queue = .{ 303, 2 }, .w = 625, .h = 431 };
    const below: State = .{ .lyrics = false, .queue = .{ 2, 67 }, .w = 324, .h = 496 };
    const alone: State = .{ .lyrics = true, .queue = null, .w = 304, .h = 431 };
    const none: State = .{ .lyrics = false, .queue = null, .w = 304, .h = 68 };
    for ([_]f32{ 1, 1.1, 1.25, 1.7, 2 }) |zoom| {
        var area: units.Rect = .{ .w = 625, .h = 431 };
        for ([_]State{ both, below, both, alone, both, below, none, alone, none, both }) |state| {
            const root = if (state.lyrics) &across else &down;
            var list: [5]types.Node = undefined;
            var n: u32 = 0;
            for (
                [_]*const types.Style{ root, &left, &bar, &lyrics, &queue },
                [_][]const u8{ "root", "left", "bar", "lyrics", "queue" },
                [_]u32{ types.none, 0, 1, 1, 0 },
                [_]bool{ true, true, true, state.lyrics, state.queue != null },
            ) |style, id, parent, shown| if (shown) {
                list[n] = fixtures.node(id, .container, style);
                list[n].parent = parent;
                n += 1;
                list[n - 1].end = n;
            };
            list[0].end = n;
            list[1].end = 3 + @as(u32, @intFromBool(state.lyrics));
            const scene: interact_module.Scene = .{ .id = 1, .list = list[0..n], .boxes = &.{} };
            for (0..2) |_| {
                const size = wantedSize(&lay, a, scene, area, 0);
                try fixtures.expectRect(.{ .w = state.w, .h = state.h }, size);
                area.w = @ceil(size.w * zoom - 0.001) / zoom;
                area.h = @ceil(size.h * zoom - 0.001) / zoom;
            }
            const task: layout_module.Arrange =
                .{ .scene = 1, .list = scene.list, .area = area, .now_ns = 0 };
            const spot = lay.arrange(a, task)[n - 1].rect;
            const at = state.queue orelse continue;
            try std.testing.expectEqual(at, [2]f32{ spot.x, spot.y });
        }
    }
    const wide: types.Style = .{ .full_width = true, .height_percent = 100 };
    const filled = [_]types.Node{fixtures.node("root", .container, &wide)};
    const scene: interact_module.Scene = .{ .id = 1, .list = &filled, .boxes = &.{} };
    const area: units.Rect = .{ .w = 625, .h = 431 };
    try fixtures.expectRect(area, wantedSize(&lay, a, scene, area, 0));
}

test "a press, and a move in a motion, draws at once, frames wait, a press closes an overlay" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var clock: loop.ManualClock = .{};
    var events: loop.Loop = try .init(std.testing.allocator, .{ .clock = .{ .manual = &clock } });
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 1 }),
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var texts: text_module.Text = .{
        .gpa = a,
        .fonts = try .init(a),
        .atlas = .{ .gpa = a, .painter = &painter, .fonts = undefined },
        .scratch = .init(a),
        .buffer = undefined,
        .painter = &painter,
    };
    defer texts.fonts.deinit();
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var touch = fixtures.interact(a, .{
        .win = &win,
        .painter = &painter,
        .texts = &texts,
        .layout = &lay,
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .text = &texts,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = false,
    };
    d.pacer.gap_ns = std.time.ns_per_s;
    d.pacer.at_ns = units.clock(.MONOTONIC);
    d.rest_timer = try d.events.addTimer(.init(&events, loop.Loop.stop));
    d.change_timer = try d.events.addTimer(.init(&d, Driver.timed));
    defer d.events.removeTimer(d.change_timer);
    d.onEvent(.{ .press = .{ .x = 4, .y = 4, .button = 1 } });
    d.onEvent(.{ .release = .{ .x = 4, .y = 4, .button = 1 } });
    try std.testing.expect(!d.stale and win.draw_now);
    const inside_gap_ns = d.pacer.at_ns;
    try std.testing.expect(touch.input_ns > inside_gap_ns and d.tap_ns == touch.input_ns);
    try std.testing.expectEqual(@as(u64, std.math.maxInt(u64)), touch.hold_ns);
    touch.arrival, touch.stale, win.frame_wanted = .{ false, false, false };
    d.frame(inside_gap_ns);
    try std.testing.expect(!win.frame_wanted);
    try std.testing.expectEqual(inside_gap_ns, d.pacer.at_ns);
    touch.input_ns, d.fed_ns = .{ inside_gap_ns, inside_gap_ns };
    d.frame(d.pacer.at_ns + std.time.ns_per_ms);
    try std.testing.expect(win.frame_wanted);
    try std.testing.expectEqual(inside_gap_ns, d.pacer.at_ns);
    clock.advance(loop.ceilMs(d.pacer.gap_ns - std.time.ns_per_ms) * std.time.ns_per_ms - 1);
    try std.testing.expect(events.waitMs() == -1);
    clock.advance(1);
    try std.testing.expect(events.waitMs() == 0);
    var anchor = "menu".*;
    d.overlay = .{ .list = &.{}, .anchor_scene = 1, .anchor_id = &anchor };
    d.onEvent(.{ .press = .{ .x = 4, .y = 4, .button = 1 } });
    try std.testing.expect(d.overlay == null and win.frame_wanted and win.draw_now);
    const menu_ns = d.pacer.at_ns;
    d.stale = false;
    d.frame(touch.input_ns);
    try std.testing.expect(d.pacer.at_ns > menu_ns);
    d.pacer.gap_ns = 4 * std.time.ns_per_ms;
    const slot_ns = d.pacer.at_ns + d.pacer.gap_ns;
    touch.arrival = false;
    d.frame(slot_ns + 1_600_000);
    try std.testing.expectEqual(slot_ns, d.pacer.at_ns);
    d.frame(slot_ns + 2_000_000);
    try std.testing.expectEqual(slot_ns, d.pacer.at_ns);
    touch.arrival = false;
    d.frame(slot_ns + 4_170_000);
    try std.testing.expectEqual(slot_ns + d.pacer.gap_ns, d.pacer.at_ns);
    touch.input_ns = d.pacer.at_ns;
    d.frame(touch.input_ns + std.time.ns_per_ms);
    try std.testing.expectEqual(touch.input_ns + std.time.ns_per_ms, d.pacer.at_ns);
    const idle_ns = d.pacer.at_ns + std.time.ns_per_min;
    touch.arrival = false;
    d.frame(idle_ns);
    try std.testing.expectEqual(idle_ns - d.pacer.gap_ns, d.pacer.at_ns);
    const held_ns = d.pacer.at_ns;
    touch.arrival = false;
    touch.waiting = true;
    touch.input_ns = units.clock(.MONOTONIC) + std.time.ns_per_hour;
    const first_ns = touch.input_ns + look_ns - look_ns / 5 * 2;
    for ([_]u64{ 0, std.time.ns_per_s, look_ns - 1 }, [_]u64{ 0, 0, 1 }) |period_ns, sooner_ns| {
        lay.lead_ns, touch.hold_ns, d.due_ns = .{ period_ns, 1, never };
        win.draw_now = false;
        d.frame(touch.input_ns);
        try std.testing.expect(win.draw_now and d.due_ns == first_ns - sooner_ns);
        try std.testing.expectEqual(d.due_ns, touch.hold_ns);
        try std.testing.expectEqual(held_ns, d.pacer.at_ns);
    }
    touch.waiting = false;
    d.frame(touch.hold_ns + std.time.ns_per_hour);
    try std.testing.expect(d.pacer.at_ns > held_ns and d.due_ns == never);
    win.frame_wanted = false;
    d.stale, touch.arrival = .{ false, false };
    painter.shown.more, painter.shown.step_ns = .{ false, 9 * std.time.ns_per_ms };
    const step_at_ns = units.clock(.MONOTONIC);
    d.settle(true, idle_ns, step_at_ns);
    try std.testing.expect(!win.frame_wanted);
    try std.testing.expectEqual(step_at_ns + 9 * std.time.ns_per_ms, d.due_ns);
    d.due_ns = 1;
    d.timed();
    try std.testing.expect(win.frame_wanted and d.due_ns == never);
    lay.lead_ns = std.time.ns_per_hour;
    touch.scenes = &.{.{ .id = 1, .list = &.{}, .boxes = &.{} }};
    for ([_]bool{ false, true, false }, [_]u64{ never, never, touch.input_ns }) |waiting, tap_ns| {
        win.draw_now = false;
        touch.waiting, d.tap_ns = .{ waiting, tap_ns };
        d.requestFrame();
        try std.testing.expectEqual(waiting or tap_ns != never, win.draw_now);
    }
    d.tap_ns, touch.lack_ns = .{ never, 1 };
    for ([_]u64{ never, touch.input_ns }) |fed_ns| {
        win.draw_now, d.fed_ns = .{ false, fed_ns };
        d.requestFrame();
        try std.testing.expectEqual(fed_ns == never, win.draw_now);
    }
    touch.lack_ns = 0;
    touch.scenes = &.{};
    const drawn_ns = d.pacer.at_ns;
    d.stale = false;
    touch.arrival = false;
    touch.waiting = false;
    touch.gap_ns = 0;
    touch.input_ns = units.clock(.MONOTONIC);
    d.fed_ns = touch.input_ns;
    lay.lead_ns = std.time.ns_per_hour;
    win.frame_wanted = false;
    d.frame(drawn_ns + std.time.ns_per_min);
    try std.testing.expect(win.frame_wanted and d.pacer.at_ns == drawn_ns);
    touch.input_ns += 1;
    d.frame(drawn_ns + std.time.ns_per_min);
    try std.testing.expect(d.pacer.at_ns > drawn_ns);
    const edge_ns = d.pacer.at_ns;
    d.fed_ns = touch.input_ns;
    touch.drag.local = true;
    d.frame(edge_ns + std.time.ns_per_min);
    try std.testing.expect(d.pacer.at_ns > edge_ns);
    for ([_]u64{ never, touch.input_ns, never }, [_]bool{ true, true, false }) |fed_ns, whole| {
        painter.canvas.target.whole = whole;
        d.fed_ns = fed_ns;
        d.due_ns = never;
        d.stale = false;
        touch.arrival = false;
        painter.shown = .{ .drawn = false, .more = true, .instances = 0, .draws = 0 };
        d.settle(false, touch.input_ns, touch.input_ns);
        try std.testing.expectEqual(whole and fed_ns == never, d.due_ns != never);
    }
    lay.busy, win.frame_wanted = .{ true, false };
    d.stale = false;
    d.settle(false, touch.input_ns, touch.input_ns);
    try std.testing.expect(d.stale and win.frame_wanted and events.waitMs() == -1);
    lay.busy, d.stale = .{ false, false };
    for ([_]u64{ 360, 240, 144, 120, 60 }) |rate| {
        lay.lead_ns = std.time.ns_per_s / rate;
        painter.shown = .{ .drawn = true, .more = true, .instances = 0, .draws = 0 };
        d.due_ns, win.frame_wanted = .{ never, false };
        const begun = units.clock(.MONOTONIC);
        d.settle(true, begun, begun);
        try std.testing.expect(win.frame_wanted and d.due_ns == never);
    }
    lay.owing = true;
    d.settle(true, touch.input_ns, touch.input_ns);
    try std.testing.expect(d.stale and lay.stale);
    lay.owing, lay.stale, d.stale = .{ false, false, false };
    touch.arrival = false;
    painter.shown.more, painter.shown.step_ns = .{ false, 9 * std.time.ns_per_ms };
    for ([_]interact_module.Images.Why{ .motion, .view, .hover }) |why| {
        d.images.next, d.rested, d.rest_ns = .{ why, true, touch.input_ns };
        d.settle(true, touch.input_ns, touch.input_ns);
        try std.testing.expectEqual(why != .hover, d.rested);
    }
    for ([_]u64{ 240, 60 }, [_]u64{ 15, 4 }) |rate, count| {
        lay.lead_ns = std.time.ns_per_s / rate;
        painter.shown.step_ns, painter.turns = .{ never, true };
        d.due_ns, win.frame_wanted = .{ never, false };
        const begun = units.clock(.MONOTONIC);
        d.settle(true, begun, begun);
        try std.testing.expect(!win.frame_wanted);
        try std.testing.expectEqual(d.pacer.beat_ns + count * lay.lead_ns, d.due_ns);
    }
    painter.turns = false;
    painter.shown.step_ns, d.due_ns = .{ never, never };
    touch.input_ns += 1;
    const paced_ns = d.pacer.at_ns;
    d.frame(paced_ns + std.time.ns_per_min);
    try std.testing.expect(d.pacer.at_ns > paced_ns and d.due_ns == never);
    for ([_]bool{ false, true }) |composes| {
        d.stale, touch.stale, d.widened = .{ composes, false, true };
        touch.input_ns += 1;
        d.frame(d.pacer.at_ns + std.time.ns_per_min);
        try std.testing.expectEqual(!composes, d.widened);
    }
    for ([_]u64{ touch.input_ns, never }) |fed_ns| {
        d.stale, d.tap_ns, d.fed_ns = .{ true, touch.input_ns, fed_ns };
        d.frame(touch.input_ns + 2 * @max(lay.lead_ns, look_ns));
        try std.testing.expectEqual(fed_ns != never, painter.answers);
    }
    d.due_ns, win.frame_wanted = .{ 1, false };
    d.timed();
    try std.testing.expect(win.frame_wanted and d.due_ns == never);
    touch.passing, touch.stale, d.stale = .{ true, false, true };
    touch.arrival = false;
    win.frame_wanted = false;
    const still: window.Scroll = .{
        .x = 4,
        .y = 4,
        .dx = 0,
        .dy = 0,
        .lines = @splat(0),
        .wheel = true,
        .modifiers = .{},
    };
    d.onEvent(.{ .scroll = still });
    try std.testing.expect(d.moves.inputs == 0 and touch.stale and !d.stale);
    const page = painter.canvas.scene(0);
    const frames = painter.canvas.atlas.textures.frame;
    page.fresh = false;
    try std.testing.expect(d.paintAhead(units.clock(.MONOTONIC)));
    try std.testing.expect(page.fresh and !touch.stale and !d.stale and !painter.ahead);
    try std.testing.expectEqual(frames, painter.canvas.atlas.textures.frame);
    const Why = interact_module.Images.Why;
    const Case = struct { more: bool, step_ns: u64, last: Why, asks: bool, turns: bool = false };
    for ([_]Case{
        .{ .more = false, .step_ns = never, .last = .motion, .asks = true, .turns = true },
        .{ .more = false, .step_ns = never, .last = .motion, .asks = false },
        .{ .more = true, .step_ns = never, .last = .motion, .asks = true },
        .{ .more = false, .step_ns = std.time.ns_per_ms, .last = .paint, .asks = true },
        .{ .more = true, .step_ns = never, .last = .hover, .asks = false },
    }) |case| {
        painter.shown.more, painter.shown.step_ns = .{ case.more, case.step_ns };
        d.images.last, touch.hover_ns, painter.turns = .{ case.last, 0, case.turns };
        win.draw_now, win.frame_wanted = .{ false, false };
        d.onEvent(.{ .motion = .{ .x = 4, .y = 4 } });
        try std.testing.expectEqual(case.asks, win.draw_now and win.frame_wanted);
        try std.testing.expectEqual(case.asks, touch.hover_ns != 0);
        try std.testing.expectEqual(case.asks, d.images.unseen_ns == 0);
    }
}

test "a rest after new input waits one rest delay, starts at the first step and does no work" {
    var clock: loop.ManualClock = .{};
    var events: loop.Loop = try .init(std.testing.allocator, .{ .clock = .{ .manual = &clock } });
    defer events.deinit();
    var touch = fixtures.interact(std.testing.allocator, .{});
    touch.input_ns = 20;
    const handle = loop.EventLoop.from(&events);
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = std.testing.allocator,
        .events = handle,
        .host = stub.host(),
        .interact = &touch,
        .frame_arena = .init(std.testing.allocator),
        .event_arena = .init(std.testing.allocator),
        .overlay_arena = .init(std.testing.allocator),
        .rest_timer = try handle.addTimer(.init(&events, loop.Loop.stop)),
        .rest_ns = 10,
        .rest_step = 2,
    };
    d.rest();
    try std.testing.expectEqual(@as(u64, 20), d.rest_ns);
    try std.testing.expectEqual(@as(u8, 0), d.rest_step);
    try std.testing.expectEqual(@as(i32, -1), events.waitMs());
    clock.advance(@as(u64, features.active.rest_ms) * std.time.ns_per_ms);
    try std.testing.expectEqual(@as(i32, 0), events.waitMs());
}

test "a wider area at rest waits for rows not held yet, no answer and a new input end the wait" {
    const wrap: types.Style = .{ .width = 200, .height = 400, .scroll_y = true };
    const wide: types.Style = .{ .full_width = true };
    const row: types.Style = .{ .width = 200, .height = 20 };
    for ([_]u32{ 20, 20, 200 }, [_]bool{ false, true, false }) |held, moved| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var clock: loop.ManualClock = .{};
        var events: loop.Loop =
            try .init(std.testing.allocator, .{ .clock = .{ .manual = &clock } });
        defer events.deinit();
        var win = try fixtures.idleWindow(&events);
        var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
        defer lay.scratch.deinit();
        const listed: types.Widget = .{ .window_list = .{
            .generation = 1,
            .total = 1000,
            .ranges = &.{.{ .start = 0, .len = held }},
            .estimate = 20,
            .rows = 0,
            .anchor = null,
        } };
        var list: [22]types.Node = @splat(fixtures.node("row", .container, &row));
        list[0] = fixtures.node("wrap", .container, &wrap);
        list[1] = fixtures.node("list", listed, &wide);
        for (list[1..], 1..) |*node, at| {
            node.parent = @intFromBool(at > 1);
            node.end = if (at > 1) @intCast(at + 1) else list.len;
            node.row = at -| 2;
        }
        list[0].end = list.len;
        const area: units.Rect = .{ .x = 0, .y = 0, .w = 400, .h = 500 };
        const boxes = lay.arrange(a, .{ .scene = 1, .list = &list, .area = area, .now_ns = 0 });
        lay.stale = false;
        var page: pointer.Stub = .{ .rules = &.{} };
        const handler = page.handler();
        var touch = fixtures.interact(a, .{ .win = &win, .layout = &lay });
        const scenes = [_]interact_module.Scene{
            .{
                .id = 1,
                .handler = handler,
                .list = &list,
                .boxes = boxes,
                .frames = lay.frames(1),
            },
        };
        touch.setScenes(&scenes);
        const handle = loop.EventLoop.from(&events);
        var stub: StubHost = .{};
        var d: Driver = .{
            .gpa = a,
            .events = handle,
            .host = stub.host(),
            .window = &win,
            .layout = &lay,
            .interact = &touch,
            .frame_arena = .init(a),
            .event_arena = .init(a),
            .overlay_arena = .init(a),
            .release_timer = try handle.addTimer(.init(&events, loop.Loop.stop)),
            .ready = true,
            .stale = false,
        };
        for ([_]f32{ 100, 450 }) |x| {
            touch.point = .{ x, 10 };
            try std.testing.expectEqual(x == 100, pointer.overView(&touch));
        }
        touch.input_ns = units.clock(.MONOTONIC);
        d.releasePages();
        try std.testing.expect(!d.widened and !lay.stale and !touch.stale);
        for ([_]f32{ 100, 450 }, [_]u64{ blank_frame_ms, release_ms }) |x, ms| {
            touch.point = .{ x, 10 };
            try std.testing.expectEqual(ms, d.releaseMs());
        }
        touch.input_ns = 0;
        d.releasePages();
        try std.testing.expect(d.widened and lay.rows(1, "list").?.end > 20);
        for ([_]bool{ touch.stale, lay.stale, win.frame_wanted }) |asked|
            try std.testing.expectEqual(held == 200, asked);
        if (held == 200) continue;
        try std.testing.expectEqual(@as(i32, -1), events.waitMs());
        clock.advance(blank_frame_ms * std.time.ns_per_ms);
        try std.testing.expectEqual(@as(i32, 0), events.waitMs());
        touch.input_ns += @intFromBool(moved);
        d.releasePages();
        try std.testing.expect(d.widened and touch.stale and lay.stale and win.frame_wanted);
        try std.testing.expectEqual(moved, d.wide_ns != touch.input_ns);
    }
}

test "a frame that stops before it sets scenes keeps no scene in the arena it reset" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var texts: text_module.Text = .{
        .gpa = a,
        .fonts = undefined,
        .atlas = .{ .gpa = a, .painter = &painter, .fonts = undefined },
        .scratch = .init(a),
        .buffer = undefined,
        .painter = &painter,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    const list = [_]types.Node{fixtures.button("b")};
    const boxes = [_]interact_module.Box{fixtures.box(0, 0, 40, 20, 0)};
    var touch = fixtures.interact(a, .{
        .win = &win,
        .painter = &painter,
        .texts = &texts,
        .layout = &lay,
        .scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }},
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(std.testing.failing_allocator),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = true,
    };
    var anchor = "menu".*;
    d.overlay = .{ .list = &.{}, .anchor_scene = 1, .anchor_id = &anchor };
    touch.tip = .{ .id = 7, .text = "old" };
    d.frame(d.pacer.at_ns + d.pacer.gap_ns);
    try std.testing.expect(!d.stale and d.overlay != null);
    try std.testing.expectEqual(@as(usize, 0), touch.scenes.len);
    try std.testing.expectEqual(@as(usize, 0), touch.tip.text.len);
}

test "an option press opens a menu that a hover and a row request keep, another outcome closes it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    const options = [_]types.ChoiceOption{.{ .id = "name", .label = "Name", .enabled = true }};
    const sort: types.Widget = .{ .choice = .{ .options = &options } };
    const list = [_]types.Node{
        fixtures.node("sort-choice", sort, &fixtures.plain),
        fixtures.button("close"),
    };
    const boxes: [2]layout_module.Box = @splat(fixtures.box(0, 0, 40, 20, 0));
    var touch = fixtures.interact(a, .{
        .win = &win,
        .layout = &lay,
        .scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }},
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = false,
    };
    Driver.onOutcome(&d, 1, &list[0], .{ .event = .hover });
    try std.testing.expect(d.overlay == null);
    Driver.onOutcome(&d, 1, &list[0], .{});
    const shown = d.overlay orelse return error.TestUnexpectedResult;
    try std.testing.expect(!shown.tip and !d.stale and d.tipped and win.frame_wanted);
    for (options) |option| {
        const listed = for (shown.list) |row| {
            if (std.mem.eql(u8, row.id, option.id)) break true;
        } else false;
        try std.testing.expect(listed);
    }
    try std.testing.expect(shown.list[0].style.width.? >= 200);
    Driver.onOutcome(&d, 1, &list[1], .{ .event = .hover });
    Driver.onOutcome(&d, 1, &list[1], .{ .input = .{ .rows = .{ 0, 10, 0 } } });
    try std.testing.expect(d.overlay != null);
    Driver.onOutcome(&d, 1, &list[1], .{});
    try std.testing.expect(d.overlay == null);
}

test "a tooltip shows its text after the pointer rests and hides when the pointer leaves" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var list = [_]types.Node{fixtures.button("b")};
    list[0].tip = "Drag to resize";
    const boxes = [_]interact_module.Box{fixtures.box(0, 0, 40, 20, 0)};
    var touch = fixtures.interact(a, .{
        .win = &win,
        .painter = &painter,
        .layout = &lay,
        .scenes = &.{.{ .id = 1, .handler = null, .list = &list, .boxes = &boxes }},
    });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
    };
    d.change_timer = try d.events.addTimer(.init(&d, Driver.timed));
    defer d.events.removeTimer(d.change_timer);
    d.onEvent(.{ .motion = .{ .x = 10, .y = 10 } });
    try std.testing.expect(d.overlay == null and d.tip_tracker.due_ms > wallMs());
    d.timed();
    try std.testing.expect(d.overlay == null);
    d.tip_tracker.due_ms = wallMs();
    d.timed();
    const shown = d.overlay orelse return error.TestUnexpectedResult;
    try std.testing.expect(shown.tip);
    try std.testing.expectEqualStrings("Drag to resize", shown.list[1].label);
    d.onEvent(.{ .motion = .{ .x = 12, .y = 11 } });
    try std.testing.expect(d.overlay != null);
    d.onEvent(.leave);
    try std.testing.expect(
        d.overlay == null and d.tip_tracker.due_ms == 0 and d.tip_tracker.id == 0,
    );
}

test "timed merges host wakes, purgeDecode drops asks, a cover with no picture is asked once" {
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(gpa, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const wake = try loop.Waker.create(gpa);
    defer wake.release();
    var q: paint.decoder.Queue = .{ .gpa = gpa };
    defer {
        for ([_]*std.ArrayList(paint.decoder.Ask){ &q.items, &q.done }) |list| {
            while (q.take(list, null)) |ask| q.free(ask);
            list.deinit(gpa);
        }
    }
    var touch = fixtures.interact(gpa, .{ .win = &win });
    defer {
        var it = touch.asked.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        touch.asked.deinit(gpa);
    }
    var stub: StubHost = .{};
    var painter: paint.Painter = .{
        .gpa = gpa,
        .canvas = try fixtures.canvas(a, .{ .width = 1, .height = 1, .scale = 1 }),
        .scene = undefined,
        .arena = .init(a),
        .trace = false,
    };
    var d: Driver = .{
        .gpa = gpa,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .interact = &touch,
        .painter = &painter,
        .wake = wake,
        .decoder = &q,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
    };
    d.change_timer = try d.events.addTimer(.init(&d, Driver.timed));
    defer d.events.removeTimer(d.change_timer);
    const delay = d.tip_tracker.delay_ms;
    stub.next_ms = wallMs() + 5_000;
    d.tip_tracker.due_ms = wallMs() + delay;
    d.timed();
    try std.testing.expect(events.waitMs() <= delay);
    d.tip_tracker.due_ms = 0;
    d.timed();
    try std.testing.expectEqual(@as(u32, 0), stub.timed_hits);
    try std.testing.expect(events.waitMs() > delay);
    stub.next_ms = wallMs();
    d.timed();
    try std.testing.expectEqual(@as(u32, 1), stub.timed_hits);
    const wref = loop.WakerRef.from(wake);
    try std.testing.expect(try q.push(wref, "/images/one.png", 0) == null);
    try touch.asked.put(gpa, try gpa.dupe(u8, "/images/one.png"), false);
    touch.painter = &painter;
    painter.covers = .{ &q, wref };
    const cover: types.Widget = .{ .image = .{ .url = "/images/one.png" } };
    const card = [_]types.Node{fixtures.node("card", cover, &fixtures.plain)};
    d.purgeDecode(&[_]interact_module.Scene{.{ .id = 1, .list = &card, .boxes = &.{} }});
    try std.testing.expectEqual(q.paint + 1, q.items.items[0].paint);
    try std.testing.expect(touch.asked.contains("/images/one.png"));
    q.paint += 1;
    d.purgeDecode(&[_]interact_module.Scene{});
    try std.testing.expectEqual(@as(usize, 0), q.items.items.len);
    try std.testing.expect(!touch.asked.contains("/images/one.png"));
    try std.testing.expect(try q.push(wref, "/images/bad.png", 0) == null);
    try touch.asked.put(gpa, try gpa.dupe(u8, "/images/bad.png"), false);
    try q.done.append(gpa, q.take(&q.items, null).?);
    d.decodeStep(.{});
    try std.testing.expectEqual(@as(usize, 0), q.done.items.len);
    try std.testing.expect(touch.asked.contains("/images/bad.png"));
}

test "hideWindow, showWindow, and applyDisplay update visibility, pacing, and backdrop" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    if (@hasField(window.Window, "effects")) win.effects = @ptrFromInt(64);
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = undefined,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
    };
    painter.shown.clear = true;
    if (@hasField(window.Window, "blur_offered")) win.blur_offered = true;
    if (@hasField(window.Window, "blur_asked")) win.blur_asked = true;
    if (@hasField(window.Window, "effect")) win.effect = @ptrFromInt(64);
    _ = d.applyDisplay(.{
        .motion = .{ .reduced = true, .frame_rate = 60 },
        .blur_scale = 1.5,
        .backdrop = .{ .translucent = true, .alpha = 0.75 },
    });
    try std.testing.expect(lay.reduced and painter.still);
    try std.testing.expectEqual(@as(u64, std.time.ns_per_s / 60), d.pacer.gap_ns);
    try std.testing.expectEqual(@as(f32, 1.5), painter.blur_scale);
    try std.testing.expectEqual(@as(f32, 0.75), painter.backdrop);
    if (@hasField(window.Window, "hidden")) {
        d.drawn = true;
        d.reported = true;
        d.stale = false;
        try std.testing.expect(d.hideWindow());
        try std.testing.expect(!d.hideWindow());
        try std.testing.expect(d.hidden and win.hidden and !d.drawn and !d.reported);
        d.showWindow();
        try std.testing.expect(!d.hidden and !win.hidden and !d.stale);
        try std.testing.expect(!d.tipped and win.frame_wanted);
    }
}

test "a lifecycle phase reaches the host; insets and keyboard reach the layout in pointer units" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Canvas = @typeInfo(@FieldType(paint.Painter, "canvas")).pointer.child;
    const Target = @typeInfo(@FieldType(Canvas, "target")).pointer.child;
    var target: Target = .{ .device = undefined, .width = 1, .height = 1, .whole = false };
    var canvas: Canvas = undefined;
    canvas.target = &target;
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = &canvas,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var touch = fixtures.interact(a, .{ .win = &win });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
    };
    d.onEvent(.{ .lifecycle = .background });
    try std.testing.expectEqual(window.Lifecycle.background, stub.phase.?);
    try std.testing.expect(!d.hidden);
    d.onEvent(.{ .insets = .{ 40, 0, 68, 0 } });
    try std.testing.expectEqual([4]f32{ 40, 0, 68, 0 }, d.insets);
    try std.testing.expectEqual([4]f32{ 0, 0, 0, 0 }, lay.insets);
    d.ready = true;
    d.zoom = 2;
    d.stale = false;
    d.onEvent(.{ .insets = .{ 40, 0, 68, 0 } });
    try std.testing.expectEqual([4]f32{ 20, 0, 34, 0 }, lay.insets);
    d.onEvent(.{ .keyboard = .{ .x = 0, .y = 500, .w = 400, .h = 300 } });
    try std.testing.expectEqual(units.Rect{ .x = 0, .y = 250, .w = 200, .h = 150 }, lay.keyboard);
    try std.testing.expect(d.stale);
    if (@hasField(window.Window, "hidden")) {
        d.hidden = true;
        d.stale = false;
        d.onEvent(.{ .lifecycle = .foreground });
        try std.testing.expectEqual(window.Lifecycle.foreground, stub.phase.?);
        try std.testing.expect(!d.hidden and d.stale and target.fresh and !target.whole);
    }
}

test "a lost surface detaches the canvas once; a ready surface attaches it once, then one frame" {
    const Gpu = struct {
        var calls: [8]u8 = undefined;
        var count: usize = 0;

        fn note(mark: u8) void {
            calls[count] = mark;
            count += 1;
        }

        fn drop(comptime F: type, comptime mark: u8) F {
            const P = @typeInfo(@typeInfo(F).pointer.child).@"fn".param_types;
            return &struct {
                fn call(_: P[0].?, _: P[1].?, _: P[2].?) callconv(.c) void {
                    note(mark);
                }
            }.call;
        }

        fn make(comptime F: type) F {
            const info = @typeInfo(@typeInfo(F).pointer.child).@"fn";
            const P = info.param_types;
            const Result = info.return_type.?;
            return &struct {
                fn call(_: P[0].?, _: P[1].?, _: P[2].?, out: P[3].?) callconv(.c) Result {
                    note('a');
                    out.* = @ptrFromInt(64);
                    return 0;
                }
            }.call;
        }
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var events: loop.Loop = try .init(std.testing.allocator, .{});
    defer events.deinit();
    var win = try fixtures.idleWindow(&events);
    const Canvas = @typeInfo(@FieldType(paint.Painter, "canvas")).pointer.child;
    const Target = @typeInfo(@FieldType(Canvas, "target")).pointer.child;
    const Device = @typeInfo(@FieldType(Target, "device")).pointer.child;
    var device: Device = undefined;
    device.d.vkDestroySwapchainKHR = Gpu.drop(@TypeOf(device.d.vkDestroySwapchainKHR), 's');
    device.i.vkDestroySurfaceKHR = Gpu.drop(@TypeOf(device.i.vkDestroySurfaceKHR), 'd');
    const Calls = @TypeOf(device.s);
    const names = @typeInfo(Calls).@"struct".field_names;
    const create = names[names.len - 1];
    @field(device.s, create) = Gpu.make(@FieldType(Calls, create));
    var target: Target = .{ .device = &device, .width = 1, .height = 1, .whole = false };
    var canvas: Canvas = undefined;
    canvas.target = &target;
    var painter: paint.Painter = .{
        .gpa = a,
        .canvas = &canvas,
        .scene = undefined,
        .arena = .init(a),
        .scale = 1,
        .trace = false,
    };
    var lay: layout_module.Layout = .{ .gpa = a, .texts = undefined };
    var touch = fixtures.interact(a, .{ .win = &win });
    var stub: StubHost = .{};
    var d: Driver = .{
        .gpa = a,
        .events = loop.EventLoop.from(&events),
        .host = stub.host(),
        .window = &win,
        .painter = &painter,
        .layout = &lay,
        .interact = &touch,
        .frame_arena = .init(a),
        .event_arena = .init(a),
        .overlay_arena = .init(a),
        .ready = true,
        .stale = false,
    };
    var native: u8 = 0;
    const surface: window.Surface = .{ .connection = &native, .window = &native };
    d.onEvent(.{ .surface = null });
    d.onEvent(.{ .surface = null });
    d.requestFrame();
    try std.testing.expectEqualStrings("sd", Gpu.calls[0..Gpu.count]);
    try std.testing.expect(d.detached and !d.stale and !win.frame_wanted);
    d.onEvent(.{ .surface = surface });
    d.onEvent(.{ .surface = surface });
    try std.testing.expectEqualStrings("sda", Gpu.calls[0..Gpu.count]);
    try std.testing.expect(!d.detached and d.stale and win.frame_wanted);
    try std.testing.expect(target.surface != null and target.stale and target.whole);
    try std.testing.expect(stub.closed == null);
}
