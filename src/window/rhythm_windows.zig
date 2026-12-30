// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const win = @import("win");
const zui = @import("zui");
const Want = @import("windows.zig").Want;

const H = *anyopaque;
const Shared = std.atomic.Value;
const log = std.log.scoped(.window);

const usual_ns = std.time.ns_per_s / 60;
const rest_ns = 100 * std.time.ns_per_ms;
const reopen_ns = 2 * std.time.ns_per_s;
const tell_ns = 5 * std.time.ns_per_s;
const slack_ms = 16;
const still_ms = 50;
const forever = 0xffffffff;
const current_mode = 0xffffffff;
const nearest_monitor = 2;
const high_resolution = 2;
const every_right = 0x1f0003;
const highest_priority = 2;

const Place = extern struct {
    size: u32 = @sizeOf(Place),
    areas: [8]i32 = @splat(0),
    flags: u32 = 0,
    device: [32]u16 = @splat(0),
};

const k32 = struct {
    extern "kernel32" fn CreateEventW(?H, i32, i32, ?H) callconv(.winapi) ?H;
    extern "kernel32" fn SetEvent(H) callconv(.winapi) i32;
    extern "kernel32" fn ResetEvent(H) callconv(.winapi) i32;
    extern "kernel32" fn CloseHandle(H) callconv(.winapi) i32;
    extern "kernel32" fn WaitForSingleObject(H, u32) callconv(.winapi) u32;
    extern "kernel32" fn CreateWaitableTimerExW(?H, ?[*:0]const u16, u32, u32) callconv(.winapi) ?H;
    extern "kernel32" fn SetWaitableTimer(H, *const i64, i32, ?H, ?H, i32) callconv(.winapi) i32;
    extern "kernel32" fn GetCurrentThread() callconv(.winapi) ?H;
    extern "kernel32" fn SetThreadPriority(?H, i32) callconv(.winapi) i32;
};
const u32x = struct {
    extern "user32" fn MonitorFromWindow(H, u32) callconv(.winapi) ?H;
    extern "user32" fn GetMonitorInfoW(?H, *Place) callconv(.winapi) i32;
    extern "user32" fn EnumDisplaySettingsW(
        *const [32]u16,
        u32,
        *win.DEVMODEW,
    ) callconv(.winapi) i32;
};
extern "dxgi" fn CreateDXGIFactory1(
    *const win.GUID,
    *?*win.IDXGIFactory1,
) callconv(.winapi) i32;

const When = union(enum) { now, after: u64 };

const Way = enum(u8) { none, timer, beat, tick };
const Source = enum(u8) { blank, timer };

const Tally = struct {
    from_ns: u64 = 0,
    beats: u32 = 0,
    asked: u32 = 0,
    begun: u32 = 0,
    at_once: u32 = 0,
    late: u32 = 0,
    undrawn: u32 = 0,
    worst_ns: u64 = 0,
};

