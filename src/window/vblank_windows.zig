// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const loop = @import("loop");
const win = @import("win");
const Want = @import("windows.zig").Want;

const H = *anyopaque;

const k32 = struct {
    extern "kernel32" fn CloseHandle(H) callconv(.winapi) i32;
    extern "kernel32" fn CreateWaitableTimerExW(?H, ?[*:0]const u16, u32, u32) callconv(.winapi) ?H;
    extern "kernel32" fn SetWaitableTimer(H, *const i64, i32, ?H, ?H, i32) callconv(.winapi) i32;
    extern "kernel32" fn QueryPerformanceCounter(*i64) callconv(.winapi) i32;
    extern "kernel32" fn QueryPerformanceFrequency(*i64) callconv(.winapi) i32;
};

pub const Vblank = struct {
    events: loop.EventLoop,
    frame: loop.Callback,
    tick: loop.Timer,
    timer: ?H = null,
    watcher: loop.Watcher = .{},

    pub fn init(
        events: loop.EventLoop,
        _: H,
        frame: loop.Callback,
        tick: loop.Timer,
        _: bool,
    ) Vblank {
        return .{ .events = events, .frame = frame, .tick = tick };
    }

    pub fn open(v: *Vblank) !void {
        const access = 0x1f0003;
        v.timer = k32.CreateWaitableTimerExW(null, null, 2, access) orelse
            k32.CreateWaitableTimerExW(null, null, 0, access);
        const timer = v.timer orelse return;
        try v.events.watch(&v.watcher, timer, .none, .init(v, signaled));
    }

    pub fn close(v: *Vblank) void {
        v.events.unwatch(&v.watcher);
        if (v.timer) |timer| _ = k32.CloseHandle(timer);
    }

    pub fn request(v: *Vblank, want: Want) void {
        const at_vblank = !want.draw_now and want.delay_ms == 0 and v.watcher.source != null;
        if (at_vblank and v.next()) return v.events.setInterest(&v.watcher, .read);
        v.events.arm(v.tick, want.delay_ms);
    }

    pub fn begin(v: *Vblank) void {
        v.events.setInterest(&v.watcher, .none);
        v.events.disarm(v.tick);
    }

    pub fn presented(_: *Vblank, _: bool) void {}

    pub fn turn(_: *Vblank) void {}

    fn signaled(v: *Vblank, _: loop.Readiness) void {
        v.frame.function(v.frame.context);
    }

    fn next(v: *Vblank) bool {
        var timing = std.mem.zeroes(win.DWM_TIMING_INFO);
        timing.cbSize = @sizeOf(win.DWM_TIMING_INFO);
        if (win.DwmGetCompositionTimingInfo(null, &timing) < 0) return false;
        const period: i64 = @intCast(timing.qpcRefreshPeriod);
        var now: i64 = 0;
        var frequency: i64 = 0;
        _ = k32.QueryPerformanceCounter(&now);
        _ = k32.QueryPerformanceFrequency(&frequency);
        if (period <= 0 or frequency <= 0) return false;
        var blank: i64 = @intCast(timing.qpcVBlank);
        if (now >= blank) blank += (@divFloor(now - blank, period) + 1) * period;
        const due = -@as(i64, @max(1, @divFloor((blank - now) * 10_000_000, frequency)));
        return k32.SetWaitableTimer(v.timer.?, &due, 0, null, null, 0) != 0;
    }
};
