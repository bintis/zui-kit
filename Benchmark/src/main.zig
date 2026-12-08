// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const linux = std.os.linux;
const c = @import("c");
const spec = @import("spec.zig");
const text_mod = @import("text.zig");
const window_mod = @import("window.zig");
const dashboard_mod = @import("dashboard.zig");

fn monoNs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

pub fn main(init: std.process.Init) !u8 {
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    const args = if (argv.len > 1) argv[1..] else argv[0..0];
    const scenario = spec.parseCli(args) catch |err| {
        const msg = "zui-kit-bench: {s}\nusage: zui-kit-bench {s}\n";
        std.debug.print(msg, .{ @errorName(err), spec.USAGE });
        return 2;
    };

    const gpa = std.heap.c_allocator;
    var app = try dashboard_mod.App.init(gpa, scenario);
    defer app.deinit();

    var text = try text_mod.TextEngine.init(gpa);
    defer text.deinit();

    const win = try window_mod.Window.create(
        gpa,
        @intFromFloat(spec.WINDOW_W),
        @intFromFloat(spec.WINDOW_H),
        scenario.title(),
    );
    defer win.deinit();

    while (win.open) {
        if (c.wl_display_dispatch_pending(win.display) < 0) break;

        if (win.frame_done) {
            win.frame_done = false;
            if (app.live_on) {
                app.onLiveFrame(monoNs());
                win.dirty = true;
            } else if (win.more) {
                win.dirty = true;
            }
        }

        const now_ev = monoNs();
        const wf: f32 = @floatFromInt(win.width);
        const hf: f32 = @floatFromInt(win.height);
        const px = win.pointer_x;
        const py = win.pointer_y;
        const inside = win.pointer_inside;
        var urgent_input = false;
        for (win.events.items) |ev| {
            switch (ev) {
                .pointer_move => |m| {
                    if (app.updateHover(m.x, m.y, m.inside, wf, hf)) {
                        win.dirty = true;
                        urgent_input = true;
                    }
                },
                .click => |cl| {
                    if (app.handleClick(cl.x, cl.y, wf, hf, now_ev)) {
                        win.dirty = true;
                        urgent_input = true;
                        _ = app.updateHover(px, py, inside, wf, hf);
                    }
                },
                .scroll => |sc| {
                    if (app.handleScroll(sc.dy, sc.lines, sc.wheel, sc.x, sc.y, wf, hf)) {
                        win.dirty = true;
                        _ = app.updateHover(px, py, inside, wf, hf);
                    }
                },
                .key => |k| {
                    if (app.handleKey(k.sym, k.text_buf[0..k.text_len])) {
                        win.dirty = true;
                        urgent_input = true;
                    }
                },
            }
        }
        win.events.clearRetainingCapacity();

        var retry_soon = false;
        if (win.dirty and (win.frame_cb == null or win.has_pending_serial or urgent_input)) {
            if (win.applyPendingConfigure()) {
                const nwf: f32 = @floatFromInt(win.width);
                const nhf: f32 = @floatFromInt(win.height);
                _ = app.updateHover(win.pointer_x, win.pointer_y, win.pointer_inside, nwf, nhf);
            }
            const now_draw = monoNs();
            app.render(
                win.atlas.?,
                win.canvas.?,
                &text,
                now_draw,
                @floatFromInt(win.width),
                @floatFromInt(win.height),
            );
            if (!win.present(now_draw, app.background())) {
                retry_soon = true;
            }
        }

        if (!win.open) break;

        while (c.wl_display_prepare_read(win.display) != 0) {
            if (c.wl_display_dispatch_pending(win.display) < 0) return 0;
        }
        if (c.wl_display_flush(win.display) < 0) {
            c.wl_display_cancel_read(win.display);
            break;
        }
        var pfd = [_]linux.pollfd{.{ .fd = win.fd(), .events = linux.POLL.IN, .revents = 0 }};
        const timeout_ms: i32 = if (retry_soon) 1 else -1;
        const rc = linux.poll(&pfd, 1, timeout_ms);
        if (rc > 0 and (pfd[0].revents & linux.POLL.IN) != 0) {
            if (c.wl_display_read_events(win.display) < 0) break;
            if (c.wl_display_dispatch_pending(win.display) < 0) break;
        } else {
            c.wl_display_cancel_read(win.display);
        }
    }
    return 0;
}