pub const Rhythm = struct {
    events: loop.EventLoop,
    window: H,
    frame: loop.Callback,
    tick: loop.Timer,
    trace: bool,
    way: Way = .none,
    tally: Tally = .{},
    timer: ?H = null,
    timed: loop.Watcher = .{},
    beat: ?H = null,
    beaten: loop.Watcher = .{},
    call: ?H = null,
    sleeper: ?H = null,
    thread: ?std.Thread = null,
    leaving: Shared(bool) = .init(false),
    resting: Shared(bool) = .init(true),
    turned: Shared(bool) = .init(true),
    source: Shared(Source) = .init(.timer),
    period_ns: Shared(u64) = .init(usual_ns),
    beat_ns: Shared(u64) = .init(0),
    beats: Shared(u32) = .init(0),

    pub fn init(
        events: loop.EventLoop,
        window: H,
        frame: loop.Callback,
        tick: loop.Timer,
        trace: bool,
    ) Rhythm {
        return .{
            .events = events,
            .window = window,
            .frame = frame,
            .tick = tick,
            .trace = trace or zui.Trace.on,
        };
    }

    pub fn open(r: *Rhythm) !void {
        r.tally.from_ns = loop.monotonicNs();
        r.timer = makeTimer() orelse return error.Unavailable;
        try r.events.watch(&r.timed, r.timer.?, .none, .init(r, signaled));
        r.beat = k32.CreateEventW(null, 0, 0, null) orelse return error.Unavailable;
        try r.events.watch(&r.beaten, r.beat.?, .none, .init(r, signaled));
        r.call = k32.CreateEventW(null, 0, 0, null) orelse return error.Unavailable;
        r.sleeper = makeTimer() orelse return error.Unavailable;
        r.thread = try std.Thread.spawn(.{ .stack_size = 64 * 1024 }, run, .{r});
    }

    pub fn close(r: *Rhythm) void {
        if (r.thread) |thread| {
            r.leaving.store(true, .release);
            _ = k32.SetEvent(r.call.?);
            thread.join();
        }
        r.events.unwatch(&r.timed);
        r.events.unwatch(&r.beaten);
        for ([_]?H{ r.timer, r.beat, r.call, r.sleeper }) |held| {
            if (held) |handle| _ = k32.CloseHandle(handle);
        }
    }

    pub fn request(r: *Rhythm, want: Want) void {
        const urgent = want.draw_now and !want.minimized;
        const delay_ms = if (want.minimized) @max(want.delay_ms, still_ms) else want.delay_ms;
        r.ask(if (urgent) .now else .{ .after = delay_ms });
    }

    fn ask(r: *Rhythm, when: When) void {
        const way: Way = switch (when) {
            .now => .tick,
            .after => |ms| if (ms *| std.time.ns_per_ms < r.period_ns.load(.monotonic))
                .beat
            else
                .timer,
        };
        if (@backingInt(way) <= @backingInt(r.way)) return;
        r.tally.asked += @intFromBool(r.way == .none);
        r.cancel();
        r.way = way;
        switch (way) {
            .none => {},
            .tick => r.events.arm(r.tick, 0),
            .timer => if (setTimer(r.timer.?, when.after *| std.time.ns_per_ms))
                r.events.setInterest(&r.timed, .read)
            else
                r.events.arm(r.tick, when.after),
            .beat => {
                if (r.resting.load(.acquire)) _ = k32.ResetEvent(r.beat.?);
                _ = k32.SetEvent(r.call.?);
                r.events.setInterest(&r.beaten, .read);
            },
        }
    }

    pub fn begin(r: *Rhythm) void {
        const way = r.way;
        r.cancel();
        if (r.trace) r.note(way);
    }

    pub fn presented(r: *Rhythm, drawn: bool) void {
        r.tally.undrawn += @intFromBool(!drawn);
    }

    pub fn turn(r: *Rhythm) void {
        r.turned.store(true, .release);
    }

    fn cancel(r: *Rhythm) void {
        r.way = .none;
        r.events.setInterest(&r.timed, .none);
        r.events.setInterest(&r.beaten, .none);
        r.events.disarm(r.tick);
    }

    fn signaled(r: *Rhythm, _: loop.Readiness) void {
        r.frame.function(r.frame.context);
    }

    fn note(r: *Rhythm, way: Way) void {
        const now = loop.monotonicNs();
        const tally = &r.tally;
        tally.begun += 1;
        tally.at_once += @intFromBool(way == .tick);
        if (way == .beat) {
            const after_ns = now -| r.beat_ns.load(.monotonic);
            tally.worst_ns = @max(tally.worst_ns, after_ns);
            tally.late += @intFromBool(after_ns > r.period_ns.load(.monotonic) / 4);
        }
        if (now -| tally.from_ns >= tell_ns) r.tell(now);
    }

    fn tell(r: *Rhythm, now: u64) void {
        const tally = r.tally;
        const beats = r.beats.load(.monotonic);
        const source = r.source.load(.monotonic);
        const free = tally.at_once > tally.begun / 2;
        const name: []const u8 = if (free) "none, a frame starts at once" else switch (source) {
            .blank => "the vertical blank of the display",
            .timer => "a timer, the display gives no vertical blank",
        };
        log.info("rhythm: {s}; refresh {d} us, {d} refreshes in {d} ms; frames: {d} asked, " ++
            "{d} begun, {d} at once, {d} late, {d} not drawn; at most {d} us after a refresh", .{
            name,
            r.period_ns.load(.monotonic) / std.time.ns_per_us,
            beats -% tally.beats,
            (now -| tally.from_ns) / std.time.ns_per_ms,
            tally.asked,
            tally.begun,
            tally.at_once,
            tally.late,
            tally.undrawn,
            tally.worst_ns / std.time.ns_per_us,
        });
        r.tally = .{ .from_ns = now, .beats = beats };
    }

    fn run(r: *Rhythm) void {
        _ = k32.SetThreadPriority(k32.GetCurrentThread(), highest_priority);
        var screen: Screen = .{ .timer = r.sleeper.? };
        defer screen.leave();
        while (true) {
            r.resting.store(true, .release);
            _ = k32.WaitForSingleObject(r.call.?, forever);
            r.resting.store(false, .release);
            var quiet_ns: u64 = 0;
            while (quiet_ns < rest_ns) {
                if (r.leaving.load(.acquire)) return;
                r.meet(&screen);
                _ = k32.SetEvent(r.beat.?);
                const called = k32.WaitForSingleObject(r.call.?, 0) == 0;
                quiet_ns = if (called) 0 else quiet_ns + screen.period_ns;
            }
        }
    }

    fn meet(r: *Rhythm, screen: *Screen) void {
        const monitor = u32x.MonitorFromWindow(r.window, nearest_monitor);
        const turned = r.turned.swap(false, .acq_rel);
        if (turned or monitor != screen.monitor) screen.open(monitor);
        const real = screen.blank();
        if (!real) {
            if (loop.monotonicNs() -| screen.opened_ns >= reopen_ns) r.turn();
            screen.sleep();
        }
        r.source.store(if (real) .blank else .timer, .monotonic);
        r.period_ns.store(screen.period_ns, .monotonic);
        r.beat_ns.store(screen.last_ns, .monotonic);
        _ = r.beats.fetchAdd(1, .monotonic);
    }
};

const Screen = struct {
    timer: H,
    monitor: ?H = null,
    output: ?*win.IDXGIOutput = null,
    period_ns: u64 = usual_ns,
    opened_ns: u64 = 0,
    last_ns: u64 = 0,

    fn open(s: *Screen, monitor: ?H) void {
        s.leave();
        s.monitor = monitor;
        s.output = findOutput(monitor);
        s.period_ns = periodOf(monitor);
        s.opened_ns = loop.monotonicNs();
    }

    fn leave(s: *Screen) void {
        if (s.output) |output| _ = output.lpVtbl.*.Release.?(output);
        s.output = null;
    }

    fn blank(s: *Screen) bool {
        const output = s.output orelse return false;
        for (0..2) |_| {
            if (output.lpVtbl.*.WaitForVBlank.?(output) < 0) return false;
            const now = loop.monotonicNs();
            const passed_ns = now -| s.last_ns;
            if (passed_ns < s.period_ns / 2) continue;
            const usual = passed_ns < s.period_ns + s.period_ns / 4;
            if (usual) s.period_ns = (s.period_ns * 15 + passed_ns) / 16;
            s.last_ns = now;
            return true;
        }
        return false;
    }

    fn sleep(s: *Screen) void {
        const now = loop.monotonicNs();
        const left_ns = s.period_ns - (now -| s.last_ns) % s.period_ns;
        _ = setTimer(s.timer, left_ns);
        const most_ms: u32 = @intCast(loop.ceilMs(left_ns) + slack_ms);
        _ = k32.WaitForSingleObject(s.timer, most_ms);
        s.last_ns = now + left_ns;
    }
};

fn makeTimer() ?H {
    return k32.CreateWaitableTimerExW(null, null, high_resolution, every_right) orelse
        k32.CreateWaitableTimerExW(null, null, 0, every_right);
}

fn setTimer(timer: H, ns: u64) bool {
    const due = -@as(i64, @intCast(@max(1, ns / 100)));
    return k32.SetWaitableTimer(timer, &due, 0, null, null, 0) != 0;
}

fn periodOf(monitor: ?H) u64 {
    var place: Place = .{};
    if (u32x.GetMonitorInfoW(monitor, &place) == 0) return usual_ns;
    var mode: win.DEVMODEW = .{ .dmSize = @sizeOf(win.DEVMODEW) };
    if (u32x.EnumDisplaySettingsW(&place.device, current_mode, &mode) == 0) return usual_ns;
    const rate: u64 = mode.dmDisplayFrequency;
    return if (rate > 1) std.time.ns_per_s / rate else usual_ns;
}

fn findOutput(monitor: ?H) ?*win.IDXGIOutput {
    const id: win.GUID = .{
        .Data1 = 0x770aae78,
        .Data2 = 0xf26f,
        .Data3 = 0x4dba,
        .Data4 = .{ 0xa8, 0x29, 0x25, 0x3c, 0x83, 0xd1, 0xb3, 0x87 },
    };
    var made: ?*win.IDXGIFactory1 = null;
    if (CreateDXGIFactory1(&id, &made) < 0) return null;
    const factory = made orelse return null;
    defer _ = factory.lpVtbl.*.Release.?(factory);
    var at: win.UINT = 0;
    while (true) : (at += 1) {
        var adapter: [*c]win.IDXGIAdapter1 = null;
        if (factory.lpVtbl.*.EnumAdapters1.?(factory, at, &adapter) < 0) return null;
        defer _ = adapter.*.lpVtbl.*.Release.?(adapter);
        if (outputOf(adapter, monitor)) |output| return output;
    }
}

fn outputOf(adapter: *win.IDXGIAdapter1, monitor: ?H) ?*win.IDXGIOutput {
    var at: win.UINT = 0;
    while (true) : (at += 1) {
        var output: [*c]win.IDXGIOutput = null;
        if (adapter.lpVtbl.*.EnumOutputs.?(adapter, at, &output) < 0) return null;
        var about: win.DXGI_OUTPUT_DESC = .{};
        const known = output.*.lpVtbl.*.GetDesc.?(output, &about) >= 0;
        if (known and @intFromPtr(about.Monitor) == @intFromPtr(monitor)) return output;
        _ = output.*.lpVtbl.*.Release.?(output);
    }
}
